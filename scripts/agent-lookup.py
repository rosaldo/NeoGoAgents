#!/usr/bin/env -S uvx python
"""Deterministic, offline lookup over the agent index.

Run (stdlib only, no network, no writes):
    uvx python agent-lookup.py --name <slug|name>
    uvx python agent-lookup.py --query "<text>"

The index is resolved relative to this script, never to the current directory.
The installer rewrites the INDEX specifier below to the copy installed next to
this script, so an installed copy never looks anywhere else.
Nothing is inferred: only data present in the index is returned. An unknown
--name is a hard error (exit 2), never a suggestion.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

INDEX = (Path(__file__).resolve().parent / "../agents/agents.index.json").resolve()
AGENT_FIELDS = (
    "slug",
    "name",
    "division",
    "description",
    "source_path",
    "tools_declared",
    "tools_status",
)
# The installed copy ships the index without source_path (nothing installed reads it).
INSTALLED_FIELDS = tuple(field for field in AGENT_FIELDS if field != "source_path")
TOP_FIELDS = ("schema_version", "divisions", "agents")
TOKEN_RE = re.compile(r"[a-z0-9-]+")
MAX_RESULTS = 5


class LookupError(Exception):
    """Input/index problem: exit 2 with an explicit stderr message."""


def parse_args(argv: list[str]) -> tuple[str, str]:
    """Accept exactly one of --name/--query with one non-empty value each."""
    found: dict[str, str] = {}
    index = 0
    while index < len(argv):
        arg = argv[index]
        if arg in ("--name", "--query"):
            if arg in found:
                raise LookupError(f"option {arg} repeated; use exactly one option")
            if index + 1 >= len(argv):
                raise LookupError(f"option {arg} has no value; provide <{arg[2:]}>")
            value = argv[index + 1]
            index += 2
        elif arg.startswith("--name=") or arg.startswith("--query="):
            option, value = arg.split("=", 1)
            if option in found:
                raise LookupError(f"option {option} repeated; use exactly one option")
            index += 1
        else:
            raise LookupError(
                f"invalid argument '{arg}'; use --name <slug|name> or --query \"<text>\""
            )
        if not value.strip():
            raise LookupError(f"empty value for {option if '=' in arg else arg}")
        found[arg.split("=")[0] if "=" in arg else arg] = value
    if len(found) != 1:
        raise LookupError(
            "provide exactly one option: --name <slug|name> or --query \"<text>\""
        )
    mode, value = next(iter(found.items()))
    return mode[2:], value.strip()


def load_index() -> list[dict]:
    """Read and validate the index; any deviation fails closed with exit 2."""
    try:
        raw = INDEX.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise LookupError(f"unreadable index at {INDEX}: {exc}") from exc
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise LookupError(
            f"index with invalid JSON at {INDEX} (line {exc.lineno}): {exc.msg}"
        ) from exc
    if not isinstance(data, dict) or tuple(data) != TOP_FIELDS:
        raise LookupError(
            f"incompatible index at {INDEX}: expected keys {', '.join(TOP_FIELDS)}"
        )
    if type(data["schema_version"]) is not int or data["schema_version"] != 1:
        raise LookupError(
            f"incompatible index at {INDEX}: schema_version="
            f"{data['schema_version']!r}, expected 1"
        )
    if not isinstance(data["divisions"], list) or not all(
        isinstance(item, str) for item in data["divisions"]
    ):
        raise LookupError(f"incompatible index at {INDEX}: invalid 'divisions'")
    agents = data["agents"]
    if not isinstance(agents, list):
        raise LookupError(f"incompatible index at {INDEX}: 'agents' is not a list")
    for position, agent in enumerate(agents):
        if not isinstance(agent, dict) or tuple(agent) not in (AGENT_FIELDS, INSTALLED_FIELDS):
            raise LookupError(
                f"incompatible index at {INDEX}: agent {position} does not have "
                f"the expected fields ({', '.join(AGENT_FIELDS)})"
            )
        for field in ("slug", "name", "division", "description", "tools_status"):
            if not isinstance(agent[field], str):
                raise LookupError(
                    f"incompatible index at {INDEX}: agent {position}, field '{field}'"
                )
        if not isinstance(agent["tools_declared"], list) or not all(
            isinstance(tool, str) for tool in agent["tools_declared"]
        ):
            raise LookupError(
                f"incompatible index at {INDEX}: agent {position}, 'tools_declared'"
            )
    return agents


def tokens(text: str) -> set[str]:
    return set(TOKEN_RE.findall(text.casefold()))


def lookup_name(agents: list[dict], name: str) -> list[dict]:
    """Exact slug OR frontmatter name (only case and outer spaces normalized)."""
    wanted = name.casefold().strip()
    found = [
        agent for agent in agents
        if wanted in (agent["slug"].casefold().strip(), agent["name"].casefold().strip())
    ]
    if len(found) > 1:
        raise LookupError(
            f"ambiguous name '{name}': {len(found)} agents in {INDEX}; "
            "fix the index so that slug/name are unique"
        )
    if not found:
        raise LookupError(
            f"unknown agent '{name}': no exact slug or name in {INDEX}; "
            "no suggestion will be given"
        )
    return found


def lookup_query(agents: list[dict], query: str) -> list[dict]:
    wanted = query.casefold().strip()
    query_tokens = tokens(wanted)
    ranked = []
    for agent in agents:
        exact = wanted in (agent["slug"].casefold().strip(), agent["name"].casefold().strip())
        haystack = tokens(agent["slug"] + " " + agent["division"] + " " + agent["description"])
        overlap = len(query_tokens.intersection(haystack))
        if not exact and overlap == 0:
            continue  # no evidence in the index: never invent a match
        # slug is unique in the index: full tie-break without source_path.
        ranked.append((not exact, -overlap, agent["slug"], agent))
    ranked.sort(key=lambda row: row[:3])
    return [row[3] for row in ranked[:MAX_RESULTS]]


def main(argv: list[str]) -> int:
    try:
        mode, value = parse_args(argv)
        agents = load_index()
        matches = lookup_name(agents, value) if mode == "name" else lookup_query(agents, value)
        output = json.dumps(
            {"mode": mode, "matches": matches},
            ensure_ascii=False,
            separators=(",", ":"),
        )
    except LookupError as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # unexpected internal failure: fail closed, exit 1
        print(f"unexpected internal error: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    sys.stdout.write(output + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
