// Tests of the OpenCode adapter without a real harness: pure functions, a fake runner and
// real, offline runs of the CLI. Run with: node --test hooks/opencode/decide.test.mjs
import test from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import * as decide from "./decide.mjs"
import * as intercept from "./intercept.mjs"
import * as entry from "./index.mjs"

// Namespace + api(): on old code without the function, the test fails by ASSERTION
// (honest canary), never by an import error.
function api(module, name) {
  return (...args) => {
    assert.equal(typeof module[name], "function", `missing API: ${name}`)
    return module[name](...args)
  }
}
const { SUBAGENT_TOOL, LOOKUP_HEADER } = decide
const buildLookupArgv = api(decide, "buildLookupArgv")
const parseHarnessProfile = api(decide, "parseHarnessProfile")
const composePrompt = api(decide, "composePrompt")
const injectRule = api(decide, "injectRule")
const makeBeforeHandler = api(intercept, "makeBeforeHandler")
const realLookup = api(entry, "runLookup")
const loadProfile = api(entry, "loadProfile")
const plugin = entry.default

let PROFILE = null
try {
  PROFILE = loadProfile()
} catch {
  PROFILE = null
}
const OBSERVED = JSON.stringify({ mode: "name", matches: [{ slug: "observed-from-cli", name: "Observed From Cli" }] })
const EVENT = (input = { agent: "observed-from-cli", prompt: "run the tests" }) => ({ tool: SUBAGENT_TOOL, input })
const neverCalled = async () => {
  throw new Error("lookup should not be called")
}
const handlerWith = (runLookup, profile = PROFILE) => makeBeforeHandler({ runLookup, loadProfile: () => profile })

test("the OpenCode profile comes from harness.json: agent field and general/explore built-ins", () => {
  assert.ok(PROFILE, "OpenCode harness.json readable")
  assert.equal(PROFILE.agent_field, "agent")
  assert.equal(PROFILE.default_agent, null)
  assert.deepEqual([...PROFILE.builtin_agents], ["general", "explore"])
  assert.equal(typeof plugin.setup, "function")
})

test("buildLookupArgv uses --name with the agent as ONE argument, no shell", () => {
  const name = "target with spaces; echo HACK"
  assert.deepEqual(buildLookupArgv("/x/agent-lookup.py", name), ["python", "/x/agent-lookup.py", "--name", name])
})

test("index agent: lookup by the exact name and result appended to the prompt", async () => {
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

test("OpenCode built-in proceeds without an index lookup", async () => {
  const event = EVENT({ agent: "explore", prompt: "x" })
  const outcome = await handlerWith(neverCalled)(event)
  assert.equal(outcome.changed, false)
  assert.equal(outcome.reason, "builtin:explore")
  assert.equal(event.input.prompt, "x")
})

test("missing or invalid agent, or a broken profile, blocks", async () => {
  await assert.rejects(() => handlerWith(neverCalled)(EVENT({ prompt: "no agent" })), /agent missing/)
  await assert.rejects(() => handlerWith(neverCalled)(EVENT({ agent: 7 })), /agent invalid/)
  const broken = makeBeforeHandler({ runLookup: neverCalled, loadProfile: () => parseHarnessProfile("{}") })
  await assert.rejects(() => broken(EVENT()), /harness\.json/)
})

test("lookup failure, invalid output or another agent blocks without changing the prompt", async () => {
  for (const [runLookup, reason] of [
    [async () => { throw new Error("uvx unavailable") }, /uvx unavailable/],
    [async () => "not-json", /non-JSON/],
    [async () => JSON.stringify({ mode: "name", matches: [] }), /no single match/],
    [async () => OBSERVED.replace(/observed-from-cli/g, "other"), /does not match/],
  ]) {
    const event = EVENT()
    await assert.rejects(() => handlerWith(runLookup)(event), reason)
    assert.equal(event.input.prompt, "run the tests")
  }
})

test("handler ignores a tool that is not subagent", async () => {
  assert.equal((await handlerWith(neverCalled)({ tool: "read", input: { agent: "x" } })).changed, false)
})

test("real CLI: an index slug proceeds; an unknown name is denied", async () => {
  const known = EVENT({ agent: "reality-checker", prompt: "a and the specialist gate" })
  assert.equal((await handlerWith(realLookup)(known)).changed, true)
  assert.match(known.input.prompt, /"slug":"reality-checker"/)
  await assert.rejects(() => handlerWith(realLookup)(EVENT({ agent: "does-not-exist", prompt: "x" })), /unknown agent/)
})

test("context injects only the portable rule, never the index", () => {
  const rule = readFileSync(
    fileURLToPath(new URL("../../adapters/maestro-agent-lookup.rule.md", import.meta.url)),
    "utf8",
  )
  const index = JSON.parse(
    readFileSync(fileURLToPath(new URL("../../agents/agents.index.json", import.meta.url)), "utf8"),
  )
  const system = []
  injectRule(system, rule)
  injectRule(system, rule) // idempotent
  assert.equal(system.length, 1)
  assert.deepEqual(system[0], { type: "text", text: rule })
  assert.ok(!system[0].text.includes("tools_declared"))
  for (const agent of index.agents) {
    assert.ok(!system[0].text.includes(agent.slug), `leaked slug: ${agent.slug}`)
  }
})

test("composePrompt invents no content beyond the observed stdout", () => {
  assert.equal(composePrompt("original prompt", OBSERVED), `original prompt\n\n${LOOKUP_HEADER}\n${OBSERVED}\n`)
})

test("real plugin (fake ctx): index agent is looked up, unknown blocks, built-in proceeds", async () => {
  let before = null
  await plugin.setup({
    tool: { hook: async (_name, callback) => { before = callback } },
    session: { hook: async () => {} },
  })
  assert.equal(typeof before, "function")
  const known = { tool: SUBAGENT_TOOL, input: { agent: "reality-checker", prompt: "x" } }
  assert.equal((await before(known)).changed, true)
  assert.match(known.input.prompt, /"slug":"reality-checker"/)
  await assert.rejects(() => before({ tool: SUBAGENT_TOOL, input: { agent: "does-not-exist", prompt: "x" } }))
  const builtin = { tool: SUBAGENT_TOOL, input: { agent: "explore", prompt: "x" } }
  assert.equal((await before(builtin)).changed, false)
  assert.equal(builtin.input.prompt, "x")
})
