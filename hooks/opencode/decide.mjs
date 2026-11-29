// Pure, I/O-free helpers for the OpenCode Maestro lookup adapter.
// No agent slug, name, description or tool is stored here: every capability
// fact comes from scripts/agent-lookup.py reading catalog/agents.index.json.
// Node and Bun can import this module directly, so it is testable without
// loading the plugin into a real OpenCode instance.

export const SUBAGENT_TOOL = "subagent"
export const MAX_QUERY_CHARS = 1000

// Generic intent signals only. Accents/diacritics are folded before matching,
// so "delegação" and "delegacao" behave identically.
const INTENT_PATTERNS = Object.freeze([
  ["agent-choice-pt", /\bagente(s)?\b|\bespecialista(s)?\b|\bperito(s)?\b/],
  ["agent-choice-en", /\bagent(s)?\b|\bspecialist(s)?\b/],
  [
    "delegate",
    /\bdeleg(ar|acao|ado|ando|ue|uei|amos)\b|\bdelegat(e|es|ed|ing|ion|ions)\b|\bhandoff\b|\bhand off\b/,
  ],
  [
    "choose",
    /\bescolh(er|a|am|ido|ida)\b|\bselecion(ar|e|ado)\b|\bchoose\b|\bpick\b|\bselect\b/,
  ],
  [
    "recommend",
    /\brecomend(ar|acao|e|ado)\b|\brecommend(ed|ation|ations)?\b|\bindic(ar|e|ado)\b|\bsuggest\b/,
  ],
  ["subagent", /\bsubagent(s)?\b/],
])

const EXPLICIT_QUERY =
  /(?:--query\b|\bquery\b\s*[:=]?|\bconsulta\s*[:=]|\blookup\s*[:=])\s*["'`]?([^"'`\n]{1,300})["'`]?/i

export const LOOKUP_HEADER =
  "[neogo-agent-lookup] resultado observado do indice (fonte unica; nao inferir complementos):"

function fold(value) {
  return String(value ?? "")
    .normalize("NFD")
    .replace(/\p{Diacritic}/gu, "")
    .toLowerCase()
}

/** Extract the lookup query from the prompt without inventing agent facts. */
export function extractQuery(prompt) {
  const normalized = String(prompt ?? "").replace(/\s+/g, " ").trim()
  const explicit = normalized.match(EXPLICIT_QUERY)
  const candidate = explicit ? explicit[1] : normalized
  return candidate.replace(/^[-–—\s]+/, "").trim().slice(0, MAX_QUERY_CHARS)
}

/**
 * Pure interception decision.
 * Returns { intercept, query, reason }; no I/O and no agent data.
 */
export function decideInterception(prompt) {
  const raw = String(prompt ?? "")
  const folded = fold(raw)
  const hit = INTENT_PATTERNS.find(([, pattern]) => pattern.test(folded))
  const query = extractQuery(raw)
  if (!hit) return { intercept: false, query: null, reason: "no-agent-choice-intent" }
  if (!query) return { intercept: false, query: null, reason: "empty-query" }
  return { intercept: true, query, reason: `intent:${hit[0]}` }
}

/** Fixed argv passed after `uvx`; query is ONE argument, never a shell string. */
export function buildLookupArgv(cliPath, query) {
  return ["python", String(cliPath), "--query", String(query)]
}

/** Validate observed CLI output. Empty matches = no index evidence = no delegation. */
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
    data.mode !== "query" ||
    !Array.isArray(data.matches)
  ) {
    throw new Error("lookup devolveu formato inesperado; delegacao bloqueada (sem fallback)")
  }
  if (data.matches.length === 0) {
    throw new Error("lookup sem correspondencias no indice; delegacao bloqueada (sem fallback)")
  }
  return data
}

/** Append the observed CLI result verbatim; nothing is synthesised. */
export function composePrompt(originalPrompt, stdout) {
  const base = String(originalPrompt ?? "").trimEnd()
  const result = String(stdout ?? "").trimEnd()
  return `${base}\n\n${LOOKUP_HEADER}\n${result}\n`
}

/** Inject ONLY the portable rule from templates/maestro-agent-lookup.rule.md. */
export function injectRule(systemParts, ruleText) {
  const text = String(ruleText ?? "")
  if (!text.trim()) throw new Error("regra vazia; nada sera injetado no context")
  const part = { type: "text", text }
  if (!systemParts.some((item) => item && item.type === "text" && item.text === text)) {
    systemParts.push(part)
  }
  return part
}
