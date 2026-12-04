// OpenCode V2 plugin: artifact-management adapter. It only maps hooks to calls of the core
// CLI installed at $HOME/bin/neogo-artifacts (absolute, never PATH); every decision is the core's. It never rewrites a command:
// the shell hook only adds env, a deny is a throw from execute.before. Any core failure
// (missing, error, timeout, unreadable output) fails open with one stderr line.
// Event shapes verified in the OpenCode v2.3.2 binary: shell "create.before" gets
// {command, cwd, timeout, shell, env} (no sessionID); tool "execute.before" gets
// {tool, sessionID, agent, messageID, id, input}; a function returned by setup runs on unload.
import { spawn } from "node:child_process"
import { isAbsolute, join, resolve } from "node:path"

const DENIED = 5 // core exit code: denied by policy
const TIMEOUT_MS = 3000 // only the policy decision is capped

/** Runs `bin ...args` (no shell) with `input` on stdin; never rejects. No limit unless timeoutMs. */
export function runCore(args, { bin, input = "", env = process.env, timeoutMs = 0 } = {}) {
  return new Promise((done) => {
    let child
    try {
      child = spawn(bin, args, { shell: false, env, stdio: ["pipe", "pipe", "pipe"] })
    } catch (error) { // E2BIG and friends throw synchronously
      return done({ code: 127, stdout: "", stderr: error.message })
    }
    let stdout = "", stderr = ""
    const timer = timeoutMs && setTimeout(() => {
      child.kill("SIGKILL")
      done({ code: 124, stdout, stderr: `timed out after ${timeoutMs} ms` })
    }, timeoutMs)
    const finish = (result) => { clearTimeout(timer); done(result) }
    child.stdout.on("data", (chunk) => { stdout += chunk })
    child.stderr.on("data", (chunk) => { stderr += chunk })
    child.on("error", (error) => finish({ code: 127, stdout, stderr: error.message }))
    child.on("close", (code) => finish({ code: code ?? 1, stdout, stderr }))
    child.stdin.on("error", () => {}) // the core may exit before reading stdin
    child.stdin.end(input)
  })
}

/** `sh -c SCRIPT` ($0 = the core binary, $1.. = args) in its own session, never awaited and never capped. */
export function detachCore(script, bin, args, env) {
  try {
    const child = spawn("/bin/sh", ["-c", script, bin, ...args], { detached: true, stdio: "ignore", env })
    child.on("error", (error) => console.error(`neogo-artifacts: detached core failed: ${error.message}`)) // never an uncaught error in OpenCode
    child.unref()
  } catch (error) {
    console.error(`neogo-artifacts: detached core not started: ${error.message}`)
  }
}

const ESCAPES = { a: 7, b: 8, e: 27, E: 27, f: 12, n: 10, r: 13, t: 9, v: 11 }

/** Body of a bash $'…' word (what %q prints for non-ASCII under LANG=C) to a UTF-8 string. */
function ansiC(body) {
  const bytes = []
  for (let i = 0; i < body.length; i++) {
    if (body[i] !== "\\") { bytes.push(...Buffer.from(body[i])); continue }
    const m = /^([0-7]{1,3}|x[0-9A-Fa-f]{1,2}|.)/s.exec(body.slice(i + 1))
    if (!m) throw new Error("trailing backslash")
    const e = m[1]
    if (/^[0-7]/.test(e)) bytes.push(parseInt(e, 8) & 255)
    else if (e.length > 1) bytes.push(parseInt(e.slice(1), 16))
    else bytes.push(...(e in ESCAPES ? [ESCAPES[e]] : Buffer.from(e)))
    i += e.length
  }
  return Buffer.from(bytes).toString("utf8")
}

/** `export K=V` lines of `neogo-artifacts env` (bash %q values) into an object. */
export function parseExports(text) {
  const env = {}
  for (const line of text.split("\n")) {
    const m = /^export ([A-Za-z_][A-Za-z0-9_]*)=(.*)$/.exec(line)
    if (!m) continue
    const ansi = /^\$'(.*)'$/s.exec(m[2])
    if (!ansi && /['"$]/.test(m[2].replace(/\\./g, ""))) throw new Error(`unsupported value for ${m[1]}`)
    env[m[1]] = ansi ? ansiC(ansi[1]) : m[2].replace(/\\(.)/g, "$1")
  }
  return env
}

const fail = (what, r) => new Error(`neogo-artifacts ${what} failed (exit ${r.code}): ${(r.stderr || r.stdout).trim()}`)
/** Entry reap (detached, like the launcher's), session-begin and env; returns the env to inject. Throws on any failure. */
async function openSession(call, bin, session, env) {
  detachCore('exec "$0" reap --json', bin, [], env)
  const begin = await call(["session-begin", "--session", session, "--harness-pid", String(process.pid)])
  if (begin.code !== 0) throw fail("session-begin", begin)
  try {
    const tmpdir = begin.stdout.trim().split("\t")[1]
    if (!tmpdir?.startsWith("/")) throw new Error(`unreadable session-begin output: ${begin.stdout.trim()}`)
    const exports = await call(["env", "--session", session])
    if (exports.code !== 0) throw fail("env", exports)
    return { ...parseExports(exports.stdout), TMPDIR: tmpdir }
  } catch (error) {
    await call(["session-end", "--session", session]) // the session just opened must not leak
    throw error
  }
}

export function makeArtifactsPlugin({ run = runCore, env = process.env } = {}) {
  return {
    id: "neogo-artifacts",
    async setup(ctx) {
      // Only an absolute HOME: unset, empty or relative would resolve the core elsewhere (cwd).
      const home = env.HOME ?? ""
      if (!isAbsolute(home)) {
        console.error(`neogo-artifacts: HOME is ${home ? `relative ('${home}')` : "unset or empty"}, so $HOME/bin/neogo-artifacts cannot be found — OpenCode runs unmanaged`)
        return undefined
      }
      const bin = join(home, "bin", "neogo-artifacts")
      const launched = env.NEOGO_ART_ID // started by `neogo-artifacts exec` (the wrappers): it owns the session
      const session = launched ? launched.split("/")[0] : `oc${process.pid}-${Date.now()}`
      let coreEnv = { ...env, NEOGO_TOOL: env.NEOGO_TOOL || "opencode", NEOGO_PLAN: env.NEOGO_PLAN || "temp" }
      const call = (args, input, timeoutMs) => run(args, { bin, input, env: coreEnv, timeoutMs })
      if (!launched) {
        let injected
        try {
          injected = await openSession(call, bin, session, coreEnv)
        } catch (error) {
          console.error(`neogo-artifacts: ${error.message} — OpenCode runs unmanaged`)
          return undefined
        }
        coreEnv = { ...coreEnv, ...injected }
        const { shell } = ctx // destructured: check-agent-lookup reads "ctx" + ".shell" as a script name
        await shell.hook("create.before", (event) => { Object.assign(event.env, injected) })
      }
      // The reason of a core deny, or undefined; a malformed event throws (caught below: fail open).
      const check = async (event) => {
        if (event?.tool === "shell" && typeof event.input?.command === "string") {
          const workdir = event.input.workdir ?? "."
          if (typeof workdir !== "string") throw new Error("workdir is not a string; command not checked")
          const r = await call(["policy", "--id", session, "--cwd", resolve(process.cwd(), workdir)], event.input.command, TIMEOUT_MS)
          if (r.code === DENIED) return r.stdout.trim()
          if (r.code !== 0) console.error(`${fail("policy", r).message} — command not checked`)
        } else if (event?.tool === "subagent") {
          if (typeof event.id !== "string" || !event.id) throw new Error("subagent call has no string id; agent not registered")
          const r = await call(["agent-begin", "--session", session, "--agent", `oc-${event.id.replace(/[^A-Za-z0-9._-]/g, "-")}`])
          if (r.code !== 0) console.error(fail("agent-begin", r).message)
        }
      }
      await ctx.tool.hook("execute.before", async (event) => {
        let reason
        try {
          reason = await check(event)
        } catch (error) {
          return console.error(`neogo-artifacts: ${error.message} (not blocking OpenCode)`)
        }
        if (reason !== undefined) throw new Error(reason) // the core's deny: OpenCode refuses the tool call
      })
      // No agent-end on execute.after: in v2.3.2 the subagent tool returns at launch (the subagent
      // runs in background), so it would end a live entry. Its entry ends with the session.
      if (launched) return undefined
      // Detached, unawaited, no limit: session-end waits up to 5 s for the KILL, then the reap runs.
      return () => detachCore('"$0" session-end --session "$1"; exec "$0" reap --json', bin, [session], coreEnv)
    },
  }
}

export default makeArtifactsPlugin()
