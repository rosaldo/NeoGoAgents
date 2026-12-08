# Adapter Vibe — Maestro lookup

- **Mode:** `instruction-driven`. Target: `repo:.vibe/prompts/maestro.md` (scope `repo`).
- **Surface:** project prompt convention in `.vibe/prompts/maestro.md`. No runtime hook or registration found for Vibe; **no enforcement parity is claimed** and no deterministic runtime enforcement is claimed.
- **Fail-closed:** a missing or failed lookup blocks the delegation **by RULE, not by hook**; no fallback to the model's memory, no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer splices into the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/vibe`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/vibe/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Preservation (specific risk E.12):** the generic installer splices by markers, never rewrites the whole file. Every pre-existing line of `.vibe/prompts/maestro.md` outside the block stays preserved byte for byte; the sync inserts the block when missing and replaces only the block when present. Re-sync is byte-identical.
- **Limitation:** fail-closed rule by convention, with no deterministic runtime interception; drift of the prompt content is caught by the local gate, not by a hook.
- **Status:** local model only. The real `.vibe/` was not written and no global sync ran in the real repository.

Read-only local validation of the model: `uvx python adapters/vibe/verify.py` (no arguments). It compares the block bytes with the template, checks target, mode and the declarative table, internal/external duplication, pointers and a second copy of the rule; it fails with exit 3 and an explicit fix on drift; it writes nothing.

## Artifact lifecycle (`artifacts.mjs`)

`artifacts.mjs` translates each Vibe hook event (JSON on stdin) into one `neogo-artifacts`
call (`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (Vibe documents none): the shell's `TMPDIR`
and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).
Source: https://docs.mistral.ai/vibe/code/cli/hooks and the built-in `vibe` skill of
`mistralai/mistral-vibe` (payload, qualified tool names, subagents), read 2026-12-03.

| Vibe event | Call |
|---|---|
| `session_start` (`startup`, `resume`, `clear`, `fork`; main sessions only) | `session-begin --harness-pid <hook's parent>` (skipped under the launcher) + detached `reap` |
| `pre_tool` on `agents.spawn` | `agent-begin --agent <tool_input.name>` (the child's path segment) |
| `pre_tool` on `file_system.bash` / `process_start` | `policy --id <session>`; exit 5 becomes `{"decision":"deny","reason":…}` |
| `session_end` (`exit`, `clear`, `other`; Vibe waits 2 s at most on quit) | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` under the launcher, else `parent_session_id` (set inside a
subagent, whose `session_id` is its own), else `session_id`. A core that is missing or
fails, a `policy` past 3 s (killed; only the decision is capped), a HOME that is unset,
empty or relative, a payload that is not a JSON object and an argument too big to exec
all end in one stderr line and exit 0 with empty stdout: Vibe passes the call through.

No subagent end event exists (a child stays idle until its session ends; `post_agent`
fires after every turn, not at the end), so the child's entry is closed by
`session-end`, or by the next `reap` (next `session_start`, the launcher, PID liveness)
when Vibe crashes or is killed (`session_end` does not run then). Processes are tagged per
session only (no env per agent).

Registration: `artifacts.registration.block` (marker `neogo-vibe-artifacts`) goes into
`artifacts.target` (`~/.vibe/hooks.toml`: the artifacts registration is always user scope,
whatever the lookup's; the user-level file of the docs) as three `[[hooks]]`
entries (`session_start`, `session_end`, `pre_tool` with
`match = "re:bash|process_start|agents_spawn"`), each `timeout = 10` (above the 3 s policy
cap) and fail-open (`strict` is false by default and set false on `pre_tool`), command
`exec node "<install-dir>/artifacts.mjs"` with an absolute path. The copy
(`artifacts.resource`) lands in its own `artifacts.install-dir` (`~/.vibe/neogo-artifacts`).
`--uninstall-artifacts` removes only this block and that whole directory; `--uninstall-lookup`
keeps them. Test: `node --test adapters/vibe/artifacts.registration.test.mjs` (sandbox HOME and project).

Not observed in a real Vibe session yet (T15): the exact qualified name of
`process_start` in the payload (matched as `*process_start` / `process.start`), that
`exec node` makes the long-lived Vibe process the hook's parent (the recorded harness
PID), that a subagent's `parent_session_id` equals the main `session_start` id (and
what it holds for a grandchild), and that the deny is honoured. A `cwd` that is not an
absolute string is never sent to the core (the hook's own cwd goes instead).
