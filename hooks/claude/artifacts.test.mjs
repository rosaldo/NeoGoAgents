// artifacts.mjs with simulated hook payloads on stdin, against the real core
// (scripts/artifacts.sh linked as $HOME/bin/neogo-artifacts in a fake HOME).
import test from "node:test"
import assert from "node:assert/strict"
import { spawn, spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ADAPTER = fileURLToPath(new URL("./artifacts.mjs", import.meta.url))
const CORE = fileURLToPath(new URL("../../scripts/artifacts.sh", import.meta.url))
const home = mkdtempSync(join(tmpdir(), "neogo-claude-art-"))
mkdirSync(join(home, "bin"))
symlinkSync(CORE, join(home, "bin", "neogo-artifacts"))
const env = {
  PATH: process.env.PATH, HOME: home, TMPDIR: home, NEOGO_ARTIFACT_ROOT: join(home, "root"),
  XDG_STATE_HOME: join(home, "state"), XDG_CONFIG_HOME: join(home, "config"),
  XDG_CACHE_HOME: join(home, "cache"), XDG_DATA_HOME: join(home, "data"),
  CLAUDE_ENV_FILE: join(home, "claude-env"), NEOGO_KILL_GRACE: "1",
}
const sleepers = []
const sleeper = (tag) => {
  const child = spawn("sleep", ["300"], { env: tag ? { ...env, NEOGO_ART_ID: tag } : env, stdio: "ignore" })
  sleepers.push(child)
  return child
}
test.after(() => {
  for (const child of sleepers) child.kill("SIGKILL")
  rmSync(home, { recursive: true, force: true })
})

const hook = (payload, ppid = "") =>
  spawnSync("node", [ADAPTER, String(ppid)], { env, input: JSON.stringify(payload), encoding: "utf8" })
const rows = () => JSON.parse(spawnSync(CORE, ["status", "--json"], { env, encoding: "utf8" }).stdout || "[]")
const row = (session, agent = "") => rows().find((r) => r.session === session && r.agent === agent)
const alive = (child) => { try { process.kill(child.pid, 0); return child.exitCode === null && child.signalCode === null } catch { return false } }
const waitFor = async (check, ms) => {
  for (const end = Date.now() + ms; Date.now() < end; await new Promise((r) => setTimeout(r, 100))) if (check()) return true
  return check()
}
const harness = sleeper()

test("SessionStart: session scratch registered and exported through CLAUDE_ENV_FILE", () => {
  const r = hook({ hook_event_name: "SessionStart", session_id: "s1", source: "startup", cwd: home }, harness.pid)
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  const entry = row("s1")
  assert.equal(entry.status, "active")
  assert.equal(entry.harness_pid, String(harness.pid))
  const exported = readFileSync(env.CLAUDE_ENV_FILE, "utf8")
  assert.ok(exported.includes(`export TMPDIR='${entry.path}'`), exported)
  assert.match(exported, /NEOGO_ART_ID=['"]?s1['"]?$/m)
})

test("SessionStart after compaction opens no second scratch", () => {
  const before = rows().filter((r) => r.session === "s1").length
  assert.equal(hook({ hook_event_name: "SessionStart", session_id: "s1", source: "compact" }, harness.pid).status, 0)
  assert.equal(rows().filter((r) => r.session === "s1").length, before)
})

test("SubagentStart/SubagentStop: agent entry opened, then ended with its tagged processes", async () => {
  assert.equal(hook({ hook_event_name: "SubagentStart", session_id: "s1", agent_id: "a1", agent_type: "Explore" }).status, 0)
  assert.equal(row("s1", "a1").status, "active")
  const child = sleeper("s1/a1")
  assert.ok(await waitFor(() => alive(child), 2000))
  const r = hook({ hook_event_name: "SubagentStop", session_id: "s1", agent_id: "a1" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(await waitFor(() => row("s1", "a1").status !== "active", 4000), "agent entry still active")
  assert.ok(await waitFor(() => !alive(child), 4000), "tagged process still alive")
})

const bash = (command, extra = {}) =>
  hook({ hook_event_name: "PreToolUse", session_id: "s1", cwd: home, tool_name: "Bash", tool_input: { command }, ...extra })
const assertDeny = (r) => {
  assert.equal(r.status, 0, r.stderr)
  const out = JSON.parse(r.stdout)
  assert.equal(out.hookSpecificOutput.hookEventName, "PreToolUse")
  assert.equal(out.hookSpecificOutput.permissionDecision, "deny")
  assert.ok(out.hookSpecificOutput.permissionDecisionReason.length > 0)
  assert.equal("updated" + "Input" in out.hookSpecificOutput, false)
}

test("PreToolUse denies a pgrep -f loop", () => {
  assertDeny(bash('until ! pgrep -f "sleep 300"; do sleep 1; done'))
  assertDeny(bash("while pkill -f x; do :; done", { agent_id: "a2" }))
})

test("PreToolUse denies rm -rf of another live session's scratch", () => {
  const other = sleeper()
  const begin = spawnSync(CORE, ["session-begin", "--session", "s2", "--harness-pid", String(other.pid)],
    { env: { ...env, NEOGO_TOOL: "claude-code", NEOGO_PLAN: "temp" }, encoding: "utf8" })
  assert.equal(begin.status, 0, begin.stderr)
  assertDeny(bash(`rm -rf ${row("s2").path}`))
})

test("PreToolUse stays silent (no decision) for an allowed command and for other tools", () => {
  for (const r of [bash("ls -la"), hook({ hook_event_name: "PreToolUse", session_id: "s1", tool_name: "Read", tool_input: {} })]) {
    assert.equal(r.status, 0, r.stderr)
    assert.equal(r.stdout, "")
  }
})

test("PreToolUse passes --id: the session's own scratch is not foreign without NEOGO_ART_ID", () => {
  const r = bash(`rm -rf ${row("s1").path}`)
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
})

// A stand-in core: records its argv, optionally hangs, then exits with STUB_RC.
const stubHome = mkdtempSync(join(home, "stub-"))
mkdirSync(join(stubHome, "bin"))
writeFileSync(join(stubHome, "bin", "neogo-artifacts"),
  '#!/bin/sh\nprintf "%s\\n" "$@" > "$HOME/args"\n[ -z "$STUB_SLEEP" ] || sleep "$STUB_SLEEP"\n[ -z "$STUB_OUT" ] || echo "$STUB_OUT"\n[ -z "$STUB_DONE" ] || : > "$STUB_DONE"\nexit "${STUB_RC:-0}"\n',
  { mode: 0o755 })
const stubbed = (payload, extra = {}) => spawnSync("node", [ADAPTER], {
  env: { ...env, HOME: stubHome, ...extra }, input: JSON.stringify(payload), encoding: "utf8",
})
const stubBash = { hook_event_name: "PreToolUse", session_id: "s9", agent_id: "a9", cwd: home,
  tool_name: "Bash", tool_input: { command: "rm -rf x" } }

test("PreToolUse is fail-open when the core errors (rc 1/2): no decision, visible warning, --id always sent", () => {
  for (const rc of ["1", "2"]) {
    const r = stubbed(stubBash, { STUB_RC: rc })
    assert.equal(r.stdout, "", "a broken policy must never decide")
    assert.equal(r.status, 1)
    assert.match(r.stderr, /neogo-artifacts policy failed \(exit /)
    const args = readFileSync(join(stubHome, "args"), "utf8").split("\n")
    assert.deepEqual(args.slice(0, 3), ["policy", "--id", "s9/a9"])
  }
})

test("PreToolUse relays the core's deny (rc 5) with its reason", () => {
  const r = stubbed(stubBash, { STUB_RC: "5", STUB_OUT: "denied by the stub" })
  assertDeny(r)
  assert.equal(JSON.parse(r.stdout).hookSpecificOutput.permissionDecisionReason, "denied by the stub")
})

test("a core that hangs is killed after 3 s and the hook stays fail-open", () => {
  const start = Date.now()
  const r = stubbed(stubBash, { STUB_SLEEP: "30", STUB_RC: "5" })
  const ms = Date.now() - start
  assert.ok(ms < 6000, `hook waited ${ms} ms`)
  assert.equal(r.stdout, "")
  assert.equal(r.status, 1)
  assert.match(r.stderr, /policy failed \(killed after 3000 ms\)/)
})

test("SessionEnd detaches through /bin/sh, never sh from PATH: an empty PATH still runs the core", async () => {
  const done = join(stubHome, "detached.done")
  const r = spawnSync(process.execPath, [ADAPTER], { // node by absolute path: PATH is empty
    env: { ...env, HOME: stubHome, PATH: join(stubHome, "empty"), STUB_DONE: done },
    input: JSON.stringify({ hook_event_name: "SessionEnd", session_id: "s8", reason: "other" }), encoding: "utf8",
  })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stderr, "")
  assert.ok(await waitFor(() => existsSync(done), 5000), "the detached core never ran")
})

test("SessionEnd returns within 1 s and the detached core ends the session", async () => {
  const child = sleeper("s1")
  const start = process.hrtime.bigint()
  const r = hook({ hook_event_name: "SessionEnd", session_id: "s1", reason: "other" })
  const ms = Number(process.hrtime.bigint() - start) / 1e6
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(ms < 1000, `SessionEnd took ${ms.toFixed(0)} ms (detached: no wait on the end or reap)`)
  assert.ok(await waitFor(() => !alive(child), 5000), "session process still alive")
  assert.ok(await waitFor(() => rows().every((x) => x.session !== "s1" || x.status !== "active"), 3000))
})

test("a bad payload (not JSON, null, not an object) is a non-blocking error, never a decision or a stack", () => {
  for (const input of ["{oops", "null", "[]", "42"]) {
    const r = spawnSync("node", [ADAPTER], { env, input, encoding: "utf8" })
    assert.equal(r.status, 1, input)
    assert.equal(r.stdout, "", input)
    assert.match(r.stderr, /neogo-artifacts hook payload failed \(stdin is not a hook payload/, input)
    assert.doesNotMatch(r.stderr, /\n\s+at /, input)
  }
})

test("SubagentStop: a slow agent-end (6 s) runs detached, past the hook's return and with no limit", async () => {
  const done = join(stubHome, "agent-end-done")
  const start = Date.now()
  const r = stubbed({ hook_event_name: "SubagentStop", session_id: "s9", agent_id: "a9" },
    { STUB_SLEEP: "6", STUB_DONE: done })
  const ms = Date.now() - start
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
  assert.ok(ms < 4000, `SubagentStop took ${ms} ms (a waited 6 s core takes >= 6000)`)
  assert.equal(existsSync(done), false, "agent-end finished before the hook returned")
  assert.ok(await waitFor(() => existsSync(done), 10_000), "detached agent-end never completed")
  assert.deepEqual(readFileSync(join(stubHome, "args"), "utf8").split("\n").slice(0, 5),
    ["agent-end", "--session", "s9", "--agent", "a9"])
})

test("an argument too long for exec (E2BIG) is a clear non-blocking error in every event", () => {
  const big = "s".repeat(200_000)
  for (const event of ["PreToolUse", "SubagentStop", "SessionEnd"]) {
    const r = hook({ hook_event_name: event, session_id: big, tool_name: "Bash", tool_input: { command: "ls" } })
    assert.equal(r.status, 1, event)
    assert.equal(r.stdout, "", event)
    assert.match(r.stderr, /E2BIG/, event)
    assert.doesNotMatch(r.stderr, /\n\s+at |install\.sh/, event)
  }
})

test("no source of the adapter rewrites the tool input", () => {
  for (const name of ["artifacts.mjs", "artifacts.test.mjs"]) {
    assert.equal(readFileSync(new URL(`./${name}`, import.meta.url), "utf8").includes("updated" + "Input"), false)
  }
})

test("malformed fields (non-string ids, non-absolute cwd) fail open: warning, no stack, the core is never called", () => {
  const cases = [
    { ...stubBash, session_id: { a: 1 } }, { ...stubBash, session_id: 7 }, { ...stubBash, session_id: ["s"] },
    { ...stubBash, session_id: "" }, { ...stubBash, agent_id: { a: 1 } }, { ...stubBash, cwd: { a: 1 } },
    { ...stubBash, cwd: 3 }, { ...stubBash, cwd: "relative/dir" }, { ...stubBash, cwd: "" },
    { hook_event_name: "SubagentStart", session_id: "s9", agent_id: ["a"] },
  ]
  for (const payload of cases) {
    rmSync(join(stubHome, "args"), { force: true })
    const r = stubbed(payload)
    const label = JSON.stringify(payload)
    assert.equal(r.status, 1, label)
    assert.equal(r.stdout, "", label)
    assert.match(r.stderr, /^neogo-artifacts hook: .+; the session goes on unmanaged\n$/, label)
    assert.equal(existsSync(join(stubHome, "args")), false, `core called for ${label}`)
  }
})

test("HOME unset, empty or relative never resolves the core elsewhere: warning, no core call", () => {
  for (const value of [undefined, "", "."]) { // "." from stubHome would run its bin/ stub
    rmSync(join(stubHome, "args"), { force: true })
    const e = { ...env, HOME: value }
    if (value === undefined) delete e.HOME
    const r = spawnSync("node", [ADAPTER], { env: e, cwd: stubHome, input: JSON.stringify(stubBash), encoding: "utf8" })
    assert.equal(r.status, 1, String(value))
    assert.equal(r.stdout, "", String(value))
    assert.match(r.stderr, /HOME is (unset or empty|relative)/, String(value))
    assert.doesNotMatch(r.stderr, /\n\s+at /)
    assert.equal(existsSync(join(stubHome, "args")), false, "a core outside $HOME/bin ran")
  }
})
