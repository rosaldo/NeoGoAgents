# Adapter Cursor — lookup do Maestro

- **Modo:** `instruction-driven`. Alvo: `repo:.cursor/rules/maestro-lookup.mdc` (escopo `repo`).
- **Superfície:** convenção de rule de projeto (`.mdc`). Nenhum hook/registro de runtime evidenciado para o Cursor; **nenhuma paridade de enforcement é afirmada** e nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `integrations/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/cursor`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/cursor/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O caminho real `.cursor/` não foi escrito e a sincronização de globais não foi executada no repositório real.

Validação local somente leitura: executar o verificador deste diretório via `uvx python integrations/cursor/verify.py`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo, o modo e a tabela declarativa, checa duplicação interna/externa e ponteiros, e falha com exit 3 e correção explícita em caso de drift; nenhuma escrita é realizada.
