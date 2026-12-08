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

# 1. The race is real: `yes` never stops writing, so it is always killed by SIGPIPE
#    once grep -q has matched and exited — deterministic, no timing involved.
rc=0
( set -o pipefail; yes | grep -q y ) || rc=$?
[[ $rc -eq 141 ]] || { echo "FAIL expected SIGPIPE (141) from a pipe into grep -q, got $rc"; exit 1; }

# 2. No git-tracked shell script that sets pipefail pipes any producer into grep -q.
#    (A file without pipefail ignores the producer's status, so it is safe.)
#    Shell scripts = *.sh plus extensionless files with a bash/sh shebang.
is_shell() {
  [[ "$1" == *.sh ]] && return 0
  [[ "$(basename "$1")" != *.* ]] && head -1 "$1" 2> /dev/null | grep -qE '^#!.*[/ ](ba)?sh([[:space:]]|$)'
}
# Joins a line ending in `|` (or `\`) with the next, so a pipe split across lines is
# seen whole; prints "<first line number>:<joined text>".
joined() {
  awk '{ if (buf == "") start = FNR; buf = buf $0 " "
         if ($0 ~ /(\||\\)[[:space:]]*$/) next
         print start ":" buf; buf = "" }
       END { if (buf != "") print start ":" buf }' "$1"
}
# `|` or `|&` (not `||`), optional `command`, grep/egrep/fgrep, any separate flags, a quiet flag.
PIPE_INTO_GREP_Q='(^|[^|])\|&?[[:space:]]*(command[[:space:]]+)?[ef]?grep([[:space:]]+-[A-Za-z]+)*[[:space:]]+(-[A-Za-z]*q|--quiet)'
files=()
while IFS= read -r f; do
  [[ -f "$f" && "$f" != tests/test-no-pipe-into-grep-q.sh ]] && is_shell "$f" && files+=("$f")
done < <(git ls-files)

# 3. The detector itself: each racy form is caught, each safe form is not.
probe="$(mktemp)"; trap 'rm -f "$probe"' EXIT
detects() { printf '%s
' "$1" > "$probe"; joined "$probe" | grep -qE "$PIPE_INTO_GREP_Q"; }
for racy in 'x | grep -q y' 'x |grep -qE y' 'x | grep -E -q y' 'x | grep -i -Fxq y' 'x | grep --quiet y'   'x | egrep -q y' 'x | fgrep -q y' 'x | command grep -q y' 'x |& grep -q y' $'x |
  grep -q y' $'x \
  | grep -q y'; do
  detects "$racy" || { echo "FAIL the detector misses: $racy"; exit 1; }
done
for safe in 'x || grep -q y' 'grep -q y <<< "$x"' 'grep -q y < <(x)' 'x | grep y' 'x | grep -c y'; do
  ! detects "$safe" || { echo "FAIL the detector flags a safe form: $safe"; exit 1; }
done
hits=""
for f in "${files[@]}"; do
  grep -q 'pipefail' "$f" || continue
  h="$(joined "$f" | grep -E "$PIPE_INTO_GREP_Q" || true)"
  [[ -z "$h" ]] || hits+="$(sed "s|^|$f:|" <<< "$h")"$'\n'
done
if [[ -n "$hits" ]]; then
  echo "FAIL output piped into grep -q under pipefail (SIGPIPE race); use grep -q ... <<< \"\$x\" or < <(cmd):"
  printf '%s' "$hits"
  exit 1
fi
echo "PASSED: no output piped into grep -q under pipefail in ${#files[@]} tracked shell scripts."
