# Adapter Antigravity — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** da skill `agency-maestro-lookup`. Alvo: `~/.gemini/config/skills/agency-maestro-lookup/SKILL.md` (escopo `user`; somente declarado).
- **Superfície:** registro de skill evidenciado, com ponto de interceptação declarado no carregamento da skill. **Não há hook pre-tool comprovado**; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, como REGRA no ponto de interceptação declarado; sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `integrations/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas nem cópia do índice.
- **CLI único:** `uvx python "<install-dir>/agent-lookup.py" --name "<nome exato do agente>"`: a cópia instalada do CLI e do índice (sem `source_path`) vive em `install-dir` (`~/.gemini/neogo-maestro-lookup/antigravity`), com `VERSION`; o bloco instalado não cita o repositório. `--uninstall-lookup` remove bloco e cópia.
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/antigravity/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Validação local somente leitura: executar o verificador deste diretório via `uvx python integrations/antigravity/verify.py`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo e o modo na tabela declarativa, checa honestidade da superfície e ponteiros, e falha com exit 3 e correção explícita em caso de drift; nenhuma escrita é realizada.
