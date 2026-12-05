// Cursor artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never
// touches the real HOME, ~/.cursor or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
// NEOGO_TEST_CORE: run the same suite against another core build (e.g. a candidate fix).
const CORE = process.env.NEOGO_TEST_CORE || fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "cursor-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// hook EVENT [ENV] [ARGS] — runs the adapter as a registration would (node FILE [PID]).
function hook(event, env = {}, args = []) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("node", [ADAPTER, ...args], {
    input: typeof event === "string" ? event : JSON.stringify(event), encoding: "utf8", env: { ...base, ...env }, cwd: box })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const shell = (command, conversation = "s1") =>
  hook({ hook_event_name: "beforeShellExecution", conversation_id: conversation, command, cwd: box, sandbox: false })
const until = async (cond) => { for (let i = 0; i < 100 && !cond(); i++) await new Promise((res) => setTimeout(res, 50)) }

test("sessionStart registers the session with the PID the registration passes", () => {
  const r = hook({ hook_event_name: "sessionStart", session_id: "s1", conversation_id: "s1", is_background_agent: false },
    {}, [String(process.pid)])
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "", "no env/additional_context output")
  const s = row("s1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("sessionStart without a PID argument registers no harness PID (never guesses the parent)", () => {
  assert.equal(hook({ hook_event_name: "sessionStart", session_id: "s2" }, {}, ["$PPID"]).status, 0)
  assert.equal(row("s2")[12], "")
})

test("sessionStart under the launcher keeps the launcher's session", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = hook({ hook_event_name: "sessionStart", session_id: "cursor-uuid" }, { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("cursor-uuid"), undefined)
})

test("subagentStart registers the agent under the parent conversation and never answers", () => {
  const r = hook({ hook_event_name: "subagentStart", conversation_id: "sub-conv", parent_conversation_id: "s1",
    subagent_id: "ag1", subagent_type: "generalPurpose", task: "t" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "", "no permission output: the subagent is never denied here")
  assert.equal(row("s1", "ag1")[8], "active")
  assert.equal(row("sub-conv", "ag1"), undefined)
})

test("subagentStop (no subagent_id in Cursor's payload) calls nothing", () => {
  const h = stubCore('printf "%s\\n" "$@" > "$H/argv"')
  const r = hook({ hook_event_name: "subagentStop", conversation_id: "s1", subagent_type: "generalPurpose", status: "completed" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.throws(() => readFileSync(join(h, "argv")), "the core was not called")
})

test("beforeShellExecution denies pgrep -f in a loop with the core's reason, in Cursor's format", () => {
  const r = shell("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out).sort(), ["agent_message", "permission", "user_message"])
  assert.equal(out.permission, "deny")
  assert.match(out.agent_message, /^denied: .*neogo-artifacts procs --id s1/)
  assert.equal(out.user_message, out.agent_message)
})

test("beforeShellExecution denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "cursor", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  assert.equal(JSON.parse(shell(`rm -rf ${other}`).stdout).permission, "deny")
  const own = shell(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("beforeShellExecution allows a plain command; other events are ignored", () => {
  assert.equal(shell("ls -la && pgrep -f x").stdout, "")
  const r = hook({ hook_event_name: "preToolUse", conversation_id: "s1", tool_name: "Shell", tool_input: { command: "until pgrep -f x; do :; done" } })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
})

test("sessionEnd returns within 1 s and the detached end + reap ends the session and its agents", async () => {
  const sleeper = spawn("sleep", ["300"], { env: { ...base, NEOGO_ART_ID: "s1/ag1" }, stdio: "ignore" })
  const exited = new Promise((resolve) => sleeper.on("exit", resolve))
  const r = hook({ hook_event_name: "sessionEnd", session_id: "s1", reason: "completed", duration_ms: 1 })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `sessionEnd took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  await exited
  // The core ends the rows one by one: wait for both (the same bound), then assert both.
  await until(() => row("s1")?.[8] !== "active" && row("s1", "ag1")?.[8] !== "active")
  assert.notEqual(row("s1")?.[8], "active")
  assert.notEqual(row("s1", "ag1")?.[8], "active")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = hook({ hook_event_name: "beforeShellExecution", conversation_id: "s1", command: "until pgrep -f x; do :; done" },
    { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed input or an allow, and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8").replace(/^\s*\/\/.*$/gm, "")
  assert.equal(/updated_input|"allow"/.test(src), false)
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

test("beforeShellExecution always passes --id to policy (the conversation, even with no NEOGO_ART_ID)", () => {
  const h = stubCore('printf "%s\\n" "$@" > "$H/argv"')
  assert.equal(hook({ hook_event_name: "beforeShellExecution", conversation_id: "s9", command: "rm -rf x", cwd: box }, { HOME: h }).status, 0)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5), ["policy", "--id", "s9", "--cwd", box])
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const h = stubCore(`cat > /dev/null; echo "core broke" >&2; exit ${rc}`)
    const r = hook({ hook_event_name: "beforeShellExecution", conversation_id: "s9", command: "until pgrep -f x; do :; done" }, { HOME: h })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = hook({ hook_event_name: "beforeShellExecution", conversation_id: "s9", command: "ls" }, { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Cursor\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
})

test("sessionEnd: a slow session-end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('[ "$1" = session-end ] && { sleep 6; printf "%s\\n" "$@" > "$H/done"; }; exit 0')
  const r = hook({ hook_event_name: "sessionEnd", session_id: "s9" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `sessionEnd took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  for (let i = 0; i < 90 && !done; i++) {
    await new Promise((res) => setTimeout(res, 100))
    try { done = readFileSync(join(h, "done"), "utf8") } catch {}
  }
  assert.equal(done, "session-end\n--session\ns9\n", "session-end completed after the hook returned")
})

for (const [name, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`HOME ${name} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    mkdirSync(join(cwd, "bin"))
    mkdirSync(join(cwd, "home", "bin"), { recursive: true })
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    writeFileSync(join(cwd, "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    writeFileSync(join(cwd, "home", "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    const env = { ...base, HOME: value }
    if (value === undefined) delete env.HOME
    const r = spawnSync("node", [ADAPTER], { cwd, encoding: "utf8", env,
      input: JSON.stringify({ hook_event_name: "beforeShellExecution", conversation_id: "s9", command: "until pgrep -f x; do :; done" }) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Cursor/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{"]) {
  test(`payload ${payload} fails open with a warning, no stack trace`, () => {
    const r = hook(payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Cursor/)
    noStack(r)
  })
}

for (const ev of ["sessionEnd", "beforeShellExecution"]) {
  test(`an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook({ hook_event_name: ev, session_id: "s".repeat(300000), command: "ls" })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Cursor/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("a cwd that is not an absolute string never reaches policy: the hook's own cwd does", () => {
  for (const cwd of [5, null, ["/x"], { a: 1 }, "rel/dir", ""]) {
    const h = stubCore('printf "%s\\n" "$@" > "$H/argv"; cat > /dev/null')
    const r = hook({ hook_event_name: "beforeShellExecution", conversation_id: "s9", command: "ls", cwd }, { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    noStack(r)
    assert.equal(readFileSync(join(h, "argv"), "utf8").split("\n")[4], box, `cwd ${JSON.stringify(cwd)}`)
  }
})
