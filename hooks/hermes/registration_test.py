"""Hermes artifacts registration: scripts/install.sh --tool hermes in a fake HOME (never the
real one). Install copies the plugin to ~/.hermes/plugins/neogo-artifacts and appends
neogo-artifacts to plugins.enabled in ~/.hermes/config.yaml (the YAML neogo-append line of
the block); reinstalls change no byte; --uninstall-artifacts removes only its block, its
value and its whole install-dir; --uninstall-lookup keeps them. The YAML stays valid.

Run: uvx --with pyyaml python -m unittest hooks/hermes/registration_test.py
"""
from __future__ import annotations

import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import yaml

REPO = Path(__file__).resolve().parents[2]
INSTALL = REPO / "scripts" / "install.sh"
BEGIN = "<!-- BEGIN neogo-hermes-artifacts -->"
LOOKUP = "<!-- BEGIN neogo-hermes-maestro-lookup -->"
USER = "model: x\nplugins:\n  enabled:\n    - mine\n"


class Registration(unittest.TestCase):
    def setUp(self):
        self.box = Path(tempfile.mkdtemp(prefix="hermes-reg-test."))
        self.addCleanup(shutil.rmtree, self.box, True)
        self.home = self.box / "home"
        self.hermes = self.home / ".hermes"
        self.hermes.mkdir(parents=True)
        self.config = self.hermes / "config.yaml"
        self.config.write_text(USER)
        self.plugin = self.hermes / "plugins" / "neogo-artifacts"
        self.env = {k: v for k, v in os.environ.items()
                    if k not in ("HERMES_HOME", "NEOGO_ART_ID", "NEOGO_TOOL", "NEOGO_PLAN")}
        self.env["HOME"] = str(self.home)

    def install(self, *args):
        r = subprocess.run([str(INSTALL), "--no-interactive", "--tool", "hermes", *args], cwd=self.box,
                           env=self.env, capture_output=True, text=True, timeout=600)
        self.assertEqual(r.returncode, 0, r.stdout[-2000:] + r.stderr[-2000:])

    def snapshot(self):
        files = {p.name: p.read_bytes() for p in sorted(self.plugin.iterdir())} if self.plugin.is_dir() else {}
        return files, self.config.read_bytes()

    def enabled(self):
        data = yaml.safe_load(self.config.read_text())  # raises if the YAML broke
        self.assertEqual(data["model"], "x")
        return data["plugins"]["enabled"]

    def test_install_reinstall_and_uninstall_each_resource(self):
        self.install()
        files, config = self.snapshot()
        self.assertEqual(sorted(files), ["__init__.py", "plugin.yaml"])
        self.assertEqual(files["__init__.py"], (REPO / "hooks/hermes/artifacts.py").read_bytes())
        self.assertIn(b"name: neogo-artifacts", files["plugin.yaml"])
        text = config.decode()
        self.assertEqual(text.count(BEGIN), 1)
        self.assertIn(str(self.plugin), text)
        # the repo path as a whole path, not as the prefix of a sibling such as <repo>-tmp (a TMPDIR)
        self.assertNotRegex(text, re.escape(str(REPO)) + r"(?![\w.-])")
        self.assertEqual(self.enabled().count("neogo-artifacts"), 1)
        self.assertIn("mine", self.enabled())

        for _ in range(2):
            self.install()
            self.assertEqual(self.snapshot(), (files, config), "reinstall changes no byte, nothing duplicated")

        self.install("--uninstall-artifacts")
        self.assertFalse(self.plugin.exists(), "the whole artifacts install-dir is removed")
        text = self.config.read_text()
        self.assertNotIn(BEGIN, text)
        self.assertNotIn("neogo-artifacts", self.enabled())
        self.assertIn("mine", self.enabled(), "user's entry kept")
        self.assertEqual(text.count(LOOKUP), 1, "lookup kept")
        self.assertTrue((self.hermes / "neogo-maestro-lookup" / "agent-lookup.py").is_file())

        self.install()
        self.assertEqual(self.snapshot()[0], files, "reinstall restores the same plugin bytes")
        self.install("--uninstall-lookup")
        self.assertEqual(self.snapshot()[0], files, "--uninstall-lookup keeps the artifacts plugin")
        text = self.config.read_text()
        self.assertNotIn(LOOKUP, text)
        self.assertEqual(text.count(BEGIN), 1)
        self.assertIn("neogo-artifacts", self.enabled())
        self.assertIn("mine", self.enabled())


if __name__ == "__main__":
    unittest.main()
