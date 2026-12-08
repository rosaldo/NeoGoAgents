# Adapter Claude Code — Maestro lookup (C.2)

Surface: `PreToolUse` in `~/.claude/settings.json`. The matcher selects the
harness's delegation tools (currently written as `Agent|Task`) and runs one
fixed command: `out=$(node "<install-dir>/hook.mjs") && [ -n "$out" ] && res=$(printf "%s" "$out" | node -e '<validate>') && [ "$res" = "$out" ] && printf "%s\n" "$out" || { echo ... >&2; exit 2; }`,
the installed copy. Per the official Claude Code docs, exit 2 from a `PreToolUse`
hook blocks the call and any other non-zero code is a non-blocking error. So a
second `node`, which is not the hook, parses the output and passes it on only
when it is JSON with `hookSpecificOutput.hookEventName = "PreToolUse"` and
`permissionDecision` `allow` or `deny`. A `node` failure (did not start,
crashed), empty output, output that is not JSON (e.g. `{junk}`) and JSON
without that decision all become exit 2. The adapter reads the hook payload on
stdin and writes exactly one JSON line to stdout:

- **allow (index)**: `hookSpecificOutput.permissionDecision = "allow"` and
  `additionalContext` = the **verbatim** stdout of `uvx python scripts/agent-lookup.py
  --name <subagent_type>` (fixed argv, `shell: false`, `UV_OFFLINE=1`, no writes,
  no network, no shell inside the adapter). The CLI matches the value against the
  `slug` **or** the frontmatter `name:` (only case and surrounding spaces are
  normalized) and returns exactly that agent; the hook checks it is the requested agent.
- **allow (built-in)**: the harness's built-in agents, outside the index.
  This is **adapter data**, not code: `harness.json` (installed with the hook)
  holds the `tool_input` field that names the agent, the default agent, the list
  and the official sources. Claude Code (owner decision, 2026-12-01):
  `general-purpose`, `Explore`, `Plan`, `web-fetch`, `claude-code-guide` — exact
  match, no index lookup and no `additionalContext`. A missing or empty
  `subagent_type` = `general-purpose`. An unreadable or invalid `harness.json` = deny.
- **deny**: `permissionDecision = "deny"` with an explicit
  `permissionDecisionReason` and **no** `additionalContext`. No delegation happens.

The configured command is launched by the harness itself (the surface Claude
Code requires); it holds only `node` + an absolute path, with no shell
metacharacters. The agent comes **only** from `tool_input.subagent_type`; the
prompt never chooses the agent. A name outside the index (CLI exit 2) = deny. No
agent slug, name, description or tool from the index is duplicated here:
everything comes from the CLI and the index `agents/agents.index.json`. The
portable rule in `adapters/maestro-agent-lookup.rule.md` stays the single source
of behavior; the repository installer syncs it, this adapter does not rewrite it.

## Fail closed

Any failure — non-JSON stdin, a payload without `PreToolUse`, without
`tool_name`, a `subagent_type` that is not text, a name outside the index,
missing `uvx`, exit code ≠ 0, a 10 s timeout, non-JSON stdout, an unexpected
shape, a match count other than 1 or a match of another agent — becomes a deny
with an explicit reason. There is no fallback to the model's memory, no invented
suggestion and no partial delegation.

Entrypoint exit codes: `0` = structured decision written (allow **or** deny —
the deny is honoured through the `permissionDecision` field); `1` = I/O failure
writing stdout, with a deny printed when possible. The decision is always
machine-readable; error details never leak a stack trace.

## Files

| File | Role |
|---|---|
| `hook.mjs` | Executable entrypoint: spawns `uvx` with fixed argv, no shell |
| `intercept.mjs` | Injectable orchestration + stream reading/writing (stdin/stdout) |
| `decide.mjs` | Pure functions: harness profile, requested agent, argv, validation, allow/deny |
| `harness.json` | Harness data: agent field, default agent, built-ins and sources |
| `decide.test.mjs` | Tests with fake streams, a fake runner and one real CLI run |
| `registration.test.mjs` | Contract of the repository installer's registration, without installing |
| `registration.block` | Marked JSON fragment the repository installer registers in the target |
| `target` | Target path relative to `$HOME` |
| `install-dir` | Directory of the installed copy, relative to `$HOME` |
| `resource` | What the installed copy carries (repository source → installed name) |

## Self-contained install (repository ≠ installed version)

`./scripts/install.sh --tool claude-code` copies the hook and everything it
needs at run time (`resource`: `hook.mjs`, `intercept.mjs`, `decide.mjs`,
`harness.json`, the lookup CLI, the index and `VERSION`) to the `install-dir`
directory (`~/.claude/neogo-maestro-lookup/`). Relative specifiers are rewritten
to the sibling copies; the index ships ready. The managed block in
`settings.json` (`registration.block`, with `@NEOGO_INSTALL_DIR@` replaced by the
installed directory) runs only `node "<installed>/hook.mjs"`. The installer
refuses any reference to the repository (absolute path, `<parent>/<repo>` or a
repository-relative path) in the copy and in the block: moving, renaming or
deleting the repository does not change the installed hook. To change versions,
run the installer again.

`./scripts/install.sh --tool claude-code --uninstall-lookup` removes the block
from `settings.json` and the installed copy (with `--dry-run`, it only prints the plan).

`target`: `.claude/settings.json`. The block is a JSON object member
**fragment**, with markers `"BEGIN neogo-claude-maestro-lookup": ""` and
`,"END neogo-claude-maestro-lookup": ""`; the installer does a **structural merge**.

**Honesty about the matchers:** the names `Agent` and `Task` come from the
surface declared in the spec and **remain declared, not observed in a real
Claude Code session**. C.4 is done and confirmed the flow over simulated
stdin/stdout; the real matchers and the honouring of `permissionDecision: deny`
in a real session **were not observed**. Enforceability depends on (a) the
harness honouring the `deny` in `PreToolUse` and (b) the registration being
active; no parity with other harnesses is claimed here.

## Validation without a harness

```bash
cd NeoGoAgents
node --test hooks/claude/decide.test.mjs hooks/claude/registration.test.mjs
printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"subagent_type":"Reality Checker","prompt":"x"}}' | node hooks/claude/hook.mjs
```

The B.4 gate (run separately) recognizes the adapter when it prints
`adapter claude: artefatos presentes, ponteiros conferidos`. The repository
installer was run in DRY-RUN only; no file under `$HOME` was written.

## Artifact lifecycle (`artifacts.mjs`)

A separate registration (`artifacts.registration.block`, marker `neogo-claude-artifacts`,
groups owned through `"neogo": "artifacts"`) goes to `~/.claude/settings.json`, always in
user scope, and runs `artifacts.mjs` installed in its own directory
`~/.claude/neogo-artifacts` (`artifacts.install-dir`, `artifacts.resource`), never inside
the lookup copy. `install.sh --uninstall-artifacts` removes these groups and that
directory and keeps the lookup and the user's hooks; `--uninstall-lookup` keeps both.
It holds no policy: each event becomes one call of the core `$HOME/bin/neogo-artifacts`.

| Claude Code event | Core call |
|---|---|
| `SessionStart` (not `compact`) | detached `reap --json`, `session-begin --harness-pid <$PPID>`, `env`; exports go to `CLAUDE_ENV_FILE` with `TMPDIR` = session scratch |
| `SubagentStart` / `SubagentStop` | `agent-begin` / detached `agent-end` (its kill grace runs in full) |
| `PreToolUse` on `Bash` | `policy --id <session>[/<agent>] --cwd <cwd>`; exit 5 becomes `permissionDecision: "deny"` with the core's reason |
| `SessionEnd` | detached `session-end` + `reap`; returns at once |

Fail-open everywhere: only `policy` is capped (3 s, then killed). A missing or failing
core, a payload that is not a JSON object, a `session_id`/`agent_id` that is not a
string, a `cwd` that is not an absolute path, an argument too big to exec (E2BIG) or a
HOME that is unset, empty or relative each give one stderr line, exit 1 (non-blocking)
and no decision; the core is never called with a relative path or a non-string value.
The tool input is never rewritten. Not observed in a real Claude Code session yet (T15).
Tests: `node --test hooks/claude/artifacts.test.mjs hooks/claude/artifacts.registration.test.mjs`.
