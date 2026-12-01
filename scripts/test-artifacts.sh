#!/usr/bin/env bash
#
# test-artifacts.sh — deterministic regression tests for scripts/artifacts.sh.
#
# Every case runs in a managed sandbox (NEOGO_ARTIFACT_ROOT). Standalone runs
# bootstrap an ephemeral root with mktemp -d; gate runs inherit the root set by
# the caller. Nothing is written to the real HOME; no Python is used.
#
# Usage: ./scripts/test-artifacts.sh
# Exit: 0 all cases pass, 1 otherwise.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
A="$SCRIPT_DIR/artifacts.sh"
passed=0
failed=0

pass() { printf '  ok   %s\n' "$1"; passed=$(( passed + 1 )); }
fail() { printf '  FAIL %s\n' "$1"; failed=$(( failed + 1 )); }
assert() { if [[ "$2" == 1 ]]; then pass "$1"; else fail "$1"; fi; }

info="$("$A" sandbox --label test-artifacts --purpose "artifact policy sandbox")"
IFS=$'\t' read -r MAIN_ID ROOT ROOT_PATH OWNED <<< "$info"
export NEOGO_ARTIFACT_ROOT="$ROOT_PATH"
cleanup() {
  "$A" end "$MAIN_ID" >/dev/null 2>&1 || true
  "$A" protect "$MAIN_ID" --ttl 0 >/dev/null 2>&1 || true
  "$A" reap --older-than 0 --id "$MAIN_ID" >/dev/null 2>&1 || true
  if [[ "$OWNED" == 1 ]]; then rm -rf -- "$ROOT_PATH"; fi
}
trap cleanup EXIT

echo "artifacts.sh"

for sub in cache scratch sandbox evidence; do
  if [[ -d "$ROOT_PATH" ]]; then pass "init: root exists ($ROOT_PATH)"; else fail "init: root exists"; fi
  break
done

# begin / end / reap ---------------------------------------------------------
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'lifecycle case' --ttl 3600)"
id="${line%%$'\t'*}"; path="${line#*$'\t'}"
assert 'begin registers a directory inside the root' "$([[ -d "$path" && "$path" == "$ROOT_PATH/"* && "$path" == *"/scratch/"* ]] && echo 1 || echo 0)"
assert 'begin appears as active in status' "$("$A" status | awk -F '\t' -v i="$id" '$1 == i && $9 == "active" { print 1 }' | grep -q 1 && echo 1 || echo 0)"
"$A" end "$id" > /dev/null
assert 'end marks the entry ended' "$("$A" status | awk -F '\t' -v i="$id" '$1 == i && $9 == "ended" { print 1 }' | grep -q 1 && echo 1 || echo 0)"
out="$("$A" reap --older-than 0 --id "$id" 2>&1)"
assert 'reap removes an ended entry' "$([[ ! -e "$path" && "$out" == 'reaped 1' ]] && echo 1 || echo 0)"

# TTL expiry ----------------------------------------------------------------
line="$("$A" begin --kind cache --owner test-artifacts --purpose 'expired ttl' --ttl 0)"
ttl_id="${line%%$'\t'*}"; ttl_path="${line#*$'\t'}"
"$A" reap > /dev/null
assert 'reap removes an active entry whose TTL elapsed' "$([[ ! -e "$ttl_path" ]] && echo 1 || echo 0)"

# protect -------------------------------------------------------------------
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'protected case' --ttl 3600)"
p_id="${line%%$'\t'*}"; p_path="${line#*$'\t'}"
"$A" protect "$p_id" --ttl 3600 > /dev/null
"$A" reap --older-than 0 --id "$p_id" > /dev/null
assert 'protect keeps an otherwise-eligible entry' "$([[ -d "$p_path" ]] && echo 1 || echo 0)"
"$A" protect "$p_id" --ttl 0 > /dev/null
"$A" reap --older-than 0 --id "$p_id" > /dev/null
assert 'protection expires and allows reaping' "$([[ ! -e "$p_path" ]] && echo 1 || echo 0)"

# promote -------------------------------------------------------------------
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'promotion case' --ttl 3600)"
pr_id="${line%%$'\t'*}"; pr_path="${line#*$'\t'}"
printf 'ok\n' > "$pr_path/run.log"
mkdir -p "$pr_path/logs"; printf 'detail\n' > "$pr_path/logs/detail.log"
printf 'drop\n' > "$pr_path/data.txt"
pout="$("$A" promote "$pr_id" --to evidence --keep logs-only)"
ev_path="${pout#*$'\t'}"
assert 'promote moves the entry to evidence/' "$([[ "$ev_path" == "$ROOT_PATH/evidence/$pr_id" && ! -e "$pr_path" ]] && echo 1 || echo 0)"
assert 'logs-only keeps logs' "$([[ -f "$ev_path/run.log" && -f "$ev_path/logs/detail.log" ]] && echo 1 || echo 0)"
assert 'logs-only drops other files' "$([[ ! -e "$ev_path/data.txt" ]] && echo 1 || echo 0)"
assert 'promoted entry is protected evidence' "$("$A" status | awk -F '\t' -v i="$pr_id" '$1 == i && $2 == "evidence" && $8 == 1 && $9 == "promoted" { print 1 }' | grep -q 1 && echo 1 || echo 0)"
"$A" protect "$pr_id" --ttl 0 > /dev/null
"$A" reap --older-than 0 --id "$pr_id" > /dev/null

# preflight -----------------------------------------------------------------
out="$("$A" preflight --min-free 1M 2>&1)"; rc=$?
assert 'preflight passes below a realistic limit' "$([[ $rc -eq 0 && "$out" == *'preflight ok'* ]] && echo 1 || echo 0)"
out="$("$A" preflight --min-free 999999G 2>&1)"; rc=$?
assert 'preflight fails clearly above available space' "$([[ $rc -ne 0 && "$out" == *'preflight FAIL'* ]] && echo 1 || echo 0)"

# audit ---------------------------------------------------------------------
out="$("$A" audit --check-orphans 2>&1)"; rc=$?
assert 'audit passes on a clean registry' "$([[ $rc -eq 0 ]] && echo 1 || echo 0)"
mkdir -p "$ROOT_PATH/sandbox/temp/orphan-t11"
out="$("$A" audit --check-orphans 2>&1)"; rc=$?
assert 'audit detects an orphan directory' "$([[ $rc -ne 0 && "$out" == *'orphan:'* ]] && echo 1 || echo 0)"
rmdir "$ROOT_PATH/sandbox/temp/orphan-t11"
out="$("$A" audit --check-orphans 2>&1)"; rc=$?
assert 'audit passes again after cleanup' "$([[ $rc -eq 0 ]] && echo 1 || echo 0)"

# fail closed: never reap outside the root -----------------------------------
OTHER="$(mktemp -d)"
OTHER_ROOT="$OTHER/root"
mkdir -p "$OTHER_ROOT" "$OTHER/outside"
NEOGO_ARTIFACT_ROOT="$OTHER_ROOT" "$A" init > /dev/null
now="$(date +%s)"
printf 'bogus\toutside-marker\tscratch\tforged row\t%s\t%s\t%s\t0\tactive\t0\n' \
  "$OTHER/outside" "$now" "$now" >> "$OTHER_ROOT/registry.tsv"
out="$(NEOGO_ARTIFACT_ROOT="$OTHER_ROOT" "$A" reap --older-than 0 --id bogus 2>&1)"; rc=$?
assert 'reap fails closed on a path outside the root' "$([[ $rc -ne 0 && "$out" == *'fail closed'* ]] && echo 1 || echo 0)"
assert 'reap leaves the outside directory intact' "$([[ -d "$OTHER/outside" ]] && echo 1 || echo 0)"
rm -rf -- "$OTHER"

# env -----------------------------------------------------------------------
env_out="$(NEOGO_ARTIFACT_ROOT="$ROOT_PATH" "$A" env)"
eval "$env_out"
shared=1
for var in TMPDIR GOCACHE GOMODCACHE GOTMPDIR UV_CACHE_DIR; do
  value="${!var:-}"
  [[ "$value" == "$ROOT_PATH/"* ]] || shared=0
done
assert 'env points every cache variable inside the root' "$shared"
assert 'env keeps audit clean' "$("$A" audit --check-orphans > /dev/null 2>&1 && echo 1 || echo 0)"

if [[ "$failed" -ne 0 ]]; then
  printf 'FAIL: %s case(s) failed\n' "$failed" >&2
  exit 1
fi
printf 'PASS: artifacts policy (%s cases)\n' "$passed"
