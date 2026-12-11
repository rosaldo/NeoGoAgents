// Pure, I/O-free helpers for the OpenCode Maestro lookup adapter.
// No agent slug, name, description or tool is stored here: every capability
// fact comes from the lookup CLI reading the agent index, and every OpenCode
// fact (agent field, built-in list) comes from the adapter's harness.json.
// Node and Bun can import this module directly, so it is testable without
// loading the plugin into a real OpenCode instance.

// Core shared with the PreToolUse adapters: profile, requested agent,
// argv and the "exactly the requested agent, else deny" check.
export {
  parseHarnessProfile,
  requestedAgent,
  buildLookupArgv,
  parseLookupResult,
} from "../claude/decide.mjs"

export const SUBAGENT_TOOL = "subagent"

export const LOOKUP_HEADER =
  "[neogo-agent-lookup] observed result from the index (single source; do not infer additions):"

/** Append the observed CLI result verbatim; nothing is synthesised. */
export function composePrompt(originalPrompt, stdout) {
  const base = String(originalPrompt ?? "").trimEnd()
  const result = String(stdout ?? "").trimEnd()
  return `${base}\n\n${LOOKUP_HEADER}\n${result}\n`
}

/** Inject ONLY the portable lookup rule. */
export function injectRule(systemParts, ruleText) {
  const text = String(ruleText ?? "")
  if (!text.trim()) throw new Error("empty rule; nothing will be injected into context")
  const part = { type: "text", text }
  if (!systemParts.some((item) => item && item.type === "text" && item.text === text)) {
    systemParts.push(part)
  }
  return part
}
