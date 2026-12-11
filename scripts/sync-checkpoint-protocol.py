#!/usr/bin/env -S uvx python
"""Copy the checkpoint protocol block from docs/checkpoint-protocol.md into the planner agents.

Run: uvx python scripts/sync-checkpoint-protocol.py [--check]

Stdlib only, offline. The single source is the marked block in
docs/checkpoint-protocol.md. Each agent in TARGETS (the agents that write plans or
task lists) must hold exactly one marked block; this script replaces its content
and nothing else. It also writes the planners' display names (from their `name:`
frontmatter) into the marked list in the Maestro reference, so the Maestro never
keeps a second, hand-written list. Every file is validated before any is written.
--check writes nothing and exits 3 on drift.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = "docs/checkpoint-protocol.md"
MAESTRO_REFERENCE = "agents/specialized/agents-orchestrator.reference.md"
BLOCK = ("<!-- BEGIN neogo-checkpoint-protocol -->", "<!-- END neogo-checkpoint-protocol -->")
NAMES = ("<!-- BEGIN neogo-checkpoint-planners -->", "<!-- END neogo-checkpoint-planners -->")

# Agents whose deliverable is a plan, work breakdown or task list that other agents execute.
TARGETS = (
    "agents/project-management/project-manager-senior.md",
    "agents/project-management/project-management-project-shepherd.md",
    "agents/product/product-manager.md",
    "agents/product/product-sprint-prioritizer.md",
    "agents/specialized/specialized-master-plan-architect.md",
    "agents/engineering/engineering-multi-agent-systems-architect.md",
)

EXIT_STRUCTURE = 2
EXIT_DRIFT = 3


class SyncError(Exception):
    """Actionable failure: what happened and what to do next."""


def split_marked(text: str, markers: tuple[str, str], label: str) -> tuple[str, str, str]:
    """Return (before, body, after) for the single marked region in text."""
    begin, end = markers
    if text.count(begin) != 1 or text.count(end) != 1:
        raise SyncError(f"{label}: needs exactly one {begin} and one {end} marker")
    head, rest = text.split(begin, 1)
    body, tail = rest.split(end, 1)
    return head, body, tail


def replace_marked(text: str, markers: tuple[str, str], body: str, label: str) -> str:
    head, _, tail = split_marked(text, markers, label)
    return head + markers[0] + body + markers[1] + tail


def agent_name(text: str, label: str) -> str:
    """Frontmatter `name:` value, outer quotes removed."""
    lines = text.split("\n")
    if not lines or lines[0] != "---":
        raise SyncError(f"{label}: missing frontmatter")
    for line in lines[1:]:
        if line == "---":
            break
        if line.startswith("name:"):
            return line[len("name:"):].strip().strip("'\"")
    raise SyncError(f"{label}: frontmatter has no name")


def read(rel: str) -> str:
    path = ROOT / rel
    if not path.is_file():
        raise SyncError(f"{rel}: file not found; update TARGETS or MAESTRO_REFERENCE")
    return path.read_text(encoding="utf-8")


def planned_writes() -> dict[str, tuple[str, str]]:
    """Validate every file and return {rel: (current, desired)}; writes nothing."""
    _, canonical, _ = split_marked(read(SOURCE), BLOCK, SOURCE)
    plan: dict[str, tuple[str, str]] = {}
    names = []
    for rel in TARGETS:
        text = read(rel)
        names.append(agent_name(text, rel))
        plan[rel] = (text, replace_marked(text, BLOCK, canonical, rel))
    ref = read(MAESTRO_REFERENCE)
    plan[MAESTRO_REFERENCE] = (ref, replace_marked(ref, NAMES, ", ".join(names), MAESTRO_REFERENCE))
    return plan


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--check", action="store_true", help="report drift, write nothing")
    args = parser.parse_args()

    try:
        plan = planned_writes()
    except SyncError as exc:
        print(f"ERROR {exc}", file=sys.stderr)
        return EXIT_STRUCTURE

    drift = [rel for rel, (current, desired) in plan.items() if current != desired]
    if args.check:
        for rel in drift:
            print(f"DRIFT {rel}: run uvx python scripts/sync-checkpoint-protocol.py")
        if drift:
            return EXIT_DRIFT
        print(f"checkpoint protocol in sync: {len(plan)} files")
        return 0
    for rel in drift:
        (ROOT / rel).write_text(plan[rel][1], encoding="utf-8")
    print(f"checkpoint protocol: {len(drift)} of {len(plan)} files updated")
    return 0


if __name__ == "__main__":
    sys.exit(main())
