from __future__ import annotations
"""Build Shipshape.rbxmx (a Roblox model file Studio loads as a local plugin) from src/.

Usage: python3 tools/build_plugin.py [--install]
  --install  also copy it into ~/Documents/Roblox/Plugins (backs up any existing copy first)
"""
import pathlib, shutil, sys, time
from xml.sax.saxutils import escape

ROOT = pathlib.Path(__file__).resolve().parent.parent
DIST = ROOT / "dist" / "Shipshape.rbxmx"


def cdata(text: str) -> str:
    return "<![CDATA[" + text.replace("]]>", "]]]]><![CDATA[>") + "]]>"


def item(cls: str, ref: str, name: str, source: str | None = None, children: str = "") -> str:
    props = f'<string name="Name">{escape(name)}</string>'
    if source is not None:
        props += f'<ProtectedString name="Source">{cdata(source)}</ProtectedString>'
    if cls == "Script":
        props += '<bool name="Disabled">false</bool>'
    return f'<Item class="{cls}" referent="{ref}"><Properties>{props}</Properties>{children}</Item>'


def build() -> pathlib.Path:
    main = (ROOT / "src" / "Main.server.luau").read_text()
    rules = (ROOT / "src" / "Rules.luau").read_text()
    tree = item("Folder", "RBX0", "Shipshape", None,
                item("Script", "RBX1", "Main", main) + item("ModuleScript", "RBX2", "Rules", rules))
    xml = ('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
           'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
           'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
           + tree + "</roblox>\n")
    DIST.parent.mkdir(exist_ok=True)
    DIST.write_text(xml)
    return DIST


if __name__ == "__main__":
    out = build()
    print("built", out.relative_to(ROOT), out.stat().st_size, "bytes")
    if "--install" in sys.argv:
        dest = pathlib.Path.home() / "Documents" / "Roblox" / "Plugins" / "Shipshape.rbxmx"
        if dest.exists():
            backup = dest.with_name(f"Shipshape.backup-{time.strftime('%Y%m%d-%H%M%S')}.rbxmx.bak")
            shutil.copy2(dest, backup)
            print("backed up old plugin to", backup.name)
        shutil.copy2(out, dest)
        print("installed", dest)
