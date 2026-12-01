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
    throw new TypeError("runLookup e obrigatorio; nao ha fallback para memoria do modelo")
  }
  if (typeof loadProfile !== "function") {
    throw new TypeError("loadProfile e obrigatorio; o perfil do harness vem do harness.json do adapter")
  }
  return async function before(event) {
    if (!event || event.tool !== tool) return { changed: false, reason: "not-target-tool" }
    const input = event.input
    if (!input || typeof input !== "object") {
      throw new Error("event.input ausente; delegacao bloqueada (sem lookup observado)")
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
