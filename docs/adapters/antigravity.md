# Adapter Antigravity — Maestro lookup

- **Mode:** `hook-capable` **by evidenced registration** of the `agency-maestro-lookup` skill. Target: `~/.gemini/config/skills/agency-maestro-lookup/SKILL.md` (scope `user`; declared only).
- **Surface:** evidenced skill registration, with the interception point declared at skill load. **There is no proven pre-tool hook**; **no parity is claimed** with `PreToolUse` or `tool.execute.before`. No deterministic runtime enforcement is claimed.
- **Fail-closed:** a failed or missing lookup = no delegation, as a RULE at the declared interception point; no fallback to the model's memory and no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools or copy of the index.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`~/.gemini/neogo-maestro-lookup/antigravity`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with `~/`) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/antigravity/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Status:** local model only. The real target under `$HOME` was not written; no global sync ran in the real repository.

Read-only local validation: run this directory's verifier with `uvx python adapters/antigravity/verify.py`, no arguments. It compares the block bytes with the template, checks the target and mode in the declarative table, checks that the surface is described honestly and the pointers, and fails with exit 3 and an explicit fix on drift; it writes nothing.
