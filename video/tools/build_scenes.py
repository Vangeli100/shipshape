"""Writes every scene in compositions/ from one shared layout, so text and panels line up the same way in all of them.

Grid (1920x1080):
  text column   x 160..980, centered top to bottom
  panel column  a 554x830 plugin capture at 1:1 pixels, x 1110..1664, y 125..955 (sharp, never resized)
Motion: fades and straight up/down moves only. Zooms happen inside the panel's frame, which never moves.
Run: python3 tools/build_scenes.py
"""
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "compositions"

BASE = """
    #root { position: absolute; inset: 0; font-family: Inter, sans-serif; color: #F3F6F7; }
    #root .col { position: absolute; left: 160px; top: 0; width: 820px; height: 1080px; display: flex; flex-direction: column; justify-content: center; }
    #root .col.wide { width: 1600px; }
    #root .h { font-size: 84px; font-weight: 800; letter-spacing: -0.02em; line-height: 1.06; }
    #root .h.big { font-size: 104px; }
    #root .sub { font-size: 36px; line-height: 1.45; color: #AFC2CC; margin-top: 28px; max-width: 760px; }
    #root .sub b { color: #F3F6F7; font-weight: 600; }
    #root .sub code, #root .h code { font-family: "JetBrains Mono", monospace; font-size: 0.9em; color: #F3F6F7; }
    #root .kick { font-size: 32px; font-weight: 700; color: #E84D27; margin-bottom: 22px; }
    #root .panel { position: absolute; left: 1110px; top: 125px; width: 554px; height: 830px; border-radius: 16px; overflow: hidden; box-shadow: 0 40px 90px rgba(0,0,0,.45); background: #1B1C1F; }
    #root .panel img { position: absolute; left: 0; top: 0; width: 554px; height: 830px; display: block; }
"""

# Shared JS helpers: text in/out are fades with a short straight rise.
HELPERS = """
    const tl = gsap.timeline({ paused: true });
    const inText = (sel, at, stagger = 0.12) => tl.fromTo(sel, { opacity: 0, y: 24 }, { opacity: 1, y: 0, duration: 0.6, ease: "expo.out", stagger, immediateRender: false }, at);
    const outText = (sel, at) => tl.to(sel, { opacity: 0, y: -12, duration: 0.3, ease: "power2.in" }, at);
    const inPanel = (sel, at) => tl.fromTo(sel, { opacity: 0, y: 40 }, { opacity: 1, y: 0, duration: 0.8, ease: "expo.out" }, at);
    const outPanel = (sel, at) => tl.to(sel, { opacity: 0, y: 20, duration: 0.35, ease: "power2.in" }, at);
    const zoom = (sel, origin, scale, at, duration = 0.9) => { tl.set(sel, { transformOrigin: origin }, at); tl.to(sel, { scale, duration, ease: "power3.inOut" }, at); };
"""

CHECK_SVG = '<svg viewBox="0 0 18 18"><path d="M4.5 9.5l3 3L13.5 6" fill="none" stroke="#fff" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/></svg>'

def scene(cid, dur, css, body, js):
    html = f"""<template>
  <style>{BASE}{css}
  </style>
  <div id="root" data-composition-id="{cid}" data-width="1920" data-height="1080">
{body}
  </div>
  <script>{HELPERS}{js}
    window.__timelines["{cid}"] = tl;
  </script>
</template>
"""
    (OUT / f"{cid}.html").write_text(html)

def clip(id_, start, dur, cls, inner, extra=""):
    return f'    <div id="{id_}" class="{cls} clip" data-start="{start}" data-duration="{dur}"{extra}>{inner}</div>'

# 1 hook (7s)
scene("hook", 7, """
    #hook-c { color: #E84D27; font-size: 52px; font-weight: 700; margin-top: 34px; }
""", "\n".join([
    clip("hook-a", 0, 3.2, "col wide", '<div class="h big">Your game works in Studio.</div>'),
    clip("hook-b", 3.2, 3.8, "col wide", '<div class="h big">Then real players join.</div><div id="hook-c">Exploiters. Lost purchases. Lost saves.</div>'),
]), """
    outText("#hook-a .h", 2.85);
    inText("#hook-b .h", 3.3);
    inText("#hook-c", 4.1);
    outText(["#hook-b .h", "#hook-c"], 6.55);
""")

# 2 intro (5s): the name, centered
scene("intro", 5, """
    #intro-lock { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }
    #intro-mark { width: 132px; height: 132px; }
    #intro-name { font-size: 120px; font-weight: 800; letter-spacing: -0.03em; margin-top: 28px; }
    #intro-line { font-size: 40px; color: #AFC2CC; margin-top: 14px; }
""", clip("intro-lock", 0, 5, "", '<img id="intro-mark" src="assets/mark.svg" alt="Shipshape"><div id="intro-name">Shipshape</div><div id="intro-line">A free Roblox Studio plugin that checks your scripts before players do.</div>'),
"""
    inText(["#intro-mark", "#intro-name", "#intro-line"], 0.15, 0.15);
    outText(["#intro-mark", "#intro-name", "#intro-line"], 4.6);
""")

# 3 install (13s): three steps, text left, one visual right, both centered on the same line
scene("install", 13, """
    #root .vis { position: absolute; left: 1110px; top: 0; width: 600px; height: 1080px; display: flex; align-items: center; justify-content: center; }
    #ins-file { width: 520px; height: 140px; border-radius: 22px; background: #F3F6F7; color: #13232F; display: flex; align-items: center; gap: 28px; padding: 0 34px; font-size: 40px; font-weight: 700; box-shadow: 0 30px 60px rgba(0,0,0,.35); }
    #ins-file img { width: 76px; height: 76px; }
    #ins-file small { display: block; font-size: 28px; font-weight: 400; color: #586973; }
    #ins-folder { width: 520px; height: 320px; position: relative; }
    #ins-folder .tab { position: absolute; left: 0; top: 0; width: 200px; height: 50px; border-radius: 18px 18px 0 0; background: #2C5A79; }
    #ins-folder .body { position: absolute; left: 0; top: 34px; right: 0; bottom: 0; border-radius: 0 22px 22px 22px; background: #23506D; display: flex; align-items: flex-end; padding: 30px 36px; font-size: 40px; font-weight: 700; }
    #ins-mini { position: absolute; left: 150px; top: 120px; width: 300px; height: 84px; border-radius: 16px; background: #F3F6F7; color: #13232F; display: flex; align-items: center; gap: 16px; padding: 0 20px; font-size: 26px; font-weight: 700; }
    #ins-mini img { width: 44px; height: 44px; }
    #ins-bar { width: 600px; border-radius: 22px; background: #232428; padding: 28px 32px 34px; box-shadow: 0 30px 60px rgba(0,0,0,.35); }
    #ins-bar .tabs { display: flex; gap: 34px; font-size: 28px; color: #9A9EA6; font-weight: 700; }
    #ins-bar .tabs b { color: #E3E5E8; border-bottom: 4px solid #3B6CF6; padding-bottom: 8px; }
    #ins-btn { margin-top: 34px; width: 200px; height: 120px; border-radius: 14px; background: #2E3035; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 10px; font-size: 28px; font-weight: 700; color: #E3E5E8; }
    #ins-btn img { width: 54px; height: 54px; }
""", "\n".join([
    clip("ins-t1", 0, 4.3, "col", '<div class="kick">Step 1 of 3</div><div class="h">Download Shipshape.</div><div class="sub">Free. One file, about 110 KB. The source is public.</div>'),
    clip("ins-t2", 4.3, 4.3, "col", '<div class="kick">Step 2 of 3</div><div class="h">Put it in your Plugins folder.</div><div class="sub">In Studio: Plugins tab, then Plugins Folder.</div>'),
    clip("ins-t3", 8.6, 4.4, "col", '<div class="kick">Step 3 of 3</div><div class="h">Restart Studio and press Shipshape.</div><div class="sub">It only checks when you ask it to.</div>'),
    clip("ins-v1", 0, 4.3, "vis", '<div id="ins-file"><img src="assets/mark.svg" alt=""><div>Shipshape.rbxmx<small>about 110 KB</small></div></div>'),
    clip("ins-v2", 4.3, 4.3, "vis", '<div id="ins-folder"><div class="tab"></div><div class="body">Plugins</div><div id="ins-mini"><img src="assets/mark.svg" alt="">Shipshape.rbxmx</div></div>'),
    clip("ins-v3", 8.6, 4.4, "vis", '<div id="ins-bar"><div class="tabs"><span>Home</span><span>Model</span><b>Plugins</b><span>Test</span></div><div id="ins-btn"><img src="assets/mark.svg" alt="">Shipshape</div></div>'),
]), """
    for (const [t, v, a, b] of [["#ins-t1", "#ins-v1", 0.2, 3.95], ["#ins-t2", "#ins-v2", 4.4, 8.25], ["#ins-t3", "#ins-v3", 8.7, 12.6]]) {
      inText(`${t} > *`, a);
      inPanel(`${v} > *`, a + 0.15);
      outText(`${t} > *`, b);
      outPanel(`${v} > *`, b);
    }
    tl.fromTo("#ins-mini", { opacity: 0, y: -140 }, { opacity: 1, y: 0, duration: 0.7, ease: "power3.out" }, 5.4);
    tl.to("#ins-folder .body", { backgroundColor: "#2F6C93", duration: 0.3, ease: "power2.out" }, 6.0);
    tl.to("#ins-btn", { backgroundColor: "#3B6CF6", duration: 0.15, ease: "power2.out" }, 10.6);
""")

# 4 check (10s)
scene("check", 10, """
    #chk-num { font-size: 240px; font-weight: 800; color: #E84D27; letter-spacing: -0.04em; line-height: 1; }
    #chk-num small { font-size: 64px; color: #AFC2CC; letter-spacing: 0; font-weight: 600; }
""", "\n".join([
    clip("chk-panel", 0, 10, "panel", '<img src="assets/ui-issues.jpg" alt="Shipshape showing 10 issues in a sample game">'),
    clip("chk-t1", 0, 4.2, "col", '<div class="h">One click checks every script.</div><div class="sub">Server scripts, LocalScripts and modules. Nothing runs and nothing is uploaded.</div>'),
    clip("chk-t2", 4.2, 5.8, "col", '<div id="chk-num"><span id="chk-count">100</span><small> / 100</small></div><div class="h">Not safe to launch yet.</div><div class="sub">A real check of the sample game: 10 issues, 4 of them serious.</div>'),
]), """
    inPanel("#chk-panel", 0.1);
    inText("#chk-t1 > *", 0.4);
    outText("#chk-t1 > *", 3.9);
    inText("#chk-num", 4.3);
    const c = { v: 100 };
    tl.fromTo(c, { v: 100 }, { v: 12, duration: 1.6, ease: "power3.out", onUpdate: () => { document.querySelector("#chk-count").textContent = Math.round(c.v); } }, 4.4);
    inText(["#chk-t2 .h", "#chk-t2 .sub"], 5.6);
    outText("#chk-t2 > *", 9.65);
""")

# 5 where (8s): zoom on the first card, inside the panel frame
scene("where", 8, """
    #wh-img { transform-origin: 277px 437px; }
    #wh-box { position: absolute; left: 16px; top: 342px; width: 522px; height: 192px; border: 4px solid #F2B705; border-radius: 12px; opacity: 0; transform-origin: 261px 95px; }
""", "\n".join([
    clip("wh-panel", 0, 8, "panel", '<div id="wh-zoom" style="position:absolute;inset:0;transform-origin:0px 437px"><img src="assets/ui-issues.jpg" alt=""><div id="wh-box"></div></div>'),
    clip("wh-t", 0, 8, "col", '<div class="h">Every issue says where it is.</div><div class="sub"><b>PlayerData, line 6.</b> What goes wrong, why it matters, and safer code you can copy.</div>'),
]), """
    inText("#wh-t > *", 0.2);
    zoom("#wh-zoom", "0px 437px", 1.22, 0.5, 1.1);
    tl.to("#wh-box", { opacity: 1, duration: 0.3, ease: "power2.out" }, 1.6);
    zoom("#wh-zoom", "0px 437px", 1.0, 6.4, 0.9);
    tl.to("#wh-box", { opacity: 0, duration: 0.2 }, 6.3);
    outText("#wh-t > *", 7.6);
    outPanel("#wh-panel", 7.6);
""")

# 6 fix (10s)
scene("fix", 10, """
    #fx-btn { position: absolute; left: 31px; top: 758px; width: 74px; height: 42px; border-radius: 8px; background: #FFFFFF; opacity: 0; }
    #fx-score b { color: #1FB38A; }
""", "\n".join([
    clip("fx-panel", 0, 10, "panel", '<div id="fx-zoom" style="position:absolute;inset:0"><img id="fx-before" src="assets/ui-preview.jpg" alt="The two lines Fix all will change"><img id="fx-after" src="assets/ui-fixed.jpg" alt="After Fix all: score 12 to 16"><div id="fx-btn"></div></div>'),
    clip("fx-t1", 0, 5, "col", '<div class="h">You see every change first.</div><div class="sub">Old <code>wait()</code> becomes <code>task.wait()</code>. Nothing else in your scripts moves.</div>'),
    clip("fx-t2", 5, 5, "col", '<div class="h">Then one click.</div><div id="fx-score" class="sub">Score 12 to <b>16</b>. Undo it with Ctrl+Z, or Cmd+Z on a Mac.</div>'),
]), """
    tl.set("#fx-after", { opacity: 0 }, 0);
    inPanel("#fx-panel", 0.1);
    inText("#fx-t1 > *", 0.4);
    zoom("#fx-zoom", "0px 700px", 1.22, 1.0, 1.0);
    tl.fromTo("#fx-btn", { opacity: 0 }, { opacity: 0.35, duration: 0.08 }, 4.3);
    tl.to("#fx-btn", { opacity: 0, duration: 0.25 }, 4.4);
    outText("#fx-t1 > *", 4.65);
    tl.to("#fx-after", { opacity: 1, duration: 0.25, ease: "none" }, 4.7);
    zoom("#fx-zoom", "0px 780px", 1.22, 4.7, 0.01);
    inText("#fx-t2 > *", 5.1);
    zoom("#fx-zoom", "0px 780px", 1.0, 8.6, 0.9);
    outText("#fx-t2 > *", 9.6);
    outPanel("#fx-panel", 9.6);
""")

# 7 safe fixes (7s): a recreated code card showing what Fix it skips
ROWS = [
    ("wait(1)", "task.wait(1)", "Fixed", "#1A9676"),
    ("local dt = wait(1)", "uses the value wait() returns", "Left alone", "#7C8E97"),
    ("local function wait(n)", "your own wait, not Roblox's", "Left alone", "#7C8E97"),
]
rows_html = "".join(
    f'<div class="sf-row" id="sf-r{i}"><div class="sf-code">{a}</div><div class="sf-note"><span class="sf-chip" style="background:{c}">{t}</span>{n}</div></div>'
    for i, (a, n, t, c) in enumerate(ROWS))
scene("safefix", 7, """
    #sf-card { position: absolute; left: 1060px; top: 0; height: 1080px; width: 700px; display: flex; flex-direction: column; justify-content: center; gap: 18px; }
    #root .sf-row { background: #232428; border-radius: 14px; padding: 22px 26px; }
    #root .sf-code { font-family: "JetBrains Mono", monospace; font-size: 30px; color: #E3E5E8; }
    #root .sf-note { margin-top: 12px; font-size: 26px; color: #9A9EA6; display: flex; align-items: center; gap: 14px; }
    #root .sf-chip { color: #fff; font-weight: 700; font-size: 22px; padding: 4px 12px; border-radius: 999px; }
""", "\n".join([
    clip("sf-t", 0, 7, "col", '<div class="h">It won’t break your scripts.</div><div class="sub">Shipshape only rewrites a line when the result is exactly the same code. Anything it can’t change safely, it explains instead.</div>'),
    clip("sf-card", 0, 7, "", rows_html),
]), """
    inText("#sf-t > *", 0.2);
    tl.fromTo(["#sf-r0", "#sf-r1", "#sf-r2"], { opacity: 0, y: 40 }, { opacity: 1, y: 0, duration: 0.7, ease: "expo.out", stagger: 0.5, immediateRender: false }, 0.5);
    outText("#sf-t > *", 6.6);
    outPanel(["#sf-r0", "#sf-r1", "#sf-r2"], 6.6);
""")

# 8 tune (8s): settings
scene("tune", 8, "", "\n".join([
    clip("tu-panel", 0, 8, "panel", '<img src="assets/ui-settings.jpg" alt="Shipshape settings">'),
    clip("tu-t", 0, 8, "col", '<div class="h">Make it yours.</div><div class="sub">See your score over time. Zoom, Mac or Windows shortcuts, compact cards, and a check every time a place opens.</div>'),
]), """
    inPanel("#tu-panel", 0.1);
    inText("#tu-t > *", 0.4);
    outText("#tu-t > *", 7.6);
    outPanel("#tu-panel", 7.6);
""")

# 9 checks (6s)
scene("checks", 6, "", "\n".join([
    clip("ck-panel", 0, 6, "panel", '<img src="assets/ui-checks.jpg" alt="Shipshape checks tab">'),
    clip("ck-t", 0, 6, "col", '<div class="h">16 checks. Turn any of them off.</div><div class="sub">Exploits, purchases, saving, performance and animation. Right-click one to see risky and safer code.</div>'),
]), """
    inPanel("#ck-panel", 0.1);
    inText("#ck-t > *", 0.4);
    outText("#ck-t > *", 5.6);
    outPanel("#ck-panel", 5.6);
""")

# 10 safe (7s)
rows = "".join(f'<div class="sa-row"><i>{CHECK_SVG}</i>{t}</div>' for t in ["No web requests.", "No hidden code.", "Read every line yourself."])
scene("safe", 7, """
    #root .sa-row { font-size: 84px; font-weight: 800; letter-spacing: -0.02em; display: flex; align-items: center; gap: 36px; margin-top: 26px; }
    #root .sa-row i { width: 64px; height: 64px; border-radius: 50%; background: #1A9676; display: inline-flex; align-items: center; justify-content: center; flex: none; }
    #root .sa-row i svg { width: 38px; height: 38px; }
    #sa-title { font-size: 40px; font-weight: 700; color: #AFC2CC; margin-bottom: 10px; }
""", clip("sa", 0, 7, "col wide", f'<div id="sa-title">Is it safe to install?</div>{rows}<div class="sub">A test checks this on every change, and the source is public.</div>'),
"""
    inText("#sa > *", 0.2, 0.35);
    outText("#sa > *", 6.6);
""")

# 11 outro (6s)
scene("outro", 6, """
    #out-lock { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; text-align: center; }
    #out-mark { width: 140px; height: 140px; }
    #out-name { font-size: 120px; font-weight: 800; letter-spacing: -0.03em; margin-top: 26px; }
    #out-line { font-size: 40px; color: #AFC2CC; margin-top: 12px; }
    #out-cta { font-size: 36px; font-weight: 600; margin-top: 44px; }
""", clip("out-lock", 0, 6, "", '<img id="out-mark" src="assets/mark.svg" alt="Shipshape"><div id="out-name">Shipshape</div><div id="out-line">Check your Roblox game before players do.</div><div id="out-cta">Free beta. The download link is in the description.</div>'),
"""
    inText(["#out-mark", "#out-name", "#out-line", "#out-cta"], 0.15, 0.18);
""")

print("scenes written")
