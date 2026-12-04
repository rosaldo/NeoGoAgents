#!/usr/bin/env node
// Gemini CLI adapter of the artifact lifecycle: one hook event in (JSON on stdin), one
// neogo-artifacts call out. No policy here (the core decides), no command rewrite
// (never hookSpecificOutput.tool_input) and no env injection (Gemini CLI documents none):
// the shell's TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
// Usage (registration): node "<install-dir>/artifacts.mjs" "$PPID" < hook payload
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join, resolve } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (gemini hook): ${msg}\n`)
// Every way out below is exit 0 with no decision: a broken hook never blocks Gemini CLI (fail open).
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Gemini CLI)`); process.exit(0) }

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

// Under the launcher the session is the launcher's (it owns begin/end); otherwise Gemini's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || (typeof event.session_id === "string" ? event.session_id : "")
if (!session) {
  warn("no session_id in the event and no NEOGO_ART_ID; nothing done")
  process.exit(0)
}
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "gemini-cli", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Gemini CLI (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Gemini CLI)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Gemini CLI)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Gemini CLI)`)
  else if (r.status !== 0 && r.status !== 5) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Gemini CLI)`)
  return r
}

// detach SCRIPT — sh -c SCRIPT with $0 = core, $1 = session, in its own session
// (setsid), not awaited and not capped: the hook returns at once.
function detach(script) {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Gemini CLI)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Gemini CLI)`)
  }
}

// No subagent event exists in Gemini CLI: granularity is the session (no agent-begin/end).
switch (event.hook_event_name) {
  case "SessionStart": {
    // "$PPID" from the registration's shell is Gemini CLI itself; anything else is dropped.
    const pid = /^[0-9]+$/.test(process.argv[2] || "") ? ["--harness-pid", process.argv[2]] : []
    if (!launched) run(["session-begin", "--session", session, ...pid])
    detach('exec "$0" reap --json')
    break
  }
  case "BeforeTool": {
    const command = event.tool_input?.command
    if (event.tool_name !== "run_shell_command" || typeof command !== "string") break
    // dir_path is absolute or relative to the workspace root (the doc): GEMINI_PROJECT_DIR when
    // it is absolute, else the event's cwd. Only an absolute string base reaches the core.
    const abs = (p) => typeof p === "string" && isAbsolute(p)
    const project = process.env.GEMINI_PROJECT_DIR
    const here = abs(event.cwd) ? event.cwd : process.cwd()
    const dir = event.tool_input.dir_path
    const cwd = typeof dir === "string" && dir ? resolve(abs(project) ? project : here, dir) : here
    const r = run(["policy", "--id", session, "--cwd", cwd], command)
    if (r.status === 5) process.stdout.write(JSON.stringify({ decision: "deny", reason: r.stdout.trim() }) + "\n")
    break
  }
  case "SessionEnd":
    // Gemini CLI does not wait for SessionEnd: the end and reap run detached (own session, setsid).
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
}
