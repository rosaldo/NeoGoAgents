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
- Gate `REJECT` ⇒ the only option is `NAO_INTEGRAR`; the item shows why.
- Every item ends with the owner's decision line, and it always offers `Other`.
- Labels below are fixed (the lint reads them); free text may be in the owner's language.
- Updated items whose ledger decision is `NAO_INTEGRAR`/`REFERENCIA`, and renamed forks,
  go to "Changed, no action" as one line each.

## Skeleton

The block below is an EXAMPLE of the format, not real output.

<!-- example:start -->
# neogo-update proposal — 2026-12-05

## Summary

- 2 new, 1 updated, 0 removed, 1 renamed; 2 need a decision.
- forks-index 20261205-023742 (0 days old).
- Recommended: A for example-tool; C for example-agpl.

## Items

### example-tool — new
- Upstream: example/example-tool @ 1a2b3c4 (before: —) · licence MIT
- What it is: CLI that renders a dependency graph for an agent to read.
- Gate: APPROVE — skillspector@02894ec: 0 issues · guardrails: pin the version in the doc
- Fit: port CODE (current primary: codebase-memory-mcp) · deciding criterion R5 (distinct sub-gap ⇒ COMPLEMENTAR)
- Recommendation: option A — 3 lines in an existing agent; no service, no install, no cost.

| Option | What enters | Fixed cost/month (USD) | Usage cost (USD) | Who pays | Source + date | Effort | Context |
|---|---|---|---|---|---|---|---|
| A COMPLEMENTAR/EXPANSAO | 3 lines in agents/engineering/engineering-developer-tooling-engineer.md | 0 | 0 | — | n/a | low | +~40 tokens |
| B INTEGRACAO BYOK | an adapter doc | 20 | 0.40 / 1M tokens | user (own key) | https://example.com/pricing, 2026-12-05 | low | 0 |
| C NAO_INTEGRAR | nothing | 0 | 0 | — | n/a | — | 0 |

Owner decision: [ ] A  [ ] B  [ ] C  [ ] Other: ____

### example-agpl — new
- Upstream: example/example-agpl @ 5d6e7f8 (before: —) · licence AGPL-3.0
- What it is: self-hosted transcription server.
- Gate: CAUTION (semantic-only) — no static scan ran · guardrails: doc only, never linked or copied (R3)
- Fit: port MEDIA (current primary: moonshine) · deciding criterion R3 (AGPL ⇒ idea/doc only)
- Recommendation: option C — the port already has its primary tool.

| Option | What enters | Fixed cost/month (USD) | Usage cost (USD) | Who pays | Source + date | Effort | Context |
|---|---|---|---|---|---|---|---|
| A INTEGRACAO (doc) | a paragraph in skills/voice/references/ | not verified | not verified | user | not verified | low | +~60 tokens |
| C NAO_INTEGRAR | nothing | 0 | 0 | — | n/a | — | 0 |

Owner decision: [ ] A  [ ] C  [ ] Other: ____

## Changed, no action

- omarchy — omacom/omarchy 0bf2df8 → ac7ea1e (NAO_INTEGRAR/REFERENCIA)
- NeoGoAgents — renamed from agency-agents (same upstream); ledger key to be renamed

## Cost of this round

- GitHub API: read-only calls (source and limits: https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api, read on the run date).
- SkillSpector `--no-llm` and govulncheck: run locally, no paid service.
- Harness tokens: from the owner's subscription; plan price not verified here.
<!-- example:end -->

## What each line carries

| Line | From |
|---|---|
| Upstream | detect (`sha`, `previous_sha`), gate (`licence.spdx`) |
| What it is | `forks-index/data/descriptions.tsv`, or the release notes for an update |
| Gate | the Skill Spector verdict, with file:line evidence from `gate/<name>.json`; `(semantic-only)` when no static scan ran |
| Fit | the rubric in SKILL.md; the deciding criterion is the first rule that decided |
| Recommendation | the excellent-and-economical option; never one with a `not verified` cost |
