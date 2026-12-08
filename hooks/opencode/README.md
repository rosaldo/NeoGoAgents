# Adapter OpenCode V2 — lookup do Maestro (C.1)

Registra dois hooks V2 no OpenCode:

- `ctx.tool.hook("execute.before", ...)` no tool `subagent`: resolve o agente
  pelo nome exato que o OpenCode passa (`input.agent`). Built-in do OpenCode
  (`harness.json`: `general`, `explore`) segue sem consultar o índice; qualquer
  outro nome executa `uvx python <cli> --name <agent>` (argv fixo, sem shell,
  `UV_OFFLINE=1`) e só segue se o CLI devolver exatamente esse agente; o stdout
  observado é anexado a `event.input.prompt`. Nome fora do índice = erro = bloqueio.
  Fontes (anomalyco/opencode `v2.3.2`, OpenCode instalado 2.3.2):
  `packages/core/src/tool/plugin/subagent.ts` (tool `subagent`, campo `agent`
  obrigatório) e `services/site/src/docs/content/agents.mdx` (built-ins: `build`
  e `plan` são `primary`; `general` e `explore` são `subagent`).
- `ctx.session.hook("context", ...)`: injeta **somente** os bytes de
  `integrations/maestro-agent-lookup.rule.md`. Nunca injeta índice, slugs, nomes,
  descrições ou ferramentas.

## Fail closed

Qualquer falha — `uvx` ausente, exit code ≠ 0, stdout não-JSON, formato
inesperado, match diferente do agente pedido, `agent` ausente, `harness.json`
inválido ou timeout de 10 s — lança erro e bloqueia a delegação. Não há fallback para memória do
modelo, nem sugestão inventada. `matches: []` é tratado como "zero delegação"
(conforme §6 da arquitetura), embora o CLI retorne código 0.

## Arquivos

| Arquivo | Papel |
|---|---|
| `index.mjs` | Entrypoint V2 (`id` + `setup`); efeitos colaterais (spawn, leitura da regra, registro dos hooks) |
| `intercept.mjs` | Orquestração do `execute.before` com runner injetado |
| `decide.mjs` | Funções puras: detecção de intenção, extração da consulta, argv, validação do resultado, composição do prompt, injeção da regra |
| `decide.test.mjs` | Testes com runner falso, sem carregar o plugin no OpenCode |
| `registration.block` | Bloco marcado que o instalador do repo registra no alvo da tool/escopo selecionada |
| `target` | Caminho do alvo relativo a `$HOME` |

Nenhuma lista de agentes, slug, descrição ou ferramenta é duplicada neste
adapter: tudo vem do CLI e do índice em disco.

## Registro (metadados apenas; instalação NÃO executada)

`target`: `.config/opencode/plugin/neogo-maestro-lookup.js`. OpenCode v2.3.2 loads from
`plugin/` only `.js`/`.ts` files (`PluginSourceDirectory.discover`): a `.mjs` target is
installed but never loaded. The companions stay `.mjs`, so they are never loaded as plugins.
Reinstalling removes the old `neogo-maestro-lookup.mjs` only when it holds this block's
marker; a same-name file without it is left alone.

`registration.block`: marcadores `// <!-- BEGIN neogo-opencode-maestro-lookup -->`
e `// <!-- END neogo-opencode-maestro-lookup -->` envolvendo a importação relativa
de `neogo-maestro-lookup-index.mjs`, recurso copiado para
`~/.config/opencode/plugin/` pelo instalador (declarado em `hooks/opencode/resource`).
O diretório `~/.config/opencode/plugin/` é descoberto automaticamente pelo
OpenCode; o código permanece no repo como fonte única, sem caminho absoluto e
sem depender do diretório de trabalho.

## Validação sem harness

```bash
cd NeoGoAgents
node --test hooks/opencode/decide.test.mjs hooks/opencode/registration.test.mjs
# instalador do repo em modo DRY-RUN: nenhuma escrita
```

O plugin não foi carregado em OpenCode real nesta task; o teste cobre decisão
pura, reescrita do prompt, falha forçada, e context sem dados do índice.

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
