#!/usr/bin/env -S uvx python
"""Regression: convention_installed() must compare bytes safely.

The gate reads audited files with Path.read_bytes(), so a str marker cannot be
used directly against the content. In a real HOME where (tool, "user") is not
in INSTALLED_SCOPES and the convention file exists with a surviving marker but
no valid block, the old comparison raised TypeError. These cases execute the
function exactly as written in check-agent-lookup.sh, with INSTALLED_SCOPES
empty, and check that installed evidence is still reported without weakening
the negative cases. Nothing writes outside a temporary directory.

Run:
    uvx python tests/test_convention_installed_bytes.py
"""
from __future__ import annotations

import ast
import re
import tempfile
from pathlib import Path

CHECKER = Path(__file__).resolve().parents[1] / "scripts" / "check-agent-lookup.sh"
HEREDOC_HEAD = "uvx python - \"$ROOT\" \"$HOME_DIR\" \"$WORK\" <<'PY'\n"
FUNCTIONS = ("label", "fail", "read", "exact_lines", "has_rule_block", "convention_installed")


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)
    print(f"  ok   {message}")


def unexpected_fail(message: str) -> None:
    raise AssertionError(f"gate fail() called: {message}")


def load_gate_functions() -> tuple[dict, str, str]:
    text = CHECKER.read_text(encoding="utf-8")
    begin_match = re.search(r'^RULE_BEGIN = "([^"]+)"$', text, re.M)
    end_match = re.search(r'^RULE_END = "([^"]+)"$', text, re.M)
    expect(begin_match is not None and end_match is not None,
           "rule markers found in the gate source")

    heredoc_start = text.index(HEREDOC_HEAD) + len(HEREDOC_HEAD)
    heredoc_end = text.index("\nPY\n", heredoc_start)
    tree = ast.parse(text[heredoc_start:heredoc_end], filename=str(CHECKER))
    nodes = [
        node for node in tree.body
        if isinstance(node, ast.FunctionDef) and node.name in FUNCTIONS
    ]
    found = {node.name for node in nodes}
    expect(found == set(FUNCTIONS),
           f"all gate helpers extracted: {sorted(found)}")

    namespace = {
        "Path": Path,
        "ROOT": Path("/nonexistent-root"),
        "HOME_DIR": Path("/nonexistent-home"),
        "INSTALLED_SCOPES": frozenset(),
        "RULE_BEGIN": begin_match.group(1),
        "RULE_END": end_match.group(1),
        "fail": unexpected_fail,
    }
    module = ast.Module(body=nodes, type_ignores=[])
    exec(compile(module, str(CHECKER), "exec"), namespace)
    return namespace, begin_match.group(1), end_match.group(1)


def call_with_file(fn, content: bytes | None) -> bool:
    with tempfile.TemporaryDirectory(prefix="neogo-convention-") as tmp:
        path = Path(tmp) / "AGENTS.md"
        if content is not None:
            path.write_bytes(content)
        return fn("opencode", path)


def main() -> None:
    namespace, rule_begin, rule_end = load_gate_functions()
    installed = namespace["convention_installed"]
    expect(namespace["INSTALLED_SCOPES"] == frozenset(),
           "no installed scopes: no short-circuit can hide the comparison")

    valid = (f"{rule_begin}\nregra byte a byte\n{rule_end}\n").encode("utf-8")
    expect(call_with_file(installed, valid) is True,
           "existing convention with valid block is installed")

    divergent = (f"{rule_begin}\nbloco divergente sem END\n").encode("utf-8")
    expect(call_with_file(installed, divergent) is True,
           "surviving marker with no valid block is installed evidence")

    noisy = b"\xff\xfe\n" + divergent
    expect(call_with_file(installed, noisy) is True,
           "undecodable bytes do not hide a surviving marker")

    expect(call_with_file(installed, b"# sem marcador de regra\n") is False,
           "file without the marker is not installed")
    expect(call_with_file(installed, None) is False,
           "missing file is not installed")

    namespace["INSTALLED_SCOPES"] = {("opencode", "user")}
    expect(call_with_file(installed, b"# sem marcador de regra\n") is True,
           "declared (tool, user) scope still short-circuits to installed")

    print("convention_installed bytes regression PASSED")


if __name__ == "__main__":
    main()
