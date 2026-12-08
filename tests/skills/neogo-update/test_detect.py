#!/usr/bin/env -S uvx python
"""detect finds new, updated, renamed and removed forks and never writes to GitHub.

gh is a fake on a private PATH: it logs every call, answers GETs from a table and
fails (exit 99) on anything that writes — a POST/PATCH/PUT/DELETE, a --method other
than GET, or `gh repo sync`. No case needs the network or a real gh login.
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[3] / "skills" / "neogo-update" / "scripts" / "detect"
OLD, NEW = "a" * 40, "b" * 40
SHAS = {"o/alpha": OLD, "o/beta": NEW, "o/gamma": NEW, "o/planted": NEW, "o/oldname": OLD}
FAKE_GH = r"""#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case " $* " in
  *" -X POST "*|*" -X PATCH "*|*" -X PUT "*|*" -X DELETE "*|*" --method "[!G]*|*" repo sync "*|*" -f "*|*" -F "*)
    echo "WRITE $*" >> "$GH_LOG"; exit 99 ;;
esac
[[ "$1 $2" == "auth status" ]] && exit 0
if [[ "$1" == api ]]; then
  for a in "$@"; do case "$a" in repos/*/commits/HEAD) up="${a#repos/}"; up="${up%/commits/HEAD}" ;; esac; done
  sha="$(jq -r --arg u "${up:-}" '.[$u] // empty' "$GH_SHAS")"
  [[ -n "$sha" ]] && { echo "$sha"; exit 0; }
  echo '{"message":"Not Found"}'; exit 1
fi
exit 1
"""


def entry(name, up):
    origin = f"[{up}](https://github.com/{up})" if up else "the original repository no longer exists"
    return (f"### [{name}](https://github.com/rosaldo/{name})\n\n- **What it does and how to use it with AI:** x\n"
            f"- **Forked from:** {origin}\n- **Details:** no README\n\n")


def item(up, sha, decision="ADOTAR", destination="EXPANSAO"):
    return {"upstream": up, "fork": "rosaldo/" + up.split("/")[1], "upstream_sha": sha, "decision": decision,
            "destination": destination}


class DetectTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(dir=os.environ.get("TMPDIR") or "/var/tmp"))
        self.addCleanup(shutil.rmtree, self.tmp)
        (self.tmp / "bin").mkdir()
        gh = self.tmp / "bin" / "gh"
        gh.write_text(FAKE_GH)
        gh.chmod(0o755)
        self.index = self.tmp / "forks-index"
        self.index.mkdir()
        (self.index / "VERSION").write_text(subprocess.run(["date", "-u", "+%Y%m%d-%H%M%S"], capture_output=True, text=True).stdout)
        (self.index / "README.md").write_text("# forks-index\n\n## A\n\n" + "".join(entry(*e) for e in [
            ("alpha", "o/alpha"), ("beta", "o/beta"), ("gamma", "o/gamma"), ("planted", "o/planted"),
            ("delta", ""), ("newname", "o/oldname")]))
        self.ledger = self.tmp / "forks.json"
        self.ledger.write_text(json.dumps({"schema": 1, "ports": {}, "items": {
            "alpha": item("o/alpha", OLD), "beta": item("o/beta", OLD),
            "gamma": item("o/gamma", OLD, "NAO_INTEGRAR", "REFERENCIA"), "delta": item("o/delta", OLD),
            "epsilon": item("o/epsilon", OLD), "oldname": item("o/oldname", OLD)}}))
        (self.tmp / "shas.json").write_text(json.dumps(SHAS))
        self.log = self.tmp / "gh.log"
        self.env = {**os.environ, "PATH": f"{self.tmp / 'bin'}:{os.environ['PATH']}", "HOME": str(self.tmp / "home"),
                    "XDG_STATE_HOME": str(self.tmp / "state"), "GH_LOG": str(self.log), "GH_SHAS": str(self.tmp / "shas.json")}

    def run_detect(self, *extra, script=SCRIPT):
        return subprocess.run([str(script), "--forks-index", str(self.index), "--ledger", str(self.ledger), *extra],
                              capture_output=True, text=True, env=self.env)

    def candidates(self, *extra):
        run = self.run_detect(*extra)
        self.assertEqual(0, run.returncode, run.stderr)
        return {c["name"]: c for c in json.loads(run.stdout)["candidates"]}

    def test_classifies_new_updated_renamed_and_removed(self):
        c = self.candidates()
        self.assertEqual({"beta": "updated", "gamma": "updated", "planted": "new", "delta": "removed",
                          "epsilon": "removed", "newname": "renamed"}, {n: v["kind"] for n, v in c.items()})
        self.assertEqual(NEW, c["planted"]["sha"])
        self.assertTrue(c["planted"]["needs_gate"])
        self.assertEqual((NEW, OLD), (c["beta"]["sha"], c["beta"]["previous_sha"]))
        self.assertTrue(c["beta"]["needs_gate"])
        self.assertEqual("oldname", c["newname"]["previous_name"])

    def test_reference_items_skip_the_gate_unless_rechecked(self):
        self.assertFalse(self.candidates()["gamma"]["needs_gate"])
        self.assertTrue(self.candidates("--recheck", "gamma")["gamma"]["needs_gate"])

    def test_only_limits_the_round(self):
        self.assertEqual({"planted"}, set(self.candidates("--only", "planted,alpha")))

    def test_github_is_only_read(self):
        self.candidates()
        calls = self.log.read_text().splitlines()
        self.assertTrue(calls)
        for call in calls:
            self.assertTrue(call == "auth status" or call.startswith("api -X GET repos/"), call)

    def test_a_write_would_be_caught(self):
        # canary: the same script with one write call injected must fail and leave WRITE in the log
        bad = self.tmp / "detect-with-write"
        bad.write_text(SCRIPT.read_text().replace("set -euo pipefail\n", "set -euo pipefail\ngh api -X POST repos/o/alpha/forks\n", 1))
        bad.chmod(0o755)
        self.assertNotEqual(0, self.run_detect(script=bad).returncode)
        self.assertIn("WRITE", self.log.read_text())

    def test_forks_and_the_protected_branch_are_never_targets(self):
        self.candidates()
        text = self.log.read_text()
        self.assertNotIn("repos/rosaldo/", text)
        self.assertNotIn("rosaldo", text)

    def test_cache_avoids_a_second_round_of_calls(self):
        self.candidates()
        first = len(self.log.read_text().splitlines())
        self.candidates()
        self.assertEqual(first + 1, len(self.log.read_text().splitlines()))  # only `auth status` again

    def test_old_forks_index_is_flagged_stale(self):
        (self.index / "VERSION").write_text("20200101-000000\n")
        run = self.run_detect()
        self.assertTrue(json.loads(run.stdout)["forks_index"]["stale"])

    def test_fails_fast_with_the_fix(self):
        run = self.run_detect("--max-age-days", "x")
        self.assertEqual(2, run.returncode)
        self.ledger.write_text("{}")
        run = self.run_detect()
        self.assertEqual(4, run.returncode)
        self.assertIn("--ledger", run.stderr)


if __name__ == "__main__":
    unittest.main()
