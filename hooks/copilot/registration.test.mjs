// Copilot artifact registration through the real installer, in a fake HOME and a fake project.
// The artifacts registration is always user scope (~/.copilot/hooks/), whatever the lookup's
// (repo). Never touches the real HOME, ~/.copilot or a real repo.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const REPO = fileURLToPath(new URL("../../", import.meta.url))
const INSTALL = join(REPO, "scripts", "install.sh")
const box = mkdtempSync(join(tmpdir(), "copilot-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const project = join(box, "project")
mkdirSync(join(home, ".copilot", "hooks"), { recursive: true })
mkdirSync(project)
const HOOKS = join(home, ".copilot", "hooks", "neogo-artifacts.json")
const LOOKUP = join(project, ".github", "agents", "maestro-lookup.md")
const COPY_DIR = join(home, ".copilot", "neogo-artifacts")
const COPY = join(COPY_DIR, "artifacts.mjs")
const MINE = join(home, ".copilot", "hooks", "mine.json")
const mine = '{"version": 1, "hooks": {"preToolUse": [{"type": "command", "bash": "echo mine"}]}}\n'
writeFileSync(MINE, mine)
// The user's own entry in the same file must survive every install and uninstall.
const user = { type: "command", bash: "echo user-start" }
// No version key: the registration sets "version": 1 (the doc: a bad version rejects the file).
writeFileSync(HOOKS, JSON.stringify({ hooks: { sessionStart: [user] } }) + "\n")

const env = { HOME: home, PATH: process.env.PATH, TMPDIR: box, XDG_STATE_HOME: join(box, "state"),
  XDG_CONFIG_HOME: join(box, "cfg"), XDG_DATA_HOME: join(box, "data"), XDG_CACHE_HOME: join(box, "cache"),
  UV_CACHE_DIR: process.env.UV_CACHE_DIR || join(box, "uv"), NEOGO_ARTIFACT_ROOT: join(box, "root") }
function install(...args) {
  const scope = args[0] === "--scope" ? [] : ["--scope", "project"]
  const r = spawnSync(INSTALL, ["--no-interactive", "--tool", "copilot", ...scope, ...args],
    { cwd: project, env, encoding: "utf8" })
  assert.equal(r.status, 0, r.stdout + r.stderr)
  return r
}
const hooks = () => JSON.parse(readFileSync(HOOKS, "utf8"))
// ours EVENT — the neogo artifacts entries registered for EVENT.
const ours = (event) => (hooks().hooks?.[event] ?? []).filter((e) => e.neogo === "artifacts")
const EVENTS = ["sessionStart", "subagentStart", "subagentStop", "preToolUse", "sessionEnd"]

test("install registers one artifacts entry per covered event, next to the user's, with the copy", () => {
  install()
  const h = hooks()
  assert.equal(h.version, 1, "version 1 is set (the CLI rejects a file with a bad version)")
  for (const ev of EVENTS) {
    const [entry, extra] = ours(ev)
    assert.ok(entry && !extra, `one entry for ${ev}`)
    assert.equal(entry.type, "command")
    assert.equal("cwd" in entry, false, "no cwd: user scope, the CLI runs it from the session's repo")
    assert.ok(entry.timeoutSec > 3, "above the 3 s policy cap")
    assert.match(entry.bash, new RegExp(`node "${COPY.replace(/[.]/g, "\\.")}" ${ev}`))
  }
  assert.match(ours("preToolUse")[0].bash, /\|\| true$/, "a node crash must not deny (preToolUse is fail-closed)")
  assert.match(ours("sessionStart")[0].bash, /^exec node /, "exec: the CLI is the hook's parent")
  assert.deepEqual(h.hooks.sessionStart.filter((e) => !("neogo" in e)), [user])
  assert.equal(readFileSync(MINE, "utf8"), mine)
  assert.ok(existsSync(COPY) && existsSync(LOOKUP))
  // the repo path as a whole path, not as the prefix of a sibling such as <repo>-tmp (a TMPDIR)
  assert.doesNotMatch(readFileSync(HOOKS, "utf8"), new RegExp(REPO.replace(/\/$/, "").replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "(?![\\w.-])"), "no repo path")
})

test("a second and third install change no byte", () => {
  const first = readFileSync(HOOKS, "utf8")
  install()
  install()
  assert.equal(readFileSync(HOOKS, "utf8"), first)
})

test("the registered sessionStart command runs the installed copy (absolute path)", () => {
  // The core ($HOME/bin/neogo-artifacts) is installed only by a user-scope install.
  install("--scope", "user")
  const cmd = ours("sessionStart")[0].bash
  const r = spawnSync("/bin/bash", ["-c", cmd], { cwd: project, encoding: "utf8",
    env: { ...env, NEOGO_KILL_GRACE: "1" }, input: JSON.stringify({ sessionId: "reg1", cwd: project, source: "new" }) })
  assert.equal(r.status, 0, r.stderr)
  assert.equal(r.stderr, "", "the hook warned instead of registering")
  const reg =readFileSync(join(box, "root", "registry.tsv"), "utf8")
  assert.match(reg, /\treg1\t/, "session registered by the installed core")
})

test("--uninstall-artifacts removes only ours: lookup, user entry and other hook files stay", () => {
  install("--uninstall-artifacts")
  for (const ev of EVENTS) assert.deepEqual(ours(ev), [], ev)
  assert.deepEqual(hooks().hooks.sessionStart, [user])
  assert.equal(existsSync(COPY_DIR), false, "its whole install-dir goes")
  assert.ok(existsSync(LOOKUP))
  assert.equal(hooks().version, 1, "a flag is left in place on uninstall")
  assert.equal(readFileSync(MINE, "utf8"), mine)
})

test("--uninstall-lookup keeps the artifacts registration", () => {
  install()
  install("--uninstall-lookup")
  assert.equal(existsSync(LOOKUP), false)
  for (const ev of EVENTS) assert.equal(ours(ev).length, 1, ev)
  assert.ok(existsSync(COPY))
  assert.deepEqual(hooks().hooks.sessionStart.filter((e) => !("neogo" in e)), [user])
})
