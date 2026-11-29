#!/usr/bin/env bash
# install-maestro-lookup.sh — B.3: instalacao explicita do lookup do Maestro.
#
# Uso:
#   ./scripts/install-maestro-lookup.sh                 # DRY-RUN, somente leitura
#   ./scripts/install-maestro-lookup.sh --sync-globals   # unica acao de mutacao
#
# Todo o trabalho e feito por um helper Python embutido, invocado apenas como
# `uvx python -`. O helper valida TODOS os alvos em memoria antes de escrever:
# alvos JSON recebem merge real (parse, entry neogo, serializacao valida);
# alvos de texto/TOML/JS usam blocos marcados; nada e escrito no dry-run.
#
# A tabela declarativa templates/maestro-adapters.json (E.0) enumera os alvos;
# este instalador apenas a itera e descobre hooks/<adapter>/ e
# integrations/<adapter>/ por registration.block + target. Registro duplo do
# mesmo id nas duas raizes e ambiguidade = fail closed. Nada fixo aqui.
# Sem background, sem servidor, sem rede e sem instalacao de dependencias.
# Caminhos do repo vem de BASH_SOURCE, nunca absolutos hardcoded.

set -euo pipefail

EXIT_USAGE=2
EXIT_FAIL_CLOSED=3
EXIT_IO=4

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" || exit 1; pwd -P)"
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." || exit 1; pwd -P)"
HOME_DIR="${HOME:-}"

usage() {
  cat <<'EOF'
Uso: ./scripts/install-maestro-lookup.sh [OPCAO]

Instala a regra de lookup do Maestro e registra os adapters descobertos em
hooks/ ou integrations/. Sem --sync-globals e DRY-RUN: valida, imprime o plano e
nao escreve.

Opcoes:
  --sync-globals   unica acao de mutacao; altera arquivos em $HOME ou no repo
  -h, --help       mostra esta ajuda e sai

Tabela declarativa (E.0): templates/maestro-adapters.json, uma entrada por id
com id, modo, alvo, escopo e verificação. O instalador itera a tabela; os ids
canonicos vem de tools.json. Nenhum id fica fixo neste script.

Contrato do adapter descoberto (qualquer id da tabela, em duas raizes):
  hooks/<adapter>/registration.block      bloco marcado a registrar
  hooks/<adapter>/target                  uma linha: caminho relativo
  integrations/<adapter>/registration.block  o mesmo contrato
  integrations/<adapter>/target              o mesmo contrato
      caminho sem prefixo ou com ~/  -> relativo a $HOME (escopo user)
      prefixo repo:                  -> relativo a raiz do repo (escopo repo)
  Diretorio sem nenhum dos dois arquivos nao e adapter e e ignorado.
  Mesmo id nas duas raizes = ambiguidade = FAIL. Alvo divergente = FAIL.
  Adapter ainda nao criado = PENDENTE/NA, nao FAIL (tasks E.1-E.13).

Alvos .json sao mesclados como JSON (entry neogo); os demais usam blocos
marcados. Marcadores parciais, JSON invalido ou entry duplicada = fail closed.

Exemplos:
  ./scripts/install-maestro-lookup.sh
  ./scripts/install-maestro-lookup.sh --sync-globals

Codigos de saida: 0 sucesso/dry-run; 2 uso invalido ou fonte ausente;
3 falha fechada; 4 erro de E/S.
EOF
}

SYNC=0
case $# in
  0) ;;
  1)
    case "$1" in
      --sync-globals) SYNC=1 ;;
      -h|--help) usage; exit 0 ;;
      *)
        printf 'ERRO [2]: opcao desconhecida: %s\n' "$1" >> /dev/stderr
        printf '  Correcao: execute sem argumentos para dry-run ou --help.\n' >> /dev/stderr
        exit "$EXIT_USAGE"
        ;;
    esac
    ;;
  *)
    printf 'ERRO [2]: argumentos em excesso\n' >> /dev/stderr
    printf '  Correcao: use no maximo --sync-globals.\n' >> /dev/stderr
    exit "$EXIT_USAGE"
    ;;
esac

if [[ -z "$HOME_DIR" || ! -d "$HOME_DIR" ]]; then
  printf 'ERRO [2]: HOME nao esta definido ou nao e diretorio\n' >> /dev/stderr
  printf '  Correcao: defina HOME para o diretorio do usuario.\n' >> /dev/stderr
  exit "$EXIT_USAGE"
fi

uvx python - "$SYNC" "$REPO_ROOT" "$HOME_DIR" <<'PY'
import json
import os
import re
import stat
import sys
import tempfile
from pathlib import Path

import pwd

SYNC = sys.argv[1] == "1"
ROOT = Path(sys.argv[2])
HOME = Path(sys.argv[3])


def real_user_home():
    """HOME real do usuario do processo, independente de $HOME apontar para sandbox."""
    try:
        return Path(pwd.getpwuid(os.getuid()).pw_dir)
    except KeyError:
        return Path.home()


def guard_sync_home():
    """Fail closed antes de qualquer escrita em --sync-globals."""
    if not SYNC:
        return
    resolved = HOME.resolve()
    real_home = real_user_home().resolve()
    sandbox_home = os.environ.get("NEOGO_SANDBOX_HOME", "")
    allow_real = os.environ.get("NEOGO_ALLOW_REAL_HOME", "") == "1"

    if resolved == real_home:
        if not allow_real:
            raise Fail(
                "escrita bloqueada: HOME resolvido (%s) e o HOME real do usuario"
                % resolved,
                "use sandbox com HOME=<dir-falso> e NEOGO_SANDBOX_HOME=<dir-falso> "
                "iguais; NEOGO_ALLOW_REAL_HOME=1 e a unica via para globais reais "
                "e nunca deve ser usada neste pipeline",
            )
        # NEOGO_ALLOW_REAL_HOME=1: unica via explicita; nao usada neste pipeline.
        return

    # Modo sandbox: HOME falso exige NEOGO_SANDBOX_HOME definido e igual.
    if not sandbox_home:
        raise Fail(
            "escrita bloqueada: NEOGO_SANDBOX_HOME nao definido para HOME nao-real (%s)"
            % resolved,
            "defina NEOGO_SANDBOX_HOME=<dir-falso> igual ao HOME usado; "
            "para globais reais, use NEOGO_ALLOW_REAL_HOME=1 com autorizacao explicita",
        )
    sandbox_resolved = Path(sandbox_home).resolve()
    if sandbox_resolved != resolved:
        raise Fail(
            "escrita bloqueada: NEOGO_SANDBOX_HOME (%s) diverge do HOME usado (%s)"
            % (sandbox_resolved, resolved),
            "defina HOME e NEOGO_SANDBOX_HOME para o mesmo diretorio falso de sandbox",
        )


RULE = ROOT / "templates" / "maestro-agent-lookup.rule.md"
ADAPTERS_TABLE = ROOT / "templates" / "maestro-adapters.json"
CLI = ROOT / "scripts" / "agent-lookup.py"
INDEX = ROOT / "catalog" / "agents.index.json"
TOOLS = ROOT / "tools.json"
ADAPTER_ROOTS = (ROOT / "hooks", ROOT / "integrations")
ADAPTER_FIELDS = {"id", "modo", "alvo", "escopo", "verificação"}
ADAPTER_MODES = {"hook-capable", "instruction-driven"}
ADAPTER_SCOPES = {"user", "repo"}
RULE_BEGIN = "<!-- BEGIN neogo-agent-lookup-rule -->"
RULE_END = "<!-- END neogo-agent-lookup-rule -->"
IMPORT_LINE = "@AGENTS.md"
RULE_TARGETS = (
    (".config/opencode/AGENTS.md", "regra OpenCode"),
    (".codex/AGENTS.md", "regra Codex"),
    (".claude/AGENTS.md", "regra Claude"),
)

EXIT_USAGE = 2
EXIT_FAIL_CLOSED = 3
EXIT_IO = 4


class Fail(Exception):
    def __init__(self, message, fix, code=EXIT_FAIL_CLOSED):
        super().__init__(message)
        self.message = message
        self.fix = fix
        self.code = code


def read_bytes(path, label, code=EXIT_IO):
    try:
        return path.read_bytes()
    except OSError as exc:
        raise Fail("nao foi possivel ler %s (%s)" % (label, exc.strerror or exc),
                   "verifique se o arquivo existe e e legivel: %s" % path, code)


def decode(data, path):
    try:
        return data.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise Fail("%s nao e UTF-8 valido (byte %d)" % (path, exc.start),
                   "converta o arquivo para UTF-8 sem BOM: %s" % path)


MARKER_TOKEN = re.compile(r"\b(BEGIN|END)\s+(neogo-[A-Za-z0-9_-]+)\b")


def newline_of(text):
    return "\r\n" if "\r\n" in text else "\n"


def exact_lines(text, marker):
    return [i for i, line in enumerate(text.splitlines(keepends=True))
            if line.rstrip("\r\n") == marker]


def block_contract(block_bytes, label):
    text = decode(block_bytes, label)
    if not text.endswith("\n"):
        raise Fail("%s nao termina com newline" % label,
                   "acrescente o newline final ao bloco: %s" % label)
    lines = text.splitlines(keepends=True)
    begin = lines[0].rstrip("\r\n")
    end = lines[-1].rstrip("\r\n")
    begin_m = MARKER_TOKEN.search(begin)
    end_m = MARKER_TOKEN.search(end)
    if not begin_m or begin_m.group(1).upper() != "BEGIN":
        raise Fail("marcador BEGIN ausente/invalido em %s: %r" % (label, begin),
                   "a primeira linha deve ser um marcador BEGIN neogo-* valido")
    if not end_m or end_m.group(1).upper() != "END":
        raise Fail("marcador END ausente/invalido em %s: %r" % (label, end),
                   "a ultima linha deve ser um marcador END neogo-* valido correspondente")
    if begin_m.group(2).lower() != end_m.group(2).lower():
        raise Fail("par BEGIN/END divergente em %s (%s != %s)"
                   % (label, begin_m.group(2), end_m.group(2)),
                   "use o mesmo nome neogo-* no BEGIN e no END do registration.block")
    # Forma exata do marcador: rejeita parciais (ex.: falta '-->' ou aspas/chave JSON).
    marker_line_re = re.compile(
        r'^\s*,?\s*(?:(?:"(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+"\s*:\s*"")'
        r'|(?:(?:#|//)\s*)?<!--\s*(?:BEGIN|END)\s+neogo-[A-Za-z0-9_-]+\s*-->)\s*,?\s*$'
    )
    if not marker_line_re.fullmatch(begin):
        raise Fail("marcador BEGIN parcial/malformado em %s: %r" % (label, begin),
                   "use a forma exata do marcador BEGIN (comentario HTML/#/ // ou string JSON)")
    if not marker_line_re.fullmatch(end):
        raise Fail("marcador END parcial/malformado em %s: %r" % (label, end),
                   "use a forma exata do marcador END (comentario HTML/#/ // ou string JSON)")
    if begin == end:
        raise Fail("marcadores invalidos em %s" % label,
                   "BEGIN e END devem ser marcadores distintos")
    if text.count(begin) != 1 or text.count(end) != 1:
        raise Fail("marcadores duplicados ou parciais em %s" % label,
                   "deixe exatamente um par %s / %s no bloco" % (begin, end))
    # Qualquer marcador interno duplicado (ex.: neogo-agent-lookup-rule embutido)
    # e fail closed antes de qualquer escrita, mesmo que BEGIN/END externos sejam unicos.
    internal_markers = [line.rstrip("\r\n") for line in lines[1:-1]
                        if MARKER_TOKEN.search(line.rstrip("\r\n"))]
    for marker in internal_markers:
        if text.count(marker) != 1:
            raise Fail("marcador interno duplicado ou parcial em %s: %s"
                       % (label, marker),
                       "remova a duplicacao de %s no registration.block antes de sincronizar"
                       % marker)
    return begin, end, text


RELATIVE_SPECIFIER = re.compile(r'(["\'])((?:\./|\.\./)[^"\'\n]+)\1')


def rewrite_relative_specifiers(text, source_path, dest_dir):
    """Reaponta specifiers relativos para o destino, sem caminho absoluto do checkout."""
    def replace(match):
        quote, spec = match.group(1), match.group(2)
        resolved = (source_path.parent / spec).resolve()
        relative = os.path.relpath(resolved, dest_dir).replace(os.sep, "/")
        if not relative.startswith("."):
            relative = "./" + relative
        return quote + relative + quote

    return RELATIVE_SPECIFIER.sub(replace, text)


def companion_ops(directory, destination):
    """Copia recursos acompanhantes declarados em <adapter>/resource."""
    manifest = directory / "resource"
    if not manifest.is_file():
        return []
    ops = []
    raw_lines = decode(read_bytes(manifest, str(manifest)), str(manifest)).splitlines()
    for number, raw in enumerate(raw_lines, 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) != 2:
            raise Fail("recurso invalido em %s linha %d" % (manifest, number),
                       "use '<origem-relativa-ao-repo> <nome-do-arquivo-no-alvo>'")
        src_rel, name = parts
        if name.startswith(".") or "/" in name or "\\" in name:
            raise Fail("nome de recurso invalido em %s: %s" % (manifest, name),
                       "use um nome de arquivo simples, sem barras ou ponto inicial")
        source = ROOT / src_rel
        if not source.is_file():
            raise Fail("recurso ausente: %s" % src_rel,
                       "adicione %s ao checkout" % source)
        if not source.resolve().is_relative_to(ROOT.resolve()):
            raise Fail("recurso fora do checkout: %s" % src_rel,
                       "declare um arquivo dentro da raiz do repo")
        text = decode(read_bytes(source, src_rel), src_rel)
        rewritten = rewrite_relative_specifiers(text, source, destination.parent)
        if str(ROOT.resolve()) in rewritten:
            raise Fail("recurso %s contem caminho absoluto do checkout" % src_rel,
                       "remova o caminho absoluto da fonte antes de sincronizar")
        ops.append({"label": "recurso %s" % name,
                    "target": destination.parent / name,
                    "data": rewritten.encode("utf-8"),
                    "action": "copiar/reescrever"})
    return ops


def splice_text(existing, block_text, begin, end, label, style):
    if style == "toml" and not begin.lstrip().startswith("#"):
        raise Fail("marcador TOML invalido em %s: %s" % (label, begin),
                   "use um comentario TOML, por exemplo # %s" % begin)
    if style == "js" and not begin.lstrip().startswith("//"):
        raise Fail("marcador JS invalido em %s: %s" % (label, begin),
                   "use um comentario JS, por exemplo // %s" % begin)
    if style == "md" and not begin.lstrip().startswith("<!--"):
        raise Fail("marcador Markdown invalido em %s: %s" % (label, begin),
                   "use um comentario HTML, por exemplo %s" % begin)

    text = decode(existing, label)
    nl = newline_of(text)
    b_lines = exact_lines(text, begin)
    e_lines = exact_lines(text, end)
    b_sub = text.count(begin)
    e_sub = text.count(end)
    if not b_lines and not e_lines:
        if b_sub or e_sub:
            raise Fail("marcador parcial em %s" % label,
                       "remova o trecho incompleto de %s antes de sincronizar" % label)
        prefix = text + (nl if text and not text.endswith("\n") else "")
        return (prefix + block_text).encode("utf-8"), "acrescentar bloco"
    if len(b_lines) == 1 and len(e_lines) == 1 and b_sub == 1 and e_sub == 1:
        if b_lines[0] >= e_lines[0]:
            raise Fail("bloco fora de ordem em %s" % label,
                       "coloque %s antes de %s" % (begin, end))
        lines = text.splitlines(keepends=True)
        out = ("".join(lines[:b_lines[0]]) + block_text
               + "".join(lines[e_lines[0] + 1:]))
        return out.encode("utf-8"), "substituir somente o bloco"
    raise Fail("bloco parcial ou duplicado em %s (BEGIN=%d/%d END=%d/%d)"
               % (label, len(b_lines), b_sub, len(e_lines), e_sub),
               "restaure exatamente um par %s / %s em %s" % (begin, end, label))


def append_line(existing, line, label):
    text = decode(existing, label)
    nl = newline_of(text)
    found = exact_lines(text, line)
    if len(found) > 1:
        raise Fail("linha %s duplicada em %s" % (line, label),
                   "remova as duplicatas manualmente antes de sincronizar")
    if len(found) == 1:
        return existing, "inalterado"
    prefix = text + (nl if text and not text.endswith("\n") else "")
    return (prefix + line + nl).encode("utf-8"), "acrescentar linha ausente"


def is_neogo(entry):
    if isinstance(entry, dict):
        return "neogo" in entry
    return isinstance(entry, str) and "neogo" in entry


def merge_json_array(current, incoming, label):
    if current is None:
        current = []
    if not isinstance(current, list) or not isinstance(incoming, list):
        raise Fail("estrutura de hooks/plugins invalida em %s" % label,
                   "corrija o JSON para usar arrays em hooks/plugins")
    hits = [entry for entry in current if is_neogo(entry)]
    if len(hits) > 1:
        raise Fail("entry neogo duplicada em %s (%d ocorrencias)" % (label, len(hits)),
                   "remova as entradas neogo excedentes antes de sincronizar")
    return [entry for entry in current if not is_neogo(entry)] + list(incoming)


def inject_markers(entries, marker_keys, fragment):
    """Marca a entry neogo com o par BEGIN/END do bloco, como strings JSON."""
    for entry in entries:
        if not isinstance(entry, dict) or "neogo" not in entry:
            continue
        for marker in marker_keys:
            entry[marker] = fragment[marker]
        return True
    return False


def merge_json(existing, block_text, label):
    text = decode(existing, label)
    try:
        base = json.loads(text) if text.strip() else {}
    except json.JSONDecodeError as exc:
        raise Fail("JSON invalido em %s (linha %d coluna %d)" % (label, exc.lineno, exc.colno),
                   "corrija o JSON de %s antes de sincronizar" % label)
    if not isinstance(base, dict):
        raise Fail("raiz de %s nao e objeto JSON" % label,
                   "a raiz de %s deve ser um objeto" % label)
    try:
        fragment = json.loads("{\n" + block_text + "\n}")
    except json.JSONDecodeError as exc:
        raise Fail("fragmento JSON invalido em %s (linha %d coluna %d)"
                   % (label, exc.lineno, exc.colno),
                   "o registration.block deve ser um fragmento de objeto JSON valido")

    marker_keys = [key for key in fragment
                   if key.startswith("BEGIN ") or key.startswith("END ")]
    if not marker_keys:
        raise Fail("marcadores de bloco ausentes no fragmento de %s" % label,
                   "a primeira e a ultima linha de registration.block devem ser marcadores BEGIN/END")
    begin_keys = [key for key in marker_keys if key.startswith("BEGIN ")]
    end_keys = [key for key in marker_keys if key.startswith("END ")]
    if not begin_keys or not end_keys:
        raise Fail("par de marcadores incompleto no fragmento de %s" % label,
                   "forneca exatamente um par BEGIN/END em registration.block")
    for marker in marker_keys:
        seen = text.count(marker)
        if seen > 1:
            raise Fail("marcador %s duplicado em %s (%d ocorrencias)" % (marker, label, seen),
                       "remova as ocorrencias excedentes antes de sincronizar")
    seen_begin = text.count(begin_keys[0])
    seen_end = text.count(end_keys[0])
    if (seen_begin == 0) != (seen_end == 0):
        raise Fail("marcador parcial em %s (BEGIN=%d END=%d)" % (label, seen_begin, seen_end),
                   "restaure o par %s / %s em %s" % (begin_keys[0], end_keys[0], label))

    # Marcadores antigos fora da entry sao removidos antes de marca-la.
    for marker in marker_keys:
        base.pop(marker, None)
    payload = {k: v for k, v in fragment.items() if k not in marker_keys}
    if not payload:
        raise Fail("fragmento JSON sem payload em %s" % label,
                   "inclua hooks, plugin ou plugins no registration.block")
    unknown = set(payload) - {"hooks", "plugin", "plugins"}
    if unknown:
        raise Fail("chaves nao suportadas no fragmento de %s: %s" % (label, sorted(unknown)),
                   "use somente hooks, plugin ou plugins no registration.block")
    injected = False
    for key, value in payload.items():
        if key == "hooks":
            if not isinstance(value, dict):
                raise Fail("hooks invalido no fragmento de %s" % label,
                           "hooks deve ser um objeto de eventos")
            target_hooks = base.setdefault("hooks", {})
            if not isinstance(target_hooks, dict):
                raise Fail("hooks invalido em %s" % label, "corrija hooks para objeto JSON")
            for event, entries in value.items():
                merged = merge_json_array(
                    target_hooks.get(event), entries, "%s:hooks.%s" % (label, event))
                if not injected:
                    injected = inject_markers(merged, marker_keys, fragment)
                target_hooks[event] = merged
        else:
            merged = merge_json_array(base.get(key), value, "%s:%s" % (label, key))
            if not injected:
                injected = inject_markers(merged, marker_keys, fragment)
            base[key] = merged
    if not injected:
        raise Fail("nenhuma entry neogo objeto encontrada no fragmento de %s" % label,
                   "adicione uma entry com a chave neogo e valor objeto ao registration.block")
    return (json.dumps(base, indent=2, ensure_ascii=False) + "\n").encode("utf-8"), \
        "merge JSON da entry neogo (com marcadores)"


def style_for(path):
    suffix = path.suffix
    if suffix == ".json":
        return "json"
    if suffix == ".toml":
        return "toml"
    if suffix in (".mjs", ".js", ".cjs", ".ts"):
        return "js"
    return "md"


def resolve_target(spec, adapter):
    base = HOME
    relative = spec
    if spec.startswith("repo:"):
        base = ROOT
        relative = spec[len("repo:"):]
    elif spec.startswith("~/"):
        relative = spec[len("~/"):]
    if (not relative or relative.startswith("/") or ".." in relative
            or "\\" in relative or not all(c.isascii() and (c.isalnum() or c in "._/-")
                                           for c in relative)):
        raise Fail("destino inseguro em adapter %s: %s" % (adapter, spec),
                   "use um caminho relativo sem '..', opcionalmente com repo: ou ~/")
    return base / relative


def canonical_ids():
    """Ids canonicos vem de tools.json: nenhum id e fixo neste script."""
    try:
        data = json.loads(decode(read_bytes(TOOLS, "tools.json", EXIT_USAGE), str(TOOLS)))
    except json.JSONDecodeError as exc:
        raise Fail("tools.json invalido (linha %d coluna %d)" % (exc.lineno, exc.colno),
                   "corrija tools.json antes de sincronizar")
    tools = data.get("tools") if isinstance(data, dict) else None
    if not isinstance(tools, dict) or not tools:
        raise Fail("tools.json sem objeto 'tools' com os ids canonicos",
                   "restaure tools.json com a lista de harnesses suportados")
    return sorted(tools)


def load_adapters():
    """Itera a tabela E.0; falha fechada se entradas/alvos/escopos divergem."""
    raw = read_bytes(ADAPTERS_TABLE, "tabela ADAPTERS", EXIT_USAGE)
    try:
        table = json.loads(decode(raw, str(ADAPTERS_TABLE)))
    except json.JSONDecodeError as exc:
        raise Fail("tabela ADAPTERS invalida (linha %d coluna %d)"
                   % (exc.lineno, exc.colno),
                   "corrija templates/maestro-adapters.json como JSON valido")
    if not isinstance(table, list) or not table:
        raise Fail("tabela ADAPTERS nao e uma lista de entradas",
                   "use templates/maestro-adapters.json com um objeto por adapter")

    canonical = canonical_ids()
    ids, targets = set(), set()
    for position, entry in enumerate(table, 1):
        label = "tabela ADAPTERS entrada %d" % position
        if not isinstance(entry, dict) or set(entry) != ADAPTER_FIELDS:
            raise Fail("%s: campos obrigatorios ausentes ou extras" % label,
                       "use exatamente id, modo, alvo, escopo e verificacao em cada entrada")
        ident, mode, alvo, scope, verification = (
            entry["id"], entry["modo"], entry["alvo"], entry["escopo"],
            entry["verificação"])
        if not isinstance(ident, str) or not re.match(r"^[a-z][a-z0-9-]*$", ident):
            raise Fail("%s: id invalido: %r" % (label, ident),
                       "use um id kebab-case como o de tools.json")
        if ident in ids:
            raise Fail("id duplicado na tabela ADAPTERS: %s" % ident,
                       "remova a entrada repetida em templates/maestro-adapters.json")
        ids.add(ident)
        if mode not in ADAPTER_MODES:
            raise Fail("adapter %s: modo invalido: %r" % (ident, mode),
                       "use hook-capable ou instruction-driven")
        if not isinstance(verification, str) or not verification.strip():
            raise Fail("adapter %s: verificacao ausente" % ident,
                       "descreva a superficie honestamente em 'verificação'")
        if not isinstance(alvo, str):
            raise Fail("adapter %s: alvo invalido" % ident,
                       "use ~/... para user ou repo:... para projeto")
        target = resolve_target(alvo, ident)
        expected_scope = "repo" if alvo.startswith("repo:") else "user"
        if scope != expected_scope:
            raise Fail("adapter %s: escopo %r nao coincide com alvo %r"
                       % (ident, scope, alvo),
                       "use escopo 'repo' com repo:... ou 'user' com ~/...")
        if target in targets:
            raise Fail("alvo duplicado na tabela ADAPTERS: %s" % alvo,
                       "cada adapter deve possuir um alvo unico")
        targets.add(target)
        entry["_alvo_resolvido"] = str(target)

    if sorted(ids) != canonical:
        missing = sorted(set(canonical) - ids)
        extra = sorted(ids - set(canonical))
        raise Fail("tabela ADAPTERS divergente de tools.json "
                   "(total=%d, canonicos=%d, faltam=%s, extras=%s)"
                   % (len(ids), len(canonical), missing, extra),
                   "restaure as entradas faltantes em templates/maestro-adapters.json "
                   "usando os ids de tools.json")
    return table


def discover_adapters(table):
    """Descobre hooks/<id>/ e integrations/<id>/ ({target,registration.block})."""
    if not any(base.is_dir() for base in ADAPTER_ROOTS):
        return []
    declared_ids = {entry["id"] for entry in table}
    by_target = {}
    for entry in table:
        by_target.setdefault(Path(entry["_alvo_resolvido"]), []).append(entry)
    found, covered, owners = [], set(), {}
    for base in ADAPTER_ROOTS:
        if not base.is_dir():
            continue
        for directory in sorted(p for p in base.iterdir() if p.is_dir()):
            block_path = directory / "registration.block"
            target_path = directory / "target"
            if not block_path.is_file() and not target_path.is_file():
                continue  # diretorio comum do repo: nao e contrato de adapter
            name = directory.name
            for artifact in (block_path, target_path):
                if not artifact.is_file():
                    raise Fail("contrato do adapter %s incompleto: %s" % (name, artifact.name),
                               "forneca registration.block e target em %s" % directory)
            raw_target = decode(read_bytes(target_path, str(target_path)), str(target_path))
            lines = [line.strip() for line in raw_target.splitlines() if line.strip()]
            if len(lines) != 1:
                raise Fail("destino invalido em adapter %s" % name,
                           "o arquivo target deve conter exatamente uma linha nao vazia")
            destination = resolve_target(lines[0], name)
            matches = by_target.get(destination, [])
            if len(matches) != 1:
                raise Fail("adapter %s: alvo %s ausente/ambiguo na tabela ADAPTERS"
                           % (name, lines[0]),
                           "ajuste %s para um alvo declarado ou "
                           "atualize a tabela" % target_path.relative_to(ROOT))
            entry = matches[0]
            if name in declared_ids and name != entry["id"]:
                raise Fail("adapter %s: alvo diverge da entrada %s da tabela"
                           % (name, name),
                           "corrija %s ou a tabela ADAPTERS" % target_path.relative_to(ROOT))
            if entry["id"] in covered:
                raise Fail("adapter %s registrado em %s e %s (ambiguidade)"
                           % (entry["id"], owners[entry["id"]].relative_to(ROOT),
                              directory.relative_to(ROOT)),
                           "use apenas uma raiz por id: remova um dos pares "
                           "registration.block/target")
            covered.add(entry["id"])
            owners[entry["id"]] = directory
            artifacts = [item for item in directory.iterdir()
                         if item.is_file() and item.name not in ("registration.block", "target")]
            if not artifacts:
                raise Fail("adapter %s sem artefatos em %s" % (name, directory),
                           "adicione o codigo do adapter antes de registrar o hook")
            begin, end, block_text = block_contract(
                read_bytes(block_path, str(block_path)), str(block_path.relative_to(ROOT)))
            found.append({"entry": entry, "directory": directory, "destination": destination,
                          "begin": begin, "end": end, "block": block_text})
    return found


try:
    guard_sync_home()
    for path, label in ((RULE, "regra"), (CLI, "CLI"), (INDEX, "indice")):
        if not path.is_file():
            raise Fail("artefato do repo ausente: %s" % path.relative_to(ROOT),
                       "execute as tasks A.1, A.2 e B.2 antes desta instalacao", EXIT_USAGE)
    rule_bytes = read_bytes(RULE, "regra", EXIT_USAGE)
    if not rule_bytes.endswith(b"\n"):
        raise Fail("a regra nao termina com newline",
                   "acrescente o newline final ao template: %s" % RULE, EXIT_USAGE)
    rule_text = decode(rule_bytes, str(RULE))
    rule_block = RULE_BEGIN + "\n" + rule_text + RULE_END + "\n"

    ops = []

    def add(label, target, data, action):
        ops.append({"label": label, "target": target, "data": data, "action": action})

    for relative, label in RULE_TARGETS:
        target = HOME / relative
        existing = target.read_bytes() if target.exists() else b""
        data, action = splice_text(existing, rule_block, RULE_BEGIN, RULE_END,
                                   str(target), "md")
        add(label, target, data, action)

    target = HOME / ".claude" / "CLAUDE.md"
    existing = target.read_bytes() if target.exists() else b""
    data, action = append_line(existing, IMPORT_LINE, str(target))
    add("import Claude", target, data, action)

    table = load_adapters()
    discovered = discover_adapters(table)
    covered = {item["entry"]["id"] for item in discovered}

    for item in discovered:
        entry, directory = item["entry"], item["directory"]
        destination, begin, end = item["destination"], item["begin"], item["end"]
        existing = destination.read_bytes() if destination.exists() else b""
        style = style_for(destination)
        if style == "json":
            data, action = merge_json(existing, item["block"], str(destination))
        else:
            data, action = splice_text(existing, item["block"], begin, end,
                                       str(destination), style)
        add("adapter %s (%s via %s)" % (entry["id"], entry["modo"],
                                        directory.relative_to(ROOT).as_posix()),
            destination, data, action)
        for extra in companion_ops(directory, destination):
            add(**extra)

    for entry in table:
        if entry["id"] not in covered:
            print("PENDENTE/NA: adapter %s (%s) sem registro local; "
                  "artefato nao criado nesta etapa" % (entry["id"], entry["modo"]))

    print("Plano validado (nenhuma escrita sem --sync-globals):")
    for op in ops:
        print("  - %s: %s (%s)" % (op["label"], op["target"], op["action"]))

    if not SYNC:
        print("DRY-RUN: %d operacoes planejadas, 0 escritas." % len(ops))
        sys.exit(0)

    def mode_of(path):
        if path.exists():
            return stat.S_IMODE(path.stat().st_mode)
        return 0o644

    print("Aplicando %d operacoes (--sync-globals)." % len(ops))
    for op in ops:
        target = op["target"]
        data = op["data"]
        if target.exists() and target.read_bytes() == data:
            print("  inalterado: %s" % op["label"])
            continue
        parent = target.parent
        tmp = None
        try:
            parent.mkdir(parents=True, exist_ok=True)
            fd, tmp = tempfile.mkstemp(prefix=".neogo-lookup.", dir=str(parent))
            with os.fdopen(fd, "wb") as handle:
                handle.write(data)
            os.chmod(tmp, mode_of(target))
            os.replace(tmp, target)
        except OSError as exc:
            if tmp and os.path.exists(tmp):
                os.unlink(tmp)
            raise Fail("nao foi possivel gravar %s (%s)" % (target, exc.strerror or exc),
                       "verifique permissao de escrita em %s" % parent, EXIT_IO)
        print("  escrito: %s -> %s" % (op["label"], target))
    print("Concluido. Remova blocos marcados e entries neogo para reverter.")
except Fail as exc:
    print("ERRO [%d]: %s" % (exc.code, exc.message), file=sys.stderr)
    print("  Correcao: %s" % exc.fix, file=sys.stderr)
    sys.exit(exc.code)
except OSError as exc:
    print("ERRO [%d]: falha de E/S (%s)" % (EXIT_IO, exc), file=sys.stderr)
    print("  Correcao: verifique permissoes e caminhos envolvidos.", file=sys.stderr)
    sys.exit(EXIT_IO)
PY
