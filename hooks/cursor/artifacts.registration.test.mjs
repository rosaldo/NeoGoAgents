// Cursor artifacts registration: the real installer, on a copy of the repo, with a fake HOME
// and a fake project. The lookup is repo-scoped; the artifacts registration is always user
// scope: ~/.cursor/hooks.json, with its copy in ~/.cursor/neogo-artifacts.
// Never touches the real HOME, ~/.cursor or the checkout (the installer may re-render
// integrations/, so it runs on a copy).
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ROOT = fileURLToPath(new URL("../..", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "cursor-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const repo = join(box, "repo")
const home = join(box, "home")
const project = join(box, "project")
for (const d of [repo, home, project]) mkdirSync(d, { recursive: true })
const copy = spawnSync("sh", ["-c", 'tar -C "$0" --exclude=./.git -cf - . | tar -C "$1" -xf -', ROOT, repo])
assert.equal(copy.status, 0, String(copy.stderr))

const HOOKS = join(home, ".cursor", "hooks.json")
const INSTALL_DIR = join(home, ".cursor", "neogo-artifacts")
const INSTALLED = join(INSTALL_DIR, "artifacts.mjs")
const LOOKUP_RULE = join(project, ".cursor", "rules", "maestro-lookup.mdc")
const LOOKUP_CLI = join(project, ".neogo-maestro-lookup", "cursor", "agent-lookup.py")
const CMD = `node "${INSTALLED}"`
const USER = { command: "./mine.sh" }

function install(...args) {
  const env = { ...process.env, HOME: home }
  for (const k of ["XDG_CONFIG_HOME", "CLAUDE_CONFIG_DIR", "CODEX_HOME", "OPENCODE_AGENTS_DIR"]) delete env[k]
  const r = spawnSync(join(repo, "scripts", "install.sh"), ["--no-interactive", "--tool", "cursor", "--scope", "project", ...args],
    { cwd: project, env, encoding: "utf8" })
  assert.equal(r.status, 0, r.stdout + r.stderr)
  return r
}
const hooks = () => JSON.parse(readFileSync(HOOKS, "utf8")).hooks
// ours EVENT — the artifacts entries of one event, without the installer's markers.
const ours = (event) => (hooks()[event] || []).filter((e) => e.neogo === "artifacts")
  .map(({ command, timeout }) => ({ command, ...(timeout ? { timeout } : {}) }))
const users = (event) => (hooks()[event] || []).filter((e) => !("neogo" in e))

mkdirSync(join(home, ".cursor"))
// No version key: Cursor requires "version": 1 and the registration sets it.
writeFileSync(HOOKS, JSON.stringify({ hooks: { beforeShellExecution: [USER] } }) + "\n")

test("install registers the 4 covered events in ~/.cursor/hooks.json, next to the user's entry", () => {
  install()
  assert.deepEqual(ours("sessionStart"), [{ command: CMD }])
  assert.deepEqual(ours("subagentStart"), [{ command: CMD }])
  assert.deepEqual(ours("beforeShellExecution"), [{ command: CMD, timeout: 5 }], "timeout above the 3 s policy cap")
  assert.deepEqual(ours("sessionEnd"), [{ command: CMD }])
  assert.deepEqual(Object.keys(hooks()).sort(), ["beforeShellExecution", "sessionEnd", "sessionStart", "subagentStart"],
    "subagentStop is not registered (no subagent_id)")
  assert.deepEqual(users("beforeShellExecution"), [USER])
  assert.equal(JSON.parse(readFileSync(HOOKS, "utf8")).version, 1, "version 1 is set (Cursor requires it)")
  assert.equal(readFileSync(INSTALLED, "utf8"), readFileSync(join(ROOT, "hooks", "cursor", "artifacts.mjs"), "utf8"))
  assert.ok(existsSync(LOOKUP_RULE) && existsSync(LOOKUP_CLI), "the lookup is installed too")
})

test("installing twice more changes no byte (no duplicate)", () => {
  const first = readFileSync(HOOKS, "utf8")
  install()
  install()
  assert.equal(readFileSync(HOOKS, "utf8"), first)
})

test("--uninstall-artifacts removes only the artifacts entries and copy; lookup and user stay", () => {
  install("--uninstall-artifacts")
  assert.deepEqual(hooks(), { beforeShellExecution: [USER] })
  assert.equal(JSON.parse(readFileSync(HOOKS, "utf8")).version, 1, "a flag is left in place on uninstall")
  assert.equal(existsSync(INSTALL_DIR), false, "its whole install-dir goes")
  assert.ok(existsSync(LOOKUP_RULE) && existsSync(LOOKUP_CLI), "lookup untouched")
})

test("--uninstall-lookup keeps the artifacts registration and copy", () => {
  install()
  const before = readFileSync(HOOKS, "utf8")
  install("--uninstall-lookup")
  assert.equal(readFileSync(HOOKS, "utf8"), before)
  assert.ok(existsSync(INSTALLED), "artifacts copy stays")
  assert.equal(existsSync(LOOKUP_CLI), false, "the lookup copy went")
})
