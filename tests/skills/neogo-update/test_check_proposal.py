#!/usr/bin/env -S uvx python
"""check-proposal passes the documented example and fails each priced-option rule.

The valid proposal is the EXAMPLE block of references/proposal-format.md, so the
format the skill documents and the format the lint enforces cannot drift apart.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[3] / "skills" / "neogo-update"
SCRIPT = SKILL / "scripts" / "check-proposal"
EXAMPLE = re.search(r"<!-- example:start -->\n(.*?)<!-- example:end -->",
                    (SKILL / "references" / "proposal-format.md").read_text(encoding="utf-8"), re.S).group(1)
PT_HEADINGS = {"## Summary": "## Resumo", "## Items": "## Itens", "## Decided, not delivered": "## Decididos e não entregues",
               "## Changed, no action": "## Mudou, sem ação", "## Cost of this round": "## Custo desta rodada"}


def pt_br(text):
    """A stand-in for the owner's copy: the headings translated, the rest as is."""
    return "\n".join(PT_HEADINGS.get(line, line) for line in text.split("\n"))


ROW_B = "| B INTEGRATION BYOK | an adapter doc | 20 | 0.40 / 1M tokens | user (own key) | https://example.com/pricing, 2026-12-05 | low | 0 |"


class CheckProposalTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(dir=os.environ.get("TMPDIR") or "/var/tmp"))
        self.addCleanup(shutil.rmtree, self.tmp)

    def lint(self, text, pt=None):
        path = self.tmp / "proposal.md"
        path.write_text(text, encoding="utf-8")
        copy = self.tmp / "proposal.pt-BR.md"
        copy.unlink(missing_ok=True)
        if pt is not False:
            copy.write_text(pt_br(text) if pt is None else pt, encoding="utf-8")
        return subprocess.run([str(SCRIPT), str(path)], capture_output=True, text=True)

    def assertFails(self, old, new, why):
        self.assertIn(old, EXAMPLE)
        run = self.lint(EXAMPLE.replace(old, new, 1))
        self.assertEqual(1, run.returncode, f"should fail: {why}")
        self.assertIn(why, run.stderr)

    def test_the_documented_example_passes(self):
        run = self.lint(EXAMPLE)
        self.assertEqual(0, run.returncode, run.stderr)

    def test_cost_must_be_a_usd_number(self):
        self.assertFails(ROW_B, ROW_B.replace("| 20 |", "| twenty |"), "is not a USD number")

    def test_source_needs_url_and_date(self):
        self.assertFails(ROW_B, ROW_B.replace(", 2026-12-05", ""), "needs a URL and a YYYY-MM-DD date")

    def test_who_pays_is_required(self):
        self.assertFails(ROW_B, ROW_B.replace("user (own key)", ""), "who pays is empty")

    def test_na_source_only_for_free_options(self):
        self.assertFails(ROW_B, ROW_B.replace("https://example.com/pricing, 2026-12-05", "n/a"), "only for an option that costs 0")

    def test_unverified_cost_cannot_be_recommended(self):
        self.assertFails("- Recommendation: option C — the port", "- Recommendation: option A — the port", "is 'not verified'")

    def test_reject_leaves_only_do_not_integrate(self):
        self.assertFails("- Gate: APPROVE — skillspector", "- Gate: REJECT — skillspector", "only options are DO_NOT_INTEGRATE")

    def test_other_is_always_offered(self):
        self.assertFails("[ ] C  [ ] Other: ____", "[ ] C", "must offer 'Other'")

    def test_eth_needs_usdc(self):
        self.assertFails(ROW_B, ROW_B.replace("| 0.40 / 1M tokens |", "| 0.001 / tx (0.0004 ETH gas) |"), "USDC equivalent")

    def test_a_removed_item_needs_no_gate_but_others_do(self):
        # canary: a removed item (nothing left to scan) used to need an invented gate verdict
        self.assertIn("### example-gone — removed", EXAMPLE)
        self.assertNotIn("- Gate:", EXAMPLE.split("### example-gone — removed")[1].split("\n## ")[0])
        self.assertFails("- Gate: APPROVE — skillspector@02894ec: 0 issues · guardrails: pin the version in the doc\n", "",
                         "missing '- Gate:' line")

    # canary (2026-12-09): decided items never delivered had no place in the proposal, so they stayed stuck
    def test_decided_not_delivered_section_is_required(self):
        run = self.lint(EXAMPLE.replace("## Decided, not delivered", "## Pending"))
        self.assertEqual(1, run.returncode)
        self.assertIn("missing section '## Decided, not delivered'", run.stderr)

    def test_a_pending_item_offers_deliver_keep_and_change(self):
        self.assertFails("[ ] deliver now  [ ] keep pending  [ ] change decision: ____", "[ ] deliver now",
                         "must offer 'keep pending'")

    def test_a_rejected_pending_item_can_only_become_do_not_integrate(self):
        self.assertFails("[ ] change decision to DO_NOT_INTEGRATE  [ ] Other: ____",
                         "[ ] deliver now  [ ] change decision to DO_NOT_INTEGRATE  [ ] Other: ____", "R1")

    def test_a_pending_item_carries_its_ledger_gate_licence_cost_and_order(self):
        for line in ("- Ledger: ADOPT/SKILL", "- Licence: MIT", "- Order: 1 — P2"):
            with self.subTest(line=line):
                self.assertFails(line, "- Note:", f"missing '{line.split(':')[0]}:' line")
        self.assertFails("- Cost: fixed 0/month · usage 0 · who pays — · source n/a",
                         "- Cost: fixed 20/month · usage 0 · who pays owner · source n/a", "only for an option that costs 0")
        self.assertFails("- Ledger: ADOPT/SKILL", "- Ledger: DO_NOT_INTEGRATE/SKILL", "must be ADOPT, COMPLEMENT or MERGE")

    def test_a_changed_pending_item_shows_the_verdict_before_and_now(self):
        # canary: a pending item whose fork changed showed only the new verdict
        self.assertFails("- Gate: REJECT, was CAUTION — skillspector", "- Gate: REJECT — skillspector", "before and now")

    def test_a_pending_item_may_have_no_priority_yet(self):
        # canary: the order line only accepted P0..P3, so an owner-decided item with priority unset failed
        run = self.lint(EXAMPLE.replace("- Order: 1 — P2", "- Order: 1 — unset", 1))
        self.assertEqual(0, run.returncode, run.stderr)
        self.assertFails("- Order: 1 — P2", "- Order: 1 — P4", "order must read")

    def test_pending_items_are_in_recommended_order(self):
        self.assertFails("- Order: 2 — P3", "- Order: 3 — P3", "recommended order")

    # canary: the owner decides on the pt-BR copy, which was never checked
    def test_the_pt_br_copy_is_required(self):
        run = self.lint(EXAMPLE, pt=False)
        self.assertEqual(1, run.returncode)
        self.assertIn("pt-BR copy", run.stderr)

    def test_the_pt_br_copy_keeps_items_options_and_the_pending_heading(self):
        pt = pt_br(EXAMPLE)
        for old, new, why in (("## Decididos e não entregues", "## Pendentes", "missing section '## Decididos e não entregues'"),
                              (ROW_B + "\n", "", "options"),
                              ("[ ] keep pending", "", "boxes"),
                              ("### example-rejected — pending, changed", "### example-rejeitado — pendente", "items differ")):
            with self.subTest(why=why):
                self.assertIn(old, pt)
                run = self.lint(EXAMPLE, pt=pt.replace(old, new, 1))
                self.assertEqual(1, run.returncode, why)
                self.assertIn(why, run.stderr)

    def test_help(self):
        # canary: --help used to be read as the proposal path and fail with exit 2
        run = subprocess.run([str(SCRIPT), "--help"], capture_output=True, text=True)
        self.assertEqual(0, run.returncode, run.stderr)
        self.assertIn("Usage: check-proposal", run.stdout)

    def test_missing_cost_section_fails(self):
        run = self.lint(EXAMPLE.replace("## Cost of this round", "## Notes"))
        self.assertEqual(1, run.returncode)
        self.assertIn("Cost of this round", run.stderr)


if __name__ == "__main__":
    unittest.main()
