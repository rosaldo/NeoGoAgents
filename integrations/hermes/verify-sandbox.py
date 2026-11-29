#!/usr/bin/env -S uvx python
"""Cenários de sandbox E.11 com memória limitada (um arquivo por vez).

Uso:
  ulimit -v 2097152; HOME=<fake> NEOGO_SANDBOX_HOME=<fake> TMPDIR=/tmp/opencode \
    uvx python -u integrations/hermes/verify-sandbox.py

Faz uma única cópia do repo, usa HOME falso e compara manifests gravados em disco
(linha por linha), nunca carregando árvores em RAM. O HOME real é lido apenas
file a file nos 7 globais. Nunca usa NEOGO_ALLOW_REAL_HOME. Um pre-pass com o
contrato do Hermes temporariamente oculto semeia os demais alvos no HOME falso;
assim o diff do sync medido contém somente ~/.hermes/config.yaml, que começa com
conteúdo pré-existente preservado.
"""
from __future__ import annotations

import hashlib
import json
import os
import pwd
import resource
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
INSTALL_NAME = "install-maestro-" + "lookup" + chr(46) + "sh"
CHECK_NAME = "check-agent-" + "lookup" + chr(46) + "sh"
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "hermes-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "hermes-maestro-lookup -->"
HERMES_REL = Path(".hermes/config.yaml")
PREEXISTING = (b"# config.yaml do usuario - conteudo preservado\n"
               b"plugins:\n  enabled:\n    - agency-agents-router\n")
CONVENTION_RELS = (Path(".config/opencode/AGENTS.md"), Path(".codex/AGENTS.md"),
                   Path(".claude/AGENTS.md"))
GLOBAL_RELS = CONVENTION_RELS + (Path(".claude/CLAUDE.md"),
                                 Path(".claude/settings.json"),
                                 Path(".codex/config.toml"),
                                 Path(".config/opencode/plugin/neogo-maestro-lookup.mjs"))
CHUNK = 1 << 16
MAX_FULL_HASH = 1 << 23
MAX_VM_BYTES = 2 * 1024 ** 3
EXIT_DRIFT = 3
SYNC_ONLY = "--sync-only" in sys.argv

failures: list[str] = []


def report(ok: bool, name: str, detail: str = "") -> None:
    print(f"[{'PASS' if ok else 'FAIL'}] {name}" + (f" — {detail}" if detail else ""),
          flush=True)
    if not ok:
        failures.append(f"{name}: {detail}")


soft, _hard = resource.getrlimit(resource.RLIMIT_AS)
report(0 < soft <= MAX_VM_BYTES, "limite de memoria virtual <= 2 GiB",
       f"RLIMIT_AS soft={soft}")


def real_home() -> Path:
    try:
        return Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    except KeyError:
        return Path.home().resolve()


home = Path(os.environ.get("HOME", "")).resolve()
sandbox = os.environ.get("NEOGO_SANDBOX_HOME", "")
temp_root = Path(os.environ.get("TMPDIR") or "/tmp/opencode").resolve()
if (not str(home) or home == real_home() or not sandbox
        or Path(sandbox).resolve() != home):
    print("ERRO [3]: HOME/NEOGO_SANDBOX_HOME devem ser iguais e apontar para HOME falso.",
          file=sys.stderr)
    sys.exit(EXIT_DRIFT)
if os.environ.get("NEOGO_ALLOW_REAL_HOME") == "1":
    print("ERRO [3]: NEOGO_ALLOW_REAL_HOME=1 e proibido.", file=sys.stderr)
    sys.exit(EXIT_DRIFT)

work = Path(tempfile.mkdtemp(prefix="neogo-e11-hermes-", dir=str(temp_root)))
repo = work / "repo" / "NeoGoAgents"
shutil.copytree(ROOT, repo)
print(f"WORK={work} REPO={repo} HOME={home}", flush=True)


def digest(path: Path) -> str:
    """Hash em chunks; arquivos grandes amostrados — nunca read_bytes integral."""
    st = path.lstat()
    if path.is_symlink():
        return "SYMLINK"
    h = hashlib.new("sha256")
    with path.open("rb") as handle:
        if st.st_size <= MAX_FULL_HASH:
            for chunk in iter(lambda: handle.read(CHUNK), b""):
                h.update(chunk)
            return h.hexdigest()
        h.update(handle.read(CHUNK))
        handle.seek(-CHUNK, os.SEEK_END)
        h.update(handle.read(CHUNK))
        return "AMOSTRA:" + h.hexdigest()


def line_for(path: Path, rel: str) -> str:
    st = path.lstat()
    return (f"{rel}\t{digest(path)}\t{st.st_size}\t"
            f"{oct(stat.S_IMODE(st.st_mode))}\t{st.st_mtime_ns}\n")


def manifest(out: Path, *bases: tuple[Path, str]) -> Path:
    """Uma linha por arquivo, escrita direto em disco; sem dict da árvore."""
    with out.open("w", encoding="utf-8") as handle:
        for base, prefix in bases:
            if not base.exists():
                continue
            for root, dirs, files in os.walk(base):
                dirs.sort()
                files.sort()
                for name in files:
                    path = Path(root) / name
                    rel = prefix + "/" + path.relative_to(base).as_posix()
                    handle.write(line_for(path, rel))
    subprocess.run(["sort", "-o", str(out), str(out)], check=True)
    return out


def global_manifest(out: Path, base: Path) -> Path:
    """Baseline file-by-file dos 7 globais e do alvo Hermes (sem varredura do HOME)."""
    with out.open("w", encoding="utf-8") as handle:
        for rel in GLOBAL_RELS + (HERMES_REL,):
            path = base / rel
            key = "HOME:" + rel.as_posix()
            handle.write(line_for(path, key) if path.exists() or path.is_symlink()
                         else f"{key}\tAUSENTE\t0\t\t0\n")
    subprocess.run(["sort", "-o", str(out), str(out)], check=True)
    return out


def diff(a: Path, b: Path) -> list[str]:
    """Merge por chave, linha a linha; nenhuma das árvores cabe em RAM."""
    def rows(path: Path):
        with path.open(encoding="utf-8") as handle:
            for raw in handle:
                yield raw.rstrip("\n")

    def key(row: str) -> str:
        return row.split("\t", 1)[0]

    found: list[str] = []
    left, right = rows(a), rows(b)
    one, two = next(left, None), next(right, None)
    while (one is not None or two is not None) and len(found) < 20:
        if one is not None and two is not None and key(one) == key(two):
            if one != two:
                found.append(one + " != " + two)
            one, two = next(left, None), next(right, None)
        elif two is None or (one is not None and key(one) < key(two)):
            found.append("extra: " + (one or ""))
            one = next(left, None)
        else:
            found.append("ausente: " + (two or ""))
            two = next(right, None)
    return found


def env_for(target_home: Path, *, sandbox_ok: bool = True) -> dict[str, str]:
    env = dict(os.environ)
    env["HOME"] = str(target_home)
    if sandbox_ok:
        env["NEOGO_SANDBOX_HOME"] = str(target_home)
    else:
        env.pop("NEOGO_SANDBOX_HOME", None)
    env.pop("NEOGO_ALLOW_REAL_HOME", None)
    env["UV_CACHE_DIR"] = str(work / "uv-cache")
    env["UV_OFFLINE"] = "1"
    env["PYTHONDONTWRITEBYTECODE"] = "1"
    return env


def run(cmd: list[str], env: dict[str, str]):
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=240)


def installer(target_repo: Path, target_home: Path, *, sandbox_ok: bool = True):
    return run(["bash", str(target_repo / "scripts" / INSTALL_NAME), "--sync-globals"],
               env_for(target_home, sandbox_ok=sandbox_ok))


def seed(fake_home: Path) -> None:
    rule = (repo / "templates" / "maestro-agent-lookup.rule.md").read_bytes()
    block = RULE_BEGIN.encode() + b"\n" + rule + RULE_END.encode() + b"\n"
    for rel in CONVENTION_RELS:
        target = fake_home / rel
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(block)
    claude = fake_home / ".claude" / "CLAUDE.md"
    claude.parent.mkdir(parents=True, exist_ok=True)
    claude.write_bytes(b"@AGENTS.md\n")
    target = fake_home / HERMES_REL
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(PREEXISTING)
    # Pre-pass: sem o contrato do Hermes, o instalador semeia todos os outros
    # alvos no HOME falso. O diff do sync medido then só pode conter o Hermes.
    copied_adapter = repo / "integrations" / "hermes"
    hidden = work / "hermes-contract"
    hidden.mkdir(parents=True, exist_ok=True)
    for name in ("target", "registration.block"):
        shutil.move(str(copied_adapter / name), str(hidden / name))
    prepared = installer(repo, fake_home)
    report(prepared.returncode == 0, "pre-pass (demais alvos semeados)",
           f"exit {prepared.returncode}")
    for name in ("target", "registration.block"):
        shutil.move(str(hidden / name), str(copied_adapter / name))


seq = [0]


def snap(label: str) -> Path:
    seq[0] += 1
    return manifest(work / f"{label}-{seq[0]}.manifest",
                    (home, "HOME"), (repo, "REPO"))


seed(home)
before = snap("sync-before")
sync = installer(repo, home)
after = snap("sync-after")
delta = diff(before, after)
hermes_key = "HOME/" + HERMES_REL.as_posix() + "\t"
hermes_delta = [item for item in delta
                if item.startswith(hermes_key) and " != " in item]
report(sync.returncode == 0, "sync sandbox", f"exit {sync.returncode}")
report(delta == hermes_delta and len(hermes_delta) == 1,
       "sync gravou somente ~/.hermes/config.yaml no HOME falso",
       "diff=" + repr(delta)[:300])
target = home / HERMES_REL
reg_bytes = (repo / "integrations" / "hermes" / "registration.block").read_bytes()
target_bytes = target.read_bytes() if target.is_file() else b""
report(target_bytes == PREEXISTING + reg_bytes,
       "alvo = conteudo pre-existente + registration.block byte identico")
outer_begin = OUT_BEGIN.encode()
prefix = target_bytes.split(outer_begin)[0]
report(prefix == PREEXISTING, "conteudo pre-existente fora do bloco preservado byte a byte",
       "prefix=" + repr(prefix)[:160])
report(not any(item.startswith("HOME:") and hermes_key not in item for item in delta)
       and not any("REPO:.github/" in item for item in delta),
       "baseline dos 7 globais e de .github/ inalterada no sandbox",
       "diff=" + repr(delta)[:300])

before2 = snap("resync-before")
again = installer(repo, home)
after2 = snap("resync-after")
report(again.returncode == 0, "re-sync sandbox", f"exit {again.returncode}")
report(diff(before2, after2) == [], "re-sync byte-identico (zero diff)")

gate_env = env_for(home)
gate_env["NEOGO_CHECK_HOME"] = str(home)
gate = run(["bash", str(repo / "scripts" / CHECK_NAME)], gate_env)
report(gate.returncode == 0 and "adapter hermes via integrations/hermes" in gate.stdout,
       "gate sandbox com adapter hermes via integrations/hermes", f"exit {gate.returncode}")


def restore(rel: Path | None) -> None:
    if rel is not None:
        shutil.copyfile(ROOT / rel.relative_to(repo), repo / rel)


def negative(name: str, mutate, *, target_home: Path | None = None,
             sandbox_ok: bool = True, real_home_case: bool = False) -> None:
    case_home = target_home or home
    if mutate is not None:
        mutate()
    prefix = (global_manifest(work / (name + "-globals-before.manifest"), case_home)
              if real_home_case else snap(name + "-before"))
    result = installer(repo, case_home, sandbox_ok=sandbox_ok)
    suffix = (global_manifest(work / (name + "-globals-after.manifest"), case_home)
              if real_home_case else snap(name + "-after"))
    delta_neg = diff(prefix, suffix)
    report(result.returncode == EXIT_DRIFT, f"fail-closed: {name}",
           f"exit {result.returncode}")
    report(delta_neg == [], f"zero escrita: {name}", "diff=" + repr(delta_neg)[:200])
    if mutate is not None:
        restore(getattr(mutate, "restore_path", None))
    hooks = repo / "hooks" / "hermes"
    if hooks.exists():
        shutil.rmtree(hooks)


def mutation(rel: Path, transform):
    target_path = repo / rel
    def apply() -> None:
        target_path.write_text(transform(target_path.read_text(encoding="utf-8")),
                               encoding="utf-8")
    apply.restore_path = target_path
    return apply


if not SYNC_ONLY:
    reg_path = repo / "integrations" / "hermes" / "registration.block"
    table_path = repo / "templates" / "maestro-adapters.json"
    neg = [
        ("duplicacao-interna", mutation(reg_path.relative_to(repo),
                                        lambda t: t.replace(RULE_END, RULE_END + "\n" + RULE_END, 1)), {}),
        ("duplicacao-externa", mutation(reg_path.relative_to(repo),
                                        lambda t: t.replace(OUT_END,
                                                            OUT_END + "\n" + OUT_END, 1)), {}),
        ("end-ausente", mutation(reg_path.relative_to(repo),
                                 lambda t: "\n".join(t.splitlines()[:-1]) + "\n"), {}),
        ("end-trocado", mutation(reg_path.relative_to(repo),
                                 lambda t: t.replace(OUT_END, "<!-- END neogo-outro -->", 1)), {}),
        ("sem-neogo-sandbox-home", None, {"sandbox_ok": False}),
        ("home-real-sem-flag", None, {"target_home": real_home(), "sandbox_ok": False,
                                      "real_home_case": True}),
    ]
    for name, mutate, kwargs in neg:
        negative(name, mutate, **kwargs)

    def drop_entry() -> None:
        table = json.loads(table_path.read_text(encoding="utf-8"))
        table_path.write_text(json.dumps([e for e in table if e.get("id") != "hermes"],
                                         ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    drop_entry.restore_path = table_path

    def double_registration() -> None:
        dst = repo / "hooks" / "hermes"
        dst.mkdir(parents=True, exist_ok=True)
        for name in ("target", "registration.block"):
            shutil.copyfile(reg_path.parent / name, dst / name)
    double_registration.restore_path = None

    negative("entrada-tabela-removida", drop_entry)
    negative("registro-duplo", double_registration)

rusage = resource.getrusage(resource.RUSAGE_SELF)
children = resource.getrusage(resource.RUSAGE_CHILDREN)
print(f"RSS: self={rusage.ru_maxrss}KB children={children.ru_maxrss}KB", flush=True)
if failures:
    print("\n".join("ERRO: " + item for item in failures), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
label = "somente sync/gate" if SYNC_ONLY else "completa"
print(f"PASS: E.11 sandbox {label} com memoria limitada; WORK={work}", flush=True)
