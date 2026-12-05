// Artifact adapter tests: a simulated V2 ctx drives every hook against the REAL core
// (scripts/artifacts.sh linked as $HOME/bin/neogo-artifacts in a fake HOME), each test under its own
// NEOGO_ARTIFACT_ROOT: a detached cleanup of an earlier test never holds this test's registry lock.
import test from "node:test"
import assert from "node:assert/strict"
import { execFileSync, spawn } from "node:child_process"
import { mkdtempSync, mkdirSync, rmSync, symlinkSync, existsSync, writeFileSync, readFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import { makeArtifactsPlugin, parseExports, runCore } from "./artifacts.mjs"

const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const scratch = mkdtempSync(join(tmpdir(), "t13-artifacts-"))
/** A fake HOME whose bin/neogo-artifacts is the real core, or a script with the given body. */
function fakeHome(name, body) {
  const home = join(scratch, name)
  mkdirSync(join(home, "bin"), { recursive: true })
  if (body === undefined) symlinkSync(CORE, join(home, "bin", "neogo-artifacts"))
  else writeFileSync(join(home, "bin", "neogo-artifacts"), body, { mode: 0o755 })
  return home
}
const env = { ...process.env, HOME: fakeHome("home") }
test.beforeEach(() => { env.NEOGO_ARTIFACT_ROOT = mkdtempSync(join(scratch, "root-")) })
for (const key of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete env[key]
// Retries: a detached cleanup (session-end + reap) may still be writing under the scratch.
test.after(() => rmSync(scratch, { recursive: true, force: true, maxRetries: 20, retryDelay: 250 }))

const core = (...args) => execFileSync(CORE, args, { env: { ...env, NEOGO_TOOL: "opencode", NEOGO_PLAN: "temp" }, encoding: "utf8" })
const rows = () => JSON.parse(core("status", "--json"))
// The cleanup runs detached: tests that check its effect wait for it (bounded).
async function waitFor(check, ms = 15000) {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 100))) if (check()) return true
  return check()
}

function fakeCtx() {
  const hooks = {}
  const domain = (ns) => ({ hook: async (name, cb) => { hooks[`${ns}.${name}`] = cb } })
  return { hooks, ctx: { tool: domain("tool"), shell: domain("shell"), session: domain("session") } }
}

async function start(extra = {}) {
  const { hooks, ctx } = fakeCtx()
  const before = new Set(rows().map((r) => r.id)) // an earlier test's detached cleanup may still be running
  const cleanup = await makeArtifactsPlugin({ env: { ...env, ...extra } }).setup(ctx)
  const session = rows().find((r) => !before.has(r.id) && r.session.startsWith(`oc${process.pid}-`) && r.status === "active")
  return { hooks, cleanup, session }
}

test("setup: entry reap, session-begin with the harness PID, and a cleanup function", async () => {
  const stale = core("begin", "--kind", "scratch", "--owner", "t", "--purpose", "stale").split("\t")[0]
  core("end", stale)
  const { cleanup, session } = await start()
  assert.ok(session, "session-begin registered a session scratch for this process")
  assert.ok(await waitFor(() => !rows().some((r) => r.id === stale)), "detached entry reap removed the ended entry")
  assert.equal(typeof cleanup, "function")
  await cleanup()
})

test("shell create.before injects env only (TMPDIR = session scratch, NEOGO_ART_ID), command untouched", async () => {
  const { hooks, cleanup, session } = await start()
  const event = { command: "echo hi", cwd: "/", timeout: 0, shell: "/bin/sh", env: { KEEP: "1" } }
  await hooks["shell.create.before"](event)
  assert.equal(event.command, "echo hi")
  assert.equal(event.env.KEEP, "1")
  assert.equal(event.env.TMPDIR, session.path)
  assert.equal(event.env.NEOGO_ART_ID, session.session)
  assert.ok(event.env.UV_CACHE_DIR.startsWith(env.NEOGO_ARTIFACT_ROOT))
  await cleanup()
})

test("execute.before on shell: core policy deny is a throw; allowed input stays identical", async () => {
  const { hooks, cleanup } = await start()
  const loop = { tool: "shell", sessionID: "ses_1", id: "c1", input: { command: "while pgrep -f x; do sleep 1; done" } }
  await assert.rejects(hooks["tool.execute.before"](loop), /denied: pgrep -f/)
  const ok = { tool: "shell", sessionID: "ses_1", id: "c2", input: { command: "pgrep x", workdir: "/" } }
  await hooks["tool.execute.before"](ok)
  assert.deepEqual(ok.input, { command: "pgrep x", workdir: "/" })
  await cleanup()
})

test("execute.before on shell: recursive rm into a live other session's scratch is denied", async () => {
  const other = core("session-begin", "--session", "other", "--harness-pid", String(process.pid)).trim().split("\t")[1]
  const { hooks, cleanup, session } = await start()
  await assert.rejects(hooks["tool.execute.before"]({ tool: "shell", id: "c3", input: { command: `rm -rf ${other}` } }), /live session\/agent 'other'/)
  await hooks["tool.execute.before"]({ tool: "shell", id: "c4", input: { command: `rm -rf ${session.path}/x` } })
  await cleanup()
})

test("subagent: agent-begin at launch; execute.after (fires at launch in v2.3.2) ends nothing", async () => {
  const { hooks, cleanup, session } = await start()
  const event = { tool: "subagent", sessionID: "ses_1", id: "call_9:x", input: { agent: "general", prompt: "p" } }
  await hooks["tool.execute.before"](event)
  const agent = () => rows().find((r) => r.session === session.session && r.agent === "oc-call_9-x")
  assert.equal(agent()?.status, "active")
  const child = spawn("sleep", ["300"], { env: { ...env, NEOGO_ART_ID: `${session.session}/oc-call_9-x` }, stdio: "ignore" })
  try {
    await hooks["tool.execute.after"]?.({ ...event, status: "completed", result: {} })
    assert.equal(agent()?.status, "active", "entry stays active while the background subagent runs")
    assert.equal(child.exitCode === null && child.signalCode === null, true, "tagged process still alive")
  } finally {
    await cleanup()
    child.kill("SIGKILL")
  }
})

test("cleanup ends the session (session-end + reap): no active entry left", async () => {
  const { cleanup, session } = await start()
  cleanup()
  assert.ok(await waitFor(() => !rows().some((r) => r.session === session.session && r.status === "active") && !existsSync(session.path)),
    "session ended and its scratch reaped")
})

test("launched by neogo-artifacts exec: reuses NEOGO_ART_ID, no session of its own, no env hook, no cleanup", async () => {
  const before = rows().length
  const { hooks, cleanup } = await start({ NEOGO_ART_ID: "launcher1" })
  assert.equal(cleanup, undefined)
  assert.equal(hooks["shell.create.before"], undefined)
  assert.equal(rows().length, before)
  await hooks["tool.execute.before"]({ tool: "subagent", id: "a1", input: {} })
  assert.ok(rows().some((r) => r.session === "launcher1" && r.agent === "oc-a1"))
})

test("core missing at $HOME/bin: setup warns, registers nothing, and never runs a neogo-artifacts from PATH", async () => {
  const planted = join(scratch, "planted-bin"), mark = join(scratch, "planted.mark")
  mkdirSync(planted)
  writeFileSync(join(planted, "neogo-artifacts"), `#!/bin/sh\n: > "${mark}"\n`, { mode: 0o755 })
  const { hooks, ctx } = fakeCtx()
  const cleanup = await makeArtifactsPlugin({ env: { ...env, HOME: join(scratch, "no-core-home"), PATH: `${planted}:${env.PATH}` } }).setup(ctx)
  assert.equal(cleanup, undefined)
  assert.deepEqual(Object.keys(hooks), [])
  await new Promise((r) => setTimeout(r, 300)) // the detached entry reap, if it ran a PATH binary
  assert.equal(existsSync(mark), false, "a neogo-artifacts planted on PATH was executed")
})

test("HOME unset, empty or relative: one warning, no core call, unmanaged", async () => {
  for (const home of [undefined, "", "rel/home"]) {
    const { calls, run } = fakeRun(0)
    const { hooks, ctx } = fakeCtx()
    const e = { ...env, HOME: home }
    if (home === undefined) delete e.HOME
    const warnings = []
    const original = console.error
    console.error = (msg) => warnings.push(String(msg))
    let cleanup
    try {
      cleanup = await makeArtifactsPlugin({ run, env: e }).setup(ctx)
    } finally {
      console.error = original
    }
    assert.equal(cleanup, undefined)
    assert.deepEqual([Object.keys(hooks), calls], [[], []])
    assert.ok(warnings.some((w) => /HOME is (unset or empty|relative)/.test(w)), warnings.join("|"))
  }
})

test("parseExports reads both %q forms: backslash escapes and $'…' (non-ASCII under LANG=C)", () => {
  assert.deepEqual(parseExports("export A=/x\\ y\nnoise\nexport B=c"), { A: "/x y", B: "c" })
  assert.deepEqual(parseExports("export R=$'/r/raiz-a\\303\\247\\303\\243o/x y'\nexport T=$'a\\tb\\x41\\\\'"),
    { R: "/r/raiz-ação/x y", T: "a\tbA\\" })
  assert.throws(() => parseExports('export A="x"'), /unsupported value for A/)
})

test("real core under LANG=C with a non-ASCII root: managed session, TMPDIR decoded", async () => {
  const root = join(scratch, "raiz-ação")
  const { hooks, ctx } = fakeCtx()
  const cleanup = await makeArtifactsPlugin({ env: { ...env, LANG: "C", LC_ALL: "C", NEOGO_ARTIFACT_ROOT: root } }).setup(ctx)
  assert.equal(typeof cleanup, "function", "setup opened a managed session")
  const event = { command: "true", env: {} }
  await hooks["shell.create.before"](event)
  assert.ok(event.env.TMPDIR.startsWith(root + "/"), event.env.TMPDIR)
  assert.ok(event.env.UV_CACHE_DIR.startsWith(root + "/"), event.env.UV_CACHE_DIR)
  await cleanup()
})

// Fake core: records every call; `policy` answers with the given exit code.
function fakeRun(policyCode, overrides = {}) {
  const calls = []
  const run = async (args, { input = "", timeoutMs } = {}) => {
    calls.push({ args, input, timeoutMs })
    if (overrides[args[0]]) return overrides[args[0]]
    if (args[0] === "session-begin") return { code: 0, stdout: "id1\t/fake/scratch\n", stderr: "" }
    if (args[0] === "env") return { code: 0, stdout: "export NEOGO_ART_ID=s\n", stderr: "" }
    if (args[0] === "policy") return { code: policyCode, stdout: "", stderr: "policy broke" }
    return { code: 0, stdout: "", stderr: "" }
  }
  return { calls, run }
}

test("policy always gets --id (own session and launcher session)", async () => {
  for (const extra of [{}, { NEOGO_ART_ID: "launcher2/sub" }]) {
    const { calls, run } = fakeRun(0)
    const { hooks, ctx } = fakeCtx()
    await makeArtifactsPlugin({ run, env: { ...env, ...extra } }).setup(ctx)
    await hooks["tool.execute.before"]({ tool: "shell", id: "c", input: { command: "ls" } })
    const policy = calls.find((c) => c.args[0] === "policy")
    const at = policy.args.indexOf("--id")
    assert.ok(at > 0 && policy.args[at + 1], `--id with a value: ${policy.args.join(" ")}`)
    if (extra.NEOGO_ART_ID) assert.equal(policy.args[at + 1], "launcher2")
    assert.equal(policy.input, "ls")
  }
})

test("policy error or timeout (rc 1/2/124, not a deny) fails open: no throw, visible stderr warning", async () => {
  for (const code of [1, 2, 124]) {
    const { run } = fakeRun(code)
    const { hooks, ctx } = fakeCtx()
    await makeArtifactsPlugin({ run, env }).setup(ctx)
    const warnings = []
    const original = console.error
    console.error = (msg) => warnings.push(String(msg))
    try {
      const event = { tool: "shell", id: "c", input: { command: "rm -rf x" } }
      await hooks["tool.execute.before"](event)
      assert.deepEqual(event.input, { command: "rm -rf x" })
    } finally {
      console.error = original
    }
    assert.ok(warnings.some((w) => w.includes(`exit ${code}`) && w.includes("command not checked")), warnings.join("|"))
  }
})

test("setup never rejects: unreadable or failed core output fails open, warns, ends the session it opened", async () => {
  const cases = [
    { env: { code: 0, stdout: 'export TMPDIR="quoted"\n', stderr: "" } },
    { "session-begin": { code: 0, stdout: "no tab here\n", stderr: "" } },
    { "session-begin": { code: 124, stdout: "", stderr: "timed out after 3000 ms" } },
  ]
  for (const overrides of cases) {
    const { calls, run } = fakeRun(0, overrides)
    const { hooks, ctx } = fakeCtx()
    const warnings = []
    const original = console.error
    console.error = (msg) => warnings.push(String(msg))
    let cleanup
    try {
      cleanup = await makeArtifactsPlugin({ run, env }).setup(ctx)
    } finally {
      console.error = original
    }
    assert.equal(cleanup, undefined)
    assert.deepEqual(Object.keys(hooks), [])
    assert.ok(warnings.some((w) => w.includes("OpenCode runs unmanaged")), warnings.join("|"))
    const opened = !overrides["session-begin"]?.code
    assert.equal(calls.some((c) => c.args[0] === "session-end"), opened, JSON.stringify(overrides))
  }
})

test("runCore: a core slower than 3 s is killed and reported as exit 124", { timeout: 15000 }, async () => {
  const pidFile = join(scratch, "slow.pid")
  const home = fakeHome("slow-home", `#!/bin/sh\necho $$ > "${pidFile}"\nexec sleep 30\n`)
  const started = Date.now()
  const r = await runCore(["policy"], { bin: join(home, "bin", "neogo-artifacts"), input: "ls", env, timeoutMs: 3000 })
  const elapsed = Date.now() - started
  assert.equal(r.code, 124)
  assert.ok(elapsed >= 2900 && elapsed < 6000, `elapsed ${elapsed} ms`)
  const pid = Number(readFileSync(pidFile, "utf8"))
  await new Promise((done) => setTimeout(done, 200))
  assert.throws(() => process.kill(pid, 0), /ESRCH/, "the slow core was killed")
})

test("malformed events fail open: non-string workdir or subagent id warns, never calls the core, never throws", async () => {
  const { calls, run } = fakeRun(5)
  const { hooks, ctx } = fakeCtx()
  await makeArtifactsPlugin({ run, env }).setup(ctx)
  const before = calls.length
  const warnings = []
  const original = console.error
  console.error = (msg) => warnings.push(String(msg))
  try {
    for (const workdir of [42, { a: 1 }, ["x"]]) await hooks["tool.execute.before"]({ tool: "shell", id: "c", input: { command: "ls", workdir } })
    for (const id of [undefined, 7, { a: 1 }, ""]) await hooks["tool.execute.before"]({ tool: "subagent", id, input: {} })
  } finally {
    console.error = original
  }
  assert.equal(calls.length, before, JSON.stringify(calls.slice(before)))
  assert.equal(warnings.filter((w) => /not blocking OpenCode/.test(w)).length, 7, warnings.join("|"))
})

test("only policy is capped (3 s); workdir absent or relative reaches the core absolute", async () => {
  const { calls, run } = fakeRun(0)
  const { hooks, ctx } = fakeCtx()
  await makeArtifactsPlugin({ run, env }).setup(ctx)
  for (const workdir of [undefined, null, "sub/dir"]) await hooks["tool.execute.before"]({ tool: "shell", id: "c", input: { command: "ls", workdir } })
  await hooks["tool.execute.before"]({ tool: "subagent", id: "c1", input: {} })
  const cwds = calls.filter((c) => c.args[0] === "policy").map((c) => c.args[c.args.indexOf("--cwd") + 1])
  assert.deepEqual(cwds, [process.cwd(), process.cwd(), join(process.cwd(), "sub/dir")])
  for (const c of calls) assert.equal(c.timeoutMs, c.args[0] === "policy" ? 3000 : undefined, c.args[0])
})

test("cleanup is detached: returns well before a 6 s reap, which finishes after it", { timeout: 20000 }, async () => {
  const flag = join(scratch, "slow-reap.flag"), mark = join(scratch, "slow-reap.mark")
  const home = fakeHome("slow-reap-home", [
    "#!/bin/sh",
    `if [ -f "${flag}" ] && [ "$1" = session-end ]; then echo ended >> "${mark}"; fi`,
    `if [ -f "${flag}" ] && [ "$1" = reap ]; then sleep 6; echo reaped >> "${mark}"; fi`,
    `exec "${CORE}" "$@"`, ""].join("\n"))
  const { ctx } = fakeCtx()
  const cleanup = await makeArtifactsPlugin({ env: { ...env, HOME: home } }).setup(ctx)
  assert.equal(typeof cleanup, "function")
  writeFileSync(flag, "")
  const started = Date.now()
  await cleanup()
  const elapsed = Date.now() - started
  assert.ok(elapsed < 4000, `cleanup took ${elapsed} ms (a waited 6 s reap takes >= 6000)`)
  assert.equal(existsSync(mark) && readFileSync(mark, "utf8").includes("reaped"), false, "reap still running when cleanup returned")
  assert.ok(await waitFor(() => existsSync(mark) && readFileSync(mark, "utf8") === "ended\nreaped\n", 12000), "session-end, then the slow reap, ran to the end")
  rmSync(flag)
})

test("entry reap is detached: a 6 s reap never delays setup", { timeout: 20000 }, async () => {
  const home = fakeHome("slow-entry-reap-home", `#!/bin/sh\n[ "$1" = reap ] && exec sleep 6\nexec "${CORE}" "$@"\n`)
  const { ctx } = fakeCtx()
  const started = Date.now()
  const cleanup = await makeArtifactsPlugin({ env: { ...env, HOME: home } }).setup(ctx)
  const elapsed = Date.now() - started
  assert.equal(typeof cleanup, "function")
  assert.ok(elapsed < 3000, `setup waited ${elapsed} ms on the reap`)
  await cleanup()
})
