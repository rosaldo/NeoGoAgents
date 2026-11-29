// Valida os metadados de registro com as MESMAS regras do instalador B.3,
// sem executar instalacao e sem tocar ~/.claude.
import test from "node:test"
import assert from "node:assert/strict"
import { existsSync, readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"

const BLOCK = new URL("./registration.block", import.meta.url)
const TARGET = new URL("./target", import.meta.url)
const SOURCES = ["decide.mjs", "intercept.mjs", "hook.mjs"]

const endsWithLf = (buf) => buf.length > 0 && buf[buf.length - 1] === 0x0a
const exactLineCount = (text, marker) =>
  text.split("\n").filter((line) => line.replace(/\r$/, "") === marker).length

test("registration.block satisfaz o contrato de marcadores do instalador", () => {
  const buf = readFileSync(BLOCK)
  assert.equal(endsWithLf(buf), true, "bloco deve terminar com newline")
  const text = buf.toString("utf8")
  const lines = text.replace(/\n$/, "").split("\n")
  const begin = lines[0].replace(/\r$/, "")
  const end = lines[lines.length - 1].replace(/\r$/, "")
  assert.ok(begin && end && begin !== end, "marcadores distintos e nao vazios")
  assert.equal(exactLineCount(text, begin), 1)
  assert.equal(exactLineCount(text, end), 1)
  assert.match(begin, /^"BEGIN .+": ""$/)
  assert.match(end, /^,"END .+": ""$/)
})

test("registration.block e um fragmento JSON valido com PreToolUse", () => {
  const text = readFileSync(BLOCK, "utf8")
  const parsed = JSON.parse(`{\n${text}}`) // fragmento inserido em objeto raiz
  const entries = parsed.hooks?.PreToolUse
  assert.ok(Array.isArray(entries) && entries.length === 1)
  assert.match(entries[0].matcher, /Agent/)
  assert.match(entries[0].matcher, /Task/)
  assert.equal(entries[0].hooks.length, 1)
  assert.equal(entries[0].hooks[0].type, "command")
})

test("comando do hook e fixes, sem shell e aponta para o adapter do repo", () => {
  const text = readFileSync(BLOCK, "utf8")
  const match = text.match(/"command": "([^"]+)"/)
  assert.ok(match, "bloco deve conter um commando fixes")
  const command = match[1]
  assert.match(command, /^node \//)
  assert.equal(/[;&|$`><()]/.test(command), false, "commando sem metacaracteres de shell")
  const modulePath = command.slice("node ".length)
  assert.equal(existsSync(modulePath), true, `modulo inexistente: ${modulePath}`)
  assert.ok(modulePath.endsWith("/hooks/claude/hook.mjs"))
})

test("target e um unico caminho seguro relativo a HOME", () => {
  const buf = readFileSync(TARGET)
  assert.equal(endsWithLf(buf), true)
  const lines = buf.toString("utf8").split("\n").filter((line) => line.trim())
  assert.equal(lines.length, 1)
  const target = lines[0].replace(/\r$/, "")
  assert.ok(target && !target.startsWith("/") && !target.includes(".."))
  assert.ok(!target.includes("\\"))
  assert.match(target, /^[A-Za-z0-9._/-]+$/)
  assert.equal(target, ".claude/settings.json")
})

test("nenhum fato de agente ou regra portatil e duplicado no adapter", () => {
  const index = JSON.parse(
    readFileSync(new URL("../../catalog/agents.index.json", import.meta.url), "utf8"),
  )
  const rule = readFileSync(
    fileURLToPath(new URL("../../templates/maestro-agent-lookup.rule.md", import.meta.url)),
    "utf8",
  )
  const bullets = rule.split("\n").filter((line) => line.startsWith("- "))
  for (const name of SOURCES) {
    const text = readFileSync(new URL(`./${name}`, import.meta.url), "utf8")
    for (const agent of index.agents) {
      assert.ok(!text.includes(`"${agent.slug}"`), `${name}: slug duplicado ${agent.slug}`)
      assert.ok(!text.includes(`"${agent.name}"`), `${name}: nome duplicado ${agent.name}`)
    }
    assert.ok(!text.includes("tools_declared"), `${name}: campo do indice duplicado`)
    for (const bullet of bullets) {
      assert.ok(!text.includes(bullet), `${name}: regra portatil duplicada`)
    }
  }
})
