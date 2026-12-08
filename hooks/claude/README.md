# Adapter Claude Code — lookup do Maestro (C.2)

Superfície: `PreToolUse` em `~/.claude/settings.json`. O matcher seleciona as
ferramentas de delegação do harness (hoje escrito como `Agent|Task`) e executa
um único comando fixo: `out=$(node "<install-dir>/hook.mjs") && [ -n "$out" ] && res=$(printf "%s" "$out" | node -e '<valida>') && [ "$res" = "$out" ] && printf "%s\n" "$out" || { echo ... >&2; exit 2; }`,
a cópia instalada. Pela doc oficial do Claude Code, exit 2 de um hook `PreToolUse`
bloqueia a chamada e qualquer outro código diferente de zero é erro não
bloqueante. Por isso um segundo `node`, que não é o hook, faz o parse da saída e
só a repassa se ela for JSON com `hookSpecificOutput.hookEventName = "PreToolUse"`
e `permissionDecision` `allow` ou `deny`. A falha do `node` (não iniciou, quebrou),
a saída vazia, a saída que não é JSON (ex.: `{lixo}`) e o JSON sem essa decisão
viram exit 2. O adapter lê o
payload do hook em stdin e devolve em stdout exatamente uma linha JSON:

- **allow (índice)**: `hookSpecificOutput.permissionDecision = "allow"` e
  `additionalContext` = stdout **verbatim** de `uvx python scripts/agent-lookup.py
  --name <subagent_type>` (argv fixes, `shell: false`, `UV_OFFLINE=1`, sem escrita,
  sem rede, sem shell dentro do adapter). O CLI casa o valor com o `slug` **ou** com
  o `name:` do frontmatter (só caixa e espaços nas pontas são normalizados) e
  devolve exatamente esse agente; o hook confere que é o agente pedido.
- **allow (built-in)**: lista de agentes embutidos do harness, fora do índice.
  É **dado do adapter**, não código: `harness.json` (instalado junto com o hook)
  traz o campo do `tool_input` que nomeia o agente, o agente padrão, a lista e as
  fontes oficiais. Claude Code (decisão do dono, 2026-12-01): `general-purpose`,
  `Explore`, `Plan`, `web-fetch`, `claude-code-guide` — comparação exata, sem
  consulta ao índice e sem `additionalContext`. `subagent_type` ausente ou vazio
  = `general-purpose`. `harness.json` ilegível ou inválido = deny.
- **deny**: `permissionDecision = "deny"` com `permissionDecisionReason`
  explícito e **sem** `additionalContext`. Nenhuma delegação acontece.

O comando configurado é lançado pelo próprio harness (superfície obrigatória do
Claude Code); ele contém apenas `node` + caminho absoluto, sem metacaracteres de
shell. O agente vem **só** de `tool_input.subagent_type`; o prompt nunca escolhe
agente. Nome fora do índice (CLI com exit 2) = deny. Nenhum slug, nome,
descrição ou ferramenta de agente do índice é duplicado aqui: tudo vem do CLI e
do índice `agents/agents.index.json`. A regra portátil em
`integrations/maestro-agent-lookup.rule.md` continua sendo a única fonte de
comportamento; ela é sincronizada pelo instalador do repo, não reescrita neste adapter.

## Fail closed

Qualquer falha — stdin não-JSON, payload sem `PreToolUse`, sem `tool_name`,
`subagent_type` que não é texto, nome fora do índice, `uvx` ausente, exit code ≠ 0,
timeout de 10 s, stdout não-JSON, formato inesperado, match diferente de 1 ou de
outro agente — vira deny com motivo explícito. Não há
fallback para memória do modelo, sugestão inventada ou delegação parcial.

Códigos de saída do entrypoint: `0` = decisão estruturada emitida (allow **ou**
deny — o deny é honrado pelo campo `permissionDecision`); `1` = falha de E/S ao
gravar o stdout, com deny impresso quando possível. A decisão é sempre
máquina-legível; detalhes de erro não vazam stack trace.

## Arquivos

| Arquivo | Papel |
|---|---|
| `hook.mjs` | Entrypoint executável: spawn de `uvx` com argv fixes, sem shell |
| `intercept.mjs` | Orquestração injetável + leitura/escrita de streams (stdin/stdout) |
| `decide.mjs` | Funções puras: perfil do harness, agente pedido, argv, validação, allow/deny |
| `harness.json` | Dado do harness: campo do agente, agente padrão, built-ins e fontes |
| `decide.test.mjs` | Testes com streams falsos, runner falso e uma execução real do CLI |
| `registration.test.mjs` | Contrato de registro do instalador do repo, sem instalar |
| `registration.block` | Fragmento JSON marcado que o instalador do repo registra no alvo |
| `target` | Caminho do alvo relativo a `$HOME` |
| `install-dir` | Diretório da cópia instalada, relativo a `$HOME` |
| `resource` | O que a cópia instalada leva (origem no repo → nome instalado) |

## Instalação autocontida (repositório ≠ versão instalada)

`./scripts/install.sh --tool claude-code` copia o hook e tudo de que ele depende
em tempo de execução (`resource`: `hook.mjs`, `intercept.mjs`, `decide.mjs`,
`harness.json`, o CLI de lookup, o índice e `VERSION`) para o diretório de
`install-dir` (`~/.claude/neogo-maestro-lookup/`). Os specifiers relativos são
reescritos para as cópias irmãs; o índice vai pronto. O bloco gerenciado do
`settings.json` (`registration.block`, com `@NEOGO_INSTALL_DIR@` trocado pelo
diretório instalado) roda só `node "<instalado>/hook.mjs"`. O instalador recusa
qualquer referência ao repositório (caminho absoluto, `<pai>/<repo>` ou caminho
relativo do repo) na cópia e no bloco: mexer, renomear ou apagar o repo não
muda o hook instalado. Para trocar de versão, rode o instalador de novo.

`./scripts/install.sh --tool claude-code --uninstall-lookup` remove o bloco do
`settings.json` e a cópia instalada (com `--dry-run`, só mostra o plano).

`target`: `.claude/settings.json`. O bloco é um **fragmento** de membro de objeto
JSON, com marcadores `"BEGIN neogo-claude-maestro-lookup": ""` e
`,"END neogo-claude-maestro-lookup": ""`; o instalador faz **merge estrutural**.

**Honestidade sobre os matchers:** os nomes `Agent` e `Task` vêm da superfície
declarada na spec e **seguem declarados, não observados em uma sessão real** do
Claude Code. C.4 foi concluído e confirmou o fluxo em stdin/stdout simulado;
matchers reais e o honramento de `permissionDecision: deny` em sessão real
**não foram observados**. A enforceability depende de (a) o harness honrar o
`deny` no `PreToolUse` e (b) o registro estar ativo; nenhuma paridade com outros
harnesses é afirmada aqui.

## Validação sem harness

```bash
cd NeoGoAgents
node --test hooks/claude/decide.test.mjs hooks/claude/registration.test.mjs
printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Reality Checker","prompt":"x"}}' | node hooks/claude/hook.mjs
```

O gate B.4 (executado separadamente) reconhece o adapter quando imprime
`adapter claude: artefatos presentes, ponteiros conferidos`. O instalador do repo
foi executado apenas em DRY-RUN; nenhum arquivo em `$HOME` foi escrito.

## Artifact lifecycle (`artifacts.mjs`)

A separate registration (`artifacts.registration.block`, marker `neogo-claude-artifacts`,
groups owned through `"neogo": "artifacts"`) goes to `~/.claude/settings.json`, always in
user scope, and runs `artifacts.mjs` installed in its own directory
`~/.claude/neogo-artifacts` (`artifacts.install-dir`, `artifacts.resource`), never inside
the lookup copy. `install.sh --uninstall-artifacts` removes these groups and that
directory and keeps the lookup and the user's hooks; `--uninstall-lookup` keeps both.
It holds no policy: each event becomes one call of the core `$HOME/bin/neogo-artifacts`.

| Claude Code event | Core call |
|---|---|
| `SessionStart` (not `compact`) | detached `reap --json`, `session-begin --harness-pid <$PPID>`, `env`; exports go to `CLAUDE_ENV_FILE` with `TMPDIR` = session scratch |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` (its kill grace runs in full) |
| `PreToolUse` on `Bash` | `policy --id <session>[/<agent>] --cwd <cwd>`; exit 5 becomes `permissionDecision: "deny"` with the core's reason |
| `SessionEnd` | detached `session-end` + `reap`; returns at once |

Fail-open everywhere: only `policy` is capped (3 s, then killed). A missing or failing
core, a payload that is not a JSON object, a `session_id`/`agent_id` that is not a
string, a `cwd` that is not an absolute path, an argument too big to exec (E2BIG) or a
HOME that is unset, empty or relative each give one stderr line, exit 1 (non-blocking)
and no decision; the core is never called with a relative path or a non-string value.
The tool input is never rewritten. Not observed in a real Claude Code session yet (T15).
Tests: `node --test hooks/claude/artifacts.test.mjs hooks/claude/artifacts.registration.test.mjs`.
