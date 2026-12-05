// Vibe artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never
// touches the real HOME, ~/.vibe or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "vibe-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// Vibe payload envelope (docs.mistral.ai/vibe/code/cli/hooks): every event carries these.
const ev = (hook_event_name, extra = {}) => ({ hook_event_name, session_id: "s1", parent_session_id: null,
  transcript_path: join(box, "t.jsonl"), cwd: box, ...extra })

// hook EVENT [ENV] — runs the adapter as the registration does (sh -c 'exec node …').
function hook(event, env = {}) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], {
    input: typeof event === "string" ? event : JSON.stringify(event), encoding: "utf8", env: { ...base, ...env }, cwd: box })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const shell = (command, extra = {}, tool_name = "file_system.bash") =>
  hook(ev("pre_tool", { tool_name, tool_call_id: "call_1", tool_input: { command }, ...extra }))
const until = async (cond, tries = 100) => { for (let i = 0; i < tries && !cond(); i++) await new Promise((r) => setTimeout(r, 50)) }

test("session_start registers the Vibe session with the harness PID (the hook's parent)", () => {
  const r = hook(ev("session_start", { source: "startup", agent_name: "default", model: "m" }))
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const s = row("s1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("session_start under the launcher keeps the launcher's session and harness PID", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = hook(ev("session_start", { session_id: "vibe-uuid", source: "startup" }), { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("vibe-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("pre_tool agents.spawn registers the child under the main session", () => {
  const r = hook(ev("pre_tool", { tool_name: "agents.spawn", tool_call_id: "c2",
    tool_input: { name: "reviewer", message: "review", instructions: "x" } }))
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "", "never a decision on a spawn")
  assert.equal(row("s1", "reviewer")[8], "active")
})

test("pre_tool agents.spawn without a name registers nothing and warns", () => {
  const before = rows().length
  const r = hook(ev("pre_tool", { tool_name: "agents.spawn", tool_input: { message: "m" } }))
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.equal(rows().length, before)
  assert.match(r.stderr, /without tool_input\.name.*not blocking Vibe/)
})

test("pre_tool bash denies pgrep -f in a loop in Vibe's format, never a changed input", () => {
  const r = shell("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out).sort(), ["decision", "reason"])
  assert.equal(out.decision, "deny")
  assert.match(out.reason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("pre_tool process_start (background command) goes through the same policy", () => {
  for (const name of ["process.start", "process_start"]) {
    const out = JSON.parse(shell("while pgrep -f x; do :; done", {}, name).stdout)
    assert.equal(out.decision, "deny", name)
  }
})

test("pre_tool inside a subagent decides for the main session (parent_session_id)", () => {
  const r = shell("until pgrep -f my-server; do sleep 1; done", { session_id: "child-uuid", parent_session_id: "s1" })
  assert.match(JSON.parse(r.stdout).reason, /--id s1\b/)
})

test("pre_tool denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "vibe", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  assert.equal(JSON.parse(shell(`rm -rf ${other}`).stdout).decision, "deny")
  const own = shell(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("pre_tool allows a plain command and ignores tools that are not a shell", () => {
  assert.equal(shell("ls -la && pgrep -f x").stdout, "")
  const r = hook(ev("pre_tool", { tool_name: "file_system.write_file", tool_input: { command: "until pgrep -f x; do :; done" } }))
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
})

test("session_end returns within 1 s and the detached end + reap ends the session and its agents", async () => {
  const sleeper = spawn("sleep", ["300"], { env: { ...base, NEOGO_ART_ID: "s1/reviewer" }, stdio: "ignore" })
  const exited = new Promise((resolve) => sleeper.on("exit", resolve))
  const r = hook(ev("session_end", { reason: "exit" }))
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `session_end took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  await until(() => row("s1")?.[8] !== "active" && row("s1", "reviewer")?.[8] !== "active")
  assert.notEqual(row("s1")?.[8], "active")
  assert.notEqual(row("s1", "reviewer")?.[8], "active")
  await exited
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = hook(ev("pre_tool", { tool_name: "file_system.bash", tool_input: { command: "until pgrep -f x; do :; done" } }),
    { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed input and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8")
  assert.equal(/updated_?input|hook_specific_output/i.test(src), false)
  assert.equal(/pgrep|while|until/.test(src.replace(/^\s*\/\/.*$/gm, "")), false)
})

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const recordArgv = 'printf "%s\\n" "$@" > "$H/argv"'
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("pre_tool always passes --id to policy (the session, even with no NEOGO_ART_ID)", () => {
  const h = stubCore(recordArgv)
  const r = hook(ev("pre_tool", { session_id: "s9", tool_name: "file_system.bash", tool_input: { command: "rm -rf x" } }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 3), ["policy", "--id", "s9"])
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const h = stubCore(`cat > /dev/null; echo "core broke" >&2; exit ${rc}`)
    const r2 = hook(ev("pre_tool", { session_id: "s9", tool_name: "file_system.bash",
      tool_input: { command: "until pgrep -f x; do :; done" } }), { HOME: h })
    assert.equal(r2.status, 0)
    assert.equal(r2.stdout, "", "no decision: the command is allowed")
    assert.match(r2.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = hook(ev("pre_tool", { session_id: "s9", tool_name: "file_system.bash", tool_input: { command: "ls" } }), { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Vibe\)/)
  assert.throws(() => process.kill(Number(readFileSync(join(h, "pid"), "utf8")), 0), "the core was killed")
})

test("agent-begin is not capped at 3 s (only the decision is)", () => {
  const h = stubCore(`sleep 4; ${recordArgv}`)
  const r = hook(ev("pre_tool", { tool_name: "agents.spawn", tool_input: { name: "slow" } }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.doesNotMatch(r.stderr, /killed/)
  assert.equal(readFileSync(join(h, "argv"), "utf8"), "agent-begin\n--session\ns1\n--agent\nslow\n")
})

for (const [name, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`HOME ${name} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    mkdirSync(join(cwd, "bin"))
    mkdirSync(join(cwd, "home", "bin"), { recursive: true })
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    writeFileSync(join(cwd, "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    writeFileSync(join(cwd, "home", "bin", "neogo-artifacts"), planted, { mode: 0o755 })
    const env = { ...base }
    if (value === undefined) delete env.HOME; else env.HOME = value
    const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], { cwd, encoding: "utf8", env,
      input: JSON.stringify(ev("pre_tool", { tool_name: "file_system.bash", tool_input: { command: "until pgrep -f x; do :; done" } })) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Vibe/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{", ""]) {
  test(`payload ${JSON.stringify(payload)} fails open with a warning, no stack trace`, () => {
    const r = hook(payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Vibe/)
    noStack(r)
  })
}

test("a non-string tool_input.command is not sent to the policy", () => {
  const h = stubCore(`${recordArgv}; echo denied; exit 5`)
  const r = hook(ev("pre_tool", { tool_name: "file_system.bash", tool_input: { command: ["rm", "-rf", "/"] } }), { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.throws(() => readFileSync(join(h, "argv")), "the core was not called")
})

for (const name of ["session_end", "pre_tool"]) {
  test(`an argument too big for exec (E2BIG) in ${name} fails open, no stack, no install hint`, () => {
    const r = hook(ev(name, { session_id: "s".repeat(300000), tool_name: "file_system.bash", tool_input: { command: "ls" } }))
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Vibe/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("session_end: a slow session-end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore(`case "$1" in session-end) sleep 6; ${recordArgv.replace("argv", "done")} ;; esac`)
  const r = hook(ev("session_end", { session_id: "s9", reason: "exit" }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `session_end took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  await until(() => { try { done = readFileSync(join(h, "done"), "utf8") } catch {} return done }, 180)
  assert.equal(done, "session-end\n--session\ns9\n", "session-end completed after the hook returned")
})

test("policy rc 5 becomes Vibe's deny with the core's reason line, nothing else", () => {
  const h = stubCore('cat > /dev/null; echo "denied: stub reason"; exit 5')
  const r = hook(ev("pre_tool", { tool_name: "file_system.bash", tool_input: { command: "ls" } }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { decision: "deny", reason: "denied: stub reason" })
  assert.equal(r.stderr, "")
})

test("a cwd that is not an absolute string never reaches the core: the hook's own cwd goes instead", () => {
  for (const cwd of [{}, 7, null, ["/x"], "rel/dir", ""]) {
    const h = stubCore(recordArgv)
    const r2 = hook(ev("pre_tool", { tool_name: "bash", tool_input: { command: "rm -rf ../x" }, cwd }), { HOME: h })
    assert.equal(r2.status, 0, r2.stderr)
    assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(3, 5), ["--cwd", box], JSON.stringify(cwd))
  }
})

test("session_start under the launcher never calls session-begin (the launcher owns the session)", async () => {
  const h = stubCore('printf "%s\\n" "$@" >> "$H/argv"')
  assert.equal(hook(ev("session_start", { session_id: "vibe-uuid", source: "startup" }), { HOME: h, NEOGO_ART_ID: "L1" }).status, 0)
  const argv = () => { try { return readFileSync(join(h, "argv"), "utf8") } catch { return "" } }
  await until(() => argv().includes("reap"), 60)
  assert.match(argv(), /^reap$/m, "the detached reap still runs")
  assert.doesNotMatch(argv(), /session-begin/)
})
