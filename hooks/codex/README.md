# Adapter Codex — lookup do Maestro

## Superfície

`[[hooks.PreToolUse]]` com `matcher = "^spawn_agent$"` em `~/.codex/config.toml`,
handler `type = "command"` que roda `node "<install-dir>/hook.mjs"`. O Codex fala o
mesmo protocolo `PreToolUse` do Claude Code, então o núcleo é o mesmo
(`hooks/claude/hook.mjs`, `intercept.mjs`, `decide.mjs`); os fatos do Codex vêm
de `harness.json` deste adapter:

- agente pedido = `tool_input.agent_type` (ausente ou vazio = `default`);
- built-ins liberados sem consulta ao índice: `default`, `explorer`, `worker`;
- agente do índice (slug ou `name:` exato) = segue com `additionalContext` (stdout
  verbatim do CLI); fora do índice = `permissionDecision: "deny"`.

Fontes (openai/codex `rust-v0.170.0`, Codex CLI instalado 0.170.0):
`codex-rs/core/src/agent/role.rs` (papéis embutidos `default`, `explorer`,
`worker`; `awaiter` comentado), `codex-rs/core/src/tools/handlers/multi_agents/spawn.rs`
(`agent_type`, aparado; vazio = nenhum), `codex-rs/core/src/tools/hook_names.rs`
(nome `spawn_agent` no hook, alias `Agent`) e https://learn.chatgpt.com/docs/hooks
(`allow` só com `updatedInput`, por isso o allow do Codex emite só o contexto;
`deny` via `permissionDecision`; handlers `prompt` são "parsed but skipped").

O registro anterior (`[[hooks.SessionStart]]` com `prompt = ...`) nunca rodou:
pela doc oficial, handlers `prompt` são ignorados.

## Fail-closed

A doc oficial (https://learn.chatgpt.com/docs/hooks) diz: "You can also use exit
code `2` and write the blocking reason to `stderr`", e o exemplo de `command` usa
sintaxe de shell. O comando registrado é
`out=$(node "<install-dir>/hook.mjs") && [ -n "$out" ] && res=$(printf "%s" "$out" | node -e '<valida>') && [ "$res" = "$out" ] && printf "%s\n" "$out" || { echo ... >&2; exit 2; }`.
Um segundo `node`, que não é o hook, faz o parse da saída e só a repassa se ela for
uma das decisões que o hook emite no Codex: `{}` (built-in), ou `hookSpecificOutput`
de `PreToolUse` com `permissionDecision = "deny"` ou só com `additionalContext`
(texto). Se o `node` não iniciar, quebrar, sair vazio, com algo que não é JSON
(ex.: `{lixo}`) ou com outro JSON, o Codex recebe exit 2 e bloqueia. O hook só emite campos
documentados (a doc avisa que campo não suportado marca a execução como falha e
deixa a chamada seguir).

## Instalação

`./scripts/install.sh --tool codex` copia `resource` para `install-dir`
(`~/.codex/neogo-maestro-lookup/`, com `VERSION`) e registra o bloco com o
caminho da cópia. Nenhuma referência ao repositório é instalada.
`--uninstall-lookup` remove o bloco e a cópia.

## Arquivos

| Arquivo | Papel |
|---|---|
| `target` | `.codex/config.toml` |
| `registration.block` | Bloco TOML marcado; `@NEOGO_INSTALL_DIR@` vira o diretório instalado |
| `harness.json` | Dado do Codex: campo do agente, padrão, built-ins, fontes |
| `install-dir` | Diretório da cópia instalada, relativo a `$HOME` |
| `resource` | O que a cópia leva (origem no repo → nome instalado) |
| `config.example.toml` | Exemplo do arquivo resultante; documento, não instalação |
