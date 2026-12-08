#!/usr/bin/env bash
#
# test-no-pipe-into-grep-q.sh — forbid `echo|printf ... | grep -q` in scripts/ and tests/.
#
# Why: bash writes a multi-line echo/printf one line per write(). `grep -q` exits on
# its first match, so a later write hits a closed pipe, the writer dies of SIGPIPE
# (141) and, under `set -o pipefail`, the whole test reads as "no match". It only
# happens when the scheduler lets grep exit between two writes, i.e. under load —
# this is what made check-divisions.sh report "division 'security' ... is missing
# \"label\"" once in a parallel gate. Use a here-string instead: grep -q ... <<< "$x".

set -euo pipefail
cd "$(dirname "$0")/.."

# 1. The race is real: the writer is killed by SIGPIPE once grep -q has exited.
rc=0
( set -o pipefail; { echo 'match'; sleep 0.2; echo 'late line'; } | grep -q match ) || rc=$?
[[ $rc -eq 141 ]] || { echo "FAIL expected SIGPIPE (141) from a pipe into grep -q, got $rc"; exit 1; }

# 2. No script feeds echo/printf into grep -q through a pipe.
hits="$(grep -rnE '(^|[;&|(]|then|do|if|!)[[:space:]]*(echo|printf)[^|]*\|[[:space:]]*grep[[:space:]]+(-[A-Za-z]*q|--quiet)' \
  --include='*.sh' scripts tests | grep -v '^tests/test-no-pipe-into-grep-q.sh:' || true)"
if [[ -n "$hits" ]]; then
  echo "FAIL echo/printf piped into grep -q (SIGPIPE race under pipefail); use a here-string:"
  echo "$hits"
  exit 1
fi
echo "PASSED: no echo/printf piped into grep -q in scripts/ or tests/."
