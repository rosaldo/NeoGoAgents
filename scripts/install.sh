#!/usr/bin/env bash
#
# --- USAGE-START ---  (sentinel for usage(); do not remove)
# install.sh -- Install NeoGoAgents agents into your local agentic tool(s).
#
# Converts the source agents into each selected tool's format on demand
# (adapters/<tool>/, re-rendered when missing or stale) and copies the
# result to that tool's config directory. One command does both steps: there is
# no separate converter to run first.
#
# Usage:
#   ./scripts/install.sh [scope] [selection] [mode] [behavior]
#   Bare invocation installs all tools available in the selected scope
#   (interactive when a TTY). Supported scopes: user (default) and project.
#
# Scope (tools.json owns scope.user/scope.project and dest[scope]):
#   --scope user          Install where the tool reads user-wide config (default)
#   --scope project       Install into the current project directory
#                         No other scope is supported in this release.
#
# Tools (destination shown for the default user scope):
#   claude-code  -- ~/.claude/agents/          (or .claude/agents/ in project scope)
#   copilot      -- ~/.github/agents/ + ~/.copilot/agents/ (project: .github/agents/)
#   antigravity  -- ~/.gemini/config/skills/   (project: .agents/skills/)
#   gemini-cli   -- ~/.gemini/agents/          (project: .gemini/agents/)
#   opencode     -- ~/.config/opencode/agents/ (project: .opencode/agents/)
#   cursor       -- project only: .cursor/rules/
#   aider        -- project only: CONVENTIONS.md
#   windsurf     -- project only: .windsurfrules
#   openclaw     -- ~/.openclaw/neogoagents/  (an old ~/.openclaw/agency-agents/ install is migrated)
#   qwen         -- ~/.qwen/agents/            (project: .qwen/agents/)
#   zcode        -- ~/.zcode/agents/           (project: .zcode/agents/)
#   codex        -- ~/.codex/agents/           (project: .codex/agents/)
#   osaurus      -- ~/.osaurus/skills/
#   kimi         -- ~/.config/kimi/agents/
#   hermes       -- ~/.hermes/plugins/neogoagents-router/ and enable it (replaces our old agency-agents-router)
#   vibe         -- ~/.vibe/agents/ + ~/.vibe/prompts/ (same paths under .vibe/ in project)
#   all          -- Install every tool available in the selected scope (default)
#
# Selection (compose freely; empty = everything in scope):
#   --tool <a,b>          Only these tools (out-of-scope tools are warned and skipped)
#   --division <a,b>      Only these teams/divisions (comma-separated)
#   --agent <slug,slug>   Only these specific agents
#   --agents-file <path>  Agents listed in a file, one slug/name per line, # comments
#                         ok (format and example: README.md, "Pick agents from a file")
#
# Mode:
#   --path <dir>          Override the destination (wins over scope defaults and
#                         every per-tool env var; single shared destination)
#
# Behavior:
#   --interactive         Show the interactive wizard (default when run in a terminal)
#   --no-interactive      Skip the wizard, install all detected tools
#   --convert-only        Regenerate integration files for the selected tools and
#                         exit without installing anything
#   --dry-run             Print the plan and exit without writing anything
#   --replace-statusline  Replace a status line you already configured in a harness
#                         (default: keep it and warn). Replaced values are saved to
#                         <settings file>.neogo-statusline.bak. See
#                         docs/adapters/statusline.md
#   --uninstall-artifacts  Remove what the installer put in $HOME/bin (neogo-artifacts
#                         and the harness wrappers of tools.json launcher.bins, as listed in
#                         $HOME/bin/.neogo-agents-bin) and the artifacts registration
#                         of the selected tools (the lookup one stays); with --dry-run,
#                         only print it
#   --uninstall-lookup    Remove the Maestro lookup adapter of the selected tools:
#                         its registration block and its installed copy, never the
#                         artifacts registration (with
#                         --dry-run, only print what would be removed)
#   --list [tools|teams|agents]   List and exit
#   --parallel            Install tools in parallel (output buffered per tool)
#   --jobs N              Max parallel jobs (default: nproc or 4)
#   --help                Show this help
#
# Exit codes: 0 installed · 1 error · 2 usage · 3 installed, but a Claude Code
#   skill or a $HOME/bin file was refused (a file NeoGoAgents did not install holds its name,
#   or the skill's prebuilt binary could not be installed: its previous version is kept)
#
# Env: CLAUDE_CONFIG_DIR, COPILOT_AGENT_DIR, CURSOR_RULES_DIR, GEMINI_AGENTS_DIR,
#      OPENCODE_AGENTS_DIR, OPENCLAW_DIR, QWEN_AGENTS_DIR, ZCODE_AGENTS_DIR,
#      CODEX_AGENTS_DIR, OSAURUS_SKILLS_DIR, HERMES_HOME, HERMES_PLUGIN_DIR,
#      VIBE_HOME override the tools.json destinations when --path is absent.
#
# Examples:
#   ./scripts/install.sh                          # all 13 user-scope tools
#   ./scripts/install.sh --scope project          # all 12 project-scope tools
#   ./scripts/install.sh --tool cursor --scope project
#   ./scripts/install.sh --scope user --dry-run   # exact destinations, no writes
#
# --- USAGE-END ---  (sentinel for usage(); do not remove)
# Platform support:
#   Linux, macOS (requires bash 3.2+), Windows Git Bash / WSL

set -euo pipefail

# ---------------------------------------------------------------------------
# Colours -- only when stdout supports color
# ---------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-}" != "dumb" ]]; then
  C_GREEN=$'\033[0;32m'
  C_YELLOW=$'\033[1;33m'
  C_RED=$'\033[0;31m'
  C_CYAN=$'\033[0;36m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_RESET=$'\033[0m'
else
  C_GREEN=''; C_YELLOW=''; C_RED=''; C_CYAN=''; C_BOLD=''; C_DIM=''; C_RESET=''
fi

ok()     { printf "${C_GREEN}[OK]${C_RESET}  %s\n" "$*"; }
warn()   { printf "${C_YELLOW}[!!]${C_RESET}  %s\n" "$*"; }
err()    { printf "${C_RED}[ERR]${C_RESET} %s\n" "$*" >&2; }
header() { printf "\n${C_BOLD}%s${C_RESET}\n" "$*"; }
dim()    { printf "${C_DIM}%s${C_RESET}\n" "$*"; }

# Progress bar: [=======>    ] 3/8 (tqdm-style)
progress_bar() {
  local current="$1" total="$2" width="${3:-20}" i filled empty
  (( total > 0 )) || return
  filled=$(( width * current / total ))
  empty=$(( width - filled ))
  printf "\r  ["
  for (( i=0; i<filled; i++ )); do printf "="; done
  if (( filled < width )); then printf ">"; (( empty-- )); fi
  for (( i=0; i<empty; i++ )); do printf " "; done
  printf "] %s/%s" "$current" "$total"
  [[ -t 1 ]] || printf "\n"
}

# ---------------------------------------------------------------------------
# Box drawing -- pure ASCII, fixed 52-char wide
#   box_top / box_mid / box_bot  -- structural lines
#   box_row <text>               -- content row, right-padded to fit
# ---------------------------------------------------------------------------
BOX_INNER=48   # chars between the two | walls

box_top() { printf "  +"; printf '%0.s-' $(seq 1 $BOX_INNER); printf "+\n"; }
box_bot() { box_top; }
box_sep() { printf "  |"; printf '%0.s-' $(seq 1 $BOX_INNER); printf "|\n"; }
strip_ansi() {
  awk '{ gsub(/\033\[[0-9;]*m/, ""); print }' <<< "$1"
}
box_row() {
  # Strip ANSI escapes when measuring visible length
  local raw="$1"
  local visible
  visible="$(strip_ansi "$raw")"
  local pad=$(( BOX_INNER - 2 - ${#visible} ))
  if (( pad < 0 )); then pad=0; fi
  printf "  | %s%*s |\n" "$raw" "$pad" ''
}
box_blank() { printf "  |%*s|\n" $BOX_INNER ''; }

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
AGENTS_ROOT="$REPO_ROOT/agents"
INTEGRATIONS="$REPO_ROOT/adapters"
# Converter output read by an install. An install points it at a scratch directory of its
# own (main), so installing never writes into the checkout; --convert-only keeps adapters/.
CONVERTED="$INTEGRATIONS"

# Shared helpers (get_field, agent_slug, slugify, incr, ANSI + TUI primitives)
# shellcheck source=lib.sh
. "$SCRIPT_DIR/lib.sh"

ALL_TOOLS=(claude-code copilot antigravity gemini-cli opencode openclaw cursor aider windsurf qwen zcode kimi codex osaurus hermes vibe)
# Tools whose install is rendered from source agents into adapters/<tool>/
# before copying. claude-code and copilot install the source .md verbatim and
# are deliberately absent. scripts/check-tools.sh compares this list to
# tools.json so a converter can never be added without its catalog entry.
CONVERT_TOOLS=(antigravity gemini-cli opencode cursor aider windsurf openclaw qwen zcode kimi codex osaurus hermes vibe)

# ---------------------------------------------------------------------------
# tools.json catalog — source of truth for tool list, scope and destinations.
#
# ALL_TOOLS above stays a flat, grep-able mirror because scripts/check-tools.sh
# (commit gate) compares it to tools.json. load_catalog() re-checks that mirror
# at runtime, so a stale copy fails loudly instead of installing from a list
# nobody maintains. No jq: the same uvx python already used by this installer
# parses the JSON once, into parallel bash arrays (bash 3.2 has no associative
# arrays).
# ---------------------------------------------------------------------------
CATALOG="$INTEGRATIONS/tools.json"
CATALOG_KEYS=()
CATALOG_USER=()
CATALOG_PROJECT=()
CATALOG_DEST_USER=()
CATALOG_DEST_PROJECT=()
CATALOG_LAUNCH=()      # launcher.bins: $HOME/bin shortcuts of the tool (space-separated)
CATALOG_DBINS=()       # detect.bins: binaries whose presence means the tool is installed
CATALOG_DDIRS=()       # detect.dirs: HOME-relative directories with the same meaning
CATALOG_DENV=()        # detect.envDir: env var that, when set, replaces detect.dirs
CATALOG_SLVIA=()       # statusline.via: installer that wires the status line itself
CATALOG_SLANY=()       # statusline.anyScope: 1 = applied whatever scope installs the tool
SCOPE=user
CATALOG_INDEX=-1

load_catalog() {
  local tmp k u p du dp lb db dd de sorted_all sorted_json
  [[ -f "$CATALOG" ]] || {
    err "tools.json not found at $CATALOG — restore it from the repo; install.sh cannot derive destinations without it"
    exit 1
  }
  tmp="$(mktemp "${TMPDIR:-/tmp}/agency-tools.XXXXXX")"
  if ! uvx python - "$CATALOG" > "$tmp" <<'PY'
import json, sys
from pathlib import Path

path = Path(sys.argv[1])

def die(msg):
    print(f"tools.json: {msg}", file=sys.stderr)
    sys.exit(1)

try:
    tools = json.loads(path.read_text(encoding="utf-8")).get("tools", {})
except Exception as exc:
    die(f"could not parse {path} ({exc})")

if not isinstance(tools, dict) or not tools:
    die("'tools' must be a non-empty object")

import re
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
REL = re.compile(r"^[A-Za-z0-9._][A-Za-z0-9._/-]*$")
owners = {}

def names(key, entry, where, pattern=NAME):
    node = entry
    for part in where.split("."):
        node = node.get(part) if isinstance(node, dict) else None
    if node is None:
        return []
    if not isinstance(node, list) or not all(isinstance(v, str) and pattern.match(v) and ".." not in v
                                             for v in node):
        die(f"entry '{key}' needs {where} as a list of plain names")
    return node

for key, entry in sorted(tools.items(), key=lambda kv: kv[1].get("order", 0)):
    if not isinstance(entry, dict):
        die(f"entry '{key}' must be an object")
    scope, dest = entry.get("scope"), entry.get("dest")
    if not isinstance(scope, dict) or not isinstance(dest, dict):
        die(f"entry '{key}' needs 'scope' and 'dest' objects")
    for name in ("user", "project"):
        flag, templates = scope.get(name), dest.get(name)
        if not isinstance(flag, bool):
            die(f"entry '{key}' needs scope.{name} as true/false")
        if not isinstance(templates, list) or not all(isinstance(t, str) for t in templates):
            die(f"entry '{key}' needs dest.{name} as a list of strings")
        if flag and not templates:
            die(f"entry '{key}' has scope.{name}=true but no dest.{name} templates")
    launch = names(key, entry, "launcher.bins")
    for name in launch:
        if name == "neogo-artifacts" or owners.setdefault(name, key) != key:
            die(f"launcher.bins name '{name}' of '{key}' is already taken by '{owners.get(name, 'neogo-artifacts')}'")
    env_dir = (entry.get("detect") or {}).get("envDir", "")
    if not isinstance(env_dir, str) or (env_dir and not re.match(r"^[A-Z_][A-Z0-9_]*$", env_dir)):
        die(f"entry '{key}' needs detect.envDir as an environment variable name")
    # Unit separator (not whitespace) keeps empty user/project dest fields
    # distinct: a tab would collapse the two tabs of a project-only tool.
    print("\x1f".join((
        key,
        "1" if scope["user"] else "0",
        "1" if scope["project"] else "0",
        ",".join(dest["user"]),
        ",".join(dest["project"]),
        " ".join(launch),
        " ".join(names(key, entry, "detect.bins")),
        " ".join(names(key, entry, "detect.dirs", REL)),
        env_dir,
        str((entry.get("statusline") or {}).get("via", "")),
        "1" if (entry.get("statusline") or {}).get("anyScope") is True else "0",
    )))
PY
  then
    rm -f "$tmp"
    err "tools.json at $CATALOG could not be parsed — check it with: uvx python -m json.tool adapters/tools.json"
    exit 1
  fi
  while IFS=$'\x1f' read -r k u p du dp lb db dd de sv sa; do
    [[ -n "$k" ]] || continue
    CATALOG_LAUNCH+=("$lb"); CATALOG_DBINS+=("$db"); CATALOG_DDIRS+=("$dd"); CATALOG_DENV+=("$de"); CATALOG_SLVIA+=("$sv"); CATALOG_SLANY+=("$sa")
    CATALOG_KEYS+=("$k")
    CATALOG_USER+=("$u")
    CATALOG_PROJECT+=("$p")
    CATALOG_DEST_USER+=("$du")
    CATALOG_DEST_PROJECT+=("$dp")
  done < "$tmp"
  rm -f "$tmp"
  [[ ${#CATALOG_KEYS[@]} -gt 0 ]] || {
    err "tools.json lists no tools — add at least one entry to $CATALOG"
    exit 1
  }
  sorted_all="$(printf '%s\n' "${ALL_TOOLS[@]}" | sort)"
  sorted_json="$(printf '%s\n' "${CATALOG_KEYS[@]}" | sort)"
  [[ "$sorted_all" == "$sorted_json" ]] || {
    err "tools.json tool list disagrees with ALL_TOOLS in scripts/install.sh."
    err "Fix: update ALL_TOOLS, then run scripts/check-tools.sh."
    exit 1
  }
}

catalog_index() {
  local i
  CATALOG_INDEX=-1
  for (( i=0; i<${#CATALOG_KEYS[@]}; i++ )); do
    if [[ "${CATALOG_KEYS[$i]}" == "$1" ]]; then CATALOG_INDEX=$i; return 0; fi
  done
  return 1
}

# catalog_get <ARRAY> <tool> — that tool's value in one of the CATALOG_* arrays (empty if unknown).
catalog_get() {
  local ref
  catalog_index "$2" || return 0
  ref="$1[$CATALOG_INDEX]"; printf '%s' "${!ref}"
}

# tool_scope_allows <tool> [scope] — tools.json scope.<scope> is the gate.
tool_scope_allows() {
  local flag
  catalog_index "$1" || return 1
  if [[ "${2:-$SCOPE}" == project ]]; then flag="${CATALOG_PROJECT[$CATALOG_INDEX]}"
  else flag="${CATALOG_USER[$CATALOG_INDEX]}"; fi
  [[ "$flag" == 1 ]]
}

# tool_templates <tool> [scope] — dest.<scope> entries, one per line.
tool_templates() {
  local list
  catalog_index "$1" || return 1
  if [[ "${2:-$SCOPE}" == project ]]; then list="${CATALOG_DEST_PROJECT[$CATALOG_INDEX]}"
  else list="${CATALOG_DEST_USER[$CATALOG_INDEX]}"; fi
  local IFS=','
  local t
  for t in $list; do [[ -n "$t" ]] && printf '%s\n' "$t"; done
}

# template_base <template> — directory for per-agent templates, full path for
# roster/plugin templates (no {slug}). '.gemini/config/skills/{slug}/SKILL.md'
# -> '.gemini/config/skills'; '.windsurfrules' stays a file path.
template_base() {
  local t="$1" base
  if [[ "$t" == *'{slug}'* ]]; then
    base="${t%%\{slug\}*}"
    base="${base%/}"
  else
    base="$t"
  fi
  printf '%s' "$base"
}

# tool_default_paths <tool> [scope] — catalog destinations anchored to $HOME
# (user) or $PWD (project), deduplicated in catalog order.
tool_default_paths() {
  local scope="${2:-$SCOPE}" root="$HOME" t base p seen=""
  [[ "$scope" == project ]] && root="$PWD"
  while IFS= read -r t; do
    base="$(template_base "$t")"
    p="$root/$base"
    case "|$seen|" in *"|$p|"*) continue ;; esac
    seen="|$seen$p|"
    printf '%s\n' "$p"
  done < <(tool_templates "$1" "$scope")
}

# tool_targets <tool> [scope] — FINAL destinations, after --path and env.
# Most tools have one; copilot (user scope) has two; vibe returns its root so
# installers can place agents/ and prompts/ under the same override.
tool_targets() {
  local tool="$1" scope="${2:-$SCOPE}" p
  local -a paths=()
  while IFS= read -r p; do paths+=("$p"); done < <(tool_default_paths "$tool" "$scope")
  (( ${#paths[@]} > 0 )) || return 1
  if [[ "$tool" == vibe ]]; then
    printf '%s\n' "$(resolve_dest vibe "${paths[0]%/*}")"
    return
  fi
  # --path is one shared directory: one write target, never two copies.
  [[ -n "$OVERRIDE_PATH" ]] && { printf '%s\n' "$OVERRIDE_PATH"; return; }
  if [[ "$tool" == copilot && ${#paths[@]} -gt 1 ]]; then
    # Classify by catalog role BEFORE resolve_dest applies env/--path: an
    # overridden .github path no longer ends in /.github/agents.
    local github_path="" secondary=""
    for p in "${paths[@]}"; do
      if [[ "$p" == */.github/agents ]]; then github_path="$p"; else secondary="$p"; fi
    done
    [[ -n "$github_path" ]] && printf '%s\n' "$(resolve_dest copilot "$github_path")"
    [[ -n "$secondary" ]] && printf '%s\n' "$secondary"
    return
  fi
  printf '%s\n' "$(resolve_dest "$tool" "${paths[0]}")"
}

# first_target <tool> [scope] — the single destination for most installers.
first_target() {
  local line=""
  IFS= read -r line || true
  printf '%s' "$line"
}

# tool_plan_operations <tool> [scope] — exact destination files/dirs printed by
# --dry-run. The same tool_targets() helper feeds the installers, so the plan
# cannot disagree with what an install writes.
tool_plan_operations() {
  local tool="$1" scope="${2:-$SCOPE}" t base rel root="" dest=""
  local -a targets=()
  while IFS= read -r dest; do targets+=("$dest"); done < <(tool_targets "$tool" "$scope")
  (( ${#targets[@]} > 0 )) || return 0
  if [[ "$tool" == vibe ]]; then
    # templates are relative to the scope root; keep root relative so the
    # suffix (agents/{slug}.toml, prompts/{slug}.md) can be stripped below.
    local first_template base
    first_template="$(tool_templates "$tool" "$scope" | sed -n 1p)"
    base="$(template_base "$first_template")"
    root="${base%/*}"
  fi
  while IFS= read -r t; do
    base="$(template_base "$t")"
    if [[ -n "$root" ]]; then rel="${t#"$root"/}"
    elif [[ "$base" == "$t" ]]; then rel=""
    else rel="${t#"$base"/}"; fi
    dest="${targets[0]}"
    if [[ "$tool" == copilot && ${#targets[@]} -gt 1 && "$t" == *copilot/agents/* ]]; then
      dest="${targets[1]}"
    fi
    if [[ -n "$rel" ]]; then printf '      -> %s/%s\n' "$dest" "$rel"
    else printf '      -> %s\n' "$dest"; fi
  done < <(tool_templates "$tool" "$scope")
}

# The division set is derived from divisions.json (the single source of truth)
# so the installer can never drift from the catalog — a hardcoded copy silently
# dropped healthcare (#655/#668) and can't be seen by check-divisions.sh. Same
# no-jq awk/grep/sed parse as scripts/check-divisions.sh (macOS + Linux).
divisions_from_json() {
  local json="$AGENTS_ROOT/divisions.json"
  [[ -f "$json" ]] || { err "divisions.json not found at $json"; exit 1; }
  awk '/"divisions"[[:space:]]*:[[:space:]]*\{/{f=1; next} f' "$json" \
    | grep -oE '"[a-z0-9-]+"[[:space:]]*:[[:space:]]*\{' \
    | sed -E 's/"([a-z0-9-]+)".*/\1/'
}

# Selectable divisions = exactly the divisions.json entries.
ALL_DIVISIONS=()
while IFS= read -r _div; do [[ -n "$_div" ]] && ALL_DIVISIONS+=("$_div"); done < <(divisions_from_json)
[[ ${#ALL_DIVISIONS[@]} -gt 0 ]] || { err "no divisions parsed from divisions.json"; exit 1; }

# Every listed division must exist under agents/: a missing one would drop its
# agents from the install without a word, so it stops the install instead.
for _div in "${ALL_DIVISIONS[@]}"; do
  [[ -d "$AGENTS_ROOT/$_div" ]] || { err "division '$_div' is listed in divisions.json but $AGENTS_ROOT/$_div does not exist — restore the directory or remove the entry"; exit 1; }
done

# ---------------------------------------------------------------------------
# Selection engine (team / agent / agents-file filtering)
# ---------------------------------------------------------------------------
FILTER_DIVISIONS=()      # --division
FILTER_AGENTS=()         # --agent
AGENTS_FILE=""           # --agents-file
DRY_RUN=false            # --dry-run
REPLACE_STATUSLINE=false # --replace-statusline
CONVERT_ONLY=false       # --convert-only
UNINSTALL_LOOKUP=false   # --uninstall-lookup
UNINSTALL_ARTIFACTS=false   # --uninstall-artifacts
# Tools dropped by filter_scope whose adapter declares an artifacts registration: that
# registration (and the core it calls) is always user scope, so it is still synced.
ARTIFACTS_ONLY_TOOLS=()
ARTIFACTS_DECLARED=false # set by maestro_sync when the synced tool's adapter declares artifacts
ARTIFACTS_INSTALLED=false # set by maestro_sync when that tool's artifacts registration is on disk
SELECTION_ACTIVE=false   # true once any agent-level filter is applied
_ALLOWED_SLUGS=""        # newline-delimited cache of allowed slugs

# division_files <division> — agent file paths (frontmatter only) in a division.
division_files() {
  local d="$AGENTS_ROOT/$1" f
  while IFS= read -r -d '' f; do
    is_agent_file "$f" && printf '%s\n' "$f"
  done < <(find "$d" -name "*.md" -type f -print0 2>/dev/null)
}

# division_count <division> — number of agents in a division.
division_count() { division_files "$1" | grep -c . ; }

# agent_slug_exists <slug> — verify a requested agent against the source roster.
# Selection filters should fail before installation when they name nothing that
# can be installed; otherwise dry-run counts and completion messages lie.
agent_slug_exists() {
  local target="$1" div f
  for div in "${ALL_DIVISIONS[@]}"; do
    while IFS= read -r f; do
      [[ "$(agent_slug "$f")" == "$target" ]] && return 0
    done < <(division_files "$div")
  done
  return 1
}

# build_selection — compute the allowed slug set from --division/--agent/--agents-file.
# With no filter flags, SELECTION_ACTIVE stays false (install everything).
build_selection() {
  if [[ ${#FILTER_DIVISIONS[@]} -eq 0 && ${#FILTER_AGENTS[@]} -eq 0 && -z "$AGENTS_FILE" ]]; then
    SELECTION_ACTIVE=false
    return
  fi
  SELECTION_ACTIVE=true
  local slugs="" div f s line requested
  for div in ${FILTER_DIVISIONS[@]+"${FILTER_DIVISIONS[@]}"}; do
    while IFS= read -r f; do
      s="$(agent_slug "$f")"; [[ -n "$s" ]] && slugs+="$s"$'\n'
    done < <(division_files "$div")
  done
  for s in ${FILTER_AGENTS[@]+"${FILTER_AGENTS[@]}"}; do
    requested="$(slugify "$s")"
    if ! agent_slug_exists "$requested"; then
      err "Unknown agent '$s'. Use --list agents to see the available roster."
      exit 1
    fi
    slugs+="$requested"$'\n'
  done
  if [[ -n "$AGENTS_FILE" ]]; then
    [[ -f "$AGENTS_FILE" ]] || { err "agents-file not found: $AGENTS_FILE"; exit 1; }
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%%#*}"                              # strip trailing comment
      line="$(printf '%s' "$line" | xargs 2>/dev/null)" # trim
      [[ -z "$line" ]] && continue
      requested="$(slugify "$line")"
      if ! agent_slug_exists "$requested"; then
        err "Unknown agent '$line' in agents-file '$AGENTS_FILE'."
        exit 1
      fi
      slugs+="$requested"$'\n'
    done < "$AGENTS_FILE"
  fi
  _ALLOWED_SLUGS="$(printf '%s' "$slugs" | sort -u | sed '/^$/d')"
}

# slug_allowed <slug> — true if installable under the active selection
# (always true when no filter). Tolerates the antigravity "agency-" prefix.
slug_allowed() {
  $SELECTION_ACTIVE || return 0
  local s="${1#agency-}"
  grep -qxF "$s" <<< "$_ALLOWED_SLUGS"
}

# selected_agent_count — how many agents the current selection installs.
selected_agent_count() {
  if ! $SELECTION_ACTIVE; then
    local d n=0; for d in "${ALL_DIVISIONS[@]}"; do incr_by n "$(division_count "$d")"; done; echo "$n"
  else
    printf '%s\n' "$_ALLOWED_SLUGS" | grep -c .
  fi
}
incr_by() { printf -v "$1" '%d' "$(( ${!1:-0} + ${2:-0} ))"; }

# selected_agent_count_all — total agents across all divisions (ignores filter).
selected_agent_count_all() {
  local d n=0; for d in "${ALL_DIVISIONS[@]}"; do incr_by n "$(division_count "$d")"; done; echo "$n"
}

# worker_args — re-emit the active selection/mode flags for parallel workers into
# WORKER_ARGS, one array element per argument, so a value with spaces or glob
# characters (a --path, an --agents-file) reaches the worker intact (PR #755).
worker_args() {
  local d a
  WORKER_ARGS=(--scope "$SCOPE")
  [[ -n "$OVERRIDE_PATH" ]] && WORKER_ARGS+=(--path "$OVERRIDE_PATH")
  for d in ${FILTER_DIVISIONS[@]+"${FILTER_DIVISIONS[@]}"}; do WORKER_ARGS+=(--division "$d"); done
  for a in ${FILTER_AGENTS[@]+"${FILTER_AGENTS[@]}"}; do WORKER_ARGS+=(--agent "$a"); done
  [[ -n "$AGENTS_FILE" ]] && WORKER_ARGS+=(--agents-file "$AGENTS_FILE")
  $REPLACE_STATUSLINE && WORKER_ARGS+=(--replace-statusline)
  return 0
}

# validate_division <name> — exit on unknown division.
validate_division() {
  local _ad
  for _ad in "${ALL_DIVISIONS[@]}"; do [[ "$_ad" == "$1" ]] && return 0; done
  err "Unknown division '$1'. Valid: ${ALL_DIVISIONS[*]}"
  exit 1
}

# ---------------------------------------------------------------------------
# Install mechanics (copy, path override, capacity guard). Everything is a copy:
# an installation never points back into this repository (no --link mode).
# ---------------------------------------------------------------------------
OVERRIDE_PATH=""      # --path (single-destination override)

# install_file <src> <dest> — copy one file.
install_file() {
  cp "$1" "$2"
}

# install_agent_md <src> <dest> — install one agent as a single self-contained
# Markdown file. Claude Code and Copilot read only the .md they are given: they
# do not follow a sibling <agent>.reference.md. Since Task 17 split oversized
# cores, inlining the reference here is the only way those tools see the full
# agent. get_body (lib.sh) is the same helper the converters use, so source and
# raw-source formats cannot drift apart.
install_agent_md() {
  local src="$1" dest="$2"
  # src ends in ".md"; the split reference is its sibling <stem>.reference.md.
  # Preserve the frontmatter verbatim (name/description/color/emoji/vibe),
  # then append the body + reference produced by get_body. Do not regenerate
  # the frontmatter: quoting rules and values are owned by the source file.
  awk 'NR==1 && $0=="---"{fm=1; print; next} fm==1{print} fm==1 && $0=="---"{exit}' "$src" > "$dest.tmp"
  printf '\n' >> "$dest.tmp"
  get_body "$src" >> "$dest.tmp"
  mv "$dest.tmp" "$dest"
}

# resolve_dest <tool> <default> — --path > $ENV_VAR > default.
# path_collision_group <tool> — tools in the same group write identical
# filenames into a shared --path and would overwrite each other; empty means
# the tool's output is distinct and may share a path with anything. Derived by
# installing one agent with every tool into a sandbox and comparing what
# landed; re-measure if a converter's output naming changes.
path_collision_group() {
  case "$1" in
    claude-code|copilot)             printf 'raw-source-md' ;;  # <division>-<slug>.md
    gemini-cli|opencode|qwen|zcode)  printf 'slug-md' ;;        # <slug>.md
    antigravity|osaurus)             printf 'agency-skill' ;;   # agency-<slug>/SKILL.md
    *)                               printf '' ;;
  esac
}

# dash_safe <path> — a path starting with '-' gets './' so mkdir/cp/rm and the workers
# never read it as an option.
dash_safe() {
  if [[ "$1" == -* ]]; then printf './%s' "$1"; else printf '%s' "$1"; fi
}

resolve_dest() {
  local tool="$1" def="$2" var=""
  [[ -n "$OVERRIDE_PATH" ]] && { printf '%s' "$OVERRIDE_PATH"; return; }
  case "$tool" in
    claude-code) var="CLAUDE_CONFIG_DIR" ;;
    copilot)     var="COPILOT_AGENT_DIR" ;;
    cursor)      var="CURSOR_RULES_DIR" ;;
    gemini-cli)  var="GEMINI_AGENTS_DIR" ;;
    opencode)    var="OPENCODE_AGENTS_DIR" ;;
    openclaw)    var="OPENCLAW_DIR" ;;
    qwen)        var="QWEN_AGENTS_DIR" ;;
    zcode)       var="ZCODE_AGENTS_DIR" ;;
    codex)       var="CODEX_AGENTS_DIR" ;;
    osaurus)     var="OSAURUS_SKILLS_DIR" ;;
    hermes)      var="HERMES_PLUGIN_DIR" ;;
    vibe)        var="VIBE_HOME" ;;
  esac
  if [[ -n "$var" && -n "${!var:-}" ]]; then
    if [[ "$tool" == "claude-code" ]]; then
      # CLAUDE_CONFIG_DIR is the config root (it replaces ~/.claude);
      # agents live in its agents/ subdirectory (fixes #578). Strip one
      # trailing slash; a value already ending in /agents is used verbatim
      # so users who worked around the old bug are not double-nested.
      local cfg; cfg="$(dash_safe "${!var}")"; cfg="${cfg%/}"
      if [[ "$cfg" == */agents ]]; then printf '%s' "$cfg"; else printf '%s' "$cfg/agents"; fi
    else
      dash_safe "${!var}"
    fi
  else
    printf '%s' "$def"
  fi
}

# resolve_tool_path <tool> — best-effort binary path for the detection UI.
# The binaries are tools.json detect.bins.
resolve_tool_path() {
  local bin
  for bin in $(catalog_get CATALOG_DBINS "$1"); do command -v "$bin" 2>/dev/null && return 0; done
  return 1
}

# integration_ready <tool> — true when the tool's ACTUAL converter output is
# present. "Any non-README file" is not enough: README.md plus registration/
# verification files ship in several adapters/ dirs, so that heuristic
# skipped conversion and the installer then failed on the missing agents dir.
integration_ready() {
  local tool="$1" d="$CONVERTED/$1"
  case "$tool" in
    claude-code|copilot) return 0 ;;  # installed straight from source agents
    aider)      [[ -f "$d/CONVENTIONS.md" ]] ;;
    windsurf)   [[ -f "$d/.windsurfrules" ]] ;;
    cursor)     [[ -n "$(find "$d/rules" -maxdepth 1 -name '*.mdc' -type f -print 2>/dev/null | head -1)" ]] ;;
    gemini-cli|qwen|zcode)
      [[ -n "$(find "$d/agents" -maxdepth 1 -type f -print 2>/dev/null | head -1)" ]] ;;
    vibe)       [[ -d "$d/agents" && -d "$d/prompts" ]] ;;
    hermes)     [[ -f "$d/neogoagents-router/plugin.yaml" ]] ;;
    opencode)   [[ -n "$(find "$d" -name '*.md' -type f ! -name README.md -print 2>/dev/null | head -1)" ]] ;;
    codex)      [[ -n "$(find "$d/agents" -maxdepth 1 -name '*.toml' -type f -print 2>/dev/null | head -1)" ]] ;;
    antigravity|osaurus|kimi|openclaw)
      [[ -n "$(find "$d" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | head -1)" ]] ;;
    *) return 0 ;;
  esac
}

# convert_inputs_newer_than <stamp> — true when any input the converters read
# was modified after <stamp>. Sources: every agent file (including split
# .reference.md cores), the catalog contracts, and the converter itself
# (this script + lib.sh + the Hermes builder).
convert_inputs_newer_than() {
  local stamp="$1" dir f
  for f in "$INTEGRATIONS/tools.json" "$AGENTS_ROOT/divisions.json" \
           "$SCRIPT_DIR/install.sh" "$SCRIPT_DIR/lib.sh" \
           "$SCRIPT_DIR/build-hermes-plugin.py"; do
    [[ -f "$f" ]] || continue
    [[ "$f" -nt "$stamp" ]] && return 0
  done
  for dir in "${ALL_DIVISIONS[@]}"; do
    if [[ -n "$(find "$AGENTS_ROOT/$dir" -type f -name '*.md' -newer "$stamp" -print -quit 2>/dev/null)" ]]; then
      return 0
    fi
  done
  return 1
}

# integration_stale <tool> — true when the tool's generated output is older than
# its inputs (or predates the stamp, i.e. was produced by an older installer).
integration_stale() {
  local stamp="$CONVERTED/$1/$CONVERT_STAMP_NAME"
  [[ -f "$stamp" ]] || return 0
  convert_inputs_newer_than "$stamp"
}

# ensure_converted <tool> — render a converted tool's integration files when
# they are missing OR stale, so an install never copies yesterday's output.
# No-op for the source tools (claude-code, copilot). Conversion happens for the
# selected tool only: installing several tools converts each of them and no
# other.
ensure_converted() {
  local tool="$1"
  case "$tool" in
    claude-code|copilot) return 0 ;;
  esac
  if integration_ready "$tool" && ! integration_stale "$tool"; then
    return 0
  fi
  if integration_ready "$tool"; then
    dim "$tool: integration files are stale — regenerating"
  else
    dim "$tool: generating integration files"
  fi
  convert_tool "$tool" || {
    err "$tool: conversion failed — fix the error above, then rerun ./scripts/install.sh --tool $tool"
    return 1
  }
  ok "$tool: integration files ready"
}

# Per-tool soft capacity. #27988 was a silent scan abort on early OpenCode
# builds (reported on v1.15.3): one bad frontmatter file aborted discovery, so
# every agent after it never registered — the "~119 agents" was the alphabet-
# ical tail being cut, not a hard cap. Upstream V2 began logging skipped agent
# files in v2.2.7 (#62464/#62251) and fixed frontmatter repair that skipped
# agents in v2.4.0 (#65119). Warn only for versions that still drop silently;
# an unreadable version keeps the warning (conservative default).
OPENCODE_QUIET_CAP_VERSION="2.2.7"
_OPENCODE_CAP_AFFECTED=""

# version_at_least <current> <minimum> — numeric dotted comparison, no sort -V
# (the repo targets bash 3.2 + BSD userland).
version_at_least() {
  local cur="$1" min="$2" c m i cv mv
  IFS=. read -r -a c <<< "$cur"
  IFS=. read -r -a m <<< "$min"
  for (( i=0; i<${#m[@]}; i++ )); do
    cv="${c[$i]:-0}"; mv="${m[$i]:-0}"
    cv="${cv//[^0-9]/}"; mv="${mv//[^0-9]/}"
    [[ -z "$cv" ]] && cv=0
    [[ -z "$mv" ]] && mv=0
    (( 10#$cv > 10#$mv )) && return 0
    (( 10#$cv < 10#$mv )) && return 1
  done
  return 0
}

# opencode_version — echo the installed version (e.g. "opencode v2.3.2" -> 2.3.2).
# OPENCODE_BIN can point at a specific binary when an old V1 shadows V2 in PATH.
opencode_version() {
  local bin="${OPENCODE_BIN:-opencode}" v
  command -v "$bin" >/dev/null 2>&1 || return 1
  v="$("$bin" --version 2>/dev/null | sed -nE 's/.*v([0-9]+(\.[0-9]+)*).*/\1/p' | head -n 1)"
  [[ -n "$v" ]] && printf '%s' "$v"
}

# opencode_cap_affected — cached; 0 when this version no longer drops silently.
opencode_cap_affected() {
  [[ -n "$_OPENCODE_CAP_AFFECTED" ]] && { [[ "$_OPENCODE_CAP_AFFECTED" == 1 ]]; return; }
  local v; v="$(opencode_version)"
  if [[ -z "$v" ]] || ! version_at_least "$v" "$OPENCODE_QUIET_CAP_VERSION"; then
    _OPENCODE_CAP_AFFECTED=1
  else
    _OPENCODE_CAP_AFFECTED=0
  fi
  [[ "$_OPENCODE_CAP_AFFECTED" == 1 ]]
}

tool_cap() {
  case "$1" in
    opencode) opencode_cap_affected && echo 119 || echo 0 ;;
    *) echo 0 ;;
  esac
}

# capacity_warn <tool> <count> — warn if an affected tool can't register this many.
capacity_warn() {
  local cap; cap="$(tool_cap "$1")"
  if [[ "$cap" -gt 0 && "$2" -gt "$cap" ]]; then
    warn "$1: versions before $OPENCODE_QUIET_CAP_VERSION can silently skip agents (upstream bug anomalyco/opencode#27988)."
    warn "      You selected $2 — ~$(( $2 - cap )) may not load. Upgrade OpenCode or narrow with --division."
  fi
}

# do_list <what> — print tools/teams/agents and exit.
do_list() {
  case "$1" in
    tools)
      printf '%s\n' "${CATALOG_KEYS[@]}" ;;
    teams|divisions)
      local d; for d in "${ALL_DIVISIONS[@]}"; do printf '%-22s %3s agents\n' "$d" "$(division_count "$d")"; done ;;
    agents)
      local d f; for d in "${ALL_DIVISIONS[@]}"; do
        while IFS= read -r f; do printf '%-20s %s\n' "$d" "$(agent_slug "$f")"; done < <(division_files "$d")
      done ;;
    *)
      echo "Tools (${#CATALOG_KEYS[@]}):"; printf '  %s\n' "${CATALOG_KEYS[@]}"; echo
      echo "Teams (${#ALL_DIVISIONS[@]}):"
      local d; for d in "${ALL_DIVISIONS[@]}"; do printf '  %-22s %3s agents\n' "$d" "$(division_count "$d")"; done ;;
  esac
}

# tool_declares_artifacts <tool> — true when the tool's adapter (hooks/ or adapters/,
# matched by the installer's own adapter table) declares an artifacts registration.
tool_declares_artifacts() {
  ARTIFACTS_DECLARED=false
  maestro_sync "$1" user 0 artifacts >/dev/null || return 1
  $ARTIFACTS_DECLARED
}

# tool_artifacts_installed <tool> — its artifacts registration (marker or install-dir) is on disk.
tool_artifacts_installed() {
  ARTIFACTS_INSTALLED=false
  maestro_sync "$1" user 0 artifacts >/dev/null || return 1
  $ARTIFACTS_INSTALLED
}

# filter_scope — drop tools whose tools.json scope.<SCOPE> is false. An explicit
# --tool must warn, not fail silently or write to a destination that scope does
# not own; the wizard can also select an out-of-scope tool.
filter_scope() {
  local -a kept=() t
  local other=user
  [[ "$SCOPE" == user ]] && other=project
  for t in ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"}; do
    if tool_scope_allows "$t" "$SCOPE"; then
      kept+=("$t")
    elif tool_declares_artifacts "$t"; then
      ARTIFACTS_ONLY_TOOLS+=("$t")
      warn "$t: tools.json has no '$SCOPE' destination (scope.$SCOPE=false). Only its artifacts registration (always user scope) is synced for '$t'."
      dim  "      Fix: rerun with --scope $other to also install its agents and lookup."
    else
      warn "$t: tools.json has no '$SCOPE' destination (scope.$SCOPE=false). Nothing written for '$t'."
      dim  "      Fix: rerun with --scope $other, or omit --tool to install all in-scope tools."
    fi
  done
  SELECTED_TOOLS=()
  for t in ${kept[@]+"${kept[@]}"}; do SELECTED_TOOLS+=("$t"); done
}

# ---------------------------------------------------------------------------
# Conversion engine
#
# install.sh is the only entry point that converts agents. Installing a
# converted tool renders its integration files into adapters/<tool>/ on
# demand (missing or stale), then copies them to the tool's destination. There
# is no separate converter script to run first: `install.sh --tool <id>` is the
# whole workflow, and installing several tools converts each selected tool and
# no other.
#
# `--convert-only` renders the selected tools' integration files and exits,
# without touching any tool configuration — useful after editing agents.
# ---------------------------------------------------------------------------
CONVERT_OUT="$INTEGRATIONS"
CONVERT_STAMP_NAME=".convert-stamp"
CONVERT_COUNT=0

# Escape a value for a TOML basic string, including control characters that
# cannot appear raw in TOML source.
toml_escape_string() {
  printf '%s' "$1" | perl -0pe '
    s/\\/\\\\/g;
    s/"/\\"/g;
    s/\n/\\n/g;
    s/\r/\\r/g;
    s/\t/\\t/g;
    s/\f/\\f/g;
    s/\x08/\\b/g;
    s/([\x00-\x07\x0B\x0E-\x1F\x7F])/sprintf("\\u%04X", ord($1))/ge;
  '
}

# Quote a single-line value for a YAML frontmatter scalar. Single-quoted YAML
# strings keep colons, hashes, backslashes, and Unicode literal, while doubling
# an apostrophe is the only escaping rule required here.
yaml_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}

# Map known color names and normalize to OpenCode-safe #RRGGBB values.
resolve_opencode_color() {
  local c="$1"
  local mapped

  c="$(printf '%s' "$c" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//' | tr '[:upper:]' '[:lower:]')"

  case "$c" in
    cyan)           mapped="#00FFFF" ;;
    blue)           mapped="#3498DB" ;;
    green)          mapped="#2ECC71" ;;
    red)            mapped="#E74C3C" ;;
    purple)         mapped="#9B59B6" ;;
    orange)         mapped="#F39C12" ;;
    teal)           mapped="#008080" ;;
    indigo)         mapped="#6366F1" ;;
    pink)           mapped="#E84393" ;;
    gold)           mapped="#EAB308" ;;
    amber)          mapped="#F59E0B" ;;
    neon-green)     mapped="#10B981" ;;
    neon-cyan)      mapped="#06B6D4" ;;
    metallic-blue)  mapped="#3B82F6" ;;
    yellow)         mapped="#EAB308" ;;
    violet)         mapped="#8B5CF6" ;;
    rose)           mapped="#F43F5E" ;;
    lime)           mapped="#84CC16" ;;
    gray)           mapped="#6B7280" ;;
    fuchsia)        mapped="#D946EF" ;;
    *)              mapped="$c" ;;
  esac

  if [[ "$mapped" =~ ^#[0-9a-fA-F]{6}$ ]]; then
    printf '#%s\n' "$(printf '%s' "${mapped#\#}" | tr '[:lower:]' '[:upper:]')"
    return
  fi

  if [[ "$mapped" =~ ^[0-9a-fA-F]{6}$ ]]; then
    printf '#%s\n' "$(printf '%s' "$mapped" | tr '[:lower:]' '[:upper:]')"
    return
  fi

  printf '#6B7280\n'
}

# --- Per-tool renderers ----------------------------------------------------

convert_antigravity() {
  local file="$1"
  local name description slug outdir outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="agency-$(slugify "$name")"
  body="$(get_body "$file")"

  outdir="$CONVERT_OUT/antigravity/$slug"
  outfile="$outdir/SKILL.md"
  mkdir -p "$outdir"

  # Antigravity Agent-Skills SKILL.md — name + description frontmatter and the
  # persona as the body, installed into ~/.gemini/config/skills/ (global) or
  # <project>/.agents/skills/ (project). Standard fields only, so it stays a
  # valid Agent-Skills skill for any host (and deterministic — no date stamp).
  cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
---
${body}
HEREDOC
}

convert_osaurus() {
  local file="$1"
  local name description slug outdir outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="agency-$(slugify "$name")"
  body="$(get_body "$file")"

  # Stage one dir per skill (install.sh copies into ~/.osaurus/skills/<name>/).
  outdir="$CONVERT_OUT/osaurus/$slug"
  outfile="$outdir/SKILL.md"
  mkdir -p "$outdir"

  # Osaurus skill format: the Anthropic "Agent Skills" SKILL.md — a directory
  # named for the skill containing a SKILL.md with name + description frontmatter
  # and the persona as the instruction body. Installs into ~/.osaurus/skills/.
  # Kept to the standard fields so it stays compatible with any Agent-Skills host.
  cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
---
${body}
HEREDOC
}

convert_codex() {
  local file="$1"
  local name description slug outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outfile="$CONVERT_OUT/codex/agents/${slug}.toml"
  mkdir -p "$(dirname "$outfile")"

  # Codex custom agent format: one TOML file per agent with minimal required
  # fields only. Use a TOML basic string so control characters in the source
  # body are encoded safely instead of producing invalid TOML.
  cat > "$outfile" <<HEREDOC
name = "$(toml_escape_string "$name")"
description = "$(toml_escape_string "$description")"
developer_instructions = "$(toml_escape_string "$body")"
HEREDOC
}

convert_gemini_cli() {
  local file="$1"
  local name description slug outdir outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  # Gemini CLI subagent format: .md file in ~/.gemini/agents/
  outdir="$CONVERT_OUT/gemini-cli/agents"
  outfile="$outdir/${slug}.md"
  mkdir -p "$outdir"

  cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
---
${body}
HEREDOC
}

convert_opencode() {
  local file="$1"
  local name description color slug outfile body mode

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  color="$(resolve_opencode_color "$(get_field "color" "$file")")"
  # Agents are subagents by default (they are reached through @mention). A
  # source may opt into a primary agent — e.g. Maestro, so it appears in the
  # OpenCode /agents selector like the built-in build/plan agents.
  mode="$(get_field "opencode_mode" "$file")"
  [[ -n "$mode" ]] || mode="subagent"
  case "$mode" in
    primary|subagent|all) ;;
    *) warn "$file: invalid opencode_mode '$mode' — using subagent"; mode="subagent" ;;
  esac
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outfile="$CONVERT_OUT/opencode/agents/${slug}.md"
  mkdir -p "$CONVERT_OUT/opencode/agents"

  # OpenCode agent format: .md with YAML frontmatter in .opencode/agents/.
  # Named colors are resolved to hex via resolve_opencode_color().
  cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$name")
description: $(yaml_quote "$description")
mode: ${mode}
color: '${color}'
---
${body}
HEREDOC
}

convert_cursor() {
  local file="$1"
  local name description slug outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outfile="$CONVERT_OUT/cursor/rules/${slug}.mdc"
  mkdir -p "$CONVERT_OUT/cursor/rules"

  # Cursor .mdc format: description + globs + alwaysApply frontmatter
  cat > "$outfile" <<HEREDOC
---
description: $(yaml_quote "$description")
globs: ""
alwaysApply: false
---
${body}
HEREDOC
}

convert_openclaw() {
  local file="$1"
  local name description slug outdir body
  local soul_content="" agents_content=""

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outdir="$CONVERT_OUT/openclaw/$slug"
  mkdir -p "$outdir"

  # Split body sections into SOUL.md (persona) vs AGENTS.md (operations)
  # by matching ## header keywords. Unmatched sections go to AGENTS.md.
  #
  # SOUL keywords: identity, learning & memory, communication, style,
  #   critical rules, rules you must follow
  # AGENTS keywords: everything else (mission, deliverables, workflow, etc.)

  local current_target="agents"  # default bucket
  local current_section=""
  # While fence_marker is set, ## lines are code content, not section
  # boundaries (issue #849). See lib.sh fence_open_p / fence_closes_p.
  local fence_marker="" fence_len=0 fence_indent=0

  while IFS= read -r line; do
    if [[ -n "$fence_marker" ]]; then
      current_section+="$line"$'\n'
      if fence_closes_p "$line" "$fence_marker" "$fence_len" "$fence_indent"; then
        fence_marker=""
        fence_len=0
        fence_indent=0
      fi
      continue
    fi

    if fence_open_p "$line"; then
      fence_marker="${BASH_REMATCH[2]:0:1}"
      fence_len=${#BASH_REMATCH[2]}
      fence_indent=${#BASH_REMATCH[1]}
      current_section+="$line"$'\n'
      continue
    fi

    # Detect ## headers (with or without emoji prefixes)
    if [[ "$line" =~ ^##[[:space:]] ]]; then
      # Flush previous section
      if [[ -n "$current_section" ]]; then
        if [[ "$current_target" == "soul" ]]; then
          soul_content+="$current_section"
        else
          agents_content+="$current_section"
        fi
      fi
      current_section=""

      # Classify this header by keyword (case-insensitive)
      local header_lower
      header_lower="$(echo "$line" | tr '[:upper:]' '[:lower:]')"

      if [[ "$header_lower" =~ identity ]] ||
         [[ "$header_lower" =~ learning.*memory ]] ||
         [[ "$header_lower" =~ communication ]] ||
         [[ "$header_lower" =~ style ]] ||
         [[ "$header_lower" =~ critical.rule ]] ||
         [[ "$header_lower" =~ rules.you.must.follow ]]; then
        current_target="soul"
      else
        current_target="agents"
      fi
    fi

    current_section+="$line"$'\n'
  done <<< "$body"

  # Flush final section
  if [[ -n "$current_section" ]]; then
    if [[ "$current_target" == "soul" ]]; then
      soul_content+="$current_section"
    else
      agents_content+="$current_section"
    fi
  fi

  # Write SOUL.md — persona, tone, boundaries
  cat > "$outdir/SOUL.md" <<HEREDOC
${soul_content}
HEREDOC

  # Write AGENTS.md — mission, deliverables, workflow
  cat > "$outdir/AGENTS.md" <<HEREDOC
${agents_content}
HEREDOC

  # Write IDENTITY.md — emoji + name + vibe from frontmatter, fallback to description
  local emoji vibe
  emoji="$(get_field "emoji" "$file")"
  vibe="$(get_field "vibe" "$file")"

  if [[ -n "$emoji" && -n "$vibe" ]]; then
    cat > "$outdir/IDENTITY.md" <<HEREDOC
# ${emoji} ${name}
${vibe}
HEREDOC
  else
    cat > "$outdir/IDENTITY.md" <<HEREDOC
# ${name}
${description}
HEREDOC
  fi
}

convert_qwen() {
  local file="$1"
  local name description tools slug outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  tools="$(get_field "tools" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outfile="$CONVERT_OUT/qwen/agents/${slug}.md"
  mkdir -p "$(dirname "$outfile")"

  # Qwen Code SubAgent format: .md with YAML frontmatter in ~/.qwen/agents/
  # name and description required; tools optional (only if present in source)
  if [[ -n "$tools" ]]; then
    cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
tools: $(yaml_quote "$tools")
---
${body}
HEREDOC
  else
    cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
---
${body}
HEREDOC
  fi
}

convert_zcode() {
  local file="$1"
  local name description tools slug outfile body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  tools="$(get_field "tools" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outfile="$CONVERT_OUT/zcode/agents/${slug}.md"
  mkdir -p "$(dirname "$outfile")"

  # ZCode agent format (Z.ai GLM harness): .md with YAML frontmatter in
  # .zcode/agents/ (project) or ~/.config/zcode/agents/ (global). name and
  # description required; tools optional (only if present in source). Byte-
  # identical to the qwen-md shape, which the Agency Agents app renders natively.
  if [[ -n "$tools" ]]; then
    cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
tools: $(yaml_quote "$tools")
---
${body}
HEREDOC
  else
    cat > "$outfile" <<HEREDOC
---
name: $(yaml_quote "$slug")
description: $(yaml_quote "$description")
---
${body}
HEREDOC
  fi
}

convert_kimi() {
  local file="$1"
  local name description slug outdir agent_file body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  outdir="$CONVERT_OUT/kimi/$slug"
  agent_file="$outdir/agent.yaml"
  mkdir -p "$outdir"

  # Kimi Code CLI agent format: YAML with separate system prompt file
  # Uses extend: default to inherit Kimi's default toolset
  cat > "$agent_file" <<HEREDOC
version: 1
agent:
  name: ${slug}
  extend: default
  system_prompt_path: ./system.md
HEREDOC

  # Write system prompt to separate file
  cat > "$outdir/system.md" <<HEREDOC
# ${name}

${description}

${body}
HEREDOC
}

convert_vibe() {
  local file="$1"
  local name description slug outdir agent_file prompt_file body

  name="$(get_field "name" "$file")"
  description="$(get_field "description" "$file")"
  slug="$(slugify "$name")"
  body="$(get_body "$file")"

  # Mistral Vibe uses two files per agent:
  # 1. A TOML configuration file in ~/.vibe/agents/<slug>.toml
  # 2. A markdown prompt file in ~/.vibe/prompts/<slug>.md

  outdir="$CONVERT_OUT/vibe"
  agent_file="$outdir/agents/${slug}.toml"
  prompt_file="$outdir/prompts/${slug}.md"
  mkdir -p "$outdir/agents" "$outdir/prompts"

  # Write the TOML agent configuration
  cat > "$agent_file" <<HEREDOC
agent_type = "agent"
system_prompt_id = "${slug}"
HEREDOC

  # Write the markdown prompt file
  cat > "$prompt_file" <<HEREDOC
# ${name}

${description}

${body}
HEREDOC
}

# Aider and Windsurf are single-file formats for the whole roster: accumulate
# into a per-run temp file, then move it into place.
convert_aider() {
  local tmp file name description body

  tmp="$(mktemp "${TMPDIR:-/tmp}/agency-aider.XXXXXX")"
  cat > "$tmp" <<'HEREDOC'
# NeoGoAgents — AI Agent Conventions
#
# This file provides Aider with the full roster of specialized AI agents from
# NeoGoAgents (a fork of https://github.com/msitarzewski/agency-agents).
#
# To activate an agent, reference it by name in your Aider session prompt, e.g.:
#   "Use the Frontend Developer agent to review this component."
#
# Generated by scripts/install.sh — do not edit manually.

HEREDOC

  while IFS= read -r -d '' file; do
    is_agent_file "$file" || continue
    name="$(get_field "name" "$file")"
    [[ -n "$name" ]] || continue
    description="$(get_field "description" "$file")"
    body="$(get_body "$file")"
    cat >> "$tmp" <<HEREDOC

---

## ${name}

> ${description}

${body}
HEREDOC
    incr CONVERT_COUNT
  done < <(agent_source_files)

  mkdir -p "$CONVERT_OUT/aider"
  mv "$tmp" "$CONVERT_OUT/aider/CONVENTIONS.md"
}

convert_windsurf() {
  local tmp file name description body

  tmp="$(mktemp "${TMPDIR:-/tmp}/agency-windsurf.XXXXXX")"
  cat > "$tmp" <<'HEREDOC'
# NeoGoAgents — AI Agent Rules for Windsurf
#
# Full roster of specialized AI agents from NeoGoAgents.
# To activate an agent, reference it by name in your Windsurf conversation.
#
# Generated by scripts/install.sh — do not edit manually.

HEREDOC

  while IFS= read -r -d '' file; do
    is_agent_file "$file" || continue
    name="$(get_field "name" "$file")"
    [[ -n "$name" ]] || continue
    description="$(get_field "description" "$file")"
    body="$(get_body "$file")"
    cat >> "$tmp" <<HEREDOC

================================================================================
## ${name}
${description}
================================================================================

${body}

HEREDOC
    incr CONVERT_COUNT
  done < <(agent_source_files)

  mkdir -p "$CONVERT_OUT/windsurf"
  mv "$tmp" "$CONVERT_OUT/windsurf/.windsurfrules"
}

# agent_source_files — every agent-capable .md under the divisions, NUL-framed
# and sorted so output order (and therefore hashes) is deterministic.
agent_source_files() {
  local dir
  for dir in "${ALL_DIVISIONS[@]}"; do
    find "$AGENTS_ROOT/$dir" -name "*.md" -type f -print0 | sort -z
  done
}

# remove_tool_output <tool> <out-root> — drop only what the converter generates
# for that tool. Committed metadata under adapters/<tool>/ (README.md,
# registration.block, target, verify.py, config examples) must survive: those
# are tracked adapter files, not converter output.
remove_tool_output() {
  local tool="$1" root="$2" dir
  # Defensive: tool names are plain slugs; refuse anything else so a future
  # caller can never steer this rm -rf outside the adapters tree.
  [[ "$tool" =~ ^[a-z0-9-]+$ ]] || { err "refusing non-slug tool name '$tool'"; return 1; }
  dir="$root/$tool"
  [[ -d "$dir" ]] || return 0
  case "$tool" in
    antigravity|osaurus)
      find "$dir" -mindepth 1 -maxdepth 1 -type d -name 'agency-*' -exec rm -rf {} + ;;
    openclaw|kimi)
      # one directory per agent; files are adapter metadata
      find "$dir" -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} + ;;
    aider)     rm -f "$dir/CONVENTIONS.md" ;;
    windsurf)  rm -f "$dir/.windsurfrules" ;;
    hermes)    rm -rf "$dir/neogoagents-router" "$dir/agency-agents-router" ;;
    *)
      rm -rf "$dir/agents" "$dir/prompts" "$dir/rules" ;;
  esac
  rm -f "$dir/$CONVERT_STAMP_NAME"
}

# convert_tool <tool> [out-root] — render one tool's integration files and
# stamp the result. The stamp is what makes staleness detection possible: an
# install only re-renders when a source, contract, or converter is newer.
convert_tool() {
  local tool="$1" out="${2:-$CONVERTED}"
  local valid=false t

  for t in "${CONVERT_TOOLS[@]}"; do
    [[ "$t" == "$tool" ]] && valid=true && break
  done
  $valid || { err "Unknown converted tool '$tool'. Valid: ${CONVERT_TOOLS[*]}"; return 1; }

  CONVERT_OUT="$out"
  CONVERT_COUNT=0
  mkdir -p "$CONVERT_OUT"
  remove_tool_output "$tool" "$CONVERT_OUT" || return 1

  if [[ "$tool" == "hermes" ]]; then
    CONVERT_COUNT="$(uvx python "$SCRIPT_DIR/build-hermes-plugin.py" \
      --repo-root "$REPO_ROOT" --out "$CONVERT_OUT/hermes")" || return 1
  elif [[ "$tool" == "aider" ]]; then
    convert_aider || return 1
  elif [[ "$tool" == "windsurf" ]]; then
    convert_windsurf || return 1
  else
    local file name
    while IFS= read -r -d '' file; do
      is_agent_file "$file" || continue
      name="$(get_field "name" "$file")"
      [[ -n "$name" ]] || continue
      case "$tool" in
        antigravity) convert_antigravity "$file" ;;
        codex)       convert_codex       "$file" ;;
        gemini-cli)  convert_gemini_cli  "$file" ;;
        opencode)    convert_opencode    "$file" ;;
        cursor)      convert_cursor      "$file" ;;
        openclaw)    convert_openclaw    "$file" ;;
        qwen)        convert_qwen        "$file" ;;
        zcode)       convert_zcode       "$file" ;;
        kimi)        convert_kimi        "$file" ;;
        osaurus)     convert_osaurus     "$file" ;;
        vibe)        convert_vibe        "$file" ;;
      esac
      incr CONVERT_COUNT
    done < <(agent_source_files)
  fi

  mkdir -p "$CONVERT_OUT/$tool"
  : > "$CONVERT_OUT/$tool/$CONVERT_STAMP_NAME"
  return 0
}

# ---------------------------------------------------------------------------
# Usage
# ---------------------------------------------------------------------------
usage() {
  # Extract everything between the USAGE-START / USAGE-END sentinels
  # (excluding the sentinel lines themselves) and strip the leading "# ".
  # Using sentinels instead of hard-coded line numbers means adding lines
  # to the header comment block won't silently break --help output.
  sed -n '/^# --- USAGE-START ---/,/^# --- USAGE-END ---/p' "$0" \
    | sed -e '1d;$d' -e 's/^# \{0,1\}//'
  exit "${1:-0}"
}

# Default parallel job count (nproc on Linux; sysctl on macOS when nproc missing)
parallel_jobs_default() {
  local n
  n=$(nproc 2>/dev/null) && [[ -n "$n" ]] && echo "$n" && return
  n=$(sysctl -n hw.ncpu 2>/dev/null) && [[ -n "$n" ]] && echo "$n" && return
  echo 4
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
check_integrations() {
  # adapters/ is the conversion output tree. Converted tools recreate their
  # own subdirectory on demand; a missing tree only costs the source-only
  # assets (status line, hooks) that ship committed under adapters/.
  [[ -d "$INTEGRATIONS" ]] || \
    warn "adapters/ is missing — converted tools will recreate it; source-only assets under adapters/ (status line, hooks) are unavailable."
}

# clean_orphan_tree <old> <new> — a tree that moved to <new> leaves, in a clone that pulled the
# move, only what earlier installs and test runs generated under <old> (ignored by git). Removes
# each file whose <new> counterpart the current .gitignore ignores, then the empty directories;
# anything else (a file of the user's) stays, with a warning. No-op outside a git checkout, when
# <old> is absent, or when git still tracks files under <old>.
clean_orphan_tree() {
  local old="$1" new="$2" f
  [[ -d "$REPO_ROOT/$old" ]] || return 0
  git -C "$REPO_ROOT" rev-parse --is-inside-work-tree > /dev/null 2>&1 || return 0
  [[ -z "$(git -C "$REPO_ROOT" ls-files -- "$old")" ]] || return 0
  while IFS= read -r -d '' f; do
    git -C "$REPO_ROOT" check-ignore -q --no-index -- "$new/${f#"$REPO_ROOT/$old/"}" && rm -f -- "$f"
  done < <(find "$REPO_ROOT/$old" -type f -print0)
  find "$REPO_ROOT/$old" -depth -type d -empty -delete 2> /dev/null
  if [[ -d "$REPO_ROOT/$old" ]]; then
    warn "$old/ was moved to $new/; generated files under it were removed, the rest is not git's — move or delete $REPO_ROOT/$old by hand"
  else
    ok "removed $old/ (generated files left by an older layout; the tree now lives in $new/)"
  fi
}

# ---------------------------------------------------------------------------
# Tool detection
# ---------------------------------------------------------------------------
# is_detected <tool> — one of its tools.json detect.bins is in PATH, or its detect.envDir
# directory (when that variable is set) or one of its detect.dirs exists under HOME.
is_detected() {
  local d env
  resolve_tool_path "$1" >/dev/null && return 0
  env="$(catalog_get CATALOG_DENV "$1")"
  if [[ -n "$env" && -n "${!env:-}" ]]; then [[ -d "${!env}" ]]; return; fi
  for d in $(catalog_get CATALOG_DDIRS "$1"); do [[ -d "$HOME/$d" ]] && return 0; done
  return 1
}

# Fixed-width labels: name (14) + detail (24) = 38 visible chars
tool_label() {
  case "$1" in
    claude-code) printf "%-14s  %s" "Claude Code"  "(claude.ai/code)"        ;;
    copilot)     printf "%-14s  %s" "Copilot"      "(~/.github + ~/.copilot)" ;;
    antigravity) printf "%-14s  %s" "Antigravity"  "(~/.gemini/config/skills)" ;;
    gemini-cli)  printf "%-14s  %s" "Gemini CLI"   "(~/.gemini/agents)"      ;;
    opencode)    printf "%-14s  %s" "OpenCode"     "(opencode.ai)"           ;;
    openclaw)    printf "%-14s  %s" "OpenClaw"     "(~/.openclaw/neogoagents)" ;;
    cursor)      printf "%-14s  %s" "Cursor"       "(.cursor/rules)"         ;;
    aider)       printf "%-14s  %s" "Aider"        "(CONVENTIONS.md)"        ;;
    windsurf)    printf "%-14s  %s" "Windsurf"     "(.windsurfrules)"        ;;
    qwen)        printf "%-14s  %s" "Qwen Code"    "(~/.qwen/agents)"        ;;
    zcode)       printf "%-14s  %s" "ZCode"        "(~/.zcode/agents)" ;;
    kimi)        printf "%-14s  %s" "Kimi Code"    "(~/.config/kimi/agents)" ;;
    codex)       printf "%-14s  %s" "Codex"        "(~/.codex/agents)"       ;;
    osaurus)     printf "%-14s  %s" "Osaurus"      "(~/.osaurus/skills)"     ;;
    hermes)      printf "%-14s  %s" "Hermes"       "(~/.hermes/plugins)"     ;;
    vibe)        printf "%-14s  %s" "Mistral Vibe" "(~/.vibe/agents)"        ;;
  esac
}

# ---------------------------------------------------------------------------
# Interactive selector
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# Interactive wizard (pure-bash TUI):  Tools -> Teams -> Review -> install
# Uses lib.sh primitives (tui_begin/read_key/draw_frame). Falls back to the
# legacy auto-detect path when there is no TTY.
# ---------------------------------------------------------------------------

# Persistent selection state across screens.
TOOL_SEL=()      # 1/0 per ALL_TOOLS
TEAM_SEL=()      # 1/0 per ALL_DIVISIONS

# division_emoji <div> — a glyph for the team list (unicode only).
division_emoji() {
  if ! supports_unicode; then printf '*'; return; fi
  case "$1" in
    academic) printf '📚';; design) printf '🎨';; engineering) printf '💻';;
    finance) printf '💵';; game-development) printf '🎮';; gis) printf '🌍';; marketing) printf '📢';;
    paid-media) printf '💰';; product) printf '📊';; project-management) printf '🎬';;
    research) printf '🔍';; sales) printf '💼';; security) printf '🔒';; spatial-computing) printf '🥽';;
    specialized) printf '🎯';; support) printf '🛟';; testing) printf '🧪';; *) printf '•';;
  esac
}

# Generic multi-select. Inputs (globals): OPT_LABEL[], OPT_SEL[];
# SEL_TITLE, SEL_HINT, SEL_SUMMARY_FN, SEL_NAV, SEL_WARN_FN.
# Mutates OPT_SEL[]; sets SEL_RESULT = next|back|quit.
selector() {
  local n=${#OPT_LABEL[@]} cur=0 top=0 query="" searching=false key i idx vn rows W
  rows=$(( $(term_rows) - 9 )); (( rows < 3 )) && rows=3
  while true; do
    local view=() qlc
    qlc="$(printf '%s' "$query" | tr '[:upper:]' '[:lower:]')"
    for (( i=0; i<n; i++ )); do
      if [[ -z "$query" || "$(printf '%s' "${OPT_LABEL[$i]}" | tr '[:upper:]' '[:lower:]')" == *"$qlc"* ]]; then
        view+=("$i")
      fi
    done
    vn=${#view[@]}
    (( cur>=vn )) && cur=$(( vn>0 ? vn-1 : 0 ))
    (( cur<top )) && top=$cur
    (( cur>=top+rows )) && top=$(( cur-rows+1 ))
    W=$(( $(term_cols) - 4 )); (( W>74 )) && W=74; (( W<40 )) && W=40
    local buf="" hlen=$(( W - ${#SEL_TITLE} - 5 )); (( hlen<1 )) && hlen=1
    buf+="  ${C_BOLD}${C_CYAN}${BX_TL}${BX_H}${BX_H} ${SEL_TITLE} $(repeat "$BX_H" "$hlen")${BX_TR}${C_RESET}"$'\n'
    buf+="  ${C_DIM}${SEL_HINT}${C_RESET}"$'\n\n'
    (( vn==0 )) && buf+="   ${C_DIM}(no matches)${C_RESET}"$'\n'
    for (( i=top; i<top+rows && i<vn; i++ )); do
      idx=${view[$i]}
      local mark cg label="${OPT_LABEL[$idx]}"
      [[ "${OPT_SEL[$idx]}" == 1 ]] && mark="${C_GREEN}${GLYPH_ON}${C_RESET}" || mark="${C_DIM}·${C_RESET}"
      if (( i==cur )); then cg="${C_CYAN}${GLYPH_CUR}${C_RESET}"; label="${C_BOLD}${label}${C_RESET}"; else cg=" "; fi
      buf+="   $cg [$mark] $label"$'\n'
    done
    local shown=$(( vn<rows ? vn : rows )); for (( i=shown; i<rows; i++ )); do buf+=$'\n'; done
    # Consistent footer: summary -> nav -> warnings (-> search line)
    buf+=$'\n'"  ${C_BOLD}$("$SEL_SUMMARY_FN")${C_RESET}"$'\n'
    buf+="  ${C_DIM}${SEL_NAV}${C_RESET}"$'\n'
    local _w; _w="$("$SEL_WARN_FN")"; [[ -n "$_w" ]] && buf+="  ${C_YELLOW}${_w}${C_RESET}"$'\n'
    if $searching; then buf+="  ${C_CYAN}search:${C_RESET} ${query}_"$'\n'
    elif [[ -n "$query" ]]; then buf+="  ${C_CYAN}/${query}${C_RESET}  ${C_DIM}(esc clears)${C_RESET}"$'\n'; fi
    draw_frame "$buf"

    key="$(read_key)"
    if $searching; then
      case "$key" in
        ENTER) searching=false ;;
        ESC)   query=""; searching=false ;;
        BACKSPACE) query="${query%?}" ;;
        *) [[ ${#key} -eq 1 ]] && query="$query$key" ;;
      esac
      continue
    fi
    case "$key" in
      UP|k)        (( cur>0 ))    && cur=$(( cur-1 )) ;;
      DOWN|j)      (( cur<vn-1 )) && cur=$(( cur+1 )) ;;
      SPACE)       (( vn>0 )) && { idx=${view[$cur]}; OPT_SEL[$idx]=$(( 1 - ${OPT_SEL[$idx]} )); } ;;
      a|A)         for (( i=0; i<n; i++ )); do OPT_SEL[$i]=1; done ;;
      n|N)         for (( i=0; i<n; i++ )); do OPT_SEL[$i]=0; done ;;
      /)           searching=true ;;
      ENTER|RIGHT) SEL_RESULT=next; return ;;
      LEFT)        SEL_RESULT=back; return ;;
      ESC)         [[ -n "$query" ]] && query="" || { SEL_RESULT=back; return; } ;;
      q|Q)         SEL_RESULT=quit; return ;;
      EOF)         SEL_RESULT=quit; return ;;
    esac
  done
}

# --- Screen: Tools ---
_no_warn() { :; }
_tools_summary() {
  local i c=0; for (( i=0; i<${#OPT_SEL[@]}; i++ )); do [[ "${OPT_SEL[$i]}" == 1 ]] && c=$(( c+1 )); done
  printf '%s of %s tools selected' "$c" "${#OPT_SEL[@]}"
}
screen_tools() {
  OPT_LABEL=(); OPT_SEL=()
  local i det path label
  for (( i=0; i<${#ALL_TOOLS[@]}; i++ )); do
    local t="${ALL_TOOLS[$i]}"
    path="$(resolve_tool_path "$t" 2>/dev/null || true)"
    if is_detected "$t" 2>/dev/null; then det="${C_GREEN}${GLYPH_DET}${C_RESET}"; else det="${C_DIM}${GLYPH_OFF}${C_RESET}"; fi
    label="$(printf '%s %-13s %s' "$det" "$(tool_simple_name "$t")" "${C_DIM}${path:-not found}${C_RESET}")"
    OPT_LABEL+=("$label"); OPT_SEL+=("${TOOL_SEL[$i]:-0}")
  done
  SEL_TITLE="NeoGoAgents · Installer  —  1/3 · Tools"
  SEL_HINT="Pick where to install.  ${GLYPH_DET} = detected on this machine."
  SEL_SUMMARY_FN=_tools_summary
  SEL_NAV="space toggle · a all · n none · / search · enter next · q quit"
  SEL_WARN_FN=_no_warn
  selector
  for (( i=0; i<${#OPT_SEL[@]}; i++ )); do TOOL_SEL[$i]="${OPT_SEL[$i]}"; done
}

tool_simple_name() {
  case "$1" in
    claude-code) echo "Claude Code";; copilot) echo "Copilot";; antigravity) echo "Antigravity";;
    gemini-cli) echo "Gemini CLI";; opencode) echo "OpenCode";; openclaw) echo "OpenClaw";;
    cursor) echo "Cursor";; aider) echo "Aider";; windsurf) echo "Windsurf";;
    qwen) echo "Qwen Code";; zcode) echo "ZCode";; kimi) echo "Kimi Code";; codex) echo "Codex";; osaurus) echo "Osaurus";; *) echo "$1";;
  esac
}

# --- Screen: Teams ---
_teams_agents() {
  local i c=0 d
  for (( i=0; i<${#ALL_DIVISIONS[@]}; i++ )); do
    [[ "${OPT_SEL[$i]}" == 1 ]] && { d="${ALL_DIVISIONS[$i]}"; c=$(( c + ${TEAM_COUNTS[$i]} )); }
  done
  echo "$c"
}
_teams_summary() {
  local sel=0 i a; a="$(_teams_agents)"
  for (( i=0; i<${#OPT_SEL[@]}; i++ )); do [[ "${OPT_SEL[$i]}" == 1 ]] && sel=$(( sel+1 )); done
  printf '%s agents · %s of %s teams' "$a" "$sel" "${#OPT_SEL[@]}"
}
_teams_warn() {
  local a cap; a="$(_teams_agents)"; cap="$(tool_cap opencode)"
  if _opencode_selected && [[ "$cap" -gt 0 && "$a" -gt "$cap" ]]; then
    printf "⚠ OpenCode before %s can skip ~%s of %s agents (#27988)" "$OPENCODE_QUIET_CAP_VERSION" "$(( a - cap ))" "$a"
  fi
}
_opencode_selected() {
  local i; for (( i=0; i<${#TOOL_SEL[@]}; i++ )); do
    [[ "${ALL_TOOLS[$i]}" == "opencode" && "${TOOL_SEL[$i]}" == 1 ]] && return 0
  done; return 1
}
screen_teams() {
  OPT_LABEL=(); OPT_SEL=()
  local i
  for (( i=0; i<${#ALL_DIVISIONS[@]}; i++ )); do
    local d="${ALL_DIVISIONS[$i]}"
    OPT_LABEL+=("$(printf '%s %-20s %s' "$(division_emoji "$d")" "$d" "${C_DIM}${TEAM_COUNTS[$i]} agents${C_RESET}")")
    OPT_SEL+=("${TEAM_SEL[$i]:-1}")
  done
  SEL_TITLE="NeoGoAgents · Installer  —  2/3 · Teams"
  SEL_HINT="Pick which teams to install.  Fewer teams keeps OpenCode under its limit."
  SEL_SUMMARY_FN=_teams_summary
  SEL_NAV="space toggle · a all · n none · / search · enter next · ← back · q quit"
  SEL_WARN_FN=_teams_warn
  selector
  for (( i=0; i<${#OPT_SEL[@]}; i++ )); do TEAM_SEL[$i]="${OPT_SEL[$i]}"; done
}

# --- Screen: Review ---
REVIEW_RESULT=""
# grid_2col <cellwidth> <items...> — lay items out in two column-major columns
# (left column filled top-to-bottom first). Plain text cells (no ANSI) so the
# width padding stays correct.
grid_2col() {
  local w="$1"; shift
  local n=$# r rows left right out=""
  (( n==0 )) && { printf '     %snone%s\n' "$C_DIM" "$C_RESET"; return; }
  local items=("$@")
  rows=$(( (n + 1) / 2 ))
  for (( r=0; r<rows; r++ )); do
    left="${items[$r]}"
    right="${items[$(( r + rows ))]:-}"
    if [[ -n "$right" ]]; then out+="$(printf '     %-*s  %s' "$w" "$left" "$right")"$'\n'
    else out+="     $left"$'\n'; fi
  done
  printf '%s' "$out"
}

screen_review() {
  local tools=() teams=() i agents
  for (( i=0; i<${#TOOL_SEL[@]}; i++ )); do [[ "${TOOL_SEL[$i]}" == 1 ]] && tools+=("$(tool_simple_name "${ALL_TOOLS[$i]}")"); done
  for (( i=0; i<${#TEAM_SEL[@]}; i++ )); do [[ "${TEAM_SEL[$i]}" == 1 ]] && teams+=("${ALL_DIVISIONS[$i]}"); done
  agents=0; for (( i=0; i<${#TEAM_SEL[@]}; i++ )); do [[ "${TEAM_SEL[$i]}" == 1 ]] && agents=$(( agents + ${TEAM_COUNTS[$i]} )); done
  local cur=0   # 0=Install (the only action on this screen)
  while true; do
    local buf="" m
    # pager
    buf+="  ${C_BOLD}${C_CYAN}${BX_TL}${BX_H}${BX_H} NeoGoAgents · Installer  —  3/3 · Review $(repeat "$BX_H" 27)${BX_TR}${C_RESET}"$'\n'
    # description
    buf+="  ${C_DIM}Confirm your selection, then install.${C_RESET}"$'\n\n'
    # content: the selections
    buf+="   ${C_BOLD}Tools${C_RESET} ${C_DIM}(${#tools[@]})${C_RESET}"$'\n'
    buf+="$(grid_2col 16 ${tools[@]+"${tools[@]}"})"$'\n'
    buf+="   ${C_BOLD}Teams${C_RESET} ${C_DIM}(${#teams[@]})${C_RESET}"$'\n'
    buf+="$(grid_2col 20 ${teams[@]+"${teams[@]}"})"$'\n\n'
    # summary
    buf+="  ${C_BOLD}Installing ${agents} agents · ${#teams[@]} teams · ${#tools[@]} tools${C_RESET}"$'\n'
    # navigation (Install is the action cursor target)
    buf+="  ${C_CYAN}${GLYPH_CUR}${C_RESET} ${C_BOLD}${C_GREEN}Install${C_RESET}   ${C_DIM}enter install · ← back · q quit${C_RESET}"$'\n'
    # warnings
    local cap; cap="$(tool_cap opencode)"
    if grep -qx "OpenCode" < <(printf '%s\n' "${tools[@]}") && [[ "$cap" -gt 0 && "$agents" -gt "$cap" ]]; then
      buf+="  ${C_YELLOW}⚠ OpenCode before ${OPENCODE_QUIET_CAP_VERSION} can skip ~$(( agents - cap )) of ${agents} agents (#27988)${C_RESET}"$'\n'
    fi
    draw_frame "$buf"
    local key; key="$(read_key)"
    case "$key" in
      ENTER) if (( cur==0 )); then REVIEW_RESULT=install; return; fi ;;
      LEFT)  REVIEW_RESULT=back; return ;;
      q|Q|EOF) REVIEW_RESULT=quit; return ;;
    esac
  done
}

# interactive_wizard — drive the three screens; commit to SELECTED_TOOLS /
# FILTER_DIVISIONS. Returns 1 if no TTY (caller falls back).
interactive_wizard() {
  init_ansi
  TEAM_COUNTS=(); local i
  for (( i=0; i<${#ALL_DIVISIONS[@]}; i++ )); do TEAM_COUNTS+=("$(division_count "${ALL_DIVISIONS[$i]}")"); done
  # seed defaults: tools = detected, teams = all
  TOOL_SEL=(); for (( i=0; i<${#ALL_TOOLS[@]}; i++ )); do is_detected "${ALL_TOOLS[$i]}" 2>/dev/null && TOOL_SEL+=(1) || TOOL_SEL+=(0); done
  TEAM_SEL=(); for (( i=0; i<${#ALL_DIVISIONS[@]}; i++ )); do TEAM_SEL+=(1); done

  tui_begin || return 1
  local screen=tools
  while true; do
    case "$screen" in
      tools)  screen_tools;  case "$SEL_RESULT" in next) screen=teams;; quit) tui_end; exit 0;; esac ;;
      teams)  screen_teams;  case "$SEL_RESULT" in next) screen=review;; back) screen=tools;; quit) tui_end; exit 0;; esac ;;
      review) screen_review; case "$REVIEW_RESULT" in install) break;; back) screen=teams;; quit) tui_end; exit 0;; esac ;;
    esac
  done
  tui_end

  # commit
  SELECTED_TOOLS=()
  for (( i=0; i<${#TOOL_SEL[@]}; i++ )); do [[ "${TOOL_SEL[$i]}" == 1 ]] && SELECTED_TOOLS+=("${ALL_TOOLS[$i]}"); done
  FILTER_DIVISIONS=()
  local all=1
  for (( i=0; i<${#TEAM_SEL[@]}; i++ )); do [[ "${TEAM_SEL[$i]}" == 1 ]] || all=0; done
  if [[ "$all" == 0 ]]; then
    for (( i=0; i<${#TEAM_SEL[@]}; i++ )); do [[ "${TEAM_SEL[$i]}" == 1 ]] && FILTER_DIVISIONS+=("${ALL_DIVISIONS[$i]}"); done
  fi
  build_selection
  return 0
}

# ---------------------------------------------------------------------------
# Installers
# ---------------------------------------------------------------------------

install_claude_code() {
  local dest; dest="$(first_target < <(tool_targets claude-code "$SCOPE"))"
  local count=0 dir f slug
  mkdir -p "$dest"
  for dir in "${ALL_DIVISIONS[@]}"; do
    while IFS= read -r -d '' f; do
      is_agent_file "$f" || continue
      slug="$(agent_slug "$f")"; slug_allowed "$slug" || continue
      install_agent_md "$f" "$dest/$(basename "$f")"; incr count
    done < <(find "$AGENTS_ROOT/$dir" -name "*.md" -type f -print0)
  done
  ok "Claude Code: $count agents -> $dest"
  install_claude_code_skills "$dest"
  install_claude_code_statusline "$dest"
  install_claude_code_rate_gate "$dest"
}

# Status lines (docs/adapters/statusline.md). Each tools.json entry declares its
# harness's mechanism as data — a command fed JSON on stdin, built-in footer items,
# a plugin, or nothing — and scripts/statusline-config.py applies it: never an
# overwrite of a status line the user set (kept + warned; --replace-statusline
# replaces it and saves the old value to <settings>.neogo-statusline.bak).
#
# statusline_apply <tool> [extra args] — run the applier, print its events.
statusline_apply() {
  local tool="$1" out level msg; shift
  local args=(--tool "$tool" --home "$HOME" "$@")
  $REPLACE_STATUSLINE && args+=(--replace)
  out="$(uvx python "$SCRIPT_DIR/statusline-config.py" "${args[@]}")" || {
    warn "$tool: status line not installed — scripts/statusline-config.py failed (message above)"
    return 0
  }
  while IFS=$'\t' read -r level msg; do
    case "$level" in
      OK)   ok "$msg" ;;
      WARN) warn "$msg" ;;
      PLAN) printf '      %s\n' "$msg" ;;
      DIM)  dim "  $msg" ;;
    esac
  done <<< "$out"
}

# install_statusline <tool> <scope> [plan] — the generic per-tool step. Status lines are
# user settings: only a user-scope install without --path writes them, except an entry
# with `anyScope` (a tool with no user-scope agents whose status line is still a user
# setting, like its artifacts registration): any install of the tool applies it, scope
# "outside" included (a tool kept out of scope that still syncs its artifacts). An entry
# with `via` is wired by that tool's own installer instead (Claude Code: next to its
# agents dir). With "plan", print what would change and write nothing (--dry-run).
install_statusline() {
  local tool="$1" scope="$2" plan="${3:-}"
  [[ -z "$OVERRIDE_PATH" ]] || return 0
  [[ "$scope" == user || "$(catalog_get CATALOG_SLANY "$tool")" == 1 ]] || return 0
  [[ -z "$(catalog_get CATALOG_SLVIA "$tool")" ]] || return 0
  if [[ "$plan" == plan ]]; then statusline_apply "$tool" --plan; else statusline_apply "$tool"; fi
}

# Claude Code's status line (context bar + subscription 5h/7d quotas) goes next to the
# agents dir, so it follows --scope project and CLAUDE_CONFIG_DIR like the agents do.
#
# `refreshInterval` exists because of the quotas, not the clock. Claude Code
# re-runs the status line when a new ASSISTANT MESSAGE arrives — and a coordinator
# waiting on background subagents produces none, while those subagents keep
# spending the SAME 5h/7d subscription quota. Without the timer the two quota
# bars freeze exactly when they are moving fastest. No hook can force a refresh
# (checked against the hooks reference), so a short timer is the only lever.
#
# 5s is the tick, not the work: statusline.sh gates `git branch` on the newest
# mtime across this session's transcript and its subagents', so an idle tick
# reads a cache instead of walking a repository.
install_claude_code_statusline() {
  local agents_dest="$1"
  [[ "$agents_dest" == */agents ]] || return 0
  statusline_apply claude-code --config "$(dirname "$agents_dest")"
}

# Quota gate: a PreToolUse hook on the Agent and SendMessage tools that denies
# new subagent dispatches and resumes when the 5h window is above 80% or the 7d
# one above 90%. It reads the snapshot statusline.sh writes, so it ships with it.
# Registration is idempotent: an existing hook pointing at agent-rate-gate.sh
# (absolute or ~ path) keeps its command and only gets its matcher set to
# GATE_MATCHER (upgrades the old "Agent"-only block); other hooks are kept.
install_claude_code_rate_gate() {
  local agents_dest="$1" cfg src
  [[ "$agents_dest" == */agents ]] || return 0
  src="$INTEGRATIONS/claude-code/hooks"
  [[ -f "$src/agent-rate-gate.sh" ]] || return 0
  cfg="$(dirname "$agents_dest")"
  mkdir -p "$cfg/hooks"
  install_file "$src/agent-rate-gate.sh" "$cfg/hooks/agent-rate-gate.sh"
  install_file "$src/agent-rate-gate.test.sh" "$cfg/hooks/agent-rate-gate.test.sh"
  chmod +x "$cfg/hooks/agent-rate-gate.sh" "$cfg/hooks/agent-rate-gate.test.sh" 2>/dev/null || true
  uvx python - "$cfg/settings.json" "$cfg/hooks/agent-rate-gate.sh" <<'PY'
import json, sys
from pathlib import Path
path, script = Path(sys.argv[1]), sys.argv[2]
data = json.loads(path.read_text()) if path.exists() and path.read_text().strip() else {}
GATE_MATCHER = "Agent|SendMessage"
pre = data.setdefault("hooks", {}).setdefault("PreToolUse", [])
mine = [e for e in pre
        if any(h.get("command", "").endswith("agent-rate-gate.sh") for h in e.get("hooks", []))]
if mine and all(e.get("matcher") == GATE_MATCHER for e in mine):
    sys.exit(0)  # already registered
for e in mine:
    e["matcher"] = GATE_MATCHER
if not mine:
    pre.append({"matcher": GATE_MATCHER, "hooks": [{"type": "command", "command": script, "timeout": 10}]})
path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n")
PY
  ok "Claude Code: quota gate -> $cfg/hooks/agent-rate-gate.sh (PreToolUse/Agent|SendMessage registered if absent; AGENT_GATE_OFF=1 disables)"
}

# Skills ship next to the agents dir (~/.claude/skills). Only installed when
# the agents dest is a .../agents dir, so an arbitrary --path is left alone.
# skill_owner <SKILL.md> — slug of the agent a skill belongs to: the `agent`
# key of its flow-style `metadata: { agent: <slug> }`, else the skill's own
# directory name (skill <slug> wears agent <slug>, as /maestro does).
skill_owner() {
  local owner
  owner="$(get_field metadata "$1" | sed -n 's/.*agent:[[:space:]]*\([a-z0-9-]*\).*/\1/p')"
  printf '%s' "${owner:-$(basename "$(dirname "$1")")}"
}

# Skills this installer put in a skills dir are listed in its manifest, one slug
# per line. Only a listed skill is ever removed or replaced: a user's own skill
# that shares a slug with ours is refused, never deleted. A dir with no entry whose
# content is identical to ours (an install from before the manifest) is adopted:
# replacing it loses nothing.
SKILLS_MANIFEST=.neogo-agents-skills
skill_is_ours() { grep -qxF -- "$2" "$1/$SKILLS_MANIFEST" 2>/dev/null; }
skill_mark_ours() { skill_is_ours "$1" "$2" || printf '%s\n' "$2" >> "$1/$SKILLS_MANIFEST"; }
# Skills refused this run (slug or reason); summarized at the end, exit 3.
SKILLS_REFUSED=()

# skill_tree_print <dir> — "<blob> <path>" per file, sorted, build junk excluded
# (the same set the copy drops), in the shape git ls-tree gives a published one.
# Symlinks are listed too: a link the user put in the dir then matches no published
# version, so the skill is refused instead of replaced (the link would be lost).
skill_tree_print() {
  (cd "$1" && find . \( -type d \( -name __pycache__ -o -name .pytest_cache \) -prune \) \
      -o \( \( -type f -o -type l \) ! -name '*.py[co]' ! -name .DS_Store -print \) | sed 's|^\./||' | LC_ALL=C sort > "$2.paths" \
    && awk -v d="$PWD/" '{ print d $0 }' "$2.paths" | git hash-object --no-filters --stdin-paths | paste -d' ' - "$2.paths")
  # absolute paths: inside a git work tree (a dotfiles repo) relative ones resolve from its top
  rm -f "$2.paths"
}

# skill_is_published <slug> <installed dir> — 0 when the installed dir is byte
# for byte a version of skills/<slug> this repo has ever committed: a NeoGoAgents
# install from before the manifest. Reads the repo's git history only now, at
# install time; nothing about the repo is written into the installed skill.
# No git or no history (tarball, shallow clone) => 1, so the caller refuses.
skill_is_published() {
  local slug="$1" dir="$2" tmp c rc=1
  command -v git >/dev/null 2>&1 || return 1
  git -C "$REPO_ROOT" rev-parse --git-dir >/dev/null 2>&1 || return 1
  tmp="$(mktemp)"
  skill_tree_print "$dir" "$tmp" > "$tmp" || { rm -f "$tmp"; return 1; }
  for c in $(git -C "$REPO_ROOT" log --format=%H -- "skills/$slug" 2>/dev/null); do
    if git -C "$REPO_ROOT" -c core.quotePath=false ls-tree -r "$c" -- "skills/$slug/" \
      | awk -F'\t' -v p="skills/$slug/" '{ split($1, a, " "); print a[3] " " substr($2, length(p) + 1) }' \
      | LC_ALL=C sort -k2 | cmp -s - "$tmp"; then rc=0; break; fi
  done
  rm -f "$tmp"
  return "$rc"
}

# report_skill_refusals — end-of-run summary; exit 3 when any skill or $HOME/bin file was refused.
report_skill_refusals() {
  [[ ${#SKILLS_REFUSED[@]} -gt 0 ]] \
    && err "${#SKILLS_REFUSED[@]} skill(s) refused: ${SKILLS_REFUSED[*]} — see the [ERR] lines above. Move each away (or delete it, if it is an old NeoGoAgents install), then rerun."
  [[ ${#BIN_REFUSED[@]} -gt 0 ]] \
    && err "${#BIN_REFUSED[@]} file(s) in $HOME/bin refused: ${BIN_REFUSED[*]} — see the [ERR] lines above."
  [[ ${#SKILLS_REFUSED[@]} -eq 0 && ${#BIN_REFUSED[@]} -eq 0 ]] || exit 3
}

# The artifact launcher and the harness wrappers live in $HOME/bin (user scope): copies of
# scripts/artifacts.sh and scripts/neogo-wrapper.sh, never links into the repository.
# BIN_MANIFEST lists what this installer put there, one "name<TAB>sha256" per line: a file is
# ours only while its content still has that hash (or is byte-identical to what this version
# installs; an old names-only line owns nothing else). Anything else — a foreign file of the
# same name, or one the user changed — is refused on install and kept on --uninstall-artifacts,
# which otherwise removes exactly our files, so PATH falls back to the real binaries.
BIN_MANIFEST=.neogo-agents-bin
BIN_REFUSED=()
# bin_wrapper_name <tool> — its shortcuts in $HOME/bin: tools.json launcher.bins (none if absent).
bin_wrapper_name() { catalog_get CATALOG_LAUNCH "$1"; }
# bin_tool <name> — the tool whose launcher.bins holds name (fails for any other name).
bin_tool() {
  local i n
  for (( i=0; i<${#CATALOG_KEYS[@]}; i++ )); do
    for n in ${CATALOG_LAUNCH[$i]}; do [[ "$n" == "$1" ]] && { printf '%s' "${CATALOG_KEYS[$i]}"; return 0; }; done
  done
  return 1
}
bin_src() { if [[ "$1" == neogo-artifacts ]]; then echo "$SCRIPT_DIR/artifacts.sh"; else echo "$SCRIPT_DIR/neogo-wrapper.sh"; fi; }
# bin_render <name> — what this version installs as $HOME/bin/<name>: the wrapper carries its
# tool id (the wrapper never reads tools.json at run time).
bin_render() {
  local tool
  if [[ "$1" == neogo-artifacts ]]; then cat "$(bin_src "$1")"; return; fi
  tool="$(bin_tool "$1")" || return 1
  sed "s/^tool=''  # set by install.sh/tool='$tool'  # set by install.sh/" "$(bin_src "$1")"
}
# bin_hash <file> — sha256 of a regular file (never through a symlink).
bin_hash() {
  local h
  [[ -f "$1" && ! -L "$1" ]] || return 1
  if command -v sha256sum >/dev/null; then h="$(sha256sum < "$1")"; else h="$(shasum -a 256 < "$1")"; fi || return 1
  printf '%s' "${h%% *}"
}
# bin_ours <name> — $HOME/bin/<name> is a file NeoGoAgents installed and nobody changed since.
bin_ours() {
  local f="$HOME/bin/$1" listed h
  [[ -f "$f" && ! -L "$f" ]] || return 1
  # Identical to what this version installs, or to the unrendered wrapper an older one copied.
  { bin_render "$1" | cmp -s - "$f"; } && return 0
  cmp -s "$(bin_src "$1")" "$f" && return 0
  listed="$(awk -F '\t' -v n="$1" '$1 == n { print $2; exit }' "$HOME/bin/$BIN_MANIFEST" 2>/dev/null)" || return 1
  h="$(bin_hash "$f")" || return 1
  [[ -n "$listed" && "$listed" == "$h" ]]
}
# bin_record <name> <hash> — sets the manifest line of name (atomic rewrite, unchanged when equal).
bin_record() {
  local m="$HOME/bin/$BIN_MANIFEST" tmp
  [[ -f "$m" ]] && grep -qxF -- "$1"$'\t'"$2" "$m" && return 0
  tmp="$(mktemp "$HOME/bin/.neogo-agents-bin.XXXXXX")" || return 1
  { if [[ -f "$m" ]]; then awk -F '\t' -v n="$1" '$1 != n' "$m"; fi; printf '%s\t%s\n' "$1" "$2"; } > "$tmp" \
    && mv -f "$tmp" "$m" || { rm -f -- "$tmp"; return 1; }
}

# install_artifacts_bin [tool...] — the neogo-artifacts core plus the launcher wrappers of the
# given tools (launcher.bins in tools.json) in $HOME/bin.
install_artifacts_bin() {
  local bin="$HOME/bin" t name tmp h names=(neogo-artifacts)
  for t in "$@"; do
    for name in $(bin_wrapper_name "$t"); do names+=("$name"); done
  done
  mkdir -p "$bin"
  if [[ -e "$bin/$BIN_MANIFEST" && ! -f "$bin/$BIN_MANIFEST" ]]; then
    err "$bin: nothing installed — $bin/$BIN_MANIFEST is not a regular file, so it is not the NeoGoAgents manifest. Move it away, then rerun."
    BIN_REFUSED+=("$BIN_MANIFEST"); return 0
  fi
  for name in "${names[@]}"; do
    if [[ -e "$bin/$name" || -L "$bin/$name" ]] && ! bin_ours "$name"; then
      err "$bin/$name already exists and was not installed by NeoGoAgents (not listed in $bin/$BIN_MANIFEST, or changed since it was installed) — not replaced. If it is the real $name, keep it: that harness then runs unmanaged; otherwise move it away and rerun."
      BIN_REFUSED+=("$name"); continue
    fi
    # mktemp: a fresh, unpredictable name created exclusively, so no pre-existing symlink is followed.
    if ! tmp="$(mktemp "$bin/.$name.XXXXXX")" || ! bin_render "$name" > "$tmp" || ! chmod 755 "$tmp" \
      || ! mv -f "$tmp" "$bin/$name" || ! h="$(bin_hash "$bin/$name")" || ! bin_record "$name" "$h"; then
      [[ -z "${tmp:-}" ]] || rm -f -- "$tmp"
      err "$bin/$name: could not install (check that $bin is writable)"; BIN_REFUSED+=("$name"); continue
    fi
    ok "$bin/$name"
    [[ "$name" == neogo-artifacts ]] || bin_path_check "$name"
  done
}

# bin_path_check <name> — the shortcut only takes effect when PATH finds $HOME/bin/<name> before
# the real binary; PATH order depends on the distro, the OS and the user's shell files. Checked
# against this installer's PATH, warned on stderr; shell startup files are never edited.
bin_path_check() {
  local found
  found="$(command -v -- "$1" 2>/dev/null)" || found=""
  [[ -n "$found" && "$found" -ef "$HOME/bin/$1" ]] && return 0
  if [[ -z "$found" ]]; then
    warn "$HOME/bin/$1 is installed, but $HOME/bin is not in PATH, so '$1' does not run through the NeoGoAgents wrapper. Fix: add $HOME/bin to the front of PATH in your shell startup file (the installer never edits it)." >&2
  else
    warn "'$1' resolves to $found, not to the NeoGoAgents wrapper $HOME/bin/$1: ${found%/*} comes before $HOME/bin in PATH, so that session runs unmanaged. Fix: put $HOME/bin before ${found%/*} in PATH in your shell startup file (the installer never edits it), or start it as $HOME/bin/$1." >&2
  fi
}

# uninstall_artifacts_bin all | only <tool>... — removes only the manifest's files (known names,
# never a path) that still hold what NeoGoAgents installed; a changed one is kept and named.
# "only" (--tool): just those tools' launcher.bins shortcuts; the neogo-artifacts core and the
# manifest go too only when no other tool still calls the core: no other tool's shortcut stays in
# the manifest and no tool left out of --tool has its artifacts registration on disk (adapter data:
# its BEGIN neogo-*-artifacts marker or its artifacts install-dir; a hook without the core fails open).
uninstall_artifacts_bin() {
  local bin="$HOME/bin" m="$HOME/bin/$BIN_MANIFEST" mode="$1" name t only=' ' keep_core=0 tmp
  shift
  [[ -e "$m" ]] || { ok "nothing to remove: no $m (NeoGoAgents installed nothing in $bin)"; return 0; }
  [[ -f "$m" ]] || { err "$m is not a regular file — not the NeoGoAgents manifest; remove nothing. Move it away, then rerun."; exit 1; }
  if [[ "$mode" == only ]]; then
    # With --tool, the other tools keep their $HOME/bin: only the chosen tools' shortcuts go.
    for t in "$@"; do for name in $(bin_wrapper_name "$t"); do only+="$name "; done; done
    while IFS=$'\t' read -r name _; do
      [[ "$name" != neogo-artifacts && "$only" != *" $name "* && -e "$bin/$name" ]] && bin_tool "$name" >/dev/null && keep_core=1
    done < "$m"
    if (( ! keep_core )); then
      for t in "${CATALOG_KEYS[@]}"; do
        [[ " $* " != *" $t "* ]] && tool_artifacts_installed "$t" && { keep_core=1; break; }
      done
    fi
    (( keep_core )) || only+='neogo-artifacts '
  fi
  while IFS=$'\t' read -r name _; do
    # Known names only (never a path): neogo-artifacts or a launcher.bins name of tools.json.
    [[ "$name" == neogo-artifacts ]] || bin_tool "$name" >/dev/null || continue
    [[ "$mode" == all || "$only" == *" $name "* ]] || continue
    [[ -e "$bin/$name" || -L "$bin/$name" ]] || continue
    if ! bin_ours "$name"; then
      warn "$bin/$name kept: it changed since NeoGoAgents installed it (or is not a regular file) — remove it yourself if you do not need it"
    elif $DRY_RUN; then dim "would remove $bin/$name"; else rm -f -- "$bin/$name"; ok "removed $bin/$name"; fi
  done < "$m"
  (( keep_core == 0 )) || dim "kept $bin/neogo-artifacts: other tools still call it (their shortcuts or artifacts registrations) (run --uninstall-artifacts without --tool to remove everything)"
  $DRY_RUN && return 0
  if [[ "$mode" == all || "$only" == *' neogo-artifacts '* ]]; then rm -f -- "$m"; return 0; fi
  # Manifest rewritten without the rows whose files were just removed.
  tmp="$(mktemp "$bin/.neogo-agents-bin.XXXXXX")" || return 1
  while IFS= read -r t; do
    name="${t%%$'\t'*}"
    [[ "$only" == *" $name "* && ! -e "$bin/$name" && ! -L "$bin/$name" ]] || printf '%s\n' "$t"
  done < "$m" > "$tmp" && mv -f "$tmp" "$m" || { rm -f -- "$tmp"; return 1; }
}

# A skill is its whole directory (SKILL.md plus scripts/, references/, ...):
# copied recursively into a staging dir; once complete it replaces the previous
# install of that one skill, so no stale file survives, and a
# copy drops build junk (__pycache__, .pyc, .pytest_cache, .DS_Store).
install_claude_code_skills() {
  local agents_dest="$1" skills_dest skill slug
  [[ "$agents_dest" == */agents ]] || return 0
  [[ -d "$REPO_ROOT/skills" ]] || return 0
  skills_dest="$(dirname "$agents_dest")/skills"
  mkdir -p "$skills_dest"
  if [[ -e "$skills_dest/$SKILLS_MANIFEST" && ! -f "$skills_dest/$SKILLS_MANIFEST" ]]; then
    err "Claude Code: no skill installed — $skills_dest/$SKILLS_MANIFEST is a directory (or not a regular file), not the NeoGoAgents skills manifest. Move it away, then rerun."
    SKILLS_REFUSED+=("(all: bad manifest)")
    return 0
  fi
  for skill in "$REPO_ROOT"/skills/*/; do
    skill="${skill%/}"
    [[ -f "$skill/SKILL.md" ]] || continue
    slug="$(basename "$skill")"
    [[ -n "$slug" ]] || continue
    # skip the skill when its owning agent was not selected
    slug_allowed "$(skill_owner "$skill/SKILL.md")" || continue
    if [[ -e "$skills_dest/$slug" || -L "$skills_dest/$slug" ]] \
      && ! skill_is_ours "$skills_dest" "$slug" \
      && ! diff -rq -x __pycache__ -x '*.py[co]' -x .pytest_cache -x .DS_Store "$skill" "$skills_dest/$slug" > /dev/null 2>&1 \
      && ! skill_is_published "$slug" "$skills_dest/$slug"; then
      err "Claude Code: skill /$slug not installed — $skills_dest/$slug already exists and was not installed by NeoGoAgents (not listed in $skills_dest/$SKILLS_MANIFEST, and matches no published version of ours). Rename or move it away, then rerun."
      SKILLS_REFUSED+=("$slug")
      continue
    fi
    # The new copy is built (and its binary fetched) in a staging dir: only a complete
    # one replaces the installed skill, so a failure keeps the previous version intact.
    local stage="$skills_dest/.$slug.new"
    rm -rf "${stage:?}"
    cp -R "$skill" "$stage"
    # build junk (bytecode caches, test caches, Finder files) never ships
    find "$stage" \( -type d \( -name __pycache__ -o -name .pytest_cache \) -prune -exec rm -rf {} + \) \
      -o \( -type f \( -name '*.py[co]' -o -name .DS_Store \) -exec rm -f {} + \)
    if ! install_skill_binary "$stage"; then
      rm -rf "${stage:?}"   # never leave a skill without its binary
      err "Claude Code: skill /$slug not installed (see above)$([[ -e "$skills_dest/$slug" ]] && echo "; the installed version is kept")"
      SKILLS_REFUSED+=("$slug (binary)")
      continue
    fi
    rm -rf "${skills_dest:?}/$slug"
    mv "$stage" "$skills_dest/$slug"
    skill_mark_ours "$skills_dest" "$slug"
    ok "Claude Code: skill /$slug -> $skills_dest/$slug"
  done
}

# Platforms (os-arch) a skill's prebuilt binary is published for.
SKILL_PLATFORMS="linux-amd64 linux-arm64 darwin-amd64 darwin-arm64 windows-amd64 windows-arm64"

# detect_platform — os-arch of this machine; AGENCY_PLATFORM overrides (tests).
detect_platform() {
  if [[ -n "${AGENCY_PLATFORM:-}" ]]; then printf '%s' "$AGENCY_PLATFORM"; return; fi
  local os arch
  case "$(uname -s)" in
    Linux) os=linux ;; Darwin) os=darwin ;; MINGW*|MSYS*|CYGWIN*) os=windows ;; *) os="$(uname -s)" ;;
  esac
  case "$(uname -m)" in
    x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) arch="$(uname -m)" ;;
  esac
  printf '%s-%s' "$os" "$arch"
}

# install_skill_binary <installed skill dir> — a skill shipping release.conf
# (binary=<name>, url=<Release download URL>) gets ONE prebuilt binary, this
# platform's, downloaded from that Release and checked against the skill's
# versioned SHA256SUMS, at bin/<name> (bin/<name>.exe on Windows). Any
# failure returns 1 with the reason; the caller drops the whole skill.
install_skill_binary() {
  local dir="$1" conf="$1/release.conf" name url plat asset want got tmp target
  [[ -f "$conf" ]] || return 0
  name="$(sed -n 's/^binary=//p' "$conf")"
  url="$(sed -n 's/^url=//p' "$conf")"
  if [[ -z "$name" || -z "$url" ]]; then
    err "no Release pinned in $(basename "$dir")/release.conf (binary= and url=); its binary ships only from a published release"
    return 1
  fi
  plat="$(detect_platform)"
  case " $SKILL_PLATFORMS " in
    *" $plat "*) ;;
    *) err "no prebuilt $name for $plat (supported: $SKILL_PLATFORMS)"; return 1 ;;
  esac
  asset="$name-$plat"; target="$dir/bin/$name"
  if [[ "$plat" == windows-* ]]; then asset="$asset.exe"; target="$target.exe"; fi
  want="$(awk -v a="$asset" '$2 == a || $2 == "*" a { print $1 }' "$dir/SHA256SUMS" 2>/dev/null)"
  [[ -n "$want" ]] || { err "no checksum for $asset in $(basename "$dir")/SHA256SUMS"; return 1; }
  command -v curl >/dev/null || { err "curl is required to download $asset"; return 1; }
  mkdir -p "$dir/bin"
  tmp="$dir/bin/.$asset.part"
  if ! curl -fsSL "$url/$asset" -o "$tmp"; then
    rm -f "$tmp"; err "could not download $url/$asset"; return 1
  fi
  if command -v sha256sum >/dev/null; then got="$(sha256sum "$tmp")"; else got="$(shasum -a 256 "$tmp")"; fi
  if [[ "${got%% *}" != "$want" ]]; then
    rm -f "$tmp"; err "checksum mismatch for $asset; refusing it"; return 1
  fi
  chmod +x "$tmp" && mv -f "$tmp" "$target"
}

install_copilot() {
  # tools.json gives user scope two destinations (.github + .copilot) and
  # project scope one (.github). Classify by catalog role BEFORE resolve_dest
  # applies env/--path: an overridden .github path no longer ends in
  # /.github/agents. --path is one shared destination (secondary suppressed).
  local dest_github="" dest_copilot="" p
  while IFS= read -r p; do
    if [[ "$p" == */.github/agents ]]; then dest_github="$p"; else dest_copilot="$p"; fi
  done < <(tool_default_paths copilot "$SCOPE")
  [[ -n "$dest_github" ]] || { err "Copilot: tools.json has no '$SCOPE' destination."; return 1; }
  dest_github="$(resolve_dest copilot "$dest_github")"
  [[ -n "$OVERRIDE_PATH" ]] && dest_copilot=""
  local count=0 dir f slug
  mkdir -p "$dest_github"
  if [[ -n "$dest_copilot" ]]; then mkdir -p "$dest_copilot"; fi
  for dir in "${ALL_DIVISIONS[@]}"; do
    while IFS= read -r -d '' f; do
      is_agent_file "$f" || continue
      slug="$(agent_slug "$f")"; slug_allowed "$slug" || continue
      install_agent_md "$f" "$dest_github/$(basename "$f")"
      if [[ -n "$dest_copilot" ]]; then install_agent_md "$f" "$dest_copilot/$(basename "$f")"; fi
      incr count
    done < <(find "$AGENTS_ROOT/$dir" -name "*.md" -type f -print0)
  done
  ok "Copilot: $count agents -> $dest_github"
  if [[ -n "$dest_copilot" ]]; then ok "Copilot: $count agents -> $dest_copilot"; fi
  warn "Copilot: Verify VS Code setting 'chat.agentFilesLocations' includes your install path."
  dim  "         Open Settings (Ctrl/Cmd+,) -> search 'chat.agentFilesLocations'"
}

install_antigravity() {
  local src="$CONVERTED/antigravity"
  local dest; dest="$(first_target < <(tool_targets antigravity "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/antigravity missing — rerun ./scripts/install.sh --tool antigravity"; return 1; }
  mkdir -p "$dest"
  local d
  while IFS= read -r -d '' d; do
    local name; name="$(basename "$d")"
    slug_allowed "$name" || continue
    mkdir -p "$dest/$name"
    install_file "$d/SKILL.md" "$dest/$name/SKILL.md"
    incr count
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)
  ok "Antigravity: $count skills -> $dest"
}

install_osaurus() {
  local src="$CONVERTED/osaurus"
  local dest; dest="$(first_target < <(tool_targets osaurus "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/osaurus missing — rerun ./scripts/install.sh --tool osaurus"; return 1; }
  mkdir -p "$dest"
  local d
  while IFS= read -r -d '' d; do
    local name; name="$(basename "$d")"
    slug_allowed "$name" || continue
    mkdir -p "$dest/$name"
    install_file "$d/SKILL.md" "$dest/$name/SKILL.md"
    incr count
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)
  ok "Osaurus: $count skills -> $dest"
}

install_gemini_cli() {
  local src="$CONVERTED/gemini-cli/agents"
  local dest; dest="$(first_target < <(tool_targets gemini-cli "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/gemini-cli/agents missing — rerun ./scripts/install.sh --tool gemini-cli"; return 1; }
  mkdir -p "$dest"
  local f
  while IFS= read -r -d '' f; do
    slug_allowed "$(basename "$f" .md)" || continue
    install_file "$f" "$dest/"
    incr count
  done < <(find "$src" -maxdepth 1 -name "*.md" -print0)
  ok "Gemini CLI: $count agents -> $dest"
}

install_opencode() {
  local src="$CONVERTED/opencode"
  local dest; dest="$(first_target < <(tool_targets opencode "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/opencode missing — rerun ./scripts/install.sh --tool opencode"; return 1; }
  # Support both flat layout (adapters/opencode/*.md) and nested (adapters/opencode/agents/*.md)
  local search_dir="$src"
  [[ -d "$src/agents" ]] && search_dir="$src/agents"
  mkdir -p "$dest"
  local f base
  while IFS= read -r -d '' f; do
    base="$(basename "$f")"
    [[ "$base" == "README.md" ]] && continue
    slug_allowed "${base%.md}" || continue
    install_file "$f" "$dest/"; incr count
  done < <(find "$search_dir" -maxdepth 1 -name "*.md" -print0)
  if (( count == 0 )); then
    warn "OpenCode: no agent files found in $search_dir — rerun ./scripts/install.sh --tool opencode."
  else
    ok "OpenCode: $count agents -> $dest"
  fi
  capacity_warn opencode "$count"
  dim "OpenCode: $SCOPE scope from tools.json; use --scope to switch."
}

install_openclaw() {
  local src="$CONVERTED/openclaw"
  local dest; dest="$(first_target < <(tool_targets openclaw "$SCOPE"))"
  local count=0
  local existing_agents="" moved=() relocate_failed=() linked=()
  # Workspaces lived in ~/.openclaw/agency-agents before: only our three files per agent move,
  # and never through a symlink (a linked dir or file is the user's, so that agent is skipped).
  local old="" ; [[ "$(basename "$dest")" == neogoagents ]] && old="$(dirname "$dest")/agency-agents"
  if [[ -n "$old" && -L "$old" ]]; then
    warn "OpenClaw: $old is a symlink — the old workspaces are not migrated; move them away by hand if they are ours"
    old=""
  fi
  [[ -d "$src" ]] || { err "adapters/openclaw missing — rerun ./scripts/install.sh --tool openclaw"; return 1; }
  mkdir -p "$dest"
  if command -v openclaw >/dev/null 2>&1; then
    existing_agents=$'\n'"$(openclaw agents list --json 2>/dev/null | grep -o '"id"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"\([^"]*\)"$/\1/')"$'\n'
  fi
  local d
  while IFS= read -r -d '' d; do
    local name; name="$(basename "$d")"
    slug_allowed "$name" || continue
    [[ -f "$d/SOUL.md" && -f "$d/AGENTS.md" && -f "$d/IDENTITY.md" ]] || continue
    mkdir -p "$dest/$name"
    install_file "$d/SOUL.md" "$dest/$name/SOUL.md"
    install_file "$d/AGENTS.md" "$dest/$name/AGENTS.md"
    install_file "$d/IDENTITY.md" "$dest/$name/IDENTITY.md"
    local has_old=0 f
    if [[ -n "$old" && -f "$old/$name/SOUL.md" && -f "$old/$name/AGENTS.md" && -f "$old/$name/IDENTITY.md" ]]; then
      has_old=1
      for f in "$old/$name" "$old/$name/SOUL.md" "$old/$name/AGENTS.md" "$old/$name/IDENTITY.md"; do
        [[ -L "$f" ]] && has_old=0
      done
      (( has_old )) || linked+=("$name")
    fi
    if command -v openclaw >/dev/null 2>&1; then
      if [[ "$existing_agents" != *$'\n'"$name"$'\n'* ]]; then
        openclaw agents add "$name" --workspace "$dest/$name" --non-interactive || true
      elif (( has_old )); then
        # documented relocation of an existing agent (docs.openclaw.ai/cli/agents); a failure
        # keeps the old workspace, so the next install retries
        openclaw config set "agents.entries.$name.workspace" "$dest/$name" > /dev/null 2>&1 \
          || { relocate_failed+=("$name"); has_old=0; }
      fi
    elif (( has_old )); then
      moved+=("$name")
    fi
    if (( has_old )); then
      rm -f "$old/$name/SOUL.md" "$old/$name/AGENTS.md" "$old/$name/IDENTITY.md"
      rmdir "$old/$name" 2>/dev/null || true   # a file of the user's keeps the dir
    fi
    (( count++ )) || true
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)
  if (( count == 0 )); then
    err "adapters/openclaw contains no generated workspaces — rerun ./scripts/install.sh --tool openclaw"
    return 1
  fi
  ok "OpenClaw: $count workspaces -> $dest"
  [[ -n "$old" ]] && rmdir "$old" 2>/dev/null && ok "OpenClaw: removed the old workspaces dir $old"
  local n
  for n in ${relocate_failed[@]+"${relocate_failed[@]}"}; do
    warn "OpenClaw: could not re-point agent '$n' — its old workspace in $old/$n is kept and the next install retries; or run: openclaw config set agents.entries.$n.workspace $dest/$n"
  done
  for n in ${linked[@]+"${linked[@]}"}; do
    warn "OpenClaw: $old/$n holds a symlink — not migrated; move it away by hand if it is ours"
  done
  if [[ ${#moved[@]} -gt 0 ]]; then
    warn "OpenClaw: ${#moved[@]} workspaces moved from $old to $dest — if OpenClaw already knows these agents, re-point each one: openclaw config set agents.entries.<id>.workspace $dest/<id> (e.g. openclaw config set agents.entries.${moved[0]}.workspace $dest/${moved[0]})"
  fi
  if command -v openclaw >/dev/null 2>&1; then
    warn "OpenClaw: run 'openclaw gateway restart' to activate new agents"
  fi
}

install_cursor() {
  local src="$CONVERTED/cursor/rules"
  local dest; dest="$(first_target < <(tool_targets cursor "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/cursor missing — rerun ./scripts/install.sh --tool cursor"; return 1; }
  mkdir -p "$dest"
  local f
  while IFS= read -r -d '' f; do
    slug_allowed "$(basename "$f" .mdc)" || continue
    install_file "$f" "$dest/"; incr count
  done < <(find "$src" -maxdepth 1 -name "*.mdc" -print0)
  ok "Cursor: $count rules -> $dest"
  dim "Cursor: $SCOPE scope from tools.json; use --scope project to install here."
}

install_aider() {
  local src="$CONVERTED/aider/CONVENTIONS.md"
  local dest; dest="$(first_target < <(tool_targets aider "$SCOPE"))"
  [[ -f "$src" ]] || { err "adapters/aider/CONVENTIONS.md missing — rerun ./scripts/install.sh --tool aider"; return 1; }
  mkdir -p "$(dirname "$dest")"
  if [[ -f "$dest" ]]; then
    warn "Aider: CONVENTIONS.md already exists at $dest (remove to reinstall)."
    return 0
  fi
  install_file "$src" "$dest"
  ok "Aider: installed -> $dest"
  $SELECTION_ACTIVE && warn "Aider: single-file format — team/agent filtering N/A (installs the full roster)."
  dim "Aider: $SCOPE scope from tools.json; --path overrides this file."
}

install_windsurf() {
  local src="$CONVERTED/windsurf/.windsurfrules"
  local dest; dest="$(first_target < <(tool_targets windsurf "$SCOPE"))"
  [[ -f "$src" ]] || { err "adapters/windsurf/.windsurfrules missing — rerun ./scripts/install.sh --tool windsurf"; return 1; }
  mkdir -p "$(dirname "$dest")"
  if [[ -f "$dest" ]]; then
    warn "Windsurf: .windsurfrules already exists at $dest (remove to reinstall)."
    return 0
  fi
  install_file "$src" "$dest"
  ok "Windsurf: installed -> $dest"
  $SELECTION_ACTIVE && warn "Windsurf: single-file format — team/agent filtering N/A (installs the full roster)."
  dim "Windsurf: $SCOPE scope from tools.json; --path overrides this file."
}

install_qwen() {
  local src="$CONVERTED/qwen/agents"
  local dest; dest="$(first_target < <(tool_targets qwen "$SCOPE"))"
  local count=0

  [[ -d "$src" ]] || { err "adapters/qwen missing — rerun ./scripts/install.sh --tool qwen"; return 1; }

  mkdir -p "$dest"

  local f
  while IFS= read -r -d '' f; do
    slug_allowed "$(basename "$f" .md)" || continue
    install_file "$f" "$dest/"
    incr count
  done < <(find "$src" -maxdepth 1 -name "*.md" -print0)

  ok "Qwen Code: installed $count agents to $dest"
  dim "Qwen Code: $SCOPE scope from tools.json; use --scope to switch."
  warn "Tip: Run '/agents manage' in Qwen Code to refresh, or restart session"
}

install_zcode() {
  local src="$CONVERTED/zcode/agents"
  local dest; dest="$(first_target < <(tool_targets zcode "$SCOPE"))"
  local count=0

  [[ -d "$src" ]] || { err "adapters/zcode missing — rerun ./scripts/install.sh --tool zcode"; return 1; }

  mkdir -p "$dest"

  local f
  while IFS= read -r -d '' f; do
    slug_allowed "$(basename "$f" .md)" || continue
    install_file "$f" "$dest/"
    incr count
  done < <(find "$src" -maxdepth 1 -name "*.md" -print0)

  ok "ZCode: installed $count agents to $dest"
  dim "ZCode: $SCOPE scope from tools.json; ZCODE_AGENTS_DIR or --path overrides it."
}

install_kimi() {
  local src="$CONVERTED/kimi"
  local dest; dest="$(first_target < <(tool_targets kimi "$SCOPE"))"
  local count=0

  [[ -d "$src" ]] || { err "adapters/kimi missing — rerun ./scripts/install.sh --tool kimi"; return 1; }

  mkdir -p "$dest"

  local d
  while IFS= read -r -d '' d; do
    local name; name="$(basename "$d")"
    slug_allowed "$name" || continue
    mkdir -p "$dest/$name"
    install_file "$d/agent.yaml" "$dest/$name/agent.yaml"
    install_file "$d/system.md" "$dest/$name/system.md"
    incr count
  done < <(find "$src" -mindepth 1 -maxdepth 1 -type d -print0)

  ok "Kimi Code: installed $count agents to $dest"
  ok "Usage: kimi --agent-file $dest/<agent-name>/agent.yaml"
}

install_codex() {
  local src="$CONVERTED/codex/agents"
  local dest; dest="$(first_target < <(tool_targets codex "$SCOPE"))"
  local count=0
  [[ -d "$src" ]] || { err "adapters/codex missing — rerun ./scripts/install.sh --tool codex"; return 1; }
  mkdir -p "$dest"
  local f
  while IFS= read -r -d '' f; do
    slug_allowed "$(basename "$f" .toml)" || continue
    install_file "$f" "$dest/"
    incr count
  done < <(find "$src" -maxdepth 1 -name "*.toml" -print0)
  ok "Codex: $count agents -> $dest"
}

install_vibe() {
  local src_agents="$CONVERTED/vibe/agents"
  local src_prompts="$CONVERTED/vibe/prompts"
  local dest; dest="$(first_target < <(tool_targets vibe "$SCOPE"))"
  local count=0
  
  [[ -d "$src_agents" && -d "$src_prompts" ]] || { err "adapters/vibe missing — rerun ./scripts/install.sh --tool vibe"; return 1; }
  
  mkdir -p "$dest/agents" "$dest/prompts"
  
  local agent_file prompt_file slug
  
  while IFS= read -r -d '' agent_file; do
    slug="$(basename "$agent_file" .toml)"
    slug_allowed "$slug" || continue
    
    # Find the corresponding prompt file
    prompt_file="$src_prompts/$slug.md"
    
    [[ -f "$prompt_file" ]] || continue
    
    install_file "$agent_file" "$dest/agents/"
    install_file "$prompt_file" "$dest/prompts/"
    incr count
  done < <(find "$src_agents" -maxdepth 1 -name "*.toml" -print0)
  
  ok "Mistral Vibe: $count agents -> $dest/agents/ and $dest/prompts/"
}

vibe_home_dir() {
  printf '%s\n' "${VIBE_HOME:-${HOME}/.vibe}"
}

hermes_home_dir() {
  dash_safe "${HERMES_HOME:-${HOME}/.hermes}"; printf '\n'
}

# ensure_hermes_plugin_enabled [old_plugin] — puts neogoagents-router in plugins.enabled of
# config.yaml (backup first); an entry named old_plugin is renamed to it in place.
ensure_hermes_plugin_enabled() {
  local hermes_home config plugin backup old_plugin="${1:-}"
  hermes_home="$(hermes_home_dir)"
  config="${hermes_home}/config.yaml"
  plugin="neogoagents-router"
  mkdir -p "$hermes_home"
  backup="${config}.bak.neogoagents-plugin.$$"
  [[ -f "$config" ]] && cp "$config" "$backup"
  uvx python - "$config" "$plugin" "$old_plugin" <<'PY'
from pathlib import Path
import sys
import re

path = Path(sys.argv[1])
plugin = sys.argv[2]
old = sys.argv[3] if len(sys.argv) > 3 else ""
text = path.read_text() if path.exists() else ""
lines = text.splitlines()
plugin_strip = plugin.strip()

# Locate the plugins block boundaries, the indent of the enabled: key, and
# the indent of any existing list items beneath it. Tracking these explicitly
# avoids the previous bug where the script hardcoded "  " and broke any
# config that used a different list-item indent (Hermes' default is 4 spaces).
plugin_start = None
end_line = None
enabled_indent = ""
item_indent = ""
has_enabled = False
enabled_empty = False
for i, line in enumerate(lines):
    if line.startswith("plugins:"):
        plugin_start = i
        j = i + 1
        broke = False
        while j < len(lines):
            jl = lines[j]
            if jl and not jl.startswith((" ", "\t")):
                broke = True
                break
            stripped = jl.strip()
            if stripped.startswith("enabled:") and not enabled_indent:
                has_enabled = True
                enabled_indent = jl[: len(jl) - len(stripped)]
                if "[]" in stripped:
                    enabled_empty = True
            elif stripped.startswith("-") and has_enabled and not item_indent:
                item_indent = jl[: len(jl) - len(stripped)]
            j += 1
        # If the inner loop ran off the end of the file (no sibling key to
        # break on), end_line must still point one past the last scanned line
        # so subsequent inserts land at the right place.
        end_line = j if broke else len(lines)
        break

# Detect both "plugin already enabled" and the corrupted-scalar failure mode.
# The previous bug emitted a 2-space-indent entry under a 4-space-indented
# list, which PyYAML parses as a plain scalar string:
#   plugins.enabled: ['neogoagents-router - basic - chronos - ponytail']
# The file on disk still has literal "- " markers glued together — we repair
# it by splitting the line back into one item per line.
corrupted_lines = []
has_plugin_already = False
if has_enabled and not enabled_empty:
    for idx in range(plugin_start + 1, end_line):
        l = lines[idx]
        stripped = l.strip()
        if not stripped.startswith("-"):
            continue
        # Count "- " occurrences in the full stripped line. A healthy item
        # has exactly one (the leading "- " marker); a corrupted glued line
        # has more. We can't use whitespace-strict matching because words
        # like "neogoagents-router" contain dashes.
        if stripped.count("- ") > 1:
            corrupted_lines.append(idx)
        else:
            value = stripped[1:].strip().strip('"\'')
            if value == plugin_strip:
                has_plugin_already = True

# Repair corrupted lines (reverse order so indices stay valid as we splice).
for idx in sorted(corrupted_lines, reverse=True):
    l = lines[idx]
    stripped = l.strip()
    if not item_indent:
        item_indent = l[: len(l) - len(stripped)] or (enabled_indent + "  ")
    content = stripped[1:].strip()
    parts = re.split(r"\s+-\s+", content)
    new_lines = [f"{item_indent}- {parts[0]}"]
    for p in parts[1:]:
        new_lines.append(f"{item_indent}- {p}")
    lines[idx : idx + 1] = new_lines
    end_line += len(new_lines) - 1
    # Re-evaluate plugin presence after the rewrite.
    has_plugin_already = False
    for nl in lines[plugin_start + 1 : end_line]:
        if nl.strip().startswith("-") and nl[len(item_indent):].strip() == f"- {plugin_strip}":
            has_plugin_already = True
            break

# The plugin's old name in plugins.enabled is renamed in place (same line, same
# indent); when the new name is enabled too, the old line goes. Other keys untouched.
def enabled_items():
    key = None
    for idx in range(plugin_start + 1, end_line):
        st = lines[idx].strip()
        if not st or st.startswith("#"):
            continue
        if st.startswith("-"):
            if key == "enabled":
                yield idx, st[1:].strip().strip('"\'')
        else:
            key = st.split(":", 1)[0].strip()

if old and plugin_start is not None:
    items = list(enabled_items())
    has_new = any(v == plugin_strip for _, v in items)
    for idx, v in reversed(items):
        if v != old:
            continue
        if has_new:
            del lines[idx]
            end_line -= 1
        else:
            l = lines[idx]
            lines[idx] = f"{l[: len(l) - len(l.lstrip())]}- {plugin}"
            has_new = True
    has_plugin_already = any(v == plugin_strip for _, v in enabled_items())

# Idempotent fast path.
if has_plugin_already:
    path.write_text("\n".join(lines) + "\n")
    sys.exit(0)

new_item_line = f"{item_indent or (enabled_indent + '  ')}- {plugin}"

# Case 1: no plugins: block at all.
if plugin_start is None:
    if lines and lines[-1].strip():
        lines.append("")
    lines.append("plugins:")
    lines.append(f"{enabled_indent or '  '}enabled:")
    lines.append(new_item_line)
    path.write_text("\n".join(lines) + "\n")
    sys.exit(0)

# Case 2: enabled: [] (inline empty) — replace with a block-style list.
if enabled_empty:
    new_block = [
        f"{enabled_indent}enabled:",
        new_item_line,
    ]
    lines[plugin_start + 1 : plugin_start + 2] = new_block
    path.write_text("\n".join(lines) + "\n")
    sys.exit(0)

# Case 3: enabled: block exists but has no items yet.
if has_enabled and not item_indent and not enabled_empty:
    for idx in range(plugin_start + 1, end_line):
        if lines[idx].strip() == "enabled:":
            lines.insert(idx + 1, new_item_line)
            break
    path.write_text("\n".join(lines) + "\n")
    sys.exit(0)

# Case 4: enabled: block with existing items — append at the end of the list
# at the matching indent. Also normalize any sibling items whose indent
# doesn't match (e.g. the original 2-space bug entry) so the file is left
# consistent.
insert_at = None
for idx in range(end_line - 1, plugin_start, -1):
    l = lines[idx]
    stripped = l.strip()
    if stripped.startswith("-"):
        if l != item_indent + stripped:
            lines[idx] = item_indent + stripped
        insert_at = idx + 1
        break
# Fallback: no item line found in the scan (shouldn't happen if has_enabled
# is True, but stay correct). Insert directly under the enabled: key.
if insert_at is None and has_enabled:
    for idx in range(plugin_start + 1, end_line):
        if lines[idx].strip() == "enabled:":
            insert_at = idx + 1
            break
if insert_at is None:
    # Couldn't locate a sensible insertion point; bail without writing to
    # avoid corrupting the file further.
    sys.exit(1)
lines.insert(insert_at, new_item_line)
path.write_text("\n".join(lines) + "\n")
PY
  if [[ -f "$backup" ]]; then
    ok "Hermes: enabled plugin $plugin in $config (backup: $backup)"
  else
    ok "Hermes: created config.yaml with plugins.enabled: $plugin"
  fi
}

# hermes_old_router_is_ours <dir> — 0 when <dir> is the router an older NeoGoAgents
# installed as agency-agents-router: its plugin.yaml names it and it holds only the files
# scripts/build-hermes-plugin.py writes (Hermes' own __pycache__/ tolerated).
hermes_old_router_is_ours() {
  [[ -d "$1" && ! -L "$1" ]] || return 1
  grep -qx 'name: agency-agents-router' "$1/plugin.yaml" 2>/dev/null || return 1
  [[ -z "$(cd "$1" && find . -mindepth 1 \( -path ./__pycache__ -prune \) -o -print \
    | grep -vxE '\./(plugin\.yaml|__init__\.py|README\.md|data|data/agents\.json)')" ]]
}

install_hermes() {
  local src="$CONVERTED/hermes/neogoagents-router"
  local dest; dest="$(first_target < <(tool_targets hermes "$SCOPE"))"
  # HERMES_PLUGIN_DIR is ambiguous: its name invites setting it to the plugins
  # parent (~/.hermes/plugins) rather than the full plugin path. Always target
  # the neogoagents-router subdir so we never rm -rf a shared plugins dir that
  # holds other plugins.
  if [[ "$(basename "$dest")" != "neogoagents-router" ]]; then
    dest="${dest%/}/neogoagents-router"
  fi
  [[ -f "$src/plugin.yaml" && -f "$src/__init__.py" && -f "$src/data/agents.json" ]] || {
    err "adapters/hermes/neogoagents-router missing — rerun ./scripts/install.sh --tool hermes"
    return 1
  }
  mkdir -p "$(dirname "$dest")"
  # Safety net: only ever remove our own plugin directory, never a parent.
  if [[ "$(basename "$dest")" != "neogoagents-router" ]]; then
    err "Hermes: refusing to remove '$dest' — expected a neogoagents-router directory."
    return 1
  fi
  # Before NeoGoAgents the router was agency-agents-router: ours goes and its plugins.enabled
  # entry is renamed; a homonym that is not ours stays, and so does its entry.
  rm -rf "$dest"
  cp -R "$src" "$dest" || { err "Hermes: could not copy the plugin to $dest — nothing else changed"; return 1; }
  [[ -f "$dest/plugin.yaml" && -f "$dest/__init__.py" && -f "$dest/data/agents.json" ]] \
    || { err "Hermes: $dest is incomplete after the copy — nothing else changed; rerun"; return 1; }
  # Only now that the new router is in place: our old one goes.
  local old_dir old_plugin=agency-agents-router
  old_dir="$(dirname "$dest")/agency-agents-router"
  if [[ -e "$old_dir" || -L "$old_dir" ]]; then
    if hermes_old_router_is_ours "$old_dir"; then
      rm -rf "$old_dir"
      ok "Hermes: removed the old plugin $old_dir (replaced by neogoagents-router)"
    else
      err "Hermes: $old_dir was not installed by NeoGoAgents (its plugin.yaml or files differ from ours) — left in place, and its plugins.enabled entry too. Move it away if it is an old NeoGoAgents install, then rerun."
      old_plugin=""
    fi
  fi
  ensure_hermes_plugin_enabled "$old_plugin" || warn "Hermes: plugin installed but config.yaml was not updated."
  local count
  count="$(uvx python - "$src/data/agents.json" <<'PY'
from pathlib import Path
import json, sys
print(len(json.loads(Path(sys.argv[1]).read_text())))
PY
)"
  ok "Hermes: lazy-router plugin ($count agents on disk) -> $dest"
  warn "Hermes: restart sessions/gateway so the new plugin toolset is discovered."
  if $SELECTION_ACTIVE; then
    warn "Hermes: selection flags ignored; router keeps the full roster on disk and loads agents lazily."
  fi
}

# maestro_sync <tool> <scope> <0=plan|1=apply|2=remove|3=plan-remove> [all|lookup|artifacts]
# — rule/adapter/companion sync for exactly one (tool, scope) pair; the 4th argument picks
# which registrations (resources) of the adapter take part (default: all). The Python helper reads tools.json and
# adapters/maestro-adapters.json (single sources of truth), validates EVERY
# target in memory before writing, and is the only installation path.
maestro_sync() {
  local tool="$1" scope="$2" apply="$3" resource="${4:-all}" project out kind label target action
  project="$(pwd -P)"
  out="$(uvx python - "$apply" "$REPO_ROOT" "$HOME" "$project" "$scope" "$tool" "$resource" <<'PY'
import json
import os
import re
import shutil
import stat
import sys
import tempfile
from pathlib import Path

# argv: <0=plan|1=apply|2=remove|3=plan-remove> <repo-root> <home> <project-dir> <scope> <tool>
#       [all|lookup|artifacts]
MODE = sys.argv[1]
SYNC = MODE in ("1", "2")
REMOVE = MODE in ("2", "3")
ROOT = Path(sys.argv[2]).resolve()
HOME = Path(sys.argv[3]).resolve()
PROJECT = Path(sys.argv[4]).resolve()
SCOPE = sys.argv[5]
TOOL = sys.argv[6]
RESOURCE = sys.argv[7] if len(sys.argv) > 7 else "all"
# One adapter directory holds one registration per resource. Each resource has its own
# contract files, named <prefix>registration.block / target / install-dir / resource; a missing
# <prefix>target or <prefix>install-dir falls back to the lookup one. Its BEGIN/END marker name
# ends with -<resource>, so every registration is removed on its own.
RESOURCES = {"lookup": "", "artifacts": "artifacts."}

EXIT_USAGE = 2
EXIT_FAIL_CLOSED = 3
EXIT_IO = 4

RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
CLI = ROOT / "scripts" / "agent-lookup.py"
INDEX = ROOT / "agents" / "agents.index.json"
TOOLS = ROOT / "adapters" / "tools.json"
ADAPTERS_TABLE = ROOT / "adapters" / "maestro-adapters.json"
ADAPTER_ROOTS = (ROOT / "hooks", ROOT / "adapters")

RULE_BEGIN = "<!-- BEGIN neogo-agent-lookup-rule -->"
RULE_END = "<!-- END neogo-agent-lookup-rule -->"
# Conventions owned by a tool are declared here; the canonical tool ids and
# every adapter target still come from tools.json / maestro-adapters.json.
RULE_TARGETS = {
    "opencode": ".config/opencode/AGENTS.md",
    "codex": ".codex/AGENTS.md",
    "claude-code": ".claude/AGENTS.md",
}
IMPORT_LINE = "@AGENTS.md"
IMPORT_TARGET = ".claude/CLAUDE.md"

ADAPTER_FIELDS = {"id", "mode", "target", "scope", "verification"}
ADAPTER_MODES = {"hook-capable", "instruction-driven"}


class Fail(Exception):
    def __init__(self, message, fix, code=EXIT_FAIL_CLOSED):
        super().__init__(message)
        self.message = message
        self.fix = fix
        self.code = code


def error(code, message, fix):
    raise Fail(message, fix, code)


def read_bytes(path, label, code=EXIT_IO):
    try:
        return path.read_bytes()
    except OSError as exc:
        error(code, "cannot read %s (%s)" % (label, exc.strerror or exc),
              "check that the file exists and is readable: %s" % path)


def decode(data, path):
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as exc:
        error(EXIT_FAIL_CLOSED, "%s is not valid UTF-8 (byte %d)" % (path, exc.start),
              "convert the file to UTF-8 without BOM: %s" % path)


MARKER_TOKEN = re.compile(r"\b(BEGIN|END)\s+(neogo-[A-Za-z0-9_-]+)\b")
MARKER_LINE = re.compile(
    r'^\s*,?\s*(?:(?:"(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+"\s*:\s*"")'
    r'|(?:(?:#|//)\s*)?<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->)\s*,?\s*$')
RELATIVE_SPECIFIER = re.compile(r'(["\'])((?:\./|\.\./)[^"\'\n]+)\1')


def newline_of(text):
    return "\r\n" if "\r\n" in text else "\n"


def exact_lines(text, marker):
    return [i for i, line in enumerate(text.splitlines(keepends=True))
            if line.rstrip("\r\n") == marker]


def block_contract(block_bytes, label):
    text = decode(block_bytes, label)
    if not text.endswith("\n"):
        error(EXIT_FAIL_CLOSED, "%s does not end with a newline" % label,
              "add the final newline to the block: %s" % label)
    lines = text.splitlines(keepends=True)
    begin, end = lines[0].rstrip("\r\n"), lines[-1].rstrip("\r\n")
    begin_m, end_m = MARKER_TOKEN.search(begin), MARKER_TOKEN.search(end)
    if not begin_m or begin_m.group(1).upper() != "BEGIN":
        error(EXIT_FAIL_CLOSED, "missing/invalid BEGIN marker in %s: %r" % (label, begin),
              "the first line must be a valid neogo-* BEGIN marker")
    if not end_m or end_m.group(1).upper() != "END":
        error(EXIT_FAIL_CLOSED, "missing/invalid END marker in %s: %r" % (label, end),
              "the last line must be the matching neogo-* END marker")
    if begin_m.group(2).lower() != end_m.group(2).lower():
        error(EXIT_FAIL_CLOSED, "mismatched BEGIN/END pair in %s (%s != %s)"
              % (label, begin_m.group(2), end_m.group(2)),
              "use the same neogo-* name in BEGIN and END")
    if not MARKER_LINE.fullmatch(begin) or not MARKER_LINE.fullmatch(end):
        error(EXIT_FAIL_CLOSED, "partial/malformed marker in %s" % label,
              "use the exact marker form (HTML, #, // or JSON string)")
    if begin == end or text.count(begin) != 1 or text.count(end) != 1:
        error(EXIT_FAIL_CLOSED, "duplicated/partial markers in %s" % label,
              "leave exactly one %s / %s pair in the block" % (begin, end))
    for raw in lines[1:-1]:
        marker = raw.rstrip("\r\n")
        if MARKER_TOKEN.search(marker) and text.count(marker) != 1:
            error(EXIT_FAIL_CLOSED, "duplicated inner marker in %s: %s" % (label, marker),
                  "remove the duplicate of %s before syncing" % marker)
    return begin, end, text


def splice_text(existing, block_text, begin, end, label, style):
    if style == "toml" and not begin.lstrip().startswith("#"):
        error(EXIT_FAIL_CLOSED, "invalid TOML marker in %s: %s" % (label, begin),
              "use a TOML comment, for example # %s" % begin)
    if style == "js" and not begin.lstrip().startswith("//"):
        error(EXIT_FAIL_CLOSED, "invalid JS marker in %s: %s" % (label, begin),
              "use a JS comment, for example // %s" % begin)
    # A YAML target stays valid only if the block is YAML comments: markdown or a marker as
    # a bare line breaks the whole file (the harness then cannot read its own config).
    if style == "yaml" and any(line.strip() and not line.lstrip().startswith("#")
                               for line in block_text.splitlines()):
        error(EXIT_FAIL_CLOSED, "the block for %s has a line that is not a YAML comment" % label,
              "start every line of the registration.block with '# ' (an empty line with '#')")
    if style == "md" and not begin.lstrip().startswith("<!--"):
        error(EXIT_FAIL_CLOSED, "invalid Markdown marker in %s: %s" % (label, begin),
              "use an HTML comment, for example %s" % begin)
    text = decode(existing, label)
    nl = newline_of(text)
    b_lines, e_lines = exact_lines(text, begin), exact_lines(text, end)
    b_sub, e_sub = text.count(begin), text.count(end)
    if not b_lines and not e_lines:
        if b_sub or e_sub:
            error(EXIT_FAIL_CLOSED, "partial marker in %s" % label,
                  "remove the incomplete part of %s before syncing" % label)
        prefix = text + (nl if text and not text.endswith("\n") else "")
        return (prefix + block_text).encode("utf-8"), "append block"
    if len(b_lines) == 1 and len(e_lines) == 1 and b_sub == 1 and e_sub == 1:
        if b_lines[0] >= e_lines[0]:
            error(EXIT_FAIL_CLOSED, "block out of order in %s" % label,
                  "put %s before %s" % (begin, end))
        lines = text.splitlines(keepends=True)
        out = "".join(lines[:b_lines[0]]) + block_text + "".join(lines[e_lines[0] + 1:])
        return out.encode("utf-8"), "replace the block only"
    error(EXIT_FAIL_CLOSED,
          "partial or duplicated block in %s (BEGIN=%d/%d END=%d/%d)"
          % (label, len(b_lines), b_sub, len(e_lines), e_sub),
          "restore exactly one %s / %s pair in %s" % (begin, end, label))


def check_toml(existing, data, label):
    """Never write a TOML target the harness cannot load: parse the merged bytes first."""
    import tomllib  # lazy: only TOML targets need it (Python 3.11+, the uvx default)
    try:
        tomllib.loads(decode(data, label))
    except tomllib.TOMLDecodeError as exc:
        try:
            tomllib.loads(decode(existing, label))
        except tomllib.TOMLDecodeError as old:
            error(EXIT_FAIL_CLOSED, "%s is already invalid TOML (%s); nothing written" % (label, old),
                  "fix the file (check it with: uvx python -c \"import tomllib,sys;"
                  "tomllib.load(open(sys.argv[1],'rb'))\" %s) and install again" % label)
        error(EXIT_FAIL_CLOSED, "appending the block to %s would make it invalid TOML (%s); "
              "nothing written" % (label, exc),
              "the file defines that key in another form (e.g. an inline 'hooks = [...]'); "
              "rewrite it as [[hooks]] tables, or remove it, and install again")


def append_line(existing, line, label):
    text = decode(existing, label)
    nl = newline_of(text)
    found = exact_lines(text, line)
    if len(found) > 1:
        error(EXIT_FAIL_CLOSED, "line %s duplicated in %s" % (line, label),
              "remove the duplicates by hand before syncing")
    if len(found) == 1:
        return existing, "unchanged"
    prefix = text + (nl if text and not text.endswith("\n") else "")
    return (prefix + line + nl).encode("utf-8"), "append missing line"


def neogo_holder(entry):
    """The object of an entry that carries "neogo": the entry itself (marker on the group) or,
    when the group must stay as the harness defines it, one of its nested hook objects."""
    if not isinstance(entry, dict):
        return None
    if "neogo" in entry:
        return entry
    nested = entry.get("hooks")
    for sub in nested if isinstance(nested, list) else []:
        if isinstance(sub, dict) and "neogo" in sub:
            return sub
    return None


def owned_by(entry, begin_key, resource, values=()):
    """A JSON array item belongs to one registration: an object whose neogo holder carries its
    BEGIN marker (the block's first entry) or "neogo": "<resource>" (every entry), or a string
    the block appends (it names neogo). A "neogo" holder with neither a marker nor a known
    resource predates the markers and is stale. Anything else is the user's."""
    if isinstance(entry, str):
        return entry in values
    holder = neogo_holder(entry)
    if holder is None:
        return False
    if begin_key in holder or holder["neogo"] == resource:
        return True
    return (holder["neogo"] not in RESOURCES
            and not any(isinstance(k, str) and k.startswith("BEGIN neogo-") for k in holder))


def block_strings(node):
    """Every string array item of a fragment: the values a registration appends."""
    if isinstance(node, dict):
        return [s for value in node.values() for s in block_strings(value)]
    if isinstance(node, list):
        return [item for item in node if isinstance(item, str)] + \
            [s for item in node if isinstance(item, (dict, list)) for s in block_strings(item)]
    return []


def merge_node(current, incoming, where, state):
    """Merges the fragment into the config along its own shape: an object recurses (so the
    event container and its sibling flags sit wherever the harness wants them), an array gets
    its owned items replaced, a scalar is set (a flag the harness needs, e.g. version)."""
    if isinstance(incoming, dict):
        if current is None:
            current = {}
        if not isinstance(current, dict):
            error(EXIT_FAIL_CLOSED, "%s is not a JSON object" % where,
                  "fix %s to be an object, as the registration.block expects" % where)
        for key, value in incoming.items():
            current[key] = merge_node(current.get(key), value, "%s.%s" % (where, key), state)
        return current
    if isinstance(incoming, list):
        if current is None:
            current = []
        if not isinstance(current, list):
            error(EXIT_FAIL_CLOSED, "%s is not a JSON array" % where,
                  "fix %s to be an array, as the registration.block expects" % where)
        for entry in incoming:
            if isinstance(entry, str):
                if "neogo" not in entry:
                    error(EXIT_FAIL_CLOSED, "the value %r appended to %s does not name neogo" % (entry, where),
                          "append only values that carry neogo (e.g. the @NEOGO_INSTALL_DIR@ path), so the uninstall knows its own")
                state["owned"] = True
                continue
            holder = neogo_holder(entry)
            if holder is None:
                continue
            if state["resource"] != "lookup" and holder["neogo"] != state["resource"]:
                error(EXIT_FAIL_CLOSED, "entry of the %s registration in %s has \"neogo\": %r"
                      % (state["resource"], where, holder["neogo"]),
                      "set \"neogo\": \"%s\" on every entry of its registration.block" % state["resource"])
            state["owned"] = True
            if not state["injected"]:
                holder.update(state["markers"])
                state["injected"] = True
        kept = [entry for entry in current
                if not owned_by(entry, state["begin"], state["resource"], state["values"])]
        return kept + [entry for entry in incoming if entry not in kept]
    if current is False and incoming is True:
        # A flag the user switched off stays off: setting it would re-enable their own disabled entries too.
        print("WARNING: %s is false in %s: kept as set; the %s registration stays inactive until it is true"
              % (where[len(state["label"]) + 1:], state["label"], state["resource"]), file=sys.stderr)
        return current
    return incoming


def parse_fragment(block_text, label):
    try:
        fragment = json.loads("{\n" + block_text + "\n}")
    except json.JSONDecodeError as exc:
        error(EXIT_FAIL_CLOSED, "invalid JSON fragment in %s (line %d column %d)"
              % (label, exc.lineno, exc.colno),
              "registration.block must be a valid JSON object fragment")
    marker_keys = [key for key in fragment if key.startswith("BEGIN ") or key.startswith("END ")]
    begin_keys = [k for k in marker_keys if k.startswith("BEGIN ")]
    end_keys = [k for k in marker_keys if k.startswith("END ")]
    if len(begin_keys) != 1 or len(end_keys) != 1:
        error(EXIT_FAIL_CLOSED, "incomplete marker pair in the fragment of %s" % label,
              "provide exactly one BEGIN/END pair in registration.block")
    payload = {k: v for k, v in fragment.items() if k not in marker_keys}
    return fragment, marker_keys, begin_keys[0], end_keys[0], payload


def merge_json(existing, block_text, label, resource):
    text = decode(existing, label)
    try:
        base = json.loads(text) if text.strip() else {}
    except json.JSONDecodeError as exc:
        error(EXIT_FAIL_CLOSED, "invalid JSON in %s (line %d column %d)"
              % (label, exc.lineno, exc.colno), "fix the JSON of %s before syncing" % label)
    if not isinstance(base, dict):
        error(EXIT_FAIL_CLOSED, "root of %s is not a JSON object" % label,
              "the root of %s must be an object" % label)
    fragment, marker_keys, begin_key, end_key, payload = parse_fragment(block_text, label)
    for marker in marker_keys:
        if text.count(marker) > 1:
            error(EXIT_FAIL_CLOSED, "marker %s duplicated in %s" % (marker, label),
                  "remove the extra occurrences before syncing")
    if (text.count(begin_key) == 0) != (text.count(end_key) == 0):
        error(EXIT_FAIL_CLOSED, "partial marker in %s (BEGIN=%d END=%d)"
              % (label, text.count(begin_key), text.count(end_key)),
              "restore the %s / %s pair in %s" % (begin_key, end_key, label))
    for marker in marker_keys:
        base.pop(marker, None)
    if not payload:
        error(EXIT_FAIL_CLOSED, "empty fragment in %s" % label,
              "registration.block must hold the config the harness reads, between its markers")
    state = {"resource": resource, "label": label, "begin": begin_key, "values": block_strings(payload),
             "markers": {m: fragment[m] for m in marker_keys}, "injected": False, "owned": False}
    merge_node(base, payload, label, state)
    if not state["owned"]:
        error(EXIT_FAIL_CLOSED, "no neogo entry found in %s" % label,
              "add an object with the neogo key, or a value naming neogo, to an array of registration.block")
    return (json.dumps(base, indent=2, ensure_ascii=False) + "\n").encode("utf-8"), \
        "JSON merge of the neogo entry (with markers)"


def prune_node(current, incoming, begin_key, resource, values):
    """Removes the registration along the fragment's shape; arrays it empties go, flags stay."""
    if isinstance(incoming, dict) and isinstance(current, dict):
        for key, value in incoming.items():
            if key not in current or not isinstance(value, (dict, list)):
                continue
            had = bool(current[key])
            current[key] = prune_node(current[key], value, begin_key, resource, values)
            if had and current[key] in ({}, []):
                del current[key]
        # An event the block no longer declares can still hold a stale entry of this registration.
        if any(isinstance(v, list) for v in incoming.values()):
            for key in [k for k, v in current.items() if k not in incoming and isinstance(v, list)]:
                kept = [e for e in current[key] if not owned_by(e, begin_key, resource, values)]
                if kept != current[key]:
                    if kept:
                        current[key] = kept
                    else:
                        del current[key]
        return current
    if isinstance(incoming, list) and isinstance(current, list):
        return [e for e in current if not owned_by(e, begin_key, resource, values)]
    return current



YAML_APPEND = re.compile(r"^#\s*neogo-append\s+([A-Za-z0-9_.-]+)\s+(\S+)\s*$")


def yaml_appends(block_text, label):
    """(path, value) of every '# neogo-append <dotted.path> <value>' line of a YAML block."""
    found = []
    for line in block_text.splitlines():
        match = YAML_APPEND.match(line.strip())
        if match:
            if "neogo" not in match.group(2):
                error(EXIT_FAIL_CLOSED, "the value %s appended by %s does not name neogo" % (match.group(2), label),
                      "append only values that carry neogo, so the uninstall knows its own")
            found.append((match.group(1), match.group(2)))
    return found


def yaml_indent(line):
    return len(line) - len(line.lstrip(" "))


def yaml_content(line):
    stripped = line.strip()
    return bool(stripped) and not stripped.startswith("#")


def yaml_block_end(lines, start, indent):
    """First line after lines[start] (a key at indent) that leaves its block."""
    i = start + 1
    while i < len(lines):
        line = lines[i]
        if yaml_content(line) and (yaml_indent(line) < indent or (
                yaml_indent(line) == indent and not line.lstrip().startswith("- "))):
            break
        i += 1
    return i


def yaml_list(text, path, value, add, label):
    """Appends (add) or removes one value of the block-style YAML list at a dotted path, by text,
    keeping every other byte. Missing keys are created on add; a flow list must be [] (empty)."""
    nl = newline_of(text)
    lines = text.splitlines()
    keys = path.split(".")
    start, end, parent_indent, at = 0, len(lines), -1, None
    for depth, key in enumerate(keys):
        child_indent, at = None, None
        for i in range(start, end):
            line = lines[i]
            if not yaml_content(line) or yaml_indent(line) <= parent_indent:
                continue
            if child_indent is None:
                child_indent = yaml_indent(line)
            if yaml_indent(line) == child_indent and re.match(r"%s\s*:" % re.escape(key), line.strip()):
                at = i
                break
        if at is None:
            if not add:
                return text
            indent = child_indent if child_indent is not None else parent_indent + 2
            insert = end
            while insert > start and not yaml_content(lines[insert - 1]):
                insert -= 1
            new = ["%s%s:" % (" " * (indent + 2 * n), k) for n, k in enumerate(keys[depth:])]
            new.append("%s- %s" % (" " * (indent + 2 * (len(keys) - depth - 1) + 2), value))
            lines[insert:insert] = new
            return nl.join(lines) + nl
        parent_indent = yaml_indent(lines[at])
        start, end = at + 1, yaml_block_end(lines, at, parent_indent)
    rest = lines[at].split(":", 1)[1].strip()
    if rest == "[]":
        if not add:
            return text
        lines[at] = lines[at].split(":", 1)[0] + ":"
    elif rest and not rest.startswith("#"):
        error(EXIT_FAIL_CLOSED, "%s in %s is not a block list (%s)" % (path, label, rest),
              "write %s as a block list ('- item' lines) or [] before installing" % path)
    items = [i for i in range(start, end)
             if yaml_content(lines[i]) and lines[i].lstrip().startswith("- ")]
    values = [lines[i].lstrip()[2:].strip().strip("\"'") for i in items]
    if add:
        if value in values:
            return nl.join(lines) + nl
        indent = yaml_indent(lines[items[0]]) if items else parent_indent + 2
        lines.insert((items[-1] + 1) if items else at + 1, "%s- %s" % (" " * indent, value))
    else:
        mine = [i for i, v in zip(items, values) if v == value]
        if not mine:
            return text
        for i in reversed(mine):
            del lines[i]
        if len(mine) == len(items):
            lines[at] = lines[at].split(":", 1)[0] + ": []"
    return nl.join(lines) + nl


def style_for(path):
    suffix = path.suffix
    if suffix == ".json":
        return "json"
    if suffix == ".toml":
        return "toml"
    if suffix in (".yaml", ".yml"):
        return "yaml"
    if suffix in (".mjs", ".js", ".cjs", ".ts"):
        return "js"
    return "md"


def spec_parts(spec, adapter):
    """(scope, relative) — repo: -> project dir, ~/ (or bare) -> HOME."""
    if spec.startswith("repo:"):
        scope, relative = "repo", spec[len("repo:"):]
    elif spec.startswith("~/"):
        scope, relative = "user", spec[2:]
    else:
        scope, relative = "user", spec
    if (not relative or relative.startswith("/") or ".." in relative or "\\" in relative
            or not all(c.isascii() and (c.isalnum() or c in "._/-") for c in relative)):
        error(EXIT_FAIL_CLOSED, "unsafe destination in adapter %s: %s" % (adapter, spec),
              "use a relative path without '..', optionally with repo: or ~/")
    return scope, relative


def resolve_target(spec, adapter):
    scope, relative = spec_parts(spec, adapter)
    return (PROJECT if scope == "repo" else HOME) / relative


def canonical_ids():
    try:
        data = json.loads(decode(read_bytes(TOOLS, "tools.json", EXIT_USAGE), str(TOOLS)))
    except json.JSONDecodeError as exc:
        error(EXIT_USAGE, "invalid tools.json (line %d column %d)" % (exc.lineno, exc.colno),
              "fix tools.json before syncing")
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        error(EXIT_USAGE, "tools.json has no 'tools' object with the canonical ids",
              "restore tools.json with the list of supported harnesses")
    return sorted(tools)


def load_adapters():
    try:
        table = json.loads(decode(read_bytes(ADAPTERS_TABLE, "ADAPTERS table", EXIT_USAGE),
                                  str(ADAPTERS_TABLE)))
    except json.JSONDecodeError as exc:
        error(EXIT_USAGE, "invalid ADAPTERS table (line %d column %d)"
              % (exc.lineno, exc.colno), "fix adapters/maestro-adapters.json")
    if not isinstance(table, list) or not table:
        error(EXIT_USAGE, "the ADAPTERS table is not a list of entries",
              "use adapters/maestro-adapters.json with one object per adapter")
    canonical = canonical_ids()
    ids, targets = set(), set()
    for position, entry in enumerate(table, 1):
        label = "ADAPTERS table entry %d" % position
        if not isinstance(entry, dict) or set(entry) != ADAPTER_FIELDS:
            error(EXIT_USAGE, "%s: required fields missing or extra fields present" % label,
                  "use exactly id, mode, target, scope and verification in each entry")
        ident, mode, target_spec, scope, verification = (
            entry["id"], entry["mode"], entry["target"], entry["scope"], entry["verification"])
        if not isinstance(ident, str) or not re.match(r"^[a-z][a-z0-9-]*$", ident):
            error(EXIT_USAGE, "%s: invalid id: %r" % (label, ident), "use a kebab-case id")
        if ident in ids:
            error(EXIT_USAGE, "duplicated id in the ADAPTERS table: %s" % ident,
                  "remove the repeated entry in adapters/maestro-adapters.json")
        ids.add(ident)
        if mode not in ADAPTER_MODES:
            error(EXIT_USAGE, "adapter %s: invalid mode: %r" % (ident, mode),
                  "use hook-capable or instruction-driven")
        if not isinstance(verification, str) or not verification.strip():
            error(EXIT_USAGE, "adapter %s: missing verification" % ident,
                  "describe the surface in 'verification'")
        if not isinstance(target_spec, str):
            error(EXIT_USAGE, "adapter %s: invalid target" % ident,
                  "use ~/... for user or repo:... for project")
        expected = "repo" if target_spec.startswith("repo:") else "user"
        if scope != expected:
            error(EXIT_USAGE, "adapter %s: scope %r does not match target %r"
                  % (ident, scope, target_spec), "use scope 'repo' with repo:... or 'user' with ~/...")
        parts = spec_parts(target_spec, ident)
        if parts in targets:
            error(EXIT_USAGE, "duplicated target in the ADAPTERS table: %s" % target_spec,
                  "each adapter must have a unique target")
        targets.add(parts)
        entry["_resolved_target"] = str(resolve_target(target_spec, ident))
    if sorted(ids) != canonical:
        error(EXIT_USAGE, "ADAPTERS table differs from tools.json (missing=%s extra=%s)"
              % (sorted(set(canonical) - ids), sorted(ids - set(canonical))),
              "restore the missing entries in adapters/maestro-adapters.json")
    return table


def discover_adapters(table):
    if not any(base.is_dir() for base in ADAPTER_ROOTS):
        return []
    declared = {entry["id"] for entry in table}
    by_spec = {}
    for entry in table:
        by_spec.setdefault(spec_parts(entry["target"], entry["id"]), []).append(entry)
    found, covered, owners = [], set(), {}
    for base in ADAPTER_ROOTS:
        if not base.is_dir():
            continue
        for directory in sorted(p for p in base.iterdir() if p.is_dir()):
            block_path, target_path = directory / "registration.block", directory / "target"
            if not block_path.is_file() and not target_path.is_file():
                continue
            for artifact in (block_path, target_path):
                if not artifact.is_file():
                    error(EXIT_FAIL_CLOSED,
                          "adapter %s contract incomplete: %s" % (directory.name, artifact.name),
                          "provide registration.block and target in %s" % directory)
            raw = decode(read_bytes(target_path, str(target_path)), str(target_path))
            lines = [line.strip() for line in raw.splitlines() if line.strip()]
            if len(lines) != 1:
                error(EXIT_FAIL_CLOSED, "invalid destination in adapter %s" % directory.name,
                      "the target file must hold exactly one non-empty line")
            spec = lines[0]
            matches = by_spec.get(spec_parts(spec, directory.name), [])
            if len(matches) != 1:
                error(EXIT_FAIL_CLOSED,
                      "adapter %s: target %s missing/ambiguous in the ADAPTERS table"
                      % (directory.name, spec),
                      "point %s at a declared target or update the table" % target_path)
            entry = matches[0]
            if directory.name in declared and directory.name != entry["id"]:
                error(EXIT_FAIL_CLOSED, "adapter %s: target differs from table entry %s"
                      % (directory.name, directory.name),
                      "fix %s or the ADAPTERS table" % target_path)
            if entry["id"] in covered:
                error(EXIT_FAIL_CLOSED, "adapter %s registered in both %s and %s (ambiguous)"
                      % (entry["id"], owners[entry["id"]], directory),
                      "use one root per id: remove one of the registration.block/target pairs")
            covered.add(entry["id"])
            owners[entry["id"]] = directory
            if not [item for item in directory.iterdir()
                    if item.is_file() and item.name not in ("registration.block", "target")]:
                error(EXIT_FAIL_CLOSED, "adapter %s has no artifacts in %s" % (directory.name, directory),
                      "add the adapter code before registering the hook")
            found.extend(registrations_of(directory, entry, spec))
    return found


def registrations_of(directory, entry, lookup_spec):
    """One item per resource registered in the directory (lookup always, artifacts if declared).
    The artifacts registration is always user scope (the core it calls is installed per user),
    whatever the lookup's scope, and each resource has its own install-dir: never inside the
    other's, so uninstalling one removes its whole directory and nothing of the other."""
    items = []
    for resource, prefix in RESOURCES.items():
        block_path = directory / (prefix + "registration.block")
        if not block_path.is_file():
            continue
        scope = "user" if prefix else entry["scope"]
        spec, own_target = lookup_spec, directory / (prefix + "target")
        if prefix and own_target.is_file():
            lines = [line.strip() for line in decode(read_bytes(own_target, str(own_target)),
                                                     str(own_target)).splitlines() if line.strip()]
            if len(lines) != 1:
                error(EXIT_FAIL_CLOSED, "invalid destination in %s" % own_target,
                      "the target file must hold exactly one non-empty line")
            spec = lines[0]
        if spec_parts(spec, directory.name)[0] != scope:
            error(EXIT_FAIL_CLOSED, "the %s registration of %s targets %s, outside its %s scope"
                  % (resource, directory.name, spec, scope),
                  "declare %starget with a ~/ path: the artifacts registration is always user scope" % prefix)
        begin, end, block = block_contract(
            read_bytes(block_path, str(block_path)), str(block_path.relative_to(ROOT)))
        name = MARKER_TOKEN.search(begin).group(2)
        if not name.endswith("-" + resource):
            error(EXIT_FAIL_CLOSED, "marker %s of %s does not name its resource" % (name, block_path),
                  "end the BEGIN/END marker name with -%s" % resource)
        install_dir = install_dir_of(directory, prefix + "install-dir")
        if install_dir is not None and install_dir_scope(directory, prefix + "install-dir") != scope:
            error(EXIT_FAIL_CLOSED, "%sinstall-dir of %s is outside the %s scope" % (prefix, directory.name, scope),
                  "declare %sinstall-dir with a ~/ path" % prefix)
        items.append({"entry": entry, "directory": directory, "resource": resource, "scope": scope,
                      "manifest": directory / (prefix + "resource"), "install_dir": install_dir,
                      "destination": resolve_target(spec, directory.name),
                      "begin": begin, "end": end, "block": block})
    dirs = [item["install_dir"] for item in items if item["install_dir"] is not None]
    for one in dirs:
        for other in dirs:
            if one is not other and (one == other or one.is_relative_to(other)):
                error(EXIT_FAIL_CLOSED, "two resources of %s share the install-dir %s" % (directory.name, one),
                      "give each resource its own install-dir (e.g. ~/.<harness>/neogo-artifacts), "
                      "never inside another's")
    # Removing one resource must never take what another one installed or reads.
    seen = {}
    for item in items:
        base = item["install_dir"] or item["destination"].parent
        for _, _, name, _ in manifest_entries(item["manifest"]):
            owner = seen.setdefault(base / name, item["resource"])
            if owner != item["resource"]:
                error(EXIT_FAIL_CLOSED, "%s is a companion of both %s and %s in %s"
                      % (name, owner, item["resource"], directory),
                      "give the %s companion its own name in %sresource"
                      % (item["resource"], RESOURCES[item["resource"]]))
    js_targets = [item["destination"] for item in items if style_for(item["destination"]) == "js"]
    if len(js_targets) != len(set(js_targets)):
        error(EXIT_FAIL_CLOSED, "two registrations of %s write the same JS module" % directory,
              "a JS module has one default export: give the artifacts registration its own "
              "plugin file in artifacts.target")
    return items


INSTALL_DIR_PLACEHOLDER = "@NEOGO_INSTALL_DIR@"


def install_dir_of(directory, filename="install-dir"):
    """The installed copy's own directory (relative to HOME), declared in install-dir.

    The installed copy is self-contained: the registration points only at it, never at the checkout."""
    path = directory / filename
    if not path.is_file():
        return None
    raw = decode(read_bytes(path, str(path)), str(path))
    lines = [line.strip() for line in raw.splitlines() if line.strip()]
    if len(lines) != 1:
        error(EXIT_FAIL_CLOSED, "invalid install-dir in adapter %s" % directory.name,
              "the install-dir file must hold exactly one non-empty line")
    scope, relative = spec_parts(lines[0], directory.name)
    base = (PROJECT if scope == "repo" else HOME) / relative
    if any(char in str(base) for char in "\"'\\\n\r\t"):
        error(EXIT_FAIL_CLOSED, "install path has quotes, a backslash or a control character: %s" % base,
              "install with a HOME/project directory without those characters (the path goes literally into the registration)")
    return base


def install_dir_scope(directory, filename):
    """Scope of an install-dir file: repo for repo:..., user for ~/... (install_dir_of validated it)."""
    raw = decode(read_bytes(directory / filename, filename), filename)
    return spec_parts([line.strip() for line in raw.splitlines() if line.strip()][0], directory.name)[0]

def install_dir_text(base, scope):
    """How the registration cites the copy: relative to the project root (portable) or absolute under HOME."""
    return base.relative_to(PROJECT).as_posix() if scope == "repo" else str(base)


def repo_reference_patterns():
    """Every form of reference to the checkout that is forbidden in the installed copy and in the registration."""
    patterns = {str(ROOT), ROOT.as_posix(), "%s/%s" % (ROOT.parent.name, ROOT.name), ROOT.name + "/"}
    for path in (CLI, INDEX, RULE, TOOLS, ADAPTERS_TABLE):
        patterns.add(path.relative_to(ROOT).as_posix())
    for base in ADAPTER_ROOTS:
        if base.is_dir():
            patterns.update(d.relative_to(ROOT).as_posix() + "/" for d in base.iterdir() if d.is_dir())
    return sorted(p for p in patterns if p)


def mentions(text, pattern):
    """Exact path: no name continuing before/after (".../repo-art" is not the repo)."""
    tail = "" if pattern.endswith("/") else r"(?![\w.-])"
    return re.search(r"(?<![\w.-])" + re.escape(pattern) + tail, text) is not None


def assert_no_repo_reference(text, label):
    for pattern in repo_reference_patterns():
        if mentions(text, pattern):
            error(EXIT_FAIL_CLOSED,
                  "%s holds a reference to the repository: '%s'" % (label, pattern),
                  "the installation is self-contained: remove the repo path from the artifact")


def render_block(item):
    """Registration block with the installed directory in place of the placeholder."""
    block, base = item["block"], item["install_dir"]
    label = "registration.block of %s" % item["directory"].name
    if (INSTALL_DIR_PLACEHOLDER in block) != (base is not None):
        error(EXIT_FAIL_CLOSED, "%s and install-dir must come together" % label,
              "declare install-dir and use %s in the block, or neither" % INSTALL_DIR_PLACEHOLDER)
    if base is not None:
        block = block.replace(INSTALL_DIR_PLACEHOLDER, install_dir_text(base, item["scope"]))
    # Applies to every adapter: nothing the installer writes cites the repo.
    assert_no_repo_reference(block, label)
    return block


def rewrite_relative_specifiers(text, source_path, dest_dir, resource_map):
    def replace(match):
        quote, spec = match.group(1), match.group(2)
        resolved = (source_path.parent / spec).resolve()
        mapped = resource_map.get(resolved)
        if mapped is not None:
            return quote + "./" + mapped + quote
        if resolved.is_relative_to(ROOT):
            error(EXIT_FAIL_CLOSED,
                  "relative specifier %s in %s points into the checkout with no declared companion"
                  % (spec, source_path.relative_to(ROOT)),
                  "declare the file in hooks/*/resource or remove the dependency on the checkout")
        relative = os.path.relpath(resolved, dest_dir).replace(os.sep, "/")
        if not relative.startswith("."):
            relative = "./" + relative
        return quote + relative + quote
    return RELATIVE_SPECIFIER.sub(replace, text)


def _checkout_leak_patterns():
    patterns = [str(ROOT), ROOT.as_posix()]
    try:
        patterns.append(str(ROOT.resolve()))
        patterns.append(ROOT.resolve().as_posix())
    except OSError:
        pass
    # The reported leak crossed the home directory via ../; block any
    # remnant of the checkout's absolute path in a relevant form.
    home = Path.home()
    patterns.extend([str(home), home.as_posix()])
    return [p for p in dict.fromkeys(patterns) if p]


def assert_no_checkout_leak(text, label):
    for pattern in _checkout_leak_patterns():
        if pattern and pattern in text:
            error(EXIT_FAIL_CLOSED,
                  "resource %s holds a checkout/environment path in the installed content" % label,
                  "remove '%s' from the artifact; installed companions must be self-contained" % pattern)
    for quoted in re.findall(r'["\']((?:file://)?/[^"\']+)["\']', text):
        raw = quoted[len("file://"):] if quoted.startswith("file://") else quoted
        if str(ROOT) in raw or Path.home().as_posix() in raw:
            error(EXIT_FAIL_CLOSED,
                  "resource %s holds a forbidden absolute specifier: %s" % (label, quoted),
                  "rewrite it as a local companion ./<file>")


def manifest_entries(manifest):
    if not manifest.is_file():
        return []
    entries = []
    lines = decode(read_bytes(manifest, str(manifest)), str(manifest)).splitlines()
    for number, raw in enumerate(lines, 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) != 2:
            error(EXIT_FAIL_CLOSED, "invalid resource in %s line %d" % (manifest, number),
                  "use '<source-relative-to-repo> <file-name-at-target>'")
        src_rel, name = parts
        if name.startswith(".") or "/" in name or "\\" in name:
            error(EXIT_FAIL_CLOSED, "invalid resource name in %s: %s" % (manifest, name),
                  "use a plain file name, without slashes or a leading dot")
        # Lexical containment: a repo file may be a symlink (fixture); ".." does not escape.
        lexical = Path(os.path.normpath(ROOT / src_rel))
        source = lexical.resolve()
        if not lexical.is_file() or not lexical.is_relative_to(ROOT):
            error(EXIT_FAIL_CLOSED, "resource missing/outside the checkout: %s" % src_rel,
                  "add %s inside the repo root" % source)
        entries.append((number, src_rel, name, source))
    return entries


def installed_index(text):
    """Index of the installed copy without source_path: nothing installed reads that field."""
    data = json.loads(text)
    for agent in data["agents"]:
        agent.pop("source_path", None)
    return json.dumps(data, ensure_ascii=False, indent=2) + "\n"


def companion_ops(item):
    base = item["install_dir"] or item["destination"].parent
    entries = manifest_entries(item["manifest"])
    resource_map = {}
    for _, src_rel, name, source in entries:
        previous = resource_map.get(source)
        if previous and previous != name:
            error(EXIT_FAIL_CLOSED, "resource %s mapped to different names (%s, %s)"
                  % (src_rel, previous, name),
                  "use a single destination name per source file")
        resource_map[source] = name

    ops = []
    for _, src_rel, name, source in entries:
        rewritten = rewrite_relative_specifiers(
            decode(read_bytes(source, src_rel), src_rel), source, base, resource_map)
        if source == INDEX.resolve():
            rewritten = installed_index(rewritten)
        assert_no_checkout_leak(rewritten, src_rel)
        assert_no_repo_reference(rewritten, "resource %s" % src_rel)
        ops.append(("resource %s" % name, base / name,
                    rewritten.encode("utf-8"), "copy/rewrite"))
    return ops


def unregister(existing, item, style, label):
    """Target bytes without the adapter block; None when nothing else remains in the file."""
    text = decode(existing, label)
    begin, end = item["begin"], item["end"]
    if style == "json":
        try:
            base = json.loads(text) if text.strip() else {}
        except json.JSONDecodeError as exc:
            error(EXIT_FAIL_CLOSED, "invalid JSON in %s (line %d)" % (label, exc.lineno),
                  "fix the JSON of %s before uninstalling" % label)
        _, marker_keys, begin_key, _, payload = parse_fragment(render_block(item), label)
        for key in marker_keys:
            base.pop(key, None)
        # The top-level hooks/plugin/plugins arrays are swept too: an entry of this registration
        # left by an older block (another event, another key) goes with it.
        legacy = {"hooks": {k: [] for k, v in (base.get("hooks") or {}).items() if isinstance(v, list)}
                  if isinstance(base.get("hooks"), dict) else {}, "plugin": [], "plugins": []}
        values = block_strings(payload)
        for shape in (payload, legacy):
            prune_node(base, shape, begin_key, item["resource"], values)
        return (json.dumps(base, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    if style == "yaml":
        for path, value in yaml_appends(render_block(item), label):
            text = yaml_list(text, path, value, False, label)
    b_lines, e_lines = exact_lines(text, begin), exact_lines(text, end)
    if not b_lines and not e_lines:
        return text.encode("utf-8")
    if len(b_lines) != 1 or len(e_lines) != 1 or b_lines[0] >= e_lines[0]:
        error(EXIT_FAIL_CLOSED, "partial or duplicated block in %s" % label,
              "restore exactly one %s / %s pair before uninstalling" % (begin, end))
    lines = text.splitlines(keepends=True)
    rest = "".join(lines[:b_lines[0]]) + "".join(lines[e_lines[0] + 1:])
    return rest.encode("utf-8") if rest.strip() else None


def legacy_js_ops(item, current):
    """A JS registration that moved to another suffix (OpenCode v2.3.2 loads from plugin/ only
    .js/.ts, so .mjs became .js) leaves its old file behind: it goes only when it holds this
    registration's own BEGIN marker (ownership by marker); a same-stem file without it is never touched."""
    destination = item["destination"]
    if style_for(destination) != "js":
        return []
    ops = []
    for suffix in (".mjs", ".js", ".cjs", ".ts"):
        old = destination.with_suffix(suffix)
        existing = current(old) if old != destination else None
        if existing is None or not exact_lines(decode(existing, str(old)), item["begin"]):
            continue
        data = unregister(existing, item, "js", str(old))
        ops.append(("registration %s %s (legacy %s)" % (item["entry"]["id"], item["resource"], old.name),
                    old, data, "remove block" if data is not None else "remove file"))
    return ops


def removal_ops(item, current):
    entry, destination = item["entry"], item["destination"]
    ops = []
    existing = current(destination)
    if existing is not None:
        data = unregister(existing, item, style_for(destination), str(destination))
        ops.append(("registration %s %s" % (entry["id"], item["resource"]), destination, data,
                    "remove block" if data is not None else "remove file"))
    ops.extend(legacy_js_ops(item, current))
    base = item["install_dir"] or destination.parent
    for _, _, name, _ in manifest_entries(item["manifest"]):
        if (base / name).exists():
            ops.append(("resource %s" % name, base / name, None, "remove file"))
    # The resource's own install-dir goes whole (a file an older version left included), but only
    # a directory the installer owns: some component of it, below HOME/project, is neogo-*.
    owned = item["install_dir"]
    if owned is not None and owned.is_dir():
        root = PROJECT if item["scope"] == "repo" else HOME
        if any(part.lstrip(".").startswith("neogo-") for part in owned.relative_to(root).parts):
            ops.append(("installed copy %s" % item["resource"], owned, None, "remove directory"))
    return ops


def mode_of(path):
    return stat.S_IMODE(path.stat().st_mode) if path.exists() else 0o644


try:
    if SCOPE not in ("user", "project"):
        error(EXIT_USAGE, "invalid scope: %s" % SCOPE, "use --scope user or --scope project")
    canonical = canonical_ids()
    if TOOL not in canonical:
        error(EXIT_USAGE, "unknown tool: %s" % TOOL, "use an id from tools.json: %s"
              % " ".join(canonical))
    for path, label in ((RULE, "rule"), (CLI, "CLI"), (INDEX, "index")):
        if not path.is_file():
            error(EXIT_USAGE, "repo artifact missing: %s" % path.relative_to(ROOT),
                  "regenerate the canonical artifacts (build-agent-index.py and the A.1/A.2/B.2 outputs) before installing")
    rule_bytes = read_bytes(RULE, "rule", EXIT_USAGE)
    if not rule_bytes.endswith(b"\n"):
        error(EXIT_USAGE, "the rule does not end with a newline",
              "add the final newline to the template: %s" % RULE)
    rule_block = RULE_BEGIN + "\n" + decode(rule_bytes, str(RULE)) + RULE_END + "\n"

    table = load_adapters()
    discovered = discover_adapters(table)
    ops = []

    # Rule and import: only the convention that belongs to the (tool, scope) pair.
    if SCOPE == "user" and TOOL in RULE_TARGETS:
        target = HOME / RULE_TARGETS[TOOL]
        data, action = splice_text(target.read_bytes() if target.exists() else b"",
                                   rule_block, RULE_BEGIN, RULE_END, str(target), "md")
        ops.append(("rule %s" % TOOL, target, data, action))
    if SCOPE == "user" and TOOL == "claude-code":
        target = HOME / IMPORT_TARGET
        data, action = append_line(target.read_bytes() if target.exists() else b"",
                                   IMPORT_LINE, str(target))
        if action != "unchanged":
            ops.append(("import Claude", target, data, action))

    if RESOURCE not in ("all",) + tuple(RESOURCES):
        error(EXIT_USAGE, "unknown resource: %s" % RESOURCE,
              "use all, %s" % " or ".join(RESOURCES))
    adapter_scope = "repo" if SCOPE == "project" else "user"
    tool_items = [item for item in discovered if item["entry"]["id"] == TOOL]
    if any(item["resource"] == "artifacts" for item in tool_items):
        print("RESOURCE\tartifacts")
    # INSTALLED: this tool's artifacts registration is on disk (its BEGIN marker in the target,
    # or its install-dir present); --uninstall-artifacts --tool keeps the shared core for it.
    for item in tool_items:
        if item["resource"] != "artifacts":
            continue
        marker = "BEGIN " + MARKER_TOKEN.search(item["begin"]).group(2)
        target = item["destination"]
        if (target.is_file() and marker in target.read_bytes().decode("utf-8", "replace")) \
                or (item["install_dir"] is not None and item["install_dir"].exists()):
            print("INSTALLED\tartifacts")
    selected = [item for item in tool_items if RESOURCE in ("all", item["resource"])]
    # Several registrations may share one target file: each one starts from what the
    # previous one leaves (None = file removed), never from the bytes on disk.
    pending = {}

    def current(path):
        if path in pending:
            return pending[path]
        return path.read_bytes() if path.exists() else None

    if not tool_items and not any(entry["id"] == TOOL and entry["scope"] == adapter_scope
                                for entry in table):
        print("PENDING\tadapter %s has no local registration; artifact not created in this checkout" % TOOL)
    for item in selected:
        entry, directory = item["entry"], item["directory"]
        destination, begin, end = item["destination"], item["begin"], item["end"]
        if item["resource"] == "lookup" and entry["scope"] != adapter_scope:
            print("PENDING\tadapter %s: target is in scope %s; nothing written in scope %s"
                  % (TOOL, entry["scope"], SCOPE))
            continue
        if REMOVE:
            removal = removal_ops(item, current)
            pending.update((op[1], op[2]) for op in removal if op[0].startswith("registration "))
            ops.extend(removal)
            continue
        block = render_block(item)
        existing = current(destination) or b""
        style = style_for(destination)
        if style == "json":
            data, action = merge_json(existing, block, str(destination), item["resource"])
        else:
            data, action = splice_text(existing, block, begin, end,
                                       str(destination), style)
            for path, value in (yaml_appends(block, str(destination)) if style == "yaml" else []):
                data = yaml_list(decode(data, str(destination)), path, value, True,
                                 str(destination)).encode("utf-8")
            if style == "toml":
                check_toml(existing, data, str(destination))
        pending[destination] = data
        # Copy before registration: the registration never points at a missing file.
        ops.extend(companion_ops(item))
        ops.append(("adapter %s %s (%s via %s)" % (TOOL, item["resource"], entry["mode"],
                    directory.relative_to(ROOT).as_posix()), destination, data, action))
        # After the new file: the old-suffix copy goes once the registration already lives in its new place.
        legacy = legacy_js_ops(item, current)
        pending.update((op[1], op[2]) for op in legacy)
        ops.extend(legacy)
    # A target written by two registrations is written once, with the last (complete) bytes,
    # after every companion it points to.
    ops = [op for i, op in enumerate(ops) if all(later[1] != op[1] for later in ops[i + 1:])]

    if REMOVE:
        # Rule and import belong to the (tool, scope) pair, not to the adapter: they stay.
        ops = [op for op in ops if op[0].startswith(("registration ", "resource ", "installed copy "))]
    changed = [op for op in ops
               if not (op[1].exists() and op[2] is not None and op[1].read_bytes() == op[2])
               and (op[2] is not None or op[1].exists())]
    for label, target, data, action in changed:
        print("PLAN\t%s\t%s\t%s" % (label, target, action))
    if not SYNC:
        print("SUMMARY\t%d operations planned, 0 written" % len(changed))
        sys.exit(0)

    print("SUMMARY\tapplying %d operations" % len(changed))
    for label, target, data, action in changed:
        tmp = None
        try:
            if data is None:
                shutil.rmtree(target) if target.is_dir() else target.unlink()
                print("APPLY\t%s\t%s\t%s" % (label, target, action))
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            fd, tmp = tempfile.mkstemp(prefix=".neogo-lookup.", dir=str(target.parent))
            with os.fdopen(fd, "wb") as handle:
                handle.write(data)
            os.chmod(tmp, mode_of(target))
            os.replace(tmp, target)
        except OSError as exc:
            if tmp and os.path.exists(tmp):
                os.unlink(tmp)
            error(EXIT_IO, "cannot write %s (%s)" % (target, exc.strerror or exc),
                  "check write permission on %s" % target.parent)
        print("APPLY\t%s\t%s\t%s" % (label, target, action))
    if REMOVE:
        for item in selected:
            base = item["install_dir"]
            if base is not None and base.is_dir() and not any(base.iterdir()):
                base.rmdir()
                print("APPLY\tinstalled copy\t%s\tremove empty directory" % base)
except Fail as exc:
    print("ERROR [%d]: %s" % (exc.code, exc.message), file=sys.stderr)
    print("  Fix: %s" % exc.fix, file=sys.stderr)
    sys.exit(exc.code)
except OSError as exc:
    print("ERROR [%d]: I/O failure (%s)" % (EXIT_IO, exc), file=sys.stderr)
    print("  Fix: check the permissions and paths involved.", file=sys.stderr)
    sys.exit(EXIT_IO)
PY
)" || return 1
  while IFS=$'\t' read -r kind label target action; do
    case "$kind" in
      PLAN)
        if [[ "$apply" == 0 || "$apply" == 3 ]]; then
          printf '      -> %s  (%s; %s)\n' "$target" "$label" "$action"
        fi
        ;;
      APPLY)   ok "Maestro: $label -> $target ($action)" ;;
      PENDING) dim "  $label" ;;
      SUMMARY) dim "  $label" ;;
      RESOURCE) [[ "$label" != artifacts ]] || ARTIFACTS_DECLARED=true ;;
      INSTALLED) ARTIFACTS_INSTALLED=true ;;
    esac
  done <<< "$out"
}

install_tool() {
  local tool="$1" scope="${2:-$SCOPE}"
  # installers below read $SCOPE through tool_targets(); keep it aligned with
  # the resolved pair passed by the caller (workers pass it explicitly too).
  SCOPE="$scope"
  ensure_converted "$tool" || return 1
  case "$tool" in
    claude-code) install_claude_code ;;
    copilot)     install_copilot     ;;
    antigravity) install_antigravity ;;
    gemini-cli)  install_gemini_cli  ;;
    opencode)    install_opencode    ;;
    openclaw)    install_openclaw    ;;
    cursor)      install_cursor      ;;
    aider)       install_aider       ;;
    windsurf)    install_windsurf    ;;
    qwen)        install_qwen        ;;
    zcode)       install_zcode       ;;
    kimi)        install_kimi        ;;
    codex)       install_codex       ;;
    osaurus)     install_osaurus     ;;
    hermes)      install_hermes      ;;
    vibe)        install_vibe        ;;
  esac
  install_statusline "$tool" "$scope"
  # The rule/adapter/companion sync is part of THIS tool install — no second
  # installer, no new flags. (tool, scope) are already resolved by the caller.
  maestro_sync "$tool" "$scope" 1
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------
main() {
  local tool="all"
  # (the arg loop below would otherwise pay the uvx-python catalog parse).
  local _a
  for _a in "$@"; do
    [[ "$_a" == "-h" || "$_a" == "--help" ]] && usage
  done
  load_catalog
  local interactive_mode="auto"
  local use_parallel=false
  local parallel_jobs
  parallel_jobs="$(parallel_jobs_default)"

  local list_what=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --tool)            tool="${2:?'--tool requires a value'}"; shift 2; interactive_mode="no" ;;
      --scope)
        SCOPE="${2:?'--scope requires a value'}"
        case "$SCOPE" in
          user|project) ;;
          *) err "Invalid scope '$SCOPE'. Valid: user, project (default: user)."
             exit 1 ;;
        esac
        shift 2 ;;
      --division)
        local _d
        IFS=',' read -ra _divs <<< "${2:?'--division requires a value'}"
        for _d in "${_divs[@]}"; do
          _d="$(printf '%s' "$_d" | xargs)"; [[ -z "$_d" ]] && continue
          validate_division "$_d"; FILTER_DIVISIONS+=("$_d")
        done
        interactive_mode="no"; shift 2 ;;
      --agent)
        local _a
        IFS=',' read -ra _ags <<< "${2:?'--agent requires a value'}"
        for _a in "${_ags[@]}"; do
          _a="$(printf '%s' "$_a" | xargs)"; [[ -n "$_a" ]] && FILTER_AGENTS+=("$_a")
        done
        interactive_mode="no"; shift 2 ;;
      --agents-file)     AGENTS_FILE="${2:?'--agents-file requires a value'}"; interactive_mode="no"; shift 2 ;;
      --link)
        err "--link was removed: an installation is a self-contained copy and never points back into the repository."
        err "Run the same command without --link; re-run the installer after you edit the agents."
        exit 2 ;;
      --path)            OVERRIDE_PATH="$(dash_safe "${2:?'--path requires a value'}")"; shift 2 ;;
      --convert-only)    CONVERT_ONLY=true; interactive_mode="no"; shift ;;
      --dry-run)         DRY_RUN=true; interactive_mode="no"; shift ;;
      --replace-statusline) REPLACE_STATUSLINE=true; shift ;;
      --uninstall-lookup) UNINSTALL_LOOKUP=true; interactive_mode="no"; shift ;;
      --uninstall-artifacts) UNINSTALL_ARTIFACTS=true; interactive_mode="no"; shift ;;
      --list)            if [[ -z "${2:-}" || "${2:-}" == --* ]]; then list_what="all"; shift; else list_what="$2"; shift 2; fi ;;
      --interactive)     interactive_mode="yes"; shift ;;
      --no-interactive)  interactive_mode="no"; shift ;;
      --parallel)        use_parallel=true; shift ;;
      --jobs)            parallel_jobs="${2:?'--jobs requires a value'}"; shift 2 ;;
      --help|-h)         usage ;;
      *)                 err "Unknown option: $1"; usage 2 >&2 ;;
    esac
  done

  [[ -n "$list_what" ]] && { do_list "$list_what"; exit 0; }
  build_selection

  check_integrations
  # A clone that pulled a tree move (adapters, the motion-studio tests) keeps the old tree's generated files.
  $DRY_RUN || clean_orphan_tree integrations adapters
  $DRY_RUN || clean_orphan_tree skills/motion-studio/tests tests/skills/motion-studio

  # Validate explicit tool(s). --tool accepts a comma-separated list (like
  # --division / --agent), e.g. --tool claude-code,cursor.
  local _tool_list=()
  if [[ "$tool" != "all" ]]; then
    local _t
    IFS=',' read -ra _tool_list <<< "$tool"
    local _cleaned=()
    for _t in "${_tool_list[@]}"; do
      _t="$(printf '%s' "$_t" | xargs)"; [[ -z "$_t" ]] && continue
      local valid=false _vt
      for _vt in "${ALL_TOOLS[@]}"; do [[ "$_vt" == "$_t" ]] && valid=true && break; done
      $valid || { err "Unknown tool '$_t'. Valid: ${ALL_TOOLS[*]}"; exit 1; }
      # A repeated --tool value would otherwise launch duplicate workers in
      # --parallel mode and make the reported install count misleading.
      local duplicate=false _selected
      if [[ ${#_cleaned[@]} -gt 0 ]]; then
        for _selected in "${_cleaned[@]}"; do
          [[ "$_selected" == "$_t" ]] && { duplicate=true; break; }
        done
      fi
      $duplicate || _cleaned+=("$_t")
    done
    _tool_list=("${_cleaned[@]}")
    # --path is one shared directory. Tools that write the same filenames into
    # it silently overwrite each other; tools with distinct outputs coexist.
    # Refuse only the colliding combinations (see path_collision_group).
    if [[ -n "$OVERRIDE_PATH" && ${#_tool_list[@]} -gt 1 ]]; then
      local _ta _tb _ga _gb
      for _ta in "${_tool_list[@]}"; do
        _ga="$(path_collision_group "$_ta")"; [[ -z "$_ga" ]] && continue
        for _tb in "${_tool_list[@]}"; do
          [[ "$_tb" == "$_ta" ]] && continue
          _gb="$(path_collision_group "$_tb")"
          if [[ "$_ga" == "$_gb" ]]; then
            err "--path is one shared directory, and $_ta and $_tb write the same filenames into it — they would overwrite each other. Use one of them per --path (tools with distinct outputs may share one)."
            exit 1
          fi
        done
      done
    fi
  fi

  # --convert-only: render integration files and exit without touching any tool
  # configuration. Conversion is scope-independent (cursor/aider/windsurf are
  # project-only), so it runs before filter_scope. `--tool all` converts every
  # converted tool; an explicit --tool list converts exactly those.
  if $CONVERT_ONLY; then
    local -a _convert_list
    if [[ "$tool" == "all" ]]; then
      _convert_list=(${CONVERT_TOOLS[@]+"${CONVERT_TOOLS[@]}"})
    else
      _convert_list=(${_tool_list[@]+"${_tool_list[@]}"})
    fi
    local t
    for t in "${_convert_list[@]}"; do
      case "$t" in
        claude-code|copilot)
          dim "$t: source tool — installs the .md verbatim, nothing to convert"
          continue ;;
      esac
      convert_tool "$t" "${AGENCY_CONVERT_OUT:-$INTEGRATIONS}" || exit 1
      ok "$t: integration files ready"
    done
    printf "\n"; exit 0
  fi

  # An install renders converter output into its own scratch directory, removed on exit:
  # installing never writes into the checkout (adapters/ is only --convert-only's).
  CONVERTED="$(mktemp -d "${TMPDIR:-/tmp}/neogo-convert.XXXXXX")" \
    || { err "cannot create a scratch directory for the converted files — check TMPDIR (${TMPDIR:-/tmp})"; exit 1; }
  trap 'rm -rf "$CONVERTED"' EXIT

  # Decide whether to show interactive UI
  local use_interactive=false
  if   [[ "$interactive_mode" == "yes" ]]; then
    use_interactive=true
  elif [[ "$interactive_mode" == "auto" && -t 0 && -t 1 && "$tool" == "all" ]]; then
    use_interactive=true
  fi

  SELECTED_TOOLS=()

  if $use_interactive && interactive_wizard; then
    : # wizard committed SELECTED_TOOLS + FILTER_DIVISIONS

  elif [[ "$tool" != "all" ]]; then
    SELECTED_TOOLS=("${_tool_list[@]}")

  else
    # No --tool: install every tool whose tools.json scope.<SCOPE> is true.
    # Detection is a wizard convenience, not a gate — the catalog is the set.
    header "NeoGoAgents -- Selecting tools for '$SCOPE' scope..."
    printf "\n"
    local t
    for t in "${CATALOG_KEYS[@]}"; do
      if tool_scope_allows "$t" "$SCOPE"; then
        SELECTED_TOOLS+=("$t")
        printf "  ${C_GREEN}[*]${C_RESET}  %s  ${C_DIM}$SCOPE scope${C_RESET}\n" "$(tool_label "$t")"
      elif $UNINSTALL_ARTIFACTS && tool_declares_artifacts "$t"; then
        # The core is removed per user: an artifacts registration left behind would call nothing.
        ARTIFACTS_ONLY_TOOLS+=("$t")
        printf "  ${C_GREEN}[*]${C_RESET}  %s  ${C_DIM}artifacts only (user scope)${C_RESET}\n" "$(tool_label "$t")"
      else
        printf "  ${C_DIM}[ ]  %s  not in $SCOPE scope${C_RESET}\n" "$(tool_label "$t")"
      fi
    done
  fi

  filter_scope

  if [[ ${#SELECTED_TOOLS[@]} -eq 0 && ${#ARTIFACTS_ONLY_TOOLS[@]} -eq 0 ]]; then
    warn "No tools available in '$SCOPE' scope. Nothing to install."
    printf "\n"
    dim "  Tip: use --tool <name> --scope user|project to pick one."
    dim "  Available: ${CATALOG_KEYS[*]}"
    exit 0
  fi

  # --uninstall-lookup / --uninstall-artifacts: only that resource's registrations and
  # installed copies go; the other resource's entries and the user's stay.
  if $UNINSTALL_LOOKUP || $UNINSTALL_ARTIFACTS; then
    local _u _res=lookup
    if $UNINSTALL_ARTIFACTS; then
      _res=artifacts
      if [[ "$tool" == all ]]; then uninstall_artifacts_bin all
      else uninstall_artifacts_bin only ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"} ${ARTIFACTS_ONLY_TOOLS[@]+"${ARTIFACTS_ONLY_TOOLS[@]}"}; fi
      # No adapter declares an artifacts registration: nothing else to remove (skip N uvx runs).
      compgen -G "$REPO_ROOT/hooks/*/artifacts.registration.block" >/dev/null \
        || compgen -G "$REPO_ROOT/adapters/*/artifacts.registration.block" >/dev/null || exit 0
    fi
    for _u in ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"}; do
      maestro_sync "$_u" "$SCOPE" "$($DRY_RUN && echo 3 || echo 2)" "$_res" || exit 1
    done
    if $UNINSTALL_ARTIFACTS; then
      for _u in ${ARTIFACTS_ONLY_TOOLS[@]+"${ARTIFACTS_ONLY_TOOLS[@]}"}; do
        maestro_sync "$_u" user "$($DRY_RUN && echo 3 || echo 2)" artifacts || exit 1
      done
    fi
    exit 0
  fi

  # --dry-run: print the plan and exit without writing anything.
  if $DRY_RUN; then
    local agents; agents="$(selected_agent_count)"
    printf "\n"; header "NeoGoAgents -- Dry run (nothing written)"
    printf "  Scope:   %s\n" "$SCOPE"
    printf "  Tools:   %s (%s)\n" "${SELECTED_TOOLS[*]}" "${#SELECTED_TOOLS[@]}"
    if $SELECTION_ACTIVE; then
      [[ ${#FILTER_DIVISIONS[@]} -gt 0 ]] && printf "  Teams:   %s\n" "${FILTER_DIVISIONS[*]}"
      [[ ${#FILTER_AGENTS[@]} -gt 0 ]]    && printf "  Agents:  %s\n" "${FILTER_AGENTS[*]}"
      [[ -n "$AGENTS_FILE" ]]             && printf "  File:    %s\n" "$AGENTS_FILE"
    else
      printf "  Teams:   all (%s)\n" "${#ALL_DIVISIONS[@]}"
    fi
    printf "  Agents:  %s   Mode: copy\n" "$agents"
    printf "  Plan (destinations from tools.json, --path/env applied):\n"
    local _t _cap
    for _t in ${ARTIFACTS_ONLY_TOOLS[@]+"${ARTIFACTS_ONLY_TOOLS[@]}"}; do
      printf '    - %s (artifacts only, user scope)\n' "$_t"
      maestro_sync "$_t" user 0 artifacts || exit 1
      install_statusline "$_t" outside plan
    done
    for _t in ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"}; do
      printf '    - %s\n' "$_t"
      tool_plan_operations "$_t" "$SCOPE"
      install_statusline "$_t" "$SCOPE" plan
      maestro_sync "$_t" "$SCOPE" 0 || exit 1
      if [[ "$SCOPE" == user ]]; then printf '      %s/bin/neogo-artifacts%s\n' "$HOME" "$(for n in $(bin_wrapper_name "$_t"); do printf ' + %s (wrapper)' "$n"; done)"; fi
      _cap="$(tool_cap "$_t")"
      [[ "$_cap" -gt 0 && "$agents" -gt "$_cap" ]] && \
        warn "$_t before $OPENCODE_QUIET_CAP_VERSION can silently skip ~$(( agents - _cap )) of $agents (anomalyco/opencode#27988)"
    done
    # Outside user scope the core still goes to HOME when a planned registration calls it.
    if [[ "$SCOPE" != user ]] && $ARTIFACTS_DECLARED; then printf '      %s/bin/neogo-artifacts\n' "$HOME"; fi
    printf "\n"; exit 0
  fi

  # When parent runs install.sh --parallel, it spawns workers with AGENCY_INSTALL_WORKER=1
  # so each worker only runs install_tool(s) and skips header/done box (avoids duplicate output).
  if [[ -n "${AGENCY_INSTALL_WORKER:-}" ]]; then
    local t
    for t in "${SELECTED_TOOLS[@]}"; do
      install_tool "$t" "$SCOPE"
    done
    report_skill_refusals
    return 0
  fi

  printf "\n"
  header "NeoGoAgents -- Installing agents"
  printf "  Repo:       %s\n" "$REPO_ROOT"
  printf "  Scope:      %s (from tools.json)\n" "$SCOPE"
  local n_selected=${#SELECTED_TOOLS[@]}
  printf "  Installing: %s\n" "${SELECTED_TOOLS[*]}"
  if $SELECTION_ACTIVE; then
    [[ ${#FILTER_DIVISIONS[@]} -gt 0 ]] && printf "  Teams:      %s\n" "${FILTER_DIVISIONS[*]}"
    printf "  Agents:     %s of %s\n" "$(selected_agent_count)" "$(selected_agent_count_all)"
  fi
  if $use_parallel; then
    ok "Installing $n_selected tools in parallel (output buffered per tool)."
  fi
  printf "\n"

  local installed=0 t i=0 parallel_failed=0 parallel_refused=0 rc
  if $use_parallel; then
    local install_out_dir
    install_out_dir="$(mktemp -d)"
    export AGENCY_INSTALL_OUT_DIR="$install_out_dir"
    export AGENCY_INSTALL_SCRIPT="$SCRIPT_DIR/install.sh"
    worker_args
    # Each worker's exit code is kept: xargs folds them all into one, and a refusal (3)
    # must reach this run's exit code as 3, not as a failure (1).
    # The flags travel as real arguments ("$@"), never as a string re-split by the shell;
    # xargs appends the tool name last (-n 1), and the worker peels it off.
    printf '%s\n' "${SELECTED_TOOLS[@]}" | xargs -P "$parallel_jobs" -n 1 bash -c 't="${@: -1}"; set -- "${@:1:$#-1}"; AGENCY_INSTALL_WORKER=1 "$AGENCY_INSTALL_SCRIPT" --tool "$t" --no-interactive "$@" > "$AGENCY_INSTALL_OUT_DIR/$t" 2>&1; echo $? > "$AGENCY_INSTALL_OUT_DIR/$t.rc"' _ "${WORKER_ARGS[@]}" || parallel_failed=1
    for t in "${SELECTED_TOOLS[@]}"; do
      [[ -f "$install_out_dir/$t" ]] && cat "$install_out_dir/$t"
      rc="$(cat "$install_out_dir/$t.rc" 2>/dev/null)"
      case "$rc" in
        0) ;;
        3) parallel_refused=1 ;;
        *) parallel_failed=1 ;;   # a worker that failed, or left no exit code
      esac
    done
    rm -rf "$install_out_dir"
    installed=$n_selected
    # A failed worker ends the run here: no $HOME/bin wrappers and no "Done!" for a broken install.
    [[ "$parallel_failed" == 0 ]] || { err "a parallel install worker failed — see its output above"; exit 1; }
  else
    for t in "${SELECTED_TOOLS[@]}"; do
      (( i++ )) || true
      progress_bar "$i" "$n_selected"
      printf "\n"
      printf "  ${C_DIM}[%s/%s]${C_RESET} %s\n" "$i" "$n_selected" "$t"
      install_tool "$t" "$SCOPE"
      (( installed++ )) || true
    done
  fi

  # Artifacts registrations are always user scope: sync those of the tools kept out of scope.
  for t in ${ARTIFACTS_ONLY_TOOLS[@]+"${ARTIFACTS_ONLY_TOOLS[@]}"}; do
    maestro_sync "$t" user 1 artifacts || exit 1
    install_statusline "$t" outside
  done
  # neogo-artifacts core + harness wrappers in $HOME/bin are user-level: always in user scope;
  # in another scope the core alone, as soon as a synced tool registered artifacts (the
  # registration calls it). Parallel workers sync in their own process, so ask again.
  if [[ "$SCOPE" != user ]] && $use_parallel && ! $ARTIFACTS_DECLARED; then
    for t in ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"}; do tool_declares_artifacts "$t" && break; done
  fi
  if [[ "$SCOPE" == user ]]; then install_artifacts_bin ${SELECTED_TOOLS[@]+"${SELECTED_TOOLS[@]}"}
  elif $ARTIFACTS_DECLARED; then install_artifacts_bin; fi

  # Done box
  local msg="  Done!  Installed $installed tool(s)."
  printf "\n"
  box_top
  box_row "${C_GREEN}${C_BOLD}${msg}${C_RESET}"
  box_bot
  printf "\n"
  dim "  Integration files are rendered per install in a scratch directory; --convert-only writes them to adapters/."
  printf "\n"
  report_skill_refusals
  [[ "$parallel_refused" == 0 ]] || { err "a parallel install worker refused a skill or a \$HOME/bin file — see the [ERR] lines above"; exit 3; }
}

if [[ "${BASH_SOURCE[0]:-$0}" == "$0" ]]; then
  main "$@"
fi
