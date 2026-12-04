# Kimi Code — artifact lifecycle hook (`artifacts.mjs`)

Translates each Kimi Code hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input (`updatedInput`) and injects no env (Kimi has none for the
Bash tool): the shell's `TMPDIR` and `NEOGO_ART_ID` come only from the launcher
(`neogo-artifacts exec`).

Sources (checked 2026-12-03): https://moonshotai.github.io/kimi-code/en/customization/hooks
and `MoonshotAI/kimi-code` `main`, `packages/agent-core-v2/src/features/externalHooks/`
(`internal/runHook.ts`, `session/sessionExternalHooksService.ts`,
`agent/agentExternalHooksService.ts`) and `src/agent/tools/os/bash/bashTool.ts` (tool name
`Bash`, `tool_input.command` is a string). The legacy `MoonshotAI/kimi-cli` is archived.

| Kimi event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`) | `session-begin --harness-pid <Kimi PID>` (skipped under the launcher, which owns the session) + detached `reap --json` |
| `PreToolUse` on `Bash` | `policy --id <session> --cwd <cwd>` (the event's `cwd` when it is an absolute string, else the hook's own cwd), command on stdin, capped at 3 s; exit 5 becomes `{"hookSpecificOutput":{"permissionDecision":"deny","permissionDecisionReason":<core line>}}` |
| `SessionEnd` (`exit`, `archive`) | detached `session-end` (outside the launcher) + `reap`; returns at once |
| `SubagentStart` / `SubagentStop` | nothing (see below) |

Session: `NEOGO_ART_ID` when the launcher set it (Kimi passes its own env to hooks),
else the event's `session_id`. If the core is missing, fails (rc 1/2/4) or runs past 3 s,
the hook writes one stderr line and exits 0: it never blocks Kimi. The same holds for a
HOME that is unset, empty or relative (never resolved against the cwd), a payload that is
not a JSON object, and an argument too big to exec (E2BIG). Detached calls run in their
own session (setsid), so Kimi killing the hook's process group on timeout does not reach them.

## Granularity: per session

Kimi fires `SubagentStart`/`SubagentStop`, but the payload carries only `agent_name`
(plus `prompt`/`response`): no per-run id, so two runs of the same agent cannot be told
apart, and `SubagentStop` fires only when a subagent completes successfully (a failed one
never ends). The adapter therefore does not call `agent-begin`/`agent-end`; artifacts are
tracked per session. Without an env tag per agent, `agent-end` would stop nothing anyway.

## Registration

`integrations/kimi/artifacts.registration.block` (marker `neogo-kimi-artifacts`, TOML
comments), `artifacts.target` (`~/.kimi-code/config.toml`, no project-level file),
`artifacts.install-dir` (`~/.kimi-code/neogo-artifacts`) and `artifacts.resource` (this
`artifacts.mjs`). `./scripts/install.sh --tool kimi` appends one `[[hooks]]` per covered
event with only the keys `event`, `command`, `matcher`, `timeout` (an unknown key makes
Kimi refuse the whole config): `SessionStart`, `SessionEnd`, and `PreToolUse` with
`matcher = "^Bash$"`, `timeout = 5` (above the 3 s policy cap). Each command is
`exec node "<install-dir>/artifacts.mjs"`; Kimi runs it with `shell: true`, so `exec`
makes Kimi the hook's parent (the recorded harness PID). `--uninstall-artifacts` removes
only this block and the copy; `--uninstall-lookup` leaves them.

## Not observed in a real Kimi session (T15)

- that the hook's parent (with `exec node`) is the long-lived Kimi process, not a
  helper, so the harness PID is right;
- that the JSON deny is honoured on the installed Kimi version;
- that `SessionEnd` fires on a normal exit (it does not when `kimi web` unloads an idle
  session); without it the reap happens at the next `SessionStart`, in the launcher and
  in the liveness check.

Tests: `node --test hooks/kimi/artifacts.test.mjs hooks/kimi/registration.test.mjs` (the
latter installs into a fake HOME; deny cases run the real core with a socket stdin, as
Node's `spawnSync` gives it).
