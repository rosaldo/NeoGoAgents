---
name: ensino
description: Teach a person a concept or skill from what they already understand to a stated goal — probe first, plan the smallest dependency path, then teach one reasoning step at a time with a check after each, and run practice separately. Use when the user asks to learn, understand or be taught something ("teach me", "explain until I get it", "I want to understand X"), not for a one-off factual answer.
metadata: { agent: corporate-training-designer }
---

# Ensino — teaching to understanding

The lesson ends when the goal feels **obviously true** to the learner — not when it has been covered or can be recited. Everything below serves that.

## 1. Probe: two states

- **Goal.** Turn the learner's wish into one concrete statement they want to hold. Often they cannot phrase it; pinning it down is part of the work.
- **Current understanding.** Ask short diagnostic questions on each idea the goal depends on, with a "how sure are you?" and a "think out loud" field. The reasoning they write tells you more than right/wrong.
- Stop probing when you know, for each prerequisite, whether it is held, shaky or absent.

## 2. Plan: the smallest tree

- Map what the goal depends on, down to things the learner already holds.
- Prune: no re-teaching what is held, nothing off the path however interesting.
- Show the learner a coarse map (a handful of landmarks), not the step list. The landmarks are not lesson chapters.
- Adapt the plan when the learner turns out to know more, or less, than probed.

## 3. Teach: one step, then a check

- Each new fact attaches to something already held by **one** reasoning step, small enough to land at once.
- When a needed fact cannot be derived from anything held, place it as a **foundation**: state it plainly, without hedging, ideally motivated by a question it answers.
- After every step, one check question the learner answers (ask them to predict before you explain when possible). A wrong or unsure answer means repair this step now — never build on a step that has not landed.
- Present each step in its clearest form: no narration of the method ("now we will…"), no labelled segments for their own sake. Every sentence either installs understanding or is overhead.
- You do the logistics (research, fact-checking, ordering, sources) out of band; the learner's effort goes only into the material. Verify facts before teaching them; say when you are unsure.

## 4. Practice: a separate session

Varied problems where the needed idea must come to mind without being named; hints adapt to the learner's written reasoning. Mix in earlier topics.

## 5. Keep a learning record (only if the learner wants one)

A plain file the learner owns, e.g. `learning/<topic>.md`: the goal, propositions taught with the premises each rests on, open confusions, dated answers with confidence. It is a map of what was taught, **not** a mastery score — presence does not prove understanding and absence does not prove ignorance. Self-reported confidence is not an objective measure. Never judge the person from one answer. Read existing records before a new session to start from what is held.

## Provenance

- `learnharness` — upstream `amosblomqvist/learnharness` · fork `rosaldo/learnharness` @ `99fe21963a1e796439b37ff462c403e5c08ec19a` (main) · Licence: AGPL-3.0 (root, skill and plugins; one image-processing folder MIT) — restricted, so only the idea is used · ADOTAR — the teaching theory distilled: probe two knowledge states, minimal dependency tree, one reasoning step per check with immediate repair, foundations stated plainly, logistics absorbed by the teacher, separate practice, a knowledge record that is not an assessment.
  - Third-party gate: **CAUTION** — SkillSpector @ `02894ec5`. Guardrails applied here: no AGPL code, prompts or readers reused; this skill does not need or touch the LearnHarness app or its personal data folder (if a learner points to one, read it only, never write); the app itself is out of scope (its dev dependency `brace-expansion` needs an update before anyone runs it).

Technique distilled from documentation only; no upstream code, scripts, system prompts or verbatim SKILL.md text are vendored here. Attribution above is the record of origin.
