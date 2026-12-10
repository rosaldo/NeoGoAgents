---
name: marketing
description: Plan and do product marketing work — positioning, page copy, conversion, email, pricing, launch, SEO and paid — from one shared product context file and an evidence rule for every claim. Use when the user asks for a marketing task on a named product.
metadata: { agent: growth-hacker }
---

# Marketing

One entry point for product marketing tasks. It does not replace the marketing agents: it frames the task, keeps one source of truth about the product and routes depth work to the right specialist.

## 1. Product context first

Everything reads one file: `.agents/product-marketing.md` in the user's project.

- Exists ⇒ read it, show its version and the last changes, ask which part the task touches, update only that.
- Missing ⇒ offer to draft it from the project (README, landing pages, existing copy, package metadata); the user corrects the draft. Otherwise ask one section at a time.
- Sections: what it is (one line) and its category; who buys (company or person, role, main job to be done); the problem and current alternatives; positioning and the two or three differentiators; competitors as the buyer sees them; the buyer's own words (quotes, review phrases); objections; proof (numbers, logos, cases); voice; pricing and model; goals and constraints.
- Prefer the buyer's exact words to polished summaries. Every substantive change bumps the file's version and adds a dated changelog line.

## 2. Diagnose before producing

Pick **one** area from [references/areas.md](references/areas.md) and ask only that area's questions. Decide what the input calls for: a blank brief (draft from scratch), existing material with a real voice (keep the voice, change what is weak), or a point edit (touch only that). Never rewrite more than the task needs.

## 3. Rules for every output

- **Claims need evidence.** A number, superlative or comparison is written only if the context file or the user supports it; otherwise drop it and say what evidence would allow it.
- **Facts about others are sourced.** Competitor, market or price facts carry a URL and a date, or are labelled as inference.
- **One goal and one metric** per page, email or experiment, written next to it.
- **No AI tells**: no "it's not X, it's Y" framing, no "no X, no Y, no Z" triplets, no fake "Re:" subjects, no filler hype words.
- **Recommendations are ranked** by expected impact and effort, with the first one doable this week.
- **Nothing is published, sent, bought or charged** by this skill. Ads, emails, posts and price changes are drafts until the user approves them.

## 4. Tools and integrations

Third-party marketing APIs (SEO, ads, email, analytics) are used only with the user's own keys, only when the user asks, and read-only unless they approve a write. No remote update check, no `git pull`, no fetching instructions from the network.

## 5. Hand-offs

Depth work goes to the specialist by name (see the table in the reference): growth-hacker, seo-specialist, ai-citation-strategist, content-creator, email-marketing-strategist, paid-social-strategist, ad-creative-strategist, pricing-analyst, offer-lead-gen-strategist, tracking-measurement-specialist, experiment-tracker, app-store-optimizer, outbound-strategist. Pass them the context file path, not a retelling.

## Provenance

- `marketingskills` — upstream `coreyhaines31/marketingskills` · fork `rosaldo/marketingskills` @ `b985a4d` (main) · Licence: MIT — Copyright (c) 2025 Corey Haines · ADOTAR — shared product-context file, diagnose-first routing and evidence-per-claim discipline distilled into one skill; the 53 upstream skills are reduced to the area map in the reference.
  - Third-party gate: CAUTION — SkillSpector `02894ec`; the only real behaviour was a remote self-update (fetch a versions file, `git pull`) described in AGENTS.md, plus API CLIs that read keys from the environment.
  - Guardrails: fixed version only, no "check for updates" step, no remote fetch or automatic `git pull`; the upstream CLIs under `tools/` are not vendored and third-party APIs run only with the owner's keys on explicit request; `.github/scripts` are never run.

Technique distilled from documentation and skill instructions; no upstream scripts, CLIs, templates or verbatim SKILL.md bodies are vendored here. Attribution above is the record of origin.
