#!/usr/bin/env bash
# neogo-agents-wrapper — installed by NeoGoAgents install.sh as $HOME/bin/{claude,opencode,codex}.
#
# Runs the real binary of the same name under `neogo-artifacts exec`, so the whole session
# gets its own TMPDIR/caches and NEOGO_ART_ID, and its leftover processes and scratch are
# cleaned when it exits. The real binary is the first one in PATH that is not this file,
# not in this directory and not another NeoGoAgents wrapper (so no recursion, no loop).
# Remove with: install.sh --uninstall-artifacts
set -euo pipefail

name="${0##*/}"
self_dir="$(cd "${0%/*}" && pwd -P)"
case "$name" in claude) tool=claude-code ;; *) tool="$name" ;; esac

real='' dir='' line=''
IFS=':'
for dir in $PATH; do
  [[ -n "$dir" && -f "$dir/$name" && -x "$dir/$name" ]] || continue
  [[ "$dir" -ef "$self_dir" || "$dir/$name" -ef "$0" ]] && continue
  # Builtins only (no grep/head that could be missing and fail open): line 2 holds the marker.
  line=""; { IFS= read -r line; IFS= read -r line; } < "$dir/$name" 2>/dev/null || true
  [[ "$line" == '# neogo-agents-wrapper'* ]] && continue
  real="$dir/$name"; break
done
unset IFS

if [[ -z "$real" ]]; then
  printf 'neogo: no real %s found in PATH (skipped the NeoGoAgents wrapper in %s) — install %s, or remove the wrappers: install.sh --uninstall-artifacts\n' \
    "$name" "$self_dir" "$name" >&2
  exit 127
fi
# Already inside a launcher (a harness started from a managed shell): the outer one cleans up.
[[ -z "${NEOGO_ART_ID:-}" ]] || exec "$real" "$@"
if [[ ! -x "$self_dir/neogo-artifacts" ]]; then
  printf 'neogo: warning: %s/neogo-artifacts is missing — running %s without artifact management (reinstall: install.sh)\n' \
    "$self_dir" "$real" >&2
  exec "$real" "$@"
fi
NEOGO_TOOL="${NEOGO_TOOL:-$tool}" exec "$self_dir/neogo-artifacts" exec -- "$real" "$@"
