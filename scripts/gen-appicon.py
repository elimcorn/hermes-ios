#!/usr/bin/env python3
"""Generate Hermes Panel 1.26 cute orange cat App Icons (Default, Dark, Tinted).

Outputs opaque, unrounded, text-free 1024x1024 RGB PNGs into
HermesPanel/Assets.xcassets/AppIcon.appiconset/ while preserving existing
Contents.json filenames (`icon-1024.png`, `icon-1024-dark.png`, `icon-1024-tinted.png`).
"""

from __future__ import annotations

import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
APPICON_DIR = ROOT / "HermesPanel" / "Assets.xcassets" / "AppIcon.appiconset"
SIZE = 1024
SCALE = 2  # Supersample at 2048x2048 and downsample with LANCZOS for silky edges
W = SIZE * SCALE


def lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def lerp_rgb(c1: tuple[int, int, int], c2: tuple[int, int, int], t: float) -> tuple[int, int, int]:
    t = max(0.0, min(1.0, t))
    return (
        int(round(lerp(c1[0], c2[0], t))),
        int(round(lerp(c1[1], c2[1], t))),
        int(round(lerp(c1[2], c2[2], t))),
    )


def make_bg(
    top: tuple[int, int, int],
    bottom: tuple[int, int, int],
    glow_center: tuple[float, float],
    glow_color: tuple[int, int, int],
    glow_strength: float,
) -> Image.Image:
    gsize = 512
    img = Image.new("RGB", (gsize, gsize))
    px = img.load()
    for y in range(gsize):
        ny = y / (gsize - 1)
        for x in range(gsize):
            nx = x / (gsize - 1)
            t = 0.25 * nx + 0.75 * ny
            r, g, b = lerp_rgb(top, bottom, t)
            dx = nx - glow_center[0]
            dy = ny - glow_center[1]
            dist = math.hypot(dx, dy)
            falloff = max(0.0, 1.0 - dist / 0.68) ** 2
            w = falloff * glow_strength
            px[x, y] = (
                int(round(lerp(r, glow_color[0], w))),
                int(round(lerp(g, glow_color[1], w))),
                int(round(lerp(b, glow_color[2], w))),
            )
    return img.resize((W, W), Image.Resampling.BICUBIC)


def draw_thick_curve(
    draw: ImageDraw.ImageDraw,
    points: list[tuple[float, float]],
    radius: float,
    fill: tuple[int, int, int, int],
) -> None:
    """Draw a smooth round-capped curve by stamping anti-aliased circles along segments."""
    for i in range(len(points) - 1):
        x0, y0 = points[i]
        x1, y1 = points[i + 1]
        dist = math.hypot(x1 - x0, y1 - y0)
        steps = max(1, int(dist / max(1.0, radius * 0.35)))
        for s in range(steps + 1):
            t = s / steps
            x = lerp(x0, x1, t)
            y = lerp(y0, y1, t)
            draw.ellipse([x - radius, y - radius, x + radius, y + radius], fill=fill)


def draw_cat_icon(variant: str) -> Image.Image:
    if variant == "default":
        bg = make_bg(
            top=(255, 249, 238),
            bottom=(252, 232, 206),
            glow_center=(0.50, 0.42),
            glow_color=(255, 255, 252),
            glow_strength=0.45,
        )
        fur_main = (246, 158, 72, 255)
        fur_shade = (228, 128, 48, 255)
        fur_stripe = (206, 104, 34, 255)
        ear_inner = (252, 184, 174, 255)
        muzzle_fill = (255, 244, 228, 255)
        eye_dark = (42, 30, 26, 255)
        eye_shine = (255, 255, 255, 255)
        nose_fill = (238, 120, 118, 255)
        mouth_color = (96, 56, 40, 255)
        cheek_fill = (255, 146, 136, 120)
        bubble_fill = (52, 152, 242, 255)
        bubble_dot = (255, 255, 255, 255)
        paw_fill = (255, 242, 224, 255)
        shadow_fill = (182, 114, 62, 68)
    elif variant == "dark":
        bg = make_bg(
            top=(30, 34, 46),
            bottom=(16, 19, 28),
            glow_center=(0.50, 0.48),
            glow_color=(56, 62, 86),
            glow_strength=0.35,
        )
        fur_main = (244, 152, 68, 255)
        fur_shade = (218, 118, 42, 255)
        fur_stripe = (186, 88, 26, 255)
        ear_inner = (244, 166, 158, 255)
        muzzle_fill = (252, 236, 214, 255)
        eye_dark = (26, 20, 22, 255)
        eye_shine = (255, 255, 255, 255)
        nose_fill = (236, 116, 116, 255)
        mouth_color = (82, 46, 34, 255)
        cheek_fill = (255, 138, 130, 115)
        bubble_fill = (68, 170, 252, 255)
        bubble_dot = (255, 255, 255, 255)
        paw_fill = (252, 234, 210, 255)
        shadow_fill = (6, 8, 14, 135)
    else:  # tinted (crisp high-contrast monochrome for iOS 18 system tinting)
        bg = make_bg(
            top=(36, 36, 40),
            bottom=(18, 18, 22),
            glow_center=(0.50, 0.46),
            glow_color=(72, 72, 78),
            glow_strength=0.30,
        )
        fur_main = (232, 232, 236, 255)
        fur_shade = (202, 202, 208, 255)
        fur_stripe = (164, 164, 172, 255)
        ear_inner = (182, 182, 190, 255)
        muzzle_fill = (248, 248, 252, 255)
        eye_dark = (24, 24, 28, 255)
        eye_shine = (255, 255, 255, 255)
        nose_fill = (128, 128, 136, 255)
        mouth_color = (56, 56, 62, 255)
        cheek_fill = (180, 180, 186, 95)
        bubble_fill = (244, 244, 248, 255)
        bubble_dot = (42, 42, 48, 255)
        paw_fill = (246, 246, 250, 255)
        shadow_fill = (0, 0, 0, 120)

    canvas = bg.convert("RGBA")

    # Soft ground shadow under cat
    shadow = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.ellipse([W * 0.21, W * 0.27, W * 0.79, W * 0.85], fill=shadow_fill)
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=W * 0.032))
    canvas.alpha_composite(shadow)

    fg = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(fg)

    # --- 1. Smooth rounded kitten ears ---
    def draw_rounded_triangle(draw_obj, pts, radius, fill):
        draw_obj.polygon(pts, fill=fill)
        for px, py in pts:
            draw_obj.ellipse([px - radius, py - radius, px + radius, py + radius], fill=fill)
        draw_thick_curve(draw_obj, [pts[0], pts[1], pts[2], pts[0]], radius, fill)

    ear_r = W * 0.026
    draw_rounded_triangle(d, [(W * 0.22, W * 0.43), (W * 0.25, W * 0.195), (W * 0.43, W * 0.29)], ear_r, fur_main)
    draw_rounded_triangle(d, [(W * 0.78, W * 0.43), (W * 0.75, W * 0.195), (W * 0.57, W * 0.29)], ear_r, fur_main)

    inner_r = W * 0.014
    draw_rounded_triangle(d, [(W * 0.258, W * 0.39), (W * 0.274, W * 0.242), (W * 0.388, W * 0.305)], inner_r, ear_inner)
    draw_rounded_triangle(d, [(W * 0.742, W * 0.39), (W * 0.726, W * 0.242), (W * 0.612, W * 0.305)], inner_r, ear_inner)

    # --- 2. Round chubby cat head (~68% of canvas, plenty of corner margin) ---
    head_box = [W * 0.18, W * 0.25, W * 0.82, W * 0.79]
    d.ellipse(head_box, fill=fur_main)

    # Lower cheek shading clipped to head
    head_mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(head_mask).ellipse(head_box, fill=255)
    shade_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    ImageDraw.Draw(shade_layer).ellipse([W * 0.16, W * 0.57, W * 0.84, W * 0.84], fill=fur_shade)
    shade_layer.putalpha(Image.composite(shade_layer.getchannel("A"), Image.new("L", (W, W), 0), head_mask))
    fg.alpha_composite(shade_layer)

    # Tabby forehead stripes (3 soft rounded stripes, clipped to head)
    stripes_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    std = ImageDraw.Draw(stripes_layer)
    # Center stripe
    std.rounded_rectangle([W * 0.478, W * 0.24, W * 0.522, W * 0.365], radius=W * 0.022, fill=fur_stripe)
    # Left forehead stripe
    std.rounded_rectangle([W * 0.405, W * 0.255, W * 0.445, W * 0.35], radius=W * 0.020, fill=fur_stripe)
    # Right forehead stripe
    std.rounded_rectangle([W * 0.555, W * 0.255, W * 0.595, W * 0.35], radius=W * 0.020, fill=fur_stripe)
    # Side cheek stripes (bold enough to read at small size)
    std.rounded_rectangle([W * 0.17, W * 0.485, W * 0.255, W * 0.520], radius=W * 0.018, fill=fur_stripe)
    std.rounded_rectangle([W * 0.745, W * 0.485, W * 0.83, W * 0.520], radius=W * 0.018, fill=fur_stripe)
    stripes_layer.putalpha(Image.composite(stripes_layer.getchannel("A"), Image.new("L", (W, W), 0), head_mask))
    fg.alpha_composite(stripes_layer)

    d = ImageDraw.Draw(fg)

    # --- 3. Cream muzzle patch ---
    d.ellipse([W * 0.33, W * 0.52, W * 0.67, W * 0.755], fill=muzzle_fill)

    # --- 4. Rosy cheeks (alpha-composited for soft warm blush on all variants) ---
    cheeks_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    cd = ImageDraw.Draw(cheeks_layer)
    cd.ellipse([W * 0.245, W * 0.548, W * 0.360, W * 0.615], fill=cheek_fill)
    cd.ellipse([W * 0.640, W * 0.548, W * 0.755, W * 0.615], fill=cheek_fill)
    fg.alpha_composite(cheeks_layer)
    d = ImageDraw.Draw(fg)

    # --- 5. Big round glossy eyes (super expressive & legible at 60x60) ---
    eye_y = W * 0.495
    eye_r = W * 0.068
    for ex in (W * 0.375, W * 0.625):
        d.ellipse([ex - eye_r, eye_y - eye_r, ex + eye_r, eye_y + eye_r], fill=eye_dark)
        # Main large specular highlight
        hr1 = eye_r * 0.36
        d.ellipse(
            [ex - eye_r * 0.46 - hr1, eye_y - eye_r * 0.38 - hr1,
             ex - eye_r * 0.46 + hr1, eye_y - eye_r * 0.38 + hr1],
            fill=eye_shine,
        )
        # Secondary tiny sparkle
        hr2 = eye_r * 0.16
        d.ellipse(
            [ex + eye_r * 0.32 - hr2, eye_y + eye_r * 0.32 - hr2,
             ex + eye_r * 0.32 + hr2, eye_y + eye_r * 0.32 + hr2],
            fill=eye_shine,
        )

    # --- 6. Cute nose + cat ":3" smile ---
    d.ellipse([W * 0.468, W * 0.555, W * 0.532, W * 0.602], fill=nose_fill)
    # Left & right smile curves
    mouth_r = W * 0.011
    left_mouth = [
        (W * 0.422, W * 0.615),
        (W * 0.448, W * 0.640),
        (W * 0.478, W * 0.634),
        (W * 0.500, W * 0.608),
    ]
    right_mouth = [
        (W * 0.500, W * 0.608),
        (W * 0.522, W * 0.634),
        (W * 0.552, W * 0.640),
        (W * 0.578, W * 0.615),
    ]
    draw_thick_curve(d, left_mouth, mouth_r, mouth_color)
    draw_thick_curve(d, right_mouth, mouth_r, mouth_color)

    # --- 7. Small chat speech bubble held at bottom-center with cute paws ---
    # Chat bubble
    bx0, by0, bx1, by1 = W * 0.355, W * 0.705, W * 0.645, W * 0.865
    d.rounded_rectangle([bx0, by0, bx1, by1], radius=W * 0.072, fill=bubble_fill)
    # Bubble tail pointing slightly right-down
    d.polygon([(W * 0.56, W * 0.845), (W * 0.645, W * 0.885), (W * 0.625, W * 0.815)], fill=bubble_fill)
    # Three crisp chat dots inside bubble
    dot_r = W * 0.022
    dot_y = (by0 + by1) * 0.50
    for dx in (W * 0.432, W * 0.500, W * 0.568):
        d.ellipse([dx - dot_r, dot_y - dot_r, dx + dot_r, dot_y + dot_r], fill=bubble_dot)

    # Two tiny cream paws hugging the sides of the chat bubble
    d.ellipse([W * 0.290, W * 0.725, W * 0.405, W * 0.825], fill=paw_fill)
    d.ellipse([W * 0.595, W * 0.725, W * 0.710, W * 0.825], fill=paw_fill)

    canvas.alpha_composite(fg)
    return canvas.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS)


def main() -> None:
    APPICON_DIR.mkdir(parents=True, exist_ok=True)
    variants = [
        ("default", "icon-1024.png"),
        ("dark", "icon-1024-dark.png"),
        ("tinted", "icon-1024-tinted.png"),
    ]
    for variant, filename in variants:
        img = draw_cat_icon(variant)
        out = APPICON_DIR / filename
        img.save(out, format="PNG", optimize=True)
        print(f"Generated {out} ({img.size[0]}x{img.size[1]}, mode={img.mode})")


if __name__ == "__main__":
    main()
