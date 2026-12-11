#!/usr/bin/env node
// PreToolUse entrypoint for the Maestro lookup (Claude Code and harnesses
// that speak the same hook protocol, such as Codex).
//
// The harness launches this single fixed command (see registration.block).
// The CLI itself is spawned WITHOUT a shell, with fixed argv, offline, and
// no write. Every decision is emitted as JSON on stdout; deny never delegates.
//
// Only the lookup CLI is executed here. No agent list, description or tool
// capability exists in this file: index facts come from the CLI, harness facts
// from the harness.json installed next to this file.
import { spawn } from "node:child_process"
import { readFileSync, realpathSync } from "node:fs"
import { resolve } from "node:path"
import { pathToFileURL } from "node:url"
import { fileURLToPath } from "node:url"
import { processHookStream } from "./intercept.mjs"
import { parseHarnessProfile } from "./decide.mjs"

const CLI = fileURLToPath(new URL("../../scripts/agent-lookup.py", import.meta.url))
// No "./": the profile is this file's sibling, wherever it is installed.
const PROFILE = fileURLToPath(new URL("harness.json", import.meta.url))
const UV = "uvx"

/** Read and validate the adapter's harness profile; throws = deny. */
export function loadProfile(path = PROFILE) {
  let text
  try {
    text = readFileSync(path, "utf8")
  } catch (error) {
    throw new Error(`harness.json unreadable (${error.code || error.message}); delegation blocked (no fallback)`)
  }
  return parseHarnessProfile(text)
}
const TIMEOUT_MS = 10_000

/** Side effect: `uvx python <cli> --name <agent>`, no shell, offline. */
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
      rawReject(new Error(`lookup exceeded ${TIMEOUT_MS}ms; delegation blocked (no fallback)`))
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
      rawReject(new Error(`failed to start ${UV}: ${error.message}; delegation blocked (no fallback)`))
    })
    child.on("close", (code) => {
      if (settled) return
      settled = true
      clearTimeout(timer)
      if (code !== 0) {
        const detail = stderr.trim() || `code ${code}`
        rawReject(new Error(`lookup failed (${detail}); delegation blocked (no fallback)`))
        return
      }
      rawResolve(stdout)
    })
  })
}

// Compares real paths: called through a symlink the hook still decides (empty
// output would leave the delegation without a decision).
function invokedAsMain() {
  try {
    return Boolean(process.argv[1]) &&
      realpathSync(resolve(process.argv[1])) === realpathSync(fileURLToPath(import.meta.url))
  } catch {
    return false
  }
}

if (invokedAsMain()) {
  const result = await processHookStream(process.stdin, process.stdout, {
    runLookup,
    cliPath: CLI,
    loadProfile,
  })
  process.exitCode = result.exitCode
}
