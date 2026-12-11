# Status line per harness

`install.sh` installs a status line in every harness that has a mechanism for one. The
target is the same everywhere: **model, % of context used, 5h / 7d quota with reset time,
folder and git branch**. A harness that cannot expose a field gets the line without it;
the gap is listed below, never faked.

Each harness declares its capability as data: the `statusline` object of its entry in
`adapters/tools.json`. The installer loops over the selected tools and applies whatever
the entry declares; it has no per-harness branch. See [Manifest](#manifest) for the
schema.

## Research table

Every row was checked against the harness's official documentation or source code on
the date shown, including its latest official changelog or release notes for every
"no support" row. "no support" means the official docs and source show no status line,
status bar or footer a user can configure; the harness may still draw its own fixed bar.

| Harness | Mechanism | Fields available | Source | Checked | Decision |
|---|---|---|---|---|---|
| `claude-code` | `statusLine` command in `settings.json`; JSON on stdin; `refreshInterval` | model, context %, 5h + 7d used % with reset time, cwd, branch (git) | https://code.claude.com/docs/en/statusline | 2026-12-10 | **command**: `adapters/statusline/statusline.sh` (unchanged behavior; existing `statusLine` kept, see below) |
| `codex` | built-in `tui.status_line` item list in `~/.codex/config.toml` (custom footers only through an MCP provider picked by hand in `/statusline`) | model, context %, 5h + weekly **remaining** %, cwd, branch; no reset time in the built-in items | https://learn.chatgpt.com/docs/config-file/config-reference (`tui.status_line`); item ids: https://github.com/openai/codex/blob/main/codex-rs/tui/src/bottom_pane/status_line_setup.rs | 2026-12-10 | **builtin**: `tui.status_line = ["model-with-reasoning","context-used","five-hour-limit","weekly-limit","current-dir","git-branch"]`. Reset time omitted (only an MCP provider sees `resets_at`, and it cannot be enabled from config) |
| `gemini-cli` | built-in footer, `ui.footer.*` in `~/.gemini/settings.json` | cwd, branch, model, context %, quota (% of the daily limit, no reset time) | https://github.com/google-gemini/gemini-cli/blob/main/docs/reference/configuration.md; item ids: https://github.com/google-gemini/gemini-cli/blob/main/packages/cli/src/config/footerItems.ts | 2026-12-10 | **builtin**: `ui.footer.hideContextPercentage = false` (the only default-hidden field we need). 5h/7d windows and reset time do not exist in Gemini CLI |
| `copilot` | built-in footer toggles `footer.show*` in `~/.copilot/settings.json` (a `statusLine` command also exists, but its stdin payload is not documented) | model, context window, quota, directory, branch; reset time not documented | https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-config-dir-reference | 2026-12-10 | **builtin**: `footer.showModelEffort`, `showContextWindow`, `showQuota`, `showDirectory`, `showBranch` = `true`, each only when unset |
| `qwen` | `ui.statusLine` command in `~/.qwen/settings.json`; JSON on stdin; `refreshInterval`; up to 2 lines; ANSI with `respectUserColors` | model, context %, cwd, branch (`git.branch`); **no quota in the payload** | https://qwenlm.github.io/qwen-code-docs/en/users/features/status-line/ | 2026-12-10 | **command**: shared `statusline.sh`; quota omitted |
| `antigravity` | `statusLine` command in `~/.gemini/antigravity-cli/settings.json`; JSON on stdin; multi-line; ANSI | model, context %, `quota` buckets (remaining fraction + `reset_in_seconds`), cwd; branch read with git (payload has only `vcs.type`) | https://www.antigravity.google/docs/cli/statusline | 2026-12-10 | **command**: shared `statusline.sh` (one bar per quota bucket, labelled by bucket id) |
| `opencode` | built-in session footer; TUI plugins can also add to the `prompt.footer.status` / `home.footer.status` slots | built-in: model (prompt line), context tokens + %, folder, branch; quota only through an experimental OpenCode-Go-only API | https://opencode.ai/docs/build/plugins/cli ; https://opencode.ai/docs/cli/plugins | 2026-12-10 | **default**: nothing written. A TUI plugin with the same fields was built and run on OpenCode 2.3.2 (fake HOME): it loaded, but only repeated what the built-in footer already shows, so it was dropped. No quota |
| `kimi` | built-in footer `[status_line].items` + `[status_line].command` in `~/.kimi-code/tui.toml` (command: first stdout line only; payload has no quota) | default footer already shows model, cwd, git branch, and context on its second line | https://moonshotai.github.io/kimi-code/en/configuration/config-files ; defaults: https://github.com/MoonshotAI/kimi-code/blob/main/apps/kimi-code/src/tui/components/chrome/footer.ts | 2026-12-10 | **default**: nothing written; the built-in footer already covers every field Kimi exposes. No quota |
| `hermes` | built-in status bar; `display.status_bar.fields` only hides fields | model, context %/bar, cwd + branch (modern layout, the default); no quota | https://hermesagent.com/docs/user-guide/cli ; fields: https://github.com/NousResearch/hermes-agent/blob/main/hermes_cli/cli_status_bar_mixin.py | 2026-12-10 | **default**: nothing written. No quota |
| `openclaw` | fixed TUI footer (agent, session, model, token counts); no configuration key, no custom command. Re-checked release notes 2026.11.10 (latest): no footer customization | model, token counts | https://docs.openclaw.ai/web/tui.md ; https://docs.openclaw.ai/releases/2026.11.10 | 2026-12-10 | **no support** |
| `vibe` | none: the configuration reference has only `show_subagent_status_list` (status rail); the changelog up to 3.2.2 (2026-12-08) lists footer layout changes, no custom command or key | — | https://docs.mistral.ai/vibe/code/cli/configuration-reference ; https://github.com/mistralai/mistral-vibe/blob/main/CHANGELOG.md | 2026-12-10 | **no support** |
| `zcode` | none: desktop app, config is `provider_config.json`; the changelog up to v4.2.0 (2026-12-08) has a status-area redesign (v3.19.1), no customization | — | https://zcode.z.ai/en/docs/configuration ; https://zcode.z.ai/en/changelog | 2026-12-10 | **no support** |
| `osaurus` | none: macOS app, appearance settings only; release notes up to 1.0.20 (2026-12-10) never mention a status line, status bar or footer | — | https://docs.osaurus.ai/ ; https://github.com/osaurus-ai/osaurus/releases | 2026-12-10 | **no support** |
| `aider` | none: no option for a status line or bottom toolbar; release history up to v0.86.1 and main has none | — | https://aider.chat/docs/config/options.html ; https://aider.chat/HISTORY.html | 2026-12-10 | **no support** |
| `cursor` | the Cursor CLI has a custom status bar (`/statusline`, changelog 2026-04-14). Cursor is now Grok Build (cursor.com banner) and Cursor's CLI docs 308-redirect to docs.grok.com: `[ui.status_line]` in `~/.grok/config.toml` with `type = "command"` + `command`; JSON on stdin. A `statusLine` key in `~/.cursor/cli-config.json` appears only in third-party pages, not in official docs, so it is not used | `model.display_name`, `context_window.used_percentage`, `workspace.branch`, `cwd`; no quota in the payload | https://cursor.com/changelog/04-14-26 ; https://docs.grok.com/build/features/status-line ; https://docs.grok.com/build/settings/reference | 2026-12-10 | **command** (`anyScope`): shared `statusline.sh`. Cursor installs only in project scope, but this is a user setting, so any install of `cursor` applies it, like its artifacts registration (`~/.cursor/hooks.json`). `GROK_HOME` other than `~/.grok` is not followed |
| `windsurf` | IDE status bar, not user-scriptable; Windsurf is now Devin Desktop and its changelog up to v3.11.228 (2026-10-26) has only `workbench.statusBar.visible` (show/hide) | — | https://docs.windsurf.com/windsurf/usage ; https://docs.devin.ai/desktop/changelog | 2026-12-10 | **no support** |

## The shared renderer

`adapters/statusline/statusline.sh` serves every **command** harness. It reads the JSON
the harness pipes on stdin and recognizes fields by their shape, not by harness name:

| Field | Read from (first present wins) |
|---|---|
| model | `.model.display_name`, `.model` (string) |
| context % | `.context_window.used_percentage` |
| 5h / 7d | `.rate_limits.five_hour` / `.rate_limits.seven_day` (`used_percentage`, `resets_at`) |
| other quotas | `.quota.<bucket>` (`remaining_fraction`, `reset_in_seconds`) — one bar per bucket |
| folder | `.workspace.current_dir`, `.cwd` |
| branch | `.git.branch`, `.workspace.branch`, else `git branch --show-current` in the folder |

Line 1 holds the meters, line 2 the folder and branch. A field the payload lacks is left
out (no `0%` for an unknown context); empty or invalid stdin prints `[?]` and the script
always exits 0. The Claude-only parts (the quota
snapshot for the rate gate, the transcript mtime cache) only run when the payload carries
the fields they need.

## When a status line is already configured

The installer **never overwrites a status line the user set**. Per harness it is all or
nothing:

- every declared setting unset (or already equal to NeoGoAgents' value): write the
  missing ones;
- any of them set to something else, including a non-object where an object is needed
  (`"ui": "compact"` blocks `ui.statusLine`): write **none**, keep the user's values and
  print a warning naming the setting, its file and how to switch: re-run with
  `--replace-statusline`;
- a file that is not plain JSON/TOML, or a TOML edit that cannot be made on one line:
  nothing written, a warning with the exact line to add by hand.

`--replace-statusline` replaces only the declared settings and saves every value it
replaced to `<settings file>.neogo-statusline.bak` (JSON: key -> previous value), so the
change can be undone by hand. The renderer script is copied in every case, ready to use.

## Manifest

```json
"statusline": {
  "mechanism": "command | builtin | plugin | default | none",
  "via": "install_claude_code",
  "anyScope": true,
  "settings": ".qwen/settings.json",
  "format": "json | toml",
  "set": [{"key": "ui.statusLine", "value": {"type": "command", "command": "{script}"}}],
  "script": ".qwen/neogo-statusline.sh",
  "files": [{"src": "statusline/<harness>/<file>", "dest": "<HOME-relative path>"}],
  "fields": ["model", "context", "quota", "quota_reset", "cwd", "branch"],
  "source": "https://...",
  "checked": "2026-12-10"
}
```

- Paths are relative to `$HOME`; status lines are user settings, so only `--scope user`
  installs them (Claude Code's is wired by its own installer next to its agents dir, the
  `via` key, so it also follows `--scope project` and `CLAUDE_CONFIG_DIR` as before).
  `anyScope: true` applies it on any install of the tool, also when the tool is kept out
  of a user-scope install and only its artifacts registration is synced (Cursor).
- `{script}` in a value is replaced by the absolute path of the installed renderer.
- `set` keys are dotted paths. In TOML the last part is the key and the rest names its table (`ui.status_line.type` -> `type` in `[ui.status_line]`); values are scalars or flat arrays. Line endings (CRLF too) and a replaced line's trailing comment are kept.
- `default` and `none` write nothing; the installer prints the reason once.
