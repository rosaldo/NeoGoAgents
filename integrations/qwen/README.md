# Adapter Qwen — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** do SubAgent em `.qwen/agents/{slug}.md`. Alvo: `repo:.qwen/agents/maestro.md` (escopo `repo`; somente declarado).
- **Superfície:** registro de agente evidenciado no projeto. **Não há hook de escolha comprovado** (nem hook pre-tool comprovado) para o Qwen Code; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, **por REGRA**, no ponto de interceptação declarado (carregamento do arquivo de agente no projeto); sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`repo:.neogo-maestro-lookup/qwen`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/qwen/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O caminho real `.qwen/` não foi escrito; a sincronização de globais não foi executada no repositório real.

Validação local somente leitura: executar o verificador deste diretório via `uvx python integrations/qwen/verify.py`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo e o modo na tabela declarativa, checa honestidade da superfície e ponteiros e falha com exit 3 e correção explícita em caso de drift; nenhuma escrita é realizada.
