#!/usr/bin/env bash
#
# commit.sh — the only way to commit on the fork's branch: runs the gate, bumps
# VERSION by the commit type, commits with the version in the subject, regenerates
# CHANGELOG.md into that same commit, and tags it. It never pushes.
#
# Usage: scripts/commit.sh <type> "<message>"     (stage your files first)
#        scripts/commit.sh --gate                   only run the gate, engine always included (push.sh uses it)
#   fix | security | debug       patch   subject: fix(vX.Y.Z): message
#   docs | chore | test          patch   subject: <type>(vX.Y.Z): message
#   build | perf                 patch
#   feat | refactor              minor
#   major                        major
#
# Exit codes: 0 committed and tagged · 1 gate or git failure · 2 usage
# Emergency only: AGENCY_SKIP_GATE=1 scripts/commit.sh ...
set -euo pipefail

REPO_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
VERSION_FILE="$REPO_DIR/VERSION"
# shellcheck source=lib-version.sh
. "$REPO_DIR/scripts/lib-version.sh"

fail() { echo "error: $*" >&2; exit 1; }
usage() {
  echo "Usage: $0 <fix|security|debug|docs|chore|test|build|perf|feat|refactor|major> \"<message>\"  |  $0 --gate" >&2
  exit 2
}

# run_check <path> — runs a repo check (path relative to the repo root) quietly; on failure shows its output and stops.
# A missing or non-executable check FAILS the gate: a moved or deleted check must
# never empty the gate in silence.
run_check() {
  local name="$1" script="$REPO_DIR/$1" out
  shift
  [[ -f "$script" ]] || fail "gate check $name not found — restore it, or update its run_check line in scripts/commit.sh"
  [[ -x "$script" ]] || fail "gate check $name is not executable — run: chmod +x $name"
  echo "-> gate: $name${*+ $*}"
  out="$("$script" "$@" 2>&1)" || { echo "$out"; fail "$name failed — fix it, then commit again"; }
}

# The gate runs BEFORE the bump: a broken commit never becomes a version, and a
# version never becomes a tag. Gate = CI: every check a workflow runs runs here
# too (and the lookup/Maestro checks run in both), so nothing fails only in CI.
gate() {
  if [[ "${AGENCY_SKIP_GATE:-}" == 1 ]]; then
    echo "warning: gate skipped (AGENCY_SKIP_GATE=1)" >&2
    return
  fi

  echo "-> gate: bash -n"
  local sh
  while IFS= read -r sh; do
    [[ -f "$REPO_DIR/$sh" ]] || continue
    bash -n "$REPO_DIR/$sh" || fail "syntax error in $sh"
  done < <(git -C "$REPO_DIR" ls-files -co --exclude-standard '*.sh')

  # The harness adapters' tests (node --test). No test file found fails the gate, like a missing check.
  local hook_tests hook_test out
  hook_tests=("$REPO_DIR"/hooks/*/*.test.mjs)
  [[ -f "${hook_tests[0]}" ]] || fail "no hooks/*/*.test.mjs found — restore them, or update the hook tests step in scripts/commit.sh"
  for hook_test in "${hook_tests[@]}"; do
    echo "-> gate: node --test ${hook_test#"$REPO_DIR"/}"
    out="$(node --test "$hook_test" 2>&1)" || { echo "$out"; fail "${hook_test#"$REPO_DIR"/} failed — fix it, then commit again"; }
  done

  run_check scripts/lint-agents.sh
  run_check scripts/check-python-tooling.py
  run_check tests/test-python-tooling.py
  run_check scripts/check-tools.sh
  run_check scripts/check-divisions.sh
  run_check scripts/check-context.sh --strict-core
  run_check scripts/check-runbooks.sh
  run_check scripts/check-agent-originality.sh
  run_check scripts/check-hermes-plugin.py
  run_check scripts/check-hermes-config-rewrite.py
  run_check scripts/build-maestro-roster.py --check
  # The lookup drift check reads installed conventions from a HOME: an empty one,
  # as in CI, so the gate never depends on what this machine has installed.
  EMPTY_HOME="$(mktemp -d)"
  trap 'rmdir "$EMPTY_HOME" 2> /dev/null || true' EXIT
  NEOGO_CHECK_HOME="$EMPTY_HOME" run_check scripts/check-agent-lookup.sh
  run_check tests/test-install.sh
  run_check tests/test-agent-selection.sh
  run_check tests/test-hermes-plugin.py
  run_check tests/test_a3_discovery_lookup.py
  run_check tests/test_convention_installed_bytes.py
  run_check tests/test_t6_scope_diff.py
  run_check tests/test-artifacts.sh
  run_check tests/test-identity-reference.py
  run_check tests/test-convert-frontmatter.sh
  run_check tests/test-convert-outputs.sh
  run_check tests/test-versioning.sh
  run_check tests/test-push.sh
  run_check skills/motion-studio/tests/test_check_deps.py

  # The engine is checked when the commit touches it, and always on --gate (the
  # push path), where nothing is staged.
  local engine=quant-engine
  if [[ "$GATE_ONLY" == 1 && -d "$REPO_DIR/$engine" ]] \
    || git -C "$REPO_DIR" diff --cached --name-only | grep -q "^$engine/"; then
    command -v go > /dev/null || fail "$engine must be tested but go is not installed — install Go to run its tests"
    [[ "$(go env CGO_ENABLED)" == 1 ]] && command -v "$(go env CC)" > /dev/null \
      || fail "go test -race needs cgo and a C compiler (CGO_ENABLED=$(go env CGO_ENABLED), CC=$(go env CC)) — install gcc"
    echo "-> gate: go vet + go test -race ($engine)"
    (cd "$REPO_DIR/$engine" && go vet ./... && go test -race -count=1 ./...) || fail "$engine: go vet or go test -race failed"
  fi

  echo "gate ok"
}

release() {
  local type="$1" msg="$2" current new subject
  [[ -f "$VERSION_FILE" ]] || fail "VERSION not found at $VERSION_FILE — on a fresh history run scripts/backfill-version-tags.sh first"
  current="$(cat "$VERSION_FILE")"
  new="$(bump_version "$type" "$current")" || fail "VERSION holds '$current', expected X.Y.Z"
  git -C "$REPO_DIR" rev-parse -q --verify "refs/tags/v$new" > /dev/null \
    && fail "tag v$new already exists — VERSION ($current) is behind the tags; set it to the latest tag's version"

  echo "$new" > "$VERSION_FILE"
  subject="$(subject_prefix "$type")(v${new}): ${msg}"
  git -C "$REPO_DIR" add "$VERSION_FILE"
  git -C "$REPO_DIR" commit -q -m "$subject"

  # CHANGELOG goes into the SAME commit, before the tag, so the tag points at a
  # commit that already contains its own entry.
  "$REPO_DIR/scripts/gen-changelog.sh" > /dev/null
  git -C "$REPO_DIR" add CHANGELOG.md
  git -C "$REPO_DIR" commit -q --amend --no-edit

  git -C "$REPO_DIR" tag -a "v$new" HEAD -m "Release v$new"
  echo "Committed: $subject"
  echo "Tagged:    v$new (local; nothing pushed)"
}

GATE_ONLY=0
if [[ "${1:-}" == --gate && $# -eq 1 ]]; then GATE_ONLY=1; gate; exit 0; fi
[[ $# -eq 2 && -n "$2" ]] || usage
case "$1" in
  fix | security | debug | docs | chore | test | build | perf | feat | refactor | major) ;;
  *) echo "error: unknown type '$1'" >&2; usage ;;
esac

gate
release "$1" "$2"
