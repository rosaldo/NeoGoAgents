#!/usr/bin/env -S uvx python
"""Generate the always-on Maestro roster from catalog/agents.index.json (FR-4).

Run: uvx python scripts/build-maestro-roster.py

Stdlib only, offline, no installs, no background processes, no server. The only
files this script may write are agents/specialized/agents-orchestrator.md (the
marked block of slugs) and agents/specialized/agents-orchestrator.reference.md (removal of the
old 'Available Specialist Agents' section, because scripts/lib.sh concatenates
the reference into the installed persona). Everything outside those owned
regions is preserved byte for byte.

Use --check for a read-only drift report (useful before the B.4 gate exists).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INDEX = ROOT / "catalog" / "agents.index.json"
CORE = ROOT / "agents" / "specialized" / "agents-orchestrator.md"
REFERENCE = ROOT / "agents" / "specialized" / "agents-orchestrator.reference.md"

BEGIN = "<!-- BEGIN neogo-agent-names -->"
END = "<!-- END neogo-agent-names -->"
OLD_HEADER = "## 🤖 Available Specialist Agents"
EXPECTED_AGENTS = 283
EXPECTED_OLD_BULLETS = 46
SLUG_RE = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*\Z")
OLD_BULLET_RE = re.compile(r"- \*\*[^:]+\*\*: .+")

EXIT_INPUT = 2   # bad/missing index
EXIT_STRUCTURE = 3  # ambiguous markers/section, or --check drift
EXIT_IO = 4


class RosterError(Exception):
    """Actionable failure: what happened and what to do next."""

    def __init__(self, message: str, fix: str, code: int = EXIT_INPUT) -> None:
        super().__init__(message)
        self.message = message
        self.fix = fix
        self.code = code


def read_bytes(path: Path) -> bytes:
    try:
        return path.read_bytes()
    except OSError as exc:
        raise RosterError(
            f"nao foi possivel ler {path.relative_to(ROOT)} ({exc.strerror or exc})",
            f"verifique se o arquivo existe e e legivel: {path}",
            EXIT_IO,
        ) from exc


def decode(path: Path, raw: bytes) -> str:
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise RosterError(
            f"{path.relative_to(ROOT)} nao e UTF-8 valido (byte {exc.start})",
            "converta o arquivo para UTF-8 sem BOM antes de gerar o roster",
        ) from exc


def newline_of(text: str) -> str:
    """Keep the file's own line endings so untouched lines stay byte-identical."""
    return "\r\n" if "\r\n" in text else "\n"


def load_slugs() -> list[str]:
    def bad(message: str, fix: str) -> RosterError:
        return RosterError(f"{INDEX.relative_to(ROOT)}: {message}", fix)

    try:
        payload = json.loads(decode(INDEX, read_bytes(INDEX)))
    except json.JSONDecodeError as exc:
        raise bad(
            f"JSON invalido na linha {exc.lineno}",
            "regenere com: uvx python scripts/build-agent-index.py",
        ) from exc

    if not isinstance(payload, dict):
        raise bad("JSON de topo nao e um objeto", "regenere com build-agent-index.py")
    if payload.get("schema_version") != 1:
        raise bad("schema_version != 1", "regenere o indice com build-agent-index.py")
    agents = payload.get("agents")
    if not isinstance(agents, list):
        raise bad("campo 'agents' ausente ou invalido", "regenere com build-agent-index.py")
    if len(agents) != EXPECTED_AGENTS:
        raise bad(
            f"{len(agents)} agentes; esperados {EXPECTED_AGENTS}",
            "confira o indice e regenere com build-agent-index.py",
        )
    slugs = [agent.get("slug") if isinstance(agent, dict) else None for agent in agents]
    if any(not isinstance(slug, str) or not SLUG_RE.fullmatch(slug) for slug in slugs):
        raise bad(
            "ha slug vazio ou fora do padrao [a-z0-9]+(?:-[a-z0-9]+)*",
            " corrija o frontmatter `name:` e regenere o indice",
        )
    if len(set(slugs)) != len(slugs):
        raise bad("slugs duplicados", " corrija o frontmatter e regenere o indice")
    if slugs != sorted(slugs):
        raise bad(
            "slugs nao estao em ordem crescente",
            "regenere com: uvx python scripts/build-agent-index.py",
        )
    return slugs


def build_core(slugs: list[str]) -> tuple[bytes, str]:
    raw = read_bytes(CORE)
    text = decode(CORE, raw)
    nl = newline_of(text)
    lines = text.splitlines(keepends=True)
    plain = [line.rstrip("\r\n") for line in lines]

    begin_hits = [i for i, line in enumerate(plain) if line == BEGIN]
    end_hits = [i for i, line in enumerate(plain) if line == END]
    if begin_hits or end_hits:
        if len(begin_hits) != 1 or len(end_hits) != 1 or begin_hits[0] >= end_hits[0]:
            raise RosterError(
                "marcadores do bloco de nomes incompletos, duplicados ou fora de ordem "
                f"(BEGIN={len(begin_hits)}, END={len(end_hits)})",
                f"restaure exatamente um par {BEGIN} / {END} em {CORE} "
                "e execute o gerador novamente",
                EXIT_STRUCTURE,
            )
        # Bytes after END are not part of the original persona: if a previous
        # run left only a line terminator there, absorb it into the block so
        # the original file bytes (including its final newline) stay untouched.
        tail = lines[end_hits[0] + 1 :]
        while tail and not tail[-1].strip():
            tail.pop()
        end_line = END + (nl if tail else "")
        block = [BEGIN + nl] + [slug + nl for slug in slugs] + [end_line]
        new_lines = lines[: begin_hits[0]] + block + tail
        status = "atualizado"
    else:
        separator = [] if text.endswith(nl) else [nl]
        block = [BEGIN + nl] + [slug + nl for slug in slugs] + [END]
        new_lines = lines + separator + block
        status = "inserido"

    return "".join(new_lines).encode("utf-8"), status


def build_reference() -> tuple[bytes, str]:
    raw = read_bytes(REFERENCE)
    text = decode(REFERENCE, raw)
    lines = text.splitlines(keepends=True)
    plain = [line.rstrip("\r\n") for line in lines]

    hits = [i for i, line in enumerate(plain) if line == OLD_HEADER]
    if not hits:
        return raw, "secao antiga ja ausente"
    if len(hits) != 1:
        raise RosterError(
            f"{REFERENCE.relative_to(ROOT)} tem {len(hits)} cabecalhos "
            "'Available Specialist Agents'",
            "remova os duplicados manualmente e execute o gerador novamente",
            EXIT_STRUCTURE,
        )

    header = hits[0]
    end = next(
        (
            i
            for i in range(header + 1, len(plain))
            if plain[i] == "---" or plain[i].startswith("## ")
        ),
        None,
    )
    if end is None:
        raise RosterError(
            "secao 'Available Specialist Agents' sem delimitador ('---' ou proximo '## ')",
            f"restaure o final da secao em {REFERENCE.relative_to(ROOT)} antes de gerar",
            EXIT_STRUCTURE,
        )
    bullets = [line for line in plain[header + 1 : end] if OLD_BULLET_RE.match(line)]
    if len(bullets) != EXPECTED_OLD_BULLETS:
        raise RosterError(
            f"secao antiga tem {len(bullets)} bullets com descricao; esperados "
            f"{EXPECTED_OLD_BULLETS}",
            "confira a secao e restaure a original antes de gerar o roster",
            EXIT_STRUCTURE,
        )

    # `end` already points at the terminator, so lines[header:end] includes the
    # blank lines around the section. Walk backwards to include the leading one.
    start = header
    while start > 0 and not plain[start - 1].strip():
        start -= 1
    return "".join(lines[:start] + lines[end:]).encode("utf-8"), "secao antiga removida"


def write_if_changed(path: Path, desired: bytes, status: str, check: bool) -> None:
    current = read_bytes(path)
    if current == desired:
        prefix = f"{path.relative_to(ROOT)}: OK" if check else f"unchanged {path.relative_to(ROOT)}"
        print(f"{prefix} ({status})")
        return
    if check:
        raise RosterError(
            f"{path.relative_to(ROOT)} fora do esperado ({status})",
            f"execute: uvx python scripts/build-maestro-roster.py",
            EXIT_STRUCTURE,
        )
    try:
        path.write_bytes(desired)
    except OSError as exc:
        raise RosterError(
            f"falha ao escrever {path.relative_to(ROOT)} ({exc.strerror or exc})",
            "verifique permissoes de escrita e tente novamente",
            EXIT_IO,
        ) from exc
    print(f"updated {path.relative_to(ROOT)}: {status}")


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="build-maestro-roster.py",
        description=(
            "Gera o bloco de nomes do Maestro no core a partir do indice e remove "
            "a secao antiga com descricoes da reference (FR-4). Apenas stdlib/offline."
        ),
        epilog=(
            "Exemplos:\n"
            "  uvx python scripts/build-maestro-roster.py\n"
            "  uvx python scripts/build-maestro-roster.py --check\n"
            "Codigos: 0=ok/inalterado, 2=indice invalido, 3=estrutura/DRIFT, 4=I/O"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="apenas compara os arquivos com o esperado; nao escreve nada",
    )
    args = parser.parse_args()

    try:
        slugs = load_slugs()
        core, core_status = build_core(slugs)
        reference, ref_status = build_reference()
        write_if_changed(CORE, core, f"{len(slugs)} slugs — {core_status}", args.check)
        write_if_changed(REFERENCE, reference, ref_status, args.check)
    except RosterError as exc:
        print(f"Erro: {exc.message}", file=sys.stderr)
        print(f"  Correcao: {exc.fix}", file=sys.stderr)
        return exc.code
    return 0


if __name__ == "__main__":
    sys.exit(main())
