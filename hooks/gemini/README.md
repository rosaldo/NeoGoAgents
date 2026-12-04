# Gemini CLI hook — artifact lifecycle (`artifacts.mjs`)

`artifacts.mjs` translates each Gemini CLI hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input (`hookSpecificOutput.tool_input`) and injects no env
(Gemini CLI documents no env file for hooks): the shell's `TMPDIR` and `NEOGO_ART_ID`
come only from the launcher (`neogo-artifacts exec`).

| Gemini CLI event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `clear`) | `session-begin --harness-pid <$PPID>` (skipped under the launcher, which owns the session) + detached `reap` |
| `BeforeTool` on `run_shell_command` | `policy --id <session> --cwd <cwd + dir_path>`; exit 5 becomes `{"decision":"deny","reason":…}` on stdout, exit 0 |
| `SessionEnd` (`exit`, `clear`, `logout`, `prompt_input_exit`, `other`) | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `session_id`.
`dir_path` (absolute or relative to the workspace root) is resolved against
`GEMINI_PROJECT_DIR` when it is absolute, else against the event's `cwd`; a `cwd` that is not
an absolute string is replaced by the hook's own cwd (never a relative path to the core).

Fail open: if the core is missing or fails (rc 1/2/4), the hook writes one stderr
line and exits 0 with no decision: it never blocks Gemini CLI. The same holds for a
`policy` call past 3 s (killed; only the decision is capped and awaited), a HOME that
is unset, empty or relative (never resolved against the cwd), a payload that is not a
JSON object, and an argument too big to exec (E2BIG).

## What Gemini CLI does not give

- **No subagent event.** The hooks reference lists `SessionStart`, `SessionEnd`,
  `BeforeAgent`, `AfterAgent`, `BeforeModel`, `AfterModel`, `BeforeToolSelection`,
  `BeforeTool`, `AfterTool`, `PreCompress`, `Notification`; subagents are tools named
  after the agent, and no hook carries an agent id. Granularity is the session: no
  `agent-begin`/`agent-end`, and a subagent's shell commands are checked under the
  session id.
- **SessionEnd is best effort** ("The CLI will not wait for this hook to complete").
  If it never runs (crash, kill), the session is reaped at the next `SessionStart`
  (detached `reap`), by the launcher, and by the core's liveness check on the harness PID.

## Registration

`integrations/gemini-cli/artifacts.registration.block` (marker `neogo-gemini-cli-artifacts`,
every entry `"neogo": "artifacts"`), `artifacts.target`, `artifacts.install-dir` and
`artifacts.resource`. The lookup is project scope; the artifacts registration is always user
scope: every `--tool gemini-cli` install merges it into `~/.gemini/settings.json` (user
settings) next to the user's entries and copies this file to its own install-dir,
`~/.gemini/neogo-artifacts/gemini-cli/artifacts.mjs`:

| Event | matcher | timeout (ms) |
|---|---|---|
| `SessionStart` | `*` | 10000 |
| `BeforeTool` | `run_shell_command` | 5000 (policy capped at 3 s) |
| `SessionEnd` | `*` | 5000 |

Command: `node "<install-dir>/artifacts.mjs" "$PPID"` (absolute path). The core
(`$HOME/bin/neogo-artifacts`) comes from the same install; without it the hook fails open with
a warning. Reinstalling changes no byte; `--uninstall-artifacts` removes this registration and
the whole install-dir and keeps the user's keys; `--uninstall-lookup` keeps them. Tests:
`node --test hooks/gemini/registration.test.mjs`.

## Not observed in a real Gemini CLI session yet (T15)

- That `command` runs through a shell, so `"$PPID"` is Gemini CLI's PID (the docs only
  show commands using `$GEMINI_PROJECT_DIR`). Without a shell the literal `$PPID` is
  dropped and the session has no harness PID.
- That the deny JSON is honoured on `run_shell_command`, and that `BeforeTool` fires
  for shell commands a subagent runs.
- That hook processes inherit the launcher's `NEOGO_ART_ID`.
- That Gemini CLI accepts the installer's extra keys in a hook group (`"neogo"`, the
  `BEGIN`/`END` marker keys) without rejecting the settings file.

Sources: https://geminicli.com/docs/hooks/, https://geminicli.com/docs/hooks/reference/,
https://geminicli.com/docs/hooks/writing-hooks, https://geminicli.com/docs/tools/shell/,
https://geminicli.com/docs/core/subagents/ (read 2026-12-03).

Tests: `node --test hooks/gemini/artifacts.test.mjs`.
