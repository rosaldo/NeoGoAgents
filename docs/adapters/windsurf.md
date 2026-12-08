# Adapter Windsurf — Maestro lookup

- **Mode:** `instruction-driven`. Target: `repo:.windsurfrules` (scope `repo`).
- **Surface:** project rules convention in `.windsurfrules`. No runtime hook or registration found for Windsurf; **no enforcement parity is claimed** and no deterministic runtime enforcement is claimed.
- **Fail-closed:** a missing or failed lookup blocks the delegation **by RULE, not by hook**; no fallback to the model's memory, no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/windsurf`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/windsurf/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Preservation (specific risk E.10):** the generic installer splices by markers, never rewrites the whole file. Every pre-existing line of `.windsurfrules` outside the block stays preserved byte for byte; the sync inserts the block when missing and replaces only the block when present. Re-sync is byte-identical.
- **Status:** local model only. The real `.windsurfrules` was not written and no global sync ran in the real repository.

Read-only local validation of the model: `uvx python adapters/windsurf/verify.py` (no arguments). It compares the block bytes with the template, checks target, mode and the declarative table, internal/external duplication, pointers and a second copy of the rule; it fails with exit 3 and an explicit fix on drift; it writes nothing.
