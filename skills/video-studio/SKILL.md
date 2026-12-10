---
name: video-studio
description: Run a whole video production from a brief — research, proposal with cost, script, scene plan, assets, edit, compose and a post-render review — picking per scene between the user's own footage, free stock or archive clips, generated clips and code-rendered graphics, with an approval gate before anything is paid for or rendered. Use when the user wants a finished explainer, documentary montage, trailer, talking-head edit, screen demo, podcast or long-video clip batch, or a dubbed version, and no narrower skill fits. Not for a code-only motion graphic (motion-studio), a shot-by-shot breakdown of an existing video (video-analysis) or a story turned into a serial drama (ai-short-drama).
metadata: { agent: short-video-editing-coach }
---

# Video studio

The agent is the producer: it plans, chooses tools, checks its own work and asks before every creative or paid decision. Reply in the user's language. Work in the project's own directory; every stage leaves a file there so a run can stop and resume.

## 1. Route first

Name the production type before anything else and write it into the plan: explainer, motion graphics, presenter or avatar, cinematic teaser, clip batch from a long source, documentary montage from footage, hybrid (own footage plus generated support), dub or localization, podcast to video, screen demo, talking head. Read `references/pipeline-stages.md` for what each type needs from each stage.

Hand off instead of duplicating: a scene that is pure motion graphics goes to motion-studio; a reference video the user wants copied in style goes to video-analysis first; a story that needs recurring characters across episodes goes to ai-short-drama.

## 2. Check what is actually available

List the tools, local models and API keys present on this machine before promising a look. Probe; do not assume. Say plainly when the brief needs something missing and offer the nearest honest route (for example real stock footage instead of a paid video model). Never install a tool, pull a model or run a downloaded install script without the user's yes.

## 3. Stages

`research → proposal → script → scene plan → assets → edit → compose → review`

- **Research.** Ground claims in current sources and keep the links; no fact in the script without one.
- **Proposal.** Two or three distinct concepts, each with the route per scene, the tools, a sample frame or clip when cheap, and the total estimated USD cost with source and date. The user picks one.
- **Script and scene plan.** Timed lines, then one row per scene: source type, asset, on-screen text, sound, duration. A scene plan that would read as a slideshow of stills is redesigned here, not after rendering.
- **Assets.** Generate or fetch scene by scene. Show a contact sheet with takes, prompts and per-asset cost, and wait for approval before the next paid batch.
- **Edit and compose.** One timeline holds picture, voice, music, effects and subtitles; mix once at the end.
- **Review.** Probe the output (duration, codecs, resolution, loudness), sample frames at every cut, and compare against the approved plan. Fix and re-render; never ship a render you have not looked at.

## 4. Budget and safety

- A spend cap is agreed in the proposal; stop and ask before crossing it. Every paid call has a declared cost and uses the user's own key, read from the environment and never printed.
- Stock, archive and downloaded media: record source and licence per clip; skip anything whose licence does not allow the use.
- No pipe-to-shell installers, no tool that rewrites its own instructions, no upload or publishing step unless the user asks for it.

## 5. Deliver

The final file, the plan it matches, the per-scene source and licence list, the actual spend against the estimate, and what still falls short.

## Provenance

- `OpenMontage` — `OpenMontageInc/OpenMontage` · fork `rosaldo/OpenMontage@ba0f204eabf9e9e7ecbc7ad2f14a0c4988e39745` · Licence: AGPL-3.0 at the root; vendored sub-skills carry their own (manim packs MIT; HeyGen hyperframes not verified) · FUNDIR — idea-level restatement of the staged, agent-driven production flow; no code, manifest, SKILL.md or prose reused.
  - Third-party gate: CAUTION — SkillSpector 02894ec5 static plus a semantic read at the pinned commit. Guardrails: AGPL ⇒ doc/reference only, technique rewritten; any later import is per sub-skill with its own gate and its own licence check; never follow third-party `curl | bash` installers; self-edit or open-a-PR invitations removed; paid-API paths need a declared cost and the owner's key.

Technique distilled from documentation; no upstream scripts, binaries, model files, pipeline manifests or verbatim SKILL.md bodies are vendored here. Attribution above is the record of origin.
