# Adapter Kimi — Maestro lookup

- **Mode:** `instruction-driven` (class (b), convention). Target: `~/.config/kimi/agents/maestro/system.md` (scope `user`; declared only).
- **Surface:** system.md of the `maestro` agent. No hook, runtime registration or pre-tool interception found for Kimi; **no deterministic runtime enforcement is claimed** and **no enforcement parity is claimed**.
- **Fail-closed:** a missing or failed lookup blocks the delegation **by RULE, not by hook**; no fallback to the model's memory, no invented suggestion.
- **Target model:** `registration.block` is the whole document the generic installer writes to the target, starting and ending with the `neogo-kimi-maestro-lookup` marker pair. Inside it there is a single `neogo-agent-lookup-rule` block, byte-identical to `adapters/maestro-agent-lookup.rule.md`; no slugs, descriptions, tools, index or second copy of the rule.
- **Single CLI:** `uvx python "<install-dir>/agent-lookup.py" --name "<exact agent name>"`: the installed copy of the CLI and the index (without `source_path`) lives in `install-dir` (`~/.config/kimi/neogo-maestro-lookup`), with `VERSION`; the installed block does not reference the repository. `--uninstall-lookup` removes the block and the copy.
- **Installer/gate contract:** `target` (one line, with `~/`) and `registration.block` (markers on the first and last line). Registration discovered in `adapters/kimi/`; no staging in `hooks/`. No fixed ID, path or matcher in this adapter.
- **Status:** local model only. The real target under `$HOME` was not written; no global sync ran in the real repository.

Read-only local validation: `uvx python adapters/kimi/verify.py` (no arguments). It compares the block bytes with the template, checks target/mode/table, internal and external marker duplication and pointers; exit 3 with an explicit fix on drift, no writes.
