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
  `templates/maestro-agent-lookup.rule.md`. Nunca injeta índice, slugs, nomes,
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
