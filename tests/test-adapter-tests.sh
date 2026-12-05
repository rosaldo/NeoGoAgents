#!/usr/bin/env bash
#
# test-adapter-tests.sh — canary for scripts/run-adapter-tests.sh: a deliberately broken adapter
# test (node under hooks/ or integrations/, Python or shell under hooks/) fails the run, a passing
# tree passes, an empty one fails.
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
py_pass=$'import unittest\n\nclass T(unittest.TestCase):\n    def test_ok(self):\n        import yaml  # the runner provides pyyaml\n'
py_broke=$'import unittest\n\nclass T(unittest.TestCase):\n    def test_broken(self):\n        self.assertEqual(1, 2)\n'

mkdir -p "$work/good/hooks/a" "$work/good/integrations/b"
printf '%s\n' "$pass" > "$work/good/hooks/a/x.test.mjs"
printf '%s\n' "$pass" > "$work/good/integrations/b/y.test.mjs"
printf '%s' "$py_pass" > "$work/good/hooks/a/x_test.py"
printf '#!/usr/bin/env bash\nexit 0\n' > "$work/good/hooks/a/x.test.sh"
out="$("$RUN" "$work/good" 2>&1)"; rc=$?
check 'a tree of passing hooks/ and integrations/ tests passes, every kind run' "$([[ $rc -eq 0 && "$out" == *'integrations/b/y.test.mjs'* && "$out" == *'hooks/a/x_test.py'* && "$out" == *'hooks/a/x.test.sh'* && "$out" == *'(4 files)'* ]] && echo 1 || echo 0)"

# Python and shell hook tests: a broken one fails the run and is named.
for kind in z_test.py z.test.sh; do
  cp -R "$work/good" "$work/bad-$kind"
  if [[ "$kind" == *.py ]]; then printf '%s' "$py_broke"; else printf '#!/usr/bin/env bash\necho broken; exit 1\n'; fi \
    > "$work/bad-$kind/hooks/a/$kind"
  out="$("$RUN" "$work/bad-$kind" 2>&1)"; rc=$?
  check "a broken hooks/*/$kind fails the run and is named" "$([[ $rc -ne 0 && "$out" == *"hooks/a/$kind failed"* ]] && echo 1 || echo 0)"
done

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
echo "PASS: adapter test runner (6 cases)"
