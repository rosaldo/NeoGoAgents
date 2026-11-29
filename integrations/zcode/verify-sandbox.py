#!/usr/bin/env -S uvx python
"""Cenários de sandbox E.13 com memória limitada (um arquivo por vez).

Uso (sempre com HOME falso inline e igual a NEOGO_SANDBOX_HOME):
  ulimit -v 2097152
  HOME=<fake> NEOGO_SANDBOX_HOME=<fake> TMPDIR=/tmp/opencode \
    uvx python -u integrations/zcode/verify-sandbox.py

Uma única cópia do repo; todos os --sync-globals de teste rodam nessa cópia com
HOME inline. O HOME real é lido apenas nos 7 globais auditados (nunca recursivo).
O gate pré-existente é um processo filho com orçamento próprio (medido ~1,5 GB
de RSS; sob 2 GB de endereçamento ele falha por MemoryError no próprio gate):
o filho recebe 4 GB explicitamente; o harness permanece sob 2 GB.
Nunca usa NEOGO_ALLOW_REAL_HOME.
"""
from __future__ import annotations

import hashlib
import json
import os
import pwd
import resource
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "integrations" / "zcode"
INSTALL_NAME = "install-maestro-" + "lookup" + chr(46) + "sh"
CHECK_NAME = "check-agent-" + "lookup" + chr(46) + "sh"
OUT_BEGIN = "<!-- BEGIN neogo-" + "zcode-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "zcode-maestro-lookup -->"
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
CONVENTION_RELS = (Path(".config/opencode/AGENTS.md"), Path(".codex/AGENTS.md"),
                   Path(".claude/AGENTS.md"))
GLOBAL_RELS = CONVENTION_RELS + (Path(".claude/CLAUDE.md"),
                                 Path(".claude/settings.json"),
                                 Path(".codex/config.toml"),
                                 Path(".config/opencode/plugin/neogo-maestro-lookup.mjs"))
CHUNK = 1 << 16
MAX_FULL_HASH = 1 << 23
EXIT_DRIFT = 3

# Conteúdo arbitrário pré-existente: nada aqui é gerado pelo NeoGoAgents.
FIXTURE = (
    "# Agente maestro do projeto — conteúdo arbitrário pré-existente\n"
    "\n"
    "Texto livre com acentuação (ação, coração), símbolos § 42 / ~ $ e markdown `solto`.\n"
    "Linha que não deve ser reescrita: mantenha esta frase byte a byte.\n"
    "\n"
    "## Seção local\n"
    "\n"
    "- Regra interna do projeto, sem relação com o lookup.\n"
    "- Outra linha arbitrária; 42.\n"
).encode("utf-8")

failures: list[str] = []


def report(ok: bool, name: str, detail: str = "") -> None:
    print(f"[{'PASS' if ok else 'FAIL'}] {name}" + (f" — {detail}" if detail else ""),
          flush=True)
    if not ok:
        failures.append(f"{name}: {detail}")


def real_home() -> Path:
    try:
        return Path(pwd.getpwuid(os.getuid()).pw_dir).resolve()
    except KeyError:
        return Path.home().resolve()


home = Path(os.environ.get("HOME", "")).resolve()
sandbox = os.environ.get("NEOGO_SANDBOX_HOME", "")
temp_root = Path("/tmp/opencode")
if (not str(home) or home == real_home() or not sandbox
        or Path(sandbox).resolve() != home):
    print("ERRO [3]: HOME/NEOGO_SANDBOX_HOME devem ser iguais e apontar para HOME falso.",
          file=sys.stderr)
    sys.exit(EXIT_DRIFT)
if os.environ.get("NEOGO_ALLOW_REAL_HOME") == "1":
    print("ERRO [3]: NEOGO_ALLOW_REAL_HOME=1 e proibido.", file=sys.stderr)
    sys.exit(EXIT_DRIFT)
temp_root.mkdir(parents=True, exist_ok=True)
work = Path(tempfile.mkdtemp(prefix="neogo-e13-", dir=str(temp_root)))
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
    """Apenas os 7 globais declarados; nunca varredura recursiva do HOME real."""
    with out.open("w", encoding="utf-8") as handle:
        for rel in GLOBAL_RELS:
            path = base / rel
            key = "HOME:" + rel.as_posix()
            handle.write(line_for(path, key) if path.exists() or path.is_symlink()
                         else f"{key}\tAUSENTE\t0\t\t0\n")
    subprocess.run(["sort", "-o", str(out), str(out)], check=True)
    return out


def diff(a: Path, b: Path, limit: int = 500) -> list[str]:
    """Merge por chave, linha a linha; nenhuma árvore cabe inteira em RAM."""
    def rows(path: Path):
        with path.open(encoding="utf-8") as handle:
            for raw in handle:
                yield raw.rstrip("\n")

    def key(row: str) -> str:
        return row.split("\t", 1)[0]

    found: list[str] = []
    left, right = rows(a), rows(b)
    one, two = next(left, None), next(right, None)
    while (one is not None or two is not None) and len(found) < limit:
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
    return subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=300)


def installer(target_repo: Path, target_home: Path, *, sandbox_ok: bool = True):
    """HOME (e o sandbox) inline na mesma linha do --sync-globals."""
    prefix = f'HOME={shlex.quote(str(target_home))} '
    if sandbox_ok:
        prefix += f'NEOGO_SANDBOX_HOME={shlex.quote(str(target_home))} '
    prefix += (f'UV_OFFLINE=1 UV_CACHE_DIR={shlex.quote(str(work / "uv-cache"))} '
               f'PYTHONDONTWRITEBYTECODE=1 ')
    script = shlex.quote(str(target_repo / "scripts" / INSTALL_NAME))
    return run(["bash", "-c", prefix + "bash " + script + " --sync-globals"],
               env_for(target_home, sandbox_ok=sandbox_ok))


def gate(target_repo: Path, target_home: Path):
    """Gate filho com orçamento próprio; o harness continua sob 2 GB."""
    env = env_for(target_home)
    env["NEOGO_CHECK_HOME"] = str(target_home)
    script = shlex.quote(str(target_repo / "scripts" / CHECK_NAME))
    return run(["bash", "-c", "ulimit -v 4194304; bash " + script], env)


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


seq = [0]


def snap(label: str) -> Path:
    seq[0] += 1
    return manifest(work / f"{label}-{seq[0]}.manifest",
                    (home, "HOME"), (repo, "REPO"))


# Baseline dos 7 globais reais e de .github/ (sha256+size+mode+mtime).
real_before = global_manifest(work / "real-globals-before.manifest", real_home())
github_before = manifest(work / "github-before.manifest", (ROOT / ".github", "GITHUB"))

seed(home)
target = repo / ".zcode" / "agents" / "maestro.md"
if target.exists():
    raise SystemExit("ERRO [3]: repo copiado ja tem .zcode/agents/maestro.md; fixture insegura")
target.parent.mkdir(parents=True)
target.write_bytes(FIXTURE)
reg_bytes = (HERE / "registration.block").read_bytes()

before = snap("sync-before")
sync = installer(repo, home)
after = snap("sync-after")
delta = diff(before, after)
final = target.read_bytes()
report(sync.returncode == 0, "sync sandbox (repo copiado)", f"exit {sync.returncode}")
zcode_delta = [item for item in delta if item.startswith("REPO/.zcode/agents/maestro.md\t")]
report(len(zcode_delta) == 1 and " != " in zcode_delta[0],
       "sync gravou .zcode/agents/maestro.md so na copia",
       "diff=" + repr(zcode_delta)[:200])


def scope_of(item: str) -> str:
    key = item.split("\t", 1)[0]
    for prefix in ("ausente: ", "extra: "):
        if key.startswith(prefix):
            return key[len(prefix):].split("\t", 1)[0]
    return key


report(all(scope_of(item).startswith(("REPO/", "HOME/")) for item in delta),
       "nenhuma escrita fora da copia e do HOME falso", "diff=" + repr(delta)[:200])
report(final.startswith(FIXTURE) and final[len(FIXTURE):] == reg_bytes,
       "conteúdo pre-existente preservado byte a byte; so o bloco foi inserido",
       f"prefixo={len(FIXTURE)}B bloco={len(reg_bytes)}B total={len(final)}B")
report(final.count(OUT_BEGIN.encode()) == 1 and final.count(OUT_END.encode()) == 1
       and final.count(RULE_BEGIN.encode()) == 1 and final.count(RULE_END.encode()) == 1,
       "bloco externo e regra internos unicos no alvo")

before2 = snap("resync-before")
again = installer(repo, home)
after2 = snap("resync-after")
report(again.returncode == 0, "re-sync sandbox", f"exit {again.returncode}")
report(diff(before2, after2) == [], "re-sync byte-idêntico (zero diff)")

OLD_BULLET = "- " + chr(96) + "Desconhecido" + chr(96) + " significa não afirmar capacidade."
corrompida = final.decode("utf-8").replace(OLD_BULLET,
                                           "- TEXTO INVASOR INSERTADO PELO TESTE.", 1)
report(corrompida != final.decode("utf-8"), "fixture de bloco corrompido criada")
target.write_bytes(corrompida.encode("utf-8"))
before3 = snap("substituir-before")
third = installer(repo, home)
after3 = snap("substituir-after")
report(third.returncode == 0, "sync apos bloco corrompido", f"exit {third.returncode}")
report(target.read_bytes() == final, "somente o bloco foi substituído; prefixo preservado")
subst = diff(before3, after3)
report(len([x for x in subst if x.startswith("REPO/.zcode/agents/maestro.md\t")]) == 1,
       "diff da substituicao limitado ao alvo", "diff=" + repr(subst)[:200])

sandbox_gate = gate(repo, home)
report(sandbox_gate.returncode == 0
       and "adapter zcode via integrations/zcode" in sandbox_gate.stdout,
       "gate sandbox com adapter zcode", f"exit {sandbox_gate.returncode}")

# Gate REAL: repo verdadeiro, HOME espelho vazio de leitura (sem varrer HOME real).
mirror = work / "real-mirror-home"
mirror.mkdir(parents=True, exist_ok=True)
real_gate = gate(ROOT, mirror)
report(real_gate.returncode == 0
       and "adapter zcode via integrations/zcode" in real_gate.stdout,
       "gate REAL (repo real) com adapter zcode", f"exit {real_gate.returncode}")

adapter = repo / "integrations" / "zcode"
reg_path = adapter / "registration.block"
table_path = repo / "templates" / "maestro-adapters.json"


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
    changes = diff(prefix, suffix)
    report(result.returncode == EXIT_DRIFT, f"fail-closed: {name}",
           f"exit {result.returncode}")
    report(changes == [], f"zero escrita: {name}", "diff=" + repr(changes)[:200])
    if mutate is not None:
        restore(getattr(mutate, "restore_path", None))
    hooks = repo / "hooks" / "zcode"
    if hooks.exists():
        shutil.rmtree(hooks)


def mutation(rel: Path, transform):
    path = repo / rel
    def apply() -> None:
        path.write_text(transform(path.read_text(encoding="utf-8")), encoding="utf-8")
    apply.restore_path = path
    return apply


neg = [
    ("duplicacao-interna", mutation(reg_path.relative_to(repo),
                                    lambda t: t.replace(RULE_END, RULE_END + "\n" + RULE_END, 1)), {}),
    ("duplicacao-externa", mutation(reg_path.relative_to(repo),
                                    lambda t: t.replace(OUT_END, OUT_END + "\n" + OUT_END, 1)), {}),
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
    table_path.write_text(json.dumps([e for e in table if e.get("id") != "zcode"],
                                     ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def double_registration() -> None:
    dst = repo / "hooks" / "zcode"
    dst.mkdir(parents=True, exist_ok=True)
    for name in ("target", "registration.block"):
        shutil.copyfile(adapter / name, dst / name)


drop_entry.restore_path = table_path
negative("entrada-tabela-removida", drop_entry)
double_registration.restore_path = None
negative("registro-duplo", double_registration)

real_after = global_manifest(work / "real-globals-after.manifest", real_home())
github_after = manifest(work / "github-after.manifest", (ROOT / ".github", "GITHUB"))
report(diff(real_before, real_after) == [],
       "baseline dos 7 globais reais (sha256+size+mode+mtime) diff zero",
       "diff=" + repr(diff(real_before, real_after))[:200])
report(diff(github_before, github_after) == [],
       "baseline de NeoGoAgents/.github/ diff zero",
       "diff=" + repr(diff(github_before, github_after))[:200])

rss_kb = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
print(f"RSS harness (maxrss): {rss_kb} KiB / {rss_kb / 1024:.1f} MiB", flush=True)
if failures:
    print("\n".join("ERRO: " + item for item in failures), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print(f"PASS: E.13 sandbox completa com memoria limitada; WORK={work}", flush=True)
