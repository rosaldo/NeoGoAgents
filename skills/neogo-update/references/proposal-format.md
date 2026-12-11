# neogo-update — proposal format

The proposal is the only thing the owner reads. Answer first, one section per item that
needs a decision, every option priced. `scripts/check-proposal` enforces the rules below;
a proposal that fails it is not delivered.

## Rules

- Every option has a fixed cost per month and a usage cost, both in USD. `0` is a number.
  A usage cost may carry its unit: `0.40 / 1M tokens`.
- Every option says who pays (`owner`, `user (own key)`, …) and gives its source as a URL
  plus the `YYYY-MM-DD` date it was read. `n/a` as the source and `—` as who pays are only
  for an option that costs 0 (nothing to buy).
- A price you could not find at the official source is written `not verified`. Never
  deduce one. An option with a `not verified` cost cannot be the recommended option.
- An amount in ETH or gas carries its USDC equivalent beside it, with source and date.
- Gate `REJECT` ⇒ the only option is `DO_NOT_INTEGRATE`; the item shows why.
- Every item ends with the owner's decision line, and it always offers `Other`.
- The owner decides on the pt-BR copy, `<name>.pt-BR.md` beside the proposal. It must
  exist and keep the same `###` items in the same order (the name before ` — ` untranslated),
  the same option letters and decision boxes, and `## Decididos e não entregues` with the
  same items as `## Decided, not delivered`; check-proposal checks it.
- Labels below are fixed (the lint reads them); free text may be in the owner's language.
- Where an item goes follows its `route` from detect:
  - `owner` (new, `--recheck`, removed after being integrated) ⇒ `## Items`.
  - `reverify` (already `ADOPT`/`COMPLEMENT`/`MERGE`, changed) ⇒ `## Items` only if the
    Skill Spector verdict is worse than the ledger's (`APPROVE` ⇒ `CAUTION`/`REJECT`,
    `CAUTION` ⇒ `REJECT`; no recorded verdict counts as `APPROVE`) or the licence class
    changed (`gate/<name>.json` → `reverify`); otherwise "Changed, no action".
  - `ledger` (updated `DO_NOT_INTEGRATE` item of any destination, renamed fork, removed item
    never integrated) ⇒ "Changed, no action".
  - `pending` (already `ADOPT`/`COMPLEMENT`/`MERGE`, `delivered_in` null; changed or not)
    ⇒ `## Decided, not delivered`, every round until delivered; never "Changed, no action".
- `## Decided, not delivered` (in the pt-BR copy for the owner: `## Decididos e não
  entregues`) is always present (`None.` when empty). One `### <name> — pending` block per
  item, listed in the recommended order (priority P0 first, `unset` after P3, then lower effort), each with:
  - `- Ledger:` the recorded decision, destination and `target`.
  - `- Gate:` the verdict: the new one when detect set `needs_gate` (never gated, or the fork
    changed since), else the ledger's `gate`, saying so. An item whose fork changed (detect
    `kind` `updated` or `renamed`) is headed `### <name> — pending, changed` and its gate line
    shows the verdict before and now: `- Gate: REJECT, was CAUTION — …` (`was none` when never
    gated; `previous_verdict` from detect, `reverify.previous_verdict` in `gate/<name>.json`).
  - `- Licence:` SPDX id and R3 class.
  - `- Cost:` `fixed <USD>/month · usage <USD> · who pays <who> · source <URL, date>`, the
    same rules as an option (`not verified`, `n/a` and `—` included).
  - `- Order:` `<n> — <priority> · effort <effort>`, from the ledger; `n` runs 1, 2, 3…
    A `unset` priority (the owner decided the item but left its priority open) is ordered
    after P3, and the proposal suggests a P0–P3 for it in that item's text.
  - `Owner decision:` `deliver now`, `keep pending` or `change decision`. Gate `REJECT` ⇒
    the only choice is to change the decision to `DO_NOT_INTEGRATE` (R1); nothing is delivered.
  - Whatever the owner chooses, the pipeline records in the ledger the `gate`, `fork_sha`,
    `fork_branch` and `rosaldo_check` of every pending item gated in the round: "keep
    pending" then costs no new gate next round unless the fork changes.
- "Changed, no action" means **apply to the ledger without asking the owner**, not "do
  nothing": after the proposal, the pipeline records each line in
  `docs/provenance/forks.json` (`fork_sha`, `fork_branch`, a new key for a rename, the new
  `gate` for a reverified item). One line each, ending with what is recorded.
- A removed item (`### <name> — removed`) has nothing left to scan: it carries no
  `- Gate:` line; it proposes whether the technique stays, never deleting it unasked.
- The `Upstream` line names the upstream (origin and credit), the fork commit evaluated and
  the licence with its source (`fork`, `snapshot`, `upstream`). When `licence.warning` is set
  (a subdir under a stricter licence than the root, `licence.subdirs`), the item carries a
  `- Licence warning:` line under `- Upstream:` with the paths and their class, and the
  options keep those paths to what that class allows. The same line carries the other
  licence warnings: "modified licence text" (a free licence's wording was changed: restricted
  until the owner reads it), "no root licence", and `font` (OFL: font files only).
- A candidate with a `warning` (its rosaldo branch was too far behind, so the mirror was
  evaluated) carries it as a `- Warning:` line under `- Upstream:`, with the criterion
  and the lag; for a "Changed, no action" line, the warning goes at the end of the line.
- Every entry of detect's `not_evaluated` (a fork with neither rosaldo nor the mirror
  branch, or one GitHub could not be read for after a rerun) is a `- Not evaluated:` line in
  `## Summary`, with the fork and the reason: nothing is dropped silently.

## Skeleton

The block below is an EXAMPLE of the format, not real output.

<!-- example:start -->
# neogo-update proposal — 2026-12-05

## Summary

- 2 new, 2 updated, 1 removed, 1 renamed; 3 need a decision; 2 decided, not delivered.
- forks-index 20261205-023742 (0 days old).
- Recommended: A for example-tool; C for example-agpl; A for example-gone.

## Items

### example-tool — new
- Upstream: example/example-tool · fork rosaldo/example-tool @ 1a2b3c4 (main; before: —) · licence MIT (fork)
- What it is: CLI that renders a dependency graph for an agent to read.
- Gate: APPROVE — skillspector@02894ec: 0 issues · guardrails: pin the version in the doc
- Fit: port CODE (current primary: codebase-memory-mcp) · deciding criterion R5 (distinct sub-gap ⇒ COMPLEMENT)
- Recommendation: option A — 3 lines in an existing agent; no service, no install, no cost.

| Option | What enters | Fixed cost/month (USD) | Usage cost (USD) | Who pays | Source + date | Effort | Context |
|---|---|---|---|---|---|---|---|
| A COMPLEMENT/EXPANSION | 3 lines in agents/engineering/engineering-developer-tooling-engineer.md | 0 | 0 | — | n/a | low | +~40 tokens |
| B INTEGRATION BYOK | an adapter doc | 20 | 0.40 / 1M tokens | user (own key) | https://example.com/pricing, 2026-12-05 | low | 0 |
| C DO_NOT_INTEGRATE | nothing | 0 | 0 | — | n/a | — | 0 |

Owner decision: [ ] A  [ ] B  [ ] C  [ ] Other: ____

### example-agpl — new
- Upstream: example/example-agpl · fork rosaldo/example-agpl @ 5d6e7f8 (main; before: —) · licence AGPL-3.0 (fork)
- Warning: the rosaldo branch is 4 majors behind the mirror main (semver): your changes were not evaluated; update rosaldo if you want them to be.
- What it is: self-hosted transcription server.
- Gate: CAUTION (semantic-only) — no static scan ran · guardrails: doc only, never linked or copied (R3)
- Fit: port MEDIA (current primary: moonshine) · deciding criterion R3 (AGPL ⇒ idea/doc only)
- Recommendation: option C — the port already has its primary tool.

| Option | What enters | Fixed cost/month (USD) | Usage cost (USD) | Who pays | Source + date | Effort | Context |
|---|---|---|---|---|---|---|---|
| A INTEGRATION (doc) | a paragraph in skills/voice/references/ | not verified | not verified | user | not verified | low | +~60 tokens |
| C DO_NOT_INTEGRATE | nothing | 0 | 0 | — | n/a | — | 0 |

Owner decision: [ ] A  [ ] C  [ ] Other: ____

### example-gone — removed
- Upstream: example/example-gone (no longer exists) · fork rosaldo/example-gone · last evaluated 9a8b7c6 (upstream, schema 1)
- What it is: a voice-cloning server whose technique is in skills/voice since v2.2.0.
- Fit: port MEDIA · deciding criterion R11 (upstream gone ⇒ keep the distilled technique, attribution stays)
- Recommendation: option A — the technique is ours and attributed; nothing to remove.

| Option | What enters | Fixed cost/month (USD) | Usage cost (USD) | Who pays | Source + date | Effort | Context |
|---|---|---|---|---|---|---|---|
| A keep | nothing changes; the ledger notes the upstream is gone | 0 | 0 | — | n/a | — | 0 |
| B remove the technique | delete it from skills/voice | 0 | 0 | — | n/a | medium | -~200 tokens |

Owner decision: [ ] A  [ ] B  [ ] Other: ____

## Decided, not delivered

Decided and never delivered (`delivered_in` null): they come back every round until the owner
has them delivered or changes the decision. In the recommended order.

### example-pending — pending
- Ledger: ADOPT/SKILL → skills/example-forge (new) · port MEDIA · decided 2026-12-05
- Gate: CAUTION (semantic-only) — recorded 2026-12-05, fork unchanged since · guardrails: distil prose only
- Licence: MIT (permissive: code, doc, reference)
- Cost: fixed 0/month · usage 0 · who pays — · source n/a
- Order: 1 — P2 · effort medium

Owner decision: [ ] deliver now  [ ] keep pending  [ ] change decision: ____

### example-rejected — pending, changed
- Ledger: MERGE/EXPANSION → agents/engineering/engineering-developer-tooling-engineer.md · port CODE
- Gate: REJECT, was CAUTION — skillspector@02894ec: HIGH, install.sh:12 pipes curl into sh · guardrails: none, R1
- Licence: Apache-2.0 (permissive: code, doc, reference)
- Cost: fixed 0/month · usage 0 · who pays — · source n/a
- Order: 2 — P3 · effort low

Owner decision: [ ] change decision to DO_NOT_INTEGRATE  [ ] Other: ____

## Changed, no action

Applied to the ledger by the pipeline without an owner decision (this is not "do nothing"):

- omarchy — rosaldo/omarchy 0bf2df8 → ac7ea1e (main) · DO_NOT_INTEGRATE/REFERENCE · record fork_sha, fork_branch
- example-decided — rosaldo/example-decided 3c4d5e6 → 7f8a9b0 (main) · ADOPT · reverified APPROVE, was APPROVE, licence class permissive unchanged · record fork_sha, fork_branch, gate
- NeoGoAgents — renamed from agency-agents (same upstream) · rename the ledger key

## Cost of this round

- GitHub API: read-only calls (source and limits: https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api, read on the run date).
- SkillSpector `--no-llm` and govulncheck: run locally, no paid service.
- Harness tokens: from the owner's subscription; plan price not verified here.
<!-- example:end -->

## What each line carries

| Line | From |
|---|---|
| Upstream | detect (`upstream`, `fork`, `branch`, `sha`, `previous_sha`, `previous_sha_of`), gate (`licence.spdx`, `licence.source`, `licence.effective_class`, `licence.subdirs`, `licence.warning`) |
| What it is | `forks-index/data/descriptions.tsv`, or the release notes for an update |
| Gate | the Skill Spector verdict, with file:line evidence from `gate/<name>.json`; `(semantic-only)` when no static scan ran; none for a removed item |
| Fit | the rubric in SKILL.md; the deciding criterion is the first rule that decided |
| Recommendation | the excellent-and-economical option; never one with a `not verified` cost |
| Ledger, Order (pending) | the ledger item detect attaches (`ledger.decision`, `destination`, `target`, `priority`, `effort`) |
| Gate (pending) | `gate/<name>.json` when `needs_gate`, else `ledger.gate` |
