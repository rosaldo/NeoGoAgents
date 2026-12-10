---
name: ai-short-drama
description: Turn a novel, script or story idea into an episodic AI short drama — episodes, clips, a character and location bible with locked looks, panel-by-panel storyboard, camera and acting notes, and voiced dialogue lines — as provider-neutral planning files the user then generates with their own image, video and voice tools. Use when the user wants a serialized or vertical drama made from their own prose. Not for code-rendered motion graphics (motion-studio), breaking down an existing video (video-analysis) or a general one-off video production (video-studio).
metadata: { agent: visual-storyteller }
---

# AI short drama

Story text in, a production bible out: every later stage reads earlier files, so characters keep one face and one outfit from the first panel to the last. Reply in the user's language; planning files stay in English so any generation model reads them. Work in the project's own directory, never in the skill directory.

## Ground rules

- The source text is canon. Adapt, compress and reorder only what the user approves; never invent plot events, and keep every stage traceable to a source excerpt.
- The user brings the rights to the story and to any reference photo of a real person. No likeness of a real person without their consent.
- Generation is the user's paid step. Before any image, video or voice call, show the model, the unit count and the estimated USD cost with its dated source, and wait for a yes. Keys come from the user's own environment; never print, store or ask them to paste one into chat.
- Machine-read outputs are strict JSON validated before the next stage. Quotation marks inside text values are normalized (curly or corner quotes) so dialogue never breaks the file.

## Stages

Read `references/stage-contracts.md` before the first stage; it holds the fields each file must carry and the checks between stages.

1. **Episodes.** Split long text at natural breaks (chapter, scene change, time jump) into episodes of similar length that cover the text once, in order, with no gap or overlap. Record exact start and end anchors from the source.
2. **Clips.** Inside an episode, cut contiguous dramatic units, each tagged with its location, characters and props. Fewer, fuller clips beat over-splitting.
3. **Bible.** One entry per character, location and prop. Characters get a profile (role, era, social standing, a signature identifier) and then appearance lines: the first look complete on its own, later looks describing only what changed and why. Offer the user three variants per look; the chosen one is locked and reused verbatim in every prompt. Looks describe face, hair, outfit and accessories, never expression, pose or plot.
4. **Storyboard.** Per clip, panels in strict story order: visible action (no abstract feelings), who appears in which locked look, location, scene type (everyday, emotional, action, epic, suspense), shot size, camera move, duration and a short motion prompt.
5. **Cinematography.** One rule set per panel: composition, light direction and quality, palette, mood and generation-ready technical notes, continuous with the neighbouring panels.
6. **Acting.** Per panel and character, one observable instruction (gaze, posture, hands, breath). The same character may change state between panels.
7. **Voice lines.** Extract only speech that should be heard, with speaker, emotion and its strength, and the panel it belongs to; leave it unmatched rather than guessing.
8. **Variants.** For a weak panel, propose at least three producible alternatives with a short reason each, and let the user pick.

## Approval gates

Stop for the user after the episode split, after the bible (looks locked) and after each episode's storyboard. Nothing is generated before the storyboard of that episode is approved, and a changed look re-opens every panel that uses it.

## Deliverable

The planning files per episode, a cost table per generation unit, and the prompt for each panel assembled from its locked look, location, cinematography and acting notes. Hand assembly or rendering of the final cut to the user's editor of choice; for animated titles or code-built inserts, suggest motion-studio.

## Provenance

- `ai-short-drama` — `EvoLinkAI/ai-short-drama` · fork `rosaldo/ai-short-drama@3991bbb170fe15ee4f8ea403807f7da1c877a3da` · Licence: NOASSERTION per GitHub (the LICENSE file at that commit is Apache-2.0 text; README badge says MIT) — treated as doc/reference only until the owner confirms · FUNDIR — staged story-to-drama planning distilled from its prompt design; no app, worker, template or prompt text copied.
  - Third-party gate: CAUTION — SkillSpector 02894ec5 static; HIGH hits are setup docs and the app's own prompts. Guardrails: licence NOASSERTION ⇒ doc/reference only; do not run or deploy the app without updating its flagged dependencies (postcss, picomatch, MCP SDK, fast-xml-parser); prompt templates paraphrased, never copied.

Technique distilled from documentation and prompt design; no upstream scripts, binaries, model files, templates or verbatim prompt bodies are vendored here. Attribution above is the record of origin.
