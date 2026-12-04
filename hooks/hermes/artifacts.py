"""Hermes plugin: artifact lifecycle adapter.

Maps Hermes plugin hooks (ctx.register_hook, in-process, Python only) to calls of the
installed core $HOME/bin/neogo-artifacts. No policy lives here (the core decides), the
hook never returns a changed tool input and injects no env: the shell's
TMPDIR and NEOGO_ART_ID come only from the launcher (neogo-artifacts exec).

Hermes blocks the tool when a pre_tool_call callback raises or runs past
plugins.hook_callback_timeout (fail-closed), so every callback here catches everything
and returns None on any failure: a broken core never blocks Hermes (fail open).
"""
from __future__ import annotations

import os
import subprocess
import sys

DENIED = 5  # core exit code: denied by policy
POLICY_TIMEOUT_S = 3  # only the decision is capped; past it the core is killed
TERMINAL_TOOL = "terminal"  # Hermes' shell tool; its args carry "command" and "workdir"

# child_session_id -> parent session, from subagent_start: a child's pre_tool_call and
# subagent_stop carry the child's session_id, the core wants "<session>/<agent>".
_children: dict[str, str] = {}


def _warn(msg: str) -> None:
    sys.stderr.write(f"neogo-artifacts (hermes plugin): {msg} (not blocking Hermes)\n")


def _core() -> str | None:
    # Only an absolute HOME: a missing or relative one would run a bin/ planted in the cwd.
    home = os.environ.get("HOME", "")
    if not os.path.isabs(home):
        what = f"relative ('{home}')" if home else "unset or empty"
        _warn(f"HOME is {what}, so $HOME/bin/neogo-artifacts cannot be found; nothing done")
        return None
    return os.path.join(home, "bin", "neogo-artifacts")


def _env() -> dict[str, str]:
    env = dict(os.environ)
    env.setdefault("NEOGO_TOOL", "hermes")
    env.setdefault("NEOGO_PLAN", "hooks")
    return env


def _os_error(core: str, what: str, exc: OSError) -> None:
    if isinstance(exc, FileNotFoundError):
        _warn(f"{core} not found; install it with ./scripts/install.sh")
    else:  # E2BIG, EACCES, ...
        _warn(f"cannot run {core} {what} ({exc.__class__.__name__}: {exc.strerror or exc})")


def _run(args: list[str], stdin: str = "") -> subprocess.CompletedProcess | None:
    """The core's result, or None when it cannot run or is killed (warned on stderr)."""
    core = _core()
    if core is None:
        return None
    timeout = POLICY_TIMEOUT_S if args[0] == "policy" else None
    try:
        r = subprocess.run([core, *args], input=stdin, capture_output=True, text=True,
                           env=_env(), timeout=timeout)
    except subprocess.TimeoutExpired:  # run() kills the child (SIGKILL) before raising
        _warn(f"{args[0]} ran past {POLICY_TIMEOUT_S} s and was killed")
        return None
    except OSError as exc:
        _os_error(core, args[0], exc)
        return None
    if r.returncode not in (0, DENIED):
        _warn(f"{args[0]} exited {r.returncode}: {r.stderr.strip()}")
    return r


def _detach(script: str, *args: str) -> None:
    """sh -c SCRIPT ($0 = core, $1.. = ARGS) in its own session: not awaited, not capped."""
    core = _core()
    if core is None:
        return
    try:
        subprocess.Popen(["/bin/sh", "-c", script, core, *args], env=_env(), start_new_session=True,
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except OSError as exc:
        _os_error(core, "(detached)", exc)


def _session(kwargs: dict, key: str = "session_id") -> str:
    """The launcher's session when it set one, else the event's; '' (warned) if neither."""
    sid = os.environ.get("NEOGO_ART_ID") or kwargs.get(key)
    if isinstance(sid, str) and sid:
        return sid
    _warn(f"no {key} in the event and no NEOGO_ART_ID; nothing done")
    return ""


def _safe(fn):
    """A callback that never raises (Hermes blocks the tool on a raise) and returns only
    what fn returns on success."""
    def wrapper(*args, **kwargs):
        try:
            return fn(*args, **kwargs)
        except Exception as exc:  # fail open, one line, no stack
            _warn(f"{fn.__name__} failed ({exc.__class__.__name__}: {exc}); nothing done")
            return None
    wrapper.__name__ = fn.__name__
    return wrapper


@_safe
def on_session_start(**kwargs) -> None:
    sid = _session(kwargs)
    # A subagent's AIAgent fires on_session_start too, after subagent_start mapped it: it is an
    # agent of its parent session, never a top-level session (nothing would ever end that one).
    if not sid or sid in _children:
        return
    if not os.environ.get("NEOGO_ART_ID"):  # under the launcher the session is the launcher's
        # Plugin hooks run inside the Hermes process: its PID is the harness PID.
        _run(["session-begin", "--session", sid, "--harness-pid", str(os.getpid())])
    _detach('exec "$0" reap --json')


@_safe
def on_session_finalize(**kwargs) -> None:
    # on_session_end fires after every turn (run_conversation), so the end is here: CLI quit,
    # /new, gateway teardown. Returns None: a string would be shown to the user.
    if os.environ.get("NEOGO_ART_ID"):
        _detach('exec "$0" reap --json')  # the launcher ends its own session
        return
    sid = _session(kwargs)
    if sid:
        _detach('"$0" session-end --session "$1"; exec "$0" reap --json', sid)


@_safe
def subagent_start(**kwargs) -> None:
    parent = _session(kwargs, "parent_session_id")
    child = kwargs.get("child_session_id")
    if not parent or not isinstance(child, str) or not child:
        if parent:
            _warn("subagent_start without child_session_id; nothing done")
        return
    _children[child] = parent
    _run(["agent-begin", "--session", parent, "--agent", child])


@_safe
def subagent_stop(**kwargs) -> None:
    parent = _session(kwargs, "parent_session_id")
    child = kwargs.get("child_session_id")
    if not parent or not isinstance(child, str) or not child:
        if parent:
            _warn("subagent_stop without child_session_id; nothing done")
        return
    _children.pop(child, None)
    # Detached: agent-end's kill grace (5 s) runs whole after the hook returns.
    _detach('exec "$0" agent-end --session "$1" --agent "$2"', parent, child)


@_safe
def pre_tool_call(tool_name=None, args=None, **kwargs):
    if tool_name != TERMINAL_TOOL:
        return None
    command = args.get("command") if isinstance(args, dict) else None
    if not isinstance(command, str):
        _warn("terminal call without a string 'command'; not checked")
        return None
    child = kwargs.get("session_id")
    if isinstance(child, str) and child in _children:  # a subagent's own terminal call
        caller = f"{_children[child]}/{child}"
    else:
        caller = _session(kwargs)
        if not caller:
            return None
    # shortcut: without workdir the terminal runs in the session's recorded cwd, which a plugin
    # cannot see; an absolute TERMINAL_CWD, then Hermes' own cwd, is the closest it can read.
    base = os.environ.get("TERMINAL_CWD", "")
    base = base if os.path.isabs(base) else os.getcwd()
    workdir = args.get("workdir")
    # A relative workdir is relative to that base; the core always gets an absolute --cwd.
    cwd = os.path.join(base, workdir) if isinstance(workdir, str) and workdir else base
    r = _run(["policy", "--id", caller, "--cwd", cwd], command)
    if r is not None and r.returncode == DENIED:
        return {"action": "block", "message": r.stdout.strip() or "denied by neogo-artifacts policy"}
    return None


def register(ctx) -> None:
    for hook in (on_session_start, on_session_finalize, subagent_start, subagent_stop, pre_tool_call):
        ctx.register_hook(hook.__name__, hook)
