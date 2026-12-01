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

## Limite conhecido

Pela doc, um hook `PreToolUse` que devolve campo não suportado é marcado como
falho e a chamada **continua**; o comportamento de exit code diferente de 0/2 não
é documentado. O hook só emite campos documentados, mas uma quebra do próprio
`node` não é garantidamente fail-closed no Codex.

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
