// OpenClaw artifact plugin tests: a simulated `api.on` registry drives every hook, against the
// REAL core (scripts/artifacts.sh as $HOME/bin/neogo-artifacts under a fake HOME and a private
// NEOGO_ARTIFACT_ROOT) and against a recording fake core for exit codes the real one won't give.
import test from "node:test"
import assert from "node:assert/strict"
import { execFileSync, spawn } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import { idOf, makeArtifactsPlugin, runCore } from "./artifacts.mjs"

const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const scratch = mkdtempSync(join(tmpdir(), "openclaw-artifacts-"))
const home = join(scratch, "home")
mkdirSync(join(home, "bin"), { recursive: true })
symlinkSync(CORE, join(home, "bin", "neogo-artifacts"))
const env = { ...process.env, HOME: home, NEOGO_ARTIFACT_ROOT: join(scratch, "root") }
for (const key of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete env[key]
test.after(() => rmSync(scratch, { recursive: true, force: true }))

const core = (...args) => execFileSync(join(home, "bin", "neogo-artifacts"), args,
  { env: { ...env, NEOGO_TOOL: "openclaw", NEOGO_PLAN: "temp" }, encoding: "utf8" })
const rows = () => JSON.parse(core("status", "--json"))
async function waitFor(check, ms = 15000) {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 100))) if (check()) return true
  return check()
}

function load(extra = {}, opts = {}) {
  const hooks = {}
  const api = { on: (name, handler, options) => { hooks[name] = { handler, options } } }
  makeArtifactsPlugin({ env: { ...env, ...extra }, ...opts }).register(api)
  const fire = (name, event, ctx) => hooks[name].handler(event, ctx)
  return { hooks, fire }
}

async function captureStderr(fn) {
  const lines = [], original = process.stderr.write.bind(process.stderr)
  process.stderr.write = (chunk) => { lines.push(String(chunk)); return true }
  try { return { result: await fn(), lines } } finally { process.stderr.write = original }
}

// Fake core in its own fake HOME: logs "argv|stdin" per call; policy exits $FAKE_POLICY_RC.
const fakeHome = join(scratch, "fake-home"), log = join(scratch, "fake.log")
mkdirSync(join(fakeHome, "bin"), { recursive: true })
writeFileSync(join(fakeHome, "bin", "neogo-artifacts"), [
  "#!/bin/sh",
  'in=""; [ "$1" = policy ] && in=$(cat)',
  `printf '%s|%s\\n' "$*" "$in" >> "${log}"`,
  '[ "$1" = policy ] && { echo "fake reason"; exit "${FAKE_POLICY_RC:-0}"; }',
  "exit 0", ""].join("\n"), { mode: 0o755 })
const fakeCalls = () => (existsSync(log) ? readFileSync(log, "utf8").trim().split("\n").filter(Boolean) : [])
const resetFake = () => rmSync(log, { force: true })
const exec = (command, extra = {}) => ({ toolName: "exec", params: { command, ...extra }, toolCallId: "t1" })

test("register: the five hooks; exec gate matched to `exec`, host timeout above the 3 s policy cap", () => {
  const { hooks } = load()
  assert.deepEqual(Object.keys(hooks).sort(), ["before_tool_call", "session_end", "session_start", "subagent_ended", "subagent_spawned"])
  assert.deepEqual(hooks.before_tool_call.options.matcher, ["exec"])
  assert.ok(hooks.before_tool_call.options.timeoutMs > 3000)
})

test("session_start: entry reap (detached) and session-begin with the gateway PID", async () => {
  const stale = core("begin", "--kind", "scratch", "--owner", "t", "--purpose", "stale").split("\t")[0]
  core("end", stale)
  const { fire } = load()
  await fire("session_start", {}, { sessionId: "s:1", sessionKey: "agent:main:main" })
  const own = rows().find((r) => r.session === idOf("s:1") && r.status === "active")
  assert.ok(own, "session-begin registered the session scratch")
  assert.equal(own.harness_pid ?? String(process.pid), String(process.pid))
  assert.ok(await waitFor(() => !rows().some((r) => r.id === stale)), "entry reap removed the ended entry")
})

test("before_tool_call: core deny becomes { block, blockReason }; allowed returns nothing and params stay untouched", async () => {
  const { fire } = load()
  const ctx = { sessionId: "s2", sessionKey: "k2" }
  await fire("session_start", {}, ctx)
  const denied = await fire("before_tool_call", exec("while pgrep -f x; do sleep 1; done"), ctx)
  assert.equal(denied.block, true)
  assert.match(denied.blockReason, /pgrep -f/)
  assert.equal("params" in denied, false, "never returns rewritten params")
  const ok = exec("pgrep x", { workdir: "/" })
  assert.equal(await fire("before_tool_call", ok, ctx), undefined)
  assert.deepEqual(ok.params, { command: "pgrep x", workdir: "/" })
})

test("before_tool_call: recursive rm into a live other session's scratch is denied, own scratch is not", async () => {
  const other = core("session-begin", "--session", "other", "--harness-pid", String(process.pid)).trim().split("\t")[1]
  const { fire } = load()
  const ctx = { sessionId: "s3" }
  await fire("session_start", {}, ctx)
  const mine = rows().find((r) => r.session === "oc-s3" && r.status === "active").path
  assert.match((await fire("before_tool_call", exec(`rm -rf ${other}`), ctx)).blockReason, /live session\/agent 'other'/)
  assert.equal(await fire("before_tool_call", exec(`rm -rf ${mine}/x`), ctx), undefined)
})

test("subagents: agent-begin on spawn, the child's exec checked as parent/child, agent-end detached on end", async () => {
  const { fire } = load()
  await fire("session_start", {}, { sessionId: "s4" })
  await fire("subagent_spawned", { childSessionKey: "agent:main:subagent:abc", runId: "r" }, { sessionId: "s4" })
  const agent = idOf("agent:main:subagent:abc")
  const entry = () => rows().find((r) => r.session === "oc-s4" && r.agent === agent)
  assert.equal(entry()?.status, "active")
  const child = spawn("sleep", ["300"], { env: { ...env, NEOGO_ART_ID: `oc-s4/${agent}` }, stdio: "ignore" })
  try {
    // subagent_ended carries no parent: the plugin remembers it from the spawn.
    fire("subagent_ended", { targetSessionKey: "agent:main:subagent:abc", outcome: "ok" }, {})
    assert.ok(await waitFor(() => entry()?.status !== "active" && (child.exitCode !== null || child.signalCode !== null)), "agent ended and its tagged process stopped")
  } finally {
    child.kill("SIGKILL")
  }
})

test("child exec id = parent/child (fake core)", async () => {
  resetFake()
  const { fire } = load({ HOME: fakeHome })
  await fire("subagent_spawned", { childSessionKey: "c:1" }, { sessionId: "p1" })
  await fire("before_tool_call", exec("ls"), { sessionId: "child-sid", sessionKey: "c:1" })
  assert.ok(fakeCalls().some((c) => c.startsWith(`policy --id oc-p1/${idOf("c:1")} --cwd `)), fakeCalls().join("\n"))
})

test("session_end: returns at once (detached), then session-end and reap run to the end", { timeout: 20000 }, async () => {
  const dir = join(scratch, "slow-home")
  mkdirSync(join(dir, "bin"), { recursive: true })
  const mark = join(scratch, "slow.mark")
  writeFileSync(join(dir, "bin", "neogo-artifacts"), [
    "#!/bin/sh",
    `[ "$1" = session-end ] && echo ended >> "${mark}"`,
    `[ "$1" = reap ] && [ -f "${mark}" ] && { sleep 4; echo reaped >> "${mark}"; }`,
    `exec "${CORE}" "$@"`, ""].join("\n"), { mode: 0o755 })
  const { fire } = load({ HOME: dir })
  await fire("session_start", {}, { sessionId: "s5" })
  const path = rows().find((r) => r.session === "oc-s5" && r.status === "active").path
  const started = Date.now()
  await fire("session_end", { reason: "shutdown" }, { sessionId: "s5" })
  assert.ok(Date.now() - started < 2000, "session_end handler did not wait (a waited 4 s reap takes >= 4000 ms)")
  assert.equal(existsSync(mark) && readFileSync(mark, "utf8").includes("reaped"), false)
  assert.ok(await waitFor(() => existsSync(mark) && readFileSync(mark, "utf8") === "ended\nreaped\n" && !existsSync(path), 15000),
    "session ended, then the slow reap removed its scratch")
})

test("launched by neogo-artifacts exec: no session-begin/end, policy --id = NEOGO_ART_ID", async () => {
  resetFake()
  const { fire } = load({ HOME: fakeHome, NEOGO_ART_ID: "launch1/sub" })
  await fire("session_start", {}, { sessionId: "x" })
  await fire("before_tool_call", exec("ls"), { sessionId: "x" })
  await fire("subagent_spawned", { childSessionKey: "c" }, { sessionId: "x" })
  await fire("session_end", {}, { sessionId: "x" })
  await waitFor(() => fakeCalls().filter((c) => c.startsWith("reap")).length >= 2, 5000)
  const calls = fakeCalls()
  assert.equal(calls.some((c) => /^session-(begin|end)/.test(c)), false, calls.join("\n"))
  assert.ok(calls.some((c) => c.startsWith("policy --id launch1/sub ")))
  assert.ok(calls.some((c) => c.startsWith("agent-begin --session launch1 --agent oc-c")))
})

test("policy always gets --id and the command on stdin", async () => {
  resetFake()
  const { fire } = load({ HOME: fakeHome })
  await fire("before_tool_call", exec("echo  hi"), { sessionId: "s6" })
  const policy = fakeCalls().find((c) => c.startsWith("policy"))
  assert.match(policy, /^policy --id oc-s6 --cwd \S+\|echo {2}hi$/)
})

test("fail-open: policy rc 1/2/4 warns on stderr and returns no decision; never throws", async () => {
  for (const rc of ["1", "2", "4"]) {
    const { fire } = load({ HOME: fakeHome, FAKE_POLICY_RC: rc })
    const { result, lines } = await captureStderr(() => fire("before_tool_call", exec("rm -rf x"), { sessionId: "s7" }))
    assert.equal(result, undefined)
    assert.ok(lines.some((l) => l.includes(`exit ${rc}`) && l.includes("not blocking OpenClaw")), lines.join("|"))
  }
  const { fire } = load({ HOME: fakeHome, FAKE_POLICY_RC: "5" })
  assert.deepEqual(await fire("before_tool_call", exec("x"), { sessionId: "s7" }), { block: true, blockReason: "fake reason" })
})

test("fail-open: core missing, spawn throwing (E2BIG) — no decision, one warning, no stack", async () => {
  const { fire } = load({ HOME: join(scratch, "empty-home") })
  const missing = await captureStderr(() => fire("before_tool_call", exec("ls"), { sessionId: "s8" }))
  assert.equal(missing.result, undefined)
  assert.ok(missing.lines.some((l) => l.includes("not found")), missing.lines.join("|"))
  const e2big = load({}, { spawnImpl: () => { throw Object.assign(new Error("spawn E2BIG"), { code: "E2BIG" }) } })
  const big = await captureStderr(async () => [
    await e2big.fire("before_tool_call", exec("x".repeat(10)), { sessionId: "s8" }),
    e2big.fire("session_end", {}, { sessionId: "s8" }),
  ])
  assert.deepEqual(big.result, [undefined, undefined])
  assert.ok(big.lines.some((l) => l.includes("E2BIG")) && !big.lines.some((l) => l.includes("    at ")), big.lines.join("|"))
})

test("timeout: a policy slower than the cap is killed and the call goes on (fail-open)", { timeout: 15000 }, async () => {
  const dir = join(scratch, "slow-policy-home")
  mkdirSync(join(dir, "bin"), { recursive: true })
  const pidFile = join(scratch, "slow.pid")
  writeFileSync(join(dir, "bin", "neogo-artifacts"), `#!/bin/sh\necho $$ > "${pidFile}"\nexec sleep 30\n`, { mode: 0o755 })
  const { fire } = load({ HOME: dir })
  const started = Date.now()
  const { result, lines } = await captureStderr(() => fire("before_tool_call", exec("ls"), { sessionId: "s9" }))
  const elapsed = Date.now() - started
  assert.equal(result, undefined)
  assert.ok(elapsed >= 2900 && elapsed < 10000, `elapsed ${elapsed} ms (an unkilled core sleeps 30 s)`)
  assert.ok(lines.some((l) => l.includes("killed")), lines.join("|"))
  await new Promise((r) => setTimeout(r, 200))
  assert.throws(() => process.kill(Number(readFileSync(pidFile, "utf8")), 0), /ESRCH/, "the slow core was killed")
})

test("payload validation: null/malformed events never throw and never reach the core", async () => {
  resetFake()
  const { fire } = load({ HOME: fakeHome })
  const { lines } = await captureStderr(async () => {
    for (const event of [null, undefined, [], "x", { toolName: "exec" }, { toolName: "exec", params: null },
      { toolName: "exec", params: { command: 42 } }, { toolName: "read", params: { command: "ls" } }]) {
      assert.equal(await fire("before_tool_call", event, null), undefined)
    }
  })
  assert.deepEqual(lines, [], "rejected by validation, not by an exception caught on the way to the core")
  await captureStderr(async () => {
    await fire("session_start", null, null)
    await fire("subagent_spawned", null, null)
    fire("subagent_ended", null, null)
    fire("session_end", null, null)
  })
  await new Promise((r) => setTimeout(r, 300))
  assert.equal(fakeCalls().some((c) => !c.startsWith("reap")), false, fakeCalls().join("\n"))
})

test("HOME unset or relative: no hook registered, one warning, nothing run from the cwd", async () => {
  for (const HOME of [undefined, "", "rel/home"]) {
    const extra = { ...env, HOME }
    if (HOME === undefined) delete extra.HOME
    const hooks = {}
    const { lines } = await captureStderr(() =>
      makeArtifactsPlugin({ env: extra, spawnImpl: () => assert.fail("spawned") }).register({ on: (n) => { hooks[n] = 1 } }))
    assert.deepEqual(Object.keys(hooks), [])
    assert.ok(lines.some((l) => l.includes("HOME is")), lines.join("|"))
  }
})

test("runCore: argv array, no shell — metacharacters reach the core as plain words", async () => {
  resetFake()
  const r = await runCore(join(fakeHome, "bin", "neogo-artifacts"), ["agent-begin", "$(touch pwned)", ";ls"], { env })
  assert.equal(r.code, 0)
  assert.ok(fakeCalls()[0].startsWith("agent-begin $(touch pwned) ;ls|"))
})

test("subagent_ended returns at once: a slow agent-end (grace) runs detached, never awaited", { timeout: 15000 }, async () => {
  const dir = join(scratch, "slow-end-home"), mark = join(scratch, "slow-end.mark")
  mkdirSync(join(dir, "bin"), { recursive: true })
  writeFileSync(join(dir, "bin", "neogo-artifacts"),
    `#!/bin/sh\n[ "$1" = agent-end ] && { sleep 3; echo "$*" >> "${mark}"; }\nexit 0\n`, { mode: 0o755 })
  const { fire } = load({ HOME: dir })
  await fire("subagent_spawned", { childSessionKey: "slow" }, { sessionId: "p2" })
  const started = Date.now()
  await fire("subagent_ended", { targetSessionKey: "slow" }, {})
  assert.ok(Date.now() - started < 1500, `subagent_ended waited ${Date.now() - started} ms (a waited 3 s agent-end takes >= 3000)`)
  assert.ok(await waitFor(() => existsSync(mark), 8000), "the detached agent-end still ran to the end")
  assert.equal(readFileSync(mark, "utf8"), "agent-end --session oc-p2 --agent oc-slow\n")
})

test("before_tool_call: an unexpected throw on the way to the core fails open (a throw would BLOCK in OpenClaw)", async () => {
  // A payload whose params getter throws: only the outer catch keeps it from blocking.
  const { fire } = load({ HOME: fakeHome })
  const event = { toolName: "exec", get params() { throw new Error("boom") } }
  const { result, lines } = await captureStderr(() => fire("before_tool_call", event, { sessionId: "s10" }))
  assert.equal(result, undefined)
  assert.equal(lines.length, 1, lines.join("|"))
  assert.match(lines[0], /policy not checked \(boom\) .*not blocking OpenClaw/)
  assert.doesNotMatch(lines[0], /\n\s+at /)
})

test("runCore never rejects and leaves no timer behind when the child cannot be wired", { timeout: 5000 }, async () => {
  const r = await runCore("/x", ["policy"], { timeoutMs: 100, spawnImpl: () => ({}) })
  assert.equal(r.code, 127)
  await new Promise((res) => setTimeout(res, 300)) // a leftover timer would throw here (uncaught)
})

test("ids: distinct OpenClaw keys never collapse into one core id; a plain key stays readable", () => {
  assert.equal(idOf("abc-1.x"), "oc-abc-1.x")
  assert.notEqual(idOf("a:b"), idOf("a-b"))
  assert.notEqual(idOf("a:b"), idOf("a/b"))
  assert.match(idOf("agent:main:x"), /^oc-agent-main-x-[0-9a-f]{8}$/)
  for (const bad of [undefined, null, "", 5, {}]) assert.equal(idOf(bad), "")
})

test("before_tool_call: --cwd is always absolute (a relative workdir resolves, a non-string one is ignored)", async () => {
  for (const [workdir, expected] of [["sub/dir", join(process.cwd(), "sub/dir")], [{}, process.cwd()], [5, process.cwd()], ["/abs", "/abs"]]) {
    resetFake()
    const { fire } = load({ HOME: fakeHome })
    await fire("before_tool_call", exec("ls", { workdir }), { sessionId: "s11" })
    assert.equal(fakeCalls().find((c) => c.startsWith("policy")), `policy --id oc-s11 --cwd ${expected}|ls`)
  }
})
