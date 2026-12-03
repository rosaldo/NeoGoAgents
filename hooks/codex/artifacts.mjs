#!/usr/bin/env node
// Codex adapter of the artifact lifecycle: one hook event in (JSON on stdin), one
// neogo-artifacts call out. No policy here (the core decides), no command rewrite
// (the hook never returns a changed input) and no env injection (Codex has none):
// the shell's TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (codex hook): ${msg}\n`)
// Every way out below is exit 0 with no decision: a broken hook never blocks Codex (fail open).
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Codex)`); process.exit(0) }
process.on("uncaughtException", (e) => skip(`unexpected error (${e.code ?? e.message})`))

// The installer puts the core at $HOME/bin/neogo-artifacts (install.sh, install_artifacts_bin).
// Only an absolute HOME: a missing or relative one would run a bin/ planted in the cwd.
const HOME = process.env.HOME ?? ""
if (!isAbsolute(HOME)) skip(`HOME is ${HOME ? `relative ('${HOME}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found`)
const BIN = join(HOME, "bin", "neogo-artifacts")

let event
try {
  event = JSON.parse(readFileSync(0, "utf8"))
} catch {
  skip("stdin is not a hook event (JSON)")
}
if (!event || typeof event !== "object" || Array.isArray(event)) skip("stdin is not a hook event (a JSON object)")

// Under the launcher the session is the launcher's (it owns begin/end); otherwise Codex's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || (typeof event.session_id === "string" ? event.session_id : "")
if (!session) {
  warn("no session_id in the event and no NEOGO_ART_ID; nothing done")
  process.exit(0)
}
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "codex", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Codex (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Codex)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Codex)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Codex)`)
  else if (r.status !== 0 && r.status !== 5) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Codex)`)
  return r
}

// detach SCRIPT [ARG] — sh -c SCRIPT with $0 = core, $1 = session, $2 = ARG, in its own
// session (setsid), not awaited and not capped: the hook returns at once.
function detach(script, arg = "") {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session, arg], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Codex)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Codex)`)
  }
}

// Ids go to the core as typed text: a number, object or array is a malformed event.
const agentId = event.agent_id ?? ""
if (typeof agentId !== "string") skip("agent_id is not a string")
const agent = ["--session", session, "--agent", agentId]
switch (event.hook_event_name) {
  case "SessionStart":
    // The registration runs `exec node`, so the parent is Codex itself: the harness PID.
    if (!launched) run(["session-begin", "--session", session, "--harness-pid", String(process.ppid)])
    detach('exec "$0" reap --json')
    break
  case "SubagentStart":
    run(["agent-begin", ...agent])
    break
  case "SubagentStop":
    // Detached: agent-end's kill grace (5 s) runs whole after the hook returns.
    detach('exec "$0" agent-end --session "$1" --agent "$2"', agentId)
    break
  case "PreToolUse": {
    const command = event.tool_input?.command
    if (event.tool_name !== "Bash" || command === undefined) break
    // An argv array is quoted as the shell would read it, so the policy sees the same words.
    const quote = (w) => (/^[A-Za-z0-9_\/.,:=@%+-]+$/.test(w) ? w : `'${w.replace(/'/g, "'\\''")}'`)
    const argv = Array.isArray(command) && command.every((w) => typeof w === "string")
    if (typeof command !== "string" && !argv) skip("tool_input.command is neither a string nor an array of strings")
    const text = argv ? command.map(quote).join(" ") : command
    const cwd = event.cwd ?? process.cwd()
    if (typeof cwd !== "string" || !isAbsolute(cwd)) skip("cwd is not an absolute path; command not checked")
    const r = run(["policy", "--id", session, "--cwd", cwd], text)
    if (r.status === 5) {
      process.stdout.write(JSON.stringify({ hookSpecificOutput: {
        hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: r.stdout.trim() } }) + "\n")
    }
    break
  }
  case "SessionEnd": {
    // Codex gives SessionEnd 1 s (3 s max): the end and reap run detached (own session, setsid).
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
  }
}
