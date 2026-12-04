#!/usr/bin/env node
// ZCode adapter of the artifact lifecycle: one hook event in (JSON on stdin), one
// neogo-artifacts call out. No policy here (the core decides), no command rewrite
// (the hook never returns a changed input) and no env injection (ZCode has none):
// the shell's TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).
// ZCode has no session-end and no subagent hook events (docs/hooks-runtime-contract.md):
// the reap runs at the next SessionStart, in the launcher and in the core's PID liveness,
// and the granularity is the session.
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (zcode hook): ${msg}\n`)
// Every way out below is exit 0 with no decision: a broken hook never blocks ZCode (fail open).
const skip = (msg) => { warn(`${msg}; nothing done (not blocking ZCode)`); process.exit(0) }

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

// Under the launcher the session is the launcher's (it owns begin/end); otherwise ZCode's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || (typeof event.session_id === "string" ? event.session_id : "")
if (!session) skip("no session_id in the event and no NEOGO_ART_ID")
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "zcode", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks ZCode (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking ZCode)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking ZCode)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking ZCode)`)
  else if (r.status !== 0 && r.status !== DENIED) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking ZCode)`)
  return r
}

// detach SCRIPT — sh -c SCRIPT with $0 = core, $1 = session, in its own session (setsid),
// not awaited and not capped: the hook returns at once.
function detach(script) {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking ZCode)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking ZCode)`)
  }
}

switch (event.hook_event_name) {
  case "SessionStart":
    if (event.source === "compact") break // runs after every compaction: same session, already begun
    // A `process` hook is spawned by argv with no shell, so the parent is ZCode: the harness PID.
    if (!launched) run(["session-begin", "--session", session, "--harness-pid", String(process.ppid)])
    // No SessionEnd in ZCode: this reap also ends the sessions whose harness is gone.
    detach('exec "$0" reap --json')
    break
  case "PreToolUse": {
    const command = event.tool_input?.command
    if (event.tool_name !== "Bash" || typeof command !== "string") break
    // Only an absolute cwd: a relative or non-string one would resolve the command against a wrong dir.
    const cwd = typeof event.cwd === "string" && isAbsolute(event.cwd) ? event.cwd : process.cwd()
    const r = run(["policy", "--id", session, "--cwd", cwd], command)
    if (r.status === DENIED) {
      process.stdout.write(JSON.stringify({ hookSpecificOutput: {
        hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: r.stdout.trim() } }) + "\n")
    }
    break
  }
}
