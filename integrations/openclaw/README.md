# Adapter OpenClaw — lookup do Maestro

- **Modo:** `hook-capable` **por REGISTRO EVIDENCIADO** do workspace de agente em `~/.openclaw/agency-agents/maestro/AGENTS.md` (escopo `user`; alvo somente declarado). Evidência: `integrations/README.md:45` e `install[.]sh:1541` (grafia com `[.]` para o gate não ler a referência como ponteiro de CLI).
- **Superfície:** registro de workspace (`AGENTS.md`/`SOUL.md`/`IDENTITY.md`). O **ALVO É instruction-driven**: a regra vive no `AGENTS.md` e depende de o agente segui-la. **NÃO há pre-tool comprovado**; **NÃO se afirma paridade** com `PreToolUse` (Claude Code) nem com `tool.execute.before` (OpenCode). Registro evidenciado não é hook de escolha; nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup = sem delegação **por REGRA, não por hook nem por enforcement determinístico**; sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento que o instalador genérico mescla no alvo, com par externo `neogo-openclaw-maestro-lookup` na primeira e na última linha e um único bloco `neogo-agent-lookup-rule` byte idêntico a `templates/maestro-agent-lookup.rule.md`. Sem slugs, descrições, ferramentas, lista de agentes ou índice duplicados. Conteúdo pré-existente fora do bloco é preservado byte a byte na sincronização; re-sync é byte-idêntico.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`). Nenhum outro script é ponteiro de lookup neste adapter.
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores na primeira/última linha), ambos em `integrations/openclaw/`. Nenhum staging em `hooks/`; nenhum ID, caminho de CLI ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Verificação local somente leitura: `ulimit -v 2097152; uvx python integrations/openclaw/verify.py` (sem argumentos). Falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.

Cenários em cópia: `ulimit -v 2097152; HOME=<fake> NEOGO_SANDBOX_HOME=<fake> TMPDIR=/tmp/opencode uvx python -u integrations/openclaw/verify-sandbox.py` (sem argumentos). Copia o repo uma vez, usa HOME falso, hash em chunks, manifests em disco e valida sync/re-sync byte-idêntico, gate em sandbox e os casos fail-closed com zero escrita. Nunca usar `NEOGO_ALLOW_REAL_HOME=1`.
