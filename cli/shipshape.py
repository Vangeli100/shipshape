#!/usr/bin/env python3
"""Shipshape on the command line: checks a Rojo project (or any folder of .luau/.lua files).

It runs src/Rules.luau, the same file the Studio plugin uses, so there is no second copy of any rule here.
Needs Python 3.9+ and the `luau` program (https://github.com/luau-lang/luau/releases) on PATH.

    python3 cli/shipshape.py [paths...] [--format text|json|sarif] [--output FILE] [--fail-on high|medium|low|never]

Exit codes: 0 nothing at or above --fail-on, 1 something was found, 2 the check could not run.
"""
import argparse
import fnmatch
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

RULES = pathlib.Path(__file__).resolve().parent.parent / "src" / "Rules.luau"
SITE = "https://vangeli100.github.io/shipshape/"
ORDER = {"high": 0, "medium": 1, "low": 2}
CONFIG_NAME = "shipshape.json"
CONFIG_KEYS = {"failOn", "minSeverity", "disable", "ignore"}
# Wally installs other people's code here. Folders are skipped by name, so this is said out loud in the output.
PACKAGE_DIRS = {"Packages", "ServerPackages", "DevPackages"}
SKIP_DIRS = {".git", "node_modules"}

RUNNER = r"""
local ESC = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
local function str(s) return '"' .. tostring(s):gsub('[%c"\\]', function(c) return ESC[c] or string.format("\\u%04x", c:byte()) end) .. '"' end
local function list(items, fn) local o = {} for _, v in items do table.insert(o, fn(v)) end return "[" .. table.concat(o, ",") .. "]" end
local function obj(pairsList) local o = {} for _, p in pairsList do table.insert(o, str(p[1]) .. ":" .. p[2]) end return "{" .. table.concat(o, ",") .. "}" end
local disabled = {}
for _, id in DISABLED do
	if not Rules.RULE_BY_ID[id] then error("SHIPSHAPE_UNKNOWN_RULE " .. id, 0) end
	disabled[id] = true
end
local r = Rules.scan(scripts, { disabled = disabled })
print("SHIPSHAPE_JSON" .. obj({
	{ "version", str(Rules.VERSION) }, { "score", tostring(r.score) }, { "scanned", tostring(r.scanned) }, { "ignored", tostring(r.ignored) },
	{ "findings", list(r.findings, function(f) return obj({ { "rule", str(f.rule) }, { "severity", str(f.severity) }, { "path", str(f.path) },
		{ "line", tostring(f.line or 1) }, { "title", str(f.title) }, { "fix", str(f.fix) } }) end) },
	{ "skipped", list(r.skipped, function(s) return obj({ { "path", str(s.path) }, { "reason", str(s.reason) } }) end) },
	{ "rules", list(Rules.RULES, function(x) return obj({ { "id", str(x.id) }, { "name", str(x.name) }, { "group", str(x.group) }, { "good", str(x.good) } }) end) },
}))
"""


class Problem(Exception):
    """Something the person can fix. Printed without a traceback, exit code 2."""


def load_config(path):
    if path is None:
        path = pathlib.Path(CONFIG_NAME)
        if not path.exists():
            return {}
    try:
        cfg = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
    except OSError as e:
        raise Problem(f"can't read {path}: {e.strerror}")
    except json.JSONDecodeError as e:
        raise Problem(f"{path} isn't valid JSON: {e}")
    if not isinstance(cfg, dict):
        raise Problem(f"{path} must be a JSON object")
    unknown = set(cfg) - CONFIG_KEYS
    if unknown:
        raise Problem(f"{path} has unknown settings: {', '.join(sorted(unknown))} (use {', '.join(sorted(CONFIG_KEYS))})")
    for key in ("disable", "ignore"):
        if key in cfg and not (isinstance(cfg[key], list) and all(isinstance(x, str) for x in cfg[key])):
            raise Problem(f"{path}: {key} must be a list of strings")
    if cfg.get("failOn", "high") not in (*ORDER, "never"):
        raise Problem(f"{path}: failOn must be high, medium, low or never")
    if cfg.get("minSeverity", "low") not in ORDER:
        raise Problem(f"{path}: minSeverity must be high, medium or low")
    return cfg


def rel(p):
    try:
        return p.resolve().relative_to(pathlib.Path.cwd().resolve()).as_posix()
    except ValueError:
        return p.resolve().as_posix()


def kind_of(p):
    """Rojo's file names: x.server.luau is a Script, x.client.luau is a LocalScript, anything else a ModuleScript."""
    stem = p.name.rsplit(".", 1)[0]
    return "server" if stem.endswith(".server") else "client" if stem.endswith(".client") else "module"


def project_paths(project):
    """Every $path in a Rojo project file."""
    try:
        tree = json.loads(project.read_text(encoding="utf-8")).get("tree", {})
    except (OSError, json.JSONDecodeError, AttributeError) as e:
        raise Problem(f"can't read the Rojo project {project}: {e}")
    found = []

    def walk(node):
        if isinstance(node, dict):
            p = node.get("$path")
            p = p.get("optional") if isinstance(p, dict) else p
            if isinstance(p, str):
                found.append(project.parent / p)
            for key, child in node.items():
                if not key.startswith("$"):
                    walk(child)
    walk(tree)
    return [p for p in found if p.exists()]


def collect(paths, ignore, packages):
    files, skipped_packages, seen = [], 0, set()
    for raw in paths:
        p = pathlib.Path(raw)
        if not p.exists():
            raise Problem(f"{raw} doesn't exist")
        if p.is_file() and p.name.endswith(".project.json"):
            roots = project_paths(p)
        elif p.is_dir() and (p / "default.project.json").exists():
            roots = project_paths(p / "default.project.json") or [p]
        else:
            roots = [p]
        for root in roots:
            for dirpath, dirs, names in ([(str(root.parent), [], [root.name])] if root.is_file() else os.walk(root)):
                if not packages:
                    parts = PACKAGE_DIRS & set(pathlib.PurePosixPath(rel(pathlib.Path(dirpath))).parts)
                    if parts:
                        skipped_packages += sum(n.endswith((".luau", ".lua")) for n in names)
                        continue
                dirs[:] = sorted(d for d in dirs if d not in SKIP_DIRS)
                for n in sorted(names):
                    f = pathlib.Path(dirpath) / n
                    name = rel(f)
                    if not n.endswith((".luau", ".lua")) or name in seen or any(fnmatch.fnmatch(name, g) for g in ignore):
                        continue
                    seen.add(name)
                    files.append((name, kind_of(f), f.read_text(encoding="utf-8", errors="replace").replace("\r\n", "\n")))
    return files, skipped_packages


def quote(s):
    """A Luau long string that holds `s` exactly (the first newline after the bracket is dropped by Luau)."""
    level = 1 + max((len(m) for m in re.findall(r"[\]\[](=*)", s)), default=0)
    eq = "=" * level
    return f"[{eq}[\n{s}]{eq}]"


def scan(files, disable):
    luau = shutil.which("luau")
    if not luau:
        raise Problem("the `luau` program isn't on PATH. Get it from https://github.com/luau-lang/luau/releases")
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        shutil.copy(RULES, tmp / "Rules.luau")
        body = ['local Rules = require("./Rules")', "local scripts = {}",
                "local function add(p, k, s) table.insert(scripts, { path = p, kind = k, source = s }) end"]
        body += [f"add({quote(p)}, {quote(k)}, {quote(s)})" for p, k, s in files]
        body += ["local DISABLED = {" + ", ".join(quote(d) for d in disable) + "}", RUNNER]
        (tmp / "run.luau").write_text("\n".join(body), encoding="utf-8")
        out = subprocess.run([luau, "run.luau"], cwd=tmp, capture_output=True, text=True, encoding="utf-8")
    line = next((l for l in out.stdout.splitlines() if l.startswith("SHIPSHAPE_JSON")), None)
    if out.returncode != 0 or line is None:
        bad = re.search(r"SHIPSHAPE_UNKNOWN_RULE (.*)", out.stderr + out.stdout)
        if bad:
            raise Problem(f"there is no rule called {bad.group(1)!r}")
        raise Problem("the check crashed:\n" + (out.stderr or out.stdout)[:2000])
    return json.loads(line[len("SHIPSHAPE_JSON"):])


def as_text(r):
    lines = []
    for f in r["findings"]:
        lines += [f"{f['path']}:{f['line']}  {f['severity']}  {f['rule']}  {f['title']}", f"    {f['fix']}"]
    if lines:
        lines.append("")
    n = len(r["findings"])
    lines.append(f"Score {r['score']}/100, {n} issue{'' if n == 1 else 's'} in {r['scanned']} script{'' if r['scanned'] == 1 else 's'}.")
    if r["packagesSkipped"]:
        lines.append(f"Not checked: {r['packagesSkipped']} files in Wally package folders (add --packages to check them).")
    lines.append("Results may not always be accurate. Treat each issue as a hint and check it yourself.")
    return "\n".join(lines) + "\n"


def as_sarif(r):
    from urllib.parse import quote as url
    level = {"high": "error", "medium": "warning", "low": "note"}
    index = {x["id"]: i for i, x in enumerate(r["rules"])}
    return json.dumps({
        "$schema": "https://json.schemastore.org/sarif-2.1.0.json", "version": "2.1.0",
        "runs": [{
            "tool": {"driver": {"name": "Shipshape", "version": r["version"], "informationUri": SITE, "rules": [{
                "id": x["id"], "name": x["name"], "shortDescription": {"text": x["name"]}, "helpUri": SITE + "#checks",
                "help": {"text": "Safer code:\n" + x["good"], "markdown": "Safer code:\n```lua\n" + x["good"] + "\n```"},
            } for x in r["rules"]]}},
            "results": [{
                "ruleId": f["rule"], "ruleIndex": index[f["rule"]], "level": level[f["severity"]],
                "message": {"text": f["title"] + ". " + f["fix"]},
                "locations": [{"physicalLocation": {"artifactLocation": {"uri": url(f["path"])}, "region": {"startLine": f["line"]}}}],
            } for f in r["findings"]],
        }],
    }, indent=2) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(prog="shipshape", description="Check a Roblox project for exploitable remotes, broken purchases and unsafe saves.")
    ap.add_argument("paths", nargs="*", default=["."], help="folders, files or Rojo project files (default: this folder)")
    ap.add_argument("--format", choices=["text", "json", "sarif"], default="text")
    ap.add_argument("--output", help="write the results to this file instead of the screen")
    ap.add_argument("--fail-on", choices=["high", "medium", "low", "never"], help="exit with 1 at this severity or worse (default: high)")
    ap.add_argument("--min-severity", choices=["high", "medium", "low"], help="leave out anything milder (the score still counts it)")
    ap.add_argument("--disable", action="append", default=[], metavar="RULE", help="turn a rule off, e.g. --disable P1 (can repeat)")
    ap.add_argument("--ignore", action="append", default=[], metavar="GLOB", help="skip files, e.g. --ignore 'tests/*' (can repeat)")
    ap.add_argument("--config", help=f"config file (default: {CONFIG_NAME} in this folder, if there is one)")
    ap.add_argument("--packages", action="store_true", help="also check Wally package folders")
    a = ap.parse_args(argv)
    try:
        cfg = load_config(a.config)
        files, packages = collect(a.paths, cfg.get("ignore", []) + a.ignore, a.packages)
        if not files:
            raise Problem("no .luau or .lua files found, so nothing was checked")
        r = scan(files, sorted(set(cfg.get("disable", []) + a.disable)))
        r["packagesSkipped"] = packages
        worst = ORDER[a.min_severity or cfg.get("minSeverity", "low")]
        fail_on = a.fail_on or cfg.get("failOn", "high")
        failed = fail_on != "never" and any(ORDER[f["severity"]] <= ORDER[fail_on] for f in r["findings"])
        r["findings"] = [f for f in r["findings"] if ORDER[f["severity"]] <= worst]
        if a.format == "sarif":
            out = as_sarif(r)
        elif a.format == "json":
            out = json.dumps({k: v for k, v in r.items() if k != "rules"}, indent=2) + "\n"
        else:
            out = as_text(r)
        if a.output:
            pathlib.Path(a.output).write_text(out, encoding="utf-8")
        else:
            sys.stdout.write(out)
        return 1 if failed else 0
    except Problem as e:
        print(f"shipshape: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
