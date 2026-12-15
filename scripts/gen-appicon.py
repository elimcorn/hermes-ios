#!/usr/bin/env python3
"""Generate the Hermes Panel app icon (cute round orange cat).

Usage: python3 scripts/gen-appicon.py [output_dir]
Writes icon-1024.png, icon-1024-dark.png, icon-1024-tinted.png.
Requires Pillow. Rendered at 2x and downsampled for smooth edges.
"""
import os
import sys

from PIL import Image, ImageDraw, ImageFilter

S = 2048  # working canvas (2x of 1024)
OUT = 1024


def sc(v):
    return int(round(v * S / 1024))


def ellipse(d, cx, cy, rx, ry, fill, **kw):
    d.ellipse([sc(cx - rx), sc(cy - ry), sc(cx + rx), sc(cy + ry)], fill=fill, **kw)


def rounded_polygon(d, pts, r, fill):
    """Polygon with rounded corners: each corner is a quadratic bezier."""
    import math
    n = len(pts)
    out = []
    for i in range(n):
        p0 = pts[i]
        prev = pts[(i - 1) % n]
        nxt = pts[(i + 1) % n]
        v1 = (prev[0] - p0[0], prev[1] - p0[1])
        v2 = (nxt[0] - p0[0], nxt[1] - p0[1])
        l1 = math.hypot(*v1) or 1
        l2 = math.hypot(*v2) or 1
        rr = min(r, l1 / 2, l2 / 2)
        a = (p0[0] + v1[0] / l1 * rr, p0[1] + v1[1] / l1 * rr)
        b = (p0[0] + v2[0] / l2 * rr, p0[1] + v2[1] / l2 * rr)
        for t in range(13):
            u = t / 12
            x = (1 - u) ** 2 * a[0] + 2 * (1 - u) * u * p0[0] + u * u * b[0]
            y = (1 - u) ** 2 * a[1] + 2 * (1 - u) * u * p0[1] + u * u * b[1]
            out.append((sc(x), sc(y)))
    d.polygon(out, fill=fill)


def gradient(top, bottom):
    img = Image.new("RGB", (S, S), top)
    d = ImageDraw.Draw(img)
    for y in range(S):
        t = y / (S - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        d.line([(0, y), (S, y)], fill=c)
    return img


def draw_cat(dark=False):
    if dark:
        bg_top, bg_bottom = (46, 36, 30), (28, 22, 19)
        fur, fur_shade = (244, 172, 102), (222, 142, 76)
        muzzle, inner_ear = (255, 244, 228), (240, 170, 160)
        eye, eye_hi = (30, 22, 18), (255, 250, 240)
        nose, blush = (255, 150, 150), (240, 140, 130)
        whisker, stripe = (255, 235, 210), (214, 132, 68)
    else:
        bg_top, bg_bottom = (255, 246, 232), (255, 224, 192)
        fur, fur_shade = (246, 166, 92), (226, 140, 70)
        muzzle, inner_ear = (255, 250, 242), (255, 196, 180)
        eye, eye_hi = (58, 40, 32), (255, 255, 255)
        nose, blush = (255, 150, 150), (255, 170, 155)
        whisker, stripe = (255, 250, 240), (224, 136, 66)

    img = gradient(bg_top, bg_bottom).convert("RGBA")

    # soft halo behind the cat
    halo = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    hd = ImageDraw.Draw(halo)
    hd.ellipse([sc(170), sc(230), sc(854), sc(914)], fill=(255, 255, 255, 42 if not dark else 22))
    halo = halo.filter(ImageFilter.GaussianBlur(sc(28)))
    img.alpha_composite(halo)

    d = ImageDraw.Draw(img, "RGBA")

    # ears (behind head)
    rounded_polygon(d, [(300, 430), (352, 196), (486, 336)], 42, fur)
    rounded_polygon(d, [(724, 430), (672, 196), (538, 336)], 42, fur)
    rounded_polygon(d, [(342, 392), (366, 262), (444, 344)], 26, inner_ear)
    rounded_polygon(d, [(682, 392), (658, 262), (580, 344)], 26, inner_ear)

    # head
    ellipse(d, 512, 572, 306, 276, fur)
    # forehead stripes
    for cx, w in ((440, 12), (512, 13), (584, 12)):
        d.rounded_rectangle(
            [sc(cx - w), sc(334), sc(cx + w), sc(408)], radius=sc(w), fill=stripe + (190,)
        )

    # cheeks blush
    blush_layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    bd = ImageDraw.Draw(blush_layer)
    bd.ellipse([sc(272), sc(642), sc(388), sc(706)], fill=blush + (120,))
    bd.ellipse([sc(636), sc(642), sc(752), sc(706)], fill=blush + (120,))
    blush_layer = blush_layer.filter(ImageFilter.GaussianBlur(sc(6)))
    img.alpha_composite(blush_layer)
    d = ImageDraw.Draw(img, "RGBA")

    # eyes
    for cx in (414, 610):
        ellipse(d, cx, 556, 44, 50, eye)
        # big highlight upper-left, small lower-right
        ellipse(d, cx - 15, 538, 15, 16, eye_hi)
        ellipse(d, cx + 16, 578, 5, 5, eye_hi)

    # muzzle
    ellipse(d, 512, 690, 116, 78, muzzle)

    # nose
    rounded_polygon(d, [(486, 648), (538, 648), (512, 682)], 10, nose)
    # mouth (two gentle arcs)
    for x0, x1, y0, y1, start, end in (
        (512, 566, 668, 668, 0, 180),
        (458, 512, 668, 668, 0, 180),
    ):
        pass
    # draw "w" mouth using arcs
    d.arc([sc(464), sc(674), sc(518), sc(736)], start=10, end=170, fill=eye, width=sc(7))
    d.arc([sc(506), sc(674), sc(560), sc(736)], start=10, end=170, fill=eye, width=sc(7))
    d.line([sc(512), sc(682), sc(512), sc(706)], fill=eye, width=sc(7))

    # whiskers
    for side in (-1, 1):
        for dy, slope in ((-10, -6), (10, 0), (30, 6)):
            x0 = 512 + side * 146
            y0 = 678 + dy
            x1 = 512 + side * 242
            y1 = y0 + slope
            d.line([sc(x0), sc(y0), sc(x1), sc(y1)], fill=whisker + (220,), width=sc(6))

    # little chat bubble accent (top-right), kept away from edges
    bx, by = 818, 238
    d.ellipse([sc(bx - 82), sc(by - 62), sc(bx + 82), sc(by + 62)], fill=(255, 255, 255, 235 if not dark else 200))
    if not dark:
        d.ellipse([sc(bx - 82), sc(by - 62), sc(bx + 82), sc(by + 62)], outline=(232, 188, 148), width=sc(5))
    rounded_polygon(d, [(bx - 58, by + 40), (bx - 86, by + 86), (bx - 20, by + 54)], 8, (255, 255, 255, 235 if not dark else 200))
    for i in range(3):
        ellipse(d, bx - 32 + i * 32, by, 9, 9, (240, 150, 90))

    return img.convert("RGB")


def tinted(img):
    g = img.convert("L")
    # compress toward a bright, high-contrast tint base
    g = g.point(lambda v: int(255 * (0.35 + 0.65 * v / 255)))
    return Image.merge("RGB", (g, g, g))


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.dirname(os.path.abspath(__file__))) + "/HermesPanel/Assets.xcassets/AppIcon.appiconset"
    os.makedirs(out, exist_ok=True)
    light = draw_cat(False).resize((OUT, OUT), Image.LANCZOS)
    dark = draw_cat(True).resize((OUT, OUT), Image.LANCZOS)
    light.save(os.path.join(out, "icon-1024.png"))
    dark.save(os.path.join(out, "icon-1024-dark.png"))
    tinted(light).save(os.path.join(out, "icon-1024-tinted.png"))
    print("written to", out)


if __name__ == "__main__":
    main()
