// Pure, I/O-free helpers for the Claude Code Maestro lookup adapter.
// No agent slug, name, description or tool is stored here: every capability
// fact comes from scripts/agent-lookup.py reading catalog/agents.index.json.
// This module is importable by Node directly, without a real harness.

export const MAX_QUERY_CHARS = 1000
export const HOOK_EVENT = "PreToolUse"

// Generic query syntax only; no agent facts.
const EXPLICIT_QUERY =
  /(?:--query\b|\bquery\b\s*[:=]?|\bconsulta\s*[:=]|\blookup\s*[:=])\s*["'`]?([^"'`\n]{1,300})["'`]?/i

/** Extract a lookup query from tool_input without inventing agent facts. */
export function extractQuery(toolInput) {
  const input = toolInput && typeof toolInput === "object" && !Array.isArray(toolInput)
    ? toolInput
    : {}
  const raw = [input.prompt, input.description]
    .filter((value) => typeof value === "string")
    .join(" ")
    .replace(/\s+/g, " ")
    .trim()
  const explicit = raw.match(EXPLICIT_QUERY)
  return String(explicit ? explicit[1] : raw)
    .replace(/^[-–—\s]+/, "")
    .trim()
    .slice(0, MAX_QUERY_CHARS)
}

/**
 * Pure interception decision for one PreToolUse payload.
 * The harness matcher selects delegation tools (Agent/Task); this function
 * refuses every event it cannot interpret, so no path allows an unobserved
 * delegation. Returns { intercept, query, reason }; no I/O and no agent data.
 */
export function decideInterception(event) {
  if (!event || typeof event !== "object" || Array.isArray(event)) {
    return { intercept: false, query: null, reason: "payload do hook invalido (esperado objeto); delegacao bloqueada (sem fallback)" }
  }
  if (event.hook_event_name !== HOOK_EVENT) {
    return { intercept: false, query: null, reason: `evento ${String(event.hook_event_name)} nao e ${HOOK_EVENT}; delegacao bloqueada (sem fallback)` }
  }
  if (typeof event.tool_name !== "string" || !event.tool_name.trim()) {
    return { intercept: false, query: null, reason: "tool_name ausente; nao e possivel confirmar a ferramenta de delegacao (sem fallback)" }
  }
  const query = extractQuery(event.tool_input)
  if (!query) {
    return { intercept: false, query: null, reason: "tool_input sem prompt/consulta para o lookup; delegacao bloqueada (sem fallback)" }
  }
  return { intercept: true, query, reason: "PreToolUse de delegacao confirmado; lookup obrigatorio antes de qualquer escolha" }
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

/** Fixed argv passed after `uvx`; query is ONE argument, never a shell string. */
export function buildLookupArgv(cliPath, query) {
  return ["python", String(cliPath), "--query", String(query)]
}

/** Validate observed CLI output. Empty matches = no index evidence = deny. */
export function parseLookupResult(stdout) {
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
    data.mode !== "query" ||
    !Array.isArray(data.matches) ||
    !data.matches.every((match) => match && typeof match === "object" && typeof match.slug === "string" && match.slug)
  ) {
    throw new Error("lookup devolveu formato inesperado; delegacao bloqueada (sem fallback)")
  }
  if (data.matches.length === 0) {
    throw new Error("lookup sem correspondencias no indice; delegacao bloqueada (sem fallback)")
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
