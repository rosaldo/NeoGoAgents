"""Hermes artifact adapter: the plugin's hooks called as Hermes calls them (kwargs), against
the real core (scripts/artifacts.sh copied to a fake HOME/bin) under a sandbox root, plus
stub cores for the failure paths. Never touches the real HOME, ~/.hermes or
~/.local/state/neogo-artifacts.

Run: uvx python -m unittest hooks/hermes/artifacts_test.py
"""
from __future__ import annotations

import contextlib
import importlib.util
import io
import os
import shutil
import stat
import tempfile
import time
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
CORE = HERE.parent.parent / "scripts" / "artifacts.sh"
spec = importlib.util.spec_from_file_location("hermes_artifacts", HERE / "artifacts.py")
art = importlib.util.module_from_spec(spec)
spec.loader.exec_module(art)

BOX = Path(tempfile.mkdtemp(prefix="hermes-artifacts-test."))
HOME = BOX / "home"
ROOT = BOX / "root"
(HOME / "bin").mkdir(parents=True)
shutil.copy(CORE, HOME / "bin" / "neogo-artifacts")
BASE = {"HOME": str(HOME), "XDG_STATE_HOME": str(BOX / "state"), "NEOGO_ARTIFACT_ROOT": str(ROOT),
        "NEOGO_KILL_GRACE": "1", "TMPDIR": str(BOX)}


def tearDownModule():
    shutil.rmtree(BOX, ignore_errors=True)


def rows():
    text = (ROOT / "registry.tsv").read_text()
    return [line.split("\t") for line in text.splitlines() if line and not line.startswith("#")]


def row(session, agent=""):
    return next((r for r in rows() if r[10] == session and r[11] == agent and r[1] == "scratch"), None)


def stub(body):
    """A HOME whose neogo-artifacts is the shell BODY ($H = that HOME)."""
    h = Path(tempfile.mkdtemp(dir=BOX, prefix="core."))
    (h / "bin").mkdir()
    core = h / "bin" / "neogo-artifacts"
    core.write_text(f"#!/bin/sh\nH='{h}'\n{body}\n")
    core.chmod(core.stat().st_mode | stat.S_IXUSR)
    return h


def wait_for(cond, seconds):
    end = time.monotonic() + seconds
    while time.monotonic() < end and not cond():
        time.sleep(0.05)
    return cond()


class Case(unittest.TestCase):
    def setUp(self):
        self._env = dict(os.environ)
        for k in ("NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN", "TERMINAL_CWD"):
            os.environ.pop(k, None)
        os.environ.update(BASE)
        art._children.clear()
        self.err = io.StringIO()
        self._redirect = contextlib.redirect_stderr(self.err)
        self._redirect.__enter__()

    def tearDown(self):
        self._redirect.__exit__(None, None, None)
        os.environ.clear()
        os.environ.update(self._env)

    def call(self, hook, **kwargs):
        t0 = time.monotonic()
        out = getattr(art, hook)(**kwargs)
        return out, time.monotonic() - t0

    def terminal(self, command, session="s1", **args):
        return self.call("pre_tool_call", tool_name="terminal", args={"command": command, **args},
                         task_id="t", session_id=session)[0]

    def no_stack(self):
        self.assertNotRegex(self.err.getvalue(), r"Traceback|\n\s+File ")


class RealCore(Case):
    def test_register_wires_the_five_hooks(self):
        seen = {}

        class Ctx:
            def register_hook(self, name, cb):
                seen[name] = cb
        art.register(Ctx())
        self.assertEqual(sorted(seen), ["on_session_finalize", "on_session_start", "pre_tool_call",
                                        "subagent_start", "subagent_stop"])

    def test_session_start_registers_with_the_hermes_pid(self):
        out, _ = self.call("on_session_start", session_id="s1", model="m", platform="cli")
        self.assertIsNone(out)
        self.assertEqual(row("s1")[8], "active")
        self.assertEqual(row("s1")[12], str(os.getpid()))

    def test_session_start_under_the_launcher_keeps_its_session(self):
        self.call("on_session_start", session_id="s1", model="m", platform="cli")
        before = len(rows())
        os.environ["NEOGO_ART_ID"] = "s1"
        self.call("on_session_start", session_id="hermes-uuid", model="m", platform="cli")
        self.assertEqual(len(rows()), before)
        self.assertIsNone(row("hermes-uuid"))

    def test_subagent_begin_policy_id_and_end(self):
        self.call("on_session_start", session_id="s2", model="m", platform="cli")
        self.call("subagent_start", parent_session_id="s2", child_session_id="c1", child_subagent_id="x",
                  child_role="worker", child_goal="g", parent_turn_id="", parent_subagent_id=None)
        self.assertEqual(row("s2", "c1")[8], "active")
        # The child's own call is checked as s2/c1: its scratch is its own, the parent's is not.
        self.assertIsNone(self.terminal(f"rm -rf {row('s2', 'c1')[4]}/*", session="c1"))
        out, ms = self.call("subagent_stop", parent_session_id="s2", child_session_id="c1", child_role="worker",
                            child_summary="", child_status="completed", tool_call_history=[], duration_ms=1)
        self.assertIsNone(out)
        self.assertLess(ms, 0.2)
        self.assertTrue(wait_for(lambda: row("s2", "c1")[8] != "active", 5))
        self.assertNotIn("c1", art._children)

    def test_subagent_session_start_is_not_a_top_level_session(self):
        # Hermes fires on_session_start for the child's AIAgent after subagent_start.
        self.call("on_session_start", session_id="s4", model="m", platform="cli")
        self.call("subagent_start", parent_session_id="s4", child_session_id="c4")
        self.call("on_session_start", session_id="c4", model="m", platform="cli")
        self.assertEqual(row("s4", "c4")[8], "active")
        self.assertIsNone(row("c4"), "the child is an agent of s4, never a session of its own")

    def test_pre_tool_call_denies_pgrep_loop_in_the_hermes_format(self):
        out = self.terminal("until pgrep -f my-server; do sleep 1; done")
        self.assertEqual(sorted(out), ["action", "message"])
        self.assertEqual(out["action"], "block")
        self.assertRegex(out["message"], r"^denied: .*neogo-artifacts procs --id s1")

    def test_pre_tool_call_denies_rm_into_another_live_session_allows_own(self):
        self.call("on_session_start", session_id="s1", model="m", platform="cli")
        self.call("on_session_start", session_id="other", model="m", platform="cli")
        self.assertEqual(self.terminal(f"rm -rf {row('other')[4]}")["action"], "block")
        self.assertIsNone(self.terminal(f"rm -rf {row('s1')[4]}/*"))

    def test_pre_tool_call_ignores_other_tools_and_allows_plain(self):
        self.assertIsNone(self.terminal("ls -la && pgrep -f x"))
        out, _ = self.call("pre_tool_call", tool_name="write_file", args={"command": "rm -rf /"}, session_id="s1")
        self.assertIsNone(out)

    def test_finalize_returns_fast_and_the_detached_end_ends_the_session(self):
        self.call("on_session_start", session_id="s3", model="m", platform="cli")
        out, ms = self.call("on_session_finalize", session_id="s3", platform="cli")
        self.assertIsNone(out, "a returned string would be shown to the user")
        self.assertLess(ms, 0.2)
        self.assertTrue(wait_for(lambda: row("s3")[8] != "active", 5))

    def test_missing_core_fails_open_naming_the_fix(self):
        os.environ["HOME"] = str(BOX / "nohome")
        self.assertIsNone(self.terminal("until pgrep -f x; do :; done"))
        self.assertRegex(self.err.getvalue(), r"install\.sh.*not blocking Hermes")

    def test_no_policy_and_no_modify_in_the_adapter(self):
        src = (HERE / "artifacts.py").read_text()
        code = "\n".join(line for line in src.splitlines() if not line.lstrip().startswith("#"))
        self.assertNotRegex(code, r'"modify"|"args"\s*:|"approve"')
        self.assertNotRegex(code, r"pgrep|\bwhile\b|\buntil\b")


class StubCore(Case):
    def test_policy_always_gets_id_and_cwd(self):
        h = stub('printf "%s\\n" "$@" > "$H/argv"')
        os.environ["HOME"] = str(h)
        self.terminal("rm -rf x", session="s9", workdir="/srv/w")
        self.assertEqual((h / "argv").read_text().split("\n")[:5], ["policy", "--id", "s9", "--cwd", "/srv/w"])
        os.environ["TERMINAL_CWD"] = "/srv/t"
        self.terminal("ls", session="s9", workdir="rel")
        self.assertEqual((h / "argv").read_text().split("\n")[:5], ["policy", "--id", "s9", "--cwd", "/srv/t/rel"])
        # A relative TERMINAL_CWD or a non-string workdir never reaches the core: Hermes' cwd does.
        os.environ["TERMINAL_CWD"] = "t"
        for workdir in ({}, 5, None, ""):
            self.terminal("ls", session="s9", workdir=workdir)
            self.assertEqual((h / "argv").read_text().split("\n")[:5], ["policy", "--id", "s9", "--cwd", os.getcwd()])

    def test_session_start_under_the_launcher_never_begins_a_session(self):
        h = stub('printf "%s\\n" "$1" >> "$H/calls"')
        os.environ.update(HOME=str(h), NEOGO_ART_ID="L1")
        self.call("on_session_start", session_id="hermes-uuid", model="m", platform="cli")
        time.sleep(0.3)  # the detached reap
        self.assertEqual((h / "calls").read_text().split(), ["reap"])

    def test_policy_id_is_the_launcher_session_under_the_launcher(self):
        h = stub('printf "%s\\n" "$@" > "$H/argv"')
        os.environ.update(HOME=str(h), NEOGO_ART_ID="L1")
        self.terminal("ls", session="hermes-uuid")
        self.assertEqual((h / "argv").read_text().split("\n")[:3], ["policy", "--id", "L1"])

    def test_policy_errors_fail_open_with_a_warning(self):
        for rc in (1, 2, 4):
            with self.subTest(rc=rc):
                os.environ["HOME"] = str(stub(f'echo "core broke" >&2; exit {rc}'))
                self.assertIsNone(self.terminal("until pgrep -f x; do :; done"))
                self.assertIn(f"policy exited {rc}: core broke", self.err.getvalue())

    def test_deny_with_empty_reason_still_blocks_with_a_message(self):
        os.environ["HOME"] = str(stub("exit 5"))
        self.assertEqual(self.terminal("x"), {"action": "block", "message": "denied by neogo-artifacts policy"})

    def test_policy_past_3s_is_killed_and_fails_open(self):
        h = stub('echo $$ > "$H/pid"; exec sleep 30')
        os.environ["HOME"] = str(h)
        out, s = self.call("pre_tool_call", tool_name="terminal", args={"command": "ls"}, session_id="s9")
        self.assertIsNone(out)
        self.assertLess(s, 4.5)
        self.assertIn("past 3 s and was killed", self.err.getvalue())
        with self.assertRaises(ProcessLookupError):
            os.kill(int((h / "pid").read_text()), 0)

    def test_home_unset_empty_relative_never_runs_a_planted_bin(self):
        planted = "#!/bin/sh\ntouch \"$PWD/ran\"\necho 'denied: planted'\nexit 5\n"
        for value in (None, "", "home"):
            with self.subTest(home=value):
                cwd = Path(tempfile.mkdtemp(dir=BOX, prefix="planted."))
                for d in (cwd / "bin", cwd / "home" / "bin"):
                    d.mkdir(parents=True)
                    (d / "neogo-artifacts").write_text(planted)
                    (d / "neogo-artifacts").chmod(0o755)
                old = os.getcwd()
                os.chdir(cwd)
                try:
                    os.environ.pop("HOME", None) if value is None else os.environ.update(HOME=value)
                    self.assertIsNone(self.terminal("until pgrep -f x; do :; done"))
                    self.call("on_session_start", session_id="s9", model="m", platform="cli")
                    self.call("on_session_finalize", session_id="s9", platform="cli")
                finally:
                    os.chdir(old)
                time.sleep(0.2)
                self.assertFalse((cwd / "ran").exists(), "the planted binary never ran")
                self.assertRegex(self.err.getvalue(), r"HOME is .*not blocking Hermes")

    def test_malformed_payloads_fail_open_without_running_the_core(self):
        h = stub('touch "$H/ran"; exit 5')
        os.environ["HOME"] = str(h)
        cases = [dict(tool_name="terminal", args=None, session_id="s9"),
                 dict(tool_name="terminal", args=["rm"], session_id="s9"),
                 dict(tool_name="terminal", args={"command": 5}, session_id="s9"),
                 dict(tool_name="terminal", args={"command": ["rm", "-rf"]}, session_id="s9")]
        for kw in cases:
            with self.subTest(kw=kw):
                self.assertIsNone(self.call("pre_tool_call", **kw)[0])
        self.assertEqual(self.err.getvalue().count("without a string 'command'"), len(cases))
        for kw in (dict(session_id=None), dict(session_id=7), dict()):
            self.assertIsNone(self.call("pre_tool_call", tool_name="terminal", args={"command": "x"}, **kw)[0])
            self.call("on_session_start", **kw)
            self.call("on_session_finalize", **kw)
        self.assertIsNone(self.call("subagent_start", parent_session_id="s9", child_session_id=None)[0])
        self.assertIsNone(self.call("subagent_stop", parent_session_id=None, child_session_id="c")[0])
        time.sleep(0.2)
        self.assertFalse((h / "ran").exists())
        self.no_stack()

    def test_a_raise_inside_a_hook_never_escapes(self):
        class Bad(dict):
            def get(self, *a):
                raise RuntimeError("boom")
        self.assertIsNone(self.call("pre_tool_call", tool_name="terminal", args=Bad(), session_id="s9")[0])
        self.assertIn("pre_tool_call failed (RuntimeError: boom)", self.err.getvalue())

    def test_e2big_fails_open_without_stack_or_install_hint(self):
        huge = "s" * 300000
        self.assertIsNone(self.terminal("ls", session=huge))
        self.call("on_session_finalize", session_id=huge, platform="cli")
        self.call("on_session_start", session_id=huge, model="m", platform="cli")
        err = self.err.getvalue()
        self.assertEqual(err.count("Argument list too long"), 3, err)
        self.assertNotIn("install", err)
        self.no_stack()

    def test_slow_agent_end_and_session_end_run_detached_uncapped(self):
        # One file per call, renamed into place: the detached calls run at once, and printf
        # writes line by line, so a shared append file would interleave their argv.
        h = stub('sleep 4; printf "%s\\n" "$@" > "$H/part.$$"; mv "$H/part.$$" "$H/done.$$"')
        os.environ["HOME"] = str(h)
        art._children["c9"] = "s9"
        _, ms1 = self.call("subagent_stop", parent_session_id="s9", child_session_id="c9")
        _, ms2 = self.call("on_session_finalize", session_id="s9", platform="cli")
        self.assertLess(max(ms1, ms2), 0.2)
        self.assertTrue(wait_for(lambda: len(list(h.glob("done.*"))) >= 3, 12))
        calls = sorted(f.read_text() for f in h.glob("done.*"))
        self.assertEqual(calls, ["agent-end\n--session\ns9\n--agent\nc9\n", "reap\n--json\n",
                                 "session-end\n--session\ns9\n"])


if __name__ == "__main__":
    unittest.main()
