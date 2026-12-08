// OpenClaw plugin: artifact-management adapter. It only maps plugin hooks to calls of the
// installed core ($HOME/bin/neogo-artifacts, argv array, no shell); every decision is the core's.
// It never returns rewritten tool params (no `params` field) and never answers "allow".
// Hook facts (docs.openclaw.ai/plugins/hooks/reference, /plugins/hooks/tool-policy, /tools/exec):
// - register(api) is synchronous; api.on(name, handler, { matcher, timeoutMs }).
// - before_tool_call: event.toolName, event.params; ctx.sessionId, ctx.sessionKey, ctx.agentId;
//   { block: true, blockReason } blocks. A THROW or the host TIMEOUT (default 15 s) BLOCKS the
//   call, so this handler never throws and settles at 3 s, well inside the timeoutMs it asks for.
// - exec params: command (string), workdir (relative to the session's default cwd).
// - subagent_spawned carries childSessionKey; subagent_ended carries targetSessionKey (same key).
// - session_end: shutdown/restart share a 2 s drain, so the end and the reap run detached.
import { spawn } from "node:child_process"
import { createHash } from "node:crypto"
import { isAbsolute, join, resolve } from "node:path"

const DENIED = 5 // core exit code: denied by policy
const POLICY_MS = 3000 // only the policy decision is capped and awaited for a verdict
const HOST_TIMEOUT_MS = 5000 // asked of the host: above POLICY_MS, so its blocking timeout never fires first

const warn = (msg) => process.stderr.write(`neogo-artifacts (openclaw plugin): ${msg}\n`)
// The core accepts ids of [A-Za-z0-9._-] starting with an alphanumeric; OpenClaw keys hold ':' etc.
// A key that needed replacing gets a short hash of the original, so "a:b" and "a-b" stay distinct.
export const idOf = (value) => {
  if (typeof value !== "string" || !value) return ""
  const safe = value.replace(/[^A-Za-z0-9._-]/g, "-")
  return safe === value ? `oc-${safe}` : `oc-${safe}-${createHash("sha256").update(value).digest("hex").slice(0, 8)}`
}
const isObject = (value) => Boolean(value) && typeof value === "object" && !Array.isArray(value)

/** Runs the core with `args` (no shell), `input` on stdin; never rejects. A timeout kills it (code 124). */
export function runCore(bin, args, { input = "", env, timeoutMs = 0, spawnImpl = spawn } = {}) {
  return new Promise((done) => {
    let child
    try {
      child = spawnImpl(bin, args, { shell: false, env, stdio: ["pipe", "pipe", "pipe"] })
    } catch (error) { // E2BIG and friends throw synchronously
      return done({ code: 127, stdout: "", stderr: error.code ?? error.message })
    }
    let stdout = "", stderr = "", settled = false, timer
    const finish = (result) => { if (!settled) { settled = true; clearTimeout(timer); done(result) } }
    try {
      child.stdout?.on("data", (chunk) => { stdout += chunk })
      child.stderr?.on("data", (chunk) => { stderr += chunk })
      child.on("error", (error) => finish({ code: 127, stdout, stderr: error.code ?? error.message }))
      child.on("close", (code) => finish({ code: code ?? 1, stdout, stderr }))
      child.stdin?.on("error", () => {}) // the core may exit before reading stdin
      child.stdin?.end(input)
    } catch (error) { // a child that cannot be wired: no timer is left behind to throw in the gateway
      try { child?.kill?.("SIGKILL") } catch { /* already gone */ }
      return finish({ code: 127, stdout, stderr: error.code ?? error.message })
    }
    if (timeoutMs > 0) timer = setTimeout(() => {
      try { child.kill("SIGKILL") } catch { /* already gone */ }
      finish({ code: 124, stdout, stderr: `killed after ${timeoutMs} ms` })
    }, timeoutMs)
  })
}

export function makeArtifactsPlugin({ env = process.env, spawnImpl = spawn, policyMs = POLICY_MS } = {}) {
  return {
    id: "neogo-artifacts",
    name: "NeoGo artifacts",
    description: "Relays session, subagent and exec events to the neogo-artifacts core.",
    register(api) {
      // Only an absolute HOME: a missing or relative one would run a bin/ planted in the cwd.
      const home = env.HOME ?? ""
      if (!isAbsolute(home)) {
        warn(`HOME is ${home ? `relative ('${home}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found; plugin inactive (not blocking OpenClaw)`)
        return
      }
      const bin = join(home, "bin", "neogo-artifacts")
      const coreEnv = { ...env, NEOGO_TOOL: env.NEOGO_TOOL || "openclaw", NEOGO_PLAN: env.NEOGO_PLAN || "temp" }
      // Started by `neogo-artifacts exec` (the launcher): that session owns begin/end.
      const launched = env.NEOGO_ART_ID || ""
      const launchedSession = launched.split("/")[0]
      const agents = new Map() // child session key -> parent core session (subagent_ended has no parent)

      const call = async (args, input, timeoutMs = 0) => {
        const r = await runCore(bin, args, { input, env: coreEnv, timeoutMs, spawnImpl })
        if (r.code === 127 && r.stderr === "ENOENT") warn(`${bin} not found — install it with the NeoGoAgents installer (not blocking OpenClaw)`)
        else if (r.code === 124) warn(`${args[0]} ran past ${timeoutMs} ms and was killed (not blocking OpenClaw)`)
        else if (r.code !== 0 && r.code !== DENIED) warn(`${args[0]} failed (exit ${r.code}): ${r.stderr.trim()} (not blocking OpenClaw)`)
        return r
      }
      // sh -c SCRIPT with $0 = core, $1.. = args; own session, no stdio, not awaited, no limit.
      const detach = (script, ...args) => {
        try {
          const child = spawnImpl("/bin/sh", ["-c", script, bin, ...args], { env: coreEnv, detached: true, stdio: "ignore" })
          child.on?.("error", (e) => warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking OpenClaw)`))
          child.unref()
        } catch (e) {
          warn(`cannot start the detached core (${e.code ?? e.message}) (not blocking OpenClaw)`)
        }
      }
      const sessionOf = (event, ctx) => launchedSession || idOf(ctx?.sessionId ?? event?.sessionId)

      api.on("session_start", async (event, ctx) => {
        detach('exec "$0" reap --json')
        if (launched) return
        const session = sessionOf(event, ctx)
        if (!session) return warn("session_start without a sessionId; nothing done")
        await call(["session-begin", "--session", session, "--harness-pid", String(process.pid)])
      })

      api.on("subagent_spawned", async (event, ctx) => {
        const session = sessionOf(event, ctx), agent = idOf(event?.childSessionKey)
        if (!session || !agent) return warn("subagent_spawned without a session or childSessionKey; nothing done")
        agents.set(agent, session)
        await call(["agent-begin", "--session", session, "--agent", agent])
      })

      api.on("subagent_ended", (event, ctx) => {
        const agent = idOf(event?.targetSessionKey)
        const session = agents.get(agent) || sessionOf(event, ctx)
        agents.delete(agent)
        if (!session || !agent) return warn("subagent_ended without a session or targetSessionKey; nothing done")
        detach('exec "$0" agent-end --session "$1" --agent "$2"', session, agent)
      })

      api.on("before_tool_call", async (event, ctx) => {
        try {
          if (!isObject(event) || event.toolName !== "exec" || !isObject(event.params)) return undefined
          const { command, workdir } = event.params
          if (typeof command !== "string") return undefined
          const self = idOf(ctx?.sessionKey), parent = agents.get(self)
          const id = launched || (parent ? `${parent}/${self}` : sessionOf(event, ctx))
          if (!id) { warn("exec without a sessionId; command not checked"); return undefined }
          // shortcut: a relative workdir resolves against the plugin's cwd, not the session's default cwd (not exposed to hooks).
          const cwd = typeof workdir === "string" && workdir ? resolve(process.cwd(), workdir) : process.cwd()
          const r = await call(["policy", "--id", id, "--cwd", cwd], command, policyMs)
          if (r.code === DENIED) return { block: true, blockReason: r.stdout.trim() }
          return undefined // no decision: the normal approval flow goes on
        } catch (error) { // a throw would BLOCK the call in OpenClaw: fail open instead
          warn(`policy not checked (${error.message}) (not blocking OpenClaw)`)
          return undefined
        }
      }, { matcher: ["exec"], timeoutMs: HOST_TIMEOUT_MS })

      api.on("session_end", (event, ctx) => {
        if (launched) return detach('exec "$0" reap --json')
        const session = sessionOf(event, ctx)
        if (!session) return warn("session_end without a sessionId; the next start or the launcher reaps")
        detach('"$0" session-end --session "$1"; exec "$0" reap --json', session)
      })
    },
  }
}

export default makeArtifactsPlugin()
