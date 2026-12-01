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
    throw new Error("harness.json nao e JSON valido; delegacao bloqueada (sem fallback)")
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
    throw new Error("harness.json com formato inesperado; delegacao bloqueada (sem fallback)")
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
  const missing = `${profile.agent_field} ausente e ${profile.harness} sem agente padrao; delegacao bloqueada (sem fallback)`
  if (raw === undefined || raw === null) return fallback ? { agent: fallback } : { error: missing }
  if (typeof raw !== "string") {
    return { error: `${profile.agent_field} invalido (${typeof raw}); esperado texto com o nome do agente (sem fallback)` }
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
    return refuse("payload do hook invalido (esperado objeto); delegacao bloqueada (sem fallback)")
  }
  if (event.hook_event_name !== HOOK_EVENT) {
    return refuse(`evento ${String(event.hook_event_name)} nao e ${HOOK_EVENT}; delegacao bloqueada (sem fallback)`)
  }
  if (typeof event.tool_name !== "string" || !event.tool_name.trim()) {
    return refuse("tool_name ausente; nao e possivel confirmar a ferramenta de delegacao (sem fallback)")
  }
  const { agent, error } = requestedAgent(event.tool_input, profile)
  if (error) return refuse(error)
  // Built-ins: comparacao exata com a lista do proprio harness.
  const builtin = profile.builtin_agents.includes(agent)
  return {
    intercept: true,
    agent,
    builtin,
    reason: builtin
      ? `agente built-in de ${profile.harness} '${agent}' (lista do harness); sem consulta ao indice`
      : `lookup obrigatorio do agente '${agent}' no indice antes da delegacao`,
  }
}

export function parseHookInput(text) {
  let data
  try {
    data = JSON.parse(String(text ?? ""))
  } catch {
    throw new Error("stdin do hook nao e JSON valido; delegacao bloqueada (sem fallback)")
  }
  if (!isObject(data)) {
    throw new Error("stdin do hook nao e um objeto; delegacao bloqueada (sem fallback)")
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
    throw new Error("lookup devolveu saida nao-JSON; delegacao bloqueada (sem fallback)")
  }
  if (
    !isObject(data) ||
    data.mode !== "name" ||
    !Array.isArray(data.matches) ||
    !data.matches.every((match) => isObject(match) && typeof match.slug === "string" && match.slug)
  ) {
    throw new Error("lookup devolveu formato inesperado; delegacao bloqueada (sem fallback)")
  }
  if (data.matches.length !== 1) {
    throw new Error(`lookup sem correspondencia unica no indice (${data.matches.length}); delegacao bloqueada (sem fallback)`)
  }
  const [match] = data.matches
  const wanted = normalize(agentName)
  if (normalize(match.slug) !== wanted && normalize(match.name ?? "") !== wanted) {
    throw new Error(`lookup devolveu '${match.slug}', que nao corresponde a '${agentName}'; delegacao bloqueada (sem fallback)`)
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
    throw new Error("stdout do lookup vazio; delegacao bloqueada (sem fallback)")
  }
  const output = { hookEventName: HOOK_EVENT, additionalContext: observed }
  if (profile.allow_decision) {
    Object.assign(output, {
      permissionDecision: "allow",
      permissionDecisionReason: "Lookup observado no indice; nenhuma capacidade inferida.",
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
      permissionDecisionReason: `Agente built-in de ${profile.harness} '${agent}' (lista do harness); nao consta do indice, nenhuma capacidade afirmada.`,
    },
  }
}

/** deny names the cause; no suggestion and no fallback is ever synthesised. */
export function denyDecision(reason) {
  const text = String(reason ?? "").trim() ||
    "motivo nao informado; delegacao bloqueada por fail-closed"
  return {
    hookSpecificOutput: {
      hookEventName: HOOK_EVENT,
      permissionDecision: "deny",
      permissionDecisionReason: text,
    },
  }
}
