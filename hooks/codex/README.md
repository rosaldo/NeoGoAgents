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

## Artifact lifecycle (`artifacts.mjs`)

A separate block (`artifacts.registration.block`, marker `neogo-codex-artifacts`) registers `artifacts.mjs`, installed in its own directory
`~/.codex/neogo-artifacts` (`artifacts.install-dir`, `artifacts.resource`), never inside the lookup copy:
`--uninstall-artifacts` removes this block and that directory and keeps lookup; `--uninstall-lookup` keeps both. It translates each Codex hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (Codex documents none): the shell's
`TMPDIR` and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).

| Codex event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `clear`, `fork`) | `session-begin --harness-pid <Codex PID>` (skipped under the launcher, which owns the session) + detached `reap` |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` (its 5 s kill grace runs whole) with `agent_id` |
| `PreToolUse` on `Bash` | `policy`; exit 5 becomes `permissionDecision: "deny"` with the core's reason |
| `SessionEnd` (timeout 3 s) | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `session_id`
(subagent events carry the parent's). If the core is missing or fails, the hook
writes one stderr line and exits 0: it never blocks Codex. The same holds for a `policy` call past 3 s (killed; only the decision is capped), a HOME that is unset, empty or relative (never resolved against the cwd), a payload that is not a JSON object, an `agent_id` that is not a string, a `command` that is neither a string nor an array of strings, a `cwd` that is not an absolute path, and an argument too big to exec: the core is never called with a relative path or a non-string value. An argv-array `command` reaches the policy shell-quoted.

Not observed in a real Codex session yet (T15): that `exec node` makes Codex the
hook's parent (the recorded harness PID), that a group without `matcher` matches
every subagent, and that the deny is honoured. Without a per-agent tag (no env,
no rewrite), `agent-end` stops nothing in Codex; the launcher stops the session's
processes. Tests: `node --test hooks/codex/artifacts.test.mjs`.
