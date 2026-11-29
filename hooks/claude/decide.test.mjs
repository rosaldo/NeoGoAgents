// Testes do adapter Claude sem harness real: funcoes puras, streams falsos
// (stdin/stdout do hook) e uma execucao real e offline do CLI.
// Execute com: node --test hooks/claude/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { spawnSync } from "node:child_process"
import { Readable } from "node:stream"
import { fileURLToPath } from "node:url"
import {
  MAX_QUERY_CHARS,
  extractQuery,
  decideInterception,
  buildLookupArgv,
  parseLookupResult,
} from "./decide.mjs"
import { processHookStream } from "./intercept.mjs"

const CLI = fileURLToPath(new URL("../../scripts/agent-lookup.py", import.meta.url))
const OBSERVED = JSON.stringify({ mode: "query", matches: [{ slug: "OBSERVED-FROM-CLI" }] })

const EVENT = () => ({
  session_id: "sessao-falsa",
  hook_event_name: "PreToolUse",
  tool_name: "Agent",
  tool_input: { prompt: "Qual agente cuida do deploy?" },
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

async function streamHook(event, { runLookup, rawStdin }) {
  const stdin = Readable.from([Buffer.from(rawStdin ?? JSON.stringify(event))])
  const stdout = sink()
  const result = await processHookStream(stdin, stdout, { runLookup, cliPath: CLI })
  const lines = stdout.text().trim().split("\n")
  assert.equal(lines.length, 1, "o hook deve emitir exatamente uma linha JSON")
  return { result, payload: JSON.parse(lines[0]) }
}

test("decideInterception so intercepta PreToolUse com consulta observavel", () => {
  const decision = decideInterception(EVENT())
  assert.equal(decision.intercept, true)
  assert.equal(decision.query, "Qual agente cuida do deploy?")
  assert.match(decision.reason, /lookup obrigatorio/)

  const other = decideInterception({ ...EVENT(), hook_event_name: "PostToolUse" })
  assert.equal(other.intercept, false)
  assert.match(other.reason, /nao e PreToolUse/)

  const empty = decideInterception({ ...EVENT(), tool_input: { prompt: "   " } })
  assert.equal(empty.intercept, false)
  assert.match(empty.reason, /sem prompt\/consulta/)
})

test("extractQuery usa consulta explicita e limita tamanho sem inventar dados", () => {
  assert.equal(extractQuery({ prompt: 'Use lookup: "relatorio mensal" para revisar' }), "relatorio mensal")
  assert.equal(extractQuery({ prompt: "--query alvo; echo HACK" }), "alvo; echo HACK")
  assert.equal(extractQuery({ prompt: "x".repeat(5000) }).length, MAX_QUERY_CHARS)
})

test("buildLookupArgv mantem argv fixo e sem shell", () => {
  const query = "alvo com espacos; echo HACK"
  assert.deepEqual(buildLookupArgv(CLI, query), ["python", CLI, "--query", query])
})

test("parseLookupResult bloqueia JSON invalido, formato inesperado e matches vazio", () => {
  assert.throws(() => parseLookupResult("nao-e-json"), /nao-JSON/)
  assert.throws(() => parseLookupResult("{}"), /formato inesperado/)
  assert.throws(
    () => parseLookupResult(JSON.stringify({ mode: "query", matches: [] })),
    /sem correspondencias/,
  )
  assert.equal(parseLookupResult(OBSERVED).matches.length, 1)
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
  assert.deepEqual(seen, ["python", CLI, "--query", "Qual agente cuida do deploy?"])
  assert.equal(payload.hookSpecificOutput.permissionDecision, "allow")
  assert.equal(payload.hookSpecificOutput.additionalContext, OBSERVED)
  assert.equal(payload.hookSpecificOutput.hookEventName, "PreToolUse")
})

test("stdin/stdout simulados: toda falha gera deny explicito, sem contexto", async () => {
  const cases = [
    { rawStdin: "{ nao JSON", reason: /nao e JSON valido/ },
    { rawStdin: JSON.stringify({ ...EVENT(), tool_input: {} }), reason: /sem prompt\/consulta/ },
  ]
  for (const item of cases) {
    const { result, payload } = await streamHook(EVENT(), {
      rawStdin: item.rawStdin,
      runLookup: async () => OBSERVED,
    })
    assert.equal(result.outcome, "deny")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.permissionDecision, "deny")
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }

  const failures = [
    { runLookup: async () => { throw new Error("uvx indisponivel") }, reason: /uvx indisponivel/ },
    { runLookup: async () => "nao-e-json", reason: /nao-JSON/ },
    { runLookup: async () => JSON.stringify({ mode: "query", matches: [] }), reason: /sem correspondencias/ },
  ]
  for (const item of failures) {
    const { result, payload } = await streamHook(EVENT(), { runLookup: item.runLookup })
    assert.equal(result.outcome, "deny")
    assert.equal(result.exitCode, 0)
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.permissionDecision, "deny")
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }
})

test("additionalContext recebe a saida REAL do CLI (offline, sem harness)", () => {
  const run = spawnSync("uvx", buildLookupArgv(CLI, "content creator"), {
    env: { ...process.env, UV_OFFLINE: "1" },
    encoding: "utf8",
  })
  assert.equal(run.status, 0, run.stderr)
  const observed = run.stdout
  assert.equal(parseLookupResult(observed).matches.length > 0, true)
  return streamHook(EVENT(), { runLookup: async () => observed }).then(({ result, payload }) => {
    assert.equal(result.outcome, "allow")
    assert.equal(payload.hookSpecificOutput.additionalContext, observed)
    assert.match(payload.hookSpecificOutput.additionalContext, /"slug":"content-creator"/)
  })
})
