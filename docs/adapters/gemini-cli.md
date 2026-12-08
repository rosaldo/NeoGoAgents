# Adapter Gemini CLI — Maestro lookup

- **Mode:** `instruction-driven`. Target: `repo:.gemini/agents/maestro.md` (scope `repo`).
- **Surface:** agent file convention. No runtime hook or registration found for Gemini CLI; **no enforcement parity is claimed**.
- **Fail-closed:** a missing or failed lookup blocks the delegation **by RULE, not by hook**; no fallback to the model's memory, no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target. The marked rule block is byte-identical to `adapters/maestro-agent-lookup.rule.md`; the file holds no slugs, descriptions, tools or copy of the index.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`repo:.neogo-maestro-lookup/gemini-cli`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with the `repo:` prefix) and `registration.block` (opening and closing markers on the first and last line). Registration discovered in `adapters/gemini-cli/`; no manual staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Status:** local model only. The real `.gemini/` path was not written and no global sync ran in the real repository.

Read-only local validation: run this directory's verifier with `uvx python adapters/gemini-cli/verify.py`, no arguments. It compares the block bytes with the template, checks the target and mode in the declarative table, and fails with code 3 and an explicit fix on drift; it writes nothing.
