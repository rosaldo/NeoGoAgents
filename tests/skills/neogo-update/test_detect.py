#!/usr/bin/env -S uvx python
"""detect finds new, updated, renamed and removed forks, reads the owner's FORK (its
rosaldo branch when it has one, else its default branch) and never writes to GitHub.

gh is a fake on a private PATH: it logs every call, answers GETs from a table of forks
and fails (exit 99) on anything that writes — a POST/PATCH/PUT/DELETE, a --method other
than GET, or `gh repo sync`. Like the real gh, a 404 prints the error body on stdout
and exits 1. No case needs the network or a real gh login.
"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[3] / "skills" / "neogo-update" / "scripts" / "detect"
OLD, NEW, MINE = "a" * 40, "b" * 40, "c" * 40


def fork(main, rosaldo=None, default="main"):
    return {"default": default, "branches": {default: main, **({"rosaldo": rosaldo} if rosaldo else {})}}


FORKS = {"rosaldo/alpha": fork(OLD), "rosaldo/beta": fork(NEW), "rosaldo/gamma": fork(NEW),
         "rosaldo/integ": fork(NEW), "rosaldo/planted": fork(NEW, default="master"), "rosaldo/mine": fork(OLD, MINE),
         "rosaldo/recorded": fork(NEW), "rosaldo/newname": fork(OLD), "o/planted": {"default": "master"},
         "rosaldo/pend": fork(OLD), "rosaldo/pendgated": fork(NEW), "rosaldo/pendchanged": fork(NEW),
         "rosaldo/pendnew": fork(OLD)}
# Repos under $GIT_REMOTES (bare git repos) answer from git; the others from the $GH_FORKS table.
FAKE_GH = r"""#!/usr/bin/env bash
printf '%s\n' "$*" >> "$GH_LOG"
case " $* " in
  *" -X POST "*|*" -X PATCH "*|*" -X PUT "*|*" -X DELETE "*|*" --method "[!G]*|*" repo sync "*|*" -f "*|*" -F "*)
    echo "WRITE $*" >> "$GH_LOG"; exit 99 ;;
esac
[[ "$1 $2" == "auth status" ]] && exit 0
notfound() { echo '{"message":"Not Found","status":"404"}'; exit 1; }
if [[ "$1" == api ]]; then
  for a in "$@"; do [[ "$a" == repos/* ]] && path="$a"; done
  rest="${path#repos/}"; owner="${rest%%/*}"; rest="${rest#*/}"; name="${rest%%/*}"; tail="${rest#"$name"}"; tail="${tail#/}"
  kind="${tail%%/*}"; arg="${tail#*/}"; repo="${GIT_REMOTES:-/nonexistent}/$owner/$name.git"
  # $GH_FAIL lists paths that fail as a transient error would (rate limit: 403, not 404)
  if [[ -n "${GH_FAIL:-}" ]] && grep -qxF "$path" "$GH_FAIL"; then
    echo '{"message":"API rate limit exceeded for user ID 1.","status":"403"}'; exit 1
  fi
  if [[ -d "$repo" ]]; then
    case "$kind" in
      "") git -C "$repo" symbolic-ref --short HEAD ;;
      branches) git -C "$repo" rev-parse --verify -q "refs/heads/$arg" || notfound ;;
      compare) base="${arg%%...*}" head="${arg#*...}"
               git -C "$repo" merge-base "$base" "$head" > /dev/null \
                 || { echo "{\"message\":\"No common ancestor between $base and $head.\",\"status\":\"404\"}"; exit 1; }
               echo "$(git -C "$repo" rev-list --count "$head..$base") $(git -C "$repo" rev-list --count "$base..$head")" ;;
      *) notfound ;;
    esac
    exit 0
  fi
  case "$kind" in
    "") out="$(jq -r --arg r "$owner/$name" '.[$r].default // (if ($r | startswith("rosaldo/")) then empty else "main" end)' "$GH_FORKS")" ;;
    branches) out="$(jq -r --arg r "$owner/$name" --arg b "$arg" '.[$r].branches[$b] // empty' "$GH_FORKS")" ;;
  esac
  [[ -n "${out:-}" ]] && { echo "$out"; exit 0; }
  notfound
fi
exit 1
"""


def git_fork(remotes, work, name, main_tags, rosaldo_at, rosaldo_extra=1, default="main", main_commits=None, fork_tags=()):
    """The upstream remotes/o/<name>.git: `main` with one commit per tag (None = untagged), tags included.
    Its fork remotes/rosaldo/<name>.git, like the forks-index leaves it: the same `main` (the mirror) and
    NO upstream tags, a rosaldo branch cut at commit index rosaldo_at (None = no rosaldo) plus
    rosaldo_extra own commits, and fork_tags, tags the owner made on rosaldo's tip."""
    w = work / name
    git = ["git", "-C", str(w), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false",
           "-c", "maintenance.auto=false"]
    subprocess.run(["git", "init", "-q", "-b", "main", str(w)], check=True)
    tags = main_tags if main_commits is None else [None] * main_commits
    for i, tag in enumerate(tags):
        subprocess.run(git + ["commit", "-q", "--allow-empty", "-m", f"m{i}"], check=True)
        if tag:
            subprocess.run(git + ["tag", tag], check=True)
        if i == rosaldo_at:
            subprocess.run(git + ["branch", "rosaldo"], check=True)
    if rosaldo_at is not None:
        subprocess.run(git + ["checkout", "-q", "rosaldo"], check=True)
        for i in range(rosaldo_extra):
            subprocess.run(git + ["commit", "-q", "--allow-empty", "-m", f"r{i}"], check=True)
    up = remotes / "o" / f"{name}.git"
    up.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(up)], check=True)
    subprocess.run(git + ["push", "-q", str(up), "main", "--tags"], check=True)
    bare = remotes / "rosaldo" / f"{name}.git"
    bare.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", str(bare)], check=True)
    subprocess.run(git + ["push", "-q", str(bare), "main", *(["rosaldo"] if rosaldo_at is not None else [])], check=True)
    for tag in fork_tags:
        subprocess.run(["git", "-C", str(bare), "tag", tag, "rosaldo"], check=True)
    subprocess.run(["git", "-C", str(bare), "symbolic-ref", "HEAD", f"refs/heads/{default}"], check=True)
    rev = lambda ref: subprocess.run(["git", "-C", str(bare), "rev-parse", ref], capture_output=True, text=True).stdout.strip()
    return {"main": rev("main"), "rosaldo": rev("rosaldo") if rosaldo_at is not None else None}


def entry(name, up):
    origin = f"[{up}](https://github.com/{up})" if up else "the original repository no longer exists"
    return (f"### [{name}](https://github.com/rosaldo/{name})\n\n- **What it does and how to use it with AI:** x\n"
            f"- **Forked from:** {origin}\n- **Details:** no README\n\n")


GATED = {"verdict": "CAUTION", "semantic_only": True, "tool": None, "date": "2026-12-05",
         "licence_class": "permissive: code, doc, reference", "guardrails": "doc only"}


def item(up, sha, decision="ADOPT", destination="EXPANSION", fork_sha=None, fork_branch=None, name=None,
         delivered_in="v1.0.0 abc1234", gate=None):
    return {"upstream": up, "fork": "rosaldo/" + (name or up.split("/")[1]), "upstream_sha": sha, "fork_sha": fork_sha,
            "fork_branch": fork_branch, "decision": decision, "destination": destination,
            "delivered_in": None if decision == "DO_NOT_INTEGRATE" else delivered_in, "gate": gate}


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
            ("alpha", "o/alpha"), ("beta", "o/beta"), ("gamma", "o/gamma"), ("integ", "o/integ"),
            ("planted", "o/planted"), ("mine", "o/mine"), ("recorded", "o/recorded"), ("delta", ""),
            ("newname", "o/oldname"), ("pend", "o/pend"), ("pendgated", "o/pendgated"), ("pendchanged", "o/pendchanged"),
            ("pendnew", "o/pendold")]))
        self.ledger = self.tmp / "forks.json"
        self.ledger.write_text(json.dumps({"schema": 2, "ports": {}, "items": {
            "alpha": item("o/alpha", OLD), "beta": item("o/beta", OLD),
            "gamma": item("o/gamma", OLD, "DO_NOT_INTEGRATE", "REFERENCE"),
            "integ": item("o/integ", OLD, "DO_NOT_INTEGRATE", "INTEGRATION"), "mine": item("o/mine", OLD),
            "recorded": item("o/recorded", OLD, fork_sha=NEW, fork_branch="main"),
            "delta": item("o/delta", OLD), "epsilon": item("o/epsilon", OLD, "DO_NOT_INTEGRATE", "REFERENCE"),
            "oldname": item("o/oldname", OLD),
            # decided, never delivered: unchanged and never gated · unchanged and gated · changed since its gate
            "pend": item("o/pend", OLD, delivered_in=None),
            "pendgated": item("o/pendgated", OLD, "MERGE", "SKILL", fork_sha=NEW, fork_branch="main", delivered_in=None, gate=GATED),
            "pendchanged": item("o/pendchanged", OLD, "COMPLEMENT", delivered_in=None, gate=GATED),
            "pendold": item("o/pendold", OLD, delivered_in=None, gate=GATED)}}))
        (self.tmp / "gh-forks.json").write_text(json.dumps(FORKS))
        self.log = self.tmp / "gh.log"
        self.env = {**os.environ, "PATH": f"{self.tmp / 'bin'}:{os.environ['PATH']}", "HOME": str(self.tmp / "home"),
                    "XDG_STATE_HOME": str(self.tmp / "state"), "GH_LOG": str(self.log), "GH_FORKS": str(self.tmp / "gh-forks.json"),
                    "GH_FAIL": str(self.tmp / "gh-fail"),
                    "GIT_REMOTES": str(self.tmp / "remotes"), "NEOGO_UPDATE_GIT_BASE": f"file://{self.tmp / 'remotes'}"}

    def run_detect(self, *extra, script=SCRIPT):
        return subprocess.run([str(script), "--forks-index", str(self.index), "--ledger", str(self.ledger), *extra],
                              capture_output=True, text=True, env=self.env)

    def candidates(self, *extra):
        run = self.run_detect(*extra)
        self.assertEqual(0, run.returncode, run.stderr)
        return {c["name"]: c for c in json.loads(run.stdout)["candidates"]}

    def test_classifies_new_updated_renamed_and_removed(self):
        c = self.candidates()
        self.assertEqual({"beta": "updated", "gamma": "updated", "integ": "updated", "planted": "new", "mine": "updated",
                          "delta": "removed", "epsilon": "removed", "newname": "renamed", "pend": "pending",
                          "pendgated": "pending", "pendchanged": "updated",
                          "pendnew": "renamed"}, {n: v["kind"] for n, v in c.items()})
        self.assertEqual((NEW, "master"), (c["planted"]["sha"], c["planted"]["branch"]))
        self.assertTrue(c["planted"]["needs_gate"])
        self.assertEqual((NEW, OLD, "upstream (schema 1)"), (c["beta"]["sha"], c["beta"]["previous_sha"], c["beta"]["previous_sha_of"]))
        self.assertEqual("oldname", c["newname"]["previous_name"])

    def test_the_rosaldo_branch_wins_over_the_default_branch(self):
        mine = self.candidates()["mine"]
        self.assertEqual((MINE, "rosaldo"), (mine["sha"], mine["branch"]))

    def test_a_recorded_fork_sha_is_the_baseline(self):
        # upstream_sha (OLD) differs from the fork, but fork_sha (NEW) was evaluated already
        self.assertNotIn("recorded", self.candidates())
        FORKS2 = {**FORKS, "rosaldo/recorded": fork(NEW, MINE)}  # same commit on main, new rosaldo branch
        (self.tmp / "gh-forks.json").write_text(json.dumps(FORKS2))
        shutil.rmtree(self.tmp / "state")
        rec = self.candidates()["recorded"]
        self.assertEqual(("rosaldo", MINE, NEW, "fork"), (rec["branch"], rec["sha"], rec["previous_sha"], rec["previous_sha_of"]))

    def test_routes_follow_the_ledger_decision(self):
        c = self.candidates()
        self.assertEqual({"beta": "reverify", "mine": "reverify", "gamma": "ledger", "integ": "ledger", "planted": "owner",
                          "delta": "owner", "epsilon": "ledger", "newname": "ledger", "pend": "pending",
                          "pendgated": "pending", "pendchanged": "pending",
                          "pendnew": "pending"}, {n: v["route"] for n, v in c.items()})
        self.assertEqual({"beta", "mine", "planted", "pend", "pendchanged"}, {n for n, v in c.items() if v["needs_gate"]})

    def test_decided_items_not_delivered_come_back_every_round(self):
        # canary: an ADOPT/COMPLEMENT/MERGE item with delivered_in null was listed only when its fork changed,
        # then closed as "Changed, no action"; unchanged it never came back (69 stuck in the real ledger, 2026-12-09)
        c = self.candidates()
        self.assertEqual(("pending", "pending", True), (c["pend"]["kind"], c["pend"]["route"], c["pend"]["needs_gate"]))
        # gated and unchanged: the recorded verdict is reused, no new gate
        self.assertEqual(("pending", False, "CAUTION"),
                         (c["pendgated"]["route"], c["pendgated"]["needs_gate"], c["pendgated"]["ledger"]["gate"]["verdict"]))
        # changed since its gate: still pending (never "reverify" ⇒ "Changed, no action"), gated again
        self.assertEqual(("updated", "pending", True, NEW, OLD), tuple(c["pendchanged"][k] for k in
                         ("kind", "route", "needs_gate", "sha", "previous_sha")))
        # a second run the same day (cache) lists them again, no --recheck needed
        self.assertTrue({"pend", "pendgated", "pendchanged"} <= set(self.candidates()))
        # once delivered, an unchanged item leaves the round
        ledger = json.loads(self.ledger.read_text())
        ledger["items"]["pend"]["delivered_in"] = "v1.1.0 def5678"
        self.ledger.write_text(json.dumps(ledger))
        self.assertNotIn("pend", self.candidates())

    def test_do_not_integrate_items_of_any_destination_skip_the_gate_unless_rechecked(self):
        # canary: an updated DO_NOT_INTEGRATE/INTEGRATION item used to be sent to the gate
        for name in ("gamma", "integ"):
            with self.subTest(name=name):
                self.assertFalse(self.candidates()[name]["needs_gate"])
                rechecked = self.candidates("--recheck", name)[name]
                self.assertEqual((True, "owner"), (rechecked["needs_gate"], rechecked["route"]))

    def test_a_renamed_pending_item_stays_pending_under_its_new_name(self):
        # canary: a pending item whose fork was renamed fell to route "ledger" ("Changed, no action")
        new = self.candidates()["pendnew"]
        self.assertEqual(("renamed", "pending", "pendold", False, "CAUTION"),
                         tuple(new[k] for k in ("kind", "route", "previous_name", "needs_gate", "previous_verdict")))
        self.assertNotIn("pendold", self.candidates())

    def test_keep_pending_records_the_gate_so_the_next_round_does_not_gate_again(self):
        # step 7: "keep pending" records gate, fork_sha and fork_branch; the item stays pending, unchanged, not gated
        self.assertTrue(self.candidates()["pendchanged"]["needs_gate"])
        ledger = json.loads(self.ledger.read_text())
        ledger["items"]["pendchanged"].update(fork_sha=NEW, fork_branch="main", gate={**GATED, "verdict": "APPROVE"})
        self.ledger.write_text(json.dumps(ledger))
        c = self.candidates()["pendchanged"]
        self.assertEqual(("pending", "pending", False, "APPROVE"),
                         tuple(c[k] for k in ("kind", "route", "needs_gate", "previous_verdict")))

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

    def test_the_fork_is_read_not_the_upstream(self):
        # the upstream is asked only for the name of its default branch (the mirror's name)
        self.candidates()
        paths = [c.split()[3] for c in self.log.read_text().splitlines() if c.startswith("api ")]
        self.assertTrue(paths)
        for path in paths:
            self.assertTrue(path.startswith("repos/rosaldo/") or path.count("/") == 2, path)

    def lag_case(self, name, **kw):
        heads = git_fork(self.tmp / "remotes", self.tmp / "work", name, **kw)
        with self.index.joinpath("README.md").open("a") as f:
            f.write(entry(name, f"o/{name}"))
        c = self.candidates("--only", name)[name]
        return c, heads

    def test_without_rosaldo_the_mirror_is_evaluated(self):
        c, heads = self.lag_case("plain", main_tags=["v1.0.0", None], rosaldo_at=None)
        self.assertEqual(("main", heads["main"], None), (c["branch"], c["sha"], c["rosaldo_check"]))

    def test_rosaldo_as_the_fork_default_is_evaluated(self):
        # the mirror is named after the UPSTREAM default branch, not the fork's (which is rosaldo here)
        c, heads = self.lag_case("mydefault", main_tags=["v1.0.0", "v1.1.0"], rosaldo_at=1, default="rosaldo")
        self.assertEqual(("rosaldo", heads["rosaldo"], "main"), (c["branch"], c["sha"], c["mirror_branch"]))
        self.assertEqual(("semver", False, 0, 0), tuple(c["rosaldo_check"][k] for k in ("criterion", "lagging", "missing_majors", "missing_minors")))

    def test_rosaldo_up_to_date_is_evaluated(self):
        tags = ["v1.0.0"] + [f"v1.{i}.0" for i in range(1, 11)]  # 10 feature releases behind: the limit, not over it
        c, heads = self.lag_case("uptodate", main_tags=tags, rosaldo_at=0)
        self.assertEqual(("rosaldo", heads["rosaldo"], None), (c["branch"], c["sha"], c["warning"]))
        self.assertEqual((10, False), (c["rosaldo_check"]["missing_minors"], c["rosaldo_check"]["lagging"]))

    def test_rosaldo_too_many_majors_behind_falls_back_to_the_mirror(self):
        c, heads = self.lag_case("majors", main_tags=["v1.0.0", "v2.0.0", "v3.0.0", "v4.0.0", "v5.0.0"], rosaldo_at=0)
        self.assertEqual(("main", heads["main"]), (c["branch"], c["sha"]))
        self.assertEqual(("semver", 4, True), (c["rosaldo_check"]["criterion"], c["rosaldo_check"]["missing_majors"], c["rosaldo_check"]["lagging"]))
        self.assertIn("4 majors", c["warning"])
        self.assertIn("your changes were not", c["warning"])

    def test_rosaldo_too_many_feature_releases_behind_falls_back_to_the_mirror(self):
        tags = ["v1.0.0"] + [f"v1.{i}.0" for i in range(1, 12)]
        c, heads = self.lag_case("minors", main_tags=tags, rosaldo_at=0)
        self.assertEqual(("main", 11, True), (c["branch"], c["rosaldo_check"]["missing_minors"], c["rosaldo_check"]["lagging"]))

    def test_semver_uses_the_upstream_tags_not_the_fork_tags(self):
        # canary: the lag was read from the FORK's tags, which the forks-index never syncs (agent-browser: 0
        # tags against 124 upstream) or which the owner made himself (ccxt: 5.0.3 against upstream 4.5.x)
        c, heads = self.lag_case("owntags", main_tags=["v1.0.0", "v2.0.0", "v3.0.0", "v4.0.0", "v5.0.0"], rosaldo_at=0,
                                 fork_tags=["v9.0.0"])
        self.assertEqual(("main", heads["main"]), (c["branch"], c["sha"]))
        self.assertEqual(("semver", 4, True), tuple(c["rosaldo_check"][k] for k in ("criterion", "missing_majors", "lagging")))
        self.assertIn("upstream", c["rosaldo_check"]["reason"])

    def test_an_orphan_rosaldo_branch_is_evaluated_as_is(self):
        # seen on the real rosaldo/ccxt: rosaldo shares no history with the mirror, so no lag can be measured
        heads = git_fork(self.tmp / "remotes", self.tmp / "work", "orphan", main_tags=["v1.0.0", "v9.0.0"], rosaldo_at=None)
        w = self.tmp / "work" / "orphan"
        git = ["git", "-C", str(w), "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "-c", "maintenance.auto=false"]
        subprocess.run(git + ["checkout", "-q", "--orphan", "rosaldo"], check=True)
        subprocess.run(git + ["commit", "-q", "--allow-empty", "-m", "own"], check=True)
        subprocess.run(git + ["push", "-q", str(self.tmp / "remotes" / "rosaldo" / "orphan.git"), "rosaldo"], check=True)
        with self.index.joinpath("README.md").open("a") as f:
            f.write(entry("orphan", "o/orphan"))
        c = self.candidates("--only", "orphan")["orphan"]
        self.assertEqual(("rosaldo", "none", False), (c["branch"], c["rosaldo_check"]["criterion"], c["rosaldo_check"]["lagging"]))
        self.assertIn("No common ancestor", c["rosaldo_check"]["reason"])

    def test_without_semver_tags_the_commit_count_decides(self):
        c, heads = self.lag_case("commits", main_tags=None, main_commits=202, rosaldo_at=0, rosaldo_extra=2)
        self.assertEqual(("main", heads["main"]), (c["branch"], c["sha"]))
        self.assertEqual(("commits", 201, 2, True), tuple(c["rosaldo_check"][k] for k in ("criterion", "behind_by", "ahead_by", "lagging")))
        self.assertIn("201 commits", c["warning"])
        ok, _ = self.lag_case("fewcommits", main_tags=["build-1", None, "nightly"], rosaldo_at=0)
        self.assertEqual(("rosaldo", "commits", 2, False),
                         (ok["branch"], ok["rosaldo_check"]["criterion"], ok["rosaldo_check"]["behind_by"], ok["rosaldo_check"]["lagging"]))

    def test_a_read_error_is_reported_and_not_cached(self):
        # canary: a rate-limited GET of the rosaldo branch read as "no rosaldo"; the mirror was evaluated
        # and that stayed in the day's cache
        fail = self.tmp / "gh-fail"
        fail.write_text("repos/rosaldo/mine/branches/rosaldo\n")
        run = self.run_detect()
        self.assertEqual(0, run.returncode, run.stderr)
        out = json.loads(run.stdout)
        self.assertNotIn("mine", {c["name"] for c in out["candidates"]})
        [ne] = [n for n in out["not_evaluated"] if n["name"] == "mine"]
        self.assertTrue(ne["retry"])
        self.assertIn("rate limit", ne["reason"])
        self.assertIn("rerun detect", run.stderr)
        self.assertNotIn("rosaldo/mine", json.loads((self.tmp / "state" / "neogo-update" / "seen.json").read_text())["forks"])
        fail.unlink()
        mine = self.candidates()["mine"]
        self.assertEqual((MINE, "rosaldo"), (mine["sha"], mine["branch"]))

    def test_a_failed_compare_is_an_error_not_an_orphan(self):
        # only a 404 (no common ancestor) means "no lag to measure"; a rate limit is retried, not cached
        (self.tmp / "gh-fail").write_text("repos/rosaldo/cmpfail/compare/main...rosaldo\n")
        c, _ = self.lag_case("cmpfail", main_tags=None, main_commits=3, rosaldo_at=0)
        self.assertEqual((None, None), (c["sha"], c["rosaldo_check"]))
        self.assertIn("rate limit", c["warning"])

    def test_a_fork_without_the_mirror_branch_is_reported(self):
        # canary: a fork with neither rosaldo nor the mirror branch got no gate, silently
        (self.tmp / "gh-forks.json").write_text(json.dumps({**FORKS, "rosaldo/nobranch": {"default": "main", "branches": {}}}))
        with self.index.joinpath("README.md").open("a") as f:
            f.write(entry("nobranch", "o/nobranch"))
        run = self.run_detect("--only", "nobranch")
        self.assertEqual(0, run.returncode, run.stderr)
        out = json.loads(run.stdout)
        c = out["candidates"][0]
        self.assertEqual(("new", None, False), (c["kind"], c["sha"], c["needs_gate"]))
        self.assertIn("neither a rosaldo branch nor a main branch", c["warning"])
        self.assertEqual([("nobranch", False)], [(n["name"], n["retry"]) for n in out["not_evaluated"]])

    def test_cache_avoids_a_second_round_of_calls(self):
        self.candidates()
        first = len(self.log.read_text().splitlines())
        self.candidates()
        self.assertEqual(first + 1, len(self.log.read_text().splitlines()))  # only `auth status` again

    def test_help_prints_only_the_header(self):
        # canary: --help used to print the `set -euo pipefail` line after the header
        run = subprocess.run([str(SCRIPT), "--help"], capture_output=True, text=True)
        self.assertEqual(0, run.returncode)
        self.assertIn("Usage: detect", run.stdout)
        self.assertNotIn("set -euo", run.stdout)
        self.assertTrue(run.stdout.rstrip().endswith("unreadable input"))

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
