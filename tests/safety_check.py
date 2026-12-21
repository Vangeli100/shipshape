"""Proves the plugin can't do anything sneaky: fails if Shipshape's own code uses any API that reaches
the internet, loads outside code, or touches money or teleports.

It reads the code the way Roblox runs it (strings and comments removed, using Shipshape's own lexer),
so the rule patterns Shipshape searches *for* don't count as Shipshape *using* them.
"""
import pathlib, re, subprocess, sys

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


# Example text is part of the published plugin too. Both times Roblox removed the plugin, an example had
# a real line of backdoor code in it, so describe that kind of code in words instead.
EXAMPLES = r"require\s*\(\s*\d+\s*\)|loadstring\s*\([^)%]*\)\s*\("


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
        src = f.read_text()
        for m in re.finditer(EXAMPLES, src):
            print(f"FAIL {f.name}:{src.count(chr(10), 0, m.start()) + 1} has real backdoor code in its text: {m.group(0)}")
            ok = False
        for pattern, why in FORBIDDEN.items():
            for m in re.finditer(pattern, code):
                line = code.count("\n", 0, m.start()) + 1
                print(f"FAIL {f.name}:{line} uses {m.group(0)} ({why})")
                ok = False
    print("safety OK: no web requests, outside code, purchases or teleports" if ok else "safety FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
