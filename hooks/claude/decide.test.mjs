// Testes do adapter Claude sem harness real: funcoes puras, streams falsos
// (stdin/stdout do hook) e execucoes reais e offline do CLI.
// Execute com: node --test hooks/claude/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { Readable } from "node:stream"
import { fileURLToPath } from "node:url"
import { readFileSync } from "node:fs"
import * as decide from "./decide.mjs"
import * as intercept from "./intercept.mjs"
import * as hook from "./hook.mjs"

// Namespace + api(): num codigo antigo sem a funcao, o teste falha por ASSERCAO
// (canario honesto), nunca por erro de import.
function api(module, name) {
  return (...args) => {
    assert.equal(typeof module[name], "function", `API ausente: ${name}`)
    return module[name](...args)
  }
}
const decideInterception = api(decide, "decideInterception")
const buildLookupArgv = api(decide, "buildLookupArgv")
const parseHarnessProfile = api(decide, "parseHarnessProfile")
const parseLookupResult = api(decide, "parseLookupResult")
const processHookStream = api(intercept, "processHookStream")
const realLookup = api(hook, "runLookup")
const loadProfile = api(hook, "loadProfile")
const orNull = (load) => {
  try {
    return load()
  } catch {
    return null
  }
}

const CLI = fileURLToPath(new URL("../../scripts/agent-lookup.py", import.meta.url))
const PROFILE = orNull(() => loadProfile())
const CODEX = orNull(() => parseHarnessProfile(readFileSync(new URL("../codex/harness.json", import.meta.url), "utf8")))
const OBSERVED = JSON.stringify({ mode: "name", matches: [{ slug: "observed-from-cli", name: "Observed From Cli" }] })

const EVENT = (toolInput = { subagent_type: "Observed From Cli", prompt: "rode os testes" }) => ({
  session_id: "sessao-falsa",
  hook_event_name: "PreToolUse",
  tool_name: "Agent",
  tool_input: toolInput,
})

function sink() {
  const chunks = []
  return {
    write(chunk, callback) {
      chunks.push(Buffer.from(chunk))
      if (callback) callback()
      return true
    },
    text() {
      return Buffer.concat(chunks).toString("utf8")
    },
  }
}

async function streamHook(event, { runLookup, rawStdin, profile = PROFILE }) {
  const stdin = Readable.from([Buffer.from(rawStdin ?? JSON.stringify(event))])
  const stdout = sink()
  const loadProfile = typeof profile === "function" ? profile : () => profile
  const result = await processHookStream(stdin, stdout, { runLookup, cliPath: CLI, loadProfile })
  const lines = stdout.text().trim().split("\n")
  assert.equal(lines.length, 1, "o hook deve emitir exatamente uma linha JSON")
  return { result, payload: JSON.parse(lines[0]) }
}

const neverCalled = async () => {
  throw new Error("lookup nao deveria ser chamado")
}

test("decideInterception resolve pelo subagent_type exato, nunca pelo prompt", () => {
  const decision = decideInterception(EVENT({ subagent_type: "  Reality Checker ", prompt: "a and the gate" }), PROFILE)
  assert.equal(decision.intercept, true)
  assert.equal(decision.agent, "Reality Checker")
  assert.equal(decision.builtin, false)

  const other = decideInterception({ ...EVENT(), hook_event_name: "PostToolUse" }, PROFILE)
  assert.equal(other.intercept, false)
  assert.match(other.reason, /nao e PreToolUse/)

  const bad = decideInterception(EVENT({ subagent_type: 42 }), PROFILE)
  assert.equal(bad.intercept, false)
  assert.match(bad.reason, /subagent_type invalido/)
})

test("subagent_type ausente ou vazio = general-purpose (built-in)", () => {
  for (const input of [{ prompt: "x" }, { subagent_type: "   " }, null]) {
    const decision = decideInterception(EVENT(input), PROFILE)
    assert.equal(decision.intercept, true)
    assert.equal(decision.agent, "general-purpose")
    assert.equal(decision.builtin, true)
  }
})

test("built-ins sao DADO do harness (harness.json), nao codigo do nucleo", () => {
  assert.ok(PROFILE && CODEX, "harness.json do Claude e do Codex legiveis")
  assert.deepEqual([...PROFILE.builtin_agents], ["general-purpose", "Explore", "Plan", "web-fetch", "claude-code-guide"])
  const core = ["decide.mjs", "intercept.mjs", "hook.mjs"]
    .map((name) => readFileSync(new URL(`./${name}`, import.meta.url), "utf8"))
    .join("\n")
  for (const name of [...PROFILE.builtin_agents, ...CODEX.builtin_agents]) {
    assert.ok(!core.includes(`"${name}"`), `nome de harness embutido no codigo: ${name}`)
  }
  assert.throws(() => parseHarnessProfile("{}"), /formato inesperado/)
  assert.throws(() => parseHarnessProfile("nao json"), /nao e JSON/)
})

test("perfil ilegivel ou invalido = deny explicito", async () => {
  for (const profile of [() => loadProfile("/caminho/inexistente/harness.json"), () => parseHarnessProfile("{}")]) {
    const { result, payload } = await streamHook(EVENT(), { runLookup: neverCalled, profile })
    assert.equal(result.outcome, "deny")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, /harness\.json/)
  }
})

test("mesma lista vazia: o built-in passa a ser consultado no indice (e negado)", async () => {
  assert.ok(PROFILE, "harness.json do Claude legivel")
  const empty = parseHarnessProfile(JSON.stringify({ ...PROFILE, builtin_agents: [] }))
  const { result, payload } = await streamHook(EVENT({ subagent_type: "Explore" }), { runLookup: realLookup, profile: empty })
  assert.equal(result.outcome, "deny")
  assert.match(payload.hookSpecificOutput.permissionDecisionReason, /agente desconhecido/)
})

test("Codex (harness.json proprio): agent_type, built-in, desconhecido e agente do indice", async () => {
  const codexEvent = (toolInput) => ({ ...EVENT(toolInput), tool_name: "spawn_agent" })
  for (const input of [{ agent_type: "explorer", message: "x" }, { message: "sem tipo" }]) {
    const { result, payload } = await streamHook(codexEvent(input), { runLookup: neverCalled, profile: CODEX })
    assert.equal(result.outcome, "allow")
    assert.deepEqual(payload, {}, "Codex: built-in segue sem saida de decisao")
  }
  const unknown = await streamHook(codexEvent({ agent_type: "Nao Existe" }), { runLookup: realLookup, profile: CODEX })
  assert.equal(unknown.result.outcome, "deny")
  assert.equal(unknown.payload.hookSpecificOutput.permissionDecision, "deny")
  const known = await streamHook(codexEvent({ agent_type: "Reality Checker", subagent_type: "Explore" }), { runLookup: realLookup, profile: CODEX })
  assert.equal(known.result.outcome, "allow")
  assert.equal(known.payload.hookSpecificOutput.permissionDecision, undefined, "Codex: allow exige updatedInput; so contexto")
  assert.deepEqual(JSON.parse(known.payload.hookSpecificOutput.additionalContext).matches.map((m) => m.slug), ["reality-checker"])
})

test("buildLookupArgv usa --name com o valor como UM argumento, sem shell", () => {
  const name = "alvo com espacos; echo HACK"
  assert.deepEqual(buildLookupArgv(CLI, name), ["python", CLI, "--name", name])
})

test("parseLookupResult exige modo name com exatamente o agente pedido", () => {
  assert.throws(() => parseLookupResult("nao-e-json", "x"), /nao-JSON/)
  assert.throws(() => parseLookupResult("{}", "x"), /formato inesperado/)
  assert.throws(
    () => parseLookupResult(JSON.stringify({ mode: "query", matches: [{ slug: "a", name: "A" }] }), "a"),
    /formato inesperado/,
  )
  assert.throws(() => parseLookupResult(JSON.stringify({ mode: "name", matches: [] }), "x"), /sem correspondencia/)
  assert.throws(() => parseLookupResult(OBSERVED, "outro-agente"), /nao corresponde/)
  assert.equal(parseLookupResult(OBSERVED, " observed from cli ").matches.length, 1)
  assert.equal(parseLookupResult(OBSERVED, "OBSERVED-FROM-CLI").matches.length, 1)
})

test("stdin/stdout simulados: allow devolve additionalContext com o stdout observado", async () => {
  let seen = null
  const { result, payload } = await streamHook(EVENT(), {
    runLookup: async (argv) => {
      seen = argv
      return OBSERVED
    },
  })
  assert.equal(result.outcome, "allow")
  assert.equal(result.exitCode, 0)
  assert.deepEqual(seen, ["python", CLI, "--name", "Observed From Cli"])
  assert.equal(payload.hookSpecificOutput.permissionDecision, "allow")
  assert.equal(payload.hookSpecificOutput.additionalContext, OBSERVED)
})

test("built-in liberado sem consultar o indice; ausente vira general-purpose", async () => {
  for (const input of [{ subagent_type: "Explore", prompt: "x" }, { prompt: "sem tipo" }]) {
    const { result, payload } = await streamHook(EVENT(input), { runLookup: neverCalled })
    assert.equal(result.outcome, "allow")
    assert.equal(payload.hookSpecificOutput.permissionDecision, "allow")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, /built-in/)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }
})

test("stdin/stdout simulados: toda falha gera deny explicito, sem contexto", async () => {
  const cases = [
    { rawStdin: "{ nao JSON", reason: /nao e JSON valido/ },
    { rawStdin: JSON.stringify(EVENT({ subagent_type: ["x"] })), reason: /subagent_type invalido/ },
  ]
  for (const item of cases) {
    const { result, payload } = await streamHook(EVENT(), { rawStdin: item.rawStdin, runLookup: async () => OBSERVED })
    assert.equal(result.outcome, "deny")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }

  const failures = [
    { runLookup: async () => { throw new Error("uvx indisponivel") }, reason: /uvx indisponivel/ },
    { runLookup: async () => "nao-e-json", reason: /nao-JSON/ },
    { runLookup: async () => JSON.stringify({ mode: "name", matches: [] }), reason: /sem correspondencia/ },
  ]
  for (const item of failures) {
    const { result, payload } = await streamHook(EVENT(), { runLookup: item.runLookup })
    assert.equal(result.outcome, "deny")
    assert.equal(result.exitCode, 0)
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }
})

test("CLI real: 'Reality Checker' resolve exatamente reality-checker e libera", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "Reality Checker", prompt: "a and the specialist gate" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "allow", payload.hookSpecificOutput.permissionDecisionReason)
  const observed = JSON.parse(payload.hookSpecificOutput.additionalContext)
  assert.deepEqual(observed.matches.map((match) => match.slug), ["reality-checker"])
})

test("CLI real: slug tambem resolve (developer-tooling-engineer)", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "developer-tooling-engineer", prompt: "x" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "allow", payload.hookSpecificOutput.permissionDecisionReason)
  assert.deepEqual(JSON.parse(payload.hookSpecificOutput.additionalContext).matches.map((m) => m.slug),
    ["developer-tooling-engineer"])
})

test("CLI real: nome fora do indice e negado, mesmo com prompt cheio de palavras comuns", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "Nao Existe", prompt: "a and the specialist gate content creator" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "deny")
  assert.match(payload.hookSpecificOutput.permissionDecisionReason, /agente desconhecido/)
  assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
})
