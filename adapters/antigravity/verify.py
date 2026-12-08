#!/usr/bin/env -S uvx python
"""Verificação local e somente leitura do adapter Antigravity (hook-capable).

Uso: uvx python adapters/antigravity/verify.py
Saída: OK por checagem; ERRO com correção e exit 3 em caso de drift.
Nenhuma escrita é realizada: este verificador apenas lê o repo.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "adapters" / "antigravity"
RULE = ROOT / "adapters" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "adapters" / "maestro-adapters.json"
TOOLS = ROOT / "adapters" / "tools.json"
README = ROOT / "docs" / "adapters" / f"{HERE.name}.md"

# Montado aos pedaços: o verificador não conterá marcadores literais do gate.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "antigravity-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "antigravity-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "~/.gemini/config/skills/agency-maestro-lookup/SKILL.md"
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


def bad_pointers(text: str) -> list[str]:
    found: list[str] = []
    for token in sorted(set(re.findall(
            r"[A-Za-z0-9_./~-]+\.(?:py|sh|json|jsonl)", text))):
        low = token.lower()
        if low.endswith((".py", ".sh")):
            allowed = (low.endswith("agent-lookup.py")
                       or low.endswith("/scripts/agent-lookup.py")
                       or low == "adapters/antigravity/verify.py")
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
             README):
    check(path.is_file(), f"artefato presente: {path.relative_to(ROOT)}",
          f"crie {path.relative_to(ROOT)} antes de validar")

if not errors:
    reg_bytes = (HERE / "registration.block").read_bytes()
    reg_text = reg_bytes.decode("utf-8")
    lines = reg_text.splitlines()

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block com par externo na primeira/ultima linha",
          "use exatamente um par BEGIN/END do Antigravity nas linhas extremas")
    check(reg_text.count(OUT_BEGIN) == 1 and reg_text.count(OUT_END) == 1,
          "marcadores externos unicos", "remova marcadores repetidos ou parciais")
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

    honesty = ("hook-capable" in reg_text and "registro evidenciado" in reg_text.lower()
               and "pre-tool comprovado" in reg_text.lower()
               and "paridade" in reg_text.lower()
               and "PreToolUse" in reg_text and "tool.execute.before" in reg_text)
    check(honesty, "modo hook-capable por registro evidenciado, sem pre-tool e sem paridade",
          "declare registro evidenciado, ausencia de pre-tool comprovado e "
          "sem paridade com PreToolUse/tool.execute.before")
    check("sem delegação" in reg_text and "por REGRA" in reg_text
          and "ponto de interceptação declarado" in reg_text,
          "fail-closed por REGRA no ponto de interceptacao declarado",
          "documente: falha do lookup = sem delegação, por REGRA, no ponto declarado")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "sem bloco de nomes, slugs, descricoes, ferramentas ou indice duplicados",
          "remova qualquer lista de agentes, descricao ou campo do indice do modelo")
    # hooks/antigravity/ holds the artifacts hook code; the registration (block/target) lives only here.
    check(not any((ROOT / "hooks" / "antigravity" / name).exists() for name in ("registration.block", "target")),
          "sem staging manual em hooks/antigravity",
          "use apenas adapters/antigravity/ como raiz do adapter")
    check(not bad_pointers(reg_text), "sem ponteiros de CLI/indice divergentes no modelo do alvo",
          "remova ponteiros invalidos: " + ", ".join(bad_pointers(reg_text)))

    readme = (README).read_text(encoding="utf-8")
    check("hook-capable" in readme and CLI in readme and EXPECTED_TARGET in readme,
          "README com modo, alvo e CLI", "documente modo, alvo e CLI no README do adapter")
    check("pre-tool comprovado" in readme.lower() and "paridade" in readme.lower(),
          "README com limites do hook explicitos",
          "documente ausencia de pre-tool comprovado e sem paridade no README")
    check(not bad_pointers(readme),
          "README sem ponteiros de CLI/indice divergentes",
          "cite apenas scripts/agent-lookup.py como CLI; remova outros caminhos de script")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "target user-scope com ~/.gemini/... esperado",
          f"escreva exatamente uma linha: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "tabela declarativa e tools.json sao JSON validos",
              f"corrija o JSON invalido: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "antigravity"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "hook-capable"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "user",
              "entrada antigravity coerente na tabela declarativa",
              "ajuste modo/alvo/escopo da entrada antigravity sem alterar outras entradas")
        check(isinstance(entry, dict) and "registro evidenciado" in entry.get("verification", "").lower()
              and "sem paridade" in entry.get("verification", "").lower(),
              "verificação da tabela registra limites do hook",
              "descreva registro evidenciado, sem pre-tool comprovado e sem paridade")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"tabela com os {len(canonical)} ids canonicos",
              "restaure as entradas da tabela a partir dos ids de tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: adapter Antigravity hook-capable (registro evidenciado) coerente; nenhuma escrita realizada.")
