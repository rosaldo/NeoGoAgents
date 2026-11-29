// Orchestration of the execute.before hook. The side effect (running the CLI)
// is injected, so the whole interception path is testable with a fake runner.
import {
  SUBAGENT_TOOL,
  decideInterception,
  parseLookupResult,
  composePrompt,
} from "./decide.mjs"

/**
 * Build the V2 tool hook callback.
 * @param {{ runLookup: (query: string) => Promise<string>, tool?: string }} deps
 */
export function makeBeforeHandler({ runLookup, tool = SUBAGENT_TOOL }) {
  if (typeof runLookup !== "function") {
    throw new TypeError("runLookup e obrigatorio; nao ha fallback para memoria do modelo")
  }
  return async function before(event) {
    if (!event || event.tool !== tool) return { changed: false, reason: "not-target-tool" }
    const input = event.input
    if (!input || typeof input.prompt !== "string") {
      throw new Error("event.input.prompt ausente; delegacao bloqueada (sem lookup observado)")
    }
    const decision = decideInterception(input.prompt)
    if (!decision.intercept) {
      return { changed: false, reason: decision.reason }
    }
    // Any failure here (spawn, non-zero exit, bad JSON, empty matches) throws.
    // No catch: fail closed, no invented suggestion, no delegation.
    const stdout = await runLookup(decision.query)
    const observed = parseLookupResult(stdout)
    input.prompt = composePrompt(input.prompt, stdout)
    return { changed: true, query: decision.query, matches: observed.matches.length }
  }
}
