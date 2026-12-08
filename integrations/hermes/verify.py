#!/usr/bin/env -S uvx python
"""Verificação local e somente leitura do adapter Hermes.

Uso: ulimit -v 2097152; uvx python integrations/hermes/verify.py
Saída: OK por checagem; ERRO com correção e exit 3 em caso de drift.
Nenhuma escrita é realizada: este verificador apenas lê o repo (nunca o HOME).
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = ROOT / "integrations" / "hermes"
RULE = ROOT / "integrations" / "maestro-agent-lookup.rule.md"
TABLE = ROOT / "integrations" / "maestro-adapters.json"
TOOLS = ROOT / "integrations" / "tools.json"

# Montado aos pedaços: o verificador não conterá marcadores literais do gate.
RULE_BEGIN = "<!-- BEGIN neogo-" + "agent-lookup-rule -->"
RULE_END = "<!-- END neogo-" + "agent-lookup-rule -->"
OUT_BEGIN = "<!-- BEGIN neogo-" + "hermes-maestro-lookup -->"
OUT_END = "<!-- END neogo-" + "hermes-maestro-lookup -->"
NAMES_BEGIN = "<!-- BEGIN neogo-" + "agent-names -->"
INDEX_TOKEN = "agents.index" + ".json"
WRONG_CLI = "install-maestro-" + "lookup" + chr(46) + "sh"
MARKER_LINE = re.compile(r"<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->")
CLI = 'agent-lookup.py" --name'
EXPECTED_TARGET = "~/.hermes/config.yaml"
# A instalacao nao cita o repositorio: as evidencias ficam so no README do adapter.
EVIDENCE: tuple[str, ...] = ()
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
                       or low == "integrations/hermes/verify.py")
        elif low.endswith((".json", ".jsonl")) and (
                "agent" in low or "index" in low or "catalog" in low):
            allowed = (low == "agents/" + INDEX_TOKEN
                       or low.endswith("/agents/" + INDEX_TOKEN))
        else:
            continue
        if not allowed:
            found.append(token)
    return found


ARTIFACTS = (RULE, TABLE, TOOLS, HERE / "registration.block", HERE / "target",
             HERE / "README.md", HERE / "config.yaml.example")
for path in ARTIFACTS:
    check(path.is_file(), f"artefato presente: {path.relative_to(ROOT)}",
          f"crie {path.relative_to(ROOT)} antes de validar")

if not errors:
    raw_lines = (HERE / "registration.block").read_text(encoding="utf-8").splitlines(keepends=True)
    # The target is YAML: every line of the block is a YAML comment ("# " + text, "#" if empty).
    check(all(line.startswith("#") for line in raw_lines),
          "registration.block so com comentarios YAML (config.yaml segue valido)",
          "comece toda linha com '# ' (linha vazia: '#')")
    reg_text = "".join(line[2:] if line.startswith("# ") else line[1:] for line in raw_lines)
    reg_bytes = reg_text.encode("utf-8")
    lines = reg_text.splitlines()
    counts = marker_counts(HERE / "registration.block")

    check(bool(lines) and lines[0] == OUT_BEGIN and lines[-1] == OUT_END,
          "registration.block com par externo exato na primeira/ultima linha",
          "use exatamente um par BEGIN/END do Hermes nas linhas extremas, na ordem correta")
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

    check("hook-capable" in reg_text and "REGISTRO EVIDENCIADO" in reg_text
          and all(item in reg_text for item in EVIDENCE)
          and "neogoagents-router" in reg_text and "roteador lazy" in reg_text,
          "modo hook-capable por registro evidenciado do roteador lazy",
          "declare hook-capable por REGISTRO EVIDENCIADO citando as duas evidencias e o roteador")
    check("NÃO há paridade comprovada" in reg_text
          and "roteador lazy não é pre-tool" in reg_text
          and "PreToolUse" in reg_text and "tool.execute.before" in reg_text,
          "sem paridade comprovada e roteador lazy nao e pre-tool",
          "documente explicitamente que o roteador lazy nao e pre-tool e que nao ha paridade")
    check("sem delegação" in reg_text and "por REGRA, não por hook" in reg_text
          and "nenhum enforcement determinístico" in reg_text,
          "fail-closed por regra no ponto declarado, sem enforcement deterministico",
          "documente: ausencia/falha do lookup = sem delegacao por REGRA, nao por hook")
    check(NAMES_BEGIN not in reg_text and not re.search(r"^- \*\*", reg_text, re.M)
          and "tools_status" not in reg_text and INDEX_TOKEN not in reg_text,
          "sem bloco de nomes, slugs, descricoes, ferramentas ou indice duplicados",
          "remova qualquer lista de agentes, descricao ou campo do indice do modelo")
    check(not bad_pointers(reg_text), "sem ponteiros de CLI/indice divergentes no modelo do alvo",
          "remova ponteiros invalidos: " + ", ".join(bad_pointers(reg_text)))

    example = (HERE / "config.yaml.example").read_text(encoding="utf-8")
    example_markers = marker_counts(HERE / "config.yaml.example")
    rule_bullets = [line for line in RULE.read_text(encoding="utf-8").splitlines()
                    if line.startswith("- ")]
    check(not any(example_markers.values())
          and not any(bullet in example for bullet in rule_bullets),
          "config.yaml.example sem segunda copia de marcadores ou da regra",
          "remova marcadores e o corpo da regra do exemplo; mantenha so o contrato em registration.block")
    check("plugins:" in example and "neogoagents-router" in example
          and "preservado byte a byte" not in example
          and CLI not in example and not bad_pointers(example),
          "exemplo YAML ilustrativo e sem CLI/ponteiro divergente",
          "use apenas um exemplo de config.yaml com plugins.enabled e o roteador, sem CLI duplicada")

    # hooks/hermes holds the artifacts plugin code and tests; only a second registration root is wrong.
    check(not any((ROOT / "hooks" / "hermes" / name).exists() for name in ("registration.block", "target")),
          "sem registro externo em hooks/hermes",
          "use apenas integrations/hermes/ como raiz do adapter")
    for path in sorted(p for p in HERE.rglob("*") if p.is_file()
                       and p.name != "registration.block"):
        own = marker_counts(path)
        check(not any(own.values()),
              f"sem copia de marcadores em {path.relative_to(ROOT)}",
              "remova marcadores BEGIN/END duplicados fora de registration.block")
        text = path.read_text(encoding="utf-8", errors="replace")
        check(not any(bullet in text for bullet in rule_bullets),
              f"sem copia do corpo da regra em {path.relative_to(ROOT)}",
              "remova a segunda copia do corpo da regra; mantenha apenas o bloco marcado")

    readme = (HERE / "README.md").read_text(encoding="utf-8")
    check(readme.splitlines()[0].lower().startswith("# adapter hermes"),
          "README rotulado como adapter Hermes", "use o titulo do adapter na primeira linha")
    check("hook-capable" in readme and "instruction" not in readme.lower()
          and CLI in readme and EXPECTED_TARGET in readme
          and all(item in readme for item in EVIDENCE),
          "README com modo, alvo, CLI e evidencias",
          "documente modo, alvo, CLI e as duas evidencias no README do adapter")
    check("roteador lazy não é pre-tool" in readme
          and "NÃO há paridade comprovada" in readme
          and "PreToolUse" in readme and "tool.execute.before" in readme
          and "por REGRA, não por hook" in readme,
          "README com limites do registro e fail-closed por regra",
          "documente que o roteador lazy nao e pre-tool, sem paridade e bloqueio por REGRA")
    check("adapter hermes via integrations/hermes" in readme
          and "config.yaml.example" in readme,
          "README com contrato do gate e exemplo declarado",
          "documente o contrato target/registration.block e o exemplo config.yaml.example")
    check(WRONG_CLI not in readme and not bad_pointers(readme),
          "README sem ponteiro para instalador/CLI divergente",
          "cite apenas scripts/agent-lookup.py como CLI; remova outros caminhos de script")

    target_line = (HERE / "target").read_text(encoding="utf-8").strip()
    check(target_line == EXPECTED_TARGET, "target user-scope com ~/.hermes esperado",
          f"escreva exatamente uma linha: {EXPECTED_TARGET}")

    try:
        table = json.loads(TABLE.read_text(encoding="utf-8"))
        tools = json.loads(TOOLS.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        check(False, "tabela declarativa e tools.json sao JSON validos",
              f"corrija o JSON invalido: {exc}")
        table = tools = None
    if table is not None and tools is not None:
        entry = next((item for item in table if item.get("id") == "hermes"), None)
        canonical = sorted(tools.get("tools", {}))
        check(isinstance(entry, dict) and entry.get("mode") == "hook-capable"
              and entry.get("target") == EXPECTED_TARGET and entry.get("scope") == "user",
              "entrada hermes coerente na tabela declarativa",
              "ajuste modo/alvo/escopo da entrada hermes sem alterar outras entradas")
        check(isinstance(entry, dict)
              and "registro evidenciado" in entry.get("verification", "").lower()
              and "roteador lazy" in entry.get("verification", "").lower()
              and "sem paridade" in entry.get("verification", "").lower(),
              "verificação da tabela registra classe (a) sem paridade",
              "descreva registro evidenciado do roteador lazy e ausencia de paridade")
        check(len(table) == len(canonical) and sorted(item.get("id") for item in table) == canonical,
              f"tabela com os {len(canonical)} ids canonicos",
              "restaure as entradas da tabela a partir dos ids de tools.json")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(EXIT_DRIFT)
print("PASS: adapter Hermes hook-capable por registro/roteador lazy; sem paridade; nenhuma escrita.")
