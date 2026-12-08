#!/usr/bin/env -S uvx python
"""The provenance ledger (docs/provenance/forks.json) keeps every row of the
2026-11 consolidation matrix it was migrated from, with the same classification.

The expected counts are the matrix's own totals (184 rows); a migration that
drops, duplicates or reclassifies a row changes one of them.
"""
import collections
import json
import re
import unittest
from pathlib import Path

LEDGER = Path(__file__).resolve().parents[3] / "docs" / "provenance" / "forks.json"
DECISIONS = {"ADOTAR": 66, "FUNDIR": 34, "COMPLEMENTAR": 17, "NAO_INTEGRAR": 67}
DESTINATIONS = {"REFERENCIA": 62, "EXPANSAO": 55, "SKILL": 34, "INTEGRACAO": 31, "AGENTE": 2}
KEYS = {"upstream", "fork", "upstream_sha", "decision", "destination", "target", "ports", "priority",
        "effort", "technique", "rationale", "licence", "gate", "delivered_in", "evaluated"}


class LedgerTest(unittest.TestCase):
    def setUp(self):
        self.ledger = json.loads(LEDGER.read_text(encoding="utf-8"))
        self.items = self.ledger["items"]

    def test_every_matrix_row_is_an_item(self):
        self.assertEqual(1, self.ledger["schema"])
        self.assertEqual(184, len(self.items))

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
            self.assertRegex(item["upstream_sha"] or "", r"^[0-9a-f]{40}$", name)
            self.assertIn(item["priority"], {"P0", "P1", "P2", "P3"}, name)
            self.assertIn(item["effort"], {"low", "medium", "high"}, name)

    def test_descriptions_are_not_copied(self):
        # en/pt live in forks-index/data/descriptions.tsv; the ledger never duplicates them
        for item in self.items.values():
            self.assertFalse({"en", "pt"} & set(item))

    def test_delivered_in_names_a_version_and_commit(self):
        delivered = [i["delivered_in"] for i in self.items.values() if i["delivered_in"]]
        self.assertEqual(53, len(delivered))
        for d in delivered:
            self.assertRegex(d, r"^(v\d+\.\d+\.\d+ [0-9a-f]{7}|pre-existing)")


if __name__ == "__main__":
    unittest.main()
