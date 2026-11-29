# Adapter Kimi — lookup do Maestro

- **Modo:** `instruction-driven` (classe (b), convenção). Alvo: `~/.config/kimi/agents/maestro/system.md` (escopo `user`; somente declarado).
- **Superfície:** system.md do agente `maestro`. Nenhum hook, registro de runtime ou interceptação pre-tool evidenciado para o Kimi; **nenhum enforcement determinístico de runtime é reivindicado** e **nenhuma paridade de enforcement é afirmada**.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo, começando e terminando com o par de marcadores `neogo-kimi-maestro-lookup`. Dentro dele há um único bloco `neogo-agent-lookup-rule`, byte idêntico a `templates/maestro-agent-lookup.rule.md`; sem slugs, descrições, ferramentas, índice ou segunda cópia da regra.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`).
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores na primeira e na última linha). Registro descoberto em `integrations/kimi/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Validação local somente leitura: `uvx python integrations/kimi/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo/modo/tabela, duplicação interna e externa de marcadores e ponteiros; exit 3 com correção explícita em caso de drift, nenhuma escrita.

Cenários em cópia temporária: `HOME=<fake> NEOGO_SANDBOX_HOME=<fake> TMPDIR=/tmp/opencode uvx python integrations/kimi/verify-sandbox.py` (sem argumentos). Copia o repo, usa HOME falso e valida sync/re-sync byte-idêntico, gate em sandbox e os casos fail-closed com zero escrita; nada é escrito no HOME real. Use `ulimit -v 2097152` antes da execução em ambiente restrito.
