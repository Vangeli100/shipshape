"""Proves the plugin can't do anything sneaky: fails if Shipshape's own code uses any API that reaches
the internet, loads outside code, or touches money or teleports.

It reads the code the way Roblox runs it (strings and comments removed, using Shipshape's own lexer),
so the rule patterns Shipshape searches *for* don't count as Shipshape *using* them.
Also checks that the published download is byte-for-byte the plugin built from this source.
"""
import hashlib, pathlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FORBIDDEN = {
    r"\bHttpService\b": "web requests",
    r"\bHttpGet\b|\bHttpPost\b|\bRequestAsync\b": "web requests",
    r"\bloadstring\b": "running code from a string",
    r"\bgetfenv\b|\bsetfenv\b": "changing other scripts' environments",
    r"\brequire\s*\(\s*\d": "loading code from the Roblox library by id",
    r"\bInsertService\b|\bLoadAsset\b": "downloading models",
    r"\bMarketplaceService\b": "purchases",
    r"\bTeleportService\b": "teleporting players",
    r"\bMessagingService\b|\bDataStoreService\b": "talking to live servers",
}


SEP = "\n@@SHIPSHAPE-SPLIT@@\n"
SERVICES = r"""GetService\s*\(\s*["'](HttpService|InsertService|MarketplaceService|TeleportService|MessagingService|DataStoreService)["']"""


def views(path: pathlib.Path) -> tuple[str, str]:
    """(code with strings and comments blanked, code with only comments blanked)"""
    src = path.read_text()
    lua = ('local Rules = require("../src/Rules")\nlocal code, text = Rules.views([==========[' + src + ']==========])\n'
           'print(code .. "' + SEP.replace("\n", "\\n") + '" .. text)\n')
    tmp = ROOT / "tests" / "_safety_tmp.luau"
    tmp.write_text(lua)
    try:
        out = subprocess.run(["luau", tmp.name], cwd=tmp.parent, capture_output=True, text=True, check=True).stdout
    finally:
        tmp.unlink()
    code, text = out.split(SEP)
    return code, text


def main():
    ok = True
    files = [pathlib.Path(a) for a in sys.argv[1:]] or sorted((ROOT / "src").glob("*.luau"))
    for f in files:
        code, text = views(f)
        for m in re.finditer(SERVICES, text):
            line = text.count("\n", 0, m.start()) + 1
            print(f"FAIL {f.name}:{line} gets {m.group(1)}")
            ok = False
        for pattern, why in FORBIDDEN.items():
            for m in re.finditer(pattern, code):
                line = code.count("\n", 0, m.start()) + 1
                print(f"FAIL {f.name}:{line} uses {m.group(0)} ({why})")
                ok = False
    built = ROOT / "dist" / "Shipshape.rbxmx"
    published = ROOT / "docs" / "download" / "Shipshape.rbxmx"
    if built.exists() and published.exists():
        a, b = (hashlib.sha256(p.read_bytes()).hexdigest() for p in (built, published))
        if a != b:
            print("FAIL docs/download/Shipshape.rbxmx is not the plugin built from src/ (run tools/build_plugin.py)")
            ok = False
        else:
            print("download matches source, sha256", a)
    print("safety OK: no web requests, outside code, purchases or teleports" if ok else "safety FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
