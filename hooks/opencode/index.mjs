// OpenCode V2 plugin: Maestro agent lookup enforcement.
//
// Runtime facts (from the V2 plugin API):
//   - V2 reads `id` and `setup()` from the DEFAULT export; no runtime import of
//     @opencode/plugin is needed, which keeps this file loadable and testable.
//   - ctx.tool.hook("execute.before", cb) can replace event.input.prompt.
//   - ctx.session.hook("context", cb) can push parts into event.system.
//
// Files read here: the lookup CLI (executed), the portable rule (injected)
// and harness.json (OpenCode facts: agent field, built-ins). The index is never
// read by the plugin and never injected into context.

import { spawn } from "node:child_process"
import { readFileSync } from "node:fs"
import { readFile } from "node:fs/promises"
import { fileURLToPath } from "node:url"
import { makeBeforeHandler } from "./intercept.mjs"
import { buildLookupArgv, injectRule, parseHarnessProfile } from "./decide.mjs"

const CLI = fileURLToPath(new URL("../../scripts/agent-lookup.py", import.meta.url))
const RULE = fileURLToPath(new URL("../../integrations/maestro-agent-lookup.rule.md", import.meta.url))
const PROFILE = fileURLToPath(new URL("./harness.json", import.meta.url))
const TIMEOUT_MS = 10_000

/** Read and validate OpenCode's harness profile; throws = delegation blocked. */
export function loadProfile(path = PROFILE) {
  let text
  try {
    text = readFileSync(path, "utf8")
  } catch (error) {
    throw new Error(`harness.json ilegivel (${error.code || error.message}); delegacao bloqueada (sem fallback)`)
  }
  return parseHarnessProfile(text)
}

/** Side effect: `uvx python <cli> --name <agent>`, no shell, offline, fixed argv. */
export function runLookup(agent) {
  const argv = buildLookupArgv(CLI, agent)
  return new Promise((resolve, reject) => {
    const child = spawn("uvx", argv, {
      shell: false,
      env: { ...process.env, UV_OFFLINE: "1" },
      stdio: ["ignore", "pipe", "pipe"],
    })
    let stdout = ""
    let stderr = ""
    let settled = false
    const timer = setTimeout(() => {
      if (settled) return
      settled = true
      child.kill("SIGKILL")
      reject(new Error(`lookup excedeu ${TIMEOUT_MS}ms; delegacao bloqueada (sem fallback)`))
    }, TIMEOUT_MS)
    child.stdout.setEncoding("utf8")
    child.stderr.setEncoding("utf8")
    child.stdout.on("data", (chunk) => {
      stdout += chunk
    })
    child.stderr.on("data", (chunk) => {
      stderr += chunk
    })
    child.on("error", (error) => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      reject(new Error(`falha ao iniciar uvx: ${error.message}; delegacao bloqueada (sem fallback)`))
    })
    child.on("close", (code) => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      if (code !== 0) {
        const detail = stderr.trim() || `codigo ${code}`
        reject(new Error(`lookup falhou (${detail}); delegacao bloqueada (sem fallback)`))
        return
      }
      resolve(stdout)
    })
  })
}

export default {
  id: "neogo-maestro-agent-lookup",
  async setup(ctx) {
    // Fail closed at load time if the single source of the rule is missing.
    const ruleText = await readFile(RULE, "utf8")
    if (!ruleText.trim()) throw new Error("regra de lookup vazia; context nao sera alterado")

    await ctx.tool.hook("execute.before", makeBeforeHandler({ runLookup, loadProfile }))

    // context receives ONLY the portable rule (B.2). Never the index, never
    // slugs, names, descriptions, tools or any roster.
    await ctx.session.hook("context", (event) => {
      if (!event || !Array.isArray(event.system)) return
      injectRule(event.system, ruleText)
    })
  },
}
