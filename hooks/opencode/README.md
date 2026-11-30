# Adapter OpenCode V2 — lookup do Maestro (C.1)

Registra dois hooks V2 no OpenCode:

- `ctx.tool.hook("execute.before", ...)` no tool `subagent`: se o prompt contém
  intenção genérica de escolha/delegação de agente, extrai a consulta e executa
  `uvx python scripts/agent-lookup.py --query <consulta>` com argv fixo, sem
  shell, sem rede (`UV_OFFLINE=1`) e sem escrita. O stdout observado é anexado
  a `event.input.prompt` antes da delegação.
- `ctx.session.hook("context", ...)`: injeta **somente** os bytes de
  `templates/maestro-agent-lookup.rule.md`. Nunca injeta índice, slugs, nomes,
  descrições ou ferramentas.

## Fail closed

Qualquer falha — `uvx` ausente, exit code ≠ 0, stdout não-JSON, formato
inesperado, `matches: []` (sem evidência no índice), prompt ausente ou timeout
de 10 s — lança erro e bloqueia a delegação. Não há fallback para memória do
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

`target`: `.config/opencode/plugin/neogo-maestro-lookup.mjs`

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
