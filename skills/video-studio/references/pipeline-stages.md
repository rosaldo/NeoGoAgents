# Pipeline stages by production type

What each production type leans on at each stage. Every type still passes every stage; a light stage is short, never skipped.

| Type | Research | Main picture source | Sound | Review focus |
| --- | --- | --- | --- | --- |
| Explainer | heavy: facts and figures with links | generated stills or clips, code-rendered diagrams | narration, light music | every claim on screen matches a source |
| Motion graphics | light | hand off to motion-studio | beat-aligned music | motion-studio's own review |
| Presenter or avatar | light | the user's recording or a consented avatar | the presenter's voice | lip sync, framing, consent on record |
| Cinematic teaser | mood references | generated clips, footage | score first, then cuts on the beat | continuity across cuts |
| Clip batch from a long source | transcript of the source | the source itself | source audio | each clip stands alone; ranking is explained |
| Documentary montage | theme and archive search | free stock and open archives, ranked by fit | music, sparse narration | every clip has a source and a licence that allows the use |
| Hybrid | light | the user's footage plus generated inserts | source audio | inserts match the footage's light and grade |
| Dub or localization | glossary and names | the original picture | translated voice, original background bed | timing per segment, speakers kept apart |
| Podcast to video | episode highlights | waveform, captions, a few stills | the podcast audio | caption accuracy |
| Screen demo | the product's real flow | screen capture | narration | no secret or personal data on screen |
| Talking head | light | the user's footage | the speaker | cuts on breath, jump cuts covered |

## Gates that hold for every type

1. After the proposal: concept, route per scene and cost cap approved.
2. After the scene plan: no scene is a still on screen for longer than its line needs; a slideshow risk is fixed in the plan.
3. Before each paid asset batch: contact sheet approved.
4. Before delivery: the review passed on the rendered file, not on the plan.

## State to keep

A small JSON checkpoint per stage in the project directory: what was decided, by whom, with which inputs, and the spend so far. A resumed run reads the checkpoints instead of asking again.
