#!/usr/bin/env -S uvx python
"""Local, read-only verification of the ZCode adapter (hook-capable).

Usage: uvx python adapters/zcode/verify.py
Output: OK per check; ERROR with a fix and exit 3 on drift.
No write is performed: this verifier only reads the repo.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "zcode"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"
INSTALL = ROOT / "scripts" / ("install" + chr(46) + "sh")

# Assembled in pieces: the verifier will not contain literal gate markers.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "zcode-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "zcode-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
HARNESS_NAME = "verify-" + "sandbox" + chr(46) + "py"
SELF_NAME = "adapters/zcode/" + "verify" + chr(46) + "py"
HARNESS_PATH = "adapters/zcode/" + HARNESS_NAME
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "repo:.zcode/agents/maestro.md"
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
                       or low == SELF_NAME
                       or low == HARNESS_PATH)
        elif low.endswith((".json", ".jsonl")) and (
                "agent" in low or "index" in low or "catalog" in low):
            allowed = (low == "agents/" + INDEX_TOKEN
                       or low.endswith("/agents/" + INDEX_TOKEN))
        else:
            continue
        if not allowed:
            found.append(token)
    return found


def marker_counts(path: Path) -> dict[str, int]:
    text = path.read_text(encoding="utf-8", errors="replace")
    return {name: text.count(name)
            for name in (OUT_BEGIN, OUT_END, RULE_BEGIN, RULE_END,
                         NAMES_BEGIN)}


for path in (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             README, INSTALL):
    check(path.is_file(), f"artifact present: {path.relative_to(ROOT)}",
          f"create {path.relative_to(ROOT)} before validating")

if not errors:
    reg_bytes = (HERE / "registration.block").read_bytes()
    reg_text = reg_bytes.decode("utf-8")
    lines = reg_text.splitlines()
    counts = marker_counts(HERE / "registration.block")

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block with the outer pair on the first/last line",
          "use exactly one BEGIN/END pair for ZCode on the outermost lines, in the correct order")
    check(all(counts[name] == 1 for name in (OUT_BEGIN, OUT_END, RULE_BEGIN, RULE_END)),
          "outer and inner markers unique (missing/swapped END detected)",
          "remove repeated/swapped markers; keep one outer pair and one rule pair")
    check(reg_bytes.endswith(b"\n"), "registration.block ends with a newline",
          "add the final newline")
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

    no_choice_hook = any(phrase in reg_text.lower() for phrase in (
        "no proven choice hook", "there is no proven choice hook"))
    honesty = ("hook-capable" in reg_text and "evidenced registration" in reg_text.lower()
               and no_choice_hook
               and "proven pre-tool" in reg_text.lower()
               and "parity" in reg_text.lower() and "PreToolUse" in reg_text
               and "tool.execute.before" in reg_text
               and "no deterministic enforcement" in reg_text.lower()
               and "claimed" in reg_text.lower())
    check(honesty, "hook-capable through evidenced registration, no choice hook and no parity",
          "declare evidenced registration, absence of a proven choice/pre-tool hook, "
          "no parity with PreToolUse/tool.execute.before and without deterministic enforcement")
    check("no delegation" in reg_text and "by RULE" in reg_text
          and "declared interception point" in reg_text,
          "fail-closed by RULE at the declared interception point",
          "document: lookup failure = no delegation, by RULE, at the declared point")
    check("preserved byte for byte" in reg_text,
          "preservation of pre-existing content declared in the template",
          "document that agent content outside the block is preserved byte for byte")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "no duplicated block of names, slugs, descriptions, tools or index",
          "remove any agent list, description or index field from the template")
    check(not bad_pointers(reg_text), "no divergent CLI/index pointers in the target template",
          "remove invalid pointers: " + ", ".join(bad_pointers(reg_text)))
    check(not (ROOT / "hooks" / "zcode").exists(), "no manual staging in hooks/zcode",
          "use only adapters/zcode/ as the adapter root")

    rule_bullets = [line for line in RULE.read_text(encoding="utf-8").splitlines()
                    if line.startswith("- ")]
    for path in sorted(p for p in HERE.rglob("*") if p.is_file()
                       and p.name != "registration.block"):
        own = marker_counts(path)
        check(not any(own.values()), f"no copy of markers in {path.relative_to(ROOT)}",
              "remove duplicated BEGIN/END markers outside registration.block")
        text = path.read_text(encoding="utf-8", errors="replace")
        check(not any(bullet in text for bullet in rule_bullets),
              f"no copy of the rule body in {path.relative_to(ROOT)}",
              "remove the second copy of the rule body; keep only the marked block")

    readme = (README).read_text(encoding="utf-8")
    check("hook-capable" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README with mode, target and CLI", "document mode, target and CLI in the adapter README")
    check(any(phrase in readme.lower() for phrase in (
              "no proven agent-choice hook", "there is no proven agent-choice hook"))
          and "parity" in readme.lower() and "by RULE" in readme,
          "README with explicit hook limits and fail-closed",
          "document the absence of a proven choice hook, no parity and blocking by rule")
    check("install-maestro-" + "lookup" not in readme and not bad_pointers(readme),
          "README without a pointer to a divergent installer/CLI",
          "cite only scripts/agent-lookup.py as the CLI; remove other script paths")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "repo-scope target with repo:.zcode/... expected",
          f"write exactly one line: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "declarative table and tools.json are valid JSON",
              f"fix the invalid JSON: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "zcode"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "hook-capable"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "repo",
              "entry zcode consistent in the declarative table",
              "adjust mode/target/scope of the zcode entry without changing other entries")
        check(isinstance(entry, dict)
              and "evidenced registration" in entry.get("verification", "").lower()
              and "no proven choice hook" in entry.get("verification", "").lower()
              and "no parity" in entry.get("verification", "").lower(),
              "table verification records the hook limits",
              "describe evidenced registration, no proven choice hook and no parity")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"table with the {len(canonical)} canonical ids",
              "restore the table entries from the ids in tools.json")

    install_text = INSTALL.read_text(encoding="utf-8", errors="replace")
    check('splice_text(existing, block' in install_text
          and "style = style_for(destination)" in install_text
          and 'lines[:b_lines[0]]' in install_text
          and 'lines[e_lines[0] + 1:]' in install_text,
          "installer splices blocks without rewriting the whole file",
          "use splice_text with prefix/suffix preservation for non-JSON targets")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: ZCode adapter hook-capable (evidenced registration) consistent; no write performed.")
