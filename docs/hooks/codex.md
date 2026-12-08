# Adapter Codex — Maestro lookup

## Surface

`[[hooks.PreToolUse]]` with `matcher = "^spawn_agent$"` in `~/.codex/config.toml`,
a `type = "command"` handler that runs `node "<install-dir>/hook.mjs"`. Codex speaks
the same `PreToolUse` protocol as Claude Code, so the core is the same
(`hooks/claude/hook.mjs`, `intercept.mjs`, `decide.mjs`); the Codex facts come
from this adapter's `harness.json`:

- requested agent = `tool_input.agent_type` (missing or empty = `default`);
- built-ins allowed without an index lookup: `default`, `explorer`, `worker`;
- an index agent (exact slug or `name:`) = goes on with `additionalContext` (the
  CLI's verbatim stdout); outside the index = `permissionDecision: "deny"`.

Sources (openai/codex `rust-v0.170.0`, installed Codex CLI 0.170.0):
`codex-rs/core/src/agent/role.rs` (built-in roles `default`, `explorer`,
`worker`; `awaiter` commented out), `codex-rs/core/src/tools/handlers/multi_agents/spawn.rs`
(`agent_type`, trimmed; empty = none), `codex-rs/core/src/tools/hook_names.rs`
(name `spawn_agent` in the hook, alias `Agent`) and https://learn.chatgpt.com/docs/hooks
(`allow` only with `updatedInput`, so the Codex allow emits only the context;
`deny` via `permissionDecision`; `prompt` handlers are "parsed but skipped").

The earlier registration (`[[hooks.SessionStart]]` with `prompt = ...`) never ran:
per the official docs, `prompt` handlers are ignored.

## Fail-closed

The official docs (https://learn.chatgpt.com/docs/hooks) say: "You can also use exit
code `2` and write the blocking reason to `stderr`", and the `command` example uses
shell syntax. The registered command is
`out=$(node "<install-dir>/hook.mjs") && [ -n "$out" ] && res=$(printf "%s" "$out" | node -e '<validate>') && [ "$res" = "$out" ] && printf "%s\n" "$out" || { echo ... >&2; exit 2; }`.
A second `node`, which is not the hook, parses the output and passes it on only when
it is one of the decisions the hook emits in Codex: `{}` (built-in), or a `PreToolUse`
`hookSpecificOutput` with `permissionDecision = "deny"` or with `additionalContext`
(text) only. If `node` does not start, crashes, prints nothing, prints something that
is not JSON (e.g. `{junk}`) or another JSON, Codex gets exit 2 and blocks. The hook
emits only documented fields (the docs warn that an unsupported field marks the run
as failed and lets the call through).

## Installation

`./scripts/install.sh --tool codex` copies `resource` to `install-dir`
(`~/.codex/neogo-maestro-lookup/`, with `VERSION`) and registers the block with the
path of the copy. No reference to the repository is installed.
`--uninstall-lookup` removes the block and the copy.

## Files

| File | Role |
|---|---|
| `target` | `.codex/config.toml` |
| `registration.block` | Marked TOML block; `@NEOGO_INSTALL_DIR@` becomes the installed directory |
| `harness.json` | Codex data: agent field, default, built-ins, sources |
| `install-dir` | Directory of the installed copy, relative to `$HOME` |
| `resource` | What the copy carries (repository source → installed name) |
| `config.example.toml` | Example of the resulting file; documentation, not installation |

## Artifact lifecycle (`artifacts.mjs`)

A separate block (`artifacts.registration.block`, marker `neogo-codex-artifacts`) registers `artifacts.mjs`, installed in its own directory
`~/.codex/neogo-artifacts` (`artifacts.install-dir`, `artifacts.resource`), never inside the lookup copy:
`--uninstall-artifacts` removes this block and that directory and keeps lookup; `--uninstall-lookup` keeps both. It translates each Codex hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (Codex documents none): the shell's
`TMPDIR` and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).

| Codex event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `clear`, `fork`) | `session-begin --harness-pid <Codex PID>` (skipped under the launcher, which owns the session) + detached `reap` |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` (its 5 s kill grace runs whole) with `agent_id` |
| `PreToolUse` on `Bash` | `policy`; exit 5 becomes `permissionDecision: "deny"` with the core's reason |
| `SessionEnd` (timeout 3 s) | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `session_id`
(subagent events carry the parent's). If the core is missing or fails, the hook
writes one stderr line and exits 0: it never blocks Codex. The same holds for a `policy` call past 3 s (killed; only the decision is capped), a HOME that is unset, empty or relative (never resolved against the cwd), a payload that is not a JSON object, an `agent_id` that is not a string, a `command` that is neither a string nor an array of strings, a `cwd` that is not an absolute path, and an argument too big to exec: the core is never called with a relative path or a non-string value. An argv-array `command` reaches the policy shell-quoted.

Not observed in a real Codex session yet (T15): that `exec node` makes Codex the
hook's parent (the recorded harness PID), that a group without `matcher` matches
every subagent, and that the deny is honoured. Without a per-agent tag (no env,
no rewrite), `agent-end` stops nothing in Codex; the launcher stops the session's
processes. Tests: `node --test hooks/codex/artifacts.test.mjs`.
