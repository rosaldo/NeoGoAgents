#!/usr/bin/env -S uvx python
"""Build agents/agents.index.json — the single deterministic agent index.

Run: uvx python scripts/build-agent-index.py (stdlib only, offline).

Facts come only from agents/divisions.json (canonical division keys and order) and the
YAML frontmatter of the source agent files. Frontmatter scalars are read with
the semantics of scripts/lib.sh:get_field (outer quotes removed, indented
continuation lines folded), so slugs and descriptions agree with install.sh and
the other builders. Reference files (*.reference.md) are body text, not agents.

tools.json is an installation contract, NOT an agent-to-tool map. It is
deliberately not read here and never attributes a capability. Missing tools:
means [] / "Desconhecido"; nothing is inferred from body text, name or tools.json.
"""
from __future__ import annotations

import json
import re
import string
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DIVISIONS_FILE = ROOT / "agents" / "divisions.json"
OUT = ROOT / "agents" / "agents.index.json"
ASCII_LOWER = str.maketrans(string.ascii_uppercase, string.ascii_lowercase)


class GeneratorError(Exception):
    """An input problem with a message the caller can act on."""


def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise GeneratorError(
            f"nao foi possivel ler {path} ({exc}); restaure o arquivo e tente novamente"
        ) from exc


def load_divisions() -> list[str]:
    try:
        data = json.loads(read_text(DIVISIONS_FILE))
    except json.JSONDecodeError as exc:
        raise GeneratorError(
            f"{DIVISIONS_FILE} e JSON invalido na linha {exc.lineno}; "
            "corrija o arquivo canonico"
        ) from exc
    divisions = data.get("divisions") if isinstance(data, dict) else None
    if not isinstance(divisions, dict) or not divisions:
        raise GeneratorError(
            f"{DIVISIONS_FILE} nao contem um objeto 'divisions' nao vazio; "
            "restaure o arquivo canonico"
        )
    return list(divisions)  # JSON object insertion order is canonical here.


def frontmatter_lines(path: Path) -> list[str] | None:
    lines = read_text(path).splitlines()
    if not lines or lines[0] != "---":
        return None
    end = next((i for i in range(1, len(lines)) if lines[i] == "---"), None)
    return lines[1:end] if end is not None else None


def unquote(value: str) -> str:
    if len(value) >= 2 and value[0] == value[-1] == '"':
        return value[1:-1].replace('\\"', '"').replace("\\\\", "\\")
    if len(value) >= 2 and value[0] == value[-1] == "'":
        return value[1:-1].replace("''", "'")
    return value


def get_field(fm: list[str], field: str) -> str | None:
    """First `field: ` scalar in frontmatter, folded exactly like lib.sh:20-40."""
    prefix = field + ": "
    for index, line in enumerate(fm):
        if not line.startswith(prefix):
            continue
        value = line[len(prefix) :].strip()
        cursor = index + 1
        while cursor < len(fm) and fm[cursor].startswith((" ", "\t")):
            if not fm[cursor].strip():
                break
            value += " " + fm[cursor].strip()
            cursor += 1
        return unquote(value)
    return None


def slugify(name: str) -> str:
    """Byte-for-byte equivalent of scripts/lib.sh:56-59 (ASCII only)."""
    lowered = name.translate(ASCII_LOWER)
    return re.sub(r"-+", "-", re.sub(r"[^a-z0-9]", "-", lowered)).strip("-")


def declared_tools(fm: list[str]) -> list[str]:
    raw = get_field(fm, "tools")
    if raw is None or not raw.strip():
        return []
    return [item.strip() for item in raw.split(",") if item.strip()]


def build() -> dict:
    divisions = load_divisions()
    agents: list[dict] = []
    for division in divisions:
        directory = ROOT / "agents" / division
        if not directory.is_dir():
            raise GeneratorError(
                f"diretorio da divisao '{division}' nao existe em {ROOT / 'agents'}; "
                "restaure o diretorio ou corrija divisions.json"
            )
        for path in sorted(directory.rglob("*.md")):
            if path.name.endswith(".reference.md") or not path.is_file():
                continue
            source_path = path.relative_to(ROOT).as_posix()
            fm = frontmatter_lines(path)
            if fm is None:
                raise GeneratorError(
                    f"{source_path} nao tem frontmatter delimitado por '---'; "
                    "corrija o agente ou exclua o arquivo da divisao"
                )
            name = get_field(fm, "name")
            if not name:
                raise GeneratorError(
                    f"{source_path} nao tem 'name:' no frontmatter; "
                    "corrija o agente antes de gerar o indice"
                )
            tools = declared_tools(fm)
            agents.append(
                {
                    "slug": slugify(name),
                    "name": name,
                    "division": division,
                    "description": get_field(fm, "description") or "",
                    "source_path": source_path,
                    "tools_declared": tools,
                    "tools_status": "declarado" if tools else "Desconhecido",
                }
            )
    agents.sort(key=lambda agent: (agent["slug"], agent["source_path"]))
    return {"schema_version": 1, "divisions": divisions, "agents": agents}


def main() -> int:
    try:
        payload = build()
        text = json.dumps(payload, ensure_ascii=False, indent=2) + "\n"
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_text(text, encoding="utf-8", newline="\n")
    except GeneratorError as exc:
        print(f"Erro: {exc}", file=sys.stderr)
        return 1
    except OSError as exc:
        print(
            f"Erro: falha ao escrever {OUT} ({exc}); verifique permissoes de escrita",
            file=sys.stderr,
        )
        return 1
    declared = sum(a["tools_status"] == "declarado" for a in payload["agents"])
    print(
        f"wrote {OUT.relative_to(ROOT).as_posix()}: "
        f"{len(payload['divisions'])} divisions, {len(payload['agents'])} agents, "
        f"{declared} declarado, {len(payload['agents']) - declared} Desconhecido"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
