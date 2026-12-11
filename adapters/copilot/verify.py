#!/usr/bin/env -S uvx python
"""Local, read-only verification of the Copilot adapter (instruction-driven).

Usage: uvx python adapters/copilot/verify.py
Output: OK per check; ERROR with a fix and exit code 1 on drift.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "copilot"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"

# Assembled in pieces: the verifier must not contain literal markers.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "copilot-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "copilot-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "repo:.github/agents/maestro-lookup.md"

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
          "use exactly one BEGIN/END pair for Copilot on the outermost lines")
    check(reg_text.count(OUT_BEGIN) == 1 and reg_text.count(OUT_END) == 1,
          "outer markers unique", "remove repeated or partial markers")
    check(reg_bytes.endswith(b"\n"), "registration.block ends with a newline",
          "add the final newline")
    rule_content = block_bytes(reg_bytes, RULE_BEGIN, RULE_END)
    check(rule_content == RULE.read_bytes(),
          "rule block byte-identical to template B.2",
          "copy adapters/maestro-agent-lookup.rule.md in full into the marked block")
    check(CLI in reg_text and reg_text.count(CLI) == 1,
          "single A.2 CLI with a relative path",
          "use a single reference to 'uvx python <install-dir>/agent-lookup.py --name <agent>'")
    check("instruction-driven" in reg_text,
          "instruction-driven mode declared in the target template",
          "declare the mode explicitly in the registration.block content")
    check("by RULE, not by hook" in reg_text and "enforcement parity" in reg_text,
          "fail-closed by rule and no parity claimed",
          "document that a missing lookup blocks by RULE, not by hook, with no parity")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text,
          "no duplicated block of names, slugs, descriptions or tools",
          "remove any agent list, description or index field from the template")

    readme = (README).read_text(encoding="utf-8")
    check("instruction-driven" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README with mode, target and CLI", "document mode, target and CLI in the adapter README")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "target with the expected repo: prefix",
          f"write exactly one line: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "declarative table and tools.json are valid JSON",
              f"fix the invalid JSON: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "copilot"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "instruction-driven"
              and entry.get("target") == EXPECTED_TARGET
              and entry.get("scope") == "repo",
              "entry copilot consistent in the declarative table",
              "adjust mode/target/scope of the copilot entry without changing other entries")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"table with the {len(canonical)} canonical ids",
              "restore the table entries from the ids in tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("PASS: Copilot adapter instruction-driven consistent; no write performed.")
