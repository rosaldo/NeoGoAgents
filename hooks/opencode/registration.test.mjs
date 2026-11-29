// Valida os metadados de registro com as MESMAS regras do instalador B.3
// (linhas 405-447), sem executar instalacao e sem tocar ~/.config/opencode.
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync, existsSync } from "node:fs"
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

test("registration.block resolves the in-repo plugin without an absolute checkout path", () => {
  const text = readFileSync(BLOCK, "utf8")
  const match = text.match(/const ENTRY = "([^"]+)"/)
  assert.ok(match, "bloco deve declarar o entrypoint relativo do plugin")
  assert.equal(match[1], "hooks/opencode/index.mjs")
  assert.equal(
    existsSync(fileURLToPath(new URL(`../../${match[1]}`, import.meta.url))),
    true,
    `modulo inexistente: ${match[1]}`,
  )
  assert.match(text, /await import\(pathToFileURL\(findEntrypoint\(\)\)\.href\)/)
  assert.equal(text.includes("/home/rosaldo"), false, "checkout absoluto vazou no bloco")
  assert.equal(/export \{ default \} from "\/"/.test(text), false)
  assert.ok(text.includes("scripts/agent-lookup.py"))
  assert.ok(text.includes("catalog/agents.index.json"))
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
  assert.equal(target, ".config/opencode/plugin/neogo-maestro-lookup.mjs")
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
