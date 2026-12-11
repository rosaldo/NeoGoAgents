#!/usr/bin/env -S uvx python
"""T6 — regression tests for the (tool, scope) write-isolation gate.

Runs scripts/check-agent-lookup.sh against an isolated copy of the checkout:
  1. untouched installer  -> gate PASSes and reports a zero diff outside the pair;
  2. sync mutated to write every adapter -> gate FAILs with an explicit
     zero-diff-outside-(tool, scope) failure for the affected pairs;
  3. sync mutated to change the rule bytes -> gate FAILs on byte identity.

Nothing touches the real HOME or the real checkout. Python is only executed
through uvx; no network, server, or background process is used.

Run:
    uvx python tests/test_t6_scope_diff.py
"""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

NG = Path(__file__).resolve().parents[1]
SCOPE_SELECT = 'tool_items = [item for item in discovered if item["entry"]["id"] == TOOL]'
FUSION_CALL = '  maestro_sync "$tool" "$scope" 1'
RULE_BLOCK = (
    'rule_block = RULE_BEGIN + "\\n" + decode(rule_bytes, str(RULE)) '
    '+ RULE_END + "\\n"'
)


def expect(condition: bool, message: str) -> None:
    if not condition:
        raise AssertionError(message)
    print(f"  ok   {message}")


def run_gate(repo: Path, scratch: Path) -> subprocess.CompletedProcess[str]:
    home = scratch / "view"
    home.mkdir(exist_ok=True)
    env = dict(os.environ)
    env.update(
        HOME=str(home),
        NEOGO_CHECK_HOME=str(home),
        TMPDIR=str(scratch),
        GOCACHE=str(scratch / "go-cache"),
        GOMODCACHE=str(scratch / "go-mod"),
        GOTMPDIR=str(scratch),
        UV_OFFLINE="1",
    )
    return subprocess.run(
        [str(repo / "scripts" / "check-agent-lookup.sh")],
        cwd=str(repo), env=env, text=True, capture_output=True,
        timeout=600, check=False,
    )


def copy_checkout(src: Path, dst: Path) -> None:
    """Copy only the files git tracks: ignored outputs (adapters/*, caches) are
    not part of the checkout, and without .git the gate would scan them."""
    listed = subprocess.run(["git", "-C", str(src), "ls-files", "-z"],
                            capture_output=True, check=True).stdout.split(b"\0")
    for rel in filter(None, listed):
        source = src / rel.decode()
        if not source.exists() and not source.is_symlink():
            continue  # deleted in the working tree
        target = dst / rel.decode()
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target, follow_symlinks=False)


def mutate_once(path: Path, old: str, new: str) -> None:
    text = path.read_text(encoding="utf-8")
    count = text.count(old)
    if count != 1:
        raise AssertionError(f"expected one occurrence of installer snippet, got {count}")
    path.write_text(text.replace(old, new), encoding="utf-8")


def main() -> None:
    scratch = Path(tempfile.mkdtemp(prefix="neogo-t6-"))
    try:
        repo = scratch / "repo"
        copy_checkout(NG, repo)
        installer = repo / "scripts" / "install.sh"
        original = installer.read_bytes()

        baseline = run_gate(repo, scratch)
        expect(baseline.returncode == 0, "unmodified installer passes the gate")
        expect("zero diff outside the pair" in baseline.stdout,
               "correct case reports diff zero outside each pair")

        # Defect shape: one pair installs/syncs every adapter, as the old global
        # sync did. Canaries in all other declared targets must expose the leak.
        mutate_once(installer, SCOPE_SELECT, "tool_items = discovered")
        leak = run_gate(repo, scratch)
        expect(leak.returncode == 1, "global adapter sync fails the gate")
        expect("ZERO diff outside (opencode, user)" in leak.stdout,
               "out-of-scope write is attributed to the (tool, scope) pair")
        expect("home/.claude/settings.json" in leak.stdout,
               "a foreign tool target is listed as out-of-scope")
        installer.write_bytes(original)

        # Byte identity: changing the synchronized rule bytes must fail, even
        # though markers and structure remain valid.
        mutate_once(
            installer, RULE_BLOCK,
            'rule_block = RULE_BEGIN + "\\n" + decode(rule_bytes, str(RULE)) '
            '+ "drift\\n" + RULE_END + "\\n"',
        )
        drift = run_gate(repo, scratch)
        expect(drift.returncode == 1, "byte-drifting rule fails the gate")
        expect("rule block is not byte-for-byte identical to the template" in drift.stdout,
               "byte comparison is exercised, not silently skipped")
        installer.write_bytes(original)

        # Fail-closed: if install_tool() stops calling the sync with the pair,
        # the gate must fail instead of reporting a false PASS.
        mutate_once(installer, FUSION_CALL, '  : # sync removed')
        closed = run_gate(repo, scratch)
        expect(closed.returncode == 1, "missing fusion call fails closed")
        expect("install_tool() does not call maestro_sync" in closed.stdout,
               "fail-closed reason is explicit")

        print("T6 PASSED")
    finally:
        shutil.rmtree(scratch, ignore_errors=True)


if __name__ == "__main__":
    main()
