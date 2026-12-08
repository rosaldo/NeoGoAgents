# C.4 — Teste de interferência nos três harnesses (relatório)

**Data:** 2026-11-28/29 · **Owner:** Test Automation Engineer · **Task:** `project-tasks/neogoagents-maestro-discovery-tasklist.md:97-102` — checkbox marcado `[x]` no QA.
**Referências lidas:** spec §5 item 6, FR-7 e FR-12 (`project-specs/neogoagents-maestro-discovery-setup.md`); arquitetura §6/§7 (`project-docs/neogoagents-maestro-discovery-architecture.md`); `hooks/opencode/`, `hooks/claude/`, `hooks/codex/`.

**Limites respeitados:** nenhum harness real executado; nenhum plugin instalado; `~/.claude`, `~/.config/opencode` e `~/.codex` intocados; sem navegador/perfis, sem rede, sem instalador de pacotes Python, sem `&`, sem servidor, sem git de escrita. Python apenas via `uvx python`; Node para os cenários e suítes Node. Nenhum adapter, instalador, gate, regra, índice, persona, spec, tasklist ou global foi alterado. Único arquivo criado no repo: este relatório.

## Método e fixture comum

Saída real do CLI de A.2, obtida uma vez, fora da instrumentação:

```
cd NeoGoAgents && UV_OFFLINE=1 uvx python scripts/agent-lookup.py --query "content creator" \
  > /tmp/opencode/maestro-hook-dev/c4-cli-positive.out \
  2>/tmp/opencode/maestro-hook-dev/c4-cli-positive.err
# exit 0; matches=5; stderr 0 bytes
sha256 (bruto) = e91dd90c23d34c6b423cead0e4e9fbf96ffbe77c23a66a213aac80c7f632a23f
sha256 (sem \n final) = 7f5651259bf28a606f45858e0d3ba997c8ecdb2bf776286d6b4eca0cab9682a8
```

Instrumentação: shim `uvx` em `/tmp/opencode/maestro-hook-dev/c4-shim/uvx` registra cada invocação com timestamp/argv e repassa ao `/usr/bin/uvx` real (ou encerra com código 3 quando `C4_FORCE_FAIL=1`). Assim "lookup disparado" é **contado**, não deduzido do texto. Nos cenários, "delegação" = o harness simulado seguir com o prompt/decisão após o hook resolver; "delegação sem lookup" = seguir com contagem de lookup igual a zero.

---

## 1. OpenCode V2 — ctx simulado, `tool.execute.before` no tool `subagent`

**Comando exato:** `PATH=/tmp/opencode/maestro-hook-dev/c4-shim:$PATH C4_LOOKUP_LOG=/tmp/opencode/maestro-hook-dev/c4-lookups-opencode.log node /tmp/opencode/maestro-hook-dev/c4-opencode.mjs`
**Exit:** `0` (`c4-opencode.exit`); saída em `c4-opencode.out`.

- O plugin real `hooks/opencode/index.mjs` registrou `context` e `execute.before` no ctx simulado; `runLookup` real (`uvx python`, `UV_OFFLINE=1`) foi usado.
- `context`: 1 parte de texto, sha256 `92779ce8cf54880a6aaab38446935bcba9e57199e02fe8f112268a442013c2e7`, 314 bytes — idêntica a `adapters/maestro-agent-lookup.rule.md`; nenhum slug/descrição/ferramenta.
- Positivo: evento `{tool:"subagent", input:{prompt:"Qual agente devo usar? lookup: content creator"}}` → `{"changed":true,"query":"content creator","matches":5}`. Contagem de lookup: **0 antes do handler, 1 depois**; despacho simulado somente após essa contagem. Prompt reescrito contém o cabeçalho `[neogo-agent-lookup] ...` e o stdout do CLI. sha256 do trecho observado = `7f565125...` (igual ao CLI). `diff -u c4-cli-positive-trim.txt c4-opencode-observed.txt` → **exit 0, 0 bytes**.
- Negativo A (`matches: []`): prompt `... lookup: zzzzqqqqxxxx impossivel` dispara lookup, o handler lança `lookup sem correspondencias no indice; delegacao bloqueada (sem fallback)`, prompt inalterado, **0 delegações**.
- Negativo B (`C4_MODE=failuvx C4_FORCE_FAIL=1`, shim encerra 3): `lookup falhou (...)`, prompt inalterado, **0 delegações** (`c4-opencode-fail.out`, exit `0`).
- Contagem: `DELEGATIONS=1`, `LOOKUPS_BEFORE_DISPATCH=1`, **`DELEGATIONS_WITHOUT_LOOKUP=0`**.
- Cross-check: `node --test hooks/opencode/decide.test.mjs hooks/opencode/registration.test.mjs` → **exit 0, 15/15** (`c4-node-opencode.log`).

## 2. Claude Code — stdin/stdout de `PreToolUse`

**Comando exato:** driver `node /tmp/opencode/maestro-hook-dev/c4-claude.mjs`, que executa
`printf '%s' '{"session_id":"c4-fake-session","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"prompt":"lookup: content creator"}}' | PATH=/tmp/opencode/maestro-hook-dev/c4-shim:$PATH C4_LOOKUP_LOG=/tmp/opencode/maestro-hook-dev/c4-lookups-claude.log node hooks/claude/hook.mjs`
**Exit:** `0` (`c4-claude.exit`); saída em `c4-claude.out`.

- stdout: exatamente 1 linha JSON; `hookEventName=PreToolUse`, `permissionDecision=allow`, `additionalContext` = stdout bruto do CLI. sha256 `e91dd90c...` = CLI; `diff -u c4-cli-positive.out c4-claude-additional-context.txt` → **exit 0, 0 bytes**.
- Lookup: **1 chamada antes da decisão**; `DELEGATIONS=1`, **`DELEGATIONS_WITHOUT_LOOKUP=0`**.
- Negativo A (sem hits): `deny`, sem `additionalContext`, lookup=1, **0 delegações**. Negativo B (stdin não-JSON): `deny`, lookup=0. Negativo C (`C4_FORCE_FAIL=1`): `deny`, lookup=1. Exit `0` do entrypoint em todos (decisão estruturada); o bloqueio é o campo `permissionDecision`, não o código.
- Cross-check: `node --test hooks/claude/decide.test.mjs hooks/claude/registration.test.mjs` → **exit 0, 12/12** (`c4-node-claude.log`).
- Matchers `Agent|Task` permanecem **declarados** (spec), não observados em sessão real; a enforceability depende do harness honrar `deny` e do registro estar ativo.

## 3. Codex — `SessionStart` (limitação declarada)

**Comando exato:** `uvx python /tmp/opencode/maestro-hook-dev/c4_codex.py`
**Exit:** `0` (`c4-codex.exit`); saída em `c4-codex.out`.

- `config.example.toml` parseado com `tomllib`: TOML válido, **1** `[[hooks.SessionStart]]`, nenhum `PreToolUse`.
- Prompt injetado: sha256 `7e064a370fcdbda94e7c747a4bb4b1b3247cc3cf068391bc6dcb64f9300a8b37`, 408 bytes. Os 4 bullets da regra aparecem literalmente; `diff -u c4-codex-rule-template.txt c4-codex-rule-in-prompt.txt` → **exit 0, 0 bytes** (ambos sha `627826405a2f1ea9c62d45d391e9f00294950b2cee660b842afb9f112217f329`). Ponteiro do CLI `uvx python scripts/agent-lookup.py --query <consulta>` presente no prompt; ponteiro do índice apenas no comentário de `registration.block`; **0/283 slugs vazados**, nenhum conteúdo do índice copiado.
- Negativo / honestidade: **não há hook por decisão**. `fail-closed` é condição documentada da regra, não interceptação provada. `DELEGATIONS_BLOCKED_BY_HOOK=nao comprovado`. Não se afirma que este SessionStart intercepta delegações.

## Conclusão explícita sobre paridade

**Paridade de fonte/núcleo: sim** — os três adapters apontam para o mesmo CLI, índice e regra; nenhum duplica capacidades. **Paridade de enforcement por decisão: não comprovada.** Nos cenários locais, OpenCode e Claude bloquearam toda delegação sem lookup (**total `DELEGATIONS_WITHOUT_LOOKUP=0`**), mas são simulações de ctx/stdin, não execução dos harnesses reais; o Codex injeta regra + ponteiro na inicialização e não possui superfície de decisão observada. O resultado vale para as fixtures, não para produção. Sem exagero de paridade (FR-7/FR-12).

## Artefatos (todos em `/tmp/opencode/maestro-hook-dev/`)

`c4-cli-positive.out|err`, `c4-cli-empty.out|err`, `c4-cli-unknown.err`, `c4-opencode.mjs`, `c4-opencode.out|err|exit`, `c4-opencode-fail.out|err|exit`, `c4-opencode-observed.txt`, `c4-opencode.diff|.exit`, `c4-lookups-opencode.log`, `c4-claude.mjs`, `c4-claude.out|err|exit`, `c4-claude-additional-context.txt`, `c4-claude.diff|.exit`, `c4-lookups-claude.log`, `c4_codex.py`, `c4-codex.out|err|exit`, `c4-codex-rule-{template,in-prompt}.txt`, `c4-codex-rule.diff|.exit`, `c4-node-{opencode,claude}.log|.exit`, `c4-shim/uvx`, `c4-hashes.txt`.

## Open

- Matchers reais do Claude e o honramento de `permissionDecision: deny` não foram observados em sessão real; `Agent|Task` segue como declaração de spec.
- Codex: ausência de hook pre-tool é lacuna a manter em D.2; nenhuma paridade deve ser reivindicada.
- Nenhum ambiente de usuário foi sincronizado nesta etapa; o registro passou a ser feito pelo `install.sh` com `--scope user|project`, limitado à tool selecionada.
- Checkbox C.4 marcado `[x]` no QA; veredito consolidado no ledger.
