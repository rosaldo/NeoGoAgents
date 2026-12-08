# Artifact management

Scripts and agent sessions never scatter generated files into arbitrary temporary
directories. Everything lives under one managed root, owned by one helper,
`neogo-artifacts` (`scripts/artifacts.sh` in this repository). The helper creates and
registers directories, tags the processes a session starts, stops them when the
session or subagent ends, and removes what is no longer owned by anything alive.

Linux is required for process management: `procs`, the process stop of
`agent-end`/`session-end` and the launcher read `/proc/<pid>/environ`. It is tested on
openSUSE Tumbleweed; other distributions and macOS are not checked.

## Layout

```
NEOGO_ARTIFACT_ROOT   default: ${XDG_STATE_HOME:-$HOME/.local/state}/neogo-artifacts
├── <tool>/<plan>/
│   ├── cache/        shared caches of this tool/plan (GOCACHE, GOMODCACHE, GOTMPDIR, UV_CACHE_DIR)
│   ├── scratch/      the shared scratch, plus one <id>/ per session and per subagent
│   ├── sandbox/      isolated test/install sandboxes (never the real HOME)
│   ├── evidence/     promoted results: evidence/<id>/
│   └── worktree/     git worktrees registered as entries (the entry is the worktree)
├── registry.tsv      id, kind, owner, purpose, path, created_at, ttl_seconds, protected,
│                     status, size_bytes, session, agent, harness_pid, harness_start
├── artifacts.log     one line per begin/end/protect/promote/reap/kill/skip
└── .artifacts.lock   registry lock (flock, mkdir fallback)
```

`<tool>` and `<plan>` come from `NEOGO_TOOL` and `NEOGO_PLAN` (or `--tool`/`--plan`);
both default to `sandbox` and `temp`. Neither may contain `/` or `..`. No two tools and
no two plans share a directory, and no NeoGoAgents version is part of the path. The
installed wrappers set `<tool>` to the harness id (`claude-code`, `codex`, …); the hook
adapters do the same when `NEOGO_TOOL` is unset.

## Sessions, subagents and the process tag

Every registered directory has an owner, a purpose, a TTL and a status. A harness
session and each of its subagents get their own scratch directory, as siblings under
`<tool>/<plan>/scratch/`, so `rm -rf "$TMPDIR"/*` in one never reaches another. The
registry row records the session, the agent, the harness PID and its start time
(`/proc/<pid>/stat` field 22).

Every process of a session carries `NEOGO_ART_ID=<session>[/<agent>]` in its
environment. The tag is inherited by children, including orphans reparented to init,
so `procs --id` finds them by reading the environment, never the command line (it
never matches itself, unlike `pgrep -f`).

```bash
neogo-artifacts session-begin --session S --harness-pid PID   # prints: id<TAB>scratch path
neogo-artifacts agent-begin --session S --agent A             # own scratch for subagent A
eval "$(neogo-artifacts env --session S --agent A)"           # caches + NEOGO_ART_ID=S/A
export TMPDIR=<scratch path printed by agent-begin>
neogo-artifacts procs --id S                                  # pid, tag, comm, LISTEN ports
neogo-artifacts agent-end --session S --agent A               # end A's entries, stop A's processes
neogo-artifacts session-end --session S                       # end every entry of S, stop its processes
```

`procs` prints `pid<TAB>tag<TAB>comm<TAB>ports`, where `ports` lists the TCP LISTEN
ports of that PID, read from `ss -ltnp` (or `lsof` when `ss` is missing). Without a
readable `/proc` it exits 1 with a message instead of printing an empty list.

`agent-end` and `session-end` mark the entries ended, send TERM to every process with
that tag and, after `NEOGO_KILL_GRACE` seconds (default 5), KILL to the survivors.
Before the KILL, the tag and start time of each PID are checked again. They never
signal PID 1, the caller or any of its ancestors, a registered harness PID, another
user's process or a process tagged for another session; every kill and skip goes to
`artifacts.log`.

A caller that carries `NEOGO_ART_ID` may `end`, `reap --id` or `*-end` only its own
session's entries (exit 1 otherwise); untagged callers may end any.

## Reaping and liveness

`reap` removes an entry once it is ended, or once its harness PID is dead or its TTL
has passed, and only while no process tagged with its session or agent and no harness
PID is still alive. A harness counts as alive only while both its PID and its start
time match, so a reused PID does not keep entries forever (rows without a start time
trust the PID alone). A repeated `session-begin --harness-pid` records the new PID.

`reap` also:
- removes only paths inside the root; an invalid registry row or path is never deleted:
  reap logs `reap-skip-corrupt`, skips that row only, reaps the rest and exits 3;
- stops the tagged orphans of a session whose harness died (`kill -9`), with the same
  TERM, grace and KILL rules as `session-end`, so they no longer hold its entries alive;
- never stops a process for a session that has any invalid registry row: it logs
  `orphan-skip tag=<session> reason=corrupt-row` instead, and a row turned invalid during
  the grace also blocks the KILL;
- respects `protect` until its TTL expires;
- removes a worktree entry with `git worktree remove` only when it is clean, and keeps
  and reports a dirty or locked one;
- never removes an entry that holds a `.git` below its top (nested worktree or clone) or
  a bare repository.

Known limit: a work tree whose git directory lives outside the entry (`core.worktree`,
`--work-tree`, `GIT_WORK_TREE`) has no marker inside it and is removed; its commits stay
in that git directory.

```bash
neogo-artifacts status                     # what exists, and its state
neogo-artifacts reap --older-than 3600     # reclaim ended/expired entries
neogo-artifacts preflight --min-free 2G    # fail early when disk is low
neogo-artifacts audit --check-orphans      # detect unregistered paths
neogo-artifacts promote ID --to evidence --keep logs-only|all
```

`preflight` checks both free bytes and the registry size (5 MiB ceiling by default) and
exits non-zero below the limit. `env` gives a pipeline one reusable `GOCACHE`,
`GOMODCACHE`, `GOTMPDIR` and `UV_CACHE_DIR` under `cache/`; those shared entries expire
after 7 days. Tests always set `NEOGO_ARTIFACT_ROOT` to a sandbox and never touch the
real HOME.

## Machine-readable output and exit codes

`--json` on `status`, `procs` and `reap` prints JSON. `status` and `procs` print an array
with one object per row, every value a string. `reap` prints
`{"reaped":N,"removed":[{"id","path"}],"kept":[{"id","path","reason"}]}`.

| Exit | Meaning |
|---|---|
| 0 | ok (`policy`: allowed) |
| 1 | error |
| 2 | usage |
| 3 | fail closed: corrupt registry row or path; nothing of it is deleted (`reap` skips that row, reaps the rest and still exits 3) |
| 4 | registry lock busy after `NEOGO_LOCK_WAIT` seconds (default 10) |
| 5 | `policy` denied the command (one reason line on stdout) |

## The launcher: `neogo-artifacts exec`

```bash
neogo-artifacts exec -- bash -c 'sleep 300 & echo $TMPDIR'   # TMPDIR in the root; sleep dies at exit
```

`exec [--tool T] [--plan P] -- CMD [ARGS...]` reaps the root, then runs `CMD` as a
session of its own: its session scratch as `TMPDIR`, the shared caches and
`NEOGO_ART_ID`, with the launcher as the harness PID. When `CMD` exits, the launcher
ends the session, stops every process still tagged with it, reaps again and exits with
`CMD`'s status. If that reap kept entries (a dirty worktree, a repository), one stderr
line says how many; `neogo-artifacts reap` shows why. A TERM or HUP sent to the
launcher reaches `CMD`; cleanup still runs after it. If the root is unusable, `exec`
warns and runs `CMD` unmanaged. In real sessions of Claude Code, OpenCode and Qwen Code
started this way, no tagged process and no active entry were left after the harness
exited (see *Checked in real harness sessions*).

## Shell command policy (hooks)

`policy` is what the harness hooks ask before a shell command runs. It reads one command
on stdin and only allows (exit 0) or denies (exit 5, one reason line); it never returns
a changed command.

```bash
echo "$CMD" | neogo-artifacts policy --id S/A --cwd DIR
```

It denies:
- `pgrep -f`/`pkill -f` inside a `while`/`until` loop: the pattern also matches the loop's
  own command line (use `procs --id`);
- a recursive `rm` (`-r`, `-R`, `--recursive` or an abbreviation, with or without `-f`)
  whose target uses command substitution (`$(…)` or backticks);
- a recursive `rm`, `find … -delete` or `find … -exec rm` whose target (also through a
  symlink) is, holds or lies inside an active path registered to another session or agent
  that is still alive;
- a recursive `rm` whose target cannot be known before it runs (`$1`, `${X%…}`,
  `read`/`select` variables, a `for` loop over a non-literal list, `xargs` input, a
  relative path after `cd -`, an `IFS` change before an expansion, see below), while
  another live session or agent has an active path.

`policy` splits `$X` on the default IFS only, so a command that changes IFS for the shell
and then expands `$…` makes every target unknown. Any word that starts a non-empty
`IFS=` or `IFS+=` assignment counts, also quoted (`"IFS=…"`, `'IFS=…'`) or escaped
(`\IFS=…`), wherever it sits: alone, after `export`/`declare`/`builtin`/`command`, after
`if`/`then`/`case`, or among other arguments.
The one exception is the prefix of a simple command, which sets IFS for that command
only: `IFS=: read …`, `while IFS= read …`, `A=1 IFS=: cmd $D`. `IFS=`, `IFS=''` and
`IFS=""` never count, and quoted text with a blank (`git commit -m "IFS=: x"`) is message
text unless the command is `export`, `declare`, `typeset`, `local` or `readonly`.
Here-doc bodies are data and are skipped. A quote, `$(` or backtick left open at the end, or a
command over 8 KB, counts as a change whenever the text holds a non-empty `IFS=`.

The caller is `--id`, else `NEOGO_ART_ID`; a session owns its agents' entries. A relative
target resolves against `--cwd` and follows an earlier `cd`/`pushd`; `~`, `$VAR` and
`${VAR}` resolve from assignments earlier in the command, then from the caller's
environment. Text that is an argument of another command (`echo rm -r /`) and heredoc
bodies are not commands.

**A guard rail against accidents, not a sandbox.** `policy` parses `rm`, `find`,
`xargs` and `pgrep`/`pkill` only. These forms are allowed even when they reach a live
path of another session (checked at v2.51.0 against a live foreign scratch):
- Python `shutil.rmtree`, Perl `rmtree`, `mv`, `git clean`, `rmdir`;
- `sh -c '…'` strings and `eval`;
- prefixes and wrappers it does not read: `command -p rm`, `busybox rm`;
- an `IFS` changed without an assignment: `printf -v IFS :`, `read IFS`;
- a command whose resolved targets exceed 128 KiB (the internal `awk` call fails with
  "Argument list too long" and the decision allows).

Each hook adapter also fails open: when the helper is missing, fails or takes more than
3 s to decide, the command runs, with one warning on stderr.

## Installation

A user-scope install (the default scope) copies the helper to `$HOME/bin/neogo-artifacts`
and, for each selected harness, one wrapper per name in its `launcher.bins` in
`tools.json` (for example `$HOME/bin/claude` for Claude Code). They are copies, never
links into this repository. A harness without `launcher.bins` gets no wrapper. A
project-scope install puts no wrapper in `$HOME/bin`; it copies only the helper, and only
when a selected tool has an artifacts registration, since that registration (always user
scope) calls it. A tool with no destination in the chosen scope, given with `--tool`, gets
its artifacts registration only (with a warning that names the scope to rerun with).

```bash
./scripts/install.sh --tool claude-code            # agents + hooks + $HOME/bin/neogo-artifacts + $HOME/bin/claude
./scripts/install.sh --tool claude-code --dry-run  # print the plan, write nothing
```

Harnesses with a wrapper (`launcher.bins`): Claude Code (`claude`), Codex (`codex`),
Gemini CLI (`gemini`), GitHub Copilot (`copilot`), Qwen Code (`qwen`), OpenCode
(`opencode`), Osaurus (`osaurus`), Aider (`aider`), Antigravity (`agy`), Kimi (`kimi`),
OpenClaw (`openclaw`), Hermes (`hermes`), Mistral Vibe (`vibe`), ZCode (`zcode`). Cursor
and Windsurf have none. For Windsurf, the official documentation now redirects to Devin
Desktop, whose only documented terminal command is `devin-desktop`; a `windsurf` command
was not verified, so no wrapper name is set.

The wrapper runs the real binary as `neogo-artifacts exec -- <real> <args>`. The real
binary is the first one in `PATH` that is not the wrapper itself, not in its directory
and not another NeoGoAgents wrapper; a `PATH` entry that is not absolute, or a directory
or binary writable by group or others, is skipped with a warning. With no real binary it
exits 127 with a message. Inside an already tagged shell it runs the real binary
directly. If the launcher fails before the harness starts, the harness runs unmanaged,
never twice. Every run through a wrapper is a managed session, `<name> --help` included:
it shows up as a begin, an end and a reap in `artifacts.log`.

`$HOME/bin/.neogo-agents-bin` lists what the installer put there (name and sha256). A
file of the same name that NeoGoAgents did not install, or one changed since, is refused
(exit 3) and never overwritten.

**PATH order.** A wrapper only takes effect when your shell finds `$HOME/bin/<name>`
before the real binary. That depends on the order of `PATH`, which varies by
distribution, OS and your own shell startup files. On openSUSE Tumbleweed, `/etc/profile`
(package `aaa_base`) puts `$HOME/bin` ahead of `/usr/local/bin` and `/usr/bin`, but it
puts `$HOME/.local/bin` ahead of `$HOME/bin` when both exist. A harness whose own
installer places its binary in `$HOME/.local/bin`, or adds its own directory to the front
of `PATH`, therefore still wins over the wrapper. Other distributions and macOS were not
checked.

After it installs a wrapper, the installer runs `command -v <name>`. When that does not
resolve to `$HOME/bin/<name>`, it prints a warning on stderr naming what comes first and
how to fix it. It never edits `.bashrc`, `.zshrc` or any profile: move `$HOME/bin` to
the front of `PATH` yourself, or start the harness as `$HOME/bin/<name>`.

## Uninstalling

Two flags remove what the installer added, and nothing else. Add `--dry-run` to either
to print what would be removed.

```bash
./scripts/install.sh --uninstall-artifacts --dry-run   # show what would go
./scripts/install.sh --uninstall-artifacts             # artifacts helper, wrappers and hooks
./scripts/install.sh --uninstall-lookup                # Maestro lookup adapter only
```

`--uninstall-artifacts`:
- without `--tool`, removes from `$HOME/bin` exactly the files listed in `$HOME/bin/.neogo-agents-bin`
  (`neogo-artifacts` and the wrappers) that still hold what NeoGoAgents installed, then
  the list itself; a file changed since install is kept and named. `PATH` then falls back
  to the real binaries;
- with `--tool`, removes only the wrappers of those tools. The helper
  `neogo-artifacts` and the list stay while any other tool still calls the helper: a
  wrapper of another tool is still listed, or a tool left out of `--tool` still has its
  artifacts registration on disk (its `BEGIN neogo-…-artifacts` marker in the target, or
  its artifacts install directory), as Cursor does with no wrapper at all. The installer
  then says the helper was kept, and the list is rewritten without the removed names;
- removes the artifacts registration and its installed copy (`artifacts.install-dir`)
  of the selected tools (all tools of the scope when no `--tool` is given). The lookup
  registration stays.

`--uninstall-lookup` removes the Maestro lookup adapter of the selected tools (its
registration block and installed copy) and never touches the artifacts registration or
`$HOME/bin`.

The managed root (`NEOGO_ARTIFACT_ROOT`) is not removed by either flag. Run
`neogo-artifacts reap` before uninstalling to reclaim what is no longer owned.

## Hook adapters per harness

Each adapter is thin: it turns one harness event into one `neogo-artifacts` call
(`$HOME/bin/neogo-artifacts`, absolute path) and holds no policy. The artifacts
registration is always **user scope**, separate from the lookup registration, and the
adapter copy lives in its own install directory, never inside the lookup copy.

| Harness | Events used (core call) | Registration file | Adapter copy |
|---|---|---|---|
| Claude Code | `SessionStart` (session-begin, reap), `SubagentStart`/`SubagentStop` (agent-begin/end), `PreToolUse` on `Bash` (policy), `SessionEnd` (session-end, reap) | `~/.claude/settings.json` | `~/.claude/neogo-artifacts/` |
| Codex | `SessionStart`, `SubagentStart`/`SubagentStop`, `PreToolUse` on `Bash`, `SessionEnd` | `~/.codex/config.toml` | `~/.codex/neogo-artifacts/` |
| OpenCode | `setup` (session-begin, reap), `shell.create.before` (adds env), `tool.execute.before` (shell: policy; subagent: agent-begin), cleanup returned by `setup` (session-end, reap) | `~/.config/opencode/plugin/neogo-artifacts.js` | `neogo-artifacts-core.mjs` beside the plugin file |
| Gemini CLI | `SessionStart`, `BeforeTool` on `run_shell_command`, `SessionEnd` | `~/.gemini/settings.json` | `~/.gemini/neogo-artifacts/gemini-cli/` |
| Mistral Vibe | `session_start`, `pre_tool` (bash/`process_start`: policy; `agents.spawn`: agent-begin), `session_end` | `~/.vibe/hooks.toml` | `~/.vibe/neogo-artifacts/` |
| ZCode | `SessionStart`, `PreToolUse` on `Bash` | `~/.zcode/cli/config.json` | `~/.zcode/neogo-artifacts/` |
| GitHub Copilot | `sessionStart`, `subagentStart`/`subagentStop`, `preToolUse` on `bash`, `sessionEnd` | `~/.copilot/hooks/neogo-artifacts.json` | `~/.copilot/neogo-artifacts/` |
| Antigravity | `SessionStart`, `PreToolUse` on `run_command` | `~/.gemini/config/hooks.json` | `~/.gemini/neogo-artifacts/antigravity/` |
| Cursor | `sessionStart`, `subagentStart` (agent-begin), `beforeShellExecution` (policy), `sessionEnd`; `subagentStop` unused (no subagent id) | `~/.cursor/hooks.json` | `~/.cursor/neogo-artifacts/` |
| Hermes | `on_session_start`, `subagent_start`/`subagent_stop`, `pre_tool_call` on `terminal`, `on_session_finalize` | `~/.hermes/config.yaml` | `~/.hermes/plugins/neogo-artifacts/` |
| Kimi | `SessionStart`, `PreToolUse` on `Bash`, `SessionEnd` | `~/.kimi-code/config.toml` | `~/.kimi-code/neogo-artifacts/` |
| OpenClaw | `session_start`, `subagent_spawned`/`subagent_ended`, `before_tool_call` on `exec`, `session_end` | `~/.openclaw/openclaw.json` | `~/.openclaw/neogo-artifacts/` |
| Qwen Code | `SessionStart`, `SubagentStart`/`SubagentStop`, `PreToolUse` on `run_shell_command`, `SessionEnd` | `~/.qwen/settings.json` | `~/.qwen/neogo-artifacts/` |
| Windsurf | none: no hook verified in the official documentation | — | — |
| Osaurus, Aider | none (wrapper only) | — | — |

Where a harness has no subagent event (Gemini CLI, ZCode, Antigravity, Kimi), or its
shell hook carries no session or agent id (OpenCode), processes are tagged and stopped
per session, not per subagent. Even with a subagent event, Claude Code and Qwen Code were
seen tagging a subagent's shell with the session (see below). Where it has no session-end event (ZCode, Antigravity), a
finished session is reaped at the next session start, by the launcher, or by the
liveness check of the recorded harness PID.

## Checked in real harness sessions

The launcher and the adapters were run in short real sessions (a sandbox root and a project
configuration outside the HOME, the real HOME left as it was), on 2026-12-04, against the
code of v2.50.0 (Claude Code, OpenCode, Codex), v2.51.0 (Gemini CLI) and v2.45.0 plus the
then pending adapter (Qwen Code), and v2.58.1 as installed (Hermes). Results:

| Harness (version) | Status | What was seen |
|---|---|---|
| Claude Code 2.1.334 | tested | All five hooks fired. `CLAUDE_ENV_FILE` reaches a subagent's shell: it gets the same `NEOGO_ART_ID` and `TMPDIR` as the main shell. After exit, `status` showed no active entry and `procs` was empty. Deny not exercised. |
| OpenCode 2.3.2 | tested | The `setup` cleanup ran on a normal exit, with or without the launcher. After exit, no active entry and `procs` empty. After `kill -9`, the next launcher start reaped the entry. Deny not exercised. |
| Qwen Code 0.15.2 | tested | The launcher's environment reaches the main and the subagent shell. The deny of `PreToolUse` on `run_shell_command` is honoured (the command did not run). The hook's parent process is the Qwen process recorded as harness PID. After exit, no active entry and `procs` empty. After `kill -9`, the next launcher start reaped the entry. |
| Codex 0.170.0 | **not tested** | The adapter is installed, but the login on the test machine fails on token refresh, so no session ran. Whether Codex honours the `PreToolUse` deny is not verified. |
| Gemini CLI 0.43.0 | **not tested** | The adapter is installed, but the free Google login was refused (`UNSUPPORTED_CLIENT`); a session needs an API key. |
| Hermes 0.15.1 | tested | Installed with `--tool hermes` (v2.58.1), run with a local model. A process started inside the session gets `NEOGO_ART_ID`. The deny of a recursive `rm` on another live session's path is honoured (the file stayed). A normal end stops the session's processes with TERM; after `kill -9` of wrapper, launcher and Hermes, `reap` stopped the three orphans and removed the entry. |
| Cursor, GitHub Copilot, Antigravity, Kimi, OpenClaw, Mistral Vibe, ZCode, Osaurus | **not tested** | not installed on the test machine. |
| Aider | **not tested** | wrapper only (no adapter); not run in a session. |

Artifact management has not been proven in a real Codex or Gemini CLI session. The maintainer
does not use these tools, so they stay untested until someone who uses them runs a session.

Known behaviour found in those sessions:
- **Subagent processes are stopped at session end, not at subagent end.** In Claude
  Code, Qwen Code and Hermes a subagent's shell carries the session tag, not `<session>/<agent>`,
  so `SubagentStop` (`agent-end`) finds nothing to stop; the session end stops it. OpenCode's
  shell hook carries no session or agent id at all.
- **OpenCode 2.3.2 has no session-created event.** Its `tool.execute.after` for a subagent
  fires when the subagent starts, not when it ends, so the adapter does not use it; the
  real end of a subagent is `session.experimental.idle`, which the adapter does not read.
  The `setup` cleanup does not run after `kill -9`; the next session start or launcher
  start reaps the entry by liveness.
- **Qwen Code fires `SessionStart`/`SessionEnd` only in interactive mode.** A headless run
  (`qwen "<prompt>"`) started outside the launcher registers no session; start it through
  the launcher. Qwen also stops the background processes of its shell commands on its own
  (the trigger was not isolated).
- **Outside the launcher a shell has no `NEOGO_ART_ID`** (adapters register the session
  but do not tag the shell). A background process left behind by a `kill -9` of the harness
  is then untagged, and nothing finds it by tag.
- **Claude Code after `kill -9`:** in the v2.50.0 run, the orphans of the Bash tool, tagged
  with the session, kept its entry alive and nothing stopped them. Since v2.57.1 `reap`
  stops the tagged orphans of a session whose harness died (see *Reaping and liveness*);
  that is covered by the test suite and was not run again in a real session.
- **OpenCode `--standalone`** starts a server process of its own with a TCP LISTEN port on
  127.0.0.1, so `procs` may list a port that belongs to the harness itself.

