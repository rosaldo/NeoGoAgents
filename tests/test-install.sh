#!/usr/bin/env bash
#
# test-install.sh — regression tests for scripts/install.sh.
#
# install.sh is the largest script in the repo and every install bug so far has
# been a silent one: agents land in the wrong directory, a path with a space is
# split into two, a filter installs everything. These tests pin the observable
# contract — where files land and how many — so those regressions fail loudly.
#
# Design constraints (same as the rest of scripts/):
#   * bash 3.2 + BSD userland, no jq, no GNU-only flags.
#   * Never touches the real $HOME. Every case runs with HOME set to a fresh
#     sandbox, so a broken default path writes into the sandbox, not your config.
#   * Install cases that only need file layout use the source tools
#     (claude-code, copilot); converted tools regenerate their integration files
#     on demand, so no case depends on pre-generated output. The OpenCode cap
#     cases below are --dry-run only and use a fake `opencode --version`.
#
# Usage: ./tests/test-install.sh [-v]
#   -v  echo the installer's own output for failing cases

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
INSTALL="$SCRIPT_DIR/install.sh"
# shellcheck source=scripts/lib.sh
. "$SCRIPT_DIR/lib.sh"

VERBOSE=false
# The cases are split into PARTS parts that share no state (only the helpers outside
# them): --part K/PARTS runs part K alone, so the gate runs the parts in parallel.
# Without --part every part runs, in order.
PARTS=5
PART=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    -v) VERBOSE=true ;;
    --part) PART="${2:-}"; shift ;;
    *) echo "usage: $0 [-v] [--part K/$PARTS]" >&2; exit 2 ;;
  esac
  shift
done
if [[ -n "$PART" ]]; then
  [[ "$PART" =~ ^([1-9][0-9]*)/([1-9][0-9]*)$ && "${BASH_REMATCH[2]}" == "$PARTS" \
    && "${BASH_REMATCH[1]}" -le "$PARTS" ]] \
    || { echo "error: --part must be K/$PARTS with 1 <= K <= $PARTS (got '$PART')" >&2; exit 2; }
  PART="${BASH_REMATCH[1]}"
fi
# in_part <k> — true when part k's cases run in this invocation.
in_part() {
  [[ "$1" -ge 1 && "$1" -le "$PARTS" ]] || { echo "error: in_part $1 is outside 1..$PARTS — update PARTS" >&2; exit 2; }
  [[ -z "$PART" || "$PART" == "$1" ]]
}

passed=0
failed=0
xfailed=0
# All generated state is registered under the managed artifact root. Tests
# never use an arbitrary temp path, and never write to the real HOME.
ARTIFACTS="$SCRIPT_DIR/artifacts.sh"
info="$("$ARTIFACTS" sandbox --label test-install --purpose "installer regression sandbox")"
IFS=$'\t' read -r ART_ID SANDBOX_ROOT ART_ROOT ART_OWNED _ _ <<< "$info"   # sandbox prints six fields
export NEOGO_ARTIFACT_ROOT="$ART_ROOT"
artifacts_cleanup() {
  "$ARTIFACTS" end "$ART_ID" >/dev/null 2>&1 || true
  "$ARTIFACTS" reap --older-than 0 --id "$ART_ID" >/dev/null 2>&1 || true
  if [[ "$ART_OWNED" == 1 ]]; then rm -rf -- "$ART_ROOT"; fi
}
trap artifacts_cleanup EXIT

# Hermetic XDG: uvx and OpenCode write data/state/cache under the XDG dirs, which
# default to $HOME/... and would land inside a case's sandbox HOME. Pin all four
# inside the sandbox root (never under a case HOME) so "writes nothing under HOME"
# holds the same with or without XDG_* in the caller's environment. uv keeps the
# caller's cache so its packages are not downloaded again for every run.
UV_CACHE_DIR="${UV_CACHE_DIR:-$(uv cache dir 2>/dev/null || true)}"
[[ -n "$UV_CACHE_DIR" ]] && export UV_CACHE_DIR || unset UV_CACHE_DIR
for xdg in DATA STATE CONFIG CACHE; do
  mkdir -p "$SANDBOX_ROOT/.xdg/$xdg"
  export "XDG_${xdg}_HOME=$SANDBOX_ROOT/.xdg/$xdg"
done
# OpenCode (a bun binary) leaves $TMPDIR/opencode/ and $TMPDIR/.bun-*.so behind: give it a TMPDIR
# inside the sandbox, which the EXIT trap reaps with the rest.
mkdir -p "$SANDBOX_ROOT/.tmp" && export TMPDIR="$SANDBOX_ROOT/.tmp"

pass() { printf '  ok   %s\n' "$1"; passed=$((passed + 1)); }
fail() {
  printf '  FAIL %s\n' "$1"
  [[ -n "${2:-}" ]] && printf '       %s\n' "$2"
  failed=$((failed + 1))
}

# assert_eq <expected> <actual> <label>
assert_eq() {
  if [[ "$1" == "$2" ]]; then pass "$3"; else fail "$3" "expected '$1', got '$2'"; fi
}

# xfail_eq <expected> <actual> <label> <tracking> — a case that is known to fail
# until a specific fix lands. It never turns the suite red: a mismatch is the
# documented status quo today, and a match means the fix landed and the case
# should be promoted to a plain assert_eq (one-word edit).
xfail_eq() {
  if [[ "$1" == "$2" ]]; then
    pass "$3"
    printf '       ^ %s appears to have landed — promote this case to assert_eq\n' "$4"
  else
    printf '  xfail %s\n' "$3"
    printf '       expected '\''%s'\'', got '\''%s'\'' — fixed by %s\n' "$1" "$2" "$4"
    xfailed=$((xfailed + 1))
  fi
}

# sandbox <name> — fresh HOME for one case; echoes its path.
sandbox() {
  local d="$SANDBOX_ROOT/$1"
  rm -rf "$d"; mkdir -p "$d"
  printf '%s' "$d"
}

# run_install <home> [args...] — run the installer with an isolated HOME.
# Captures stdout+stderr in RUN_OUT and the exit status in RUN_STATUS.
run_install() {
  local home="$1"; shift
  RUN_OUT="$(HOME="$home" "$INSTALL" --no-interactive "$@" 2>&1)"
  RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}

# run_install_at <home> <cwd> [args...] — like run_install, but from a sandbox
# project directory so project-scope destinations are distinguishable from HOME.
run_install_at() {
  local home="$1" cwd="$2"; shift 2
  RUN_OUT="$(cd "$cwd" && HOME="$home" "$INSTALL" --no-interactive "$@" 2>&1)"
  RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}

# repo_refs <path>... — lines under <path> that cite one of REPO_PATTERNS as a whole path:
# "/x/repo" matches "/x/repo" and "/x/repo/f", never the sibling "/x/repo-scratch" (a
# string-prefix check would, and a checkout next to its scratch dir then fails falsely).
# A pattern ending in "/" or "-" is a prefix ("docs/adapters/" matches "docs/adapters/x.md").
REPO_PATTERNS=()
repo_refs() {
  local p end args=()
  for p in "${REPO_PATTERNS[@]}"; do
    end='([^A-Za-z0-9._-]|$)'; [[ "$p" == */ || "$p" == *- ]] && end=''
    args+=(-e "(^|[^A-Za-z0-9._-])$(printf '%s' "$p" | sed 's/[][\.*^$+?(){}|]/\\&/g')$end")
  done
  grep -rnE "${args[@]}" "$@" 2>/dev/null | wc -l | tr -d ' '
}

# count_md <dir> — .md files directly in <dir> (0 when the dir does not exist).
count_md() {
  [[ -d "$1" ]] || { printf '0'; return; }
  find "$1" -maxdepth 1 -name '*.md' -type f | wc -l | tr -d ' '
}

# ---------------------------------------------------------------------------
# Expected values, derived from the repo the same way install.sh derives them
# (divisions.json -> directories -> files with frontmatter), never hardcoded.
# ---------------------------------------------------------------------------
divisions_from_json() {
  awk '/"divisions"[[:space:]]*:[[:space:]]*\{/{f=1; next} f' "$REPO_ROOT/agents/divisions.json" \
    | grep -oE '^[[:space:]]*"[a-z0-9-]+"[[:space:]]*:' \
    | sed -E 's/[[:space:]]*"([a-z0-9-]+)"[[:space:]]*:/\1/'
}

ALL_DIVISIONS=()
while IFS= read -r _d; do [[ -n "$_d" ]] && ALL_DIVISIONS+=("$_d"); done < <(divisions_from_json)

agent_files_in() {
  local d="$REPO_ROOT/agents/$1" f
  [[ -d "$d" ]] || { echo "ERROR: division '$1' is listed in divisions.json but $d does not exist" >&2; return 1; }
  while IFS= read -r f; do is_agent_file "$f" && printf '%s\n' "$f"; done \
    < <(find "$d" -name "*.md" -type f | sort)
}

TOTAL_AGENTS=0
for _div in "${ALL_DIVISIONS[@]}"; do
  TOTAL_AGENTS=$(( TOTAL_AGENTS + $(agent_files_in "$_div" | wc -l | tr -d ' ') ))
done
ENG_AGENTS=$(agent_files_in engineering | wc -l | tr -d ' ')
# `awk NR==1` rather than `head -1`: head exits at the first line and the
# still-writing function dies on SIGPIPE, which prints a spurious error.
FIRST_ENG_FILE="$(agent_files_in engineering | awk 'NR==1')"
FIRST_ENG_SLUG="$(agent_slug "$FIRST_ENG_FILE")"

echo "Testing $INSTALL"
echo "  repo: $REPO_ROOT"
echo "  ${#ALL_DIVISIONS[@]} divisions, $TOTAL_AGENTS agents (engineering: $ENG_AGENTS)"
echo ""

# ---------------------------------------------------------------------------
# 1. Help and listings
if in_part 2; then
# ---------------------------------------------------------------------------
echo "help + listings"

home="$(sandbox help)"
RUN_OUT="$(HOME="$home" "$INSTALL" --help 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "--help exits 0"
case "$RUN_OUT" in *"Usage:"*) pass "--help prints usage" ;; *) fail "--help prints usage" ;; esac

home="$(sandbox list-teams)"
run_install "$home" --list teams
assert_eq 0 "$RUN_STATUS" "--list teams exits 0"
missing=""
for _div in "${ALL_DIVISIONS[@]}"; do
  case "$RUN_OUT" in *"$_div"*) ;; *) missing="$missing $_div" ;; esac
done
assert_eq "" "$missing" "--list teams names every division in divisions.json"

home="$(sandbox list-agents)"
run_install "$home" --list agents
listed=$(printf '%s\n' "$RUN_OUT" | grep -c "$FIRST_ENG_SLUG")
[[ "$listed" -ge 1 ]] && pass "--list agents includes $FIRST_ENG_SLUG" \
  || fail "--list agents includes $FIRST_ENG_SLUG"

# ---------------------------------------------------------------------------
# 1b. --convert-only renders exactly the selected tools
# ---------------------------------------------------------------------------
echo ""
echo "convert-only"

home="$(sandbox convert-only)"
conv_out="$SANDBOX_ROOT/convert-only-out"
RUN_OUT="$(HOME="$home" AGENCY_CONVERT_OUT="$conv_out" "$INSTALL" --no-interactive \
  --tool gemini-cli,qwen --convert-only 2>&1)"
RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq 0 "$RUN_STATUS" "--convert-only for two tools exits 0"
assert_eq 1 "$([[ -d "$conv_out/gemini-cli/agents" ]] && echo 1 || echo 0)" \
  "--convert-only renders the first selected tool"
assert_eq 1 "$([[ -d "$conv_out/qwen/agents" ]] && echo 1 || echo 0)" \
  "--convert-only renders the second selected tool"
assert_eq 0 "$([[ -d "$conv_out/opencode/agents" ]] && echo 1 || echo 0)" \
  "--convert-only renders no unselected tool"
assert_eq 0 "$(find "$home" -type f | wc -l | tr -d ' ')" \
  "--convert-only writes nothing under HOME"

# ---------------------------------------------------------------------------
# 2. --dry-run writes nothing
# ---------------------------------------------------------------------------
echo ""
echo "dry-run"

home="$(sandbox dry-run)"
run_install "$home" --tool claude-code --dry-run
assert_eq 0 "$RUN_STATUS" "--dry-run exits 0"
assert_eq 0 "$(find "$home" -type f | wc -l | tr -d ' ')" "--dry-run creates no files"

# Scope is part of the plan: 13 user tools vs 12 project tools from tools.json,
# with exact destinations so a dry-run can be compared to a real install.
home="$(sandbox dry-run-scope-user)"
project="$(sandbox dry-run-scope-project)"
run_install_at "$home" "$project" --dry-run
assert_eq 0 "$RUN_STATUS" "--scope user --dry-run exits 0"
assert_eq 13 "$(printf '%s\n' "$RUN_OUT" | grep -c '^    - ')" \
  "default scope installs all 13 user-scope tools"
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep -cE '^    - (cursor|aider|windsurf)$')" \
  "default scope excludes the 3 project-only tools"
case "$RUN_OUT" in
  *"$home/.config/opencode/agents/{slug}.md"*) pass "user scope resolves opencode under HOME" ;;
  *) fail "user scope resolves opencode under HOME" "missing plan line" ;;
esac
case "$RUN_OUT" in
  *"$project/.opencode/agents"*) fail "user scope writes to the project directory" ;;
  *) pass "user scope writes nothing to the project directory" ;;
esac
assert_eq 0 "$(find "$home" -type f | wc -l | tr -d ' ')" "--dry-run creates no files (all 13 tools)"

run_install_at "$home" "$project" --scope project --dry-run
assert_eq 0 "$RUN_STATUS" "--scope project --dry-run exits 0"
assert_eq 12 "$(printf '%s\n' "$RUN_OUT" | grep -c '^    - ')" \
  "--scope project installs all 12 project-scope tools"
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep -cE '^    - (osaurus|kimi|openclaw|hermes)$')" \
  "--scope project excludes the 4 user-only tools"
case "$RUN_OUT" in
  *"$project/.opencode/agents/{slug}.md"*) pass "project scope resolves opencode under PWD" ;;
  *) fail "project scope resolves opencode under PWD" "missing plan line" ;;
esac

# ---------------------------------------------------------------------------
# 2b. Out-of-scope --tool warns and writes nothing (not a silent miss)
# ---------------------------------------------------------------------------
echo ""
echo "scope enforcement"

home="$(sandbox out-of-scope-user)"
project="$(sandbox out-of-scope-user-project)"
run_install_at "$home" "$project" --tool cursor --scope user
assert_eq 0 "$RUN_STATUS" "--tool cursor --scope user exits 0 (warn, not fail)"
assert_eq 1 "$([[ "$RUN_OUT" == *"cursor: tools.json has no 'user' destination"* ]] && echo 1 || echo 0)" \
  "out-of-scope tool warns with the exact scope and cause"
assert_eq 1 "$([[ "$RUN_OUT" == *'Fix: rerun with --scope project'* ]] && echo 1 || echo 0)" \
  "out-of-scope warning names the fix"
# The artifacts registration is always user scope, whatever the lookup's scope: an
# out-of-scope tool whose adapter declares one still gets exactly that registration, its
# install-dir and the core it calls (K-M1: the core was only installed in user scope).
ck_target="$(sed -n '1s|^~/||p' "$REPO_ROOT/adapters/cursor/artifacts.target")"
ck_dir="$(sed -n '1s|^~/||p' "$REPO_ROOT/adapters/cursor/artifacts.install-dir")"
# Cursor's status line is a user setting too (tools.json statusline.anyScope): any install
# of cursor writes its renderer and settings file; --uninstall-artifacts leaves them.
ck_sl="$(uvx python -c 'import json,sys; s=json.load(open(sys.argv[1]))["tools"]["cursor"]["statusline"]; print(s["script"]); print(s["settings"])' "$REPO_ROOT/adapters/tools.json")"
ck_expect="$(printf '%s\n' bin/.neogo-agents-bin bin/neogo-artifacts "$ck_target" "$ck_dir/artifacts.mjs" $ck_sl | sort)"
ck_left="$(printf '%s\n' "$ck_target" $ck_sl | sort)"
ck_files() { (cd "$1" && find . -type f | sed 's|^\./||' | sort); }
assert_eq "$ck_expect" "$(ck_files "$home")" \
  "out-of-scope tool writes only its artifacts registration, install-dir and core under HOME"
assert_eq 1 "$([[ "$RUN_OUT" == *"Only its artifacts registration (always user scope) is synced for 'cursor'"* ]] && echo 1 || echo 0)" \
  "out-of-scope warning says the artifacts registration is still synced"
assert_eq 0 "$(find "$project" -type f | wc -l | tr -d ' ')" "out-of-scope tool writes nothing under PWD"
run_install_at "$home" "$project" --uninstall-artifacts
assert_eq 0 "$RUN_STATUS" "--uninstall-artifacts (user scope, no --tool) exits 0"
assert_eq 0 "$(grep -c 'neogo' "$home/$ck_target")" \
  "--uninstall-artifacts in user scope removes the artifacts registration of a project-only tool"
assert_eq "$ck_left" "$(ck_files "$home")" "--uninstall-artifacts removes the core and the install-dir"

home="$(sandbox in-scope-project-core)"
project="$(sandbox in-scope-project-core-pwd)"
run_install_at "$home" "$project" --tool cursor --scope project
assert_eq 0 "$RUN_STATUS" "--tool cursor --scope project exits 0"
assert_eq "$ck_expect" "$(ck_files "$home")" \
  "project scope still installs the core its user-scope artifacts registration calls"
run_install_at "$home" "$project" --tool cursor --uninstall-artifacts
assert_eq "$ck_left" "$(ck_files "$home")" \
  "--tool <project-only> --uninstall-artifacts in user scope removes its artifacts registration and the core"

home="$(sandbox out-of-scope-project)"
project="$(sandbox out-of-scope-project-pwd)"
run_install_at "$home" "$project" --tool osaurus --scope project
assert_eq 0 "$RUN_STATUS" "--tool osaurus --scope project exits 0 (warn, not fail)"
assert_eq 1 "$([[ "$RUN_OUT" == *"osaurus: tools.json has no 'project' destination"* ]] && echo 1 || echo 0)" \
  "symmetric out-of-scope tool warns with the exact scope and cause"
assert_eq 0 "$(find "$home" -type f | wc -l | tr -d ' ')" "out-of-scope tool writes nothing under HOME (project scope)"
assert_eq 0 "$(find "$project" -type f | wc -l | tr -d ' ')" "out-of-scope tool writes nothing under PWD (project scope)"

# ---------------------------------------------------------------------------
# 3. Default destination + --path override
# ---------------------------------------------------------------------------
fi
if in_part 4; then
echo ""
echo "destinations"

home="$(sandbox default-dest)"
run_install "$home" --tool claude-code
assert_eq "$TOTAL_AGENTS" "$(count_md "$home/.claude/agents")" \
  "claude-code installs every agent to \$HOME/.claude/agents"
# T4 also syncs the two lookup conventions next to the agents dir.
assert_eq "AGENTS.md CLAUDE.md" \
  "$(cd "$home/.claude" && printf '%s\n' *.md | tr '\n' ' ' | sed 's/ $//')" \
  "claude-code writes only the two lookup conventions into the config root"
assert_eq 1 "$([[ -x "$home/.claude/statusline.sh" ]] && echo 1 || echo 0)" "claude-code installs the Agency status line"
assert_eq "$home/.claude/statusline.sh" "$(uvx python -c 'import json,sys;print(json.load(open(sys.argv[1]))["statusLine"]["command"])' "$home/.claude/settings.json")" \
  "claude-code wires the status line into settings.json"
assert_eq "5" "$(uvx python -c 'import json,sys;print(json.load(open(sys.argv[1]))["statusLine"].get("refreshInterval"))' "$home/.claude/settings.json")" \
  "claude-code sets refreshInterval so the quota bars move while subagents run"
home="$(sandbox statusline-keep)"
mkdir -p "$home/.claude"; printf '{"statusLine":{"type":"command","command":"mine.sh"}}' > "$home/.claude/settings.json"
run_install "$home" --tool claude-code
assert_eq "mine.sh" "$(uvx python -c 'import json,sys;print(json.load(open(sys.argv[1]))["statusLine"]["command"])' "$home/.claude/settings.json")" \
  "claude-code leaves an existing statusLine untouched"
assert_eq 1 "$([[ "$RUN_OUT" == *"kept your status line setting statusLine"*"--replace-statusline"* ]] && echo 1 || echo 0)" \
  "claude-code warns about the kept statusLine and names --replace-statusline"
run_install "$home" --tool claude-code --replace-statusline
assert_eq "$home/.claude/statusline.sh mine.sh" \
  "$(uvx python -c 'import json,sys;print(json.load(open(sys.argv[1]))["statusLine"]["command"], json.load(open(sys.argv[1]+".neogo-statusline.bak"))["statusLine"]["command"])' "$home/.claude/settings.json")" \
  "--replace-statusline replaces the statusLine and backs up the user's value"

# Every other harness: the statusline entry of tools.json, applied by
# scripts/statusline-config.py into a fake HOME per tool. Driven by the catalog, so a
# new harness is covered by adding its entry — no per-tool case here.
echo ""
echo "status lines (tools.json statusline entries)"
sl_root="$(sandbox statusline-all)"
# Captured, not piped into the loop: a crash of the checker must fail the suite, not
# just print fewer "ok" lines.
sl_res="$(uvx python - "$REPO_ROOT/adapters/tools.json" "$SCRIPT_DIR/statusline-config.py" "$sl_root" 2>&1 <<'PY'
import json, os, subprocess, sys, tomllib
from pathlib import Path

catalog, applier, root = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3])
tools = json.loads(catalog.read_text())["tools"]

def report(ok, label, detail=""):
    print(f"{'ok' if ok else detail or 'failed'}\t{label}")

def run(home, *extra):
    cmd = [sys.executable, applier, "--tool", tool, "--home", str(home), "--config", str(home / "cfg"), *extra]
    return subprocess.run(cmd, capture_output=True, text=True)

def files(home):
    return {p: p.read_bytes() for p in sorted(home.rglob("*")) if p.is_file()}

def load(path, fmt):
    raw = path.read_text()
    return json.loads(raw) if fmt == "json" else tomllib.loads(raw)

def dig(data, key):
    for part in key.split("."):
        data = data[part]
    return data

for tool, entry in tools.items():
    sl = entry.get("statusline") or {}
    report(sl.get("mechanism") in {"command", "builtin", "plugin", "default", "none"}
           and str(sl.get("source", "")).startswith("https://") and len(str(sl.get("checked", ""))) == 10,
           f"{tool}: statusline entry declares mechanism, source URL and checked date")
    home = root / tool
    home.mkdir()
    first = run(home)
    if first.returncode != 0:
        report(False, f"{tool}: status line applies", first.stderr.strip())
        continue
    if sl["mechanism"] in ("default", "none"):
        report(not files(home), f"{tool}: '{sl['mechanism']}' writes nothing under HOME")
        continue
    base = home / "cfg" if sl.get("root") == "config" else home
    script = str(base / sl["script"]) if sl.get("script") else ""
    if script:
        report(os.access(script, os.X_OK), f"{tool}: renderer installed executable")
    settings = base / sl["settings"] if sl.get("settings") else None
    ops = sl.get("set") or []
    resolved = [json.loads(json.dumps(op["value"]).replace("{script}", script)) for op in ops]
    if settings:
        data = load(settings, sl["format"])
        report(all(dig(data, op["key"]) == v for op, v in zip(ops, resolved)),
               f"{tool}: every declared setting is set in {sl['settings']}")
    before = files(home)
    run(home)
    report(files(home) == before, f"{tool}: a second install changes nothing")
    if not ops:
        continue
    # A user's own value is kept (and reported) unless --replace-statusline.
    key, fmt = ops[0]["key"], sl["format"]
    if fmt == "json":
        data = load(settings, fmt)
        node = data
        for part in key.split(".")[:-1]:
            node = node[part]
        node[key.split(".")[-1]] = "users-own"
        settings.write_text(json.dumps(data))
    else:
        table, name = key.rsplit(".", 1)
        settings.write_text(f'[{table}]\n{name} = "users-own"\n')
    kept = run(home)
    report(dig(load(settings, fmt), key) == "users-own" and "kept your status line setting" in kept.stdout,
           f"{tool}: an existing {key} is kept and reported")
    run(home, "--replace")
    bak = json.loads(Path(f"{settings}.neogo-statusline.bak").read_text())
    report(dig(load(settings, fmt), key) == resolved[0] and bak.get(key) == "users-own",
           f"{tool}: --replace-statusline replaces {key} and backs up the old value")
PY
)"
sl_rc=$?
while IFS=$'\t' read -r sl_ok sl_label; do
  [[ -n "$sl_label" ]] || continue
  if [[ "$sl_ok" == ok ]]; then pass "$sl_label"; else fail "$sl_label" "$sl_ok"; fi
done <<< "$sl_res"
assert_eq 0 "$sl_rc" "the tools.json status line checker ran to the end (exit 0)"

# Applier edge cases: one settings file per case, written the way a user would.
sl_case="$(sandbox statusline-edges)"
SLC="$SCRIPT_DIR/statusline-config.py"
mkdir -p "$sl_case/crlf/.codex" "$sl_case/obj/.qwen" "$sl_case/inline/.codex" "$sl_case/half/.grok"
printf 'model = "o3"\r\n\r\n[tui]\r\nstatus_line = ["model"]  # mine\r\n' > "$sl_case/crlf/.codex/config.toml"
uvx python "$SLC" --tool codex --home "$sl_case/crlf" --replace > /dev/null
assert_eq "4 1 1" "$(grep -c $'\r$' "$sl_case/crlf/.codex/config.toml") $(grep -c 'context-used.*# mine' "$sl_case/crlf/.codex/config.toml") $(grep -c '"model"' "$sl_case/crlf/.codex/config.toml.neogo-statusline.bak")" \
  "--replace-statusline keeps CRLF line endings and the replaced line's comment in TOML"
printf '{"ui": "compact"}' > "$sl_case/obj/.qwen/settings.json"
sl_out="$(uvx python "$SLC" --tool qwen --home "$sl_case/obj")"
assert_eq '1 {"ui": "compact"}' "$(grep -c 'kept your status line setting ui = "compact"' <<< "$sl_out") $(cat "$sl_case/obj/.qwen/settings.json")" \
  "a non-object parent (\"ui\": \"compact\") is the user's value: kept and reported"
uvx python "$SLC" --tool qwen --home "$sl_case/obj" --replace > /dev/null
assert_eq "compact command" "$(uvx python -c 'import json,sys; b=json.load(open(sys.argv[1]+".neogo-statusline.bak")); d=json.load(open(sys.argv[1])); print(b["ui"], d["ui"]["statusLine"]["type"])' "$sl_case/obj/.qwen/settings.json")" \
  "--replace-statusline replaces a non-object parent and backs it up"
printf 'tui = { x = 1 }\n' > "$sl_case/inline/.codex/config.toml"
sl_out="$(uvx python "$SLC" --tool codex --home "$sl_case/inline")"
assert_eq "1 0 tui = { x = 1 }" "$(grep -c 'set it by hand' <<< "$sl_out") $(grep -c 'already configured' <<< "$sl_out") $(cat "$sl_case/inline/.codex/config.toml")" \
  "a TOML edit that cannot be made in place leaves the file and says so, never 'already configured'"
printf '[ui.status_line]\ntype = "builtin"\n' > "$sl_case/half/.grok/config.toml"
uvx python "$SLC" --tool cursor --home "$sl_case/half" > /dev/null
assert_eq 0 "$(grep -c '^command' "$sl_case/half/.grok/config.toml")" \
  "a status line the user set in part is left whole: none of the other keys is written"

# Renderer edge cases: missing fields are left out, never an error.
SLR="$REPO_ROOT/adapters/statusline/statusline.sh"
sl_render() {  # <payload> -> "<output without ANSI>|rc=<exit>"
  local o rc
  o="$(printf '%s' "$1" | HOME="$sl_case" bash "$SLR" 2>&1)"; rc=$?
  printf '%s|rc=%s' "$(sed $'s/\x1b\\[[0-9;]*m//g' <<< "$o")" "$rc"
}
assert_eq "[?]|rc=0" "$(sl_render '{}')" "renderer: an empty payload prints only the model slot and exits 0"
assert_eq "[?]|rc=0" "$(sl_render 'not json')" "renderer: invalid stdin exits 0 with no error output"
assert_eq "[M]|rc=0" "$(sl_render '{"model":{"display_name":"M"},"context_window":{"used_percentage":null}}')" \
  "renderer: a missing context is left out, not shown as 0%"
assert_eq "[M] ███░░░░░░░ 30% ctx
/nowhere <feat>|rc=0" "$(sl_render '{"model":{"display_name":"M"},"context_window":{"used_percentage":30.9},"cwd":"/nowhere","workspace":{"branch":"feat"}}')" \
  "renderer: Grok-shaped payload (cwd, workspace.branch) renders folder and branch"

# The installer wires the generic step: user scope writes it, project scope and
# --dry-run do not. Qwen stands in for any converted tool with a command status line.
home="$(sandbox statusline-qwen)"
run_install "$home" --tool qwen --dry-run
assert_eq "1 0" "$([[ "$RUN_OUT" == *"set ui.statusLine"* ]] && echo 1 || echo 0) $([[ -e "$home/.qwen/settings.json" ]] && echo 1 || echo 0)" \
  "--dry-run prints the status line plan and writes no settings"
run_install "$home" --tool qwen
assert_eq "$home/.qwen/neogo-statusline.sh 1" \
  "$(uvx python -c 'import json,sys;print(json.load(open(sys.argv[1]))["ui"]["statusLine"]["command"])' "$home/.qwen/settings.json" 2>/dev/null) $([[ -x "$home/.qwen/neogo-statusline.sh" ]] && echo 1 || echo 0)" \
  "a user-scope install wires the tool's status line from tools.json"
home="$(sandbox statusline-project)"; sl_project="$home/project"; mkdir -p "$sl_project"
run_install_at "$home" "$sl_project" --tool qwen --scope project
# (~/.qwen/settings.json may exist: the artifacts registration is always user scope.)
assert_eq "0 0 0" "$(grep -c statusLine "$home/.qwen/settings.json" "$sl_project/.qwen/settings.json" 2>/dev/null | sed 's/.*://' | awk '{s+=$1} END{printf "%d", s}') $([[ -e "$home/.qwen/neogo-statusline.sh" ]] && echo 1 || echo 0) $([[ -e "$sl_project/.qwen/neogo-statusline.sh" ]] && echo 1 || echo 0)" \
  "a project-scope install writes no status line"
home="$(sandbox rate-gate)"
mkdir -p "$home/.claude"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"mine"}]}]}}' > "$home/.claude/settings.json"
run_install "$home" --tool claude-code
run_install "$home" --tool claude-code
assert_eq 1 "$([[ -x "$home/.claude/hooks/agent-rate-gate.sh" ]] && echo 1 || echo 0)" "claude-code installs the quota gate hook"
# Order: the user's Bash hook, the quota gate, the lookup (Agent|Task), the artifacts adapter (Bash).
assert_eq "Bash,Agent|SendMessage,Agent|Task,Bash:$home/.claude/hooks/agent-rate-gate.sh" \
  "$(uvx python -c 'import json,sys;p=json.load(open(sys.argv[1]))["hooks"]["PreToolUse"];g=[e for e in p if any(h.get("command","").endswith("agent-rate-gate.sh") for h in e.get("hooks",[]))];print(",".join(e["matcher"] for e in p)+":"+g[-1]["hooks"][0]["command"])' "$home/.claude/settings.json")" \
  "claude-code registers the quota gate once and keeps existing hooks (and the maestro hook)"
home="$(sandbox rate-gate-upgrade)"
mkdir -p "$home/.claude"
printf '{"hooks":{"PreToolUse":[{"matcher":"Agent","hooks":[{"type":"command","command":"~/.claude/hooks/agent-rate-gate.sh","timeout":10}]}]}}' > "$home/.claude/settings.json"
run_install "$home" --tool claude-code
assert_eq "Agent|SendMessage:~/.claude/hooks/agent-rate-gate.sh" \
  "$(uvx python -c 'import json,sys;p=json.load(open(sys.argv[1]))["hooks"]["PreToolUse"];g=[e for e in p if any(h.get("command","").endswith("agent-rate-gate.sh") for h in e.get("hooks",[]))];print(",".join(e["matcher"] for e in g)+":"+g[-1]["hooks"][0]["command"])' "$home/.claude/settings.json")" \
  "claude-code upgrades an Agent-only quota gate block to Agent|SendMessage in place (maestro entry is separate)"

home="$(sandbox path-override)"
dest="$home/custom-dir"
run_install "$home" --tool claude-code --path "$dest"
assert_eq "$TOTAL_AGENTS" "$(count_md "$dest")" "--path overrides the default destination"
assert_eq 0 "$(count_md "$home/.claude/agents")" "--path leaves the default destination empty"

# Env var override, and --path winning over it. COPILOT_AGENT_DIR is used here
# because it unambiguously names the agents directory itself.
home="$(sandbox env-override)"
dest="$home/from-env"
RUN_OUT="$(HOME="$home" COPILOT_AGENT_DIR="$dest" "$INSTALL" --no-interactive --tool copilot 2>&1)"
assert_eq "$TOTAL_AGENTS" "$(count_md "$dest")" "COPILOT_AGENT_DIR overrides the default destination"

home="$(sandbox env-vs-path)"
RUN_OUT="$(HOME="$home" COPILOT_AGENT_DIR="$home/from-env" "$INSTALL" --no-interactive \
  --tool copilot --path "$home/from-flag" 2>&1)"
assert_eq "$TOTAL_AGENTS" "$(count_md "$home/from-flag")" "--path wins over the env var"
assert_eq 0 "$(count_md "$home/from-env")" "env var destination is unused when --path is given"

# aider and windsurf used to ignore --path entirely (hardcoded $PWD files).
# The catalog-driven plan must now show the override for both (dry-run keeps
# the case independent of generated output).
home="$(sandbox file-tool-path)"
project="$(sandbox file-tool-path-pwd)"
custom="$home/custom"
run_install_at "$home" "$project" --scope project --tool aider,windsurf --path "$custom" --dry-run
assert_eq 0 "$RUN_STATUS" "aider/windsurf --path dry-run exits 0"
assert_eq 2 "$(printf '%s\n' "$RUN_OUT" | grep -cF "      -> $custom")" \
  "--path overrides both aider and windsurf destinations"
# The aider AGENT plan honours --path; the T4 adapter convention is a separate
# lookup target and is still planned at its declared project location.
assert_eq 1 "$(printf '%s\n' "$RUN_OUT" | grep -cF "$project/CONVENTIONS.md  (adapter aider")" \
  "--path leaves aider's default agent destination out, but keeps the maestro adapter plan"

# The exact-operation plan also reflects per-tool env vars, then --path on top.
home="$(sandbox plan-env)"
run_install "$home" --tool opencode --dry-run
assert_eq 1 "$(printf '%s\n' "$RUN_OUT" | grep -cF "$home/.config/opencode/agents/{slug}.md")" \
  "dry-run plan shows the catalog user destination for opencode"
RUN_OUT="$(HOME="$home" OPENCODE_AGENTS_DIR="$home/from-env" "$INSTALL" --no-interactive \
  --tool opencode --dry-run 2>&1)"
assert_eq 1 "$(printf '%s\n' "$RUN_OUT" | grep -cF "$home/from-env/{slug}.md")" \
  "dry-run plan applies the per-tool env var"
RUN_OUT="$(HOME="$home" OPENCODE_AGENTS_DIR="$home/from-env" "$INSTALL" --no-interactive \
  --tool opencode --path "$home/from-flag" --dry-run 2>&1)"
assert_eq 1 "$(printf '%s\n' "$RUN_OUT" | grep -cF "$home/from-flag/{slug}.md")" \
  "dry-run plan applies --path over the env var"
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep -cF "$home/from-env")" \
  "dry-run plan drops the env destination when --path wins"

# ---------------------------------------------------------------------------
# 3b. CLAUDE_CONFIG_DIR is the config root, not the agents dir (issue #578)
#
# Claude Code replaces ~/.claude with $CLAUDE_CONFIG_DIR, so agents belong in
# $CLAUDE_CONFIG_DIR/agents — matching the default ${HOME}/.claude/agents.
# Before the fix, resolve_dest returned the variable verbatim and agents
# landed in the config root where Claude Code never loads them; detection
# also missed relocated configs entirely.
# ---------------------------------------------------------------------------
home="$(sandbox claude-config-dir)"
cfg="$home/.config/claude-code"
RUN_OUT="$(HOME="$home" CLAUDE_CONFIG_DIR="$cfg" "$INSTALL" --no-interactive --tool claude-code 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "CLAUDE_CONFIG_DIR install exits 0"
assert_eq "$TOTAL_AGENTS" "$(count_md "$cfg/agents")" "CLAUDE_CONFIG_DIR installs agents into \$CLAUDE_CONFIG_DIR/agents"
assert_eq 0 "$(count_md "$cfg")" "CLAUDE_CONFIG_DIR leaves the config root itself empty"

# Trailing slash and a pre-existing /agents suffix both resolve cleanly.
home="$(sandbox claude-config-dir-slash)"
cfg="$home/.config/claude-code/"
RUN_OUT="$(HOME="$home" CLAUDE_CONFIG_DIR="$cfg" "$INSTALL" --no-interactive --tool claude-code 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "trailing-slash CLAUDE_CONFIG_DIR install exits 0"
assert_eq "$TOTAL_AGENTS" "$(count_md "$home/.config/claude-code/agents")" \
  "a trailing slash on CLAUDE_CONFIG_DIR still resolves to .../agents"

home="$(sandbox claude-config-dir-agents)"
cfg="$home/.config/claude-code/agents"
RUN_OUT="$(HOME="$home" CLAUDE_CONFIG_DIR="$cfg" "$INSTALL" --no-interactive --tool claude-code 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "pre-suffixed CLAUDE_CONFIG_DIR install exits 0"
assert_eq "$TOTAL_AGENTS" "$(count_md "$cfg")" \
  "a CLAUDE_CONFIG_DIR already ending in /agents is used verbatim (no double-nesting)"

# ---------------------------------------------------------------------------
# 4. Paths with spaces (regression: word-splitting in the install loop)
# ---------------------------------------------------------------------------
fi
if in_part 3; then
echo ""
echo "paths with spaces"

home="$(sandbox 'spaces')"
dest="$home/My Agents/claude code"
run_install "$home" --tool claude-code --path "$dest"
assert_eq "$TOTAL_AGENTS" "$(count_md "$dest")" "installs into a path containing spaces"
assert_eq 0 "$(find "$home" -maxdepth 1 -name 'My' -o -maxdepth 1 -name 'Agents' | wc -l | tr -d ' ')" \
  "a spaced path is not split into separate directories"

# ---------------------------------------------------------------------------
# 4b. Parallel workers get their arguments intact (PR #755)
#
# --parallel hands the parent's selection state to child workers. It used to do
# so through a command-shaped string expanded unquoted, so a --path or
# --agents-file containing whitespace or glob characters was word-split and
# pathname-expanded on the way in: the workers wrote nothing while the parent
# still reported "Done! Installed 2 tool(s)". The flags now travel as real
# arguments; the file counts below pin that, independently of the exit status.
#
# Two tools are required: a single tool stays on the serial path and never
# reaches the worker spawn.
#
# --jobs 1 is deliberate. Workers are still spawned through the same xargs/sh
# hand-off, so argument propagation — the thing under test — is exercised in
# full; serializing them just keeps a second, unrelated defect out of this case.
# With two workers running concurrently against one shared --path, the parent
# exits non-zero on roughly 3 runs in 5 (measured on macOS, bash 3.2) once the
# workers actually copy anything. See the PR discussion.
# ---------------------------------------------------------------------------
fi
if in_part 4; then
echo ""
echo "parallel workers"

# Two tools that write the same filenames into one shared --path would silently
# overwrite each other (claude-code and copilot both copy the raw source as
# <division>-<slug>.md). The installer must refuse, not clobber. Both tools are
# source tools, which keeps this case cheap in CI.
home="$(sandbox path-collision)"
dest="$home/My [Agents]/dest dir"
run_install "$home" --tool claude-code,copilot --agent "$FIRST_ENG_SLUG" --path "$dest"
assert_eq 1 "$RUN_STATUS" "two tools that write the same filenames into one --path are refused"
assert_eq 1 "$(printf '%s' "$RUN_OUT" | grep -c 'overwrite')" "the refusal explains the collision"
assert_eq 0 "$(count_md "$dest")" "a refused install writes nothing"

# The propagation cases below therefore use a NON-colliding pair: claude-code
# writes <division>-<slug>.md and codex writes <slug>.toml, so BOTH outputs must
# survive in the shared --path — which is a stronger check than one tool's count
# alone (a count of 1 cannot tell "two wrote, one clobbered" from "one wrote").
# codex has no committed output (adapters/ is generated and gitignored), so
# these cases let the installer convert.
home="$(sandbox parallel-serial-control)"
dest="$home/My [Agents]/dest dir"
list="$home/my agents list.txt"
{ echo "# same selection as the parallel case below"; echo "$FIRST_ENG_SLUG"; } > "$list"
run_install "$home" --tool claude-code,codex --agents-file "$list" --path "$dest"
assert_eq 0 "$RUN_STATUS" "serial control: two non-colliding tools, spaced/globbed --path, exits 0"
assert_eq 1 "$(count_md "$dest")" "serial control: claude-code installs exactly the one selected agent"
assert_eq 1 "$(find "$dest" -maxdepth 1 -name '*.toml' -type f 2>/dev/null | wc -l | tr -d ' ')" \
  "serial control: codex's output survives alongside claude-code's"

home="$(sandbox parallel)"
dest="$home/My [Agents]/dest dir"
list="$home/my agents list.txt"
{ echo "# one agent, listed in a file whose own path has spaces"; echo "$FIRST_ENG_SLUG"; } > "$list"
run_install "$home" --tool claude-code,codex --parallel --jobs 1 --agents-file "$list" --path "$dest"
assert_eq 0 "$RUN_STATUS" "--parallel with a spaced/globbed --path exits 0"
assert_eq 1 "$(count_md "$dest")" \
  "--parallel installs exactly the one selected agent (spaced --path + --agents-file)"
assert_eq 1 "$(find "$dest" -maxdepth 1 -name '*.toml' -type f 2>/dev/null | wc -l | tr -d ' ')" \
  "--parallel: codex's output survives alongside claude-code's"

# A --path that starts with '-' is a path, not an option to mkdir/cp/rm: the workers
# used to fail on `mkdir -p -dash` while the parent still said "Done!".
home="$(sandbox dash-path)"; mkdir -p "$home/proj"
run_install_at "$home" "$home/proj" --tool claude-code,codex --parallel --jobs 1 --agent "$FIRST_ENG_SLUG" --path -dash
assert_eq "0 1 1" \
  "$RUN_STATUS $(count_md "$home/proj/-dash") $(find "$home/proj/-dash" -maxdepth 1 -name '*.toml' -type f 2>/dev/null | wc -l | tr -d ' ')" \
  "--parallel with a --path starting with '-' installs both tools into it"
# The same holds for a destination from the environment (resolve_dest).
home="$(sandbox dash-env)"; mkdir -p "$home/proj"
OPENCODE_AGENTS_DIR=-oc run_install_at "$home" "$home/proj" --tool opencode --agent "$FIRST_ENG_SLUG"
assert_eq "0 1" "$RUN_STATUS $(count_md "$home/proj/-oc")" \
  "an OPENCODE_AGENTS_DIR starting with '-' installs into it"

# A failed parallel worker ends the run before the \$HOME/bin wrappers and the "Done!" box.
home="$(sandbox parallel-fail)"; printf 'x\n' > "$home/not-a-dir"
run_install "$home" --tool claude-code,codex --parallel --jobs 1 --agent "$FIRST_ENG_SLUG" --path "$home/not-a-dir"
assert_eq "1 0 0" \
  "$RUN_STATUS $([[ "$RUN_OUT" == *'Done!'* ]] && echo 1 || echo 0) $([[ -e "$home/bin/claude" ]] && echo 1 || echo 0)" \
  "a failed --parallel worker exits 1, prints no Done! and writes no \$HOME/bin wrapper"

# ---------------------------------------------------------------------------
# 5. Selection filters
# ---------------------------------------------------------------------------
fi
if in_part 5; then
echo ""
echo "selection"

home="$(sandbox division)"
dest="$home/dest"
run_install "$home" --tool claude-code --division engineering --path "$dest"
assert_eq "$ENG_AGENTS" "$(count_md "$dest")" "--division installs only that division"

home="$(sandbox agent)"
dest="$home/dest"
run_install "$home" --tool claude-code --agent "$FIRST_ENG_SLUG" --path "$dest"
assert_eq 1 "$(count_md "$dest")" "--agent installs exactly one agent"

home="$(sandbox agents-file)"
dest="$home/dest"
list="$home/agents.txt"
{ echo "# comment line"; echo ""; echo "$FIRST_ENG_SLUG"; } > "$list"
run_install "$home" --tool claude-code --agents-file "$list" --path "$dest"
assert_eq 1 "$(count_md "$dest")" "--agents-file skips comments and blank lines"

home="$(sandbox unknown-tool)"
run_install "$home" --tool definitely-not-a-tool
[[ "$RUN_STATUS" -ne 0 ]] && pass "unknown --tool exits non-zero" \
  || fail "unknown --tool exits non-zero" "exited 0"

# ---------------------------------------------------------------------------
# 6. --link is refused (an installation never points into the repo); idempotency
# ---------------------------------------------------------------------------
echo ""
echo "link refused + repeat runs"

home="$(sandbox link)"
dest="$home/dest"
run_install "$home" --tool claude-code --link --division engineering --path "$dest"
assert_eq 2 "$RUN_STATUS" "--link is refused with exit 2"
assert_eq 1 "$(grep -q -- '--link was removed' <<< "$RUN_OUT" && echo 1 || echo 0)" \
  "--link refusal says why and what to run instead"
assert_eq 0 "$(find "$home" -mindepth 1 | wc -l | tr -d ' ')" "--link refusal writes nothing"

home="$(sandbox bogus)"
run_install "$home" --bogus
assert_eq 2 "$RUN_STATUS" "an unknown option exits 2 (usage)"
assert_eq 1 "$(grep -q "Unknown option: --bogus" <<< "$RUN_OUT" && echo 1 || echo 0)" "an unknown option is named"
assert_eq 0 "$(find "$home" -mindepth 1 | wc -l | tr -d ' ')" "an unknown option writes nothing"

home="$(sandbox idempotent)"
dest="$home/dest"
run_install "$home" --tool claude-code --division engineering --path "$dest"
first=$(count_md "$dest")
run_install "$home" --tool claude-code --division engineering --path "$dest"
assert_eq "$first" "$(count_md "$dest")" "re-running installs the same set, not duplicates"

# ---------------------------------------------------------------------------
# 7. Skills ship as whole directories
#
# A skill is a directory (SKILL.md plus scripts/, references/, ...), not one
# file. The fixture repo mirrors this checkout through symlinks but swaps in
# its own skills/ (the real /maestro plus a fixture), so no case writes into
# the repo. install.sh derives REPO_ROOT from its own (logical) path, so it
# runs against the mirror. Directories are copied, not linked: `find` does not
# descend into a symlinked starting point, so linked divisions read as empty.
# ---------------------------------------------------------------------------
fi
if in_part 3; then
echo ""
echo "skills"

FIXTURE_REPO="$SANDBOX_ROOT/fixture-repo"
mkdir -p "$FIXTURE_REPO/skills/fixture-skill/scripts" "$FIXTURE_REPO/skills/fixture-skill/references"
for _e in "$REPO_ROOT"/* "$REPO_ROOT"/.[!.]*; do
  [[ "$(basename "$_e")" == skills || "$(basename "$_e")" == .git ]] && continue
  if [[ -d "$_e" ]]; then cp -R "$_e" "$FIXTURE_REPO/"; else ln -s "$_e" "$FIXTURE_REPO/$(basename "$_e")"; fi
done
ln -s "$REPO_ROOT/skills/maestro" "$FIXTURE_REPO/skills/maestro"
printf -- '---\nname: fixture-skill\ndescription: test fixture\n---\nbody\n' > "$FIXTURE_REPO/skills/fixture-skill/SKILL.md"
printf '#!/bin/sh\necho x\n' > "$FIXTURE_REPO/skills/fixture-skill/scripts/x"
chmod +x "$FIXTURE_REPO/skills/fixture-skill/scripts/x"
printf 'y\n' > "$FIXTURE_REPO/skills/fixture-skill/references/y.md"
# build junk a skill's own tests and scripts leave behind; it must not ship
mkdir -p "$FIXTURE_REPO/skills/fixture-skill/scripts/__pycache__" "$FIXTURE_REPO/skills/fixture-skill/.pytest_cache"
printf 'b' > "$FIXTURE_REPO/skills/fixture-skill/scripts/__pycache__/x.cpython-312.pyc"
printf 'b' > "$FIXTURE_REPO/skills/fixture-skill/references/stray.pyc"
printf 'b' > "$FIXTURE_REPO/skills/fixture-skill/.DS_Store"

# run_fixture_install <home> [args...] — like run_install, against the fixture repo.
run_fixture_install() {
  local home="$1"; shift
  RUN_OUT="$(HOME="$home" "$FIXTURE_REPO/scripts/install.sh" --no-interactive --tool claude-code "$@" 2>&1)"
  RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}

home="$(sandbox skill-tree)"
sk="$home/.claude/skills"
run_fixture_install "$home"
assert_eq 0 "$RUN_STATUS" "fixture repo install exits 0"
assert_eq "SKILL.md references/y.md scripts/x" \
  "$(cd "$sk/fixture-skill" 2>/dev/null && find . -type f | sed 's|^\./||' | LC_ALL=C sort | xargs)" \
  "a skill ships its whole tree, not only SKILL.md"
assert_eq "" "$(find "$sk/fixture-skill" \( -name __pycache__ -o -name '*.pyc' -o -name .pytest_cache -o -name .DS_Store \) | xargs)" \
  "a skill ships without __pycache__, .pyc or other build junk"
assert_eq 1 "$([[ -x "$sk/fixture-skill/scripts/x" ]] && echo 1 || echo 0)" "skill scripts keep the execute bit"
assert_eq 1 "$(cmp -s "$REPO_ROOT/skills/maestro/SKILL.md" "$sk/maestro/SKILL.md" && echo 1 || echo 0)" \
  "/maestro is still installed as before"

mkdir -p "$sk/user-own"; printf 'mine\n' > "$sk/user-own/SKILL.md"
printf 'stale\n' > "$sk/fixture-skill/old.md"
run_fixture_install "$home"
assert_eq 0 "$([[ -e "$sk/fixture-skill/old.md" ]] && echo 1 || echo 0)" "a reinstall leaves no orphan file inside the skill"
assert_eq 1 "$([[ -f "$sk/user-own/SKILL.md" ]] && echo 1 || echo 0)" "a reinstall never touches other skills"

# A user's own skill that happens to share a slug with ours was not installed by
# us: the installer refuses it loudly instead of deleting it.
home="$(sandbox skill-homonym)"
sk="$home/.claude/skills"
mkdir -p "$sk/fixture-skill"; printf 'mine\n' > "$sk/fixture-skill/SKILL.md"
run_fixture_install "$home"
assert_eq 1 "$([[ "$(cat "$sk/fixture-skill/SKILL.md" 2>/dev/null)" == mine && "$RUN_OUT" == *fixture-skill*"not installed by NeoGoAgents"* ]] && echo 1 || echo 0)" \
  "a user's skill with the same slug is never deleted; the installer refuses and says why"
# An unlisted copy identical to ours (an install from before the manifest) is
# adopted: replaced and listed, so later reinstalls own it.
home="$(sandbox skill-legacy)"
sk="$home/.claude/skills"
mkdir -p "$sk"; cp -R "$FIXTURE_REPO/skills/fixture-skill" "$sk/fixture-skill"
run_fixture_install "$home"
assert_eq 1 "$(grep -qxF fixture-skill "$sk/.neogo-agents-skills" 2>/dev/null && echo 1 || echo 0)" \
  "an unlisted skill identical to ours is adopted into the manifest"

# A refusal is never silent: the run ends with a summary naming the skill and
# what to do, and exits 3 so automation notices.
home="$(sandbox skill-refusal-exit)"
sk="$home/.claude/skills"
mkdir -p "$sk/fixture-skill"; printf 'mine\n' > "$sk/fixture-skill/SKILL.md"
run_fixture_install "$home"
assert_eq 3 "$RUN_STATUS" "a refused skill makes the install exit 3"
assert_eq 1 "$([[ "$RUN_OUT" == *"1 skill(s) refused: fixture-skill"* ]] && echo 1 || echo 0)" \
  "a refused skill is listed in the end-of-run summary"
# The same refusal in a --parallel worker still exits 3 (not 1): the parent passes it on.
home="$(sandbox skill-refusal-parallel)"
sk="$home/.claude/skills"
mkdir -p "$sk/fixture-skill"; printf 'mine\n' > "$sk/fixture-skill/SKILL.md"
RUN_OUT="$(HOME="$home" "$FIXTURE_REPO/scripts/install.sh" --no-interactive --tool claude-code,opencode --parallel 2>&1)"; RUN_STATUS=$?
assert_eq 3 "$RUN_STATUS" "a skill refused in a --parallel worker makes the install exit 3"

# A previous install has no build junk (the copy drops it) while the source tree
# may have it (the skill's own tests ran): the comparison ignores junk too.
home="$(sandbox skill-legacy-junk)"
sk="$home/.claude/skills"
mkdir -p "$sk"; cp -R "$FIXTURE_REPO/skills/fixture-skill" "$sk/fixture-skill"
rm -rf "$sk/fixture-skill/scripts/__pycache__" "$sk/fixture-skill/.pytest_cache" \
  "$sk/fixture-skill/references/stray.pyc" "$sk/fixture-skill/.DS_Store"
run_fixture_install "$home"
assert_eq 1 "$(grep -qxF fixture-skill "$sk/.neogo-agents-skills" 2>/dev/null && echo 1 || echo 0)" \
  "build junk in the source does not block adopting an identical earlier install"

# A manifest path that is a directory gets a clear message, not a bash error.
home="$(sandbox skill-manifest-dir)"
sk="$home/.claude/skills"
mkdir -p "$sk/.neogo-agents-skills"
run_fixture_install "$home"
assert_eq 1 "$([[ "$RUN_STATUS" -ne 0 && "$RUN_OUT" == *".neogo-agents-skills is a directory"* && "$RUN_OUT" != *"Is a directory"* ]] && echo 1 || echo 0)" \
  "a manifest that is a directory fails with a clear message"

# A skill an older NeoGoAgents installed (before the manifest) holds a PUBLISHED
# version of ours, not the current one. With the repo's git history at hand, a
# byte-identical match to any published version is adopted and replaced; without
# history (tarball install), it is refused as before.
mkdir -p "$FIXTURE_REPO/skills/hist-skill"
printf -- '---\nname: hist-skill\ndescription: test fixture\n---\nv1\n' > "$FIXTURE_REPO/skills/hist-skill/SKILL.md"
OLD_HIST="$SANDBOX_ROOT/hist-skill-v1"
rm -rf "$OLD_HIST"; cp -R "$FIXTURE_REPO/skills/hist-skill" "$OLD_HIST"
mkdir -p "$OLD_HIST/__pycache__"; printf 'b' > "$OLD_HIST/__pycache__/x.pyc"   # junk left in the old install
printf -- '---\nname: hist-skill\ndescription: test fixture\n---\nv2\n' > "$SANDBOX_ROOT/hist-v2.md"

home="$(sandbox skill-history-no-git)"
sk="$home/.claude/skills"
mkdir -p "$sk"; cp -R "$OLD_HIST" "$sk/hist-skill"
cp "$SANDBOX_ROOT/hist-v2.md" "$FIXTURE_REPO/skills/hist-skill/SKILL.md"
run_fixture_install "$home"
assert_eq 1 "$([[ "$RUN_STATUS" -ne 0 && "$(sed -n 5p "$sk/hist-skill/SKILL.md")" == v1 ]] && echo 1 || echo 0)" \
  "without the repo's git history an older published version is refused"

# fixture_git — git on the fixture repo, never reading the caller's git config.
fixture_git() {
  HOME="$SANDBOX_ROOT" GIT_CONFIG_NOSYSTEM=1 git -C "$FIXTURE_REPO" \
    -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false "$@" >/dev/null
}
cp "$OLD_HIST/SKILL.md" "$FIXTURE_REPO/skills/hist-skill/SKILL.md"
fixture_git init -q
fixture_git add skills/hist-skill
fixture_git commit -q -m v1
cp "$SANDBOX_ROOT/hist-v2.md" "$FIXTURE_REPO/skills/hist-skill/SKILL.md"
fixture_git commit -q -am v2

home="$(sandbox skill-history)"
sk="$home/.claude/skills"
mkdir -p "$sk"; cp -R "$OLD_HIST" "$sk/hist-skill"
mkdir -p "$sk/fixture-skill"; printf 'mine\n' > "$sk/fixture-skill/SKILL.md"   # never published
run_fixture_install "$home"
assert_eq 1 "$([[ "$(sed -n 5p "$sk/hist-skill/SKILL.md")" == v2 ]] && grep -qxF hist-skill "$sk/.neogo-agents-skills" && echo 1 || echo 0)" \
  "an older published version of our skill is adopted and replaced"
assert_eq 1 "$([[ "$RUN_STATUS" -eq 3 && "$(cat "$sk/fixture-skill/SKILL.md")" == mine ]] && echo 1 || echo 0)" \
  "with git history at hand, a skill matching no published version is still refused"
# A symlink the user put inside an otherwise published install is theirs: it makes the
# dir match no published version, so the skill is refused and the link kept.
home="$(sandbox skill-history-symlink)"
sk="$home/.claude/skills"
mkdir -p "$sk"; cp -R "$OLD_HIST" "$sk/hist-skill"
ln -s "$SANDBOX_ROOT/hist-v2.md" "$sk/hist-skill/my-notes.md"
run_fixture_install "$home"
assert_eq 1 "$([[ "$RUN_STATUS" -eq 3 && -L "$sk/hist-skill/my-notes.md" && "$(sed -n 5p "$sk/hist-skill/SKILL.md")" == v1 ]] && echo 1 || echo 0)" \
  "a user's symlink inside a published skill blocks the adoption and survives (exit 3)"
rm -rf "$FIXTURE_REPO/.git" "$FIXTURE_REPO/skills/hist-skill"

# A skill may name its owning agent (metadata: { agent: <slug> }); a selective
# install then ships it with that agent instead of an agent named like the skill.
mkdir -p "$FIXTURE_REPO/skills/owned-skill"
printf -- '---\nname: owned-skill\ndescription: test fixture\nmetadata: { agent: short-video-editing-coach }\n---\nbody\n' \
  > "$FIXTURE_REPO/skills/owned-skill/SKILL.md"
home="$(sandbox skill-owner)"
run_fixture_install "$home" --agent short-video-editing-coach
assert_eq 1 "$([[ -f "$home/.claude/skills/owned-skill/SKILL.md" ]] && echo 1 || echo 0)" \
  "a skill installs with the agent its metadata names"
home="$(sandbox skill-owner-unselected)"
run_fixture_install "$home" --agent "$FIRST_ENG_SLUG"
assert_eq 0 "$([[ -e "$home/.claude/skills/owned-skill" ]] && echo 1 || echo 0)" \
  "a skill is skipped when its owning agent is not selected"

# A skill whose release.conf pins no Release (empty url) is refused whole, loudly.
mkdir -p "$FIXTURE_REPO/skills/unpinned-skill"
printf -- '---\nname: unpinned-skill\ndescription: test fixture\nmetadata: { agent: quant-trader }\n---\nbody\n' \
  > "$FIXTURE_REPO/skills/unpinned-skill/SKILL.md"
printf 'binary=tool\nurl=\n' > "$FIXTURE_REPO/skills/unpinned-skill/release.conf"
home="$(sandbox unpinned)"
run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ "$RUN_OUT" == *"unpinned-skill"*"release"* && ! -e "$home/.claude/skills/unpinned-skill" ]] && echo 1 || echo 0)" \
  "a skill with no pinned Release is tried with its owning agent and refused whole"
# A reinstall whose binary step fails keeps the version installed before, and says so (exit 3).
home="$(sandbox unpinned-upgrade)"
sk="$home/.claude/skills"
mkdir -p "$sk/unpinned-skill"; printf 'previous\n' > "$sk/unpinned-skill/SKILL.md"
printf 'unpinned-skill\n' > "$sk/.neogo-agents-skills"
run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ "$RUN_STATUS" -eq 3 && "$(cat "$sk/unpinned-skill/SKILL.md" 2>/dev/null)" == previous \
  && "$RUN_OUT" == *"skill(s) refused: unpinned-skill (binary)"* && -z "$(find "$sk" -maxdepth 1 -name '.*.new')" ]] && echo 1 || echo 0)" \
  "a failed binary step keeps the previous install, leaves no staging dir and exits 3"

# A skill with release.conf gets ONE prebuilt binary, the platform's, fetched
# from the pinned Release and checked against the skill's SHA256SUMS. The
# "Release" here is a local directory served over file://, so no network.
REL="$SANDBOX_ROOT/release"
mkdir -p "$REL" "$FIXTURE_REPO/skills/bin-skill"
for _p in linux-amd64 linux-arm64 darwin-amd64 darwin-arm64 windows-amd64.exe windows-arm64.exe; do
  printf '#!/bin/sh\necho %s\n' "$_p" > "$REL/tool-$_p"
done
printf -- '---\nname: bin-skill\ndescription: test fixture\nmetadata: { agent: quant-trader }\n---\nbody\n' \
  > "$FIXTURE_REPO/skills/bin-skill/SKILL.md"
printf 'binary=tool\nurl=file://%s\n' "$REL" > "$FIXTURE_REPO/skills/bin-skill/release.conf"
(cd "$REL" && sha256sum tool-* > "$FIXTURE_REPO/skills/bin-skill/SHA256SUMS")

home="$(sandbox bin-ok)"
AGENCY_PLATFORM=linux-arm64 run_fixture_install "$home" --agent quant-trader
_b="$home/.claude/skills/bin-skill/bin/tool"
assert_eq "linux-arm64" "$([[ -x "$_b" ]] && "$_b")" "release.conf installs the platform's binary, executable, at bin/<binary>"
assert_eq 1 "$(ls "$home/.claude/skills/bin-skill/bin" | wc -l | tr -d ' ')" "only one binary is installed"
home="$(sandbox bin-windows)"
AGENCY_PLATFORM=windows-amd64 run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ -f "$home/.claude/skills/bin-skill/bin/tool.exe" ]] && echo 1 || echo 0)" "windows gets bin/<binary>.exe"

printf 'x' >> "$REL/tool-linux-amd64"   # the asset no longer matches SHA256SUMS
home="$(sandbox bin-tampered)"
AGENCY_PLATFORM=linux-amd64 run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ ! -e "$home/.claude/skills/bin-skill" && "$RUN_OUT" == *checksum* ]] && echo 1 || echo 0)" \
  "a tampered binary refuses the whole skill and says checksum"
home="$(sandbox bin-unknown-platform)"
AGENCY_PLATFORM=plan9-mips run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ ! -e "$home/.claude/skills/bin-skill" && "$RUN_OUT" == *"linux-amd64"*"windows-arm64"* ]] && echo 1 || echo 0)" \
  "an unsupported platform refuses the skill and lists the supported ones"
rm -f "$REL/tool-darwin-arm64"            # unreachable asset, as with no network
home="$(sandbox bin-missing)"
AGENCY_PLATFORM=darwin-arm64 run_fixture_install "$home" --agent quant-trader
assert_eq 1 "$([[ ! -e "$home/.claude/skills/bin-skill" && "$RUN_OUT" == *download* ]] && echo 1 || echo 0)" \
  "an asset that cannot be downloaded refuses the skill"

# ---------------------------------------------------------------------------
# 8. OpenCode capacity warning is version-aware
#
# #27988 was a silent scan abort on early OpenCode builds (reported on v1.15.3),
# not a hard 119-agent cap. v2.2.7 started logging skipped agent files, and
# v2.4.0 fixed frontmatter repair that skipped agents. The installer must warn
# only for versions that still drop agents silently. A fake `opencode --version`
# on PATH keeps these cases offline and deterministic.
# ---------------------------------------------------------------------------
fi
if in_part 5; then
echo ""
echo "opencode version-aware cap warning"

run_install_oc_version() {
  local home="$1" version="$2"; shift 2
  local bindir="$SANDBOX_ROOT/fake-bin-${version//./_}"
  mkdir -p "$bindir"
  if [[ "$version" == "unknown" ]]; then
    printf '#!/bin/sh\nprintf "opencode development build\\n"\n' > "$bindir/opencode"
  else
    printf '#!/bin/sh\n[ "$1" = "--version" ] && printf "opencode v%%s\\n" "%s"\n' "$version" > "$bindir/opencode"
  fi
  chmod +x "$bindir/opencode"
  RUN_OUT="$(HOME="$home" PATH="$bindir:$PATH" "$INSTALL" --no-interactive --dry-run --tool opencode "$@" 2>&1)"
  RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}

fi
# warned — 1 when the last dry-run emitted the #27988 warning.
warned() { [[ "$RUN_OUT" == *"#27988"* ]] && echo 1 || echo 0; }
if in_part 5; then

home="$(sandbox oc-bug-report-version)"
run_install_oc_version "$home" "1.15.3"
assert_eq 1 "$(warned)" "OpenCode 1.15.3 (version in #27988) gets the cap warning"

home="$(sandbox oc-last-affected)"
run_install_oc_version "$home" "2.2.6"
assert_eq 1 "$(warned)" "OpenCode 2.2.6 still gets the cap warning"

home="$(sandbox oc-first-fixed)"
run_install_oc_version "$home" "2.2.7"
assert_eq 0 "$(warned)" "OpenCode 2.2.7 no longer gets the silent-drop warning"

home="$(sandbox oc-installed)"
run_install_oc_version "$home" "2.3.2"
assert_eq 0 "$(warned)" "OpenCode 2.3.2 (measured 283/283 registered) gets no cap warning"

home="$(sandbox oc-future)"
run_install_oc_version "$home" "2.4.1"
assert_eq 0 "$(warned)" "future OpenCode versions get no cap warning"

home="$(sandbox oc-unknown)"
run_install_oc_version "$home" "unknown"
assert_eq 1 "$(warned)" "an unparseable OpenCode version keeps the conservative warning"

home="$(sandbox oc-small-selection)"
run_install_oc_version "$home" "1.15.3" --division testing
assert_eq 0 "$(warned)" "an affected version with a small selection is not warned"

# OPENCODE_BIN overrides which binary is probed (handy when an old V1 binary
# shadows the V2 one earlier in PATH).
home="$(sandbox oc-bin-override)"
affected_bin="$SANDBOX_ROOT/fake-bin-override"
fixed_bin="$SANDBOX_ROOT/fixed-opencode"
mkdir -p "$affected_bin" "$fixed_bin"
printf '#!/bin/sh\n[ "$1" = "--version" ] && printf "opencode v1.15.3\\n"\n' > "$affected_bin/opencode"
printf '#!/bin/sh\n[ "$1" = "--version" ] && printf "opencode v2.3.2\\n"\n' > "$fixed_bin/opencode"
chmod +x "$affected_bin/opencode" "$fixed_bin/opencode"
RUN_OUT="$(HOME="$home" PATH="$affected_bin:$PATH" OPENCODE_BIN="$fixed_bin/opencode" \
  "$INSTALL" --no-interactive --dry-run --tool opencode 2>&1)"
RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq 0 "$(warned)" "OPENCODE_BIN probes the chosen binary, not the first one on PATH"

# ---------------------------------------------------------------------------
# 9. Maestro lookup sync is fused into install_tool (T4)
# ---------------------------------------------------------------------------
fi
echo ""
echo "maestro lookup sync (per tool/scope)"

# snapshot_tree <dir> — sha256 + size + mode + mtime_ns for every regular file.
# Python is invoked through uvx only; no bare interpreter dependency.
snapshot_tree() {
  uvx python - "$1" <<'PY'
import hashlib, stat, sys
from pathlib import Path
root = Path(sys.argv[1]).resolve()
if not root.exists():
    sys.exit(0)
for path in sorted(root.rglob("*")):
    if path.is_file() and not path.is_symlink():
        st = path.stat()
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        print("%s\t%s\t%s\t%s\t%s" % (
            path.relative_to(root).as_posix(), digest, st.st_size,
            oct(stat.S_IMODE(st.st_mode)), st.st_mtime_ns))
PY
}

# snapshot_sources <dir> — like snapshot_tree, but without adapters/ and .git/.
# adapters/ is generated output the installer refreshes on purpose; .git/ changes
# whenever another process touches a worktree or the index. The contract this guards
# is "no tracked source file changes".
snapshot_sources() {
  snapshot_tree "$1" | awk -F '\t' '$1 !~ /^(adapters|\.git)\//'
}

# changed_paths <before> <after> — relative paths whose sha256/size/mode/mtime
# differ, were added, or were removed.
changed_paths() {
  uvx python - "$1" "$2" <<'PY'
import sys
from pathlib import Path
def load(name):
    result = {}
    path = Path(name)
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            rel, _, rest = line.partition("\t")
            result[rel] = rest
    return result
before, after = load(sys.argv[1]), load(sys.argv[2])
for rel in sorted(set(before) | set(after)):
    if before.get(rel) != after.get(rel):
        print(rel)
PY
}

if in_part 5; then
# Case 4: --dry-run prints the exact operation set and writes nothing.
home="$(sandbox maestro-dry)"
project="$(sandbox maestro-dry-pwd)"
snapshot_sources "$REPO_ROOT" > "$SANDBOX_ROOT/maestro-dry-repo.before"
run_install_at "$home" "$project" --tool opencode --scope user --dry-run
assert_eq 0 "$RUN_STATUS" "maestro --dry-run exits 0"
for expected in \
  "$home/.config/opencode/AGENTS.md  (rule opencode;" \
  "$home/.config/opencode/plugin/neogo-maestro-lookup.js  (adapter opencode" \
  "$home/.config/opencode/plugin/neogo-maestro-lookup-index.mjs  (resource"
do
  case "$RUN_OUT" in
    *"$expected"*) pass "dry-run plans $expected" ;;
    *) fail "dry-run plans $expected" "missing plan line" ;;
  esac
done
for planned in \
  "resource neogo-maestro-lookup-intercept.mjs" \
  "resource neogo-maestro-lookup-decide.mjs" \
  "resource neogo-maestro-lookup-agent-lookup.py" \
  "resource neogo-maestro-lookup.rule.md" \
  "resource neogo-maestro-lookup-agents.index.json"
do
  case "$RUN_OUT" in
    *"$planned"*) pass "dry-run plans $planned" ;;
    *) fail "dry-run plans $planned" "missing companion plan line" ;;
  esac
done
assert_eq 0 "$(find "$home" -type f | wc -l | tr -d ' ')" "maestro --dry-run writes nothing under HOME"
assert_eq 0 "$(find "$project" -type f | wc -l | tr -d ' ')" "maestro --dry-run writes nothing under PWD"
snapshot_sources "$REPO_ROOT" > "$SANDBOX_ROOT/maestro-dry-repo.after"
assert_eq 0 "$(diff "$SANDBOX_ROOT/maestro-dry-repo.before" \
  "$SANDBOX_ROOT/maestro-dry-repo.after" | wc -l | tr -d ' ')" \
  "maestro --dry-run leaves the source tree (outside adapters/) identical"

# Case 2: --tool opencode --scope user writes only the OpenCode pair.
home="$(sandbox maestro-opencode-user)"
project="$(sandbox maestro-opencode-user-pwd)"
snapshot_sources "$REPO_ROOT" > "$SANDBOX_ROOT/maestro-opencode-repo.before"
snapshot_tree "$home" > "$SANDBOX_ROOT/maestro-opencode-home.before"
# Delete any --convert-only output so this case proves install converts on its own, outside the repo.
rm -rf "$REPO_ROOT/adapters/opencode/agents" "$REPO_ROOT/adapters/opencode/.convert-stamp"
run_install_at "$home" "$project" --tool opencode --scope user
assert_eq 0 "$RUN_STATUS" "--tool opencode --scope user exits 0"
snapshot_sources "$REPO_ROOT" > "$SANDBOX_ROOT/maestro-opencode-repo.after"
snapshot_tree "$home" > "$SANDBOX_ROOT/maestro-opencode-home.after"
assert_eq 0 "$(diff "$SANDBOX_ROOT/maestro-opencode-repo.before" \
  "$SANDBOX_ROOT/maestro-opencode-repo.after" | wc -l | tr -d ' ')" \
  "opencode install leaves the source tree (outside adapters/) identical"
changed_paths "$SANDBOX_ROOT/maestro-opencode-home.before" \
  "$SANDBOX_ROOT/maestro-opencode-home.after" > "$SANDBOX_ROOT/maestro-opencode-home.changed"
foreign=$(grep -vE '^(\.config/opencode/|bin/(neogo-artifacts|opencode|\.neogo-agents-bin)$)' "$SANDBOX_ROOT/maestro-opencode-home.changed" || true)
assert_eq "" "$foreign" "opencode install writes no file outside ~/.config/opencode (and its $HOME/bin launcher + wrapper)"
for expected in \
  ".config/opencode/AGENTS.md" \
  ".config/opencode/plugin/neogo-maestro-lookup.js" \
  ".config/opencode/plugin/neogo-maestro-lookup-index.mjs" \
  ".config/opencode/plugin/neogo-maestro-lookup-intercept.mjs" \
  ".config/opencode/plugin/neogo-maestro-lookup-decide.mjs" \
  ".config/opencode/plugin/neogo-maestro-lookup-agent-lookup.py" \
  ".config/opencode/plugin/neogo-maestro-lookup-agents.index.json" \
  ".config/opencode/plugin/neogo-maestro-lookup.rule.md"
do
  [[ -f "$home/$expected" ]] && pass "opencode install wrote $expected" \
    || fail "opencode install wrote $expected" "missing"
done
assert_eq "1 0 0" "$([[ -f "$home/.config/opencode/agents/maestro.md" ]] && echo 1 || echo 0) $([[ -e "$REPO_ROOT/adapters/opencode/agents" ]] && echo 1 || echo 0) $([[ -e "$REPO_ROOT/adapters/opencode/.convert-stamp" ]] && echo 1 || echo 0)" \
  "opencode install converts on demand into a scratch dir: agents installed, nothing written to adapters/"
assert_eq 0 "$(find "$project" -type f | wc -l | tr -d ' ')" \
  "opencode user install writes nothing under PWD"
# Installed companions must be self-contained: no checkout path, no home
# directory path (relative leak reported by QA), no absolute specifier.
assert_eq "ok" "$(uvx python - "$home/.config/opencode/plugin" "$REPO_ROOT" <<'PY'
import re, sys
from pathlib import Path
plugin, root = Path(sys.argv[1]), Path(sys.argv[2]).resolve()
bad = []
patterns = [str(root), root.as_posix(), str(Path.home()), Path.home().as_posix()]
for p in sorted(plugin.glob("neogo-maestro-lookup*")):
    text = p.read_text(encoding="utf-8", errors="replace")
    for pat in patterns:
        if pat and pat in text:
            bad.append(f"{p.name}:contains:{pat}")
    for quoted in re.findall(r'["\']((?:file://)?/[^"\'\n]+)["\']', text):
        raw = quoted[len("file://"):] if quoted.startswith("file://") else quoted
        if raw.startswith("/"):
            bad.append(f"{p.name}:abs:{quoted}")
print("ok" if not bad else "FAIL\n" + "\n".join(bad))
PY
)" "installed companions have no checkout/home leak or absolute specifier"

# Import the installed plugin with cwd outside the checkout.
import_out="$SANDBOX_ROOT/maestro-opencode-import.txt"
if (cd /tmp && node --input-type=module -e \
  "const m = await import('file://$home/.config/opencode/plugin/neogo-maestro-lookup.js'); console.log(m.default?.id ?? 'no-id')" \
  > "$import_out" 2>&1); then
  assert_eq "neogo-maestro-agent-lookup" "$(tail -n1 "$import_out")" \
    "installed plugin imports from cwd outside checkout"
else
  fail "installed plugin imports from cwd outside checkout" "$(tail -n5 "$import_out")"
fi

# Moved/reinstalled checkout: install from a copy at another path and check
# that the installed plugin is still importable and leaks no path.
moved_repo="$SANDBOX_ROOT/moved-repo"
cp -a "$REPO_ROOT" "$moved_repo"
home2="$(sandbox maestro-moved-reinstall-home)"
project2="$(sandbox maestro-moved-reinstall-pwd)"
mkdir -p "$project2"
RUN_OUT="$(cd "$project2" && HOME="$home2" "$moved_repo/scripts/install.sh" --no-interactive --tool opencode --scope user 2>&1)"
RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq 0 "$RUN_STATUS" "reinstall from moved checkout exits 0"
assert_eq "ok" "$(uvx python - "$home2/.config/opencode/plugin" "$moved_repo" <<'PY'
import re, sys
from pathlib import Path
plugin, root = Path(sys.argv[1]), Path(sys.argv[2]).resolve()
patterns = [str(root), root.as_posix(), str(Path.home()), Path.home().as_posix()]
for p in sorted(plugin.glob("neogo-maestro-lookup*")):
    text = p.read_text(encoding="utf-8", errors="replace")
    if any(pat and pat in text for pat in patterns):
        print('FAIL')
        raise SystemExit
    if any(q.startswith('/') or q.startswith('file:///') for q in re.findall(r'["\']((?:file://)?/[^"\'\n]+)["\']', text)):
        print('FAIL')
        raise SystemExit
print('ok')
PY
)" "moved-checkout reinstall has no checkout/home leak"
moved_import="$SANDBOX_ROOT/maestro-opencode-moved-import.txt"
if (cd /tmp && node --input-type=module -e \
  "const m = await import('file://$home2/.config/opencode/plugin/neogo-maestro-lookup.js'); console.log(m.default?.id ?? 'no-id')" \
  > "$moved_import" 2>&1); then
  assert_eq "neogo-maestro-agent-lookup" "$(tail -n1 "$moved_import")" \
    "moved-checkout reinstall imports from cwd outside checkout"
else
  fail "moved-checkout reinstall imports from cwd outside checkout" "$(tail -n5 "$moved_import")"
fi
# The originally installed plugin (from the current checkout) must also stay
# importable after another install exists — proves independence from the checkout.
orig_import_after="$SANDBOX_ROOT/maestro-opencode-orig-after-moved.txt"
if (cd /tmp && node --input-type=module -e \
  "const m = await import('file://$home/.config/opencode/plugin/neogo-maestro-lookup.js'); console.log(m.default?.id ?? 'no-id')" \
  > "$orig_import_after" 2>&1); then
  assert_eq "neogo-maestro-agent-lookup" "$(tail -n1 "$orig_import_after")" \
    "original installed plugin still imports after moved reinstall"
else
  fail "original installed plugin still imports after moved reinstall" "$(tail -n5 "$orig_import_after")"
fi

# Case 3: default scope selects 13 user/12 project tools and the maestro sync
# follows the same scope. Out-of-scope tools warn and write nothing.
home="$(sandbox maestro-scope-user)"
project="$(sandbox maestro-scope-user-pwd)"
run_install_at "$home" "$project" --dry-run
assert_eq 13 "$(printf '%s\n' "$RUN_OUT" | grep -c '^    - ')" \
  "user scope selects exactly 13 tools (maestro included)"
# Lookup operations only: rule/import lines plus every op whose destination is a user-scope lookup
# target of adapters/maestro-adapters.json. A label cannot tell: an artifacts registration that
# shares the lookup's file (settings.json, config.toml) is written in that same op, labelled artifacts,
# while one in a file of its own is no lookup op.
lk_targets="$(sed -n 's|.*"target": "~/\(.*\)".*|\1|p' "$REPO_ROOT/adapters/maestro-adapters.json")"
assert_eq 12 "$(printf '%s\n' "$RUN_OUT" | grep -E '^      -> .*  \((rule |import |adapter )' | H="$home" A="$lk_targets" awk '
  BEGIN { n = split(ENVIRON["A"], t, "\n"); for (i = 1; i <= n; i++) lk[ENVIRON["H"] "/" t[i]] = 1 }
  / \((rule|import) / || ($2 in lk) { c++ } END { print c + 0 }')" \
  "user dry-run plans maestro rule/import/adapter sync operations for tools with targets"
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep '^      -> .*  (adapter [a-z-]* artifacts ' | grep -vc "^      -> $home/")" \
  "user dry-run plans every artifacts registration in HOME"
# The installer is public: its output (dry-run plan included) is English only.
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep -ciE '\b(regra|recurso|registro|acrescentar|substituir|operacoes|escritas|aplicando|pendente|resumo|inalterado|remover|copiar)\b')" \
  "the all-tools dry-run output has no Portuguese"
home="$(sandbox maestro-scope-project)"
project="$(sandbox maestro-scope-project-pwd)"
run_install_at "$home" "$project" --scope project --dry-run
assert_eq 12 "$(printf '%s\n' "$RUN_OUT" | grep -c '^    - ')" \
  "project scope selects exactly 12 tools"
assert_eq 1 "$(printf '%s\n' "$RUN_OUT" | grep -c '^      -> .*  (adapter copilot lookup ')" \
  "project dry-run plans the copilot adapter only"
assert_eq 0 "$(printf '%s\n' "$RUN_OUT" | grep '^      -> .*  (adapter [a-z-]* artifacts ' | grep -vc "^      -> $home/")" \
  "project dry-run plans every artifacts registration in HOME (always user scope)"
# A tool whose adapter lives in the other scope is reported, never written.
home="$(sandbox maestro-other-scope)"
project="$(sandbox maestro-other-scope-pwd)"
run_install_at "$home" "$project" --tool opencode --scope project
assert_eq 0 "$(find "$project" -type f -name 'neogo-maestro-lookup*' | wc -l | tr -d ' ')" \
  "opencode project scope writes no maestro lookup registration into the project directory"
case "$RUN_OUT" in
  *"adapter opencode: target is in scope user"*) pass "opencode project scope reports the adapter scope mismatch" ;;
  *) fail "opencode project scope reports the adapter scope mismatch" "missing PENDING line" ;;
esac

# registered_command <claude|codex> <install-dir> — the command the repo block
# registers, with the placeholder resolved to the installed copy.
registered_command() {
  uvx python - "$REPO_ROOT/hooks/$1/registration.block" "$2" <<'PY'
import json, sys, tomllib
text = open(sys.argv[1]).read()
if sys.argv[1].endswith("claude/registration.block"):
    command = json.loads("{" + text + "}")["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
else:
    command = tomllib.loads(text)["hooks"]["PreToolUse"][0]["hooks"][0]["command"]
print(command.replace("@NEOGO_INSTALL_DIR@", sys.argv[2]))
PY
}
# Case: the Claude lookup install is a self-contained copy (owner, 2026-12-01).
# Installed from a repo copy named .../NeoGoEcoSystem/NeoGoAgents: the installed
# tree and settings.json carry no reference to the repo, renaming the repo does
# not change the installed hook, and --uninstall-lookup removes block and copy.
lookup_repo="$(sandbox lookup-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$lookup_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$lookup_repo" -xf -
home="$(sandbox lookup-home)"
project="$(sandbox lookup-home-pwd)"
RUN_OUT="$(cd "$project" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME HOME="$home" \
  "$lookup_repo/scripts/install.sh" --no-interactive --tool claude-code 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "lookup: claude-code install exits 0"
lookup_dir="$home/.claude/neogo-maestro-lookup"
for f in hook.mjs intercept.mjs decide.mjs harness.json agent-lookup.py agents.index.json VERSION; do
  [[ -f "$lookup_dir/$f" ]] && pass "lookup: installed copy has $f" || fail "lookup: installed copy has $f" "missing"
done
assert_eq "$(cat "$REPO_ROOT/VERSION")" "$(cat "$lookup_dir/VERSION" 2>/dev/null)" \
  "lookup: installed copy pins the repo VERSION"
assert_eq 0 "$(grep -c '"source_path"' "$lookup_dir/agents.index.json" 2>/dev/null)" \
  "lookup: installed index carries no source_path (nothing installed consumes it)"
assert_eq "$(registered_command claude "$lookup_dir")" "$(uvx python - "$home/.claude/settings.json" <<'PY'
import json, sys
data = json.load(open(sys.argv[1]))
print(" | ".join(h["command"] for e in data["hooks"]["PreToolUse"] if "BEGIN neogo-claude-maestro-lookup" in e
                 for h in e["hooks"]))
PY
)" "lookup: settings.json runs only the installed copy"
REPO_PATTERNS=("$lookup_repo" "$REPO_ROOT" "NeoGoEcoSystem/NeoGoAgents")
lookup_refs="$(repo_refs "$lookup_dir" "$home/.claude/settings.json")"
assert_eq 0 "$lookup_refs" "lookup: grep finds 0 repo references in the installed copy and settings.json"
assert_eq 0 "$(find "$lookup_dir" \( -type l -o -name .git -o \( -type f -links +1 \) \) | wc -l | tr -d ' ')" \
  "lookup: installed copy has no symlink, hardlink or .git"
lookup_probe() {
  local name decisions=""
  for name in "Reality Checker" "No Such Agent" "Explore"; do
    decisions+="$(printf '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"%s"}}' "$name" \
      | (cd "$project" && HOME="$home" timeout 30 node "$lookup_dir/hook.mjs") \
      | uvx python -c 'import json,sys; o=json.load(sys.stdin)["hookSpecificOutput"]; c=o.get("additionalContext"); print(o["permissionDecision"] + (":" + ",".join(m["slug"] for m in json.loads(c)["matches"]) if c else ""), end=" ")')"
  done
  printf '%s' "$decisions"
}
lookup_before="$(lookup_probe)"
assert_eq "allow:reality-checker deny allow " "$lookup_before" \
  "lookup: installed hook allows index agent and built-in, denies unknown name"
mv "$lookup_repo" "${lookup_repo}-moved"
assert_eq "$lookup_before" "$(lookup_probe)" "lookup: renaming the repo does not change the installed hook"
RUN_OUT="$(cd "$project" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME HOME="$home" \
  "${lookup_repo}-moved/scripts/install.sh" --no-interactive --tool claude-code --uninstall-lookup 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "lookup: --uninstall-lookup exits 0"
assert_eq 0 "$([[ -e "$lookup_dir" ]] && echo 1 || echo 0)" "lookup: --uninstall-lookup removes the installed copy"
assert_eq 0 "$(grep -c 'neogo-claude-maestro-lookup' "$home/.claude/settings.json")" \
  "lookup: --uninstall-lookup removes the settings.json block"

# Case: the Codex lookup adapter is a PreToolUse hook on spawn_agent, installed
# as a self-contained copy (owner, 2026-12-01): agent_type resolved by exact
# name, Codex built-ins from its own harness.json, no repo reference installed.
codex_repo="$(sandbox codex-lookup-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$codex_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$codex_repo" -xf -
home="$(sandbox codex-lookup-home)"
project="$(sandbox codex-lookup-home-pwd)"
RUN_OUT="$(cd "$project" && env -u CODEX_HOME -u XDG_CONFIG_HOME HOME="$home" \
  "$codex_repo/scripts/install.sh" --no-interactive --tool codex 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "codex lookup: install exits 0"
codex_dir="$home/.codex/neogo-maestro-lookup"
assert_eq "$(registered_command codex "$codex_dir")|^spawn_agent\$" "$(uvx python - "$home/.codex/config.toml" <<'PY'
import sys, tomllib
groups = tomllib.load(open(sys.argv[1], "rb")).get("hooks", {}).get("PreToolUse", [])
print(" ".join(h["command"] + "|" + g["matcher"] for g in groups if g.get("matcher") == "^spawn_agent$" for h in g["hooks"]))
PY
)" "codex lookup: config.toml runs only the installed copy on spawn_agent"
REPO_PATTERNS=("$codex_repo" "$REPO_ROOT" "NeoGoEcoSystem/NeoGoAgents")
assert_eq 0 "$(repo_refs "$codex_dir" "$home/.codex/config.toml")" \
  "codex lookup: grep finds 0 repo references in the installed copy and config.toml"
codex_probe() {
  local name decisions=""
  for name in "Reality Checker" "No Such Agent" "explorer" ""; do
    decisions+="$(printf '{"hook_event_name":"PreToolUse","tool_name":"spawn_agent","tool_input":{"agent_type":"%s","message":"x"}}' "$name" \
      | (cd "$project" && HOME="$home" timeout 30 node "$codex_dir/hook.mjs") \
      | uvx python -c 'import json,sys; o=json.load(sys.stdin).get("hookSpecificOutput", {}); c=o.get("additionalContext"); print(o.get("permissionDecision", "continue") + (":" + ",".join(m["slug"] for m in json.loads(c)["matches"]) if c else ""), end=" ")')"
  done
  printf '%s' "$decisions"
}
codex_before="$(codex_probe)"
assert_eq "continue:reality-checker deny continue continue " "$codex_before" \
  "codex lookup: index agent and built-ins continue, unknown agent_type is denied"
mv "$codex_repo" "${codex_repo}-moved"
assert_eq "$codex_before" "$(codex_probe)" "codex lookup: renaming the repo does not change the installed hook"
RUN_OUT="$(cd "$project" && env -u CODEX_HOME -u XDG_CONFIG_HOME HOME="$home" \
  "${codex_repo}-moved/scripts/install.sh" --no-interactive --tool codex --uninstall-lookup 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "codex lookup: --uninstall-lookup exits 0"
assert_eq 0 "$([[ -e "$codex_dir" ]] && echo 1 || echo 0)" "codex lookup: --uninstall-lookup removes the installed copy"
assert_eq 0 "$(cat "$home/.codex/config.toml" 2>/dev/null | grep -c 'neogo-codex-maestro-lookup')" \
  "codex lookup: --uninstall-lookup removes the config.toml block"

fi
if in_part 4; then
# Case: the Codex artifact adapter (T14) has its own config.toml block (marker
# neogo-codex-artifacts), next to the lookup block: the five lifecycle events run only
# the installed artifacts.mjs (SessionEnd within Codex's 3 s cap, PreToolUse above the
# 3 s policy cap), installed in its own dir ~/.codex/neogo-artifacts (never inside the lookup
# copy); a reinstall changes no byte; --uninstall-lookup keeps it and --uninstall-artifacts
# removes only it (block and its whole dir), keeping lookup and the user's entry.
ca_repo="$(sandbox codex-art-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$ca_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$ca_repo" -xf -
home="$(sandbox codex-art-home)"
project="$(sandbox codex-art-pwd)"
mkdir -p "$home/.codex"
printf 'model = "mine"\n\n[[hooks.PreToolUse]]\nmatcher = "^mine$"\n\n[[hooks.PreToolUse.hooks]]\ntype = "command"\ncommand = "echo mine"\n' \
  > "$home/.codex/config.toml"
ca_run() {
  RUN_OUT="$(cd "$project" && env -u CODEX_HOME -u XDG_CONFIG_HOME HOME="$home" \
    "$ca_repo/scripts/install.sh" --no-interactive --tool codex "$@" 2>&1)"; RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}
ca_dir="$home/.codex/neogo-artifacts"
# ca_state — the artifacts hooks (event:timeout[:matcher]), whether lookup and the user's
# entry are there, and whether the installed artifacts.mjs exists.
ca_state() {
  uvx python - "$home/.codex/config.toml" "$ca_dir" <<'PY'
import sys, tomllib
from pathlib import Path
t = tomllib.load(open(sys.argv[1], "rb"))
want = 'exec node "%s/artifacts.mjs"' % sys.argv[2]
art = sorted("%s:%s%s" % (ev, h["timeout"], ":" + g["matcher"] if "matcher" in g else "")
             for ev, gs in t.get("hooks", {}).items() for g in gs for h in g["hooks"] if h["command"] == want)
cmds = [h["command"] for gs in t.get("hooks", {}).values() for g in gs for h in g["hooks"]]
lookup = any("hook.mjs" in c for c in cmds) and (Path(sys.argv[2]).parent / "neogo-maestro-lookup" / "hook.mjs").is_file()
user = "echo mine" in cmds and t.get("model") == "mine"
print("art[%s] lookup=%s user=%s dir=%s" % (",".join(art), lookup, user, Path(sys.argv[2]).exists()))
PY
}
ca_art='PreToolUse:30:^Bash$,SessionEnd:3,SessionStart:30:^(startup|resume|clear|fork)$,SubagentStart:30,SubagentStop:30'
ca_run
assert_eq "0 art[$ca_art] lookup=True user=True dir=True" "$RUN_STATUS $(ca_state)" \
  "codex artifacts: install registers the five lifecycle events on the installed artifacts.mjs, next to lookup and the user's entry"
assert_eq 1 "$(grep -c 'BEGIN neogo-codex-artifacts' "$home/.codex/config.toml")" "codex artifacts: one own block (marker neogo-codex-artifacts)"
ca_bytes="$(cksum < "$home/.codex/config.toml")"
ca_run
ca_run
assert_eq "0 $ca_bytes" "$RUN_STATUS $(cksum < "$home/.codex/config.toml")" "codex artifacts: two reinstalls change no byte (no duplicate)"
ca_run --uninstall-lookup
assert_eq "0 art[$ca_art] lookup=False user=True dir=True" "$RUN_STATUS $(ca_state)" \
  "codex artifacts: --uninstall-lookup removes the lookup copy and keeps the artifacts block and dir"
ca_run
ca_run --uninstall-artifacts
assert_eq "0 art[] lookup=True user=True dir=False" "$RUN_STATUS $(ca_state)" \
  "codex artifacts: --uninstall-artifacts removes only the artifacts block and its dir"

# Case: the OpenCode lookup plugin resolves input.agent by exact name, applies
# OpenCode's own built-ins (harness.json) and is installed with no repo
# reference (owner, 2026-12-01). The installed plugin runs with a fake ctx.
oc_repo="$(sandbox oc-lookup-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$oc_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$oc_repo" -xf -
home="$(sandbox oc-lookup-home)"
project="$(sandbox oc-lookup-home-pwd)"
RUN_OUT="$(cd "$project" && env -u XDG_CONFIG_HOME -u OPENCODE_AGENTS_DIR HOME="$home" \
  "$oc_repo/scripts/install.sh" --no-interactive --tool opencode 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "opencode lookup: install exits 0"
oc_plugin="$home/.config/opencode/plugin"
REPO_PATTERNS=("$oc_repo" "$REPO_ROOT" "NeoGoEcoSystem/NeoGoAgents")
assert_eq 0 "$(repo_refs "$oc_plugin")" \
  "opencode lookup: grep finds 0 repo references in the installed plugin"
oc_probe() {
  (cd "$project" && HOME="$home" timeout 60 node --input-type=module -e '
    const { default: plugin } = await import(process.argv[1])
    let before = null
    await plugin.setup({ tool: { hook: async (_n, cb) => { before = cb } }, session: { hook: async () => {} } })
    const out = []
    for (const agent of ["reality-checker", "no-such-agent", "explore"]) {
      try {
        const r = await before({ tool: "subagent", input: { agent, prompt: "x" } })
        out.push(r.changed ? "lookup" : r.reason)
      } catch { out.push("blocked") }
    }
    console.log(out.join(" "))' "$oc_plugin/neogo-maestro-lookup.js" 2>&1)
}
oc_before="$(oc_probe)"
assert_eq "lookup blocked builtin:explore" "$oc_before" \
  "opencode lookup: installed plugin looks up index agent, blocks unknown, lets built-in through"
mv "$oc_repo" "${oc_repo}-moved"
assert_eq "$oc_before" "$(oc_probe)" "opencode lookup: renaming the repo does not change the installed plugin"
RUN_OUT="$(cd "$project" && env -u XDG_CONFIG_HOME -u OPENCODE_AGENTS_DIR HOME="$home" \
  "${oc_repo}-moved/scripts/install.sh" --no-interactive --tool opencode --uninstall-lookup 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "opencode lookup: --uninstall-lookup exits 0"
assert_eq 0 "$(find "$oc_plugin" -name 'neogo-maestro-lookup*' 2>/dev/null | wc -l | tr -d ' ')" \
  "opencode lookup: --uninstall-lookup removes the plugin and its companions"

# Case: the lookup target moved from .mjs to .js (OpenCode v2.3.2 loads only .js/.ts from
# plugin/). An older install left neogo-maestro-lookup.mjs: reinstalling removes it because it
# holds our marker; a same-stem file without the marker is never touched (ownership by marker).
# --uninstall-lookup sweeps a leftover .mjs too.
home="$(sandbox oc-legacy-home)"
project="$(sandbox oc-legacy-pwd)"
oc_plugin="$home/.config/opencode/plugin"
run_install_at "$home" "$project" --tool opencode --scope user
cp "$oc_plugin/neogo-maestro-lookup.js" "$oc_plugin/neogo-maestro-lookup.mjs" # the old install
printf 'export default { id: "mine" }\n' > "$oc_plugin/neogo-maestro-lookup.cjs"  # not ours: no marker
oc_alien="$(cksum < "$oc_plugin/neogo-maestro-lookup.cjs")"
oc_lk_files() { (cd "$oc_plugin" && ls | grep -E '^neogo-maestro-lookup\.[a-z]+$' | tr '\n' ' '); }
run_install_at "$home" "$project" --tool opencode --scope user
assert_eq "0 neogo-maestro-lookup.cjs neogo-maestro-lookup.js $oc_alien" \
  "$RUN_STATUS $(oc_lk_files)$(cksum < "$oc_plugin/neogo-maestro-lookup.cjs")" \
  "opencode lookup: reinstall removes the legacy .mjs it owns, keeps a same-stem file without its marker"
cp "$oc_plugin/neogo-maestro-lookup.js" "$oc_plugin/neogo-maestro-lookup.mjs"
run_install_at "$home" "$project" --tool opencode --scope user --uninstall-lookup
assert_eq "0 neogo-maestro-lookup.cjs $oc_alien" \
  "$RUN_STATUS $(oc_lk_files)$(cksum < "$oc_plugin/neogo-maestro-lookup.cjs")" \
  "opencode lookup: --uninstall-lookup removes the .js and a leftover legacy .mjs, never the file without its marker"
fi
if in_part 5; then
# Case: the OpenCode artifacts adapter (T13) is a plugin file of its own, never the lookup
# file, and its target is .js (OpenCode v2.3.2 loads only .js/.ts from plugin/). Install writes it with its companion; a 2nd install changes no byte;
# --uninstall-artifacts removes only it, --uninstall-lookup keeps it; the user's plugin stays.
home="$(sandbox oc-artifacts-home)"
project="$(sandbox oc-artifacts-pwd)"
oc_plugin="$home/.config/opencode/plugin"
mkdir -p "$oc_plugin"
printf 'export default { id: "mine" }\n' > "$oc_plugin/mine.mjs"
oc_art_files() { (cd "$oc_plugin" && ls | grep -E '^(mine\.mjs|neogo-artifacts.*|neogo-maestro-lookup\.js)$' | tr '\n' ' '); }
oc_art_bytes() { cat "$oc_plugin"/neogo-artifacts* "$oc_plugin/neogo-maestro-lookup.js" | cksum; }
oc_both="mine.mjs neogo-artifacts-core.mjs neogo-artifacts.js neogo-maestro-lookup.js "
run_install_at "$home" "$project" --tool opencode --scope user
assert_eq "0 $oc_both" "$RUN_STATUS $(oc_art_files)" \
  "opencode artifacts: install writes its own plugin file and companion next to lookup and the user's"
assert_eq "1 0" "$(grep -c 'BEGIN neogo-opencode-artifacts' "$oc_plugin/neogo-artifacts.js") $(grep -c 'neogo-opencode-artifacts' "$oc_plugin/neogo-maestro-lookup.js")" \
  "opencode artifacts: its registration lives only in neogo-artifacts.js, never in the lookup plugin"
assert_eq "neogo-artifacts function" "$(cd "$project" && HOME="$home" node --input-type=module -e \
  'const m = await import(process.argv[1]); console.log(m.default.id, typeof m.default.setup)' \
  "$oc_plugin/neogo-artifacts.js" 2>&1 | tail -n 1)" \
  "opencode artifacts: the installed plugin imports from a cwd outside the checkout"
oc_art_first="$(oc_art_bytes)"
run_install_at "$home" "$project" --tool opencode --scope user
assert_eq "0 $oc_art_first $oc_both" "$RUN_STATUS $(oc_art_bytes) $(oc_art_files)" \
  "opencode artifacts: a 2nd install changes no byte (no duplicate)"
run_install_at "$home" "$project" --tool opencode --scope user --uninstall-artifacts
assert_eq "0 mine.mjs neogo-maestro-lookup.js " "$RUN_STATUS $(oc_art_files)" \
  "opencode artifacts: --uninstall-artifacts removes only its plugin and companion"
run_install_at "$home" "$project" --tool opencode --scope user
run_install_at "$home" "$project" --tool opencode --scope user --uninstall-lookup
assert_eq "0 mine.mjs neogo-artifacts-core.mjs neogo-artifacts.js " "$RUN_STATUS $(oc_art_files)" \
  "opencode artifacts: --uninstall-lookup keeps the artifacts plugin"

fi
if in_part 3; then
# Case: one harness config holds N neogo registrations, one per resource (lookup |
# artifacts), next to the user's own entries (owner, 2026-12-03). Fixture artifacts
# registrations live only in the repo copy. Reinstalling twice changes nothing;
# --uninstall-lookup and --uninstall-artifacts each remove only their own resource, in
# Claude settings.json, the Codex config.toml and the OpenCode plugin dir; the user's
# entries come out byte-identical (TOML) / equal (JSON). The quota gate (agent-rate-gate.sh)
# and the statusLine are other installer features, outside both resources: left out.
mr_repo="$(sandbox multi-res-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$mr_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$mr_repo" -xf -
fi
# artifacts_fixture <repo> — fixture artifacts registrations (claude JSON, codex TOML, opencode
# plugin file) next to the lookup ones, written only into a repo copy.
artifacts_fixture() {
  local ev cmd='"command": "node \"@NEOGO_INSTALL_DIR@/artifacts.mjs\""'
  printf '// fixture artifacts adapter\n' > "$1/hooks/claude/artifacts.mjs"
  printf 'hooks/claude/artifacts.mjs artifacts.mjs\n' > "$1/hooks/claude/artifacts.resource"
  printf '~/.claude/neogo-artifacts\n' > "$1/hooks/claude/artifacts.install-dir"
  cat > "$1/hooks/claude/artifacts.registration.block" <<EOF
"BEGIN neogo-claude-artifacts": ""
,"hooks": {
  "PreToolUse": [
    {"neogo": "artifacts", "matcher": "Bash", "hooks": [{"type": "command", $cmd}]},
    {"neogo": "artifacts", "matcher": "Agent|Task", "hooks": [{"type": "command", $cmd}]}
  ],
  "SessionStart": [{"neogo": "artifacts", "hooks": [{"type": "command", $cmd}]}],
  "SubagentStart": [{"neogo": "artifacts", "hooks": [{"type": "command", $cmd}]}],
  "SubagentStop": [{"neogo": "artifacts", "hooks": [{"type": "command", $cmd}]}],
  "SessionEnd": [{"neogo": "artifacts", "hooks": [{"type": "command", $cmd}]}]
}
,"END neogo-claude-artifacts": ""
EOF
  printf '// fixture artifacts adapter\n' > "$1/hooks/codex/artifacts.mjs"
  printf 'hooks/codex/artifacts.mjs artifacts.mjs\n' > "$1/hooks/codex/artifacts.resource"
  printf '~/.codex/neogo-artifacts\n' > "$1/hooks/codex/artifacts.install-dir"
  {
    printf '# <!-- BEGIN neogo-codex-artifacts -->\n'
    for ev in PreToolUse SessionStart SubagentStart SubagentStop SessionEnd; do
      printf '[[hooks.%s]]\n' "$ev"
      [[ "$ev" == PreToolUse ]] && printf 'matcher = "^Bash$"\n'
      printf '\n[[hooks.%s.hooks]]\ntype = "command"\ncommand = '\''exec node "@NEOGO_INSTALL_DIR@/artifacts.mjs"'\''\n\n' "$ev"
    done
    printf '# <!-- END neogo-codex-artifacts -->\n'
  } > "$1/hooks/codex/artifacts.registration.block"
  printf 'export default { id: "neogo-artifacts-core" }\n' > "$1/hooks/opencode/artifacts.mjs"
  printf 'hooks/opencode/artifacts.mjs neogo-artifacts-core.mjs\n' > "$1/hooks/opencode/artifacts.resource"
  printf '~/.config/opencode/plugin/neogo-artifacts.mjs\n' > "$1/hooks/opencode/artifacts.target"
  cat > "$1/hooks/opencode/artifacts.registration.block" <<'EOF'
// <!-- BEGIN neogo-opencode-artifacts -->
export { default } from "./neogo-artifacts-core.mjs"
// <!-- END neogo-opencode-artifacts -->
EOF
}
if in_part 3; then
artifacts_fixture "$mr_repo"
home="$(sandbox multi-res-home)"
project="$(sandbox multi-res-pwd)"
mkdir -p "$home/.claude" "$home/.codex" "$home/.config/opencode/plugin"
mr_user_json='{"theme": "dark", "hooks": {"PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "echo mine"}]}], "SessionStart": [{"hooks": [{"type": "command", "command": "echo mine-start"}]}]}}'
printf '%s\n' "$mr_user_json" > "$home/.claude/settings.json"
# The user's own [tui] status_line is kept (status lines are never overwritten), so
# config.toml holds only the user's lines once both registrations are uninstalled.
printf 'model = "mine"\n\n[tui]\nstatus_line = ["model"]\n\n[[hooks.PreToolUse]]\nmatcher = "^mine$"\n\n[[hooks.PreToolUse.hooks]]\ntype = "command"\ncommand = "echo mine"\n' \
  > "$home/.codex/config.toml"
mr_user_toml="$(cat "$home/.codex/config.toml")"
printf 'export default { id: "mine" }\n' > "$home/.config/opencode/plugin/mine.mjs"
mr_run() {
  RUN_OUT="$(cd "$project" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u CODEX_HOME -u OPENCODE_AGENTS_DIR \
    HOME="$home" "$mr_repo/scripts/install.sh" --no-interactive --tool claude-code,codex,opencode "$@" 2>&1)"
  RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}
# mr_state — one line: which registrations and user entries each harness holds right now.
mr_state() {
  uvx python - "$home" <<'PY'
import json, sys, tomllib
from pathlib import Path
home = Path(sys.argv[1])
s = json.loads((home / ".claude/settings.json").read_text())
c = [(ev, e.get("neogo", "user") if "BEGIN neogo-claude-maestro-lookup" not in e else "lookup", e.get("matcher", "-"))
     for ev, es in s.get("hooks", {}).items() for e in es if "agent-rate-gate" not in json.dumps(e)]
claude = ",".join("%s:%s:%s" % t for t in sorted(c))
toml_text = (home / ".codex/config.toml").read_text()
t = tomllib.loads(toml_text)
cmds = [(ev, "lookup" if "hook.mjs" in h["command"] else "artifacts" if "artifacts.mjs" in h["command"] else "user")
        for ev, gs in t.get("hooks", {}).items() for g in gs for h in g["hooks"]]
codex = ",".join("%s:%s" % x for x in sorted(cmds))
lookup_dir, oc = home / ".claude/neogo-maestro-lookup", home / ".config/opencode/plugin"
# Each resource has its own install-dir: neogo-maestro-lookup/hook.mjs, neogo-artifacts/artifacts.mjs.
files = [p for p, d in (("hook.mjs", lookup_dir), ("artifacts.mjs", home / ".claude/neogo-artifacts"))
         if (d / p).exists()]
files += ["LEAK:" + p for p, d in (("artifacts.mjs", lookup_dir), ("hook.mjs", home / ".claude/neogo-artifacts"))
          if (d / p).exists()]
files += ["codex/" + p for p, d in (("hook.mjs", home / ".codex/neogo-maestro-lookup"),
                                    ("artifacts.mjs", home / ".codex/neogo-artifacts")) if (d / p).exists()]
files += ["dirs-left" for d in (".claude/neogo-artifacts", ".codex/neogo-artifacts")
          if (home / d).is_dir() and not (home / d / "artifacts.mjs").exists()]
files += sorted(p.name for p in oc.glob("*js") if p.name in (
    "mine.mjs", "neogo-maestro-lookup.js", "neogo-maestro-lookup-index.mjs", "neogo-artifacts.mjs", "neogo-artifacts-core.mjs"))
print("claude[%s] codex[%s] model=%s files[%s]" % (claude, codex, t.get("model"), ",".join(files)))
PY
}
mr_lookup='PreToolUse:lookup:Agent|Task'
mr_art_c='PreToolUse:artifacts:Agent|Task,PreToolUse:artifacts:Bash'
mr_art_ev='SessionEnd:artifacts:-,SessionStart:artifacts:-'
mr_user_c='PreToolUse:user:Bash'
mr_sub='SubagentStart:artifacts:-,SubagentStop:artifacts:-'
mr_full="claude[PreToolUse:artifacts:Agent|Task,PreToolUse:artifacts:Bash,$mr_lookup,$mr_user_c,$mr_art_ev,SessionStart:user:-,$mr_sub] codex[PreToolUse:artifacts,PreToolUse:lookup,PreToolUse:user,SessionEnd:artifacts,SessionStart:artifacts,SubagentStart:artifacts,SubagentStop:artifacts] model=mine files[hook.mjs,artifacts.mjs,codex/hook.mjs,codex/artifacts.mjs,mine.mjs,neogo-artifacts-core.mjs,neogo-artifacts.mjs,neogo-maestro-lookup-index.mjs,neogo-maestro-lookup.js]"
mr_run
assert_eq "0 $mr_full" "$RUN_STATUS $(mr_state)" \
  "multi-resource: install registers lookup AND artifacts in all 3 harnesses, next to the user's entries"
mr_bytes() { cat "$home/.claude/settings.json" "$home/.codex/config.toml" "$home/.config/opencode/plugin/"*js | cksum; }
mr_first="$(mr_bytes)"
mr_run
assert_eq "0 $mr_first $mr_full" "$RUN_STATUS $(mr_bytes) $(mr_state)" "multi-resource: a 2nd install changes no byte (no duplicate, nothing lost)"
# mr_removed — artifacts registrations the last run removed (one per harness).
mr_removed() { grep -c 'Maestro: registration [a-z-]* artifacts ' <<< "$RUN_OUT"; }
mr_run --uninstall-artifacts
assert_eq "0 3 claude[$mr_lookup,$mr_user_c,SessionStart:user:-] codex[PreToolUse:lookup,PreToolUse:user] model=mine files[hook.mjs,codex/hook.mjs,mine.mjs,neogo-maestro-lookup-index.mjs,neogo-maestro-lookup.js]" \
  "$RUN_STATUS $(mr_removed) $(mr_state)" "multi-resource: --uninstall-artifacts removes only artifacts (lookup and user entries stay)"
mr_run
assert_eq "0 $mr_first $mr_full" "$RUN_STATUS $(mr_bytes) $(mr_state)" "multi-resource: reinstall after --uninstall-artifacts restores the same bytes"
mr_run --uninstall-lookup
assert_eq "0 claude[PreToolUse:artifacts:Agent|Task,PreToolUse:artifacts:Bash,$mr_user_c,$mr_art_ev,SessionStart:user:-,$mr_sub] codex[PreToolUse:artifacts,PreToolUse:user,SessionEnd:artifacts,SessionStart:artifacts,SubagentStart:artifacts,SubagentStop:artifacts] model=mine files[artifacts.mjs,codex/artifacts.mjs,mine.mjs,neogo-artifacts-core.mjs,neogo-artifacts.mjs]" \
  "$RUN_STATUS $(mr_state)" "multi-resource: --uninstall-lookup removes only lookup (artifacts and user entries stay)"
mr_run --uninstall-artifacts
assert_eq "0|3|$mr_user_toml|True|mine.mjs" "$RUN_STATUS|$(mr_removed)|$(cat "$home/.codex/config.toml")|$(uvx python -c 'import json,sys; d=json.load(open(sys.argv[1])); d["hooks"]["PreToolUse"]=[e for e in d["hooks"]["PreToolUse"] if "agent-rate-gate" not in json.dumps(e)]; u=json.loads(sys.argv[2]); print(d["hooks"] == u["hooks"] and d["theme"] == u["theme"])' "$home/.claude/settings.json" "$mr_user_json")|$(ls "$home/.config/opencode/plugin")" \
  "multi-resource: both uninstalls leave exactly the user's settings.json, config.toml and plugin"
# The anti-reference check matches whole paths: a sibling named <repo>-scratch is not the repo.
mr_refs="$(sandbox multi-res-refs)"
printf '"%s-scratch/x"\n' "$mr_repo" > "$mr_refs/sibling"
printf '"%s/scripts/x.sh"\n' "$mr_repo" > "$mr_refs/inside"
REPO_PATTERNS=("$mr_repo")
assert_eq "0 1" "$(repo_refs "$mr_refs/sibling") $(repo_refs "$mr_refs/inside")" \
  "anti-reference: <repo>-scratch is not a reference to <repo>; <repo>/scripts is"

fi
if in_part 2; then
# Case: an artifacts registration is merged by the shape of its own block, with no harness
# name in the installer (owner, 2026-12-03): an event container under hooks.events with a
# sibling flag hooks.enabled and a top-level version (zcode-like), the marker on the hook
# object when the group must stay strict; a value appended to a JSON array by path
# (plugins.load.paths) and to a YAML list (plugins.enabled). The artifacts registration is
# always user scope (also when the lookup is repo scope) and has its own install-dir, which
# --uninstall-artifacts removes whole; --uninstall-lookup leaves it.
gl_repo="$(sandbox generic-layout-repo)/NeoGoAgents"
mkdir -p "$gl_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$gl_repo" -xf -
gl_cmd='"command": "node \"@NEOGO_INSTALL_DIR@/a.mjs\""'
for gl_h in zcode openclaw hermes; do
  printf '// fixture\n' > "$gl_repo/adapters/$gl_h/artifacts-fixture.mjs"
  printf 'adapters/%s/artifacts-fixture.mjs a.mjs\n' "$gl_h" > "$gl_repo/adapters/$gl_h/artifacts.resource"
done
printf '~/.zcode/cli/config.json\n' > "$gl_repo/adapters/zcode/artifacts.target"
printf '~/.zcode/neogo-artifacts\n' > "$gl_repo/adapters/zcode/artifacts.install-dir"
cat > "$gl_repo/adapters/zcode/artifacts.registration.block" <<EOF
"BEGIN neogo-zcode-artifacts": ""
,"version": 1
,"hooks": {"enabled": true, "events": {
  "PreToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "neogo": "artifacts", $gl_cmd}]}],
  "SessionStart": [{"hooks": [{"type": "command", "neogo": "artifacts", $gl_cmd}]}]
}}
,"END neogo-zcode-artifacts": ""
EOF
printf '~/.openclaw/openclaw.json\n' > "$gl_repo/adapters/openclaw/artifacts.target"
printf '~/.openclaw/neogo-artifacts\n' > "$gl_repo/adapters/openclaw/artifacts.install-dir"
cat > "$gl_repo/adapters/openclaw/artifacts.registration.block" <<'EOF'
"BEGIN neogo-openclaw-artifacts": ""
,"plugins": {"load": {"paths": ["@NEOGO_INSTALL_DIR@"]}}
,"END neogo-openclaw-artifacts": ""
EOF
printf '~/.hermes/plugins/neogo-artifacts\n' > "$gl_repo/adapters/hermes/artifacts.install-dir"
printf '# <!-- BEGIN neogo-hermes-artifacts -->\n# plugin copy: @NEOGO_INSTALL_DIR@\n# neogo-append plugins.enabled neogo-artifacts\n# <!-- END neogo-hermes-artifacts -->\n' \
  > "$gl_repo/adapters/hermes/artifacts.registration.block"
gl_home="$(sandbox generic-layout-home)"; gl_pwd="$(sandbox generic-layout-pwd)"
mkdir -p "$gl_home/.zcode/cli" "$gl_home/.openclaw" "$gl_home/.hermes"
printf '%s\n' '{"theme": "x", "hooks": {"enabled": false, "events": {"PreToolUse": [{"matcher": "Read", "hooks": [{"type": "command", "command": "echo mine"}]}]}}}' \
  > "$gl_home/.zcode/cli/config.json"
printf '%s\n' '{"plugins": {"load": {"paths": ["/opt/mine"]}, "entries": {"x": {"enabled": true}}}}' > "$gl_home/.openclaw/openclaw.json"
printf 'model: x\nplugins:\n    enabled:\n        - other\n' > "$gl_home/.hermes/config.yaml"
gl_run() {
  RUN_OUT="$(cd "$gl_pwd" && HOME="$gl_home" "$gl_repo/scripts/install.sh" --no-interactive "$@" 2>&1)"; RUN_STATUS=$?
  $VERBOSE && printf '%s\n' "$RUN_OUT"
  return 0
}
gl_all() { gl_run --tool openclaw,hermes "$@"; gl_rc="$RUN_STATUS"; gl_run --tool zcode --scope project "$@"; gl_rc+=" $RUN_STATUS"; }
# gl_state — one line per harness: what its config holds and which artifacts dirs exist.
gl_state() {
  uvx --with pyyaml python - "$gl_home" <<'PY'
import json, sys, yaml
from pathlib import Path
home = Path(sys.argv[1])
z = json.loads((home / ".zcode/cli/config.json").read_text())
ev = z["hooks"].get("events", {})
groups = ["%s:%s:%s" % (e, g.get("matcher", "-"), "neogo" if any("neogo" in h for h in g["hooks"]) else "user")
          for e, gs in sorted(ev.items()) for g in gs]
strict = all(set(g) <= {"matcher", "hooks"} for gs in ev.values() for g in gs)
o = json.loads((home / ".openclaw/openclaw.json").read_text())
paths = ["neogo" if "neogo-artifacts" in p else p for p in o["plugins"]["load"]["paths"]]
h = yaml.safe_load((home / ".hermes/config.yaml").read_text())
dirs = [d for d in (".zcode/neogo-artifacts", ".openclaw/neogo-artifacts", ".hermes/plugins/neogo-artifacts")
        if (home / d / "a.mjs").is_file()]
print("zcode[v=%s enabled=%s %s strict=%s theme=%s] openclaw[%s %s] hermes[%s %s] dirs=%d" % (
    z.get("version"), z["hooks"]["enabled"], ",".join(groups), strict, z["theme"],
    ",".join(paths), sorted(o["plugins"]["entries"]), h["model"], ",".join(h["plugins"]["enabled"]), len(dirs)))
PY
}
gl_bytes() { cat "$gl_home/.zcode/cli/config.json" "$gl_home/.openclaw/openclaw.json" "$gl_home/.hermes/config.yaml" | cksum; }
gl_full="zcode[v=1 enabled=False PreToolUse:Read:user,PreToolUse:Bash:neogo,SessionStart:-:neogo strict=True theme=x] openclaw[/opt/mine,neogo ['x']] hermes[x other,neogoagents-router,neogo-artifacts] dirs=3"
gl_all
assert_eq "0 0 $gl_full" "$gl_rc $(gl_state)" \
  "generic layout: hooks.events + flags, marker on the hook object, JSON array and YAML list appends, user scope"
assert_eq "1" "$([[ "$RUN_OUT" == *"hooks.enabled is false in "*"stays inactive until it is true"* ]] && echo 1 || echo 0)" \
  "generic layout: the user's false flag is kept (never switched on) and the install warns it stays inactive"
gl_first="$(gl_bytes)"
gl_all; gl_all
assert_eq "0 0 $gl_first" "$gl_rc $(gl_bytes)" "generic layout: two more installs change no byte (nothing duplicated)"
gl_all --uninstall-lookup
assert_eq "0 0 $gl_full" "$gl_rc $(gl_state)" "generic layout: --uninstall-lookup keeps every artifacts registration and dir"
gl_all; gl_all --uninstall-artifacts; gl_all --uninstall-artifacts
assert_eq "0 0 zcode[v=1 enabled=False PreToolUse:Read:user strict=True theme=x] openclaw[/opt/mine ['x']] hermes[x other,neogoagents-router] dirs=0 0" \
  "$gl_rc $(gl_state) $(find "$gl_home" -name 'neogo-artifacts' | wc -l | tr -d ' ')" \
  "generic layout: --uninstall-artifacts twice removes only its entries, values and whole install-dirs (flags stay)"
printf '"BEGIN neogo-zcode-artifacts": ""\n,"hooks": {"PreToolUse": [{"neogo": "artifacts"}]}\n,"END neogo-zcode-artifacts": ""\n' \
  > "$gl_repo/adapters/zcode/artifacts.registration.block"
printf 'repo:.zcode/cli/config.json\n' > "$gl_repo/adapters/zcode/artifacts.target"
gl_run --tool zcode --scope project
assert_eq "1" "$([[ "$RUN_STATUS" != 0 && "$RUN_OUT" == *"always user scope"* ]] && echo 1 || echo 0)" \
  "generic layout: an artifacts target outside the user scope fails with the fix"

# Case: the lookup drift gate lets an adapter file call the artifact core by its repo path
# (scripts/artifacts.sh, the CLI of the artifacts adapters), as the T12-T14 tests do.
ck_repo="$(sandbox artifacts-core-ref)/NeoGoAgents"
mkdir -p "$ck_repo"
(cd "$REPO_ROOT" && git ls-files -z | xargs -0 tar -cf -) | tar -C "$ck_repo" -xf -
printf '// fixture: the core is ../../scripts/artifacts.sh\n' > "$ck_repo/hooks/opencode/artifacts.mjs"
RUN_OUT="$(NEOGO_CHECK_HOME="$(sandbox artifacts-core-ref-home)" "$ck_repo/scripts/check-agent-lookup.sh" 2>&1)"; RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq 0 "$RUN_STATUS" "check-agent-lookup: an adapter file may reference scripts/artifacts.sh"
# The same gate with adapters that register lookup AND artifacts (artifacts.registration.block,
# artifacts.target, artifacts.resource): it passes, and it really checks the artifacts side —
# an installer that skips the artifacts registrations fails it.
artifacts_fixture "$ck_repo"
printf '// fixture: the core is ../../scripts/artifacts.sh\n' >> "$ck_repo/hooks/opencode/artifacts.mjs"
RUN_OUT="$(NEOGO_CHECK_HOME="$(sandbox artifacts-core-ref-home)" "$ck_repo/scripts/check-agent-lookup.sh" 2>&1)"; RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
ck_verified="$(grep -cE 'OK +\((claude-code|codex|opencode), user\) (target (settings.json|config.toml|neogo-artifacts.mjs)|companion (artifacts.mjs|neogo-artifacts-core.mjs))' <<< "$RUN_OUT")"
assert_eq "0 6" "$RUN_STATUS $ck_verified" \
  "check-agent-lookup: lookup + artifacts registrations in one adapter pass, artifacts targets and companions verified"
sed -i.bak 's/^RESOURCES = {"lookup": "", "artifacts": "artifacts."}$/RESOURCES = {"lookup": ""}/' "$ck_repo/scripts/install.sh"
RUN_OUT="$(NEOGO_CHECK_HOME="$(sandbox artifacts-core-ref-home)" "$ck_repo/scripts/check-agent-lookup.sh" 2>&1)"; RUN_STATUS=$?
assert_eq "1 1" "$RUN_STATUS $([[ "$RUN_OUT" == *'target neogo-artifacts.mjs: block diverges from the source'* ]] && echo 1 || echo 0)" \
  "check-agent-lookup: an installer that skips the artifacts registration fails the gate"
# The gate also compares the INSTALLED artifacts.* companions byte for byte (before, only the
# lookup ones): a real claude-code install passes (its settings.json hooks no longer crash the
# config section), and a changed ~/.claude/neogo-artifacts/artifacts.mjs fails it.
ca_home="$(sandbox check-artifacts-companion)"; mkdir -p "$ca_home/bin"
env PATH="$ca_home/bin:/usr/local/bin:/usr/bin:/bin" HOME="$ca_home" "$INSTALL" --no-interactive --tool claude-code >/dev/null 2>&1
RUN_OUT="$(NEOGO_CHECK_HOME="$ca_home" "$REPO_ROOT/scripts/check-agent-lookup.sh" 2>&1)"; RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq "0 0" "$RUN_STATUS $(grep -c 'Traceback' <<< "$RUN_OUT")" \
  "check-agent-lookup: a home with claude-code installed (lookup + artifacts) passes"
printf '// changed after install\n' >> "$ca_home/.claude/neogo-artifacts/artifacts.mjs"
RUN_OUT="$(NEOGO_CHECK_HOME="$ca_home" "$REPO_ROOT/scripts/check-agent-lookup.sh" 2>&1)"; RUN_STATUS=$?
assert_eq "1 1" "$RUN_STATUS $([[ "$RUN_OUT" == *'companion artifacts.mjs diverges from source hooks/claude/artifacts.mjs'* ]] && echo 1 || echo 0)" \
  "check-agent-lookup: a changed installed artifacts companion fails the gate"

# Case: $HOME/bin shortcuts come from tools.json launcher.bins (no harness name in the code).
# Each installed tool with launcher.bins gets its shortcut, rendered with its tool id; a tool
# not installed gets none; --uninstall-artifacts leaves only the user's file.
lb_home="$(sandbox launcher-bins)"
mkdir -p "$lb_home/bin" && printf 'mine\n' > "$lb_home/bin/alien"
lb_path="$lb_home/bin:/usr/local/bin:/usr/bin:/bin"
RUN_OUT="$(env PATH="$lb_path" HOME="$lb_home" "$INSTALL" --no-interactive --tool claude-code,copilot,codex 2>&1)"; RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
assert_eq "0|alien claude codex copilot neogo-artifacts|tool='claude-code' tool='codex' tool='copilot'" \
  "$RUN_STATUS|$(ls "$lb_home/bin" | tr '\n' ' ' | sed 's/ $//')|$(for b in claude codex copilot; do grep -o "^tool='[a-z-]*'" "$lb_home/bin/$b"; done | tr '\n' ' ' | sed 's/ $//')" \
  "launcher.bins: claude-code, copilot and codex get their shortcut (with their tool id); other tools get none"
assert_eq 0 "$(grep -c 'NeoGoAgents wrapper' <<< "$RUN_OUT")" \
  "launcher.bins: no PATH warning when \$HOME/bin comes first in PATH"
# --tool scopes $HOME/bin: only that tool's shortcut goes; the others and the core they call stay.
RUN_OUT="$(env PATH="$lb_path" HOME="$lb_home" "$INSTALL" --no-interactive --tool codex --uninstall-artifacts 2>&1)"; RUN_STATUS=$?
assert_eq "0|.neogo-agents-bin alien claude copilot neogo-artifacts|claude copilot neogo-artifacts" \
  "$RUN_STATUS|$(ls -A "$lb_home/bin" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')|$(cut -f1 "$lb_home/bin/.neogo-agents-bin" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//')" \
  "launcher.bins: --tool codex --uninstall-artifacts removes only codex's shortcut; other shortcuts, the core and their manifest lines stay"
RUN_OUT="$(env PATH="$lb_path" HOME="$lb_home" "$INSTALL" --no-interactive --uninstall-artifacts 2>&1)"; RUN_STATUS=$?
assert_eq "0 alien" "$RUN_STATUS $(ls -A "$lb_home/bin" | tr '\n' ' ' | sed 's/ $//')" \
  "launcher.bins: --uninstall-artifacts removes every shortcut and the manifest, keeps the user's file"
# QA fixes4 M-d1: a tool left out of --tool whose artifacts registration is still on disk (cursor:
# no launcher.bins, its hook fails open without the core) keeps the core and the manifest.
cc_home="$(sandbox core-kept-for-registration)"; mkdir -p "$cc_home/bin"
cc_ls() { ls -A "$cc_home/bin" | LC_ALL=C sort | tr '\n' ' ' | sed 's/ $//'; }
env PATH="$lb_path" HOME="$cc_home" "$INSTALL" --no-interactive --tool claude-code,cursor > /dev/null 2>&1
RUN_OUT="$(env PATH="$lb_path" HOME="$cc_home" "$INSTALL" --no-interactive --tool claude-code --uninstall-artifacts 2>&1)"; RUN_STATUS=$?
assert_eq "0|.neogo-agents-bin neogo-artifacts|1" \
  "$RUN_STATUS|$(cc_ls)|$(grep -c 'BEGIN neogo-cursor-artifacts' "$cc_home/$ck_target")" \
  "--tool claude-code --uninstall-artifacts keeps the core and manifest while cursor's artifacts registration remains"
RUN_OUT="$(env PATH="$lb_path" HOME="$cc_home" "$INSTALL" --no-interactive --tool cursor --uninstall-artifacts 2>&1)"; RUN_STATUS=$?
assert_eq "0||0" "$RUN_STATUS|$(cc_ls)|$(grep -c 'neogo' "$cc_home/$ck_target")" \
  "then --tool cursor --uninstall-artifacts removes its registration, the core and the manifest"
# PATH order: a real binary earlier in PATH than $HOME/bin wins over the wrapper; the installer
# says so on stderr, names it and the fix, and edits no shell file.
lb_early="$lb_home/early"; mkdir -p "$lb_early"
printf '#!/bin/sh\necho real\n' > "$lb_early/claude"; chmod 755 "$lb_early/claude"
lb_rc_before="$(ls -A "$lb_home")"
lb_err="$(env PATH="$lb_early:$lb_path" HOME="$lb_home" "$INSTALL" --no-interactive --tool claude-code 2>&1 >/dev/null)"
assert_eq "1 0 $lb_rc_before" \
  "$([[ "$lb_err" == *"'claude' resolves to $lb_early/claude, not to the NeoGoAgents wrapper $lb_home/bin/claude: $lb_early comes before $lb_home/bin in PATH"*"Fix: put $lb_home/bin before $lb_early"* ]] && echo 1 || echo 0) $(grep -c "NeoGoAgents wrapper $lb_home/bin/neogo-artifacts" <<< "$lb_err") $(ls -A "$lb_home")" \
  "launcher.bins: a real binary before \$HOME/bin in PATH is warned on stderr with the fix; no shell file written"
# A PATH with the system tools but no claude anywhere (this machine may have a real one).
lb_sys="$lb_home/sys"; mkdir -p "$lb_sys"
for lb_f in /usr/local/bin/* /usr/bin/* /bin/*; do
  [[ "${lb_f##*/}" == claude || -e "$lb_sys/${lb_f##*/}" ]] || ln -s "$lb_f" "$lb_sys/${lb_f##*/}"
done
lb_err="$(env PATH="$lb_sys" HOME="$lb_home" "$INSTALL" --no-interactive --tool claude-code 2>&1 >/dev/null)"
assert_eq 1 "$([[ "$lb_err" == *"$lb_home/bin is not in PATH"* ]] && echo 1 || echo 0)" \
  "launcher.bins: \$HOME/bin missing from PATH is warned on stderr"
env PATH="$lb_path" HOME="$lb_home" "$INSTALL" --no-interactive --uninstall-artifacts >/dev/null 2>&1
# Detection from tools.json detect.bins/dirs/envDir: Copilot CLI is `copilot` / ~/.copilot
# (or $COPILOT_HOME), never VS Code's `code` or ~/.github; Antigravity's binary is `agy`.
dt_home="$(sandbox detect-data)"; dt_bin="$dt_home/fakebin"; mkdir -p "$dt_bin" "$dt_home/.github"
printf '#!/bin/sh\n' > "$dt_bin/code"; printf '#!/bin/sh\n' > "$dt_bin/agy"; chmod 755 "$dt_bin/code" "$dt_bin/agy"
dt_probe() {
  env -u COPILOT_HOME HOME="$dt_home" PATH="$dt_bin:/usr/bin:/bin" "$@" bash -c '. "$1"; load_catalog >/dev/null
    for t in copilot antigravity; do is_detected "$t" && printf "%s:1 " "$t" || printf "%s:0 " "$t"; done
    printf "agy=%s" "$(resolve_tool_path antigravity)"' _ "$INSTALL"
}
assert_eq "copilot:0 antigravity:1 agy=$dt_bin/agy" "$(dt_probe)" \
  "detect: copilot is not detected by code or ~/.github; antigravity resolves agy"
mkdir -p "$dt_home/.copilot"
assert_eq "copilot:1" "$(dt_probe | cut -d' ' -f1)" "detect: ~/.copilot detects copilot"
assert_eq "copilot:0" "$(dt_probe COPILOT_HOME="$dt_home/nope" | cut -d' ' -f1)" "detect: a set COPILOT_HOME replaces ~/.copilot"

fi
if in_part 1; then
# Case: global acceptance (owner, 2026-12-01) — every harness, both scopes,
# installed from a repo copy named .../NeoGoEcoSystem/NeoGoAgents: nothing the
# installer writes references the repo (absolute path, folder name or the
# repo-relative CLI/index paths), and moving the repo changes nothing installed.
all_repo="$(sandbox all-lookup-repo)/NeoGoEcoSystem/NeoGoAgents"
mkdir -p "$all_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$all_repo" -xf -
# The copy is a git repo with the SAME tracked files as the checkout: the
# install must not dirty it (git status --porcelain empty afterwards).
git -C "$all_repo" init -q
git -C "$REPO_ROOT" ls-files -z | (cd "$all_repo" && xargs -0 git add -f --)
git -C "$all_repo" -c user.name=test -c user.email=test@invalid -c commit.gpgsign=false commit -qm snapshot --no-verify
# Untracked files of the caller's checkout come along in the tar: compare with
# the status before the install, so only what the install writes counts.
all_status_before="$(git -C "$all_repo" status --porcelain)"
home="$(sandbox all-lookup-home)"
project="$(sandbox all-lookup-pwd)"
for all_scope in user project; do
  RUN_OUT="$(cd "$project" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u CODEX_HOME HOME="$home" \
    "$all_repo/scripts/install.sh" --no-interactive --scope "$all_scope" 2>&1)"; RUN_STATUS=$?
  assert_eq 0 "$RUN_STATUS" "global lookup: --scope $all_scope install of every tool exits 0"
done
# Repo paths, the old layout's and the current one's: none may reach an installed file.
REPO_PATTERNS=("$all_repo" "$REPO_ROOT" "NeoGoEcoSystem/NeoGoAgents" "scripts/agent-lookup.py"
  "agents/agents.index.json" "agents/divisions.json" "adapters/maestro-" "adapters/tools.json" "docs/adapters/"
  "docs/strategy/" "skills/quant-engine" "integrations/README.md" "quant-engine/README.md" "catalog/"
  "templates/maestro-" "agency-agents-router" ".openclaw/agency-agents")
all_refs="$(repo_refs "$home" "$project")"
# Complete = every adapter with an install-dir has its copy (with VERSION) at the destination;
# zero references in a partial install proves nothing.
all_missing=0
for all_spec_file in "$all_repo"/hooks/*/install-dir "$all_repo"/adapters/*/install-dir; do
  all_spec="$(tr -d '\n' < "$all_spec_file")"
  case "$all_spec" in
    "~/"*)   all_dir="$home/${all_spec#\~/}" ;;
    repo:*)  all_dir="$project/${all_spec#repo:}" ;;
    *)       all_dir="" ;;
  esac
  [[ -n "$all_dir" && -f "$all_dir/VERSION" ]] || all_missing=$((all_missing + 1))
done
assert_eq "0 refs, 0 missing" "$all_refs refs, $all_missing missing" \
  "global lookup: grep finds 0 repo references in a COMPLETE install of every adapter (HOME and project)"
assert_eq "$all_status_before" "$(git -C "$all_repo" status --porcelain)" \
  "global lookup: installing every tool leaves the repo clean (git status --porcelain unchanged)"
all_snapshot() { (cd "$1" && find . -type f -exec sha256sum {} + | sort); }
all_before="$(all_snapshot "$home"; all_snapshot "$project")"
mv "$all_repo" "${all_repo}-moved"
assert_eq "$all_before" "$(all_snapshot "$home"; all_snapshot "$project")" \
  "global lookup: moving the repo changes nothing installed"
assert_eq "deny" "$(printf '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"No Such Agent"}}' \
  | (cd "$project" && HOME="$home" timeout 30 node "$home/.claude/neogo-maestro-lookup/hook.mjs") \
  | uvx python -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["permissionDecision"])')" \
  "global lookup: installed Claude hook still denies after the repo moved"

# Case: a broken installed hook still blocks (owner rule: failure of the lookup
# blocks the delegation). Claude Code and Codex both document exit 2 of a
# PreToolUse command hook as a block; the registered command turns any node
# failure into exit 2.
fc_home="$(sandbox failclosed-home)"
fc_project="$(sandbox failclosed-pwd)"
RUN_OUT="$(cd "$fc_project" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME -u CODEX_HOME HOME="$fc_home" \
  "$REPO_ROOT/scripts/install.sh" --no-interactive --tool claude-code,codex 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "fail-closed: claude-code,codex install exits 0"
fc_claude="$(uvx python -c 'import json,sys; d=json.load(open(sys.argv[1])); print([h["command"] for e in d["hooks"]["PreToolUse"] if "BEGIN neogo-claude-maestro-lookup" in e for h in e["hooks"]][0])' "$fc_home/.claude/settings.json")"
fc_codex="$(uvx python -c 'import sys, tomllib; d=tomllib.load(open(sys.argv[1], "rb")); print([h["command"] for g in d["hooks"]["PreToolUse"] for h in g["hooks"]][0])' "$fc_home/.codex/config.toml")"
# Invoked through a symlink, the hook still decides (empty output does not allow).
ln -s "$fc_home/.claude/neogo-maestro-lookup/hook.mjs" "$fc_project/hook-link.mjs"
assert_eq "allow" "$(printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Explore"}}' \
  | (cd "$fc_project" && HOME="$fc_home" timeout 30 node "$fc_project/hook-link.mjs") \
  | uvx python -c 'import json,sys; t=sys.stdin.read(); print(json.loads(t)["hookSpecificOutput"]["permissionDecision"] if t.strip() else "<empty>")')" \
  "fail-closed: the hook invoked through a symlink still emits its decision"
# Normal path through the registered command: exit 0 and the hook's decision.
for fc_pair in "claude:$fc_claude" "codex:$fc_codex"; do
  fc_out="$(cd "$fc_project" && printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"No Such Agent","agent_type":"No Such Agent"}}' \
    | HOME="$fc_home" timeout 30 sh -c "${fc_pair#*:}" 2>/dev/null)"; fc_status=$?
  assert_eq "0 deny" "$fc_status $(printf '%s' "$fc_out" | uvx python -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["permissionDecision"])' 2>/dev/null)" \
    "fail-closed: ${fc_pair%%:*} registered command passes the hook decision through (exit 0)"
done
# A node that exits 0 without printing anything must not allow: the registered command blocks (exit 2).
fc_fake="$(sandbox failclosed-fake-node)"
printf '#!/bin/sh\nexit 0\n' > "$fc_fake/node"; chmod +x "$fc_fake/node"
fc_event='{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Reality Checker","agent_type":"Reality Checker"}}'
for fc_pair in "claude:$fc_claude" "codex:$fc_codex"; do
  (cd "$fc_project" && printf '%s' "$fc_event" | PATH="$fc_fake:$PATH" HOME="$fc_home" timeout 30 sh -c "${fc_pair#*:}" >/dev/null 2>&1); fc_status=$?
  assert_eq 2 "$fc_status" "fail-closed: ${fc_pair%%:*} hook command exits 2 (block) when node exits 0 with no output"
done
# Exit 0 with output that is not the expected JSON decision ({garbage}) also blocks: a
# second node does the parse (owner: failure blocks, no fallback).
fc_garbage="$(sandbox failclosed-garbage-hook)"
printf 'console.log("{garbage}")\n' > "$fc_garbage/hook.mjs"
for fc_pair in "claude:${fc_claude//"$fc_home/.claude/neogo-maestro-lookup"/$fc_garbage}" \
               "codex:${fc_codex//"$fc_home/.codex/neogo-maestro-lookup"/$fc_garbage}"; do
  (cd "$fc_project" && printf '%s' "$fc_event" | HOME="$fc_home" timeout 30 sh -c "${fc_pair#*:}" >/dev/null 2>&1); fc_status=$?
  assert_eq 2 "$fc_status" "fail-closed: ${fc_pair%%:*} hook command exits 2 (block) when the hook exits 0 with {garbage}"
done
for fc_dir in "$fc_home/.claude/neogo-maestro-lookup" "$fc_home/.codex/neogo-maestro-lookup"; do
  printf 'throw new Error("broken")\n' > "$fc_dir/intercept.mjs"
done
fc_event='{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Reality Checker","agent_type":"Reality Checker"}}'
for fc_pair in "claude:$fc_claude" "codex:$fc_codex"; do
  (cd "$fc_project" && printf '%s' "$fc_event" | HOME="$fc_home" timeout 30 sh -c "${fc_pair#*:}" >/dev/null 2>&1); fc_status=$?
  assert_eq 2 "$fc_status" "fail-closed: ${fc_pair%%:*} hook command exits 2 (block) when node fails"
done

fi
if in_part 3; then
# T10: neogo-artifacts and the harness wrapper are copied to $HOME/bin; the launcher runs a
# session and cleans it; the wrapper finds the real binary past itself; uninstall removes only ours.
t10_home="$(sandbox t10-bin)"
mkdir -p "$t10_home/bin" && printf 'mine\n' > "$t10_home/bin/alien"
t10_before="$(ls -A "$t10_home/bin")"
run_install "$t10_home" --tool claude-code
assert_eq "0 1 1" "$RUN_STATUS $(cmp -s "$SCRIPT_DIR/artifacts.sh" "$t10_home/bin/neogo-artifacts" && [[ -x "$t10_home/bin/neogo-artifacts" && ! -L "$t10_home/bin/neogo-artifacts" ]] && echo 1 || echo 0) $([[ -x "$t10_home/bin/claude" && ! -L "$t10_home/bin/claude" ]] && echo 1 || echo 0)" \
  "T10: install copies neogo-artifacts and the claude wrapper into \$HOME/bin (no symlink)"
REPO_PATTERNS=("$REPO_ROOT")
assert_eq "0" "$(repo_refs "$t10_home/bin")" "T10: nothing in \$HOME/bin refers to the repository"
t10_out="$(env -u NEOGO_ART_ID timeout 30 "$t10_home/bin/neogo-artifacts" exec -- bash -c 'sleep 300 & echo "$TMPDIR $!"')"
t10_pid="${t10_out##* }"; t10_tmp="${t10_out% *}"
assert_eq "1" "$([[ "$t10_tmp" == "$ART_ROOT"/* && "$t10_pid" =~ ^[0-9]+$ ]] && ! kill -0 "$t10_pid" 2>/dev/null && echo 1 || echo 0)" \
  "T10: exec runs the command with a TMPDIR under the root, and its background sleep is dead when it returns"
t10_real="$t10_home/real"; mkdir -p "$t10_real"; chmod 755 "$t10_real"
printf '#!/bin/sh\nprintf "%%s|" "$@"; printf "id=%%s\\n" "$NEOGO_ART_ID"\n' > "$t10_real/claude"; chmod +x "$t10_real/claude"
t10_out="$(env -u NEOGO_ART_ID PATH="$t10_home/bin:$t10_real:$PATH" timeout 30 "$t10_home/bin/claude" 'a b' '' -x)"
assert_eq "1" "$([[ "$t10_out" == 'a b||-x|id='?* ]] && echo 1 || echo 0)" "T10: the wrapper passes the arguments intact to the real binary, which runs with NEOGO_ART_ID (got '$t10_out')"
# No real binary: only the wrapper and a second copy of it in PATH (no /usr/bin) — clear error, no loop.
t10_tools="$t10_home/tools" t10_copy="$t10_home/copy"; mkdir -p "$t10_tools" "$t10_copy"
for t10_t in bash; do ln -s "$(command -v "$t10_t")" "$t10_tools/$t10_t"; done
cp "$t10_home/bin/claude" "$t10_copy/claude"
t10_err="$(timeout 10 env -u NEOGO_ART_ID PATH="$t10_copy:$t10_home/bin:$t10_tools" "$t10_home/bin/claude" 2>&1)"; t10_rc=$?
assert_eq "127 1" "$t10_rc $([[ "$t10_err" == *'no real claude found in PATH'* ]] && echo 1 || echo 0)" "T10: without the real binary the wrapper fails with a clear message (exit 127, no loop)"
run_install "$t10_home" --tool claude-code
assert_eq "0 2" "$RUN_STATUS $(wc -l < "$t10_home/bin/.neogo-agents-bin" | tr -d ' ')" "T10: reinstall is idempotent (exit 0, manifest unchanged)"
t10_foreign="$(sandbox t10-foreign)"; mkdir -p "$t10_foreign/bin" && printf 'mine\n' > "$t10_foreign/bin/claude"
run_install "$t10_foreign" --tool claude-code
assert_eq "3 mine 1" "$RUN_STATUS $(cat "$t10_foreign/bin/claude") $([[ "$RUN_OUT" == *"$t10_foreign/bin/claude already exists and was not installed by NeoGoAgents"* ]] && echo 1 || echo 0)" \
  "T10: a foreign \$HOME/bin/claude is refused (exit 3), never overwritten"
run_install "$t10_home" --uninstall-artifacts
assert_eq "0 $t10_before 1" "$RUN_STATUS $(ls -A "$t10_home/bin") $([[ "$RUN_OUT" == *"removed $t10_home/bin/claude"* ]] && echo 1 || echo 0)" "T10: --uninstall-artifacts removes exactly what the installer put in \$HOME/bin"

fi
if in_part 5; then
# T10 (QA round 2): fail-open for any launcher failure before CMD starts (M1), PATH entries the
# wrapper must not trust (M2, B3), a manifest that knows what it installed (B1), and a temp file
# that never follows a pre-existing symlink (B2).
fo_home="$(sandbox t10-failopen)"
run_install "$fo_home" --tool claude-code
fo_real="$fo_home/real"; mkdir -p "$fo_real"; chmod 755 "$fo_real"
printf '#!/bin/sh\nprintf "x" >> "%s/runs"; printf "REAL:%%s|" "$@"; printf "\\n"; exit "${FO_EXIT:-0}"\n' "$fo_home" > "$fo_real/claude"
chmod 755 "$fo_real/claude"
# fo_run <PATH> [args...] — runs the installed wrapper from $fo_home/cwd; sets FO_OUT, FO_ERR, FO_RC.
fo_run() {
  local p="$1"; shift
  : > "$fo_home/runs"
  FO_OUT="$(cd "$fo_home/cwd" && env -u NEOGO_ART_ID PATH="$p" timeout 30 "$fo_home/bin/claude" "$@" 2>"$fo_home/err")"; FO_RC=$?
  FO_ERR="$(cat "$fo_home/err")"
}
mkdir -p "$fo_home/cwd"
fo_launcher="$fo_home/bin/neogo-artifacts"
for fo_case in truncated empty syntax exit1; do
  case "$fo_case" in
    truncated) head -c 3000 "$SCRIPT_DIR/artifacts.sh" > "$fo_launcher" ;;
    empty) : > "$fo_launcher" ;;
    syntax) printf '#!/usr/bin/env bash\nif then fi\n' > "$fo_launcher" ;;
    exit1) printf '#!/usr/bin/env bash\nexit 1\n' > "$fo_launcher" ;;
  esac
  fo_run "$fo_home/bin:$fo_real:$PATH" 'a b' ''
  assert_eq "0 REAL:a b|REAL:| x 1" "$FO_RC $FO_OUT $(cat "$fo_home/runs") $([[ "$FO_ERR" == *'neogo: warning:'*'running'*'unmanaged'* ]] && echo 1 || echo 0)" \
    "T10 M1: a $fo_case neogo-artifacts warns and runs the real binary once, arguments intact"
done
cp "$SCRIPT_DIR/artifacts.sh" "$fo_launcher"
for fo_root in / "$fo_home/a
b"; do
  : > "$fo_home/runs"
  FO_OUT="$(cd "$fo_home/cwd" && env -u NEOGO_ART_ID NEOGO_ARTIFACT_ROOT="$fo_root" PATH="$fo_home/bin:$fo_real:$PATH" timeout 30 "$fo_home/bin/claude" 'a b' 2>"$fo_home/err")"; FO_RC=$?
  assert_eq "0 REAL:a b| x 1" "$FO_RC $FO_OUT $(cat "$fo_home/runs") $(grep -c 'unmanaged' "$fo_home/err")" \
    "T10 M1: an invalid root (${fo_root//$'\n'/<LF>}) warns and runs the real binary unmanaged"
  FO_OUT="$(env -u NEOGO_ART_ID NEOGO_ARTIFACT_ROOT="$fo_root" timeout 30 "$fo_launcher" exec -- printf 'ok %s' 'a b' 2>"$fo_home/err")"; FO_RC=$?
  assert_eq "0 ok a b 1" "$FO_RC $FO_OUT $(grep -c 'unmanaged' "$fo_home/err")" \
    "T10 M1: exec with an invalid root (${fo_root//$'\n'/<LF>}) runs CMD unmanaged, with a warning"
done
FO_EXIT=7 fo_run "$fo_home/bin:$fo_real:$PATH" z
assert_eq "7 x" "$FO_RC $(cat "$fo_home/runs")" "T10 M1: a failure after CMD started is its exit status; nothing runs twice"
# M2: '.', a relative entry, an empty entry, a world-writable directory or binary is skipped, with a warning.
fo_evil='#!/bin/sh\necho EVIL\n'
mkdir -p "$fo_home/cwd/rel" "$fo_home/ww" "$fo_home/wwbin"
for fo_f in "$fo_home/cwd/claude" "$fo_home/cwd/rel/claude" "$fo_home/ww/claude" "$fo_home/wwbin/claude"; do printf "$fo_evil" > "$fo_f"; chmod 755 "$fo_f"; done
chmod 777 "$fo_home/ww"; chmod 755 "$fo_home/wwbin"; chmod 777 "$fo_home/wwbin/claude"
for fo_entry in . rel '' "$fo_home/ww" "$fo_home/wwbin"; do
  fo_run "$fo_home/bin:$fo_entry:$fo_real:$PATH" q
  assert_eq "0 REAL:q| 1" "$FO_RC $FO_OUT $([[ "$FO_ERR" == *'skipping'* ]] && echo 1 || echo 0)" \
    "T10 M2: PATH entry '${fo_entry#"$fo_home/"}' is skipped with a warning; the trusted real binary runs"
done
# B3: a glob in PATH is a literal directory name, never expanded (rea? would match $fo_real).
mkdir -p "$fo_home/real2"; chmod 755 "$fo_home/real2"; printf '#!/bin/sh\necho REAL2\n' > "$fo_home/real2/claude"; chmod 755 "$fo_home/real2/claude"
fo_run "$fo_home/bin:$fo_home/rea?:$fo_home/real2:$PATH" q
assert_eq "0 REAL2" "$FO_RC $FO_OUT" "T10 B3: a glob PATH entry is not expanded (the next real binary runs)"
# B1: a listed file the user replaced is theirs: reinstall refuses it (exit 3), uninstall keeps it.
printf '#!/bin/sh\necho mine\n' > "$fo_home/bin/claude"
run_install "$fo_home" --tool claude-code
assert_eq "3 mine" "$RUN_STATUS $("$fo_home/bin/claude")" "T10 B1: reinstall refuses a listed file whose content the user changed"
run_install "$fo_home" --uninstall-artifacts
assert_eq "0 mine 0 1" "$RUN_STATUS $("$fo_home/bin/claude") $([[ -e "$fo_launcher" ]] && echo 1 || echo 0) $([[ "$RUN_OUT" == *"$fo_home/bin/claude"*'kept'* ]] && echo 1 || echo 0)" \
  "T10 B1: uninstall keeps (and names) a listed file the user changed, removes the rest"
# B1 migration: an old manifest (names only) owns a file only when it is byte-identical to ours.
fo_mig="$(sandbox t10-migrate)"; mkdir -p "$fo_mig/bin"
cp "$SCRIPT_DIR/neogo-wrapper.sh" "$fo_mig/bin/claude"; printf 'mine\n' > "$fo_mig/bin/neogo-artifacts"
printf 'neogo-artifacts\nclaude\n' > "$fo_mig/bin/.neogo-agents-bin"
run_install "$fo_mig" --tool claude-code
assert_eq "3 mine" "$RUN_STATUS $(cat "$fo_mig/bin/neogo-artifacts")" "T10 B1: an old names-only manifest does not own a changed file"
run_install "$fo_mig" --uninstall-artifacts
assert_eq "0 0 mine" "$RUN_STATUS $([[ -e "$fo_mig/bin/claude" ]] && echo 1 || echo 0) $(cat "$fo_mig/bin/neogo-artifacts")" \
  "T10 B1: an old names-only manifest removes the identical file and keeps the changed one"
# B2: a pre-existing $HOME/bin/.<name>.tmp symlink is never followed.
fo_b2="$(sandbox t10-tmplink)"; mkdir -p "$fo_b2/bin" "$fo_b2/out"
printf 'sensitive\n' > "$fo_b2/out/t2"; chmod 600 "$fo_b2/out/t2"
ln -s "$fo_b2/out/t2" "$fo_b2/bin/.claude.tmp"; ln -s "$fo_b2/out/t2" "$fo_b2/bin/.neogo-artifacts.tmp"
run_install "$fo_b2" --tool claude-code
assert_eq "0 sensitive 600 0" "$RUN_STATUS $(cat "$fo_b2/out/t2") $(stat -c %a "$fo_b2/out/t2" 2>/dev/null || stat -f %Lp "$fo_b2/out/t2") $([[ -L "$fo_b2/bin/claude" ]] && echo 1 || echo 0)" \
  "T10 B2: install never writes through a pre-existing .tmp symlink"


# T10 (QA round 3): the wrapper's marker cannot be recreated, swapped or pinned by another
# user (N1), the launcher deletes only a wrapper's own marker (N7), and a signal never leaves a
# marker behind (N3). "Another user" is simulated with the same uid by a launcher shim that
# acts only on the entry the marker lives under in TMPDIR (the only thing another user could
# touch there); same uid means the ownership check cannot help, so these prove the rest.
n1_home="$(sandbox t10-n1)"
run_install "$n1_home" --tool claude-code
n1_real="$n1_home/real"; mkdir -p "$n1_real"; chmod 755 "$n1_real"
printf '#!/bin/sh\nprintf "x" >> "%s/runs"; exit 7\n' "$n1_home" > "$n1_real/claude"; chmod 755 "$n1_real/claude"
mv "$n1_home/bin/neogo-artifacts" "$n1_home/launcher"
# n1_shim <body> — the launcher shim; $e is the TMPDIR entry holding the marker, $rest the path under it.
n1_shim() {
  { printf '#!/usr/bin/env bash\nm="$NEOGO_WRAP_MARK" t="$N1_TMP/"; r="${m#"$t"}"; e="$t${r%%%%/*}"; rest="${r#"${r%%%%/*}"}"\nL=%q\n' "$n1_home/launcher"
    printf '%s\n' "$1"; } > "$n1_home/bin/neogo-artifacts"
  chmod 755 "$n1_home/bin/neogo-artifacts"
}
# n1_run <TMPDIR mode> — runs the wrapper with its own TMPDIR; sets N1_RC, N1_RUNS, N1_LEFT (neogo-wrap.* entries left).
# N1_REAL picks another real binary directory; N1_PRE is prepended to PATH. The wrapper's PID is
# written to $n1_home/pid before it starts (sh execs it), for shims that signal it.
n1_run() {
  local t; t="$(mktemp -d "$n1_home/tmp.XXXXXX")"; chmod "$1" "$t"; : > "$n1_home/runs"
  (cd "$n1_home" && env -u NEOGO_ART_ID N1_TMP="$t" TMPDIR="$t" PATH="${N1_PRE:-}$n1_home/bin:${N1_REAL:-$n1_real}:$PATH" timeout 30 sh -c 'echo $$ > "$1/pid"; exec "$1/bin/claude" q' sh "$n1_home" >/dev/null 2>"$n1_home/err"); N1_RC=$?
  N1_RUNS="$(cat "$n1_home/runs")"; N1_LEFT="$(find "$t" -maxdepth 1 -name 'neogo-wrap.*' ! -name '*.old' | wc -l | tr -d ' ')"
  chmod -R u+w "$t"
}
# Recreated after the launcher deleted it (the old entry renamed away, so a new inode).
n1_shim '"$L" "$@"; rc=$?; mv "$e" "$e.old"; [[ -z "$rest" ]] || mkdir -m 700 "$e"; : > "$m"; exit "$rc"'
n1_run 777
assert_eq "7 x" "$N1_RC $N1_RUNS" "T10 N1: a marker recreated after the start (TMPDIR 777, no sticky) never runs the real binary twice"
# Swapped for a symlink before the launcher looks at it.
n1_shim 'a="$e.att"; if [[ -z "$rest" ]]; then : > "$a"; else mkdir -m 700 "$a"; : > "$a$rest"; fi; mv "$e" "$e.old"; ln -s "$a" "$e"; exec "$L" "$@"'
n1_run 777
assert_eq "7 x" "$N1_RC $N1_RUNS" "T10 N1: a marker swapped for a symlink (TMPDIR 777, no sticky) never runs the real binary twice"
# Pinned as something rm cannot remove (sticky TMPDIR): the exit status stays the real binary's.
n1_shim '"$L" "$@"; rc=$?; mkdir "$m"; : > "$m/f"; chmod 500 "$m"; exit "$rc"'
n1_run 1777
assert_eq "7 x" "$N1_RC $N1_RUNS" "T10 N1: a marker that cannot be removed (TMPDIR 1777) keeps the real exit status and runs it once"
# N3: a hangup while the launcher sets up stops the wrapper with no marker left, and nothing runs.
n1_shim 'kill -HUP "$PPID"; exit 1'
n1_run 700
assert_eq "129 0" "$N1_RC $N1_LEFT$N1_RUNS" "T10 N3: a hangup before the start leaves no marker and runs nothing"
n1_shim 'exec "$L" "$@"'
n1_run 700
assert_eq "7 x 0" "$N1_RC $N1_RUNS $N1_LEFT" "T10 N3: a normal run leaves no marker directory behind"
# T11 t2 B1: a signal right after mktemp, before the wrapper recorded the inode (it lands
# during the $(…) that reads the name), leaves no marker and runs nothing.
n3_bin="$n1_home/mktempsig"; mkdir -p "$n3_bin"; chmod 755 "$n3_bin"
printf '#!/bin/sh\nd="$(%s "$@")"; kill -s "$N3_SIG" "$(cat "%s/pid")"; sleep 0.2; printf "%%s\\n" "$d"\n' "$(command -v mktemp)" "$n1_home" > "$n3_bin/mktemp"
chmod 755 "$n3_bin/mktemp"
for n3_sig in TERM:143 HUP:129; do
  N3_SIG="${n3_sig%%:*}" N1_PRE="$n3_bin:" n1_run 700
  assert_eq "${n3_sig#*:} 0" "$N1_RC $N1_LEFT$N1_RUNS" "T11 B1: a ${n3_sig%%:*} right after mktemp leaves no marker directory and runs nothing"
done
# N7: an inherited or forged NEOGO_WRAP_MARK that is not a wrapper's own marker is never deleted.
mkdir -p "$n1_home/v/neogo-wrap.d"; chmod 755 "$n1_home/v/neogo-wrap.d"
printf 'keep\n' > "$n1_home/v/neogo-wrap.victim"; printf 'keep\n' > "$n1_home/v/neogo-wrap.d/mark"
for n1_v in "$n1_home/v/neogo-wrap.victim" "$n1_home/v/neogo-wrap.d/mark"; do
  n1_out="$(env -u NEOGO_ART_ID NEOGO_WRAP_MARK="$n1_v" timeout 30 "$n1_home/launcher" exec -- sh -c 'echo "ok${NEOGO_WRAP_MARK:-}"; exit 5' 2>/dev/null)"; n1_rc=$?
  assert_eq "5 ok keep" "$n1_rc $n1_out $(cat "$n1_v" 2>/dev/null)" "T10 N7: exec keeps a forged marker (${n1_v#"$n1_home/v/"}) and CMD's exit status"
done
# T10 (QA round 4): a TERM/HUP sent to the wrapper's PID alone reaches the harness at once and
# is the wrapper's exit status (N2); one that comes before the start starts nothing (N2); the
# cleanup never removes a directory swapped in under the marker's name (N8); and a marker the
# launcher cannot delete never runs the real binary twice (N9).
n2_real="$n1_home/real2"; mkdir -p "$n2_real"; chmod 755 "$n2_real"
# The stub signals the wrapper (its launcher's parent) and then outlives any test timeout.
printf '#!/bin/sh\nprintf "x" >> "%s/runs"\nw="$(awk '"'"'/^PPid:/ { print $2 }'"'"' "/proc/$PPID/status")"\nkill -s "$N2_SIG" "$w"\nexec sleep 20\n' "$n1_home" > "$n2_real/claude"
chmod 755 "$n2_real/claude"
n1_shim 'exec "$L" "$@"'
for n2_sig in TERM:143 HUP:129; do
  SECONDS=0; N1_REAL="$n2_real" N2_SIG="${n2_sig%%:*}" n1_run 700
  assert_eq "${n2_sig#*:} x 0 1" "$N1_RC $N1_RUNS $N1_LEFT $(( SECONDS < 10 ))" "T10 N2: ${n2_sig%%:*} to the wrapper's PID alone stops the harness now, exits ${n2_sig#*:}, leaves no marker"
done
n1_shim 'kill -TERM "$PPID"; sleep 1; exec "$L" "$@"'
n1_run 700
assert_eq "143 0" "$N1_RC $N1_LEFT$N1_RUNS" "T10 N2: a TERM to the wrapper's PID before the start runs nothing and exits 143"
# N8: our own marker directory renamed away and another of our directories renamed to its name.
n1_shim '"$L" "$@"; rc=$?; mv "$e" "$e.old"; mkdir -m 700 "$N1_TMP/victim"; : > "$N1_TMP/victim/keep"; mv "$N1_TMP/victim" "$e"; printf %s "$e" > "$N1_TMP/../e"; exit "$rc"'
n1_run 777
assert_eq "7 x 1" "$N1_RC $N1_RUNS $([[ -f "$(cat "$n1_home/e")/keep" ]] && echo 1 || echo 0)" "T10 N8: the wrapper never removes a directory swapped in under its marker's name"
# N9: rm fails on the marker only.
n9_bin="$n1_home/rmfail"; mkdir -p "$n9_bin"
printf '#!/bin/sh\nfor a; do case "$a" in */neogo-wrap.*/mark) exit 1 ;; esac; done\nexec %s "$@"\n' "$(command -v rm)" > "$n9_bin/rm"; chmod 755 "$n9_bin/rm"
n1_shim 'exec "$L" "$@"'
N1_PRE="$n9_bin:" n1_run 700
assert_eq "7 x" "$N1_RC $N1_RUNS" "T10 N9: a marker the launcher cannot delete runs the real binary once (fail open), never twice"
# Case: a HOME whose path merely starts with the repo path (".../NeoGoAgents-home")
# is not a repo reference: the check compares the exact path, not a substring.
b1_repo="$(sandbox b1-lookup)/NeoGoAgents"
mkdir -p "$b1_repo"
tar -C "$REPO_ROOT" --exclude=./.git -cf - . | tar -C "$b1_repo" -xf -
b1_home="${b1_repo}-home"
mkdir -p "$b1_home"
RUN_OUT="$(cd "$b1_home" && env -u CLAUDE_CONFIG_DIR -u XDG_CONFIG_HOME HOME="$b1_home" \
  "$b1_repo/scripts/install.sh" --no-interactive --tool claude-code 2>&1)"; RUN_STATUS=$?
assert_eq 0 "$RUN_STATUS" "lookup: HOME next to the repo with the repo name as prefix installs (exact-path check)"

# Case: the Hermes lookup target is YAML. Its block is YAML comments only, so the
# config stays parseable (a markdown block made ~/.hermes/config.yaml invalid) through
# install, reinstall and --uninstall-lookup, with the user's keys kept.
hy_home="$(sandbox hermes-yaml)"; hy_cfg="$hy_home/.hermes/config.yaml"
mkdir -p "$hy_home/.hermes"; printf 'model: x\nplugins:\n  enabled:\n    - other\n' > "$hy_cfg"
hy_yaml() {
  uvx --from pyyaml python -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); print(d["model"], *d["plugins"]["enabled"])' "$hy_cfg" 2>&1 | tail -1
}
run_install_at "$hy_home" "$hy_home" --tool hermes; hy_rc="$RUN_STATUS"; hy_y1="$(hy_yaml)"; hy_b1="$(cksum < "$hy_cfg")"
run_install_at "$hy_home" "$hy_home" --tool hermes; hy_rc+=" $RUN_STATUS"
# The artifacts registration shares the file: its YAML block plus neogo-artifacts in plugins.enabled.
assert_eq "0 0 x other neogoagents-router neogo-artifacts 1 1" \
  "$hy_rc $hy_y1 $(grep -c 'BEGIN neogo-hermes-maestro-lookup' "$hy_cfg") $(grep -c 'BEGIN neogo-hermes-artifacts' "$hy_cfg")" \
  "hermes: install and reinstall keep config.yaml valid YAML with the user's keys, one lookup and one artifacts block"
assert_eq "$hy_b1" "$(cksum < "$hy_cfg")" "hermes: reinstall leaves config.yaml byte-identical"
run_install_at "$hy_home" "$hy_home" --tool hermes --uninstall-lookup; hy_rc="$RUN_STATUS"
run_install_at "$hy_home" "$hy_home" --tool hermes --uninstall-lookup; hy_rc+=" $RUN_STATUS"
assert_eq "0 0 x other neogoagents-router neogo-artifacts 0 1" \
  "$hy_rc $(hy_yaml) $(grep -c 'neogo-hermes-maestro-lookup' "$hy_cfg") $(grep -c 'BEGIN neogo-hermes-artifacts' "$hy_cfg")" \
  "hermes: --uninstall-lookup twice removes the lookup block, keeps the artifacts one, the YAML valid and the user's keys"
run_install_at "$hy_home" "$hy_home" --tool hermes --uninstall-artifacts; hy_rc="$RUN_STATUS"
run_install_at "$hy_home" "$hy_home" --tool hermes --uninstall-artifacts; hy_rc+=" $RUN_STATUS"
assert_eq "0 0 x other neogoagents-router 0 0" "$hy_rc $(hy_yaml) $(grep -c 'neogo-' "$hy_cfg") $(ls "$hy_home/.hermes/plugins" | grep -cx neogo-artifacts)" \
  "hermes: --uninstall-artifacts twice removes its block, its plugins.enabled value and its plugin dir"

fi
if in_part 4; then
# Case: installing never writes into the checkout, not even ignored files (owner, 2026-12-03):
# the converter used to render adapters/<tool>/ in the repo. A git copy of the tracked
# files installs every tool in both scopes; git status --ignored stays empty.
cl_repo="$(sandbox clean-repo)/NeoGoAgents"; mkdir -p "$cl_repo"
git -C "$REPO_ROOT" ls-files -z | (cd "$REPO_ROOT" && tar --null -T - -cf -) | tar -C "$cl_repo" -xf -
git -C "$cl_repo" init -q && git -C "$cl_repo" add -A \
  && git -C "$cl_repo" -c user.name=t -c user.email=t@t.invalid commit -qm base
cl_home="$(sandbox clean-repo-home)"; cl_pwd="$(sandbox clean-repo-pwd)"
RUN_OUT="$(cd "$cl_pwd" && HOME="$cl_home" "$cl_repo/scripts/install.sh" --no-interactive --tool all --scope user --parallel 2>&1)"; cl_rc="$?"
RUN_OUT="$(cd "$cl_pwd" && HOME="$cl_home" "$cl_repo/scripts/install.sh" --no-interactive --tool all --scope project --parallel 2>&1)"; cl_rc+=" $?"
assert_eq "0 0 0" "$cl_rc $(git -C "$cl_repo" status --porcelain --ignored | wc -l | tr -d ' ')" \
  "install of every tool (user and project scope) leaves git status --ignored of the checkout empty"
$VERBOSE && git -C "$cl_repo" status --porcelain --ignored | head -20
# The vibe verifier reads only the files git tracks or would track: converter output that
# --convert-only renders into the ignored adapters/vibe/prompts/ is not the adapter's,
# while a new untracked file there still is.
cl_marker="<!-- BEGIN neogo-""agent-names -->"
mkdir -p "$cl_repo/adapters/vibe/prompts"
printf '%s\n' "$cl_marker" > "$cl_repo/adapters/vibe/prompts/maestro.md"
uvx python "$cl_repo/adapters/vibe/verify.py" >/dev/null 2>&1; cl_rc="$?"
printf '%s\n' "$cl_marker" > "$cl_repo/adapters/vibe/new-file.md"
uvx python "$cl_repo/adapters/vibe/verify.py" >/dev/null 2>&1; cl_rc+=" $?"
assert_eq "0 3" "$cl_rc" \
  "vibe verify: ignored converter output does not count, a new untracked adapter file does"

fi
if in_part 2; then
# Case: the openclaw and hermes destinations moved from agency-agents to neogoagents. A
# reinstall migrates the old install: only our files go, a foreign file stays, and the
# Hermes plugins.enabled entry is renamed through the tested rewrite (with a backup),
# neogo-artifacts and the user's entries kept. An openclaw binary on PATH (a shim that
# logs its argv) gets the moved workspace of an agent it already knows re-pointed.
mg_home="$(sandbox migrate-neogoagents)"; mg_bin="$mg_home/shim-bin"; mg_log="$mg_home/openclaw.argv"
mkdir -p "$mg_bin" "$mg_home/.openclaw/agency-agents/$FIRST_ENG_SLUG" "$mg_home/.openclaw/agency-agents/x" \
  "$mg_home/.hermes/plugins/agency-agents-router/data" "$mg_home/.hermes/plugins/agency-agents-router/__pycache__"
for f in SOUL AGENTS IDENTITY; do printf 'old\n' > "$mg_home/.openclaw/agency-agents/$FIRST_ENG_SLUG/$f.md"; done
printf 'mine\n' > "$mg_home/.openclaw/agency-agents/x/notes.md"
printf 'name: agency-agents-router\n' > "$mg_home/.hermes/plugins/agency-agents-router/plugin.yaml"
printf '' > "$mg_home/.hermes/plugins/agency-agents-router/__init__.py"
printf '[]\n' > "$mg_home/.hermes/plugins/agency-agents-router/data/agents.json"
printf 'b' > "$mg_home/.hermes/plugins/agency-agents-router/__pycache__/x.pyc"
printf 'model: x\nplugins:\n  enabled:\n  - agency-agents-router\n  - neogo-artifacts\n  - other\n' > "$mg_home/.hermes/config.yaml"
printf '#!/bin/sh\necho "$*" >> "%s"\n[ "$1 $2" = "agents list" ] && printf '"'"'[\\n  {\\n    "id": "%s",\\n  }\\n]\\n'"'"'\nexit 0\n' \
  "$mg_log" "$FIRST_ENG_SLUG" > "$mg_bin/openclaw"
chmod +x "$mg_bin/openclaw"
RUN_OUT="$(cd "$mg_home" && PATH="$mg_bin:$PATH" HOME="$mg_home" "$INSTALL" --no-interactive --tool openclaw,hermes 2>&1)"; RUN_STATUS=$?
$VERBOSE && printf '%s\n' "$RUN_OUT"
mg_new="$mg_home/.openclaw/neogoagents"
assert_eq "0 $(find "$mg_new" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ') 0 1" \
  "$RUN_STATUS $(find "$mg_new" -mindepth 2 -maxdepth 2 -name SOUL.md | wc -l | tr -d ' ') $([[ -e "$mg_home/.openclaw/agency-agents/$FIRST_ENG_SLUG" ]] && echo 1 || echo 0) $([[ "$(cat "$mg_home/.openclaw/agency-agents/x/notes.md" 2>/dev/null)" == mine ]] && echo 1 || echo 0)" \
  "openclaw: workspaces install under ~/.openclaw/neogoagents; the old ones of ours go, a foreign file stays"
assert_eq "1 0 1" \
  "$(grep -cxF "config set agents.entries.$FIRST_ENG_SLUG.workspace $mg_new/$FIRST_ENG_SLUG" "$mg_log") $(grep -c "agents add $FIRST_ENG_SLUG " "$mg_log") $([[ "$(grep -c '^agents add ' "$mg_log")" -gt 0 ]] && echo 1 || echo 0)" \
  "openclaw: a known agent's moved workspace is re-pointed with config set; unknown agents are added"
mg_p="$mg_home/.hermes/plugins"
assert_eq "0 1 x agency-agents-router-absent neogoagents-router neogo-artifacts other 1" \
  "$([[ -e "$mg_p/agency-agents-router" ]] && echo 1 || echo 0) $([[ -f "$mg_p/neogoagents-router/plugin.yaml" ]] && echo 1 || echo 0) $(uvx --from pyyaml python -c 'import sys, yaml; d = yaml.safe_load(open(sys.argv[1])); e = d["plugins"]["enabled"]; print(d["model"], "agency-agents-router-present" if "agency-agents-router" in e else "agency-agents-router-absent", *e)' "$mg_home/.hermes/config.yaml" 2>&1 | tail -1) $(ls "$mg_home/.hermes" | grep -c '^config.yaml.bak.neogoagents-plugin\.')" \
  "hermes: our old router goes, neogoagents-router installs and replaces it in plugins.enabled (backup kept), neogo-artifacts and the user's entry stay"
# A homonym that is not ours (an extra file) is refused, kept, and its plugins.enabled entry left alone.
mg2_home="$(sandbox migrate-neogoagents-foreign)"
mkdir -p "$mg2_home/.hermes/plugins/agency-agents-router"
printf 'name: agency-agents-router\n' > "$mg2_home/.hermes/plugins/agency-agents-router/plugin.yaml"
printf 'mine\n' > "$mg2_home/.hermes/plugins/agency-agents-router/mine.txt"
printf 'model: x\nplugins:\n  enabled:\n  - agency-agents-router\n' > "$mg2_home/.hermes/config.yaml"
run_install_at "$mg2_home" "$mg2_home" --tool hermes
assert_eq "1 1 1" \
  "$([[ -f "$mg2_home/.hermes/plugins/agency-agents-router/mine.txt" ]] && echo 1 || echo 0) $(grep -cx '  - agency-agents-router' "$mg2_home/.hermes/config.yaml") $([[ "$RUN_OUT" == *"agency-agents-router"*"not installed by NeoGoAgents"* ]] && echo 1 || echo 0)" \
  "hermes: a foreign agency-agents-router is refused with a message, kept, and stays enabled"

# The openclaw migration never deletes through a symlink: a linked agency-agents dir, a
# linked <slug> dir or a linked workspace file is the user's; that agent is skipped (warn).
mg_slugs=($(for f in "$REPO_ROOT"/agents/engineering/*.md; do [[ "$f" == *.reference.md ]] || agent_slug "$f"; echo; done | grep . | head -3))
ml_home="$(sandbox migrate-openclaw-links)"; ml_ext="$ml_home/elsewhere"; ml_old="$ml_home/.openclaw/agency-agents"
mkdir -p "$ml_ext/d1" "$ml_old/${mg_slugs[1]}"
for f in SOUL AGENTS IDENTITY; do printf 'x\n' > "$ml_ext/d1/$f.md"; printf 'x\n' > "$ml_old/${mg_slugs[1]}/$f.md"; done
ln -s "$ml_ext/d1" "$ml_old/${mg_slugs[0]}"
printf 'x\n' > "$ml_ext/soul2"; rm "$ml_old/${mg_slugs[1]}/SOUL.md"; ln -s "$ml_ext/soul2" "$ml_old/${mg_slugs[1]}/SOUL.md"
run_install_at "$ml_home" "$ml_home" --tool openclaw
assert_eq "0 3 1 1 1 1" \
  "$RUN_STATUS $(ls "$ml_ext/d1" | wc -l | tr -d ' ') $([[ -L "$ml_old/${mg_slugs[0]}" ]] && echo 1 || echo 0) $([[ -L "$ml_old/${mg_slugs[1]}/SOUL.md" && -f "$ml_ext/soul2" ]] && echo 1 || echo 0) $([[ -f "$ml_old/${mg_slugs[1]}/AGENTS.md" ]] && echo 1 || echo 0) $([[ "$RUN_OUT" == *"symlink"* ]] && echo 1 || echo 0)" \
  "openclaw: a symlinked <slug> dir or workspace file is never deleted through; that agent is skipped with a warn"
ml2_home="$(sandbox migrate-openclaw-dirlink)"; ml2_ext="$ml2_home/elsewhere"
mkdir -p "$ml2_ext/${mg_slugs[0]}" "$ml2_home/.openclaw"
for f in SOUL AGENTS IDENTITY; do printf 'x\n' > "$ml2_ext/${mg_slugs[0]}/$f.md"; done
ln -s "$ml2_ext" "$ml2_home/.openclaw/agency-agents"
run_install_at "$ml2_home" "$ml2_home" --tool openclaw
assert_eq "0 3 1" \
  "$RUN_STATUS $(ls "$ml2_ext/${mg_slugs[0]}" | wc -l | tr -d ' ') $([[ -L "$ml2_home/.openclaw/agency-agents" ]] && echo 1 || echo 0)" \
  "openclaw: a symlinked agency-agents dir is left alone (nothing deleted through it)"

# A failed re-point (openclaw config set) keeps that agent's old workspace, so the next install retries.
mf_home="$(sandbox migrate-openclaw-setfail)"; mf_bin="$mf_home/shim-bin"; mf_old="$mf_home/.openclaw/agency-agents/${mg_slugs[0]}"
mkdir -p "$mf_bin" "$mf_old"
for f in SOUL AGENTS IDENTITY; do printf 'old\n' > "$mf_old/$f.md"; done
printf '#!/bin/sh\n[ "$1 $2" = "config set" ] && exit 1\n[ "$1 $2" = "agents list" ] && printf '"'"'[{"id": "%s"}]\\n'"'"'\nexit 0\n' "${mg_slugs[0]}" > "$mf_bin/openclaw"
chmod +x "$mf_bin/openclaw"
RUN_OUT="$(cd "$mf_home" && PATH="$mf_bin:$PATH" HOME="$mf_home" "$INSTALL" --no-interactive --tool openclaw 2>&1)"; RUN_STATUS=$?
assert_eq "0 3 1" \
  "$RUN_STATUS $(ls "$mf_old" 2>/dev/null | wc -l | tr -d ' ') $([[ "$RUN_OUT" == *"could not re-point agent '${mg_slugs[0]}'"* ]] && echo 1 || echo 0)" \
  "openclaw: a failed config set keeps the old workspace files of that agent and warns"

# Hermes copies the new router first: if that copy fails, our old router is still there.
mc_home="$(sandbox migrate-hermes-copyfail)"; mc_bin="$mc_home/shim-bin"; mc_old="$mc_home/.hermes/plugins/agency-agents-router"
mkdir -p "$mc_bin" "$mc_old/data"
printf 'name: agency-agents-router\n' > "$mc_old/plugin.yaml"; printf '' > "$mc_old/__init__.py"; printf '[]\n' > "$mc_old/data/agents.json"
printf '#!/bin/sh\nfor a; do last="$a"; done\ncase "$last" in */neogoagents-router) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v cp)" > "$mc_bin/cp"
chmod +x "$mc_bin/cp"
RUN_OUT="$(cd "$mc_home" && PATH="$mc_bin:$PATH" HOME="$mc_home" "$INSTALL" --no-interactive --tool hermes 2>&1)"; RUN_STATUS=$?
assert_eq "1 1" \
  "$([[ "$RUN_STATUS" -ne 0 ]] && echo 1 || echo 0) $([[ -f "$mc_old/plugin.yaml" && -f "$mc_old/data/agents.json" ]] && echo 1 || echo 0)" \
  "hermes: a failed copy of neogoagents-router fails the install and keeps the old router"
fi
if in_part 5; then
# A clone that pulled a layout move keeps the old tree's generated (git-ignored) files: install
# removes exactly those, judged by the .gitignore rule of the new path, and keeps a user's file.
oc_repo="$(sandbox orphan-tree)/repo"
mkdir -p "$oc_repo/old/x/gen" "$oc_repo/gone/y"
git -C "$oc_repo" init -q
printf 'new/x/gen/\nnew/y/\n' > "$oc_repo/.gitignore"
printf 'g\n' > "$oc_repo/old/x/gen/a.md"; printf 'm\n' > "$oc_repo/old/x/mine.txt"; printf 'g\n' > "$oc_repo/gone/y/b.md"
oc_out="$( (. "$INSTALL"; REPO_ROOT="$oc_repo"; clean_orphan_tree old new; clean_orphan_tree gone new) 2>&1)"
assert_eq "0 1 0" \
  "$([[ -e "$oc_repo/old/x/gen" ]] && echo 1 || echo 0) $([[ -f "$oc_repo/old/x/mine.txt" ]] && echo 1 || echo 0) $([[ -e "$oc_repo/gone" ]] && echo 1 || echo 0)" \
  "an orphan tree loses only its ignored files; a tree left empty is removed"
assert_eq 1 "$([[ "$oc_out" == *"move or delete $oc_repo/old by hand"* ]] && echo 1 || echo 0)" \
  "an orphan tree with a user's file is reported, not deleted"
fi
# ---------------------------------------------------------------------------
echo ""
if [[ $xfailed -gt 0 ]]; then
  echo "Results: $passed passed, $failed failed, $xfailed known-broken (xfail)."
else
  echo "Results: $passed passed, $failed failed."
fi
if [[ $failed -gt 0 ]]; then
  echo "FAILED"
  exit 1
fi
echo "PASSED"
