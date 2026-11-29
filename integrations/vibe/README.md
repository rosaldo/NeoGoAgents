# Adapter Vibe — lookup do Maestro

- **Modo:** `instruction-driven`. Alvo: `repo:.vibe/prompts/maestro.md` (escopo `repo`).
- **Superfície:** convenção de prompt de projeto em `.vibe/prompts/maestro.md`. Nenhum hook/registro de runtime evidenciado para o Vibe; **nenhuma paridade de enforcement é afirmada** e nenhum enforcement determinístico de runtime é reivindicado.
- **Fail-closed:** ausência ou falha do lookup bloqueia a delegação **por REGRA, não por hook**; sem fallback para memória do modelo, sem sugestão inventada.
- **Modelo do alvo:** `registration.block` é o documento integral que o instalador genérico emenda no alvo. O bloco marcado da regra é byte idêntico a `templates/maestro-agent-lookup.rule.md`; o arquivo não contém slugs, descrições, ferramentas, índice nem segunda cópia da regra.
- **CLI único:** `uvx python scripts/agent-lookup.py --query "<consulta>"` (caminho relativo a `NeoGoAgents/`).
- **Contrato com instalador/gate:** `target` (uma linha, com prefixo `repo:`) e `registration.block` (marcadores de abertura e fechamento na primeira e na última linha). Registro descoberto em `integrations/vibe/`; nenhum staging em `hooks/`. Nenhum ID, caminho ou matcher fixo neste adapter.
- **Preservação (risco específico E.12):** o instalador genérico usa emenda por marcadores, não reescrita integral. Todo conteúdo pré-existente de `.vibe/prompts/maestro.md` fora do bloco permanece preservado byte a byte; o sync insere o bloco quando ausente e substitui somente o bloco quando presente. Re-sync é byte-idêntico. Prova em fixture com conteúdo arbitrário: ver `integrations/vibe/verify-sandbox.py` deste diretório.
- **Limitação:** regra fail-closed por convenção, sem intercepção determinística de runtime; drift de conteúdo do prompt é detectado pelo gate local, não por hook.
- **Estado:** somente modelo local. O `.vibe/` real não foi escrito e a sincronização de globais não foi executada no repositório real.

Validação local somente leitura do modelo: `uvx python integrations/vibe/verify.py` (sem argumentos). Compara os bytes do bloco com o template, confere alvo, modo e tabela declarativa, checa duplicação interna/externa, ponteiros e segunda cópia da regra; falha com exit 3 e correção explícita em caso de drift; nenhuma escrita.

Validação de sandbox (únicos `--sync-globals` de teste, sempre em repo copiado): com `HOME=<dir-falso>` e `NEOGO_SANDBOX_HOME=<dir-falso>` iguais, inline na mesma linha, e `ulimit -v 2097152`:

```
ulimit -v 2097152
HOME=/tmp/opencode/e12-fake-home NEOGO_SANDBOX_HOME=/tmp/opencode/e12-fake-home \
  uvx python -u integrations/vibe/verify-sandbox.py
```

O harness copia o repo, cria `.vibe/prompts/maestro.md` da cópia com conteúdo arbitrário fora do bloco, prova preservação byte a byte e re-sync idempotente, roda o gate na cópia e o gate do repo real com HOME espelho, executa os cenários negativos (duplicação interna/externa, END ausente/trocado, sem `NEOGO_SANDBOX_HOME`, `HOME` real sem flag, entrada removida da tabela e registro duplo → exit 3 e zero escrita) e compara o baseline de sha256+tamanho+modo+mtime dos 7 globais e de `NeoGoAgents/.github/` antes/depois. Nunca usa `NEOGO_ALLOW_REAL_HOME`.
