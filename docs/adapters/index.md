# Adapters

How NeoGoAgents installs into each supported agentic coding tool: formats,
destinations, the Maestro lookup registration and per-tool notes. Adapter sources
live in `adapters/<id>/` and `hooks/<id>/`; this page and `docs/adapters/<id>.md`
document them.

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
- **[Mistral Vibe](vibe.md)** — `.toml` agents + prompt files generated in `vibe/`
- **Osaurus** -- `SKILL.md` skills generated in `osaurus/`
- **[Hermes](hermes.md)** -- lazy-router plugin generated in `hermes/`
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
| `openclaw` | `openclaw-workspace` | `.openclaw/neogoagents/{slug}/SOUL.md`, `.openclaw/neogoagents/{slug}/AGENTS.md`, `.openclaw/neogoagents/{slug}/IDENTITY.md` | — |
| `windsurf` | `windsurf-rules` | — | `.windsurfrules` |
| `hermes` | `hermes-router-plugin` | `.hermes/plugins/neogoagents-router` | — |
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

## Status line per harness

A user-scope install also sets up a status line (model, % context, 5h/7d quota with
reset, folder and branch) in every harness that has a mechanism for one, never
overwriting a status line you configured (`--replace-statusline` opts in). What each
harness supports, with the official source and the date it was checked:
**[Status line per harness](statusline.md)**.

## Runtime services and technique docs

These are **not** harness adapters and have no `tools.json` id: `aa` must not render
them as per-agent files. They are registered separately so the stack has one owner.

- **[Canonical stack](canonical-stack.md)** — the installed runtime services:
  `codebase-memory-mcp` (`--no-hooks`, output cap), `litellm`, `memanto`, `zvec`,
  `LocalAI`, `koon-mcp` and `GhidraMCP`. BYOK only; `setup.sh` is a read-only preflight.
- **[Techniques and fallbacks](technique-fallbacks.md)** — documented, not installed:
  `Graft`, `graphify`, `Understand-Anything`, `milvus`, `OmniRoute` (memory OFF),
  `freellmapi`, and protocol references for the Maestro ledger.
- **[Paperclip](paperclip.md)** — self-hosted interface base: goals, budgets with a
  hard stop and an audit trail. Maestro stays the brain and the ledger stays unique.
- **[OpenMausBot](openmausbot.md)** — chat-first alternative that consumes the
  existing `skill-md` output; no new persona and no automatic OpenCode coverage.
- **[Context7](context7.md)** — hosted library-docs MCP with a narrow call scope:
  Free plan, no code or secrets in queries, experimental tools off, no `ctx7 setup`.

## Quick Install

```bash
# Default: all 13 user-scope tools (9 user+project + 4 user-only)
./scripts/install.sh
./scripts/install.sh --scope user --dry-run   # exact destinations, no writes

# Project scope: all 12 project-scope tools (9 user+project + 3 project-only)
cd /your/project
./scripts/install.sh --scope project

# One tool at a time, with an explicit scope
./scripts/install.sh --tool claude-code --scope user
./scripts/install.sh --tool opencode --scope project
./scripts/install.sh --tool cursor --scope project

# Converted tools generate their integration files on demand during install
./scripts/install.sh --tool gemini-cli --scope user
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

An install renders each converted tool's files into a scratch directory of its
own (under `$TMPDIR`, removed when the install ends), so installing never writes
into the checkout. Only `--convert-only` writes the checked-out `adapters/`
tree, without installing anything:

```bash
./scripts/install.sh --convert-only
./scripts/install.sh --tool codex --convert-only   # just one tool
```

---

## Maestro lookup: registered by the selected tool

`scripts/install.sh` owns both agent files and the Maestro lookup registration.
For each selected `(tool, scope)` it renders the rule, adapter and companion
operations for that tool only; `--dry-run` prints the exact plan before any
write. There is no second installer and no separate global sync step: a
`--tool` install writes only inside the chosen scope (user destinations under
`$HOME`, project destinations under the current project directory).

Adapter discovery accepts `hooks/<id>/` and `adapters/<id>/` containing
`target` + `registration.block`. Ambiguous ids or targets absent from the
adapter table fail closed. The read-only gate (`scripts/check-agent-lookup.sh`)
checks the same table and detects drift outside the selected `(tool, scope)`.
Python, when needed, runs through `uvx python`.

### Registration contract (per resource)

An adapter directory registers one resource per file set: `registration.block`,
`target`, `install-dir`, `resource` for the lookup, and the same names prefixed
with `artifacts.` for the artifacts adapter. Its BEGIN/END marker name ends with
`-<resource>`. The installer has no harness names: how it merges a block comes
only from the block and the target's file type.

- **Scope.** The lookup follows its table entry (`~/` user or `repo:` project).
  The artifacts registration is **always user scope**, whatever the lookup's:
  `artifacts.target` (default: the lookup `target`) and `artifacts.install-dir`
  must be `~/` paths, and it is written in every install run of the tool.
- **Install dir.** Each resource has its own `install-dir` (for example
  `~/.claude/neogo-artifacts`), never inside another resource's; there is no
  fallback to the lookup one. `--uninstall-<resource>` removes that directory
  whole when a component of it is named `neogo-*`. A block that cites
  `@NEOGO_INSTALL_DIR@` needs an `install-dir`, and the other way round.
- **JSON targets.** The block is a JSON object fragment between its marker keys,
  merged along its own shape: an object recurses, so the event container can sit
  anywhere (`hooks.<event>`, `hooks.events.<event>`) with sibling flags; a scalar
  is set (a flag the harness needs, such as `"version": 1` or `hooks.enabled`,
  and left in place on uninstall), except a `true` over the user's `false`: that
  flag stays `false`, the registration is still written, and the install warns on
  stderr that it stays inactive until the user sets it; an array keeps the user's items and replaces
  the registration's own. An object item is owned through `"neogo": "<resource>"`,
  on the group or, when the harness validates groups strictly, on a nested hook
  object (`hooks[]`); the BEGIN/END markers go on that same object. A string
  item (for example `"plugins": {"load": {"paths": ["@NEOGO_INSTALL_DIR@"]}}`)
  is appended once and removed on uninstall; it must contain `neogo`.
- **YAML targets** (`.yaml`, `.yml`). Every block line is a YAML comment (`# `;
  an empty line is `#`), so the file stays valid. A line
  `# neogo-append <dotted.path> <value>` appends `<value>` to the block-style
  list at that path (created when missing; `[]` is accepted) and the uninstall
  removes it; the value must contain `neogo`.
- **Other targets** (Markdown, TOML, JS) take the block byte for byte between
  its markers, with the comment syntax of the file type.

Reinstalling changes no byte; `--uninstall-lookup` and `--uninstall-artifacts`
each remove only their own registration, values and install dir, and keep the
user's entries.

### Adapter coverage (16 ids)

| Mode | IDs | Evidenced surface |
|---|---|---|
| `hook-capable` (8) | `claude-code`, `opencode`, `codex`, `hermes`, `openclaw`, `qwen`, `zcode`, `antigravity` | registration evidenced; a pre-tool hook that decides the delegation exists in `claude-code` (`PreToolUse` on the `Agent`/`Task` tools), `opencode` (plugin `execute.before` hook on the subagent tool, by `input.agent`) and `codex` (`PreToolUse` on `spawn_agent`, since v2.37.5); the others have no proven interception of the agent choice |
| `instruction-driven` (8) | `copilot`, `gemini-cli`, `cursor`, `osaurus`, `aider`, `kimi`, `windsurf`, `vibe` | fail-closed convention by rule, with no proven deterministic runtime enforcement |

`hook-capable` does **not** mean enforcement parity. The 16 adapters were
validated against fixtures; this table describes registration evidence, not a
guarantee of runtime interception.

### Known limitations (QA)

- Markers in `.yaml` are textual, **with no semantic validation**; partial or
  duplicated markers fail closed before any write.
- Claude's real matchers and `deny` being honored in a real session **were not
  observed** (C.4 covered simulated stdin/stdout).
- Core/rule parity exists; **enforcement parity was not proven**.
- Historical QA incidents (including wrong writes that were already restored)
  are recorded in the ledger at
  `project-docs/neogoagents-maestro-discovery-pipeline.md`.

---

## Claude Code

The agent sources use the Claude Code format, so they install without
conversion. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool claude-code --scope user
# Project copy: ./scripts/install.sh --tool claude-code --scope project
```

See [claude-code.md](claude-code.md) for details.

---

## GitHub Copilot

Agents also install into GitHub Copilot without conversion, to
`~/.github/agents/` and `~/.copilot/agents/`.
This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool copilot --scope user
# Project copy: ./scripts/install.sh --tool copilot --scope project
```

See [github-copilot.md](github-copilot.md) for details.

---

## Antigravity

Skills are installed to `~/.gemini/config/skills/` in the default `user` scope.
Each agent becomes a separate skill prefixed with `agency-` to avoid naming
conflicts. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool antigravity --scope user
# Project copy: ./scripts/install.sh --tool antigravity --scope project
```

See [antigravity.md](antigravity.md) for details.

---

## Gemini CLI

Agents are packaged as Gemini CLI subagents.
Subagents are installed to `~/.gemini/agents/`.
The installer generates the agent files on demand, so a fresh clone needs no
separate conversion step.

```bash
./scripts/install.sh --tool gemini-cli --scope user
# Project copy: ./scripts/install.sh --tool gemini-cli --scope project
```

See [gemini-cli.md](gemini-cli.md) for details.

---

## OpenCode

Each agent becomes a `.md` file. `user` scope writes to
`~/.config/opencode/agents/`; `project` scope writes to `.opencode/agents/` in
the current project. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool opencode --scope user
cd /your/project && /path/to/NeoGoAgents/scripts/install.sh --tool opencode --scope project
```

See [opencode.md](opencode.md) for details.

---

## OpenClaw

Each agent becomes an OpenClaw workspace containing `SOUL.md`, `AGENTS.md`,
and `IDENTITY.md`.

The installer generates the OpenClaw workspaces on demand:

```bash
./scripts/install.sh --tool openclaw --scope user
```

OpenClaw is `user-only`; `--scope project` warns and skips it.

See [openclaw.md](openclaw.md) for details.

---

## Cursor

Each agent becomes a `.mdc` rule file. Rules are project-scoped — run the
installer from your project root.

```bash
cd /your/project && /path/to/NeoGoAgents/scripts/install.sh --tool cursor --scope project
```

Cursor is `project-only`; it is skipped by the default `user` scope.

See [cursor.md](cursor.md) for details.

---

## Aider

All agents are consolidated into a single `CONVENTIONS.md` file that Aider
reads automatically when present in your project root.

```bash
cd /your/project && /path/to/NeoGoAgents/scripts/install.sh --tool aider --scope project
```

Aider is `project-only`; it is skipped by the default `user` scope.

See [aider.md](aider.md) for details.

---

## Windsurf

All agents are consolidated into a single `.windsurfrules` file for your
project root.

```bash
cd /your/project && /path/to/NeoGoAgents/scripts/install.sh --tool windsurf --scope project
```

Windsurf is `project-only`; it is skipped by the default `user` scope.

See [windsurf.md](windsurf.md) for details.

---

## Kimi Code

Each agent is converted to a Kimi Code CLI agent specification (YAML format with
separate system prompt files). Agents are installed to `~/.config/kimi/agents/`.

The installer generates the Kimi agent files on demand:

```bash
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

See [kimi.md](kimi.md) for details.

---

## Qwen Code

Each agent becomes a `.md` SubAgent file: `user` scope writes to
`~/.qwen/agents/`, `project` scope writes to `.qwen/agents/` in the current
project. This tool supports both scopes (`user+project`).

The installer generates the Qwen files on demand; install them in the chosen scope:

```bash
./scripts/install.sh --tool qwen --scope user
cd /your/project && /path/to/NeoGoAgents/scripts/install.sh --tool qwen --scope project
```

See [qwen.md](qwen.md) for details.

---

## Codex

Each agent is converted into a standalone Codex custom agent TOML file and
installed to `~/.codex/agents/`.

Codex uses generated TOML files rather than the source Markdown directly; the
installer generates them on demand:

```bash
./scripts/install.sh --tool codex --scope user
# Project copy: ./scripts/install.sh --tool codex --scope project
```

See [codex.md](codex.md) for details.
