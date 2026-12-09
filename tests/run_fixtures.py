"""Run Shipshape's rules over tests/fixtures/{sample,fixed}: the games shown in the website demo.

The website's demo data must match what the real rules report, so this test fails if they drift apart.
"""
import pathlib, subprocess, sys, collections

HERE = pathlib.Path(__file__).resolve().parent
EXPECT_SAMPLE = collections.Counter({"D2": 2, "M1": 1, "S2": 1, "D1": 1, "D3": 1, "S1": 1, "S5": 1, "P1": 1})


def scan(folder: str):
    scripts = []
    for f in sorted((HERE / "fixtures" / folder).glob("*.luau")):
        kind = "client" if ".client." in f.name else "server"
        scripts.append(f'{{ path = "{f.name.split(".")[0]}", kind = "{kind}", source = [==========[{f.read_text()}]==========] }}')
    lua = ('local Rules = require("../src/Rules")\nlocal r = Rules.scan({' + ",\n".join(scripts) + '})\n'
           'print("SCORE", r.score)\nfor _, f in r.findings do print("F", f.rule, f.severity, f.path, f.line or "-", f.title) end\n')
    tmp = HERE / "_fixtures_tmp.luau"
    tmp.write_text(lua)
    try:
        out = subprocess.run(["luau", tmp.name], cwd=HERE, capture_output=True, text=True, check=True).stdout
    finally:
        tmp.unlink()
    score = int(next(l.split("\t")[1] for l in out.splitlines() if l.startswith("SCORE")))
    findings = [l.split("\t")[1:] for l in out.splitlines() if l.startswith("F\t")]
    return score, findings


def site_demo():
    """(rule, script, line) for each card in the website's demo, plus its SCORE constants."""
    import re
    html = (HERE.parent / "docs" / "index.html").read_text()
    block = re.search(r"const FINDINGS = \[(.*?)\];", html, re.S).group(1)
    cards = []
    for m in re.finditer(r'rule: "(\w+)".*?where: "([^"]+)"', block):
        rule, where = m.groups()
        script, _, line = where.partition("line")
        cards.append((rule, script.strip(), line.strip() or "-"))
    score = int(re.search(r"const SCORE = (\d+)", html).group(1))
    return cards, score


def main():
    ok = True
    score, findings = scan("sample")
    cards, site_score = site_demo()
    real = sorted((f[0], f[2], f[3]) for f in findings)
    if sorted(cards) != real or site_score != score:
        print("FAIL website demo doesn't match the real scan of tests/fixtures/sample")
        print("   site:", sorted(cards), "score", site_score)
        print("   real:", real, "score", score)
        ok = False
    else:
        print(f"website demo matches the real scan ({len(cards)} cards, score {score})")
    got = collections.Counter(f[0] for f in findings)
    print(f"sample: score {score}, {len(findings)} findings")
    for f in findings:
        print("   ", *f)
    if score != 14 or got != EXPECT_SAMPLE:
        print("FAIL sample: expected score 14 and", dict(EXPECT_SAMPLE)); ok = False
    score, findings = scan("fixed")
    print(f"fixed: score {score}, {len(findings)} findings")
    for f in findings:
        print("   ", *f)
    if score != 100 or findings:
        print("FAIL fixed: expected score 100 with no findings"); ok = False
    print("fixtures OK" if ok else "fixtures FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
