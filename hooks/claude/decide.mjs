// Pure, I/O-free helpers for the Claude Code Maestro lookup adapter.
// No index agent slug, name, description or tool is stored here: every
// capability fact comes from the lookup CLI reading the agent index.
// This module is importable by Node directly, without a real harness.

export const HOOK_EVENT = "PreToolUse"

// Agentes embutidos do harness, fora do indice: lista FIXA (decisao do dono,
// 2026-12-01). Comparacao exata; qualquer outro nome passa pelo indice.
export const BUILTIN_AGENTS = Object.freeze([
  "general-purpose",
  "Explore",
  "Plan",
  "web-fetch",
  "claude-code-guide",
])
// Sem subagent_type o harness usa o agente padrao.
export const DEFAULT_AGENT = "general-purpose"

const normalize = (value) => String(value).trim().toLowerCase()

/**
 * Resolve the requested agent from tool_input.subagent_type only.
 * Returns { agent } or { error }; the prompt is never used to pick an agent.
 */
export function requestedAgent(toolInput) {
  const input = toolInput && typeof toolInput === "object" && !Array.isArray(toolInput)
    ? toolInput
    : {}
  const raw = input.subagent_type
  if (raw === undefined || raw === null) return { agent: DEFAULT_AGENT }
  if (typeof raw !== "string") {
    return { error: `subagent_type invalido (${typeof raw}); esperado texto com o nome do agente (sem fallback)` }
  }
  return { agent: raw.trim() || DEFAULT_AGENT }
}

/**
 * Pure interception decision for one PreToolUse payload.
 * The harness matcher selects delegation tools (Agent/Task); this function
 * refuses every event it cannot interpret, so no path allows an unobserved
 * delegation. Returns { intercept, agent, builtin, reason }.
 */
export function decideInterception(event) {
  if (!event || typeof event !== "object" || Array.isArray(event)) {
    return { intercept: false, agent: null, builtin: false, reason: "payload do hook invalido (esperado objeto); delegacao bloqueada (sem fallback)" }
  }
  if (event.hook_event_name !== HOOK_EVENT) {
    return { intercept: false, agent: null, builtin: false, reason: `evento ${String(event.hook_event_name)} nao e ${HOOK_EVENT}; delegacao bloqueada (sem fallback)` }
  }
  if (typeof event.tool_name !== "string" || !event.tool_name.trim()) {
    return { intercept: false, agent: null, builtin: false, reason: "tool_name ausente; nao e possivel confirmar a ferramenta de delegacao (sem fallback)" }
  }
  const { agent, error } = requestedAgent(event.tool_input)
  if (error) {
    return { intercept: false, agent: null, builtin: false, reason: error }
  }
  const builtin = BUILTIN_AGENTS.includes(agent)
  return {
    intercept: true,
    agent,
    builtin,
    reason: builtin
      ? `agente built-in do harness '${agent}' (lista fixa); sem consulta ao indice`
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
  if (!data || typeof data !== "object" || Array.isArray(data)) {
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
    !data ||
    typeof data !== "object" ||
    Array.isArray(data) ||
    data.mode !== "name" ||
    !Array.isArray(data.matches) ||
    !data.matches.every((match) => match && typeof match === "object" && typeof match.slug === "string" && match.slug)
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

/** allow carries ONLY the stdout observed from the CLI, verbatim. */
export function allowDecision(stdout) {
  const observed = String(stdout ?? "")
  if (!observed.trim()) {
    throw new Error("stdout do lookup vazio; delegacao bloqueada (sem fallback)")
  }
  return {
    hookSpecificOutput: {
      hookEventName: HOOK_EVENT,
      permissionDecision: "allow",
      permissionDecisionReason: "Lookup observado no indice; nenhuma capacidade inferida.",
      additionalContext: observed,
    },
  }
}

/** allow for a fixed built-in: no index fact is claimed, so no context. */
export function allowBuiltinDecision(agent) {
  return {
    hookSpecificOutput: {
      hookEventName: HOOK_EVENT,
      permissionDecision: "allow",
      permissionDecisionReason: `Agente built-in do harness '${agent}' (lista fixa); nao consta do indice, nenhuma capacidade afirmada.`,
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
