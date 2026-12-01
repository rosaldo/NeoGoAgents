// Orchestration of the PreToolUse lookup hook. Both side effects (reading
// stdin, writing stdout) and the lookup runner are injected, so the whole
// hook path is testable with a fake runner and simulated streams.
import {
  HOOK_EVENT,
  buildLookupArgv,
  decideInterception,
  parseHookInput,
  parseLookupResult,
  allowDecision,
  allowBuiltinDecision,
  denyDecision,
} from "./decide.mjs"

// A structured decision is always emitted, including deny: exit 0 lets the
// harness parse hookSpecificOutput. Exit 1 means stdout itself failed.
export const EXIT_DECISION = 0
export const EXIT_IO = 1

/**
 * Build a decision for one parsed event. Never throws: every failure becomes
 * an explicit deny. `runLookup(argv)` must return the CLI stdout as a string.
 */
export async function decideHookResult(event, { runLookup, cliPath, loadProfile }) {
  if (typeof runLookup !== "function") {
    throw new TypeError("runLookup e obrigatorio; nao ha fallback para memoria do modelo")
  }
  if (!cliPath) {
    throw new TypeError("cliPath e obrigatorio; nenhum outro CLI e aceito")
  }
  if (typeof loadProfile !== "function") {
    throw new TypeError("loadProfile e obrigatorio; o perfil do harness vem do harness.json do adapter")
  }
  try {
    // Perfil ilegivel ou invalido cai no catch: deny explicito.
    const profile = loadProfile()
    const decision = decideInterception(event, profile)
    if (!decision.intercept) {
      return { output: denyDecision(decision.reason), outcome: "deny", reason: decision.reason, exitCode: EXIT_DECISION }
    }
    if (decision.builtin) {
      return {
        output: allowBuiltinDecision(decision.agent, profile),
        outcome: "allow",
        reason: decision.reason,
        exitCode: EXIT_DECISION,
      }
    }
    const stdout = await runLookup(buildLookupArgv(cliPath, decision.agent))
    parseLookupResult(stdout, decision.agent)
    return {
      output: allowDecision(stdout, profile),
      outcome: "allow",
      reason: "lookup observado no indice",
      exitCode: EXIT_DECISION,
    }
  } catch (error) {
    const reason = error instanceof Error ? error.message : String(error)
    return { output: denyDecision(reason), outcome: "deny", reason, exitCode: EXIT_DECISION }
  }
}

function emit(output, result) {
  return new Promise((resolve) => {
    try {
      const done = (error) => resolve({
        ...result,
        exitCode: error ? EXIT_IO : result.exitCode,
      })
      output.write(`${JSON.stringify(result.output)}\n`, done)
    } catch (error) {
      resolve({
        ...result,
        output: denyDecision(`falha ao escrever stdout do hook: ${error.message}; delegacao bloqueada (sem fallback)`),
        exitCode: EXIT_IO,
      })
    }
  })
}

/** Read a hook stdin stream and write exactly one JSON decision to stdout. */
export async function processHookStream(input, output, deps) {
  const chunks = []
  try {
    for await (const chunk of input) {
      chunks.push(Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk))
    }
  } catch (error) {
    const reason = `falha ao ler stdin do hook: ${error.message}; delegacao bloqueada (sem fallback)`
    return emit(output, {
      output: denyDecision(reason), outcome: "deny", reason, exitCode: EXIT_DECISION,
    })
  }
  let event
  try {
    event = parseHookInput(Buffer.concat(chunks).toString("utf8"))
  } catch (error) {
    const reason = error instanceof Error ? error.message : String(error)
    return emit(output, {
      output: denyDecision(reason), outcome: "deny", reason, exitCode: EXIT_DECISION,
    })
  }
  let result
  try {
    result = await decideHookResult(event, deps)
  } catch (error) {
    const reason = `dependencias do hook invalidas: ${error.message}; delegacao bloqueada (sem fallback)`
    result = {
      output: denyDecision(reason), outcome: "deny", reason, exitCode: EXIT_DECISION,
    }
  }
  return emit(output, result)
}

export { HOOK_EVENT }
