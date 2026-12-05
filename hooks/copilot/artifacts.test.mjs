// Copilot CLI artifact adapter: simulated camelCase hook payloads on stdin against the real
// core (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never touches
// the real HOME, ~/.copilot or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
// NEOGO_TEST_CORE: run against another core build (e.g. to bisect a core regression).
const CORE = process.env.NEOGO_TEST_CORE || fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "copilot-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// hook NAME EVENT [ENV] — runs the adapter as the registration does (exec node … <event>).
function hook(name, event, env = {}, opts = {}) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0" "$1"', ADAPTER, name], {
    input: typeof event === "string" ? event : JSON.stringify(event), encoding: "utf8",
    env: { ...base, ...env }, cwd: box, ...opts })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
// toolArgs as the official tutorial shows it: a JSON string.
const bash = (command, sessionId = "s1", env = {}) =>
  hook("preToolUse", { sessionId, timestamp: Date.now(), cwd: box, toolName: "bash", toolArgs: JSON.stringify({ command }) }, env)
const waitFor = async (cond, ms = 5000) => {
  for (let i = 0; i < ms / 50 && !cond(); i++) await new Promise((res) => setTimeout(res, 50))
}

test("sessionStart registers the Copilot session with the harness PID (the hook's parent)", () => {
  const r = hook("sessionStart", { sessionId: "s1", timestamp: Date.now(), cwd: box, source: "new" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const s = row("s1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("sessionStart under the launcher keeps the launcher's session and harness PID", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = hook("sessionStart", { sessionId: "copilot-uuid", source: "startup" }, { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("copilot-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("subagentStart/Stop with an agentId open and end the agent row, stopping its tagged processes", async () => {
  let r = hook("subagentStart", { sessionId: "s1", agentId: "ag1", agentName: "explore" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(row("s1", "ag1")[8], "active")
  const sleeper = spawn("sleep", ["300"], { env: { ...base, NEOGO_ART_ID: "s1/ag1" }, stdio: "ignore" })
  const exited = new Promise((resolve) => sleeper.on("exit", resolve))
  r = hook("subagentStop", { sessionId: "s1", agentId: "ag1", agentType: "explore", agentName: "explore" })
  assert.equal(r.status, 0, r.stderr)
  await exited
  await waitFor(() => row("s1", "ag1")[8] !== "active")
  assert.notEqual(row("s1", "ag1")[8], "active")
})

test("subagentStart without an agentId (as the reference lists it) calls nothing", () => {
  const before = rows().length
  const r = hook("subagentStart", { sessionId: "s1", agentName: "explore", transcriptPath: "/x" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stderr, "")
  assert.equal(rows().length, before)
})

test("preToolUse denies pgrep -f in a loop with the core's reason, in Copilot's format", () => {
  const r = bash("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out).sort(), ["permissionDecision", "permissionDecisionReason"])
  assert.equal(out.permissionDecision, "deny")
  assert.match(out.permissionDecisionReason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("preToolUse also reads toolArgs given as an object", () => {
  const r = hook("preToolUse", { sessionId: "s1", cwd: box, toolName: "bash",
    toolArgs: { command: "while pgrep -f x; do sleep 1; done" } })
  assert.equal(JSON.parse(r.stdout).permissionDecision, "deny")
})

test("preToolUse denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "copilot", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  assert.equal(JSON.parse(bash(`rm -rf ${other}`).stdout).permissionDecision, "deny")
  const own = bash(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("preToolUse allows a plain command and ignores tools other than bash", () => {
  assert.equal(bash("ls -la && pgrep -f x").stdout, "")
  const r = hook("preToolUse", { sessionId: "s1", toolName: "edit", toolArgs: JSON.stringify({ command: "rm -rf /" }) })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
})

test("sessionEnd returns within 1 s and the detached end + reap ends the session", async () => {
  const r = hook("sessionEnd", { sessionId: "s1", reason: "user_exit" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `sessionEnd took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  await waitFor(() => row("s1")?.[8] !== "active")
  assert.notEqual(row("s1")?.[8], "active")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = bash("until pgrep -f x; do :; done", "s1", { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits changed arguments and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8").replace(/^\s*\/\/.*$/gm, "")
  assert.equal(new RegExp("modified" + "Args|updated" + "Input").test(src), false)
  assert.equal(/pgrep|while|until/.test(src), false)
})

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("preToolUse always passes --id to policy (the session, even with no NEOGO_ART_ID)", () => {
  const h = stubCore('printf "%s\\n" "$@" > "$H/argv"')
  const r = bash("rm -rf x", "s9", { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 3), ["policy", "--id", "s9"])
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: exit 0, allowed, visible stderr warning`, () => {
    const r = bash("until pgrep -f x; do :; done", "s9", { HOME: stubCore(`cat > /dev/null; echo "core broke" >&2; exit ${rc}`) })
    assert.equal(r.status, 0, "a non-zero exit would make Copilot deny")
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("B1: a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = bash("ls", "s9", { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Copilot\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
})

for (const [label, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`B2: HOME ${label} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    mkdirSync(join(cwd, "bin"))
    mkdirSync(join(cwd, "home", "bin"), { recursive: true })
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    writeFileSync(join(cwd, "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    writeFileSync(join(cwd, "home", "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    const r = hook("preToolUse", { sessionId: "s9", toolName: "bash",
      toolArgs: JSON.stringify({ command: "until pgrep -f x; do :; done" }) }, { HOME: value }, { cwd })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Copilot/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{"]) {
  test(`B3: payload ${payload} fails open with a warning, no stack trace`, () => {
    const r = hook("preToolUse", payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Copilot/)
    noStack(r)
  })
}

test("B3: toolArgs that is not JSON fails open with a warning, no stack trace", () => {
  const r = hook("preToolUse", { sessionId: "s9", toolName: "bash", toolArgs: "{rm -rf" })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /toolArgs is not JSON.*not blocking Copilot/)
  noStack(r)
})

test("B3: an unknown or missing event name fails open with a warning", () => {
  for (const name of ["", "PreToolUse"]) {
    const r = hook(name, { sessionId: "s9" })
    assert.equal(r.status, 0)
    assert.match(r.stderr, /unknown event/)
  }
})

for (const ev of ["sessionEnd", "preToolUse"]) {
  test(`B3: an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook(ev, { sessionId: "s".repeat(300000), toolName: "bash", toolArgs: JSON.stringify({ command: "ls" }) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Copilot/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("subagentStop: a slow agent-end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('sleep 6; printf "%s\\n" "$@" > "$H/done"')
  const r = hook("subagentStop", { sessionId: "s9", agentId: "ag9" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `subagentStop took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  await waitFor(() => { try { done = readFileSync(join(h, "done"), "utf8") } catch {} return done }, 9000)
  assert.equal(done, "agent-end\n--session\ns9\n--agent\nag9\n", "agent-end completed after the hook returned")
})

test("a cwd that is not an absolute string never reaches policy: the hook's own cwd does", () => {
  for (const cwd of [5, null, ["/x"], { a: 1 }, "rel/dir", ""]) {
    const h = stubCore('printf "%s\\n" "$@" > "$H/argv"; cat > /dev/null')
    const r = hook("preToolUse", { sessionId: "s9", cwd, toolName: "bash", toolArgs: JSON.stringify({ command: "ls" }) }, { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    noStack(r)
    assert.equal(readFileSync(join(h, "argv"), "utf8").split("\n")[4], box, `cwd ${JSON.stringify(cwd)}`)
  }
})
