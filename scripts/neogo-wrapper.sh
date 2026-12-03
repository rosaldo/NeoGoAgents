#!/usr/bin/env bash
# neogo-agents-wrapper — installed by NeoGoAgents install.sh as $HOME/bin/<name>, one per launcher.bins name in tools.json.
#
# Runs the real binary of the same name under `neogo-artifacts exec`, so the whole session
# gets its own TMPDIR/caches and NEOGO_ART_ID, and its leftover processes and scratch are
# cleaned when it exits. The real binary is the first one in PATH that is not this file,
# not in this directory and not another NeoGoAgents wrapper (so no recursion, no loop).
# A PATH entry that is not absolute (".", "", relative) or a directory/binary writable by
# group or others is skipped with a warning. If the launcher fails before the real binary
# starts (missing, broken, invalid root), the real binary runs unmanaged, with a warning; it
# never runs twice. Remove with: install.sh --uninstall-artifacts
set -euo pipefail

name="${0##*/}"
self_dir="$(cd "${0%/*}" && pwd -P)"
tool=''  # set by install.sh: the tools.json id of the integration this shortcut runs
tool="${tool:-$name}"

warn() { printf 'neogo: warning: %s\n' "$*" >&2; }
# writable_by_others <path> — group or other write bit (ls -L: follows symlinks, portable).
writable_by_others() {
  local mode
  mode="$(ls -ldL -- "$1" 2>/dev/null)" || return 0   # unreadable mode: do not trust it
  [[ "${mode:5:1}" == w || "${mode:8:1}" == w ]]
}

real='' dir='' line=''
set -f   # a glob in PATH is a literal directory name
IFS=':'
for dir in $PATH; do
  [[ -f "${dir:-.}/$name" && -x "${dir:-.}/$name" ]] || continue
  if [[ "$dir" != /* ]]; then
    warn "skipping PATH entry '${dir:-<empty>}' for $name (not an absolute path)"; continue
  fi
  [[ "$dir" -ef "$self_dir" || "$dir/$name" -ef "$0" ]] && continue
  # Builtins only (no grep/head that could be missing and fail open): line 2 holds the marker.
  line=""; { IFS= read -r line; IFS= read -r line; } < "$dir/$name" 2>/dev/null || true
  [[ "$line" == '# neogo-agents-wrapper'* ]] && continue
  if writable_by_others "$dir" || writable_by_others "$dir/$name"; then
    warn "skipping $dir/$name (it or its directory is writable by group or others)"; continue
  fi
  real="$dir/$name"; break
done
unset IFS
set +f

if [[ -z "$real" ]]; then
  printf 'neogo: no real %s found in PATH (skipped the NeoGoAgents wrapper in %s) — install %s, or remove the wrappers: install.sh --uninstall-artifacts\n' \
    "$name" "$self_dir" "$name" >&2
  exit 127
fi
# Already inside a launcher (a harness started from a managed shell): the outer one cleans up.
[[ -z "${NEOGO_ART_ID:-}" ]] || exec "$real" "$@"
mdir='' mark='' mdir_id='' sig=0 signame='' started='' lpid=''
# private_dir <dir> — a directory (not a symlink) owned by us with mode 700 and no ACL.
private_dir() {
  local m
  [[ -d "$1" && ! -L "$1" && -O "$1" ]] && m="$(ls -ld -- "$1" 2>/dev/null)" && [[ "$m" == drwx------[\ .@]* ]]
}
# ours — the marker directory is still the one we created: same inode, ours, 700, not a symlink.
ours() { [[ -n "$mdir_id" ]] && private_dir "$mdir" && [[ "$(ls -di -- "$mdir" 2>/dev/null)" == "$mdir_id" ]]; }
# Cleanup touches the marker directory only while it is still ours, and never recursively: a
# directory swapped in under that name (another one of ours, renamed there) is left alone.
# It never fails the wrapper nor changes its exit status. A signal right after mktemp, before
# the inode is recorded, still removes the directory: rmdir only removes it while empty.
cleanup() {
  if [[ -z "$mdir_id" ]]; then [[ -z "$mdir" ]] || rmdir -- "$mdir" 2>/dev/null || true; return 0; fi
  ! ours || { rm -f -- "$mark"; rmdir -- "$mdir"; } 2>/dev/null || true
}
unmanaged() { (( sig == 0 )) || exit "$sig"; cleanup; warn "$1 — running $real unmanaged (reinstall: install.sh)"; exec "$real" "${@:2}"; }
# A signal before the launcher starts is recorded and ends the wrapper once the marker
# directory is known (so EXIT removes it), and nothing runs. Once the launcher started, the
# signal is passed on to the launcher (which stops CMD), and the wrapper exits 128+n with
# nothing started by it. EXIT cleans the marker directory in all cases.
on_signal() {
  sig="$1" signame="$2"
  [[ -n "$started" ]] || return 0   # setup: a $(…) read resumes, the check after it exits
  [[ -z "$lpid" ]] || kill -s "$2" "$lpid" 2>/dev/null || true
}
trap cleanup EXIT
trap 'on_signal 129 HUP' HUP; trap 'on_signal 130 INT' INT; trap 'on_signal 143 TERM' TERM
[[ -x "$self_dir/neogo-artifacts" ]] || unmanaged "$self_dir/neogo-artifacts is missing" "$@"
# The launcher deletes the marker right before it starts the real binary: if it is still there
# when the launcher returns, the launcher failed before the start and nothing ran yet. It lives
# in a private directory (700, ours) so no other user can recreate, swap or pin it; a directory
# that is no longer the one we created (removed, replaced, a symlink) counts as "started".
mdir="$(mktemp -d "${TMPDIR:-/tmp}/neogo-wrap.XXXXXX" 2>/dev/null)" && mdir_id="$(ls -di -- "$mdir")" \
  && chmod 700 "$mdir" && mark="$mdir/mark" && : > "$mark" \
  || unmanaged "cannot create a private marker directory in ${TMPDIR:-/tmp}" "$@"
(( sig == 0 )) || exit "$sig"
# In the background so a signal to this PID is handled now (a foreground child defers the trap).
# Without job control a background child ignores INT/QUIT and reads /dev/null: undo both.
started=1
( trap - INT QUIT; NEOGO_WRAP_MARK="$mark" NEOGO_TOOL="${NEOGO_TOOL:-$tool}" exec "$self_dir/neogo-artifacts" exec -- "$real" "$@" ) <&0 &
lpid=$!
[[ -z "$signame" ]] || kill -s "$signame" "$lpid" 2>/dev/null || true
# wait returns >128 when a trapped signal interrupts it: wait again while the launcher runs.
while :; do
  rc=0; wait "$lpid" || rc=$?
  (( rc > 128 )) && kill -0 "$lpid" 2>/dev/null || break
done
if [[ -f "$mark" && ! -L "$mark" ]] && ours; then
  (( sig == 0 )) || exit "$sig"   # stopped by a signal before the start: do not start it now
  unmanaged "$self_dir/neogo-artifacts failed before starting $name (exit $rc)" "$@"
fi
(( sig == 0 )) || exit "$sig"
exit "$rc"
