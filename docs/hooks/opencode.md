# Adapter OpenCode V2 — Maestro lookup (C.1)

Registers two V2 hooks in OpenCode:

- `ctx.tool.hook("execute.before", ...)` on the `subagent` tool: resolves the agent
  by the exact name OpenCode passes (`input.agent`). An OpenCode built-in
  (`harness.json`: `general`, `explore`) goes on without an index lookup; any
  other name runs `uvx python <cli> --name <agent>` (fixed argv, no shell,
  `UV_OFFLINE=1`) and goes on only if the CLI returns exactly that agent; the
  observed stdout is appended to `event.input.prompt`. A name outside the index = error = block.
  Sources (anomalyco/opencode `v2.3.2`, installed OpenCode 2.3.2):
  `packages/core/src/tool/plugin/subagent.ts` (`subagent` tool, required `agent`
  field) and `services/site/src/docs/content/agents.mdx` (built-ins: `build`
  and `plan` are `primary`; `general` and `explore` are `subagent`).
- `ctx.session.hook("context", ...)`: injects **only** the bytes of
  `adapters/maestro-agent-lookup.rule.md`. It never injects the index, slugs, names,
  descriptions or tools.

## Fail closed

Any failure — missing `uvx`, exit code ≠ 0, non-JSON stdout, an unexpected
shape, a match other than the requested agent, a missing `agent`, an invalid
`harness.json` or a 10 s timeout — throws and blocks the delegation. There is no
fallback to the model's memory and no invented suggestion. `matches: []` is
treated as "zero delegation" (per §6 of the architecture), although the CLI
returns code 0.

## Files

| File | Role |
|---|---|
| `index.mjs` | V2 entrypoint (`id` + `setup`); side effects (spawn, reading the rule, registering the hooks) |
| `intercept.mjs` | Orchestration of `execute.before` with an injected runner |
| `decide.mjs` | Pure functions: intent detection, query extraction, argv, result validation, prompt composition, rule injection |
| `decide.test.mjs` | Tests with a fake runner, without loading the plugin in OpenCode |
| `registration.block` | Marked block the repository installer registers in the target of the selected tool/scope |
| `target` | Target path relative to `$HOME` |

No agent list, slug, description or tool is duplicated in this adapter:
everything comes from the CLI and the index on disk.

## Registration (metadata only; install NOT run)

`target`: `.config/opencode/plugin/neogo-maestro-lookup.js`. OpenCode v2.3.2 loads from
`plugin/` only `.js`/`.ts` files (`PluginSourceDirectory.discover`): a `.mjs` target is
installed but never loaded. The companions stay `.mjs`, so they are never loaded as plugins.
Reinstalling removes the old `neogo-maestro-lookup.mjs` only when it holds this block's
marker; a same-name file without it is left alone.

`registration.block`: markers `// <!-- BEGIN neogo-opencode-maestro-lookup -->`
and `// <!-- END neogo-opencode-maestro-lookup -->` around the relative import
of `neogo-maestro-lookup-index.mjs`, a resource the installer copies to
`~/.config/opencode/plugin/` (declared in `hooks/opencode/resource`).
OpenCode discovers the `~/.config/opencode/plugin/` directory automatically;
the code stays in the repository as the single source, with no absolute path
and no dependency on the working directory.

## Validation without a harness

```bash
cd NeoGoAgents
node --test hooks/opencode/decide.test.mjs hooks/opencode/registration.test.mjs
# repository installer in DRY-RUN mode: no writes
```

The plugin was not loaded in a real OpenCode in this task; the test covers the
pure decision, the prompt rewrite, a forced failure, and a context with no index data.

## Artifact management (`artifacts.mjs`)

A plugin of its own, separate from the lookup plugin: `artifacts.registration.block`
(markers `neogo-opencode-artifacts`) goes to `artifacts.target`
(`~/.config/opencode/plugin/neogo-artifacts.js`: OpenCode v2.3.2 loads from `plugin/` only
`.js`/`.ts` files) and loads the companion `neogo-artifacts-core.mjs` (`artifacts.resource`;
`.mjs`, so OpenCode never loads it as a plugin). `install.sh --uninstall-artifacts`
removes only these two files; `--uninstall-lookup` leaves them. It has no policy of
its own: it only calls the core CLI at `$HOME/bin/neogo-artifacts` (absolute, never
`PATH`; installed by `install.sh`). A HOME unset, empty or relative means one stderr line and
no management. Event shapes verified in the OpenCode v2.3.2 binary.

| Hook | Core call |
|---|---|
| `setup(ctx)` | detached `reap --json` (never awaited), `session-begin --session oc<pid>-<ms> --harness-pid <pid>`, `env --session …` |
| `shell.create.before` | adds the exports to `event.env` (TMPDIR = session scratch, caches, `NEOGO_ART_ID`); the command is never changed |
| `tool.execute.before`, tool `shell` | `policy --id <session> --cwd <workdir>` with the command on stdin; exit 5 = throw (deny) |
| `tool.execute.before`, tool `subagent` | `agent-begin --session … --agent oc-<call id>` |
| `tool.execute.after` | not used: in v2.3.2 the `subagent` tool returns at launch, so an `agent-end` there would end a live subagent |
| cleanup returned by `setup` | `session-end --session …`, then `reap --json`, in one detached process (not awaited, no time limit, so the 5 s KILL wait runs in full) |

Started by `neogo-artifacts exec` (the `$HOME/bin/opencode` wrapper), `NEOGO_ART_ID`
is already set: the plugin reuses that session, adds no env and returns no cleanup
(the launcher owns the session). Fail-open everywhere: only the decision (`policy`) has a timeout, 3 s (the child is
killed, exit 124); the other calls run uncapped and the reap and cleanup run detached. Setup never rejects: a missing core, an
error or unreadable output means one stderr line, no hooks, and OpenCode
runs unmanaged (same as the launcher); a session already opened is ended. A policy
error or timeout (anything but exit 5) allows the command with one stderr line.
A malformed event (a `workdir` that is not a string, a subagent call without a string
id) gives one stderr line and calls nothing: never a throw, so never a block. Relative
`workdir` values reach the core resolved to an absolute path.
`env` values are read in both bash `%q` forms (`\`-escaped and `$'…'`, which bash
prints for non-ASCII paths under `LANG=C`).

Known limits (to prove in a real session, T15):
- `shell.create.before` carries no `sessionID`: processes are tagged per plugin
  session, never per subagent.
- A subagent entry stays active until the session ends (setup cleanup, or the
  liveness reap after a crash): no hook observed marks the end of a background subagent.
- Whether the `setup` cleanup runs on every OpenCode exit (signal, crash) is not
  observed; a missed cleanup is caught by the next entry reap (dead harness PID).
- One plugin process = one session, even when OpenCode serves several sessions.
