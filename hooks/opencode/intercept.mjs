// Orchestration of the execute.before hook. The side effects (running the CLI,
// reading the harness profile) are injected, so the whole interception path is
// testable with a fake runner.
import {
  SUBAGENT_TOOL,
  requestedAgent,
  parseLookupResult,
  composePrompt,
} from "./decide.mjs"

/**
 * Build the V2 tool hook callback. Every subagent call is resolved by the exact
 * agent name OpenCode passes (input.agent): built-in of the harness = proceeds,
 * index agent = proceeds with the observed lookup appended, anything else throws.
 * @param {{ runLookup: (agent: string) => Promise<string>, loadProfile: () => object, tool?: string }} deps
 */
export function makeBeforeHandler({ runLookup, loadProfile, tool = SUBAGENT_TOOL }) {
  if (typeof runLookup !== "function") {
    throw new TypeError("runLookup is required; there is no fallback to model memory")
  }
  if (typeof loadProfile !== "function") {
    throw new TypeError("loadProfile is required; the harness profile comes from the adapter's harness.json")
  }
  return async function before(event) {
    if (!event || event.tool !== tool) return { changed: false, reason: "not-target-tool" }
    const input = event.input
    if (!input || typeof input !== "object") {
      throw new Error("event.input missing; delegation blocked (no observed lookup)")
    }
    // Any failure here (profile, spawn, non-zero exit, bad JSON, other agent)
    // throws. No catch: fail closed, no invented suggestion, no delegation.
    const profile = loadProfile()
    const { agent, error } = requestedAgent(input, profile)
    if (error) throw new Error(error)
    if (profile.builtin_agents.includes(agent)) {
      return { changed: false, reason: `builtin:${agent}` }
    }
    const stdout = await runLookup(agent)
    parseLookupResult(stdout, agent)
    if (typeof input.prompt === "string") input.prompt = composePrompt(input.prompt, stdout)
    return { changed: true, agent }
  }
}
