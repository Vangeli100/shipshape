"""Draw the Shipshape mark (a Plimsoll load line) as PNG icons with Pillow. No AI, no paid tools.

Mark: hull-white ring with a bar through its centre, the orange bar extending past the ring,
on a deep-water rounded square. Outputs brand/icon-{512,256,64,32,16}.png and brand/mark.svg.
"""
import pathlib
from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "brand"
WATER, HULL, ORANGE, RED = (15, 42, 61), (243, 246, 247), (232, 77, 39), (184, 52, 42)


def draw(size: int, small: bool = False) -> Image.Image:
    s = 8  # supersample for smooth edges
    S = size * s
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    r = int(S * 0.22)
    u = S / 100  # draw in a 100-unit grid
    WL = 54  # the waterline, through the centre of the mark
    d.rounded_rectangle([0, 0, S - 1, S - 1], radius=r, fill=RED)
    top = Image.new("L", (S, S), 0)
    ImageDraw.Draw(top).rounded_rectangle([0, 0, S - 1, S - 1], radius=r, fill=255)
    ImageDraw.Draw(top).rectangle([0, int(WL * u), S, S], fill=0)
    im.paste(Image.new("RGBA", (S, S), WATER + (255,)), (0, 0), top)
    cx, cy, R = 50, WL, (27 if small else 25)
    w = 8 if small else 6.5
    d.ellipse([int((cx - R) * u), int((cy - R) * u), int((cx + R) * u), int((cy + R) * u)], outline=HULL, width=int(w * u))
    bar = 8 if small else 6.5
    ext = 9 if small else 11
    d.rectangle([int((cx - R - ext) * u), int((cy - bar / 2) * u), int((cx + R + ext) * u), int((cy + bar / 2) * u)], fill=HULL)
    return im.resize((size, size), Image.LANCZOS)


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    for n in (512, 256, 64):
        draw(n).save(OUT / f"icon-{n}.png")
    for n in (32, 16):
        draw(n, small=True).save(OUT / f"icon-{n}.png")
    (OUT / "mark.svg").write_text(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" role="img" aria-label="Shipshape">'
        '<defs><clipPath id="c"><rect width="100" height="100" rx="22"/></clipPath></defs>'
        '<g clip-path="url(#c)"><rect width="100" height="100" fill="#B8342A"/><rect width="100" height="54" fill="#0F2A3D"/></g>'
        '<circle cx="50" cy="54" r="21.75" fill="none" stroke="#F3F6F7" stroke-width="6.5"/>'
        '<rect x="14" y="50.75" width="72" height="6.5" fill="#F3F6F7"/>'
        '</svg>\n')
    print("icons written to", OUT.relative_to(ROOT))
