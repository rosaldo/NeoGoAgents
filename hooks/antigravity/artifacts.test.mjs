// Antigravity artifact adapter: simulated hook payloads on stdin (field names from
// https://antigravity.google/docs/hooks?tab=cli) against the real core (scripts/artifacts.sh
// copied to a fake HOME/bin), under a sandbox root. Never touches the real HOME,
// ~/.gemini or ~/.local/state/neogo-artifacts.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "antigravity-artifacts-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const root = join(box, "root")
mkdirSync(join(home, "bin"), { recursive: true })
const BIN = join(home, "bin", "neogo-artifacts")
copyFileSync(CORE, BIN)

const base = { ...process.env, HOME: home, XDG_STATE_HOME: join(box, "state"), NEOGO_ARTIFACT_ROOT: root,
  NEOGO_KILL_GRACE: "1", TMPDIR: box }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete base[k]

// hook EVENT [ENV] — runs the adapter as the registration should (sh -c 'exec node …').
function hook(event, env = {}, input = JSON.stringify(event)) {
  const t0 = process.hrtime.bigint()
  const r = spawnSync("/bin/sh", ["-c", 'exec node "$0"', ADAPTER], {
    input, encoding: "utf8", env: { ...base, ...env }, cwd: box })
  return { ...r, ms: Number(process.hrtime.bigint() - t0) / 1e6 }
}
const core = (args, env = {}) => spawnSync(BIN, args, { encoding: "utf8", env: { ...base, ...env } })
const rows = () => readFileSync(join(root, "registry.tsv"), "utf8").split("\n")
  .filter((l) => l && !l.startsWith("#")).map((l) => l.split("\t"))
const row = (s, a = "") => rows().find((r) => r[10] === s && r[11] === a && r[1] === "scratch")
const start = (id, env) => hook({ hookEventName: "SessionStart", conversationId: id, cwd: box,
  workspacePaths: [box], transcriptPath: "", artifactDirectoryPath: "", modelName: "m" }, env)
const pre = (CommandLine, id = "c1", name = "run_command") => ({ hookEventName: "PreToolUse", conversationId: id,
  cwd: box, stepIdx: 1, toolCall: { id: "t1", name, args: { CommandLine } } })
const cmd = (c, id) => hook(pre(c, id))
const noStack = (r) => assert.doesNotMatch(r.stderr, /TypeError|Error:|\n\s+at /, "no stack trace")

test("SessionStart registers the conversation with the harness PID (the hook's parent)", () => {
  const r = start("c1")
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const s = row("c1")
  assert.ok(s, "session row registered")
  assert.equal(s[8], "active")
  assert.equal(s[12], String(process.pid))
})

test("SessionStart under the launcher keeps the launcher's session and harness PID", () => {
  assert.equal(core(["session-begin", "--session", "L1", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "sandbox", NEOGO_PLAN: "temp" }).status, 0)
  const before = rows().length
  const r = start("agy-uuid", { NEOGO_ART_ID: "L1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(rows().length, before, "no new entry")
  assert.equal(row("agy-uuid"), undefined)
  assert.equal(row("L1")[12], String(process.pid))
})

test("SessionStart reaps the previous sessions (no session-end event): a dead harness is reaped", async () => {
  // A session whose harness PID is gone stands for a conversation that ended without an event.
  const gone = spawnSync("sh", ["-c", "echo $$"], { encoding: "utf8" }).stdout.trim()
  assert.equal(core(["session-begin", "--session", "dead", "--harness-pid", gone],
    { NEOGO_TOOL: "antigravity", NEOGO_PLAN: "hooks" }).status, 0)
  assert.equal(start("c2").status, 0)
  for (let i = 0; i < 100 && row("dead")?.[8] === "active"; i++) await new Promise((res) => setTimeout(res, 50))
  assert.notEqual(row("dead")?.[8], "active")
})

test("PreToolUse run_command: pgrep -f in a loop is denied in Antigravity's format, never overwritten", () => {
  const r = cmd("until pgrep -f my-server; do sleep 1; done")
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.deepEqual(Object.keys(out).sort(), ["decision", "reason"])
  assert.equal(out.decision, "deny")
  assert.match(out.reason, /^denied: .*neogo-artifacts procs --id c1/)
})

test("PreToolUse run_command: rm -rf into another live session is denied, its own scratch allowed", () => {
  const other = core(["session-begin", "--session", "other", "--harness-pid", String(process.pid)],
    { NEOGO_TOOL: "antigravity", NEOGO_PLAN: "hooks" }).stdout.trim().split("\t")[1]
  assert.equal(JSON.parse(cmd(`rm -rf ${other}`).stdout).decision, "deny")
  const own = cmd(`rm -rf ${row("c1")[4]}/*`)
  assert.equal(own.status, 0, own.stderr)
  assert.equal(own.stdout, "")
})

test("PreToolUse allows a plain command and ignores tools other than run_command", () => {
  assert.equal(cmd("ls -la && pgrep -f x").stdout, "")
  const r = hook(pre("rm -rf /", "c1", "write_file"))
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
})

test("events with no artifact meaning (PostToolUse, Stop, PreInvocation) do nothing", () => {
  for (const hookEventName of ["PostToolUse", "Stop", "PreInvocation", "PostInvocation"]) {
    const r = hook({ hookEventName, conversationId: "c1", cwd: box })
    assert.equal(r.status, 0, r.stderr)
    assert.equal(r.stdout, "")
    assert.equal(r.stderr, "")
  }
  assert.equal(row("c1")[8], "active", "Stop is not a session end")
})

test("a missing core fails open: exit 0, no decision, one stderr line naming the fix", () => {
  const r = hook(pre("until pgrep -f x; do :; done"), { HOME: join(box, "nohome") })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.match(r.stderr, /install\.sh/)
})

test("the adapter never emits a changed command and holds no policy of its own", () => {
  const src = readFileSync(ADAPTER, "utf8").replace(/^\s*\/\/.*$/gm, "")
  assert.equal(/overwrite|permissionOverrides/.test(src), false)
  assert.equal(/pgrep|while|until/.test(src), false)
})

// stubCore BODY — a HOME whose neogo-artifacts is the shell BODY ($H = that HOME).
function stubCore(body) {
  const h = mkdtempSync(join(box, "core."))
  mkdirSync(join(h, "bin"))
  writeFileSync(join(h, "bin", "neogo-artifacts"), `#!/bin/sh\nH='${h}'\n${body}\n`, { mode: 0o755 })
  return h
}

test("PreToolUse always passes --id and the event cwd to policy, the command on stdin", () => {
  const h = stubCore('printf "%s\\n" "$@" > "$H/argv"; cat > "$H/stdin"')
  const r = hook(pre("rm -rf 'x y'", "c9"), { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(readFileSync(join(h, "argv"), "utf8").split("\n").slice(0, 5), ["policy", "--id", "c9", "--cwd", box])
  assert.equal(readFileSync(join(h, "stdin"), "utf8"), "rm -rf 'x y'")
})

test("a cwd that is not an absolute string never reaches policy: the hook's own cwd does", () => {
  for (const cwd of [5, null, ["/x"], { a: 1 }, "rel/dir", ""]) {
    const h = stubCore('printf "%s\\n" "$@" > "$H/argv"; cat > /dev/null')
    const r = hook({ ...pre("ls", "c9"), cwd }, { HOME: h })
    assert.equal(r.status, 0, r.stderr)
    noStack(r)
    assert.equal(readFileSync(join(h, "argv"), "utf8").split("\n")[4], box, `cwd ${JSON.stringify(cwd)}`)
  }
})

for (const rc of [1, 2, 4]) {
  test(`policy rc ${rc} (error, not deny) fails open: allowed, visible stderr warning`, () => {
    const r = hook(pre("until pgrep -f x; do :; done", "c9"), { HOME: stubCore(`cat > /dev/null; echo "core broke" >&2; exit ${rc}`) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "", "no decision: the command is allowed")
    assert.match(r.stderr, new RegExp(`policy exited ${rc}: core broke`))
  })
}

test("a core past 3 s is killed; the hook fails open with a warning", () => {
  const h = stubCore('echo $$ > "$H/pid"; exec sleep 30')
  const r = hook(pre("ls", "c9"), { HOME: h })
  assert.equal(r.status, 0)
  assert.equal(r.stdout, "")
  assert.ok(r.ms < 10000, `took ${r.ms.toFixed(0)} ms (an unkilled core sleeps 30 s)`)
  assert.match(r.stderr, /past 3 s and was killed \(not blocking Antigravity\)/)
  const pid = Number(readFileSync(join(h, "pid"), "utf8"))
  assert.throws(() => process.kill(pid, 0), "the core was killed")
})

test("SessionStart: a slow reap (6 s) runs detached and uncapped; the hook returns well before it ends", async () => {
  const h = stubCore('[ "$1" = reap ] || exit 0; sleep 6; printf "%s\\n" "$@" > "$H/done"')
  const r = start("c9", { HOME: h })
  assert.equal(r.status, 0, r.stderr)
  assert.ok(r.ms < 4000, `SessionStart took ${r.ms.toFixed(0)} ms (a waited 6 s core takes >= 6000)`)
  // Bounded wait (9 s): the detached core has no PID to wait on.
  let done = ""
  for (let i = 0; i < 90 && !done; i++) {
    await new Promise((res) => setTimeout(res, 100))
    try { done = readFileSync(join(h, "done"), "utf8") } catch {}
  }
  assert.equal(done, "reap\n--json\n", "reap completed after the hook returned")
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
      input: JSON.stringify(pre("until pgrep -f x; do :; done", "c9")) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /HOME is .*not blocking Antigravity/)
    assert.throws(() => readFileSync(join(cwd, "ran")), "the planted binary never ran")
  })
}

for (const payload of ["null", "[]", "5", '"x"', "{"]) {
  test(`payload ${payload} fails open with a warning, no stack trace`, () => {
    const r = hook(null, {}, payload)
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /not a hook event.*not blocking Antigravity/)
    noStack(r)
  })
}

test("a conversationId that is not a string does nothing, with a warning", () => {
  const h = stubCore('touch "$H/ran"')
  const r = hook({ ...pre("rm -rf x"), conversationId: 7 }, { HOME: h })
  assert.equal(r.status, 0)
  assert.match(r.stderr, /no conversationId/)
  assert.throws(() => readFileSync(join(h, "ran")))
})

for (const ev of ["SessionStart", "PreToolUse"]) {
  test(`an argument too big for exec (E2BIG) in ${ev} fails open, no stack, no install hint`, () => {
    const r = hook({ ...pre("ls"), hookEventName: ev, conversationId: "s".repeat(300000) })
    assert.equal(r.status, 0)
    assert.equal(r.stdout, "")
    assert.match(r.stderr, /E2BIG.*not blocking Antigravity/)
    assert.doesNotMatch(r.stderr, /install/)
    noStack(r)
  })
}

test("policy rc 5 (deny) becomes {decision: deny, reason} with the core's reason line", () => {
  const r = hook(pre("rm -rf x", "c9"), { HOME: stubCore('cat >/dev/null; echo "denied: stub reason"; exit 5') })
  assert.equal(r.status, 0, r.stderr)
  assert.deepEqual(JSON.parse(r.stdout), { decision: "deny", reason: "denied: stub reason" })
  assert.equal(r.stderr, "")
})
