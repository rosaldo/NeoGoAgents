---
name: clone-app
description: Rebuild your own version of an existing app, site or game clean-room style — map its features and flows from public sources, build fresh, score parity against the original, then rebrand before launch. Use only when the user explicitly asks to clone or rebuild their own version of a named product.
metadata: { agent: rapid-prototyper }
---

# Clone app

Rebuild **what a product does** (features, flows, UX patterns), never **what it owns** (code, assets, logo, copy, content, private APIs). Every phase writes to `clone/` in the user's project and the next phase reads it.

## Trigger

Only an explicit request to clone, recreate or build one's own version of a named product. Questions like "how does X work" or "make it look like X" are not a clone request: answer them normally and do not start this flow.

## Clean-room rules (non-negotiable)

- **Sources:** public pages, help docs, pricing, changelog, store listings, public walkthrough videos, public API docs, screenshots the user provides, and the user's **own** account driven by the user.
- **Never:** log into another person's account, ask for a password, pass a login or paywall by any trick, crawl or bulk-download, read or save the target's JavaScript bundles, decompile binaries, or record its network calls to copy endpoints.
- **Terms:** if the user's account terms forbid building a competing product, say so and work from public sources only.
- **Reference material stays reference:** screenshots live in `clone/reference/`, are used for comparison, and never ship.
- **No brand carry-over:** none of the original's name, logo, palette, icons, fonts under restrictive licences, text or media goes into the build.
- **Browser sign-ins:** if a browser session is needed for the user's own account, use a dedicated throwaway profile, never the user's main browser profile or home directory; forget the session when the phase ends.
- **The user drives money and identity:** payment keys, DNS, store accounts, domains and production deploys are set up by the user; work in test mode until they say go.

## Phases

`scope → recon → architecture → design → build → backend → test → parity → gaps → rebrand → launch kit`. Run in order, or one alone. Details and file shapes: [references/phases.md](references/phases.md).

1. **Scope.** Which product and platform, which slice (the core loop users pay for, not the whole product), and for whom. Size it honestly: weeks or months, and say when a slice is out of reach.
2. **Recon.** Sources table (URL on every row), screen inventory with stable IDs and every state, user flows step by step, component list, inferred data model, feature matrix with must/should/could. Mark network effects, content catalogues and licensed data as out of scope.
3. **Architecture.** Stack, schema with the constraints that protect the core loop, API surface, build order (the core flow end to end first).
4. **Design.** Measure the reference into tokens (colour roles, type scale, spacing, radii, component specs), then fill them with the user's own palette, open fonts and open icons. Check contrast.
5. **Build.** Shell, then the core flow, then every screen with all its recorded states, ticking the feature matrix.
6. **Backend.** Auth, data, payments and integrations through each provider's official API with the user's keys.
7. **Test.** Test plan from the flows, end-to-end specs for happy paths and edge cases, bugs logged by severity until none of the top two severities are open.
8. **Parity.** Compare the build with the reference: layout at three widths (narrow, medium, wide) by structure, not colour; feature score weighting must/should/could, partial counts half, deliberate omissions and additions are not scored. Missing must-haves ⇒ not shippable, say so.
9. **Gaps.** From real, linked user reviews of the original, rank what users dislike; every quote has its URL and every theme its sample size; thin themes are marked thin. Turn the top themes into fixes and a positioning angle. Never invent a review or a number.
10. **Rebrand.** New name (list the trademark and domain checks the user must run), palette, logo brief, voice; then sweep code, assets and listings for any trace of the original's name, domain or colours. A dirty sweep blocks launch.
11. **Launch kit.** Landing page around the angle, pricing set against the original's public page, store listing within store limits and without the original's name or ranking claims. Deploy only when the user says go.

## Hand back

Each phase ends with its file in `clone/`, a one-paragraph summary and the next phase. Parity ends with the score and the missing list. Before any public launch, remind the user to read the terms of what they used and to get legal advice when money is involved; this skill is not legal advice.

## Provenance

- `replica-skill` — upstream `Jakeschincariol/replica-skill` · fork `rosaldo/replica-skill` @ `77c9436` (main) · Licence: MIT — Copyright (c) 2026 Jake Schincariol · ADOTAR — the recon → build → parity → rebrand pipeline and its clean-room rules distilled into one skill.
  - Third-party gate: CAUTION — SkillSpector `02894ec`; no network, subprocess or eval in its helpers; the risk was eleven skills with over-broad triggers.
  - Guardrails: triggers narrowed (no "how does X work", no "make it look like X"); clean-room and terms rules kept in meaning; deploy, payment and DNS steps stay user-driven; the plugin is not installed, only the technique is ported.
- `craft-anything` — upstream `storytold/craft-anything` · fork `rosaldo/craft-anything` @ `4872ec9` (main) · Licence: MIT OR Apache-2.0 — upstream LICENSE-MIT and LICENSE-APACHE (brand assets under a separate restricted licence, excluded) · FUNDIR — study → build → check → refine loop and multi-width visual comparison merged into the parity phase; its "deep" mode (reading code and page source) is not ported.
  - Third-party gate: CAUTION — SkillSpector `02894ec`; early-alpha desktop agent that launches processes, writes files and keeps per-site sign-ins.
  - Guardrails: reference only, no brand assets; site sign-ins stay local and are forgotten after use; never run on the owner's main browser profile or HOME.

Technique distilled from documentation and skill instructions; no upstream scripts, templates, Rust code, assets or verbatim SKILL.md bodies are vendored here. Attribution above is the record of origin.
