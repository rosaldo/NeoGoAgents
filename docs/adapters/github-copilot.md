# GitHub Copilot Integration

The agent sources work with GitHub Copilot as they are: no conversion is
needed for the `.md` + YAML frontmatter format.

## Install

```bash
# Install all agents into the GitHub Copilot agents directories (default user scope)
./scripts/install.sh --tool copilot --scope user
# Project copy: ./scripts/install.sh --tool copilot --scope project
```

## Activate an Agent

In any GitHub Copilot session, reference an agent by name:

```
Activate Frontend Developer and help me build a React component.
```

```
Use the Reality Checker agent to verify this feature is production-ready.
```

## Agent Directory

Agents are organized into divisions. See [docs/CATALOG.md](../CATALOG.md) for
the full roster.
