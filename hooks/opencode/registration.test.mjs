// Valida os metadados de registro com as MESMAS regras do instalador B.3
// (linhas 405-447), sem executar instalacao e sem tocar ~/.config/opencode.
import test from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { readFileSync, existsSync, writeFileSync, mkdtempSync, rmSync, unlinkSync } from "node:fs"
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
  assert.equal(endsWithLf(buf), true, "bloco deve terminar com newline")
  const text = buf.toString("utf8")
  const lines = text.replace(/\n$/, "").split("\n")
  const begin = lines[0].replace(/\r$/, "")
  const end = lines[lines.length - 1].replace(/\r$/, "")
  assert.ok(begin && end && begin !== end, "marcadores distintos e nao vazios")
  assert.equal(exactLineCount(text, begin), 1)
  assert.equal(exactLineCount(text, end), 1)
  assert.match(begin, /^<!-- BEGIN|^.*<!-- BEGIN .*-->$/)
  assert.match(end, /^<!-- END|^.*<!-- END .*-->$/)
})

test("registration.block resolves from the plugin file, never from cwd", () => {
  const text = readFileSync(BLOCK, "utf8")
  assert.match(text, /new URL\("\.\/neogo-maestro-lookup-index\.mjs", import\.meta\.url\)/)
  assert.equal(text.includes("process.cwd"), false, "resolucao nao pode depender do cwd")
  assert.equal(text.includes("/home/rosaldo"), false, "checkout absoluto vazou no bloco")
  assert.match(text, /modulo acompanhante ausente/)
  assert.match(text, /Correcao: reinstale o adapter opencode \(install.sh --tool opencode\)/)
  // Instalacao autocontida (dono, 2026-12-01): nenhum caminho do repo no bloco.
  assert.equal(text.includes("scripts/agent-lookup.py"), false)
  assert.equal(text.includes("catalog/agents.index.json"), false)

  const tempRoot = existsSync("/tmp/opencode") ? "/tmp/opencode" : tmpdir()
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
      .replace('new URL("../../templates/maestro-agent-lookup.rule.md", import.meta.url)',
        `new URL("${prefix}/templates/maestro-agent-lookup.rule.md", import.meta.url)`)
    assert.equal(/["']\/home\//.test(companion), false, "specifier absoluto vazou")
    writeFileSync(companionPath, companion)

    // cwd é a pasta temporária, fora do checkout: o registro ainda carrega.
    assert.deepEqual(JSON.parse(run().trim()), {
      id: "neogo-maestro-agent-lookup", setup: "function",
    })

    unlinkSync(companionPath)
    let failure = ""
    try {
      run()
      assert.fail("import deveria falhar sem o modulo acompanhante")
    } catch (error) {
      failure = `${error.stderr || ""} ${error.message || ""}`
    }
    assert.match(failure, /modulo acompanhante ausente/)
    assert.match(failure, /Correcao: reinstale/)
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
    readFileSync(new URL("../../catalog/agents.index.json", import.meta.url), "utf8"),
  )
  const sources = ["decide.mjs", "intercept.mjs", "index.mjs"]
  for (const name of sources) {
    const text = readFileSync(new URL(`./${name}`, import.meta.url), "utf8")
    for (const agent of index.agents) {
      assert.ok(!text.includes(`"${agent.slug}"`), `${name}: slug duplicado ${agent.slug}`)
      assert.ok(!text.includes(`"${agent.name}"`), `${name}: nome duplicado ${agent.name}`)
    }
    assert.ok(!text.includes("tools_declared"), `${name}: campo do indice duplicado`)
  }
  assert.equal(typeof HERE, "string")
})
