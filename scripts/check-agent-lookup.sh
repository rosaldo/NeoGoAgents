#!/usr/bin/env bash
# check-agent-lookup.sh — B.4: gate determinístico de drift do lookup do Maestro.
#
# Uso:
#   ./scripts/check-agent-lookup.sh
#   NEOGO_CHECK_HOME=/tmp/casa-de-teste ./scripts/check-agent-lookup.sh
#
# Contrato (FR-8, spec §5.4-§5.5):
#   - local, determinístico, sem rede, sem escrita em arquivo auditado;
#   - o índice é REGENERADO em área temporária (cópia das entradas) e comparado
#     byte a byte com agents/agents.index.json; divergência imprime diff e FAIL;
#   - a regra efetiva nos blocos marcados das convenções é comparada byte a byte
#     com integrations/maestro-agent-lookup.rule.md;
#   - com o sync fundido em `install_tool()` (T4, único caminho de instalação),
#     a instalação é por par (tool, escopo), não global: uma convenção/adapter
#     só é exigido quando há evidência local daquele par (artefatos declarados
#     em tools.json no escopo correspondente, bloco/entry no próprio alvo ou
#     companion instalado). Tool não instalada permanece PENDENTE/NA; uma vez
#     instalada, ausência/divergência do seu próprio bloco/hook/companion/ponteiro
#     é FAIL. Descoberta continua genérica em hooks/<id>/ e integrations/<id>/;
#   - os companions declarados em <adapter>/resource são validados: fonte
#     repo-relativa existente, nome instalado sem caminho e sem segundo path;
#   - a tabela integrations/maestro-adapters.json (E.0) é iterada; os ids canonicos
#     vem de tools.json. Entrada removida, hardcode parcial de ids, alvo/escopo
#     não resolvido ou adapter divergente da tabela = FAIL com diff;
#   - blocos parciais/duplicados em qualquer arquivo auditado = FAIL imediato;
#   - isolamento escopo-agnostico (T6): o proprio codigo Python de maestro_sync()
#     e extraido do instalador vivo e executado, uma vez por par (tool, escopo)
#     derivado de tools.json, em HOME/PWD temporarios com sentinelas em TODOS os
#     alvos declarados. O diff antes/depois deve ser ZERO fora do conjunto
#     permitido daquele par; escrita em outro par e FAIL. Saida/erro/ausencia do
#     codigo vivo tambem e FAIL (fail-closed);
#   - artefatos esperados no sandbox (bloco de regra, linha de import, registro
#     do adapter e companions) sao comparados byte a byte com suas fontes;
#   - Python somente via `uvx python`. Sem instalacao de dependencias, processos
#     em segundo plano, servidor ou rede.
#
# NEOGO_CHECK_HOME é um override de LEITURA para testes em cópia temporária;
# nunca altera os globais reais. Cache do uv e arquivos gerados ficam no root
# gerenciado por artifacts.sh (NEOGO_ARTIFACT_ROOT), nunca em /tmp ad hoc.
# Códigos: 0 = PASS (com PENDENTE/NA honestos), 1 = FAIL.

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" || exit 1; pwd -P)"
ROOT="$(cd -- "$SCRIPT_DIR/.." || exit 1; pwd -P)"
HOME_DIR="${NEOGO_CHECK_HOME:-${HOME:-}}"

if [[ -z "$HOME_DIR" || ! -d "$HOME_DIR" ]]; then
  echo "FAIL: HOME indisponivel para leitura das convencoes (use NEOGO_CHECK_HOME em testes)" >&2
  exit 1
fi
if ! command -v uvx >/dev/null 2>&1; then
  echo "FAIL: uvx indisponivel; Python deve ser executado via 'uvx python'" >&2
  exit 1
fi

ARTIFACTS="$SCRIPT_DIR/artifacts.sh"
info="$("$ARTIFACTS" sandbox --label check-agent-lookup --purpose "lookup drift sandbox" 2>/dev/null)" || {
  echo "FAIL: nao foi possivel criar area de artefatos" >&2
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
except ImportError:  # Python < 3.11; um bloco TOML encontrado ainda falha fechado
    tomllib = None

sys.dont_write_bytecode = True

ROOT = Path(sys.argv[1]).resolve()
HOME_DIR = Path(sys.argv[2]).resolve()
WORK = Path(sys.argv[3]).resolve()

# Descoberta generica: qualquer id da tabela pode registrar em uma das duas
# raizes. Nenhum id/caminho e fixo; duplo registro do mesmo id = ambiguidade.
ADAPTER_ROOTS = (ROOT / "hooks", ROOT / "integrations")

NAMES_BEGIN = "<!-- BEGIN neogo-agent-names -->"
NAMES_END = "<!-- END neogo-agent-names -->"
RULE_BEGIN = "<!-- BEGIN neogo-agent-lookup-rule -->"
RULE_END = "<!-- END neogo-agent-lookup-rule -->"
PAIRS = ((NAMES_BEGIN, NAMES_END), (RULE_BEGIN, RULE_END))

INDEX = ROOT / "agents" / "agents.index.json"
DIVISIONS = ROOT / "agents" / "divisions.json"
TEMPLATE = ROOT / "integrations" / "maestro-agent-lookup.rule.md"
CORE = ROOT / "agents" / "specialized" / "agents-orchestrator.md"
REFERENCE = ROOT / "agents" / "specialized" / "agents-orchestrator.reference.md"
SKILL = ROOT / "skills" / "maestro" / "SKILL.md"
CORE_REL = "agents/specialized/agents-orchestrator.md"
GENERATOR = ROOT / "scripts" / "build-agent-index.py"

# Unico caminho de instalacao vivo: install_tool() em scripts/install.sh.
# O gate nao duplica a declaracao das convencoes: le RULE_TARGETS/IMPORT_LINE/
# IMPORT_TARGET dali, para que nao exista segunda fonte de verdade.
LIVE_INSTALLER = ROOT / "scripts" / "install.sh"
CHECKER = ROOT / "scripts" / "check-agent-lookup.sh"
INSTALL_TEXT = (LIVE_INSTALLER.read_text(encoding="utf-8", errors="replace")
                if LIVE_INSTALLER.is_file() else "")
CHECK_TEXT = CHECKER.read_text(encoding="utf-8", errors="replace") if CHECKER.is_file() else ""
ADAPTERS_TABLE = ROOT / "integrations" / "maestro-adapters.json"
TOOLS = ROOT / "integrations" / "tools.json"
ADAPTER_FIELDS = {"id", "mode", "target", "scope", "verification"}
ADAPTER_MODES = {"hook-capable", "instruction-driven"}
ADAPTER_SCOPES = {"user", "repo"}

setup_errors: list[str] = []
CONVENTION_TOOL: dict[Path, str] = {}

# Convencoes vem de RULE_TARGETS (dict tool -> caminho relativo ao HOME).
# Nao capturar IMPORT_LINE ("@AGENTS.md") como arquivo: e uma linha dentro de
# um arquivo, avaliada separadamente abaixo.
def declared_conventions() -> tuple[tuple[str, Path], ...]:
    match = re.search(r"^\s*RULE_TARGETS\s*=\s*\{(.*?)^\s*\}", INSTALL_TEXT,
                      re.MULTILINE | re.DOTALL)
    pairs = re.findall(
        r'[\'"]([a-z0-9-]+)[\'"]\s*:\s*[\'"]([^"\']+)[\'"]',
        match.group(1)) if match else []
    if not pairs:
        setup_errors.append(
            "scripts/install.sh: RULE_TARGETS ausente/vazio; restaure a "
            "declaracao das convencoes no instalador vivo")
        return ()
    result: list[tuple[str, Path]] = []
    for tool, rel in pairs:
        if rel.startswith("/") or ".." in Path(rel).parts or "\\" in rel:
            setup_errors.append(
                f"scripts/install.sh: alvo de convencao inseguro para {tool}: {rel!r}")
            continue
        target = HOME_DIR / rel
        CONVENTION_TOOL[target] = tool
        result.append((f"convencao {tool}: {rel}", target))
    return tuple(result)


CONVENTIONS = declared_conventions()

IMPORT_LINE_VALUE = ""
_match = re.search(r'^\s*IMPORT_LINE\s*=\s*[\'"]([^\'"]+)[\'"]', INSTALL_TEXT, re.MULTILINE)
if _match:
    IMPORT_LINE_VALUE = _match.group(1)
else:
    setup_errors.append("scripts/install.sh: IMPORT_LINE ausente; restaure a linha de import")
IMPORT_TARGET = None
_match = re.search(r'^\s*IMPORT_TARGET\s*=\s*[\'"]([^\'"]+)[\'"]', INSTALL_TEXT, re.MULTILINE)
if _match and not (_match.group(1).startswith("/")
                   or ".." in Path(_match.group(1)).parts):
    IMPORT_TARGET = HOME_DIR / _match.group(1)
elif _match:
    setup_errors.append(f"scripts/install.sh: IMPORT_TARGET inseguro: {_match.group(1)!r}")
else:
    setup_errors.append("scripts/install.sh: IMPORT_TARGET ausente; restaure o alvo do import")
# O import e escrito pelo instalador apenas para uma tool, no mesmo bloco que
# usa IMPORT_TARGET. Descobrir o dono no proprio instalador (sem id fixo no gate).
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
    print(f"PENDENTE {message}")
    pending.append(message)


def show_diff(name: str, expected: bytes, actual: bytes, limit: int = 60) -> None:
    left = expected.decode("utf-8", "replace").splitlines()
    right = actual.decode("utf-8", "replace").splitlines()
    lines = list(
        difflib.unified_diff(
            left, right, fromfile=name, tofile=name + " (atual)", lineterm=""
        )
    )
    print(f"--- diff {name} ---", file=sys.stderr)
    for line in lines[:limit]:
        print(line, file=sys.stderr)
    if len(lines) > limit:
        print(f"... {len(lines) - limit} linhas de diff omitidas", file=sys.stderr)


def read(path: Path) -> bytes | None:
    try:
        return path.read_bytes()
    except OSError as exc:
        fail(f"nao foi possivel ler {label(path)}: {exc.strerror or exc}")
        return None


# Mesma gramatica de resolve_target() do instalador (FR-12/E.0):
# sem prefixo ou ~/ -> HOME; repo: -> raiz do repo; sem '..', barra inicial ou '\'.
# As raizes sao parametros para que o mesmo parsedor sirva ao sandbox por par.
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
    """Os ids canonicos vem de tools.json; nenhum id e fixo no gate."""
    raw = read(TOOLS)
    if raw is None:
        return []
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(TOOLS)}: JSON invalido ({exc})")
        return []
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        fail(f"{label(TOOLS)}: objeto 'tools' ausente ou vazio")
        return []
    return sorted(tools)


def load_adapters() -> list[dict]:
    """Valida a tabela E.0: 16 entradas canonicas, campos, alvos e escopos."""
    raw = read(ADAPTERS_TABLE)
    if raw is None:
        return []
    try:
        table = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(ADAPTERS_TABLE)}: JSON invalido ({exc})")
        return []
    if not isinstance(table, list) or not table:
        fail(f"{label(ADAPTERS_TABLE)}: nao e uma lista de entradas")
        return []
    canonical = canonical_ids()
    ids: set[str] = set()
    targets: set[Path] = set()
    for position, entry in enumerate(table, 1):
        where = f"tabela ADAPTERS entrada {position}"
        if not isinstance(entry, dict) or set(entry) != ADAPTER_FIELDS:
            fail(f"{where}: campos obrigatorios ausentes ou extras")
            continue
        ident, mode, alvo, scope, verification = (
            entry["id"], entry["mode"], entry["target"], entry["scope"],
            entry["verification"])
        if not isinstance(ident, str) or not re.fullmatch(r"[a-z][a-z0-9-]*", ident):
            fail(f"{where}: id invalido: {ident!r}")
            continue
        if ident in ids:
            fail(f"tabela ADAPTERS: id duplicado {ident}")
            continue
        ids.add(ident)
        if mode not in ADAPTER_MODES:
            fail(f"tabela ADAPTERS adapter {ident}: modo invalido {mode!r}; "
                 "use hook-capable ou instruction-driven")
        if not isinstance(verification, str) or not verification.strip():
            fail(f"tabela ADAPTERS adapter {ident}: verification ausente")
        if not isinstance(alvo, str):
            fail(f"tabela ADAPTERS adapter {ident}: alvo invalido")
            continue
        target = resolve_target(alvo)
        if target is None:
            fail(f"tabela ADAPTERS adapter {ident}: alvo nao resolvido: {alvo!r}")
            continue
        expected_scope = "repo" if alvo.startswith("repo:") else "user"
        if scope != expected_scope:
            fail(f"tabela ADAPTERS adapter {ident}: escopo {scope!r} "
                 f"incoerente com alvo {alvo!r}")
        if target in targets:
            fail(f"tabela ADAPTERS: alvo duplicado {alvo}")
        targets.add(target)
    if canonical:
        missing, extra = sorted(set(canonical) - ids), sorted(ids - set(canonical))
        if sorted(ids) != canonical:
            fail(f"tabela ADAPTERS divergente de tools.json "
                 f"(tabela={len(ids)}, canonicos={len(canonical)}, "
                 f"faltam={missing}, extras={extra})")
            show_diff("integrations/maestro-adapters.json ids",
                      dump_json(canonical), dump_json(sorted(ids)))
    return table


CANONICAL = canonical_ids()
ADAPTERS = load_adapters()
HARNESSES = tuple(entry["id"] for entry in ADAPTERS
                  if isinstance(entry, dict) and isinstance(entry.get("id"), str))
TABLE_IDS = set(HARNESSES)


def installed_scopes() -> set[tuple[str, str]]:
    """Pares (tool, escopo) com evidencia local de instalacao em tools.json.

    Os destinos de `tools.json` sao a unica fonte de verdade: para cada template
    `dest[scope]`, a raiz e HOME (user) ou o repo (repo). Um diretorio com
    artefatos instalados, ou um arquivo destino, e evidencia suficiente. Nenhum
    id de tool e escrito aqui.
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
                # Parte fixa antes do primeiro placeholder identifica o alvo
                # independentemente do slug gerado.
                fixed = template.split("{", 1)[0].rstrip("/")
                if not fixed or fixed.startswith("/") or ".." in Path(fixed).parts:
                    continue
                path = root / fixed
                if path.is_file() or (path.is_dir() and any(path.rglob("*"))):
                    found.add((ident, scope))
    return found


INSTALLED_SCOPES = installed_scopes()


def check_static_hardcode() -> None:
    """Falha se o gate trouxer lista literal parcial de ids canonicos."""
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
                fail(f"{where} linha {lineno}: hardcode parcial de ids {hits}; "
                     "iterar integrations/maestro-adapters.json")
                show_diff(f"{where}: hardcode de ids", b"tabela ADAPTERS (sem ids fixos)\n",
                          (line + "\n").encode("utf-8", "replace"))
        for match in assignment.finditer(text):
            hits = sorted(set(token for token in
                              re.findall(r"['\"]([A-Za-z0-9][A-Za-z0-9._-]*)['\"]",
                                         match.group(1)) if token in canonical))
            if 0 < len(hits) < len(canonical):
                fail(f"{where}: lista fixa de ids {hits}; use a tabela ADAPTERS")
                show_diff(f"{where}: lista fixa de ids",
                          b"tabela ADAPTERS (sem ids fixos)\n",
                          (match.group(0) + "\n").encode("utf-8", "replace"))


def tracked_files() -> set[Path]:
    """Arquivos do repo (versionados ou novos nao ignorados); saida gerada pelo
    conversor (gitignored, ex.: integrations/<tool>/agents/) nao e contrato do adapter."""
    try:
        listed = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-co", "--exclude-standard", "-z"],
            check=True, capture_output=True).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.CalledProcessError):
        return set()  # sem git (copia exportada): nenhum filtro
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
    """Onde o instalador grava os companions: install-dir do adapter ou ao lado do alvo."""
    spec = install_spec(directory, prefix)
    base = resolve_target(spec, home, project) if spec else None
    return base if base is not None else target.parent


def rendered_block(directory: Path, home: Path = HOME_DIR, project: Path = ROOT,
                   prefix: str = "") -> bytes:
    """registration.block como o instalador grava: placeholder -> diretorio instalado."""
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
    """Diretorios candidatos: possuem target e/ou registration.block, em qualquer raiz."""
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
    """Mapeia hooks/<id>/ ou integrations/<id>/ a uma entrada da tabela."""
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
            fail(f"adapter {directory.name}: alvo {lines if len(lines) != 1 else lines[0]!r} "
                 "divergente da tabela ADAPTERS")
            continue
        ident = entry["id"]
        if directory.name in TABLE_IDS and directory.name != ident:
            fail(f"adapter {directory.name}: alvo diverge da entrada {directory.name} "
                 "da tabela ADAPTERS")
        if ident in mapping:
            fail(f"adapter {ident}: registro ambiguo em {label(mapping[ident]['directory'])} "
                 f"e {label(directory)}; use apenas uma raiz por id")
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
    """Identidade da entry: matcher/what e comandos, sem depender de marcadores."""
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
        fail(f"{what}: par de marcadores ausente/duplicado/fora de ordem "
             f"(BEGIN={len(starts)}, END={len(stops)})")
        return None
    return "".join(lines[starts[0] + 1:stops[0]]).encode("utf-8")


# --- 0) tabela ADAPTERS e ausencia de hardcode parcial ----------------------

print("== 0. tabela ADAPTERS (E.0) ==")
check_static_hardcode()
if ADAPTERS and len(ADAPTERS) == len(CANONICAL) and not any(
        "tabela ADAPTERS" in message for message in failures):
    ok(f"tabela ADAPTERS: {len(ADAPTERS)} entradas, ids/escopos/alvos validados "
       "contra tools.json; nenhum id fixo no gate")
MAPPING = discover_from_table()
# Alvos de configuracao sao nomeados pelo diretorio do adapter (ex.: hooks/claude),
# que pode divergir do id canonico (claude-code): indice tambem por nome de diretorio.
BY_DIRNAME = {item["directory"].name: item for item in MAPPING.values()}

# --- 7) marcadores parciais/duplicados em qualquer arquivo auditado ---------

print("== 7. marcadores (parcial/duplicado/segunda copia) ==")
adapters_existing = [p for directory in adapter_dirs() for p in contract_files(directory)]
audited = [INDEX, TEMPLATE, CORE, REFERENCE, SKILL]
audited += [path for _, path in CONVENTIONS if path.is_file()]
audited += adapters_existing
bad_files: set[Path] = set()

# Em registration.block os unicos marcadores estruturais sao a primeira e a
# ultima linha; marcadores de regra citados dentro do conteudo sao documentacao
# (nao um bloco) e nao podem gerar falso positivo de "marcador parcial".
adapter_owned: dict[Path, set[str]] = {}
for directory in adapter_dirs():
    reg = directory / "registration.block"
    if reg.is_file():
        lines = reg.read_text(encoding="utf-8", errors="replace").splitlines()
        if len(lines) >= 2:
            owned = {lines[0].rstrip(), lines[-1].rstrip()}
            adapter_owned[reg] = owned
            # O par estrutural do proprio registration.block e unico: duplicar
            # BEGIN/END e fail closed mesmo antes de qualquer sincronizacao.
            for marker in owned:
                exact, substrings = marker_report(reg, marker)
                if exact != 1 or substrings != 1:
                    fail(f"{label(reg)}: marcador estrutural {marker} duplicado/parcial "
                         f"(linhas exatas={exact}, ocorrencias={substrings})")
                    show_diff(f"{label(reg)} {marker}", (marker + "\n").encode(),
                              (f"exatas={exact}, ocorrencias={substrings}\n").encode())
            for marker in (NAMES_BEGIN, NAMES_END, RULE_BEGIN, RULE_END):
                _exact, substrings = marker_report(reg, marker)
                if substrings > 1:
                    fail(f"{label(reg)}: marcador {marker} duplicado "
                         f"(ocorrencias={substrings})")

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
            fail(f"{label(path)}: marcador parcial/duplicado {marker} "
                 f"(linhas exatas={exact}, ocorrencias={substrings})")
            bad_files.add(path)
    is_core = path == CORE
    is_convention = path in [p for _, p in CONVENTIONS]
    for begin, end in PAIRS:
        if owned is not None and begin not in owned:
            continue
        starts = exact_lines(raw, begin)
        stops = exact_lines(raw, end)
        if len(starts) != len(stops) or (starts and starts[0] >= stops[0]):
            fail(f"{label(path)}: par {begin} incompleto/desordenado")
            bad_files.add(path)
            continue
        allowed = {1} if (is_core and begin == NAMES_BEGIN) else (
            {0, 1} if (is_convention and begin == RULE_BEGIN) else {0}
        )
        if len(starts) not in allowed:
            fail(f"{label(path)}: {len(starts)} bloco(s) {begin}; esperado "
                 f"{sorted(allowed)} neste arquivo")
            bad_files.add(path)
if not failures:
    ok("marcadores unicos/ordenados; nenhuma segunda copia em SKILL/convencoes")


# --- 1) indice regenerado em temp vs indice commitado -----------------------

print("== 1. regeneracao deterministica do indice ==")
index_bytes = read(INDEX)
payload: dict | None = None
if index_bytes is not None:
    try:
        decoded = json.loads(index_bytes.decode("utf-8"))
        if not isinstance(decoded, dict):
            raise ValueError("topo do JSON nao e objeto")
        payload = decoded
    except (UnicodeDecodeError, json.JSONDecodeError, ValueError) as exc:
        fail(f"{label(INDEX)}: JSON invalido ({exc})")

if DIVISIONS.is_file() and GENERATOR.is_file() and payload is not None:
    try:
        divisions = payload.get("divisions")
        if not isinstance(divisions, list) or not divisions:
            raise ValueError("campo 'divisions' ausente ou invalido")
        mirror = WORK / "mirror"
        mirror.mkdir(parents=True, exist_ok=True)
        (mirror / "agents").mkdir(parents=True, exist_ok=True)
        shutil.copy2(DIVISIONS, mirror / "agents" / "divisions.json")
        copied = 0
        for division in divisions:
            source = ROOT / "agents" / str(division)
            if not source.is_dir():
                fail(f"diretorio da divisao '{division}' ausente na copia de entrada")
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
            raise RuntimeError("nao foi possivel importar build-agent-index.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        module.ROOT = mirror
        module.DIVISIONS_FILE = mirror / "agents" / "divisions.json"
        module.OUT = mirror / "agents" / "agents.index.json"
        with contextlib.redirect_stdout(io.StringIO()):
            code = module.main()
        if code != 0:
            fail(f"gerador retornou {code} na area temporaria")
        else:
            regenerated = module.OUT.read_bytes()
            if regenerated == index_bytes:
                ok(f"indice: {len(divisions)} divisoes, {copied} arquivos .md copiados, bytes identicos")
            else:
                fail("indice regenerado != agents/agents.index.json (diff anexo)")
                show_diff("agents/agents.index.json", index_bytes, regenerated)
    except Exception as exc:  # falha fechada: qualquer erro de regeneracao e drift
        fail(f"regeneracao do indice falhou: {type(exc).__name__}: {exc}")
else:
    fail("fontes necessarias ausentes para regenerar o indice")


slugs: list[str] = []
agents: list[dict] = []
if payload is not None:
    if payload.get("schema_version") != 1:
        fail("agents/agents.index.json: schema_version != 1")
    raw_agents = payload.get("agents")
    if not isinstance(raw_agents, list) or not all(isinstance(a, dict) for a in raw_agents):
        fail("agents/agents.index.json: campo 'agents' invalido")
    else:
        agents = raw_agents
        slugs = [a.get("slug") for a in agents]
        if any(not isinstance(s, str) or not s for s in slugs):
            fail("agents/agents.index.json: slug vazio/invalido")
        else:
            if len(set(slugs)) != len(slugs):
                fail("agents/agents.index.json: slugs duplicados")
            if slugs != sorted(slugs):
                fail("agents/agents.index.json: slugs fora de ordem crescente")


# --- 2) regra sincronizada nas convencoes vs template -----------------------

print("== 2. regra das convencoes (bloco marcado) ==")
template_bytes = read(TEMPLATE) if TEMPLATE.is_file() else None
if template_bytes is None:
    fail("template da regra ausente/ilegivel")

# Marcador de regra em arquivo nao previsto pelo baseline = FAIL.
# Baseline previsto: convencoes declaradas, template, e alvos declarados
# pelos adapters da tabela (onde marcadores/entry neogo sao esperados).
expected_rule_files = {path.resolve() for _, path in CONVENTIONS}
expected_rule_files.add(TEMPLATE.resolve())
for _entry in ADAPTERS:
    if isinstance(_entry, dict) and isinstance(_entry.get("target"), str):
        _t = resolve_target(_entry["target"])
        if _t is not None:
            expected_rule_files.add(_t.resolve())
# Tambem incluir alvos descobertos por adapters existentes (hooks/integrations).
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
            continue  # transcripts de sessao citam a regra; nao sao instalacao
        try:
            raw_scan = candidate.read_bytes()
        except OSError:
            continue
        if RULE_BEGIN in raw_scan.decode("utf-8", "replace"):
            fail(f"marcador {RULE_BEGIN} em arquivo nao previsto pelo baseline: {label(candidate)}")
            show_diff(f"{label(candidate)} marcador inesperado",
                      b"<sem marcador neogo-agent-lookup-rule>\n",
                      (RULE_BEGIN + "\n").encode())


def has_rule_block(path: Path) -> bool:
    if not path.is_file():
        return False
    raw = read(path) or b""
    starts = exact_lines(raw, RULE_BEGIN)
    stops = exact_lines(raw, RULE_END)
    return len(starts) == len(stops) == 1 and starts[0] < stops[0]


def convention_installed(tool: str, path: Path) -> bool:
    """Evidencia local de que o par (tool, user) foi instalado."""
    if (tool, "user") in INSTALLED_SCOPES or has_rule_block(path):
        return True
    # Bloco removido/divergente ainda e evidencia se o marcador sobreviveu.
    if path.is_file() and RULE_BEGIN in (read(path) or b"").decode("utf-8", "replace"):
        return True
    return False


if not INSTALLED_SCOPES and not any(
        convention_installed(CONVENTION_TOOL.get(path, ""), path)
        for _, path in CONVENTIONS):
    na("instalacao por tool/escopo nao executada: convencoes/adapters sem evidencia local sao NA")
for name, path in CONVENTIONS:
    tool = CONVENTION_TOOL.get(path, "")
    installed = convention_installed(tool, path)
    if not path.is_file():
        if installed:
            fail(f"convencao {name} ({label(path)}) ausente apos instalacao da tool")
        else:
            na(f"convencao {name}: arquivo ausente; NA ate instalacao da tool")
        continue
    if path in bad_files:
        continue
    if not has_rule_block(path):
        if installed:
            fail(f"convencao {name}: bloco de regra ausente apos instalacao da tool")
        else:
            na(f"convencao {name}: sem bloco de regra; NA ate instalacao da tool")
        continue
    raw = read(path)
    content = block_bytes(raw or b"", RULE_BEGIN, RULE_END, label(path)) if raw is not None else None
    if content is not None and template_bytes is not None:
        if content == template_bytes:
            ok(f"regra {name}: byte a byte identica ao template")
        else:
            fail(f"regra {name} divergente do template (diff anexo)")
            show_diff(f"regra {name} (template)", template_bytes, content)

# A linha de import e semantica: "@AGENTS.md" e conteudo de uma linha no alvo
# declarado, nao um arquivo ~/@AGENTS.md a ser exigido como convencao.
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
            fail(f"linha de import {IMPORT_LINE_VALUE} ausente em {label(IMPORT_TARGET)}")
        else:
            na(f"linha de import {IMPORT_LINE_VALUE}: NA ate instalacao da tool")
    else:
        lines = raw_import.decode("utf-8", "replace").splitlines()
        hits = [i + 1 for i, line in enumerate(lines) if line.strip() == IMPORT_LINE_VALUE]
        if len(hits) > 1:
            fail(f"linha de import {IMPORT_LINE_VALUE} duplicada em {label(IMPORT_TARGET)}")
            show_diff(f"{label(IMPORT_TARGET)} import",
                      (IMPORT_LINE_VALUE + "\n").encode(),
                      ("\n".join(lines[i - 1] for i in hits) + "\n").encode())
        elif len(hits) == 1:
            ok(f"linha de import {IMPORT_LINE_VALUE} presente em {label(IMPORT_TARGET)}")
        elif import_installed:
            fail(f"linha de import {IMPORT_LINE_VALUE} ausente em {label(IMPORT_TARGET)}")
            show_diff(f"{label(IMPORT_TARGET)} import",
                      (IMPORT_LINE_VALUE + "\n").encode(), b"<nenhuma>\n")
        else:
            na(f"linha de import {IMPORT_LINE_VALUE}: ausente antes do sync; NA")


# --- 3) bloco de nomes do core vs slugs do indice ---------------------------

print("== 3. bloco de nomes do core vs indice ==")
core_bytes = read(CORE) if CORE.is_file() else None
if core_bytes is None:
    fail("core da persona ausente/ilegivel")
elif CORE in bad_files:
    pass
else:
    content = block_bytes(core_bytes, NAMES_BEGIN, NAMES_END, label(CORE))
    if content is not None:
        actual = content.decode("utf-8", "replace").splitlines()
        if slugs and actual == slugs:
            ok(f"core: {len(slugs)} slugs em ordem, unicos e identicos ao indice")
        else:
            fail("bloco de nomes do core != slugs derivados do indice (diff anexo)")
            show_diff("nomes do core (indice)", ("\n".join(slugs) + "\n").encode(), content)


# --- 4) descricao/ferramenta de agente fora do bloco no core ----------------

print("== 4. conteudo indevido no core fora do bloco ==")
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
                continue  # description do proprio frontmatter do maestro: permitida
            if re.match(r"^\s*(description|tools)\s*:", line):
                fail(f"core fora do bloco: campo de descricao/ferramenta na linha {i + 1}: {line}")
            cleaned.append(line)
        haystack = "\n".join(cleaned)
        for agent in agents:
            description = agent.get("description")
            if isinstance(description, str) and description.strip() and description in haystack:
                hit = next((i + 1 for i, line in enumerate(cleaned) if description in line), 0)
                fail(f"core fora do bloco: descricao de '{agent.get('slug')}' na linha {hit}")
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
                    fail(f"core fora do bloco: ferramenta de agente na linha {i + 1}: {line}")
        if not any("core fora do bloco" in f for f in failures):
            ok("core: nenhuma descricao/ferramenta de agente fora do bloco")


# --- 5) secao antiga na reference -----------------------------------------

print("== 5. secao antiga na reference ==")
ref_bytes = read(REFERENCE) if REFERENCE.is_file() else None
if ref_bytes is None:
    fail("reference da persona ausente/ilegivel")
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
            fail(f"reference linha {number}: secao/bullet antigo presente: {line}")
        if len(bad) > 6:
            fail(f"reference: mais {len(bad) - 6} ocorrencias antigas")
    else:
        ok("reference: sem 'Available Specialist Agents' e sem bullets antigos")


# --- 6) adapters: ponteiros e hooks ----------------------------------------

print("== 6. adapters declarados (ponteiros e hooks) ==")
if not (ROOT / "hooks").is_dir():
    na("hooks/ nao existe: adapters da tabela pendentes; ponteiros/hooks NA")


RELATIVE_SPECIFIER = re.compile(r'(["\'])((?:\./|\.\./)[^"\'\n]+)\1')


def declared_companions(directory: Path, report: bool = True,
                        prefix: str = "") -> tuple[set[str], dict[str, str]]:
    """Nomes instalados declarados em <adapter>/resource (sem segundo caminho).

    report=False e usado pela auditoria de escopo para reutilizar a mesma
    declaracao sem duplicar diagnosticos ja emitidos na secao 6.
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
                fail(f"{label(path)} linha {lineno}: esperado 'origem nome-instalado'")
            continue
        source, installed = parts
        if (source.startswith("/") or "\\" in source
                or ".." in Path(source).parts or not (ROOT / source).is_file()):
            if report:
                fail(f"{label(path)} linha {lineno}: fonte insegura/ausente: {source!r}; "
                     "use um caminho repo-relativo existente")
        # Leading "_" is allowed (a package entry such as __init__.py); "." or "-" never lead.
        if not re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_.-]*", installed):
            if report:
                fail(f"{label(path)} linha {lineno}: nome instalado invalido: {installed!r}")
        elif installed in names:
            if report:
                fail(f"{label(path)} linha {lineno}: nome instalado duplicado: {installed!r}; "
                     "um unico caminho por companion")
        else:
            names.add(installed)
            sources[installed] = source
    if names and report:
        ok(f"{label(path)}: {len(names)} companions declarados "
           "(fonte repo-relativa, nome local unico)")
    return names, sources


def expected_companion(source_rel: str, sources: dict[str, str], dest_dir: Path) -> bytes:
    """Conteudo esperado do companion: mesma reescrita relativa do instalador."""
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
        # Mesma transformacao do instalador: o indice instalado nao leva source_path.
        data = json.loads(rewritten)
        for agent in data["agents"]:
            agent.pop("source_path", None)
        rewritten = json.dumps(data, ensure_ascii=False, indent=2) + "\n"
    return rewritten.encode("utf-8")


def verify_companions(harness: str, global_target: Path,
                      names: set[str], sources: dict[str, str], base: Path) -> None:
    """Companion declarado e parte do contrato do adapter instalado."""
    for installed_name in sorted(names):
        source_rel = sources[installed_name]
        installed = base / installed_name
        if not installed.is_file():
            fail(f"adapter {harness}: companion {installed_name} ausente em "
                 f"{label(base)} (declarado em resource: {source_rel})")
            show_diff(f"{label(installed)}", f"copia de {source_rel}\n".encode(), b"<nenhuma>\n")
            continue
        expected = expected_companion(source_rel, sources, base)
        actual = installed.read_bytes()
        if actual != expected:
            fail(f"adapter {harness}: companion {installed_name} divergente da fonte "
                 f"{source_rel} (diff anexo)")
            show_diff(f"{label(installed)}", expected, actual)


def own_registration_present(global_target: Path | None, registration: Path) -> bool:
    """Evidencia de que o alvo recebeu (ou teve removido) o registro deste adapter."""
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
        na(f"adapter {ident} ({entry['mode']}): PENDENTE/NA "
           "(artefato local ainda nao criado; nao FAIL por ausencia)")
        continue
    directory = item["directory"]
    harness = directory.name
    files = contract_files(directory)
    if not files:
        na(f"adapter {ident} via {label(directory)}: PENDENTE/NA (sem artefatos locais)")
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
        fail(f"adapter {harness}: contrato incompleto (registration.block/target ausente)")
    else:
        reg_lines = registration.read_text(encoding="utf-8", errors="replace").splitlines()
        if len(reg_lines) < 2 or reg_lines[0] == reg_lines[-1]:
            fail(f"adapter {harness}: marcadores de registration.block invalidos")
        target_lines = [line for line in target_file.read_text(
            encoding="utf-8", errors="replace").splitlines() if line.strip()]
        relative_target = target_lines[0] if len(target_lines) == 1 else ""
        global_target = resolve_target(relative_target)
        if global_target is None:
            fail(f"adapter {harness}: destino invalido em target: {relative_target!r}")
        else:
            resolved_targets[harness] = global_target
    for path in files:
        text = path.read_text(encoding="utf-8", errors="replace")
        for token in sorted(set(re.findall(
                r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
            low = token.lower()
            # Autorreferencia do proprio adapter (ex.: verificador local) nao e
            # ponteiro para outro CLI/indice; genérico para qualquer raiz.
            candidate = (ROOT / token).resolve()
            if candidate.is_file() and candidate.is_relative_to(directory.resolve()):
                continue
            # Companion instalado no mesmo diretorio do plugin: nome local
            # declarado em resource, nao um segundo caminho para o repo.
            if (not low.startswith("/")
                    and low.rsplit("/", 1)[-1] in local_names):
                continue
            # Source of a companion declared in a resource manifest: its copy is checked byte a byte.
            if token in local_sources:
                continue
            if low.endswith((".py", ".sh")):
                # O CLI de lookup (no repo ou copia instalada) e o instalador unico;
                # the artifact core (scripts/artifacts.sh) is the CLI of the artifacts.* adapters.
                allowed = (low.endswith("agent-lookup.py") or low.endswith("install.sh")
                           or low.endswith("scripts/artifacts.sh"))
            elif low.endswith(".index.json"):
                allowed = (low == "agents/agents.index.json"
                           or low.endswith("/agents/agents.index.json"))
            else:
                continue
            if not allowed:
                fail(f"adapter {harness}: {label(path)} aponta para outro CLI/arquivo: {token}")
    global_target = resolved_targets.get(harness)
    adapter_installed = ((ident, entry["scope"]) in INSTALLED_SCOPES
                         or own_registration_present(global_target, registration)
                         or any((companion_base(directory, global_target) / name).is_file()
                                for name in companion_names if global_target is not None))
    if not adapter_installed:
        na(f"adapter {ident} ({entry['mode']}): PENDENTE/NA sem evidencia local "
           f"de instalacao no escopo {entry['scope']}")
    elif registration.is_file() and relative_target and global_target is not None:
        if companion_names:
            verify_companions(harness, global_target, companion_names, companion_sources,
                              companion_base(directory, global_target))
        where = label(global_target)
        registered_raw = read(global_target) if global_target.is_file() else None
        if registered_raw is None:
            fail(f"adapter {harness}: hook ausente em {where} apos instalacao da tool")
        else:
            expected = expected_payload(rendered_block(directory))
            text = registered_raw.decode("utf-8", "replace")
            structural_ok = False
            if global_target.suffix.lower() == ".json" and expected:
                try:
                    base = json.loads(text)
                    if not isinstance(base, dict):
                        raise ValueError("raiz nao e objeto")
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
                            fail(f"adapter {harness}: hook estrutural ausente/duplicado em "
                                 f"{where} (evento {event})")
                            shown = neogo_entries(actual_entries) or actual_entries
                            show_diff(f"{where} hook {event}",
                                      dump_json(exp_entries), dump_json(shown))
                        else:
                            ok(f"adapter {harness}: hook {event} identificado pela entry "
                               f"estrutural em {where}")
                except (json.JSONDecodeError, UnicodeDecodeError, ValueError) as exc:
                    structural_ok = False
                    fail(f"adapter {harness}: JSON invalido em {where}: {exc}")
                    show_diff(f"{where} JSON valido", b"JSON valido\n",
                              f"JSON invalido: {exc}\n".encode())
            if not structural_ok and expected:
                reg_lines = registration.read_text(encoding="utf-8", errors="replace").splitlines()
                if global_target.suffix.lower() != ".json" and (
                        reg_lines[0] in text and reg_lines[-1] in text):
                    ok(f"adapter {harness}: bloco de registro presente em {where}")
                elif global_target.suffix.lower() != ".json":
                    fail(f"adapter {harness}: bloco de registro ausente em {where} "
                         "apos instalacao da tool")
                    show_diff(f"{where} bloco", ("\n".join(reg_lines) + "\n").encode(),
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
       "artefatos presentes, ponteiros conferidos com a tabela")


# --- 8) configs globais: sintaxe, marcadores e entry de hook ----------------
# Parse JSON/TOML com stdlib dentro do proprio processo `uvx python -`:
# equivale a `uvx python -c "json.load(...)"` sem segundo processo e sem rede.

print("== 8. configuracoes sincronizadas (JSON/TOML/marcadores/hooks) ==")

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
    expected = f"command do hook {harness} -> CLI/adapter do repo".encode()
    item = BY_DIRNAME.get(harness)
    owner_rel = label(item["directory"]) if item else f"hooks/{harness}"
    adapter_marker = f"/{owner_rel}/"
    if re.search(re.escape(str(ROOT)) + r"(?![\w.-])", command):
        fail(f"{label(path)}: command de hook cita o repositorio: {command}")
        return
    for token in sorted(set(re.findall(r"[A-Za-z0-9_./~-]+\.(?:mjs|js|py|sh)", command))):
        low = token.lower()
        if low.endswith("/neogo-maestro-lookup/hook.mjs"):
            return  # copia instalada do adapter
        if low.endswith((".py", ".sh")):
            valid = low == "scripts/agent-lookup.py" or low.endswith("/scripts/agent-lookup.py")
        else:
            # Caminho absoluto no repo real ou em copia de teste: basta o sufixo
            # declarado do adapter; nao exigir o mesmo prefixo de instalacao.
            valid = adapter_marker in low or low.endswith(f"/{owner_rel}/") or (
                Path(token).is_file() if not Path(token).is_absolute() else False
            )
        if valid:
            return
    fail(f"{label(path)}: command de hook nao aponta para CLI/adapter esperado: {command}")
    show_diff(f"{label(path)} command", expected, command.encode())


# Alvos de configuracao = declarados pelos adapters. Nada fixo por id.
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

# Superficies de configuracao do contrato (nomeadas, nao por id de ferramenta):
# avaliadas apenas se existirem e contiverem bloco/entry neogo. O dono vem do
# adapter declarado mais proximo.
for rel in (".claude/settings.json", ".config/opencode/opencode.json", ".codex/config.toml"):
    target = HOME_DIR / rel
    owner = next((h for p, h in target_owner.items()
                  if p == target or target.parent in p.parents), "declarado")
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
            parsed = json.loads(text)  # stdlib via uvx python; sem rede
            ok(f"{label(path)}: JSON parseavel")
        except (json.JSONDecodeError, UnicodeDecodeError) as exc:
            fail(f"{label(path)}: JSON invalido: {exc}")
            show_diff(f"{label(path)} JSON valido", b"JSON valido\n", f"JSON invalido: {exc}\n".encode())
    elif suffix == ".toml":
        if tomllib is None:
            fail(f"{label(path)}: tomllib indisponivel para validar TOML")
            show_diff(f"{label(path)} TOML", b"tomllib disponivel\n", b"tomllib indisponivel\n")
        else:
            try:
                parsed = tomllib.loads(text)  # stdlib via uvx python; sem rede
                ok(f"{label(path)}: TOML parseavel")
            except tomllib.TOMLDecodeError as exc:
                fail(f"{label(path)}: TOML invalido: {exc}")
                show_diff(f"{label(path)} TOML valido", b"TOML valido\n", f"TOML invalido: {exc}\n".encode())

    # Origem declarada primeiro: a superficie real pode ser entry JSON sem
    # marcadores, ou bloco marcado (texto/TOML/JS). Nao exigir campo "neogo".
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
        continue  # sem bloco: NA antes do sync
    if suffix == ".json" and not json_entries and not found:
        continue
    configs_checked += 1

    surface = "entry de hook em JSON (superficie de hook real)" if json_entries else "bloco marcado"
    ok(f"{label(path)}: superficie {surface}; paridade entre harnesses nao reivindicada")

    # (c) exatamente uma ocorrencia de cada marcador BEGIN/END por arquivo.
    for marker, positions in found.items():
        begins, ends = positions["BEGIN"], positions["END"]
        expected_marks = f"{marker}: BEGIN=1, END=1".encode()
        actual_marks = (f"{marker}: BEGIN={len(begins)} (linhas {[i + 1 for i in begins]}), "
                        f"END={len(ends)} (linhas {[i + 1 for i in ends]})").encode()
        if len(begins) != 1 or len(ends) != 1:
            fail(f"{label(path)}: marcadores {marker} parciais/duplicados")
            show_diff(f"{label(path)} marcadores", expected_marks, actual_marks)
        elif marker == reg_name and suffix != ".json" and begins[0] >= ends[0]:
            fail(f"{label(path)}: bloco {marker} fora de ordem")
            show_diff(f"{label(path)} ordem do bloco", b"BEGIN antes de END", b"BEGIN depois de END")
        else:
            ok(f"{label(path)}: marcadores {marker} exatamente uma vez cada")

    if registration is None:
        fail(f"{label(path)}: bloco/entry neogo sem registration.block de origem "
             f"em {label(BY_DIRNAME[harness]['directory']) if harness in BY_DIRNAME else harness}")
        continue

    # JSON: BEGIN/END sao strings dentro da entry neogo, nao um bloco textual
    # contiguo. A contagem 1/1 ja foi validada acima; nao comparar bytes de um
    # bloco inexistente. A identidade real e a assinatura estrutural abaixo.
    if suffix == ".json":
        if reg_name in found:
            ok(f"{label(path)}: BEGIN/END de {reg_name} presentes como strings "
               "na entry neogo; bloco textual nao exigido")
        else:
            fail(f"{label(path)}: strings BEGIN/END de {reg_name} ausentes na entry neogo")
            show_diff(f"{label(path)} marcadores {reg_name}",
                      (f"{reg_name}: BEGIN=1, END=1\n").encode(), b"<nenhum>\n")
    elif reg_name in found:
        # Bloco marcado (texto/TOML/JS): conteudo byte a byte identico a origem.
        begins, ends = found[reg_name]["BEGIN"], found[reg_name]["END"]
        if len(begins) == len(ends) == 1 and begins[0] < ends[0]:
            lines = raw.splitlines(keepends=True)
            actual_content = b"".join(lines[begins[0] + 1:ends[0]])
            expected_content = "".join(reg_lines[1:-1]).encode("utf-8")
            if actual_content == expected_content:
                ok(f"{label(path)}: bloco identico a registration.block de {harness}")
            else:
                fail(f"{label(path)}: bloco divergente da origem (diff anexo)")
                show_diff(f"{label(path)} bloco {reg_name}", expected_content, actual_content)
    else:
        fail(f"{label(path)}: bloco estrutural {reg_name} ausente")
        show_diff(f"{label(path)} bloco", (reg_name + "\n").encode(), b"<nenhum>\n")

    # (d) entry de hook: matcher/comando e ponteiros, derivados da origem.
    if suffix == ".json" and parsed is not None and payload:
        if not json_entries:
            fail(f"{label(path)}: entry neogo ausente")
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
                word = "duplicada" if len(actual_entries) > len(entries) else "divergente"
                fail(f"{label(path)}: entry de hook {event} {word} "
                     f"(esperado matcher={matcher!r})")
                show_diff(f"{label(path)} hook {event}",
                          dump_json(entries), dump_json(actual_entries))
            else:
                ok(f"{label(path)}: hook {event} com matcher/comando/what esperados")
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
                word = "duplicada" if len(actual_entries) > len(expected_entries) else "divergente"
                fail(f"{label(path)}: entry de plugin {word} em {key}")
                show_diff(f"{label(path)} {key}", dump_json(expected_entries), dump_json(actual_entries))
            elif expected_entries:
                adapter_directory = BY_DIRNAME[harness]["directory"] if harness in BY_DIRNAME else ROOT / "hooks" / harness
                target_file = adapter_directory / "target"
                relative = target_file.read_text(encoding="utf-8", errors="replace").strip() if target_file.is_file() else ""
                if relative and relative not in text:
                    fail(f"{label(path)}: entry do plugin nao aponta para {relative}")
                    show_diff(f"{label(path)} plugin", relative.encode(), b"entry divergente")
                else:
                    ok(f"{label(path)}: entry de plugin aponta para o adapter declarado")
    elif suffix == ".toml" and parsed is not None:
        hooks = parsed.get("hooks") if isinstance(parsed, dict) else None
        groups = hooks.get("PreToolUse") if isinstance(hooks, dict) else None
        commands = [h.get("command", "") for g in (groups or []) if isinstance(g, dict)
                    for h in (g.get("hooks") or []) if isinstance(h, dict)]
        installed = [c for c in commands if "neogo-maestro-lookup/hook.mjs" in c]
        # Instalacao autocontida: o hook aponta para a copia, nunca para o repo.
        if len(installed) != 1 or str(ROOT) in text or "scripts/agent-lookup.py" in text:
            fail(f"{label(path)}: hooks.PreToolUse da copia instalada ausente ou com referencia ao repo")
            show_diff(f"{label(path)} hook PreToolUse",
                      b"hooks.PreToolUse -> node <install-dir>/hook.mjs\n", dump_json(hooks))
        else:
            ok(f"{label(path)}: hook PreToolUse aponta para a copia instalada")

for _name, path in CONVENTIONS:
    if path.is_file() and has_rule_block(path):
        ok(f"{label(path)}: convencao instrucional (nao e hook; sem paridade reivindicada)")

if configs_checked == 0:
    na("nenhum bloco/entry neogo em configs globais; JSON/TOML/hooks sao NA ate instalacao da tool")


# --- 9) diff zero fora de (tool, escopo) ----------------------------------

print("== 9. isolamento de escrita por (tool, escopo) ==")

# O sync e uma unica funcao no instalador vivo, com um unico heredoc Python.
# Nao existe segunda implementacao no gate: extraimos o codigo e o executamos.
FUSION = re.search(
    r'^\s*maestro_sync\s+"\$tool"\s+"\$scope"\s+1\s*$', INSTALL_TEXT, re.MULTILINE)
if FUSION is None:
    fail("install_tool() nao chama maestro_sync com o par (tool, scope) em modo apply")
else:
    ok("sync fundido em install_tool(): unico caminho recebe (tool, scope)")

SYNC_MATCH = re.search(
    r"maestro_sync\(\)\s*\{.*?uvx python -[^\n]*<<'PY'\n(.*?)\nPY\n",
    INSTALL_TEXT, re.DOTALL)
if INSTALL_TEXT.count("maestro_sync() {") != 1 or SYNC_MATCH is None:
    fail("codigo Python vivo de maestro_sync() ausente/ambiguo no instalador")
    SYNC_SOURCE = ""
else:
    SYNC_SOURCE = SYNC_MATCH.group(1)
    ok("codigo vivo de maestro_sync() extraido para execucao isolada")


def declared_tool_scopes() -> dict[str, set[str]]:
    """Pares (tool, escopo) vem de tools.json; nenhum par e fixo no gate."""
    raw = read(TOOLS)
    if raw is None:
        return {}
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        fail(f"{label(TOOLS)}: JSON invalido ao derivar pares ({exc})")
        return {}
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        fail(f"{label(TOOLS)}: objeto 'tools' ausente/vazio ao derivar pares")
        return {}
    pairs: dict[str, set[str]] = {}
    for ident, entry in tools.items():
        if not isinstance(ident, str) or not isinstance(entry, dict):
            fail(f"{label(TOOLS)}: entrada de tool invalida: {ident!r}")
            continue
        flags = entry.get("scope")
        if not isinstance(flags, dict):
            fail(f"{label(TOOLS)}: tool {ident}: campo 'scope' invalido")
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
        fail(f"alvo {label(path)} nao pode ser rebasiado para o sandbox")
        return None


def snapshot(root: Path) -> dict[str, bytes]:
    result: dict[str, bytes] = {}
    for path in sorted(root.rglob("*")):
        if path.is_file() and not path.is_symlink():
            try:
                result[path.relative_to(root).as_posix()] = path.read_bytes()
            except OSError as exc:
                fail(f"sandbox {label(path)}: nao foi possivel ler ({exc.strerror or exc})")
    return result


def run_sync_code(source: str, home: Path, project: Path,
                  scope: str, tool: str) -> tuple[int, str, str]:
    """Executa o heredoc extraido, com argv/HOME isolados; nunca mexe no HOME real."""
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
    except Exception as exc:  # fail-closed: qualquer erro na execucao e FAIL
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
    """Sentinelas em TODOS os alvos declarados expoem escrita fora do par."""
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
            fail(f"tabela ADAPTERS: alvo nao resolvido no sandbox: {entry['target']!r}")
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
                           else b"# sentinela\n" if suffix == ".toml" else b"sentinela\n")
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
            fail(f"adapter {ident}: alvo nao resolvido no sandbox: {entry['target']!r}")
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
                fail(f"adapter {ident}: {prefix}target nao resolvido no sandbox")
                continue
            allowed.add(own)
            names, sources = declared_companions(directory, report=False, prefix=prefix)
            base_dir = companion_base(directory, own, home, project, prefix)
            allowed.update(base_dir / name for name in names)
            selected.append((entry, directory, own, names, sources, base_dir, prefix))
    return allowed, selected


def verify_expected(ident: str, scope: str, base: Path, after: dict[str, bytes],
                    allowed: set[Path], selected: list[tuple[dict, Path, set[str], dict[str, str]]]) -> int:
    """Byte-identico onde ha fonte textual; estrutural em JSON/entry de hook."""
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
                ok(f"({ident}, {scope}) companion {path.name}: byte a byte identico a fonte")
            else:
                fail(f"({ident}, {scope}) companion {path.name} divergente da fonte "
                     f"{source_rel} (diff anexo)")
                show_diff(f"sandbox {rel} companion", expected, data)
        elif path in conventions:
            if rule_block and rule_block.encode("utf-8") in data:
                checked += 1
                ok(f"({ident}, {scope}) convencao {path.name}: bloco identico ao template")
            else:
                fail(f"({ident}, {scope}) convencao {path.name}: bloco de regra nao e "
                     "byte a byte identico ao template")
                show_diff(f"sandbox {rel} regra", (rule_block + "\n").encode(), data)
        elif path == import_path:
            lines = data.decode("utf-8", "replace").splitlines()
            if IMPORT_LINE_VALUE and lines.count(IMPORT_LINE_VALUE) == 1:
                checked += 1
                ok(f"({ident}, {scope}) import {path.name}: linha exata presente uma vez")
            else:
                fail(f"({ident}, {scope}) import {path.name}: linha ausente/duplicada")
                show_diff(f"sandbox {rel} import", (IMPORT_LINE_VALUE + "\n").encode(), data)
        else:
            # Every registration (resource) writing this target: all of their entries/blocks.
            items = [(d, pre) for _, d, t, _, _, _, pre in selected if t == path]
            if not items:
                continue
            missing = [d / (pre + "registration.block") for d, pre in items
                       if not (d / (pre + "registration.block")).is_file()]
            if missing:
                fail(f"adapter {ident}: registration.block ausente para {path.name}")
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
                    fail(f"({ident}, {scope}) alvo {path.name}: JSON invalido ({exc})")
                    continue
                if not isinstance(actual, dict):
                    fail(f"({ident}, {scope}) alvo {path.name}: raiz do JSON nao e objeto")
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
                    ok(f"({ident}, {scope}) alvo {path.name}: entry de registro identica "
                       "a registration.block")
                else:
                    fail(f"({ident}, {scope}) alvo {path.name}: entry de registro divergente")
                    show_diff(f"sandbox {rel} registro", dump_json(expected_entries),
                              dump_json(actual_entries))
            else:
                if all(one in data for one in reg_raws):
                    checked += 1
                    ok(f"({ident}, {scope}) alvo {path.name}: bloco byte a byte identico "
                       "a registration.block")
                else:
                    fail(f"({ident}, {scope}) alvo {path.name}: bloco divergente da origem")
                    show_diff(f"sandbox {rel} registro", reg_raw, data)
    return checked


TOOL_SCOPES = declared_tool_scopes()
pair_count = 0
artifact_checks = 0
if SYNC_SOURCE:
    for ident in sorted(TOOL_SCOPES):
        for scope in sorted(TOOL_SCOPES[ident]):
            pair_count += 1
            base = WORK / "escopo" / f"{ident}-{scope}"
            home, project = base / "home", base / "project"
            home.mkdir(parents=True, exist_ok=True)
            project.mkdir(parents=True, exist_ok=True)
            seed_canaries(home, project)
            before = snapshot(base)
            rc, stdout, stderr = run_sync_code(SYNC_SOURCE, home, project, scope, ident)
            if rc != 0:
                fail(f"maestro_sync({ident}, {scope}) falhou com {rc}: "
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
                fail(f"diff ZERO fora de ({ident}, {scope}) violado: "
                     f"{', '.join(outside)}")
                show_diff(f"diff fora de ({ident}, {scope})",
                          b"<zero alteracoes fora do par>\n",
                          ("\n".join(outside) + "\n").encode())
            else:
                ok(f"({ident}, {scope}): diff zero fora do par "
                   f"({len(changed)} alvo(s) dentro do par)")
            artifact_checks += verify_expected(ident, scope, base, after, allowed, selected)
if pair_count == 0:
    fail("tools.json nao declarou nenhum par (tool, escopo) para auditar")
if artifact_checks == 0:
    fail("nenhum artefato/registro esperado foi verificado byte a byte no sandbox")

print("== RESUMO ==")
for message in pending:
    print(f"  PENDENTE/NA: {message}")
if failures:
    noun = "problema" if len(failures) == 1 else "problemas"
    print(f"RESULTADO: FAIL ({len(failures)} {noun}); diffs de falha estao no stderr")
    sys.exit(1)
print("RESULTADO: PASS (0 FAIL; PENDENTE/NA explicito onde sync/adapters ainda nao ocorreram)")
PY
