#!/usr/bin/env -S uvx python
"""The provenance ledger (docs/provenance/forks.json) keeps every row of the
2026-11 consolidation matrix it was migrated from, with the same classification,
plus the items each applied neogo-update round added.

The expected counts are the matrix's own totals (184 rows) plus the 2026-12-05
round (34 new items: 10 COMPLEMENT/EXPANSION, 2 MERGE/SKILL, 22
DO_NOT_INTEGRATE/REFERENCE) and the 2026-12-09 round (7 new items: 5
COMPLEMENT/EXPANSION, 1 COMPLEMENT/INTEGRATION, 1 DO_NOT_INTEGRATE/REFERENCE; 5
decided items moved to DO_NOT_INTEGRATE/REFERENCE: 2 ADOPT/EXPANSION, 1
MERGE/EXPANSION, 2 MERGE/SKILL); a change that drops, duplicates or reclassifies
an item changes one of them, so each applied round updates them on purpose.
"""
import collections
import json
import re
import unittest
from pathlib import Path

LEDGER = Path(__file__).resolve().parents[3] / "docs" / "provenance" / "forks.json"
DECISIONS = {"ADOPT": 64, "MERGE": 33, "COMPLEMENT": 33, "DO_NOT_INTEGRATE": 95}
DESTINATIONS = {"REFERENCE": 90, "EXPANSION": 67, "SKILL": 34, "INTEGRATION": 32, "AGENT": 2}
KEYS = {"upstream", "fork", "upstream_sha", "fork_sha", "fork_branch", "rosaldo_check", "decision", "destination", "target", "ports", "priority",
        "effort", "technique", "rationale", "licence", "gate", "delivered_in", "evaluated"}


class LedgerTest(unittest.TestCase):
    def setUp(self):
        self.ledger = json.loads(LEDGER.read_text(encoding="utf-8"))
        self.items = self.ledger["items"]

    def test_every_matrix_row_is_an_item(self):
        self.assertEqual(2, self.ledger["schema"])
        self.assertEqual(225, len(self.items))

    def test_classification_counts_match_the_matrix(self):
        self.assertEqual(DECISIONS, dict(collections.Counter(i["decision"] for i in self.items.values())))
        self.assertEqual(DESTINATIONS, dict(collections.Counter(i["destination"] for i in self.items.values())))

    def test_items_have_english_keys_and_known_ports(self):
        ports = set(self.ledger["ports"])
        self.assertEqual(18, len(ports))
        for name, item in self.items.items():
            self.assertEqual(KEYS, set(item), name)
            self.assertTrue(item["ports"] and set(item["ports"]) <= ports, name)
            self.assertRegex(item["upstream"], r"^[\w.-]+/[\w.-]+$", name)
            if item["upstream_sha"] is not None:
                self.assertRegex(item["upstream_sha"], r"^[0-9a-f]{40}$", name)
            self.assertIn(item["priority"], {"P0", "P1", "P2", "P3", "unset"}, name)
            self.assertIn(item["effort"], {"low", "medium", "high"}, name)

    def test_fork_fields_come_together_and_are_never_invented(self):
        # schema 2: the 218 schema-1 items keep their UPSTREAM sha; fork sha and branch come together once a round evaluates the fork
        for name, item in self.items.items():
            self.assertEqual(item["fork_sha"] is None, item["fork_branch"] is None, name)
            if item["fork_sha"] is not None:
                self.assertRegex(item["fork_sha"], r"^[0-9a-f]{40}$", name)
            if item["rosaldo_check"] is not None:
                self.assertIn(item["rosaldo_check"]["criterion"], {"semver", "commits", "none"}, name)
        self.assertIn("upstream_sha", self.ledger["sha_fields"])

    def test_gate_is_null_or_a_recorded_verdict(self):
        keys = {"verdict", "semantic_only", "tool", "date", "licence_class", "guardrails"}
        for name, item in self.items.items():
            gate = item["gate"]
            if gate is None:
                continue
            self.assertEqual(keys, set(gate), name)
            self.assertIn(gate["verdict"], {"APPROVE", "CAUTION", "REJECT"}, name)
            self.assertIsInstance(gate["semantic_only"], bool, name)
            self.assertRegex(gate["date"], r"^\d{4}-\d{2}-\d{2}$", name)
            self.assertRegex(gate["licence_class"], r"^[a-z-]+: ", name)
            if gate["tool"] is not None:
                self.assertRegex(gate["tool"], r"^\S+@[0-9a-f]{7,40}$", name)

    def test_the_2026_12_09_new_items_have_no_priority_yet(self):
        # canary: the owner left their priority open; a P0..P3-only schema rejected "unset"
        for name in ("colibri", "context7", "gemini-mcp", "laws-of-ux-skills", "model2vec", "reanimate", "strix"):
            self.assertEqual("unset", self.items[name]["priority"], name)

    def test_descriptions_are_not_copied(self):
        # en/pt live in forks-index/data/descriptions.tsv; the ledger never duplicates them
        for item in self.items.values():
            self.assertFalse({"en", "pt"} & set(item))

    def test_delivered_in_names_a_version_and_commit(self):
        delivered = [i["delivered_in"] for i in self.items.values() if i["delivered_in"]]
        self.assertEqual(132, len(delivered))
        for d in delivered:
            self.assertRegex(d, r"^(v\d+\.\d+\.\d+ [0-9a-f]{7}|pre-existing)")


if __name__ == "__main__":
    unittest.main()
