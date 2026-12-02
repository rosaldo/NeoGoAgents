#!/usr/bin/env bash
# Regression coverage for install.sh agent-selection validation.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
INSTALLER="$SCRIPT_DIR/install.sh"
ARTIFACTS="$SCRIPT_DIR/artifacts.sh"
info="$("$ARTIFACTS" sandbox --label test-agent-selection --purpose "agents-file fixture")"
IFS=$'\t' read -r ART_ID SANDBOX_ROOT ART_ROOT ART_OWNED _ _ <<< "$info"   # sandbox prints six fields
export NEOGO_ARTIFACT_ROOT="$ART_ROOT"
AGENTS_FILE="$SANDBOX_ROOT/agents.txt"
artifacts_cleanup() {
  "$ARTIFACTS" end "$ART_ID" >/dev/null 2>&1 || true
  "$ARTIFACTS" reap --older-than 0 --id "$ART_ID" >/dev/null 2>&1 || true
  if [[ "$ART_OWNED" == 1 ]]; then rm -rf -- "$ART_ROOT"; fi
}
trap artifacts_cleanup EXIT

set +e
output="$($INSTALLER --tool claude-code --agent definitely-not-an-agent --dry-run 2>&1)"
status=$?
set -e
[[ "$status" -ne 0 ]] || {
  printf 'Unknown --agent selection unexpectedly succeeded:\n%s\n' "$output" >&2
  exit 1
}
[[ "$output" == *"Unknown agent"* ]] || {
  printf 'Unknown --agent selection did not explain the error:\n%s\n' "$output" >&2
  exit 1
}

printf '%s\n' 'definitely-not-an-agent' > "$AGENTS_FILE"
set +e
output="$($INSTALLER --tool claude-code --agents-file "$AGENTS_FILE" --dry-run 2>&1)"
status=$?
set -e
[[ "$status" -ne 0 ]] || {
  printf 'Unknown agents-file entry unexpectedly succeeded:\n%s\n' "$output" >&2
  exit 1
}
[[ "$output" == *"in agents-file"* ]] || {
  printf 'Unknown agents-file entry did not identify its source:\n%s\n' "$output" >&2
  exit 1
}

output="$($INSTALLER --tool claude-code --agent 'Developer Tooling Engineer' --dry-run 2>&1)"
[[ "$output" == *"Agents:  1"* ]] || {
  printf 'Valid display-name selection did not resolve to one agent:\n%s\n' "$output" >&2
  exit 1
}

echo "PASS: install.sh rejects unknown agent selections and accepts display names"
