# Adapter Osaurus — lookup do Maestro

- **Modo:** `instruction-driven` (classe (b), convenção). Alvo: `~/.osaurus/skills/agency-maestro-lookup/SKILL.md` (escopo `user`; somente declarado).
- **Superfície:** skill de usuário. Nenhum hook, registro de runtime ou interceptação pre-tool evidenciado para o Osaurus; **nenhum enforcement determinístico de runtime é reivindicado** e **nenhuma paridade de enforcement é afirmada**.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo, começando e terminando com o par de marcadores `neogo-osaurus-maestro-lookup`. Dentro dele há um único bloco `neogo-agent-lookup-rule`, byte idêntico a `integrations/maestro-agent-lookup.rule.md`; sem slugs, descrições, ferramentas, índice ou segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`~/.osaurus/neogo-maestro-lookup`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores na primeira e na última linha). Registro descoberto em `integrations/osaurus/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Validação local somente leitura: `uvx python integrations/osaurus/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo/modo/tabela, duplicação interna e externa de marcadores e ponteiros; exit 3 com correção explícita em caso de drift, nenhuma escrita.
