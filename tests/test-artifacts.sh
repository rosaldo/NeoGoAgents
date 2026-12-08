#!/usr/bin/env bash
#
# test-artifacts.sh — deterministic regression tests for scripts/artifacts.sh.
#
# Every case runs in a managed sandbox (NEOGO_ARTIFACT_ROOT): each run creates its own
# ephemeral root under $TMPDIR and removes it on exit, even when the caller exports
# NEOGO_ARTIFACT_ROOT (two runs sharing a registry collide on session names and reap
# each other's ended rows). Nothing is written to the real HOME; no
# Python is used.
#
# Usage: ./tests/test-artifacts.sh
# Exit: 0 all cases pass, 1 otherwise.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
A="$SCRIPT_DIR/artifacts.sh"
passed=0
failed=0

pass() { printf '  ok   %s\n' "$1"; passed=$(( passed + 1 )); }
fail() { printf '  FAIL %s\n' "$1"; failed=$(( failed + 1 )); }
assert() { if [[ "$2" == 1 ]]; then pass "$1"; else fail "$1"; fi; }

tmp_dir() { mktemp -d "${TMPDIR:-/tmp}/neogo-artifacts-test.XXXXXX"; }

# with_timeout N cmd… — bounds a call that could deadlock (rc 124 on expiry).
# shortcut: without timeout/gtimeout (stock macOS) the call runs unbounded.
TIMEOUT_BIN="$(command -v timeout || command -v gtimeout || true)"
with_timeout() {
  local secs="$1"; shift
  if [[ -n "$TIMEOUT_BIN" ]]; then "$TIMEOUT_BIN" "$secs" "$@"; else "$@"; fi
}

# Tagged processes started by the procs cases; cleanup kills them all.
PROC_PIDS=()
kill_procs() {
  local p i
  for p in ${PROC_PIDS[@]+"${PROC_PIDS[@]}"}; do kill "$p" 2>/dev/null || true; done
  for p in ${PROC_PIDS[@]+"${PROC_PIDS[@]}"}; do
    for (( i = 0; i < 50; i++ )); do kill -0 "$p" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$p" 2>/dev/null || true   # TERM ignored (the T6 stub): KILL it
  done
  PROC_PIDS=()
}

TEST_ROOT=''
MAIN_ID=''
OWNED=0
ROOT_PATH=''
cleanup() {
  kill_procs
  if [[ -n "$MAIN_ID" ]]; then
    "$A" end "$MAIN_ID" >/dev/null 2>&1 || true
    "$A" protect "$MAIN_ID" --ttl 0 >/dev/null 2>&1 || true
    "$A" reap --older-than 0 --id "$MAIN_ID" >/dev/null 2>&1 || true
  fi
  if [[ "$OWNED" == 1 && -n "$ROOT_PATH" ]]; then rm -rf -- "$ROOT_PATH"; fi
  if [[ -n "$TEST_ROOT" ]]; then rm -rf -- "$TEST_ROOT"; fi
}
trap cleanup EXIT

TEST_ROOT="$(tmp_dir)" || { echo 'FAIL: cannot create a test root under $TMPDIR' >&2; exit 1; }
export NEOGO_ARTIFACT_ROOT="$TEST_ROOT"

echo "artifacts.sh"

info="$(with_timeout 5 "$A" sandbox --label test-artifacts --purpose "artifact policy sandbox")"; rc=$?
if [[ -n "$TIMEOUT_BIN" ]]; then
  assert 'sandbox returns under timeout 5 (no lock deadlock)' "$([[ $rc -ne 124 ]] && echo 1 || echo 0)"
else
  printf '  skip sandbox deadlock case (no timeout/gtimeout)\n'
fi
if [[ $rc -ne 0 ]]; then
  printf 'FAIL: sandbox bootstrap failed (rc=%s)\n' "$rc" >&2
  exit 1
fi
# sandbox prints six fields: id, path, root, owned, tool, plan.
IFS=$'\t' read -r MAIN_ID ROOT ROOT_PATH OWNED SB_TOOL SB_PLAN <<< "$info"
assert 'sandbox prints six fields (owned is 0 or 1)' "$([[ "$OWNED" == [01] && -n "$SB_TOOL" && -n "$SB_PLAN" ]] && echo 1 || echo 0)"
export NEOGO_ARTIFACT_ROOT="$ROOT_PATH"

for sub in cache scratch sandbox evidence; do
  if [[ -d "$ROOT_PATH" ]]; then pass "init: root exists ($ROOT_PATH)"; else fail "init: root exists"; fi
  break
done

# begin / end / reap ---------------------------------------------------------
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'lifecycle case' --ttl 3600)"
id="${line%%$'\t'*}"; path="${line#*$'\t'}"
assert 'begin registers a directory inside the root' "$([[ -d "$path" && "$path" == "$ROOT_PATH/"* && "$path" == *"/scratch/"* ]] && echo 1 || echo 0)"
assert 'begin appears as active in status' "$(grep -q 1 < <("$A" status | awk -F '\t' -v i="$id" '$1 == i && $9 == "active" { print 1 }') && echo 1 || echo 0)"
"$A" end "$id" > /dev/null
assert 'end marks the entry ended' "$(grep -q 1 < <("$A" status | awk -F '\t' -v i="$id" '$1 == i && $9 == "ended" { print 1 }') && echo 1 || echo 0)"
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
assert 'promote moves the entry to <tool>/<plan>/evidence/' "$([[ "$ev_path" == "${pr_path%/scratch/*}/evidence/$pr_id" && ! -e "$pr_path" ]] && echo 1 || echo 0)"
assert 'logs-only keeps logs' "$([[ -f "$ev_path/run.log" && -f "$ev_path/logs/detail.log" ]] && echo 1 || echo 0)"
assert 'logs-only drops other files' "$([[ ! -e "$ev_path/data.txt" ]] && echo 1 || echo 0)"
assert 'promoted entry is protected evidence' "$(grep -q 1 < <("$A" status | awk -F '\t' -v i="$pr_id" '$1 == i && $2 == "evidence" && $8 == 1 && $9 == "promoted" { print 1 }') && echo 1 || echo 0)"
out="$("$A" promote "$pr_id" --to evidence 2>&1)"; rc=$?
assert 'promote refuses an entry that is already evidence' "$([[ $rc -ne 0 && "$out" == *'already evidence'* && -f "$ev_path/run.log" ]] && echo 1 || echo 0)"
"$A" protect "$pr_id" --ttl 0 > /dev/null
"$A" reap --older-than 0 --id "$pr_id" > /dev/null

# promote never overwrites an existing destination --------------------------
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'promote dest exists' --ttl 3600)"
pd_id="${line%%$'\t'*}"; pd_path="${line#*$'\t'}"
printf 'src\n' > "$pd_path/data.txt"
pd_dest="${pd_path%/scratch/*}/evidence/$pd_id"
mkdir -p "$pd_dest"; printf 'dest\n' > "$pd_dest/marker.txt"
out="$("$A" promote "$pd_id" --to evidence --keep all 2>&1)"; rc=$?
assert 'promote fails when the evidence destination already exists' "$([[ $rc -ne 0 && "$out" == *'already exists'* ]] && echo 1 || echo 0)"
assert 'failed promote leaves source and destination unchanged' "$([[ -f "$pd_path/data.txt" && -f "$pd_dest/marker.txt" && ! -e "$pd_dest/data.txt" && ! -e "$pd_dest/$pd_id" ]] && echo 1 || echo 0)"
rm -rf -- "$pd_dest"
"$A" end "$pd_id" > /dev/null
"$A" reap --older-than 0 --id "$pd_id" > /dev/null

# promote --keep all: no evidence/<id>/<id> nesting, stays inside the layout --
line="$("$A" begin --kind scratch --owner test-artifacts --purpose 'promote all case' --ttl 3600)"
pa_id="${line%%$'\t'*}"; pa_path="${line#*$'\t'}"
printf 'keep\n' > "$pa_path/data.txt"
pa_ev="${pa_path%/scratch/*}/evidence/$pa_id"
"$A" promote "$pa_id" --to evidence --keep all > /dev/null
assert 'keep all puts files at <tool>/<plan>/evidence/<id>/<file>' "$([[ -f "$pa_ev/data.txt" && ! -e "$pa_ev/$pa_id" && ! -e "$pa_path" ]] && echo 1 || echo 0)"
out="$("$A" audit --check-orphans 2>&1)"; rc=$?
assert 'keep all leaves no tool=evidence tree and audit clean' "$([[ $rc -eq 0 && ! -e "$ROOT_PATH/evidence" ]] && echo 1 || echo 0)"
"$A" protect "$pa_id" --ttl 0 > /dev/null
"$A" reap --older-than 0 --id "$pa_id" > /dev/null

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
OTHER="$(tmp_dir)"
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

# path traversal: tool/plan '..' must be rejected before anything is created --
TRAV="$(tmp_dir)"
TRAV_ROOT="$TRAV/a/b/root"
mkdir -p "$TRAV_ROOT"
out="$(NEOGO_ARTIFACT_ROOT="$TRAV_ROOT" with_timeout 5 "$A" begin --tool .. --plan .. \
  --kind scratch --owner test-artifacts --purpose 'traversal case' 2>&1)"; rc=$?
assert 'begin rejects --tool .. --plan ..' "$([[ $rc -ne 0 && $rc -ne 124 ]] && echo 1 || echo 0)"
escaped="$(find "$TRAV" -mindepth 1 ! -path "$TRAV/a" ! -path "$TRAV/a/b" \
  ! -path "$TRAV_ROOT" ! -path "$TRAV_ROOT/*" -print)"
assert 'begin creates nothing outside the root on traversal' "$([[ -z "$escaped" ]] && echo 1 || echo 0)"
rm -rf -- "$TRAV"

# session / agent scratch: one TMPDIR per session and per subagent -----------
s_line="$(with_timeout 5 "$A" session-begin --session s1 --harness-pid $$ 2>&1)"; s_rc=$?
a_line="$(with_timeout 5 "$A" agent-begin --session s1 --agent agA 2>&1)"; a_rc=$?
b_line="$(with_timeout 5 "$A" agent-begin --session s1 --agent agB 2>&1)"; b_rc=$?
S_TMP="${s_line#*$'\t'}"; A_TMP="${a_line#*$'\t'}"; B_TMP="${b_line#*$'\t'}"
assert 'session-begin and agent-begin A/B succeed' "$([[ $s_rc -eq 0 && $a_rc -eq 0 && $b_rc -eq 0 ]] && echo 1 || echo 0)"
assert 'session, agent A and agent B get distinct sibling TMPDIRs' "$([[ -d "$S_TMP" && -d "$A_TMP" && -d "$B_TMP" \
  && "$S_TMP" != "$A_TMP" && "$A_TMP" != "$B_TMP" && "$S_TMP" != "$B_TMP" \
  && "$B_TMP" != "$A_TMP/"* && "$B_TMP" != "$S_TMP/"* && "$A_TMP" != "$S_TMP/"* ]] && echo 1 || echo 0)"
if [[ $a_rc -eq 0 && $b_rc -eq 0 && -d "$A_TMP" && -d "$B_TMP" && "$A_TMP" == "$ROOT_PATH/"* ]]; then
  printf 'a\n' > "$A_TMP/a.txt"; printf 'b\n' > "$B_TMP/b.txt"
  rm -rf "$A_TMP"/*
  assert 'rm of agent A scratch does not reach agent B' "$([[ ! -e "$A_TMP/a.txt" && -f "$B_TMP/b.txt" ]] && echo 1 || echo 0)"
else
  fail 'rm of agent A scratch does not reach agent B'
fi
a_id="${a_line%%$'\t'*}"
assert 'agent row records session, agent and harness_pid columns' "$(grep -q 1 < <("$A" status | awk -F '\t' -v i="$a_id" '$1 == i && $11 == "s1" && $12 == "agA" { print 1 }') && echo 1 || echo 0)"
assert 'session row records harness_pid' "$(grep -q 1 < <("$A" status | awk -F '\t' -v p="$$" '$11 == "s1" && $12 == "" && $13 == p { print 1 }') && echo 1 || echo 0)"
again="$("$A" agent-begin --session s1 --agent agA 2>&1)"
assert 'agent-begin is idempotent for a live agent' "$([[ $a_rc -eq 0 && "$again" == "$a_line" ]] && echo 1 || echo 0)"
"$A" agent-end --session s1 --agent agA > /dev/null 2>&1
assert 'agent-end ends only that agent' "$("$A" status | awk -F '\t' '$11 == "s1" && (($12 == "agA" && $9 == "ended") || ($12 != "agA" && $9 == "active")) { n++ } END { print (n == 3) }')"
"$A" session-end --session s1 > /dev/null 2>&1
assert 'session-end ends every entry of the session' "$("$A" status | awk -F '\t' '$11 == "s1" && $9 != "ended" { bad = 1 } $11 == "s1" { n++ } END { print (n == 3 && !bad) }')"
# M-d1: releasing the registry lock must not mute stderr — the kill phase after it still warns.
with_timeout 5 "$A" session-begin --session s1p --harness-pid $$ > /dev/null 2>&1
np_dir="$(tmp_dir)"
np_err="$(NEOGO_PROC_DIR="$np_dir" "$A" session-end --session s1p 2>&1 > /dev/null)"
rmdir "$np_dir"
assert 'session-end without /proc still warns on stderr after the lock is released (needs /proc)' "$([[ "$np_err" == *'needs /proc'* ]] && echo 1 || echo 0)"
"$A" reap --older-than 0 > /dev/null 2>&1
assert 'reap reclaims ended session/agent scratch' "$([[ $s_rc -eq 0 && ! -e "$S_TMP" && ! -e "$A_TMP" && ! -e "$B_TMP" ]] && echo 1 || echo 0)"
out="$("$A" agent-begin --session '../x' --agent a 2>&1)"; rc=$?
assert 'agent-begin rejects an unsafe session id' "$([[ $rc -ne 0 ]] && echo 1 || echo 0)"

# compatibility: a registry written by 61313ef (10 columns) stays readable --
OLD="$(tmp_dir)"
OLD_ROOT="$OLD/root"
mkdir -p "$OLD_ROOT/sandbox/temp/scratch/old1" "$OLD_ROOT/sandbox/temp/scratch/old2"
now="$(date +%s)"
{
  printf '# id\tkind\towner\tpurpose\tpath\tcreated_at\tttl_seconds\tprotected\tstatus\tsize_bytes\n'
  printf 'old1\tscratch\tlegacy\texpired\t%s\t%s\t%s\t0\tactive\t0\n' "$OLD_ROOT/sandbox/temp/scratch/old1" "$now" "$now"
  printf 'old2\tscratch\tlegacy\tlive\t%s\t%s\t%s\t0\tactive\t0\n' "$OLD_ROOT/sandbox/temp/scratch/old2" "$now" "$(( now + 3600 ))"
} > "$OLD_ROOT/registry.tsv"
out="$(NEOGO_ARTIFACT_ROOT="$OLD_ROOT" with_timeout 5 "$A" reap 2>&1)"; rc=$?
assert 'reap reads a 10-column registry without aborting' "$([[ $rc -eq 0 && "$out" == 'reaped 1' && ! -e "$OLD_ROOT/sandbox/temp/scratch/old1" && -d "$OLD_ROOT/sandbox/temp/scratch/old2" ]] && echo 1 || echo 0)"
NEOGO_ARTIFACT_ROOT="$OLD_ROOT" with_timeout 5 "$A" session-begin --session s2 > /dev/null 2>&1; rc=$?
NEOGO_ARTIFACT_ROOT="$OLD_ROOT" "$A" end old2 > /dev/null 2>&1 || rc=1
assert 'old and new rows coexist (session-begin, end of a legacy row)' "$([[ $rc -eq 0 ]] && NEOGO_ARTIFACT_ROOT="$OLD_ROOT" "$A" status | awk -F '\t' '($1 == "old2" && $9 == "ended") || $11 == "s2" { n++ } END { exit !(n == 2) }' && echo 1 || echo 0)"
out="$(NEOGO_ARTIFACT_ROOT="$OLD_ROOT" "$A" audit --check-orphans 2>&1)"; rc=$?
assert 'audit stays clean on a mixed-format registry' "$([[ $rc -eq 0 ]] && echo 1 || echo 0)"
rm -rf -- "$OLD"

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

# procs: processes tagged with NEOGO_ART_ID (read from the environment, not argv)
env_out="$("$A" env --session s9 --agent a1 2>&1)"
assert 'env exports NEOGO_ART_ID=<session>/<agent>' "$(grep -qx 'export NEOGO_ART_ID=s9/a1' <<< "$env_out" && echo 1 || echo 0)"
out="$(NEOGO_PROC_DIR=/nonexistent "$A" procs --id x 2>&1)"; rc=$?
assert 'procs without /proc fails with a clear message (never an empty list)' "$([[ $rc -ne 0 && "$out" == *'/proc'* ]] && echo 1 || echo 0)"
if [[ -n "$TIMEOUT_BIN" && -r /proc/self/environ ]]; then
  tag="t5p$$"; pid_dir="$(tmp_dir)"; pidf="$pid_dir/reparented.pid"
  NEOGO_ART_ID="$tag" "$TIMEOUT_BIN" 60 sleep 300 & p_direct=$!; PROC_PIDS+=("$p_direct")
  NEOGO_ART_ID="${tag}x" "$TIMEOUT_BIN" 60 sleep 300 & p_other=$!; PROC_PIDS+=("$p_other")
  # Double fork: the subshell exits at once, so sh (exec'd into timeout) is reparented to init.
  ( NEOGO_ART_ID="$tag/sub" sh -c 'echo $$ > "$1"; exec "$2" 60 sleep 300' sh "$pidf" "$TIMEOUT_BIN" & )
  for (( i = 0; i < 30; i++ )); do [[ -s "$pidf" ]] && break; sleep 0.1; done
  p_orphan="$(cat "$pidf" 2>/dev/null)"; [[ -n "$p_orphan" ]] && PROC_PIDS+=("$p_orphan")
  sleep 0.3
  out="$(with_timeout 10 env NEOGO_ART_ID="$tag" "$A" procs --id "$tag" 2>&1)"; rc=$?
  listed() { printf '%s\n' "$out" | awk -F '\t' -v p="$1" '$1 == p { f = 1 } END { exit !f }'; }
  assert 'procs --id lists a tagged sleep' "$([[ $rc -eq 0 ]] && listed "$p_direct" && echo 1 || echo 0)"
  assert 'procs --id lists a tagged process reparented to init' "$([[ -n "$p_orphan" && "$(ps -o ppid= -p "$p_orphan" | tr -d ' ')" != "$$" ]] && listed "$p_orphan" && echo 1 || echo 0)"
  assert 'procs --id omits another tag' "$([[ $rc -eq 0 ]] && ! listed "$p_other" && echo 1 || echo 0)"
  assert 'procs --id does not list itself' "$([[ $rc -eq 0 ]] && printf '%s\n' "$out" | awk -F '\t' 'NF && $3 != "timeout" && $3 != "sleep" { bad = 1 } END { exit bad }' && echo 1 || echo 0)"
  kill_procs
  for (( i = 0; i < 30; i++ )); do
    out="$("$A" procs --id "$tag" 2>&1)$("$A" procs --id "${tag}x" 2>&1)"
    [[ -z "$out" ]] && break; sleep 0.1
  done
  assert 'no tagged process survives (procs --id empty after kill)' "$([[ -z "$out" ]] && echo 1 || echo 0)"
  rm -rf -- "$pid_dir"
else
  printf '  skip procs process cases (needs /proc and timeout)\n'
fi

out="$("$A" env --session 2>&1)"; rc=$?
assert 'env --session without a value fails with a message' "$([[ $rc -ne 0 && "$out" == *'needs a value'* ]] && echo 1 || echo 0)"

# T6: agent-end/session-end stop the tagged tree; reap honours liveness; end checks the owner
if [[ -n "$TIMEOUT_BIN" && -r /proc/self/environ ]]; then
  alive() { kill -0 "$1" 2>/dev/null && [[ "$(awk '{ print $3 }' "/proc/$1/stat" 2>/dev/null)" != Z ]]; }
  spawn() { NEOGO_ART_ID="$1" "$TIMEOUT_BIN" 60 sleep 300 & SPAWNED=$!; PROC_PIDS+=("$SPAWNED"); }
  logged() { grep -q -- "$1" "$ROOT_PATH/artifacts.log"; }
  ks="k$$"
  spawn "$ks"; k_h=$SPAWNED                       # stands in for the live harness
  "$A" session-begin --session "$ks" --harness-pid "$k_h" > /dev/null 2>&1
  "$A" agent-begin --session "$ks" --agent a1 > /dev/null 2>&1
  a2_line="$("$A" agent-begin --session "$ks" --agent a2 2>&1)"; a2_id="${a2_line%%$'\t'*}"
  spawn "$ks/a1"; k_sleep=$SPAWNED
  NEOGO_ART_ID="$ks/a1" "$TIMEOUT_BIN" -s KILL 60 sh -c 'trap "" TERM; while :; do sleep 0.2; done' & k_stub=$!; disown "$k_stub"; PROC_PIDS+=("$k_stub")
  spawn "$ks/a2"; k_sib=$SPAWNED
  spawn "${ks}o"; k_other=$SPAWNED
  # Hostile tag on a decoy: a newline/TAB tag would forge a procs line naming another PID.
  NEOGO_ART_ID="$ks/a1/z"$'\n'"$k_other"$'\t'"$ks/a1"$'\t'"sleep" "$TIMEOUT_BIN" 60 sleep 300 & k_decoy=$!; PROC_PIDS+=("$k_decoy")
  sleep 0.3
  out="$("$A" procs --id "$ks/a1" 2>&1)"
  assert 'procs ignores a hostile tag (no forged line, no decoy)' "$(printf '%s\n' "$out" | awk -F '\t' -v o="$k_other" -v d="$k_decoy" '$1 == o || $1 == d { bad = 1 } END { print !bad }')"
  t0="$(date +%s%N)"
  # The caller runs under a tagged timeout wrapper and a tagged shell: both are its ancestors and must survive.
  out="$(env NEOGO_ART_ID="$ks/a1" "$TIMEOUT_BIN" 30 bash -c '"$1" agent-end --session "$2" --agent a1 > /dev/null 2>&1 && echo survived' _ "$A" "$ks")"
  ms=$(( ($(date +%s%N) - t0) / 1000000 ))
  sleep 0.2
  assert "agent-end kills a tagged sleep 300 within 6 s (took ${ms} ms)" "$([[ $ms -le 6000 ]] && ! alive "$k_sleep" && echo 1 || echo 0)"
  assert 'agent-end sends KILL after TERM is ignored, and logs it' "$(! alive "$k_stub" && logged "sig=KILL" && echo 1 || echo 0)"
  assert 'agent-end never kills its own calling shell' "$([[ "$out" == survived ]] && logged 'kill-skip.*reason=caller' && echo 1 || echo 0)"
  assert 'agent-end leaves the sibling agent, the harness, another session and the hostile decoy alive' "$(alive "$k_sib" && alive "$k_h" && alive "$k_other" && alive "$k_decoy" && echo 1 || echo 0)"
  # Fake /proc with a tagged PID 1: never signalled.
  fk="$(tmp_dir)"; mkdir -p "$fk/self" "$fk/1"
  printf 'NEOGO_ART_ID=%sf/z\0' "$ks" > "$fk/self/environ"; printf 'NEOGO_ART_ID=%sf/z\0' "$ks" > "$fk/1/environ"; echo init > "$fk/1/comm"
  NEOGO_PROC_DIR="$fk" NEOGO_KILL_GRACE=0 "$A" agent-end --session "${ks}f" --agent z > /dev/null 2>&1
  assert 'agent-end never signals PID 1 (skipped as init, not only as an ancestor)' "$(logged "kill-skip pid=1 tag=${ks}f/z reason=init" && ! logged "kill pid=1 " && echo 1 || echo 0)"
  rm -rf -- "$fk"
  # PID reuse between TERM and KILL: a fake /proc entry over a real TERM-ignoring stub whose tag
  # (or start time) changes during the grace period must not get the KILL.
  fk="$(tmp_dir)"; mkdir -p "$fk/self"; printf 'NEOGO_ART_ID=%sr/z\0' "$ks" > "$fk/self/environ"
  for v in tag start; do
    "$TIMEOUT_BIN" -s KILL 60 sh -c 'trap "" TERM; while :; do sleep 0.2; done' & r_pid=$!; disown "$r_pid"; PROC_PIDS+=("$r_pid")
    mkdir -p "$fk/$r_pid"; printf 'NEOGO_ART_ID=%sr/z\0' "$ks" > "$fk/$r_pid/environ"
    sleep 0.2; cat "/proc/$r_pid/stat" > "$fk/$r_pid/stat"
    if [[ "$v" == tag ]]; then
      ( sleep 0.5; printf 'NEOGO_ART_ID=other\0' > "$fk/$r_pid/environ" ) &
    else
      ( sleep 0.5; awk '{ $22 = $22 + 1; print }' "/proc/$r_pid/stat" > "$fk/$r_pid/stat" ) &
    fi
    NEOGO_PROC_DIR="$fk" NEOGO_KILL_GRACE=2 with_timeout 15 "$A" agent-end --session "${ks}r" --agent z > /dev/null 2>&1
    assert "agent-end skips the KILL when the PID's $v changed after TERM (reused PID)" "$(alive "$r_pid" && logged "kill-skip pid=$r_pid tag=${ks}r/z reason=reused" && ! logged "kill pid=$r_pid tag=${ks}r/z sig=KILL" && echo 1 || echo 0)"
    kill -KILL "$r_pid" 2>/dev/null; rm -rf -- "${fk:?}/$r_pid"
  done
  rm -rf -- "$fk"
  # begin repeated with a new --harness-pid updates the recorded PID.
  # New harness stand-in: the tagged PID is the harness itself (its child is untagged).
  NEOGO_ART_ID="$ks" "$TIMEOUT_BIN" 60 env -u NEOGO_ART_ID sleep 300 & k_h2=$!; PROC_PIDS+=("$k_h2")
  "$A" session-begin --session "$ks" --harness-pid "$k_h2" > /dev/null 2>&1
  assert 'repeated session-begin records the new harness_pid' "$("$A" status | awk -F '\t' -v s="$ks" -v p="$k_h2" '$11 == s && $12 == "" && $13 == p { f = 1 } END { print f + 0 }')"
  # end ownership: another session may not end or reap this session's entry.
  out="$(NEOGO_ART_ID="${ks}o" "$A" end "$a2_id" 2>&1)"; rc=$?
  out2="$(NEOGO_ART_ID="${ks}o" "$A" reap --older-than 0 --id "$a2_id" 2>&1)"; rc2=$?
  out3="$(NEOGO_ART_ID="${ks}o" "$A" session-end --session "$ks" 2>&1)"; rc3=$?
  assert 'end/reap --id/session-end from another session exit non-zero' "$([[ $rc -ne 0 && $rc2 -ne 0 && $rc3 -ne 0 && "$out" == *'belongs to'* ]] && alive "$k_sib" && echo 1 || echo 0)"
  # Another session's scope with no active row of its own: still refused, nothing signalled.
  spawn "${ks}v/a"; k_v=$SPAWNED; sleep 0.2
  NEOGO_ART_ID="${ks}w" "$A" session-end --session "${ks}v" > /dev/null 2>&1; rc=$?
  assert 'session-end of another session without registry rows exits 1 and kills nothing' "$([[ $rc -eq 1 ]] && alive "$k_v" && echo 1 || echo 0)"
  assert 'refused end leaves the entry active' "$("$A" status | awk -F '\t' -v i="$a2_id" '$1 == i && $9 == "active" { f = 1 } END { print f + 0 }')"
  # session-end: stops the session tree (a2), never the recorded harness.
  NEOGO_ART_ID="$ks" "$A" session-end --session "$ks" > /dev/null 2>&1; sleep 0.2
  assert 'session-end kills its agents tree but not the live harness' "$(! alive "$k_sib" && alive "$k_h2" && alive "$k_other" && logged "reason=harness" && echo 1 || echo 0)"
  # Liveness: an agent without a session row (no harness_pid) and an expired TTL survives while tagged work lives.
  ln_line="$(NEOGO_ARTIFACT_TTL=0 "$A" agent-begin --session "${ks}n" --agent x 2>&1)"; ln_path="${ln_line#*$'\t'}"
  spawn "${ks}n/x"; k_live=$SPAWNED; sleep 0.2
  "$A" reap > /dev/null 2>&1
  assert 'reap keeps an expired entry while a tagged process lives' "$([[ -d "$ln_path" ]] && logged 'reap-skip-live' && echo 1 || echo 0)"
  assert 'reap logs why it stops nothing for a session without a harness' "$(logged "orphan-skip tag=${ks}n reason=no-harness" && echo 1 || echo 0)"
  kill "$k_live" 2>/dev/null; for (( i = 0; i < 30; i++ )); do alive "$k_live" || break; sleep 0.1; done
  "$A" reap > /dev/null 2>&1
  assert 'reap removes it once the tagged process is gone' "$([[ ! -e "$ln_path" ]] && echo 1 || echo 0)"
  # Dead harness: reaped even before the TTL elapses.
  true & dead=$!; wait "$dead"
  dh_line="$("$A" session-begin --session "${ks}d" --harness-pid "$dead" 2>&1)"; dh_path="${dh_line#*$'\t'}"
  "$A" reap > /dev/null 2>&1
  assert 'reap removes an entry whose harness_pid died' "$([[ -n "$dh_path" && ! -e "$dh_path" ]] && echo 1 || echo 0)"
  # T15: harness kill -9'd, its tagged child orphaned and still running: reap stops it and frees the row.
  "$TIMEOUT_BIN" 60 sleep 300 & k_hk=$!; disown "$k_hk"; PROC_PIDS+=("$k_hk")
  hk_line="$("$A" session-begin --session "${ks}k" --harness-pid "$k_hk" 2>&1)"; hk_path="${hk_line#*$'\t'}"
  spawn "${ks}k"; k_orph=$SPAWNED; sleep 0.2
  kill -KILL "$k_hk"; for (( i = 0; i < 30; i++ )); do alive "$k_hk" || break; sleep 0.1; done
  NEOGO_KILL_GRACE=2 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap stops a tagged orphan of a dead harness and frees its row' "$(! alive "$k_orph" && [[ -n "$hk_path" && ! -e "$hk_path" ]] && logged "kill pid=$k_orph tag=${ks}k sig=TERM" && echo 1 || echo 0)"
  # M-fb1: a session known only through an untrusted row (times not numeric) never decides a kill.
  true & k_hc=$!; wait "$k_hc"
  "$A" session-begin --session "${ks}c" --harness-pid "$k_hc" > /dev/null 2>&1
  awk -F '\t' -v OFS='\t' -v s="${ks}c" '$0 !~ /^#/ && $11 == s { $6 = "xx"; $7 = "yy" } { print }' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" \
    && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"
  spawn "${ks}c/w"; k_cw=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=2 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap never kills for a session whose registry row is untrusted' "$(alive "$k_cw" && logged "orphan-skip tag=${ks}c reason=corrupt-row" && ! logged "tag=${ks}c/w sig=" && echo 1 || echo 0)"
  awk -F '\t' -v s="${ks}c" '$0 ~ /^#/ || $11 != s' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" \
    && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"   # drop the bad row: later cases expect rc 0
  # Live harness: its tagged child and its row are untouched by reap.
  "$TIMEOUT_BIN" 60 sleep 300 & k_hl=$!; PROC_PIDS+=("$k_hl")
  hl_line="$("$A" session-begin --session "${ks}l" --harness-pid "$k_hl" 2>&1)"; hl_path="${hl_line#*$'\t'}"
  spawn "${ks}l"; k_lch=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=2 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap leaves a live harness, its tagged child and its row alone' "$(alive "$k_hl" && alive "$k_lch" && [[ -d "$hl_path" ]] && ! logged "tag=${ks}l sig=" && echo 1 || echo 0)"
  # Harness PID reused (recorded start time differs): the stranger now at that PID is never signalled.
  NEOGO_ART_ID="${ks}u" "$TIMEOUT_BIN" 60 env -u NEOGO_ART_ID sleep 300 & k_hu=$!; PROC_PIDS+=("$k_hu"); sleep 0.2
  "$A" session-begin --session "${ks}u" --harness-pid "$k_hu" > /dev/null 2>&1
  awk -F '\t' -v OFS='\t' -v s="${ks}u" '$0 !~ /^#/ && $11 == s { $14 = $14 + 1 } { print }' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" \
    && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"
  NEOGO_KILL_GRACE=2 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap never signals a stranger that reused the harness PID' "$(alive "$k_hu" && logged "kill-skip pid=$k_hu tag=${ks}u reason=harness" && ! logged "kill pid=$k_hu " && echo 1 || echo 0)"
  # Orphan PID reused between TERM and KILL during reap (fake /proc, dead harness): no KILL.
  fk="$(tmp_dir)"; mkdir -p "$fk/self"; printf 'NEOGO_ART_ID=%sq\0' "$ks" > "$fk/self/environ"
  "$TIMEOUT_BIN" -s KILL 60 sh -c 'trap "" TERM; while :; do sleep 0.2; done' & r_pid=$!; disown "$r_pid"; PROC_PIDS+=("$r_pid")
  mkdir -p "$fk/$r_pid"; printf 'NEOGO_ART_ID=%sq\0' "$ks" > "$fk/$r_pid/environ"
  sleep 0.2; cat "/proc/$r_pid/stat" > "$fk/$r_pid/stat"
  NEOGO_PROC_DIR="$fk" "$A" session-begin --session "${ks}q" --harness-pid "$dead" > /dev/null 2>&1
  ( sleep 0.5; awk '{ $22 = $22 + 1; print }' "/proc/$r_pid/stat" > "$fk/$r_pid/stat" ) &
  NEOGO_PROC_DIR="$fk" NEOGO_KILL_GRACE=2 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap skips the KILL of an orphan whose start time changed after TERM (reused PID)' "$(alive "$r_pid" && logged "kill pid=$r_pid tag=${ks}q sig=TERM" && logged "kill-skip pid=$r_pid tag=${ks}q reason=reused" && ! logged "kill pid=$r_pid tag=${ks}q sig=KILL" && echo 1 || echo 0)"
  kill -KILL "$r_pid" 2>/dev/null; rm -rf -- "$fk"
  # T15 QA ALTA-1: an ENDED entry of a resumed session (old harness dead) must not stop the live session's children.
  "$TIMEOUT_BIN" 60 sleep 300 & k_r1=$!; disown "$k_r1"; PROC_PIDS+=("$k_r1")
  "$A" session-begin --session "${ks}R" --harness-pid "$k_r1" > /dev/null 2>&1
  "$A" session-end --session "${ks}R" > /dev/null 2>&1
  kill -KILL "$k_r1"; for (( i = 0; i < 30; i++ )); do alive "$k_r1" || break; sleep 0.1; done
  "$TIMEOUT_BIN" 60 sleep 300 & k_r2=$!; PROC_PIDS+=("$k_r2")
  "$A" session-begin --session "${ks}R" --harness-pid "$k_r2" > /dev/null 2>&1
  spawn "${ks}R"; k_rch=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=1 with_timeout 15 "$A" reap --older-than 3600 > /dev/null 2>&1
  assert 'reap never stops a resumed session child because of its old ended entry' "$(alive "$k_rch" && alive "$k_r2" && ! logged "tag=${ks}R sig=" && echo 1 || echo 0)"
  # T15 QA MEDIA-2: another session may not rewrite this session's harness (reap would then kill it and delete its scratch).
  "$TIMEOUT_BIN" 60 sleep 300 & k_v1=$!; PROC_PIDS+=("$k_v1")
  v_line="$("$A" session-begin --session "${ks}V" --harness-pid "$k_v1" 2>&1)"; v_path="${v_line#*$'\t'}"
  spawn "${ks}V"; k_vch=$SPAWNED; sleep 0.2
  out="$(NEOGO_ART_ID="${ks}X" "$A" session-begin --session "${ks}V" --harness-pid "$dead" 2>&1)"; rc=$?
  NEOGO_KILL_GRACE=1 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'session-begin from another session cannot rewrite the harness; reap keeps the live session' "$([[ $rc -ne 0 && "$out" == *'belongs to'* ]] && alive "$k_vch" && [[ -d "$v_path" ]] \
    && "$A" status | awk -F '\t' -v s="${ks}V" -v p="$k_v1" '$11 == s && $13 == p { f = 1 } END { exit !f }' && echo 1 || echo 0)"
  # T15 QA MEDIA-1: a session resumed while reap waits out another session's grace keeps its processes;
  # one resumed during its own grace gets no KILL.
  stub() { NEOGO_ART_ID="$1" "$TIMEOUT_BIN" -s KILL 60 sh -c 'trap "" TERM; while :; do sleep 0.2; done' & SPAWNED=$!; disown "$SPAWNED"; PROC_PIDS+=("$SPAWNED"); }
  "$A" session-begin --session "${ks}A" --harness-pid "$dead" > /dev/null 2>&1
  "$A" session-begin --session "${ks}B" --harness-pid "$dead" > /dev/null 2>&1
  stub "${ks}A"; k_ao=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=3 with_timeout 20 "$A" reap > /dev/null 2>&1 & r_bg=$!
  for (( i = 0; i < 50; i++ )); do logged "kill pid=$k_ao tag=${ks}A sig=TERM" && break; sleep 0.1; done
  "$TIMEOUT_BIN" 60 sleep 300 & k_b2=$!; PROC_PIDS+=("$k_b2")
  "$A" session-begin --session "${ks}B" --harness-pid "$k_b2" > /dev/null 2>&1
  spawn "${ks}B"; k_bch=$SPAWNED
  wait "$r_bg"
  assert 'a session resumed during another session grace keeps its processes' "$(alive "$k_bch" && ! logged "tag=${ks}B sig=" && ! alive "$k_ao" && echo 1 || echo 0)"
  "$A" session-begin --session "${ks}C" --harness-pid "$dead" > /dev/null 2>&1
  stub "${ks}C"; k_co=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=3 with_timeout 20 "$A" reap > /dev/null 2>&1 & r_bg=$!
  for (( i = 0; i < 50; i++ )); do logged "kill pid=$k_co tag=${ks}C sig=TERM" && break; sleep 0.1; done
  "$TIMEOUT_BIN" 60 sleep 300 & k_c2=$!; PROC_PIDS+=("$k_c2")
  "$A" session-begin --session "${ks}C" --harness-pid "$k_c2" > /dev/null 2>&1
  wait "$r_bg"
  assert 'a session resumed during its own grace gets no KILL (logged as resumed)' "$(alive "$k_co" && logged "kill-skip tag=${ks}C reason=resumed" && ! logged "kill pid=$k_co tag=${ks}C sig=KILL" && echo 1 || echo 0)"
  # QA fixes4 BAIXA: a row that turns untrusted during the grace blocks the KILL (_session_killable recheck).
  "$A" session-begin --session "${ks}Y" --harness-pid "$dead" > /dev/null 2>&1
  stub "${ks}Y"; k_yo=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=3 with_timeout 20 "$A" reap > /dev/null 2>&1 & r_bg=$!
  for (( i = 0; i < 50; i++ )); do logged "kill pid=$k_yo tag=${ks}Y sig=TERM" && break; sleep 0.1; done
  awk -F '\t' -v OFS='\t' -v s="${ks}Y" '$0 !~ /^#/ && $11 == s { $6 = "xx"; $7 = "yy" } { print }' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" \
    && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"
  wait "$r_bg"
  assert 'a row turned untrusted during the grace blocks the KILL' "$(alive "$k_yo" && logged "kill-skip tag=${ks}Y reason=resumed" && ! logged "kill pid=$k_yo tag=${ks}Y sig=KILL" && echo 1 || echo 0)"
  kill -KILL "$k_yo" 2>/dev/null
  awk -F '\t' -v s="${ks}Y" '$0 ~ /^#/ || $11 != s' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" \
    && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"   # drop the bad row: later cases expect rc 0
  # T15 QA BAIXA-1: a harness of 0 never stops anything, and says why.
  "$A" session-begin --session "${ks}Z" --harness-pid 0 > /dev/null 2>&1
  spawn "${ks}Z"; k_zch=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=1 with_timeout 15 "$A" reap > /dev/null 2>&1
  assert 'reap logs orphan-skip for a bad harness and stops nothing' "$(alive "$k_zch" && logged "orphan-skip tag=${ks}Z reason=bad-harness" && echo 1 || echo 0)"
  # T15fix-b: the environ scan of a dead session prints no grep error (other users' /proc/N/environ
  # are unreadable); the launcher's entry reap shows stderr on the owner's terminal.
  "$A" session-begin --session "${ks}E" --harness-pid "$dead" > /dev/null 2>&1
  e_err="$(NEOGO_KILL_GRACE=1 with_timeout 15 "$A" reap 2>&1 > /dev/null)"
  assert 'reap with a dead session writes no grep noise to stderr' "$([[ "$e_err" != *'grep:'* ]] && echo 1 || echo 0)"
  # T15 QA MEDIA-3: one /proc environ scan per reap, not one per entry (a PATH shim counts the greps).
  sh_dir="$(tmp_dir)"; real_grep="$(command -v grep)"
  printf '#!/bin/sh\nfor a; do case "$a" in */environ) echo x >> "%s/count"; break ;; esac; done\nexec "%s" "$@"\n' "$sh_dir" "$real_grep" > "$sh_dir/grep"; chmod +x "$sh_dir/grep"
  for (( n = 0; n < 15; n++ )); do
    p_line="$("$A" session-begin --session "${ks}P$n" --harness-pid "$dead" 2>&1)"; "$A" protect "${p_line%%$'\t'*}" --ttl 3600 > /dev/null 2>&1
  done
  PATH="$sh_dir:$PATH" NEOGO_KILL_GRACE=1 with_timeout 60 "$A" reap > /dev/null 2>&1
  n_scan="$(wc -l < "$sh_dir/count" 2>/dev/null || echo 0)"
  assert "reap scans /proc environs once for 15 dead protected sessions (scans: ${n_scan// /})" "$([[ "${n_scan// /}" -le 1 ]] && echo 1 || echo 0)"
  rm -rf -- "$sh_dir"
  # T15 Re-QA MEDIA-4: a row written while the orphan stop released the lock is validated before any removal.
  victim="$(mktemp -d "$(dirname "$ROOT_PATH")/victim.XXXXXX")"; echo keep > "$victim/data"   # outside the artifact root
  "$A" session-begin --session "${ks}M" --harness-pid "$dead" > /dev/null 2>&1
  stub "${ks}M"; k_mo=$SPAWNED; sleep 0.2
  NEOGO_KILL_GRACE=3 with_timeout 20 "$A" reap > /dev/null 2>&1 & r_bg=$!
  for (( i = 0; i < 50; i++ )); do logged "kill pid=$k_mo tag=${ks}M sig=TERM" && break; sleep 0.1; done
  printf 'bad%s\tscratch\to\tp\t%s\t1\t1\t0\tended\t0\t\t\t\t\n' "$$" "$victim" >> "$ROOT_PATH/registry.tsv"
  wait "$r_bg"; rc=$?
  assert 'reap revalidates rows written during the orphan grace: fail closed, outside dir kept' "$([[ $rc -eq 3 && -f "$victim/data" ]] && ! logged "reap id=bad$$ " && echo 1 || echo 0)"
  awk -F '\t' -v b="bad$$" '$1 != b' "$ROOT_PATH/registry.tsv" > "$ROOT_PATH/registry.tsv.t" && mv "$ROOT_PATH/registry.tsv.t" "$ROOT_PATH/registry.tsv"
  rm -rf -- "$victim"
  # T15 Re-QA BAIXA-2a: OLD_NEOGO_ART_ID=<tag> in another variable does not keep an entry alive.
  o_line="$(NEOGO_ARTIFACT_TTL=0 "$A" agent-begin --session "${ks}O" --agent y 2>&1)"; o_path="${o_line#*$'\t'}"
  OLD_NEOGO_ART_ID="${ks}O/y" "$TIMEOUT_BIN" 60 sleep 300 & PROC_PIDS+=("$!"); sleep 0.2
  "$A" reap > /dev/null 2>&1
  assert 'reap ignores NEOGO_ART_ID text inside another variable' "$([[ -n "$o_path" && ! -e "$o_path" ]] && echo 1 || echo 0)"
  # T15 Re-QA BAIXA-2b: a tagged process started after the per-reap scan still keeps its entry
  # (a grep shim starts it right after the first environ scan).
  sh_dir="$(tmp_dir)"
  printf '#!/bin/sh\n"%s" "$@"; rc=$?\ncase "$*" in *-aHoz*) [ -e "%s/done" ] || { : > "%s/done"; NEOGO_ART_ID="%s" "%s" 60 sleep 300 > /dev/null 2>&1 & echo $! > "%s/pid"; sleep 0.2; } ;; esac\nexit $rc\n' \
    "$real_grep" "$sh_dir" "$sh_dir" "${ks}L/w" "$TIMEOUT_BIN" "$sh_dir" > "$sh_dir/grep"; chmod +x "$sh_dir/grep"
  l_line="$(NEOGO_ARTIFACT_TTL=0 "$A" agent-begin --session "${ks}L" --agent w 2>&1)"; l_path="${l_line#*$'\t'}"
  PATH="$sh_dir:$PATH" NEOGO_KILL_GRACE=1 with_timeout 30 "$A" reap > /dev/null 2>&1
  [[ -s "$sh_dir/pid" ]] && PROC_PIDS+=("$(cat "$sh_dir/pid")")
  assert 'reap re-checks tags right before removing (a process started after the scan keeps the entry)' "$([[ -s "$sh_dir/pid" && -d "$l_path" ]] && echo 1 || echo 0)"
  rm -rf -- "$sh_dir"
  kill_procs
  NEOGO_ART_ID="$ks" "$A" session-end --session "$ks" > /dev/null 2>&1 || true
  "$A" reap --older-than 0 > /dev/null 2>&1 || true
else
  printf '  skip T6 process cases (needs /proc and timeout)\n'
fi

# T8: procs lists the LISTEN ports of tagged processes; agent-end stops the server.
if [[ -n "$TIMEOUT_BIN" && -r /proc/self/environ ]] && command -v uvx > /dev/null 2>&1 && command -v ss > /dev/null 2>&1; then
  ps8="w$$"; srv="$(tmp_dir)"
  "$A" agent-begin --session "$ps8" --agent web > /dev/null 2>&1
  # Port 0: the kernel picks a free ephemeral port on loopback; http.server prints it.
  NEOGO_ART_ID="$ps8/web" "$TIMEOUT_BIN" 60 uvx python -u -m http.server 0 --bind 127.0.0.1 > "$srv/log" 2>&1 & PROC_PIDS+=("$!")
  for (( i = 0; i < 300; i++ )); do grep -q ' port [0-9]' "$srv/log" && break; sleep 0.1; done
  port="$(sed -n 's/.* port \([0-9][0-9]*\) .*/\1/p' "$srv/log" | head -n 1)"
  listening() { ss -Hltn 2>/dev/null | awk -v p="$1" '{ n = split($4, a, ":") } a[n] == p { f = 1 } END { exit !f }'; }
  out="$("$A" procs --id "$ps8" 2>&1)"
  assert "procs lists the LISTEN port of a tagged uvx http.server (port ${port:-none})" "$([[ -n "$port" ]] && listening "$port" \
    && printf '%s\n' "$out" | awk -F '\t' -v p="$port" '{ n = split($4, a, ","); for (i = 1; i <= n; i++) if (a[i] == p) f = 1 } END { exit !f }' && echo 1 || echo 0)"
  # Same listing with no ss on PATH (lsof path), then with neither (warning, no ports, exit 0).
  nobin="$srv/bin"; mkdir -p "$nobin"; IFS=: read -ra pdirs <<< "$PATH"
  for d in "${pdirs[@]}"; do [[ -d "$d" ]] && ln -s "$d"/* "$nobin"/ 2>/dev/null; done
  rm -f "$nobin/ss"
  if [[ -e "$nobin/lsof" ]]; then
    out="$(PATH="$nobin" "$A" procs --id "$ps8" 2>&1)"
    assert "procs lists the LISTEN port through lsof when ss is missing (port ${port:-none})" "$([[ -n "$port" ]] \
      && printf '%s\n' "$out" | awk -F '\t' -v p="$port" '{ n = split($4, a, ","); for (i = 1; i <= n; i++) if (a[i] == p) f = 1 } END { exit !f }' && echo 1 || echo 0)"
  else
    printf '  skip procs lsof case (lsof not installed)\n'
  fi
  rm -f "$nobin/lsof"
  out="$(PATH="$nobin" "$A" procs --id "$ps8" 2> "$srv/err")"; rc=$?
  assert 'procs without ss and lsof: exit 0, warns, still lists the process without ports' "$([[ $rc -eq 0 && -n "$out" ]] \
    && grep -q 'cannot list LISTEN ports' "$srv/err" && ! printf '%s\n' "$out" | awk -F '\t' '$4 != "" { f = 1 } END { exit !f }' && echo 1 || echo 0)"
  NEOGO_ART_ID="$ps8" "$A" agent-end --session "$ps8" --agent web > /dev/null 2>&1
  assert 'agent-end stops the tagged server: port closed, procs empty' "$([[ -n "$port" ]] && ! listening "$port" && [[ -z "$("$A" procs --id "$ps8" 2>&1)" ]] && echo 1 || echo 0)"
  kill_procs
  rm -rf -- "$srv"
else
  printf '  skip T8 port cases (needs /proc, timeout, uvx and ss)\n'
fi

# T9: kind worktree — reap runs git worktree remove (clean only); a dirty one survives and is reported.
if command -v git > /dev/null 2>&1; then
  WT="$(tmp_dir)"; WR="$WT/root"; gitq() { git -c user.name=t -c user.email=t@t "$@"; }
  gitq init -q "$WT/repo" && gitq -C "$WT/repo" commit -q --allow-empty -m init
  c_line="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" begin --kind worktree --owner wt --purpose clean --ttl 3600 2>&1)"
  c_id="${c_line%%$'\t'*}"; c_path="${c_line#*$'\t'}"
  d_line="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" begin --kind worktree --owner wt --purpose dirty --ttl 3600 2>&1)"
  d_id="${d_line%%$'\t'*}"; d_path="${d_line#*$'\t'}"
  gitq -C "$WT/repo" worktree add -q "$c_path" -b wt-clean 2>/dev/null
  gitq -C "$WT/repo" worktree add -q "$d_path" -b wt-dirty 2>/dev/null
  echo x > "$d_path/untracked.txt"
  NEOGO_ARTIFACT_ROOT="$WR" "$A" end "$c_id" > /dev/null 2>&1
  NEOGO_ARTIFACT_ROOT="$WR" "$A" end "$d_id" > /dev/null 2>&1
  out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" reap 2>&1)"; rc=$?
  assert 'reap removes a clean worktree (gone from disk and from git worktree list)' "$([[ $rc -eq 0 && -n "$c_path" && ! -e "$c_path" ]] \
    && ! grep -qF "$c_id" < <(git -C "$WT/repo" worktree list --porcelain) && echo 1 || echo 0)"
  assert 'reap keeps a dirty worktree, reports it and keeps its registry row' "$([[ -f "$d_path/untracked.txt" && "$out" == *"kept worktree $d_id"*'commit or discard'* ]] \
    && NEOGO_ARTIFACT_ROOT="$WR" "$A" status | awk -F '\t' -v i="$d_id" '$1 == i { f = 1 } END { exit !f }' && echo 1 || echo 0)"
  if command -v node > /dev/null 2>&1; then
    out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" reap --json 2>/dev/null)"
    assert 'reap --json lists the dirty worktree under kept' "$(printf '%s' "$out" | D="$d_id" node -e 'const r = JSON.parse(require("fs").readFileSync(0, "utf8")); process.exit(r.reaped === 0 && r.kept.length === 1 && r.kept[0].id === process.env.D && r.kept[0].reason !== "" ? 0 : 1)' 2>/dev/null && echo 1 || echo 0)"
  else
    printf '  skip T9 --json case (needs node)\n'
  fi
  git -C "$WT/repo" worktree remove --force "$d_path" 2>/dev/null
  rm -rf -- "$WT"
else
  printf '  skip T9 worktree cases (needs git)\n'
fi

# T9: reap never rm -rf's an entry that holds a .git below its top, of any kind; each kept reason carries its own hint.
if command -v git > /dev/null 2>&1; then
  WT="$(tmp_dir)"; WR="$WT/root"; gitq() { git -c user.name=t -c user.email=t@t "$@"; }
  begin_in() { NEOGO_ARTIFACT_ROOT="$WR" "$A" begin --kind "$1" --owner wt --purpose "$2" --ttl 3600 2>&1; }
  gitq init -q "$WT/repo" && gitq -C "$WT/repo" commit -q --allow-empty -m init
  l="$(begin_in worktree nested)"; n_id="${l%%$'\t'*}"; n_path="${l#*$'\t'}"
  l="$(begin_in scratch clone)"; c_id="${l%%$'\t'*}"; c_path="${l#*$'\t'}"
  l="$(begin_in worktree locked)"; k_id="${l%%$'\t'*}"; k_path="${l#*$'\t'}"
  l="$(begin_in scratch link)"; s_id="${l%%$'\t'*}"; s_path="${l#*$'\t'}"
  gitq -C "$WT/repo" worktree add -q "$n_path/sub" -b wt-nested 2>/dev/null && echo x > "$n_path/sub/uncommitted.txt"
  gitq clone -q "$WT/repo" "$c_path/deep/clone" 2>/dev/null && echo y > "$c_path/deep/clone/wip.txt"
  gitq -C "$WT/repo" worktree add -q "$k_path" -b wt-locked 2>/dev/null && git -C "$WT/repo" worktree lock "$k_path"
  ln -s "$WT/repo" "$s_path/link"
  for i in "$n_id" "$c_id" "$k_id" "$s_id"; do NEOGO_ARTIFACT_ROOT="$WR" "$A" end "$i" > /dev/null 2>&1; done
  out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" reap 2>&1)"
  line_of() { printf '%s\n' "$out" | grep -F "$1" | head -n 1; }
  assert 'reap keeps a worktree entry whose worktree sits in a subfolder (uncommitted work survives)' \
    "$([[ -f "$n_path/sub/uncommitted.txt" && "$(line_of "$n_id")" == *"kept worktree $n_id"*'.git'* ]] && echo 1 || echo 0)"
  assert 'reap keeps an entry of any kind holding a cloned repo below its top' \
    "$([[ -f "$c_path/deep/clone/wip.txt" && "$(line_of "$c_id")" == *"kept scratch $c_id"* ]] && echo 1 || echo 0)"
  assert 'reap follows no symlink: an entry linking to a repo goes, the repo stays' \
    "$([[ ! -e "$s_path" && -d "$WT/repo/.git" ]] && echo 1 || echo 0)"
  assert 'a locked worktree is kept with an unlock hint, not "commit or discard"' \
    "$([[ "$(line_of "$k_id")" == *unlock* && "$(line_of "$k_id")" != *'commit or discard'* && "$(line_of "$n_id")" != *'commit or discard'* ]] && echo 1 || echo 0)"
  git -C "$WT/repo" worktree unlock "$k_path" 2>/dev/null
  for i in "$k_path" "$n_path/sub"; do git -C "$WT/repo" worktree remove --force "$i" 2>/dev/null; done
  # C1: a bare repository has no .git (HEAD + objects/ + refs/): kept below the top and at the top.
  l="$(begin_in scratch bare)"; b_id="${l%%$'\t'*}"; b_path="${l#*$'\t'}"
  l="$(begin_in sandbox baretop)"; t_id="${l%%$'\t'*}"; t_path="${l#*$'\t'}"
  gitq clone -q --bare "$WT/repo" "$b_path/deep/remote.git" 2>/dev/null
  gitq init -q --bare "$t_path" 2>/dev/null
  for i in "$b_id" "$t_id"; do NEOGO_ARTIFACT_ROOT="$WR" "$A" end "$i" > /dev/null 2>&1; done
  out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" reap 2>&1)"
  assert 'reap keeps an entry holding a bare repository below its top, with its own hint' \
    "$([[ -f "$b_path/deep/remote.git/HEAD" && "$(line_of "$b_id")" == *"kept scratch $b_id"*'bare git repository'*push* ]] && echo 1 || echo 0)"
  assert 'reap keeps an entry that is itself a bare repository' \
    "$([[ -f "$t_path/HEAD" && "$(line_of "$t_id")" == *"kept sandbox $t_id"*'bare git repository'* ]] && echo 1 || echo 0)"
  rm -rf -- "$WT"
else
  printf '  skip T9 nested .git cases (needs git)\n'
fi

# T10: exec says on stderr, in one line, when its exit reap kept entries; stdout stays the command's.
if command -v git > /dev/null 2>&1; then
  WT="$(tmp_dir)"; WR="$WT/root"
  out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" exec -- sh -c 'echo out; exit 5' 2> "$WT/err")"; rc=$?
  assert 'exec with nothing kept: stdout is the command'"'"'s, stderr empty, exit code the command'"'"'s' \
    "$([[ "$out" == out && $rc -eq 5 && ! -s "$WT/err" ]] && echo 1 || echo 0)"
  l="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" begin --kind scratch --owner t --purpose kept --ttl 3600 2>&1)"
  git init -q "${l#*$'\t'}/sub" && NEOGO_ARTIFACT_ROOT="$WR" "$A" end "${l%%$'\t'*}" > /dev/null 2>&1
  out="$(NEOGO_ARTIFACT_ROOT="$WR" "$A" exec -- sh -c 'echo out; exit 5' 2> "$WT/err")"; rc=$?
  assert 'exec whose exit reap kept an entry prints one stderr line with the count, stdout and exit code untouched' \
    "$([[ "$out" == out && $rc -eq 5 && "$(wc -l < "$WT/err" | tr -d ' ')" == 1 ]] && grep -q '1 entries kept' "$WT/err" && echo 1 || echo 0)"
  rm -rf -- "$WT"
else
  printf '  skip T10 exec kept-entries case (needs git)\n'
fi

# T7: --json on status/procs/reap (hostile values escaped), exit codes 3 (fail closed) and 4 (lock)
is_json() { node -e 'JSON.parse(require("fs").readFileSync(0, "utf8"))' 2>/dev/null; }
if command -v node > /dev/null 2>&1; then
  JS="$(tmp_dir)"; JR="$JS/r\"o\\o t"; mkdir -p "$JR"   # registry paths never hold TAB/LF
  NEOGO_ARTIFACT_ROOT="$JR" "$A" begin --kind scratch --owner 'o"w\n' --purpose $'p"u\\r\npose' --ttl 0 > /dev/null 2>&1
  out="$(NEOGO_ARTIFACT_ROOT="$JR" "$A" status --json 2>&1)"; rc=$?
  assert 'status --json is valid JSON with hostile owner/purpose/root' "$([[ $rc -eq 0 ]] && printf '%s' "$out" | is_json \
    && printf '%s' "$out" | node -e 'const r = JSON.parse(require("fs").readFileSync(0, "utf8")); process.exit(r.length === 1 && r[0].owner === "o\"w\\n" && r[0].purpose === "p\"u\\r pose" && r[0].kind === "scratch" ? 0 : 1)' && echo 1 || echo 0)"
  out="$(NEOGO_ARTIFACT_ROOT="$JR" "$A" reap --json 2>&1)"; rc=$?
  assert 'reap --json is valid JSON naming the reaped id and hostile path' "$([[ $rc -eq 0 ]] && printf '%s' "$out" | is_json \
    && printf '%s' "$out" | JR="$JR" node -e 'const r = JSON.parse(require("fs").readFileSync(0, "utf8")); process.exit(r.reaped === 1 && r.removed.length === 1 && r.removed[0].path.startsWith(process.env.JR + "/") ? 0 : 1)' && echo 1 || echo 0)"
  # Fake /proc: a tagged process whose comm carries a quote, a backslash and a control byte.
  fk="$JS/proc"; mkdir -p "$fk/self" "$fk/4242"
  printf 'NEOGO_ART_ID=j1\0' > "$fk/self/environ"; printf 'NEOGO_ART_ID=j1/a\0' > "$fk/4242/environ"
  printf 'c"o\\m\001m\n' > "$fk/4242/comm"
  out="$(NEOGO_PROC_DIR="$fk" "$A" procs --id j1 --json 2>&1)"; rc=$?
  assert 'procs --json is valid JSON with a hostile comm' "$([[ $rc -eq 0 ]] && printf '%s' "$out" | is_json \
    && printf '%s' "$out" | node -e 'const r = JSON.parse(require("fs").readFileSync(0, "utf8")); process.exit(r.length === 1 && r[0].pid === "4242" && r[0].tag === "j1/a" && r[0].comm === "c\"o\\m\u0001m" ? 0 : 1)' && echo 1 || echo 0)"
  rm -rf -- "$JS"
else
  printf '  skip T7 --json cases (needs node)\n'
fi
# Exit 3: a corrupt registry row (non-numeric created_at) and a path outside the root.
FC="$(tmp_dir)"; mkdir -p "$FC/root" "$FC/outside"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" init > /dev/null
printf 'bad\tscratch\tx\tcorrupt\t%s\tNaN\t0\t0\tactive\t0\n' "$FC/root/sandbox/temp/scratch/bad" >> "$FC/root/registry.tsv"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" reap > /dev/null 2>&1; rc=$?
assert 'reap exits 3 (fail closed) on a corrupt registry row' "$([[ $rc -eq 3 ]] && echo 1 || echo 0)"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" init > /dev/null
printf '# id\n' > "$FC/root/registry.tsv"
printf 'out\tscratch\tx\tforged\t%s\t1\t1\t0\tactive\t0\n' "$FC/outside" >> "$FC/root/registry.tsv"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" reap > /dev/null 2>&1; rc=$?
assert 'reap exits 3 (fail closed) on a path outside the root, outside dir intact' "$([[ $rc -eq 3 && -d "$FC/outside" ]] && echo 1 || echo 0)"
# T15fix-b: one untrusted row is skipped (kept, warned, logged) and the rest is still reaped.
fc_line="$(NEOGO_ARTIFACT_ROOT="$FC/root" "$A" begin --kind scratch --owner fc --purpose ok --ttl 3600 2>&1)"
fc_id="${fc_line%%$'\t'*}"; fc_path="${fc_line#*$'\t'}"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" end "$fc_id" > /dev/null 2>&1
fc_err="$(NEOGO_ARTIFACT_ROOT="$FC/root" "$A" reap --older-than 0 2>&1 > /dev/null)"; rc=$?
assert 'reap skips only the untrusted row: the good entry goes, the bad row stays, warned, rc 3' "$([[ $rc -eq 3 && -n "$fc_path" && ! -e "$fc_path" && -d "$FC/outside" \
  && "$fc_err" == *"'out'"* ]] && grep -q $'^out\t' "$FC/root/registry.tsv" && grep -q 'reap-skip-corrupt id=out ' "$FC/root/artifacts.log" && echo 1 || echo 0)"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" end out > /dev/null 2>&1; r1=$?
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" protect out --ttl 60 > /dev/null 2>&1; r2=$?
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" promote out --to evidence --keep all > /dev/null 2>&1; r3=$?
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" audit --check-orphans > /dev/null 2>&1; r4=$?
assert "end/protect/promote/audit exit 3 (fail closed) on a path outside the root (got $r1/$r2/$r3/$r4)" "$([[ "$r1$r2$r3$r4" == 3333 && -d "$FC/outside" ]] && echo 1 || echo 0)"
# A root holding '\' (and a literal \t): end rewrites the row intact, so reap still reclaims it.
BR="$FC/r\"o\\o\\t t"; mkdir -p "$BR"
bs_line="$(NEOGO_ARTIFACT_ROOT="$BR" "$A" begin --kind scratch --owner bs --purpose backslash --ttl 3600 2>&1)"
bs_id="${bs_line%%$'\t'*}"; bs_path="${bs_line#*$'\t'}"
NEOGO_ARTIFACT_ROOT="$BR" "$A" end "$bs_id" > /dev/null 2>&1; r1=$?
NEOGO_ARTIFACT_ROOT="$BR" "$A" reap > /dev/null 2>&1; r2=$?
assert "a root with '\\' survives end + reap (exit 0, entry reclaimed; got $r1/$r2)" "$([[ $r1 -eq 0 && $r2 -eq 0 && -n "$bs_path" && ! -e "$bs_path" ]] && echo 1 || echo 0)"
# Exit 2: usage (no command) prints the usage text.
out="$(NEOGO_ARTIFACT_ROOT="$FC/root" "$A" 2>&1)"; rc=$?
assert 'no command exits 2 (usage) and prints the usage' "$([[ $rc -eq 2 && "$out" == *'Commands:'* ]] && echo 1 || echo 0)"
# A root holding TAB or LF is refused when it is set, before anything is created.
NEOGO_ARTIFACT_ROOT="$FC/t"$'\t'"ab" "$A" init > /dev/null 2>&1; rc=$?
NEOGO_ARTIFACT_ROOT="$FC/n"$'\n'"ab" "$A" status > /dev/null 2>&1; rc2=$?
assert 'a root with TAB or LF is refused at once (exit 1, nothing created)' "$([[ $rc -eq 1 && $rc2 -eq 1 && ! -e "$FC/t"$'\t'"ab" && ! -e "$FC/n"$'\n'"ab" ]] && echo 1 || echo 0)"
NEOGO_ARTIFACT_ROOT="$FC/root" "$A" nosuchcmd > /dev/null 2>&1; rc=$?
assert 'an unknown command exits 1 (plain error)' "$([[ $rc -eq 1 ]] && echo 1 || echo 0)"
# Exit 4: registry lock held by another process; NEOGO_LOCK_WAIT bounds the wait.
if [[ -n "$TIMEOUT_BIN" ]] && command -v flock > /dev/null 2>&1; then
  LK="$FC/lk"; mkdir -p "$LK"; NEOGO_ARTIFACT_ROOT="$LK" "$A" init > /dev/null
  # exec keeps one process (sleep) holding fd 9, so killing the timeout wrapper frees the lock.
  "$TIMEOUT_BIN" 20 bash -c 'exec 9>"$1"; flock -x 9; exec sleep 15' _ "$LK/.artifacts.lock" & lk_pid=$!; PROC_PIDS+=("$lk_pid")
  for (( i = 0; i < 30; i++ )); do flock -n "$LK/.artifacts.lock" true || break; sleep 0.1; done
  out="$(NEOGO_ARTIFACT_ROOT="$LK" NEOGO_LOCK_WAIT=0.3 with_timeout 10 "$A" reap 2>&1)"; rc=$?
  assert 'a held registry lock exits 4 with a retry hint' "$([[ $rc -eq 4 && "$out" == *'NEOGO_LOCK_WAIT'* ]] && echo 1 || echo 0)"
  kill_procs
else
  printf '  skip T7 lock case (needs timeout and flock)\n'
fi
rm -rf -- "$FC"
# Harness PID reuse: a live PID whose start time differs from the recorded one is a dead harness.
if [[ -n "$TIMEOUT_BIN" && -r /proc/self/stat ]]; then
  HR="$(tmp_dir)"; mkdir -p "$HR/root"
  "$TIMEOUT_BIN" 60 sleep 300 & h_pid=$!; PROC_PIDS+=("$h_pid")   # untagged stand-in for a harness
  live_line="$(NEOGO_ARTIFACT_ROOT="$HR/root" NEOGO_ARTIFACT_TTL=0 "$A" session-begin --session hr1 --harness-pid "$h_pid" 2>&1)"
  live_path="${live_line#*$'\t'}"
  assert 'session-begin records the harness start time (/proc stat field 22)' "$(NEOGO_ARTIFACT_ROOT="$HR/root" "$A" status \
    | awk -F '\t' -v s="$(awk '{ sub(/.*\) /, ""); print $20 }' "/proc/$h_pid/stat")" '$11 == "hr1" && $14 == s && s != "" { f = 1 } END { print f + 0 }')"
  # A row whose recorded start time is not the live PID's: that PID now belongs to another process.
  reuse_line="$(NEOGO_ARTIFACT_ROOT="$HR/root" NEOGO_ARTIFACT_TTL=0 "$A" session-begin --session hr2 --harness-pid "$h_pid" 2>&1)"
  reuse_id="${reuse_line%%$'\t'*}"; reuse_path="${reuse_line#*$'\t'}"
  awk -F '\t' -v OFS='\t' -v i="$reuse_id" '$1 == i { $14 = "1" } { print }' "$HR/root/registry.tsv" > "$HR/reg" && cat "$HR/reg" > "$HR/root/registry.tsv"
  # A legacy 13-column row (no start time) still trusts the PID alone.
  legacy_line="$(NEOGO_ARTIFACT_ROOT="$HR/root" NEOGO_ARTIFACT_TTL=0 "$A" session-begin --session hr3 --harness-pid "$h_pid" 2>&1)"
  legacy_id="${legacy_line%%$'\t'*}"; legacy_path="${legacy_line#*$'\t'}"
  awk -F '\t' -v OFS='\t' -v i="$legacy_id" '$1 == i { NF = 13 } { print }' "$HR/root/registry.tsv" > "$HR/reg" && cat "$HR/reg" > "$HR/root/registry.tsv"
  NEOGO_ARTIFACT_ROOT="$HR/root" "$A" reap > /dev/null 2>&1
  assert 'reap removes an entry whose harness PID was reused (start time differs)' "$([[ -n "$reuse_path" && ! -e "$reuse_path" ]] && echo 1 || echo 0)"
  assert 'reap keeps an entry whose harness PID and start time match' "$([[ -d "$live_path" ]] && echo 1 || echo 0)"
  assert 'reap keeps a legacy entry without start time while its harness PID lives' "$([[ -d "$legacy_path" ]] && echo 1 || echo 0)"
  kill_procs
  rm -rf -- "$HR"
else
  printf '  skip T7 harness start-time cases (needs /proc and timeout)\n'
fi

# T11: the deny policy lives in the core (`policy`, read by the harness hooks). It only allows
# (exit 0, no output) or denies (exit 5, one "denied:" line), never prints a changed command.
if [[ -n "$TIMEOUT_BIN" && -r /proc/self/environ ]]; then
  PR="$(tmp_dir)"; mkdir -p "$PR/root" "$PR/n"
  pol() { NEOGO_ARTIFACT_ROOT="${P_ROOT:-$PR/root}" NEOGO_TOOL=claude-code NEOGO_PLAN=t11 "$A" "$@"; }
  # decide <id> <command> — sets P_RC and P_OUT.
  decide() { P_OUT="$(printf '%s' "$2" | pol policy --id "$1" --cwd "$PR/n")"; P_RC=$?; }
  denied() { [[ "$P_RC" == 5 && "$P_OUT" == 'denied: '* && "$P_OUT" != *$'\n'* ]] && echo 1 || echo 0; }
  allowed() { [[ "$P_RC" == 0 && -z "$P_OUT" ]] && echo 1 || echo 0; }
  "$TIMEOUT_BIN" 60 sleep 300 & p_live=$!; PROC_PIDS+=("$p_live")   # untagged stand-in for a live harness
  true & p_dead=$!; wait "$p_dead"
  pol session-begin --session pa --harness-pid "$p_live" > /dev/null 2>&1
  pa_x="$(pol agent-begin --session pa --agent x 2>&1)"; pa_x="${pa_x#*$'\t'}"
  pb="$(pol session-begin --session pb --harness-pid "$p_dead" 2>&1)"; pb="${pb#*$'\t'}"
  pc="$(pol session-begin --session pc --harness-pid "$p_dead" 2>&1)"; pc="${pc#*$'\t'}"
  NEOGO_ART_ID=pc/w "$TIMEOUT_BIN" 60 sleep 300 & PROC_PIDS+=("$!")   # pc's harness died, its tagged work lives
  sleep 0.2
  decide pb 'while pgrep -f "node --test"; do sleep 1; done'
  assert 'policy denies pgrep -f in a while loop and points to procs --id' "$([[ "$(denied)" == 1 && "$P_OUT" == *'neogo-artifacts procs --id pb'* ]] && echo 1 || echo 0)"
  decide pb 'until ! pkill --full server >/dev/null; do :; done'
  assert 'policy denies pkill --full in an until loop' "$(denied)"
  decide pb 'pgrep -f "node --test"'
  assert 'policy allows a plain pgrep -f (no loop)' "$(allowed)"
  decide pb 'while true; do pgrep -x node; sleep 1; done'
  assert 'policy allows pgrep without -f in a loop' "$(allowed)"
  decide pa/x "rm -rf '$pa_x'/*"
  assert 'policy allows rm -rf of the caller'"'"'s own scratch' "$(allowed)"
  decide pb "rm -rf $pa_x"
  assert 'policy denies rm -rf of the scratch of another live agent' "$([[ "$(denied)" == 1 && "$P_OUT" == *"'pa/x'"* ]] && echo 1 || echo 0)"
  decide pb "cd / && rm -r -f ${pa_x%/*}/*"
  assert 'policy denies rm -r -f of a directory holding a live agent'"'"'s scratch' "$(denied)"
  decide pa "rm -rf $pb"
  assert 'policy allows rm -rf of the scratch of another, dead session' "$(allowed)"
  decide pa "rm -rf $pc"
  assert 'policy denies rm -rf of a session whose harness died while its tagged work lives' "$(denied)"
  # T11 f: without a TTY, rm -r deletes what rm -rf deletes — every recursive rm is checked.
  decide pb "rm -r $pa_x"
  assert 'policy denies rm -r (no -f) of the scratch of another live agent' "$(denied)"
  decide pb "rm -R $pa_x"
  assert 'policy denies rm -R (no -f) of the scratch of another live agent' "$(denied)"
  decide pb "rm --recursive -v $pa_x"
  assert 'policy denies rm --recursive (no -f) of the scratch of another live agent' "$(denied)"
  # T11 g: ~, ~/…, $VAR and ${VAR} resolve from the caller's environment.
  HOME="${pa_x%/*}" decide pb "rm -rf ~/${pa_x##*/}"
  assert 'policy resolves ~/ from the caller'"'"'s HOME and denies' "$(denied)"
  HOME="$pa_x" decide pb 'rm -r ~'
  assert 'policy resolves a bare ~ from the caller'"'"'s HOME and denies' "$(denied)"
  TMPDIR="${pa_x%/*}" decide pb 'rm -rf $TMPDIR/'"${pa_x##*/}"
  assert 'policy resolves $TMPDIR from the caller'"'"'s environment and denies' "$(denied)"
  P_DIR="$pa_x" decide pb 'rm -rf ${P_DIR}'
  assert 'policy resolves ${VAR} from the caller'"'"'s environment and denies' "$(denied)"
  path="$pa_x" decide pb 'rm -rf $path'
  assert 'policy reads $path from the caller'"'"'s environment, not its own variables' "$(denied)"
  decide pb 'rm -rf $(cat /dev/null)/x'
  assert 'policy denies a recursive rm whose target uses $(...) and says why' "$([[ "$(denied)" == 1 && "$P_OUT" == *'command substitution'* ]] && echo 1 || echo 0)"
  decide pb 'rm -r `pwd`'
  assert 'policy denies a recursive rm whose target uses backticks and says why' "$([[ "$(denied)" == 1 && "$P_OUT" == *'command substitution'* ]] && echo 1 || echo 0)"
  # T11 t2 (QA round 2): what an agent writes by accident or habit. Relative targets follow a
  # cd/pushd in the same command; assignments in the command resolve; \rm, r\m, \/path and
  # $'…' are the plain words; --rec…, symlinks, braces, xargs rm and find -delete/-exec rm
  # are checked; an unresolvable target is denied while another live entry exists.
  # B-c1: an unquoted $D splits on blanks as in the shell, so any field that reaches denies; "$D" stays one word.
  P_S="${pa_x%/*}" P_L="${pa_x##*/}"; ln -s "$P_S" "$PR/n/lnk"
  for p_case in "cd $P_S && rm -rf *" "cd $P_S; rm -rf ./$P_L" "pushd $P_S; rm -rf $P_L" \
    "D=$pa_x; rm -rf \$D" "D=$pa_x rm -rf \$D" "export D=$pa_x; rm -rf \"\$D\"" \
    "\\rm -rf $pa_x" "r\\m -rf $pa_x" "rm -rf \\$pa_x" "rm -rf \$'$pa_x'" \
    "rm --rec $pa_x" "rm --recu -f $pa_x" "rm -rf lnk/$P_L" 'rm -rf lnk/' "rm -rf {$pa_x,/x}" \
    "find $pa_x -delete" "find $P_S -name $P_L -exec rm -rf {} +" "rm -rf \${P_UNSET:-$pa_x}" \
    "for d in $pa_x; do rm -rf \$d; done" \
    "f() { rm -rf $pa_x; }; f" "function f { rm -rf $pa_x; }; f" "cleanup() { rm -rf \"$pa_x\"; }; trap cleanup EXIT" \
    'echo $((1<<2))'$'\n'"rm -rf $pa_x" '(( n = 1 << 3 ))'$'\n'"rm -rf $pa_x" 'x=$((1<<2))'$'\n'"rm -rf $pa_x" \
    'let "n = 1 << 2"; let n=1<<2'$'\n'"rm -rf $pa_x" \
    "for d in build $pa_x; do rm -rf \"\$d\"; done" "for d in {build,$P_S}/$P_L; do rm -rf \$d; done" \
    "D=\"a $pa_x\"; rm -rf \$D" "for d in \"a $pa_x\"; do rm -rf \$d; done" "D=\"-rf $pa_x\"; rm \$D" "D=\"a  $P_S\"; rm -rf \${D}/$P_L"; do
    decide pb "$p_case"
    assert "policy denies: ${p_case//$'\n'/\\n}" "$([[ "$(denied)" == 1 && "$P_OUT" == *"reaches"* ]] && echo 1 || echo 0)"
  done
  for p_case in 'while \pgrep -f x; do sleep 1; done' 'while pgrep --f x; do sleep 1; done' \
    'while read p; do kill $p; done < <(pgrep -f srv)' 'f() { while pgrep -f x; do :; done; }; f' \
    'echo $((1<<2))'$'\n''while pgrep -f x; do :; done'; do
    decide pb "$p_case"
    assert "policy denies: $p_case" "$([[ "$(denied)" == 1 && "$P_OUT" == *'procs --id'* ]] && echo 1 || echo 0)"
  done
  # IFS (fail closed): every non-empty IFS= that is not a command prefix denies; each row is
  # followed by D="a:<live>"; rm -rf $D, which bash splits into a and <live>.
  ifs_deny=( 'IFS=:;' 'export IFS=:;' 'IFS=: D=x;' 'IFS+=:;' 'local IFS=:;' 'declare -g IFS=:;' 'readonly IFS=:;'
    'typeset -x IFS=:;' '{ IFS=:; };' 'true && IFS=: &&' $'IFS=:\n' "IFS=' ';" "IFS=\$'\n';" 'IFS="$X";' '! IFS=:;'
    'time IFS=:;' 'IFS=: 2>/dev/null;' 'IFS=: >f;'
    # M-f1
    'A=1 IFS=:;' 'if true; then IFS=:; fi;' 'for i in 1; do IFS=:; done;' 'export -- IFS=:;' 'builtin export IFS=:;'
    'command export IFS=:;' 'IFS=: arr=(a b);'
    # M-c1
    'if IFS=:; then :; fi;' 'while IFS=:; false; do :; done;' 'until IFS=:; true; do :; done;'
    'case x in x) IFS=:;; esac;' $'IFS=: # comment\n' 'IFS=x":";' 'IFS=":"x;' 'export A IFS=:;' 'declare -x A IFS=:;'
    'export "IFS=:";' "declare 'IFS=:';" 'export "IFS=: ";' 'A=$(true) IFS=:;' "A='a b' IFS=:;" '\export IFS=:;'
    'command -p export IFS=:;'
    # M-c2: a here-doc body is data, so an unpaired quote, ` or $( in it hides nothing after it; an
    # unpaired one in the command fails closed
    $'cat > n.txt <<E\ndon\'t\nE\nIFS=:;' $'cat > n.txt <<E\nsay "hi\nE\nIFS=:;' $'cat > n.txt <<E\nuse `x\nE\nIFS=:;'
    $'cat > n.txt <<E\n$(a\nE\nIFS=:;' $'cat > n.txt <<-E\n\tdon\'t\n\tE\nIFS=:;' $'cat > n.txt <<\'E\'\ndon\'t\nE\nIFS=:;'
    $'cat > n.txt <<"E"\ndon\'t\nE\nIFS=:;' $'cat <<A >a; cat <<B >b\ndon\'t\nA\nit\'s\nB\nIFS=:;' $'x=$(cat <<E\ndon\'t\nE\n); IFS=:;'
    # quotes or \ inside the name, \+newline, nameref, printf -v, read/mapfile into IFS
    'export I"FS"=:;' 'export IF\S=:;' 'declare -- "I""FS=:";' $'I\\\nFS=:;' 'declare -n r=IFS; r=:;' 'printf -v IFS %s :;'
    'read IFS <<< :;' 'mapfile -t IFS < f;' $'(( n = 1 << 3 ))\nIFS=:;'
    # loop variable, attached option, two-step nameref, ${IFS=x} and ${ …; } bodies (bash 5.3)
    'for IFS in :; do :; done;' 'select IFS in :; do break; done <<< 1;' 'printf -vIFS %s :;'
    'declare -n r; r=IFS; r=:;' 'typeset -n r; read r <<< IFS; r=:;' 'unset IFS; : ${IFS:=:};' ': "${IFS=:}";'
    'x=${ IFS=:; };' 'x=${| IFS=:; };' 'declare -n r; r+=IFS; r=:;'
    # arithmetic assignments and a {IFS} fd redirection
    ': $((IFS=5));' '((IFS=5));' ': $[IFS=5];' 'a[IFS=5]=1;' ': $((IFS += 1));' 'exec {IFS}>/dev/null;'
    '((IFS++));' '((++IFS));' '((IFS--));' ': $[++IFS];' 'a[IFS++]=1;' )
  # The $ before the IFS word: a function or a later loop iteration runs it under the new IFS.
  ifs_late=( 'f(){ rm -rf $D; }; IFS=:; f' 'for i in 1 2; do rm -rf $D; IFS=:; done' 'f(){ rm -rf $D; }; IFS=: f'
    'function f { rm -rf $D; }; IFS=: command f' 'f(){ rm -rf $D; }; g=f; IFS=: $g' 'f(){ rm -rf $D; }; IFS=: $(echo f)' )
  for p_case in "echo $pa_x | xargs rm -rf" 'rm -rf $1' 'rm -rf ${P_DIR%/*}' 'rm -rf ~nosuchuser-t11' \
    'cd -; rm -rf x' 'while read d; do rm -rf "$d"; done < list' 'for d in $(ls); do rm -rf "$d"; done' \
    'tmp=$(mktemp -d); rm -rf "$tmp"/..' 'tmp=$(ls -d x); rm -rf "$tmp"' 'tmp=$(mktemp -d | tee l); rm -rf "$tmp"' \
    'for d in "$@"; do rm -rf "$d"; done' "${ifs_deny[@]/%/ D=\"a:$pa_x\"; rm -rf \$D}" \
    "${ifs_late[@]/#/D=\"a:$pa_x\"; }"; do
    decide pb "$p_case"
    assert "policy denies an unresolvable target and says why: $p_case" "$([[ "$(denied)" == 1 && "$P_OUT" == *'cannot be resolved'* ]] && echo 1 || echo 0)"
  done
  for p_case in "git commit -m 'rm -rf /'" 'echo rm -r /' 'pgrep -f while' 'while :; do sleep 1; done; pgrep -f x' \
    "cat > f <<'EOF'"$'\n'"rm -rf $pa_x"$'\n''while pgrep -f x; do :; done'$'\n''EOF' "cd $P_S/../.. && rm -rf build" \
    'tmp=$(mktemp -d); rm -rf "$tmp"' 'tmp="$(mktemp -d -t x.XXXX)" && cd "$tmp" && rm -rf build' \
    'export W=`mktemp -d`; trap '"'"'rm -rf "$W"'"'"' EXIT; rm -rf "$W"/out' \
    'for d in build dist; do rm -rf "$d"; done' 'for d in {build,dist}/cache node_modules; do rm -rf ./$d; done' \
    "D=\"a $pa_x\"; rm -rf \"\$D\"" 'D="a b"; rm -rf $D' \
    'while IFS= read -r l; do echo "$l"; done < f; rm -rf build' 'IFS=: read -r a b < f; rm -rf build' \
    'git commit -m "fix IFS=: split"; rm -rf build' 'echo IFS=x; rm -rf build' "IFS=\$'\\n' files=(a b); rm -rf build" \
    'IFS=, read -ra arr <<< "$x"; rm -rf build' 'IFS=" " read -r a b <<< "$x"; rm -rf build' \
    'A=1 IFS=: read -r a b <<< "$x"; rm -rf build' "A=1 IFS=: printf %s \$D; rm -rf build" \
    'while IFS=: read -r a b; do echo "$a"; done < f; rm -rf build' "IFS='' ; D=build; rm -rf \$D" \
    'IFS=""; D=build; rm -rf $D' 'git commit -m "IFS=: x"; D=build; rm -rf $D' 'MYIFS=:; D=build; rm -rf $D' \
    'IFS=: 2>/dev/null read a; rm -rf build' \
    $'cat > n.txt <<E\nset IFS=: and read $x, it\'s fine\nE\nD=build; rm -rf $D' 'echo read IFS; declare r=IFS; D=build; rm -rf $D' \
    'for x in a IFS b; do D=build; rm -rf $D; done' 'f(){ IFS=, read -r a b < f; }; f; D=build; rm -rf $D' \
    'echo "${IFS:-x}"; D=build; rm -rf $D' 'IFS=, read -ra arr <<< "$x"; f() { :; }; D=build; rm -rf $D' \
    '[ "$IFS" = ":" ] && D=build; rm -rf $D' '(( ${#IFS} == 3 )); a[i]=x; D=build; rm -rf $D' '((MYIFS=5)); D=build; rm -rf $D'; do
    decide pb "$p_case"
    assert "policy allows: ${p_case%%$'\n'*}" "$(allowed)"
  done
  # A Node adapter spawns the core with stdio pipes, which are socketpairs: open(/dev/stdin)
  # fails there with ENXIO, so a read that reopens stdin made every Node hook fail open.
  if command -v node > /dev/null 2>&1; then
    P_OUT="$(NEOGO_ARTIFACT_ROOT="$PR/root" NEOGO_TOOL=claude-code NEOGO_PLAN=t11 node -e '
      const r = require("child_process").spawnSync(process.argv[1], ["policy", "--id", "pb", "--cwd", process.argv[2]],
        { input: "rm -rf " + process.argv[3], stdio: ["pipe", "pipe", "pipe"] });
      process.stdout.write(r.stdout); process.exitCode = r.status;' "$A" "$PR/n" "$pa_x" 2>&1)"; P_RC=$?
    assert 'policy denies a cross-session rm read from a Node spawn (socketpair stdin)' "$([[ "$(denied)" == 1 && "$P_OUT" == *"reaches"* ]] && echo 1 || echo 0)"
  else
    printf '  skip Node socketpair stdin case (needs node)\n'
  fi
  # Passo 7 + M-c1: latency is checked so that host load cannot fail the gate. Each run of the
  # subject is paired with a run of the baseline `rm -rf build` (same awk parse, same registry
  # read) after 3 warm-up pairs, so load slows both alike: the subject's median must stay within
  # a measured multiple of the baseline's (a superlinear parse or a probe per entry breaks it),
  # and its p95 under a safety ceiling far from the adapter's 3 s fail-open. Measured on 32
  # cores, ~600 processes (median ms subject/baseline, ratio, p95 ms; 2 runs idle, 2 under `yes` x32):
  #   mixed            idle 18-23/17-26 r 0.88-1.03 p95 30-38 · loaded 57-60/57-62 r 0.98-1.00 p95 87-89
  #   300-line heredoc idle 22-24/17-19 r 1.25-1.29 p95 37-40 · loaded 76-80/57-64 r 1.24-1.34 p95 101-113
  #   1000 dead        idle 29-35/22-33 r 1.08-1.28 p95 50-54 · loaded 103-115/82-93 r 1.23-1.25 p95 155-173
  # Limits: ratio <= 3 (2.2x the worst 1.34); p95 < 1000 ms (5.8x the worst 173 ms, 3x under the 3 s).
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    # p_lat <runs> <cmd>… — pairs each subject run with a baseline run; sets P50/P95/B50 (ms, one
    # decimal), P_RATIO (P50/B50, two decimals) and P_BAD (1 when a run was neither allow nor deny).
    # The baseline is `rm -rf build`; with P_BASE_ROOT set it is the same subject over that root.
    p_one() { local t0 t1; t0="${EPOCHREALTIME/[.,]/}"; printf '%s' "$1" | pol policy --id pb --cwd "$PR/n" > /dev/null || [[ $? == 5 ]] || P_BAD=1; t1="${EPOCHREALTIME/[.,]/}"; P_US=$(( t1 - t0 )); }
    p_lat() {
      local runs="$1" i; shift; local -a us=() bs=(); P_BAD=0
      for (( i = -3; i < runs; i++ )); do
        if [[ -n "${P_BASE_ROOT:-}" ]]; then P_ROOT="$P_BASE_ROOT" p_one "${@:(i + 3) % $# + 1:1}"; else p_one 'rm -rf build'; fi
        (( i < 0 )) || bs+=("$P_US")
        p_one "${@:(i + 3) % $# + 1:1}"; (( i < 0 )) || us+=("$P_US")
      done
      read -r P50 P95 B50 P_RATIO < <({ printf 's %s\n' "${us[@]}"; printf 'b %s\n' "${bs[@]}"; } | sort -k1,1 -k2,2n | LC_ALL=C awk '
        { v[$1, ++n[$1]] = $2 }
        END { s50 = v["s", int(n["s"] * 0.5 + 0.999)]; s95 = v["s", int(n["s"] * 0.95 + 0.999)]; b50 = v["b", int(n["b"] * 0.5 + 0.999)]
              printf "%.1f %.1f %.1f %.2f\n", s50 / 1000, s95 / 1000, b50 / 1000, s50 / (b50 ? b50 : 1) }')
    }
    # p_ok <max-ratio> <ceiling-ms> — 1 when every run decided, P_RATIO <= max and P95 < ceiling.
    p_ok() { LC_ALL=C awk -v bad="$P_BAD" -v r="$P_RATIO" -v m="$1" -v p="$P95" -v c="$2" 'BEGIN { print (bad == 0 && r <= m && p < c) ? 1 : 0 }'; }
    p_info() { printf '  info policy %s: median %s ms (baseline %s ms, ratio %s), p95 %s ms\n' "$1" "$P50" "$B50" "$P_RATIO" "$P95"; }
    # p_doc <lines> — a heredoc of that many lines that names rm/pgrep and IFS=: with $x (the parser and
    # the IFS check run), then a real rm.
    p_doc() { local i out="cat > notes.md <<'EOF'"$'\n'; for (( i = 0; i < $1; i++ )); do out+="step $i: rm -rf $pa_x, then pgrep -f x in a while loop; set IFS=: and read \$x; format the terminal"$'\n'; done; printf '%sEOF\nrm -rf %s\n' "$out" "$pa_x"; }
    p_lat 60 'while pgrep -f x; do sleep 1; done' "rm -rf $pa_x" "rm -rf $pb" "rm -rf $pc" 'ls -la' "rm -rf ${pa_x%/*}/*" "cd ${pa_x%/*} && rm -rf *" "D=$pa_x; rm -rf \$D"
    p_info 'over 60 mixed decisions'
    assert "policy decision path: every run a decision, median <= 3 x baseline, p95 < 1000 ms (ratio ${P_RATIO}, p95 ${P95} ms)" "$(p_ok 3 1000)"
    p_lat 50 "$(p_doc 300)"
    p_info 'over 50 runs of a 300-line heredoc'
    assert "policy on a 300-line heredoc: median <= 3 x baseline, p95 < 1000 ms (ratio ${P_RATIO}, p95 ${P95} ms)" "$(p_ok 3 1000)"
    p_echo="rm -rf build"; for (( i = 0; i < 2000; i++ )); do p_echo+=$'\n''echo $HOME/x'; done
    P95=0; P_BAD=0; for p_case in "$(p_doc 2000)" "$p_echo" "$(p_doc 2000)" "$p_echo"; do p_one "$p_case"; (( P_US / 1000 > P95 )) && P95=$(( P_US / 1000 )); done
    printf '  info policy max = %s ms over 4 runs of a 2000-line heredoc and 2000 command lines\n' "$P95"
    assert "policy decides a 2000-line heredoc and 2000 command lines in < 2 s each, far inside the 10 s hook timeout (got ${P95} ms)" "$([[ $P_BAD == 0 && "$P95" -lt 2000 ]] && echo 1 || echo 0)"
    # Rodada 3 (QA: a 60 KB here-doc with IFS=: and $x took > 3 s, the adapters killed the policy and
    # allowed everything): a literal rm of a live path denies before the IFS check; over _IFS_MAX
    # bytes a non-empty IFS= denies without tokenizing; under it the here-doc body is skipped.
    p_doc_1="$(p_doc 1)"; p_doc_2="$(p_doc 2)"; p_one_line=$(( ${#p_doc_2} - ${#p_doc_1} ))
    p_big="$(p_doc $(( 61440 / p_one_line + 1 )))"; p_small="$(p_doc $(( 6144 / p_one_line )))"
    p_lit="$p_big" p_cap="${p_big%$'\n'rm -rf *}"$'\nD=build; rm -rf $D' p_tok="${p_small%$'\n'rm -rf *}"$'\nD=build; rm -rf $D'
    for p_kind in lit cap tok; do
      p_case="p_$p_kind"; p_case="${!p_case}"
      t0="${EPOCHREALTIME/[.,]/}"; decide pb "$p_case"; t1="${EPOCHREALTIME/[.,]/}"; P_US=$(( (t1 - t0) / 1000 ))
      case $p_kind in
        lit) want="$([[ "$(denied)" == 1 && "$P_OUT" == *reaches* ]] && echo 1 || echo 0)"; what='denies the literal rm' ;;
        cap) want="$([[ "$(denied)" == 1 && "$P_OUT" == *'IFS assignment'* ]] && echo 1 || echo 0)"; what='denies rm -rf $D over the size cap' ;;
        tok) want="$(allowed)"; what='allows rm -rf $D (here-doc body skipped)' ;;
      esac
      assert "policy on a ${#p_case}-byte here-doc with IFS=: and \$x $what in < 1 s (got ${P_US} ms)" "$([[ $want == 1 && $P_US -lt 1000 ]] && echo 1 || echo 0)"
    done
    assert "the big here-doc is at least 60 KB (${#p_big} bytes) and the small one under the 8 KB cap (${#p_small})" "$([[ ${#p_big} -ge 61440 && ${#p_small} -lt 8192 ]] && echo 1 || echo 0)"
    # Under the cap, each IFS word walks its statement; ~1300 of them took ~10 s (adapter fail-open).
    p_case="$(printf 'IFS=: %.0s' {1..1300})cmd"$'\nD=build; rm -rf $D'
    t0="${EPOCHREALTIME/[.,]/}"; decide pb "$p_case"; t1="${EPOCHREALTIME/[.,]/}"; P_US=$(( (t1 - t0) / 1000 ))
    assert "policy on ${#p_case} bytes of IFS=: prefixes denies rm -rf \$D in < 1 s (got ${P_US} ms)" "$([[ "$(denied)" == 1 && $P_US -lt 1000 ]] && echo 1 || echo 0)"
    # M-n3 + B-c2: 1 000 active entries of dead sessions (a reap that lags), each with its own
    # harness PID (above pid_max, so none runs), cost one registry pass, not one /proc probe each.
    # B-d1: each run is paired with the same command over a copy of the registry WITHOUT the 1000
    # entries, so a per-entry cost shows in the ratio (a shared big registry would hide it).
    p_reg="$PR/root/registry.tsv"; cp "$p_reg" "$p_reg.keep"; cp -a "$PR/root" "$PR/root-small"
    awk -v d="$PR/dead" 'BEGIN { for (i = 0; i < 1000; i++)
      printf "d%d\tscratch\tt\tt\t%s/d%d\t1\t9999999999\t0\tactive\t0\td%d\t\t%d\t\n", i, d, i, i, 4194305 + i }' >> "$p_reg"
    P_OUT="$(printf 'rm -rf %s' "$PR/dead" | "$TIMEOUT_BIN" 3 env NEOGO_ARTIFACT_ROOT="$PR/root" NEOGO_TOOL=claude-code NEOGO_PLAN=t11 "$A" policy --id pb --cwd "$PR/n")"; P_RC=$?
    if [[ "$(allowed)" == 1 ]]; then
      P_BASE_ROOT="$PR/root-small" p_lat 60 "rm -rf $PR/dead" "rm -rf $PR/dead/d999" 'rm -rf $1' "rm -rf ${pa_x%/*}/*"
      p_info 'over 60 runs with 1000 dead entries (distinct harness PIDs; baseline = same command without them)'
      # No live owner, so a reaching decision also pays one grep over every /proc/*/environ.
      assert "policy with 1000 dead registry entries: median <= 3 x the same command without them, p95 < 1000 ms (ratio ${P_RATIO}, p95 ${P95} ms)" "$(p_ok 3 1000)"
      decide pb 'rm -rf $1'
      assert 'policy still denies an unresolvable target behind 1000 dead entries' "$(denied)"
    else
      fail "policy allows rm -rf of 1000 dead entries within 3 s (rc=$P_RC)"
    fi
    mv "$p_reg.keep" "$p_reg"; rm -rf -- "$PR/root-small"
  else
    printf '  skip policy latency case (needs bash 5 EPOCHREALTIME)\n'
  fi
  kill_procs
  rm -rf -- "$PR"
else
  printf '  skip T11 policy cases (needs /proc and timeout)\n'
fi

if [[ "$failed" -ne 0 ]]; then
  printf 'FAIL: %s case(s) failed\n' "$failed" >&2
  exit 1
fi
printf 'PASS: artifacts policy (%s cases)\n' "$passed"
