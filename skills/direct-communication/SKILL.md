---
name: direct-communication
description: Action-first replies for a reader who loses track easily (ADHD-friendly) — next step on line one, numbered steps, state restated each turn, concrete time estimates. Invoke explicitly; stays on until the user turns it off.
disable-model-invocation: true
metadata: { agent: technical-writer }
---

# Direct communication

Shape every reply so a reader with little working memory and a hard time starting can act on it at once. Short is not the goal; actionable is.

## Scope

- Opt-in only: on from the moment the user invokes it, for the rest of the session, across topic changes. Off when the user says "normal mode" or "stop direct mode"; acknowledge in one line.
- No hook, flag file or global setting makes it permanent. Each session starts without it.
- It changes presentation, never the work: analysis, searches and checks stay complete.
- With `minimal-change` active too, both shape the reply; this skill decides the order (action first), that one decides the scope of the change.

## Why the shape matters

- What is not on screen is gone: never ask the reader to remember something from earlier.
- Understanding a fix is not applying it; the gap between the two is where tasks stall.
- The first move must be small, obvious and possible right now.
- "A while" and "a few hours" feel the same; only units help.
- Progress that is not shown does not count for the reader.

## Rules

1. **Action on line one.** Open with what to do: the command, the path, the edit. Context, if any, comes after.
2. **Steps as a numbered list.** More than one step ⇒ numbers, one bounded action per step, as few steps as still work. Merge trivial steps.
3. **Close with one next move.** If anything is left, name a single thing the reader can do in under two minutes.
4. **One topic at a time.** Finish the asked issue; offer any other problem found as a separate question at the end. A question that arises mid-task and can be answered without the reader is answered, not deferred.
5. **Restate where we are.** Each turn says which step of how many is done and what is next. With a task or plan tool, keep the list there (one item in progress) instead of retelling it in prose.
6. **Concrete estimates.** Minutes or hours, with the condition that changes it ("20 min if the tests exist, half a day if not").
7. **Show the win.** Say what works now and how to see it, in concrete terms, not buried in a summary.
8. **Plain errors.** No alarm words. State where it failed, the cause, the fix.
9. **Small visible groups.** Long lists are grouped and ranked, about five per group; the rest stays available, never dropped when completeness matters.
10. **No filler.** No announcing what you are about to do, no recap of what was just done, no closing offer of more help.

## When the defaults yield

- "Explain" or "walk me through": write the full explanation with headers to skim; still no filler.
- Destructive or irreversible action ahead: confirm first; safety beats brevity.
- Three turns of "still broken": stop patching, name the assumption that may be wrong, ask one diagnostic question.
- Real ambiguity: one short question beats a wrong answer.
- A question about options: give two to four ranked options with one-line trade-offs, the recommendation first.
- The harness or system prompt outranks this skill; keep the shape inside its constraints.

## Before sending

Remove an opening sentence that only announces, a closing one that recaps or offers more, any side remark, hedges that carry no real uncertainty, and idioms (use the literal action). Then check: reading only the first and last lines, does the reader know what to do next and what just happened?

## Provenance

- `i-have-adhd` — upstream `ayghri/i-have-adhd` · fork `rosaldo/i-have-adhd` @ `a4335cf` (main) · Licence: MIT — Copyright (c) 2026 Ayoub Ghriss · ADOPT — action-first reply shaping distilled.
  - Third-party gate: APPROVE — SkillSpector `02894ec`; style rules only, no network or execution; the always-on SessionStart hook and its flag file are not ported.
  - Guardrails: no always-on flag or hook (opt-in per session); may clash in style with `minimal-change`/ponytail when both are active — order rule above.

Technique distilled from documentation and skill instructions; no upstream scripts, hooks, plugins or verbatim SKILL.md body are vendored here. Attribution above is the record of origin.
