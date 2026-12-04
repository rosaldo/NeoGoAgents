# Antigravity hook — artifact lifecycle (`artifacts.mjs`)

Translates each Antigravity hook event (JSON on stdin) into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns `overwrite` or `permissionOverrides`, and injects no env (Antigravity documents
none): the shell's `TMPDIR` and `NEOGO_ART_ID` come only from the launcher
(`neogo-artifacts exec`).

Source: https://antigravity.google/docs/hooks?tab=cli (checked 2026-12-03). CLI binary: `agy`
(https://antigravity.google/docs/install?tab=cli).

| Antigravity event | Call |
|---|---|
| `SessionStart` | `session-begin --harness-pid <hook's parent>` (skipped under the launcher) + detached `reap` |
| `PreToolUse`, `toolCall.name = run_command` | `policy --id <session> --cwd <event cwd>`, `toolCall.args.CommandLine` on stdin; exit 5 becomes `{"decision":"deny","reason":"<core reason>"}` |
| `PostToolUse`, `PreInvocation`, `PostInvocation`, `Stop` | nothing |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `conversationId`.

- **No session-end event.** `Stop` fires when an execution loop ends, not when the
  conversation ends, so it is not used. The previous sessions are reaped at the next
  `SessionStart`, by the launcher, and by the harness-PID liveness check.
- **No subagent event.** The granularity is the session.

Fail-open: a missing or failing core, `policy` past 3 s (killed; only the decision is capped),
a policy exit other than 0/5, a HOME that is unset, empty or relative (never resolved against
the cwd), a payload that is not a JSON object, a `cwd` that is not an absolute string (the hook's own cwd is used), a non-string `conversationId` and an argument
too big to exec all end with one stderr line and exit 0, with no decision.

## Registration (`integrations/antigravity/artifacts.*`)

Always user scope: the installer (`./scripts/install.sh --tool antigravity`) merges the block
into `~/.gemini/config/hooks.json` (the doc's global level; `.agents/hooks.json` is the
workspace level) and copies this adapter to its own install-dir,
`~/.gemini/neogo-artifacts/antigravity/artifacts.mjs`. The top-level keys of that file are
hook names, each holding event keys, so the block adds one hook named `neogo-artifacts`.
Per the doc (https://antigravity.google/docs/hooks), `SessionStart`, `PreInvocation`,
`PostInvocation` and `Stop` hold a list of handlers directly (each with a required `command`);
tool events such as `PreToolUse` hold `matcher` groups with a `hooks` list:

```json
{
  "neogo-artifacts": {
    "SessionStart": [{ "neogo": "artifacts", "type": "command", "command": "exec node \"<install-dir>/artifacts.mjs\"", "timeout": 10 }],
    "PreToolUse": [{ "neogo": "artifacts", "matcher": "run_command", "hooks": [{ "type": "command", "command": "exec node \"<install-dir>/artifacts.mjs\"", "timeout": 10 }] }]
  }
}
```

`timeout` is in seconds (default 30); it stays above the 3 s policy cap. Reinstalling
changes no byte; `--uninstall-artifacts` removes the `neogo-artifacts` hook and the whole
install-dir and keeps the user's hooks and the lookup skill; `--uninstall-lookup` keeps this
registration. Tests: `hooks/antigravity/registration.test.sh` (real installer, fake HOME).

## Not observed (T15)

No real Antigravity session has run this hook yet. Not confirmed: that the command runs
through a shell so `exec node` makes Antigravity the hook's parent (the recorded harness
PID), what an empty stdout means on allow, whether `deny` is honoured on every surface (a
forum thread says hooks run only in the CLI, while the doc lists all surfaces), how a
non-zero exit, a timeout or invalid JSON is treated, the `matcher` syntax, whether a
`SessionStart` entry with no `matcher` matches, and whether the extra keys (`neogo`, the
`BEGIN`/`END` marker keys) are accepted in a handler or hook group.

Tests: `node --test hooks/antigravity/artifacts.test.mjs`.
