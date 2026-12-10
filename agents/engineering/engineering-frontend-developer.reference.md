# Reference — Frontend Developer

## Agent, Visual-Builder and Web3 Interfaces

### Page builders stored as data
- The saved page is plain data: an ordered list of blocks, each with a component type and its props, plus the root props and any named drop zones. The database stores that document; it never stores markup.
- One registry maps each type to its fields (what the editor lets an author change) and its render function. The editor and the public page import the same registry, so what the author saw is what ships.
- Data that comes from elsewhere (a product price, a CMS entry) is resolved by a per-component resolver at save or render time, and on the server for server components, so the stored page keeps only references.
- Version the document shape. When a component's props change, write a migration for old pages instead of branching in the render function; run the editor's own migration helper after a library upgrade.
- Treat the page document as untrusted input when authors are not your own team: validate it against the registry (unknown types dropped), and pass any rich text through a sanitizer such as DOMPurify before it reaches the DOM.
- Lock what authors may do with per-component permissions (no delete, no move, read-only root) rather than hiding buttons with CSS.

### WebGPU without hidden state
- Acquire adapter and device once and hand that single context to every function; no module-level globals, so two canvases or a test harness each get their own device.
- Each frame states its work: which target, which pass, what is cleared and drawn. For small or shader-driven scenes this beats an implicit scene graph you have to reason about.
- Derive the shader interface (binding names, uniform types, layouts) from the WGSL itself, so renaming a uniform fails the build rather than the frame. Write uniforms in place and only those that changed this frame.
- Make the canvas a render target that keeps its own size current, and clamp the device-pixel ratio between 1 and 2 to bound fill cost on dense screens.
- In CI, render on a headless device (Dawn under Node) and read the pixels back, or use a deterministic mock device for logic-only tests; assert on pixel values, not on eyeballed screenshots.
- Give each effect a shipped-size budget enforced in CI, and prune unused shader declarations before minification.
- Keep a fallback (CSS, Canvas 2D or a still image) for browsers without WebGPU, chosen from current compatibility data for the real target matrix.

### Agents inside the app
- The agent runs server-side behind one runtime endpoint; the browser talks to it over an agent-to-UI event protocol (AG-UI), so any agent framework behind that endpoint can drive the same front end.
- Frontend tools are browser-side functions the agent may call, each with a typed parameter schema and a handler: navigate, fill a form, filter a table. Register a tool in the component that owns its state, so it exists only while that screen is mounted.
- Share context on purpose: publish to the agent only the state it needs (the selected record, the active filter), described in plain words; never whole stores, tokens or secrets.
- Human in the loop: a tool that writes, sends or pays renders an approval card in the conversation and resolves only with the user's answer; a rejection reaches the agent as an ordinary result it must handle.
- Generative UI: map tool calls and agent state to your own components (progress, preview, result) rather than streaming prose that describes them.
- Turn telemetry off in every environment with COPILOTKIT_TELEMETRY_DISABLED=true (DO_NOT_TRACK=1 is honoured too), and keep model keys on the server.

### Wallet connection UI
- The connect modal sits on the same wagmi config; its default-config helper builds that config from the app name, the chains and a WalletConnect project id (free, from WalletConnect Cloud). Set the ssr flag when the app renders on the server.
- Provider order: TanStack Query outside, wagmi inside it, the wallet-kit provider innermost. Its connect button then covers connecting, switching chains and showing account and balance.
- Customize through the theme API, or a custom button render function that receives the connection state, instead of restyling internals with CSS.
- Sign-In with Ethereum, when needed, goes through its authentication adapter backed by your own server session (nonce, verify, sign out).
- Privacy: with RAINBOW_PROVIDER_API_KEY set, an enhanced provider sends wallet addresses to Rainbow's service. Leave it unset unless the owner accepts that, and disclose it in the privacy notice if used.
- The wallet modal meets the same accessibility bar as the rest of the app: reachable by keyboard, focus trapped while open, visible focus.

### dApp state with reactive hooks
- One config lists the chains, a transport (RPC endpoint) per chain and the wallet connectors. The app sits inside the wagmi provider, itself inside a TanStack Query provider, so chain reads are cached, deduplicated and refetched like any other query.
- Contract reads are queries keyed by address, function and arguments; give them a refetch interval or invalidate them after a confirmed write instead of polling by hand.
- A write has three steps the UI shows apart: simulate the call (catches reverts and bad arguments before the wallet opens), send it (the wallet signs and returns a hash), then wait for the receipt. Only the receipt means success.
- Errors are typed: show user rejection, wrong chain, insufficient funds and contract revert as distinct messages, and offer a chain switch instead of failing.
- With server rendering, persist the connection in cookie storage and hydrate it from the request cookie, so the first render matches the wallet already connected.
- From v3 the account hooks are named for connections (useConnection replaces useAccount) and the app installs connector SDKs itself: add only the connectors you ship.
- Unit-test flows with the built-in mock connector instead of a real wallet.

### Headless rendering as the agent's eyes
- Whatever the stack, give the app a headless mode: render a given state to an image and dump the element tree (key, role, label, checked or focused state, bounds). That pair is what an agent checks its own UI change against.
- Drive the headless app with scripted input (press a key, activate the element with a given key) and assert on the tree, not on pixel coordinates; keep the image for the human review.
- Stable element keys plus real accessibility roles and labels serve the screen reader and the test at once: one investment, two payoffs.
- Declare motion as named spring presets on elements instead of ad hoc timers, so reduced motion switches them all off in one place.
- When a pre-release framework is pinned by git revision, use one revision everywhere it is referenced (workspace patches included) and verify the pins on every bump.
- A global keyboard hook, such as hold-to-talk, is off by default and enabled only when the product truly needs it.

### Chat interfaces from primitives
- Keep conversation state (the runtime) apart from the visuals. A runtime adapter talks to the backend (an AI SDK stream, a LangGraph graph, an AG-UI or A2A agent, your own HTTP stream); components only read messages and dispatch actions, so a new backend leaves them untouched.
- When the app already owns the message list in its own store or database, wrap that store as an external-store runtime instead of keeping a second copy inside the chat library.
- Build the visible chat from primitives you style yourself. Copy the starter components into the project, where you own them, rather than fighting a closed widget with CSS overrides.
- The baseline is not optional: streamed text, scroll that follows new tokens only while the user has not scrolled up, retry and edit of a message, attachments, markdown with highlighted code, keyboard submit, and a polite live region announcing replies.
- Tool calls are message parts. Register a renderer per tool name with running, done and failed states; a tool that changes anything shows an inline approve or reject before its result goes back to the model.
- Provider keys live on the server route that streams the reply; the browser never receives them.

## Provenance

Every technique above was written for this repository after reading the owner's fork at the commit given. No upstream code, prose, script, template or skill was copied.

### puck
- Upstream: puckeditor/puck · fork rosaldo/puck @ 2d509ec97a608f635ef74bc110a1dbf98f6365b3 (main)
- Licence: MIT (permissive; single root LICENSE)
- Gate: APPROVE (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd)
- Guardrails: sanitize rich-text and page data (e.g. DOMPurify) before the fallback renderer when authors are untrusted; the next-ai recipe is a paid third-party service and is not part of this reference

### vgpu
- Upstream: vercel-labs/vgpu · fork rosaldo/vgpu @ 7bbd7bcd3ca3f51c9843a2df5d9a47a8b4791d98 (canary)
- Licence: MIT (permissive); the models under apps/docs/public/models carry their own licences, to be checked before any redistribution
- Gate: APPROVE (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd, static, --no-llm, plus a semantic reading at the pinned commit)
- Guardrails: use as a library or reference; do not run its .codex/scripts or .subharness on the main host without review; pin the version whenever its CLI is run through npx

### CopilotKit
- Upstream: CopilotKit/CopilotKit · fork rosaldo/CopilotKit @ 75d5105e6ce9b35cc608157431d93d13aef6c77a (main)
- Licence: MIT for the root and packages/; showcase/ is under a proprietary source-available licence and the vendored transitions skill under its own licence: both excluded and not used for this reference
- Gate: CAUTION (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd)
- Guardrails: set COPILOTKIT_TELEMETRY_DISABLED=true in any use; exclude showcase/ and the vendored transitions skill from any copy; reference only, with MIT attribution for any code ever taken from packages/

### rainbowkit
- Upstream: rainbow-me/rainbowkit · fork rosaldo/rainbowkit @ 03360ee924cfa6af13ff1d623b356bf5a170348e (main)
- Licence: MIT (permissive)
- Gate: APPROVE (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd)
- Guardrails: reference for the frontend agent; the enhanced provider sends wallet addresses to Rainbow when its API key is set; do not reuse the vendored contracts in examples/ as our code

### wagmi
- Upstream: wevm/wagmi · fork rosaldo/wagmi @ 07cc6bffd33db61e026d7331ae608e8ac516ad96 (main)
- Licence: MIT (permissive)
- Gate: APPROVE (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd, static, --no-llm, plus a semantic reading at the pinned commit)
- Guardrails: consume the published version pinned with a lockfile, and never use the create-wagmi templates without pinning versions; wallet connectors (WalletConnect, Coinbase, MetaMask) pull third-party SDKs, so review only the ones actually used

### rune
- Upstream: anomalyco/rune · fork rosaldo/rune @ e986812c25337faa5a5397ae7f29d0cf69462291 (dev)
- Licence: MIT at the root; vendored naga, parley_engine and wgpu-hal MIT/Apache-2.0, sctk-adwaita MIT, crates/rune-highlights/vendor Apache-2.0
- Gate: APPROVE (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd, plus a semantic reading)
- Guardrails: use as reference or code; enable the global keyboard hook only when the product really needs a hold-to-talk shortcut

### assistant-ui
- Upstream: assistant-ui/assistant-ui · fork rosaldo/assistant-ui @ d74241ac6a5d2aa628864353f42e04803993c808 (main)
- Licence: MIT (permissive)
- Gate: CAUTION (skillspector@02894ec5b8a0a70637df5a6b45763de92940cedd)
- Guardrails: use as a library or reference only and never install its .claude/skills; do not run its setup-agent flow (remote, mutable agent instructions), and never with --unattended; keep OPENAI_API_KEY and every other key in the environment, never committed from demo routes
