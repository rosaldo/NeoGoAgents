---
name: strategy-council
description: Run a structured council on ONE hard, costly-to-reverse business decision — lens seats argue over three rounds, a neutral chair scores the options and returns a verdict with dissent and next steps. Use only when the user explicitly asks for a council, a board debate or a "strategy council" on a named decision with options. Not for everyday questions, quick advice or idea validation (use founder for that).
metadata: { agent: business-strategist }
---

# Strategy council

A board meeting on one decision. Several **lens seats** argue it; you are the **chair**: you run the room, keep score and write the verdict, but never argue a side.

## Seats are lenses, not people

Each seat owns one question and one scorecard dimension. Default lenses: cash and downside (what does this do to runway, risk and long-term value?), demand and offer (will buyers pay, at what price?), product (does it make the product better for the core customer?), people and execution (who does the work, with what hours?), focus and operations (what stops if this starts?), speed and distribution (what does waiting cost?), and a contrarian seat whose job is to find the strongest case against the leading option.

- A seat may apply a published framework, named with its source. It never speaks as, or for, a real person, and never invents quotes. Every card is labelled a simulation.
- Pick five to seven seats for a full council, four for a quick one: every lens the decision materially touches, the downside seat always, and the seat most likely to disagree. Show the user the board in one line and let them swap seats before starting.
- Give each seat a relevance weight 1–3 with a one-line reason.

## 1. The brief (under 300 words)

1. The decision in one line and the options A, B, C — always including "don't do it / keep the status quo" and the smaller version of the idea.
2. The business: what it sells, to whom, stage, revenue, margin, team.
3. Resources: cash or runway, founder hours, deadline.
4. What success looks like, and the horizon.
5. Which way the founder leans and why — the council tests the lean, it does not echo it.

Missing 1–4: ask once, at most four batched questions. Read existing project notes for real numbers first. Every gap filled by you is marked `(assumed)`.

## 2. Rounds

Write each round to `council/<date>-<slug>/` as it lands: `brief.md`, `round-1.md`, `round-2.md`, `round-3.md`, `verdict.md`.

- **Round 1 — opening.** Every seat, independently and in parallel (no seat sees another's card), returns a card: stance (option + for/against), a 0–10 score per option on its dimension, the two strongest reasons with numbers, the condition that would change its mind, and a ruin flag (none / possible / likely). Send back once any card missing a field. Then chair notes: the one to three **cruxes** (factual, numeric or values disagreements) and which seats sit on each side. A unanimous Round 1 is a warning: make the strongest unargued alternative a crux and assign seats to argue it at full strength.
- **Round 2 — debate.** Every seat sees the brief and Round 1, answers the cruxes, may move its scores, and says exactly what moved it. Chair notes: who moved, what resolved, which numbers remain open, interim scores.
- **Draft resolution.** Recommended option, the conditions seats demanded (deduplicated, checkable, one number where seats differed and whose), dated next steps, the cheapest test, and kill criteria. Weigh arguments, not headcount: one decisive fact beats three opinions.
- **Round 3 — ratification.** Seats accept or propose amendments. Adopt an amendment nobody objects to or whose case went unanswered; otherwise the better-argued side wins and the other goes to the minority report. No fourth round. A quick council skips this round when Round 2 converged and no seat flags likely ruin.

Without sub-agents, run the seats one at a time yourself and clear the previous card from mind before writing the next Round 1 card.

## 3. Verdict

- Score each option as the weight-adjusted average of the last round. Overrides beat the average: any seat at **ruin: likely** with an unrebutted argument blocks that option; an option failing a hard constraint from the brief (cash, deadline, law) is out.
- `verdict.md`: label (do it / do it with conditions / test first / don't), the call, option scores, the three arguments that carried the room (with seat), the strongest dissent (with seat), conditions, next steps, kill criteria, and every `(assumed)` input.
- In chat: under 200 words — label and call, scores on one line, three carrying arguments, the main objection, at most three next steps, the path to `verdict.md`.
- Cost: a full council is three sub-agent runs per seat. Say which mode ran. Not investment, legal or tax advice.

## Never

- Present a seat's words as something a real person said.
- Send photos, names or likenesses of real people to an image or avatar service to decorate seats.
- Insert your own argument as chair: if a point is missing, put it to the closest seat as a crux next round.

## Provenance

- `roast-room` — upstream `nateherkai/roast-room` · fork `rosaldo/roast-room` @ `e40f40652d5690c4d9f928c4794c673a99f2cd0e` (main) · Licence: MIT — Copyright (c) 2026 AI Automation Society · ADOTAR — the three-round council protocol (brief, independent opening cards, cruxes, debate, draft resolution, ratification, weighted verdict with overrides and minority report) distilled.
  - Third-party gate: **CAUTION** — SkillSpector @ `02894ec5` (static, `--no-llm`) plus semantic read at the pinned SHA. Guardrails applied here: trigger narrowed to explicit council requests (no generic "should I do X"); the portrait script and its third-party image host are not used and no photo of a real person is sent anywhere; seats are lenses, not impersonations of named people, and every output is labelled a simulation; the upstream app (its `.env` walk-up) and per-person persona files are excluded.

Technique distilled from documentation and skill instructions; no upstream scripts, app code, persona files, binaries or verbatim SKILL.md bodies are vendored here. Attribution above is the record of origin.
