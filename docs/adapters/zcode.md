# Adapter ZCode — Maestro lookup

- **Mode:** `hook-capable` **by evidenced registration** of the SubAgent at `.zcode/agents/{slug}.md` (the ZCode row of the destination table in `docs/adapters/index.md`; main installer). Target: `repo:.zcode/agents/maestro.md` (scope `repo`; declared only).
- **Surface:** evidenced agent registration in the project. **There is no proven agent-choice hook** (nor a proven pre-tool hook) for ZCode; **no parity is claimed** with `PreToolUse` or `tool.execute.before`. No deterministic runtime enforcement is claimed. A registration is not agent-choice interception: classification (a) of risk E.13.
- **Fail-closed:** a failed or missing lookup = no delegation, **by RULE**, at the declared interception point (loading of the agent file in the project); no fallback to the model's memory and no invented suggestion. No deterministic enforcement is claimed at that point.
- **Target model:** `registration.block` is the whole document the generic installer splices into the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/zcode`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/zcode/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Preservation:** the generic installer splices only the block; every pre-existing line of `.zcode/agents/maestro.md` outside the block stays byte for byte. Re-sync is byte-identical.
- **Status:** local model only. The real `.zcode/` path was not written; no global sync ran in the real repository.

Read-only local validation: `uvx python adapters/zcode/verify.py` (no arguments). It compares the block bytes with the template, checks target, mode and the declarative table, internal/external duplication, pointers and a second copy of the rule; it fails with exit 3 and an explicit fix on drift; it writes nothing.

## Artifact lifecycle (`artifacts.mjs`)

`artifacts.mjs` turns each ZCode hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (ZCode documents none): the shell's
`TMPDIR` and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).

| ZCode event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `fork`, `clear`; `compact` is skipped) | `session-begin --harness-pid <ZCode PID>` (skipped under the launcher, which owns the session) + detached `reap --json` |
| `PreToolUse` on `Bash` | `policy --id <session> --cwd <cwd>` (capped at 3 s); exit 5 becomes `permissionDecision: "deny"` with the core's reason |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `session_id`. If the
core is missing, fails (exit 1/2/4), runs past 3 s (killed), or the HOME is unset, empty
or relative (never resolved against the cwd), the payload is not a JSON object or an
argument is too big to exec, the hook writes one stderr line and exits 0: it never
blocks ZCode. A `cwd` that is not an absolute string is never sent to the core (the
hook's own cwd goes instead).

### What ZCode does not have

ZCode supports exactly seven hook events: `SessionStart`, `UserPromptSubmit`,
`PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`, `Stop`.

- **No session end.** `Stop` ends a turn, not the session, so it is not used. A
  finished session is reaped at the next `SessionStart` (the detached `reap`), by the
  launcher, and by the core's liveness check of the recorded harness PID.
- **No subagent events.** ZCode has an `Agent`/`Task` tool but no start/stop hook for
  it: the granularity is the session (no `agent-begin`/`agent-end`).

### Registration

`artifacts.registration.block` (marker `neogo-zcode-artifacts`) is merged
by the installer into `artifacts.target`, the user config
`~/.zcode/cli/config.json` (the artifacts registration is always user scope; the project
`.zcode/config.json` would also need `zcode hooks trust grant`). The copy
(`artifacts.resource`) lands in its own `artifacts.install-dir`,
`~/.zcode/neogo-artifacts`. Two `process` hooks (argv, no shell, so ZCode is the hook's
parent) under the `hooks.events` container, with the sibling flag `hooks.enabled: true`
(ZCode runs no hook without it). If the user already set `hooks.enabled: false`, the
installer keeps it `false`, still registers the hooks, and warns on stderr that they stay
inactive until the user sets it to `true`; the uninstall never touches that value:

```json
{
  "hooks": {
    "enabled": true,
    "events": {
      "SessionStart": [{ "hooks": [{ "type": "process", "neogo": "artifacts", "command": "node", "args": ["<install-dir>/artifacts.mjs"], "timeoutMs": 10000 }] }],
      "PreToolUse": [{ "matcher": "Bash", "hooks": [{ "type": "process", "neogo": "artifacts", "command": "node", "args": ["<install-dir>/artifacts.mjs"], "timeoutMs": 10000 }] }]
    }
  }
}
```

ZCode validates `hooks`, `hooks.events` and every matcher group with `.strict()`
(`apps/zcode-cli/packages/adapters/src/config/schema.ts`), while a hook object is
`.passthrough()`: so the ownership key `neogo` and the BEGIN/END markers sit on the hook
object, never on the group. Reinstalling changes no byte; `--uninstall-artifacts` removes
only these hooks and the whole install-dir (the `enabled` flag stays);
`--uninstall-lookup` keeps them. The user's settings and hooks are kept.

No `onError: "deny"`: a failing hook must let the call through (fail open). An empty
`SessionStart` matcher matches every source; the hook itself skips `compact`.

Sources: `zai-org/ZCode` `docs/hooks-runtime-contract.md` (events, config files,
stdin fields, matcher, exit codes, `onError`),
`apps/zcode-cli/docs/usage/09-hooks.md`,
`apps/zcode-cli/packages/core/src/hooks/configured-runner-input.ts` (snake_case
`session_id`, `tool_name`, `tool_input`),
`apps/zcode-cli/packages/core/src/runtime/methods/hooks.ts` (SessionStart sources),
`apps/zcode-cli/packages/contracts/src/tools/bash.ts` (`command` is a string).

Not observed in a real ZCode session yet (T15): that the `process` hook's parent is
the long-lived ZCode process (the recorded harness PID), that the hook inherits
`NEOGO_ART_ID` from a launched ZCode, that the detached `reap` survives the hook runner,
and that the deny is honoured. Tests: `node --test adapters/zcode/artifacts.test.mjs adapters/zcode/artifacts.registration.test.mjs`.
