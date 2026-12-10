# Context7 — library docs over MCP (narrow scope)

Context7 is a hosted documentation index: an agent asks for a library and a question, and gets current, version-matched docs and examples back. This page registers the consumption contract; it does not install anything and adds no `tools.json` id (Context7 is a remote service, not a per-agent renderer).

## When to call it

Only for a fact about a **public** library, framework or API that the agent cannot settle from the project's own code or lockfile: a signature, an option name, a version-specific change. It is a source to check, in line with the fact-check rule; it is not a reflex before every edit. The upstream server instructions ask the agent to call it before any code and any library fact — that scope is broader than this repository wants, and the narrower rule here wins.

## Every query leaves the machine

Each call sends the library name and the question to the Context7 cloud (a third party). So:

- **No code, secrets, internal names or customer data in a query.** Ask in generic terms ("Next.js 16 middleware cookie redirect"), never paste a file, a stack trace with paths, a host name or a client's name.
- Pass the library ID (`/org/project`) and the version when known; that skips the fuzzy match and sends less text.

## Setup (owner, by hand)

- **Plan: Free.** Fixed cost US$ 0/month; usage US$ 0 up to 1,000 calls/month (source: context7.com/plans, checked 2026-12-09). Who pays: nobody. What happens past that allowance was not checked; confirm on the plans page before relying on it.
- Register the remote MCP server (`https://mcp.context7.com/mcp`) in the owner's own client config, with the API key in an `Authorization: Bearer` header kept in that client's secret store. No key, `.env` or placeholder key in this repository or in a commit message.
- **Do not run `ctx7 setup`.** It writes rule files into project and global agent configs. If a rule is wanted, add one narrowed line by hand that matches "When to call it" above.
- **Experimental tools off.** Leave the experimental feedback and code-indexing tools disabled: the first asks the agent to score every answer back to the service, the second indexes public repositories on demand.
- Use only the two documentation tools: resolve a library name to an ID, then query that ID's docs.

## Provenance

- `context7` — `upstash/context7` (fork `rosaldo/context7` @ `fc8cf8b2331e83072a0562f3a4854ba57a027170`) · Licence: MIT — Copyright (c) 2021 Upstash, Inc. · Third-party gate: CAUTION — SkillSpector 02894ec: no exfiltration beyond the documented service; the concerns are that every query goes to the cloud API, the server instructions steer the agent to call it very broadly, an opt-in experimental feedback tool, and `ctx7 setup` writing global rules. Guardrails: no code, secrets, internal names or customer data in queries; experimental tools off; no global rules from `ctx7 setup` (a narrowed rule by hand if wanted); narrow call scope. Consumption contract only; no upstream code, prompt or package vendored.
