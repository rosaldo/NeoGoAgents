---
name: neogo-update
description: Check the forks-index for new, updated or removed forks, gate each one (pinned SkillSpector, licence, verbatim, govulncheck) and write a priced proposal for the owner to decide what NeoGoAgents integrates. Never integrates anything itself. Use when the owner says "neogo-update", asks what changed in the forks-index, or wants new forks evaluated for the Agency.
allowed-tools: Bash(${CLAUDE_SKILL_DIR}/scripts/*)
metadata: { agent: skill-spector }
---

# neogo-update

forks-index ⇒ detect what is new or changed in the owner's forks ⇒ security gate ⇒ fit ⇒ **a proposal to the owner**. The skill stops there.

What is evaluated is the owner's FORK the forks-index lists (`rosaldo/<name>`), not the upstream. The upstream stays in the ledger as origin and credit.

Which branch of the fork:

- The **mirror** is the fork branch named like the upstream's default branch: the one the forks-index fast-forwards. It is not "the fork's default branch", which the owner often sets to `rosaldo`.
- No `rosaldo` branch ⇒ the mirror.
- A `rosaldo` branch (only forks the owner changed have one; it has priority whether or not it is the fork's default) ⇒ `rosaldo`, unless it is **too far behind** the mirror; then the mirror is evaluated and the proposal warns: "the rosaldo branch is N majors / features / commits behind: your changes were not evaluated; update rosaldo if you want them to be". The owner decides.
- Too far behind, criterion `semver`: from the UPSTREAM's semver tags (`v1.2.3` or `1.2.3`) reachable from each fork branch (the forks-index syncs branches, not tags, so the fork's own tags are missing or stale; the mirror has the upstream's commits), rosaldo misses more than 3 major versions or more than 10 feature (minor) releases of the mirror. Version numbers are what a release promises, so they decide when they exist.
- Criterion `commits`, when the upstream's tags are not usable (no tags, no semver tags, or rosaldo's highest version above the mirror's): rosaldo is more than 200 commits behind the mirror (GET `repos/<fork>/compare/<mirror>...rosaldo`, `behind_by`).
- Not evaluated: a fork with neither `rosaldo` nor the mirror branch (`unevaluated`, kept in the day's cache), or one GitHub could not be read for (rate limit, network: `retry: true`, never cached, so a rerun asks again). detect lists both in `not_evaluated` and on the candidate's `warning`; the proposal must report them, never drop them.
- detect records the decision in each candidate (`mirror_branch`, `rosaldo_check`: `criterion`, the lag, `lagging`, `reason`; `criterion: none` when no lag can be measured, such as an orphan rosaldo branch, which is then evaluated as is; `warning` when it fell back) and the pipeline copies `rosaldo_check` to the ledger. Reading the tags fetches commits and tags only (`--filter=tree:0`: the fork's two branches, the upstream's tags), never a file, in a scratch dir under `${TMPDIR:-/var/tmp}` that detect removes.

## Boundaries

- Never run the forks-index routine (`scripts/update.sh` writes to GitHub): tell the owner to run it when the index is stale.
- Never sync, push, open a PR or commit anywhere; forks and their `rosaldo` branch are read, never written. GitHub is read with GET only.
- Never execute fork code: snapshots are scanned statically in a scratch dir that is deleted at the end, also when the gate is interrupted (INT, TERM, HUP). The scratch dir is a new dir under `${TMPDIR:-/var/tmp}` unless `--scratch` names one; the tools inside get their own `TMPDIR` in it.
- Never install a tool silently: no `uvx` ⇒ no static scan, and the verdict is marked semantic-only.
- Never vendor upstream code, binaries or SKILL.md bodies: integration is distilled technique.
- Never write the ledger. After the owner decides, the pipeline applies the decision and updates `docs/provenance/forks.json` (`decision`, `fork_sha`, `fork_branch`, `rosaldo_check`, `gate`) in the same commit, together with every "Changed, no action" line; a follow-up commit then sets `delivered_in` to that commit's version and short SHA (`v3.7.0 870f77b`), since no commit can name its own SHA.
- Ledger SHAs (schema 2): `upstream` is the origin; `upstream_sha` is the upstream commit evaluated under schema 1, frozen and never rewritten; `fork_sha` + `fork_branch` + `rosaldo_check` are the fork commit, branch and branch decision evaluated from schema 2 on, `null` until a round evaluates the fork. detect compares with `fork_sha`, else `upstream_sha`. Never fill `fork_sha` with a commit no round evaluated.
- Ledger `gate` is `null` (never gated) or `{verdict, semantic_only, tool, date, licence_class, guardrails}`: the Skill Spector verdict, whether it was semantic-only, the pinned scanner (`null` when none ran), the round date, the R3 licence class with what may enter (`permissive: code, doc, reference`), and the guardrails.
- Licence: the fork's, at the evaluated commit. When the fork's API reports none (404, no SPDX id) or `NOASSERTION`, the snapshot decides: root `LICENSE*`/`COPYING*` texts and the manifests' declared licence (`Cargo.toml`, `package.json`, `pyproject.toml` `license` or classifiers), the most restrictive of them winning (`licence.found` lists each); only with none of them is the upstream's API used. `licence.source` in `gate/<name>.json` says which (`fork`, `snapshot`, `upstream`, `none`). `LICENSE*`/`COPYING*` in subdirs whose class differs from the root's are `licence.subdirs` (`[{path, spdx | raw, class}]`, `raw` = the first line of a text no rule recognises); the most restrictive class is `licence.effective_class`, and when it is stricter than the root's, `licence.warning` names the paths: they enter only as that class allows. Below the root, licence texts are also found in any `licenses/`/`LICENSES/` dir (REUSE, ghidra's `GPL/licenses/`) and in `.txt`/`.md` files whose first lines open like a licence. Classes: `permissive`, `font` (OFL-1.1: the font files may enter, not code), `unknown`, `restricted`, `none`. A text that reads like a free licence counts as one only when it is the canonical text (SPDX, titles, copyright lines, holder names and layout aside; CRAN's two-line `YEAR:`/`COPYRIGHT HOLDER:` file is MIT); any other wording (a Commons Clause, "non-commercial", BSD-4's advertising clause) is `restricted` with `modified: true` and a "modified licence text" warning, since GitHub's NOASSERTION mostly means a text was changed. A repo with no root licence but licensed subdirs gets a "no root licence" warning. Elastic, BUSL, SSPL, FSL, PolyForm and unrecognised (proprietary until read) texts are `restricted`. `licence.warning` joins every warning with "; ".

## Inputs

All paths come from the owner or the current project; none is built in.

- `--forks-index <dir>`: a local clone of the forks-index (README.md, VERSION, data/descriptions.tsv).
- `--ledger <file>`: the provenance ledger, `docs/provenance/forks.json` in a NeoGoAgents checkout.
- `<out>`: where the proposal goes, `./project-docs/` of the current project by default.
- Tools: `gh` logged in (read is enough), `jq`, `git`, `uvx`; `go` for Go modules.

## Steps

1. **Detect**: `${CLAUDE_SKILL_DIR}/scripts/detect --forks-index <dir> --ledger <file> > candidates.json` (`--only a,b`, `--recheck a`, `--max-age-days N`, default 7). If `forks_index.stale`, the proposal opens with "run your forks-index routine first". If `not_evaluated` has an item with `retry: true`, rerun detect before going on; what still fails goes in the proposal. Each candidate has a `route`: `owner`, `reverify`, `pending` or `ledger`.
   `pending`: an item already `ADOPT`, `COMPLEMENT` or `MERGE` whose `delivered_in` is null. detect lists it **every round**, changed or not (no `--recheck` needed), until it is delivered: `kind` `pending` when its fork did not change, `updated` when it did (and it stays `pending`, never "Changed, no action"). `needs_gate` is true when it was never gated (ledger `gate` null) or its fork changed since; otherwise the ledger's `gate` is reused.
2. **Gate**: `${CLAUDE_SKILL_DIR}/scripts/gate --candidates candidates.json --out <out>/neogo-update-<date> --jobs 4` (add `--scan-timeout 2700` for large repos: SkillSpector did not finish ccxt in the default 900 s, which leaves it semantic-only), adding `--verbatim-against <path>` for each NeoGoAgents file the ledger's `target` already names for these candidates (the paths that exist; none for a new item). It reads only `needs_gate` items. It exits 7 when `--only` names an item that is not a candidate or has no fork commit (nothing compared) and 8 when an item was not compared — its snapshot failed or its verbatim compare failed (every report and the summary are still written; those items say `failed: "snapshot"` or `failed: "check"` and go to the owner as not compared) — never read either as a clean gate. The text an option would add does not exist yet: its verbatim check belongs to integration (see Stop).
3. **Verdict**: delegate each `gate/<name>.json` to the **Skill Spector** agent by name. Its posture is the starting point; the verdict (APPROVE, CAUTION, REJECT) comes from reading the cited files, with file:line evidence and guardrails. No static scan ⇒ "(semantic-only)".
   A `reverify` item (already ADOPT, COMPLEMENT or MERGE) goes back to the owner only if the verdict got worse than `reverify.previous_verdict` (APPROVE ⇒ CAUTION/REJECT, CAUTION ⇒ REJECT; none recorded counts as APPROVE) or `reverify.licence_class_changed`; otherwise it is a "Changed, no action" line. `ledger` items (an updated DO_NOT_INTEGRATE of any destination, a rename, a removed item never integrated) are "Changed, no action" lines without a gate. Every `pending` item goes to `## Decided, not delivered` with its verdict (new, or the ledger's when `needs_gate` is false); a `REJECT` there allows only changing the decision to `DO_NOT_INTEGRATE` (R1).
4. **Fit**: apply the rubric below to every item that needs a decision (`owner` items and the `reverify` items that went back to the owner).
5. **Cost**: price every option, and every `pending` item, at the official pricing page, now, with URL, date and who pays. No source ⇒ `not verified`, and that option cannot be recommended. Never deduce a price.
6. **Proposal**: write `<out>/neogo-update-<date>.md` in the format of `references/proposal-format.md` and the same data as `<out>/neogo-update-<date>.json`; write the owner's copy `<out>/neogo-update-<date>.pt-BR.md` in pt-BR (same items and options; `## Decided, not delivered` is `## Decididos e não entregues`); then run `${CLAUDE_SKILL_DIR}/scripts/check-proposal <file>.md`, which checks both. If it fails, fix the proposal; never deliver a failing one.
7. **Stop, then deliver**: tell the owner where the proposal is; the skill dispatches nothing. After the owner decides, the pipeline (not this skill) writes the text of each decided item and of each `pending` item marked "deliver now", in the recommended order, and before its commit reruns `gate --candidates candidates.json --out <dir> --only <name> --verbatim-against <each changed file>`: 0 verbatim lines is the R7 bar. R7 holds for every delivered item, so `--only` snapshots a named item even when `needs_gate` is false (its ledger verdict reused): that rerun is never skipped, and any non-zero exit (7: not a candidate or no fork commit; 8: snapshot or compare failed, or the item has no report with a completed verbatim check; 9: verbatim lines found, listed per item on stderr) blocks the commit. In a round (step 2, no `--only`) verbatim lines are only reported: those targets hold text already delivered, not the text being committed. It records the ledger in that commit and sets `delivered_in` (`v3.7.0 870f77b`) in the follow-up commit, which takes the item out of the `pending` route. Every `pending` item gated in this round gets its `gate`, `fork_sha`, `fork_branch` and `rosaldo_check` recorded in the ledger in that commit, whatever the owner chose, so the next round reuses that verdict and gates it again only if its fork changes. "Keep pending" changes nothing else (the item comes back next round, not gated); "change decision" records the new decision (`DO_NOT_INTEGRATE` leaves the route).

## Fit rubric

Apply in order; the first rule that decides ends the evaluation, and the item's rationale cites it (R#).

| # | Rule |
|---|---|
| R1 | Gate `REJECT` ⇒ `DO_NOT_INTEGRATE`, reason shown, no option to integrate. `CAUTION` ⇒ distilled technique or doc only, with the Skill Spector guardrails in the provenance block. |
| R2 | Not an AI or agent tool ⇒ `REFERENCE` / `DO_NOT_INTEGRATE`. |
| R3 | Licence: MIT, Apache-2.0, BSD and alike are free. GPL, LGPL, AGPL, MPL, CC BY-NC, FSL, Elastic, BUSL, SSPL, PolyForm, proprietary and other restricted licences ⇒ idea or doc only, never code linked or copied. No licence ⇒ `DO_NOT_INTEGRATE`. A subdir under a stricter licence (`licence.subdirs`, `licence.warning`) limits what may enter from it. `gate` records the class and what may enter. |
| R4 | It must fit one of the ledger's ports. No port ⇒ `DO_NOT_INTEGRATE`, or "new port" as an owner decision, never the skill's. |
| R5 | One function, one primary tool. The port has a primary: a distinct sub-gap ⇒ `COMPLEMENT`; same function and better ⇒ `MERGE`, showing what leaves; same function, not better ⇒ `DO_NOT_INTEGRATE`. No primary ⇒ `ADOPT`. |
| R6 | Cheapest destination first: `EXPANSION` of an existing agent (2–5 lines) > `SKILL` > `INTEGRATION` (BYOK doc) > `AGENT`. A new agent must say why no existing agent covers it. |
| R7 | Distilled technique only: verbatim check at 0 prose lines over 50 characters (frames, imports and code boilerplate do not count); upstream scripts, binaries and models never enter the repo. |
| R8 | BYOK: a paid service or key ⇒ the user brings the key, the repo installs nothing, the cost is explicit, no key is versioned. |
| R9 | Context: keep the catalog and the target agent within the `check-context.sh` budget; the excess goes to the `.reference.md`. |
| R10 | Runtime: Python only through `uvx`; an unpinned dependency gets the guardrail "pin it". |
| R11 | Upstream health: gone, archived or too far diverged ⇒ lower priority and say so. |

Each item yields `decision`, `destination`, `target`, `ports`, `priority` (P0–P3, or `unset` when the owner decides the item but leaves its priority open: it is ordered after P3 and the next proposal suggests one), `effort` (low, medium, high) and a one-line `rationale`. A removed item that was integrated keeps its attribution: propose whether the technique stays, never deleting it unasked.

## Files

- `scripts/detect`, `scripts/gate`, `scripts/check-proposal`: `--help` on each. gate prints its progress (licences, then each item) on stderr.
- `references/proposal-format.md`: the proposal format, with an example.
- Cache: `${XDG_STATE_HOME:-~/.local/state}/neogo-update/seen.json` (safe to delete).
