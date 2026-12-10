---
name: reverse-api
description: Turn browser traffic you are authorised to use into a typed API client — capture a HAR from your own session, redact secrets before any model reads it, map the endpoints, generate the client and verify it by replay. Use when the user wants a client for an undocumented API of a service they own or may integrate.
metadata: { agent: api-tester }
---

# Reverse API

From a recorded browser session to a small, typed, documented client for the calls behind a page. Authorised use only, and no secret ever reaches the model.

## Before starting

- **Authorisation.** Only the user's own accounts, services they own, or APIs they are allowed to integrate. Read the site's terms; if they forbid automated access or reuse, stop and say so. Prefer an official API or export when one exists.
- **No evasion.** Use a normal browser the user drives, at human pace. No stealth plugins, no fingerprint or `navigator.webdriver` spoofing, no CAPTCHA solving, no rate-limit dodging. A site that blocks automation is a "no", not a puzzle.
- **No credential sharing between tools.** Do not link or copy another agent's or browser's credential files; use a fresh browser profile the user signs into.
- **Installers.** Never pipe a remote script into a shell; tools are installed pinned and on request.

## 1. Capture

State the goal in one line ("list my invoices with status and amount"). The user opens a fresh profile, signs in, and performs exactly the flow once (DevTools ⇒ Network ⇒ Preserve log ⇒ Save all as HAR, or a pinned Playwright run with `record_har`). Keep the HAR in the project scratch dir, never in the repo, and delete it at the end.

## 2. Redact — mandatory, before any model sees it

```bash
( set -euo pipefail
  out=capture.redacted.har; ref="${CLAUDE_SKILL_DIR}/references"
  if ! jq -f "$ref/redact-har.jq" capture.har > "$out"; then
    rm -f "$out"; echo "REDACTION FAILED: nothing to read; fix the input and rerun" >&2; exit 1
  fi
  [ -s "$out" ] || { rm -f "$out"; echo "REDACTION FAILED: empty output" >&2; exit 1; }
  # leak check: prints "<path>: <rule>" per hit, never the value; any hit fails the step
  if ! leaks=$(jq -r -f "$ref/leak-check.jq" "$out"); then
    echo "LEAK CHECK FAILED: the check did not run; do not read or share $out" >&2; exit 1
  fi
  if [ -n "$leaks" ]; then
    echo "LEAK CHECK FAILED: do not read or share $out" >&2
    printf '%s\n' "$leaks" | head -20 >&2
    exit 1
  fi
  echo "redaction ok: $out (best effort; review it before sharing)" )
```

The step either prints `redaction ok` or fails with a non-zero exit; on a failure the redacted file is not read. The filter works by allow-list, not by guessing what a secret looks like:

- **Headers, cookies, query parameters, form fields, multipart parts:** every value becomes `REDACTED` except a short list of harmless names (`Content-Type`, `Accept`, `User-Agent`, `page`, `limit` and similar). URL-valued headers (`Referer`, `Location`) go through the URL rule. Cookies keep only their name and flags (`httpOnly`, `secure`, `sameSite`). A digit string of 6 or more is redacted even under an allow-listed name.
- **URLs:** user and password before `@` are always removed; query and fragment values follow the same allow-list; matrix parameters and long opaque path segments are redacted.
- **JSON bodies** (requests, responses, WebSocket messages, and JSON nested inside a string): keys, nesting and types are kept, every string value becomes `REDACTED`, booleans stay, and numbers stay unless the key names a code or secret (`*code*`, `*otp*`, `pin`, `*verif*`, `*token*`, `*secret*` and similar) or the number has 6 or more digits; those become `REDACTED_NUMBER`. That keeps the shape the client needs without the values.
- **Other bodies** (HTML, plain text, XML, multipart): replaced by a marker with the length and type (multipart keeps its part names). Base64 bodies are decoded first; binary ones become `REDACTED_BASE64_BODY`. Every field outside the HAR schema the filter knows, at any level (`log`, `creator`, `pages`, `pageTimings`, `timings`, `cache`, cookies, header and parameter entries), and every `comment` or `_`-prefixed field, is redacted like JSON.
- A HAR missing optional fields still redacts; input that is not a HAR fails.

This is best effort, not a guarantee. Known limits, kept on purpose so the capture stays useful: short plain strings under `type`, `status`, `kind`, `object` and similar keys stay (a value such as `"type": "sk_live_…"` would survive); values of allow-listed headers (`Server`, `ETag`, `Accept-Language`, `X-Requested-With`, `User-Agent`) stay apart from JWT and bearer scrubbing; a short opaque value under an allow-listed parameter (`page=`) stays; path segments under 24 characters and fragments without `=` (`#/reset/<token>`) stay, also inside `Referer` and `Location`; page titles are free text with only the URL rule applied; secrets can also hide in JSON keys or encodings no rule knows. **Before the capture is read by a model or shared, the user reviews the redacted file**, and anything left is redacted by hand and the step rerun. When a non-JSON body's structure matters, the user supplies a hand-redacted sample instead. Personal data of other people (names, emails, addresses in responses) is reduced to one example and replaced with placeholders.

## 3. Map

- Drop noise: static assets, fonts, images, analytics, ads, telemetry, health checks.
- Group the rest by method and path template (`/orders/{id}`); for each: purpose, auth mechanism (by kind only: cookie session, bearer, API key, signed request), required vs optional parameters, pagination, request and response shapes, status codes and error bodies.
- Note the auth lifecycle seen: login, refresh, expiry, CSRF fetch. Mark anything guessed as inferred.

## 4. Generate

- One small client in the language the user asks for, typed models for the shapes seen, one method per endpoint the goal needs (not every call in the HAR).
- **Credentials come from the environment or the user's secret store at run time**, named in the README; never hard-coded, never logged. Refresh is implemented only where the traffic showed how it works.
- Polite by default: timeout, retry with backoff only on retryable statuses, a request-rate cap, a clear error per status.
- A README: what the client does, the env variables, one example call, known limits.

## 5. Verify

Run the example with the user's own credentials, against read-only endpoints first. Compare the live response shape with the mapped one. Any write call runs only after the user approves it. Report what worked, what was inferred and what failed.

## Hand back

The client files, the endpoint map, and the verification result. Delete the raw and redacted HAR unless the user asks to keep them.

## Provenance

- `reverse-api-engineer` — upstream `kalil0321/reverse-api-engineer` · fork `rosaldo/reverse-api-engineer` @ `5868cae` (main) · Licence: MIT — Copyright (c) 2025 kalil0321 · ADOTAR — HAR-to-typed-client technique distilled; the redaction step, env-based credentials and authorisation gate are ours (upstream hard-codes the captured credentials into the client).
  - Third-party gate: CAUTION — SkillSpector `02894ec`; real findings: playwright-stealth and an init script that hide automation, HAR with cookies and auth headers handed to the model unredacted, a symlink to the user's Codex `auth.json`, a printed `curl | bash` installer.
  - Guardrails: only the HAR-to-client technique is ported, no stealth or anti-detection layer; Cookie, Authorization, Set-Cookie and tokens are redacted before any model sees the HAR; own accounts or authorised APIs only, site terms respected; never run the Hermes `curl | bash` installer and never link agent credential files.

Technique distilled from documentation and prompts; no upstream code, prompts, browser layer or verbatim text is vendored here. `references/redact-har.jq` and `references/leak-check.jq` are original to this repo. Attribution above is the record of origin.
