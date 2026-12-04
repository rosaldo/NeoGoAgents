#!/usr/bin/env node
// Claude Code adapter for the artifact manager: turns hook events into calls to the
// installed core ($HOME/bin/neogo-artifacts). No policy lives here: the core decides,
// this file only relays. It never rewrites the tool input and never answers "allow".
// Usage (registration.block): node "<install-dir>/artifacts.mjs" "$PPID" < hook payload
import { spawn, spawnSync } from "node:child_process"
import { appendFileSync, readFileSync } from "node:fs"
import { isAbsolute, join } from "node:path"

const DENIED = 5 // core exit code: denied by policy
// Fail-open exit: one stderr line, no stack, no decision (exit 1 = non-blocking hook error).
const skip = (msg) => { process.stderr.write(`neogo-artifacts hook: ${msg}; the session goes on unmanaged\n`); process.exit(1) }
process.on("uncaughtException", (error) => skip(`unexpected error (${error.code ?? error.message})`))

// Only an absolute HOME: unset, empty or relative would resolve the core elsewhere (cwd or passwd).
const HOME = process.env.HOME ?? ""
if (!isAbsolute(HOME)) skip(`HOME is ${HOME ? `relative ('${HOME}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found`)
const BIN = join(HOME, "bin", "neogo-artifacts")

const env = { ...process.env, NEOGO_TOOL: process.env.NEOGO_TOOL || "claude-code", NEOGO_PLAN: process.env.NEOGO_PLAN || "temp" }
delete env.NEOGO_ART_ID // the hook acts for the session, never as a tagged caller of another one

const TIMEOUT_MS = 3000 // only the policy decision: past it the core is killed and the hook goes on fail-open
const core = (args, input, timeout) =>
  spawnSync(BIN, args, { env, input, encoding: "utf8", timeout, killSignal: "SIGKILL" })
const fail = (what, r) => {
  const code = r.error?.code
  const detail = code === "ETIMEDOUT" ? `killed after ${TIMEOUT_MS} ms`
    : r.error ? r.error.message : `exit ${r.status}: ${(r.stderr || "").trim()}`
  const hint = code === "ENOENT" ? `; ${BIN} is missing: run scripts/install.sh` : "; the session goes on unmanaged"
  process.stderr.write(`neogo-artifacts ${what} failed (${detail})${hint}\n`)
  process.exitCode = 1 // non-blocking hook error: the session goes on unmanaged
}
// Detached (own session, no stdio, no wait, no limit): the hook returns at once and the core's
// kill grace and reap run in full. /bin/sh is absolute (never PATH), as in the OpenCode and Codex
// adapters. `script` uses "$0" for the core and "$1".. for its arguments.
const detach = (what, script, ...args) => {
  try {
    spawn("/bin/sh", ["-c", script, BIN, ...args], { env, detached: true, stdio: "ignore" }).unref()
  } catch (error) {
    fail(what, { error }) // e.g. E2BIG: spawn throws synchronously
  }
}
const sq = (s) => `'${s.replace(/'/g, `'\\''`)}'`

let p
try {
  p = JSON.parse(readFileSync(0, "utf8"))
  if (!p || typeof p !== "object" || Array.isArray(p)) throw new Error("not a JSON object")
} catch (error) {
  fail("hook payload", { error: new Error(`stdin is not a hook payload: ${error.message}`) })
  process.exit()
}
// Every id goes to the core as typed text: a number, object or array is a malformed payload.
const text = (v, field) => (v === undefined || v === null ? "" : typeof v === "string" ? v : skip(`${field} is not a string`))
const sid = text(p.session_id, "session_id")
if (!sid) skip("the payload has no session_id")
const aid = text(p.agent_id, "agent_id")
const harnessPid = /^[0-9]+$/.test(process.argv[2] || "") ? ["--harness-pid", process.argv[2]] : []

switch (p.hook_event_name) {
  case "SessionStart": {
    if (p.source === "compact") break // same session, its scratch already exists
    detach("reap", '"$0" reap --json')
    const begin = core(["session-begin", "--session", sid, ...harnessPid])
    if (begin.status !== 0) { fail("session-begin", begin); break }
    const exports = core(["env", "--session", sid])
    if (exports.status !== 0) { fail("env", exports); break }
    const scratch = begin.stdout.trim().split("\t").pop()
    if (process.env.CLAUDE_ENV_FILE) appendFileSync(process.env.CLAUDE_ENV_FILE, `${exports.stdout.trimEnd()}\nexport TMPDIR=${sq(scratch)}\n`)
    break
  }
  case "SubagentStart": {
    const r = core(["agent-begin", "--session", sid, "--agent", aid])
    if (r.status !== 0) fail("agent-begin", r)
    break
  }
  case "SubagentStop":
    detach("agent-end", '"$0" agent-end --session "$1" --agent "$2"', sid, aid)
    break
  case "PreToolUse": {
    if (p.tool_name !== "Bash" || typeof p.tool_input?.command !== "string") break
    const id = aid ? `${sid}/${aid}` : sid
    const cwd = p.cwd ?? process.cwd()
    if (typeof cwd !== "string" || !isAbsolute(cwd)) skip("cwd is not an absolute path; command not checked")
    const r = core(["policy", "--id", id, "--cwd", cwd], p.tool_input.command, TIMEOUT_MS)
    if (r.status === DENIED) {
      const reason = r.stdout.trim()
      const decision = { hookEventName: "PreToolUse", permissionDecision: "deny", permissionDecisionReason: reason }
      process.stdout.write(JSON.stringify({ hookSpecificOutput: decision }) + "\n")
    } else if (r.status !== 0) fail("policy", r) // no decision: the normal permission flow goes on
    break
  }
  case "SessionEnd": // the 1.5 s SessionEnd budget never waits on the kill grace or the reap
    detach("session-end", '"$0" session-end --session "$1"; "$0" reap --json', sid)
    break
}
