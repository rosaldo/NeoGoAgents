// Gemini CLI artifacts registration: the real installer (a copy of this checkout) against a
// fake HOME and a fake project. Never touches the real HOME, ~/.gemini or the real state.
// The lookup is project scope; the artifacts registration is always user scope, so it lands in
// ~/.gemini/settings.json next to the user's entries, its copy in ~/.gemini/neogo-artifacts/gemini-cli.
import test, { after } from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const REPO = fileURLToPath(new URL("../..", import.meta.url))
const box = mkdtempSync(join(tmpdir(), "gemini-registration-test."))
after(() => rmSync(box, { recursive: true, force: true }))
const repo = join(box, "repo")
const home = join(box, "home")
const project = join(box, "project")
for (const d of [repo, home, project]) mkdirSync(d, { recursive: true })
spawnSync("/bin/sh", ["-c", 'tar -C "$0" --exclude=./.git -cf - . | tar -C "$1" -xf -', REPO, repo])

const settings = join(home, ".gemini", "settings.json")
const copy = join(home, ".gemini", "neogo-artifacts", "gemini-cli")
const lookupCopy = join(project, ".neogo-maestro-lookup", "gemini-cli")
const user = { theme: "mine", hooks: { BeforeTool: [{ matcher: "write_file", hooks: [{ type: "command", command: "echo mine" }] }] } }
mkdirSync(join(home, ".gemini"), { recursive: true })
writeFileSync(settings, JSON.stringify(user) + "\n")

const env = { ...process.env, HOME: home }
for (const k of ["XDG_CONFIG_HOME", "GEMINI_AGENTS_DIR", "NEOGO_ART_ID"]) delete env[k]
function install(...args) {
  const r = spawnSync(join(repo, "scripts", "install.sh"), ["--no-interactive", "--tool", "gemini-cli", "--scope", "project", ...args],
    { cwd: project, env, encoding: "utf8", timeout: 300000 })
  assert.equal(r.status, 0, `install ${args.join(" ")}:\n${r.stdout}${r.stderr}`)
  return r
}
const read = () => JSON.parse(readFileSync(settings, "utf8"))
// state — event:owner:matcher for every hook group, sorted (owner = user | artifacts).
const state = () => Object.entries(read().hooks ?? {}).flatMap(([ev, gs]) =>
  gs.map((g) => `${ev}:${g.neogo ?? "user"}:${g.matcher ?? "-"}`)).sort().join(",")
const ART = "BeforeTool:artifacts:run_shell_command,BeforeTool:user:write_file,SessionEnd:artifacts:*,SessionStart:artifacts:*"
const lookupBlock = () => existsSync(join(project, ".gemini/agents/maestro.md"))
  && readFileSync(join(project, ".gemini/agents/maestro.md"), "utf8").includes("BEGIN neogo-gemini-cli-maestro-lookup")

test("install registers SessionStart, BeforeTool(run_shell_command) and SessionEnd next to the user's entry", () => {
  install()
  assert.equal(state(), ART)
  assert.equal(read().theme, "mine")
  assert.equal(readFileSync(join(copy, "artifacts.mjs"), "utf8"), readFileSync(join(REPO, "hooks/gemini/artifacts.mjs"), "utf8"))
  assert.ok(lookupBlock(), "the lookup registration is installed too")
  for (const [ev, gs] of Object.entries(read().hooks)) for (const g of gs.filter((x) => x.neogo)) {
    const h = g.hooks[0]
    assert.equal(h.command, `node "${join(copy, "artifacts.mjs")}" "$PPID"`, ev)
    assert.ok(h.timeout > 3000, `${ev} timeout ${h.timeout} ms is above the 3 s policy cap`)
  }
  // the repo path as a whole path, not as the prefix of a sibling such as <repo>-tmp (a TMPDIR)
  assert.doesNotMatch(readFileSync(settings, "utf8"), new RegExp(REPO.replace(/\/$/, "").replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "(?![\\w.-])"))
})

test("the registered command runs the installed hook end to end (core from the installer in HOME/bin)", () => {
  // Only a user-scope install puts the core in $HOME/bin (install.sh: install_artifacts_bin).
  install("--scope", "user")
  assert.ok(existsSync(join(home, "bin", "neogo-artifacts")), "user-scope install put the core in HOME/bin")
  const cmd = read().hooks.SessionStart.find((g) => g.neogo).hooks[0].command
  const root = join(box, "art")
  const r = spawnSync("/bin/sh", ["-c", cmd], { cwd: project, encoding: "utf8",
    env: { ...env, GEMINI_PROJECT_DIR: project, NEOGO_ARTIFACT_ROOT: root, TMPDIR: box },
    input: JSON.stringify({ hook_event_name: "SessionStart", session_id: "g1", source: "startup", cwd: project }) })
  assert.equal(r.status, 0, r.stderr)
  const row = readFileSync(join(root, "registry.tsv"), "utf8").split("\n").map((l) => l.split("\t"))
    .find((c) => c[10] === "g1" && c[1] === "scratch")
  assert.ok(row, "session registered by the installed hook")
  assert.equal(row[8], "active")
})

test("reinstalling twice changes no byte (no duplicate entry)", () => {
  const first = readFileSync(settings, "utf8")
  install()
  install()
  assert.equal(readFileSync(settings, "utf8"), first)
  assert.equal(state(), ART)
})

test("--uninstall-lookup keeps the artifacts registration and its copy", () => {
  install("--uninstall-lookup")
  assert.equal(state(), ART)
  assert.ok(existsSync(join(copy, "artifacts.mjs")))
  assert.ok(!lookupBlock(), "the lookup registration is gone")
  assert.ok(!existsSync(join(lookupCopy, "agent-lookup.py")), "the lookup copy is gone")
})

test("--uninstall-artifacts removes only the artifacts registration and copy; lookup and user stay", () => {
  install()
  install("--uninstall-artifacts")
  assert.equal(state(), "BeforeTool:user:write_file")
  assert.equal(read().theme, "mine")
  assert.ok(!existsSync(copy), "its whole install-dir goes")
  assert.ok(lookupBlock(), "the lookup registration stays")
  assert.ok(existsSync(join(lookupCopy, "agent-lookup.py")), "the lookup copy stays")
})
