#!/usr/bin/env -S uvx python
"""Verificação local e somente leitura do adapter Vibe (instruction-driven).

Uso: uvx python integrations/vibe/verify.py
Saída: OK por checagem; ERRO com correção e exit 3 em caso de drift.
Nenhuma escrita é realizada: este verificador apenas lê o repo.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "integrations" / "vibe"
RULE = ROOT / "integrations" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "integrations" / "maestro-adapters.json"
TOOLS = ROOT / "integrations" / "tools.json"
INSTALL = ROOT / "scripts" / ("install" + chr(46) + "sh")

# Marcadores montados aos pedaços: o verificador não contém marcadores literais.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "vibe-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "vibe-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
WRONG_CLI = "install-maestro-" + "lookup" + chr(46) + "sh"
HARNESS_NAME = "verify-" + "sandbox" + chr(46) + "py"
SELF_NAME = "integrations/vibe/" + "verify" + chr(46) + "py"
HARNESS_PATH = "integrations/vibe/" + HARNESS_NAME
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "repo:.vibe/prompts/maestro.md"
EXIT_DRIFT = 3

errors: list[str] = []


def tracked_files(directory: Path) -> list[Path]:
    """Adapter files git tracks or would track: ignored converter output (agents/, prompts/) does not count."""
    try:
        out = subprocess.run(["git", "-C", str(ROOT), "ls-files", "-z", "--cached", "--others",
                              "--exclude-standard", "--", str(directory)],
                             capture_output=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError):
        # Not a git checkout (e.g. a tar copy of the tracked files): every file there counts.
        return [p for p in directory.rglob("*") if p.is_file()]
    return [ROOT / name for name in out.decode("utf-8").split("\0") if name and (ROOT / name).is_file()]


def check(condition: bool, message: str, fix: str) -> None:
    if condition:
        print("OK       " + message)
    else:
        errors.append(f"ERRO: {message}\n  Correção: {fix}")


def block_bytes(raw: bytes, begin: str, end: str) -> bytes | None:
    lines = raw.decode("utf-8", "replace").splitlines(keepends=True)
    starts = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == begin]
    stops = [i for i, line in enumerate(lines) if line.rstrip("\r\n") == end]
    if len(starts) != 1 or len(stops) != 1 or starts[0] >= stops[0]:
        return None
    return "".join(lines[starts[0] + 1:stops[0]]).encode("utf-8")


def marker_counts(path: Path) -> dict[str, int]:
    text = path.read_text(encoding="utf-8", errors="replace")
    return {name: text.count(name)
            for name in (OUT_BEGIN, OUT_END, RULE_BEGIN, RULE_END,
                         NAMES_BEGIN)}


def bad_pointers(text: str) -> list[str]:
    found: list[str] = []
    for token in sorted(set(re.findall(
            r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
        low = token.lower()
        if low.endswith((".py", ".sh")):
            allowed = (low.endswith("agent-lookup.py")
                       or low.endswith("/scripts/agent-lookup.py")
                       or low == SELF_NAME or low == HARNESS_PATH)
        elif low.endswith((".json", ".jsonl")) and (
                "agent" in low or "index" in low or "catalog" in low):
            allowed = (low == "agents/" + INDEX_TOKEN
                       or low.endswith("/agents/" + INDEX_TOKEN))
        else:
            continue
        if not allowed:
            found.append(token)
    return found


for path in (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             HERE / "README.md", INSTALL):
    check(path.is_file(), f"artefato presente: {path.relative_to(ROOT)}",
          f"crie {path.relative_to(ROOT)} antes de validar")

if not errors:
    reg_bytes = (HERE / "registration.block").read_bytes()
    reg_text = reg_bytes.decode("utf-8")
    lines = reg_text.splitlines()
    counts = marker_counts(HERE / "registration.block")

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block com par externo na primeira/ultima linha",
          "use exatamente um par BEGIN/END do Vibe nas linhas extremas, na ordem correta")
    check(all(counts[name] == 1 for name in (OUT_BEGIN, OUT_END, RULE_BEGIN, RULE_END)),
          "marcadores externos e internos unicos (END ausente/trocado detectado)",
          "remova marcadores repetidos/trocados; mantenha um par externo e um par da regra")
    check(reg_bytes.endswith(b"\n"), "registration.block termina com newline",
          "acrescente o newline final")
    repeated = []
    for line in lines:
        marker = line.rstrip("\r\n")
        if MARKER_LINE.fullmatch(marker) and reg_text.count(marker) != 1:
            repeated.append(marker)
    check(not repeated, "nenhum marcador interno/externo duplicado",
          "deixe cada linha de marcador exatamente uma vez: " + ", ".join(sorted(set(repeated))))

    rule_content = block_bytes(reg_bytes, RULE_BEGIN, RULE_END)
    check(rule_content == RULE.read_bytes(),
          "bloco da regra byte identico ao template B.2",
          "copie integrations/maestro-agent-lookup.rule.md integralmente para dentro do bloco marcado")
    check(CLI in reg_text and reg_text.count(CLI) == 1,
          "CLI A.2 unico e com caminho relativo",
          "use uma unica referencia a 'uvx python <install-dir>/agent-lookup.py --name <agente>'")

    check("instruction-driven" in reg_text,
          "modo instruction-driven declarado no modelo do alvo",
          "declare explicitamente o modo no conteudo do registration.block")
    check("por REGRA, não por hook" in reg_text and "sem delegação" in reg_text,
          "fail-closed por regra, nao por hook",
          "documente que ausencia/falha do lookup bloqueia a delegação por REGRA, nao por hook")
    check("paridade de enforcement" in reg_text
          and "sem enforcement determinístico" in reg_text,
          "sem paridade e sem enforcement deterministico afirmado",
          "declare explicitamente ausencia de paridade e de enforcement deterministico")
    check("preservado byte a byte" in reg_text,
          "preservacao do conteudo pre-existente declarada no modelo",
          "documente que o conteudo de .vibe/prompts/maestro.md fora do bloco e preservado byte a byte")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "sem bloco de nomes, slugs, descricoes, ferramentas ou indice duplicados",
          "remova qualquer lista de agentes, descricao ou campo do indice do modelo")
    check(not bad_pointers(reg_text), "sem ponteiros de CLI/indice divergentes no modelo do alvo",
          "remova ponteiros invalidos: " + ", ".join(bad_pointers(reg_text)))

    check(not (ROOT / "hooks" / "vibe").exists(),
          "sem registro externo em hooks/vibe",
          "use apenas integrations/vibe/ como raiz do adapter")
    rule_bullets = [line for line in RULE.read_text(encoding="utf-8").splitlines()
                    if line.startswith("- ")]
    for path in sorted(p for p in tracked_files(HERE) if p.name != "registration.block"):
        own = marker_counts(path)
        check(not any(own.values()),
              f"sem copia de marcadores em {path.relative_to(ROOT)}",
              "remova marcadores BEGIN/END duplicados fora de registration.block")
        text = path.read_text(encoding="utf-8", errors="replace")
        check(not any(bullet in text for bullet in rule_bullets),
              f"sem copia do corpo da regra em {path.relative_to(ROOT)}",
              "remova a segunda copia do corpo da regra; mantenha apenas o bloco marcado")

    readme = (HERE / "README.md").read_text(encoding="utf-8")
    check(readme.splitlines()[0].lower().startswith("# adapter vibe"),
          "README rotulado como adapter Vibe", "use o titulo do adapter na primeira linha")
    check("instruction-driven" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README com modo, alvo e CLI", "documente modo, alvo e CLI no README do adapter")
    check("por REGRA, não por hook" in readme and "paridade" in readme.lower(),
          "README com fail-closed por regra e sem paridade",
          "documente bloqueio por REGRA, nao por hook, e ausencia de paridade")
    check("preservado byte a byte" in readme,
          "README com prova de preservacao e ponteiro para o harness",
          "documente a preservacao byte a byte e o verificador de sandbox")
    check(WRONG_CLI not in readme and not bad_pointers(readme),
          "README sem ponteiro para instalador/CLI divergente",
          "cite apenas scripts/agent-lookup.py como CLI; remova outros caminhos de script")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "target com o prefixo repo: esperado",
          f"escreva exatamente uma linha: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "tabela declarativa e tools.json sao JSON validos",
              f"corrija o JSON invalido: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "vibe"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "instruction-driven"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "repo",
              "entrada vibe coerente na tabela declarativa",
              "ajuste modo/alvo/escopo da entrada vibe sem alterar outras entradas")
        check(isinstance(entry, dict)
              and "sem paridade" in entry.get("verification", "").lower()
              and "sem hook" in entry.get("verification", "").lower(),
              "verificação da tabela registra convencao sem hook e sem paridade",
              "descreva a superficie instruction-driven sem hook e sem paridade")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"tabela com os {len(canonical)} ids canonicos",
              "restaure as entradas da tabela a partir dos ids de tools.json")

    install_text = INSTALL.read_text(encoding="utf-8", errors="replace")
    check('splice_text(existing, block' in install_text
          and "style = style_for(destination)" in install_text
          and 'lines[:b_lines[0]]' in install_text
          and 'lines[e_lines[0] + 1:]' in install_text,
          "instalador emenda blocos sem reescrever o arquivo integralmente",
          "use splice_text com preservacao de prefixo/sufixo para alvos nao-JSON")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: adapter Vibe instruction-driven coerente; nenhuma escrita realizada.")
