# Stage contracts

Each stage writes one JSON file per episode (or per clip) next to the user's story. A later stage refuses to start when the file it reads fails these checks; report the failing rule and the item, then fix the earlier file rather than patching around it.

## Files and the fields they need

| File | One entry per | Must carry |
| --- | --- | --- |
| `episodes.json` | episode | number, title, one-line summary, word estimate, exact start and end anchors from the source |
| `clips/<ep>.json` | clip | start and end anchors (at least five characters each), summary, location, characters, props |
| `bible.json` | character, location, prop | canonical name, aliases, profile, looks (id, reason for change, chosen description, rejected variants) |
| `board/<ep>-<clip>.json` | panel | number, visible action, characters with look id, location, scene type, shot size, camera move, seconds, motion prompt, source excerpt |
| `camera/<ep>-<clip>.json` | panel | composition, light, palette, mood, technical notes |
| `acting/<ep>-<clip>.json` | panel | per character: name and one observable instruction |
| `voice/<ep>.json` | line | speaker, text, emotion, strength (0.1–0.5), panel number or null |

## Checks between stages

- **Coverage.** Episode anchors and clip anchors appear in the source in order; together they cover the text once. A missing or duplicated span fails.
- **Balance.** Report the shortest and longest episode against the target length; flag a spread the user should see before approving.
- **Names.** Every character, location and prop named in a clip, panel or voice line resolves to a bible entry or one of its aliases. Unknown names stop the stage.
- **Counts.** Camera and acting files have exactly as many entries as the storyboard they annotate.
- **Looks.** A panel references a look id that exists and is locked. Prompts copy the locked description as is; a paraphrase drifts the face.
- **Order.** Panel numbers are consecutive and their source excerpts follow the clip's text order.
- **JSON safety.** Every file parses. Straight double quotes inside text values are normalized before writing.

## Prompt assembly

For each panel, build the generation prompt from four parts in a fixed order: the locked look of each character on screen, the location description, the camera rule set, then the acting notes and motion prompt. Keep the order stable across a project so changes in output trace back to one changed input.
