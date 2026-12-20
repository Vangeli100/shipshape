from __future__ import annotations
"""Build Shipshape.rbxmx (a Roblox model file Studio loads as a local plugin) from src/.

Usage: python3 tools/build_plugin.py [--install] [--pro]
  --install  also copy it into ~/Documents/Roblox/Plugins (backs up any existing copy first)
  --pro      build Shipshape Pro instead: adds the private modules from ../shipshape-pro/src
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


PRO_SRC = ROOT.parent / "shipshape-pro" / "src"
PRO_DIST = ROOT.parent / "shipshape-pro" / "dist" / "ShipshapePro.rbxmx"


def build(pro: bool = False) -> pathlib.Path:
    main = (ROOT / "src" / "Main.server.luau").read_text()
    rules = (ROOT / "src" / "Rules.luau").read_text()
    children = item("Script", "RBX1", "Main", main) + item("ModuleScript", "RBX2", "Rules", rules)
    if pro:
        for i, f in enumerate(sorted(PRO_SRC.glob("*.luau"))):
            children += item("ModuleScript", f"RBXP{i}", f.stem, f.read_text())
    tree = item("Folder", "RBX0", "ShipshapePro" if pro else "Shipshape", None, children)
    xml = ('<roblox xmlns:xmime="http://www.w3.org/2005/05/xmlmime" '
           'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" '
           'xsi:noNamespaceSchemaLocation="http://www.roblox.com/roblox.xsd" version="4">'
           + tree + "</roblox>\n")
    out = PRO_DIST if pro else DIST
    out.parent.mkdir(exist_ok=True)
    out.write_text(xml)
    return out


if __name__ == "__main__":
    pro = "--pro" in sys.argv
    out = build(pro)
    print("built", out, out.stat().st_size, "bytes")
    if "--install" in sys.argv:
        dest = pathlib.Path.home() / "Documents" / "Roblox" / "Plugins" / out.name
        if dest.exists():
            backup = dest.with_name(f"{out.stem}.backup-{time.strftime('%Y%m%d-%H%M%S')}.rbxmx.bak")
            shutil.copy2(dest, backup)
            print("backed up old plugin to", backup.name)
        shutil.copy2(out, dest)
        print("installed", dest)
