# Clone app — phase files

All files live under `clone/` in the user's project. IDs are stable across files so each phase can point at the others.

## recon.md

- **Sources** — `source | URL | what it gave`. Most useful first: help docs, pricing (what is gated tells what matters), changelog, store listing, public walkthroughs, marketing site, the user's own account, public API docs.
- **Screens** — `S01… | name | route or how to reach it | purpose | key components | states seen` (empty, loading, filled, error, no permission, mobile). An unrecorded state is an unbuilt state.
- **Flows** — `F01… | actor | trigger | steps (screen IDs) | end state | edge cases`.
- **Components** — reusable pieces and the screens that use them.
- **Data model (inferred)** — entities, key fields, relations; mark each as seen in public docs or inferred.
- **Out of scope** — network, catalogue, licensed content, anything only the original can own.

## features.csv

`id,feature,flow,priority(must|should|could),status(todo|partial|done|skipped),note`. Skipped rows carry the reason; they are never scored.

## architecture.md

Stack and why; schema with constraints that protect the core loop (for example, no double booking of one slot); API surface; build order.

## design/tokens.json

Colour roles (not the original's values), type scale, spacing step, radii, shadows, component specs. Contrast checked for every text/background pair in use.

## test-plan.md and bugs.md

Plan per flow ID: happy path, edge cases (time zones, concurrent edits, double submit, offline, permission denied). Bugs: `B01… | flow | severity S1–S4 | steps | expected | actual | status`.

## parity.md

- Layout: per screen ID, screenshots of reference and build at three widths, compared by structure (edges and positions), so a new palette does not count as a difference; list the regions that differ.
- Features: score = (done + 0.5 × partial) / scored rows, weighted must 3, should 2, could 1; list missing must-haves first.

## gaps.md

Review rows `source | URL | rating | date | quote`; rows without a URL are dropped. Themes ranked by count with sample size and number of sources; under three reviews or one source ⇒ "thin". Fix plan and positioning angle tied to the top themes.

## brand.md

Name candidates with the trademark and domain checks to run; palette, logo brief, voice; sweep result (original name, domain, colours, identifiers containing the name) — must be clean before launch.

## launch/

Landing page copy, pricing table with the original's public prices as reference (URL and date), store listing within each store's limits.
