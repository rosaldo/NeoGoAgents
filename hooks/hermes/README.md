# Hermes artifact lifecycle (`artifacts.py`)

A Hermes plugin module (`register(ctx)` + `ctx.register_hook`, in-process, Python only)
that translates Hermes lifecycle hooks into calls of the installed core
`$HOME/bin/neogo-artifacts`. It holds no policy (the core decides), never returns a
changed tool input (no `modify`/`approve`) and injects no env: the shell's `TMPDIR` and
`NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).

Sources: https://hermes-agent.nousresearch.com/docs/user-guide/features/hooks and the
NousResearch/hermes-agent source (`hermes_cli/plugins.py`, `agent/subagents/spawn.py`,
`agent/subagents/results.py`, `tools/terminal_tool.py`).

| Hermes hook | Call |
|---|---|
| `on_session_start` (new session only; not for a mapped subagent) | `session-begin --harness-pid <Hermes PID>` (skipped under the launcher) + detached `reap` |
| `subagent_start` | `agent-begin --session <parent_session_id> --agent <child_session_id>` |
| `subagent_stop` | detached `agent-end` (its 5 s kill grace runs whole) |
| `pre_tool_call` on `terminal` | `policy --id <session>[/<child>] --cwd <dir>` (capped at 3 s); exit 5 returns `{"action": "block", "message": <reason>}` |
| `on_session_finalize` (CLI quit, `/new`, gateway teardown) | detached `session-end` (outside the launcher) + `reap`; returns `None` |

- Harness PID: `os.getpid()`. Plugin hooks run inside the Hermes process.
- Session: `NEOGO_ART_ID` when the launcher set it, otherwise the hook's `session_id`.
  A subagent's own terminal calls carry the child's `session_id`. The plugin maps it to
  `<parent>/<child>` from `subagent_start`. Both subagent hooks carry `child_session_id`.
  `subagent_stop` does not carry `child_subagent_id`, so the agent key is the child session.
- Subagents: Hermes fires `on_session_start` for the child's own agent too, after
  `subagent_start`. A child already mapped is skipped there, so it stays an agent of its
  parent and never becomes a top-level session that nothing ends.
- `--cwd` is always absolute: the base is `TERMINAL_CWD` when absolute, else Hermes' cwd;
  an absolute `workdir` wins, a relative one is joined to the base, a non-string one is
  ignored. The terminal's recorded per-session cwd (after a `cd`) cannot be seen from a plugin.
- `on_session_end` is not used: Hermes fires it after every turn, not when the session ends.
- Fail open: every callback catches everything and returns `None` with one stderr line,
  never a stack trace. This covers: a missing or failing core (rc 1/2/4), a `policy` call
  past 3 s (killed), an unset, empty or relative HOME (never resolved against the cwd), a
  malformed payload, and an argument too big for exec (E2BIG). How Hermes treats a raise or
  a slow callback depends on its version: upstream main blocks the tool on a raise or past
  `plugins.hook_callback_timeout` (default 30 s); the release checked here (e837856) catches
  a raise, lets the call through and has no timeout. If you set
  `plugins.hook_callback_timeout`, keep it at 4 s or more, above the 3 s policy cap.
- No end event when Hermes dies: the next `on_session_start` reaps, as do the launcher
  and the liveness check (a dead harness PID). In the gateway (a long-lived process) a
  session without `on_session_finalize` lives until the gateway exits.

Not observed in a real Hermes session yet (T15):
- whether `on_session_start` fires for resumed sessions (the docs say new sessions only;
  a resumed session is then unregistered unless the launcher owns it);
- whether a block is honoured for `terminal` calls inside subagents;
- whether the `session_id` kwarg of a child's `pre_tool_call` equals its `child_session_id`.

Registration (`scripts/install.sh --tool hermes`, always user scope): the plugin is copied
to `~/.hermes/plugins/neogo-artifacts/` (`artifacts.install-dir`) as `plugin.yaml` and
`__init__.py` (`artifacts.resource`). The block in `~/.hermes/config.yaml`
(`artifacts.registration.block`) is YAML comments only, so the file stays valid; its line
`# neogo-append plugins.enabled neogo-artifacts` adds `neogo-artifacts` to the
`plugins.enabled` list. `--uninstall-artifacts` removes the block, that list value and the
whole plugin directory, and keeps your other entries and the lookup registration. No
matcher: the plugin filters on `tool_name == "terminal"` itself.

Tests: `uvx python -m unittest hooks/hermes/artifacts_test.py` and
`uvx --with pyyaml python -m unittest hooks/hermes/registration_test.py` (fake HOME).
