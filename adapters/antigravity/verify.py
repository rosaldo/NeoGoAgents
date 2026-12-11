#!/usr/bin/env -S uvx python
"""Local, read-only verification of the Antigravity adapter (hook-capable).

Usage: uvx python adapters/antigravity/verify.py
Output: OK per check; ERROR with a fix and exit 3 on drift.
No write is performed: this verifier only reads the repo.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "antigravity"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"

# Assembled in pieces: the verifier will not contain literal gate markers.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "antigravity-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "antigravity-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "~/.gemini/config/skills/agency-maestro-lookup/SKILL.md"
EXIT_DRIFT = 3

errors: list[str] = []


def check(condition: bool, message: str, fix: str) -> None:
    if condition:
        print("OK       " + message)
    else:
        errors.append(f"ERROR: {message}\n  Fix: {fix}")


def block_bytes(raw: bytes, begin: str, end: str) -> bytes | None:
    lines = raw.decode("utf-8", "replace").splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == begin]
    stops = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == end]
    if len(starts) != 1 or len(stops) != 1 or starts[0] >= stops[0]:
        return None
    return "".join(lines[starts[0] + 1:stops[0]]).encode("utf-8")


def bad_pointers(text: str) -> list[str]:
    found: list[str] = []
    for token in sorted(set(re.findall(
            r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
        low = token.lower()
        if low.endswith((".py", ".sh")):
            allowed = (low.endswith("agent-lookup.py")
                       or low.endswith("/scripts/agent-lookup.py")
                       or low == "adapters/antigravity/verify.py")
        elif low.endswith((".json", ".jsonl")) and (
                "agent" in low or "index" in low or "catalog" in low):
            allowed = (low == "agents/" + INDEX_TOKEN
                       or low.endswith("/agents/" + INDEX_TOKEN))
        else:
            continue
        if not allowed:
            found.append(token)
    return found


for path in (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             README):
    check(path.is_file(), f"artifact present: {path.relative_to(ROOT)}",
          f"create {path.relative_to(ROOT)} before validating")

if not errors:
    reg_bytes = (HERE / "registration.block").read_bytes()
    reg_text = reg_bytes.decode("utf-8")
    lines = reg_text.splitlines()

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block with the outer pair on the first/last line",
          "use exactly one BEGIN/END pair for Antigravity on the outermost lines")
    check(reg_text.count(OUT_BEGIN) == 1 and reg_text.count(OUT_END) == 1,
          "outer markers unique", "remove repeated or partial markers")
    check(reg_bytes.endswith(b"\n"), "registration.block ends with a newline",
          "add the final newline")
    check(reg_text.count(RULE_BEGIN) == 1 and reg_text.count(RULE_END) == 1,
          "inner rule markers unique",
          "remove duplicated inner BEGIN/END; keep a single rule pair")
    repeated = []
    for line in lines:
        marker = line.rstrip("\r\n")
        if MARKER_LINE.fullmatch(marker) and reg_text.count(marker) != 1:
            repeated.append(marker)
    check(not repeated, "no duplicated inner/outer marker",
          "keep each marker line exactly once: " + ", ".join(sorted(set(repeated))))

    rule_content = block_bytes(reg_bytes, RULE_BEGIN, RULE_END)
    check(rule_content == RULE.read_bytes(),
          "rule block byte-identical to template B.2",
          "copy adapters/maestro-agent-lookup.rule.md in full into the marked block")
    check(CLI in reg_text and reg_text.count(CLI) == 1,
          "single A.2 CLI with a relative path",
          "use a single reference to 'uvx python <install-dir>/agent-lookup.py --name <agent>'")

    honesty = ("hook-capable" in reg_text and "evidenced registration" in reg_text.lower()
               and "proven pre-tool" in reg_text.lower()
               and "parity" in reg_text.lower()
               and "PreToolUse" in reg_text and "tool.execute.before" in reg_text)
    check(honesty, "hook-capable mode through evidenced registration, no pre-tool and no parity",
          "declare evidenced registration, absence of a proven pre-tool and "
          "no parity with PreToolUse/tool.execute.before")
    check("no delegation" in reg_text and "by RULE" in reg_text
          and "declared interception point" in reg_text,
          "fail-closed by RULE at the declared interception point",
          "document: lookup failure = no delegation, by RULE, at the declared point")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "no duplicated block of names, slugs, descriptions, tools or index",
          "remove any agent list, description or index field from the template")
    # hooks/antigravity/ holds the artifacts hook code; the registration (block/target) lives only here.
    check(not any((ROOT / "hooks" / "antigravity" / name).exists() for name in ("registration.block", "target")),
          "no manual staging in hooks/antigravity",
          "use only adapters/antigravity/ as the adapter root")
    check(not bad_pointers(reg_text), "no divergent CLI/index pointers in the target template",
          "remove invalid pointers: " + ", ".join(bad_pointers(reg_text)))

    readme = (README).read_text(encoding="utf-8")
    check("hook-capable" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README with mode, target and CLI", "document mode, target and CLI in the adapter README")
    check("proven pre-tool hook" in readme.lower() and "parity" in readme.lower(),
          "README with explicit hook limits",
          "document the absence of a proven pre-tool and no parity in the README")
    check(not bad_pointers(readme),
          "README without divergent CLI/index pointers",
          "cite only scripts/agent-lookup.py as the CLI; remove other script paths")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "user-scope target with ~/.gemini/... expected",
          f"write exactly one line: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "declarative table and tools.json are valid JSON",
              f"fix the invalid JSON: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "antigravity"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "hook-capable"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "user",
              "entry antigravity consistent in the declarative table",
              "adjust mode/target/scope of the antigravity entry without changing other entries")
        check(isinstance(entry, dict) and "evidenced registration" in entry.get("verification", "").lower()
              and "no parity" in entry.get("verification", "").lower(),
              "table verification records the hook limits",
              "describe evidenced registration, no proven pre-tool and no parity")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"table with the {len(canonical)} canonical ids",
              "restore the table entries from the ids in tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: Antigravity adapter hook-capable (evidenced registration) consistent; no write performed.")
