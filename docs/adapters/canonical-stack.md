# Canonical integration stack

The **only** set registered as an installed integration stack for this fork. Everything else in `adapters/` is a harness adapter or a documented technique, not an extra runtime. Bring your own keys: no key, token, `.env` or credential file is versioned here.

**Decision record (owner, 24/11/2026 — Task 21):** the canonical stack is documented here as BYOK runtime guidance, **not** added as ids in `tools.json`. `tools.json` keeps its 16 harness adapters and `check-tools.sh` stays green. Source: `project-tasks/forks-index_consolidacao-agency-agents-tasklist.md` (Task 21) and `project-docs/forks-index_context-baseline.md`.

| Component | Role | Install contract | Verify |
| --- | --- | --- | --- |
| `codebase-memory-mcp` | Code knowledge graph: `search_graph` → `trace_path` → `get_code_snippet` → `query_graph` → `get_architecture` | MCP server registered in the client config with **`--no-hooks`** and an output cap (≤4k tokens per call by default). Prefer graph tools over grep/glob for code discovery. No repository hooks. | `search_graph(name_pattern=".*Agent.*")` returns nodes; a single call stays under the cap. |
| `litellm` | BYOK model gateway: one interface, provider keys supplied by the owner at runtime | Local client config only; keys injected from the environment of the calling process, never written into this repo. | `uvx --with litellm==1.110.3 python -c "import litellm; print(litellm.__version__)"` |
| `memanto` | Session/decision memory across agent handoffs | MCP entry with a local data directory outside the repo; tag by agent and project. The Maestro ledger remains the source of truth for pipeline state. | Recall a decision written in the previous session. |
| `zvec` | Local vector index for retrieval experiments | Local index directory, rebuildable from source documents; no hosted endpoint by default. | Index a small fixture and retrieve it by semantic query. |
| `LocalAI` | Local OpenAI-compatible inference endpoint | Self-hosted process on the owner's machine; base URL supplied by configuration, no baked URL in prompts or agents. | `curl --fail http://<local-host>:<port>/v1/models` with the owner's address. |
| `koon-mcp` | MCP bridge for codebase context | Registered only when the host exposes the required tools; no second "code graph" entry competing with `codebase-memory-mcp`. | Tool list contains the bridge tools and no duplicate graph tool set. |
| `GhidraMCP` | Binary/decompilation support for authorized targets | Local Ghidra installation plus MCP bridge; explicit approval before touching a target artifact. Never part of an auto-loaded skill. | Decompile a known sample and compare a symbol with the shipped artifact. |

## Rules

1. **One graph server.** `codebase-memory-mcp` is the canonical code-graph provider. `koon-mcp` is a bridge, and any other graph-shaped tool stays in [the technique/fallback doc](technique-fallbacks.md) — never a second installed graph server.
2. **`--no-hooks` always.** The graph server must not inject instructions into every turn. Cap its output so a broad query cannot flood the context budget.
3. **BYOK.** Keys live in the owner's environment or client config outside the repository. A config example may contain placeholder names only. Never paste a token into a prompt, an agent, a skill or a commit message.
4. **Python goes through `uvx`.** Use `uvx <tool>`, `uvx python -m ...` or `uvx --with <pkg> python -c "..."`. Other package-manager subcommands, installers and bare interpreters are out.
5. **No redundant installs.** Installing a component here does not mean duplicating a harness adapter from `tools.json`: adapters render agents, this stack provides runtime services.

## Setup

See [`setup.sh`](../../adapters/canonical-stack/setup.sh) for a read-only preflight that reports which components are reachable and prints the MCP config shape. It writes nothing and asks for no credentials. The owner applies the config in their own client.

## Provenance

Registry entries follow the canonical fork inventory (`20261123-231543`): these seven are the P3 stack marked for real installation. No upstream source, model or binary is vendored in NeoGoAgents.

## Documented integrations (external services, not installed)

Registered from the 2026-12-09 neogo-update round. Each entry is a service the owner may run on their own machine or server; none is installed by `setup.sh` or listed in `tools.json`, and none joins the canonical stack above. Base URLs, tokens and device keys come from the owner's configuration at runtime: no address is fixed in this repository. Services under a copyleft (GPL/AGPL) or proprietary licence are reached only as a separate process over their network interface; no source is copied, linked or vendored.

| Component | Role | How it runs | Verify |
| --- | --- | --- | --- |
| `OpnForm` | Form builder with a remote MCP server: an agent drafts and previews a form; with an OAuth grant it also manages workspace forms and reads submissions | Owner picks the hosted free plan or a self-hosted instance; the MCP endpoint and OAuth grant live in the owner's client config. External service only | Client tool list shows the form tools; a draft form opens in its preview link |
| `paca` | Self-hosted Scrum board where agents and people share tasks, notes and project documents over MCP | Owner's server; MCP endpoint and token in the client config. No Paca plugin is enabled before its own review | A task created over MCP appears on the board; a project document pulled as Markdown accepts an edit pushed back |
| `databasus` | Scheduled PostgreSQL backups (logical dump, physical and incremental) to storage the owner chooses, with notifications and restore checks | Container beside the database; storage credentials and notification targets in the owner's environment. Image or binary taken from upstream releases and checked against published checksums | Restore the latest backup into a scratch database and compare a row count with the source |
| `mcp-3D-printer-server` | MCP bridge from the agent to 3D printers (OctoPrint, Klipper/Moonraker, Duet, Repetier, Bambu Lab, PrusaLink/Prusa Connect, Creality): status, upload, slicing, jobs | Local MCP process on the printer's LAN; printer host and key from the owner's environment. A container never uses host networking outside that LAN | Read status and temperatures without starting anything; any heat-up or motion command waits for an explicit yes from the owner |
| `omniget` | Local downloader for links the owner is entitled to keep (video, audio, purchased courses), exposed to the coding agent as an MCP server | Desktop app on the owner's machine; MCP endpoint on loopback only. Its agent plugin and browser extension are not installed into the owner's profile | Tool list shows the downloader tools; a short public-domain clip lands in a scratch folder |
| `textbee` | SMS gateway: an Android phone and its SIM send and receive text messages behind a REST API, webhooks and MCP | Self-hosted API plus the owner's phone; device key and base URL in the owner's environment. The app and client default to the vendor host `api.textbee.dev`, which must be replaced by the self-hosted address before any 2FA code or inbound message flows | One SMS to the owner's own number through the self-hosted API shows in the device log, and no request reaches `api.textbee.dev` |
| `unstract` | Prompt-defined extraction of structured JSON from PDFs, images and scans, served as an API or an MCP server | Self-hosted Docker Compose stack (8 GB RAM minimum) on a host not exposed to the internet; model keys are the owner's (BYOK). Not deployed at the reviewed commit until its flagged dependencies are upgraded | Extract fields from a fixture PDF and compare the JSON with expected values |
| `ACE-Step-1.5` | Open music model: prompt and lyrics to a song of 10 s to 10 min, served through LocalAI's `ace-step` backend or the model's own REST API | Owner's GPU machine; base URL from configuration and API key in a request header, never in the query string. Installed pinned with `uv`, weights downloaded by the owner and never committed | Generate a 10 s clip from a short prompt through the configured backend |
| `casdoor` | Self-hosted identity and access management (OAuth 2.0, OIDC, SAML, LDAP, SCIM, WebAuthn) with a gateway that controls which agents reach which MCP servers | Owner's server, pinned to a release whose flagged dependencies are fixed; issuer URL and client secrets in the owner's config. Only the Apache-2.0 tree is used | `<issuer>/.well-known/openid-configuration` resolves and a test client completes one sign-in |
| `ComfyUI` | Node-graph generation backend for image, video, audio and 3D, driven by saved workflows over its HTTP API | Owner's GPU machine, bound to 127.0.0.1. Separate process only | Queue a small saved workflow through the local API and receive the output file |

### Provenance and guardrails

Each row records the fork commit the gate reviewed. A guardrail here is a precondition for running the service, not a suggestion.

| Component | Upstream | Fork @ SHA | Licence | Gate | Guardrails |
| --- | --- | --- | --- | --- | --- |
| `OpnForm` | `OpnForm/OpnForm` | `rosaldo/OpnForm` @ `9944145e` | AGPL-3.0; `api/app/Enterprise/` proprietary (restricted: doc only) | APPROVE | Reference only, no AGPL code in Agency code; never use `api/app/Enterprise/`; do not run its `deploy/` scripts or install its bundled agent skills |
| `paca` | `Paca-AI/paca` | `rosaldo/paca` @ `4832481f` | Apache-2.0 | APPROVE | Plugins run with MCP tool access: review each one before enabling; if its PDF viewer dependency is reused, upgrade past GHSA-hq66-cqwq-w95j |
| `databasus` | `databasus/databasus` | `rosaldo/databasus` @ `6d5ed5db` | Apache-2.0 | CAUTION | Reference only; never trust binaries committed in the repo, rebuild or fetch from upstream with checksums; do not import its agent hooks or skills without a separate review |
| `mcp-3D-printer-server` | `DMontgomery40/mcp-3D-printer-server` | `rosaldo/mcp-3D-printer-server` @ `a79c3773` | GPL-2.0 (restricted: doc only) | CAUTION | Human confirmation before printing or starting a job (heat and physical motion); no code-CAD run without a bwrap or Seatbelt sandbox; the FULU slicer bridge only by owner decision; no host networking outside the printer LAN |
| `omniget` | `tonhowtf/omniget` | `rosaldo/omniget` @ `21eb3538` | GPL-3.0 (restricted: doc only) | CAUTION | No code copied; do not install its plugin in the owner's agent home (hooks on every prompt), test with a throwaway HOME and a loopback MCP URL; do not install its browser extension (social-network cookie access) |
| `textbee` | `textbee/textbee` | `rosaldo/textbee` @ `b8b0c07f` | AGPL-3.0-only from 2026-11-04, MIT before (restricted: doc only) | CAUTION | Self-host the API, never send received SMS or 2FA codes to `api.textbee.dev`; use the store build without self-update or a pinned source build; keep web analytics off; modifying the network service obliges publishing them |
| `unstract` | `Zipstack/unstract` | `rosaldo/unstract` @ `857b6f90` | AGPL-3.0 (restricted: doc only) | CAUTION | Upgrade Authlib, Django, DRF and social-auth before any deploy; keep the Docker socket mount off internet-facing hosts; its bundled agent skills target its own repo and are not copied |
| `ACE-Step-1.5` | `ACE-Music/ACE-Step-1.5` | `rosaldo/ACE-Step-1.5` @ `ca1e85fe` | MIT | CAUTION | Prose distilled only, no scripts, weights or lockfiles; API key in a header, destinations limited to documented hosts; pinned `uv` install, no pipe-to-shell installer; its bundled skills have broad triggers and Bash access, narrow them before any install |
| `casdoor` | `casdoor/casdoor` | `rosaldo/casdoor` @ `bdabc4de` | Apache-2.0; `ee/` and `web/src/ee/` proprietary (restricted: doc only) | CAUTION | Nothing from `ee/` or `web/src/ee/`; if deployed, drop the passwordless sudo line from the image and the hostPath volume from its Kubernetes manifest; upgrade coraza, otel, aws-sdk-go-v2, go-redis and gorilla/websocket first; custom HTML is admin-only trusted input; review its MCP tool descriptions before connecting an agent |
| `ComfyUI` | `Comfy-Org/ComfyUI` | `rosaldo/ComfyUI` @ `43fe2cb0` | GPL-3.0 (restricted: doc only) | CAUTION | No code copied; bind 127.0.0.1; custom nodes run arbitrary Python, none installed without review |
