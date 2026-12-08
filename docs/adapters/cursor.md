# Adapter Cursor — Maestro lookup

- **Mode:** `instruction-driven`. Target: `repo:.cursor/rules/maestro-lookup.mdc` (scope `repo`).
- **Surface:** project rule convention (`.mdc`). No runtime hook or registration found for Cursor; **no enforcement parity is claimed** and no deterministic runtime enforcement is claimed.
- **Fail-closed:** a missing or failed lookup blocks the delegation **by RULE, not by hook**; no fallback to the model's memory, no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/cursor`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/cursor/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Status:** local model only. The real `.cursor/` path was not written and no global sync ran in the real repository.

Read-only local validation: run this directory's verifier with `uvx python adapters/cursor/verify.py`, no arguments. It compares the block bytes with the template, checks the target, mode and declarative table, internal/external duplication and pointers, and fails with exit 3 and an explicit fix on drift; it writes nothing.
