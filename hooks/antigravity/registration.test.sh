#!/usr/bin/env bash
# Registration of the Antigravity artifacts hook by scripts/install.sh, in a fake HOME
# (never the real one): install => entries present; a 2nd install => same bytes;
# --uninstall-artifacts => only ours removed (lookup skill and the user's hook stay);
# --uninstall-lookup => ours stays. Usage: hooks/antigravity/registration.test.sh [repo-root]
set -uo pipefail
REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
box="$(mktemp -d "${TMPDIR:-/tmp}/antigravity-reg-test.XXXXXX")"
trap 'rm -rf "$box"' EXIT
home="$box/home" proj="$box/proj"
mkdir -p "$home/.gemini/config" "$proj"
printf '{"mine": {"PreToolUse": [{"matcher": "run_command", "hooks": [{"type": "command", "command": "echo mine"}]}]}}\n' \
  > "$home/.gemini/config/hooks.json"
fails=0
run() { (cd "$proj" && HOME="$home" "$REPO/scripts/install.sh" --no-interactive --tool antigravity "$@" >"$box/out" 2>&1) \
  || { echo "install.sh $* failed:"; tail -5 "$box/out"; fails=$((fails + 1)); }; }
# state — which hooks each hook name holds (our hook name is neogo-artifacts), plus the installed companions.
state() {
  node -e '
    const fs = require("fs"), h = process.argv[1]
    const j = JSON.parse(fs.readFileSync(h + "/.gemini/config/hooks.json", "utf8"))
    // Shape per https://antigravity.google/docs/hooks: SessionStart/PreInvocation/PostInvocation/Stop
    // hold "a list of handlers directly under the event key"; other events hold matcher groups whose
    // hooks[] items are the handlers. A handler needs a string command; a wrong shape prints BAD-SHAPE.
    const direct = new Set(["SessionStart", "PreInvocation", "PostInvocation", "Stop"])
    const handler = (k) => typeof k?.command === "string" && k.command !== "" && !("hooks" in k)
    const handlers = (e, x) => direct.has(e) ? (handler(x) ? [x] : null)
      : (Array.isArray(x.hooks) && x.hooks.length > 0 && x.hooks.every(handler) ? x.hooks : null)
    const ev = Object.entries(j).filter(([, evs]) => evs && typeof evs === "object")
      .flatMap(([name, evs]) => Object.entries(evs).filter(([, es]) => Array.isArray(es)).flatMap(([e, es]) =>
        es.map((x) => {
          const hs = handlers(e, x)
          return `${name}.${e}:${x.neogo ?? "user"}:${x.matcher ?? "-"}:${hs ? hs.map((k) => k.timeout ?? "-").join("/") : "BAD-SHAPE"}`
        }))).sort()
    const g = h + "/.gemini/"
    const files = ["neogo-maestro-lookup/antigravity/agent-lookup.py", "neogo-artifacts/antigravity/artifacts.mjs"]
      .filter((f) => fs.existsSync(g + f)).map((f) => f.split("/").pop())
    const skill = fs.existsSync(h + "/.gemini/config/skills/agency-maestro-lookup/SKILL.md") ? "skill" : "noskill"
    console.log(`${ev.join(",")} [${files.join(",")}] ${skill}`)' "$home"
}
check() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1"; echo "  want: $2"; echo "  got:  $3"; fails=$((fails + 1)); fi; }
bytes() { cksum < "$home/.gemini/config/hooks.json"; }

user='mine.PreToolUse:user:run_command:-'
ours='neogo-artifacts.PreToolUse:artifacts:run_command:10,neogo-artifacts.SessionStart:artifacts:-:10'
run
check "install registers SessionStart + PreToolUse(run_command), timeout 10 s, next to the user's hook" \
  "$user,$ours [agent-lookup.py,artifacts.mjs] skill" "$(state)"
grep -q 'exec node \\"'"$home"'/.gemini/neogo-artifacts/antigravity/artifacts.mjs\\"' "$home/.gemini/config/hooks.json"
check "the command runs the installed copy (never the checkout)" 0 $?
first="$(bytes)"
run; run
check "two more installs change no byte (no duplicate)" "$first" "$(bytes)"
run --uninstall-artifacts
check "--uninstall-artifacts removes only ours (lookup and user stay)" "$user" "$(state | cut -d' ' -f1)"
check "--uninstall-artifacts removes artifacts.mjs and keeps the lookup copy" "[agent-lookup.py] skill" "$(state | cut -d' ' -f2-)"
[[ ! -e "$home/.gemini/neogo-artifacts/antigravity" ]]
check "--uninstall-artifacts removes its whole install-dir" 0 $?
run
check "reinstall after --uninstall-artifacts restores the same entries" "$user,$ours [agent-lookup.py,artifacts.mjs] skill" "$(state)"
run --uninstall-lookup
check "--uninstall-lookup keeps ours and the user's hook" "$user,$ours" "$(state | cut -d' ' -f1)"
[[ -f "$home/.gemini/neogo-artifacts/antigravity/artifacts.mjs" ]]
check "--uninstall-lookup keeps artifacts.mjs" 0 $?
echo "fails=$fails"
exit $((fails > 0))
