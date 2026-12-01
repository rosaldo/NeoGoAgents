# Adapter Vibe — lookup do Maestro

- **Modo:** `instruction-driven`. Alvo: `repo:.vibe/prompts/maestro.md` (escopo `repo`).
- **Superfície:** convenção de prompt de projeto em `.vibe/prompts/maestro.md`. Nenhum hook/registro de runtime evidenciado para o Vibe; **nenhuma paridade de enforcement é afirmada** e nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico emenda no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/vibe`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/vibe/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Preservação (risco específico E.12):** o instalador genérico usa emenda por marcadores, não reescrita integral. Todo conteúdo pré-existente de `.vibe/prompts/maestro.md` fora do bloco permanece preservado byte a byte; o sync insere o bloco quando ausente e substitui somente o bloco quando presente. Re-sync é byte-idêntico.
- **Limitação:** regra fail-closed por convenção, sem intercepção determinística de runtime; drift de conteúdo do prompt é detectado pelo gate local, não por hook.
- **Estado:** somente modelo local. O `.vibe/` real não foi escrito e a sincronização de globais não foi executada no repositório real.

Validação local somente leitura do modelo: `uvx python integrations/vibe/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo, modo e tabela declarativa, checa duplicação interna/externa, ponteiros e segunda cópia da regra; falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.
