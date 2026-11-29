#!/usr/bin/env node
// Claude Code PreToolUse entrypoint for the Maestro lookup (C.2).
//
// The harness launches this single fixed command (see registration.block).
// The CLI itself is spawned WITHOUT a shell, with fixed argv, offline, and
// no write. Every decision is emitted as JSON on stdout; deny never delegates.
//
// Only scripts/agent-lookup.py is executed here. No agent list, description
// or tool capability exists in this file: all facts come from the CLI.
import { spawn } from "node:child_process"
import { resolve } from "node:path"
import { pathToFileURL } from "node:url"
import { fileURLToPath } from "node:url"
import { processHookStream } from "./intercept.mjs"

const CLI = fileURLToPath(new URL("../../scripts/agent-lookup.py", import.meta.url))
const UV = "uvx"
const TIMEOUT_MS = 10_000

/** Side effect: `uvx python <cli> --query <query>`, no shell, offline. */
export function runLookup(argv) {
  return new Promise((rawResolve, rawReject) => {
    const child = spawn(UV, argv, {
      shell: false,
      env: { ...process.env, UV_OFFLINE: "1", PYTHONDONTWRITEBYTECODE: "1" },
      stdio: ["ignore", "pipe", "pipe"],
    })
    let stdout = ""
    let stderr = ""
    let settled = false
    const timer = setTimeout(() => {
      if (settled) return
      settled = true
      child.kill("SIGKILL")
      rawReject(new Error(`lookup excedeu ${TIMEOUT_MS}ms; delegacao bloqueada (sem fallback)`))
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
      rawReject(new Error(`falha ao iniciar ${UV}: ${error.message}; delegacao bloqueada (sem fallback)`))
    })
    child.on("close", (code) => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      if (code !== 0) {
        const detail = stderr.trim() || `codigo ${code}`
        rawReject(new Error(`lookup falhou (${detail}); delegacao bloqueada (sem fallback)`))
        return
      }
      rawResolve(stdout)
    })
  })
}

const invokedPath = process.argv[1] ? resolve(process.argv[1]) : ""
if (invokedPath && pathToFileURL(invokedPath).href === import.meta.url) {
  const result = await processHookStream(process.stdin, process.stdout, {
    runLookup,
    cliPath: CLI,
  })
  process.exitCode = result.exitCode
}
