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

Paths are relative to the user's home (`--scope user`) or the current project
root (`--scope project`). `install.sh --tool <id> --scope <user|project>` writes
to these locations; none of them is mandatory, and each harness reads its own
standard location. `tools.json` is the source of truth for the ids, formats and
scope eligibility below. Only `user` and `project` are supported in this release.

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

### Tool classes and scope

`tools.json` declares `scope.user` and `scope.project` for each id. That yields
three classes; the installer uses the catalog, not tool detection, to pick what
to install.

| Class | Count | IDs | Default `user` | `--scope project` |
|---|---:|---|---|---|
| `user+project` | 9 | `claude-code`, `codex`, `gemini-cli`, `copilot`, `qwen`, `opencode`, `antigravity`, `vibe`, `zcode` | installed to the user paths above | installed to the project paths above |
| `project-only` | 3 | `cursor`, `aider`, `windsurf` | skipped with a warning | installed |
| `user-only` | 4 | `osaurus`, `kimi`, `openclaw`, `hermes` | installed | skipped with a warning |

- A bare `./scripts/install.sh` means `--scope user`: 13 tools (9 `user+project`
  plus 4 `user-only`); the 3 `project-only` tools are not installed.
- `./scripts/install.sh --scope project` installs 12 tools (9 `user+project`
  plus 3 `project-only`); the 4 `user-only` tools are not installed.
- `--tool <id>` installs only that tool. Combine it with `--scope` to choose the
  destination: `--tool opencode --scope user` and `--tool opencode --scope project`
  write to different paths. A tool that cannot write in the chosen scope is
  warned and skipped, never silently redirected.
- `--dry-run` prints the exact destinations and Maestro registration plan before
  any write; `--path` overrides the shared destination and wins over per-tool env vars.
- In adapter contracts, a `repo:` target is a project-scope destination and a
  `~/...` target is a user-scope destination. The installer and the read-only
  gate (`scripts/check-agent-lookup.sh`) validate the same target table.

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
# Default: all 13 user-scope tools (9 user+project + 4 user-only)
./scripts/install.sh
./scripts/install.sh --scope user --dry-run   # exact destinations, no writes

# Project scope: all 12 project-scope tools (9 user+project + 3 project-only)
cd /your/project
./scripts/install.sh --scope project

# One tool at a time, with an explicit scope
./path/to/agency-agents/scripts/install.sh --tool claude-code --scope user
./path/to/agency-agents/scripts/install.sh --tool opencode --scope project
./scripts/install.sh --tool cursor --scope project

# Gemini CLI needs generated integration files on a fresh clone
./scripts/convert.sh --tool gemini-cli
./scripts/install.sh --tool gemini-cli --scope user

# Qwen Code also needs generated SubAgent files on a fresh clone
./scripts/convert.sh --tool qwen
./scripts/install.sh --tool qwen --scope project
```

For `project-only` tools (`cursor`, `aider`, `windsurf`) run the installer from
the target project root with `--scope project`. For `user-only` tools
(`osaurus`, `kimi`, `openclaw`, `hermes`) use the default `user` scope.

If you install OpenClaw and the gateway is already running, restart it after installation:

```bash
openclaw gateway restart
```

## Regenerating Integration Files

If you add or modify agents, regenerate all integration files:

```bash
./scripts/convert.sh
```

---

## Maestro lookup: registered by the selected tool

`scripts/install.sh` owns both agent files and the Maestro lookup registration.
For each selected `(tool, scope)` it renders the rule, adapter and companion
operations for that tool only; `--dry-run` prints the exact plan before any
write. There is no second installer and no separate global sync step: a
`--tool` install writes only inside the chosen scope (user destinations under
`$HOME`, project destinations under the current project directory).

Adapter discovery accepts `hooks/<id>/` and `integrations/<id>/` containing
`target` + `registration.block`. Ambiguous ids or targets absent from the
adapter table fail closed. The read-only gate (`scripts/check-agent-lookup.sh`)
checks the same table and detects drift outside the selected `(tool, scope)`.
Python, when needed, runs through `uvx python`.

### Adapter coverage (16 ids)

| Modo | IDs | Superfície evidenciada |
|---|---|---|
| `hook-capable` (8) | `claude-code`, `opencode`, `codex`, `hermes`, `openclaw`, `qwen`, `zcode`, `antigravity` | registro evidenciado; pre-tool comprovado apenas em `claude-code`/`opencode`; os demais não têm interceptação de escolha provada; `codex` cobre **apenas `SessionStart`** |
| `instruction-driven` (8) | `copilot`, `gemini-cli`, `cursor`, `osaurus`, `aider`, `kimi`, `windsurf`, `vibe` | convenção fail-closed por regra, sem enforcement determinístico de runtime comprovado |

`hook-capable` **não** significa paridade de enforcement. Os 16 adapters foram
validados em fixture; esta tabela descreve evidência de registro, não uma
garantia de interceptação em runtime.

### Known limitations (QA)

- Marcadores em `.yaml` são textuais, **sem validação semântica**; marcadores
  parciais/duplicados falham fechado antes de qualquer escrita.
- Matchers reais do Claude e honramento de `deny` em sessão real **não foram
  observados** (C.4 cobriu stdin/stdout simulado).
- Existe paridade de núcleo/regra; **paridade de enforcement não foi comprovada**.
- Incidências históricas de QA (incluindo gravações indevidas já restauradas)
  ficam registradas no ledger em
  `project-docs/neogoagents-maestro-discovery-pipeline.md`.

---

## Claude Code

The Agency was originally designed for Claude Code. Agents work natively
without conversion. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool claude-code --scope user
# Project copy: ./scripts/install.sh --tool claude-code --scope project
```

Optional manual copy (not required): `cp -r <category>/*.md ~/.claude/agents/`.

See [claude-code/README.md](claude-code/README.md) for details.

---

## GitHub Copilot

The Agency also works natively with GitHub Copilot. Agents can be copied
directly into `~/.github/agents/` and `~/.copilot/agents/` without conversion.
This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool copilot --scope user
# Project copy: ./scripts/install.sh --tool copilot --scope project
```

See [github-copilot/README.md](github-copilot/README.md) for details.

---

## Antigravity

Skills are installed to `~/.gemini/config/skills/` in the default `user` scope.
Each agent becomes a separate skill prefixed with `agency-` to avoid naming
conflicts. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool antigravity --scope user
# Project copy: ./scripts/install.sh --tool antigravity --scope project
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
./scripts/install.sh --tool gemini-cli --scope user
# Project copy: ./scripts/install.sh --tool gemini-cli --scope project
```

See [gemini-cli/README.md](gemini-cli/README.md) for details.

---

## OpenCode

Each agent becomes a `.md` file. `user` scope writes to
`~/.config/opencode/agents/`; `project` scope writes to `.opencode/agents/` in
the current project. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool opencode --scope user
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool opencode --scope project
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
./scripts/install.sh --tool openclaw --scope user
```

OpenClaw is `user-only`; `--scope project` warns and skips it.

See [openclaw/README.md](openclaw/README.md) for details.

---

## Cursor

Each agent becomes a `.mdc` rule file. Rules are project-scoped — run the
installer from your project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool cursor --scope project
```

Cursor is `project-only`; it is skipped by the default `user` scope.

See [cursor/README.md](cursor/README.md) for details.

---

## Aider

All agents are consolidated into a single `CONVENTIONS.md` file that Aider
reads automatically when present in your project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool aider --scope project
```

Aider is `project-only`; it is skipped by the default `user` scope.

See [aider/README.md](aider/README.md) for details.

---

## Windsurf

All agents are consolidated into a single `.windsurfrules` file for your
project root.

```bash
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool windsurf --scope project
```

Windsurf is `project-only`; it is skipped by the default `user` scope.

See [windsurf/README.md](windsurf/README.md) for details.

---

## Kimi Code

Each agent is converted to a Kimi Code CLI agent specification (YAML format with
separate system prompt files). Agents are installed to `~/.config/kimi/agents/`.

Because the Kimi agent files are generated from the source Markdown, run
`./scripts/convert.sh --tool kimi` before installing from a fresh clone.

```bash
./scripts/convert.sh --tool kimi
./scripts/install.sh --tool kimi --scope user
```

Kimi is `user-only`; `--scope project` warns and skips it.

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

Each agent becomes a `.md` SubAgent file: `user` scope writes to
`~/.qwen/agents/`, `project` scope writes to `.qwen/agents/` in the current
project. This tool supports both scopes (`user+project`).

From a fresh clone, generate the Qwen files first:

```bash
./scripts/convert.sh --tool qwen
```

Then install them in the chosen scope:

```bash
./scripts/install.sh --tool qwen --scope user
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool qwen --scope project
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
./scripts/install.sh --tool codex --scope user
# Project copy: ./scripts/install.sh --tool codex --scope project
```

See [codex/README.md](codex/README.md) for details.
