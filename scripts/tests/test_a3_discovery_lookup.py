#!/usr/bin/env -S uvx python
"""A.3 — Determinism/offline tests for NeoGoAgents discovery lookup.

Scope: validates build-agent-index.py and agent-lookup.py (A.1/A.2) without
modifying source files, the real index, persona, spec, tasklist, CATALOG.md,
divisions.json, tools.json, global harness files, or any other repo file.

Run (from NeoGoEcoSystem repo root or anywhere):
    uvx python NeoGoAgents/scripts/tests/test_a3_discovery_lookup.py

Stdlib only. No pip install, no background processes, no servers, no network.
The test runs the generator/CLI in an isolated temp copy of required inputs and
snapshots/restores the real catalog/agents.index.json in a finally block as a
safety net (the real index should never be touched).
"""
from __future__ import annotations

import ast
import filecmp
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
NG = REPO_ROOT / "NeoGoAgents"
REAL_INDEX = NG / "catalog" / "agents.index.json"
BUILD = NG / "scripts" / "build-agent-index.py"
LOOKUP = NG / "scripts" / "agent-lookup.py"
FIXTURES = Path(__file__).resolve().parent / "fixtures"
FORBIDDEN = {"socket", "urllib", "requests", "subprocess", "http", "ftplib", "socketserver"}


class TestFailure(AssertionError):
    pass


def fail(msg: str) -> None:
    raise TestFailure(msg)


def assert_eq(actual, expected, label: str) -> None:
    if actual != expected:
        fail(f"{label}: expected {expected!r}, got {actual!r}")


def run(cmd: list[str], cwd: Path, input_text: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd),
        input=input_text,
        text=True,
        capture_output=True,
        check=False,
    )


def snapshot_real_index() -> bytes | None:
    if REAL_INDEX.exists():
        return REAL_INDEX.read_bytes()
    return None


def restore_real_index(snapshot: bytes | None) -> None:
    if snapshot is None:
        if REAL_INDEX.exists():
            REAL_INDEX.unlink()
        return
    REAL_INDEX.parent.mkdir(parents=True, exist_ok=True)
    REAL_INDEX.write_bytes(snapshot)


def copy_inputs(tmp: Path) -> Path:
    """Create isolated NeoGoAgents-like tree with only inputs needed by A.1/A.2."""
    tmp_ng = tmp / "NeoGoAgents"
    (tmp_ng / "scripts").mkdir(parents=True)
    (tmp_ng / "catalog").mkdir(parents=True)
    shutil.copy2(NG / "divisions.json", tmp_ng / "divisions.json")
    # tools.json not read by build-agent-index.py, but copy for fidelity/isolation.
    shutil.copy2(NG / "tools.json", tmp_ng / "tools.json")
    shutil.copy2(BUILD, tmp_ng / "scripts" / "build-agent-index.py")
    shutil.copy2(LOOKUP, tmp_ng / "scripts" / "agent-lookup.py")
    divisions = json.loads((NG / "divisions.json").read_text(encoding="utf-8"))["divisions"]
    for div in divisions:
        src = NG / div
        dst = tmp_ng / div
        if not src.is_dir():
            fail(f"missing division dir: {src}")
        shutil.copytree(src, dst)
    return tmp_ng


def ast_forbidden_modules(path: Path) -> set[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    found: set[str] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                top = alias.name.split(".")[0]
                if top in FORBIDDEN:
                    found.add(top)
        elif isinstance(node, ast.ImportFrom):
            if node.module:
                top = node.module.split(".")[0]
                if top in FORBIDDEN:
                    found.add(top)
    return found


def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


def test_offline_ast_audit() -> None:
    for script in [BUILD, LOOKUP]:
        found = ast_forbidden_modules(script)
        if found:
            fail(f"{script.name} imports forbidden modules: {sorted(found)}")
        # also guard against dynamic networky calls by string tokens in AST constants/names
        src = script.read_text(encoding="utf-8")
        for token in ["urlopen", "requests.", "socket.", "subprocess.", "http.client"]:
            if token in src:
                fail(f"{script.name} contains forbidden token {token!r}")


def test_determinism_and_counts(tmp_ng: Path) -> None:
    cmd = ["uvx", "python", "scripts/build-agent-index.py"]
    r1 = run(cmd, tmp_ng)
    if r1.returncode != 0:
        fail(f"first build failed: rc={r1.returncode}\nstdout={r1.stdout}\nstderr={r1.stderr}")
    out = tmp_ng / "catalog" / "agents.index.json"
    if not out.exists():
        fail("index not created")
    b1 = out.read_bytes()
    r2 = run(cmd, tmp_ng)
    if r2.returncode != 0:
        fail(f"second build failed: rc={r2.returncode}\nstdout={r2.stdout}\nstderr={r2.stderr}")
    b2 = out.read_bytes()
    if b1 != b2:
        fail("index bytes differ across two runs")
    # cmp-equivalent check via filecmp after writing copies
    p1 = tmp_ng / "catalog" / "a1.json"
    p2 = tmp_ng / "catalog" / "a2.json"
    p1.write_bytes(b1)
    p2.write_bytes(b2)
    if not filecmp.cmp(p1, p2, shallow=False):
        fail("filecmp reports difference")

    data = load_json(out)
    assert_eq(list(data.keys()), ["schema_version", "divisions", "agents"], "top-level keys/order")
    assert_eq(data["schema_version"], 1, "schema_version")
    assert_eq(len(data["divisions"]), 18, "division count")
    assert_eq(len(data["agents"]), 283, "agent count")
    declared = [a for a in data["agents"] if a["tools_status"] == "declarado"]
    unknown = [a for a in data["agents"] if a["tools_status"] == "Desconhecido"]
    assert_eq(len(declared), 17, "declarado count")
    assert_eq(len(unknown), 266, "Desconhecido count")
    slugs = [a["slug"] for a in data["agents"]]
    assert_eq(slugs, sorted(slugs), "agents ordered by slug")
    expected_fields = ["slug", "name", "division", "description", "source_path", "tools_declared", "tools_status"]
    for i, a in enumerate(data["agents"]):
        assert_eq(list(a.keys()), expected_fields, f"agent[{i}] fields/order")
        if a["tools_status"] not in ("declarado", "Desconhecido"):
            fail(f"agent {a['slug']} invalid tools_status {a['tools_status']!r}")
        if a["tools_status"] == "declarado" and not a["tools_declared"]:
            fail(f"agent {a['slug']} declarado but empty tools_declared")
        if a["tools_status"] == "Desconhecido" and a["tools_declared"]:
            fail(f"agent {a['slug']} Desconhecido but has tools_declared")


def test_cli_fixtures(tmp_ng: Path) -> dict[str, object]:
    # ensure index exists in temp
    r_build = run(["uvx", "python", "scripts/build-agent-index.py"], tmp_ng)
    if r_build.returncode != 0:
        fail(f"build for CLI tests failed: {r_build.stderr}")

    cases = []
    r_name = run(["uvx", "python", "scripts/agent-lookup.py", "--name", "content-creator"], tmp_ng)
    assert_eq(r_name.returncode, 0, "--name content-creator rc")
    expected_name = (FIXTURES / "agent_lookup_name_content_creator.json").read_text(encoding="utf-8")
    assert_eq(r_name.stdout, expected_name, "--name content-creator stdout")
    name_obj = json.loads(r_name.stdout)
    assert_eq(len(name_obj["matches"]), 1, "--name matches count")
    assert_eq(name_obj["matches"][0]["tools_status"], "declarado", "--name tools_status")
    cases.append(("name_content_creator", r_name.returncode))

    r_bad = run(["uvx", "python", "scripts/agent-lookup.py", "--name", "inexistente-xyz"], tmp_ng)
    assert_eq(r_bad.returncode, 2, "--name inexistente-xyz rc")
    assert_eq(r_bad.stdout, "", "--name inexistente-xyz stdout must be empty")
    if "agente desconhecido" not in r_bad.stderr:
        fail(f"--name unknown stderr missing explicit message: {r_bad.stderr!r}")
    cases.append(("name_unknown", r_bad.returncode))

    # O subagent_type do harness e o `name:` do frontmatter: --name aceita o name
    # (caixa e espacos nas pontas normalizados) e devolve so esse agente.
    for value in ("Reality Checker", "  reality checker "):
        r_by_name = run(["uvx", "python", "scripts/agent-lookup.py", "--name", value], tmp_ng)
        assert_eq(r_by_name.returncode, 0, f"--name {value!r} rc ({r_by_name.stderr.strip()})")
        slugs = [m["slug"] for m in json.loads(r_by_name.stdout)["matches"]]
        assert_eq(slugs, ["reality-checker"], f"--name {value!r} matches")
    cases.append(("name_frontmatter_name", r_by_name.returncode))

    r_query = run(["uvx", "python", "scripts/agent-lookup.py", "--query", "content creator"], tmp_ng)
    assert_eq(r_query.returncode, 0, "--query rc")
    expected_query = (FIXTURES / "agent_lookup_query_content_creator.json").read_text(encoding="utf-8")
    assert_eq(r_query.stdout, expected_query, "--query stdout fixture")
    cases.append(("query_content_creator", r_query.returncode))
    return {"cases": cases}


def main() -> int:
    snapshot = snapshot_real_index()
    results: list[str] = []
    evidence: dict[str, object] = {}
    try:
        test_offline_ast_audit()
        results.append("PASS offline_ast_audit")

        with tempfile.TemporaryDirectory(prefix="neogo-a3-") as td:
            tmp_ng = copy_inputs(Path(td))
            test_determinism_and_counts(tmp_ng)
            results.append("PASS determinism_counts_order_fields")
            cli_ev = test_cli_fixtures(tmp_ng)
            evidence.update(cli_ev)
            results.append("PASS cli_fixtures")

        # Safety: real index must be byte-identical to snapshot after tests.
        after = snapshot_real_index()
        if after != snapshot:
            restore_real_index(snapshot)
            fail("real index changed during tests; restored from snapshot")
        results.append("PASS real_index_unchanged")

    except TestFailure as exc:
        print("FAIL")
        for r in results:
            print(r)
        print(f"ERROR: {exc}")
        return 1
    except Exception as exc:
        print("FAIL")
        for r in results:
            print(r)
        print(f"UNEXPECTED:{type(exc).__name__}:{exc}")
        return 1
    finally:
        try:
            after = snapshot_real_index()
            if after != snapshot:
                restore_real_index(snapshot)
        except Exception:
            pass

    print("PASS")
    for r in results:
        print(r)
    for c in evidence.get("cases", []):
        print(f"EVIDENCE case={c[0]} rc={c[1]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
