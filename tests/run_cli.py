"""Tests for cli/shipshape.py. Run: python3 tests/run_cli.py"""
import json
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
CLI = ROOT / "cli" / "shipshape.py"
BAD = "R.OnServerEvent:Connect(function(player, amount)\n\tplayer.leaderstats.Coins.Value += amount\nend)\n"


class Cli(unittest.TestCase):
    def setUp(self):
        self._t = tempfile.TemporaryDirectory()
        self.dir = pathlib.Path(self._t.name)
        self.addCleanup(self._t.cleanup)

    def put(self, name, text):
        p = self.dir / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text, encoding="utf-8")

    def run_cli(self, *args, cwd=None):
        return subprocess.run([sys.executable, str(CLI), *args], cwd=cwd or self.dir, capture_output=True, text=True, encoding="utf-8")

    def found(self, *args):
        return json.loads(self.run_cli("--format", "json", *args).stdout)

    def test_same_result_as_the_sample_game(self):
        r = json.loads(self.run_cli("--format", "json", "tests/fixtures/sample", cwd=ROOT).stdout)
        self.assertEqual((r["score"], len(r["findings"])), (14, 9))
        ok = self.run_cli("--fail-on", "low", "tests/fixtures/fixed", cwd=ROOT)
        self.assertEqual(ok.returncode, 0, ok.stdout)

    def test_exit_codes(self):
        self.put("a.server.luau", BAD)
        self.assertEqual(self.run_cli().returncode, 1)
        self.assertEqual(self.run_cli("--fail-on", "never").returncode, 0)
        self.put("a.server.luau", "wait(1)\n")
        self.assertEqual(self.run_cli().returncode, 0)
        self.assertEqual(self.run_cli("--fail-on", "low").returncode, 1)

    def test_cannot_run_is_never_a_pass(self):
        self.assertEqual(self.run_cli().returncode, 2)
        self.assertEqual(self.run_cli("missing").returncode, 2)
        self.put("a.luau", "return 1")
        self.assertEqual(self.run_cli("--disable", "NOPE").returncode, 2)
        self.put("shipshape.json", '{"failon": "low"}')
        self.assertEqual(self.run_cli().returncode, 2)

    def test_config(self):
        self.put("src/a.server.luau", BAD)
        self.put("old/b.server.luau", BAD)
        self.put("shipshape.json", '{"ignore": ["old/*"], "disable": ["S1"], "failOn": "never"}')
        self.assertEqual({(f["path"], f["rule"]) for f in self.found()["findings"]}, {("src/a.server.luau", "S2")})
        self.assertEqual(self.run_cli().returncode, 0)

    def test_min_severity_never_hides_a_failure(self):
        self.put("a.server.luau", "wait(1)\n")
        out = self.run_cli("--min-severity", "high", "--fail-on", "low")
        self.assertEqual(out.returncode, 1)
        self.assertNotIn("P1", out.stdout)

    def test_ignore_comments(self):
        self.put("a.server.luau", "wait(1) -- shipshape: ignore P1\n")
        self.assertEqual(self.found()["findings"], [])

    def test_rojo_project_and_packages(self):
        self.put("default.project.json", '{"name": "g", "tree": {"$className": "DataModel", "ServerScriptService": {"Game": {"$path": "src"}}, "P": {"$path": "Packages"}}}')
        self.put("src/a.server.luau", BAD)
        self.put("notes/b.server.luau", BAD)
        self.put("Packages/_Index/x.luau", "wait(1)")
        r = self.found()
        self.assertEqual({f["path"] for f in r["findings"]}, {"src/a.server.luau"})
        self.assertEqual(r["packagesSkipped"], 1)
        self.assertEqual(self.found("--packages")["scanned"], 2)

    def test_script_text_cannot_break_out(self):
        tricky = 'local s = [==[ ]=] ]==]\nlocal t = "]=]]===] \\" é"\nwait(1)\n-- ]====]\nerror("boom")]'
        self.put("a [x]=] é.server.luau", tricky)
        r = self.found()
        self.assertEqual([(f["rule"], f["line"]) for f in r["findings"]], [("P1", 3)])

    def test_sarif(self):
        self.put("my file.server.luau", BAD)
        self.assertEqual(self.run_cli("--format", "sarif", "--output", "o.sarif").returncode, 1)
        s = json.loads((self.dir / "o.sarif").read_text())
        run = s["runs"][0]
        self.assertEqual(s["version"], "2.1.0")
        for res in run["results"]:
            self.assertEqual(run["tool"]["driver"]["rules"][res["ruleIndex"]]["id"], res["ruleId"])
            loc = res["locations"][0]["physicalLocation"]
            self.assertEqual(loc["artifactLocation"]["uri"], "my%20file.server.luau")
            self.assertGreaterEqual(loc["region"]["startLine"], 1)
        self.assertIn("error", {res["level"] for res in run["results"]})


if __name__ == "__main__":
    unittest.main()
