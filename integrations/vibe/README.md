# Adapter Vibe — lookup do Maestro

- **Modo:** `instruction-driven`. Alvo: `repo:.vibe/prompts/maestro.md` (escopo `repo`).
- **Superfície:** convenção de prompt de projeto em `.vibe/prompts/maestro.md`. Nenhum hook/registro de runtime evidenciado para o Vibe; **nenhuma paridade de enforcement é afirmada** e nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico emenda no alvo. O bloco marcado da regra é byte idêntico a `integrations/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/vibe`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/vibe/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Preservação (risco específico E.12):** o instalador genérico usa emenda por marcadores, não reescrita integral. Todo conteúdo pré-existente de `.vibe/prompts/maestro.md` fora do bloco permanece preservado byte a byte; o sync insere o bloco quando ausente e substitui somente o bloco quando presente. Re-sync é byte-idêntico.
- **Limitação:** regra fail-closed por convenção, sem intercepção determinística de runtime; drift de conteúdo do prompt é detectado pelo gate local, não por hook.
- **Estado:** somente modelo local. O `.vibe/` real não foi escrito e a sincronização de globais não foi executada no repositório real.

Validação local somente leitura do modelo: `uvx python integrations/vibe/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo, modo e tabela declarativa, checa duplicação interna/externa, ponteiros e segunda cópia da regra; falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.

## Artifact lifecycle (`artifacts.mjs`)

`artifacts.mjs` translates each Vibe hook event (JSON on stdin) into one `neogo-artifacts`
call (`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (Vibe documents none): the shell's `TMPDIR`
and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).
Source: https://docs.mistral.ai/vibe/code/cli/hooks and the built-in `vibe` skill of
`mistralai/mistral-vibe` (payload, qualified tool names, subagents), read 2026-12-03.

| Vibe event | Call |
|---|---|
| `session_start` (`startup`, `resume`, `clear`, `fork`; main sessions only) | `session-begin --harness-pid <hook's parent>` (skipped under the launcher) + detached `reap` |
| `pre_tool` on `agents.spawn` | `agent-begin --agent <tool_input.name>` (the child's path segment) |
| `pre_tool` on `file_system.bash` / `process_start` | `policy --id <session>`; exit 5 becomes `{"decision":"deny","reason":…}` |
| `session_end` (`exit`, `clear`, `other`; Vibe waits 2 s at most on quit) | detached `session-end` (outside the launcher) + `reap`; returns at once |

Session: `NEOGO_ART_ID` under the launcher, else `parent_session_id` (set inside a
subagent, whose `session_id` is its own), else `session_id`. A core that is missing or
fails, a `policy` past 3 s (killed; only the decision is capped), a HOME that is unset,
empty or relative, a payload that is not a JSON object and an argument too big to exec
all end in one stderr line and exit 0 with empty stdout: Vibe passes the call through.

No subagent end event exists (a child stays idle until its session ends; `post_agent`
fires after every turn, not at the end), so the child's entry is closed by
`session-end`, or by the next `reap` (next `session_start`, the launcher, PID liveness)
when Vibe crashes or is killed (`session_end` does not run then). Processes are tagged per
session only (no env per agent).

Registration: `artifacts.registration.block` (marker `neogo-vibe-artifacts`) goes into
`artifacts.target` (`~/.vibe/hooks.toml`: the artifacts registration is always user scope,
whatever the lookup's; the user-level file of the docs) as three `[[hooks]]`
entries (`session_start`, `session_end`, `pre_tool` with
`match = "re:bash|process_start|agents_spawn"`), each `timeout = 10` (above the 3 s policy
cap) and fail-open (`strict` is false by default and set false on `pre_tool`), command
`exec node "<install-dir>/artifacts.mjs"` with an absolute path. The copy
(`artifacts.resource`) lands in its own `artifacts.install-dir` (`~/.vibe/neogo-artifacts`).
`--uninstall-artifacts` removes only this block and that whole directory; `--uninstall-lookup`
keeps them. Test: `node --test integrations/vibe/artifacts.registration.test.mjs` (sandbox HOME and project).

Not observed in a real Vibe session yet (T15): the exact qualified name of
`process_start` in the payload (matched as `*process_start` / `process.start`), that
`exec node` makes the long-lived Vibe process the hook's parent (the recorded harness
PID), that a subagent's `parent_session_id` equals the main `session_start` id (and
what it holds for a grandchild), and that the deny is honoured. A `cwd` that is not an
absolute string is never sent to the core (the hook's own cwd goes instead).
