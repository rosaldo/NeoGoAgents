#!/usr/bin/env -S uvx python
"""Verificação local e somente leitura do adapter Gemini CLI (instruction-driven).

Uso: uvx python adapters/gemini-cli/verify.py
Saída: OK por checagem; ERRO com correção e código 3 em caso de drift.
Nenhuma escrita é realizada: este verificador apenas lê o repo.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "gemini-cli"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"

# Montado aos pedaços: o verificador não deve conter marcadores literais.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "gemini-cli-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "gemini-cli-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"  # evita token literal que o gate confundiria com ponteiro
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "repo:.gemini/agents/maestro.md"
EXIT_DRIFT = 3

errors: list[str] = []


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


for path in (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             README):
    check(path.is_file(), f"artefato presente: {path.relative_to(ROOT)}",
          f"crie {path.relative_to(ROOT)} antes de validar")

if not errors:
    reg_bytes = (HERE / "registration.block").read_bytes()
    reg_text = reg_bytes.decode("utf-8")
    lines = reg_text.splitlines()

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block com par externo na primeira/ultima linha",
          "use exatamente um par BEGIN/END do Gemini CLI nas linhas extremas")
    check(reg_text.count(OUT_BEGIN) == 1 and reg_text.count(OUT_END) == 1,
          "marcadores externos unicos",
          "remova marcadores repetidos ou parciais")
    check(reg_bytes.endswith(b"\n"), "registration.block termina com newline",
          "acrescente o newline final")

    check(reg_text.count(RULE_BEGIN) == 1 and reg_text.count(RULE_END) == 1,
          "marcadores internos da regra unicos",
          "remova BEGIN/END internos duplicados; mantenha um unico par da regra")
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
          "copie adapters/maestro-agent-lookup.rule.md integralmente para dentro do bloco marcado")
    check(CLI in reg_text and reg_text.count(CLI) == 1,
          "CLI A.2 unico e com caminho relativo",
          "use uma unica referencia a 'uvx python <install-dir>/agent-lookup.py --name <agente>'")
    check("instruction-driven" in reg_text,
          "modo instruction-driven declarado no modelo do alvo",
          "declare explicitamente o modo no conteudo do registration.block")
    check("por REGRA, não por hook" in reg_text and "paridade de enforcement" in reg_text,
          "fail-closed por regra e sem paridade afirmada",
          "documente que a ausencia de lookup bloqueia por REGRA, nao por hook, sem paridade")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "sem bloco de nomes, slugs, descricoes, ferramentas ou indice duplicados",
          "remova qualquer lista de agentes, descricao ou campo do indice do modelo")
    check(not (ROOT / "hooks" / "gemini-cli").exists(),
          "sem staging manual em hooks/gemini-cli",
          "use apenas adapters/gemini-cli/ como raiz do adapter")

    readme = (README).read_text(encoding="utf-8")
    check("instruction-driven" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README com modo, alvo e CLI", "documente modo, alvo e CLI no README do adapter")
    check("integration" not in readme.lower().split("\n")[0].lower(),
          "README rotulado como adapter Gemini CLI", "use o titulo do adapter na primeira linha")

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
        entry = next((item for item in table if item.get("id") == "gemini-cli"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "instruction-driven"
              and entry.get("target") == EXPECTED_TARGET
              and entry.get("scope") == "repo",
              "entrada gemini-cli coerente na tabela declarativa",
              "ajuste modo/alvo/escopo da entrada gemini-cli sem alterar outras entradas")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"tabela com os {len(canonical)} ids canonicos",
              "restaure as entradas da tabela a partir dos ids de tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: adapter Gemini CLI instruction-driven coerente; nenhuma escrita realizada.")
