# Codex Integration

Converts all NeoGoAgents agents into Codex custom agent TOML files. Each source
agent becomes one standalone `.toml` file containing the minimal Codex-required
fields: `name`, `description`, and `developer_instructions`.

## Installation

### Prerequisites

- [Codex](https://developers.openai.com/codex/overview) installed

### Install

```bash
# The installer generates the TOML files on demand.
./scripts/install.sh --tool codex --scope user
# Project copy: ./scripts/install.sh --tool codex --scope project
```

With the default `user` scope this copies generated agent files to
`~/.codex/agents/`; `--scope project` writes to `.codex/agents/` in the current
project.

## Generated Format

Each generated file lives in:

```text
adapters/codex/agents/<slug>.toml
```

The mapping is intentionally minimal:

- `name` is copied from the source frontmatter unchanged
- `description` is copied from the source frontmatter unchanged
- `developer_instructions` contains the full Markdown body unchanged

Source-only metadata such as `color`, `emoji`, `vibe`, and other unsupported
frontmatter fields are omitted.

## Usage

After installation, reference the custom agent by name in Codex:

```text
Use the Frontend Developer agent to review this component.
```

Codex uses the `name` field inside the TOML file as the source of truth, so the
generated filename slug is only for filesystem safety.

## Regenerate

After modifying source agents:

```bash
./scripts/install.sh --tool codex --scope user
```

Installs regenerate stale TOML files automatically. To refresh them without
installing:

```bash
./scripts/install.sh --tool codex --convert-only
```

## Troubleshooting

### Codex integration not found

Rerun the installer so it regenerates the Codex artifacts:

```bash
./scripts/install.sh --tool codex --scope user
```

### Codex not detected

Make sure `codex` is in your PATH, or that `~/.codex/` already exists:

```bash
which codex
codex --help
```
