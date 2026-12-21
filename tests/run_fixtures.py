"""Run Shipshape's rules over tests/fixtures/{sample,fixed}: the games shown in the website demo.

The website's demo data must match what the real rules report, so this test fails if they drift apart.
"""
import pathlib, subprocess, sys, collections

HERE = pathlib.Path(__file__).resolve().parent
EXPECT_SAMPLE = collections.Counter({"D2": 2, "M1": 1, "S2": 1, "D1": 1, "D3": 1, "S1": 1, "S5": 1, "P1": 1})


def scan(folder: str):
    scripts = []
    for f in sorted((HERE / "fixtures" / folder).glob("*.luau")):
        kind = "client" if ".client." in f.name else "module" if ".module." in f.name else "server"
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


def site_screenshot():
    """The score and issue count in the website's screenshot (data-score and data-issues on the image)."""
    import re
    html = (HERE.parent / "docs" / "index.html").read_text()
    m = re.search(r'data-score="(\d+)" data-issues="(\d+)"', html)
    return int(m.group(1)), int(m.group(2))


def site_severities():
    """Checks on the website whose colour doesn't match a severity the rules really use."""
    import re
    rules = (HERE.parent / "src" / "Rules.luau").read_text()
    real = collections.defaultdict(set)
    for m in re.finditer(r'"([A-Z]\d)",\s*"(high|medium|low)"', rules):
        real[m[1]].add(m[2])
    html = (HERE.parent / "docs" / "index.html").read_text()
    shown = re.findall(r'--c:var\(--(\w+)\)"><b>([A-Z]\d)', html)
    return len(shown), [f"{rule} is {sev} on the website, {sorted(real[rule])} in the rules" for sev, rule in shown if sev not in real[rule]]


def main():
    ok = True
    count, wrong = site_severities()
    if count != 18 or wrong:
        print(f"FAIL website checks list ({count} checks):", *wrong, sep="\n   "); ok = False
    score, findings = scan("compare")
    if (score, [(f[0], f[2]) for f in findings]) != (79, [("S2", "Gift"), ("S1", "Shop")]):
        print("FAIL compare: the website says score 79 with S2 in Gift and S1 in Shop, got", score, findings); ok = False
    score, findings = scan("sample")
    if site_screenshot() != (score, len(findings)):
        print("FAIL the website screenshot shows", site_screenshot(), "but the real scan gives", (score, len(findings)))
        print("   take a new screenshot of tests/fixtures/sample in Studio, then update data-score and data-issues")
        ok = False
    else:
        print(f"website screenshot matches the real scan (score {score}, {len(findings)} issues)")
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
