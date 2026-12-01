#!/usr/bin/env -S uvx python
"""Deterministic, offline lookup over the agent index.

Run (stdlib only, no network, no writes):
    uvx python agent-lookup.py --name <slug|name>
    uvx python agent-lookup.py --query "<texto>"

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

INDEX = (Path(__file__).resolve().parent / "../catalog/agents.index.json").resolve()
AGENT_FIELDS = (
    "slug",
    "name",
    "division",
    "description",
    "source_path",
    "tools_declared",
    "tools_status",
)
# A copia instalada leva o indice sem source_path (nada instalado o consome).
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
                raise LookupError(f"opcao {arg} repetida; use exatamente uma opcao")
            if index + 1 >= len(argv):
                raise LookupError(f"opcao {arg} sem valor; forneça <{arg[2:]}>")
            value = argv[index + 1]
            index += 2
        elif arg.startswith("--name=") or arg.startswith("--query="):
            option, value = arg.split("=", 1)
            if option in found:
                raise LookupError(f"opcao {option} repetida; use exatamente uma opcao")
            index += 1
        else:
            raise LookupError(
                f"argumento invalido '{arg}'; use --name <slug|name> ou --query \"<texto>\""
            )
        if not value.strip():
            raise LookupError(f"valor vazio para {option if '=' in arg else arg}")
        found[arg.split("=")[0] if "=" in arg else arg] = value
    if len(found) != 1:
        raise LookupError(
            "forneça exatamente uma opcao: --name <slug|name> ou --query \"<texto>\""
        )
    mode, value = next(iter(found.items()))
    return mode[2:], value.strip()


def load_index() -> list[dict]:
    """Read and validate the index; any deviation fails closed with exit 2."""
    try:
        raw = INDEX.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise LookupError(f"indice ilegivel em {INDEX}: {exc}") from exc
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise LookupError(
            f"indice com JSON invalido em {INDEX} (linha {exc.lineno}): {exc.msg}"
        ) from exc
    if not isinstance(data, dict) or tuple(data) != TOP_FIELDS:
        raise LookupError(
            f"indice incompativel em {INDEX}: esperadas as chaves {', '.join(TOP_FIELDS)}"
        )
    if type(data["schema_version"]) is not int or data["schema_version"] != 1:
        raise LookupError(
            f"indice incompativel em {INDEX}: schema_version="
            f"{data['schema_version']!r}, esperado 1"
        )
    if not isinstance(data["divisions"], list) or not all(
        isinstance(item, str) for item in data["divisions"]
    ):
        raise LookupError(f"indice incompativel em {INDEX}: 'divisions' invalido")
    agents = data["agents"]
    if not isinstance(agents, list):
        raise LookupError(f"indice incompativel em {INDEX}: 'agents' nao e lista")
    for position, agent in enumerate(agents):
        if not isinstance(agent, dict) or tuple(agent) not in (AGENT_FIELDS, INSTALLED_FIELDS):
            raise LookupError(
                f"indice incompativel em {INDEX}: agente {position} nao tem "
                f"os campos esperados ({', '.join(AGENT_FIELDS)})"
            )
        for field in ("slug", "name", "division", "description", "tools_status"):
            if not isinstance(agent[field], str):
                raise LookupError(
                    f"indice incompativel em {INDEX}: agente {position}, campo '{field}'"
                )
        if not isinstance(agent["tools_declared"], list) or not all(
            isinstance(tool, str) for tool in agent["tools_declared"]
        ):
            raise LookupError(
                f"indice incompativel em {INDEX}: agente {position}, 'tools_declared'"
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
            f"nome ambiguo '{name}': {len(found)} agentes em {INDEX}; "
            "corrija o indice para que slug/name sejam unicos"
        )
    if not found:
        raise LookupError(
            f"agente desconhecido '{name}': nenhum slug ou name exato em {INDEX}; "
            "nenhuma sugestao sera emitida"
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
        # slug e unico no indice: desempate total sem source_path.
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
        print(f"erro: {exc}", file=sys.stderr)
        return 2
    except Exception as exc:  # unexpected internal failure: fail closed, exit 1
        print(f"erro interno inesperado: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 1
    sys.stdout.write(output + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
