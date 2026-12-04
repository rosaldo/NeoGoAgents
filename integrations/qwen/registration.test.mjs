// Qwen Code artifacts registration, end to end through scripts/install.sh on a repo copy,
// a fake HOME and a fake project (--scope project for the repo-scoped lookup; the artifacts
// registration is always user scope: ~/.qwen/settings.json + ~/.qwen/neogo-artifacts). Never
// touches the real HOME, ~/.qwen or the checkout. Canary: without
// integrations/qwen/artifacts.registration.block the first test fails.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const ROOT = fileURLToPath(new URL("../../", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "qwen-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const repo = join(box, "repo", "NeoGoAgents")
const project = join(box, "project")
const home = join(box, "home")
for (const d of [repo, project, join(home, ".qwen"), join(box, "tmp")]) mkdirSync(d, { recursive: true })
assert.equal(spawnSync("sh", ["-c", 'tar -C "$0" --exclude=./.git -cf - . | tar -C "$1" -xf -', ROOT, repo]).status, 0)

const SETTINGS = join(home, ".qwen", "settings.json")
const ART = join(home, ".qwen", "neogo-artifacts")
const user = { model: { name: "mine" }, hooks: { PreToolUse: [{ matcher: "run_shell_command",
  hooks: [{ type: "command", command: "echo mine" }] }] } }
writeFileSync(SETTINGS, JSON.stringify(user, null, 2) + "\n")

const env = { PATH: process.env.PATH, HOME: home, XDG_CONFIG_HOME: join(box, "cfg"), XDG_DATA_HOME: join(box, "data"),
  XDG_STATE_HOME: join(box, "state"), XDG_CACHE_HOME: join(box, "cache"), UV_CACHE_DIR: process.env.UV_CACHE_DIR || join(box, "uv"),
  GIT_CONFIG_GLOBAL: join(box, "gitconfig"), TMPDIR: join(box, "tmp"), NEOGO_ARTIFACT_ROOT: join(box, "root") }
const install = (...args) => {
  const r = spawnSync(join(repo, "scripts", "install.sh"), ["--no-interactive", "--tool", "qwen", "--scope", "project", ...args],
    { cwd: project, env, encoding: "utf8", timeout: 300000 })
  assert.equal(r.status, 0, r.stdout + r.stderr)
  return r
}
const settings = () => JSON.parse(readFileSync(SETTINGS, "utf8"))
// ours — "event:matcher" of every artifacts entry; theirs — the user's entries, unchanged.
const ours = () => Object.entries(settings().hooks ?? {}).flatMap(([ev, es]) =>
  es.filter((e) => e.neogo === "artifacts").map((e) => `${ev}:${e.matcher ?? "-"}`)).sort()
const theirs = () => ({ model: settings().model, PreToolUse: (settings().hooks?.PreToolUse ?? []).filter((e) => !("neogo" in e)) })
const LOOKUP = join(project, ".qwen", "agents", "maestro.md")
const COPY = join(project, ".neogo-maestro-lookup", "qwen")
const EXPECTED = ["PreToolUse:^run_shell_command$", "SessionEnd:-", "SessionStart:-", "SubagentStart:-", "SubagentStop:-"]

test("install registers the five artifacts events next to the user's entries and the lookup", () => {
  install()
  assert.deepEqual(ours(), EXPECTED)
  assert.deepEqual(theirs(), { model: user.model, PreToolUse: user.hooks.PreToolUse })
  const pre = settings().hooks.PreToolUse.find((e) => e.neogo === "artifacts")
  // 0.15.x reads ms, upstream reads >= 1000 as ms: 10000 is 10 s in both; 10 would be 10 ms
  assert.ok(pre.hooks[0].timeout >= 1000, "a timeout below 1000 is milliseconds on 0.15.x and kills the deny")
  assert.equal(pre.hooks[0].timeout, 10000, "10 s, above the 3 s policy cap")
  assert.equal(pre.hooks[0].command, `exec node "${ART}/artifacts.mjs"`)
  assert.ok(!existsSync(join(project, ".qwen", "settings.json")), "nothing of the artifacts in the project")
  assert.ok(existsSync(join(ART, "artifacts.mjs")) && existsSync(LOOKUP))
  assert.ok(!existsSync(join(COPY, "artifacts.mjs")), "never inside the lookup install-dir")
  assert.doesNotMatch(readFileSync(SETTINGS, "utf8"), new RegExp(ROOT.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")))
})

test("installing twice more changes no byte (no duplicate)", () => {
  const first = readFileSync(SETTINGS, "utf8")
  install()
  install()
  assert.equal(readFileSync(SETTINGS, "utf8"), first)
})

test("--uninstall-artifacts removes only ours; lookup and the user's entries stay", () => {
  install("--uninstall-artifacts")
  assert.deepEqual(ours(), [])
  assert.deepEqual(theirs(), { model: user.model, PreToolUse: user.hooks.PreToolUse })
  assert.ok(!existsSync(ART), "the whole artifacts install-dir is removed")
  assert.ok(existsSync(LOOKUP) && existsSync(join(COPY, "agent-lookup.py")))
})

test("--uninstall-lookup keeps ours", () => {
  install()
  install("--uninstall-lookup")
  assert.deepEqual(ours(), EXPECTED)
  assert.ok(existsSync(join(ART, "artifacts.mjs")))
  assert.ok(!existsSync(join(COPY, "agent-lookup.py")))
  assert.deepEqual(theirs(), { model: user.model, PreToolUse: user.hooks.PreToolUse })
})
