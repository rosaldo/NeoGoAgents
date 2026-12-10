# Reference — AI Engineer

## Provenance

- `BitNet` — upstream `microsoft/BitNet`, fork `rosaldo/BitNet` @ `0b341e582afbf9e1011f24744b554c96a3477eb5` · Licence: MIT · COMPLEMENTAR — low-bit CPU inference practice distilled from the documentation; nothing built or installed.
  - Third-party gate: APPROVE (SkillSpector @ `02894ec5`) — guardrails: reuse as prose/reference under MIT with attribution, not as an agent extension; any build or model download runs in a sandbox, never on the owner host; model weights carry their own licence.
- `Bonsai` — upstream `PrismML-Eng/Bonsai-demo`, fork `rosaldo/Bonsai` @ `1b0c5a2fb8c268945357e7968063ad02817f3451` · Licence: Apache-2.0 (vendored three.js under MIT) · COMPLEMENTAR — low-bit packing, draft-head and sampling discipline distilled from the documentation; demo, setup scripts, web UI and weights not installed.
  - Third-party gate: CAUTION (SkillSpector @ `02894ec5`) — guardrails: do not install the webui extra (open-webui 0.10.2) without bumping past its advisories; the agent demo and the logging proxy run only in a sandbox, since transcripts may hold tool results and `UPSTREAM_KEY` goes to whatever `UPSTREAM_URL` is set; reuse as code/doc/reference under Apache-2.0 with attribution; model weights carry their own licence.
- `colibri` — upstream `JustVugg/colibri`, fork `rosaldo/colibri` @ `3f367b9bd0b426db1856948c0df94219e1b1a0b7` · Licence: Apache-2.0 · COMPLEMENTAR — hot/warm/cold expert placement for large MoE models distilled from the documentation; engine, MCP server and models not installed.
  - Third-party gate: CAUTION (SkillSpector @ `02894ec5`) — guardrails: the MCP `install` tool runs only with explicit owner consent per call (disk, bandwidth, build; downloads reach hundreds of GB); the server binds to `127.0.0.1` and the cluster token never goes into shared configs; prefer releases that ship `SHA256SUMS.txt` and reject engine assets that cannot be verified.

Technique distilled from upstream documentation; no upstream script, binary, model file or verbatim text is vendored here. Attribution above is the record of origin.
