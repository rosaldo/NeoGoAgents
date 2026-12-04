#!/usr/bin/env node
// Cursor adapter of the artifact lifecycle (Agents Window hooks.json, version 1): one hook
// event in (JSON on stdin), one neogo-artifacts call out. No policy here (the core decides),
// no command rewrite (never updated_input, never "allow") and no env injection: Cursor's
// sessionStart `env` only reaches later hook runs, not the agent's shell, so the shell's
// TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
// Usage (registration): node "<install-dir>/artifacts.mjs" [HARNESS_PID] < hook event
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (cursor hook): ${msg}\n`)
// Every way out below is exit 0 with no decision: a broken hook never blocks Cursor (fail open).
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Cursor)`); process.exit(0) }

// The installer puts the core at $HOME/bin/neogo-artifacts (install.sh, install_artifacts_bin).
// Only an absolute HOME: a missing or relative one would run a bin/ planted in the cwd.
const HOME = process.env.HOME ?? ""
if (!isAbsolute(HOME)) skip(`HOME is ${HOME ? `relative ('${HOME}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found`)
const BIN = join(HOME, "bin", "neogo-artifacts")
const DENIED = 5 // core exit code: denied by policy

let event
try {
  event = JSON.parse(readFileSync(0, "utf8"))
} catch {
  skip("stdin is not a hook event (JSON)")
}
if (!event || typeof event !== "object" || Array.isArray(event)) skip("stdin is not a hook event (a JSON object)")

const str = (v) => (typeof v === "string" ? v : "")
// Cursor: session_id is "the same as conversation_id"; a subagent names its parent's.
const own = event.hook_event_name === "subagentStart" ? str(event.parent_conversation_id) : ""
// Under the launcher the session is the launcher's (it owns begin/end); otherwise Cursor's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || own || str(event.session_id) || str(event.conversation_id)
if (!session) {
  warn("no session_id/conversation_id in the event and no NEOGO_ART_ID; nothing done")
  process.exit(0)
}
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "cursor", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }
// Only a PID the registration passes on purpose: a guessed parent (e.g. a short-lived shell)
// would make the reap treat the session as dead and reclaim its scratch.
const harnessPid = /^[0-9]+$/.test(process.argv[2] || "") ? ["--harness-pid", process.argv[2]] : []

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Cursor (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Cursor)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Cursor)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Cursor)`)
  else if (r.status !== 0 && r.status !== DENIED) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Cursor)`)
  return r
}

// detach SCRIPT — sh -c SCRIPT with $0 = core, $1 = session, in its own session (setsid),
// not awaited and not capped: the hook returns at once.
function detach(script) {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Cursor)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Cursor)`)
  }
}

switch (event.hook_event_name) {
  case "sessionStart":
    if (!launched) run(["session-begin", "--session", session, ...harnessPid])
    detach('exec "$0" reap --json')
    break
  case "subagentStart": {
    // Never answers: subagentStart can deny, and this adapter holds no policy.
    const agent = str(event.subagent_id)
    if (agent) run(["agent-begin", "--session", session, "--agent", agent])
    else warn("subagentStart without subagent_id; the subagent shares the session scope")
    break
  }
  // subagentStop is not handled: its payload carries no subagent_id, so it cannot name the
  // agent to end. Agent entries end with the session (session-end ends every session row).
  case "beforeShellExecution": {
    if (typeof event.command !== "string") break
    // Only an absolute cwd reaches the core: a relative one would resolve against the hook's cwd.
    const cwd = isAbsolute(str(event.cwd)) ? event.cwd : process.cwd()
    const r = run(["policy", "--id", session, "--cwd", cwd], event.command)
    if (r.status === DENIED) {
      const reason = r.stdout.trim()
      process.stdout.write(JSON.stringify({ permission: "deny", user_message: reason, agent_message: reason }) + "\n")
    }
    break
  }
  case "sessionEnd":
    // Fire-and-forget in Cursor: the end and reap run detached (own session, setsid).
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
}
