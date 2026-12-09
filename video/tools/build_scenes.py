"""Writes every scene in compositions/ from one shared layout (light, product-film style).

Look: light gray ground, near-black type, lots of space. Headlines are centered at the top of the frame;
the plugin rises from the bottom edge underneath them, shown at its real pixel size so it stays sharp.
Motion: text only fades (no sliding, so it never shimmers). Panels fade up once and then hold still;
zooms happen inside the panel's frame, anchored to its left edge.
Run: python3 tools/build_scenes.py
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "compositions"
INK, SUB, RED, GREEN = "#1D1D1F", "#6E6E73", "#D2382B", "#1A8F6E"

BASE = f"""
    #root {{ position: absolute; inset: 0; font-family: Inter, sans-serif; color: {INK}; }}
    #root .top {{ position: absolute; left: 0; right: 0; top: 96px; text-align: center; }}
    #root .mid {{ position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }}
    #root .h {{ font-size: 76px; font-weight: 700; letter-spacing: -0.03em; line-height: 1.08; }}
    #root .h.xl {{ font-size: 120px; letter-spacing: -0.04em; }}
    #root .sub {{ font-size: 34px; line-height: 1.4; color: {SUB}; margin-top: 18px; font-weight: 500; }}
    #root .panel {{ position: absolute; left: 683px; top: 360px; width: 554px; height: 830px; border-radius: 18px; overflow: hidden;
      box-shadow: 0 30px 80px rgba(0,0,0,.18), 0 2px 8px rgba(0,0,0,.08); background: #1B1C1F; }}
    #root .panel img {{ position: absolute; left: 0; top: 0; width: 554px; height: 830px; display: block; }}
    #root .zoomer {{ position: absolute; inset: 0; }}
"""

HELPERS = """
    const tl = gsap.timeline({ paused: true });
    const fadeIn = (sel, at, stagger = 0.18, duration = 0.7) => tl.fromTo(sel, { opacity: 0 }, { opacity: 1, duration, ease: "power1.inOut", stagger, immediateRender: false }, at);
    const fadeOut = (sel, at, duration = 0.45) => tl.to(sel, { opacity: 0, duration, ease: "power1.inOut" }, at);
    const rise = (sel, at) => tl.fromTo(sel, { opacity: 0, y: 120 }, { opacity: 1, y: 0, duration: 1.1, ease: "power3.out" }, at);
    const zoom = (sel, origin, scale, at, duration = 1.0) => { tl.set(sel, { transformOrigin: origin }, at); tl.to(sel, { scale, duration, ease: "power2.inOut" }, at); };
"""

def scene(cid, css, body, js):
    (OUT / f"{cid}.html").write_text(f"""<template>
  <style>{BASE}{css}
  </style>
  <div id="root" data-composition-id="{cid}" data-width="1920" data-height="1080">
{body}
  </div>
  <script>{HELPERS}{js}
    window.__timelines["{cid}"] = tl;
  </script>
</template>
""")

def clip(id_, start, dur, cls, inner):
    return f'    <div id="{id_}" class="{cls} clip" data-start="{start}" data-duration="{dur}">{inner}</div>'

for old in OUT.glob("*.html"):
    old.unlink()

# 1 open (5s): the name, nothing else
scene("open", """
    #op-mark { width: 150px; height: 150px; }
    #op-name { margin-top: 34px; }
""", clip("op", 0, 5, "mid", '<img id="op-mark" src="assets/mark.svg" alt="Shipshape"><div id="op-name" class="h xl">Shipshape</div><div id="op-line" class="sub">A safety check for your Roblox Studio scripts.</div>'),
"""
    tl.fromTo("#op-mark", { opacity: 0, scale: 0.92 }, { opacity: 1, scale: 1, duration: 1.0, ease: "power2.out" }, 0.2);
    fadeIn("#op-name", 0.8, 0, 0.8);
    fadeIn("#op-line", 1.6, 0, 0.8);
    fadeOut("#op", 4.5);
""")

# 2 problem (5s)
scene("problem", f"""
    #pr-list {{ color: {RED}; }}
""", clip("pr", 0, 5, "mid", '<div class="h">Some bugs only show up</div><div class="h">when real players join.</div><div id="pr-list" class="sub">Exploits. Lost purchases. Lost saves.</div>'),
"""
    fadeIn("#pr .h", 0.15, 0.35);
    fadeIn("#pr-list", 1.4, 0, 0.8);
    fadeOut("#pr", 4.5);
""")

# 3 check (8s): issues panel rises, headline above
scene("check", "", "\n".join([
    clip("ck-t1", 0, 4, "top", '<div class="h">One click checks every script.</div><div class="sub">16 checks for exploits, purchases, saving, performance and animation.</div>'),
    clip("ck-t2", 4, 4, "top", '<div class="h">10 issues. Sorted by how serious.</div><div class="sub">Nothing runs, and nothing leaves your computer.</div>'),
    clip("ck-p", 0, 8, "panel", '<img src="assets/ui-issues.jpg" alt="Shipshape showing 10 issues in a sample game">'),
]), """
    fadeIn("#ck-t1 > *", 0.2);
    rise("#ck-p", 0.5);
    fadeOut("#ck-t1", 3.6, 0.4);
    fadeIn("#ck-t2 > *", 4.05);
    fadeOut(["#ck-t2", "#ck-p"], 7.55);
""")

# 4 score (5s)
scene("score", f"""
    #sc-num {{ font-size: 220px; font-weight: 700; letter-spacing: -0.05em; color: {RED}; line-height: 1; font-variant-numeric: tabular-nums; }}
    #sc-num small {{ font-size: 64px; color: {SUB}; letter-spacing: -0.01em; font-weight: 600; }}
""", clip("sc", 0, 5, "mid", '<div id="sc-num"><span id="sc-count">100</span><small> / 100</small></div><div class="h" style="margin-top:24px">A score for how ready you are.</div><div class="sub">This sample game isn’t safe to launch yet.</div>'),
"""
    fadeIn("#sc-num", 0.1, 0, 0.5);
    const c = { v: 100 };
    tl.fromTo(c, { v: 100 }, { v: 12, duration: 1.5, ease: "power2.out", onUpdate: () => { document.querySelector("#sc-count").textContent = Math.round(c.v); } }, 0.2);
    fadeIn(["#sc .h", "#sc .sub"], 1.6, 0.25);
    fadeOut("#sc", 4.5);
""")

# 5 where (6s): zoom into the first card
scene("where", """
    #wh-box { position: absolute; left: 16px; top: 342px; width: 522px; height: 192px; border: 4px solid #F2B705; border-radius: 12px; opacity: 0; }
""", "\n".join([
    clip("wh-t", 0, 6, "top", '<div class="h">It shows exactly where.</div><div class="sub">The script, the line, what goes wrong, and safer code to copy.</div>'),
    clip("wh-p", 0, 6, "panel", '<div id="wh-z" class="zoomer"><img src="assets/ui-issues.jpg" alt=""><div id="wh-box"></div></div>'),
]), """
    fadeIn("#wh-t > *", 0.2);
    rise("#wh-p", 0.3);
    zoom("#wh-z", "0px 340px", 1.25, 1.3, 1.1);
    fadeIn("#wh-box", 2.2, 0, 0.4);
    fadeOut(["#wh-t", "#wh-p"], 5.55);
""")

# 6 fix (8s): preview sheet, then the result
scene("fix", "", "\n".join([
    clip("fx-t1", 0, 4, "top", '<div class="h">See every change first.</div><div class="sub">Old wait() becomes task.wait(). Nothing else in your scripts moves.</div>'),
    clip("fx-t2", 4, 4, "top", '<div class="h">Then fix it in one click.</div><div class="sub">Score 12 to 16. Undo with Ctrl+Z or Cmd+Z.</div>'),
    clip("fx-p", 0, 8, "panel", '<div id="fx-z" class="zoomer"><img src="assets/ui-preview.jpg" alt="The lines Fix all will change"><img id="fx-after" style="opacity:0" src="assets/ui-fixed.jpg" alt="After Fix all"></div>'),
]), """
    fadeIn("#fx-t1 > *", 0.2);
    rise("#fx-p", 0.3);
    fadeOut("#fx-t1", 3.6, 0.4);
    fadeIn("#fx-after", 3.9, 0, 0.5);
    fadeIn("#fx-t2 > *", 4.05);
    fadeOut(["#fx-t2", "#fx-p"], 7.55);
""")

# 7 safe fixes (5s)
ROWS = [("wait(1)", "Fixed: becomes task.wait(1)", GREEN), ("local dt = wait(1)", "Left alone: it uses what wait() returns", SUB),
        ("local function wait(n)", "Left alone: it’s your own wait", SUB)]
rows = "".join(f'<div class="sf-row"><code>{a}</code><span style="color:{c}">{n}</span></div>' for a, n, c in ROWS)
scene("safefix", """
    #sf-rows { margin-top: 56px; display: flex; flex-direction: column; gap: 16px; width: 1100px; }
    #root .sf-row { display: flex; justify-content: space-between; align-items: center; background: #FFFFFF; border-radius: 18px; padding: 26px 34px;
      box-shadow: 0 1px 3px rgba(0,0,0,.06), 0 10px 30px rgba(0,0,0,.05); font-size: 30px; font-weight: 600; }
    #root .sf-row code { font-family: "JetBrains Mono", monospace; font-weight: 600; color: #1D1D1F; }
""", clip("sf", 0, 5, "mid", f'<div class="h">If a fix isn’t safe, it won’t make it.</div><div id="sf-rows">{rows}</div>'),
"""
    fadeIn("#sf .h", 0.15, 0, 0.7);
    fadeIn("#sf .sf-row", 0.7, 0.3);
    fadeOut("#sf", 4.5);
""")

# 8 yours (5s): settings
scene("yours", "", "\n".join([
    clip("yo-t", 0, 5, "top", '<div class="h">Made to fit how you work.</div><div class="sub">Score history, zoom, Mac or Windows shortcuts, and any check turned off.</div>'),
    clip("yo-p", 0, 5, "panel", '<img src="assets/ui-settings.jpg" alt="Shipshape settings">'),
]), """
    fadeIn("#yo-t > *", 0.2);
    rise("#yo-p", 0.3);
    tl.to("#yo-p img", { y: -180, duration: 2.6, ease: "power1.inOut" }, 1.6);
    fadeOut(["#yo-t", "#yo-p"], 4.55);
""")

# 9 trust (4s)
scene("trust", "", clip("tr", 0, 4, "mid", '<div class="h">No web requests. Nothing uploaded.</div><div class="h">Every line is open source.</div><div class="sub">A test checks this on every change.</div>'),
"""
    fadeIn("#tr > *", 0.15, 0.3);
    fadeOut("#tr", 3.55);
""")

# 10 end (5s)
scene("end", """
    #en-mark { width: 120px; height: 120px; }
    #en-name { margin-top: 28px; }
    #en-url { font-size: 34px; font-weight: 600; margin-top: 40px; color: #1D1D1F; }
""", clip("en", 0, 5, "mid", '<img id="en-mark" src="assets/mark.svg" alt="Shipshape"><div id="en-name" class="h xl">Shipshape</div><div class="sub">Free for Roblox Studio.</div><div id="en-url">vangeli100.github.io/shipshape</div>'),
"""
    fadeIn("#en > *", 0.2, 0.25, 0.8);
""")
print("scenes written")
