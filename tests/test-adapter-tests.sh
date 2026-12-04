#!/usr/bin/env bash
#
# test-adapter-tests.sh — canary for scripts/run-adapter-tests.sh: a deliberately broken adapter
# test (under hooks/ or integrations/) fails the run, a passing tree passes, an empty one fails.
# Runs on fake trees under $TMPDIR; never touches the checkout.
set -o pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN="$REPO_ROOT/scripts/run-adapter-tests.sh"
failed=0
ok() { printf '  ok   %s\n' "$1"; }
fail() { printf '  FAIL %s\n' "$1"; failed=$((failed + 1)); }
check() { if [[ "$2" == 1 ]]; then ok "$1"; else fail "$1"; fi; }

command -v node > /dev/null || { echo "skip: node not found"; exit 0; }
work="$(mktemp -d "${TMPDIR:-/tmp}/adapter-tests.XXXXXX")" || exit 1
trap 'rm -rf -- "$work"' EXIT
pass='import test from "node:test"; test("ok", () => {})'
broke='import test from "node:test"; import assert from "node:assert"; test("broken on purpose", () => assert.equal(1, 2))'

mkdir -p "$work/good/hooks/a" "$work/good/integrations/b"
printf '%s\n' "$pass" > "$work/good/hooks/a/x.test.mjs"
printf '%s\n' "$pass" > "$work/good/integrations/b/y.test.mjs"
out="$("$RUN" "$work/good" 2>&1)"; rc=$?
check 'a tree of passing hooks/ and integrations/ tests passes' "$([[ $rc -eq 0 && "$out" == *'integrations/b/y.test.mjs'* ]] && echo 1 || echo 0)"

for dir in hooks integrations; do
  cp -R "$work/good" "$work/bad-$dir"
  mkdir -p "$work/bad-$dir/$dir/a"
  printf '%s\n' "$broke" > "$work/bad-$dir/$dir/a/z.test.mjs"
  out="$("$RUN" "$work/bad-$dir" 2>&1)"; rc=$?
  check "a broken $dir/*/*.test.mjs fails the run and is named" "$([[ $rc -ne 0 && "$out" == *"$dir/a/z.test.mjs failed"* ]] && echo 1 || echo 0)"
done

mkdir -p "$work/empty"
"$RUN" "$work/empty" > /dev/null 2>&1; rc=$?
check 'a tree with no adapter test fails (a moved test never empties the gate)' "$([[ $rc -ne 0 ]] && echo 1 || echo 0)"

[[ $failed -eq 0 ]] || { printf 'FAIL: %s case(s) failed\n' "$failed" >&2; exit 1; }
echo "PASS: adapter test runner (4 cases)"
