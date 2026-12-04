// Registration of the artifacts adapter in ~/.claude/settings.json by the repo installer,
// in a fake HOME: present after install, never duplicated on reinstall, and each uninstall
// removes only its own resource (lookup, artifacts and the user's entries stay apart).
import test from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const INSTALL = fileURLToPath(new URL("../../scripts/install.sh", import.meta.url))
const EVENTS = { PreToolUse: "Bash", SessionStart: undefined, SubagentStart: undefined,
  SubagentStop: undefined, SessionEnd: undefined }
const home = mkdtempSync(join(tmpdir(), "neogo-claude-reg-"))
const env = {
  PATH: process.env.PATH, HOME: home, TMPDIR: home, NEOGO_ARTIFACT_ROOT: join(home, "root"),
  XDG_STATE_HOME: join(home, "state"), XDG_CONFIG_HOME: join(home, "config"),
  XDG_CACHE_HOME: join(home, "cache"), XDG_DATA_HOME: join(home, "data"),
  UV_CACHE_DIR: join(home, "uv"), GIT_CONFIG_GLOBAL: join(home, "gitconfig"),
}
const settingsPath = join(home, ".claude", "settings.json")
const installed = join(home, ".claude", "neogo-artifacts") // its own dir, apart from the lookup's
const lookupDir = join(home, ".claude", "neogo-maestro-lookup")
test.after(() => rmSync(home, { recursive: true, force: true }))

const install = (...flags) => {
  const r = spawnSync(INSTALL, ["--tool", "claude-code", ...flags], { env, encoding: "utf8" })
  assert.equal(r.status, 0, `install ${flags.join(" ")}: ${r.stdout}\n${r.stderr}`)
}
const settings = () => JSON.parse(readFileSync(settingsPath, "utf8"))
const owner = (entry) => entry.neogo === "artifacts" ? "artifacts"
  : entry.hooks?.some((h) => h.command?.includes("hook.mjs")) ? "lookup"
    : entry.hooks?.some((h) => h.command === "user-hook") ? "user" : "other"
const entries = (who) => Object.entries(settings().hooks ?? {})
  .flatMap(([event, list]) => list.filter((e) => owner(e) === who).map((e) => ({ event, ...e })))

test("install registers one artifacts entry per covered event, with the policy's timeout headroom", () => {
  mkdirSync(join(home, "bin"), { recursive: true })
  install()
  const mine = entries("artifacts")
  assert.deepEqual(mine.map((e) => e.event).sort(), Object.keys(EVENTS).sort())
  for (const e of mine) {
    assert.equal(e.matcher, EVENTS[e.event], e.event)
    assert.equal(e.hooks.length, 1)
    assert.equal(e.hooks[0].command, `node "${installed}/artifacts.mjs" "$PPID"`)
  }
  assert.ok(mine.find((e) => e.event === "PreToolUse").hooks[0].timeout > 3, "hook timeout above the 3 s policy wait")
  assert.equal(entries("lookup").length, 1)
  assert.ok(existsSync(join(installed, "artifacts.mjs")))
  assert.equal(existsSync(join(lookupDir, "artifacts.mjs")), false, "artifacts copy inside the lookup dir")
})

test("the installed copy answers a hook payload through the installed core", () => {
  const payload = { hook_event_name: "PreToolUse", session_id: "r1", cwd: home, tool_name: "Bash",
    tool_input: { command: "ls" } }
  const r = spawnSync("node", [join(installed, "artifacts.mjs")], { env, input: JSON.stringify(payload), encoding: "utf8" })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stdout, "")
})

test("reinstalling twice never duplicates, and keeps the user's own entries", () => {
  const s = settings()
  s.hooks.SessionStart.push({ hooks: [{ type: "command", command: "user-hook" }] })
  writeFileSync(settingsPath, JSON.stringify(s, null, 2) + "\n")
  install()
  const once = readFileSync(settingsPath, "utf8")
  install()
  assert.equal(readFileSync(settingsPath, "utf8"), once, "second reinstall changed settings.json")
  assert.equal(entries("artifacts").length, Object.keys(EVENTS).length)
  assert.equal(entries("lookup").length, 1)
  assert.equal(entries("user").length, 1)
})

test("--uninstall-artifacts removes only the artifacts entries and companion", () => {
  install("--uninstall-artifacts")
  assert.equal(entries("artifacts").length, 0)
  assert.equal(entries("lookup").length, 1)
  assert.equal(entries("user").length, 1)
  assert.equal(existsSync(installed), false, "artifacts install dir left behind")
  assert.ok(existsSync(join(lookupDir, "hook.mjs")))
})

test("--uninstall-lookup keeps the artifacts registration", () => {
  install()
  install("--uninstall-lookup")
  assert.equal(entries("lookup").length, 0)
  assert.equal(entries("artifacts").length, Object.keys(EVENTS).length)
  assert.equal(entries("user").length, 1)
  assert.equal(existsSync(lookupDir), false, "lookup install dir left behind")
  assert.ok(existsSync(join(installed, "artifacts.mjs")))
})
