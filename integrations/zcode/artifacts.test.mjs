// ZCode artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never
// touches the real HOME, ~/.zcode or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "zcode-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// hook EVENT [ENV] [INPUT] — runs the adapter as a ZCode `process` hook does: argv, no shell,
// so the adapter's parent (the recorded harness PID) is this test process.
function hook(event, env = {}, input = JSON.stringify(event), cwd = box) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync(process.execPath, [ADAPTER], { input, encoding: "utf8", env: { ...base, ...env }, cwd })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const start = (session, source = "startup", env = {}) =>
  hook({ hook_event_name: "SessionStart", session_id: session, sessionId: session, source, cwd: box }, env)
const bash = (command, session = "s1", env = {}) =>
  hook({ hook_event_name: "PreToolUse", session_id: session, cwd: box, tool_name: "Bash", toolName: "Bash",
    tool_input: { command }, tool_use_id: "t1" }, env)
const sleep = (ms) => new Promise((res) => setTimeout(res, ms))
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("SessionStart registers the ZCode session with the harness PID (the hook's parent)", () => {
  const r = start("s1")
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const s = row("s1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("SessionStart after a compaction registers nothing (same session)", () => {
  const before = rows().length
  const r = start("c1", "compact")
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before)
  assert.equal(row("c1"), undefined)
})

test("SessionStart under the launcher keeps the launcher's session and harness PID", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = start("zcode-uuid", "startup", { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("zcode-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("no SessionEnd in ZCode: the next SessionStart's reap ends a session whose harness is gone", async () => {
  const dead = spawnSync("true").pid
  assert.equal(core(["session-begin", "--session", "gone", "--harness-pid", String(dead)],
    { NEOGO_TOOL: "zcode", NEOGO_PLAN: "hooks" }).status, 0)
  assert.equal(row("gone")[8], "active")
  const r = start("s2")
  assert.equal(r.status, 0, r.stderr)
  // The reap runs detached: bounded wait (5 s) for it to end the row.
  for (let i = 0; i < 100 && row("gone")?.[8] === "active"; i++) await sleep(50)
  assert.notEqual(row("gone")?.[8], "active")
  assert.equal(row("s2")[8], "active", "the live session stays")
})

test("PreToolUse denies pgrep -f in a loop with the core's reason, never a changed input", () => {
  const r = bash("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out), ["hookSpecificOutput"])
  assert.deepEqual(Object.keys(out.hookSpecificOutput).sort(), ["hookEventName", "permissionDecision", "permissionDecisionReason"])
  assert.equal(out.hookSpecificOutput.hookEventName, "PreToolUse")
  assert.equal(out.hookSpecificOutput.permissionDecision, "deny")
  assert.match(out.hookSpecificOutput.permissionDecisionReason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("PreToolUse denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "zcode", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  const denied = bash(`rm -rf ${other}`)
  assert.equal(JSON.parse(denied.stdout).hookSpecificOutput.permissionDecision, "deny")
  const own = bash(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("PreToolUse allows a plain command and ignores tools other than Bash and other events", () => {
  assert.equal(bash("ls -la && pgrep -f x").stdout, "")
  for (const ev of [
    { hook_event_name: "PreToolUse", session_id: "s1", tool_name: "Write", tool_input: { command: "rm -rf /" } },
    { hook_event_name: "Stop", session_id: "s1", stop_hook_active: false },
    { hook_event_name: "PostToolUse", session_id: "s1", tool_name: "Bash", tool_input: { command: "rm -rf /" } },
  ]) {
    const r = hook(ev)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.equal(r.stderr, "")
  }
  assert.equal(row("s1")[8], "active", "Stop is a turn end, not a session end")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = bash("until pgrep -f x; do :; done", "s1", { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed input and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8")
  assert.equal(new RegExp("updated" + "Input").test(src), false)
  assert.equal(/pgrep|while|until/.test(src.replace(/^\s*\/\/.*$/gm, "")), false)
})

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const argvOf = (body) => `printf '%s\\n' "$@" >> "$H/argv"\n${body}`

test("PreToolUse always passes --id to policy (the session, or NEOGO_ART_ID under the launcher)", () => {
  let h = stubCore(argvOf("exit 0"))
  assert.equal(bash("rm -rf x", "s9", { HOME: h }).status, 0)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5), ["policy", "--id", "s9", "--cwd", box])
  h = stubCore(argvOf("exit 0"))
  assert.equal(bash("rm -rf x", "s9", { HOME: h, NEOGO_ART_ID: "L7" }).status, 0)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 3), ["policy", "--id", "L7"])
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const h = stubCore('cat > /dev/null; echo "denied: should not count" ; echo "core broke" >&2; exit ' + rc)
    const r = bash("until pgrep -f x; do :; done", "s9", { HOME: h })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke \\(not blocking ZCode\\)`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = bash("ls", "s9", { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking ZCode\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
})

test("SessionStart: a slow reap (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore(argvOf('[ "$1" = reap ] && { sleep 6; echo done > "$H/reaped"; }; exit 0'))
  const r = start("s9", "startup", { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SessionStart took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  assert.match(readFileSync(join(h, "argv"), "utf8"), /^session-begin\n--session\ns9\n--harness-pid\n[0-9]+\n/)
  // Bounded wait (9 s): the detached core has no PID to wait on.
  let done = ""
  for (let i = 0; i < 90 && !done; i++) {
    await sleep(100)
    try { done = readFileSync(join(h, "reaped"), "utf8") } catch {}
  }
  assert.equal(done, "done\n", "the reap completed after the hook returned")
  assert.match(readFileSync(join(h, "argv"), "utf8"), /\nreap\n--json\n$/)
})

for (const [name, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`HOME ${name} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    mkdirSync(join(cwd, "home", "bin"), { recursive: true })
    mkdirSync(join(cwd, "bin"))
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    writeFileSync(join(cwd, "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    writeFileSync(join(cwd, "home", "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    const ev = { hook_event_name: "PreToolUse", session_id: "s9", tool_name: "Bash", tool_input: { command: "until pgrep -f x; do :; done" } }
    const r = hook(ev, { HOME: value }, JSON.stringify(ev), cwd)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking ZCode/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["", "null", "[]", "5", '"x"', "{", '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}']) {
  test(`payload ${JSON.stringify(payload).slice(0, 40)} fails open with a warning, no stack trace, no core call`, () => {
    const h = stubCore(argvOf("exit 5"))
    const r = hook(null, { HOME: h }, payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /(not a hook event|no session_id).*not blocking ZCode/)
    assert.throws(() => readFileSync(join(h, "argv")), "the core was never called")
    noStack(r)
  })
}

for (const ev of ["SessionStart", "PreToolUse"]) {
  test(`an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook({ hook_event_name: ev, session_id: "s".repeat(300000), source: "startup", tool_name: "Bash", tool_input: { command: "ls" } })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking ZCode/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("a cwd that is not an absolute string never reaches the core: the hook's own cwd goes instead", () => {
  for (const cwd of [{}, 7, null, ["/x"], "rel/dir", ""]) {
    const h = stubCore(argvOf("exit 0"))
    const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd, tool_name: "Bash",
      tool_input: { command: "rm -rf ../x" } }, { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(3, 5), ["--cwd", box], JSON.stringify(cwd))
  }
})

test("SessionStart under the launcher never calls session-begin (the launcher owns the session)", async () => {
  const h = stubCore(argvOf("exit 0"))
  assert.equal(start("zcode-uuid", "startup", { HOME: h, NEOGO_ART_ID: "L1" }).status, 0)
  const argv = () => { try { return readFileSync(join(h, "argv"), "utf8") } catch { return "" } }
  for (let i = 0; i < 60 && !argv().includes("reap"); i++) await sleep(50)
  assert.match(argv(), /^reap$/m, "the detached reap still runs")
  assert.doesNotMatch(argv(), /session-begin/)
})
