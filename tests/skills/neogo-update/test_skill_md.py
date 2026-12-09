#!/usr/bin/env -S uvx python
"""SKILL.md names itself, its owner agent and only scripts that exist and run."""
import os
import re
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[3] / "skills" / "neogo-update"


class SkillMdTest(unittest.TestCase):
    def test_frontmatter(self):
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        front = text.split("---")[1]
        self.assertIn("\nname: neogo-update\n", front)
        self.assertIn("metadata: { agent: skill-spector }", front)
        self.assertRegex(front, r"\ndescription: .{40,}")

    def test_every_cited_script_exists_and_is_executable(self):
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        cited = set(re.findall(r"scripts/([a-z-]+)", text))
        self.assertEqual({"detect", "gate", "check-proposal", "update"}, cited)  # update = the forks-index routine
        for name in cited - {"update"}:
            self.assertTrue(os.access(SKILL / "scripts" / name, os.X_OK), name)
        self.assertTrue((SKILL / "references" / "proposal-format.md").is_file())

    def test_verbatim_targets_are_known_when_the_gate_runs(self):
        # canary: step 2 asked for the files "an option would change", which only exist after step 6
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        step2 = text.split("2. **Gate**")[1].split("3. **Verdict**")[0]
        self.assertNotIn("an option would change", step2)
        self.assertIn("`target` already names", step2)
        stop = text.split("7. **Stop, then deliver**")[1]
        self.assertIn("--verbatim-against <each changed file>", stop)

    def test_decided_items_not_delivered_have_a_route_and_a_delivery_step(self):
        # canary (2026-12-09): ADOTAR/COMPLEMENTAR/FUNDIR items with delivered_in null were never delivered
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        step1 = text.split("1. **Detect**")[1].split("2. **Gate**")[0]
        self.assertIn("`pending`", step1)
        self.assertIn("every round", step1)
        deliver = text.split("7. **Stop, then deliver**")[1].split("## ")[0]
        for needle in ("deliver now", "`delivered_in`", "Keep pending", "change decision",
                       "gets its `gate`, `fork_sha`, `fork_branch`", "whatever the owner chose"):
            self.assertIn(needle, deliver)

    def test_the_fork_rule_replaces_the_upstream_only_rule(self):
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        self.assertNotIn("never touch a fork", text)
        for needle in ("mirror", "more than 3 major", "more than 10 feature", "more than 200 commits", "fork_sha"):
            self.assertIn(needle, text)

    def test_the_licence_rule_names_the_snapshot_and_subdirs(self):
        # canary (round 2): the licence came only from the API, so NOASSERTION repos and subdir licences went unseen
        text = (SKILL / "SKILL.md").read_text(encoding="utf-8")
        for needle in ("`NOASSERTION`", "`Cargo.toml`", "`licence.subdirs`", "`licence.effective_class`", "`licence.warning`",
                       "Elastic, BUSL, SSPL", "canonical text", "modified licence text", "no root licence", "`font`",
                       "`LICENSES/`"):
            self.assertIn(needle, text)
        self.assertIn("- Licence warning:", (SKILL / "references" / "proposal-format.md").read_text(encoding="utf-8"))

    def test_no_repo_path_is_built_in(self):
        for f in SKILL.rglob("*"):
            if f.is_file():
                self.assertNotRegex(f.read_text(encoding="utf-8"), r"NeoGoEcoSystem|/home/[a-z]+/", f.name)


if __name__ == "__main__":
    unittest.main()
