# Adapter ZCode — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** do SubAgent em `.zcode/agents/{slug}.md` (`integrations/README.md:49`; instalador principal, linha 1546). Alvo: `repo:.zcode/agents/maestro.md` (escopo `repo`; somente declarado).
- **Superfície:** registro de agente evidenciado no projeto. **Não há hook de escolha comprovado** (nem hook pre-tool comprovado) para o ZCode; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado. Registro não é interceptação de escolha: classificação (a) do risco E.13.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, **por REGRA**, no ponto de interceptação declarado (carregamento do arquivo de agente no projeto); sem fallback para memória do modelo e sem sugestão inventada. Nenhum enforcement determinístico é afirmado nesse ponto.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico emenda no alvo. O bloco marcado da regra é byte idêntico a `integrations/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/zcode`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/zcode/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Preservação:** o instalador genérico emenda somente o bloco; todo conteúdo pré-existente de `.zcode/agents/maestro.md` fora do bloco permanece byte a byte. Re-sync é byte-idêntico.
- **Estado:** somente modelo local. O caminho real `.zcode/` não foi escrito; a sincronização de globais não foi executada no repositório real.

Validação local somente leitura: `uvx python integrations/zcode/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo, modo e tabela declarativa, checa duplicação interna/externa, ponteiros e segunda cópia da regra; falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.

## Artifact lifecycle (`artifacts.mjs`)

`artifacts.mjs` turns each ZCode hook event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, put there by the installer). It holds no policy, never
returns a changed tool input and injects no env (ZCode documents none): the shell's
`TMPDIR` and `NEOGO_ART_ID` come only from the launcher (`neogo-artifacts exec`).

| ZCode event | Call |
|---|---|
| `SessionStart` (`startup`, `resume`, `fork`, `clear`; `compact` is skipped) | `session-begin --harness-pid <ZCode PID>` (skipped under the launcher, which owns the session) + detached `reap --json` |
| `PreToolUse` on `Bash` | `policy --id <session> --cwd <cwd>` (capped at 3 s); exit 5 becomes `permissionDecision: "deny"` with the core's reason |

Session: `NEOGO_ART_ID` when the launcher set it, else the event's `session_id`. If the
core is missing, fails (exit 1/2/4), runs past 3 s (killed), or the HOME is unset, empty
or relative (never resolved against the cwd), the payload is not a JSON object or an
argument is too big to exec, the hook writes one stderr line and exits 0: it never
blocks ZCode. A `cwd` that is not an absolute string is never sent to the core (the
hook's own cwd goes instead).

### What ZCode does not have

ZCode supports exactly seven hook events: `SessionStart`, `UserPromptSubmit`,
`PreToolUse`, `PermissionRequest`, `PostToolUse`, `PostToolUseFailure`, `Stop`.

- **No session end.** `Stop` ends a turn, not the session, so it is not used. A
  finished session is reaped at the next `SessionStart` (the detached `reap`), by the
  launcher, and by the core's liveness check of the recorded harness PID.
- **No subagent events.** ZCode has an `Agent`/`Task` tool but no start/stop hook for
  it: the granularity is the session (no `agent-begin`/`agent-end`).

### Registration

`artifacts.registration.block` (marker `neogo-zcode-artifacts`) is merged
by the installer into `artifacts.target`, the user config
`~/.zcode/cli/config.json` (the artifacts registration is always user scope; the project
`.zcode/config.json` would also need `zcode hooks trust grant`). The copy
(`artifacts.resource`) lands in its own `artifacts.install-dir`,
`~/.zcode/neogo-artifacts`. Two `process` hooks (argv, no shell, so ZCode is the hook's
parent) under the `hooks.events` container, with the sibling flag `hooks.enabled: true`
(ZCode runs no hook without it). If the user already set `hooks.enabled: false`, the
installer keeps it `false`, still registers the hooks, and warns on stderr that they stay
inactive until the user sets it to `true`; the uninstall never touches that value:

```json
{
  "hooks": {
    "enabled": true,
    "events": {
      "SessionStart": [{ "hooks": [{ "type": "process", "neogo": "artifacts", "command": "node", "args": ["<install-dir>/artifacts.mjs"], "timeoutMs": 10000 }] }],
      "PreToolUse": [{ "matcher": "Bash", "hooks": [{ "type": "process", "neogo": "artifacts", "command": "node", "args": ["<install-dir>/artifacts.mjs"], "timeoutMs": 10000 }] }]
    }
  }
}
```

ZCode validates `hooks`, `hooks.events` and every matcher group with `.strict()`
(`apps/zcode-cli/packages/adapters/src/config/schema.ts`), while a hook object is
`.passthrough()`: so the ownership key `neogo` and the BEGIN/END markers sit on the hook
object, never on the group. Reinstalling changes no byte; `--uninstall-artifacts` removes
only these hooks and the whole install-dir (the `enabled` flag stays);
`--uninstall-lookup` keeps them. The user's settings and hooks are kept.

No `onError: "deny"`: a failing hook must let the call through (fail open). An empty
`SessionStart` matcher matches every source; the hook itself skips `compact`.

Sources: `zai-org/ZCode` `docs/hooks-runtime-contract.md` (events, config files,
stdin fields, matcher, exit codes, `onError`),
`apps/zcode-cli/docs/usage/09-hooks.md`,
`apps/zcode-cli/packages/core/src/hooks/configured-runner-input.ts` (snake_case
`session_id`, `tool_name`, `tool_input`),
`apps/zcode-cli/packages/core/src/runtime/methods/hooks.ts` (SessionStart sources),
`apps/zcode-cli/packages/contracts/src/tools/bash.ts` (`command` is a string).

Not observed in a real ZCode session yet (T15): that the `process` hook's parent is
the long-lived ZCode process (the recorded harness PID), that the hook inherits
`NEOGO_ART_ID` from a launched ZCode, that the detached `reap` survives the hook runner,
and that the deny is honoured. Tests: `node --test integrations/zcode/artifacts.test.mjs integrations/zcode/artifacts.registration.test.mjs`.
