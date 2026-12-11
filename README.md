# NeoGoAgents

> 283 specialist AI agents, the Maestro orchestrator and a set of skills, installed into the coding agent you already use: Claude Code, Codex, OpenCode, Gemini CLI and 12 others.

[![Version](https://img.shields.io/github/v/tag/rosaldo/NeoGoAgents?label=version)](https://github.com/rosaldo/NeoGoAgents/tags)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

## What it is

- **Agent roster.** 283 agents in 18 divisions (`agents/<division>/*.md`), each a Markdown persona with a mission, rules, deliverables and a workflow. One source, converted on install into the format of each supported tool.
- **Maestro.** A pipeline orchestrator agent (`agents/specialized/agents-orchestrator.md`, slug `maestro`) that delegates to the specialists, enforces QA gates and keeps its state in a ledger file on disk.
- **Agent lookup.** Delegation goes through an exact-name lookup in the generated index (`agents/agents.index.json`). An unknown agent name is refused, never guessed. In Claude Code, Codex and opencode a pre-tool hook enforces this; in the other 13 tools only the installed rule does.
- **Skills.** 12 skills under `skills/` (Maestro, motion graphics, reverse engineering and more), installed for Claude Code.
- **Artifact management.** `neogo-artifacts` keeps every scratch file, cache and worktree of an agent session under one managed root and cleans it up when the session ends.
- **quant-engine.** A Go library for running trading strategies with hard risk limits (`skills/quant-engine/`). Optional; nothing else depends on it.

## Quick start

```bash
git clone https://github.com/rosaldo/NeoGoAgents.git
cd NeoGoAgents
./scripts/install.sh --tool claude-code --dry-run   # print the plan, write nothing
./scripts/install.sh --tool claude-code             # install for Claude Code, user scope
```

In Claude Code, delegate to an agent by its `name:` (for example `Backend Architect`), or run `/maestro` to make the main session the orchestrator.

A bare `./scripts/install.sh` opens an interactive wizard in a terminal and installs every tool available in the user scope.

## Requirements

- Bash 3.2+ on Linux or macOS, or Git Bash / WSL on Windows.
- [`uv`](https://docs.astral.sh/uv/): the installer's Python steps and the agent lookup run through `uvx`.
- Node.js, for the hook adapters (`.mjs` files) of the tools that use them.
- `curl`, when a skill downloads a prebuilt binary.
- Linux for process management in `neogo-artifacts` (it reads `/proc`).
- Go 1.26+ only to build or test `skills/quant-engine` (`go.mod`: `go 1.26.0`).

## Supported tools

`adapters/tools.json` is the source of truth for ids, scopes and destinations. Lookup enforcement comes from `adapters/maestro-adapters.json`: **pre-tool hook** = a hook decides every delegation; **rule (registered)** = `hook-capable` registration, but no proven pre-tool hook, so only the installed rule enforces it; **rule** = `instruction-driven`, installed rule only.

| `--tool` | Tool | User scope | Project scope | Lookup enforcement |
|---|---|---|---|---|
| `claude-code` | Claude Code | yes | yes | pre-tool hook |
| `codex` | Codex | yes | yes | pre-tool hook |
| `gemini-cli` | Gemini CLI | yes | yes | rule |
| `copilot` | GitHub Copilot | yes | yes | rule |
| `qwen` | Qwen Code | yes | yes | rule (registered) |
| `cursor` | Cursor | no | yes | rule |
| `opencode` | opencode | yes | yes | pre-tool hook |
| `osaurus` | Osaurus | yes | no | rule |
| `aider` | Aider | no | yes | rule |
| `antigravity` | Antigravity | yes | yes | rule (registered) |
| `kimi` | Kimi | yes | no | rule |
| `openclaw` | OpenClaw | yes | no | rule (registered) |
| `windsurf` | Windsurf | no | yes | rule |
| `hermes` | Hermes | yes | no | rule (registered) |
| `vibe` | Mistral Vibe | yes | yes | rule |
| `zcode` | ZCode | yes | yes | rule (registered) |

Per-tool notes, destinations and formats: [docs/adapters/index.md](docs/adapters/index.md) and `docs/adapters/<tool>.md` (for example [docs/adapters/claude-code.md](docs/adapters/claude-code.md)). Hook adapters: [docs/hooks/](docs/hooks/).

## Installing

`scripts/install.sh` converts the agents into each selected tool's format and copies the result to that tool's config directory, in one step. Run `./scripts/install.sh --help` for the full reference.

### Scope

| Flag | Installs into |
|---|---|
| `--scope user` (default) | the tool's user-wide config, under `$HOME` (13 tools) |
| `--scope project` | the current directory (12 tools) |

A tool outside the chosen scope gets no agents and no lookup registration (a warning says so), never a redirected destination. Given with `--tool`, it still gets its artifacts registration, which is always user scope.

### Selection

Selections compose; an empty selection means everything in the scope.

```bash
./scripts/install.sh --tool claude-code,opencode
./scripts/install.sh --tool claude-code --division engineering,security
./scripts/install.sh --tool cursor --scope project --agent frontend-developer,ui-designer
./scripts/install.sh --list tools      # the 16 tool ids
./scripts/install.sh --list teams      # the 18 divisions with agent counts
./scripts/install.sh --list agents
```

### Pick agents from a file

`--agents-file <path>` reads one agent per line, by slug or by name (case-insensitive). `#` starts a comment, on its own line or after a name; blank lines are ignored. An unknown name stops the install with an error.

```text
# my-agents.txt
frontend-developer
backend-architect
# Names work too (case-insensitive):
Penetration Tester
```

```bash
./scripts/install.sh --tool claude-code --agents-file my-agents.txt
```

### Destination

- `--path <dir>` overrides the destination of every selected tool (one shared directory).
- Without `--path`, these variables override the `tools.json` destinations: `CLAUDE_CONFIG_DIR`, `COPILOT_AGENT_DIR`, `CURSOR_RULES_DIR`, `GEMINI_AGENTS_DIR`, `OPENCODE_AGENTS_DIR`, `OPENCLAW_DIR`, `QWEN_AGENTS_DIR`, `ZCODE_AGENTS_DIR`, `CODEX_AGENTS_DIR`, `OSAURUS_SKILLS_DIR`, `HERMES_HOME`, `HERMES_PLUGIN_DIR`, `VIBE_HOME`.
- `OPENCODE_BIN` points the installer's OpenCode version check at a specific binary.

### Behavior

| Flag | Effect |
|---|---|
| `--dry-run` | print the plan and exit without writing |
| `--interactive` / `--no-interactive` | force or skip the wizard (default: wizard when run in a terminal) |
| `--parallel`, `--jobs N` | install tools in parallel (default jobs: `nproc` or 4) |
| `--convert-only` | regenerate the converted files of the selected tools under `adapters/` and exit |

Exit codes: `0` installed, `1` error, `2` usage, `3` installed but a Claude Code skill or a `$HOME/bin` file was refused (a file NeoGoAgents did not install holds its name, or a skill binary could not be installed).

### What gets installed

The install is a copy: nothing points back into the repository. Example plan for Claude Code (`--tool claude-code --dry-run`, `HOME` shortened to `~`):

```text
    - claude-code
      -> ~/.claude/agents/{slug}.md
      -> ~/.claude/AGENTS.md  (rule claude-code; append block)
      -> ~/.claude/CLAUDE.md  (import Claude; append missing line)
      -> ~/.claude/neogo-maestro-lookup/hook.mjs  (resource hook.mjs; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/intercept.mjs  (resource intercept.mjs; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/decide.mjs  (resource decide.mjs; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/harness.json  (resource harness.json; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/agent-lookup.py  (resource agent-lookup.py; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/agents.index.json  (resource agents.index.json; copy/rewrite)
      -> ~/.claude/neogo-maestro-lookup/VERSION  (resource VERSION; copy/rewrite)
      -> ~/.claude/neogo-artifacts/artifacts.mjs  (resource artifacts.mjs; copy/rewrite)
      -> ~/.claude/settings.json  (adapter claude-code artifacts (hook-capable via hooks/claude); JSON merge of the neogo entry (with markers))
  11 operations planned, 0 written
      ~/bin/neogo-artifacts + claude (wrapper)
```

For Claude Code the skills are also copied to `~/.claude/skills/<slug>/`, only for skills whose owning agent is selected. Agents whose core was split into `<agent>.reference.md` are installed with the reference inlined.

### Updating and uninstalling

Update by pulling the repository and running the same install command again.

```bash
./scripts/install.sh --uninstall-lookup --dry-run      # show what would be removed
./scripts/install.sh --uninstall-lookup                # Maestro lookup adapter of the selected tools
./scripts/install.sh --uninstall-artifacts             # neogo-artifacts, wrappers and artifacts hooks
```

Neither flag removes the installed agent files or skills. Details: [docs/artifacts.md](docs/artifacts.md#uninstalling).

## Agent lookup

The lookup CLI resolves one exact agent, offline, with no writes:

```bash
uvx python scripts/agent-lookup.py --name maestro          # by slug or name: prints the index entry as JSON
uvx python scripts/agent-lookup.py --query "<text>"        # search
```

An unknown name exits `2` with no suggestion. The installed rule ([adapters/maestro-agent-lookup.rule.md](adapters/maestro-agent-lookup.rule.md)) tells the agent to run the lookup before any delegation and to treat a failed lookup as a block. In the three tools with a pre-tool hook (Claude Code, Codex, opencode; see [Supported tools](#supported-tools)), the hook checks every delegation: an indexed agent or one of the tool's own built-in agents (listed in `hooks/<tool>/harness.json`) is allowed, anything else is denied. The index is generated by `scripts/build-agent-index.py`; `scripts/check-agent-lookup.sh` checks the adapters.

## Maestro

Maestro runs a development pipeline in phases (PM, Architecture, Dev/QA loop, Integration), delegates each task to a specialist and records every transition in `project-docs/<project>-pipeline.md`, so a new session resumes from the ledger instead of the chat history.

- As a subagent: delegate to `maestro`.
- In the main session (Claude Code): run the `/maestro` skill.
- In OpenCode: Maestro is installed as a `primary` agent (`opencode_mode: primary` in its source) and shows up in the agent selector; every other agent is a subagent.

## Skills

| Skill | What it does |
|---|---|
| `ai-short-drama` | Turn a story into an episodic AI short drama: episodes, locked character looks, storyboard, voice lines |
| `blender` | Blender asset work (modeling, lookdev, rigging, rendering, QA) with screenshot-backed checks |
| `clone-app` | Clean-room rebuild of an app's features and flows, parity score, rebrand before launch |
| `direct-communication` | Action-first, ADHD-friendly replies (opt-in per session) |
| `founder` | Pressure-test a business idea with board lenses and unit economics |
| `game-modding` | Mod single-player/offline games the user owns; never anti-cheat or DRM |
| `gamedev` | Route a game-development request to one engine and a minimal set of tasks |
| `google-cloud` | Google Cloud onboarding, auth and design with check-before-mutate |
| `instagram` | Write and audit Reels and carousels; read account insights |
| `lead-gen-maps` | Local-business lead lists from terms-compliant map sources, LGPD-aware |
| `maestro` | Wear the Maestro persona in the main session |
| `marketing` | Product marketing from one shared context file, evidence for every claim |
| `minimal-change` | The smallest complete change, then a plain-language review |
| `motion-studio` | Short motion-graphics videos rendered from code |
| `neogo-update` | Gate new or changed forks from the forks-index and write a priced proposal for the owner to decide; never integrates |
| `reverse-api` | Typed API client from a redacted HAR of an authorised session |
| `reverse-engineering` | Reverse engineer shipped binaries and packages from runtime evidence |
| `strategy-council` | A three-round lens council on one hard business decision |
| `teaching` | Teach from current understanding to a goal, one checked reasoning step at a time |
| `video-analysis` | Shot-by-shot analysis of a reference video and a remake plan |
| `video-studio` | Whole video production from a brief, staged with cost and approval gates |
| `voice` | On-device speech and transcription (Moonshine), local dubbing backend |
| `youtube` | YouTube scripts, packaging and channel strategy |

Each skill is `skills/<slug>/SKILL.md`. The installer copies skills for Claude Code only, and only when their owning agent is part of the selection.

## quant-engine

`skills/quant-engine` is a Go module (`github.com/rosaldo/NeoGoAgents/skills/quant-engine`): a library that sizes trades from a risk budget, places exchange stops, enforces drawdown limits and keeps a strategy in paper mode until its gates pass. It contains no trading strategy and ships no binary; strategies live in their own repositories and import it. It is not installed as a skill. See [skills/quant-engine/README.md](skills/quant-engine/README.md).

## Artifact management

`neogo-artifacts` (`scripts/artifacts.sh`, installed as `$HOME/bin/neogo-artifacts`) keeps every scratch directory, cache, sandbox and worktree of an agent session under one managed root (default `${XDG_STATE_HOME:-$HOME/.local/state}/neogo-artifacts`). It tags the processes a session starts, stops them when the session or subagent ends, and reaps what nothing alive owns. A user-scope install also adds one wrapper per harness binary in `$HOME/bin` (for example `$HOME/bin/claude`) that runs the harness as a managed session, and hook adapters that ask `neogo-artifacts policy` before a shell command runs.

```bash
neogo-artifacts status                     # what exists, and its state
neogo-artifacts reap --older-than 3600     # reclaim ended/expired entries
neogo-artifacts exec -- <command>          # run a command as a managed session
```

Process management needs Linux (`/proc`). Layout, commands, exit codes, the shell policy, wrappers, uninstalling and per-harness hook coverage: [docs/artifacts.md](docs/artifacts.md).

## Agent catalog

The full list, with one-line descriptions, is generated into [docs/CATALOG.md](docs/CATALOG.md) by `scripts/gen-catalog.py`. Divisions are defined in `agents/divisions.json`.

| Division | Agents | Division | Agents |
|---|---|---|---|
| academic | 6 | paid-media | 7 |
| design | 10 | product | 5 |
| engineering | 64 | project-management | 7 |
| finance | 6 | research | 1 |
| game-development | 21 | sales | 10 |
| gis | 13 | security | 13 |
| healthcare | 3 | spatial-computing | 6 |
| marketing | 36 | specialized | 60 |
| support | 6 | testing | 9 |

Worked multi-agent examples: [docs/examples/](docs/examples/README.md). The NEXUS coordination strategy: [docs/strategy/](docs/strategy/QUICKSTART.md).

## Repository layout

```text
agents/     agent sources by division, divisions.json, agents.index.json (generated)
skills/     skills (one SKILL.md each) and the quant-engine Go module
adapters/   tools.json, maestro-adapters.json, the lookup rule and per-tool adapter files
hooks/      lookup and artifacts hook adapters per tool
scripts/    install.sh, artifacts.sh, agent-lookup.py, generators, checks, commit.sh
tests/      installer, converter, lookup, artifacts and skill tests
docs/       CATALOG.md, artifacts.md, adapters/, hooks/, examples/, strategy/
```

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for the agent template and design rules. In short:

- Commits go through `scripts/commit.sh <type> "<message>"`, which runs the full gate (the checks under `scripts/`, every test under `tests/`, and `go vet`/`go test` when `skills/quant-engine/` changes), bumps `VERSION` and regenerates `CHANGELOG.md`.
- `scripts/check-context.sh --strict-core` keeps each agent description at 140 characters or less, all descriptions at 28,000 characters or less, agent cores at 12,000 bytes or less (larger cores are split into `<agent>.reference.md`), and `docs/CATALOG.md` in sync.
- Python runs through `uvx` only (`uvx <tool>`, `uvx python …`); `scripts/check-python-tooling.py` enforces it.
- `tests/test-convert-outputs.sh` fails on converter output drift; regenerate `tests/fixtures/convert-outputs.sha256` with `--update` in the same commit.

## Versioning

Semantic versioning. The current version is in [VERSION](VERSION); [CHANGELOG.md](CHANGELOG.md) is generated from git by `scripts/gen-changelog.sh`. Security policy: [SECURITY.md](SECURITY.md).

## License

MIT, see [LICENSE](LICENSE). NeoGoAgents is a fork of [msitarzewski/agency-agents](https://github.com/msitarzewski/agency-agents).
