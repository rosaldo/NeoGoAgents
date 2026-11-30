# Adapter ZCode — lookup do Maestro

- **Modo:** `hook-capable` **por registro evidenciado** do SubAgent em `.zcode/agents/{slug}.md` (`integrations/README.md:49`; instalador principal, linha 1546). Alvo: `repo:.zcode/agents/maestro.md` (escopo `repo`; somente declarado).
- **Superfície:** registro de agente evidenciado no projeto. **Não há hook de escolha comprovado** (nem hook pre-tool comprovado) para o ZCode; **não se afirma paridade** com `PreToolUse` nem com `tool.execute.before`. Nenhum enforcement determinístico de runtime é reivindicado. Registro não é interceptação de escolha: classificação (a) do risco E.13.
- **Fail-closed:** falha ou ausência do lookup = sem delegação, **por REGRA**, no ponto de interceptação declarado (carregamento do arquivo de agente no projeto); sem fallback para memória do modelo e sem sugestão inventada. Nenhum enforcement determinístico é afirmado nesse ponto.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico emenda no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`).
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/zcode/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Preservação:** o instalador genérico emenda somente o bloco; todo conteúdo pré-existente de `.zcode/agents/maestro.md` fora do bloco permanece byte a byte. Re-sync é byte-idêntico.
- **Estado:** somente modelo local. O caminho real `.zcode/` não foi escrito; a sincronização de globais não foi executada no repositório real.

Validação local somente leitura: `uvx python integrations/zcode/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo, modo e tabela declarativa, checa duplicação interna/externa, ponteiros e segunda cópia da regra; falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.
