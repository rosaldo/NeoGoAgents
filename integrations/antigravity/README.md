# Adapter Antigravity — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** da skill `agency-maestro-lookup`. Alvo: `~/.gemini/config/skills/agency-maestro-lookup/SKILL.md` (escopo `user`; somente declarado).
- **Superfície:** registro de skill evidenciado, com ponto de interceptação declarado no carregamento da skill. **Não há hook pre-tool comprovado**; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, como REGRA no ponto de interceptação declarado; sem fallback para memória do modelo e sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas nem cópia do índice.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`).
- **Contrato com instalador/gate:** `target` (uma linha, com `~/`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/antigravity/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O alvo real em `$HOME` não foi escrito; nenhuma sincronização de globais foi executada no repositório real.

Validação local somente leitura: executar o verificador deste diretório via `uvx python integrations/antigravity/verify.py`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo e o modo na tabela declarativa, checa honestidade da superfície e ponteiros, e falha com exit 3 e correção explícita em caso de drift; nenhuma escrita é realizada.
