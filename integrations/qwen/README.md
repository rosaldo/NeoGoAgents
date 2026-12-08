# Adapter Qwen — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** do SubAgent em `.qwen/agents/{slug}.md`. Alvo: `repo:.qwen/agents/maestro.md` (escopo `repo`; somente declarado).
- **Superfície:** registro de agente evidenciado no projeto. **Não há hook de escolha comprovado** (nem hook pre-tool comprovado) para o Qwen Code; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, **por REGRA**, no ponto de interceptação declarado (carregamento do arquivo de agente no projeto); sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `integrations/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/qwen`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/qwen/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O caminho real `.qwen/` não foi escrito; a sincronização de globais não foi executada no repositório real.

Validação local somente leitura: executar o verificador deste diretório via `uvx python integrations/qwen/verify.py`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo e o modo na tabela declarativa, checa honestidade da superfície e ponteiros e falha com exit 3 e correção explícita em caso de drift; nenhuma escrita é realizada.

## Artifact lifecycle (`artifacts.mjs`)

A second registration of this adapter, independent of the lookup and always in user scope
(the core it calls lives in `$HOME/bin`): `artifacts.registration.block` (marker
`neogo-qwen-artifacts`, every group `"neogo": "artifacts"`, the markers on the first group)
is merged into `artifacts.target` = `~/.qwen/settings.json`; `artifacts.resource` copies
`artifacts.mjs` to its own `artifacts.install-dir` = `~/.qwen/neogo-artifacts`. Every install
run writes it, also `--scope project`. `--uninstall-artifacts` removes only its groups and the
whole `~/.qwen/neogo-artifacts`; `--uninstall-lookup` leaves them; the user's entries stay.

`artifacts.mjs` translates each Qwen Code hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`). It holds no policy, never returns a changed tool input and
injects no env (the hooks page documents no env file): the shell's `TMPDIR` and
`NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).
Source: https://qwenlm.github.io/qwen-code-docs/en/users/features/hooks/ (read 2026-12-03)
and the installed `@qwen-code/qwen-code` 0.15.2 `cli.js`.

| Qwen Code event (registered) | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `clear`; `compact` skipped) | `session-begin --harness-pid <hook's parent>` (skipped under the launcher) + detached `reap` |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` with `agent_id` |
| `PreToolUse`, matcher `^run_shell_command$`, timeout `10000` (10 s) | `policy --id <session>[/<agent_id>] --cwd <cwd>` (3 s cap); exit 5 becomes `hookSpecificOutput.permissionDecision: "deny"` |
| `SessionEnd` | detached `session-end` (outside the launcher) + `reap`; returns at once |

Command of every entry: `exec node "<home>/.qwen/neogo-artifacts/artifacts.mjs"` (absolute,
so it runs from any project). The command-hook `timeout` unit differs by version: 0.15.x
passes it to `setTimeout` as milliseconds (the schema says seconds, the executor does not
convert); current upstream reads seconds, but a value of 1000 or more still as milliseconds
(`docs/users/features/hooks.md`, "Command hook timeouts used to be written in milliseconds").
`10000` is therefore 10 s in both; a plain `10` would be 10 ms on 0.15.x and kill the hook
before its deny (fail open). Entries without one use the default (60 s). The payload carries the runtime tool id (`run_shell_command`); `Bash` is only a
matcher alias, so a `Bash` tool name is ignored. `--cwd` is the event's `cwd` when it is an
absolute string, else the hook's own cwd. Fail open (one stderr line, exit 0, no decision):
core missing or failing (rc 1/2/4), `policy` past 3 s (killed), HOME unset/empty/relative,
payload not a JSON object, argument too big to exec (E2BIG).

Checked in 0.15.2: the hook loader keeps a group with extra keys (`neogo`, the markers) as
long as `hooks` is an array of valid hooks, and `PreToolUseHookOutput.isDenied()` reads
`hookSpecificOutput.permissionDecision`. `agent_id` is not in the `PreToolUse` payload of
0.15.2, so a subagent's shell call is checked as the session (coarser, not unsafe).

Not observed in a real Qwen Code session yet (T15): that command hooks run through a shell,
so `exec node` makes Qwen Code the hook's parent (the harness PID); the time `SessionEnd`
gets and whether it is awaited; that the deny is honoured end to end; the `monitor` tool
(not covered).

Tests: `node --test integrations/qwen/artifacts.test.mjs integrations/qwen/registration.test.mjs`
(the latter installs into a fake HOME and project).
