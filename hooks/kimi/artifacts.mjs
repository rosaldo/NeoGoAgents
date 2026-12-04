#!/usr/bin/env node
// Kimi Code adapter of the artifact lifecycle: one hook event in (JSON on stdin), one
// neogo-artifacts call out. No policy here (the core decides), no command rewrite
// (the hook never returns a changed input) and no env injection (Kimi has none for the
// Bash tool): the shell's TMPDIR and NEOGO_ART_ID come only from the launcher.
// Events and payload: MoonshotAI/kimi-code, docs/en/customization/hooks.md and
// packages/agent-core-v2/src/features/externalHooks (runHook.ts, *ExternalHooksService.ts).
import { spawn, spawnSync } from "node:child_process"
import { readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const warn = (msg) => process.stderr.write(`neogo-artifacts (kimi hook): ${msg}\n`)
// Every way out below is exit 0 with no decision: a broken hook never blocks Kimi (fail open).
const skip = (msg) => { warn(`${msg}; nothing done (not blocking Kimi)`); process.exit(0) }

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

// Under the launcher the session is the launcher's (it owns begin/end); otherwise Kimi's.
const launched = Boolean(process.env.NEOGO_ART_ID)
const session = process.env.NEOGO_ART_ID || (typeof event.session_id === "string" ? event.session_id : "")
if (!session) {
  warn("no session_id in the event and no NEOGO_ART_ID; nothing done")
  process.exit(0)
}
const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "kimi", NEOGO_PLAN: process.env.NEOGO_PLAN || "hooks" }

// run ARGS [INPUT] — the core's result; a core that is missing, cannot start or fails is
// reported on stderr and never blocks Kimi (fail open). Only the decision (policy) is
// capped: past 3 s it is killed and the command is allowed.
function run(args, input) {
  const cap = args[0] === "policy" ? { timeout: 3000, killSignal: "SIGKILL" } : {}
  const r = spawnSync(BIN, args, { env, input, encoding: "utf8", ...cap })
  const code = r.error?.code
  if (code === "ENOENT") warn(`${BIN} not found — install it with ./scripts/install.sh (not blocking Kimi)`)
  else if (code === "ETIMEDOUT") warn(`${args[0]} ran past 3 s and was killed (not blocking Kimi)`)
  else if (r.error) warn(`cannot run ${BIN} ${args[0]} (${code ?? r.error.message}) (not blocking Kimi)`)
  else if (r.status !== 0 && r.status !== 5) warn(`${args[0]} exited ${r.status}: ${(r.stderr || "").trim()} (not blocking Kimi)`)
  return r
}

// detach SCRIPT — sh -c SCRIPT with $0 = core, $1 = session, in its own session (setsid),
// not awaited and not capped: the hook returns at once, and Kimi's kill of the hook's
// process group on timeout does not reach it.
function detach(script) {
  try {
    const child = spawn("/bin/sh", ["-c", script, BIN, session], { env, detached: true, stdio: "ignore" })
    child.on("error", (e) => warn(`cannot start the detached core (${e.message}) (not blocking Kimi)`))
    child.unref()
  } catch (e) {
    warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking Kimi)`)
  }
}

// SubagentStart/SubagentStop are not handled: their payload names the agent (agent_name)
// but carries no per-run id, and SubagentStop fires only on success, so the granularity
// is the session (see README).
switch (event.hook_event_name) {
  case "SessionStart":
    // The registration runs `exec node` (Kimi spawns hooks with shell: true), so the parent
    // is Kimi itself: the harness PID.
    if (!launched) run(["session-begin", "--session", session, "--harness-pid", String(process.ppid)])
    detach('exec "$0" reap --json')
    break
  case "PreToolUse": {
    const command = event.tool_input?.command
    if (event.tool_name !== "Bash" || typeof command !== "string") break
    // Only an absolute string cwd reaches the core; anything else (object, number, relative) is Kimi's own cwd.
    const cwd = typeof event.cwd === "string" && isAbsolute(event.cwd) ? event.cwd : process.cwd()
    const r = run(["policy", "--id", session, "--cwd", cwd], command)
    if (r.status === 5) {
      process.stdout.write(JSON.stringify({ hookSpecificOutput: {
        permissionDecision: "deny", permissionDecisionReason: r.stdout.trim() } }) + "\n")
    }
    break
  }
  case "SessionEnd":
    // Kimi awaits SessionEnd (timeout 30 s by default): the end and reap run detached.
    detach(launched ? 'exec "$0" reap' : '"$0" session-end --session "$1"; exec "$0" reap')
    break
}
