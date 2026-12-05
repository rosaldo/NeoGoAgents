// Kimi Code artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root, plus stub
// cores for the failure paths. Never touches the real HOME, ~/.kimi-code or
// ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "kimi-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// Kimi's base payload fields (snake_case): hook_event_name, session_id, session_title, client_type, cwd.
const ev = (name, extra = {}) =>
  ({ hook_event_name: name, session_id: "s1", session_title: "t", client_type: "kimi_code_cli", cwd: box, ...extra })

// hook EVENT [ENV] [CWD] — runs the adapter as the registration does (Kimi: shell: true, `exec node …`).
function hook(event, env = {}, cwd = box) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], {
    input: typeof event === "string" ? event : JSON.stringify(event), encoding: "utf8", env: { ...base, ...env }, cwd })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const bash = (command, session = "s1", env = {}) =>
  hook(ev("PreToolUse", { session_id: session, tool_name: "Bash", tool_input: { command }, tool_call_id: "c1" }), env)
const waitFor = async (cond, tries = 100, ms = 50) => {
  for (let i = 0; i < tries && !cond(); i++) await new Promise((res) => setTimeout(res, ms))
}

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const recorder = (rc, out = "") => stubCore(`printf '%s\\n' "$@" >> "$H/argv"; cat > "$H/stdin"; printf '%s' '${out}'; echo "core broke" >&2; exit ${rc}`)
const argv = (h) => { try { return readFileSync(join(h, "argv"), "utf8") } catch { return "" } }
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("SessionStart registers the Kimi session with the harness PID (the hook's parent)", () => {
  const r = hook(ev("SessionStart", { source: "startup", model: "m", profile: "p" }))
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
  const r = hook(ev("SessionStart", { session_id: "kimi-uuid", source: "resume" }), { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("kimi-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("SessionStart runs reap detached: a slow reap (6 s) does not hold the hook", async () => {
  const h = stubCore('[ "$1" = reap ] && { sleep 6; printf "%s\\n" "$@" > "$H/reaped"; }; exit 0')
  const r = hook(ev("SessionStart", { source: "startup" }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SessionStart took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  await waitFor(() => { try { done = readFileSync(join(h, "reaped"), "utf8") } catch {} return done }, 90, 100)
  assert.equal(done, "reap\n--json\n")
})

test("PreToolUse denies pgrep -f in a loop with the core's reason, never a changed input (real core)", () => {
  const r = bash("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  assert.notEqual(r.stdout, "", `no decision; stderr: ${r.stderr}`)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out), ["hookSpecificOutput"])
  assert.deepEqual(Object.keys(out.hookSpecificOutput).sort(), ["permissionDecision", "permissionDecisionReason"])
  assert.equal(out.hookSpecificOutput.permissionDecision, "deny")
  assert.match(out.hookSpecificOutput.permissionDecisionReason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("PreToolUse denies a recursive rm into another live session, allows its own scratch (real core)", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "kimi", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  const denied = bash(`rm -rf ${other}`)
  assert.notEqual(denied.stdout, "", `no decision; stderr: ${denied.stderr}`)
  assert.equal(JSON.parse(denied.stdout).hookSpecificOutput.permissionDecision, "deny")
  const own = bash(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("PreToolUse: core rc 5 becomes Kimi's deny with the core's line as the reason (stub core)", () => {
  const h = recorder(5, "denied: because")
  const r = bash("rm -rf x", "s9", { HOME: h })
  assert.equal(r.status, 0)
  assert.deepEqual(JSON.parse(r.stdout),
    { hookSpecificOutput: { permissionDecision: "deny", permissionDecisionReason: "denied: because" } })
})

test("PreToolUse always passes --id and --cwd to policy and the command on stdin", () => {
  const h = recorder(0)
  const r = bash("rm -rf x", "s9", { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.equal(argv(h), `policy\n--id\ns9\n--cwd\n${box}\n`)
  assert.equal(readFileSync(join(h, "stdin"), "utf8"), "rm -rf x")
})

test("PreToolUse: a non-string or relative cwd never reaches the core (the hook's own cwd does)", () => {
  for (const cwd of [{}, 5, null, ["/x"], "rel/dir", ""]) {
    const h = recorder(0)
    const r = hook(ev("PreToolUse", { session_id: "s9", tool_name: "Bash", tool_input: { command: "ls" }, cwd }), { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    assert.equal(argv(h), `policy\n--id\ns9\n--cwd\n${box}\n`, `cwd ${JSON.stringify(cwd)}`)
  }
})

test("PreToolUse under the launcher passes the launcher's id, not Kimi's session_id", () => {
  const h = recorder(0)
  bash("ls", "kimi-uuid", { HOME: h, NEOGO_ART_ID: "L7" })
  assert.deepEqual(argv(h).split("\n").slice(0, 3), ["policy", "--id", "L7"])
})

test("PreToolUse ignores tools other than Bash and a non-string command (no core call)", () => {
  const h = recorder(5, "denied: x")
  for (const e of [ev("PreToolUse", { tool_name: "Write", tool_input: { command: "rm -rf /" } }),
    ev("PreToolUse", { tool_name: "Bash", tool_input: { command: ["rm", "-rf", "/"] } }),
    ev("PreToolUse", { tool_name: "Bash" })]) {
    const r = hook(e, { HOME: h })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
  }
  assert.equal(argv(h), "")
})

test("SubagentStart/SubagentStop call nothing: no per-run agent id, granularity is the session", () => {
  const h = recorder(0)
  for (const name of ["SubagentStart", "SubagentStop"]) {
    const r = hook(ev(name, { agent_name: "coder", prompt: "p", response: "r" }), { HOME: h })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
  }
  assert.equal(argv(h), "")
})

test("SessionEnd returns within 1 s and the detached end + reap ends the session (real core)", async () => {
  const r = hook(ev("SessionEnd", { reason: "exit" }))
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `SessionEnd took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  await waitFor(() => row("s1")?.[8] !== "active")
  assert.notEqual(row("s1")?.[8], "active")
})

test("SessionEnd: a slow session-end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('sleep 6; printf "%s\\n" "$@" >> "$H/done"')
  const r = hook(ev("SessionEnd", { session_id: "s9", reason: "archive" }), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SessionEnd took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  await waitFor(() => { try { done = readFileSync(join(h, "done"), "utf8") } catch {} return done.includes("reap") }, 150, 100)
  assert.equal(done, "session-end\n--session\ns9\nreap\n", "session-end then reap, after the hook returned")
})

test("SessionEnd: the detached core survives Kimi killing the hook's process group", async () => {
  const h = stubCore('sleep 1; printf "%s\\n" "$@" >> "$H/done"')
  // Kimi spawns hooks in their own process group and kills that group on timeout.
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], { detached: true, encoding: "utf8",
    env: { ...base, HOME: h }, cwd: box, input: JSON.stringify(ev("SessionEnd", { session_id: "s9", reason: "exit" })) })
  assert.equal(r.status, 0, r.stderr)
  try { process.kill(-r.pid, "SIGKILL") } catch {}
  let done = ""
  await waitFor(() => { try { done = readFileSync(join(h, "done"), "utf8") } catch {} return done.includes("reap") }, 60, 100)
  assert.equal(done, "session-end\n--session\ns9\nreap\n")
})

test("SessionEnd under the launcher only reaps (the launcher owns the session end)", async () => {
  const h = stubCore('printf "%s\\n" "$@" >> "$H/argv"')
  hook(ev("SessionEnd", { reason: "exit" }), { HOME: h, NEOGO_ART_ID: "L1" })
  await waitFor(() => argv(h))
  assert.equal(argv(h), "reap\n")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = bash("until pgrep -f x; do :; done", "s1", { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const r = bash("until pgrep -f x; do :; done", "s9", { HOME: recorder(rc) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = bash("ls", "s9", { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Kimi\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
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
    const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], { cwd, encoding: "utf8", env,
      input: JSON.stringify(ev("PreToolUse", { tool_name: "Bash", tool_input: { command: "until pgrep -f x; do :; done" } })) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Kimi/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{", ""]) {
  test(`payload ${JSON.stringify(payload)} fails open with a warning, no stack trace`, () => {
    const r = hook(payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Kimi/)
    noStack(r)
  })
}

test("an event with no session_id and no NEOGO_ART_ID does nothing", () => {
  const h = recorder(5, "denied: x")
  const r = hook({ hook_event_name: "PreToolUse", tool_name: "Bash", tool_input: { command: "rm -rf x" } }, { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.equal(argv(h), "")
})

for (const name of ["SessionStart", "SessionEnd", "PreToolUse"]) {
  test(`an argument too big for exec (E2BIG) in ${name} fails open, no stack, no install hint`, () => {
    const r = hook(ev(name, { session_id: "s".repeat(300000), tool_name: "Bash", tool_input: { command: "ls" } }))
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Kimi/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("the adapter never emits a changed input and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8").replace(/^\s*\/\/.*$/gm, "")
  assert.equal(new RegExp("updated" + "Input").test(src), false)
  assert.equal(/pgrep|while|until|shell:\s*true/.test(src), false)
})
