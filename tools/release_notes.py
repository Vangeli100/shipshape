"""Print the CHANGELOG.md section for a version. Fails if it is missing or doesn't match Rules.VERSION.
Run: python3 tools/release_notes.py v0.9.0
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
version = sys.argv[1].removeprefix("v")
code = re.search(r'Rules\.VERSION = "([^"]+)"', (ROOT / "src" / "Rules.luau").read_text()).group(1)
if code != version:
    sys.exit(f"the tag says {version} but Rules.VERSION is {code}")
m = re.search(rf"^## {re.escape(version)}\b[^\n]*\n(.*?)(?=^## |\Z)", (ROOT / "CHANGELOG.md").read_text(), re.S | re.M)
if not m or not m.group(1).strip():
    sys.exit(f"CHANGELOG.md has nothing for {version}")
print(m.group(1).strip())
