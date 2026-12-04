// OpenClaw artifacts registration: the repo's scripts/install.sh --tool openclaw against a fake
// HOME (never the real one). The plugin is copied to ~/.openclaw/neogo-artifacts (index.mjs +
// openclaw.plugin.json) and that directory is appended to plugins.load.paths of
// ~/.openclaw/openclaw.json; reinstalls change no byte; --uninstall-artifacts removes only its
// path and the whole directory; --uninstall-lookup keeps them.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const REPO = fileURLToPath(new URL("../..", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "openclaw-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home"), project = join(box, "pwd")
const CONFIG = join(home, ".openclaw", "openclaw.json")
const PLUGIN = join(home, ".openclaw", "neogo-artifacts")
const AGENTS_MD = join(home, ".openclaw", "agency-agents", "maestro", "AGENTS.md")
mkdirSync(join(home, ".openclaw"), { recursive: true })
mkdirSync(project)
writeFileSync(CONFIG, JSON.stringify({ plugins: { load: { paths: ["/opt/mine"] }, entries: { x: { enabled: true } } }, gateway: { mode: "local" } }))

function install(...flags) {
  const env = { ...process.env, HOME: home }
  for (const k of ["NEOGO_ART_ID", "OPENCLAW_HOME"]) delete env[k]
  const r = spawnSync(join(REPO, "scripts", "install.sh"), ["--no-interactive", "--tool", "openclaw", ...flags],
    { cwd: project, env, encoding: "utf8" })
  assert.equal(r.status, 0, r.stdout + r.stderr)
}
const config = () => JSON.parse(readFileSync(CONFIG, "utf8")) // throws if the JSON broke
const files = () => (existsSync(PLUGIN) ? readdirSync(PLUGIN).sort() : [])
const bytes = () => [readFileSync(CONFIG, "utf8"), ...files().map((f) => readFileSync(join(PLUGIN, f), "utf8"))].join("\0")

test("install, reinstall twice, then each uninstall removes only its own resource", () => {
  install()
  assert.deepEqual(config().plugins.load.paths, ["/opt/mine", PLUGIN])
  assert.deepEqual(config().plugins.entries, { x: { enabled: true } })
  assert.deepEqual(config().gateway, { mode: "local" })
  assert.equal(Object.keys(config()).some((k) => k.includes("neogo")), false, "no marker key in OpenClaw's strict root")
  assert.deepEqual(files(), ["index.mjs", "openclaw.plugin.json"])
  assert.equal(readFileSync(join(PLUGIN, "index.mjs"), "utf8"), readFileSync(join(REPO, "integrations/openclaw/artifacts.mjs"), "utf8"))
  assert.equal(JSON.parse(readFileSync(join(PLUGIN, "openclaw.plugin.json"), "utf8")).id, "neogo-artifacts")
  assert.equal(readFileSync(CONFIG, "utf8").includes(REPO), false)
  const first = bytes()
  install(); install()
  assert.equal(bytes(), first, "two more installs change no byte")

  install("--uninstall-artifacts")
  assert.equal(existsSync(PLUGIN), false, "the whole install-dir is gone")
  assert.deepEqual(config().plugins.load.paths, ["/opt/mine"])
  assert.deepEqual(config().plugins.entries, { x: { enabled: true } })
  assert.match(readFileSync(AGENTS_MD, "utf8"), /BEGIN neogo-openclaw-maestro-lookup/, "lookup kept")

  install()
  install("--uninstall-lookup")
  assert.deepEqual(config().plugins.load.paths, ["/opt/mine", PLUGIN])
  assert.deepEqual(files(), ["index.mjs", "openclaw.plugin.json"], "--uninstall-lookup keeps the plugin")
})
