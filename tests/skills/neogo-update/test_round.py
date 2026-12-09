#!/usr/bin/env -S uvx python
"""A whole round (detect, gate, check-proposal) never integrates anything.

Run against a NeoGoAgents-like git checkout that holds the ledger: afterwards the
checkout is clean, nothing outside --out and the state cache was written, and the
gate's scratch dir is gone. gh and uvx are the same fakes as the unit tests.
"""
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import test_detect
import test_gate

SCRIPTS = Path(__file__).resolve().parents[3] / "skills" / "neogo-update" / "scripts"


def tree(root, skip):
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in root.rglob("*") if p.is_file() and not any(p.is_relative_to(s) for s in skip)}


class RoundTest(unittest.TestCase):
    def test_a_round_leaves_the_repo_and_the_disk_untouched(self):
        tmp = Path(tempfile.mkdtemp(dir=os.environ.get("TMPDIR") or "/var/tmp"))
        self.addCleanup(shutil.rmtree, tmp)
        gate = test_gate.GateTest("test_scratch_is_removed_and_nothing_else_is_written")
        gate.setUp()
        self.addCleanup(gate.doCleanups)
        gate.upstream("planted", {"SKILL.md": "---\nname: planted\n---\nDo it.\n"})
        sha = gate.items[0]["sha"]

        repo = tmp / "NeoGoAgents"
        (repo / "docs" / "provenance").mkdir(parents=True)
        (repo / "docs" / "provenance" / "forks.json").write_text(json.dumps({"schema": 2, "ports": {}, "items": {}}))
        # maintenance.auto=false: commit would spawn a detached `git maintenance run --auto` that writes
        # .git/objects (maintenance.lock, packs) while the test still looks at or removes the tree
        git = ["git", "-C", str(repo), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false",
               "-c", "maintenance.auto=false"]
        subprocess.run(["git", "init", "-q", str(repo)], check=True)
        subprocess.run(git + ["add", "."], check=True)
        subprocess.run(git + ["commit", "-qm", "x"], check=True)
        index = tmp / "forks-index"
        index.mkdir()
        (index / "VERSION").write_text("20991231-000000\n")
        (index / "README.md").write_text("# forks-index\n\n" + test_detect.entry("planted", "up/planted"))
        (gate.bin / "gh").write_text(test_detect.FAKE_GH + "")
        (tmp / "gh-forks.json").write_text(json.dumps({"rosaldo/planted": {"default": "main", "branches": {"main": sha}}}))
        (tmp / "licences.json").write_text(json.dumps({"rosaldo/planted": "MIT"}))
        out, state, scratch = tmp / "out", tmp / "state", tmp / "scratch"
        env = {"PATH": f"{gate.bin}:{os.environ['PATH']}", "HOME": str(tmp / "home"), "XDG_STATE_HOME": str(state),
               "GH_LOG": str(tmp / "gh.log"), "GH_FORKS": str(tmp / "gh-forks.json"), "LOG": str(tmp / "gh.log"),
               "LICENCES": str(tmp / "licences.json"), "NEOGO_UPDATE_GIT_BASE": f"file://{gate.remotes}"}
        (tmp / "home").mkdir()
        before = tree(tmp, [out, state])

        cand = subprocess.run([str(SCRIPTS / "detect"), "--forks-index", str(index), "--ledger",
                               str(repo / "docs" / "provenance" / "forks.json")], capture_output=True, text=True, env=env, cwd=repo)
        self.assertEqual(0, cand.returncode, cand.stderr)
        out.mkdir()
        (out / "candidates.json").write_text(cand.stdout)
        # the gh fake of the gate answers licences; it replaces the detect one for this step
        (gate.bin / "gh").write_text(test_gate.FAKE_GH)
        run = subprocess.run([str(SCRIPTS / "gate"), "--candidates", str(out / "candidates.json"), "--out", str(out),
                              "--scratch", str(scratch), "--verbatim-against", str(repo / "docs")],
                             capture_output=True, text=True, env=env, cwd=repo)
        self.assertEqual(0, run.returncode, run.stderr)
        self.assertEqual("APPROVE", json.loads((out / "gate" / "planted.json").read_text())["posture"])

        after = tree(tmp, [out, state])
        changed = {k for k in before.keys() | after.keys() if before.get(k) != after.get(k)} - {"gh.log"}
        self.assertEqual(set(), changed)
        self.assertEqual("", subprocess.run(git + ["status", "--porcelain"], capture_output=True, text=True).stdout)
        self.assertFalse(scratch.exists())


if __name__ == "__main__":
    unittest.main()
