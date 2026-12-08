# Adapter OpenClaw — lookup do Maestro

- **Modo:** `hook-capable` **por REGISTRO EVIDENCIADO** do workspace de agente em `~/.openclaw/neogoagents/maestro/AGENTS.md` (escopo `user`; alvo somente declarado). Evidência: `integrations/README.md:45` e `install[.]sh:1541` (grafia com `[.]` para o gate não ler a referência como ponteiro de CLI).
- **Superfície:** registro de workspace (`AGENTS.md`/`SOUL.md`/`IDENTITY.md`). O **ALVO É instruction-driven**: a regra vive no `AGENTS.md` e depende de o agente segui-la. **NÃO há pre-tool comprovado**; **NÃO se afirma paridade** com `PreToolUse` (Claude Code) nem com `tool.execute.before` (OpenCode). Registro evidenciado não é hook de escolha; nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup = sem delegação **por REGRA, não por hook nem por enforcement determinístico**; sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento que o instalador genérico mescla no alvo, com par externo `neogo-openclaw-maestro-lookup` na primeira e na última linha e um único bloco `neogo-agent-lookup-rule` byte idêntico a `integrations/maestro-agent-lookup.rule.md`. Sem slugs, descrições, ferramentas, lista de agentes ou índice duplicados. Conteúdo pré-existente fora do bloco é preservado byte a byte na sincronização; re-sync é byte-idêntico.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`~/.openclaw/neogo-maestro-lookup`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia. Nenhum outro script é ponteiro de lookup neste adapter.
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores na primeira/última linha), ambos em `integrations/openclaw/`. Nenhum staging em `hooks/`; nenhum ID, caminho de CLI ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Verificação local somente leitura: `ulimit -v 2097152; uvx python integrations/openclaw/verify.py` (sem argumentos). Falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.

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

Tests: `node --test integrations/openclaw/artifacts.test.mjs` (simulated api, real core in a
fake HOME/root, recording fake core) and `node --test
integrations/openclaw/artifacts.registration.test.mjs` (installs into a fake HOME).
