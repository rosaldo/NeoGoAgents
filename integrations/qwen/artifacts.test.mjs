// Qwen Code artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never
// touches the real HOME, ~/.qwen or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "qwen-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// hook EVENT [ENV] — runs the adapter as the registration does (sh -c 'exec node …').
function hook(event, env = {}) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], {
    input: JSON.stringify(event), encoding: "utf8", env: { ...base, ...env }, cwd: box })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const bash = (command, session = "s1") =>
  hook({ hook_event_name: "PreToolUse", session_id: session, cwd: box, tool_name: "run_shell_command", tool_input: { command } })

test("SessionStart registers the Qwen Code session with the harness PID (the hook's parent)", () => {
  const r = hook({ hook_event_name: "SessionStart", session_id: "s1", source: "startup", cwd: box })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const s = row("s1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("SessionStart under the launcher keeps the launcher's session and harness PID", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = hook({ hook_event_name: "SessionStart", session_id: "qwen-uuid", source: "startup" }, { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("qwen-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("SubagentStart registers the agent; SubagentStop ends it and stops its tagged processes", async () => {
  let r = hook({ hook_event_name: "SubagentStart", session_id: "s1", agent_id: "ag1", agent_type: "worker" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(row("s1", "ag1")[8], "active")
  const sleeper = spawn("sleep", ["300"], { env: { ...base, NEOGO_ART_ID: "s1/ag1" }, stdio: "ignore" })
  const exited = new Promise((resolve) => sleeper.on("exit", resolve))
  r = hook({ hook_event_name: "SubagentStop", session_id: "s1", agent_id: "ag1" })
  assert.equal(r.status, 0, r.stderr)
  await exited
  // agent-end runs detached: bounded wait (5 s) for it to end the row.
  for (let i = 0; i < 100 && row("s1", "ag1")[8] === "active"; i++) await new Promise((res) => setTimeout(res, 50))
  assert.notEqual(row("s1", "ag1")[8], "active")
})

test("PreToolUse denies pgrep -f in a loop with the core's reason, never a changed input", () => {
  const r = bash("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out.hookSpecificOutput).sort(), ["hookEventName", "permissionDecision", "permissionDecisionReason"])
  assert.equal(out.hookSpecificOutput.hookEventName, "PreToolUse")
  assert.equal(out.hookSpecificOutput.permissionDecision, "deny")
  assert.match(out.hookSpecificOutput.permissionDecisionReason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("PreToolUse denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "qwen", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  const denied = bash(`rm -rf ${other}`)
  assert.equal(JSON.parse(denied.stdout).hookSpecificOutput.permissionDecision, "deny")
  const own = bash(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("PreToolUse allows a plain command and ignores tools other than run_shell_command", () => {
  assert.equal(bash("ls -la && pgrep -f x").stdout, "")
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s1", tool_name: "write_file", tool_input: { command: "rm -rf /" } })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  // The payload carries the runtime id: a "Bash" tool_name is not Qwen Code's shell and is ignored.
  const alias = hook({ hook_event_name: "PreToolUse", session_id: "s1", tool_name: "Bash",
    tool_input: { command: "until pgrep -f x; do :; done" } })
  assert.equal(alias.stdout, "")
})

test("SessionEnd returns within 1 s and the detached end + reap ends the session", async () => {
  const r = hook({ hook_event_name: "SessionEnd", session_id: "s1", reason: "other" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `SessionEnd took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  // Bounded wait (5 s) for the detached child: it has no PID to wait on.
  for (let i = 0; i < 100 && row("s1")?.[8] === "active"; i++) await new Promise((res) => setTimeout(res, 50))
  assert.notEqual(row("s1")?.[8], "active")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s1", tool_name: "run_shell_command",
    tool_input: { command: "until pgrep -f x; do :; done" } }, { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed input and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8")
  assert.equal(new RegExp("updated" + "Input").test(src), false)
  assert.equal(/pgrep|while|until/.test(src.replace(/^\s*\/\/.*$/gm, "")), false)
})

// stubHome RC — a HOME whose neogo-artifacts records its argv and exits RC (a broken core).
function stubHome(rc) {
  const h = mkdtempSync(join(box, "stub."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"),
    `#!/bin/sh\ncat > /dev/null\nprintf '%s\\n' "$@" >> "${h}/argv"\necho "core broke" >&2\nexit ${rc}\n`, { mode: 0o755 })
  return h
}

test("PreToolUse always passes --id to policy (the session, even with no NEOGO_ART_ID)", () => {
  const h = stubHome(0)
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd: box, tool_name: "run_shell_command",
    tool_input: { command: "rm -rf x" } }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  const argv = readFileSync(join(h, "argv"), "utf8").split("\n")
  assert.deepEqual(argv.slice(0, 3), ["policy", "--id", "s9"])
})

test("PreToolUse: a non-string or relative cwd never reaches the core (the hook's own cwd does)", () => {
  for (const cwd of [{}, 5, null, ["/x"], "rel/dir", "", box]) {
    const h = stubHome(0)
    const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd, tool_name: "run_shell_command",
      tool_input: { command: "ls" } }, { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5),
      ["policy", "--id", "s9", "--cwd", box], `cwd ${JSON.stringify(cwd)}`)
  }
})

test("SessionStart under the launcher never calls session-begin (the launcher owns the session)", async () => {
  const h = stubHome(0)
  const r = hook({ hook_event_name: "SessionStart", session_id: "qwen-uuid", source: "startup" }, { HOME: h, NEOGO_ART_ID: "L9" })
  assert.equal(r.status, 0, r.stderr)
  await new Promise((res) => setTimeout(res, 300)) // the detached reap
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").filter((a) => /^[a-z-]+$/.test(a) && !a.startsWith("-")),
    ["reap"])
})

for (const rc of [1, 2]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd: box, tool_name: "run_shell_command",
      tool_input: { command: "until pgrep -f x; do :; done" } }, { HOME: stubHome(rc) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("B1: a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd: box, tool_name: "run_shell_command",
    tool_input: { command: "ls" } }, { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Qwen Code\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
})

for (const [name, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`B2: HOME ${name} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    mkdirSync(join(cwd, "bin"))
    mkdirSync(join(cwd, "home", "bin"), { recursive: true })
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    writeFileSync(join(cwd, "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    writeFileSync(join(cwd, "home", "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], { cwd, encoding: "utf8",
      env: { ...base, HOME: value }, input: JSON.stringify({ hook_event_name: "PreToolUse", session_id: "s9",
        tool_name: "run_shell_command", tool_input: { command: "until pgrep -f x; do :; done" } }) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Qwen Code/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{"]) {
  test(`B3: payload ${payload} fails open with a warning, no stack trace`, () => {
    const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], { input: payload, encoding: "utf8", env: base })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Qwen Code/)
    noStack(r)
  })
}

for (const ev of ["SessionEnd", "PreToolUse"]) {
  test(`B3: an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook({ hook_event_name: ev, session_id: "s".repeat(300000), tool_name: "run_shell_command", tool_input: { command: "ls" } })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Qwen Code/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("PreToolUse passes the command text verbatim on stdin", () => {
  const h = stubCore('cat > "$H/stdin"')
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", cwd: box, tool_name: "run_shell_command",
    tool_input: { command: "rm -rf 'x y'" } }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(readFileSync(join(h, "stdin"), "utf8"), "rm -rf 'x y'")
})

test("PreToolUse inside a subagent passes --id session/agent to policy", () => {
  const h = stubHome(0)
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", agent_id: "ag9", cwd: box,
    tool_name: "run_shell_command", tool_input: { command: "ls" } }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 3), ["policy", "--id", "s9/ag9"])
})

test("PreToolUse with a non-string command calls nothing (no policy on an undocumented shape)", () => {
  const h = stubHome(0)
  const r = hook({ hook_event_name: "PreToolUse", session_id: "s9", tool_name: "run_shell_command",
    tool_input: { command: ["rm", "-rf", "x"] } }, { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.throws(() => readFileSync(join(h, "argv")), "the core was not called")
})

test("SessionStart compact calls nothing; resume registers with the harness PID", () => {
  const h = stubHome(0)
  let r = hook({ hook_event_name: "SessionStart", session_id: "s9", source: "compact" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.throws(() => readFileSync(join(h, "argv")), "compact calls nothing")
  r = hook({ hook_event_name: "SessionStart", session_id: "s9", source: "resume" }, { HOME: h })
  assert.equal(r.status, 0)
  // argv is appended: session-begin (awaited) comes before the detached reap.
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5),
    ["session-begin", "--session", "s9", "--harness-pid", String(process.pid)])
})

test("SubagentStop: a slow agent-end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('sleep 6; printf "%s\\n" "$@" > "$H/done"')
  const r = hook({ hook_event_name: "SubagentStop", session_id: "s9", agent_id: "ag9" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SubagentStop took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  // Bounded wait (9 s): the detached core has no PID to wait on.
  let done = ""
  for (let i = 0; i < 90 && !done; i++) {
    await new Promise((res) => setTimeout(res, 100))
    try { done = readFileSync(join(h, "done"), "utf8") } catch {}
  }
  assert.equal(done, "agent-end\n--session\ns9\n--agent\nag9\n", "agent-end completed after the hook returned")
})
