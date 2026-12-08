# Adapter Qwen — Maestro lookup

- **Mode:** `hook-capable` **by evidenced registration** of the SubAgent at `.qwen/agents/{slug}.md`. Target: `repo:.qwen/agents/maestro.md` (scope `repo`; declared only).
- **Surface:** evidenced agent registration in the project. **There is no proven agent-choice hook** (nor a proven pre-tool hook) for Qwen Code; **no parity is claimed** with `PreToolUse` or `tool.execute.before`. No deterministic runtime enforcement is claimed.
- **Fail-closed:** a failed or missing lookup = no delegation, **by RULE**, at the declared interception point (loading of the agent file in the project); no fallback to the model's memory and no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/qwen`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/qwen/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Status:** local model only. The real `.qwen/` path was not written; no global sync ran in the real repository.

Read-only local validation: run this directory's verifier with `uvx python adapters/qwen/verify.py`, no arguments. It compares the block bytes with the template, checks the target and mode in the declarative table, checks that the surface is described honestly and the pointers, and fails with exit 3 and an explicit fix on drift; it writes nothing.

## Artifact lifecycle (`artifacts.mjs`)

A second registration of this adapter, independent of the lookup and always in user scope
(the core it calls lives in `$HOME/bin`): `artifacts.registration.block` (marker
`neogo-qwen-artifacts`, every group `"neogo": "artifacts"`, the markers on the first group)
is merged into `artifacts.target` = `~/.qwen/settings.json`; `artifacts.resource` copies
`artifacts.mjs` to its own `artifacts.install-dir` = `~/.qwen/neogo-artifacts`. Every install
run writes it, also `--scope project`. `--uninstall-artifacts` removes only its groups and the
whole `~/.qwen/neogo-artifacts`; `--uninstall-lookup` leaves them; the user's entries stay.

`artifacts.mjs` translates each Qwen Code hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`). It holds no policy, never returns a changed tool input and
injects no env (the hooks page documents no env file): the shell's `TMPDIR` and
`NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).
Source: https://qwenlm.github.io/qwen-code-docs/en/users/features/hooks/ (read 2026-12-03)
and the installed `@qwen-code/qwen-code` 0.15.2 `cli.js`.

| Qwen Code event (registered) | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `clear`; `compact` skipped) | `session-begin --harness-pid <hook's parent>` (skipped under the launcher) + detached `reap` |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` with `agent_id` |
| `PreToolUse`, matcher `^run_shell_command$`, timeout `10000` (10 s) | `policy --id <session>[/<agent_id>] --cwd <cwd>` (3 s cap); exit 5 becomes `hookSpecificOutput.permissionDecision: "deny"` |
| `SessionEnd` | detached `session-end` (outside the launcher) + `reap`; returns at once |

Command of every entry: `exec node "<home>/.qwen/neogo-artifacts/artifacts.mjs"` (absolute,
so it runs from any project). The command-hook `timeout` unit differs by version: 0.15.x
passes it to `setTimeout` as milliseconds (the schema says seconds, the executor does not
convert); current upstream reads seconds, but a value of 1000 or more still as milliseconds
(`docs/users/features/hooks.md`, "Command hook timeouts used to be written in milliseconds").
`10000` is therefore 10 s in both; a plain `10` would be 10 ms on 0.15.x and kill the hook
before its deny (fail open). Entries without one use the default (60 s). The payload carries the runtime tool id (`run_shell_command`); `Bash` is only a
matcher alias, so a `Bash` tool name is ignored. `--cwd` is the event's `cwd` when it is an
absolute string, else the hook's own cwd. Fail open (one stderr line, exit 0, no decision):
core missing or failing (rc 1/2/4), `policy` past 3 s (killed), HOME unset/empty/relative,
payload not a JSON object, argument too big to exec (E2BIG).

Checked in 0.15.2: the hook loader keeps a group with extra keys (`neogo`, the markers) as
long as `hooks` is an array of valid hooks, and `PreToolUseHookOutput.isDenied()` reads
`hookSpecificOutput.permissionDecision`. `agent_id` is not in the `PreToolUse` payload of
0.15.2, so a subagent's shell call is checked as the session (coarser, not unsafe).

Not observed in a real Qwen Code session yet (T15): that command hooks run through a shell,
so `exec node` makes Qwen Code the hook's parent (the harness PID); the time `SessionEnd`
gets and whether it is awaited; that the deny is honoured end to end; the `monitor` tool
(not covered).

Tests: `node --test adapters/qwen/artifacts.test.mjs adapters/qwen/registration.test.mjs`
(the latter installs into a fake HOME and project).
