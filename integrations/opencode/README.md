# OpenCode Integration

> **❌ Don't do this:**
>
> ```bash
> # WRONG — will fail with schema validation errors
> cp agency-agents/engineering/*.md .opencode/agents/
> ```
>
> **✅ Do this instead:**
>
> ```bash
> # Project scope (or use --scope user for ~/.config/opencode/agents/)
> /path/to/agency-agents/scripts/install.sh --tool opencode --scope project
> ```
>
> The source files use named colors and a `tools` field that OpenCode rejects.
> The installer converts them to `#RRGGBB` hex and strips incompatible fields
> automatically.

OpenCode agents are `.md` files with YAML frontmatter stored in
`.opencode/agents/`. The converter maps named colors to hex codes and adds
`mode: subagent` to every agent except Maestro, whose source sets
`opencode_mode: primary`; Maestro therefore appears in the primary agent
picker, while the others are invoked on-demand via `@agent-name`.

## Install

`opencode` is a `user+project` tool in `tools.json`. Choose the destination
explicitly with `--scope`; the default is `user`.

```bash
# Project scope: run from your project root
cd /your/project
/path/to/agency-agents/scripts/install.sh --tool opencode --scope project

# User scope: ~/.config/opencode/agents/
/path/to/agency-agents/scripts/install.sh --tool opencode --scope user
```

With `--scope project` this creates `.opencode/agents/<slug>.md` files in your
project directory.

## Activate an Agent

In OpenCode, invoke a subagent with the `@` prefix:

```
@frontend-developer help build this component.
```

```
@reality-checker review this PR.
```

You can also select Maestro from the OpenCode UI's primary agent picker; the other agents stay on-demand via `@`.

## Agent Format

Each generated agent file contains:

```yaml
---
name: Frontend Developer
description: Expert frontend developer specializing in modern web technologies...
mode: subagent
color: "#00FFFF"
---
```

Maestro's generated file uses `name: maestro` with `mode: primary` instead of the `mode: subagent` shown above.

- **mode: subagent** — agent is available on-demand, not shown in the primary Tab-cycle list
- **mode: primary** — Maestro only (from `opencode_mode: primary` in `agents/specialized/agents-orchestrator.md`), shown in the primary agent picker
- **color** — hex code (named colors from source files are converted automatically)

## Project vs User

Agents in `.opencode/agents/` are project-scoped; agents in
`~/.config/opencode/agents/` are user-wide.

```bash
./scripts/install.sh --tool opencode --scope project
./scripts/install.sh --tool opencode --scope user
```

`--path` remains available as a shared-destination override that wins over
scope defaults and per-tool env vars.

## Regenerate

Installs regenerate stale files automatically. To refresh them without
installing:

```bash
./scripts/install.sh --tool opencode --convert-only
```
