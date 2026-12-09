---
name: neogo-update
description: Check the forks-index for new, updated or removed forks, gate each one (pinned SkillSpector, licence, verbatim, govulncheck) and write a priced proposal for the owner to decide what NeoGoAgents integrates. Never integrates anything itself. Use when the owner says "neogo-update", asks what changed in the forks-index, or wants new forks evaluated for the Agency.
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/scripts/*)
metadata: { agent: skill-spector }
---

# neogo-update

forks-index ⇒ detect what is new or changed ⇒ security gate ⇒ fit ⇒ **a proposal to the owner**. The skill stops there.

## Boundaries

- Never run the forks-index routine (`scripts/update.sh` writes to GitHub): tell the owner to run it when the index is stale.
- Never sync, push, open a PR or commit anywhere; never touch a fork or the `rosaldo` branch. GitHub is read with GET only.
- Never execute upstream code: snapshots are scanned statically in a scratch dir that is deleted at the end.
- Never install a tool silently: no `uvx` ⇒ no static scan, and the verdict is marked semantic-only.
- Never vendor upstream code, binaries or SKILL.md bodies: integration is distilled technique.
- Never write the ledger. After the owner decides, the pipeline applies the decision and updates `docs/provenance/forks.json` (`decision`, `upstream_sha`, `gate`) in the same commit; a follow-up commit then sets `delivered_in` to that commit's version and short SHA (`v3.7.0 870f77b`), since no commit can name its own SHA.
- Ledger `gate` is `null` (never gated) or `{verdict, semantic_only, tool, date, licence_class, guardrails}`: the Skill Spector verdict, whether it was semantic-only, the pinned scanner (`null` when none ran), the round date, the R3 licence class with what may enter (`permissive: code, doc, reference`), and the guardrails.

## Inputs

All paths come from the owner or the current project; none is built in.

- `--forks-index <dir>`: a local clone of the forks-index (README.md, VERSION, data/descriptions.tsv).
- `--ledger <file>`: the provenance ledger, `docs/provenance/forks.json` in a NeoGoAgents checkout.
- `<out>`: where the proposal goes, `./project-docs/` of the current project by default.
- Tools: `gh` logged in (read is enough), `jq`, `git`, `uvx`; `go` for Go modules.

## Steps

1. **Detect**: `${CLAUDE_SKILL_DIR}/scripts/detect --forks-index <dir> --ledger <file> > candidates.json` (`--only a,b`, `--recheck a`, `--max-age-days N`, default 7). If `forks_index.stale`, the proposal opens with "run your forks-index routine first".
2. **Gate**: `${CLAUDE_SKILL_DIR}/scripts/gate --candidates candidates.json --out <out>/neogo-update-<date> --jobs 4`, adding `--verbatim-against <path>` for every NeoGoAgents file an option would change. It reads only `needs_gate` items.
3. **Verdict**: delegate each `gate/<name>.json` to the **Skill Spector** agent by name. Its posture is the starting point; the verdict (APPROVE, CAUTION, REJECT) comes from reading the cited files, with file:line evidence and guardrails. No static scan ⇒ "(semantic-only)".
4. **Fit**: apply the rubric below to every item that needs a decision.
5. **Cost**: price every option at the official pricing page, now, with URL, date and who pays. No source ⇒ `not verified`, and that option cannot be recommended. Never deduce a price.
6. **Proposal**: write `<out>/neogo-update-<date>.md` in the format of `references/proposal-format.md` and the same data as `<out>/neogo-update-<date>.json`; then run `${CLAUDE_SKILL_DIR}/scripts/check-proposal <file>.md`. If it fails, fix the proposal; never deliver a failing one.
7. **Stop**: tell the owner where the proposal is. Dispatch nothing.

## Fit rubric

Apply in order; the first rule that decides ends the evaluation, and the item's rationale cites it (R#).

| # | Rule |
|---|---|
| R1 | Gate `REJECT` ⇒ `NAO_INTEGRAR`, reason shown, no option to integrate. `CAUTION` ⇒ distilled technique or doc only, with the Skill Spector guardrails in the provenance block. |
| R2 | Not an AI or agent tool ⇒ `REFERENCIA` / `NAO_INTEGRAR`. |
| R3 | Licence: MIT, Apache-2.0, BSD and alike are free. GPL, LGPL, AGPL, CC BY-NC, FSL and other restricted licences ⇒ idea or doc only, never code linked or copied. No licence ⇒ `NAO_INTEGRAR`. `gate` records the class and what may enter. |
| R4 | It must fit one of the ledger's ports. No port ⇒ `NAO_INTEGRAR`, or "new port" as an owner decision, never the skill's. |
| R5 | One function, one primary tool. The port has a primary: a distinct sub-gap ⇒ `COMPLEMENTAR`; same function and better ⇒ `FUNDIR`, showing what leaves; same function, not better ⇒ `NAO_INTEGRAR`. No primary ⇒ `ADOTAR`. |
| R6 | Cheapest destination first: `EXPANSAO` of an existing agent (2–5 lines) > `SKILL` > `INTEGRACAO` (BYOK doc) > `AGENTE`. A new agent must say why no existing agent covers it. |
| R7 | Distilled technique only: verbatim check at 0 prose lines over 50 characters (frames, imports and code boilerplate do not count); upstream scripts, binaries and models never enter the repo. |
| R8 | BYOK: a paid service or key ⇒ the user brings the key, the repo installs nothing, the cost is explicit, no key is versioned. |
| R9 | Context: keep the catalog and the target agent within the `check-context.sh` budget; the excess goes to the `.reference.md`. |
| R10 | Runtime: Python only through `uvx`; an unpinned dependency gets the guardrail "pin it". |
| R11 | Upstream health: gone, archived or too far diverged ⇒ lower priority and say so. |

Each item yields `decision`, `destination`, `target`, `ports`, `priority` (P0–P3), `effort` (low, medium, high) and a one-line `rationale`. A removed item that was integrated keeps its attribution: propose whether the technique stays, never deleting it unasked.

## Files

- `scripts/detect`, `scripts/gate`, `scripts/check-proposal`: `--help` on each.
- `references/proposal-format.md`: the proposal format, with an example.
- Cache: `${XDG_STATE_HOME:-~/.local/state}/neogo-update/seen.json` (safe to delete).
