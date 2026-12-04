#!/usr/bin/env node
// Mistral Vibe adapter of the artifact lifecycle: one hook event in (JSON on stdin), one
// neogo-artifacts call out. No policy here (the core decides), no command rewrite (the
// hook never returns a changed input) and no env injection (Vibe has none): the shell's
// TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (vibe hook): ${msg}\n`)
// Every way out below is exit 0 with empty stdout (passthrough): a broken hook never blocks Vibe.
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Vibe)`); process.exit(0) }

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

const str = (v) => (typeof v === "string" ? v : "")
// Under the launcher the session is the launcher's (it owns begin/end). Otherwise Vibe's main
// session: inside a subagent `session_id` is the child's own and `parent_session_id` the main one.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || str(event.parent_session_id) || str(event.session_id)
if (!session) {
  warn("no session_id in the event and no NEOGO_ART_ID; nothing done")
  process.exit(0)
}
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "vibe", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Vibe. Only the decision (policy) is capped: past 3 s
// it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Vibe)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Vibe)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Vibe)`)
  else if (r.status !== 0 && r.status !== 5) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Vibe)`)
  return r
}

// detach SCRIPT — sh -c SCRIPT with $0 = core, $1 = session, in its own session (setsid),
// not awaited and not capped: the hook returns at once.
function detach(script) {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Vibe)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Vibe)`)
  }
}

// The payload's tool_name is the qualified name (file_system.bash, agents.spawn); compared
// with dots as underscores so the short and qualified forms both match.
const tool = str(event.tool_name).toLowerCase().replace(/\./g, "_")
const isShell = tool === "bash" || tool.endsWith("_bash") || tool.endsWith("process_start")

switch (event.hook_event_name) {
  case "session_start":
    // The registration runs `exec node`, so the parent is the Vibe process that runs hooks.
    if (!launched) run(["session-begin", "--session", session, "--harness-pid", String(process.ppid)])
    detach('exec "$0" reap --json')
    break
  case "pre_tool": {
    if (tool.endsWith("agents_spawn")) {
      // The child's name is its agent path segment under this session. No end event exists
      // (a child stays idle until its session ends): session-end closes it.
      const name = str(event.tool_input?.name)
      if (name) run(["agent-begin", "--session", session, "--agent", name])
      else warn("agents.spawn without tool_input.name; no agent registered (not blocking Vibe)")
      break
    }
    const command = event.tool_input?.command
    if (!isShell || typeof command !== "string") break
    // Only an absolute cwd: a relative or non-string one would resolve the command against a wrong dir.
    const cwd = isAbsolute(str(event.cwd)) ? event.cwd : process.cwd()
    const r = run(["policy", "--id", session, "--cwd", cwd], command)
    if (r.status === 5) process.stdout.write(JSON.stringify({ decision: "deny", reason: r.stdout.trim() }) + "\n")
    break
  }
  case "session_end":
    // Vibe waits at most 2 s for session_end hooks on quit: the end and reap run detached.
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
}
