# Cursor — artifact lifecycle hook (`artifacts.mjs`)

`artifacts.mjs` turns one Cursor hook event (JSON on stdin) into one call to the installed
core, `$HOME/bin/neogo-artifacts`. It holds no policy, never returns `updated_input`, never
answers `allow` and injects no env into the agent's shell: Cursor's `sessionStart` `env`
output only reaches later hook runs. The shell's `TMPDIR` and `NEOGO_ART_ID` come only from
the launcher (`neogo-artifacts exec`). Every failure is fail-open: exit 0, no decision, one
stderr line.

Source: the official hooks page, https://cursor.com/docs/agent/hooks. It now answers 308
to https://docs.grok.com/build/agents-window/hooks ("Grok Build", Agents Window surface,
`.cursor/` paths). Read on 2026-12-03.

| Cursor event | Call |
|---|---|
| `sessionStart` (`session_id` = `conversation_id`) | `session-begin` (skipped under the launcher) + detached `reap` |
| `subagentStart` (`subagent_id`, `parent_conversation_id`) | `agent-begin --session <parent> --agent <subagent_id>`. No output, so the subagent is never denied here |
| `subagentStop` | nothing: the payload has no `subagent_id`. Agent entries end with the session |
| `beforeShellExecution` (`command`, `cwd`) | `policy --id <conversation_id> --cwd <cwd>`, capped at 3 s. Exit 5 ⇒ `{"permission":"deny","user_message":R,"agent_message":R}` |
| `sessionEnd` (fire-and-forget) | detached `session-end` + `reap` (only `reap` under the launcher) |

- **Harness PID:** sent only when the registration passes it as the first argument
  (`node artifacts.mjs "$PPID"`). The page does not say how the command is spawned or which
  process is the parent. A guessed parent that dies early would get the scratch reclaimed.
- **Subagent granularity:** agents start per subagent, but their end and their shell
  commands are per session. No event links a shell command to a subagent.
- **No reliable end:** if `sessionEnd` does not fire, the next `sessionStart`, the launcher
  and the reap's liveness check take its place.
- **`preToolUse` (`tool_name: "Shell"`)** is not used: its `tool_input` field for the
  command is not documented. `beforeShellExecution` gives the command and the cwd.

## Not observed (for T15)

- Hooks in the CLI. The official page names no CLI and no `cursor-agent`. Its terminal
  surface is now `grok`, with `.grok/hooks/*.json` and PascalCase events: a different
  format. CLI support comes only from forum posts: partial, with Linux bugs.
- Whether an empty stdout on a permission hook (`beforeShellExecution`, `subagentStart`)
  counts as valid output. The page says malformed output fails closed.
- How the hook is spawned (through a shell?) and what its parent process is.
- `beforeShellExecution` inside a subagent: whether its `conversation_id` is the parent's.
- The default `timeout` ("platform default").

## Registration

The adapter root is `integrations/cursor/`. The lookup is repo-scoped; the artifacts
registration is always user scope:
- `artifacts.registration.block`: marker `neogo-cursor-artifacts`, top-level `"version": 1`
  (required by the page: "Must be a positive integer (use `1`)"), entries with `"neogo": "artifacts"`.
- `artifacts.target`: `~/.cursor/hooks.json` (user hooks, run from `~/.cursor/`).
- `artifacts.install-dir`: `~/.cursor/neogo-artifacts`, where `artifacts.resource` copies this
  `artifacts.mjs`.

The command is `node "<install-dir>/artifacts.mjs"` (absolute path). The registration covers
`sessionStart`, `subagentStart`, `beforeShellExecution` (`timeout: 5`, above the 3 s policy
cap) and `sessionEnd`. It uses no matcher, leaves `failClosed` unset and passes no harness PID,
so without `sessionEnd` (crash, kill) a session leaves only by TTL or the launcher: the reap's
liveness check has no PID to test.

Every `./scripts/install.sh --tool cursor` run writes it, together with the core it calls
(`$HOME/bin/neogo-artifacts`), in either scope: with `--scope project` the lookup goes to the
project and the artifacts to HOME; with the default `--scope user` Cursor has no lookup
destination, so only the artifacts registration and the core are installed (the installer
warns). A plain `./scripts/install.sh` with no `--tool` in user scope does not select Cursor.
Reinstalling changes no byte; `--uninstall-artifacts` (any scope, with `--tool cursor` or
none) removes the core, our entries and the whole install-dir and keeps `version`, the lookup
and the user's entries; `--uninstall-lookup` keeps it.

Not observed: whether Cursor accepts the extra `neogo`/marker keys in an entry.

Tests:
- `node --test hooks/cursor/artifacts.test.mjs` runs simulated payloads against the real
  core in a fake HOME. `NEOGO_TEST_CORE=<path>` runs the same suite against another core.
- `node --test hooks/cursor/artifacts.registration.test.mjs` runs the real installer on a
  repo copy, with a fake HOME and project.
