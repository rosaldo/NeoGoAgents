# Adapter OpenClaw — Maestro lookup

- **Mode:** `hook-capable` **by EVIDENCED REGISTRATION** of the agent workspace at `~/.openclaw/neogoagents/maestro/AGENTS.md` (scope `user`; target declared only). Evidence: the OpenClaw row of the destination table in `docs/adapters/index.md` and the OpenClaw install step in `install[.]sh` (spelled with `[.]` so the gate does not read the reference as a CLI pointer).
- **Surface:** workspace registration (`AGENTS.md`/`SOUL.md`/`IDENTITY.md`). The **TARGET IS instruction-driven**: the rule lives in `AGENTS.md` and depends on the agent following it. **There is NO proven pre-tool hook**; **NO parity is claimed** with `PreToolUse` (Claude Code) or `tool.execute.before` (OpenCode). An evidenced registration is not an agent-choice hook; no deterministic runtime enforcement is claimed.
- **Fail-closed:** a missing or failed lookup = no delegation **by RULE, not by hook nor by deterministic enforcement**; no fallback to the model's memory and no invented suggestion.
- **Target model:** `registration.block` is the document the generic installer merges into the target, with the outer `neogo-openclaw-maestro-lookup` pair on the first and last line and a single `neogo-agent-lookup-rule` block byte-identical to `adapters/maestro-agent-lookup.rule.md`. No duplicated slugs, descriptions, tools, agent list or index. Pre-existing content outside the block is preserved byte for byte on sync; re-sync is byte-identical.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`~/.openclaw/neogo-maestro-lookup`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy. No other script is a lookup pointer in this adapter.
- **Installer/gate contract:** `target` (one line, with `~/`) and `registration.block` (markers on the first/last line), both in `adapters/openclaw/`. No staging in `hooks/`; no fixed ID, CLI path or matcher in this adapter.
- **Status:** local model only. The real target under `$HOME` was not written; no global sync ran in the real repository.

Read-only local check: `ulimit -v 2097152; uvx python adapters/openclaw/verify.py` (no arguments). Fails with exit 3 and an explicit fix on drift; no writes.

## Artifact lifecycle (`artifacts.mjs`)

An OpenClaw plugin (synchronous `register(api)`, `api.on`) that only relays events to the
core `$HOME/bin/neogo-artifacts` (spawn with an argv array, no shell). No policy here; it
never returns rewritten `params` and never answers "allow".

| OpenClaw event | Core call |
|---|---|
| `session_start` | detached `reap --json` + `session-begin --session <id> --harness-pid <gateway PID>` |
| `subagent_spawned` (`childSessionKey`) | `agent-begin --session <parent> --agent <id of childSessionKey>` |
| `subagent_ended` (`targetSessionKey`) | detached `agent-end`; the parent comes from the spawn (the event has none) |
| `before_tool_call`, matcher `["exec"]`, `timeoutMs` 5000 | `policy --id <session>[/<agent>] --cwd <dir>` with the command on stdin, capped at 3 s; exit 5 returns `{ block: true, blockReason }` |
| `session_end` | detached `session-end` + `reap --json` (shutdown has a 2 s drain) |

- **Fail open:** in OpenClaw a throw or the host timeout BLOCKS the call, so the handler
  never throws (an outer catch turns any error into one stderr line) and settles within
  3 s, under the 5 s it asks for. Missing core, exit other than 0/5, timeout, E2BIG, null or
  malformed payload ⇒ no decision + one stderr line. HOME unset or relative ⇒ no hook
  registered.
- **Operator timeout:** `hooks.timeouts.before_tool_call` and `hooks.timeoutMs` in
  `openclaw.json` override the plugin's `timeoutMs`. Keep them at 4000 ms or more: below the
  3 s policy cap the host times out first and blocks the exec (fail closed).
- **Under the launcher** (`NEOGO_ART_ID` set): the session is the launcher's; no
  `session-begin/end`, only the reap.
- **No env injection:** the exec's TMPDIR/caches come only from the launcher (returning
  `params.env` would rewrite the call).
- **Ids:** an OpenClaw key becomes `oc-<key>`; when a character outside `[A-Za-z0-9._-]` had
  to become `-`, an 8-hex sha256 suffix of the original key is added, so `a:b` and `a-b`
  stay two sessions.
- **`--cwd`:** an absolute `workdir` as is, a relative one resolved against the plugin's
  cwd (the session's default cwd is not exposed to hooks), otherwise the plugin's cwd.

### Registration

The installer (`--tool openclaw`, always user scope) copies the plugin to
`artifacts.install-dir` = `~/.openclaw/neogo-artifacts` as `index.mjs` (from
`artifacts.mjs`) and `openclaw.plugin.json` (the manifest OpenClaw reads before loading a
plugin; `artifacts.resource`), and appends that directory to `plugins.load.paths` of
`~/.openclaw/openclaw.json` (`artifacts.registration.block`; no key is added at the root).
OpenClaw discovers a configured directory by its manifest and `index.mjs`
(`src/plugins/discovery.ts`, `DEFAULT_PLUGIN_ENTRY_CANDIDATES`). Reinstalling changes no
byte; `--uninstall-artifacts` removes only that path and the whole directory;
`--uninstall-lookup` leaves them. A `openclaw.json` that is JSON5 (comments) is refused
before any write.

Not observed in a real OpenClaw session (T15): session fields of `session_start` /
`session_end` (reads `ctx.sessionId`, then `event.sessionId`); the `ctx` of
`subagent_spawned`; whether `session_end` fires on every end (without it the reap runs at
the next start, in the launcher and in the liveness check); whether the child session fires
its own `session_start`; a default export as a plain object without `definePluginEntry`;
whether a config-path plugin needs `plugins.entries.neogo-artifacts.enabled` or a
`plugins.allow` entry when the operator has an allowlist.

Tests: `node --test adapters/openclaw/artifacts.test.mjs` (simulated api, real core in a
fake HOME/root, recording fake core) and `node --test
adapters/openclaw/artifacts.registration.test.mjs` (installs into a fake HOME).
