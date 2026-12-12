"""Renders the launcher icon as PNGs (legacy launchers, previews).

The same geometry is drawn as vectors in android/app/src/main/res/drawable/
ic_launcher_*.xml (Android 8+). Coordinates are dp on the 108 dp adaptive-icon
canvas; a launcher shows the middle 72 dp.

    python tool/render_icon.py            # writes mipmap-*/ic_launcher.png
    python tool/render_icon.py preview.png 512
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw

BG_TOP, BG_BOTTOM = (0x2A, 0x2E, 0x37), (0x0F, 0x10, 0x13)
RING_TOP, RING_BOTTOM = (0x3B, 0x40, 0x4A), (0x22, 0x25, 0x2B)
CHEVRON = (0xE6, 0xE8, 0xEC)
OK_IN, OK_OUT = (0x86, 0xF7, 0xC6), (0x2C, 0xC4, 0x84)
GLOW = (0x3D, 0xDC, 0x97)
C, RING_R, OK_R, GLOW_R, ARM, STROKE, DIST = 54, 25, 8.5, 15, 3.6, 2.4, 16


def chevrons():
    d, a = DIST, ARM
    return [
        [(C - a, C - d + a), (C, C - d), (C + a, C - d + a)],
        [(C + d - a, C - a), (C + d, C), (C + d - a, C + a)],
        [(C - a, C + d - a), (C, C + d), (C + a, C + d - a)],
        [(C - d + a, C - a), (C - d, C), (C - d + a, C + a)],
    ]


def render(px: int, legacy: bool = True) -> Image.Image:
    ss = 4
    W = px * ss
    k = W / 72  # pixels per dp
    f = lambda v: (v - 18) * k  # dp on the 108 canvas -> pixels in the 72 window

    def vertical(top, bottom, box):
        x0, y0, x1, y1 = [int(round(v)) for v in box]
        g = Image.linear_gradient('L').resize((x1 - x0, y1 - y0))
        return Image.composite(Image.new('RGB', g.size, bottom), Image.new('RGB', g.size, top), g), (x0, y0)

    def radial(inner, outer, box, alpha=None):
        x0, y0, x1, y1 = [int(round(v)) for v in box]
        g = Image.radial_gradient('L').resize((x1 - x0, y1 - y0))  # 0 centre -> 255 edge
        img = Image.composite(Image.new('RGBA', g.size, outer), Image.new('RGBA', g.size, inner), g)
        if alpha is not None:
            img.putalpha(g.point(lambda v: int(alpha * max(0, 255 - v * 255 / 181))))
        return img, (x0, y0)

    def circle_mask(size, box):
        m = Image.new('L', size, 0)
        ImageDraw.Draw(m).ellipse(box, fill=255)
        return m

    im = Image.new('RGBA', (W, W), (0, 0, 0, 0))
    bg, at = vertical(BG_TOP, BG_BOTTOM, (0, 0, W, W))
    im.paste(bg, at)

    ring_box = (f(C - RING_R), f(C - RING_R), f(C + RING_R), f(C + RING_R))
    ring, at = vertical(RING_TOP, RING_BOTTOM, ring_box)
    im.paste(ring, at, circle_mask(ring.size, (0, 0, ring.size[0] - 1, ring.size[1] - 1)))

    glow_box = (f(C - GLOW_R), f(C - GLOW_R), f(C + GLOW_R), f(C + GLOW_R))
    glow, at = radial(GLOW + (255,), GLOW + (0,), glow_box, alpha=0.45)
    im.alpha_composite(glow, at)

    d = ImageDraw.Draw(im)
    w = int(round(STROKE * k))
    for pts in chevrons():
        p = [(f(x), f(y)) for x, y in pts]
        d.line(p, fill=CHEVRON, width=w, joint='curve')
        for x, y in (p[0], p[-1]):  # round caps
            d.ellipse((x - w / 2, y - w / 2, x + w / 2, y + w / 2), fill=CHEVRON)

    ok_box = (f(C - OK_R), f(C - OK_R), f(C + OK_R), f(C + OK_R))
    ok, at = radial(OK_IN + (255,), OK_OUT + (255,), (ok_box[0] - 3 * k, ok_box[1] - 3 * k, ok_box[2] + 1 * k, ok_box[3] + 1 * k))
    m = Image.new('L', im.size, 0)
    ImageDraw.Draw(m).ellipse(ok_box, fill=255)
    layer = Image.new('RGBA', im.size, (0, 0, 0, 0))
    layer.paste(ok, at)
    im.paste(layer, (0, 0), m)

    if legacy:  # pre-Android 8 launchers show the PNG as-is: round its corners
        mask = Image.new('L', im.size, 0)
        ImageDraw.Draw(mask).rounded_rectangle((0, 0, W - 1, W - 1), radius=W * 0.22, fill=255)
        im.putalpha(mask)
    return im.resize((px, px), Image.LANCZOS)


if __name__ == '__main__':
    if len(sys.argv) > 1:
        render(int(sys.argv[2]) if len(sys.argv) > 2 else 512).save(sys.argv[1])
    else:
        res = Path(__file__).resolve().parent.parent / 'android/app/src/main/res'
        for name, px in {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}.items():
            render(px).save(res / f'mipmap-{name}/ic_launcher.png')
            print(name, px)
