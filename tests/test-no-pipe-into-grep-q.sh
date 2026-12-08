#!/usr/bin/env bash
#
# test-no-pipe-into-grep-q.sh — forbid piping any output into `grep -q` in tracked *.sh under pipefail.
#
# Why: bash writes a multi-line echo/printf one line per write(). `grep -q` exits on
# its first match, so a later write hits a closed pipe, the writer dies of SIGPIPE
# (141) and, under `set -o pipefail`, the whole test reads as "no match". It only
# happens when the scheduler lets grep exit between two writes, i.e. under load —
# this is what made check-divisions.sh report "division 'security' ... is missing
# \"label\"" once in a parallel gate. Use a here-string or process substitution instead.

set -euo pipefail
cd "$(dirname "$0")/.."

# 1. The race is real: the writer is killed by SIGPIPE once grep -q has exited.
rc=0
( set -o pipefail; { echo 'match'; sleep 0.2; echo 'late line'; } | grep -q match ) || rc=$?
[[ $rc -eq 141 ]] || { echo "FAIL expected SIGPIPE (141) from a pipe into grep -q, got $rc"; exit 1; }

# 2. No git-tracked shell script that sets pipefail pipes any producer into grep -q.
#    (A file without pipefail ignores the producer's status, so it is safe.)
mapfile -t files < <(git ls-files -- '*.sh' | grep -vx 'tests/test-no-pipe-into-grep-q.sh')
hits=""
for f in "${files[@]}"; do
  grep -q 'pipefail' "$f" || continue
  h="$(grep -nE '(^|[^|])\|[[:space:]]*grep[[:space:]]+(-[A-Za-z]*q|--quiet)' "$f" || true)"
  [[ -z "$h" ]] || hits+="$(sed "s|^|$f:|" <<< "$h")"$'\n'
done
if [[ -n "$hits" ]]; then
  echo "FAIL output piped into grep -q under pipefail (SIGPIPE race); use grep -q ... <<< \"\$x\" or < <(cmd):"
  printf '%s' "$hits"
  exit 1
fi
echo "PASSED: no output piped into grep -q under pipefail in ${#files[@]} tracked shell scripts."
