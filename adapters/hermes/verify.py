#!/usr/bin/env -S uvx python
"""Local, read-only verification of the Hermes adapter.

Usage: ulimit -v 2097152; uvx python adapters/hermes/verify.py
Output: OK per check; ERROR with a fix and exit 3 on drift.
No write is performed: this verifier only reads the repo (never HOME).
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "hermes"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"

# Assembled in pieces: the verifier will not contain literal gate markers.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "hermes-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "hermes-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
WRONG_CLI = "install-maestro-" + "lookup" + chr(46) + "sh"
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "~/.hermes/config.yaml"
# The installation does not cite the repository: the evidence lives only in the adapter README.
EVIDENCE: tuple[str, ...] = ()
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


def marker_counts(path: Path) -> dict[str, int]:
    text = path.read_text(encoding="utf-8", errors="replace")
    return {name: text.count(name)
            for name in (OUT_BEGIN, OUT_END, RULE_BEGIN, RULE_END,
                         NAMES_BEGIN)}


def bad_pointers(text: str) -> list[str]:
    found: list[str] = []
    for token in sorted(set(re.findall(
            r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
        low = token.lower()
        if low.endswith((".py", ".sh")):
            allowed = (low.endswith("agent-lookup.py")
                       or low.endswith("/scripts/agent-lookup.py")
                       or low == "adapters/hermes/verify.py")
        elif low.endswith((".json", ".jsonl")) and (
                "agent" in low or "index" in low or "catalog" in low):
            allowed = (low == "agents/" + INDEX_TOKEN
                       or low.endswith("/agents/" + INDEX_TOKEN))
        else:
            continue
        if not allowed:
            found.append(token)
    return found


ARTIFACTS = (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             README, HERE / "config.yaml.example")
for path in ARTIFACTS:
    check(path.is_file(), f"artifact present: {path.relative_to(ROOT)}",
          f"create {path.relative_to(ROOT)} before validating")

if not errors:
    raw_lines = (HERE / "registration.block").read_text(encoding="utf-8").splitlines(keepends=True)
    # The target is YAML: every line of the block is a YAML comment ("# " + text, "#" if empty).
    check(all(line.startswith("#") for line in raw_lines),
          "registration.block with YAML comments only (config.yaml stays valid)",
          "start every line with '# ' (empty line: '#')")
    reg_text = "".join(line[2:] if line.startswith("# ") else line[1:] for line in raw_lines)
    reg_bytes = reg_text.encode("utf-8")
    lines = reg_text.splitlines()
    counts = marker_counts(HERE / "registration.block")

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block with the exact outer pair on the first/last line",
          "use exactly one BEGIN/END pair for Hermes on the outermost lines, in the correct order")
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

    check("hook-capable" in reg_text and "EVIDENCED REGISTRATION" in reg_text
          and all(item in reg_text for item in EVIDENCE)
          and "neogoagents-router" in reg_text and "lazy router" in reg_text,
          "hook-capable mode through evidenced registration of the lazy router",
          "declare hook-capable through EVIDENCED REGISTRATION citing both pieces of evidence and the router")
    check("there is NO proven parity" in reg_text
          and "lazy router is not pre-tool" in reg_text
          and "PreToolUse" in reg_text and "tool.execute.before" in reg_text,
          "no proven parity and the lazy router is not pre-tool",
          "document explicitly that the lazy router is not pre-tool and that there is no parity")
    check("no delegation" in reg_text and "by RULE, not by hook" in reg_text
          and "no deterministic enforcement" in reg_text,
          "fail-closed by rule at the declared point, without deterministic enforcement",
          "document: absence/failure of the lookup = no delegation by RULE, not by hook")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "no duplicated block of names, slugs, descriptions, tools or index",
          "remove any agent list, description or index field from the template")
    check(not bad_pointers(reg_text), "no divergent CLI/index pointers in the target template",
          "remove invalid pointers: " + ", ".join(bad_pointers(reg_text)))

    example = (HERE / "config.yaml.example").read_text(encoding="utf-8")
    example_markers = marker_counts(HERE / "config.yaml.example")
    rule_bullets = [line for line in RULE.read_text(encoding="utf-8").splitlines()
                    if line.startswith("- ")]
    check(not any(example_markers.values())
          and not any(bullet in example for bullet in rule_bullets),
          "config.yaml.example without a second copy of markers or the rule",
          "remove markers and the rule body from the example; keep only the contract in registration.block")
    check("plugins:" in example and "neogoagents-router" in example
          and "preserved byte for byte" not in example
          and CLI not in example and not bad_pointers(example),
          "illustrative YAML example with no divergent CLI/pointer",
          "use only a config.yaml example with plugins.enabled and the router, without a duplicated CLI")

    # hooks/hermes holds the artifacts plugin code and tests; only a second registration root is wrong.
    check(not any((ROOT / "hooks" / "hermes" / name).exists() for name in ("registration.block", "target")),
          "no external registration in hooks/hermes",
          "use only adapters/hermes/ as the adapter root")
    for path in sorted(p for p in HERE.rglob("*") if p.is_file()
                       and p.name != "registration.block"):
        own = marker_counts(path)
        check(not any(own.values()),
              f"no copy of markers in {path.relative_to(ROOT)}",
              "remove duplicated BEGIN/END markers outside registration.block")
        text = path.read_text(encoding="utf-8", errors="replace")
        check(not any(bullet in text for bullet in rule_bullets),
              f"no copy of the rule body in {path.relative_to(ROOT)}",
              "remove the second copy of the rule body; keep only the marked block")

    readme = (README).read_text(encoding="utf-8")
    check(readme.splitlines()[0].lower().startswith("# adapter hermes"),
          "README labelled as adapter Hermes", "use the adapter title on the first line")
    check("hook-capable" in readme and "instruction" not in readme.lower()
          and CLI in readme and EXPECTED_TARGET in readme
          and all(item in readme for item in EVIDENCE),
          "README with mode, target, CLI and evidence",
          "document mode, target, CLI and both pieces of evidence in the adapter README")
    check("lazy router is not a pre-tool hook" in readme
          and "There is NO proven parity" in readme
          and "PreToolUse" in readme and "tool.execute.before" in readme
          and "by RULE, not by hook" in readme,
          "README with registration limits and fail-closed by rule",
          "document that the lazy router is not pre-tool, no parity and blocking by RULE")
    check("adapter hermes via adapters/hermes" in readme
          and "config.yaml.example" in readme,
          "README with the gate contract and declared example",
          "document the target/registration.block contract and the config.yaml.example example")
    check(WRONG_CLI not in readme and not bad_pointers(readme),
          "README without a pointer to a divergent installer/CLI",
          "cite only scripts/agent-lookup.py as the CLI; remove other script paths")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "user-scope target with ~/.hermes expected",
          f"write exactly one line: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "declarative table and tools.json are valid JSON",
              f"fix the invalid JSON: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "hermes"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "hook-capable"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "user",
              "entry hermes consistent in the declarative table",
              "adjust mode/target/scope of the hermes entry without changing other entries")
        check(isinstance(entry, dict)
              and "evidenced registration" in entry.get("verification", "").lower()
              and "lazy router" in entry.get("verification", "").lower()
              and "no parity" in entry.get("verification", "").lower(),
              "table verification records class (a) with no parity",
              "describe evidenced registration of the lazy router and the absence of parity")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"table with the {len(canonical)} canonical ids",
              "restore the table entries from the ids in tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: Hermes adapter hook-capable through registration/lazy router; no parity; no write.")
