// Validates the registration metadata with the SAME rules as installer B.3
// (lines 405-447), without running an installation and without touching ~/.config/opencode.
import test from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { readFileSync, existsSync, writeFileSync, mkdtempSync, rmSync, unlinkSync, copyFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join, relative } from "node:path"
import { fileURLToPath } from "node:url"

const HERE = fileURLToPath(new URL(".", import.meta.url))
const BLOCK = new URL("./registration.block", import.meta.url)
const TARGET = new URL("./target", import.meta.url)

const endsWithLf = (buf) => buf.length > 0 && buf[buf.length - 1] === 0x0a
const exactLineCount = (text, marker) =>
  text.split("\n").filter((line) => line.replace(/\r$/, "") === marker).length

test("registration.block satisfies installer marker contract", () => {
  const buf = readFileSync(BLOCK)
  assert.equal(endsWithLf(buf), true, "block must end with a newline")
  const text = buf.toString("utf8")
  const lines = text.replace(/\n$/, "").split("\n")
  const begin = lines[0].replace(/\r$/, "")
  const end = lines[lines.length - 1].replace(/\r$/, "")
  assert.ok(begin && end && begin !== end, "distinct, non-empty markers")
  assert.equal(exactLineCount(text, begin), 1)
  assert.equal(exactLineCount(text, end), 1)
  assert.match(begin, /^<!-- BEGIN|^.*<!-- BEGIN .*-->$/)
  assert.match(end, /^<!-- END|^.*<!-- END .*-->$/)
})

test("registration.block resolves from the plugin file, never from cwd", () => {
  const text = readFileSync(BLOCK, "utf8")
  assert.match(text, /new URL\("\.\/neogo-maestro-lookup-index\.mjs", import\.meta\.url\)/)
  assert.equal(text.includes("process.cwd"), false, "resolution must not depend on cwd")
  assert.equal(text.includes("/home/rosaldo"), false, "absolute checkout leaked into the block")
  assert.match(text, /companion module missing/)
  assert.match(text, /Fix: reinstall the opencode adapter \(install.sh --tool opencode\)/)
  // Self-contained installation (owner, 2026-12-01): no repo path in the block.
  assert.equal(text.includes("scripts/agent-lookup.py"), false)
  assert.equal(text.includes("agents/agents.index.json"), false)

  const tempRoot = tmpdir() // the caller's TMPDIR, never a fixed /tmp path
  const dir = mkdtempSync(join(tempRoot, "t3-registration-"))
  const pluginPath = join(dir, "neogo-maestro-lookup.js")
  const companionPath = join(dir, "neogo-maestro-lookup-index.mjs")
  const probe = "const m = await import(process.argv[1]); " +
    "console.log(JSON.stringify({id:m.default.id,setup:typeof m.default.setup}))"
  const run = () => execFileSync(process.execPath,
    ["--input-type=module", "-e", probe, pluginPath],
    { cwd: dir, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] })
  try {
    writeFileSync(pluginPath, text)
    const source = readFileSync(new URL("./index.mjs", import.meta.url), "utf8")
    const repoRel = relative(dir, HERE).replace(/\\/g, "/")
    const prefix = repoRel.startsWith(".") ? repoRel : `./${repoRel}`
    const companion = source
      .replace('from "./intercept.mjs"', `from "${prefix}/intercept.mjs"`)
      .replace('from "./decide.mjs"', `from "${prefix}/decide.mjs"`)
      .replace('new URL("../../scripts/agent-lookup.py", import.meta.url)',
        `new URL("${prefix}/scripts/agent-lookup.py", import.meta.url)`)
      .replace('new URL("../../adapters/maestro-agent-lookup.rule.md", import.meta.url)',
        `new URL("${prefix}/adapters/maestro-agent-lookup.rule.md", import.meta.url)`)
    assert.equal(/["']\/home\//.test(companion), false, "absolute specifier leaked")
    writeFileSync(companionPath, companion)

    // cwd is the temporary folder, outside the checkout: the registration still loads.
    assert.deepEqual(JSON.parse(run().trim()), {
      id: "neogo-maestro-agent-lookup", setup: "function",
    })

    unlinkSync(companionPath)
    let failure = ""
    try {
      run()
      assert.fail("import should fail without the companion module")
    } catch (error) {
      failure = `${error.stderr || ""} ${error.message || ""}`
    }
    assert.match(failure, /companion module missing/)
    assert.match(failure, /Fix: reinstall/)
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})

test("target is a single HOME-relative safe path", () => {
  const buf = readFileSync(TARGET)
  assert.equal(endsWithLf(buf), true)
  const lines = buf.toString("utf8").split("\n").filter((line) => line.trim())
  assert.equal(lines.length, 1)
  const target = lines[0].replace(/\r$/, "")
  assert.ok(target && !target.startsWith("/") && !target.includes(".."))
  assert.ok(!target.includes("\\"))
  assert.match(target, /^[A-Za-z0-9._/-]+$/)
  // OpenCode v2.3.2 loads from plugin/ only .js/.ts files: a .mjs target is never loaded.
  assert.match(target, /\.(js|ts)$/, "target must end in .js or .ts")
  assert.equal(target, ".config/opencode/plugin/neogo-maestro-lookup.js")
})

test("plugin entrypoint loads without OpenCode and exports V2 id/setup", async () => {
  const plugin = await import(new URL("./index.mjs", import.meta.url))
  assert.equal(typeof plugin.default.id, "string")
  assert.equal(typeof plugin.default.setup, "function")
})

test("no agent roster duplicated in adapter source", () => {
  const index = JSON.parse(
    readFileSync(new URL("../../agents/agents.index.json", import.meta.url), "utf8"),
  )
  const sources = ["decide.mjs", "intercept.mjs", "index.mjs"]
  for (const name of sources) {
    const text = readFileSync(new URL(`./${name}`, import.meta.url), "utf8")
    for (const agent of index.agents) {
      assert.ok(!text.includes(`"${agent.slug}"`), `${name}: duplicated slug ${agent.slug}`)
      assert.ok(!text.includes(`"${agent.name}"`), `${name}: duplicated name ${agent.name}`)
    }
    assert.ok(!text.includes("tools_declared"), `${name}: duplicated index field`)
  }
  assert.equal(typeof HERE, "string")
})

test("artifacts registration: own plugin file, -artifacts marker, distinct companion, loads from any cwd", () => {
  const block = readFileSync(new URL("./artifacts.registration.block", import.meta.url), "utf8")
  const lines = block.replace(/\n$/, "").split("\n")
  assert.equal(lines[0], "// <!-- BEGIN neogo-opencode-artifacts -->")
  assert.equal(lines.at(-1), "// <!-- END neogo-opencode-artifacts -->")
  const target = readFileSync(new URL("./artifacts.target", import.meta.url), "utf8")
  // OpenCode v2.3.2 loads from plugin/ only files ending in .ts or .js (PluginSourceDirectory.discover):
  // a .mjs target is installed but never loaded. Companions stay .mjs so they are never loaded as plugins.
  assert.match(target, /\.(js|ts)\n$/, "artifacts.target must end in .js or .ts")
  assert.equal(target, "~/.config/opencode/plugin/neogo-artifacts.js\n")
  const companions = readFileSync(new URL("./artifacts.resource", import.meta.url), "utf8")
    .split("\n").filter((l) => l.trim() && !l.startsWith("#")).map((l) => l.trim().split(/\s+/))
  assert.deepEqual(companions, [["hooks/opencode/artifacts.mjs", "neogo-artifacts-core.mjs"]])
  const lookupNames = readFileSync(new URL("./resource", import.meta.url), "utf8")
    .split("\n").filter((l) => l.trim() && !l.startsWith("#")).map((l) => l.trim().split(/\s+/)[1])
  assert.equal(lookupNames.includes("neogo-artifacts-core.mjs"), false, "companion name shared with lookup")
  assert.equal(block.includes("neogo-maestro-lookup"), false, "the artifacts plugin never loads the lookup")

  const dir = mkdtempSync(join(tmpdir(), "t13-artifacts-registration-"))
  const plugin = join(dir, "neogo-artifacts.js")
  const probe = "const m = await import(process.argv[1]); console.log(m.default.id, typeof m.default.setup)"
  const run = () => execFileSync(process.execPath, ["--input-type=module", "-e", probe, plugin],
    { cwd: dir, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] })
  try {
    writeFileSync(plugin, block)
    copyFileSync(new URL("./artifacts.mjs", import.meta.url), join(dir, "neogo-artifacts-core.mjs"))
    assert.equal(run().trim(), "neogo-artifacts function")
    unlinkSync(join(dir, "neogo-artifacts-core.mjs"))
    assert.throws(run, (error) => /companion module missing/.test(error.stderr) && /install\.sh --tool opencode/.test(error.stderr))
  } finally {
    rmSync(dir, { recursive: true, force: true })
  }
})
