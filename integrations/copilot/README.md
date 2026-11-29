# Adapter Copilot — lookup do Maestro

- **Modo:** `instruction-driven`. Alvo: `repo:.github/agents/maestro-lookup.md` (escopo `repo`).
- **Superfície:** convenção de arquivo de agente. Nenhum hook/registro de runtime evidenciado para o Copilot; **nenhuma paridade de enforcement é afirmada**.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico grava no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas nem cópia do índice.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`).
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Nenhum ID, caminho ou matcher fixo neste adapter.
- **Estado:** somente modelo local. O caminho real `.github/` não foi escrito e a sincronização de globais não foi executada.

Validação local somente leitura: executar o verificador deste diretório via `uvx python`, sem argumentos. A verificação compara os bytes do bloco com o template, confere o alvo e o modo na tabela declarativa e falha com correção explícita em caso de drift.
