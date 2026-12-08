# C.4 — Interference test on the three harnesses (report)

**Date:** 2026-11-28/29 · **Owner:** Test Automation Engineer · **Task:** `project-tasks/neogoagents-maestro-discovery-tasklist.md:97-102` — checkbox marked `[x]` at QA.
**References read:** spec §5 item 6, FR-7 and FR-12 (`project-specs/neogoagents-maestro-discovery-setup.md`); architecture §6/§7 (`project-docs/neogoagents-maestro-discovery-architecture.md`); `hooks/opencode/`, `hooks/claude/`, `hooks/codex/`.

**Limits kept:** no real harness run; no plugin installed; `~/.claude`, `~/.config/opencode` and `~/.codex` untouched; no browser/profiles, no network, no Python package installer, no `&`, no server, no git writes. Python only through `uvx python`; Node for the scenarios and the Node suites. No adapter, installer, gate, rule, index, persona, spec, tasklist or global was changed. The only file created in the repository: this report.

## Method and shared fixture

Real output of the A.2 CLI, taken once, outside the instrumentation:

```
cd NeoGoAgents && UV_OFFLINE=1 uvx python scripts/agent-lookup.py --query "content creator" \
  > /tmp/opencode/maestro-hook-dev/c4-cli-positive.out \
  2>/tmp/opencode/maestro-hook-dev/c4-cli-positive.err
# exit 0; matches=5; stderr 0 bytes
sha256 (raw) = e91dd90c23d34c6b423cead0e4e9fbf96ffbe77c23a66a213aac80c7f632a23f
sha256 (without trailing \n) = 7f5651259bf28a606f45858e0d3ba997c8ecdb2bf776286d6b4eca0cab9682a8
```

Instrumentation: a `uvx` shim at `/tmp/opencode/maestro-hook-dev/c4-shim/uvx` logs every invocation with timestamp/argv and passes it on to the real `/usr/bin/uvx` (or exits with code 3 when `C4_FORCE_FAIL=1`). So "lookup fired" is **counted**, not inferred from text. In the scenarios, "delegation" = the simulated harness going on with the prompt/decision after the hook resolves; "delegation without lookup" = going on with a lookup count of zero.

---

## 1. OpenCode V2 — simulated ctx, `tool.execute.before` on the `subagent` tool

**Exact command:** `PATH=/tmp/opencode/maestro-hook-dev/c4-shim:$PATH C4_LOOKUP_LOG=/tmp/opencode/maestro-hook-dev/c4-lookups-opencode.log node /tmp/opencode/maestro-hook-dev/c4-opencode.mjs`
**Exit:** `0` (`c4-opencode.exit`); output in `c4-opencode.out`.

- The real plugin `hooks/opencode/index.mjs` registered `context` and `execute.before` in the simulated ctx; the real `runLookup` (`uvx python`, `UV_OFFLINE=1`) was used.
- `context`: 1 text part, sha256 `92779ce8cf54880a6aaab38446935bcba9e57199e02fe8f112268a442013c2e7`, 314 bytes — identical to `adapters/maestro-agent-lookup.rule.md`; no slug/description/tool.
- Positive: event `{tool:"subagent", input:{prompt:"Qual agente devo usar? lookup: content creator"}}` → `{"changed":true,"query":"content creator","matches":5}`. Lookup count: **0 before the handler, 1 after**; simulated dispatch only after that count. The rewritten prompt holds the `[neogo-agent-lookup] ...` header and the CLI stdout. sha256 of the observed excerpt = `7f565125...` (same as the CLI). `diff -u c4-cli-positive-trim.txt c4-opencode-observed.txt` → **exit 0, 0 bytes**.
- Negative A (`matches: []`): prompt `... lookup: zzzzqqqqxxxx impossivel` fires the lookup, the handler throws `lookup sem correspondencias no indice; delegacao bloqueada (sem fallback)`, prompt unchanged, **0 delegations**.
- Negative B (`C4_MODE=failuvx C4_FORCE_FAIL=1`, shim exits 3): `lookup falhou (...)`, prompt unchanged, **0 delegations** (`c4-opencode-fail.out`, exit `0`).
- Count: `DELEGATIONS=1`, `LOOKUPS_BEFORE_DISPATCH=1`, **`DELEGATIONS_WITHOUT_LOOKUP=0`**.
- Cross-check: `node --test hooks/opencode/decide.test.mjs hooks/opencode/registration.test.mjs` → **exit 0, 15/15** (`c4-node-opencode.log`).

## 2. Claude Code — `PreToolUse` stdin/stdout

**Exact command:** driver `node /tmp/opencode/maestro-hook-dev/c4-claude.mjs`, which runs
`printf '%s' '{"session_id":"c4-fake-session","hook_event_name":"PreToolUse","tool_name":"Agent","tool_input":{"prompt":"lookup: content creator"}}' | PATH=/tmp/opencode/maestro-hook-dev/c4-shim:$PATH C4_LOOKUP_LOG=/tmp/opencode/maestro-hook-dev/c4-lookups-claude.log node hooks/claude/hook.mjs`
**Exit:** `0` (`c4-claude.exit`); output in `c4-claude.out`.

- stdout: exactly 1 JSON line; `hookEventName=PreToolUse`, `permissionDecision=allow`, `additionalContext` = the raw CLI stdout. sha256 `e91dd90c...` = CLI; `diff -u c4-cli-positive.out c4-claude-additional-context.txt` → **exit 0, 0 bytes**.
- Lookup: **1 call before the decision**; `DELEGATIONS=1`, **`DELEGATIONS_WITHOUT_LOOKUP=0`**.
- Negative A (no hits): `deny`, no `additionalContext`, lookup=1, **0 delegations**. Negative B (non-JSON stdin): `deny`, lookup=0. Negative C (`C4_FORCE_FAIL=1`): `deny`, lookup=1. Entrypoint exit `0` in all of them (structured decision); the block is the `permissionDecision` field, not the code.
- Cross-check: `node --test hooks/claude/decide.test.mjs hooks/claude/registration.test.mjs` → **exit 0, 12/12** (`c4-node-claude.log`).
- The `Agent|Task` matchers remain **declared** (spec), not observed in a real session; enforceability depends on the harness honouring `deny` and on the registration being active.

## 3. Codex — `SessionStart` (declared limitation)

**Exact command:** `uvx python /tmp/opencode/maestro-hook-dev/c4_codex.py`
**Exit:** `0` (`c4-codex.exit`); output in `c4-codex.out`.

- `config.example.toml` parsed with `tomllib`: valid TOML, **1** `[[hooks.SessionStart]]`, no `PreToolUse`.
- Injected prompt: sha256 `7e064a370fcdbda94e7c747a4bb4b1b3247cc3cf068391bc6dcb64f9300a8b37`, 408 bytes. The rule's 4 bullets appear verbatim; `diff -u c4-codex-rule-template.txt c4-codex-rule-in-prompt.txt` → **exit 0, 0 bytes** (both sha `627826405a2f1ea9c62d45d391e9f00294950b2cee660b842afb9f112217f329`). The CLI pointer `uvx python scripts/agent-lookup.py --query <query>` is in the prompt; the index pointer only in the comment of `registration.block`; **0/283 slugs leaked**, no index content copied.
- Negative / honesty: **there is no decision hook**. `fail-closed` is a documented condition of the rule, not proven interception. `DELEGATIONS_BLOCKED_BY_HOOK=not proven`. This SessionStart is not claimed to intercept delegations.

(Codex later moved to `PreToolUse` on `spawn_agent`; see [codex.md](codex.md).)

## Explicit conclusion on parity

**Source/core parity: yes** — the three adapters point to the same CLI, index and rule; none duplicates capabilities. **Decision-enforcement parity: not proven.** In the local scenarios, OpenCode and Claude blocked every delegation without a lookup (**total `DELEGATIONS_WITHOUT_LOOKUP=0`**), but these are ctx/stdin simulations, not runs of the real harnesses; Codex injects rule + pointer at startup and has no observed decision surface. The result holds for the fixtures, not for production. No overstated parity (FR-7/FR-12).

## Artifacts (all in `/tmp/opencode/maestro-hook-dev/`)

`c4-cli-positive.out|err`, `c4-cli-empty.out|err`, `c4-cli-unknown.err`, `c4-opencode.mjs`, `c4-opencode.out|err|exit`, `c4-opencode-fail.out|err|exit`, `c4-opencode-observed.txt`, `c4-opencode.diff|.exit`, `c4-lookups-opencode.log`, `c4-claude.mjs`, `c4-claude.out|err|exit`, `c4-claude-additional-context.txt`, `c4-claude.diff|.exit`, `c4-lookups-claude.log`, `c4_codex.py`, `c4-codex.out|err|exit`, `c4-codex-rule-{template,in-prompt}.txt`, `c4-codex-rule.diff|.exit`, `c4-node-{opencode,claude}.log|.exit`, `c4-shim/uvx`, `c4-hashes.txt`.

## Open

- Claude's real matchers and the honouring of `permissionDecision: deny` were not observed in a real session; `Agent|Task` stays a spec declaration.
- Codex: the missing pre-tool hook is a gap to keep in D.2; no parity may be claimed.
- No user environment was synced at this stage; registration is now done by `install.sh` with `--scope user|project`, limited to the selected tool.
- Checkbox C.4 marked `[x]` at QA; consolidated verdict in the ledger.
