// Testes do adapter OpenCode sem harness real: apenas funcoes puras e runner
// falso. Execute com: node --test hooks/opencode/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import {
  SUBAGENT_TOOL,
  LOOKUP_HEADER,
  decideInterception,
  extractQuery,
  buildLookupArgv,
  parseLookupResult,
  composePrompt,
  injectRule,
} from "./decide.mjs"
import { makeBeforeHandler } from "./intercept.mjs"

const OBSERVED = JSON.stringify({ mode: "query", matches: [{ marker: "OBSERVED-FROM-CLI" }] })
const EVENT = () => ({ tool: SUBAGENT_TOOL, input: { prompt: "Qual agente cuida do deploy?" } })

test("decideInterception detecta intencao de escolha/delegacao", () => {
  const prompts = [
    "Qual agente deve revisar este contrato?",
    "Which agent should handle the deploy?",
    "Delegar para um especialista em billing, por favor.",
    "Choose an agent for the migration.",
    "Preciso de delegação: selecione um especialista.",
  ]
  for (const prompt of prompts) {
    const decision = decideInterception(prompt)
    assert.equal(decision.intercept, true, prompt)
    assert.ok(decision.query.length > 0, prompt)
    assert.match(decision.reason, /^intent:/)
  }
})

test("decideInterception nao intercepta prompt sem intencao de agente", () => {
  const decision = decideInterception("Explique a diferenca entre HTTP e gRPC.")
  assert.equal(decision.intercept, false)
  assert.equal(decision.query, null)
})

test("extractQuery usa consulta explicita quando presente", () => {
  assert.equal(extractQuery('Use lookup: "relatorio mensal" para revisar'), "relatorio mensal")
  assert.equal(extractQuery("--query alvo"), "alvo")
})

test("buildLookupArgv mantem argv fixo e sem shell", () => {
  const query = "alvo com espacos; echo HACK"
  assert.deepEqual(buildLookupArgv("/repo/scripts/agent-lookup.py", query), [
    "python",
    "/repo/scripts/agent-lookup.py",
    "--query",
    query,
  ])
})

test("prompt reescrito contem resultado observado do CLI", async () => {
  let seen = null
  const handler = makeBeforeHandler({
    runLookup: async (query) => {
      seen = query
      return OBSERVED
    },
  })
  const event = EVENT()
  const outcome = await handler(event)
  assert.equal(outcome.changed, true)
  assert.equal(seen, "Qual agente cuida do deploy?")
  assert.ok(event.input.prompt.includes(LOOKUP_HEADER))
  assert.ok(event.input.prompt.includes(OBSERVED))
  assert.ok(event.input.prompt.includes("Qual agente cuida do deploy?"))
})

test("falha do lookup bloqueia e nao altera o prompt", async () => {
  const handler = makeBeforeHandler({
    runLookup: async () => {
      throw new Error("uvx indisponivel")
    },
  })
  const event = EVENT()
  const before = event.input.prompt
  await assert.rejects(() => handler(event), /uvx indisponivel/)
  assert.equal(event.input.prompt, before)
})

test("saida invalida ou sem matches bloqueia (zero delegacao)", async () => {
  const badJson = makeBeforeHandler({ runLookup: async () => "nao-e-json" })
  await assert.rejects(() => badJson(EVENT()), /nao-JSON/)
  const empty = makeBeforeHandler({
    runLookup: async () => JSON.stringify({ mode: "query", matches: [] }),
  })
  await assert.rejects(() => empty(EVENT()), /sem correspondencias/)
  assert.deepEqual(parseLookupResult(OBSERVED).matches, [{ marker: "OBSERVED-FROM-CLI" }])
})

test("handler ignora ferramenta que nao e subagent", async () => {
  let called = false
  const handler = makeBeforeHandler({
    runLookup: async () => {
      called = true
      return OBSERVED
    },
  })
  const event = { tool: "read", input: { prompt: "Qual agente cuida do deploy?" } }
  assert.equal((await handler(event)).changed, false)
  assert.equal(called, false)
})

test("context injeta somente a regra portatil, nunca o indice", () => {
  const rule = readFileSync(
    fileURLToPath(new URL("../../templates/maestro-agent-lookup.rule.md", import.meta.url)),
    "utf8",
  )
  const index = JSON.parse(
    readFileSync(
      fileURLToPath(new URL("../../catalog/agents.index.json", import.meta.url)),
      "utf8",
    ),
  )
  const system = []
  injectRule(system, rule)
  injectRule(system, rule) // idempotente
  assert.equal(system.length, 1)
  assert.deepEqual(system[0], { type: "text", text: rule })
  assert.ok(!system[0].text.includes("catalog/agents.index.json"))
  assert.ok(!system[0].text.includes("tools_declared"))
  for (const agent of index.agents) {
    assert.ok(!system[0].text.includes(agent.slug), `slug vazado: ${agent.slug}`)
    if (agent.description.length >= 12) {
      assert.ok(
        !system[0].text.includes(agent.description),
        `descricao vazada: ${agent.description}`,
      )
    }
  }
})

test("composePrompt nao inventa conteudo alem do stdout observado", () => {
  const result = composePrompt("prompt original", OBSERVED)
  assert.equal(result, `prompt original\n\n${LOOKUP_HEADER}\n${OBSERVED}\n`)
})
