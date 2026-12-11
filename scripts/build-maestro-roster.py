#!/usr/bin/env -S uvx python
"""Generate the always-on Maestro roster from agents/agents.index.json (FR-4).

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
INDEX = ROOT / "agents" / "agents.index.json"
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
            f"could not read {path.relative_to(ROOT)} ({exc.strerror or exc})",
            f"check that the file exists and is readable: {path}",
            EXIT_IO,
        ) from exc


def decode(path: Path, raw: bytes) -> str:
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise RosterError(
            f"{path.relative_to(ROOT)} is not valid UTF-8 (byte {exc.start})",
            "convert the file to UTF-8 without BOM before generating the roster",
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
            f"invalid JSON at line {exc.lineno}",
            "regenerate with: uvx python scripts/build-agent-index.py",
        ) from exc

    if not isinstance(payload, dict):
        raise bad("top-level JSON is not an object", "regenerate with build-agent-index.py")
    if payload.get("schema_version") != 1:
        raise bad("schema_version != 1", "regenerate the index with build-agent-index.py")
    agents = payload.get("agents")
    if not isinstance(agents, list):
        raise bad("field 'agents' missing or invalid", "regenerate with build-agent-index.py")
    if len(agents) != EXPECTED_AGENTS:
        raise bad(
            f"{len(agents)} agents; expected {EXPECTED_AGENTS}",
            "check the index and regenerate with build-agent-index.py",
        )
    slugs = [agent.get("slug") if isinstance(agent, dict) else None for agent in agents]
    if any(not isinstance(slug, str) or not SLUG_RE.fullmatch(slug) for slug in slugs):
        raise bad(
            "there is an empty slug or one outside the pattern [a-z0-9]+(?:-[a-z0-9]+)*",
            " fix the frontmatter `name:` and regenerate the index",
        )
    if len(set(slugs)) != len(slugs):
        raise bad("duplicate slugs", " fix the frontmatter and regenerate the index")
    if slugs != sorted(slugs):
        raise bad(
            "slugs are not in ascending order",
            "regenerate with: uvx python scripts/build-agent-index.py",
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
                "name block markers incomplete, duplicated or out of order "
                f"(BEGIN={len(begin_hits)}, END={len(end_hits)})",
                f"restore exactly one {BEGIN} / {END} pair in {CORE} "
                "and run the generator again",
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
        status = "updated"
    else:
        separator = [] if text.endswith(nl) else [nl]
        block = [BEGIN + nl] + [slug + nl for slug in slugs] + [END]
        new_lines = lines + separator + block
        status = "inserted"

    return "".join(new_lines).encode("utf-8"), status


def build_reference() -> tuple[bytes, str]:
    raw = read_bytes(REFERENCE)
    text = decode(REFERENCE, raw)
    lines = text.splitlines(keepends=True)
    plain = [line.rstrip("\r\n") for line in lines]

    hits = [i for i, line in enumerate(plain) if line == OLD_HEADER]
    if not hits:
        return raw, "old section already absent"
    if len(hits) != 1:
        raise RosterError(
            f"{REFERENCE.relative_to(ROOT)} has {len(hits)} headers "
            "'Available Specialist Agents'",
            "remove the duplicates manually and run the generator again",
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
            "section 'Available Specialist Agents' has no delimiter ('---' or next '## ')",
            f"restore the end of the section in {REFERENCE.relative_to(ROOT)} before generating",
            EXIT_STRUCTURE,
        )
    bullets = [line for line in plain[header + 1 : end] if OLD_BULLET_RE.match(line)]
    if len(bullets) != EXPECTED_OLD_BULLETS:
        raise RosterError(
            f"old section has {len(bullets)} bullets with a description; expected "
            f"{EXPECTED_OLD_BULLETS}",
            "check the section and restore the original before generating the roster",
            EXIT_STRUCTURE,
        )

    # `end` already points at the terminator, so lines[header:end] includes the
    # blank lines around the section. Walk backwards to include the leading one.
    start = header
    while start > 0 and not plain[start - 1].strip():
        start -= 1
    return "".join(lines[:start] + lines[end:]).encode("utf-8"), "old section removed"


def write_if_changed(path: Path, desired: bytes, status: str, check: bool) -> None:
    current = read_bytes(path)
    if current == desired:
        prefix = f"{path.relative_to(ROOT)}: OK" if check else f"unchanged {path.relative_to(ROOT)}"
        print(f"{prefix} ({status})")
        return
    if check:
        raise RosterError(
            f"{path.relative_to(ROOT)} differs from expected ({status})",
            f"run: uvx python scripts/build-maestro-roster.py",
            EXIT_STRUCTURE,
        )
    try:
        path.write_bytes(desired)
    except OSError as exc:
        raise RosterError(
            f"failed to write {path.relative_to(ROOT)} ({exc.strerror or exc})",
            "check write permissions and try again",
            EXIT_IO,
        ) from exc
    print(f"updated {path.relative_to(ROOT)}: {status}")


def main() -> int:
    parser = argparse.ArgumentParser(
        prog="build-maestro-roster.py",
        description=(
            "Generate the Maestro name block in the core from the index and remove "
            "the old section with descriptions from the reference (FR-4). Stdlib/offline only."
        ),
        epilog=(
            "Examples:\n"
            "  uvx python scripts/build-maestro-roster.py\n"
            "  uvx python scripts/build-maestro-roster.py --check\n"
            "Codes: 0=ok/unchanged, 2=invalid index, 3=structure/DRIFT, 4=I/O"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="only compare the files with the expected output; write nothing",
    )
    args = parser.parse_args()

    try:
        slugs = load_slugs()
        core, core_status = build_core(slugs)
        reference, ref_status = build_reference()
        write_if_changed(CORE, core, f"{len(slugs)} slugs — {core_status}", args.check)
        write_if_changed(REFERENCE, reference, ref_status, args.check)
    except RosterError as exc:
        print(f"Error: {exc.message}", file=sys.stderr)
        print(f"  Fix: {exc.fix}", file=sys.stderr)
        return exc.code
    return 0


if __name__ == "__main__":
    sys.exit(main())
