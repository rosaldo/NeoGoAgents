// ZCode artifacts registration through the real installer, in a sandbox project and HOME:
// install => two `process` hooks in ~/.zcode/cli/config.json (always user scope; hooks.events
// container, hooks.enabled flag, marker on the hook object because ZCode validates groups and
// hooks/events strictly) + the installed adapter in its own install-dir; reinstall is
// byte-identical; --uninstall-artifacts removes only it (the whole dir); --uninstall-lookup
// keeps it. The user's settings and hooks stay, and the file passes ZCode's schema shape.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const INSTALL = fileURLToPath(new URL("../../scripts/install.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "zcode-artifacts-reg."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const proj = join(box, "proj")
mkdirSync(join(home, ".zcode", "cli"), { recursive: true })
mkdirSync(proj)
const CONFIG = join(home, ".zcode", "cli", "config.json")
const COPY = join(home, ".zcode", "neogo-artifacts")
const LOOKUP_COPY = join(proj, ".neogo-maestro-lookup", "zcode")
const MINE = { matcher: "Read", hooks: [{ type: "command", command: "echo mine" }] }
writeFileSync(CONFIG, JSON.stringify({ theme: "x", hooks: { enabled: false, events: { PreToolUse: [MINE] } } }, null, 2) + "\n")

const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: join(box, "xc"), XDG_DATA_HOME: join(box, "xd"),
  XDG_STATE_HOME: join(box, "xs"), XDG_CACHE_HOME: join(box, "xch") }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete env[k]
function install(...args) {
  const r = spawnSync("bash", [INSTALL, "--tool", "zcode", "--scope", "project", "--division", "engineering", ...args],
    { cwd: proj, env, encoding: "utf8" })
  assert.equal(r.status, 0, `install ${args.join(" ")}: ${r.stdout}\n${r.stderr}`)
  return r
}
const DISABLED_WARNING = /hooks\.enabled is false in .*config\.json: kept as set; the artifacts registration stays inactive until it is true/
const read = (p) => readFileSync(p, "utf8")
const keysIn = (obj, allowed, what) =>
  assert.deepEqual(Object.keys(obj).filter((k) => !allowed.includes(k)), [], `${what} is .strict() in ZCode`)
// The strict parts of ZCode's config schema (apps/zcode-cli/packages/adapters/src/config/schema.ts):
// hooks, hooks.events and every matcher group; a hook object is passthrough.
function zcodeShape(config) {
  keysIn(config.hooks, ["enabled", "timeoutMs", "maxOutputBytes", "events"], "hooks")
  keysIn(config.hooks.events, ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
    "PostToolUse", "PostToolUseFailure", "Stop"], "hooks.events")
  for (const groups of Object.values(config.hooks.events)) for (const g of groups) {
    keysIn(g, ["matcher", "hooks"], "a matcher group")
    assert.ok(g.hooks.length >= 1)
    for (const h of g.hooks) {
      assert.ok(["process", "command"].includes(h.type) && typeof h.command === "string" && h.command)
      if (h.args !== undefined) assert.ok(h.args.every((a) => typeof a === "string"))
    }
  }
}
const ours = (config) => Object.entries(config.hooks.events).flatMap(([ev, gs]) =>
  gs.flatMap((g) => g.hooks.filter((h) => h.neogo === "artifacts").map((h) => ({ ev, matcher: g.matcher, h }))))

test("install registers two process hooks once in ~/.zcode/cli/config.json, at the installed copy", () => {
  const r = install()
  const config = JSON.parse(read(CONFIG))
  zcodeShape(config)
  assert.equal(config.theme, "x")
  assert.equal(config.hooks.enabled, false, "the user's hooks.enabled: false is never switched on")
  assert.match(r.stderr, DISABLED_WARNING, "the install says the hooks stay inactive")
  assert.deepEqual(config.hooks.events.PreToolUse[0], MINE, "the user's hook stays")
  const mine = ours(config)
  assert.deepEqual(mine.map((o) => `${o.ev}:${o.matcher ?? "-"}`).sort(), ["PreToolUse:Bash", "SessionStart:-"])
  for (const { h } of mine) {
    assert.equal(h.type, "process", "argv, no shell: ZCode is the hook's parent")
    assert.equal(h.command, "node")
    assert.deepEqual(h.args, [join(COPY, "artifacts.mjs")])
    assert.equal(h.timeoutMs, 10000, "above the 3 s policy cap")
    assert.equal(h.onError, undefined, "fail open (ZCode's default allow)")
  }
  assert.doesNotMatch(read(CONFIG), /@NEOGO_INSTALL_DIR@|integrations\/zcode/)
  assert.equal(read(join(COPY, "artifacts.mjs")), read(new URL("./artifacts.mjs", import.meta.url)))
  assert.ok(existsSync(join(LOOKUP_COPY, "agent-lookup.py")), "the lookup registration is there too")
})

test("reinstalling twice changes nothing", () => {
  const before = read(CONFIG)
  install()
  install()
  assert.equal(read(CONFIG), before)
})

test("--uninstall-artifacts removes only its hooks and its whole install-dir", () => {
  install("--uninstall-artifacts")
  const config = JSON.parse(read(CONFIG))
  zcodeShape(config)
  assert.equal(config.hooks.enabled, false, "the uninstall never touches hooks.enabled")
  assert.deepEqual(ours(config), [])
  assert.deepEqual(config.hooks.events.PreToolUse, [MINE])
  assert.equal(config.theme, "x")
  assert.equal(existsSync(COPY), false)
  assert.ok(existsSync(join(LOOKUP_COPY, "agent-lookup.py")), "lookup copy kept")
  const after1 = read(CONFIG)
  install("--uninstall-artifacts")
  assert.equal(read(CONFIG), after1, "a second uninstall changes nothing")
})

test("--uninstall-lookup keeps the artifacts registration and copy", () => {
  install()
  const config = read(CONFIG)
  install("--uninstall-lookup")
  assert.equal(read(CONFIG), config)
  assert.ok(existsSync(join(COPY, "artifacts.mjs")))
  assert.equal(existsSync(join(LOOKUP_COPY, "agent-lookup.py")), false, "lookup copy removed")
})

// hooks.enabled absent => set to true (ZCode runs no hook without it); the user's true => kept,
// with no warning in either case. The user's false is the main flow above.
for (const [label, hooks] of [["absent", {}], ["true", { enabled: true }]]) {
  test(`hooks.enabled ${label}: install leaves it true, warns nothing; uninstall leaves it`, () => {
    writeFileSync(CONFIG, JSON.stringify({ theme: "x", hooks }, null, 2) + "\n")
    const r = install()
    assert.equal(JSON.parse(read(CONFIG)).hooks.enabled, true)
    assert.doesNotMatch(r.stderr, DISABLED_WARNING)
    install("--uninstall-artifacts")
    assert.equal(JSON.parse(read(CONFIG)).hooks?.enabled, true, "the uninstall leaves the flag")
  })
}
