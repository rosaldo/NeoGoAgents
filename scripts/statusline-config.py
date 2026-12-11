#!/usr/bin/env -S uvx python
"""Apply one harness's status line, as declared in adapters/tools.json.

Run by scripts/install.sh (stdlib only, no network):
    uvx python scripts/statusline-config.py --tool <id> --home <dir> [--config <dir>]
        [--replace] [--plan]

The tool's `statusline` entry says what to do; this script has no per-harness code
(schema and research: docs/adapters/statusline.md):

  mechanism  command | builtin | plugin -> applied below
             default | none             -> nothing written, the reason is printed
  root       "home" (default): paths are relative to --home
             "config": paths are relative to --config (the caller's config dir)
  script     where the shared renderer (adapters/statusline/statusline.sh) goes
  files      [{src (relative to adapters/), dest}] copied as-is
  settings   the settings file; format json | toml
  set        [{key: dotted path, value}]; "{script}" in a value -> installed script path

A setting is written only when it is absent. One already equal to ours is left alone;
one set to anything else is KEPT and reported (exit 0), unless --replace: then it is
replaced and its previous value saved to <settings>.neogo-statusline.bak (JSON).

Output: one line per event, "<LEVEL>\t<message>" with LEVEL in OK, WARN, DIM, PLAN;
the installer prints them. Exit 0 on success, a kept setting or a skipped unreadable
settings file; exit 2 on a bad call or a broken tools.json entry.
"""
from __future__ import annotations

import argparse
import json
import re
import shutil
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADAPTERS = ROOT / "adapters"
RENDERER = ADAPTERS / "statusline" / "statusline.sh"
MECHANISMS = {"command", "builtin", "plugin", "default", "none"}
TOML_KEY = re.compile(r"^[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+$")
MISSING = object()


def emit(level: str, message: str) -> None:
    print(f"{level}\t{message}")


def die(message: str) -> None:
    print(f"statusline-config: {message}", file=sys.stderr)
    sys.exit(2)


def safe_rel(value: object, what: str) -> str:
    if not isinstance(value, str) or not value or value.startswith("/") or ".." in Path(value).parts:
        die(f"{what} must be a relative path without '..' (got {value!r}) — fix adapters/tools.json")
    return value


def entry_for(catalog: Path, tool: str) -> dict:
    try:
        tools = json.loads(catalog.read_text(encoding="utf-8"))["tools"]
    except Exception as exc:  # noqa: BLE001 - any parse failure is the same user error
        die(f"could not read {catalog} ({exc})")
    if tool not in tools:
        die(f"unknown tool '{tool}' — valid: {', '.join(sorted(tools))}")
    entry = tools[tool].get("statusline")
    if not isinstance(entry, dict) or entry.get("mechanism") not in MECHANISMS:
        die(f"tools.json entry '{tool}' needs statusline.mechanism in {sorted(MECHANISMS)}")
    return entry


def label(tool: str, catalog: Path) -> str:
    return json.loads(catalog.read_text(encoding="utf-8"))["tools"][tool].get("label", tool)


# --- settings file I/O ------------------------------------------------------------

def dig(data: dict, key: str):
    node = data
    for part in key.split("."):
        if not isinstance(node, dict) or part not in node:
            return MISSING
        node = node[part]
    return node


def occupied(data: dict, key: str):
    """(key, value) a write to `key` would overwrite: the key itself, or the first
    ancestor holding a non-object (e.g. `"ui": "compact"` blocks `ui.statusLine`).
    (key, MISSING) when the path is free."""
    node, parts = data, key.split(".")
    for i, part in enumerate(parts):
        if part not in node:
            return key, MISSING
        node = node[part]
        if i < len(parts) - 1 and not isinstance(node, dict):
            return ".".join(parts[: i + 1]), node
    return key, node


def put(data: dict, key: str, value) -> None:
    parts = key.split(".")
    node = data
    for part in parts[:-1]:
        nxt = node.get(part)
        if not isinstance(nxt, dict):
            nxt = node[part] = {}
        node = nxt
    node[parts[-1]] = value


def toml_value(value) -> str:
    """Scalars and flat arrays only: JSON spells them the way TOML does."""
    if isinstance(value, list) and all(isinstance(v, (str, int, float, bool)) for v in value):
        return "[" + ", ".join(toml_value(v) for v in value) + "]"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (str, int, float)):
        return json.dumps(value, ensure_ascii=False)
    die(f"TOML value {value!r} is not a scalar or a flat array — fix adapters/tools.json")
    return ""


def trailing_comment(line: str) -> str:
    """The `# comment` that ends a one-line TOML assignment, or ''. A '#' inside a
    string is not a comment: the cut is the first one after which the line still
    parses to the same value."""
    whole = tomllib.loads(line)
    for i, ch in enumerate(line):
        if ch == "#":
            try:
                if tomllib.loads(line[:i]) == whole:
                    return line[i:]
            except tomllib.TOMLDecodeError:
                continue
    return ""


def toml_write(text: str, key: str, value, replace: bool) -> str | None:
    """Insert or replace `key` (`a.b.name`: name inside table [a.b]) in TOML text,
    keeping the file's line endings and a replaced line's indentation and trailing
    comment. None when the edit is not a one-line change this function can make
    safely (the caller reports it)."""
    table, name = key.rsplit(".", 1)
    nl = "\r\n" if "\r\n" in text else "\n"
    line = f"{name} = {toml_value(value)}"
    lines = text.splitlines()
    dotted = r"\s*\.\s*".join(re.escape(part) for part in table.split("."))
    header = re.compile(r"^\s*\[\s*" + dotted + r"\s*\]\s*(#.*)?$")
    any_header = re.compile(r"^\s*\[")
    start = next((i for i, l in enumerate(lines) if header.match(l)), None)
    if replace:
        if start is None:
            return None
        assign = re.compile(r"^(\s*)" + re.escape(name) + r"\s*=")
        for i in range(start + 1, len(lines)):
            if any_header.match(lines[i]):
                break
            m = assign.match(lines[i])
            if m:
                try:  # the old value must sit on this one line
                    comment = trailing_comment(lines[i].strip())
                except tomllib.TOMLDecodeError:
                    return None
                lines[i] = m.group(1) + line + (f" {comment}" if comment else "")
                return nl.join(lines) + nl
        return None
    if start is None:
        if not text:
            sep = ""
        elif text.endswith(nl + nl):
            sep = ""
        elif text.endswith(nl):
            sep = nl
        else:
            sep = nl + nl
        return f"{text}{sep}[{table}]{nl}{line}{nl}"
    lines.insert(start + 1, line)
    return nl.join(lines) + nl


def apply_settings(entry: dict, base: Path, script: str | None, replace: bool, plan: bool, name: str) -> None:
    fmt = entry.get("format")
    if fmt not in ("json", "toml"):
        die("statusline.format must be json or toml — fix adapters/tools.json")
    path = base / safe_rel(entry.get("settings"), "statusline.settings")
    ops = entry.get("set")
    if not isinstance(ops, list) or not ops:
        die("statusline.set must be a non-empty list — fix adapters/tools.json")

    raw = ""
    if path.exists():  # newline="": keep CRLF as it is, the edit writes it back
        with open(path, encoding="utf-8", newline="") as fh:
            raw = fh.read()
    try:
        data = (json.loads(raw) if raw.strip() else {}) if fmt == "json" else tomllib.loads(raw)
    except (json.JSONDecodeError, tomllib.TOMLDecodeError) as exc:
        emit("WARN", f"{name}: status line skipped — {path} is not plain {fmt.upper()} ({exc}); "
                     f"add these settings by hand: " + "; ".join(
                         f"{op['key']} = {json.dumps(resolve(op['value'], script))}" for op in ops))
        return
    if fmt == "json" and not isinstance(data, dict):
        emit("WARN", f"{name}: status line skipped — {path} is not a JSON object")
        return

    text, changed, replaced, kept, failed = raw, False, {}, [], []
    # All or nothing: when the user set any of these keys, NeoGoAgents writes none of
    # them (a half-applied status line would mix their settings with ours).
    if not replace:
        for op in ops:
            value = resolve(op.get("value"), script)
            owner, current = occupied(data, op.get("key", ""))
            if current is not MISSING and dig(data, op.get("key", "")) != value:
                kept.append((owner, current))
    for op in [] if kept else ops:
        key = op.get("key")
        if not isinstance(key, str) or not key or (fmt == "toml" and not TOML_KEY.match(key)):
            die(f"statusline.set key {key!r} is invalid (TOML needs table.key) — fix adapters/tools.json")
        value = resolve(op.get("value"), script)
        if dig(data, key) == value:
            continue
        # A non-object on the path (e.g. "ui": "compact") is the user's value too.
        owner, current = occupied(data, key)
        if plan:
            emit("PLAN", f"{path}: {'replace' if current is not MISSING else 'set'} {key} = {json.dumps(value)}")
            continue
        if fmt == "json":
            put(data, key, value)
        else:
            new = toml_write(text, key, value, current is not MISSING)
            try:  # the edit must parse and say exactly what we meant (e.g. no inline `tui = {...}`)
                if new is not None and dig(tomllib.loads(new), key) != value:
                    new = None
            except tomllib.TOMLDecodeError:
                new = None
            if new is None:
                failed.append(key)
                emit("WARN", f"{name}: could not rewrite {key} in {path} in place — set it by hand: "
                             f"{key} = {toml_value(value)}")
                continue
            text = new
            put(data, key, value)
        if current is not MISSING:
            replaced[owner] = current
        changed = True

    for key, current in kept:
        emit("WARN", f"{name}: kept your status line setting {key} = {json.dumps(current)} in {path}; "
                     f"NeoGoAgents' line is not active. To use it, re-run with --replace-statusline "
                     f"(it saves your value to {path}.neogo-statusline.bak first)")
    if plan or not changed:
        if not plan and not kept and not failed:
            emit("DIM", f"{name}: status line already configured in {path}")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    if replaced:
        bak = Path(f"{path}.neogo-statusline.bak")
        old = json.loads(bak.read_text(encoding="utf-8")) if bak.exists() else {}
        old.update({k: v for k, v in replaced.items() if k not in old})  # keep the oldest user value
        bak.write_text(json.dumps(old, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
        emit("OK", f"{name}: replaced {', '.join(replaced)} in {path} (previous values in {bak})")
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(json.dumps(data, indent=2, ensure_ascii=False) + "\n" if fmt == "json" else text)
    note = f" (not set: {', '.join(failed)} — see the warning above)" if failed else ""
    emit("OK", f"{name}: status line set in {path}{note}")


def resolve(value, script: str | None):
    if isinstance(value, str):
        return value.replace("{script}", script or "")
    if isinstance(value, list):
        return [resolve(v, script) for v in value]
    if isinstance(value, dict):
        return {k: resolve(v, script) for k, v in value.items()}
    return value


def copy(src: Path, dest: Path, plan: bool, executable: bool = False) -> None:
    if not src.is_file():
        die(f"{src} is missing — restore it from the repository")
    if plan:
        emit("PLAN", f"copy {src.relative_to(ROOT)} -> {dest}")
        return
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)
    if executable:
        dest.chmod(0o755)


def main() -> None:
    ap = argparse.ArgumentParser(description="Apply a harness's status line from adapters/tools.json.")
    ap.add_argument("--tool", required=True)
    ap.add_argument("--home", required=True, type=Path)
    ap.add_argument("--config", type=Path, help="config dir, for entries with root=config")
    ap.add_argument("--catalog", type=Path, default=ADAPTERS / "tools.json")
    ap.add_argument("--replace", action="store_true", help="replace an existing status line (backed up)")
    ap.add_argument("--plan", action="store_true", help="print what would change, write nothing")
    args = ap.parse_args()

    entry = entry_for(args.catalog, args.tool)
    name = label(args.tool, args.catalog)
    mech = entry["mechanism"]
    if mech in ("default", "none"):
        why = entry.get("note") or ("no status line mechanism" if mech == "none" else "built-in default")
        emit("DIM", f"{name}: status line — {why} (docs/adapters/statusline.md)")
        return
    if entry.get("root", "home") == "config":
        if args.config is None:
            die(f"'{args.tool}' installs its status line under its config dir: pass --config <dir>")
        base = args.config
    else:
        base = args.home

    script = None
    if entry.get("script"):
        dest = base / safe_rel(entry["script"], "statusline.script")
        copy(RENDERER, dest, args.plan, executable=True)
        script = str(dest)
    for item in entry.get("files") or []:
        copy(ADAPTERS / safe_rel(item.get("src"), "statusline.files.src"),
             base / safe_rel(item.get("dest"), "statusline.files.dest"), args.plan)
    if entry.get("set"):
        apply_settings(entry, base, script, args.replace, args.plan, name)
    elif not args.plan:
        emit("OK", f"{name}: status line installed under {base}")


if __name__ == "__main__":
    main()
