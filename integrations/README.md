# 🔌 Integrations

This directory contains The Agency integrations and converted formats for
supported agentic coding tools.

## Supported Tools

- **[Claude Code](#claude-code)** — `.md` agents, use the repo directly
- **[GitHub Copilot](#github-copilot)** — `.md` agents, use the repo directly
- **[Antigravity](#antigravity)** — `SKILL.md` per agent in `antigravity/`
- **[Gemini CLI](#gemini-cli)** — `.md` agent files in `gemini-cli/agents/`
- **[OpenCode](#opencode)** — `.md` agent files in `opencode/`
- **[OpenClaw](#openclaw)** — `SOUL.md` + `AGENTS.md` + `IDENTITY.md` workspaces
- **[Cursor](#cursor)** — `.mdc` rule files in `cursor/`
- **[Aider](#aider)** — `CONVENTIONS.md` in `aider/`
- **[Windsurf](#windsurf)** — `.windsurfrules` in `windsurf/`
- **[Kimi Code](#kimi-code)** — YAML agent specs in `kimi/`
- **[Qwen Code](#qwen-code)** — project-scoped `.md` SubAgents in `.qwen/agents/`
- **[Codex](#codex)** — `.toml` custom agents in `codex/`
- **[Mistral Vibe](vibe/README.md)** — `.toml` agents + prompt files generated in `vibe/`
- **Osaurus** -- `SKILL.md` skills generated in `osaurus/`
- **[Hermes](hermes/README.md)** -- lazy-router plugin generated in `hermes/`
- **Zcode** — `.md` agent files in `zcode/`

## Default Locations per Harness

Paths are relative to the user's home (user scope) or the project root (project
scope). `install.sh --tool <id>` writes to these locations; none of them is
mandatory, and each harness reads its own standard location. `tools.json` is the
source of truth for the ids and formats below.

| tools.json id | Format | User scope | Project scope |
|---|---|---|---|
| `claude-code` | `identity` | `.claude/agents/{slug}.md` | `.claude/agents/{slug}.md` |
| `codex` | `codex-toml` | `.codex/agents/{slug}.toml` | `.codex/agents/{slug}.toml` |
| `gemini-cli` | `gemini-md` | `.gemini/agents/{slug}.md` | `.gemini/agents/{slug}.md` |
| `copilot` | `identity` | `.copilot/agents/{slug}.md`, `.github/agents/{slug}.md` | `.github/agents/{slug}.md` |
| `qwen` | `qwen-md` | `.qwen/agents/{slug}.md` | `.qwen/agents/{slug}.md` |
| `cursor` | `cursor-mdc` | — | `.cursor/rules/{slug}.mdc` |
| `opencode` | `opencode-md` | `.config/opencode/agents/{slug}.md` | `.opencode/agents/{slug}.md` |
| `osaurus` | `skill-md` | `.osaurus/skills/{slug}/SKILL.md` | — |
| `aider` | `aider-conventions` | — | `CONVENTIONS.md` |
| `antigravity` | `skill-md` | `.gemini/config/skills/{slug}/SKILL.md` | `.agents/skills/{slug}/SKILL.md` |
| `kimi` | `kimi-agent` | `.config/kimi/agents/{slug}/agent.yaml`, `.config/kimi/agents/{slug}/system.md` | — |
| `openclaw` | `openclaw-workspace` | `.openclaw/agency-agents/{slug}/SOUL.md`, `.openclaw/agency-agents/{slug}/AGENTS.md`, `.openclaw/agency-agents/{slug}/IDENTITY.md` | — |
| `windsurf` | `windsurf-rules` | — | `.windsurfrules` |
| `hermes` | `hermes-router-plugin` | `.hermes/plugins/agency-agents-router` | — |
| `vibe` | `vibe-toml` | `.vibe/agents/{slug}.toml`, `.vibe/prompts/{slug}.md` | `.vibe/agents/{slug}.toml`, `.vibe/prompts/{slug}.md` |
| `zcode` | `zcode-md` | `.zcode/agents/{slug}.md` | `.zcode/agents/{slug}.md` |

### OpenCode: three different roles

- **Catalog `opencode`** — the archived Go fork catalogued in `forks-index`; it is not the runtime this adapter targets.
- **`opencode-ts`** — the active TypeScript OpenCode runtime (`anomalyco/opencode`, opencode.ai).
- **`opencode` id in `tools.json`** — this repository's adapter (`format: opencode-md`), writing to `.config/opencode/agents/{slug}.md` (user scope) and `.opencode/agents/{slug}.md` (project scope).

Those two directories are the adapter's paths for the active TypeScript runtime,
not paths of the archived Go fork.

## Runtime services and technique docs

These are **not** harness adapters and have no `tools.json` id: `aa` must not render
them as per-agent files. They are registered separately so the stack has one owner.

- **[Canonical stack](canonical-stack/README.md)** — the installed runtime services:
  `codebase-memory-mcp` (`--no-hooks`, output cap), `litellm`, `memanto`, `zvec`,
  `LocalAI`, `koon-mcp` and `GhidraMCP`. BYOK only; `setup.sh` is a read-only preflight.
- **[Techniques and fallbacks](technique-fallbacks/README.md)** — documented, not installed:
  `Graft`, `graphify`, `Understand-Anything`, `milvus`, `OmniRoute` (memory OFF),
  `freellmapi`, and protocol references for the Maestro ledger.
- **[Paperclip](paperclip/README.md)** — self-hosted interface base: goals, budgets with a
  hard stop and an audit trail. Maestro stays the brain and the ledger stays unique.
- **[OpenMausBot](openmausbot/README.md)** — chat-first alternative that consumes the
  existing `skill-md` output; no new persona and no automatic OpenCode coverage.

## Quick Install

```bash
# Install for all detected tools automatically
./scripts/install.sh

# Install a specific home-scoped tool
./scripts/install.sh --tool antigravity
./scripts/install.sh --tool copilot
./scripts/install.sh --tool openclaw
./scripts/install.sh --tool claude-code
./scripts/install.sh --tool codex
./scripts/install.sh --tool osaurus
./scripts/install.sh --tool hermes

# Gemini CLI needs generated integration files on a fresh clone
./scripts/convert.sh --tool gemini-cli
./scripts/install.sh --tool gemini-cli

# Qwen Code also needs generated SubAgent files on a fresh clone
./scripts/convert.sh --tool qwen
./scripts/install.sh --tool qwen
```

If you install OpenClaw and the gateway is already running, restart it after installation:

```bash
openclaw gateway restart
```

For project-scoped tools such as OpenCode, Cursor, Aider, Windsurf, and Qwen
Code, run
the installer from your target project root as shown in the tool-specific
sections below.

## Regenerating Integration Files

If you add or modify agents, regenerate all integration files:

```bash
./scripts/convert.sh
```

---

## Maestro lookup: sincronização explícita (B.3)

Comando executado a partir da raiz de `NeoGoAgents/`:

```bash
./scripts/install-maestro-lookup.sh                 # DRY-RUN: valida e imprime o plano, sem escrever
./scripts/install-maestro-lookup.sh --sync-globals  # única ação de mutação; altera arquivos em $HOME e/ou alvos repo: declarados
```

Sem `--sync-globals` o script é **read-only**: valida fontes, marcadores e adapters, imprime o plano e não cria nem modifica arquivo algum. `--sync-globals` é **explícito** e muta globais fora do repo e/ou alvos `repo:` declarados na tabela/adapters; não há auto-instalação, rede, servidor, processos em segundo plano ou instalação de dependências. Execução requer `uvx` (Python é invocado pelo instalador como `uvx python -`).

### Contrato de segurança de escrita

- **Sandbox obrigatória para escrita neste pipeline:** `--sync-globals` só escreve quando `HOME=<fake>` e `NEOGO_SANDBOX_HOME=<fake>` são passados **inline na mesma linha do comando**, com valores iguais. Divergência, ausência de `NEOGO_SANDBOX_HOME` em modo sandbox, ou `HOME` resolvendo para o HOME real do usuário sem flag explícita = **exit 3, zero escritas, stderr explícito** (fail closed). O guard cobre somente `$HOME`: alvos `repo:` resolvem dentro do checkout e **não são protegidos pelo guard de HOME** — em QA exigem cópia isolada do repo antes de qualquer sync de teste.
- **Baseline:** hash SHA-256 + tamanho + modo + mtime (com precisão de nanosegundos) dos 7 globais e de `NeoGoAgents/.github/` são capturados **antes e depois** de cada rodada; o diff precisa ser zero, inclusive quando os bytes voltam ao original.
- **Globais reais:** `NEOGO_ALLOW_REAL_HOME=1` é a única exceção técnica ao guard, com autorização explícita. **`NEOGO_ALLOW_REAL_HOME=1` nunca foi usado neste pipeline.** `--sync-globals` **nunca foi executado em globais reais neste pipeline**.
- **`--check`/dry-run:** continuam podendo ler o estado real (somente leitura). O gate reporta FAIL se detectar marcador `neogo-agent-lookup-rule` em arquivo que o baseline não prevê.

### O que `--sync-globals` toca

- `~/.config/opencode/AGENTS.md`, `~/.codex/AGENTS.md` e `~/.claude/AGENTS.md`: insere ou substitui **somente** o conteúdo entre `<!-- BEGIN neogo-agent-lookup-rule -->` e `<!-- END neogo-agent-lookup-rule -->` com os bytes exatos de `templates/maestro-agent-lookup.rule.md`. Cria o arquivo se não existir; nunca apaga arquivos; preserva byte a byte todo conteúdo fora do bloco e as permissões do arquivo existente.
- `~/.claude/CLAUDE.md`: acrescenta a linha exata `@AGENTS.md` apenas se ela estiver ausente; nada mais é alterado.
- Arquivos declarados pelos adapters: cada `registration.block` de `hooks/<id>/` **ou** `integrations/<id>/` é mesclado entre os marcadores que ele mesmo define, no destino declarado (`~/...` ou `repo:...`). O código do adapter **não é copiado**: permanece no repo e é referenciado por caminho resolvido a partir do script (uma única fonte).

A operação é idempotente (reexecutar não reescreve arquivos já idênticos) e reversível: remover os blocos marcados restaura o conteúdo anterior. Marcadores parciais ou duplicados, destino inseguro ou fonte ausente geram **fail closed** antes de qualquer escrita (código 3).

**Limitações mantidas — não corrigidas (D.2):**

- o gate **isolado** não detecta `END` de `registration.block` trocado se o alvo instalado não mudou; o **instalador** barra essa escrita;
- com `HOME` real a varredura do gate consome ~1,5 GB de RSS e pode lançar `MemoryError` sob `ulimit -v 2097152`;
- marcadores em `.yaml` são textuais, **sem validação semântica**;
- matchers reais do Claude e honramento de `deny` em sessão real **não foram observados** (C.4 cobriu stdin/stdout simulado);
- paridade de núcleo/regra existe; **paridade de enforcement não foi comprovada**.

**Descoberta de adapters:** o instalador e o gate aceitam `hooks/<id>/` **e** `integrations/<id>/` contendo `target` + `registration.block`. Ambiguidade (mesmo `id` em mais de uma raiz, ou alvo duplicado/ausente na tabela `ADAPTERS`) é **fail closed**, sem escrita (`scripts/install-maestro-lookup.sh:525-526`, `scripts/check-agent-lookup.sh:320-334`).

### Status final dos 16 adapters (E.14)

A.1–C.4 e E.0–E.14 estão `[x]`; D.1/D.2 permanecem `[ ]` no QA. Os 16 adapters foram validados localmente em fixture, **sem `--sync-globals` em globais reais**.

| Modo | IDs | Superfície evidenciada |
|---|---|---|
| `hook-capable` (8) | `claude-code`, `opencode`, `codex`, `hermes`, `openclaw`, `qwen`, `zcode`, `antigravity` | registro evidenciado; pre-tool comprovado apenas em `claude-code`/`opencode`; os demais não têm interceptação de escolha provada; `codex` cobre **apenas `SessionStart`** |
| `instruction-driven` (8) | `copilot`, `gemini-cli`, `cursor`, `osaurus`, `aider`, `kimi`, `windsurf`, `vibe` | convenção fail-closed por regra, sem enforcement determinístico de runtime comprovado |

`hook-capable` **não** significa paridade de enforcement. E.0 é a infraestrutura da tabela `ADAPTERS`; E.14 consolidou a evidência (gate PASS com 16 e FAIL nas 16 remoções).

### Pré-condição: C.1–C.3 (núcleo)

A sincronização real **só é válida após as tasks C.1 (OpenCode), C.2 (Claude) e C.3 (Codex)**. Cada diretório `hooks/opencode/`, `hooks/claude/` e `hooks/codex/` deve conter ao menos um artefato e:

- `registration.block` — primeira e última linhas são um par de marcadores único; todo o resto é o conteúdo a registrar;
- `target` — exatamente uma linha com caminho relativo a `$HOME` (por exemplo `.claude/settings.json`) ou prefixo `repo:`; sem `..`.

Até que existam, o script falha fechado com mensagem explícita, inclusive no dry-run. A pré-condição C.1–C.3 vale para o **núcleo**; E.1/E.2 e os demais adapters vivem em `integrations/<id>/`. Entradas ainda não implementadas são reportadas como `PENDENTE/NA` no gate; na tabela final as 16 estão presentes. A limitação do Codex permanece declarada: superfície confirmada `[[hooks.SessionStart]]`, sem paridade de `PreToolUse` comprovada (FR-7).

**Estado final:** `--sync-globals` **nunca foi executado em globais reais neste pipeline** e `NEOGO_ALLOW_REAL_HOME=1` não foi usado. Duas violações de escopo de QA ficam registradas como incidências: globais reais gravados por re-sync indevido (conteúdo restaurado, **5 mtimes perderam a precisão sub-segundo**) e `NeoGoAgents/.github/agents/maestro-lookup.md` gravado no repo real e removido. Também houve estouro de ~22 GB no harness de E.6, encerrado e reescrito com limite de memória (ver ledger em `project-docs/neogoagents-maestro-discovery-pipeline.md`).

Códigos de saída: `0` sucesso/dry-run, `2` uso inválido ou fonte ausente, `3` falha fechada, `4` erro de E/S.

---

## Claude Code

The Agency was originally designed for Claude Code. Agents work natively
without conversion.

```bash
./scripts/install.sh --tool claude-code
```

Optional manual copy (not required): `cp -r <category>/*.md ~/.claude/agents/`.

See [claude-code/README.md](claude-code/README.md) for details.

---

## GitHub Copilot

The Agency also works natively with GitHub Copilot. Agents can be copied
directly into `~/.github/agents/` and `~/.copilot/agents/` without conversion.

```bash
./scripts/install.sh --tool copilot
```

See [github-copilot/README.md](github-copilot/README.md) for details.

---

## Antigravity

Skills are installed to `~/.gemini/config/skills/`. Each agent becomes
a separate skill prefixed with `agency-` to avoid naming conflicts.

```bash
./scripts/install.sh --tool antigravity
```

See [antigravity/README.md](antigravity/README.md) for details.

---

## Gemini CLI

Agents are packaged as Gemini CLI subagents.
Subagents are installed to `~/.gemini/agents/`.
Because the agent files are generated artifacts, run
`./scripts/convert.sh --tool gemini-cli` before installing from a fresh clone.

```bash
./scripts/convert.sh --tool gemini-cli
./scripts/install.sh --tool gemini-cli
```

See [gemini-cli/README.md](gemini-cli/README.md) for details.

---

## OpenCode

Each agent becomes a project-scoped `.md` file in `.opencode/agents/`.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool opencode
```

See [opencode/README.md](opencode/README.md) for details.

---

## OpenClaw

Each agent becomes an OpenClaw workspace containing `SOUL.md`, `AGENTS.md`,
and `IDENTITY.md`.

Before installing, generate the OpenClaw workspaces:

```bash
./scripts/convert.sh --tool openclaw
```

Then install them:

```bash
./scripts/install.sh --tool openclaw
```

See [openclaw/README.md](openclaw/README.md) for details.

---

## Cursor

Each agent becomes a `.mdc` rule file. Rules are project-scoped — run the
installer from your project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool cursor
```

See [cursor/README.md](cursor/README.md) for details.

---

## Aider

All agents are consolidated into a single `CONVENTIONS.md` file that Aider
reads automatically when present in your project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool aider
```

See [aider/README.md](aider/README.md) for details.

---

## Windsurf

All agents are consolidated into a single `.windsurfrules` file for your
project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool windsurf
```

See [windsurf/README.md](windsurf/README.md) for details.

---

## Kimi Code

Each agent is converted to a Kimi Code CLI agent specification (YAML format with
separate system prompt files). Agents are installed to `~/.config/kimi/agents/`.

Because the Kimi agent files are generated from the source Markdown, run
`./scripts/convert.sh --tool kimi` before installing from a fresh clone.

```bash
./scripts/convert.sh --tool kimi
./scripts/install.sh --tool kimi
```

### Usage

After installation, use an agent with the `--agent-file` flag:

```bash
kimi --agent-file ~/.config/kimi/agents/frontend-developer/agent.yaml
```

Or in a specific project:

```bash
cd /your/project
kimi --agent-file ~/.config/kimi/agents/frontend-developer/agent.yaml \
     --work-dir /your/project
```

See [kimi/README.md](kimi/README.md) for details.

---

## Qwen Code

Each agent becomes a project-scoped `.md` SubAgent file in `.qwen/agents/`.

From a fresh clone, generate the Qwen files first:

```bash
./scripts/convert.sh --tool qwen
```

Then install them from your project root:

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool qwen
```

See [qwen/README.md](qwen/README.md) for details.

---

## Codex

Each agent is converted into a standalone Codex custom agent TOML file and
installed to `~/.codex/agents/`.

Because Codex uses generated TOML files rather than the source Markdown
directly, run the converter before installing from a fresh clone:

```bash
./scripts/convert.sh --tool codex
./scripts/install.sh --tool codex
```

See [codex/README.md](codex/README.md) for details.
