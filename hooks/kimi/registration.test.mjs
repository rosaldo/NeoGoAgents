// Kimi artifacts registration: runs the repo's scripts/install.sh --tool kimi against a
// fake HOME (never the real one) and checks ~/.kimi-code/config.toml: the neogo-kimi-artifacts
// block registers exactly the events artifacts.mjs covers, keeps the user's config, is
// idempotent, and each uninstall removes only its own resource.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const REPO = fileURLToPath(new URL("../..", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "kimi-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const project = join(box, "pwd")
mkdirSync(join(home, ".kimi-code"), { recursive: true })
mkdirSync(project)
const CONFIG = join(home, ".kimi-code", "config.toml")
const COPY = join(home, ".kimi-code", "neogo-artifacts", "artifacts.mjs")
const SYSTEM_MD = join(home, ".config", "kimi", "agents", "maestro", "system.md")
const USER_TOML = 'default_model = "mine"\n\n[[hooks]]\nevent = "Stop"\ncommand = "echo mine"\n'
writeFileSync(CONFIG, USER_TOML)

function install(...flags) {
  const env = { ...process.env, HOME: home }
  for (const k of ["XDG_CONFIG_HOME", "NEOGO_ART_ID"]) delete env[k]
  const r = spawnSync(join(REPO, "scripts", "install.sh"), ["--no-interactive", "--tool", "kimi", ...flags],
    { cwd: project, env, encoding: "utf8" })
  assert.equal(r.status, 0, r.stdout + r.stderr)
  return r
}
const read = (p) => (existsSync(p) ? readFileSync(p, "utf8") : "")
// hooks — the [[hooks]] tables of config.toml as Kimi's loader sees them (tomllib).
function hooks() {
  const r = spawnSync("uvx", ["python", "-c",
    "import json,sys,tomllib; print(json.dumps(tomllib.load(open(sys.argv[1],'rb')).get('hooks',[])))", CONFIG],
  { encoding: "utf8" })
  assert.equal(r.status, 0, r.stderr)
  return JSON.parse(r.stdout)
}
const neogo = () => hooks().filter((h) => h.command.includes("artifacts.mjs"))

test("install registers SessionStart, SessionEnd and PreToolUse(^Bash$, 5 s) next to the user's config", () => {
  install()
  const hs = neogo()
  assert.deepEqual(hs.map((h) => [h.event, h.matcher ?? null, h.timeout ?? null]),
    [["SessionStart", null, null], ["SessionEnd", null, null], ["PreToolUse", "^Bash$", 5]])
  for (const h of hs) {
    // An unknown key in [[hooks]] makes Kimi refuse the whole config.
    assert.deepEqual(Object.keys(h).filter((k) => !["event", "command", "matcher", "timeout"].includes(k)), [])
    assert.equal(h.command, `exec node "${COPY}"`)
  }
  assert.ok(hs.find((h) => h.event === "PreToolUse").timeout > 3, "above the 3 s policy cap")
  assert.ok(read(CONFIG).startsWith(USER_TOML), "the user's config stays first and intact")
  assert.deepEqual(hooks().filter((h) => !h.command.includes("artifacts.mjs")), [{ event: "Stop", command: "echo mine" }])
  assert.equal(read(COPY), read(join(REPO, "hooks", "kimi", "artifacts.mjs")), "installed copy = repo adapter")
  assert.match(read(SYSTEM_MD), /BEGIN neogo-kimi-maestro-lookup/)
})

test("installing twice more changes no byte (no duplicate block)", () => {
  const first = read(CONFIG)
  install()
  install()
  assert.equal(read(CONFIG), first)
  assert.equal(read(CONFIG).split("BEGIN neogo-kimi-artifacts").length, 2)
})

test("--uninstall-artifacts removes only the artifacts block and copy; lookup and user stay", () => {
  const lookup = read(SYSTEM_MD)
  install("--uninstall-artifacts")
  assert.equal(read(CONFIG), USER_TOML, "config.toml back to the user's bytes")
  assert.equal(existsSync(COPY), false)
  assert.equal(read(SYSTEM_MD), lookup, "lookup registration untouched")
})

test("--uninstall-lookup keeps the artifacts registration", () => {
  install()
  const config = read(CONFIG)
  install("--uninstall-lookup")
  assert.doesNotMatch(read(SYSTEM_MD), /BEGIN neogo-kimi-maestro-lookup/)
  assert.equal(read(CONFIG), config)
  assert.ok(existsSync(COPY))
})

test("an inline 'hooks = []' fails closed: rc != 0, a clear fix, config.toml untouched and still valid", () => {
  const home2 = join(box, "home-inline")
  const config = join(home2, ".kimi-code", "config.toml")
  mkdirSync(join(home2, ".kimi-code"), { recursive: true })
  const inline = 'default_model = "mine"\nhooks = []\n'
  writeFileSync(config, inline)
  const env = { ...process.env, HOME: home2 }
  for (const k of ["XDG_CONFIG_HOME", "NEOGO_ART_ID"]) delete env[k]
  const r = spawnSync(join(REPO, "scripts", "install.sh"), ["--no-interactive", "--tool", "kimi"],
    { cwd: project, env, encoding: "utf8" })
  assert.notEqual(r.status, 0, "an install that cannot merge must not exit 0")
  assert.match(r.stdout + r.stderr, /invalid TOML[\s\S]*\[\[hooks\]\]/, "names the cause and the fix")
  assert.equal(read(config), inline, "config.toml byte-identical")
  const parsed = spawnSync("uvx", ["python", "-c", "import sys,tomllib; tomllib.load(open(sys.argv[1],'rb'))", config],
    { encoding: "utf8" })
  assert.equal(parsed.status, 0, parsed.stderr)
  assert.ok(!existsSync(join(home2, ".kimi-code", "neogo-artifacts")), "no installed copy either")
})
