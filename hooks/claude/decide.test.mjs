// Tests of the Claude adapter without a real harness: pure functions, fake streams
// (hook stdin/stdout) and real, offline runs of the CLI.
// Run with: node --test hooks/claude/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { Readable } from "node:stream"
import { fileURLToPath } from "node:url"
import { readFileSync } from "node:fs"
import * as decide from "./decide.mjs"
import * as intercept from "./intercept.mjs"
import * as hook from "./hook.mjs"

// Namespace + api(): on old code without the function, the test fails by ASSERTION
// (honest canary), never by an import error.
function api(module, name) {
  return (...args) => {
    assert.equal(typeof module[name], "function", `missing API: ${name}`)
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

const EVENT = (toolInput = { subagent_type: "Observed From Cli", prompt: "run the tests" }) => ({
  session_id: "fake-session",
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
  assert.equal(lines.length, 1, "the hook must emit exactly one JSON line")
  return { result, payload: JSON.parse(lines[0]) }
}

const neverCalled = async () => {
  throw new Error("lookup should not be called")
}

test("decideInterception resolves by the exact subagent_type, never by the prompt", () => {
  const decision = decideInterception(EVENT({ subagent_type: "  Reality Checker ", prompt: "a and the gate" }), PROFILE)
  assert.equal(decision.intercept, true)
  assert.equal(decision.agent, "Reality Checker")
  assert.equal(decision.builtin, false)

  const other = decideInterception({ ...EVENT(), hook_event_name: "PostToolUse" }, PROFILE)
  assert.equal(other.intercept, false)
  assert.match(other.reason, /is not PreToolUse/)

  const bad = decideInterception(EVENT({ subagent_type: 42 }), PROFILE)
  assert.equal(bad.intercept, false)
  assert.match(bad.reason, /subagent_type invalid/)
})

test("missing or empty subagent_type = general-purpose (built-in)", () => {
  for (const input of [{ prompt: "x" }, { subagent_type: "   " }, null]) {
    const decision = decideInterception(EVENT(input), PROFILE)
    assert.equal(decision.intercept, true)
    assert.equal(decision.agent, "general-purpose")
    assert.equal(decision.builtin, true)
  }
})

test("built-ins are harness DATA (harness.json), not core code", () => {
  assert.ok(PROFILE && CODEX, "Claude and Codex harness.json readable")
  assert.deepEqual([...PROFILE.builtin_agents], ["general-purpose", "Explore", "Plan", "web-fetch", "claude-code-guide"])
  const core = ["decide.mjs", "intercept.mjs", "hook.mjs"]
    .map((name) => readFileSync(new URL(`./${name}`, import.meta.url), "utf8"))
    .join("\n")
  for (const name of [...PROFILE.builtin_agents, ...CODEX.builtin_agents]) {
    assert.ok(!core.includes(`"${name}"`), `harness name embedded in the code: ${name}`)
  }
  assert.throws(() => parseHarnessProfile("{}"), /unexpected format/)
  assert.throws(() => parseHarnessProfile("not json"), /is not valid JSON/)
})

test("unreadable or invalid profile = explicit deny", async () => {
  for (const profile of [() => loadProfile("/missing/path/harness.json"), () => parseHarnessProfile("{}")]) {
    const { result, payload } = await streamHook(EVENT(), { runLookup: neverCalled, profile })
    assert.equal(result.outcome, "deny")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, /harness\.json/)
  }
})

test("same list emptied: the built-in is then looked up in the index (and denied)", async () => {
  assert.ok(PROFILE, "Claude harness.json readable")
  const empty = parseHarnessProfile(JSON.stringify({ ...PROFILE, builtin_agents: [] }))
  const { result, payload } = await streamHook(EVENT({ subagent_type: "Explore" }), { runLookup: realLookup, profile: empty })
  assert.equal(result.outcome, "deny")
  assert.match(payload.hookSpecificOutput.permissionDecisionReason, /unknown agent/)
})

test("Codex (own harness.json): agent_type, built-in, unknown and index agent", async () => {
  const codexEvent = (toolInput) => ({ ...EVENT(toolInput), tool_name: "spawn_agent" })
  for (const input of [{ agent_type: "explorer", message: "x" }, { message: "no type" }]) {
    const { result, payload } = await streamHook(codexEvent(input), { runLookup: neverCalled, profile: CODEX })
    assert.equal(result.outcome, "allow")
    assert.deepEqual(payload, {}, "Codex: built-in proceeds with no decision output")
  }
  const unknown = await streamHook(codexEvent({ agent_type: "Does Not Exist" }), { runLookup: realLookup, profile: CODEX })
  assert.equal(unknown.result.outcome, "deny")
  assert.equal(unknown.payload.hookSpecificOutput.permissionDecision, "deny")
  const known = await streamHook(codexEvent({ agent_type: "Reality Checker", subagent_type: "Explore" }), { runLookup: realLookup, profile: CODEX })
  assert.equal(known.result.outcome, "allow")
  assert.equal(known.payload.hookSpecificOutput.permissionDecision, undefined, "Codex: allow requires updatedInput; context only")
  assert.deepEqual(JSON.parse(known.payload.hookSpecificOutput.additionalContext).matches.map((m) => m.slug), ["reality-checker"])
})

test("buildLookupArgv uses --name with the value as ONE argument, no shell", () => {
  const name = "target with spaces; echo HACK"
  assert.deepEqual(buildLookupArgv(CLI, name), ["python", CLI, "--name", name])
})

test("parseLookupResult requires name mode with exactly the requested agent", () => {
  assert.throws(() => parseLookupResult("not-json", "x"), /non-JSON/)
  assert.throws(() => parseLookupResult("{}", "x"), /unexpected format/)
  assert.throws(
    () => parseLookupResult(JSON.stringify({ mode: "query", matches: [{ slug: "a", name: "A" }] }), "a"),
    /unexpected format/,
  )
  assert.throws(() => parseLookupResult(JSON.stringify({ mode: "name", matches: [] }), "x"), /no single match/)
  assert.throws(() => parseLookupResult(OBSERVED, "other-agent"), /does not match/)
  assert.equal(parseLookupResult(OBSERVED, " observed from cli ").matches.length, 1)
  assert.equal(parseLookupResult(OBSERVED, "OBSERVED-FROM-CLI").matches.length, 1)
})

test("simulated stdin/stdout: allow returns additionalContext with the observed stdout", async () => {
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

test("built-in allowed without an index lookup; missing becomes general-purpose", async () => {
  for (const input of [{ subagent_type: "Explore", prompt: "x" }, { prompt: "no type" }]) {
    const { result, payload } = await streamHook(EVENT(input), { runLookup: neverCalled })
    assert.equal(result.outcome, "allow")
    assert.equal(payload.hookSpecificOutput.permissionDecision, "allow")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, /built-in/)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }
})

test("simulated stdin/stdout: every failure yields an explicit deny, no context", async () => {
  const cases = [
    { rawStdin: "{ not JSON", reason: /is not valid JSON/ },
    { rawStdin: JSON.stringify(EVENT({ subagent_type: ["x"] })), reason: /subagent_type invalid/ },
  ]
  for (const item of cases) {
    const { result, payload } = await streamHook(EVENT(), { rawStdin: item.rawStdin, runLookup: async () => OBSERVED })
    assert.equal(result.outcome, "deny")
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }

  const failures = [
    { runLookup: async () => { throw new Error("uvx unavailable") }, reason: /uvx unavailable/ },
    { runLookup: async () => "not-json", reason: /non-JSON/ },
    { runLookup: async () => JSON.stringify({ mode: "name", matches: [] }), reason: /no single match/ },
  ]
  for (const item of failures) {
    const { result, payload } = await streamHook(EVENT(), { runLookup: item.runLookup })
    assert.equal(result.outcome, "deny")
    assert.equal(result.exitCode, 0)
    assert.match(payload.hookSpecificOutput.permissionDecisionReason, item.reason)
    assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
  }
})

test("real CLI: 'Reality Checker' resolves exactly reality-checker and allows", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "Reality Checker", prompt: "a and the specialist gate" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "allow", payload.hookSpecificOutput.permissionDecisionReason)
  const observed = JSON.parse(payload.hookSpecificOutput.additionalContext)
  assert.deepEqual(observed.matches.map((match) => match.slug), ["reality-checker"])
})

test("real CLI: the slug also resolves (developer-tooling-engineer)", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "developer-tooling-engineer", prompt: "x" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "allow", payload.hookSpecificOutput.permissionDecisionReason)
  assert.deepEqual(JSON.parse(payload.hookSpecificOutput.additionalContext).matches.map((m) => m.slug),
    ["developer-tooling-engineer"])
})

test("real CLI: a name outside the index is denied, even with a prompt full of common words", async () => {
  const { result, payload } = await streamHook(
    EVENT({ subagent_type: "Does Not Exist", prompt: "a and the specialist gate content creator" }),
    { runLookup: realLookup },
  )
  assert.equal(result.outcome, "deny")
  assert.match(payload.hookSpecificOutput.permissionDecisionReason, /unknown agent/)
  assert.equal(payload.hookSpecificOutput.additionalContext, undefined)
})
