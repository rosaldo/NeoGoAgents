#!/usr/bin/env bash
#
# run-adapter-tests.sh — runs the tests of every harness adapter, found by glob: node for
# hooks/*/*.test.mjs and integrations/*/*.test.mjs, Python (uvx, with pyyaml) for hooks/*/*_test.py,
# bash for hooks/*/*.test.sh. A new adapter's tests join the gate and CI with no list to update.
# Every file runs, all at once; each failure is shown, then the run fails.
#
# Usage: scripts/run-adapter-tests.sh [ROOT]     (ROOT: a checkout; default this repo)
# Exit codes: 0 every test passed · 1 a test failed, none was found, or node/uvx is missing
set -o pipefail   # no -u: bash 3.2 (macOS) treats an empty array as unset

root="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
command -v node > /dev/null || { echo "error: node not found — install Node.js to run the adapter tests" >&2; exit 1; }
shopt -s nullglob
tests=("$root"/hooks/*/*.test.mjs "$root"/integrations/*/*.test.mjs "$root"/hooks/*/*_test.py "$root"/hooks/*/*.test.sh)
if [[ ${#tests[@]} -eq 0 ]]; then
  echo "error: no hooks/*/*.test.mjs, integrations/*/*.test.mjs, hooks/*/*_test.py or hooks/*/*.test.sh under $root — restore them" >&2
  exit 1
fi
for t in "${tests[@]}"; do
  [[ "$t" == *_test.py ]] || continue
  command -v uvx > /dev/null || { echo "error: uvx not found — install uv to run ${t#"$root"/}" >&2; exit 1; }
  break
done

# run_one <file> — the runner each kind needs; a Python test runs as a module from its own directory.
run_one() {
  case "$1" in
    *.test.mjs) node --test "$1" ;;
    *_test.py) cd "$(dirname "$1")" && uvx --with pyyaml python -m unittest "$(basename "$1" .py)" ;;
    *.test.sh) bash "$1" ;;
  esac
}
# Every file runs at once (one node per file, each in the background): run one after
# another, the files add up to minutes and this script would set the gate's floor.
out_dir="$(mktemp -d "${TMPDIR:-/tmp}/adapter-tests.XXXXXX")" || { echo "error: cannot create a scratch directory — check TMPDIR" >&2; exit 1; }
trap 'wait; rm -rf -- "$out_dir"' EXIT
pids=()
for i in "${!tests[@]}"; do
  run_one "${tests[$i]}" > "$out_dir/$i" 2>&1 < /dev/null &
  pids+=("$!")
done
failed=0
for i in "${!tests[@]}"; do
  t="${tests[$i]}"
  echo "-> ${t#"$root"/}"
  if ! wait "${pids[$i]}"; then
    cat "$out_dir/$i"
    echo "error: ${t#"$root"/} failed" >&2
    failed=$((failed + 1))
  fi
done
if [[ $failed -ne 0 ]]; then
  echo "error: $failed of ${#tests[@]} adapter test file(s) failed — fix them, then rerun" >&2
  exit 1
fi
echo "adapter tests ok (${#tests[@]} files)"
