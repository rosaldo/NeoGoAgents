// Valida os metadados de registro com as MESMAS regras do instalador B.3,
// sem executar instalacao e sem tocar ~/.claude.
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath, pathToFileURL } from "node:url"

const BLOCK = new URL("./registration.block", import.meta.url)
const TARGET = new URL("./target", import.meta.url)
const INSTALL_DIR = new URL("./install-dir", import.meta.url)
const RESOURCE = new URL("./resource", import.meta.url)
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

test("comando do hook aponta so para a copia instalada, sem caminho do repo", () => {
  const parsed = JSON.parse(`{\n${readFileSync(BLOCK, "utf8")}}`)
  const command = parsed.hooks.PreToolUse[0].hooks[0].command
  // Falha do node (nao iniciou, quebrou) vira exit 2: bloqueio documentado do PreToolUse.
  // Exit 0 so segue se um segundo node (nao o hook) fizer o parse e achar hookSpecificOutput
  // de PreToolUse com permissionDecision allow|deny; falha do node, saida vazia, nao-JSON
  // ou sem essa decisao = exit 2.
  assert.equal(command, "out=$(node \"@NEOGO_INSTALL_DIR@/hook.mjs\") && [ -n \"$out\" ] && res=$(printf \"%s\" \"$out\" | node -e 'const s=require(\"fs\").readFileSync(0,\"utf8\"),h=JSON.parse(s).hookSpecificOutput;if(h.hookEventName!==\"PreToolUse\"||![\"allow\",\"deny\"].includes(h.permissionDecision))process.exit(2);process.stdout.write(s)') && [ \"$res\" = \"$out\" ] && printf \"%s\\n\" \"$out\" || { echo \"neogo-maestro-lookup: hook falhou; delegacao bloqueada\" >&2; exit 2; }")
  assert.equal(/`/.test(command), false, "sem crase")
  assert.match(readFileSync(INSTALL_DIR, "utf8"), /^~\/\.claude\/[A-Za-z0-9._-]+\n$/)
})

test("resource cobre todo specifier relativo das fontes instaladas", () => {
  const root = new URL("../../", import.meta.url)
  const sources = new Map(readFileSync(RESOURCE, "utf8").split("\n")
    .map((line) => line.trim())
    .filter((line) => line && !line.startsWith("#"))
    .map((line) => line.split(/\s+/))
    .map(([source, name]) => [fileURLToPath(new URL(source, root)), name]))
  assert.ok([...sources.values()].includes("hook.mjs"))
  for (const source of sources.keys()) {
    if (!/\.(mjs|py)$/.test(source)) continue
    const text = readFileSync(source, "utf8")
    for (const [, spec] of text.matchAll(/["'](\.\.?\/[^"'\n]+)["']/g)) {
      const resolved = fileURLToPath(new URL(spec, pathToFileURL(source)))
      assert.ok(sources.has(resolved), `${source}: ${spec} fora do resource (a copia instalada quebraria)`)
    }
  }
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
    readFileSync(new URL("../../agents/agents.index.json", import.meta.url), "utf8"),
  )
  const rule = readFileSync(
    fileURLToPath(new URL("../../integrations/maestro-agent-lookup.rule.md", import.meta.url)),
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
