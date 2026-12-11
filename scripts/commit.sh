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
# The message must not carry a task or finding code (T11, R1a, B-e1, "task 12"): see
# task_code_in_message in lib-version.sh. It is refused before the gate runs.
#
# Exit codes: 0 committed and tagged · 1 task code in the message, gate or git failure · 2 usage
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

# The checks run in parallel, each in a box of its own (fresh HOME and TMPDIR, XDG_*
# unset so they default under that HOME), so no check sees another's files, the real
# HOME, or what this machine has configured. Only the package caches are shared
# (resolved before HOME moves) so nothing is downloaded or compiled again per check.
# PYTHONDONTWRITEBYTECODE: no check may drop a __pycache__/ into the checkout while
# another (test-install) compares the checkout before and after an install.
# NEOGO_ARTIFACT_ROOT/NEOGO_ART_ID are unset too: a gate run inside a live session must
# not point a check at that session's artifact registry.
GATE_TMP=''
GATE_JOBS=()
gate_setup() {
  GATE_TMP="$(mktemp -d)" || fail "cannot create the gate's scratch directory — check TMPDIR (${TMPDIR:-/tmp})"
  # A gate that stops early (a missing check) first waits for the jobs it started.
  trap 'wait; chmod -R u+w "$GATE_TMP" 2> /dev/null; rm -rf "$GATE_TMP"' EXIT
  trap 'gate_abort 130' INT
  trap 'gate_abort 143' TERM
  if command -v uv > /dev/null; then
    export UV_CACHE_DIR="${UV_CACHE_DIR:-$(uv cache dir 2> /dev/null)}"
    export UV_PYTHON_INSTALL_DIR="${UV_PYTHON_INSTALL_DIR:-$(uv python dir 2> /dev/null)}"
  fi
  if command -v go > /dev/null; then
    export GOCACHE GOMODCACHE GOPATH
    GOCACHE="$(go env GOCACHE)" GOMODCACHE="$(go env GOMODCACHE)" GOPATH="$(go env GOPATH)"
  fi
}

# gate_abort <rc> — Ctrl-C/TERM: stops every job's process group (the check and all it
# started) and exits non-zero without naming any check as failed (none was judged).
# A check's own cleanup (an EXIT trap) gets up to 15 s to finish; then its group is killed,
# so nothing of the gate keeps running and nothing writes into the scratch being removed.
gate_abort() {
  trap - INT TERM
  local job pgids=() i
  for job in ${GATE_JOBS[@]+"${GATE_JOBS[@]}"}; do pgids+=("${job%%:*}"); done
  echo "gate interrupted — stopping the checks; nothing was committed, run it again to finish" >&2
  if [[ ${#pgids[@]} -gt 0 ]]; then
    for i in "${pgids[@]}"; do kill -TERM -- "-$i" 2> /dev/null || true; done
    wait 2> /dev/null || true
    for ((i = 0; i < 75; i++)); do
      pgrep -g "$(IFS=,; echo "${pgids[*]}")" > /dev/null || break
      sleep 0.2
    done
    for i in "${pgids[@]}"; do kill -KILL -- "-$i" 2> /dev/null || true; done
  fi
  exit "$1"
}

# gate_job <label> <cmd...> — starts <cmd> in the background in its own box; gate_wait collects it.
gate_job() {
  local label="$1" box
  shift
  box="$(mktemp -d "$GATE_TMP/job.XXXXXX")" && mkdir "$box/home" "$box/tmp" \
    || fail "cannot create a scratch box for $label under $GATE_TMP"
  echo "-> gate: $label"
  # set -m: the job gets its own process group (gate_abort kills it whole) and does not
  # inherit the SIGINT-ignored state of background jobs of a non-interactive shell.
  # stdin is /dev/null, as bash gives background jobs without job control: a job that
  # read the terminal would be stopped (SIGTTIN) and hang the gate.
  set -m
  (
    SECONDS=0 rc=0
    env -u XDG_CONFIG_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME -u XDG_CACHE_HOME -u XDG_RUNTIME_DIR \
      -u NEOGO_ARTIFACT_ROOT -u NEOGO_ART_ID HOME="$box/home" TMPDIR="$box/tmp" PYTHONDONTWRITEBYTECODE=1 "$@" > "$box/out" 2>&1 || rc=$?
    echo "$SECONDS" > "$box/secs"
    exit "$rc"
  ) < /dev/null &
  GATE_JOBS+=("$!:$box:$label")
  set +m
}

# gate_wait — waits for every started job, in start order; prints the output of each
# failed one and fails the gate if any failed (all are waited for: no orphan keeps running).
gate_wait() {
  local job pid box label failed=()
  for job in ${GATE_JOBS[@]+"${GATE_JOBS[@]}"}; do
    pid="${job%%:*}" box="${job#*:}" label="${box#*:}" box="${box%%:*}"
    if wait "$pid"; then
      echo "   ok $label ($(cat "$box/secs")s)"
    else
      cat "$box/out"
      echo "   FAILED $label ($(cat "$box/secs" 2> /dev/null || echo '?')s)"
      failed+=("$label")
    fi
  done
  GATE_JOBS=()
  [[ ${#failed[@]} -eq 0 ]] || fail "${failed[*]} failed — fix it, then commit again"
}

# run_check <path> — starts a repo check (path relative to the repo root) as a gate job;
# on failure gate_wait shows its output and stops.
# A missing or non-executable check FAILS the gate: a moved or deleted check must
# never empty the gate in silence.
run_check() {
  local name="$1" script="$REPO_DIR/$1"
  shift
  [[ -f "$script" ]] || fail "gate check $name not found — restore it, or update its run_check line in scripts/commit.sh"
  [[ -x "$script" ]] || fail "gate check $name is not executable — run: chmod +x $name"
  gate_job "$name${*+ $*}" "$script" "$@"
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

  # The engine is checked when the commit touches it, and always on --gate (the
  # push path), where nothing is staged. Its preconditions are checked before any
  # job starts, and it starts first: it is the longest job.
  local engine=skills/quant-engine
  gate_setup
  if [[ "$GATE_ONLY" == 1 ]] || grep -q "^$engine/" < <(git -C "$REPO_DIR" diff --cached --name-only); then
    # A moved or deleted engine must fail --gate, never drop the Go tests in silence.
    [[ -f "$REPO_DIR/$engine/go.mod" ]] \
      || fail "the Go engine is not at $engine/ (no go.mod) — restore it, or update engine= in scripts/commit.sh"
    command -v go > /dev/null || fail "$engine must be tested but go is not installed — install Go to run its tests"
    [[ "$(go env CGO_ENABLED)" == 1 ]] && command -v "$(go env CC)" > /dev/null \
      || fail "go test -race needs cgo and a C compiler (CGO_ENABLED=$(go env CGO_ENABLED), CC=$(go env CC)) — install gcc"
    gate_job "go vet + go test -race ($engine)" \
      sh -c 'cd "$1" && go vet ./... && go test -race -count=1 ./...' sh "$REPO_DIR/$engine"
  fi

  # The harness adapters' tests (node --test), found by glob under hooks/ and adapters/;
  # none found fails the gate, like a missing check. CI runs the same script.
  run_check scripts/run-adapter-tests.sh
  run_check tests/test-adapter-tests.sh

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
  run_check scripts/sync-checkpoint-protocol.py --check
  # The lookup drift check reads installed conventions from a HOME: an empty one,
  # as in CI, so the gate never depends on what this machine has installed.
  EMPTY_HOME="$GATE_TMP/empty-home"
  mkdir "$EMPTY_HOME" || fail "cannot create $EMPTY_HOME"
  NEOGO_CHECK_HOME="$EMPTY_HOME" run_check scripts/check-agent-lookup.sh
  run_check tests/test-install.sh --part 1/5
  run_check tests/test-install.sh --part 2/5
  run_check tests/test-install.sh --part 3/5
  run_check tests/test-install.sh --part 4/5
  run_check tests/test-install.sh --part 5/5
  run_check tests/test-agent-selection.sh
  run_check tests/test-hermes-plugin.py
  run_check tests/test_a3_discovery_lookup.py
  run_check tests/test_convention_installed_bytes.py
  run_check tests/test_t6_scope_diff.py
  run_check tests/test-artifacts.sh
  run_check tests/test-no-pipe-into-grep-q.sh
  run_check tests/test-identity-reference.py
  run_check tests/test-convert-frontmatter.sh
  run_check tests/test-convert-outputs.sh
  run_check tests/test-versioning.sh
  run_check tests/test-push.sh
  run_check tests/skills/motion-studio/test_check_deps.py
  run_check tests/skills/neogo-update/test_ledger.py
  run_check tests/skills/neogo-update/test_detect.py
  run_check tests/skills/neogo-update/test_gate.py
  run_check tests/skills/neogo-update/test_check_proposal.py
  run_check tests/skills/neogo-update/test_skill_md.py
  run_check tests/skills/neogo-update/test_round.py
  run_check tests/skills/reverse-api/test_redact_har.py

  gate_wait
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

# Before the gate and the bump: a refused message costs no gate run and never becomes a version.
if code="$(task_code_in_message "$2")"; then
  fail "the message carries a task code: '$code' — a commit links to its work only by type, title and description; describe the change instead (if '$code' is a real technical name, add it to TASK_CODE_ALLOW in scripts/lib-version.sh)"
fi

gate
release "$1" "$2"
