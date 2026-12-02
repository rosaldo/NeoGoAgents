#!/usr/bin/env bash
# neogo-agents-wrapper — installed by NeoGoAgents install.sh as $HOME/bin/{claude,opencode,codex}.
#
# Runs the real binary of the same name under `neogo-artifacts exec`, so the whole session
# gets its own TMPDIR/caches and NEOGO_ART_ID, and its leftover processes and scratch are
# cleaned when it exits. The real binary is the first one in PATH that is not this file,
# not in this directory and not another NeoGoAgents wrapper (so no recursion, no loop).
# A PATH entry that is not absolute (".", "", relative) or a directory/binary writable by
# group or others is skipped with a warning. If the launcher fails before the real binary
# starts (missing, broken, invalid root), the real binary runs unmanaged, with a warning.
# Remove with: install.sh --uninstall-artifacts
set -euo pipefail

name="${0##*/}"
self_dir="$(cd "${0%/*}" && pwd -P)"
case "$name" in claude) tool=claude-code ;; *) tool="$name" ;; esac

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
unmanaged() { warn "$1 — running $real unmanaged (reinstall: install.sh)"; exec "$real" "${@:2}"; }
[[ -x "$self_dir/neogo-artifacts" ]] || unmanaged "$self_dir/neogo-artifacts is missing" "$@"
# The launcher deletes this marker right before it starts the real binary: if the marker is
# still there when the launcher returns, it failed before the start, and nothing ran yet.
mark="$(mktemp "${TMPDIR:-/tmp}/neogo-wrap.XXXXXX" 2>/dev/null)" \
  || unmanaged "cannot create a marker file in ${TMPDIR:-/tmp}" "$@"
rc=0
NEOGO_WRAP_MARK="$mark" NEOGO_TOOL="${NEOGO_TOOL:-$tool}" "$self_dir/neogo-artifacts" exec -- "$real" "$@" || rc=$?
if [[ -e "$mark" ]]; then
  rm -f -- "$mark"
  unmanaged "$self_dir/neogo-artifacts failed before starting $name (exit $rc)" "$@"
fi
exit "$rc"
