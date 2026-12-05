#!/usr/bin/env bash
#
# test-versioning.sh — regression tests for the fork's release tooling:
# scripts/commit.sh, scripts/gen-changelog.sh and scripts/backfill-version-tags.sh.
#
# Every case runs in a throwaway git repository with a bare "origin" next to it, so
# nothing here touches this repository's history, tags or network. The bare origin is
# how "commit.sh never pushes" is checked: it must still be empty at the end.
#
# Usage: ./tests/test-versioning.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACTS="$REPO_ROOT/scripts/artifacts.sh"
info="$("$ARTIFACTS" sandbox --label test-versioning --purpose "release tooling sandbox")"
IFS=$'\t' read -r ART_ID WORK ART_ROOT ART_OWNED _ _ <<< "$info"   # sandbox prints six fields
export NEOGO_ARTIFACT_ROOT="$ART_ROOT"
artifacts_cleanup() {
  "$ARTIFACTS" end "$ART_ID" >/dev/null 2>&1 || true
  "$ARTIFACTS" reap --older-than 0 --id "$ART_ID" >/dev/null 2>&1 || true
  if [[ "$ART_OWNED" == 1 ]]; then rm -rf -- "$ART_ROOT"; fi
}
trap artifacts_cleanup EXIT
failed=0
check() { if eval "$2"; then echo "  ok   $1"; else echo "  FAIL $1"; failed=1; fi; }

T="$WORK/repo"
git init -q "$T"
git init -q --bare "$WORK/origin.git"
git -C "$T" remote add origin "$WORK/origin.git"
git -C "$T" config user.name Owner
git -C "$T" config user.email owner@example.com
git -C "$T" config commit.gpgsign false
git -C "$T" config tag.gpgsign false
mkdir -p "$T/scripts"
for s in commit.sh gen-changelog.sh backfill-version-tags.sh lib-version.sh; do
  cp "$REPO_ROOT/scripts/$s" "$T/scripts/$s" 2>/dev/null
done
# commit.sh fails on a missing gate check, so the fake repo gets a passing stub
# for every check the real gate lists.
stub_checks() {
  local c
  while IFS= read -r c; do
    mkdir -p "$(dirname "$1/$c")"
    printf '#!/bin/sh\nexit 0\n' > "$1/$c"; chmod +x "$1/$c"
  done < <(sed -n 's/^ *\(NEOGO_[A-Z_]*=[^ ]* \)\{0,1\}run_check \([^ ]*\).*/\2/p' "$REPO_ROOT/scripts/commit.sh")
  # The adapter test runner is the real one (the gate cases below drive it through commit.sh),
  # with a passing hook test: it fails when hooks/ and integrations/ hold none.
  cp "$REPO_ROOT/scripts/run-adapter-tests.sh" "$1/scripts/run-adapter-tests.sh"
  mkdir -p "$1/hooks/stub"
  printf 'import test from "node:test"\ntest("stub", () => {})\n' > "$1/hooks/stub/stub.test.mjs"
}
stub_checks "$T"
first_check="$(sed -n 's/^ *\(NEOGO_[A-Z_]*=[^ ]* \)\{0,1\}run_check \([^ ]*\).*/\2/p' "$REPO_ROOT/scripts/commit.sh" | head -1)"
git -C "$T" add scripts 2>/dev/null

# commit_as <author> <subject> — one commit touching its own file.
n=0
commit_as() {
  n=$((n + 1)); echo "$n" > "$T/f$n"
  git -C "$T" add "f$n"
  git -C "$T" -c user.name="$1" -c user.email="$1@example.com" commit -qm "$2"
}
tags() { git -C "$T" tag -l 'v*' | sort -V | tr '\n' ' '; }
tag_at() { git -C "$T" rev-parse -q --verify "refs/tags/$1^{commit}"; }

echo "backfill-version-tags.sh"
commit_as upstream "feat: something from upstream"
commit_as owner "feat(a): first owner commit"; first="$(git -C "$T" rev-parse HEAD)"
commit_as upstream "fix: upstream fix in between"; upstream_sha="$(git -C "$T" rev-parse HEAD)"
commit_as owner "fix(b): a fix"
commit_as owner "perf(c): faster"
commit_as owner "feat(d): a feature"
commit_as owner "build(e): a build change"; last="$(git -C "$T" rev-parse HEAD)"

"$T/scripts/backfill-version-tags.sh" "$first" owner@example.com > "$WORK/out" 2>&1
check "backfill succeeds" '[[ $? -eq 0 ]]'
check "first owner commit is v1.0.0, then the commit.sh rule" '[[ "$(tags)" == "v1.0.0 v1.0.1 v1.0.2 v1.1.0 v1.1.1 " ]]'
check "v1.0.0 is the first owner commit" '[[ "$(tag_at v1.0.0)" == "$first" ]]'
check "v1.1.1 is the last owner commit" '[[ "$(tag_at v1.1.1)" == "$last" ]]'
check "upstream commits get no tag" '[[ -z "$(git -C "$T" tag --points-at "$upstream_sha")" ]]'
check "tags are annotated" '[[ "$(git -C "$T" cat-file -t v1.0.0)" == tag ]]'
check "VERSION ends at the last owner version" '[[ "$(cat "$T/VERSION" 2>/dev/null)" == 1.1.1 ]]'
"$T/scripts/backfill-version-tags.sh" "$first" owner@example.com > "$WORK/out" 2>&1
check "backfill is idempotent" '[[ $? -eq 0 && "$(tags)" == "v1.0.0 v1.0.1 v1.0.2 v1.1.0 v1.1.1 " ]]'
"$T/scripts/backfill-version-tags.sh" "$upstream_sha" owner@example.com > "$WORK/out" 2>&1
check "backfill refuses a first commit that is not the owner's" '[[ $? -ne 0 ]]'

echo "gen-changelog.sh"
"$T/scripts/gen-changelog.sh" > /dev/null 2>&1
check "gen-changelog succeeds" '[[ $? -eq 0 ]]'
CL="$T/CHANGELOG.md"
check "says it is generated" 'grep -q "do not edit by hand" "$CL" 2>/dev/null'
check "one entry per tagged owner commit" '[[ $(grep -c "^- " "$CL" 2>/dev/null) -eq 5 ]]'
check "newest first" '[[ "$(grep -m1 "^- " "$CL" 2>/dev/null)" == "- **v1.1.1** ("*") · \`build\` — e: a build change" ]]'
check "upstream commits stay out" '! grep -q upstream "$CL" 2>/dev/null'

echo "commit.sh"
git -C "$T" add VERSION CHANGELOG.md 2>/dev/null; git -C "$T" commit -qm "chore: baseline" 2>/dev/null
before="$(git -C "$T" rev-parse HEAD)"
echo x > "$T/g1"; git -C "$T" add g1
"$T/scripts/commit.sh" feat "add a widget" > "$WORK/out" 2>&1
check "feat commits" '[[ $? -eq 0 ]]'
subject="$(git -C "$T" log -1 --format=%s)"
check "feat bumps minor and puts the version in the subject" '[[ "$subject" == "feat(v1.2.0): add a widget" ]]'
check "VERSION is 1.2.0 in the commit" '[[ "$(git -C "$T" show HEAD:VERSION 2>/dev/null)" == 1.2.0 ]]'
check "annotated tag v1.2.0 on HEAD" '[[ "$(tag_at v1.2.0)" == "$(git -C "$T" rev-parse HEAD)" && "$(git -C "$T" cat-file -t v1.2.0)" == tag ]]'
check "CHANGELOG in the same commit lists v1.2.0" 'git -C "$T" show HEAD:CHANGELOG.md 2>/dev/null | grep -q "^- \*\*v1.2.0\*\*.*add a widget"'
check "one commit, not two" '[[ "$(git -C "$T" rev-parse HEAD~1)" == "$before" ]]'
check "no AI trailer in the message" '! git -C "$T" log -1 --format=%B | grep -qiE "co-authored-by|generated with"'

bump() { echo "$1" > "$T/g-$1"; git -C "$T" add "g-$1"; "$T/scripts/commit.sh" "$1" "$1 change" > "$WORK/out" 2>&1; git -C "$T" log -1 --format=%s; }
check "fix bumps patch" '[[ "$(bump fix)" == "fix(v1.2.1): fix change" ]]'
check "security is a patch under the fix prefix" '[[ "$(bump security)" == "fix(v1.2.2): security change" ]]'
check "docs bumps patch" '[[ "$(bump docs)" == "docs(v1.2.3): docs change" ]]'
check "perf bumps patch" '[[ "$(bump perf)" == "perf(v1.2.4): perf change" ]]'
check "build bumps patch" '[[ "$(bump build)" == "build(v1.2.5): build change" ]]'
check "refactor bumps minor" '[[ "$(bump refactor)" == "refactor(v1.3.0): refactor change" ]]'
check "major bumps major" '[[ "$(bump major)" == "major(v2.0.0): major change" ]]'

head_before="$(git -C "$T" rev-parse HEAD)"
"$T/scripts/commit.sh" nope "x" > "$WORK/out" 2>&1
check "unknown type is refused" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]]'
"$T/scripts/commit.sh" fix > "$WORK/out" 2>&1
check "missing message is refused" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]]'

printf 'if then\n' > "$T/broken.sh"; git -C "$T" add broken.sh
"$T/scripts/commit.sh" fix "broken shell" > "$WORK/out" 2>&1
check "gate failure blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]]'
check "gate failure leaves VERSION and tags alone" '[[ "$(cat "$T/VERSION")" == 2.0.0 && -z "$(git -C "$T" tag -l v2.0.1)" ]]'
# Gate = CI: the workflow's "Shell syntax" step must check the same files as the gate,
# so the broken .sh outside scripts/ fails it too (run under the shell Actions uses).
ci_syntax="$(sed -n '/name: Shell syntax/,/^ *- /{/^ *run: |/,/^ *$/p}' "$REPO_ROOT/.github/workflows/test-install.yml" | sed '1d;s/^ *//')"
(cd "$T" && bash --noprofile --norc -eo pipefail -c "$ci_syntax") > "$WORK/out" 2>&1
check "the CI shell-syntax step fails on a broken .sh outside scripts/" '[[ $? -ne 0 && -n "$ci_syntax" ]]'

git -C "$T" rm -q --cached broken.sh; rm "$T/broken.sh"

# A check that was moved or deleted must fail the gate, never empty it in silence.
mv "$T/$first_check" "$WORK/stub"
echo y > "$T/g-missing"; git -C "$T" add g-missing
"$T/scripts/commit.sh" fix "missing check" > "$WORK/out" 2>&1
check "a missing gate check blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]]'
check "the error names the missing check" 'grep -q "$first_check" "$WORK/out" && grep -q "not found" "$WORK/out"'
mv "$WORK/stub" "$T/$first_check"; chmod -x "$T/$first_check"
"$T/scripts/commit.sh" fix "check not executable" > "$WORK/out" 2>&1
check "a non-executable gate check blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]] && grep -q "chmod +x" "$WORK/out"'
chmod +x "$T/$first_check"
mv "$T/hooks" "$WORK/hooks"
"$T/scripts/commit.sh" fix "no hook tests" > "$WORK/out" 2>&1
check "no hooks/*/*.test.mjs blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]] && grep -q "no hooks/" "$WORK/out"'
printf 'import test from "node:test"\ntest("broken", () => { throw new Error("x") })\n' > "$WORK/hooks/stub/stub.test.mjs"; mv "$WORK/hooks" "$T/hooks"
"$T/scripts/commit.sh" fix "failing hook test" > "$WORK/out" 2>&1
check "a failing hook test blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]] && grep -q "stub.test.mjs failed" "$WORK/out"'
printf 'import test from "node:test"\ntest("stub", () => {})\n' > "$T/hooks/stub/stub.test.mjs"
mkdir -p "$T/integrations/stub"
printf 'import test from "node:test"\ntest("broken", () => { throw new Error("x") })\n' > "$T/integrations/stub/stub.test.mjs"
"$T/scripts/commit.sh" fix "failing integration test" > "$WORK/out" 2>&1
check "a failing integrations/*/*.test.mjs blocks the commit" '[[ $? -ne 0 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]] && grep -q "integrations/stub/stub.test.mjs failed" "$WORK/out"'
rm -rf "$T/integrations"
printf 'import test from "node:test"\ntest("stub", () => {})\n' > "$T/hooks/stub/stub.test.mjs"
git -C "$T" rm -q --cached g-missing; rm "$T/g-missing"
if command -v go > /dev/null; then
  # A committed engine with a data race: --gate stages nothing, so this only
  # fails if --gate tests the engine anyway and with -race.
  E="$T/quant-engine"; mkdir -p "$E"
  printf 'module racy\n\ngo 1.21\n' > "$E/go.mod"
  printf 'package racy\n\nimport "testing"\n\nfunc TestRace(t *testing.T) {\n\tx, done := 0, make(chan bool)\n\tgo func() { x++; done <- true }()\n\tx++\n\t<-done\n\t_ = x\n}\n' > "$E/racy_test.go"
  git -C "$T" add quant-engine; git -C "$T" commit -qm "chore: racy engine"
  "$T/scripts/commit.sh" --gate > "$WORK/out" 2>&1
  check "--gate tests the engine with -race even with nothing staged" '[[ $? -ne 0 ]] && grep -q "DATA RACE" "$WORK/out"'
else
  echo "  skip --gate engine check (go not installed)"
fi

echo "task codes in the message"
# Rule table (task_code_in_message in lib-version.sh): deny|<message>|<expected code> or allow|<message>.
. "$T/scripts/lib-version.sh"
while IFS='|' read -r verdict msg want; do
  [[ -n "$verdict" ]] || continue
  got="$(task_code_in_message "$msg")" && rc=0 || rc=1
  if [[ "$verdict" == deny ]]; then
    check "deny  '$msg' -> $want" '[[ $rc -eq 0 && "$got" == "$want" ]]'
  else
    check "allow '$msg'" '[[ $rc -eq 1 ]]'
  fi
done <<'CASES'
deny|policy fix T11|T11
deny|neogo-artifacts T15fix-b: no grep noise|T15fix-b
deny|adapter T11f and T11e|T11f
deny|split T10b-1 out|T10b-1
deny|an adapter (T15)|T15
deny|cut wait (QA-T11 B1)|QA-T11
deny|close task 12|task 12
deny|close Task #12|Task #12
deny|fecha tarefa 3|tarefa 3
deny|(T11 QA round 2)|QA round 2
deny|second QA round 2 fixes|QA round 2
deny|ledger item L2|L2
deny|finding R1 closed|R1
deny|decision D6|D6
deny|IFS rule (B-e1)|B-e1
deny|feedback M-fb1 applied|M-fb1
deny|adapter (R1a/R1b)|R1a
deny|kills mutation B1d|B1d
deny|owner decision O1-A|O1-A
deny|manages what it opened (FR-P8/FR-P6)|FR-P8
deny|ends with R4.|R4
deny|step N9 of the plan|N9
deny|T1 timer|T1
deny|V5: T33.1 speech model|T33.1
deny|T34.3 t2 fix|T34.3
deny|lowercase t11 slipped in|t11
deny|neogo-artifacts t15fix-b|t15fix-b
deny|item T-11 done|T-11
deny|policy.T11.done path|T11
deny|T11_fix branch|T11
deny|AGENCY_T1 env var|T1
deny|close Task: 12|Task: 12
deny|close task-12|task-12
deny|after QA-round-2|QA-round-2
deny|canais fatia 4|fatia 4
deny|story 030.7 closed|story 030
deny|after QA rev.9|rev.9
deny|after QA rev2|rev2
deny|QA rodada 2|rodada 2
deny|meets requirement FR-05|FR-05
deny|bare L1 is still a code|L1
allow|hash with SHA-256 and read UTF-8
allow|IPv4 and IPv6 only
allow|bump to v2.58.1 and V2.58.1
allow|H.264 and H264 to VP9, MP4 out
allow|rc 3 on a usage error, exit 2
allow|upload to S3 from EC2
allow|builds on an M2 chip and M3 Max
allow|x86_64 and arm64 binaries, t3.micro
allow|new --dry-run and --no-color flags
allow|OpenCode V2 adapter for NeoGoApp V5
allow|1 H1 + 5 sections, H2 to H6
allow|K8s, I18n, L10n and A11y helpers
allow|GA4, SS3, B2B, P2P and E2E stay
allow|D3 charts and Neo4j queries
allow|GO-2026-6278 fixed
allow|S3.bucket, TLS1.3 and ES2022
allow|T-shirt sizes
allow|F5 keeps the saved login
allow|Cloudflare R2 and D1 bindings
allow|P95 latency, P0 and P1 bugs
allow|C99, C11 and X11 builds
allow|fewer L1 cache and L2 cache misses
allow|runs on an M2 Mac
allow|git rev-parse and prev 3 rows
allow|round-trip fees per task
CASES

head_before="$(git -C "$T" rev-parse HEAD)"
echo t > "$T/g-taskcode"; git -C "$T" add g-taskcode
"$T/scripts/commit.sh" fix "policy reads the command (T11 QA)" > "$WORK/out" 2>&1
check "a task code in the message blocks the commit" '[[ $? -eq 1 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]]'
check "the error names the code found" 'grep -q "task code: '"'"'T11'"'"'" "$WORK/out"'
check "it is refused before the gate runs" '! grep -q -- "-> gate" "$WORK/out"'
check "the refusal leaves VERSION and tags alone" '[[ "$(cat "$T/VERSION")" == 2.0.0 && -z "$(git -C "$T" tag -l v2.0.1)" ]]'
"$T/scripts/commit.sh" fix "$(printf 'a clean title\n\nbody says finding R1a')" > "$WORK/out" 2>&1
check "a task code in the body blocks the commit too" '[[ $? -eq 1 && "$(git -C "$T" rev-parse HEAD)" == "$head_before" ]] && grep -q "R1a" "$WORK/out"'
git -C "$T" rm -q --cached g-taskcode; rm "$T/g-taskcode"

check "nothing was pushed" '[[ -z "$(git -C "$WORK/origin.git" for-each-ref)" ]]'

if (( failed )); then echo "test-versioning: FAILED"; exit 1; fi
echo "test-versioning: all passed"
