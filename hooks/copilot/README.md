# Copilot CLI adapter — artifact lifecycle (`artifacts.mjs`)

Translates each GitHub Copilot CLI hook event (binary `copilot`, npm `@github/copilot`)
into one `neogo-artifacts` call (`$HOME/bin/neogo-artifacts`, put there by the installer).
It holds no policy, never returns `modifiedArgs` and injects no env (the CLI documents
none): the shell's `TMPDIR` and `NEOGO_ART_ID` come only from the launcher
(`neogo-artifacts exec`).

The camelCase payload carries no event name, so the registration passes it as the first
argument: `node artifacts.mjs <event>`.

| Copilot event | Call |
|---|---|
| `sessionStart` (`startup`, `resume`, `new`) | `session-begin --harness-pid <Copilot PID>` (skipped under the launcher) + detached `reap` |
| `subagentStart` / `subagentStop` | `agent-begin` / detached `agent-end` with `agentId`, only when the event carries one |
| `preToolUse` on `bash` | `policy` on `toolArgs.command` (`toolArgs` as a JSON string or an object); exit 5 becomes `{"permissionDecision":"deny","permissionDecisionReason":…}` |
| `sessionEnd` | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `sessionId`.

## Fail-open

Copilot denies a `preToolUse` whose hook exits non-zero (fail-closed); a timeout is
fail-open. So every failure path here exits 0 with no decision and one stderr line: core
missing or failing (rc 1/2/4), `policy` past 3 s (killed; only the decision is capped),
HOME unset, empty or relative (never resolved against the cwd), a `cwd` that is not an
absolute string (the hook's own cwd is used instead), a payload that is not a
JSON object, `toolArgs` that is not JSON, an unknown event name, and an argument too big
to exec. A crash of `node` itself is not covered by the script: the registration must turn
it into exit 0 (see below).

## Registration (`integrations/copilot/artifacts.*`)

Always user scope, whatever the lookup's (repo): every install run of `--tool copilot`
merges one `"neogo": "artifacts"` entry per event into `~/.copilot/hooks/neogo-artifacts.json`
(the user-level hooks directory of the CLI reference), sets `"version": 1` there (the
reference: a bad `version` rejects the whole file) and copies this adapter to its own
install-dir, `~/.copilot/neogo-artifacts/artifacts.mjs`. Entries have `timeoutSec: 10`
(above the 3 s policy cap), no `cwd` (the CLI's default) and no matcher: the hook filters
`toolName` itself.

- `sessionStart`, `subagentStart`, `subagentStop`, `sessionEnd`: `exec node "<copy>" <event>`
  (`exec`, so the hook's parent is the CLI: the recorded harness PID).
- `preToolUse`: `node "<copy>" preToolUse || true`: a crash of `node` must not deny.

`COPILOT_HOME` (which moves the user hooks directory) is not followed: the target is
`~/.copilot/hooks/`. Reinstalling changes no byte; `--uninstall-artifacts` removes our
entries and the whole install-dir (the user's entries, other hook files and `version` stay);
`--uninstall-lookup` keeps them. Tests: `node --test hooks/copilot/registration.test.mjs`
(real installer, fake HOME and project).

## Not observed in a real Copilot session yet (T15)

- that the `bash` field runs under a shell whose `exec` makes the CLI the hook's parent;
- that entries with the extra keys `neogo` and `BEGIN/END neogo-copilot-artifacts` are accepted;
- that empty stdout with exit 0 allows the call, and that the top-level deny is honoured;
- the `toolArgs` type in shell hooks (reference: `unknown`; tutorial: JSON string);
- whether `subagentStart` carries `agentId`: the reference lists it only on
  `subagentStop`. Without it the granularity is per session; and without a per-agent tag
  (no env, no rewrite) `agent-end` stops nothing, the launcher stops the session's
  processes;
- the reference says the CLI also reads `.claude/settings.json` hooks of the repository:
  a repo with its own Claude artifacts hook would fire twice.

Sources: https://docs.github.com/en/copilot/reference/hooks-configuration,
https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-hooks-reference,
https://docs.github.com/en/copilot/tutorials/copilot-cli-hooks.

Tests: `node --test hooks/copilot/artifacts.test.mjs` (`NEOGO_TEST_CORE=<path>` runs them
against another core build).
