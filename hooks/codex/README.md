# Adapter Codex — lookup do Maestro (C.3)

## Superfície e limitação (declaração obrigatória)

A superfície **confirmada** é `[[hooks.SessionStart]]` em `~/.codex/config.toml`.
O bloco registra um handler `prompt` que injeta, no início da sessão, **somente**
a regra portátil de B.2 (`templates/maestro-agent-lookup.rule.md`) e o caminho
**relativo** do CLI de A.2 (`scripts/agent-lookup.py`, a partir da raiz
`NeoGoAgents/`).

**Não há evidência nesta task de hook Codex equivalente a `PreToolUse` (Claude)
nem a `tool.execute.before` (OpenCode). Não afirmar paridade de enforcement por
decisão.** A delegação do Maestro só é considerada válida quando há consulta
FR-3 precedente registrada; o cumprimento depende da regra instruída, não de
decisão de runtime comprovada. Fail-closed é a condição documentada da regra,
não uma interceptação provada. C.4 foi concluído sem harness real: nenhuma interceptação pre-tool foi observada; D.2 permanece `[ ]` no QA.

## O que NÃO é duplicado

Nenhum slug, nome, descrição, ferramenta, divisão ou cópia do índice entra neste
adapter. O texto `catalog/agents.index.json` aparece apenas como **ponteiro**
ao arquivo único, exigido pelo gate B.4; os dados do índice continuam somente
em `catalog/agents.index.json` e são lidos pelo CLI. A regra não é reescrita:
seus quatro bullets são copiados literalmente do template B.2.

## Arquivos

| Arquivo | Papel |
|---|---|
| `target` | Um caminho relativo a `$HOME`: `.codex/config.toml` |
| `registration.block` | Bloco TOML marcado, descoberto pelo instalador genérico |
| `config.example.toml` | Exemplo válido do arquivo resultante; documento, não instalação |
| `README.md` | Contrato, limitação e validade sem harness |

## Contrato de registro

Os marcadores únicos de primeira/última linha delimitam o bloco. O instalador
genérico descobre `hooks/codex/`, valida `registration.block` + `target`, trata
o sujeito `.toml` como texto com marcadores e substitui somente o bloco entre
marcadores. Marcador parcial/duplicado = fail-closed. O registro é feito pelo
instalador do repo com `--tool codex --scope user` (ou `--scope project`); a
validação foi feita em fixture, sem gravar o HOME real.

## Validação sem harness real

```bash
cd NeoGoAgents
uvx python - <<'PY'
import tomllib
from pathlib import Path
data = tomllib.loads(Path("hooks/codex/config.example.toml").read_text(encoding="utf-8"))
assert len(data["hooks"]["SessionStart"]) == 1
print("TOML OK")
PY
# verificador de drift e instalador atuais, com HOME falso em /tmp/opencode/:
# verificador de lookup do repo (gate de drift)
# instalador do repo, com --tool codex --scope user --dry-run
```

O teste de idempotência usa `HOME` falso em `/tmp/opencode/`; nenhum arquivo
global real é alterado. `uvx` é obrigatório para todo comando Python.
