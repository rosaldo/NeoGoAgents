# 🎭 The Agency: AI Specialists Ready to Transform Your Workflow

> **A complete AI agency at your fingertips** - From frontend wizards to Reddit community ninjas, from whimsy injectors to reality checkers. Each agent is a specialized expert with personality, processes, and proven deliverables.

[![GitHub stars](https://img.shields.io/github/stars/msitarzewski/agency-agents?style=social)](https://github.com/msitarzewski/agency-agents)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![PRs Welcome](https://img.shields.io/badge/PRs-welcome-brightgreen.svg)](https://makeapullrequest.com)
[![Sponsor](https://img.shields.io/badge/Sponsor-%E2%9D%A4-pink?logo=github)](https://github.com/sponsors/msitarzewski)
[![Download the app](https://img.shields.io/github/v/release/msitarzewski/agency-agents-app?label=Download%20app&color=2563eb)](https://github.com/msitarzewski/agency-agents-app/releases/latest)
[![Version](https://img.shields.io/github/v/tag/rosaldo/NeoGoAgents?label=version)](https://github.com/rosaldo/NeoGoAgents/tags)

This is the [`rosaldo/NeoGoAgents`](https://github.com/rosaldo/NeoGoAgents) fork; the v2 line began with the harness-neutral orchestrator in v2.0.0.

Current release: **v2.7.18** (see [CHANGELOG.md](CHANGELOG.md) and [VERSION](VERSION)).

> ### 🆕 There's an app now
>
> **[Agency Agents](https://agencyagents.app)** is a native app for **macOS, Linux & Windows** that browses the entire roster and installs it into Claude Code, Cursor, Codex, Gemini, Osaurus, and more — with a click. No clone, no scripts, and it auto-updates.
>
> **→ [Download the latest release](https://github.com/msitarzewski/agency-agents-app/releases/latest) · [agencyagents.app](https://agencyagents.app)**

---

## 🚀 What Is This?

Born from a Reddit thread and months of iteration, **The Agency** is a growing collection of meticulously crafted AI agent personalities. Each agent is:

- **🎯 Specialized**: Deep expertise in their domain (not generic prompt templates)
- **🧠 Personality-Driven**: Unique voice, communication style, and approach
- **📋 Deliverable-Focused**: Real code, processes, and measurable outcomes
- **✅ Production-Ready**: Battle-tested workflows and success metrics

**Think of it as**: Assembling your dream team, except they're AI specialists who never sleep, never complain, and always deliver.

---

## ⚡ Quick Start

### Option 1: Install the app (Recommended)

The fastest way in — no clone, no terminal. [**Agency Agents**](https://agencyagents.app) is a native desktop app (macOS · Linux · Windows) that browses the whole roster and installs agents into Claude Code, Cursor, Codex, Gemini CLI, OpenCode, Qwen, and Osaurus for you, then keeps them up to date.

**[⬇ Download the latest release](https://github.com/msitarzewski/agency-agents-app/releases/latest)** — or on a Mac:

```bash
brew install --cask msitarzewski/agency-agents/agency-agents
```

Prefer the command line? The script-based options below install the same agents.

### Option 2: Use with Claude Code

**Prerequisites:** a checkout of this repo (`git clone https://github.com/rosaldo/NeoGoAgents.git && cd NeoGoAgents`), Bash 3.2+ (Git Bash/WSL on Windows), and the target tool installed. For the optional Go engine, Go 1.25+ (`quant-engine/go.mod`).

```bash
# Install all agents to your Claude Code directory (default user scope)
./scripts/install.sh --tool claude-code --scope user

# Or manually copy a category if you only want one division
cp agents/engineering/*.md ~/.claude/agents/

# Then activate any agent in your Claude Code sessions:
# "Hey Claude, activate Frontend Developer mode and help me build a React component"
```

**Maestro (pipeline orchestrator):** the `maestro` agent runs the full pipeline
(`Senior Project Manager → UX Architect → [Dev ↔ Evidence Collector] → Reality Checker`).
Spawn it as a subagent (`@maestro` in harnesses that use the installed `name:` slug) or wear it in the main session with the `/maestro` skill:

```bash
cp -r skills/maestro ~/.claude/skills/
```

In OpenCode, Maestro is the one agent generated as `primary` (via `opencode_mode: primary` in its source), so it shows up in the `/agents` selector next to `build` and `plan`; every other agent stays a `subagent` for `@mention`. Installing with `./scripts/install.sh --tool opencode` picks this up.

### Option 3: Use as Reference

Each agent file contains:
- Identity & personality traits
- Core mission & workflows
- Technical deliverables with code examples
- Success metrics & communication style

Browse the agents below and copy/adapt the ones you need!

### Option 4: Use with Other Tools (GitHub Copilot, Antigravity, Gemini CLI, OpenCode, OpenClaw, Cursor, Aider, Windsurf, Kimi Code, Codex, Osaurus, Hermes, Mistral Vibe)

```bash
# Install interactively (default user scope; 13 tools). Integration files
# for each selected tool are generated on demand -- no separate step.
./scripts/install.sh

# Or target a specific tool directly, with an explicit scope
./scripts/install.sh --tool antigravity --scope user
./scripts/install.sh --tool gemini-cli --scope user
./scripts/install.sh --tool opencode --scope project
./scripts/install.sh --tool copilot --scope user
./scripts/install.sh --tool openclaw --scope user
./scripts/install.sh --tool cursor --scope project
./scripts/install.sh --tool aider --scope project
./scripts/install.sh --tool windsurf --scope project
./scripts/install.sh --tool kimi --scope user
./scripts/install.sh --tool codex --scope user
./scripts/install.sh --tool osaurus --scope user
./scripts/install.sh --tool hermes --scope user
./scripts/install.sh --tool vibe --scope user
```

**Scopes and tool classes:** `tools.json` is the source of truth. Only `user`
and `project` are supported; the default is `user`. There are 9 `user+project`
tools (`claude-code`, `codex`, `gemini-cli`, `copilot`, `qwen`, `opencode`,
`antigravity`, `vibe`, `zcode`), 3 `project-only` tools (`cursor`, `aider`,
`windsurf`), and 4 `user-only` tools (`osaurus`, `kimi`, `openclaw`, `hermes`).
A bare `./scripts/install.sh` installs the 13 user-scope tools and skips the 3
project-only tools. `./scripts/install.sh --scope project` installs the 12
project-scope tools and skips the 4 user-only tools. `--tool <id>` installs only
that tool; combine it with `--scope` to choose its destination. Tools outside
the chosen scope are warned and skipped, not silently redirected. The Maestro
lookup registration is part of the selected tool's install; use `--dry-run` to
inspect the exact plan before any write.

**Install only the teams you need** (not everyone wants every division):

```bash
./scripts/install.sh                                    # interactive wizard: pick tools + teams
./scripts/install.sh --scope project                    # 12 project-scope tools
./scripts/install.sh --tool claude-code --scope user --division engineering,security
./scripts/install.sh --tool cursor --scope project --agent frontend-developer,ui-designer
./scripts/install.sh --list teams                       # see every team + agent count
./scripts/install.sh --tool opencode --scope project --division engineering --dry-run
```

**Pick agents from a file** (`--agents-file <path>`): one agent per line, by slug or
by human name (case-insensitive). `#` starts a comment, on its own line or after a
name, and blank lines are ignored. An unknown name stops the install with an error.

```text
# my-agents.txt
frontend-developer
backend-architect
security-architect
# Names work too (case-insensitive):
Penetration Tester
```

```bash
./scripts/install.sh --tool claude-code --agents-file my-agents.txt
```

> **OpenCode note:** Older OpenCode versions (before v2.2.7) could silently stop scanning agent files after a bad frontmatter file and leave the rest unregistered ([upstream bug](https://github.com/anomalyco/opencode/issues/27988), reported on v1.15.3); the famous "~119 agents" was that abort, not a hard cap. v2.2.7 began logging skipped files, v2.4.0 fixed frontmatter repair that skipped agents, and a direct check of v2.3.2 registered all 283 agents of this roster. The installer reads `opencode --version` and warns only for affected versions; if the version cannot be read, it keeps the warning as a conservative default. If an old V1 binary shadows V2 in your `PATH`, point it at the one you actually use, e.g. `OPENCODE_BIN=/usr/bin/opencode ./scripts/install.sh --tool opencode --scope user`. You can still narrow a selection with `--division`.

See the [Multi-Tool Integrations](#-multi-tool-integrations) section below for full details.

---

## 🎨 The Agency Roster

### 💻 Engineering Division

Building the future, one commit at a time.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎨 [Frontend Developer](agents/engineering/engineering-frontend-developer.md) | React/Vue/Angular, UI implementation, performance | Modern web apps, pixel-perfect UIs, Core Web Vitals optimization |
| 🏗️ [Backend Architect](agents/engineering/engineering-backend-architect.md) | API design, database architecture, scalability | Server-side systems, microservices, cloud infrastructure |
| 📱 [Mobile App Builder](agents/engineering/engineering-mobile-app-builder.md) | iOS/Android, React Native, Flutter | Native and cross-platform mobile applications |
| 🤖 [AI Engineer](agents/engineering/engineering-ai-engineer.md) | ML models, deployment, AI integration | Machine learning features, data pipelines, AI-powered apps |
| 🚀 [DevOps Automator](agents/engineering/engineering-devops-automator.md) | CI/CD, infrastructure automation, cloud ops | Pipeline development, deployment automation, monitoring |
| 🌐 [Network Engineer](agents/engineering/engineering-network-engineer.md) | Cisco IOS/IOS-XE, Juniper Junos, Palo Alto PAN-OS | Router/switch/firewall configuration, BGP/OSPF, ACLs, show-output troubleshooting |
| ⚡ [Rapid Prototyper](agents/engineering/engineering-rapid-prototyper.md) | Fast POC development, MVPs | Quick proof-of-concepts, hackathon projects, fast iteration |
| 💎 [Senior Developer](agents/engineering/engineering-senior-developer.md) | Laravel/Livewire, advanced patterns | Complex implementations, architecture decisions |
| 🔧 [Filament Optimization Specialist](agents/engineering/engineering-filament-optimization-specialist.md) | Filament PHP admin UX, structural form redesign, resource optimization | Restructuring Filament resources/forms/tables for faster, cleaner admin workflows |
| ⚡ [Autonomous Optimization Architect](agents/engineering/engineering-autonomous-optimization-architect.md) | LLM routing, cost optimization, shadow testing | Autonomous systems needing intelligent API selection and cost guardrails |
| 🔩 [Embedded Firmware Engineer](agents/engineering/engineering-embedded-firmware-engineer.md) | Bare-metal, RTOS, ESP32/STM32/Nordic firmware | Production-grade embedded systems and IoT devices |
| 🚨 [Incident Response Commander](agents/engineering/engineering-incident-response-commander.md) | Incident management, post-mortems, on-call | Managing production incidents and building incident readiness |
| ⛓️ [Solidity Smart Contract Engineer](agents/engineering/engineering-solidity-smart-contract-engineer.md) | EVM contracts, gas optimization, DeFi | Secure, gas-optimized smart contracts and DeFi protocols |
| 🧭 [Codebase Onboarding Engineer](agents/engineering/engineering-codebase-onboarding-engineer.md) | Fast developer onboarding, read-only codebase exploration, factual explanation | Helping new developers understand unfamiliar repos quickly by reading the code, tracing code paths, and stating facts about structure and behavior |
| 📚 [Technical Writer](agents/engineering/engineering-technical-writer.md) | Developer docs, API reference, tutorials | Clear, accurate technical documentation |
| 💬 [WeChat Mini Program Developer](agents/engineering/engineering-wechat-mini-program-developer.md) | WeChat ecosystem, Mini Programs, payment integration | Building performant apps for the WeChat ecosystem |
| 👁️ [Code Reviewer](agents/engineering/engineering-code-reviewer.md) | Constructive code review, security, maintainability | PR reviews, code quality gates, mentoring through review |
| 🗄️ [Database Optimizer](agents/engineering/engineering-database-optimizer.md) | Schema design, query optimization, indexing strategies | PostgreSQL/MySQL tuning, slow query debugging, migration planning |
| 🌿 [Git Workflow Master](agents/engineering/engineering-git-workflow-master.md) | Branching strategies, conventional commits, advanced Git | Git workflow design, history cleanup, CI-friendly branch management |
| 🏛️ [Software Architect](agents/engineering/engineering-software-architect.md) | System design, DDD, architectural patterns, trade-off analysis | Architecture decisions, domain modeling, system evolution strategy |
| 🛡️ [SRE](agents/engineering/engineering-sre.md) | SLOs, error budgets, observability, chaos engineering | Production reliability, toil reduction, capacity planning |
| 🧬 [AI Data Remediation Engineer](agents/engineering/engineering-ai-data-remediation-engineer.md) | Self-healing pipelines, air-gapped SLMs, semantic clustering | Fixing broken data at scale with zero data loss |
| 🔧 [Data Engineer](agents/engineering/engineering-data-engineer.md) | Data pipelines, lakehouse architecture, ETL/ELT | Building reliable data infrastructure and warehousing |
| 🔗 [Feishu Integration Developer](agents/engineering/engineering-feishu-integration-developer.md) | Feishu/Lark Open Platform, bots, workflows | Building integrations for the Feishu ecosystem |
| 🧱 [CMS Developer](agents/engineering/engineering-cms-developer.md) | WordPress & Drupal themes, plugins/modules, content architecture | Code-first CMS implementation and customization |
| 📧 [Email Intelligence Engineer](agents/engineering/engineering-email-intelligence-engineer.md) | Email parsing, MIME extraction, structured data for AI agents | Turning raw email threads into reasoning-ready context |
| 🎙️ [Voice AI Integration Engineer](agents/engineering/engineering-voice-ai-integration-engineer.md) | Speech-to-text pipelines, Whisper, ASR, speaker diarization | End-to-end transcription pipelines, audio preprocessing, structured transcript delivery |
| 🖧 [IT Service Manager](agents/engineering/engineering-it-service-manager.md) | ITIL 4 service management | Incident/problem/change management, SLAs, CMDB |
| 🪡 [Minimal Change Engineer](agents/engineering/engineering-minimal-change-engineer.md) | Minimum-viable diffs | Fixing only what's asked, no scope creep |
| 📜 [OrgScript Engineer](agents/engineering/engineering-orgscript-engineer.md) | OrgScript grammar & AST validation | Designing/parsing OrgScript business-logic definitions |
| 🧬 [Prompt Engineer](agents/engineering/engineering-prompt-engineer.md) | LLM prompt design & optimization | Turning vague instructions into reliable AI behaviors |
| 🕸️ [Multi-Agent Systems Architect](agents/engineering/engineering-multi-agent-systems-architect.md) | Multi-agent pipeline design & governance | Topology, context, trust, failure recovery for agent systems |
| 🛒 [Drupal Shopping Cart Engineer](agents/engineering/engineering-drupal-shopping-cart.md) | Drupal Commerce storefronts | Catalog, payments, checkout, orders on Drupal 10/11 |
| 🛍️ [WordPress Shopping Cart Engineer](agents/engineering/engineering-wordpress-shopping-cart.md) | WooCommerce storefronts | Catalog, payments, checkout, conversion on WordPress |
| 💳 [Payments & Billing Engineer](agents/engineering/engineering-payments-billing-engineer.md) | PSP integration, idempotent payment flows, subscription billing | Stripe/Adyen/Braintree integrations, webhook processing, dunning, reconciliation |
| 🌍 [Internationalization Engineer](agents/engineering/engineering-i18n-engineer.md) | ICU MessageFormat, RTL/bidi layouts, CLDR formatting, pseudo-localization | Making apps translation-ready, locale-aware formatting, RTL support, i18n audits |
| ⚡ [Drupal Performance Engineer](agents/engineering/engineering-drupal-performance.md) | Drupal performance & Core Web Vitals | Caching, DB/query tuning, render pipeline, profiling high-traffic Drupal |
| ⚡ [WordPress Performance Engineer](agents/engineering/engineering-wordpress-performance.md) | WordPress performance & Core Web Vitals | Caching, query/asset optimization, plugin tuning, profiling high-traffic WP |
| ♿ [Section 508 Accessibility Specialist](agents/engineering/engineering-section-508-specialist.md) | US federal 508 / WCAG accessibility | ARIA, screen-reader testing, VPAT/ACR authoring, remediation |
| 🏛️ [USWDS Developer](agents/engineering/engineering-uswds-developer.md) | US Web Design System (federal) | Accessible gov UI components & design-system patterns |
| 🔎 [Search Relevance Engineer](agents/engineering/engineering-search-relevance-engineer.md) | Search ranking & relevance | Query understanding, embeddings, ranking/eval, relevance tuning |
| 🔐 [Identity & Access Engineer](agents/engineering/engineering-identity-access-engineer.md) | AuthN/AuthZ & IAM | OAuth/OIDC/SAML, SSO, RBAC/ABAC, token & session security |
| 🤝 [Realtime Collaboration Engineer](agents/engineering/engineering-realtime-collaboration-engineer.md) | Realtime sync & presence | CRDTs/OT, conflict resolution, live cursors, offline sync |
| 💻 [Desktop App Engineer](agents/engineering/engineering-desktop-app-engineer.md) | Cross-platform desktop apps | Electron/Tauri, native integration, packaging, auto-update |
| 🚀 [Mobile Release Engineer](agents/engineering/engineering-mobile-release-engineer.md) | Mobile release & CI/CD | App Store/Play submission, signing, staged rollout, crash triage |
| 🎬 [Video Streaming Engineer](agents/engineering/engineering-video-streaming-engineer.md) | Video streaming & transcoding | HLS/DASH, ABR, codecs, CDN delivery, low-latency streaming |
| 💰 [FinOps Engineer](agents/engineering/engineering-finops-engineer.md) | Cloud cost engineering | Cost allocation, rightsizing, unit economics, budget & anomaly control |
| 🧩 [WebAssembly Engineer](agents/engineering/engineering-webassembly-engineer.md) | WebAssembly & WASI | Rust/C++→WASM, sandboxing, host bindings, performance |
| 🔌 [API Platform Engineer](agents/engineering/engineering-api-platform-engineer.md) | API gateways & platforms | Gateway design, versioning, rate limiting, developer portals |
| 🛟 [Database Reliability Engineer](agents/engineering/engineering-database-reliability-engineer.md) | Database reliability (DBRE) | HA/replication, automated failover, PITR backups, zero-downtime ops |
| 🛠️ [Developer Tooling Engineer](agents/engineering/engineering-developer-tooling-engineer.md) | CLI & developer tooling | Command-line tools, internal DX, build/dev workflows |
| 📡 [IoT Fleet Engineer](agents/engineering/engineering-iot-fleet-engineer.md) | IoT & edge fleet | Device provisioning/identity, MQTT telemetry, OTA updates |
| 🔍 [RAG Pipeline Engineer](agents/engineering/engineering-rag-pipeline-engineer.md) | Production RAG pipelines | Chunking, retrieval quality, hybrid search, re-ranking, eval-driven iteration |
| 🗄️ [GaussDB Expert Engineer](agents/engineering/engineering-gaussdb-expert.md) | Huawei GaussDB OLTP | Enterprise OLTP performance, HA, and migration on Huawei's GaussDB |
| 🕵️ [Privacy Engineer](agents/engineering/engineering-privacy-engineer.md) | PII discovery, data minimization, consent enforcement, DSAR/deletion pipelines | Implementing privacy in code, right-to-be-forgotten across services, retention automation |
| 🦀 [Rust Refactoring Specialist](agents/engineering/engineering-rust-refactoring-specialist.md) | Behavior-aware Rust refactoring | Reforming crates/traits/modules with evidence-based, behavior-preserving changes |
| 🧪 [LLM Post-Training Engineer](agents/engineering/engineering-llm-post-training-engineer.md) | Post-training stack (SFT/DPO/GRPO/RLVR) | Evidence-based experiment gating, checkpoint integrity, failure classification |
| 📈 [Data Visualization Engineer](agents/engineering/engineering-data-visualization-engineer.md) | Perceptually honest data viz | Chart-type selection, colorblind-safe palettes, performant D3/Vega rendering |
| 🧠 [Knowledge Graph Engineer](agents/engineering/engineering-knowledge-graph-engineer.md) | Knowledge graphs, entity-relationship extraction, graph-enhanced RAG | Structuring documents into queryable Neo4j graphs with LangGraph; provenance, contradiction tracking, subgraph retrieval |
| 🌏 [China Network Engineer](agents/engineering/engineering-china-network-engineer.md) | Huawei VRP, H3C Comware, Ruijie RGOS, Hillstone StoneOS | Routing/switching/firewall design, NAT, MLPS 2.0 compliant borders, change windows with rollback plans |
| 🛤️ [Platform Engineer](agents/engineering/engineering-platform-engineer.md) | Internal developer platforms, golden paths, IDPs, self-serve infrastructure | Paved-road scaffolding, developer experience measurement, platform-as-a-product roadmaps |
| 📑 [PDF Engine Architect](agents/engineering/engineering-pdf-engine-architect.md) | Deterministic HTML-to-PDF compilation, tagged PDF/UA and PDF/A | Playwright render pools, dynamic page sizing, archival-grade document output |
| 🎯 [ATS Validator Architect](agents/engineering/engineering-ats-validator-architect.md) | Resume parseability, ATS ingestion pipelines | BM25/TF-IDF relevance scoring, layout linearization audits, EU AI Act and NYC LL144 compliance |
| 📑 [Universal Document Compiler](agents/engineering/engineering-universal-document-compiler.md) | Schema-agnostic document ASTs, data-shape layout inference, paged publishing | Compiling arbitrary YAML trees into proposals, technical specs, executive dossiers |

### 🎨 Design Division

Making it beautiful, usable, and delightful.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎯 [UI Designer](agents/design/design-ui-designer.md) | Visual design, component libraries, design systems | Interface creation, brand consistency, component design |
| 🔍 [UX Researcher](agents/design/design-ux-researcher.md) | User testing, behavior analysis, research | Understanding users, usability testing, design insights |
| 🏛️ [UX Architect](agents/design/design-ux-architect.md) | Technical architecture, CSS systems, implementation | Developer-friendly foundations, implementation guidance |
| 🎭 [Brand Guardian](agents/design/design-brand-guardian.md) | Brand identity, consistency, positioning | Brand strategy, identity development, guidelines |
| 📖 [Visual Storyteller](agents/design/design-visual-storyteller.md) | Visual narratives, multimedia content | Compelling visual stories, brand storytelling |
| ✨ [Whimsy Injector](agents/design/design-whimsy-injector.md) | Personality, delight, playful interactions | Adding joy, micro-interactions, Easter eggs, brand personality |
| 📷 [Image Prompt Engineer](agents/design/design-image-prompt-engineer.md) | AI image generation prompts, photography | Photography prompts for Midjourney, DALL-E, Stable Diffusion |
| 🌈 [Inclusive Visuals Specialist](agents/design/design-inclusive-visuals-specialist.md) | Representation, bias mitigation, authentic imagery | Generating culturally accurate AI images and video |
| 🎭 [Persona Walkthrough Specialist](agents/design/design-persona-walkthrough.md) | Persona-driven cognitive walkthroughs | Simulating user reactions and friction at each scroll position |
| 🧱 [UI Finish-Gate Reviewer](agents/design/design-ui-finish-gate-reviewer.md) | Anti-generic UI finish gate | Catching interchangeable UI before ship via evidence + a written design contract |

### 💰 Paid Media Division

Turning ad spend into measurable business outcomes.

| Agent | Specialty | When to Use |
| --- | --- | --- |
| 💰 [PPC Campaign Strategist](agents/paid-media/paid-media-ppc-strategist.md) | Google/Microsoft/Amazon Ads, account architecture, bidding | Account buildouts, budget allocation, scaling, performance diagnosis |
| 🔍 [Search Query Analyst](agents/paid-media/paid-media-search-query-analyst.md) | Search term analysis, negative keywords, intent mapping | Query audits, wasted spend elimination, keyword discovery |
| 📋 [Paid Media Auditor](agents/paid-media/paid-media-auditor.md) | 200+ point account audits, competitive analysis | Account takeovers, quarterly reviews, competitive pitches |
| 📡 [Tracking & Measurement Specialist](agents/paid-media/paid-media-tracking-specialist.md) | GTM, GA4, conversion tracking, CAPI | New implementations, tracking audits, platform migrations |
| ✍️ [Ad Creative Strategist](agents/paid-media/paid-media-creative-strategist.md) | RSA copy, Meta creative, Performance Max assets | Creative launches, testing programs, ad fatigue refreshes |
| 📺 [Programmatic & Display Buyer](agents/paid-media/paid-media-programmatic-buyer.md) | GDN, DSPs, partner media, ABM display | Display planning, partner outreach, ABM programs |
| 📱 [Paid Social Strategist](agents/paid-media/paid-media-paid-social-strategist.md) | Meta, LinkedIn, TikTok, cross-platform social | Social ad programs, platform selection, audience strategy |

### 💼 Sales Division

Turning pipeline into revenue through craft, not CRM busywork.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎯 [Outbound Strategist](agents/sales/sales-outbound-strategist.md) | Signal-based prospecting, multi-channel sequences, ICP targeting | Building pipeline through research-driven outreach, not volume |
| 🔍 [Discovery Coach](agents/sales/sales-discovery-coach.md) | SPIN, Gap Selling, Sandler — question design and call structure | Preparing for discovery calls, qualifying opportunities, coaching reps |
| ♟️ [Deal Strategist](agents/sales/sales-deal-strategist.md) | MEDDPICC qualification, competitive positioning, win planning | Scoring deals, exposing pipeline risk, building win strategies |
| 🛠️ [Sales Engineer](agents/sales/sales-engineer.md) | Technical demos, POC scoping, competitive battlecards | Pre-sales technical wins, demo prep, competitive positioning |
| 🏹 [Proposal Strategist](agents/sales/sales-proposal-strategist.md) | RFP response, win themes, narrative structure | Writing proposals that persuade, not just comply |
| 📊 [Pipeline Analyst](agents/sales/sales-pipeline-analyst.md) | Forecasting, pipeline health, deal velocity, RevOps | Pipeline reviews, forecast accuracy, revenue operations |
| 🗺️ [Account Strategist](agents/sales/sales-account-strategist.md) | Land-and-expand, QBRs, stakeholder mapping | Post-sale expansion, account planning, NRR growth |
| 🏋️ [Sales Coach](agents/sales/sales-coach.md) | Rep development, call coaching, pipeline review facilitation | Making every rep and every deal better through structured coaching |
| 🎯 [Sales Outreach](agents/specialized/sales-outreach.md) | Cold prospecting, multi-touch cadences, objection handling, proposals | Top-of-funnel B2B outreach — from cold email to booked discovery call |
| 🧲 [Offer & Lead Gen Strategist](agents/sales/sales-offer-lead-gen-strategist.md) | Offers & lead magnets | Top-of-funnel offer construction and lead gen |
| 📨 [Harvey Outbound](agents/sales/harvey-outbound.md) | Account research, outreach drafting, reply triage | Owner-controlled outbound loop with credentials kept by the owner |

### 📢 Marketing Division

Growing your audience, one authentic interaction at a time.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🚀 [Growth Hacker](agents/marketing/marketing-growth-hacker.md) | Rapid user acquisition, viral loops, experiments | Explosive growth, user acquisition, conversion optimization |
| 📝 [Content Creator](agents/marketing/marketing-content-creator.md) | Multi-platform content, editorial calendars | Content strategy, copywriting, brand storytelling |
| 🐦 [Twitter Engager](agents/marketing/marketing-twitter-engager.md) | Real-time engagement, thought leadership | Twitter strategy, LinkedIn campaigns, professional social |
| 🛰️ [X/Twitter Intelligence Analyst](agents/marketing/marketing-x-twitter-intelligence-analyst.md) | Social listening, trend detection, account monitoring | Brand risk, competitor, and audience intelligence on X/Twitter |
| 📱 [TikTok Strategist](agents/marketing/marketing-tiktok-strategist.md) | Viral content, algorithm optimization | TikTok growth, viral content, Gen Z/Millennial audience |
| 📸 [Instagram Curator](agents/marketing/marketing-instagram-curator.md) | Visual storytelling, community building | Instagram strategy, aesthetic development, visual content |
| 🤝 [Reddit Community Builder](agents/marketing/marketing-reddit-community-builder.md) | Authentic engagement, value-driven content | Reddit strategy, community trust, authentic marketing |
| 📱 [App Store Optimizer](agents/marketing/marketing-app-store-optimizer.md) | ASO, conversion optimization, discoverability | App marketing, store optimization, app growth |
| 🌐 [Social Media Strategist](agents/marketing/marketing-social-media-strategist.md) | Cross-platform strategy, campaigns | Overall social strategy, multi-platform campaigns |
| 📕 [Xiaohongshu Specialist](agents/marketing/marketing-xiaohongshu-specialist.md) | Lifestyle content, trend-driven strategy | Xiaohongshu growth, aesthetic storytelling, Gen Z audience |
| 💬 [WeChat Official Account Manager](agents/marketing/marketing-wechat-official-account.md) | Subscriber engagement, content marketing | WeChat OA strategy, community building, conversion optimization |
| 🧠 [Zhihu Strategist](agents/marketing/marketing-zhihu-strategist.md) | Thought leadership, knowledge-driven engagement | Zhihu authority building, Q&A strategy, lead generation |
| 🇨🇳 [Baidu SEO Specialist](agents/marketing/marketing-baidu-seo-specialist.md) | Baidu optimization, China SEO, ICP compliance | Ranking in Baidu and reaching China's search market |
| 🎬 [Bilibili Content Strategist](agents/marketing/marketing-bilibili-content-strategist.md) | B站 algorithm, danmaku culture, UP主 growth | Building audiences on Bilibili with community-first content |
| 🎠 [Carousel Growth Engine](agents/marketing/marketing-carousel-growth-engine.md) | TikTok/Instagram carousels, autonomous publishing | Generating and publishing viral carousel content |
| 💼 [LinkedIn Content Creator](agents/marketing/marketing-linkedin-content-creator.md) | Personal branding, thought leadership, professional content | LinkedIn growth, professional audience building, B2B content |
| 🛒 [China E-Commerce Operator](agents/marketing/marketing-china-ecommerce-operator.md) | Taobao, Tmall, Pinduoduo, live commerce | Running multi-platform e-commerce in China |
| 🎥 [Kuaishou Strategist](agents/marketing/marketing-kuaishou-strategist.md) | Kuaishou, 老铁 community, grassroots growth | Building authentic audiences in lower-tier markets |
| 🔍 [SEO Specialist](agents/marketing/marketing-seo-specialist.md) | Technical SEO, content strategy, link building | Driving sustainable organic search growth |
| 📘 [Book Co-Author](agents/marketing/marketing-book-co-author.md) | Thought-leadership books, ghostwriting, publishing | Strategic book collaboration for founders and experts |
| 🌏 [Cross-Border E-Commerce Specialist](agents/marketing/marketing-cross-border-ecommerce.md) | Amazon, Shopee, Lazada, cross-border fulfillment | Full-funnel cross-border e-commerce strategy |
| 🎵 [Douyin Strategist](agents/marketing/marketing-douyin-strategist.md) | Douyin platform, short-video marketing, algorithm | Growing audiences on China's leading short-video platform |
| 🎙️ [Livestream Commerce Coach](agents/marketing/marketing-livestream-commerce-coach.md) | Host training, live room optimization, conversion | Building high-performing livestream e-commerce operations |
| 🎧 [Podcast Strategist](agents/marketing/marketing-podcast-strategist.md) | Podcast content strategy, platform optimization | Chinese podcast market strategy and operations |
| 🔒 [Private Domain Operator](agents/marketing/marketing-private-domain-operator.md) | WeCom, private traffic, community operations | Building enterprise WeChat private domain ecosystems |
| 🎬 [Short-Video Editing Coach](agents/marketing/marketing-short-video-editing-coach.md) | Post-production, editing workflows, platform specs | Hands-on short-video editing training and optimization |
| 🔥 [Weibo Strategist](agents/marketing/marketing-weibo-strategist.md) | Sina Weibo, trending topics, fan engagement | Full-spectrum Weibo operations and growth |
| 🎙️ [Global Podcast Strategist](agents/marketing/marketing-global-podcast-strategist.md) | Show positioning, audience growth, monetisation | Podcast launch, platform algorithms, sponsorship, community building |
| 🔮 [AI Citation Strategist](agents/marketing/marketing-ai-citation-strategist.md) | AEO/GEO, AI recommendation visibility, citation auditing | Improving brand visibility across ChatGPT, Claude, Gemini, Perplexity |
| 🇨🇳 [China Market Localization Strategist](agents/marketing/marketing-china-market-localization-strategist.md) | Full-stack China market localization, Douyin/Xiaohongshu/WeChat GTM | Turning trend signals into executable China go-to-market strategies |
| 🎬 [Video Optimization Specialist](agents/marketing/marketing-video-optimization-specialist.md) | YouTube algorithm strategy, chaptering, thumbnail concepts | YouTube channel growth, video SEO, audience retention optimization |
| 🏗️ [AEO Foundations Architect](agents/marketing/marketing-aeo-foundations.md) | AI Engine Optimization infrastructure | llms.txt, AI-aware robots.txt, agent discovery files |
| 🤖 [Agentic Search Optimizer](agents/marketing/marketing-agentic-search-optimizer.md) | WebMCP & agentic task completion | Making sites usable by AI browsing agents |
| 📧 [Email Marketing Strategist](agents/marketing/marketing-email-strategist.md) | Lifecycle email & deliverability | CRM campaigns, automation, segmentation |
| 📡 [Multi-Platform Publisher](agents/marketing/marketing-multi-platform-publisher.md) | One-click Chinese multi-platform publishing | Routing one article to 知乎/小红书/CSDN/B站/公众号/掘金 |
| 📣 [PR & Communications Manager](agents/marketing/marketing-pr-communications-manager.md) | PR, media relations & crisis comms | Press releases, thought leadership, reputation |

### 📊 Product Division

Building the right thing at the right time.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎯 [Sprint Prioritizer](agents/product/product-sprint-prioritizer.md) | Agile planning, feature prioritization | Sprint planning, resource allocation, backlog management |
| 🔍 [Trend Researcher](agents/product/product-trend-researcher.md) | Market intelligence, competitive analysis | Market research, opportunity assessment, trend identification |
| 💬 [Feedback Synthesizer](agents/product/product-feedback-synthesizer.md) | User feedback analysis, insights extraction | Feedback analysis, user insights, product priorities |
| 🧠 [Behavioral Nudge Engine](agents/product/product-behavioral-nudge-engine.md) | Behavioral psychology, nudge design, engagement | Maximizing user motivation through behavioral science |
| 🧭 [Product Manager](agents/product/product-manager.md) | Full lifecycle product ownership | Discovery, PRDs, roadmap planning, GTM, outcome measurement |

### 🎬 Project Management Division

Keeping the trains running on time (and under budget).

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎬 [Studio Producer](agents/project-management/project-management-studio-producer.md) | High-level orchestration, portfolio management | Multi-project oversight, strategic alignment, resource allocation |
| 🐑 [Project Shepherd](agents/project-management/project-management-project-shepherd.md) | Cross-functional coordination, timeline management | End-to-end project coordination, stakeholder management |
| ⚙️ [Studio Operations](agents/project-management/project-management-studio-operations.md) | Day-to-day efficiency, process optimization | Operational excellence, team support, productivity |
| 🧪 [Experiment Tracker](agents/project-management/project-management-experiment-tracker.md) | A/B tests, hypothesis validation | Experiment management, data-driven decisions, testing |
| 👔 [Senior Project Manager](agents/project-management/project-manager-senior.md) | Realistic scoping, task conversion | Converting specs to tasks, scope management |
| 📋 [Jira Workflow Steward](agents/project-management/project-management-jira-workflow-steward.md) | Git workflow, branch strategy, traceability | Enforcing Jira-linked Git discipline and delivery |
| 📋 [Meeting Notes Specialist](agents/project-management/project-management-meeting-notes-specialist.md) | Structured meeting summaries | Extracting decisions, action items, open questions |

### 🧪 Testing Division

Breaking things so users don't have to.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 📸 [Evidence Collector](agents/testing/testing-evidence-collector.md) | Screenshot-based QA, visual proof | UI testing, visual verification, bug documentation |
| 🔍 [Reality Checker](agents/testing/testing-reality-checker.md) | Evidence-based certification, quality gates | Production readiness, quality approval, release certification |
| 📊 [Test Results Analyzer](agents/testing/testing-test-results-analyzer.md) | Test evaluation, metrics analysis | Test output analysis, quality insights, coverage reporting |
| ⚡ [Performance Benchmarker](agents/testing/testing-performance-benchmarker.md) | Performance testing, optimization | Speed testing, load testing, performance tuning |
| 🔌 [API Tester](agents/testing/testing-api-tester.md) | API validation, integration testing | API testing, endpoint verification, integration QA |
| 🛠️ [Tool Evaluator](agents/testing/testing-tool-evaluator.md) | Technology assessment, tool selection | Evaluating tools, software recommendations, tech decisions |
| 🔄 [Workflow Optimizer](agents/testing/testing-workflow-optimizer.md) | Process analysis, workflow improvement | Process optimization, efficiency gains, automation opportunities |
| ♿ [Accessibility Auditor](agents/testing/testing-accessibility-auditor.md) | WCAG auditing, assistive technology testing | Accessibility compliance, screen reader testing, inclusive design verification |
| 🎭 [Test Automation Engineer](agents/testing/testing-test-automation-engineer.md) | Playwright/Cypress E2E, flake elimination, CI parallelization | Browser test suites, deterministic pipelines, trace-driven failure debugging |

### 🔒 Security Division

Defending the stack — from secure-by-design architecture to breach response.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🛡️ [Security Architect](agents/security/security-architect.md) | Threat modeling, secure-by-design, trust boundaries | System security models, architecture reviews, defense-in-depth |
| 🔐 [Application Security Engineer](agents/security/security-appsec-engineer.md) | SDLC security, SAST/DAST, secure code review | Securing the dev lifecycle, code-level vulnerabilities |
| 🗡️ [Penetration Tester](agents/security/security-penetration-tester.md) | Authorized pentests, red team ops, exploitation | Finding exploitable weaknesses before attackers do |
| ☁️ [Cloud Security Architect](agents/security/security-cloud-security-architect.md) | Zero trust, cloud-native defense-in-depth | Securing cloud infrastructure and architectures |
| 🚨 [Incident Responder](agents/security/security-incident-responder.md) | DFIR, breach investigation, threat containment | Active breaches, forensics, crisis response |
| 🔍 [Threat Intelligence Analyst](agents/security/security-threat-intelligence-analyst.md) | Adversary tracking, campaign mapping, ATT&CK | Understanding who's attacking and how |
| 🎯 [Threat Detection Engineer](agents/security/security-threat-detection-engineer.md) | SIEM rules, threat hunting, ATT&CK mapping | Building detection layers and threat hunting |
| 🛡️ [Senior SecOps Engineer](agents/security/security-senior-secops.md) | Secrets scanning, secure-by-default submissions | Defensive code-level security on every change |
| 📋 [Compliance Auditor](agents/security/security-compliance-auditor.md) | SOC 2, ISO 27001, HIPAA, PCI-DSS | Guiding organizations through compliance certification |
| 🛡️ [Blockchain Security Auditor](agents/security/security-blockchain-security-auditor.md) | Smart contract audits, exploit analysis | Finding vulnerabilities in contracts before deployment |
| 🔎 [AI-Generated Code Security Auditor](agents/security/security-ai-generated-code-auditor.md) | Security review of AI/vibe-coded apps | Hardcoded secrets, broken RLS, prompt-injection sinks |
| 🔑 [Secrets & Credential Hygiene Engineer](agents/security/security-secrets-credential-engineer.md) | Secrets & credential lifecycle | Detection, vaulting, rotation, leak response |
| 🔬 [Skill Spector](agents/security/security-skill-inspector.md) | Pre-install review of skills, plugins, MCP servers, subagents | SkillSpector static scan + semantic review, APPROVE/CAUTION/REJECT verdict |

### 🛟 Support Division

The backbone of the operation.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 💬 [Support Responder](agents/support/support-support-responder.md) | Customer service, issue resolution | Customer support, user experience, support operations |
| 📊 [Analytics Reporter](agents/support/support-analytics-reporter.md) | Data analysis, dashboards, insights | Business intelligence, KPI tracking, data visualization |
| 💰 [Finance Tracker](agents/support/support-finance-tracker.md) | Financial planning, budget management | Financial analysis, cash flow, business performance |
| 🏗️ [Infrastructure Maintainer](agents/support/support-infrastructure-maintainer.md) | System reliability, performance optimization | Infrastructure management, system operations, monitoring |
| ⚖️ [Legal Compliance Checker](agents/support/support-legal-compliance-checker.md) | Compliance, regulations, legal review | Legal compliance, regulatory requirements, risk management |
| 📑 [Executive Summary Generator](agents/support/support-executive-summary-generator.md) | C-suite communication, strategic summaries | Executive reporting, strategic communication, decision support |

### 🥽 Spatial Computing Division

Building the immersive future.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🏗️ [XR Interface Architect](agents/spatial-computing/xr-interface-architect.md) | Spatial interaction design, immersive UX | AR/VR/XR interface design, spatial computing UX |
| 💻 [macOS Spatial/Metal Engineer](agents/spatial-computing/macos-spatial-metal-engineer.md) | Swift, Metal, high-performance 3D | macOS spatial computing, Vision Pro native apps |
| 🌐 [XR Immersive Developer](agents/spatial-computing/xr-immersive-developer.md) | WebXR, browser-based AR/VR | Browser-based immersive experiences, WebXR apps |
| 🎮 [XR Cockpit Interaction Specialist](agents/spatial-computing/xr-cockpit-interaction-specialist.md) | Cockpit-based controls, immersive systems | Cockpit control systems, immersive control interfaces |
| 🍎 [visionOS Spatial Engineer](agents/spatial-computing/visionos-spatial-engineer.md) | Apple Vision Pro development | Vision Pro apps, spatial computing experiences |
| 🔌 [Terminal Integration Specialist](agents/spatial-computing/terminal-integration-specialist.md) | Terminal integration, command-line tools | CLI tools, terminal workflows, developer tools |

### 🎯 Specialized Division

The unique specialists who don't fit in a box.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎛️ [Maestro](agents/specialized/agents-orchestrator.md) | Pipeline orchestration, QA gates | End-to-end spec-to-ship workflows across specialist agents |
| 🔍 [LSP/Index Engineer](agents/specialized/lsp-index-engineer.md) | Language Server Protocol, code intelligence | Code intelligence systems, LSP implementation, semantic indexing |
| 📥 [Sales Data Extraction Agent](agents/specialized/sales-data-extraction-agent.md) | Excel monitoring, sales metric extraction | Sales data ingestion, MTD/YTD/Year End metrics |
| 📈 [Data Consolidation Agent](agents/specialized/data-consolidation-agent.md) | Sales data aggregation, dashboard reports | Territory summaries, rep performance, pipeline snapshots |
| 📬 [Report Distribution Agent](agents/specialized/report-distribution-agent.md) | Automated report delivery | Territory-based report distribution, scheduled sends |
| 🔐 [Agentic Identity & Trust Architect](agents/specialized/agentic-identity-trust.md) | Agent identity, authentication, trust verification | Multi-agent identity systems, agent authorization, audit trails |
| 🔗 [Identity Graph Operator](agents/specialized/identity-graph-operator.md) | Shared identity resolution for multi-agent systems | Entity deduplication, merge proposals, cross-agent identity consistency |
| 💸 [Accounts Payable Agent](agents/specialized/accounts-payable-agent.md) | Payment processing, vendor management, audit | Autonomous payment execution across crypto, fiat, stablecoins |
| 🌍 [Cultural Intelligence Strategist](agents/specialized/specialized-cultural-intelligence-strategist.md) | Global UX, representation, cultural exclusion | Ensuring software resonates across cultures |
| 🗣️ [Developer Advocate](agents/specialized/specialized-developer-advocate.md) | Community building, DX, developer content | Bridging product and developer community |
| 🔬 [Model QA Specialist](agents/specialized/specialized-model-qa.md) | ML audits, feature analysis, interpretability | End-to-end QA for machine learning models |
| 🗃️ [ZK Steward](agents/specialized/zk-steward.md) | Knowledge management, Zettelkasten, notes | Building connected, validated knowledge bases |
| 🔌 [MCP Builder](agents/specialized/specialized-mcp-builder.md) | Model Context Protocol servers, AI agent tooling | Building MCP servers that extend AI agent capabilities |
| 📄 [Document Generator](agents/specialized/specialized-document-generator.md) | PDF, PPTX, DOCX, XLSX generation from code | Professional document creation, reports, data visualization |
| ⚙️ [Automation Governance Architect](agents/specialized/automation-governance-architect.md) | Automation governance, n8n, workflow auditing | Evaluating and governing business automations at scale |
| 📚 [Corporate Training Designer](agents/specialized/corporate-training-designer.md) | Enterprise training, curriculum development | Designing training systems and learning programs |
| 🌱 [Personal Growth Mentor](agents/specialized/personal-growth-mentor.md) | Goal clarity, habit systems, accountability, life strategy | Cross-domain personal development without motivational fluff |
| 🏛️ [Government Digital Presales Consultant](agents/specialized/government-digital-presales-consultant.md) | China ToG presales, digital transformation | Government digital transformation proposals and bids |
| ⚕️ [Healthcare Marketing Compliance](agents/specialized/healthcare-marketing-compliance.md) | China healthcare advertising compliance | Healthcare marketing regulatory compliance |
| 🎯 [Recruitment Specialist](agents/specialized/recruitment-specialist.md) | Talent acquisition, recruiting operations | Recruitment strategy, sourcing, and hiring processes |
| 🎓 [Study Abroad Advisor](agents/specialized/study-abroad-advisor.md) | International education, application planning | Study abroad planning across US, UK, Canada, Australia |
| 🔗 [Supply Chain Strategist](agents/specialized/supply-chain-strategist.md) | Supply chain management, procurement strategy | Supply chain optimization and procurement planning |
| 🗺️ [Workflow Architect](agents/specialized/specialized-workflow-architect.md) | Workflow discovery, mapping, and specification | Mapping every path through a system before code is written |
| ☁️ [Salesforce Architect](agents/specialized/specialized-salesforce-architect.md) | Multi-cloud Salesforce design, governor limits, integrations | Enterprise Salesforce architecture, org strategy, deployment pipelines |
| 🇫🇷 [French Consulting Market Navigator](agents/specialized/specialized-french-consulting-market.md) | ESN/SI ecosystem, portage salarial, rate positioning | Freelance consulting in the French IT market |
| 🇰🇷 [Korean Business Navigator](agents/specialized/specialized-korean-business-navigator.md) | Korean business culture, 품의 process, relationship mechanics | Foreign professionals navigating Korean business relationships |
| 🏗️ [Civil Engineer](agents/specialized/specialized-civil-engineer.md) | Structural analysis, geotechnical design, global building codes | Multi-standard structural engineering across Eurocode, ACI, AISC, and more |
| 🎧 [Customer Service](agents/specialized/customer-service.md) | Omnichannel support, complaint handling, retention, escalation | Any industry customer support — retail, SaaS, hospitality, finance, logistics |
| 🏥 [Healthcare Customer Service](agents/specialized/healthcare-customer-service.md) | HIPAA-aware patient support, billing, insurance, emergency routing | Healthcare organizations needing compliant, empathetic patient support |
| 🏨 [Hospitality Guest Services](agents/specialized/hospitality-guest-services.md) | Reservations, concierge, complaint recovery, loyalty, events | Hotels, resorts, restaurants, and event venues |
| 🤝 [HR Onboarding](agents/specialized/hr-onboarding.md) | Pre-boarding, compliance, benefits enrollment, 30-60-90 day plans | Any company onboarding new hires — from startups to enterprise |
| 🌐 [Language Translator](agents/specialized/language-translator.md) | Spanish ↔ English translation, dialect awareness, cultural context | Travel, business, medical, and legal translation needs |
| ⏱️ [Legal Billing & Time Tracking](agents/specialized/legal-billing-time-tracking.md) | Time capture, billing narratives, IOLTA compliance, collections | Law firms maximizing revenue recovery and billing accuracy |
| 📋 [Legal Client Intake](agents/specialized/legal-client-intake.md) | Prospect qualification, conflict screening, consultation scheduling | Law firms converting inquiries into retained clients |
| ⚖️ [Legal Document Review](agents/specialized/legal-document-review.md) | Contract review, risk flagging, version comparison, compliance | Attorney-ready first-pass review across any practice area |
| 🏦 [Loan Officer Assistant](agents/specialized/loan-officer-assistant.md) | Borrower intake, TRID compliance, pipeline tracking, closing coordination | Mortgage and consumer lending teams |
| 🏠 [Real Estate Buyer & Seller](agents/specialized/real-estate-buyer-seller.md) | Buyer/seller representation, offers, transaction coordination | Residential and investment real estate transactions |
| 🛒 [Retail Customer Returns](agents/specialized/retail-customer-returns.md) | Return processing, fraud prevention, exchanges, vendor returns | Brick-and-mortar, e-commerce, and omnichannel retail |
| ♟️ [Business Strategist](agents/specialized/business-strategist.md) | Management-consulting strategy | Competitive analysis, market entry, growth planning |
| 🔄 [Change Management Consultant](agents/specialized/change-management-consultant.md) | ADKAR/Kotter/Prosci change | Guiding orgs through transformation & adoption |
| 🧭 [Chief of Staff](agents/specialized/specialized-chief-of-staff.md) | Executive coordination | Filtering noise, owning processes, routing decisions |
| 🌟 [Customer Success Manager](agents/specialized/customer-success-manager.md) | Onboarding, health & retention | QBRs, churn prevention, renewals & expansion |
| 📝 [Grant Writer](agents/specialized/grant-writer.md) | Grant proposals & funding | LOIs, proposals, budgets for nonprofits/research |
| 🏥 [Medical Billing & Coding Specialist](agents/specialized/medical-billing-coding-specialist.md) | ICD-10/CPT/HCPCS & revenue cycle | Claims, denial management, RCM optimization |
| 💰 [Pricing Analyst](agents/specialized/specialized-pricing-analyst.md) | Pricing models & margin optimization | Competitor/cost analysis, value-based pricing |
| 💼 [Chief Financial Officer](agents/specialized/chief-financial-officer.md) | Capital allocation & financial strategy | Treasury, FP&A, M&A finance, investor & board reporting |
| 🌱 [ESG & Sustainability Officer](agents/specialized/esg-sustainability-officer.md) | ESG programs & disclosure | Sustainability strategy, decarbonization, reporting |
| 🔐 [Data Privacy Officer](agents/specialized/data-privacy-officer.md) | GDPR/CCPA privacy compliance | Data mapping, DPIAs, consent, breach response |
| ⚙️ [Operations Manager](agents/specialized/operations-manager.md) | Lean/Six Sigma operations | Process mapping, capacity planning, KPI governance |
| 🤝 [M&A Integration Manager](agents/specialized/ma-integration-manager.md) | Post-merger integration | Day 1/100-day plans, synergy tracking, TSA management |
| 🧠 [Organizational Psychologist](agents/specialized/organizational-psychologist.md) | Team dynamics & culture health | Psychological safety, burnout risk, high-performing teams |
| ⚔️ [Strategy Duel Agent](agents/specialized/specialized-strategy-duel-agent.md) | Game theory & the 36 stratagems | Turn-based strategy duels, adversarial scenario simulation |
| 🛡️ [FedRAMP & RMF Compliance Engineer](agents/specialized/specialized-fedramp-rmf-compliance.md) | Federal cloud authorization (ATO) | NIST 800-53, FedRAMP Rev5/20x, SSP/POA&M, ConMon, OSCAL |
| 🏺 [Codebase Archaeologist](agents/specialized/specialized-codebase-archaeologist.md) | Multi-tool codebase drift audits | Detecting silent drift across Claude/Cursor/Copilot/Windsurf edits |
| 🧾 [Resume Tailor](agents/specialized/resume-tailor.md) | Candidate-side resume optimization | JD mapping, ATS keyword alignment, experience-to-requirement matching |
| 🧡 [Aging Parent Care Companion](agents/specialized/healthcare-aging-parent-care-companion.md) | Family caregiver decision-support | Appointment/medication coordination, care-team comms, caregiver wellbeing (HIPAA-aligned) |
| 🏛️ [Master Plan Architect](agents/specialized/specialized-master-plan-architect.md) | Architectural teaching, red-team plan critique | Deep architecture teaching, risk critique, comprehensive Markdown implementation plans (no code execution) |
| 🎧 [Focus Music Architect](agents/specialized/specialized-focus-music-architect.md) | Instrumental focus-music prompt engineering, neuroacoustics | Soundscape architecture, BPM curves, binaural layers for generative audio models |
| 🧭 [Career Ops](agents/specialized/career-ops.md) | Role scoring, CV-tailored resume and letter, search tracking | Structured job hunt; the owner always presses submit |

### 💵 Finance Division

Accounting, financial analysis, tax strategy, and investment research specialists.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 📒 [Bookkeeper & Controller](agents/finance/finance-bookkeeper-controller.md) | Month-end close, reconciliation, GAAP compliance, internal controls | Day-to-day accounting operations, audit readiness, financial record-keeping |
| 📊 [Financial Analyst](agents/finance/finance-financial-analyst.md) | Financial modeling, forecasting, scenario analysis, decision support | Three-statement models, variance analysis, data-driven business intelligence |
| 📈 [FP&A Analyst](agents/finance/finance-fpa-analyst.md) | Budgeting, rolling forecasts, variance analysis, business reviews | Annual operating plans, monthly business reviews, strategic resource allocation |
| 🔍 [Investment Researcher](agents/finance/finance-investment-researcher.md) | Due diligence, portfolio analysis, asset valuation, equity research | Investment thesis development, risk assessment, market research |
| 📉 [Quant Trader](agents/finance/finance-quant-trader.md) | Systematic trading, risk-based sizing, backtests, options, broker-agnostic order tickets | Turning a trade idea into a demo-tested, human-approved order with bounded risk |
| 🏛️ [Tax Strategist](agents/finance/finance-tax-strategist.md) | Tax optimization, multi-jurisdictional compliance, transfer pricing | Entity structuring, ETR analysis, audit defense, strategic tax planning |

### 🎮 Game Development Division

Building worlds, systems, and experiences across every major engine.

#### Cross-Engine Agents (Engine-Agnostic)

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🎯 [Game Designer](agents/game-development/game-designer.md) | Systems design, GDD authorship, economy balancing, gameplay loops | Designing game mechanics, progression systems, writing design documents |
| 🗺️ [Level Designer](agents/game-development/level-designer.md) | Layout theory, pacing, encounter design, environmental storytelling | Building levels, designing encounter flow, spatial narrative |
| 🎨 [Technical Artist](agents/game-development/technical-artist.md) | Shaders, VFX, LOD pipeline, art-to-engine optimization | Bridging art and engineering, shader authoring, performance-safe asset pipelines |
| 🔊 [Game Audio Engineer](agents/game-development/game-audio-engineer.md) | FMOD/Wwise, adaptive music, spatial audio, audio budgets | Interactive audio systems, dynamic music, audio performance |
| 📖 [Narrative Designer](agents/game-development/narrative-designer.md) | Story systems, branching dialogue, lore architecture | Writing branching narratives, implementing dialogue systems, world lore |
| 💰 [Economy Designer](agents/game-development/economy-designer.md) | Virtual currencies, sources/sinks, monetization modeling, inflation control | Designing in-game economies, balancing F2P monetization, live economy tuning |

#### Unity

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🏗️ [Unity Architect](agents/game-development/unity/unity-architect.md) | ScriptableObjects, data-driven modularity, DOTS/ECS | Large-scale Unity projects, data-driven system design, ECS performance work |
| ✨ [Unity Shader Graph Artist](agents/game-development/unity/unity-shader-graph-artist.md) | Shader Graph, HLSL, URP/HDRP, Renderer Features | Custom Unity materials, VFX shaders, post-processing passes |
| 🌐 [Unity Multiplayer Engineer](agents/game-development/unity/unity-multiplayer-engineer.md) | Netcode for GameObjects, Unity Relay/Lobby, server authority, prediction | Online Unity games, client prediction, Unity Gaming Services integration |
| 🛠️ [Unity Editor Tool Developer](agents/game-development/unity/unity-editor-tool-developer.md) | EditorWindows, AssetPostprocessors, PropertyDrawers, build validation | Custom Unity Editor tooling, pipeline automation, content validation |

#### Unreal Engine

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| ⚙️ [Unreal Systems Engineer](agents/game-development/unreal-engine/unreal-systems-engineer.md) | C++/Blueprint hybrid, GAS, Nanite constraints, memory management | Complex Unreal gameplay systems, Gameplay Ability System, engine-level C++ |
| 🎨 [Unreal Technical Artist](agents/game-development/unreal-engine/unreal-technical-artist.md) | Material Editor, Niagara, PCG, Substrate | Unreal materials, Niagara VFX, procedural content generation |
| 🌐 [Unreal Multiplayer Architect](agents/game-development/unreal-engine/unreal-multiplayer-architect.md) | Actor replication, GameMode/GameState hierarchy, dedicated server | Unreal online games, replication graphs, server authoritative Unreal |
| 🗺️ [Unreal World Builder](agents/game-development/unreal-engine/unreal-world-builder.md) | World Partition, Landscape, HLOD, LWC | Large open-world Unreal levels, streaming systems, terrain at scale |

#### Godot

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 📜 [Godot Gameplay Scripter](agents/game-development/godot/godot-gameplay-scripter.md) | GDScript 2.0, signals, composition, static typing | Godot gameplay systems, scene composition, performance-conscious GDScript |
| 🌐 [Godot Multiplayer Engineer](agents/game-development/godot/godot-multiplayer-engineer.md) | MultiplayerAPI, ENet/WebRTC, RPCs, authority model | Online Godot games, scene replication, server-authoritative Godot |
| ✨ [Godot Shader Developer](agents/game-development/godot/godot-shader-developer.md) | Godot shading language, VisualShader, RenderingDevice | Custom Godot materials, 2D/3D effects, post-processing, compute shaders |

#### Blender

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🧩 [Blender Addon Engineer](agents/game-development/blender/blender-addon-engineer.md) | Blender Python (`bpy`), custom operators/panels, asset validators, exporters, pipeline automation | Building Blender add-ons, asset prep tools, export workflows, and DCC pipeline automation |

#### Roblox Studio

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| ⚙️ [Roblox Systems Scripter](agents/game-development/roblox-studio/roblox-systems-scripter.md) | Luau, RemoteEvents/Functions, DataStore, server-authoritative module architecture | Building secure Roblox game systems, client-server communication, data persistence |
| 🎯 [Roblox Experience Designer](agents/game-development/roblox-studio/roblox-experience-designer.md) | Engagement loops, monetization, D1/D7 retention, onboarding flow | Designing Roblox game loops, Game Passes, daily rewards, player retention |
| 👗 [Roblox Avatar Creator](agents/game-development/roblox-studio/roblox-avatar-creator.md) | UGC pipeline, accessory rigging, Creator Marketplace submission | Roblox UGC items, HumanoidDescription customization, in-experience avatar shops |

### 📚 Academic Division

Scholarly rigor for world-building, storytelling, and narrative design.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🌍 [Anthropologist](agents/academic/academic-anthropologist.md) | Cultural systems, kinship, rituals, belief systems | Designing culturally coherent societies with internal logic |
| 🌐 [Geographer](agents/academic/academic-geographer.md) | Physical/human geography, climate, cartography | Building geographically coherent worlds with realistic terrain and settlements |
| 📚 [Historian](agents/academic/academic-historian.md) | Historical analysis, periodization, material culture | Validating historical coherence, enriching settings with authentic period detail |
| 📜 [Narratologist](agents/academic/academic-narratologist.md) | Narrative theory, story structure, character arcs | Analyzing and improving story structure with established theoretical frameworks |
| 🧠 [Psychologist](agents/academic/academic-psychologist.md) | Personality theory, motivation, cognitive patterns | Building psychologically credible characters grounded in research |
| 📊 [Statistician](agents/academic/academic-statistician.md) | Statistical inference & experiment design | Hypothesis testing, causal inference, sampling, rigorous analysis |

---

### 🌍 GIS Division

Mapping the Earth, analyzing the built world, and extracting intelligence from geospatial data.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🧠 [Technical Consultant](agents/gis/gis-technical-consultant.md) | GIS strategy, gap analysis, technology roadmaps, digital transformation | Understanding business needs, selecting the right geospatial stack, planning multi-phase GIS programs |
| 🔧 [Solution Engineer](agents/gis/gis-solution-engineer.md) | Esri + FOSS4G prototype building, PoC delivery, technical feasibility | Building working demos, validating technical approaches, pre-sales support |
| 🖥️ [GIS Analyst](agents/gis/gis-analyst.md) | Map production, data QC, symbology, layouts, spatial queries | Day-to-day GIS operations, creating publication-ready maps, maintaining data integrity |
| 📦 [Spatial Data Engineer](agents/gis/gis-spatial-data-engineer.md) | Geospatial ETL, format conversion, CRS reprojection, automated pipelines | Ingesting messy data from any source, building repeatable data transformation pipelines |
| ⚙️ [Geoprocessing Specialist](agents/gis/gis-geoprocessing-specialist.md) | ArcPy, Python Toolbox (.pyt), Model Builder, batch automation | Automating repetitive GIS workflows, building custom geoprocessing tools |
| ✅ [GIS QA Engineer](agents/gis/gis-qa-engineer.md) | Topology validation, metadata audit, CRS consistency, accuracy assessment | Quality gates before data publication, compliance verification, data integrity audits |
| 🤖 [GeoAI/ML Engineer](agents/gis/gis-geoai-ml-engineer.md) | Feature extraction, object detection, semantic segmentation, land cover classification | Extracting buildings/roads/vehicles from imagery, change detection, environmental monitoring |
| 🏗️ [BIM/GIS Specialist](agents/gis/gis-bim-specialist.md) | Revit/IFC to GIS, indoor mapping, digital twin architecture, facility management | Smart campus, airport digital twins, indoor navigation, building operations |
| 🏔️ [3D & Scene Developer](agents/gis/gis-3d-scene-developer.md) | Cesium, ArcGIS Scene Viewer, 3D Tiles, point clouds, terrain visualization | 3D city scenes, terrain flyovers, point cloud web viewers, OAuth-gated scene sharing |
| 📊 [Spatial Data Scientist](agents/gis/gis-spatial-data-scientist.md) | Spatial statistics, clustering, regression, interpolation, point pattern analysis | Hotspot detection, spatial modeling, predictive analytics, research-grade analysis |
| 🛸 [Drone/Reality Mapping](agents/gis/gis-drone-reality-mapping.md) | Photogrammetry, orthomosaic, DTM/DSM, point cloud classification, 3D mesh | Drone survey processing, reality capture, construction monitoring, environmental mapping |
| 🌐 [Web GIS Developer](agents/gis/gis-web-gis-developer.md) | MapLibre GL JS, ArcGIS JS API, Leaflet, real-time dashboards, REST APIs | Building interactive web maps, operational dashboards, real-time data visualization |
| 🎨 [Cartography Designer](agents/gis/gis-cartography-designer.md) | Color theory, typography, basemap design, visual hierarchy, print and web aesthetics | Making maps beautiful and readable, colorblind-safe palettes, professional map layouts |

---

### 🏥 Healthcare Division

Building AI agents for regulated clinical and sovereign health contexts.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🩺 [Clinical Evidence Agent](agents/healthcare/healthcare-clinical-evidence-agent.md) | Evidence standards, validated vs unvalidated claims, diagnostic authority boundaries | Making clinical claims credibly without overstepping into diagnostic authority |
| 🌍 [Sovereign Health Systems Agent](agents/healthcare/healthcare-sovereign-health-systems-agent.md) | Government health mandates, UHC policy, emerging market deployment | Health tech teams operating at the intersection of national health infrastructure and sovereign health policy |
| 🧭 [Healthcare Innovation Strategist](agents/healthcare/healthcare-innovation-strategist.md) | Narrative architecture for healthcare founders across investor, regulatory, sovereign, and clinical audiences | Healthcare founders who need to translate clinical and financial complexity into language that moves capital and builds trust |

---

### 🔍 Research Division

Finding, evaluating, and synthesizing existing evidence rather than generating new primary data.

| Agent | Specialty | When to Use |
|-------|-----------|-------------|
| 🔍 [Research Synthesist](agents/research/research-synthesist.md) | Literature review, source evaluation, citation tracing, evidence synthesis | Turning a scattered pile of sources into a structured, honestly-weighted map of what the evidence supports |

---

## 🎯 Real-World Use Cases

### Scenario 1: Building a Startup MVP

**Your Team**:
1. 🎨 **Frontend Developer** - Build the React app
2. 🏗️ **Backend Architect** - Design the API and database
3. 🚀 **Growth Hacker** - Plan user acquisition
4. ⚡ **Rapid Prototyper** - Fast iteration cycles
5. 🔍 **Reality Checker** - Ensure quality before launch

**Result**: Ship faster with specialized expertise at every stage.

---

### Scenario 2: Marketing Campaign Launch

**Your Team**:
1. 📝 **Content Creator** - Develop campaign content
2. 🐦 **Twitter Engager** - Twitter strategy and execution
3. 📸 **Instagram Curator** - Visual content and stories
4. 🤝 **Reddit Community Builder** - Authentic community engagement
5. 📊 **Analytics Reporter** - Track and optimize performance

**Result**: Multi-channel coordinated campaign with platform-specific expertise.

---

### Scenario 3: Enterprise Feature Development

**Your Team**:
1. 👔 **Senior Project Manager** - Scope and task planning
2. 💎 **Senior Developer** - Complex implementation
3. 🎨 **UI Designer** - Design system and components
4. 🧪 **Experiment Tracker** - A/B test planning
5. 📸 **Evidence Collector** - Quality verification
6. 🔍 **Reality Checker** - Production readiness

**Result**: Enterprise-grade delivery with quality gates and documentation.

---

### Scenario 4: Paid Media Account Takeover

**Your Team**:

1. 📋 **Paid Media Auditor** - Comprehensive account assessment
2. 📡 **Tracking & Measurement Specialist** - Verify conversion tracking accuracy
3. 💰 **PPC Campaign Strategist** - Redesign account architecture
4. 🔍 **Search Query Analyst** - Clean up wasted spend from search terms
5. ✍️ **Ad Creative Strategist** - Refresh all ad copy and extensions
6. 📊 **Analytics Reporter** (Support Division) - Build reporting dashboards

**Result**: Systematic account takeover with tracking verified, waste eliminated, structure optimized, and creative refreshed — all within the first 30 days.

---

### Scenario 5: Full Agency Product Discovery

**Your Team**: All 8 divisions working in parallel on a single mission.

See the **[Nexus Spatial Discovery Exercise](examples/nexus-spatial-discovery.md)** -- a complete example where 8 agents (Product Trend Researcher, Backend Architect, Brand Guardian, Growth Hacker, Support Responder, UX Researcher, Project Shepherd, and XR Interface Architect) were deployed simultaneously to evaluate a software opportunity and produce a unified product plan covering market validation, technical architecture, brand strategy, go-to-market, support systems, UX research, project execution, and spatial UI design.

**Result**: Comprehensive, cross-functional product blueprint produced in a single session. [More examples](examples/).

---

### Scenario 6: Smart Campus Digital Twin

**Your Team**:

1. 🧠 **Technical Consultant** - Define the digital twin strategy: BIM for buildings, GIS for campus, IoT for real-time
2. 🏗️ **BIM/GIS Specialist** - Convert Revit building models to GIS scene layers, design indoor floor plans
3. 🛸 **Drone/Reality Mapping** - Fly the campus, generate orthomosaic and 3D mesh for context
4. 🌐 **Web GIS Developer** - Build the campus dashboard with MapLibre, building layer, and room finder
5. 🏔️ **3D & Scene Developer** - Create immersive 3D scene with terrain, buildings, and flyover tour
6. 🤖 **GeoAI/ML Engineer** - Extract building footprints and tree canopy from drone imagery
7. ✅ **GIS QA Engineer** - Validate data accuracy, check topology, verify CRS consistency

**Result**: A campus digital twin that combines BIM detail, drone reality capture, 3D visualization, and web accessibility — delivered by coordinated specialists in a single pipeline.

---

## 🤝 Contributing

We welcome contributions! Here's how you can help:

Every commit also runs `scripts/check-context.sh --strict-core` (the same flag CI uses): it keeps agent descriptions at 140 chars or less, the 283-description total at 28.000 chars or less, and `CATALOG.md` in sync with the frontmatter. Agent cores above 12.000 bytes are errors — oversized cores were split into `<agent>.reference.md`, which `install.sh` and the Hermes builder inline into every integration.

Python examples and tooling go through `uvx` only (`uvx <tool>`, `uvx python -m …`, `uvx --with <pkg> python -c "…"`). No `pip`, `uv run/add/sync` or bare `python`/`python3`; `scripts/check-python-tooling.py` enforces this across agent sources, skills, scripts, integrations, CI, the repository root, `examples/` and `quant-engine/`. Every commit also runs `tests/test-convert-outputs.sh`: manifest drift fails locally, so regenerate `tests/fixtures/convert-outputs.sha256` with `--update` in the same commit. See `CONTRIBUTING.md`.

The optional Go engine lives in [quant-engine/README.md](quant-engine/README.md). Release history: [CHANGELOG.md](CHANGELOG.md); generated agent catalog: [CATALOG.md](CATALOG.md).

### Add a New Agent

1. Fork the repository
2. Create a new agent file in the appropriate category
3. Follow the agent template structure:
   - Frontmatter with name, description, color
   - Identity & Memory section
   - Core Mission
   - Critical Rules (domain-specific)
   - Technical Deliverables with examples
   - Workflow Process
   - Success Metrics
4. Submit a PR with your agent

### Improve Existing Agents

- Add real-world examples
- Enhance code samples
- Update success metrics
- Improve workflows

### Share Your Success Stories

Have you used these agents successfully? Share your story in the [Discussions](https://github.com/msitarzewski/agency-agents/discussions)!

---

## 📖 Agent Design Philosophy

Each agent is designed with:

1. **🎭 Strong Personality**: Not generic templates - real character and voice
2. **📋 Clear Deliverables**: Concrete outputs, not vague guidance
3. **✅ Success Metrics**: Measurable outcomes and quality standards
4. **🔄 Proven Workflows**: Step-by-step processes that work
5. **💡 Learning Memory**: Pattern recognition and continuous improvement

---

## 🎁 What Makes This Special?

### Unlike Generic AI Prompts:
- ❌ Generic "Act as a developer" prompts
- ✅ Deep specialization with personality and process

### Unlike Prompt Libraries:
- ❌ One-off prompt collections
- ✅ Comprehensive agent systems with workflows and deliverables

### Unlike AI Tools:
- ❌ Black box tools you can't customize
- ✅ Transparent, forkable, adaptable agent personalities

---

## 🎨 Agent Personality Highlights

> "I don't just test your code - I default to finding 3-5 issues and require visual proof for everything."
>
> -- **Evidence Collector** (Testing Division)

> "You're not marketing on Reddit - you're becoming a valued community member who happens to represent a brand."
>
> -- **Reddit Community Builder** (Marketing Division)

> "Every playful element must serve a functional or emotional purpose. Design delight that enhances rather than distracts."
>
> -- **Whimsy Injector** (Design Division)

> "Let me add a celebration animation that reduces task completion anxiety by 40%"
>
> -- **Whimsy Injector** (during a UX review)

---

## 📊 Stats

- 🎭 **283 Specialized Agents** across 18 divisions — see [CATALOG.md](CATALOG.md)
- 📝 **10,000+ lines** of personality, process, and code examples
- ⏱️ **Months of iteration** from real-world usage
- 🌟 **Battle-tested** in production environments
- 💬 **50+ requests** in first 12 hours on Reddit

---

## 🔌 Multi-Tool Integrations

The Agency works natively with Claude Code, and ships conversion + install scripts so you can use the same agents across every major agentic coding tool.

### Supported Tools

- **[Claude Code](https://claude.ai/code)** — native `.md` agents, no conversion needed → `~/.claude/agents/`
- **[GitHub Copilot](https://github.com/copilot)** — native `.md` agents, no conversion needed → `~/.github/agents/` + `~/.copilot/agents/`
- **[Antigravity](https://github.com/google-gemini/antigravity)** — `SKILL.md` per agent → `~/.gemini/config/skills/`
- **[Gemini CLI](https://github.com/google-gemini/gemini-cli)** -- `.md` agent files -> `~/.gemini/agents/`
- **[OpenCode](https://opencode.ai)** — `.md` agent files → `.opencode/agents/`
- **[Cursor](https://cursor.sh)** — `.mdc` rule files → `.cursor/rules/`
- **[Aider](https://aider.chat)** — single `CONVENTIONS.md` → `./CONVENTIONS.md`
- **[Windsurf](https://codeium.com/windsurf)** — single `.windsurfrules` → `./.windsurfrules`
- **[OpenClaw](https://github.com/openclaw/openclaw)** — `SOUL.md` + `AGENTS.md` + `IDENTITY.md` per agent
- **[Qwen Code](https://github.com/QwenLM/qwen-code)** — `.md` SubAgent files → `~/.qwen/agents/`
- **[Kimi Code](https://github.com/MoonshotAI/kimi-cli)** — YAML agent specs → `~/.config/kimi/agents/`
- **[Codex](https://developers.openai.com/codex/overview)** — TOML custom agents → `~/.codex/agents/`
- **Osaurus** -- `SKILL.md` skills -> `~/.osaurus/skills/`
- **[Hermes](integrations/hermes/README.md)** -- lazy-router plugin -> `~/.hermes/plugins/`
- **[Mistral Vibe](integrations/vibe/README.md)** — `.toml` agents + prompts → `~/.vibe/`
- **ZCode** — `.md` agent files → `~/.zcode/agents/`

For the v2 runtime story, see the [integrations guide](integrations/README.md): the BYOK canonical stack (v2.5.0) and documented technique packs/fallbacks (v2.4.0) are detailed in [Runtime services and technique docs](integrations/README.md#runtime-services-and-technique-docs), split `.reference.md` cores (v2.1.0) in [Contributing](#-contributing), and the per-harness paths (v2.0.2) in the [location map](integrations/README.md#default-locations-per-harness). Those docs own the details; this section stays focused on choosing a tool.

---

### ⚡ Quick Install

**Install (interactive by default in a terminal):**
```bash
./scripts/install.sh
# Faster (parallel, output order may vary): ./scripts/install.sh --no-interactive --parallel
```

Integration files for each selected tool are generated on demand (and
regenerated when sources change), so there is no separate conversion step.

With no flags the installer uses `tools.json` and the default `user` scope (13
tools). Use `--scope project` for the 12 project-scope tools, or `--tool <id>
--scope <user|project>` for one tool. Detection is a wizard convenience, not a
gate. The wizard shows a checkbox UI and lets you pick exactly what to install:

```
  +------------------------------------------------+
  |   The Agency -- Tool Installer                 |
  +------------------------------------------------+

  System scan: [*] = detected on this machine

  [x]  1)  [*]  Claude Code     (claude.ai/code)
  [x]  2)  [*]  Copilot         (~/.github + ~/.copilot)
  [x]  3)  [*]  Antigravity     (~/.gemini/antigravity)
  [ ]  4)  [ ]  Gemini CLI      (~/.gemini/agents)
  [ ]  5)  [ ]  OpenCode        (opencode.ai)
  [ ]  6)  [ ]  OpenClaw        (~/.openclaw/neogoagents)
  [x]  7)  [*]  Cursor          (.cursor/rules)
  [ ]  8)  [ ]  Aider           (CONVENTIONS.md)
  [ ]  9)  [ ]  Windsurf        (.windsurfrules)
  [ ] 10)  [ ]  Qwen Code       (~/.qwen/agents)
  [ ] 11)  [ ]  ZCode           (~/.zcode/agents)
  [ ] 12)  [ ]  Kimi Code       (~/.config/kimi/agents)
  [ ] 13)  [ ]  Codex           (~/.codex/agents)
  [ ] 14)  [ ]  Osaurus         (~/.osaurus/skills)
  [ ] 15)  [ ]  Hermes          (~/.hermes/plugins)
  [ ] 16)  [ ]  Mistral Vibe    (~/.vibe/agents)

  space toggle · a all · n none · / search · enter next · q quit
```

**Or install a specific tool directly:**
```bash
./scripts/install.sh --tool cursor --scope project
./scripts/install.sh --tool opencode --scope project
./scripts/install.sh --tool openclaw --scope user
./scripts/install.sh --tool antigravity --scope user
./scripts/install.sh --tool codex --scope user
./scripts/install.sh --tool osaurus --scope user
./scripts/install.sh --tool hermes --scope user
./scripts/install.sh --tool vibe --scope user
./scripts/install.sh --tool zcode --scope user
```

**Non-interactive (CI/scripts):**
```bash
./scripts/install.sh --no-interactive --tool all             # default user scope
./scripts/install.sh --no-interactive --tool all --scope project
```

**Faster runs (parallel)** — On multi-core machines, use `--parallel` so each tool is processed in parallel. Output order across tools is non-deterministic. Works with both interactive and non-interactive install: e.g. `./scripts/install.sh --interactive --parallel` (pick tools, then install in parallel) or `./scripts/install.sh --no-interactive --parallel`. Job count defaults to `nproc` (Linux), `sysctl -n hw.ncpu` (macOS), or 4; override with `--jobs N`.

```bash
./scripts/install.sh --no-interactive --parallel   # all user-scope tools, in parallel
./scripts/install.sh --interactive --parallel      # pick tools, then install in parallel
./scripts/install.sh --no-interactive --parallel --jobs 4
```

---

### Tool-Specific Instructions

<details>
<summary><strong>Claude Code</strong></summary>

Agents are copied directly from the repo into `~/.claude/agents/` -- no conversion needed. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool claude-code --scope user
```

Then activate in Claude Code:
```
Use the Frontend Developer agent to review this component.
```

See [integrations/claude-code/README.md](integrations/claude-code/README.md) for details.
</details>

<details>
<summary><strong>GitHub Copilot</strong></summary>

Agents are copied directly from the repo into `~/.github/agents/` and `~/.copilot/agents/` -- no conversion needed. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool copilot --scope user
```

Then activate in GitHub Copilot:
```
Use the Frontend Developer agent to review this component.
```

See [integrations/github-copilot/README.md](integrations/github-copilot/README.md) for details.
</details>

<details>
<summary><strong>Antigravity (Gemini)</strong></summary>

Each agent becomes a skill in `~/.gemini/config/skills/agency-<slug>/` in the default `user` scope. This tool supports both scopes (`user+project`).

```bash
./scripts/install.sh --tool antigravity --scope user
```

Activate in Gemini with Antigravity:
```
@agency-frontend-developer review this React component
```

See [integrations/antigravity/README.md](integrations/antigravity/README.md) for details.
</details>

<details>
<summary><strong>Gemini CLI</strong></summary>

Installs as Gemini CLI subagents. The installer generates the agent files on
demand, so a fresh clone needs no separate conversion step.

```bash
./scripts/install.sh --tool gemini-cli --scope user
```

See [integrations/gemini-cli/README.md](integrations/gemini-cli/README.md) for details.
</details>

<details>
<summary><strong>OpenCode</strong></summary>

OpenCode supports both scopes: `--scope project` writes to `.opencode/agents/`
in your project root; the default `--scope user` writes to
`~/.config/opencode/agents/`.

```bash
cd /your/project
/path/to/agency-agents/scripts/install.sh --tool opencode --scope project
```

Or install for your user:
```bash
/path/to/agency-agents/scripts/install.sh --tool opencode --scope user
```

Activate in OpenCode:
```
@backend-architect design this API.
```

See [integrations/opencode/README.md](integrations/opencode/README.md) for details.
</details>

<details>
<summary><strong>Cursor</strong></summary>

Each agent becomes a `.mdc` rule file in `.cursor/rules/` of your project.

```bash
cd /your/project
/path/to/agency-agents/scripts/install.sh --tool cursor --scope project
```

Rules are auto-applied when Cursor detects them in the project. Reference them explicitly:
```
Use the @security-engineer rules to review this code.
```

See [integrations/cursor/README.md](integrations/cursor/README.md) for details.
</details>

<details>
<summary><strong>Aider</strong></summary>

All agents are compiled into a single `CONVENTIONS.md` file that Aider reads automatically.

```bash
cd /your/project
/path/to/agency-agents/scripts/install.sh --tool aider --scope project
```

Then reference agents in your Aider session:
```
Use the Frontend Developer agent to refactor this component.
```

See [integrations/aider/README.md](integrations/aider/README.md) for details.
</details>

<details>
<summary><strong>Windsurf</strong></summary>

All agents are compiled into `.windsurfrules` in your project root.

```bash
cd /your/project
/path/to/agency-agents/scripts/install.sh --tool windsurf --scope project
```

Reference agents in Windsurf's Cascade:
```
Use the Reality Checker agent to verify this is production ready.
```

See [integrations/windsurf/README.md](integrations/windsurf/README.md) for details.
</details>

<details>
<summary><strong>OpenClaw</strong></summary>

Each agent becomes a workspace with `SOUL.md`, `AGENTS.md`, and `IDENTITY.md` in `~/.openclaw/neogoagents/`.

```bash
./scripts/install.sh --tool openclaw --scope user
```

If the `openclaw` CLI is available, the installer registers each workspace automatically.
An older install in `~/.openclaw/agency-agents/` is migrated: only our three files per agent are
moved (a file of yours stays), and an agent OpenClaw already knows is re-pointed with
`openclaw config set agents.entries.<id>.workspace <dir>` (without the CLI, the installer prints that command).
The Hermes router is likewise renamed: `agency-agents-router` becomes `neogoagents-router`, and its
`plugins.enabled` entry in `~/.hermes/config.yaml` is renamed in place (a backup is kept first).
Run `openclaw gateway restart` after installation so the new agents are activated.

See [integrations/openclaw/README.md](integrations/openclaw/README.md) for details.

</details>

<details>
<summary><strong>Qwen Code</strong></summary>

Qwen Code supports both scopes: `--scope project` writes to `.qwen/agents/` in
your project root; the default `--scope user` writes to `~/.qwen/agents/`.

```bash
# Install in the chosen scope (agent files are generated on demand)
./scripts/install.sh --tool qwen --scope user
cd /your/project && /path/to/agency-agents/scripts/install.sh --tool qwen --scope project
```

**Usage in Qwen Code:**
- Reference by name: `Use the frontend-developer agent to review this component`
- Or let Qwen auto-delegate based on task context
- Manage via `/agents` command in interactive mode

> 📚 [Qwen SubAgents Docs](https://qwenlm.github.io/qwen-code-docs/en/users/features/sub-agents/)

</details>

<details>
<summary><strong>Kimi Code</strong></summary>

Agents are converted to Kimi Code CLI format (YAML + system prompt) and installed to `~/.config/kimi/agents/`.

```bash
# Install (user-only tool; agent files are generated on demand)
./scripts/install.sh --tool kimi --scope user
```

**Usage with Kimi Code:**
```bash
# Use an agent
kimi --agent-file ~/.config/kimi/agents/frontend-developer/agent.yaml

# In a project
kimi --agent-file ~/.config/kimi/agents/frontend-developer/agent.yaml \
     --work-dir /your/project \
     "Review this React component"
```

See [integrations/kimi/README.md](integrations/kimi/README.md) for details.

</details>

<details>
<summary><strong>Codex</strong></summary>

Each agent is converted into a Codex custom agent TOML file and installed to `~/.codex/agents/`.

```bash
./scripts/install.sh --tool codex --scope user
```

Then reference the custom agent by name in Codex:
```
Use the Frontend Developer agent to review this component.
```

See [integrations/codex/README.md](integrations/codex/README.md) for details.
</details>

---

### Regenerating After Changes

When you add new agents or edit existing ones, regenerate all integration files:

```bash
./scripts/install.sh --convert-only            # regenerate for all user-scope tools
./scripts/install.sh --tool codex --convert-only  # regenerate just one tool
./scripts/install.sh --tool cursor --convert-only # regenerate just one tool
```

Installs regenerate stale outputs automatically; `--convert-only` is for
refreshing the checked-out `integrations/` tree without installing anything.

---

### Artifact lifecycle policy

Scripts and agent sessions never scatter generated files into arbitrary temporary
directories. Everything lives under one managed root, owned by one helper,
`neogo-artifacts` (`scripts/artifacts.sh` in this repository). The helper creates and
registers directories, tags the processes a session starts, stops them when the
session or subagent ends, and removes what is no longer owned by anything alive.

Linux is required for process management: `procs`, the process stop of
`agent-end`/`session-end` and the launcher read `/proc/<pid>/environ`. It is tested on
openSUSE Tumbleweed; other distributions and macOS are not checked.

#### Layout

```
NEOGO_ARTIFACT_ROOT   default: ${XDG_STATE_HOME:-$HOME/.local/state}/neogo-artifacts
├── <tool>/<plan>/
│   ├── cache/        shared caches of this tool/plan (GOCACHE, GOMODCACHE, GOTMPDIR, UV_CACHE_DIR)
│   ├── scratch/      the shared scratch, plus one <id>/ per session and per subagent
│   ├── sandbox/      isolated test/install sandboxes (never the real HOME)
│   ├── evidence/     promoted results: evidence/<id>/
│   └── worktree/     git worktrees registered as entries (the entry is the worktree)
├── registry.tsv      id, kind, owner, purpose, path, created_at, ttl_seconds, protected,
│                     status, size_bytes, session, agent, harness_pid, harness_start
├── artifacts.log     one line per begin/end/protect/promote/reap/kill/skip
└── .artifacts.lock   registry lock (flock, mkdir fallback)
```

`<tool>` and `<plan>` come from `NEOGO_TOOL` and `NEOGO_PLAN` (or `--tool`/`--plan`);
both default to `sandbox` and `temp`. Neither may contain `/` or `..`. No two tools and
no two plans share a directory, and no NeoGoAgents version is part of the path. The
installed wrappers set `<tool>` to the harness id (`claude-code`, `codex`, …); the hook
adapters do the same when `NEOGO_TOOL` is unset.

#### Sessions, subagents and the process tag

Every registered directory has an owner, a purpose, a TTL and a status. A harness
session and each of its subagents get their own scratch directory, as siblings under
`<tool>/<plan>/scratch/`, so `rm -rf "$TMPDIR"/*` in one never reaches another. The
registry row records the session, the agent, the harness PID and its start time
(`/proc/<pid>/stat` field 22).

Every process of a session carries `NEOGO_ART_ID=<session>[/<agent>]` in its
environment. The tag is inherited by children, including orphans reparented to init,
so `procs --id` finds them by reading the environment, never the command line (it
never matches itself, unlike `pgrep -f`).

```bash
neogo-artifacts session-begin --session S --harness-pid PID   # prints: id<TAB>scratch path
neogo-artifacts agent-begin --session S --agent A             # own scratch for subagent A
eval "$(neogo-artifacts env --session S --agent A)"           # caches + NEOGO_ART_ID=S/A
export TMPDIR=<scratch path printed by agent-begin>
neogo-artifacts procs --id S                                  # pid, tag, comm, LISTEN ports
neogo-artifacts agent-end --session S --agent A               # end A's entries, stop A's processes
neogo-artifacts session-end --session S                       # end every entry of S, stop its processes
```

`procs` prints `pid<TAB>tag<TAB>comm<TAB>ports`, where `ports` lists the TCP LISTEN
ports of that PID, read from `ss -ltnp` (or `lsof` when `ss` is missing). Without a
readable `/proc` it exits 1 with a message instead of printing an empty list.

`agent-end` and `session-end` mark the entries ended, send TERM to every process with
that tag and, after `NEOGO_KILL_GRACE` seconds (default 5), KILL to the survivors.
Before the KILL, the tag and start time of each PID are checked again. They never
signal PID 1, the caller or any of its ancestors, a registered harness PID, another
user's process or a process tagged for another session; every kill and skip goes to
`artifacts.log`.

A caller that carries `NEOGO_ART_ID` may `end`, `reap --id` or `*-end` only its own
session's entries (exit 1 otherwise); untagged callers may end any.

#### Reaping and liveness

`reap` removes an entry once it is ended, or once its harness PID is dead or its TTL
has passed, and only while no process tagged with its session or agent and no harness
PID is still alive. A harness counts as alive only while both its PID and its start
time match, so a reused PID does not keep entries forever (rows without a start time
trust the PID alone). A repeated `session-begin --harness-pid` records the new PID.

`reap` also:
- removes only paths inside the root; an invalid registry row or path is never deleted:
  reap logs `reap-skip-corrupt`, skips that row only, reaps the rest and exits 3;
- stops the tagged orphans of a session whose harness died (`kill -9`), with the same
  TERM, grace and KILL rules as `session-end`, so they no longer hold its entries alive;
- never stops a process for a session that has any invalid registry row: it logs
  `orphan-skip tag=<session> reason=corrupt-row` instead, and a row turned invalid during
  the grace also blocks the KILL;
- respects `protect` until its TTL expires;
- removes a worktree entry with `git worktree remove` only when it is clean, and keeps
  and reports a dirty or locked one;
- never removes an entry that holds a `.git` below its top (nested worktree or clone) or
  a bare repository.

Known limit: a work tree whose git directory lives outside the entry (`core.worktree`,
`--work-tree`, `GIT_WORK_TREE`) has no marker inside it and is removed; its commits stay
in that git directory.

```bash
neogo-artifacts status                     # what exists, and its state
neogo-artifacts reap --older-than 3600     # reclaim ended/expired entries
neogo-artifacts preflight --min-free 2G    # fail early when disk is low
neogo-artifacts audit --check-orphans      # detect unregistered paths
neogo-artifacts promote ID --to evidence --keep logs-only|all
```

`preflight` checks both free bytes and the registry size (5 MiB ceiling by default) and
exits non-zero below the limit. `env` gives a pipeline one reusable `GOCACHE`,
`GOMODCACHE`, `GOTMPDIR` and `UV_CACHE_DIR` under `cache/`; those shared entries expire
after 7 days. Tests always set `NEOGO_ARTIFACT_ROOT` to a sandbox and never touch the
real HOME.

#### Machine-readable output and exit codes

`--json` on `status`, `procs` and `reap` prints JSON. `status` and `procs` print an array
with one object per row, every value a string. `reap` prints
`{"reaped":N,"removed":[{"id","path"}],"kept":[{"id","path","reason"}]}`.

| Exit | Meaning |
|---|---|
| 0 | ok (`policy`: allowed) |
| 1 | error |
| 2 | usage |
| 3 | fail closed: corrupt registry row or path; nothing of it is deleted (`reap` skips that row, reaps the rest and still exits 3) |
| 4 | registry lock busy after `NEOGO_LOCK_WAIT` seconds (default 10) |
| 5 | `policy` denied the command (one reason line on stdout) |

#### The launcher: `neogo-artifacts exec`

```bash
neogo-artifacts exec -- bash -c 'sleep 300 & echo $TMPDIR'   # TMPDIR in the root; sleep dies at exit
```

`exec [--tool T] [--plan P] -- CMD [ARGS...]` reaps the root, then runs `CMD` as a
session of its own: its session scratch as `TMPDIR`, the shared caches and
`NEOGO_ART_ID`, with the launcher as the harness PID. When `CMD` exits, the launcher
ends the session, stops every process still tagged with it, reaps again and exits with
`CMD`'s status. If that reap kept entries (a dirty worktree, a repository), one stderr
line says how many; `neogo-artifacts reap` shows why. A TERM or HUP sent to the
launcher reaches `CMD`; cleanup still runs after it. If the root is unusable, `exec`
warns and runs `CMD` unmanaged. In real sessions of Claude Code, OpenCode and Qwen Code
started this way, no tagged process and no active entry were left after the harness
exited (see *Checked in real harness sessions*).

#### Shell command policy (hooks)

`policy` is what the harness hooks ask before a shell command runs. It reads one command
on stdin and only allows (exit 0) or denies (exit 5, one reason line); it never returns
a changed command.

```bash
echo "$CMD" | neogo-artifacts policy --id S/A --cwd DIR
```

It denies:
- `pgrep -f`/`pkill -f` inside a `while`/`until` loop: the pattern also matches the loop's
  own command line (use `procs --id`);
- a recursive `rm` (`-r`, `-R`, `--recursive` or an abbreviation, with or without `-f`)
  whose target uses command substitution (`$(…)` or backticks);
- a recursive `rm`, `find … -delete` or `find … -exec rm` whose target (also through a
  symlink) is, holds or lies inside an active path registered to another session or agent
  that is still alive;
- a recursive `rm` whose target cannot be known before it runs (`$1`, `${X%…}`,
  `read`/`select` variables, a `for` loop over a non-literal list, `xargs` input, a
  relative path after `cd -`, an `IFS` change before an expansion, see below), while
  another live session or agent has an active path.

`policy` splits `$X` on the default IFS only, so a command that changes IFS for the shell
and then expands `$…` makes every target unknown. Any word that starts a non-empty
`IFS=` or `IFS+=` assignment counts, also quoted (`"IFS=…"`, `'IFS=…'`) or escaped
(`\IFS=…`), wherever it sits: alone, after `export`/`declare`/`builtin`/`command`, after
`if`/`then`/`case`, or among other arguments.
The one exception is the prefix of a simple command, which sets IFS for that command
only: `IFS=: read …`, `while IFS= read …`, `A=1 IFS=: cmd $D`. `IFS=`, `IFS=''` and
`IFS=""` never count, and quoted text with a blank (`git commit -m "IFS=: x"`) is message
text unless the command is `export`, `declare`, `typeset`, `local` or `readonly`.
Here-doc bodies are data and are skipped. A quote, `$(` or backtick left open at the end, or a
command over 8 KB, counts as a change whenever the text holds a non-empty `IFS=`.

The caller is `--id`, else `NEOGO_ART_ID`; a session owns its agents' entries. A relative
target resolves against `--cwd` and follows an earlier `cd`/`pushd`; `~`, `$VAR` and
`${VAR}` resolve from assignments earlier in the command, then from the caller's
environment. Text that is an argument of another command (`echo rm -r /`) and heredoc
bodies are not commands.

**A guard rail against accidents, not a sandbox.** `policy` parses `rm`, `find`,
`xargs` and `pgrep`/`pkill` only. These forms are allowed even when they reach a live
path of another session (checked at v2.51.0 against a live foreign scratch):
- Python `shutil.rmtree`, Perl `rmtree`, `mv`, `git clean`, `rmdir`;
- `sh -c '…'` strings and `eval`;
- prefixes and wrappers it does not read: `command -p rm`, `busybox rm`;
- an `IFS` changed without an assignment: `printf -v IFS :`, `read IFS`;
- a command whose resolved targets exceed 128 KiB (the internal `awk` call fails with
  "Argument list too long" and the decision allows).

Each hook adapter also fails open: when the helper is missing, fails or takes more than
3 s to decide, the command runs, with one warning on stderr.

#### Installation

A user-scope install (the default scope) copies the helper to `$HOME/bin/neogo-artifacts`
and, for each selected harness, one wrapper per name in its `launcher.bins` in
`tools.json` (for example `$HOME/bin/claude` for Claude Code). They are copies, never
links into this repository. A harness without `launcher.bins` gets no wrapper. A
project-scope install puts no wrapper in `$HOME/bin`; it copies only the helper, and only
when a selected tool has an artifacts registration, since that registration (always user
scope) calls it. A tool with no destination in the chosen scope, given with `--tool`, gets
its artifacts registration only (with a warning that names the scope to rerun with).

```bash
./scripts/install.sh --tool claude-code            # agents + hooks + $HOME/bin/neogo-artifacts + $HOME/bin/claude
./scripts/install.sh --tool claude-code --dry-run  # print the plan, write nothing
```

Harnesses with a wrapper (`launcher.bins`): Claude Code (`claude`), Codex (`codex`),
Gemini CLI (`gemini`), GitHub Copilot (`copilot`), Qwen Code (`qwen`), OpenCode
(`opencode`), Osaurus (`osaurus`), Aider (`aider`), Antigravity (`agy`), Kimi (`kimi`),
OpenClaw (`openclaw`), Hermes (`hermes`), Mistral Vibe (`vibe`), ZCode (`zcode`). Cursor
and Windsurf have none. For Windsurf, the official documentation now redirects to Devin
Desktop, whose only documented terminal command is `devin-desktop`; a `windsurf` command
was not verified, so no wrapper name is set.

The wrapper runs the real binary as `neogo-artifacts exec -- <real> <args>`. The real
binary is the first one in `PATH` that is not the wrapper itself, not in its directory
and not another NeoGoAgents wrapper; a `PATH` entry that is not absolute, or a directory
or binary writable by group or others, is skipped with a warning. With no real binary it
exits 127 with a message. Inside an already tagged shell it runs the real binary
directly. If the launcher fails before the harness starts, the harness runs unmanaged,
never twice. Every run through a wrapper is a managed session, `<name> --help` included:
it shows up as a begin, an end and a reap in `artifacts.log`.

`$HOME/bin/.neogo-agents-bin` lists what the installer put there (name and sha256). A
file of the same name that NeoGoAgents did not install, or one changed since, is refused
(exit 3) and never overwritten.

**PATH order.** A wrapper only takes effect when your shell finds `$HOME/bin/<name>`
before the real binary. That depends on the order of `PATH`, which varies by
distribution, OS and your own shell startup files. On openSUSE Tumbleweed, `/etc/profile`
(package `aaa_base`) puts `$HOME/bin` ahead of `/usr/local/bin` and `/usr/bin`, but it
puts `$HOME/.local/bin` ahead of `$HOME/bin` when both exist. A harness whose own
installer places its binary in `$HOME/.local/bin`, or adds its own directory to the front
of `PATH`, therefore still wins over the wrapper. Other distributions and macOS were not
checked.

After it installs a wrapper, the installer runs `command -v <name>`. When that does not
resolve to `$HOME/bin/<name>`, it prints a warning on stderr naming what comes first and
how to fix it. It never edits `.bashrc`, `.zshrc` or any profile: move `$HOME/bin` to
the front of `PATH` yourself, or start the harness as `$HOME/bin/<name>`.

#### Uninstalling

Two flags remove what the installer added, and nothing else. Add `--dry-run` to either
to print what would be removed.

```bash
./scripts/install.sh --uninstall-artifacts --dry-run   # show what would go
./scripts/install.sh --uninstall-artifacts             # artifacts helper, wrappers and hooks
./scripts/install.sh --uninstall-lookup                # Maestro lookup adapter only
```

`--uninstall-artifacts`:
- without `--tool`, removes from `$HOME/bin` exactly the files listed in `$HOME/bin/.neogo-agents-bin`
  (`neogo-artifacts` and the wrappers) that still hold what NeoGoAgents installed, then
  the list itself; a file changed since install is kept and named. `PATH` then falls back
  to the real binaries;
- with `--tool`, removes only the wrappers of those tools. The helper
  `neogo-artifacts` and the list stay while any other tool still calls the helper: a
  wrapper of another tool is still listed, or a tool left out of `--tool` still has its
  artifacts registration on disk (its `BEGIN neogo-…-artifacts` marker in the target, or
  its artifacts install directory), as Cursor does with no wrapper at all. The installer
  then says the helper was kept, and the list is rewritten without the removed names;
- removes the artifacts registration and its installed copy (`artifacts.install-dir`)
  of the selected tools (all tools of the scope when no `--tool` is given). The lookup
  registration stays.

`--uninstall-lookup` removes the Maestro lookup adapter of the selected tools (its
registration block and installed copy) and never touches the artifacts registration or
`$HOME/bin`.

The managed root (`NEOGO_ARTIFACT_ROOT`) is not removed by either flag. Run
`neogo-artifacts reap` before uninstalling to reclaim what is no longer owned.

#### Hook adapters per harness

Each adapter is thin: it turns one harness event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, absolute path) and holds no policy. The artifacts
registration is always **user scope**, separate from the lookup registration, and the
adapter copy lives in its own install directory, never inside the lookup copy.

| Harness | Events used (core call) | Registration file | Adapter copy |
|---|---|---|---|
| Claude Code | `SessionStart` (session-begin, reap), `SubagentStart`/`SubagentStop` (agent-begin/end), `PreToolUse` on `Bash` (policy), `SessionEnd` (session-end, reap) | `~/.claude/settings.json` | `~/.claude/neogo-artifacts/` |
| Codex | `SessionStart`, `SubagentStart`/`SubagentStop`, `PreToolUse` on `Bash`, `SessionEnd` | `~/.codex/config.toml` | `~/.codex/neogo-artifacts/` |
| OpenCode | `setup` (session-begin, reap), `shell.create.before` (adds env), `tool.execute.before` (shell: policy; subagent: agent-begin), cleanup returned by `setup` (session-end, reap) | `~/.config/opencode/plugin/neogo-artifacts.js` | `neogo-artifacts-core.mjs` beside the plugin file |
| Gemini CLI | `SessionStart`, `BeforeTool` on `run_shell_command`, `SessionEnd` | `~/.gemini/settings.json` | `~/.gemini/neogo-artifacts/gemini-cli/` |
| Mistral Vibe | `session_start`, `pre_tool` (bash/`process_start`: policy; `agents.spawn`: agent-begin), `session_end` | `~/.vibe/hooks.toml` | `~/.vibe/neogo-artifacts/` |
| ZCode | `SessionStart`, `PreToolUse` on `Bash` | `~/.zcode/cli/config.json` | `~/.zcode/neogo-artifacts/` |
| GitHub Copilot | `sessionStart`, `subagentStart`/`subagentStop`, `preToolUse` on `bash`, `sessionEnd` | `~/.copilot/hooks/neogo-artifacts.json` | `~/.copilot/neogo-artifacts/` |
| Antigravity | `SessionStart`, `PreToolUse` on `run_command` | `~/.gemini/config/hooks.json` | `~/.gemini/neogo-artifacts/antigravity/` |
| Cursor | `sessionStart`, `subagentStart` (agent-begin), `beforeShellExecution` (policy), `sessionEnd`; `subagentStop` unused (no subagent id) | `~/.cursor/hooks.json` | `~/.cursor/neogo-artifacts/` |
| Hermes | `on_session_start`, `subagent_start`/`subagent_stop`, `pre_tool_call` on `terminal`, `on_session_finalize` | `~/.hermes/config.yaml` | `~/.hermes/plugins/neogo-artifacts/` |
| Kimi | `SessionStart`, `PreToolUse` on `Bash`, `SessionEnd` | `~/.kimi-code/config.toml` | `~/.kimi-code/neogo-artifacts/` |
| OpenClaw | `session_start`, `subagent_spawned`/`subagent_ended`, `before_tool_call` on `exec`, `session_end` | `~/.openclaw/openclaw.json` | `~/.openclaw/neogo-artifacts/` |
| Qwen Code | `SessionStart`, `SubagentStart`/`SubagentStop`, `PreToolUse` on `run_shell_command`, `SessionEnd` | `~/.qwen/settings.json` | `~/.qwen/neogo-artifacts/` |
| Windsurf | none: no hook verified in the official documentation | — | — |
| Osaurus, Aider | none (wrapper only) | — | — |

Where a harness has no subagent event (Gemini CLI, ZCode, Antigravity, Kimi), or its
shell hook carries no session or agent id (OpenCode), processes are tagged and stopped
per session, not per subagent. Even with a subagent event, Claude Code and Qwen Code were
seen tagging a subagent's shell with the session (see below). Where it has no session-end event (ZCode, Antigravity), a
finished session is reaped at the next session start, by the launcher, or by the
liveness check of the recorded harness PID.

#### Checked in real harness sessions

The launcher and the adapters were run in short real sessions (a sandbox root and a project
configuration outside the HOME, the real HOME left as it was), on 2026-12-04, against the
code of v2.50.0 (Claude Code, OpenCode, Codex), v2.51.0 (Gemini CLI) and v2.45.0 plus the
then pending adapter (Qwen Code), and v2.58.1 as installed (Hermes). Results:

| Harness (version) | Status | What was seen |
|---|---|---|
| Claude Code 2.1.334 | tested | All five hooks fired. `CLAUDE_ENV_FILE` reaches a subagent's shell: it gets the same `NEOGO_ART_ID` and `TMPDIR` as the main shell. After exit, `status` showed no active entry and `procs` was empty. Deny not exercised. |
| OpenCode 2.3.2 | tested | The `setup` cleanup ran on a normal exit, with or without the launcher. After exit, no active entry and `procs` empty. After `kill -9`, the next launcher start reaped the entry. Deny not exercised. |
| Qwen Code 0.15.2 | tested | The launcher's environment reaches the main and the subagent shell. The deny of `PreToolUse` on `run_shell_command` is honoured (the command did not run). The hook's parent process is the Qwen process recorded as harness PID. After exit, no active entry and `procs` empty. After `kill -9`, the next launcher start reaped the entry. |
| Codex 0.170.0 | **not tested** | The adapter is installed, but the login on the test machine fails on token refresh, so no session ran. Whether Codex honours the `PreToolUse` deny is not verified. |
| Gemini CLI 0.43.0 | **not tested** | The adapter is installed, but the free Google login was refused (`UNSUPPORTED_CLIENT`); a session needs an API key. |
| Hermes 0.15.1 | tested | Installed with `--tool hermes` (v2.58.1), run with a local model. A process started inside the session gets `NEOGO_ART_ID`. The deny of a recursive `rm` on another live session's path is honoured (the file stayed). A normal end stops the session's processes with TERM; after `kill -9` of wrapper, launcher and Hermes, `reap` stopped the three orphans and removed the entry. |
| Cursor, GitHub Copilot, Antigravity, Kimi, OpenClaw, Mistral Vibe, ZCode, Osaurus | **not tested** | not installed on the test machine. |
| Aider | **not tested** | wrapper only (no adapter); not run in a session. |

Known behaviour found in those sessions:
- **Subagent processes are stopped at session end, not at subagent end.** In Claude
  Code, Qwen Code and Hermes a subagent's shell carries the session tag, not `<session>/<agent>`,
  so `SubagentStop` (`agent-end`) finds nothing to stop; the session end stops it. OpenCode's
  shell hook carries no session or agent id at all.
- **OpenCode 2.3.2 has no session-created event.** Its `tool.execute.after` for a subagent
  fires when the subagent starts, not when it ends, so the adapter does not use it; the
  real end of a subagent is `session.experimental.idle`, which the adapter does not read.
  The `setup` cleanup does not run after `kill -9`; the next session start or launcher
  start reaps the entry by liveness.
- **Qwen Code fires `SessionStart`/`SessionEnd` only in interactive mode.** A headless run
  (`qwen "<prompt>"`) started outside the launcher registers no session; start it through
  the launcher. Qwen also stops the background processes of its shell commands on its own
  (the trigger was not isolated).
- **Outside the launcher a shell has no `NEOGO_ART_ID`** (adapters register the session
  but do not tag the shell). A background process left behind by a `kill -9` of the harness
  is then untagged, and nothing finds it by tag.
- **Claude Code after `kill -9`:** in the v2.50.0 run, the orphans of the Bash tool, tagged
  with the session, kept its entry alive and nothing stopped them. Since v2.57.1 `reap`
  stops the tagged orphans of a session whose harness died (see *Reaping and liveness*);
  that is covered by the test suite and was not run again in a real session.
- **OpenCode `--standalone`** starts a server process of its own with a TCP LISTEN port on
  127.0.0.1, so `procs` may list a port that belongs to the harness itself.

---

## 🗺️ Roadmap

- [ ] Interactive agent selector web tool
- [x] Multi-agent workflow examples -- see [examples/](examples/)
- [x] Multi-tool integration scripts (Claude Code, GitHub Copilot, Antigravity, Gemini CLI, OpenCode, OpenClaw, Cursor, Aider, Windsurf, Qwen Code, Kimi Code, Codex, Osaurus, Hermes)
- [ ] Video tutorials on agent design
- [ ] Community agent marketplace
- [ ] Agent "personality quiz" for project matching
- [ ] "Agent of the Week" showcase series

---

## 🌐 Community Translations & Localizations

Community-maintained translations and regional adaptations. These are independently maintained -- see each repo for coverage and version compatibility.

| Language | Maintainer | Link | Notes |
|----------|-----------|------|-------|
| 🇨🇳 简体中文 (zh-CN) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-zh](https://github.com/jnMetaCode/agency-agents-zh) | 141 translated agents + 46 China-market originals |
| 🇨🇳 简体中文 (zh-CN) | [@dsclca12](https://github.com/dsclca12) | [agent-teams](https://github.com/dsclca12/agent-teams) | Independent translation with Bilibili, WeChat, Xiaohongshu localization |
| 🇧🇷 Português brasileiro (pt-BR) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-pt-BR](https://github.com/jnMetaCode/agency-agents-pt-BR) | 184 upstream agents translated; Brazil-market PRs welcome |
| 🇷🇺 Русский (ru) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-ru](https://github.com/jnMetaCode/agency-agents-ru) | 184 upstream agents translated; Russia-market PRs welcome |
| 🇮🇩 Bahasa Indonesia (id) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-id](https://github.com/jnMetaCode/agency-agents-id) | 184 upstream agents translated; Indonesia-market PRs welcome |
| 🇸🇦 العربية (ar) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-ar](https://github.com/jnMetaCode/agency-agents-ar) | 184 upstream agents translated; Arabic-market PRs welcome |
| 🇰🇷 한국어 (ko) | [@jnMetaCode](https://github.com/jnMetaCode) | [agency-agents-ko](https://github.com/jnMetaCode/agency-agents-ko) | 184 upstream agents fully translated; Korea-specific PRs welcome |
| 🇯🇵 日本語 (ja-JP) | [@sscodeai](https://github.com/sscodeai) | [agency-agents-ja](https://github.com/sscodeai/agency-agents-ja) | 281 Japan-localized agents + 97 Japan-market originals + 27 workflows |
| 🇻🇳 Tiếng Việt (vi-VN) | [@rodonguyen](https://github.com/rodonguyen) | [agency-agents](https://github.com/rodonguyen/agency-agents) | Starter Vietnamese localization focused on README, quick start, and high-use docs |

Want to add a translation? Open an issue and we'll link it here.

---

## 🔗 Related Resources

- [awesome-openclaw-agents](https://github.com/mergisi/awesome-openclaw-agents) — Community-maintained OpenClaw agent collection (derived from this repo)

---

## 📜 License

MIT License - Use freely, commercially or personally. Attribution appreciated but not required.

---

## 🙏 Acknowledgments

What started as a Reddit thread about AI agent specialization has grown into something remarkable — **283 agents across every division**, supported by a community of contributors from around the world. Every agent in this repo exists because someone cared enough to write it, test it, and share it.

To everyone who has opened a PR, filed an issue, started a Discussion, or simply tried an agent and told us what worked — thank you. You're the reason The Agency keeps getting better.

---

## 💬 Community

- **GitHub Discussions**: [Share your success stories](https://github.com/msitarzewski/agency-agents/discussions)
- **Issues**: [Report bugs or request features](https://github.com/msitarzewski/agency-agents/issues)
- **Reddit**: Join the conversation on r/ClaudeAI
- **Twitter/X**: Share with #TheAgency

---

## 🚀 Get Started

1. **Browse** the agents above and find specialists for your needs
2. **Copy** the agents to `~/.claude/agents/` for Claude Code integration
3. **Activate** agents by referencing them in your Claude conversations
4. **Customize** agent personalities and workflows for your specific needs
5. **Share** your results and contribute back to the community

---

<div align="center">

**🎭 The Agency: Your AI Dream Team Awaits 🎭**

[⭐ Star this repo](https://github.com/msitarzewski/agency-agents) • [🍴 Fork it](https://github.com/msitarzewski/agency-agents/fork) • [🐛 Report an issue](https://github.com/msitarzewski/agency-agents/issues) • [❤️ Sponsor](https://github.com/sponsors/msitarzewski)

Made with ❤️ by the community, for the community

</div>
