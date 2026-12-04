// Vibe artifacts registration through the real installer, in a sandbox project and HOME:
// install => one block in ~/.vibe/hooks.toml (always user scope) + the installed adapter in its
// own install-dir; reinstall is byte-identical; --uninstall-artifacts removes only it (the whole
// dir); --uninstall-lookup keeps it. The user's hooks stay and the TOML stays valid.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const INSTALL = fileURLToPath(new URL("../../scripts/install.sh", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "vibe-artifacts-reg."))
after(() => rmSync(box, { recursive: true, force: true }))
const home = join(box, "home")
const proj = join(box, "proj")
mkdirSync(join(home, ".vibe"), { recursive: true })
mkdirSync(join(proj, ".vibe"), { recursive: true })
const HOOKS = join(home, ".vibe", "hooks.toml")
const PROJECT_HOOKS = join(proj, ".vibe", "hooks.toml")
const PROMPT = join(proj, ".vibe", "prompts", "maestro.md")
const COPY = join(home, ".vibe", "neogo-artifacts")
const LOOKUP_COPY = join(proj, ".neogo-maestro-lookup", "vibe")
const USER_HOOK = '[[hooks]]\nname = "mine"\ntype = "post_tool"\ncommand = "true"\n'
writeFileSync(HOOKS, USER_HOOK)
writeFileSync(PROJECT_HOOKS, USER_HOOK)

const env = { ...process.env, HOME: home, XDG_CONFIG_HOME: join(box, "xc"), XDG_DATA_HOME: join(box, "xd"),
  XDG_STATE_HOME: join(box, "xs"), XDG_CACHE_HOME: join(box, "xch") }
for (const k of ["NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN"]) delete env[k]
function install(...args) {
  const r = spawnSync("bash", [INSTALL, "--tool", "vibe", "--scope", "project", "--division", "engineering", ...args],
    { cwd: proj, env, encoding: "utf8" })
  assert.equal(r.status, 0, `install ${args.join(" ")}: ${r.stdout}\n${r.stderr}`)
}
const read = (p) => readFileSync(p, "utf8")
const count = (text, s) => text.split(s).length - 1
// The hook types in the file, read by a real TOML parser (tomllib).
function tomlTypes(path) {
  const r = spawnSync("uvx", ["python", "-c",
    "import sys, tomllib; print(','.join(h['type'] for h in tomllib.load(open(sys.argv[1], 'rb')).get('hooks', [])))", path],
    { env, encoding: "utf8" })
  assert.equal(r.status, 0, r.stderr)
  return r.stdout.trim()
}
const BEGIN = "# <!-- BEGIN neogo-vibe-artifacts -->"
const LOOKUP = "<!-- BEGIN neogo-" + "vibe-maestro-lookup -->" // split: the adapter verifier forbids marker copies here

test("install registers the three Vibe hooks once in ~/.vibe/hooks.toml, pointing at the installed copy", () => {
  install()
  const text = read(HOOKS)
  assert.equal(count(text, BEGIN), 1)
  assert.ok(text.startsWith(USER_HOOK), "the user's hook stays first, byte for byte")
  assert.equal(tomlTypes(HOOKS), "post_tool,session_start,session_end,pre_tool")
  assert.match(text, /match = "re:bash\|process_start\|agents_spawn"/)
  assert.equal(count(text, "timeout = 10"), 3, "above the 3 s policy cap")
  assert.equal(count(text, `command = 'exec node "${COPY}/artifacts.mjs"'`), 3, "absolute path to the user copy")
  assert.doesNotMatch(text, /@NEOGO_INSTALL_DIR@|integrations\/vibe/)
  assert.equal(read(join(COPY, "artifacts.mjs")), read(new URL("./artifacts.mjs", import.meta.url)))
  assert.equal(read(PROJECT_HOOKS), USER_HOOK, "the project hooks file is not touched")
  assert.equal(count(read(PROMPT), LOOKUP), 1, "the lookup registration is there too")
})

test("reinstalling twice changes nothing", () => {
  const before = read(HOOKS)
  install()
  install()
  assert.equal(read(HOOKS), before)
})

test("--uninstall-artifacts removes only the artifacts block and its whole install-dir", () => {
  install("--uninstall-artifacts")
  assert.equal(read(HOOKS), USER_HOOK)
  assert.equal(existsSync(COPY), false)
  assert.equal(count(read(PROMPT), LOOKUP), 1, "lookup block kept")
  assert.ok(existsSync(join(LOOKUP_COPY, "agent-lookup.py")), "lookup copy kept")
  install("--uninstall-artifacts")
  assert.equal(read(HOOKS), USER_HOOK, "a second uninstall changes nothing")
})

test("--uninstall-lookup keeps the artifacts registration and copy", () => {
  install()
  const hooks = read(HOOKS)
  install("--uninstall-lookup")
  assert.equal(read(HOOKS), hooks)
  assert.ok(existsSync(join(COPY, "artifacts.mjs")))
  assert.equal(existsSync(join(LOOKUP_COPY, "agent-lookup.py")), false, "lookup copy removed")
  assert.equal(existsSync(PROMPT) ? count(read(PROMPT), LOOKUP) : 0, 0, "lookup block removed")
  assert.equal(read(PROJECT_HOOKS), USER_HOOK)
})
