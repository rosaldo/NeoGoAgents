#!/usr/bin/env bash
# check-agent-lookup.sh — B.4: deterministic drift gate for the Maestro lookup.
#
# Usage:
#   ./scripts/check-agent-lookup.sh
#   NEOGO_CHECK_HOME=/tmp/test-home ./scripts/check-agent-lookup.sh
#
# Contract (FR-8, spec §5.4-§5.5):
#   - local, deterministic, no network, no writes to any audited file;
#   - the index is REGENERATED in a temporary area (copy of the inputs) and compared
#     byte for byte with agents/agents.index.json; a mismatch prints a diff and FAIL;
#   - the effective rule in the marked blocks of the conventions is compared byte
#     for byte with adapters/maestro-agent-lookup.rule.md;
#   - with the sync merged into `install_tool()` (T4, the only install path),
#     installation is per (tool, scope) pair, not global: a convention/adapter
#     is required only when there is local evidence of that pair (artifacts declared
#     in tools.json in the matching scope, a block/entry in the target itself or an
#     installed companion). A tool that is not installed stays PENDING/NA; once
#     installed, a missing/divergent block/hook/companion/pointer of its own
#     is FAIL. Discovery stays generic in hooks/<id>/ and adapters/<id>/;
#   - the companions declared in <adapter>/resource are validated: an existing
#     repo-relative source, an installed name with no path and no second path;
#   - the table adapters/maestro-adapters.json (E.0) is iterated; the canonical ids
#     come from tools.json. A removed entry, partially hardcoded ids, an unresolved
#     target/scope or an adapter diverging from the table = FAIL with diff;
#   - partial/duplicate blocks in any audited file = immediate FAIL;
#   - scope-agnostic isolation (T6): the Python code of maestro_sync() itself
#     is extracted from the live installer and run, once per (tool, scope) pair
#     derived from tools.json, in temporary HOME/PWD with canaries in ALL
#     declared targets. The before/after diff must be ZERO outside the allowed
#     set of that pair; a write in another pair is FAIL. Exit/error/absence of the
#     live code is also FAIL (fail-closed);
#   - artifacts expected in the sandbox (rule block, import line, adapter
#     registration and companions) are compared byte for byte with their sources;
#   - Python only via `uvx python`. No dependency installs, background
#     processes, server or network.
#
# NEOGO_CHECK_HOME is a READ override for tests on a temporary copy;
# it never changes the real globals. The uv cache and generated files live in the
# root managed by artifacts.sh (NEOGO_ARTIFACT_ROOT), never in an ad hoc /tmp.
# Exit codes: 0 = PASS (with honest PENDING/NA), 1 = FAIL.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" || exit 1; pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/.." || exit 1; pwd -P)"
HOME_DIR="${NEOGO_CHECK_HOME:-${HOME:-}}"

if [[ -z "$HOME_DIR" || ! -d "$HOME_DIR" ]]; then
  echo "FAIL: HOME unavailable for reading the conventions (use NEOGO_CHECK_HOME in tests)" >&2
  exit 1
fi
if ! command -v uvx >/dev/null 2>&1; then
  echo "FAIL: uvx unavailable; Python must be run via 'uvx python'" >&2
  exit 1
fi

ARTIFACTS="$SCRIPT_DIR/artifacts.sh"
info="$("$ARTIFACTS" sandbox --label check-agent-lookup --purpose "lookup drift sandbox" 2>/dev/null)" || {
  echo "FAIL: could not create the artifacts area" >&2
  exit 1
}
IFS=$'\t' read -r ART_ID WORK ART_ROOT ART_OWNED _ _ <<< "$info"   # sandbox prints six fields
export NEOGO_ARTIFACT_ROOT="$ART_ROOT"
# One shared cache set per pipeline: env points TMPDIR/UV_CACHE_DIR/etc. inside
# the managed root instead of creating ad-hoc caches per run.
eval "$("$ARTIFACTS" env)"
cleanup() {
  "$ARTIFACTS" end "$ART_ID" >/dev/null 2>&1 || true
  "$ARTIFACTS" reap --older-than 0 --id "$ART_ID" >/dev/null 2>&1 || true
  if [[ "$ART_OWNED" == 1 ]]; then rm -rf -- "$ART_ROOT"; fi
}
trap cleanup EXIT

export UV_OFFLINE=1
export PYTHONDONTWRITEBYTECODE=1

uvx python - "$ROOT" "$HOME_DIR" "$WORK" <<'PY'
from __future__ import annotations

import contextlib
import difflib
import importlib.util
import io
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

try:
    import tomllib
except ImportError:  # Python < 3.11; a TOML block that is found still fails closed
    tomllib = None

sys.dont_write_bytecode = True

ROOT = Path(sys.argv[1]).resolve()
HOME_DIR = Path(sys.argv[2]).resolve()
WORK = Path(sys.argv[3]).resolve()

# Generic discovery: any id of the table may register in either of the two
# roots. No id/path is fixed; a double registration of the same id = ambiguity.
ADAPTER_ROOTS = (ROOT / "hooks", ROOT / "adapters")

NAMES_BEGIN = "<!-- BEGIN neogo-agent-names -->"
NAMES_END = "<!-- END neogo-agent-names -->"
RULE_BEGIN = "<!-- BEGIN neogo-agent-lookup-rule -->"
RULE_END = "<!-- END neogo-agent-lookup-rule -->"
PAIRS = ((NAMES_BEGIN, NAMES_END), (RULE_BEGIN, RULE_END))

INDEX = ROOT / "agents" / "agents.index.json"
DIVISIONS = ROOT / "agents" / "divisions.json"
TEMPLATE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
CORE = ROOT / "agents" / "specialized" / "agents-orchestrator.md"
REFERENCE = ROOT / "agents" / "specialized" / "agents-orchestrator.reference.md"
SKILL = ROOT / "skills" / "maestro" / "SKILL.md"
CORE_REL = "agents/specialized/agents-orchestrator.md"
GENERATOR = ROOT / "scripts" / "build-agent-index.py"

# The only live install path: install_tool() in scripts/install.sh.
# The gate does not duplicate the convention declaration: it reads RULE_TARGETS/
# IMPORT_LINE/IMPORT_TARGET from there, so there is no second source of truth.
LIVE_INSTALLER = ROOT / "scripts" / "install.sh"
CHECKER = ROOT / "scripts" / "check-agent-lookup.sh"
INSTALL_TEXT = (LIVE_INSTALLER.read_text(encoding="utf-8", errors="replace")
                if LIVE_INSTALLER.is_file() else "")
CHECK_TEXT = CHECKER.read_text(encoding="utf-8", errors="replace") if CHECKER.is_file() else ""
ADAPTERS_TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
ADAPTER_FIELDS = {"id", "mode", "target", "scope", "verification"}
ADAPTER_MODES = {"hook-capable", "instruction-driven"}
ADAPTER_SCOPES = {"user", "repo"}

setup_errors: list[str] = []
CONVENTION_TOOL: dict[Path, str] = {}

# Conventions come from RULE_TARGETS (dict tool -> path relative to HOME).
# Do not capture IMPORT_LINE ("@AGENTS.md") as a file: it is a line inside
# a file, evaluated separately below.
def declared_conventions() -> tuple[tuple[str, Path], ...]:
    match = re.search(r"^\s*RULE_TARGETS\s*=\s*\{(.*?)^\s*\}", INSTALL_TEXT,
                      re.MULTILINE | re.DOTALL)
    pairs = re.findall(
        r'[\'"]([a-z0-9-]+)[\'"]\s*:\s*[\'"]([^"\']+)[\'"]',
        match.group(1)) if match else []
    if not pairs:
        setup_errors.append(
            "scripts/install.sh: RULE_TARGETS missing/empty; restore the "
            "convention declaration in the live installer")
        return ()
    result: list[tuple[str, Path]] = []
    for tool, rel in pairs:
        if rel.startswith("/") or ".." in Path(rel).parts or "\\" in rel:
            setup_errors.append(
                f"scripts/install.sh: unsafe convention target for {tool}: {rel!r}")
            continue
        target = HOME_DIR / rel
        CONVENTION_TOOL[target] = tool
        result.append((f"convention {tool}: {rel}", target))
    return tuple(result)


CONVENTIONS = declared_conventions()

IMPORT_LINE_VALUE = ""
_match = re.search(r'^\s*IMPORT_LINE\s*=\s*[\'"]([^\'"]+)[\'"]', INSTALL_TEXT, re.MULTILINE)
if _match:
    IMPORT_LINE_VALUE = _match.group(1)
else:
    setup_errors.append("scripts/install.sh: IMPORT_LINE missing; restore the import line")
IMPORT_TARGET = None
_match = re.search(r'^\s*IMPORT_TARGET\s*=\s*[\'"]([^\'"]+)[\'"]', INSTALL_TEXT, re.MULTILINE)
if _match and not (_match.group(1).startswith("/")
                   or ".." in Path(_match.group(1)).parts):
    IMPORT_TARGET = HOME_DIR / _match.group(1)
elif _match:
    setup_errors.append(f"scripts/install.sh: unsafe IMPORT_TARGET: {_match.group(1)!r}")
else:
    setup_errors.append("scripts/install.sh: IMPORT_TARGET missing; restore the import target")
# The installer writes the import for one tool only, in the same block that
# uses IMPORT_TARGET. Find the owner in the installer itself (no fixed id in the gate).
IMPORT_OWNER = ""
_match = re.search(
    r'if\s+SCOPE\s*==\s*[\'"]user[\'"]\s+and\s+TOOL\s*==\s*[\'"]([a-z0-9-]+)[\'"]:'
    r'(?=[^\n]*\n[^\n]*IMPORT_TARGET)',
    INSTALL_TEXT)
if _match:
    IMPORT_OWNER = _match.group(1)

failures: list[str] = []
pending: list[str] = []
failures.extend(setup_errors)


def label(path: Path) -> str:
    for base, prefix in ((ROOT, ""), (HOME_DIR, "~/")):
        try:
            return prefix + path.relative_to(base).as_posix()
        except ValueError:
            pass
    return str(path)


def ok(message: str) -> None:
    print(f"OK       {message}")


def fail(message: str) -> None:
    print(f"FAIL     {message}")
    failures.append(message)


def na(message: str) -> None:
    print(f"PENDING  {message}")
    pending.append(message)


def show_diff(name: str, expected: bytes, actual: bytes, limit: int = 60) -> None:
    left = expected.decode("utf-8", "replace").splitlines()
    right = actual.decode("utf-8", "replace").splitlines()
    lines = list(
        difflib.unified_diff(
            left, right, fromfile=name, tofile=name + " (actual)", lineterm=""
        )
    )
    print(f"--- diff {name} ---", file=sys.stderr)
    for line in lines[:limit]:
        print(line, file=sys.stderr)
    if len(lines) > limit:
        print(f"... {len(lines) - limit} diff lines omitted", file=sys.stderr)


def read(path: Path) -> bytes | None:
    try:
        return path.read_bytes()
    except OSError as exc:
        fail(f"could not read {label(path)}: {exc.strerror or exc}")
        return None


# Same grammar as the installer's resolve_target() (FR-12/E.0):
# no prefix or ~/ -> HOME; repo: -> repo root; no '..', leading slash or '\'.
# The roots are parameters so the same parser serves the per-pair sandbox.
def resolve_target(spec: str, home_root: Path = HOME_DIR,
                   repo_root: Path = ROOT) -> Path | None:
    base = home_root
    relative = spec
    if spec.startswith("repo:"):
        base = repo_root
        relative = spec[len("repo:"):]
    elif spec.startswith("~/"):
        relative = spec[len("~/"):]
    if (not relative or relative.startswith("/") or ".." in relative
            or "\\" in relative or not all(
                c.isascii() and (c.isalnum() or c in "._/-") for c in relative)):
        return None
    return base / relative


def dump_json(value) -> bytes:
    return json.dumps(value, indent=2, ensure_ascii=False, sort_keys=True).encode("utf-8")


def canonical_ids() -> list[str]:
    """The canonical ids come from tools.json; no id is fixed in the gate."""
    raw = read(TOOLS)
    if raw is None:
        return []
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(TOOLS)}: invalid JSON ({exc})")
        return []
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        fail(f"{label(TOOLS)}: 'tools' object missing or empty")
        return []
    return sorted(tools)


def load_adapters() -> list[dict]:
    """Validates the E.0 table: 16 canonical entries, fields, targets and scopes."""
    raw = read(ADAPTERS_TABLE)
    if raw is None:
        return []
    try:
        table = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(ADAPTERS_TABLE)}: invalid JSON ({exc})")
        return []
    if not isinstance(table, list) or not table:
        fail(f"{label(ADAPTERS_TABLE)}: not a list of entries")
        return []
    canonical = canonical_ids()
    ids: set[str] = set()
    targets: set[Path] = set()
    for position, entry in enumerate(table, 1):
        where = f"ADAPTERS table entry {position}"
        if not isinstance(entry, dict) or set(entry) != ADAPTER_FIELDS:
            fail(f"{where}: required fields missing or extra")
            continue
        ident, mode, target_spec, scope, verification = (
            entry["id"], entry["mode"], entry["target"], entry["scope"],
            entry["verification"])
        if not isinstance(ident, str) or not re.fullmatch(r"[a-z][a-z0-9-]*", ident):
            fail(f"{where}: invalid id: {ident!r}")
            continue
        if ident in ids:
            fail(f"ADAPTERS table: duplicate id {ident}")
            continue
        ids.add(ident)
        if mode not in ADAPTER_MODES:
            fail(f"ADAPTERS table adapter {ident}: invalid mode {mode!r}; "
                 "use hook-capable or instruction-driven")
        if not isinstance(verification, str) or not verification.strip():
            fail(f"ADAPTERS table adapter {ident}: verification missing")
        if not isinstance(target_spec, str):
            fail(f"ADAPTERS table adapter {ident}: invalid target")
            continue
        target = resolve_target(target_spec)
        if target is None:
            fail(f"ADAPTERS table adapter {ident}: unresolved target: {target_spec!r}")
            continue
        expected_scope = "repo" if target_spec.startswith("repo:") else "user"
        if scope != expected_scope:
            fail(f"ADAPTERS table adapter {ident}: scope {scope!r} "
                 f"inconsistent with target {target_spec!r}")
        if target in targets:
            fail(f"ADAPTERS table: duplicate target {target_spec}")
        targets.add(target)
    if canonical:
        missing, extra = sorted(set(canonical) - ids), sorted(ids - set(canonical))
        if sorted(ids) != canonical:
            fail(f"ADAPTERS table diverges from tools.json "
                 f"(table={len(ids)}, canonical={len(canonical)}, "
                 f"missing={missing}, extra={extra})")
            show_diff("adapters/maestro-adapters.json ids",
                      dump_json(canonical), dump_json(sorted(ids)))
    return table


CANONICAL = canonical_ids()
ADAPTERS = load_adapters()
HARNESSES = tuple(entry["id"] for entry in ADAPTERS
                  if isinstance(entry, dict) and isinstance(entry.get("id"), str))
TABLE_IDS = set(HARNESSES)


def installed_scopes() -> set[tuple[str, str]]:
    """(tool, scope) pairs with local install evidence in tools.json.

    The destinations in `tools.json` are the only source of truth: for each template
    `dest[scope]`, the root is HOME (user) or the repo (repo). A directory with
    installed artifacts, or a destination file, is enough evidence. No tool id
    is written here.
    """
    raw = read(TOOLS)
    if raw is None:
        return set()
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return set()
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict):
        return set()
    found: set[tuple[str, str]] = set()
    for ident, entry in tools.items():
        if not isinstance(entry, dict):
            continue
        flags = entry.get("scope")
        dests = entry.get("dest")
        if not isinstance(flags, dict) or not isinstance(dests, dict):
            continue
        for scope in ("user", "repo"):
            if flags.get(scope) is not True:
                continue
            root = HOME_DIR if scope == "user" else ROOT
            templates = dests.get(scope)
            if not isinstance(templates, list):
                continue
            for template in templates:
                if not isinstance(template, str):
                    continue
                # The fixed part before the first placeholder identifies the target
                # regardless of the generated slug.
                fixed = template.split("{", 1)[0].rstrip("/")
                if not fixed or fixed.startswith("/") or ".." in Path(fixed).parts:
                    continue
                path = root / fixed
                if path.is_file() or (path.is_dir() and any(path.rglob("*"))):
                    found.add((ident, scope))
    return found


INSTALLED_SCOPES = installed_scopes()


def check_static_hardcode() -> None:
    """Fails if the gate carries a partial literal list of canonical ids."""
    if not CANONICAL:
        return
    canonical = set(CANONICAL)
    assignment = re.compile(
        r"\b(?:ADAPTERS|HARNESSES|HARNESSES_IDS|IDS)\s*=\s*[\[(]([^\])]*)[\])]")
    for text, where in ((CHECK_TEXT, "gate"),):
        for lineno, line in enumerate(text.splitlines(), 1):
            quoted = re.findall(r"['\"]([A-Za-z0-9][A-Za-z0-9._-]*)['\"]", line)
            hits = sorted(set(token for token in quoted if token in canonical))
            if 2 <= len(hits) < len(canonical):
                fail(f"{where} line {lineno}: partially hardcoded ids {hits}; "
                     "iterate adapters/maestro-adapters.json")
                show_diff(f"{where}: hardcoded ids", b"ADAPTERS table (no fixed ids)\n",
                          (line + "\n").encode("utf-8", "replace"))
        for match in assignment.finditer(text):
            hits = sorted(set(token for token in
                              re.findall(r"['\"]([A-Za-z0-9][A-Za-z0-9._-]*)['\"]",
                                         match.group(1)) if token in canonical))
            if 0 < len(hits) < len(canonical):
                fail(f"{where}: fixed list of ids {hits}; use the ADAPTERS table")
                show_diff(f"{where}: fixed list of ids",
                          b"ADAPTERS table (no fixed ids)\n",
                          (match.group(0) + "\n").encode("utf-8", "replace"))


def tracked_files() -> set[Path]:
    """Repo files (tracked or new and not ignored); output generated by the
    converter (gitignored, e.g. adapters/<tool>/agents/) is not part of the adapter contract."""
    try:
        listed = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-co", "--exclude-standard", "-z"],
            check=True, capture_output=True).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.CalledProcessError):
        return set()  # no git (exported copy): no filter
    return {(ROOT / rel).resolve() for rel in listed.split("\0") if rel}


TRACKED = tracked_files()


def contract_files(directory: Path) -> list[Path]:
    return [p for p in sorted(directory.rglob("*"))
            if p.is_file() and (not TRACKED or p.resolve() in TRACKED)]


INSTALL_DIR_PLACEHOLDER = "@NEOGO_INSTALL_DIR@"
# One registration per resource in an adapter directory, as scripts/install.sh RESOURCES:
# lookup = registration.block/target/install-dir/resource; artifacts = the same names with the
# "artifacts." prefix, where a missing artifacts.target is the lookup one. The artifacts install-dir
# is its own (never the lookup one) and the artifacts registration is always user scope.
RESOURCE_PREFIXES = ("", "artifacts.")


def registered_prefixes(directory: Path) -> list[str]:
    return [p for p in RESOURCE_PREFIXES if (directory / (p + "registration.block")).is_file()]


def resource_target(directory: Path, prefix: str, lookup_target: Path | None,
                    home: Path = HOME_DIR, project: Path = ROOT) -> Path | None:
    own = directory / (prefix + "target")
    if not prefix or not own.is_file():
        return lookup_target
    lines = [line.strip() for line in own.read_text(encoding="utf-8").splitlines() if line.strip()]
    return resolve_target(lines[0], home, project) if len(lines) == 1 else None


def install_spec(directory: Path, prefix: str = "") -> str | None:
    path = directory / (prefix + "install-dir")
    if not path.is_file():
        return None
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    return lines[0] if len(lines) == 1 else None


def companion_base(directory: Path, target: Path, home: Path = HOME_DIR,
                   project: Path = ROOT, prefix: str = "") -> Path:
    """Where the installer writes the companions: the adapter install-dir or next to the target."""
    spec = install_spec(directory, prefix)
    base = resolve_target(spec, home, project) if spec else None
    return base if base is not None else target.parent


def rendered_block(directory: Path, home: Path = HOME_DIR, project: Path = ROOT,
                   prefix: str = "") -> bytes:
    """registration.block as the installer writes it: placeholder -> installed directory."""
    raw = (directory / (prefix + "registration.block")).read_bytes()
    spec = install_spec(directory, prefix)
    if not spec or INSTALL_DIR_PLACEHOLDER.encode() not in raw:
        return raw
    if spec.startswith("repo:"):
        text = spec[len("repo:"):]
    else:
        text = str(resolve_target(spec, home, project))
    return raw.replace(INSTALL_DIR_PLACEHOLDER.encode(), text.encode())


def adapter_dirs() -> list[Path]:
    """Candidate directories: they have target and/or registration.block, in any root."""
    found: list[Path] = []
    for base in ADAPTER_ROOTS:
        if not base.is_dir():
            continue
        for directory in sorted(p for p in base.iterdir() if p.is_dir()):
            if ((directory / "target").is_file()
                    or (directory / "registration.block").is_file()):
                found.append(directory)
    return found


def discover_from_table():
    """Maps hooks/<id>/ or adapters/<id>/ to a table entry."""
    by_target = {resolve_target(entry["target"]): entry for entry in ADAPTERS
                 if isinstance(entry, dict) and isinstance(entry.get("target"), str)
                 and resolve_target(entry["target"]) is not None}
    mapping: dict[str, dict] = {}
    for directory in adapter_dirs():
        target_file = directory / "target"
        if not target_file.is_file():
            continue
        lines = [line.strip() for line in target_file.read_text(
            encoding="utf-8", errors="replace").splitlines() if line.strip()]
        target = resolve_target(lines[0]) if len(lines) == 1 else None
        entry = by_target.get(target) if target is not None else None
        if entry is None:
            fail(f"adapter {directory.name}: target {lines if len(lines) != 1 else lines[0]!r} "
                 "diverges from the ADAPTERS table")
            continue
        ident = entry["id"]
        if directory.name in TABLE_IDS and directory.name != ident:
            fail(f"adapter {directory.name}: target diverges from the {directory.name} entry "
                 "of the ADAPTERS table")
        if ident in mapping:
            fail(f"adapter {ident}: ambiguous registration in {label(mapping[ident]['directory'])} "
                 f"and {label(directory)}; use only one root per id")
            continue
        mapping[ident] = {"entry": entry, "directory": directory}
    return mapping


def is_neogo_entry(entry) -> bool:
    if isinstance(entry, dict):
        nested = entry.get("hooks")
        return "neogo" in entry or any(isinstance(sub, dict) and "neogo" in sub
                                       for sub in (nested if isinstance(nested, list) else []))
    return isinstance(entry, str) and "neogo" in entry


def neogo_entries(container) -> list:
    return [entry for entry in container if is_neogo_entry(entry)] if isinstance(container, list) else []


def expected_payload(reg_raw: bytes) -> dict:
    try:
        wrapped = json.loads("{\n" + reg_raw.decode("utf-8") + "\n}\n")
    except (json.JSONDecodeError, UnicodeDecodeError):
        return {}
    return {k: v for k, v in wrapped.items()
            if not k.startswith("BEGIN ") and not k.startswith("END ")}


def command_strings(value) -> list[str]:
    found: list[str] = []
    if isinstance(value, str) and re.search(r"\.(?:mjs|js|py|sh)\b", value):
        found.append(value)
    elif isinstance(value, dict):
        for item in value.values():
            found.extend(command_strings(item))
    elif isinstance(value, list):
        for item in value:
            found.extend(command_strings(item))
    return found


def payload_arrays(node, path=()) -> list:
    """(path, items) of every array of a registration payload, at any depth: the event container
    and its arrays sit wherever the harness wants them (hooks.<event>, hooks.events.<event>,
    plugins.load.paths), as the installer merges them."""
    if isinstance(node, dict):
        return [found for key, value in node.items() for found in payload_arrays(value, path + (key,))]
    if isinstance(node, list):
        return [(path, node)]
    return []


def at_path(node, path) -> list:
    """The array at a key path of a parsed config, or [] when there is none."""
    for key in path:
        node = node.get(key) if isinstance(node, dict) else None
    return node if isinstance(node, list) else []


def structural_signature(entry) -> dict:
    """Identity of the entry: matcher/what and commands, without relying on markers."""
    if isinstance(entry, str):
        return {"value": entry}   # an appended value (e.g. a plugin path) is its own identity
    if not isinstance(entry, dict):
        return {}
    signature = {key: entry[key] for key in ("matcher", "what", "type", "event")
                 if key in entry}
    commands = sorted(set(command_strings(entry)))
    if commands:
        signature["commands"] = commands
    return signature


def structurally_matches(actual, expected) -> bool:
    left, right = structural_signature(actual), structural_signature(expected)
    return bool(left) and left == right


def exact_lines(raw: bytes, marker: str) -> list[int]:
    text = raw.decode("utf-8", "replace")
    return [i for i, line in enumerate(text.splitlines()) if line == marker]


def marker_report(path: Path, marker: str) -> tuple[int, int]:
    raw = read(path)
    if raw is None:
        return 0, 0
    text = raw.decode("utf-8", "replace")
    return len(exact_lines(raw, marker)), text.count(marker)


def block_bytes(raw: bytes, begin: str, end: str, what: str) -> bytes | None:
    lines = raw.decode("utf-8", "replace").splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == begin]
    stops = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == end]
    if len(starts) != 1 or len(stops) != 1 or starts[0] >= stops[0]:
        fail(f"{what}: marker pair missing/duplicate/out of order "
             f"(BEGIN={len(starts)}, END={len(stops)})")
        return None
    return "".join(lines[starts[0] + 1:stops[0]]).encode("utf-8")


# --- 0) ADAPTERS table and no partial hardcoding ----------------------------

print("== 0. ADAPTERS table (E.0) ==")
check_static_hardcode()
if ADAPTERS and len(ADAPTERS) == len(CANONICAL) and not any(
        "ADAPTERS table" in message for message in failures):
    ok(f"ADAPTERS table: {len(ADAPTERS)} entries, ids/scopes/targets validated "
       "against tools.json; no fixed id in the gate")
MAPPING = discover_from_table()
# Configuration targets are named by the adapter directory (e.g. hooks/claude),
# which may differ from the canonical id (claude-code): index by directory name too.
BY_DIRNAME = {item["directory"].name: item for item in MAPPING.values()}

# --- 7) partial/duplicate markers in any audited file ---------------------

print("== 7. markers (partial/duplicate/second copy) ==")
adapters_existing = [p for directory in adapter_dirs() for p in contract_files(directory)]
audited = [INDEX, TEMPLATE, CORE, REFERENCE, SKILL]
audited += [path for _, path in CONVENTIONS if path.is_file()]
audited += adapters_existing
bad_files: set[Path] = set()

# In registration.block the only structural markers are the first and the
# last line; rule markers quoted inside the content are documentation
# (not a block) and must not produce a "partial marker" false positive.
adapter_owned: dict[Path, set[str]] = {}
for directory in adapter_dirs():
    reg = directory / "registration.block"
    if reg.is_file():
        lines = reg.read_text(encoding="utf-8", errors="replace").splitlines()
        if len(lines) >= 2:
            owned = {lines[0].rstrip(), lines[-1].rstrip()}
            adapter_owned[reg] = owned
            # The structural pair of the registration.block itself is unique: duplicating
            # BEGIN/END fails closed even before any sync.
            for marker in owned:
                exact, substrings = marker_report(reg, marker)
                if exact != 1 or substrings != 1:
                    fail(f"{label(reg)}: structural marker {marker} duplicate/partial "
                         f"(exact lines={exact}, occurrences={substrings})")
                    show_diff(f"{label(reg)} {marker}", (marker + "\n").encode(),
                              (f"exact={exact}, occurrences={substrings}\n").encode())
            for marker in (NAMES_BEGIN, NAMES_END, RULE_BEGIN, RULE_END):
                _exact, substrings = marker_report(reg, marker)
                if substrings > 1:
                    fail(f"{label(reg)}: duplicate marker {marker} "
                         f"(occurrences={substrings})")

for path in audited:
    if not path.is_file():
        continue
    raw = read(path)
    if raw is None:
        bad_files.add(path)
        continue
    owned = adapter_owned.get(path)
    for marker in (NAMES_BEGIN, NAMES_END, RULE_BEGIN, RULE_END):
        if owned is not None and marker not in owned:
            continue
        exact, substrings = marker_report(path, marker)
        if substrings != exact or exact > 1:
            fail(f"{label(path)}: partial/duplicate marker {marker} "
                 f"(exact lines={exact}, occurrences={substrings})")
            bad_files.add(path)
    is_core = path == CORE
    is_convention = path in [p for _, p in CONVENTIONS]
    for begin, end in PAIRS:
        if owned is not None and begin not in owned:
            continue
        starts = exact_lines(raw, begin)
        stops = exact_lines(raw, end)
        if len(starts) != len(stops) or (starts and starts[0] >= stops[0]):
            fail(f"{label(path)}: pair {begin} incomplete/out of order")
            bad_files.add(path)
            continue
        allowed = {1} if (is_core and begin == NAMES_BEGIN) else (
            {0, 1} if (is_convention and begin == RULE_BEGIN) else {0}
        )
        if len(starts) not in allowed:
            fail(f"{label(path)}: {len(starts)} block(s) {begin}; expected "
                 f"{sorted(allowed)} in this file")
            bad_files.add(path)
if not failures:
    ok("markers unique/ordered; no second copy in SKILL/conventions")


# --- 1) index regenerated in temp vs committed index ------------------------

print("== 1. deterministic index regeneration ==")
index_bytes = read(INDEX)
payload: dict | None = None
if index_bytes is not None:
    try:
        decoded = json.loads(index_bytes.decode("utf-8"))
        if not isinstance(decoded, dict):
            raise ValueError("JSON top level is not an object")
        payload = decoded
    except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
        fail(f"{label(INDEX)}: invalid JSON ({exc})")

if DIVISIONS.is_file() and GENERATOR.is_file() and payload is not None:
    try:
        divisions = payload.get("divisions")
        if not isinstance(divisions, list) or not divisions:
            raise ValueError("'divisions' field missing or invalid")
        mirror = WORK / "mirror"
        mirror.mkdir(parents=True, exist_ok=True)
        (mirror / "agents").mkdir(parents=True, exist_ok=True)
        shutil.copy2(DIVISIONS, mirror / "agents" / "divisions.json")
        copied = 0
        for division in divisions:
            source = ROOT / "agents" / str(division)
            if not source.is_dir():
                fail(f"directory of division '{division}' missing in the input copy")
                continue
            for md in sorted(source.rglob("*.md")):
                if not md.is_file():
                    continue
                target = mirror / "agents" / str(division) / md.relative_to(source)
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(md, target)
                copied += 1
        spec = importlib.util.spec_from_file_location("neogo_build_index", GENERATOR)
        if spec is None or spec.loader is None:
            raise RuntimeError("could not import build-agent-index.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        module.ROOT = mirror
        module.DIVISIONS_FILE = mirror / "agents" / "divisions.json"
        module.OUT = mirror / "agents" / "agents.index.json"
        with contextlib.redirect_stdout(io.StringIO()):
            code = module.main()
        if code != 0:
            fail(f"generator returned {code} in the temporary area")
        else:
            regenerated = module.OUT.read_bytes()
            if regenerated == index_bytes:
                ok(f"index: {len(divisions)} divisions, {copied} .md files copied, identical bytes")
            else:
                fail("regenerated index != agents/agents.index.json (diff attached)")
                show_diff("agents/agents.index.json", index_bytes, regenerated)
    except Exception as exc:  # fail closed: any regeneration error is drift
        fail(f"index regeneration failed: {type(exc).__name__}: {exc}")
else:
    fail("sources required to regenerate the index are missing")


slugs: list[str] = []
agents: list[dict] = []
if payload is not None:
    if payload.get("schema_version") != 1:
        fail("agents/agents.index.json: schema_version != 1")
    raw_agents = payload.get("agents")
    if not isinstance(raw_agents, list) or not all(isinstance(a, dict) for a in raw_agents):
        fail("agents/agents.index.json: invalid 'agents' field")
    else:
        agents = raw_agents
        slugs = [a.get("slug") for a in agents]
        if any(not isinstance(s, str) or not s for s in slugs):
            fail("agents/agents.index.json: empty/invalid slug")
        else:
            if len(set(slugs)) != len(slugs):
                fail("agents/agents.index.json: duplicate slugs")
            if slugs != sorted(slugs):
                fail("agents/agents.index.json: slugs not in ascending order")


# --- 2) rule synced in the conventions vs template ------------------------

print("== 2. convention rule (marked block) ==")
template_bytes = read(TEMPLATE) if TEMPLATE.is_file() else None
if template_bytes is None:
    fail("rule template missing/unreadable")

# A rule marker in a file the baseline does not expect = FAIL.
# Expected baseline: declared conventions, the template, and targets declared
# by the table adapters (where neogo markers/entries are expected).
expected_rule_files = {path.resolve() for _, path in CONVENTIONS}
expected_rule_files.add(TEMPLATE.resolve())
for _entry in ADAPTERS:
    if isinstance(_entry, dict) and isinstance(_entry.get("target"), str):
        _t = resolve_target(_entry["target"])
        if _t is not None:
            expected_rule_files.add(_t.resolve())
# Also include targets discovered from existing adapters (hooks/adapters).
for _item in MAPPING.values():
    _dir = _item.get("directory")
    if _dir is None:
        continue
    _tf = _dir / "target"
    if _tf.is_file():
        _lines = [l.strip() for l in _tf.read_text(encoding="utf-8", errors="replace").splitlines() if l.strip()]
        if len(_lines) == 1:
            _rt = resolve_target(_lines[0])
            if _rt is not None:
                expected_rule_files.add(_rt.resolve())
rule_scan_roots = [HOME_DIR / ".claude", HOME_DIR / ".codex",
                   HOME_DIR / ".config" / "opencode", HOME_DIR / ".gemini",
                   HOME_DIR / ".config" / "gemini"]
for scan_root in rule_scan_roots:
    if not scan_root.is_dir():
        continue
    for candidate in sorted(scan_root.rglob("*")):
        if not candidate.is_file() or candidate.resolve() in expected_rule_files:
            continue
        if scan_root.name == ".claude" and candidate.relative_to(scan_root).parts[:1] == ("projects",):
            continue  # session transcripts quote the rule; they are not an install
        try:
            raw_scan = candidate.read_bytes()
        except OSError:
            continue
        if RULE_BEGIN in raw_scan.decode("utf-8", "replace"):
            fail(f"marker {RULE_BEGIN} in a file the baseline does not expect: {label(candidate)}")
            show_diff(f"{label(candidate)} unexpected marker",
                      b"<no neogo-agent-lookup-rule marker>\n",
                      (RULE_BEGIN + "\n").encode())


def has_rule_block(path: Path) -> bool:
    if not path.is_file():
        return False
    raw = read(path) or b""
    starts = exact_lines(raw, RULE_BEGIN)
    stops = exact_lines(raw, RULE_END)
    return len(starts) == len(stops) == 1 and starts[0] < stops[0]


def convention_installed(tool: str, path: Path) -> bool:
    """Local evidence that the (tool, user) pair was installed."""
    if (tool, "user") in INSTALLED_SCOPES or has_rule_block(path):
        return True
    # A removed/divergent block is still evidence if the marker survived.
    if path.is_file() and RULE_BEGIN in (read(path) or b"").decode("utf-8", "replace"):
        return True
    return False


if not INSTALLED_SCOPES and not any(
        convention_installed(CONVENTION_TOOL.get(path, ""), path)
        for _, path in CONVENTIONS):
    na("per tool/scope install not run: conventions/adapters without local evidence are NA")
for name, path in CONVENTIONS:
    tool = CONVENTION_TOOL.get(path, "")
    installed = convention_installed(tool, path)
    if not path.is_file():
        if installed:
            fail(f"convention {name} ({label(path)}) missing after the tool install")
        else:
            na(f"convention {name}: file missing; NA until the tool is installed")
        continue
    if path in bad_files:
        continue
    if not has_rule_block(path):
        if installed:
            fail(f"convention {name}: rule block missing after the tool install")
        else:
            na(f"convention {name}: no rule block; NA until the tool is installed")
        continue
    raw = read(path)
    content = block_bytes(raw or b"", RULE_BEGIN, RULE_END, label(path)) if raw is not None else None
    if content is not None and template_bytes is not None:
        if content == template_bytes:
            ok(f"rule {name}: byte for byte identical to the template")
        else:
            fail(f"rule {name} diverges from the template (diff attached)")
            show_diff(f"rule {name} (template)", template_bytes, content)

# The import line is semantic: "@AGENTS.md" is the content of a line in the declared
# target, not a ~/@AGENTS.md file to be required as a convention.
if IMPORT_LINE_VALUE and IMPORT_TARGET is not None:
    import_path = next((p for p, tool in CONVENTION_TOOL.items()
                        if tool == IMPORT_OWNER), None)
    import_installed = ((IMPORT_OWNER, "user") in INSTALLED_SCOPES
                        or (import_path is not None
                            and convention_installed(IMPORT_OWNER, import_path))
                        or any(convention_installed(CONVENTION_TOOL.get(p, ""), p)
                               for p, _ in CONVENTIONS if IMPORT_OWNER == ""))
    raw_import = read(IMPORT_TARGET) if IMPORT_TARGET.is_file() else None
    if raw_import is None:
        if import_installed:
            fail(f"import line {IMPORT_LINE_VALUE} missing in {label(IMPORT_TARGET)}")
        else:
            na(f"import line {IMPORT_LINE_VALUE}: NA until the tool is installed")
    else:
        lines = raw_import.decode("utf-8", "replace").splitlines()
        hits = [i + 1 for i, line in enumerate(lines) if line.strip() == IMPORT_LINE_VALUE]
        if len(hits) > 1:
            fail(f"import line {IMPORT_LINE_VALUE} duplicated in {label(IMPORT_TARGET)}")
            show_diff(f"{label(IMPORT_TARGET)} import",
                      (IMPORT_LINE_VALUE + "\n").encode(),
                      ("\n".join(lines[i - 1] for i in hits) + "\n").encode())
        elif len(hits) == 1:
            ok(f"import line {IMPORT_LINE_VALUE} present in {label(IMPORT_TARGET)}")
        elif import_installed:
            fail(f"import line {IMPORT_LINE_VALUE} missing in {label(IMPORT_TARGET)}")
            show_diff(f"{label(IMPORT_TARGET)} import",
                      (IMPORT_LINE_VALUE + "\n").encode(), b"<none>\n")
        else:
            na(f"import line {IMPORT_LINE_VALUE}: missing before the sync; NA")


# --- 3) core names block vs index slugs -----------------------------------

print("== 3. core names block vs index ==")
core_bytes = read(CORE) if CORE.is_file() else None
if core_bytes is None:
    fail("persona core missing/unreadable")
elif CORE in bad_files:
    pass
else:
    content = block_bytes(core_bytes, NAMES_BEGIN, NAMES_END, label(CORE))
    if content is not None:
        actual = content.decode("utf-8", "replace").splitlines()
        if slugs and actual == slugs:
            ok(f"core: {len(slugs)} slugs in order, unique and identical to the index")
        else:
            fail("core names block != slugs derived from the index (diff attached)")
            show_diff("core names (index)", ("\n".join(slugs) + "\n").encode(), content)


# --- 4) agent description/tool outside the block in the core --------------

print("== 4. stray content in the core outside the block ==")
if core_bytes is not None:
    lines = core_bytes.decode("utf-8", "replace").splitlines(keepends=True)
    plain = [line.rstrip("\r\n") for line in lines]
    starts = [i for i, line in enumerate(plain) if line == NAMES_BEGIN]
    stops = [i for i, line in enumerate(plain) if line == NAMES_END]
    if len(starts) == len(stops) == 1 and starts[0] < stops[0]:
        outside = plain[:starts[0]] + plain[stops[0] + 1:]
        maestro = next((a for a in agents if a.get("source_path") == CORE_REL), None)
        allowed = f"description: {maestro.get('description', '')}" if maestro else None
        fm_end = next((i for i in range(1, len(plain)) if plain[i] == "---"), 0)
        cleaned = []
        for i, line in enumerate(outside):
            if allowed is not None and line == allowed and i < fm_end:
                continue  # description of the maestro's own frontmatter: allowed
            if re.match(r"^\s*(description|tools)\s*:", line):
                fail(f"core outside the block: description/tool field on line {i + 1}: {line}")
            cleaned.append(line)
        haystack = "\n".join(cleaned)
        for agent in agents:
            description = agent.get("description")
            if isinstance(description, str) and description.strip() and description in haystack:
                hit = next((i + 1 for i, line in enumerate(cleaned) if description in line), 0)
                fail(f"core outside the block: description of '{agent.get('slug')}' on line {hit}")
        tool_names = sorted({
            tool for agent in agents for tool in agent.get("tools_declared", [])
            if isinstance(tool, str) and tool
        })
        if tool_names:
            alternation = "|".join(re.escape(tool) for tool in tool_names)
            tool_re = re.compile(
                rf"(?:`({alternation})`|^\s*-\s+({alternation})\s*$)"
            )
            for i, line in enumerate(cleaned):
                if tool_re.search(line):
                    fail(f"core outside the block: agent tool on line {i + 1}: {line}")
        if not any("core outside the block" in f for f in failures):
            ok("core: no agent description/tool outside the block")


# --- 5) old section in the reference --------------------------------------

print("== 5. old section in the reference ==")
ref_bytes = read(REFERENCE) if REFERENCE.is_file() else None
if ref_bytes is None:
    fail("persona reference missing/unreadable")
else:
    ref_lines = ref_bytes.decode("utf-8", "replace").splitlines()
    known = {a.get("name") for a in agents if isinstance(a.get("name"), str)}
    known.update(s for s in slugs if isinstance(s, str))
    old_bullet = re.compile(r"^- \*\*([^*]+)\*\*\s*:\s*(.+)$")
    bad: list[tuple[int, str]] = []
    for i, line in enumerate(ref_lines):
        if "available specialist agents" in line.casefold():
            bad.append((i + 1, line))
        match = old_bullet.match(line)
        if match and match.group(1).strip() in known:
            bad.append((i + 1, line))
    if bad:
        for number, line in bad[:6]:
            fail(f"reference line {number}: old section/bullet present: {line}")
        if len(bad) > 6:
            fail(f"reference: {len(bad) - 6} more old occurrences")
    else:
        ok("reference: no 'Available Specialist Agents' and no old bullets")


# --- 6) adapters: pointers and hooks --------------------------------------

print("== 6. declared adapters (pointers and hooks) ==")
if not (ROOT / "hooks").is_dir():
    na("hooks/ does not exist: table adapters pending; pointers/hooks NA")


RELATIVE_SPECIFIER = re.compile(r'(["\'])((?:\./|\.\./)[^"\'\n]+)\1')


def declared_companions(directory: Path, report: bool = True,
                        prefix: str = "") -> tuple[set[str], dict[str, str]]:
    """Installed names declared in <adapter>/resource (no second path).

    report=False is used by the scope audit to reuse the same declaration
    without repeating diagnostics already emitted in section 6.
    """
    path = directory / (prefix + "resource")
    names: set[str] = set()
    sources: dict[str, str] = {}
    if not path.is_file():
        return names, sources
    for lineno, raw in enumerate(path.read_text(
            encoding="utf-8", errors="replace").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) != 2:
            if report:
                fail(f"{label(path)} line {lineno}: expected 'source installed-name'")
            continue
        source, installed = parts
        if (source.startswith("/") or "\\" in source
                or ".." in Path(source).parts or not (ROOT / source).is_file()):
            if report:
                fail(f"{label(path)} line {lineno}: unsafe/missing source: {source!r}; "
                     "use an existing repo-relative path")
        # Leading "_" is allowed (a package entry such as __init__.py); "." or "-" never lead.
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", installed):
            if report:
                fail(f"{label(path)} line {lineno}: invalid installed name: {installed!r}")
        elif installed in names:
            if report:
                fail(f"{label(path)} line {lineno}: duplicate installed name: {installed!r}; "
                     "a single path per companion")
        else:
            names.add(installed)
            sources[installed] = source
    if names and report:
        ok(f"{label(path)}: {len(names)} companions declared "
           "(repo-relative source, unique local name)")
    return names, sources


def expected_companion(source_rel: str, sources: dict[str, str], dest_dir: Path) -> bytes:
    """Expected companion content: the same relative rewrite as the installer."""
    source = ROOT / source_rel
    text = source.read_bytes().decode("utf-8")
    resource_map = {(ROOT / rel).resolve(): name for name, rel in sources.items()}

    def replace(match):
        quote, spec = match.group(1), match.group(2)
        resolved = (source.parent / spec).resolve()
        mapped = resource_map.get(resolved)
        if mapped is not None:
            return quote + "./" + mapped + quote
        if resolved.is_relative_to(ROOT):
            return match.group(0)
        relative = os.path.relpath(resolved, dest_dir).replace(os.sep, "/")
        if not relative.startswith("."):
            relative = "./" + relative
        return quote + relative + quote

    rewritten = RELATIVE_SPECIFIER.sub(replace, text)
    if source_rel == "agents/agents.index.json":
        # Same transformation as the installer: the installed index has no source_path.
        data = json.loads(rewritten)
        for agent in data["agents"]:
            agent.pop("source_path", None)
        rewritten = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    return rewritten.encode("utf-8")


def verify_companions(harness: str, global_target: Path,
                      names: set[str], sources: dict[str, str], base: Path) -> None:
    """A declared companion is part of the installed adapter contract."""
    for installed_name in sorted(names):
        source_rel = sources[installed_name]
        installed = base / installed_name
        if not installed.is_file():
            fail(f"adapter {harness}: companion {installed_name} missing in "
                 f"{label(base)} (declared in resource: {source_rel})")
            show_diff(f"{label(installed)}", f"copy of {source_rel}\n".encode(), b"<none>\n")
            continue
        expected = expected_companion(source_rel, sources, base)
        actual = installed.read_bytes()
        if actual != expected:
            fail(f"adapter {harness}: companion {installed_name} diverges from source "
                 f"{source_rel} (diff attached)")
            show_diff(f"{label(installed)}", expected, actual)


def own_registration_present(global_target: Path | None, registration: Path) -> bool:
    """Evidence that the target received (or had removed) this adapter's registration."""
    if global_target is None or not global_target.is_file():
        return False
    text = global_target.read_text(encoding="utf-8", errors="replace")
    if "neogo" in text.lower():
        return True
    if registration.is_file():
        lines = registration.read_text(encoding="utf-8", errors="replace").splitlines()
        if lines and lines[0].strip() and lines[0].strip() in text:
            return True
    return False


resolved_targets: dict[str, Path] = {}
for entry in ADAPTERS:
    ident = entry["id"]
    item = MAPPING.get(ident)
    if item is None:
        na(f"adapter {ident} ({entry['mode']}): PENDING/NA "
           "(local artifact not created yet; not FAIL for being absent)")
        continue
    directory = item["directory"]
    harness = directory.name
    files = contract_files(directory)
    if not files:
        na(f"adapter {ident} via {label(directory)}: PENDING/NA (no local artifacts)")
        continue
    registration = directory / "registration.block"
    target_file = directory / "target"
    companion_names, companion_sources = declared_companions(directory)
    local_names = set(companion_names)
    local_sources = set(companion_sources.values())
    for prefix in registered_prefixes(directory)[1:]:
        names_, sources_ = declared_companions(directory, prefix=prefix)
        local_names |= names_
        local_sources |= set(sources_.values())
    relative_target = ""
    if not registration.is_file() or not target_file.is_file():
        fail(f"adapter {harness}: incomplete contract (registration.block/target missing)")
    else:
        reg_lines = registration.read_text(encoding="utf-8", errors="replace").splitlines()
        if len(reg_lines) < 2 or reg_lines[0] == reg_lines[-1]:
            fail(f"adapter {harness}: invalid registration.block markers")
        target_lines = [line for line in target_file.read_text(
            encoding="utf-8", errors="replace").splitlines() if line.strip()]
        relative_target = target_lines[0] if len(target_lines) == 1 else ""
        global_target = resolve_target(relative_target)
        if global_target is None:
            fail(f"adapter {harness}: invalid destination in target: {relative_target!r}")
        else:
            resolved_targets[harness] = global_target
    for path in files:
        text = path.read_text(encoding="utf-8", errors="replace")
        for token in sorted(set(re.findall(
                r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
            low = token.lower()
            # A self-reference of the adapter itself (e.g. a local verifier) is not
            # a pointer to another CLI/index; generic for any root.
            candidate = (ROOT / token).resolve()
            if candidate.is_file() and candidate.is_relative_to(directory.resolve()):
                continue
            # Companion installed in the plugin's own directory: a local name
            # declared in resource, not a second path to the repo.
            if (not low.startswith("/")
                    and low.rsplit("/", 1)[-1] in local_names):
                continue
            # Source of a companion declared in a resource manifest: its copy is checked byte for byte.
            if token in local_sources:
                continue
            if low.endswith((".py", ".sh")):
                # The lookup CLI (in the repo or the installed copy) and the single installer;
                # the artifact core (scripts/artifacts.sh) is the CLI of the artifacts.* adapters.
                allowed = (low.endswith("agent-lookup.py") or low.endswith("install.sh")
                           or low.endswith("scripts/artifacts.sh"))
            elif low.endswith(".index.json"):
                allowed = (low == "agents/agents.index.json"
                           or low.endswith("/agents/agents.index.json"))
            else:
                continue
            if not allowed:
                fail(f"adapter {harness}: {label(path)} points to another CLI/file: {token}")
    global_target = resolved_targets.get(harness)
    adapter_installed = ((ident, entry["scope"]) in INSTALLED_SCOPES
                         or own_registration_present(global_target, registration)
                         or any((companion_base(directory, global_target) / name).is_file()
                                for name in companion_names if global_target is not None))
    if not adapter_installed:
        na(f"adapter {ident} ({entry['mode']}): PENDING/NA without local evidence "
           f"of an install in scope {entry['scope']}")
    elif registration.is_file() and relative_target and global_target is not None:
        if companion_names:
            verify_companions(harness, global_target, companion_names, companion_sources,
                              companion_base(directory, global_target))
        where = label(global_target)
        registered_raw = read(global_target) if global_target.is_file() else None
        if registered_raw is None:
            fail(f"adapter {harness}: hook missing in {where} after the tool install")
        else:
            expected = expected_payload(rendered_block(directory))
            text = registered_raw.decode("utf-8", "replace")
            structural_ok = False
            if global_target.suffix.lower() == ".json" and expected:
                try:
                    base = json.loads(text)
                    if not isinstance(base, dict):
                        raise ValueError("root is not an object")
                    structural_ok = True
                    for path, exp_entries in payload_arrays(expected):
                        event = ".".join(path)
                        actual_entries = at_path(base, path)
                        actual_entries = actual_entries if isinstance(actual_entries, list) else []
                        hits = [e for e in actual_entries
                                if any(structurally_matches(e, x) for x in exp_entries)]
                        if len(hits) != len(exp_entries) or any(
                                not any(structurally_matches(e, x) for e in hits)
                                for x in exp_entries):
                            structural_ok = False
                            fail(f"adapter {harness}: structural hook missing/duplicated in "
                                 f"{where} (event {event})")
                            shown = neogo_entries(actual_entries) or actual_entries
                            show_diff(f"{where} hook {event}",
                                      dump_json(exp_entries), dump_json(shown))
                        else:
                            ok(f"adapter {harness}: hook {event} identified by the structural "
                               f"entry in {where}")
                except (json.JSONDecodeError, UnicodeDecodeError, ValueError) as exc:
                    structural_ok = False
                    fail(f"adapter {harness}: invalid JSON in {where}: {exc}")
                    show_diff(f"{where} valid JSON", b"valid JSON\n",
                              f"invalid JSON: {exc}\n".encode())
            if not structural_ok and expected:
                reg_lines = registration.read_text(encoding="utf-8", errors="replace").splitlines()
                if global_target.suffix.lower() != ".json" and (
                        reg_lines[0] in text and reg_lines[-1] in text):
                    ok(f"adapter {harness}: registration block present in {where}")
                elif global_target.suffix.lower() != ".json":
                    fail(f"adapter {harness}: registration block missing in {where} "
                         "after the tool install")
                    show_diff(f"{where} block", ("\n".join(reg_lines) + "\n").encode(),
                              text.encode("utf-8"))
    # Companions of each extra feature (artifacts.*) installed in the home: compared byte by byte
    # like the lookup ones, when the feature is installed (the BEGIN marker of its block in its own
    # target, or any companion present). Before, only the lookup was compared.
    for prefix in registered_prefixes(directory)[1:]:
        own = resource_target(directory, prefix, global_target)
        if own is None:
            continue
        names, sources = declared_companions(directory, report=False, prefix=prefix)
        base = companion_base(directory, own, prefix=prefix)
        first = (directory / (prefix + "registration.block")).read_text(
            encoding="utf-8", errors="replace").split("\n", 1)[0]
        marker = re.search(r"\bBEGIN\s+(neogo-[A-Za-z0-9_-]+)\b", first)
        own_text = own.read_text(encoding="utf-8", errors="replace") if own.is_file() else ""
        installed = (marker is not None and re.search(
            r"\bBEGIN\s+" + re.escape(marker.group(1)) + r"\b", own_text) is not None) or any(
            (base / name).is_file() for name in names)
        if names and installed:
            verify_companions(f"{harness} ({prefix}resource)", own, names, sources, base)
    ok(f"adapter {ident} via {label(directory)} ({entry['mode']}): "
       "artifacts present, pointers checked against the table")


# --- 8) global configs: syntax, markers and hook entry -------------------
# Parse JSON/TOML with the stdlib inside this same `uvx python -` process:
# equivalent to `uvx python -c "json.load(...)"` with no second process and no network.

print("== 8. synced configurations (JSON/TOML/markers/hooks) ==")

MARKER_TOKEN = re.compile(r"\b(BEGIN|END)\s+(neogo-[A-Za-z0-9_-]+)\b", re.IGNORECASE)


def neogo_report(text: str) -> dict[str, dict[str, list[int]]]:
    found: dict[str, dict[str, list[int]]] = {}
    for lineno, line in enumerate(text.splitlines()):
        for kind, name in MARKER_TOKEN.findall(line):
            found.setdefault(name.lower(), {"BEGIN": [], "END": []})[kind.upper()].append(lineno)
    return found


def marker_name(line: str) -> str:
    match = MARKER_TOKEN.search(line)
    return match.group(2).lower() if match else ""


def registration_of(directory: Path | None):
    if directory is None:
        return None
    reg = directory / "registration.block"
    if not reg.is_file():
        return None
    raw = rendered_block(directory)
    lines = raw.decode("utf-8", "replace").splitlines(keepends=True)
    if len(lines) < 2:
        return None
    return reg, raw, lines, marker_name(lines[0])


def check_hook_command(command: str, harness: str, path: Path) -> None:
    expected = f"hook {harness} command -> repo CLI/adapter".encode()
    item = BY_DIRNAME.get(harness)
    owner_rel = label(item["directory"]) if item else f"hooks/{harness}"
    adapter_marker = f"/{owner_rel}/"
    if re.search(re.escape(str(ROOT)) + r"(?![\w.-])", command):
        fail(f"{label(path)}: hook command cites the repository: {command}")
        return
    for token in sorted(set(re.findall(r"[A-Za-z0-9_./~-]+\.(?:mjs|js|py|sh)", command))):
        low = token.lower()
        if low.endswith("/neogo-maestro-lookup/hook.mjs"):
            return  # installed copy of the adapter
        if low.endswith((".py", ".sh")):
            valid = low == "scripts/agent-lookup.py" or low.endswith("/scripts/agent-lookup.py")
        else:
            # Absolute path in the real repo or in a test copy: the adapter's declared
            # suffix is enough; do not require the same install prefix.
            valid = adapter_marker in low or low.endswith(f"/{owner_rel}/") or (
                Path(token).is_file() if not Path(token).is_absolute() else False
            )
        if valid:
            return
    fail(f"{label(path)}: hook command does not point to the expected CLI/adapter: {command}")
    show_diff(f"{label(path)} command", expected, command.encode())


# Configuration targets = declared by the adapters. Nothing fixed per id.
config_targets: dict[Path, str] = {}
target_owner: dict[Path, str] = {}
for directory in adapter_dirs():
    harness = directory.name
    target_file = directory / "target"
    if not target_file.is_file():
        continue
    entries = [line.strip() for line in target_file.read_text(
        encoding="utf-8", errors="replace").splitlines() if line.strip()]
    target = resolve_target(entries[0]) if len(entries) == 1 else None
    if target is not None:
        target_owner[target] = harness
        config_targets.setdefault(target, harness)

# Configuration surfaces of the contract (named, not by tool id):
# evaluated only if they exist and contain a neogo block/entry. The owner comes
# from the closest declared adapter.
for rel in (".claude/settings.json", ".config/opencode/opencode.json", ".codex/config.toml"):
    target = HOME_DIR / rel
    owner = next((h for p, h in target_owner.items()
                  if p == target or target.parent in p.parents), "declared")
    config_targets.setdefault(target, owner)


configs_checked = 0
for path, harness in sorted(config_targets.items(), key=lambda item: str(item[0])):
    if not path.is_file():
        continue
    raw = read(path)
    if raw is None:
        continue
    text = raw.decode("utf-8", "replace")
    suffix = path.suffix.lower()
    parsed = None
    if suffix == ".json":
        try:
            parsed = json.loads(text)  # stdlib via uvx python; no network
            ok(f"{label(path)}: JSON parseable")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            fail(f"{label(path)}: invalid JSON: {exc}")
            show_diff(f"{label(path)} valid JSON", b"valid JSON\n", f"invalid JSON: {exc}\n".encode())
    elif suffix == ".toml":
        if tomllib is None:
            fail(f"{label(path)}: tomllib unavailable to validate TOML")
            show_diff(f"{label(path)} TOML", b"tomllib available\n", b"tomllib unavailable\n")
        else:
            try:
                parsed = tomllib.loads(text)  # stdlib via uvx python; no network
                ok(f"{label(path)}: TOML parseable")
            except tomllib.TOMLDecodeError as exc:
                fail(f"{label(path)}: invalid TOML: {exc}")
                show_diff(f"{label(path)} valid TOML", b"valid TOML\n", f"invalid TOML: {exc}\n".encode())

    # Declared source first: the real surface may be a JSON entry without
    # markers, or a marked block (text/TOML/JS). Do not require a "neogo" field.
    item = BY_DIRNAME.get(harness)
    registration = registration_of(item["directory"] if item else None)
    reg, reg_raw, reg_lines, reg_name = registration if registration else (None, b"", [], "")
    payload = expected_payload(reg_raw)
    expected_entries = [entry for _, entries in payload_arrays(payload) for entry in entries]

    def relevant(entry) -> bool:
        if is_neogo_entry(entry):
            return True
        return any(structurally_matches(entry, candidate) for candidate in expected_entries)

    def relevant_entries(container) -> list:
        return [entry for entry in container if relevant(entry)] if isinstance(container, list) else []

    found = neogo_report(text)
    json_entries = []
    if suffix == ".json" and isinstance(parsed, dict):
        paths = {path for path, _ in payload_arrays(payload)} | {("plugin",), ("plugins",)}
        if isinstance(parsed.get("hooks"), dict):
            paths |= {("hooks", event) for event in parsed["hooks"]}
        # json_path, never path: path is the audited file, used right below in label(path).
        for json_path in sorted(paths):
            json_entries.extend(relevant_entries(at_path(parsed, json_path)))
    if suffix != ".json" and not found:
        continue  # no block: NA before the sync
    if suffix == ".json" and not json_entries and not found:
        continue
    configs_checked += 1

    surface = "hook entry in JSON (real hook surface)" if json_entries else "marked block"
    ok(f"{label(path)}: surface {surface}; parity across harnesses not claimed")

    # (c) exactly one occurrence of each BEGIN/END marker per file.
    for marker, positions in found.items():
        begins, ends = positions["BEGIN"], positions["END"]
        expected_marks = f"{marker}: BEGIN=1, END=1".encode()
        actual_marks = (f"{marker}: BEGIN={len(begins)} (lines {[i + 1 for i in begins]}), "
                        f"END={len(ends)} (lines {[i + 1 for i in ends]})").encode()
        if len(begins) != 1 or len(ends) != 1:
            fail(f"{label(path)}: markers {marker} partial/duplicated")
            show_diff(f"{label(path)} markers", expected_marks, actual_marks)
        elif marker == reg_name and suffix != ".json" and begins[0] >= ends[0]:
            fail(f"{label(path)}: block {marker} out of order")
            show_diff(f"{label(path)} block order", b"BEGIN before END", b"BEGIN after END")
        else:
            ok(f"{label(path)}: markers {marker} exactly once each")

    if registration is None:
        fail(f"{label(path)}: neogo block/entry without a source registration.block "
             f"in {label(BY_DIRNAME[harness]['directory']) if harness in BY_DIRNAME else harness}")
        continue

    # JSON: BEGIN/END are strings inside the neogo entry, not a contiguous text
    # block. The 1/1 count was already validated above; do not compare bytes of a
    # block that does not exist. The real identity is the structural signature below.
    if suffix == ".json":
        if reg_name in found:
            ok(f"{label(path)}: BEGIN/END of {reg_name} present as strings "
               "in the neogo entry; text block not required")
        else:
            fail(f"{label(path)}: BEGIN/END strings of {reg_name} missing in the neogo entry")
            show_diff(f"{label(path)} markers {reg_name}",
                      (f"{reg_name}: BEGIN=1, END=1\n").encode(), b"<none>\n")
    elif reg_name in found:
        # Marked block (text/TOML/JS): content byte for byte identical to the source.
        begins, ends = found[reg_name]["BEGIN"], found[reg_name]["END"]
        if len(begins) == len(ends) == 1 and begins[0] < ends[0]:
            lines = raw.splitlines(keepends=True)
            actual_content = b"".join(lines[begins[0] + 1:ends[0]])
            expected_content = "".join(reg_lines[1:-1]).encode("utf-8")
            if actual_content == expected_content:
                ok(f"{label(path)}: block identical to the registration.block of {harness}")
            else:
                fail(f"{label(path)}: block diverges from the source (diff attached)")
                show_diff(f"{label(path)} block {reg_name}", expected_content, actual_content)
    else:
        fail(f"{label(path)}: structural block {reg_name} missing")
        show_diff(f"{label(path)} block", (reg_name + "\n").encode(), b"<none>\n")

    # (d) hook entry: matcher/command and pointers, derived from the source.
    if suffix == ".json" and parsed is not None and payload:
        if not json_entries:
            fail(f"{label(path)}: neogo entry missing")
            show_diff(f"{label(path)} entry neogo", dump_json(payload), dump_json(parsed))
        for array_path, entries in payload_arrays(payload):
            if array_path in (("plugin",), ("plugins",)):
                continue
            event = ".".join(array_path)
            actual_entries = relevant_entries(at_path(parsed, array_path))
            hits = [e for e in actual_entries
                    if any(structurally_matches(e, x) for x in entries)]
            if len(hits) != len(entries) or any(
                    not any(structurally_matches(e, x) for e in hits) for x in entries):
                matcher = entries[0].get("matcher", "") if entries and isinstance(entries[0], dict) else ""
                word = "duplicated" if len(actual_entries) > len(entries) else "divergent"
                fail(f"{label(path)}: hook entry {event} {word} "
                     f"(expected matcher={matcher!r})")
                show_diff(f"{label(path)} hook {event}",
                          dump_json(entries), dump_json(actual_entries))
            else:
                ok(f"{label(path)}: hook {event} with the expected matcher/command/what")
                for expected_entry in entries:
                    for sub in (expected_entry.get("hooks", []) if isinstance(expected_entry, dict) else []):
                        if isinstance(sub, dict) and isinstance(sub.get("command"), str):
                            check_hook_command(sub["command"], harness, path)
        for key in ("plugin", "plugins"):
            expected_entries = payload.get(key) or []
            actual_entries = relevant_entries(parsed.get(key))
            hits = [e for e in actual_entries
                    if any(structurally_matches(e, x) for x in expected_entries)]
            if expected_entries and len(hits) != len(expected_entries):
                word = "duplicated" if len(actual_entries) > len(expected_entries) else "divergent"
                fail(f"{label(path)}: plugin entry {word} in {key}")
                show_diff(f"{label(path)} {key}", dump_json(expected_entries), dump_json(actual_entries))
            elif expected_entries:
                adapter_directory = BY_DIRNAME[harness]["directory"] if harness in BY_DIRNAME else ROOT / "hooks" / harness
                target_file = adapter_directory / "target"
                relative = target_file.read_text(encoding="utf-8", errors="replace").strip() if target_file.is_file() else ""
                if relative and relative not in text:
                    fail(f"{label(path)}: plugin entry does not point to {relative}")
                    show_diff(f"{label(path)} plugin", relative.encode(), b"divergent entry")
                else:
                    ok(f"{label(path)}: plugin entry points to the declared adapter")
    elif suffix == ".toml" and parsed is not None:
        hooks = parsed.get("hooks") if isinstance(parsed, dict) else None
        groups = hooks.get("PreToolUse") if isinstance(hooks, dict) else None
        commands = [h.get("command", "") for g in (groups or []) if isinstance(g, dict)
                    for h in (g.get("hooks") or []) if isinstance(h, dict)]
        installed = [c for c in commands if "neogo-maestro-lookup/hook.mjs" in c]
        # Self-contained install: the hook points to the copy, never to the repo.
        if len(installed) != 1 or str(ROOT) in text or "scripts/agent-lookup.py" in text:
            fail(f"{label(path)}: hooks.PreToolUse of the installed copy missing or referencing the repo")
            show_diff(f"{label(path)} hook PreToolUse",
                      b"hooks.PreToolUse -> node <install-dir>/hook.mjs\n", dump_json(hooks))
        else:
            ok(f"{label(path)}: hook PreToolUse points to the installed copy")

for _name, path in CONVENTIONS:
    if path.is_file() and has_rule_block(path):
        ok(f"{label(path)}: instruction convention (not a hook; no parity claimed)")

if configs_checked == 0:
    na("no neogo block/entry in global configs; JSON/TOML/hooks are NA until the tool is installed")


# --- 9) zero diff outside (tool, scope) ----------------------------------

print("== 9. write isolation per (tool, scope) ==")

# The sync is a single function in the live installer, with a single Python heredoc.
# There is no second implementation in the gate: we extract the code and run it.
FUSION = re.search(
    r'^\s*maestro_sync\s+"\$tool"\s+"\$scope"\s+1\s*$', INSTALL_TEXT, re.MULTILINE)
if FUSION is None:
    fail("install_tool() does not call maestro_sync with the (tool, scope) pair in apply mode")
else:
    ok("sync merged into install_tool(): the single path receives (tool, scope)")

SYNC_MATCH = re.search(
    r"maestro_sync\(\)\s*\{.*?uvx python -[^\n]*<<'PY'\n(.*?)\nPY\n",
    INSTALL_TEXT, re.DOTALL)
if INSTALL_TEXT.count("maestro_sync() {") != 1 or SYNC_MATCH is None:
    fail("live Python code of maestro_sync() missing/ambiguous in the installer")
    SYNC_SOURCE = ""
else:
    SYNC_SOURCE = SYNC_MATCH.group(1)
    ok("live maestro_sync() code extracted for isolated execution")


def declared_tool_scopes() -> dict[str, set[str]]:
    """(tool, scope) pairs come from tools.json; no pair is fixed in the gate."""
    raw = read(TOOLS)
    if raw is None:
        return {}
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(TOOLS)}: invalid JSON while deriving pairs ({exc})")
        return {}
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        fail(f"{label(TOOLS)}: 'tools' object missing/empty while deriving pairs")
        return {}
    pairs: dict[str, set[str]] = {}
    for ident, entry in tools.items():
        if not isinstance(ident, str) or not isinstance(entry, dict):
            fail(f"{label(TOOLS)}: invalid tool entry: {ident!r}")
            continue
        flags = entry.get("scope")
        if not isinstance(flags, dict):
            fail(f"{label(TOOLS)}: tool {ident}: invalid 'scope' field")
            continue
        scopes = {scope for scope in ("user", "project")
                  if flags.get(scope) is True}
        if scopes:
            pairs[ident] = scopes
    return pairs


def rebase(path: Path, home: Path) -> Path | None:
    try:
        return home / path.relative_to(HOME_DIR)
    except ValueError:
        fail(f"target {label(path)} cannot be rebased into the sandbox")
        return None


def snapshot(root: Path) -> dict[str, bytes]:
    result: dict[str, bytes] = {}
    for path in sorted(root.rglob("*")):
        if path.is_file() and not path.is_symlink():
            try:
                result[path.relative_to(root).as_posix()] = path.read_bytes()
            except OSError as exc:
                fail(f"sandbox {label(path)}: could not read ({exc.strerror or exc})")
    return result


def run_sync_code(source: str, home: Path, project: Path,
                  scope: str, tool: str) -> tuple[int, str, str]:
    """Runs the extracted heredoc with isolated argv/HOME; never touches the real HOME."""
    argv = ["1", str(ROOT), str(home), str(project), scope, tool]
    saved_argv, saved_home = sys.argv, os.environ.get("HOME")
    out, err = io.StringIO(), io.StringIO()
    code = 0
    try:
        sys.argv = ["maestro_sync (sandbox)"] + argv
        os.environ["HOME"] = str(home)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            try:
                exec(compile(source, "scripts/install.sh:maestro_sync", "exec"),
                     {"__name__": "__neogo_sync_sandbox__"})
            except SystemExit as exc:
                code = exc.code if isinstance(exc.code, int) else (0 if exc.code is None else 1)
    except Exception as exc:  # fail-closed: any execution error is FAIL
        code = 97
        err.write(f"{type(exc).__name__}: {exc}\n")
    finally:
        sys.argv = saved_argv
        if saved_home is None:
            os.environ.pop("HOME", None)
        else:
            os.environ["HOME"] = saved_home
    return code, out.getvalue(), err.getvalue()


def seed_canaries(home: Path, project: Path) -> set[Path]:
    """Canaries in ALL declared targets expose writes outside the pair."""
    targets: set[Path] = set()
    for _, path in CONVENTIONS:
        target = rebase(path, home)
        if target is not None:
            targets.add(target)
    if IMPORT_TARGET is not None:
        target = rebase(IMPORT_TARGET, home)
        if target is not None:
            targets.add(target)
    for entry in ADAPTERS:
        target = resolve_target(entry["target"], home, project)
        if target is None:
            fail(f"ADAPTERS table: target not resolved in the sandbox: {entry['target']!r}")
            continue
        targets.add(target)
        directory = MAPPING.get(entry["id"], {}).get("directory")
        for prefix in registered_prefixes(directory) if directory is not None else []:
            own = resource_target(directory, prefix, target, home, project)
            if own is None:
                continue
            targets.add(own)
            names, _ = declared_companions(directory, report=False, prefix=prefix)
            base_dir = companion_base(directory, own, home, project, prefix)
            targets.update(base_dir / name for name in names)
    for target in sorted(targets):
        target.parent.mkdir(parents=True, exist_ok=True)
        # Valid in its own syntax: the installer refuses to merge into an invalid JSON/TOML.
        suffix = target.suffix.lower()
        target.write_bytes(b"{}\n" if suffix == ".json"
                           else b"# canary\n" if suffix == ".toml" else b"canary\n")
    return targets


def allowed_for(ident: str, scope: str, home: Path,
                project: Path) -> tuple[set[Path], list[tuple[dict, Path, set[str], dict[str, str]]]]:
    allowed: set[Path] = set()
    selected: list[tuple[dict, Path, set[str], dict[str, str]]] = []
    adapter_scope = "repo" if scope == "project" else "user"
    if scope == "user":
        for _, path in CONVENTIONS:
            if CONVENTION_TOOL.get(path) == ident:
                target = rebase(path, home)
                if target is not None:
                    allowed.add(target)
        if ident == IMPORT_OWNER and IMPORT_TARGET is not None:
            target = rebase(IMPORT_TARGET, home)
            if target is not None:
                allowed.add(target)
    for entry in ADAPTERS:
        if entry.get("id") != ident:
            continue
        in_scope = entry.get("scope") == adapter_scope
        target = resolve_target(entry["target"], home, project)
        if target is None:
            fail(f"adapter {ident}: target not resolved in the sandbox: {entry['target']!r}")
            continue
        if in_scope:
            allowed.add(target)
        directory = MAPPING.get(ident, {}).get("directory")
        if directory is None:
            continue
        # The artifacts registration is always user scope: the installer writes it in every run.
        for prefix in [p for p in registered_prefixes(directory) or [""] if in_scope or p]:
            own = resource_target(directory, prefix, target, home, project)
            if own is None:
                fail(f"adapter {ident}: {prefix}target not resolved in the sandbox")
                continue
            allowed.add(own)
            names, sources = declared_companions(directory, report=False, prefix=prefix)
            base_dir = companion_base(directory, own, home, project, prefix)
            allowed.update(base_dir / name for name in names)
            selected.append((entry, directory, own, names, sources, base_dir, prefix))
    return allowed, selected


def verify_expected(ident: str, scope: str, base: Path, after: dict[str, bytes],
                    allowed: set[Path], selected: list[tuple[dict, Path, set[str], dict[str, str]]]) -> int:
    """Byte-identical where there is a text source; structural for JSON/hook entries."""
    checked = 0
    companions: dict[Path, tuple[str, dict[str, str]]] = {}
    for _, _, target, names, sources, base_dir, _ in selected:
        for name in names:
            companions[base_dir / name] = (sources[name], sources)
    conventions = {rebase(path, base / "home") for _, path in CONVENTIONS}
    conventions.discard(None)
    import_path = rebase(IMPORT_TARGET, base / "home") if IMPORT_TARGET is not None else None
    rule_block = ""
    if template_bytes is not None:
        rule_block = (RULE_BEGIN + "\n" + template_bytes.decode("utf-8")
                      + RULE_END + "\n")
    for path in sorted(allowed):
        rel = path.relative_to(base).as_posix()
        if rel not in after:
            continue
        data = after[rel]
        if path in companions:
            source_rel, sources = companions[path]
            expected = expected_companion(source_rel, sources, path.parent)
            if data == expected:
                checked += 1
                ok(f"({ident}, {scope}) companion {path.name}: byte for byte identical to the source")
            else:
                fail(f"({ident}, {scope}) companion {path.name} diverges from source "
                     f"{source_rel} (diff attached)")
                show_diff(f"sandbox {rel} companion", expected, data)
        elif path in conventions:
            if rule_block and rule_block.encode("utf-8") in data:
                checked += 1
                ok(f"({ident}, {scope}) convention {path.name}: block identical to the template")
            else:
                fail(f"({ident}, {scope}) convention {path.name}: rule block is not "
                     "byte-for-byte identical to the template")
                show_diff(f"sandbox {rel} rule", (rule_block + "\n").encode(), data)
        elif path == import_path:
            lines = data.decode("utf-8", "replace").splitlines()
            if IMPORT_LINE_VALUE and lines.count(IMPORT_LINE_VALUE) == 1:
                checked += 1
                ok(f"({ident}, {scope}) import {path.name}: exact line present once")
            else:
                fail(f"({ident}, {scope}) import {path.name}: line missing/duplicated")
                show_diff(f"sandbox {rel} import", (IMPORT_LINE_VALUE + "\n").encode(), data)
        else:
            # Every registration (resource) writing this target: all of their entries/blocks.
            items = [(d, pre) for _, d, t, _, _, _, pre in selected if t == path]
            if not items:
                continue
            missing = [d / (pre + "registration.block") for d, pre in items
                       if not (d / (pre + "registration.block")).is_file()]
            if missing:
                fail(f"adapter {ident}: registration.block missing for {path.name}")
                continue
            reg_raws = [rendered_block(d, base / "home", base / "project", pre) for d, pre in items]
            reg_raw = b"".join(reg_raws)
            if path.suffix.lower() == ".json":
                expected_entries = []
                paths = set()
                for one in reg_raws:
                    for array_path, entries in payload_arrays(expected_payload(one)):
                        expected_entries += entries
                        paths.add(array_path)
                try:
                    actual = json.loads(data.decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError) as exc:
                    fail(f"({ident}, {scope}) target {path.name}: invalid JSON ({exc})")
                    continue
                if not isinstance(actual, dict):
                    fail(f"({ident}, {scope}) target {path.name}: JSON root is not an object")
                    continue
                if isinstance(actual.get("hooks"), dict):
                    paths |= {("hooks", event) for event in actual["hooks"]
                              if isinstance(actual["hooks"][event], list)}
                paths |= {("plugin",), ("plugins",)}
                actual_entries = [e for array_path in sorted(paths)
                                  for e in (at_path(actual, array_path) or [])]
                ok_entries = bool(expected_entries) and len(actual_entries) == len(expected_entries) and all(
                    any(structurally_matches(e, x) for x in expected_entries)
                    for e in actual_entries)
                if ok_entries:
                    checked += 1
                    ok(f"({ident}, {scope}) target {path.name}: registration entry identical "
                       "to registration.block")
                else:
                    fail(f"({ident}, {scope}) target {path.name}: divergent registration entry")
                    show_diff(f"sandbox {rel} registration", dump_json(expected_entries),
                              dump_json(actual_entries))
            else:
                if all(one in data for one in reg_raws):
                    checked += 1
                    ok(f"({ident}, {scope}) target {path.name}: block byte for byte identical "
                       "to registration.block")
                else:
                    fail(f"({ident}, {scope}) target {path.name}: block diverges from the source")
                    show_diff(f"sandbox {rel} registration", reg_raw, data)
    return checked


TOOL_SCOPES = declared_tool_scopes()
pair_count = 0
artifact_checks = 0
if SYNC_SOURCE:
    for ident in sorted(TOOL_SCOPES):
        for scope in sorted(TOOL_SCOPES[ident]):
            pair_count += 1
            base = WORK / "scopes" / f"{ident}-{scope}"
            home, project = base / "home", base / "project"
            home.mkdir(parents=True, exist_ok=True)
            project.mkdir(parents=True, exist_ok=True)
            seed_canaries(home, project)
            before = snapshot(base)
            rc, stdout, stderr = run_sync_code(SYNC_SOURCE, home, project, scope, ident)
            if rc != 0:
                fail(f"maestro_sync({ident}, {scope}) failed with {rc}: "
                     f"{stderr.strip() or stdout.strip()}")
                continue
            after = snapshot(base)
            changed = {rel for rel in set(before) | set(after)
                       if before.get(rel) != after.get(rel)}
            allowed, selected = allowed_for(ident, scope, home, project)
            allowed_rel = {p.relative_to(base).as_posix() for p in allowed
                           if p.is_relative_to(base)}
            outside = sorted(changed - allowed_rel)
            if outside:
                fail(f"ZERO diff outside ({ident}, {scope}) violated: "
                     f"{', '.join(outside)}")
                show_diff(f"diff outside ({ident}, {scope})",
                          b"<zero changes outside the pair>\n",
                          ("\n".join(outside) + "\n").encode())
            else:
                ok(f"({ident}, {scope}): zero diff outside the pair "
                   f"({len(changed)} target(s) inside the pair)")
            artifact_checks += verify_expected(ident, scope, base, after, allowed, selected)
if pair_count == 0:
    fail("tools.json declared no (tool, scope) pair to audit")
if artifact_checks == 0:
    fail("no expected artifact/registration was verified byte for byte in the sandbox")

print("== SUMMARY ==")
for message in pending:
    print(f"  PENDING/NA: {message}")
if failures:
    noun = "problem" if len(failures) == 1 else "problems"
    print(f"RESULT: FAIL ({len(failures)} {noun}); failure diffs are on stderr")
    sys.exit(1)
print("RESULT: PASS (0 FAIL; explicit PENDING/NA where sync/adapters have not happened yet)")
PY
