// Testes do adapter OpenCode sem harness real: funcoes puras, runner falso e
// execucoes reais e offline do CLI. Execute com: node --test hooks/opencode/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import {
  SUBAGENT_TOOL,
  LOOKUP_HEADER,
  buildLookupArgv,
  parseHarnessProfile,
  composePrompt,
  injectRule,
} from "./decide.mjs"
import { makeBeforeHandler } from "./intercept.mjs"
import plugin, { runLookup as realLookup, loadProfile } from "./index.mjs"

const PROFILE = loadProfile()
const OBSERVED = JSON.stringify({ mode: "name", matches: [{ slug: "observed-from-cli", name: "Observed From Cli" }] })
const EVENT = (input = { agent: "observed-from-cli", prompt: "rode os testes" }) => ({ tool: SUBAGENT_TOOL, input })
const neverCalled = async () => {
  throw new Error("lookup nao deveria ser chamado")
}
const handlerWith = (runLookup, profile = PROFILE) => makeBeforeHandler({ runLookup, loadProfile: () => profile })

test("perfil do OpenCode vem do harness.json: campo agent e built-ins general/explore", () => {
  assert.equal(PROFILE.agent_field, "agent")
  assert.equal(PROFILE.default_agent, null)
  assert.deepEqual([...PROFILE.builtin_agents], ["general", "explore"])
  assert.equal(typeof plugin.setup, "function")
})

test("buildLookupArgv usa --name com o agente como UM argumento, sem shell", () => {
  const name = "alvo com espacos; echo HACK"
  assert.deepEqual(buildLookupArgv("/x/agent-lookup.py", name), ["python", "/x/agent-lookup.py", "--name", name])
})

test("agente do indice: lookup pelo nome exato e resultado anexado ao prompt", async () => {
  let seen = null
  const event = EVENT()
  const outcome = await handlerWith(async (agent) => {
    seen = agent
    return OBSERVED
  })(event)
  assert.equal(outcome.changed, true)
  assert.equal(seen, "observed-from-cli")
  assert.ok(event.input.prompt.includes(LOOKUP_HEADER))
  assert.ok(event.input.prompt.includes(OBSERVED))
})

test("built-in do OpenCode segue sem consultar o indice", async () => {
  const event = EVENT({ agent: "explore", prompt: "x" })
  const outcome = await handlerWith(neverCalled)(event)
  assert.equal(outcome.changed, false)
  assert.equal(outcome.reason, "builtin:explore")
  assert.equal(event.input.prompt, "x")
})

test("agent ausente, invalido ou perfil quebrado bloqueia", async () => {
  await assert.rejects(() => handlerWith(neverCalled)(EVENT({ prompt: "sem agente" })), /agent ausente/)
  await assert.rejects(() => handlerWith(neverCalled)(EVENT({ agent: 7 })), /agent invalido/)
  const broken = makeBeforeHandler({ runLookup: neverCalled, loadProfile: () => parseHarnessProfile("{}") })
  await assert.rejects(() => broken(EVENT()), /harness\.json/)
})

test("falha do lookup, saida invalida ou outro agente bloqueia sem alterar o prompt", async () => {
  for (const [runLookup, reason] of [
    [async () => { throw new Error("uvx indisponivel") }, /uvx indisponivel/],
    [async () => "nao-e-json", /nao-JSON/],
    [async () => JSON.stringify({ mode: "name", matches: [] }), /sem correspondencia/],
    [async () => OBSERVED.replace(/observed-from-cli/g, "outro"), /nao corresponde/],
  ]) {
    const event = EVENT()
    await assert.rejects(() => handlerWith(runLookup)(event), reason)
    assert.equal(event.input.prompt, "rode os testes")
  }
})

test("handler ignora ferramenta que nao e subagent", async () => {
  assert.equal((await handlerWith(neverCalled)({ tool: "read", input: { agent: "x" } })).changed, false)
})

test("CLI real: slug do indice segue; nome desconhecido e negado", async () => {
  const known = EVENT({ agent: "reality-checker", prompt: "a and the specialist gate" })
  assert.equal((await handlerWith(realLookup)(known)).changed, true)
  assert.match(known.input.prompt, /"slug":"reality-checker"/)
  await assert.rejects(() => handlerWith(realLookup)(EVENT({ agent: "nao-existe", prompt: "x" })), /agente desconhecido/)
})

test("context injeta somente a regra portatil, nunca o indice", () => {
  const rule = readFileSync(
    fileURLToPath(new URL("../../templates/maestro-agent-lookup.rule.md", import.meta.url)),
    "utf8",
  )
  const index = JSON.parse(
    readFileSync(fileURLToPath(new URL("../../catalog/agents.index.json", import.meta.url)), "utf8"),
  )
  const system = []
  injectRule(system, rule)
  injectRule(system, rule) // idempotente
  assert.equal(system.length, 1)
  assert.deepEqual(system[0], { type: "text", text: rule })
  assert.ok(!system[0].text.includes("tools_declared"))
  for (const agent of index.agents) {
    assert.ok(!system[0].text.includes(agent.slug), `slug vazado: ${agent.slug}`)
  }
})

test("composePrompt nao inventa conteudo alem do stdout observado", () => {
  assert.equal(composePrompt("prompt original", OBSERVED), `prompt original\n\n${LOOKUP_HEADER}\n${OBSERVED}\n`)
})
