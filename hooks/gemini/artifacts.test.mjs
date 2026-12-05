// Gemini CLI artifact adapter: simulated hook payloads on stdin against the real core
// (scripts/artifacts.sh copied to a fake HOME/bin), under a sandbox root. Never
// touches the real HOME, ~/.gemini or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "gemini-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN", "GEMINI_PROJECT_DIR"]) delete base[k]

// hook EVENT [ENV] [CWD] — runs the adapter as the registration does (node … "$PPID", via a shell).
function hook(event, env = {}, cwd = box, input = JSON.stringify(event)) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0" "$PPID"', ADAPTER], {
    input, encoding: "utf8", env: { ...base, ...env }, cwd })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const shell = (command, session = "s1", extra = {}) => hook({ hook_event_name: "BeforeTool", session_id: session,
  cwd: box, tool_name: "run_shell_command", tool_input: { command, ...extra } })
const waitFor = async (cond, tries = 100, ms = 50) => {
  for (let i = 0; i < tries && !cond(); i++) await new Promise((res) => setTimeout(res, ms))
}

test("SessionStart registers the Gemini session with the harness PID ($PPID of the registration shell)", () => {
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
  const r = hook({ hook_event_name: "SessionStart", session_id: "gemini-uuid", source: "resume" }, { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("gemini-uuid"), undefined)
})

test("BeforeTool denies pgrep -f in a loop with the core's reason, in Gemini's format, never a changed input", () => {
  const r = shell("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out).sort(), ["decision", "reason"])
  assert.equal(out.decision, "deny")
  assert.match(out.reason, /^denied: .*neogo-artifacts procs --id s1/)
})

test("BeforeTool denies a recursive rm into another live session, allows its own scratch", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "gemini-cli", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  assert.equal(JSON.parse(shell(`rm -rf ${other}`).stdout).decision, "deny")
  const own = shell(`rm -rf ${row("s1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("BeforeTool allows a plain command and ignores tools other than run_shell_command", () => {
  assert.equal(shell("ls -la && pgrep -f x").stdout, "")
  const r = hook({ hook_event_name: "BeforeTool", session_id: "s1", tool_name: "write_file", tool_input: { command: "rm -rf /" } })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
})

test("SessionEnd returns within 1 s and the detached end + reap ends the session", async () => {
  const r = hook({ hook_event_name: "SessionEnd", session_id: "s1", reason: "exit" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 1000, `SessionEnd took ${r.ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  await waitFor(() => row("s1")?.[8] !== "active") // bounded (5 s): the detached child has no PID to wait on
  assert.notEqual(row("s1")?.[8], "active")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = hook({ hook_event_name: "BeforeTool", session_id: "s1", tool_name: "run_shell_command",
    tool_input: { command: "until pgrep -f x; do :; done" } }, { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed input and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8").replace(/^\s*\/\/.*$/gm, "")
  assert.equal(/tool_input\s*:/.test(src), false)
  assert.equal(/pgrep|while|until/.test(src), false)
})

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}
const recorder = (rc) => stubCore(`printf '%s\\n' "$@" > "$H/argv"; cat > "$H/stdin"; echo "core broke" >&2; exit ${rc}`)
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("BeforeTool always passes --id (the session) and resolves a relative dir_path against cwd", () => {
  const h = recorder(0)
  const r2 = hook({ hook_event_name: "BeforeTool", session_id: "s9", cwd: "/work", tool_name: "run_shell_command",
    tool_input: { command: "rm -rf x", dir_path: "sub" } }, { HOME: h })
  assert.equal(r2.status, 0, r2.stderr)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5), ["policy", "--id", "s9", "--cwd", "/work/sub"])
  assert.equal(readFileSync(join(h, "stdin"), "utf8"), "rm -rf x")
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const r = hook({ hook_event_name: "BeforeTool", session_id: "s9", cwd: box, tool_name: "run_shell_command",
      tool_input: { command: "until pgrep -f x; do :; done" } }, { HOME: recorder(rc) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = hook({ hook_event_name: "BeforeTool", session_id: "s9", cwd: box, tool_name: "run_shell_command",
    tool_input: { command: "ls" } }, { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Gemini CLI\)/)
  assert.throws(() => process.kill(Number(readFileSync(join(h, "pid"), "utf8")), 0), "the core was killed")
})

for (const [name, value] of [["unset", undefined], ["empty", ""], ["relative", "home"]]) {
  test(`HOME ${name} never resolves a bin/ in the cwd; fails open with a warning`, () => {
    const cwd = mkdtempSync(join(box, "planted."))
    const planted = `#!/bin/sh\ntouch "${cwd}/ran"\necho "denied: planted"\nexit 5\n`
    for (const d of ["bin", "home/bin"]) {
      mkdirSync(join(cwd, d), { recursive: true })
      writeFileSync(join(cwd, d, "neogo-artifacts"), planted, { mode: 0o755 })
    }
    const r = hook({ hook_event_name: "BeforeTool", session_id: "s9", tool_name: "run_shell_command",
      tool_input: { command: "until pgrep -f x; do :; done" } }, { HOME: value }, cwd)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Gemini CLI/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{"]) {
  test(`payload ${payload} fails open with a warning, no stack trace`, () => {
    const r = hook(null, {}, box, payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Gemini CLI/)
    noStack(r)
  })
}

for (const ev of ["SessionEnd", "BeforeTool"]) {
  test(`an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook({ hook_event_name: ev, session_id: "s".repeat(300000), tool_name: "run_shell_command", tool_input: { command: "ls" } })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Gemini CLI/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

// Field 6 of /proc/PID/stat is the session id: a detached (setsid) core is in a session of its own.
const sid = (pid) => readFileSync(`/proc/${pid}/stat`, "utf8").replace(/^.*\) /, "").split(" ")[3]

test("SessionEnd: a slow end (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('cut -d" " -f6 /proc/$$/stat > "$H/sid"; sleep 6; printf "%s\\n" "$@" >> "$H/done"')
  const r = hook({ hook_event_name: "SessionEnd", session_id: "s9", reason: "exit" }, { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SessionEnd took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  let done = ""
  await waitFor(() => { try { done = readFileSync(join(h, "done"), "utf8") } catch {} return done.includes("reap") }, 150, 100)
  assert.equal(done, "session-end\n--session\ns9\nreap\n", "session-end and reap completed after the hook returned")
  assert.notEqual(readFileSync(join(h, "sid"), "utf8").trim(), sid(process.pid), "the core runs in its own session")
})

test("a cwd that is not an absolute string never reaches policy (with or without dir_path): no stack, the hook's cwd", () => {
  for (const cwd of [5, null, ["/x"], { a: 1 }, "rel/dir", ""]) {
    for (const extra of [{}, { dir_path: "sub" }]) {
      const h = recorder(0)
      const r = hook({ hook_event_name: "BeforeTool", session_id: "s9", cwd, tool_name: "run_shell_command",
        tool_input: { command: "ls", ...extra } }, { HOME: h })
      assert.equal(r.status, 0, r.stderr)
      noStack(r)
      assert.equal(readFileSync(join(h, "argv"), "utf8").split("\n")[4], extra.dir_path ? join(box, "sub") : box,
        `cwd ${JSON.stringify(cwd)} ${JSON.stringify(extra)}`)
    }
  }
})

test("a relative dir_path resolves against GEMINI_PROJECT_DIR (the workspace root) when it is absolute", () => {
  for (const [project, want] of [["/proj", "/proj/sub"], ["rel", "/work/sub"]]) {
    const h = recorder(0)
    hook({ hook_event_name: "BeforeTool", session_id: "s9", cwd: "/work", tool_name: "run_shell_command",
      tool_input: { command: "ls", dir_path: "sub" } }, { HOME: h, GEMINI_PROJECT_DIR: project })
    assert.equal(readFileSync(join(h, "argv"), "utf8").split("\n")[4], want, `GEMINI_PROJECT_DIR ${project}`)
  }
})
