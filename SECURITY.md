# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in this project, please report it responsibly. Do NOT open a public GitHub issue for security vulnerabilities. Open a private security advisory via GitHub Security tab.

## Response Timeline

- Acknowledgment: within 48 hours
- Initial assessment: within 7 days
- Fix or mitigation: depends on severity

## Scope

This repository contains Markdown-based agent definitions and shell scripts for installation and conversion.

### Agent files (.md)
- Non-executable prompt definitions
- No API keys, secrets, or credentials should be stored in agent files

### Shell scripts (scripts/)
- install.sh and lint-agents.sh are executable
- Contributors should review scripts for unintended behavior before running

## Best Practices for Contributors

- Never commit API keys, tokens, or credentials
- Never add executable code inside agent Markdown files
- Shell scripts must be reviewed before merging
- Report suspicious agent definitions that attempt prompt injection

### Generated artifacts

Scripts keep all generated state under the single managed root
`NEOGO_ARTIFACT_ROOT` (default `${XDG_STATE_HOME:-$HOME/.local/state}/neogo-artifacts`),
never in arbitrary temporary directories. The `registry.tsv` records each
entry's owner, purpose, path, TTL, protection, status and size; registry writes
are locked (`flock` when available). `scripts/artifacts.sh reap` deletes only
registered, expired or ended entries whose path is validated to be inside the
root, logs every removal, and fails closed on an invalid path — so a corrupted
or forged registry entry cannot turn into a deletion outside the root.

Before disk-heavy jobs use `scripts/artifacts.sh preflight --min-free <size>`;
it fails with a clear message below the threshold and above the registry size
ceiling. Use `scripts/artifacts.sh status` to review live entries,
`audit --check-orphans` to detect unregistered paths, and `env` to reuse one
Go/uv cache set per pipeline inside the managed root. Test runs must set
`NEOGO_ARTIFACT_ROOT` to a sandbox and never write to the real HOME.
