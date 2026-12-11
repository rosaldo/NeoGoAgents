// Pure, I/O-free helpers for the PreToolUse lookup adapters (Claude Code and
// the harnesses that speak the same hook protocol, such as Codex).
// No index agent and no harness name lives here: every capability fact comes
// from the lookup CLI reading the agent index, and every harness fact (which
// tool_input field names the agent, the default agent, the built-in list)
// comes from the adapter's harness.json, installed next to it.
// This module is importable by Node directly, without a real harness.

export const HOOK_EVENT = "PreToolUse"

const normalize = (value) => String(value).trim().toLowerCase()
const isObject = (value) => Boolean(value) && typeof value === "object" && !Array.isArray(value)

/**
 * Validate the adapter's harness profile; any deviation throws (fail closed).
 * Shape: { harness, agent_field, default_agent|null, builtin_agents[], allow_decision }
 */
export function parseHarnessProfile(text) {
  let data
  try {
    data = JSON.parse(String(text ?? ""))
  } catch {
    throw new Error("harness.json is not valid JSON; delegation blocked (no fallback)")
  }
  const nonEmpty = (value) => typeof value === "string" && value.trim() !== ""
  if (
    !isObject(data) ||
    !nonEmpty(data.harness) ||
    !nonEmpty(data.agent_field) ||
    !(data.default_agent === null || nonEmpty(data.default_agent)) ||
    !Array.isArray(data.builtin_agents) ||
    !data.builtin_agents.every(nonEmpty) ||
    typeof data.allow_decision !== "boolean"
  ) {
    throw new Error("harness.json has an unexpected format; delegation blocked (no fallback)")
  }
  return Object.freeze({ ...data, builtin_agents: Object.freeze([...data.builtin_agents]) })
}

/**
 * Resolve the requested agent from the harness's agent field only.
 * Returns { agent } or { error }; the prompt is never used to pick an agent.
 */
export function requestedAgent(toolInput, profile) {
  const input = isObject(toolInput) ? toolInput : {}
  const raw = input[profile.agent_field]
  const fallback = profile.default_agent
  const missing = `${profile.agent_field} missing and ${profile.harness} has no default agent; delegation blocked (no fallback)`
  if (raw === undefined || raw === null) return fallback ? { agent: fallback } : { error: missing }
  if (typeof raw !== "string") {
    return { error: `${profile.agent_field} invalid (${typeof raw}); expected text with the agent name (no fallback)` }
  }
  const agent = raw.trim() || fallback
  return agent ? { agent } : { error: missing }
}

/**
 * Pure interception decision for one PreToolUse payload.
 * The harness matcher selects delegation tools; this function refuses every
 * event it cannot interpret, so no path allows an unobserved delegation.
 * Returns { intercept, agent, builtin, reason }.
 */
export function decideInterception(event, profile) {
  const refuse = (reason) => ({ intercept: false, agent: null, builtin: false, reason })
  if (!isObject(event)) {
    return refuse("hook payload invalid (expected an object); delegation blocked (no fallback)")
  }
  if (event.hook_event_name !== HOOK_EVENT) {
    return refuse(`event ${String(event.hook_event_name)} is not ${HOOK_EVENT}; delegation blocked (no fallback)`)
  }
  if (typeof event.tool_name !== "string" || !event.tool_name.trim()) {
    return refuse("tool_name missing; the delegation tool cannot be confirmed (no fallback)")
  }
  const { agent, error } = requestedAgent(event.tool_input, profile)
  if (error) return refuse(error)
  // Built-ins: exact match against the harness's own list.
  const builtin = profile.builtin_agents.includes(agent)
  return {
    intercept: true,
    agent,
    builtin,
    reason: builtin
      ? `built-in agent of ${profile.harness} '${agent}' (harness list); no index lookup`
      : `mandatory index lookup of agent '${agent}' before delegation`,
  }
}

export function parseHookInput(text) {
  let data
  try {
    data = JSON.parse(String(text ?? ""))
  } catch {
    throw new Error("hook stdin is not valid JSON; delegation blocked (no fallback)")
  }
  if (!isObject(data)) {
    throw new Error("hook stdin is not an object; delegation blocked (no fallback)")
  }
  return data
}

/** Fixed argv passed after `uvx`; the name is ONE argument, never a shell string. */
export function buildLookupArgv(cliPath, agentName) {
  return ["python", String(cliPath), "--name", String(agentName)]
}

/** Validate observed CLI output: exactly the requested agent, or deny. */
export function parseLookupResult(stdout, agentName) {
  let data
  try {
    data = JSON.parse(String(stdout ?? ""))
  } catch {
    throw new Error("lookup returned non-JSON output; delegation blocked (no fallback)")
  }
  if (
    !isObject(data) ||
    data.mode !== "name" ||
    !Array.isArray(data.matches) ||
    !data.matches.every((match) => isObject(match) && typeof match.slug === "string" && match.slug)
  ) {
    throw new Error("lookup returned an unexpected format; delegation blocked (no fallback)")
  }
  if (data.matches.length !== 1) {
    throw new Error(`lookup has no single match in the index (${data.matches.length}); delegation blocked (no fallback)`)
  }
  const [match] = data.matches
  const wanted = normalize(agentName)
  if (normalize(match.slug) !== wanted && normalize(match.name ?? "") !== wanted) {
    throw new Error(`lookup returned '${match.slug}', which does not match '${agentName}'; delegation blocked (no fallback)`)
  }
  return data
}

/**
 * allow carries ONLY the stdout observed from the CLI, verbatim. Harnesses
 * where `allow` requires a rewritten input (profile.allow_decision = false)
 * get the context alone, which lets the call proceed.
 */
export function allowDecision(stdout, profile) {
  const observed = String(stdout ?? "")
  if (!observed.trim()) {
    throw new Error("lookup stdout is empty; delegation blocked (no fallback)")
  }
  const output = { hookEventName: HOOK_EVENT, additionalContext: observed }
  if (profile.allow_decision) {
    Object.assign(output, {
      permissionDecision: "allow",
      permissionDecisionReason: "Lookup observed in the index; no capability inferred.",
    })
  }
  return { hookSpecificOutput: output }
}

/** allow for a listed built-in: no index fact is claimed, so no context. */
export function allowBuiltinDecision(agent, profile) {
  if (!profile.allow_decision) return {}
  return {
    hookSpecificOutput: {
      hookEventName: HOOK_EVENT,
      permissionDecision: "allow",
      permissionDecisionReason: `${profile.harness} built-in agent '${agent}' (harness list); not in the index, no capability claimed.`,
    },
  }
}

/** deny names the cause; no suggestion and no fallback is ever synthesised. */
export function denyDecision(reason) {
  const text = String(reason ?? "").trim() ||
    "no reason given; delegation blocked by fail-closed"
  return {
    hookSpecificOutput: {
      hookEventName: HOOK_EVENT,
      permissionDecision: "deny",
      permissionDecisionReason: text,
    },
  }
}
