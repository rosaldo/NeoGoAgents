#!/usr/bin/env node
// GitHub Copilot CLI adapter of the artifact lifecycle: one hook event in (JSON on stdin,
// camelCase format), one neogo-artifacts call out. No policy here (the core decides), no
// command rewrite (the hook never returns modifiedArgs) and no env injection (the CLI has
// none): the shell's TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
// The event name is not in the payload: the registration passes it as argv[2].
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (copilot hook): ${msg}\n`)
// Every way out below is exit 0 with no decision. Copilot denies a preToolUse that exits
// non-zero (fail-closed), so a broken hook must exit 0 to stay fail-open.
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Copilot)`); process.exit(0) }

// The installer puts the core at $HOME/bin/neogo-artifacts (install.sh, install_artifacts_bin).
// Only an absolute HOME: a missing or relative one would run a bin/ planted in the cwd.
const HOME = process.env.HOME ?? ""
if (!isAbsolute(HOME)) skip(`HOME is ${HOME ? `relative ('${HOME}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found`)
const BIN = join(HOME, "bin", "neogo-artifacts")

const name = process.argv[2] ?? ""
let event
try {
  event = JSON.parse(readFileSync(0, "utf8"))
} catch {
  skip("stdin is not a hook event (JSON)")
}
if (!event || typeof event !== "object" || Array.isArray(event)) skip("stdin is not a hook event (a JSON object)")

// Under the launcher the session is the launcher's (it owns begin/end); otherwise Copilot's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || (typeof event.sessionId === "string" ? event.sessionId : "")
if (!session) skip("no sessionId in the event and no NEOGO_ART_ID")
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "copilot", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Copilot (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Copilot)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Copilot)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Copilot)`)
  else if (r.status !== 0 && r.status !== 5) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Copilot)`)
  return r
}

// detach SCRIPT [ARG] — sh -c SCRIPT with $0 = core, $1 = session, $2 = ARG, in its own
// session (setsid), not awaited and not capped: the hook returns at once.
function detach(script, arg = "") {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session, arg], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Copilot)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Copilot)`)
  }
}

// toolArgs is typed `unknown`; the official tutorial reads it as a JSON string.
function shellCommand(args) {
  if (typeof args === "string") {
    try { args = JSON.parse(args) } catch { skip("toolArgs is not JSON") }
  }
  return args && typeof args === "object" ? args.command : undefined
}

// subagentStart lists no agentId in the reference (only subagentStop does): the agent row
// is opened only when the event carries one.
const agentId = typeof event.agentId === "string" ? event.agentId : ""
switch (name) {
  case "sessionStart":
    // The registration runs `exec node`, so the parent is the Copilot CLI: the harness PID.
    if (!launched) run(["session-begin", "--session", session, "--harness-pid", String(process.ppid)])
    detach('exec "$0" reap --json')
    break
  case "subagentStart":
    if (agentId) run(["agent-begin", "--session", session, "--agent", agentId])
    break
  case "subagentStop":
    // Detached: agent-end's kill grace (5 s) runs whole after the hook returns.
    if (agentId) detach('exec "$0" agent-end --session "$1" --agent "$2"', agentId)
    break
  case "preToolUse": {
    if (event.toolName !== "bash") break
    const command = shellCommand(event.toolArgs)
    if (typeof command !== "string") break
    // Only an absolute string cwd reaches the core: anything else (a number, an object, a relative
    // path) would be stringified or resolved against the hook's own cwd.
    const cwd = typeof event.cwd === "string" && isAbsolute(event.cwd) ? event.cwd : process.cwd()
    const r = run(["policy", "--id", session, "--cwd", cwd], command)
    if (r.status === 5) {
      process.stdout.write(JSON.stringify({ permissionDecision: "deny", permissionDecisionReason: r.stdout.trim() }) + "\n")
    }
    break
  }
  case "sessionEnd":
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
  default:
    skip(`unknown event '${name}' (argv[2] must be the hook event name)`)
}
