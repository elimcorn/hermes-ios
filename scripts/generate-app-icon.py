#!/usr/bin/env python3
"""Generate Hermes Panel 1.25 little-robot App Icons (Default, Dark, Tinted).

Outputs opaque, unrounded, text-free 1024x1024 PNGs into
HermesPanel/Assets.xcassets/AppIcon.appiconset/ and updates Contents.json
for iOS 18+ Default / Dark / Tinted home screen appearances.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
APPICON_DIR = ROOT / "HermesPanel" / "Assets.xcassets" / "AppIcon.appiconset"
SIZE = 1024
SCALE = 2  # Supersample at 2048x2048 and downsample with LANCZOS for crisp edges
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


def make_gradient_bg(
    top_left: tuple[int, int, int],
    bottom_right: tuple[int, int, int],
    glow_center: tuple[float, float] | None = None,
    glow_color: tuple[int, int, int] | None = None,
    glow_strength: float = 0.0,
) -> Image.Image:
    # Build at 512x512 then smoothly upscale to WxW for fast, banding-free gradients
    gsize = 512
    img = Image.new("RGB", (gsize, gsize))
    px = img.load()
    for y in range(gsize):
        ny = y / (gsize - 1)
        for x in range(gsize):
            nx = x / (gsize - 1)
            t = 0.42 * nx + 0.58 * ny
            r, g, b = lerp_rgb(top_left, bottom_right, t)
            if glow_center and glow_color and glow_strength > 0:
                dx = nx - glow_center[0]
                dy = ny - glow_center[1]
                dist = math.hypot(dx, dy)
                falloff = max(0.0, 1.0 - dist / 0.62) ** 2
                w = falloff * glow_strength
                r = int(round(lerp(r, glow_color[0], w)))
                g = int(round(lerp(g, glow_color[1], w)))
                b = int(round(lerp(b, glow_color[2], w)))
            px[x, y] = (r, g, b)
    return img.resize((W, W), Image.Resampling.BICUBIC)


def draw_robot(variant: str) -> Image.Image:
    if variant == "default":
        bg = make_gradient_bg(
            top_left=(56, 165, 250),
            bottom_right=(24, 92, 206),
            glow_center=(0.50, 0.34),
            glow_color=(122, 212, 255),
            glow_strength=0.38,
        )
        head_fill = (250, 252, 255, 255)
        head_shade = (224, 236, 252, 255)
        head_stroke = (255, 255, 255, 255)
        ear_fill = (218, 234, 252, 255)
        visor_fill = (18, 34, 62, 255)
        visor_stroke = (46, 84, 140, 255)
        eye_fill = (84, 224, 255, 255)
        eye_highlight = (232, 252, 255, 255)
        smile_color = (118, 228, 255, 255)
        stem_color = (235, 244, 255, 255)
        orb_fill = (120, 236, 255, 255)
        orb_core = (240, 253, 255, 255)
        cheek_color = (90, 194, 255, 76)
        shadow_color = (10, 44, 118, 92)
    elif variant == "dark":
        bg = make_gradient_bg(
            top_left=(20, 30, 50),
            bottom_right=(10, 15, 28),
            glow_center=(0.50, 0.44),
            glow_color=(42, 128, 232),
            glow_strength=0.32,
        )
        head_fill = (32, 46, 72, 255)
        head_shade = (24, 35, 58, 255)
        head_stroke = (88, 178, 255, 220)
        ear_fill = (44, 66, 102, 255)
        visor_fill = (12, 20, 36, 255)
        visor_stroke = (63, 165, 245, 200)
        eye_fill = (82, 214, 255, 255)
        eye_highlight = (230, 250, 255, 255)
        smile_color = (82, 214, 255, 255)
        stem_color = (94, 178, 252, 255)
        orb_fill = (74, 210, 255, 255)
        orb_core = (224, 248, 255, 255)
        cheek_color = (63, 165, 245, 65)
        shadow_color = (4, 8, 18, 150)
    else:  # tinted (high-contrast monochrome for iOS 18 tinted icons)
        bg = make_gradient_bg(
            top_left=(34, 34, 38),
            bottom_right=(16, 16, 20),
            glow_center=(0.50, 0.42),
            glow_color=(82, 82, 88),
            glow_strength=0.28,
        )
        head_fill = (242, 242, 246, 255)
        head_shade = (212, 212, 218, 255)
        head_stroke = (255, 255, 255, 255)
        ear_fill = (205, 205, 212, 255)
        visor_fill = (24, 24, 28, 255)
        visor_stroke = (74, 74, 82, 255)
        eye_fill = (245, 245, 250, 255)
        eye_highlight = (255, 255, 255, 255)
        smile_color = (232, 232, 238, 255)
        stem_color = (230, 230, 236, 255)
        orb_fill = (248, 248, 252, 255)
        orb_core = (255, 255, 255, 255)
        cheek_color = (210, 210, 215, 55)
        shadow_color = (0, 0, 0, 120)

    canvas = bg.convert("RGBA")

    # Soft drop shadow under robot head
    shadow_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow_layer)
    sd.rounded_rectangle(
        [W * 0.19, W * 0.34, W * 0.81, W * 0.84],
        radius=W * 0.18,
        fill=shadow_color,
    )
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=W * 0.032))
    canvas.alpha_composite(shadow_layer)

    # Main vector-like foreground layer
    fg = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    d = ImageDraw.Draw(fg)

    # Antenna glow halo
    orb_cx, orb_cy = W * 0.50, W * 0.175
    orb_r = W * 0.056
    glow_layer = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow_layer)
    gd.ellipse(
        [orb_cx - orb_r * 2.1, orb_cy - orb_r * 2.1, orb_cx + orb_r * 2.1, orb_cy + orb_r * 2.1],
        fill=(orb_fill[0], orb_fill[1], orb_fill[2], 125),
    )
    glow_layer = glow_layer.filter(ImageFilter.GaussianBlur(radius=W * 0.03))
    canvas.alpha_composite(glow_layer)

    # Antenna stem
    stem_w = W * 0.036
    d.rounded_rectangle(
        [W * 0.50 - stem_w / 2, W * 0.20, W * 0.50 + stem_w / 2, W * 0.34],
        radius=stem_w / 2,
        fill=stem_color,
    )

    # Antenna orb
    d.ellipse(
        [orb_cx - orb_r, orb_cy - orb_r, orb_cx + orb_r, orb_cy + orb_r],
        fill=orb_fill,
        outline=head_stroke,
        width=int(W * 0.008),
    )
    core_r = orb_r * 0.42
    d.ellipse(
        [orb_cx - core_r - orb_r * 0.14, orb_cy - core_r - orb_r * 0.16,
         orb_cx + core_r - orb_r * 0.14, orb_cy + core_r - orb_r * 0.16],
        fill=orb_core,
    )

    # Left & Right ear-pods
    ear_top, ear_bottom = W * 0.455, W * 0.675
    ear_r = W * 0.046
    d.rounded_rectangle([W * 0.115, ear_top, W * 0.225, ear_bottom], radius=ear_r, fill=ear_fill)
    d.rounded_rectangle([W * 0.775, ear_top, W * 0.885, ear_bottom], radius=ear_r, fill=ear_fill)

    # Robot head outer chassis
    head_box = [W * 0.185, W * 0.305, W * 0.815, W * 0.805]
    head_rad = W * 0.175
    d.rounded_rectangle(head_box, radius=head_rad, fill=head_fill)

    # Subtle lower bevel shading inside head
    bevel = Image.new("RGBA", (W, W), (0, 0, 0, 0))
    bd = ImageDraw.Draw(bevel)
    bd.rounded_rectangle(
        [W * 0.185, W * 0.665, W * 0.815, W * 0.805],
        radius=W * 0.09,
        fill=head_shade,
    )
    mask = Image.new("L", (W, W), 0)
    ImageDraw.Draw(mask).rounded_rectangle(head_box, radius=head_rad, fill=255)
    bevel.putalpha(Image.composite(bevel.getchannel("A"), Image.new("L", (W, W), 0), mask))
    fg.alpha_composite(bevel)

    # Crisp outer head stroke on top of bevel
    d = ImageDraw.Draw(fg)
    d.rounded_rectangle(
        head_box,
        radius=head_rad,
        outline=head_stroke,
        width=int(W * 0.012 if variant == "dark" else W * 0.006),
    )

    # Face visor screen
    d = ImageDraw.Draw(fg)
    visor_box = [W * 0.265, W * 0.405, W * 0.735, W * 0.705]
    d.rounded_rectangle(
        visor_box,
        radius=W * 0.11,
        fill=visor_fill,
        outline=visor_stroke,
        width=int(W * 0.009),
    )

    # Expressive glowing eyes
    eye_y = W * 0.535
    eye_rx = W * 0.050
    eye_ry = W * 0.062
    for eye_cx in (W * 0.405, W * 0.595):
        # Soft eye glow
        eg = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        ImageDraw.Draw(eg).ellipse(
            [eye_cx - eye_rx * 1.5, eye_y - eye_ry * 1.5, eye_cx + eye_rx * 1.5, eye_y + eye_ry * 1.5],
            fill=(eye_fill[0], eye_fill[1], eye_fill[2], 95),
        )
        eg = eg.filter(ImageFilter.GaussianBlur(radius=W * 0.018))
        fg.alpha_composite(eg)
        d = ImageDraw.Draw(fg)

        # Eye pill
        d.rounded_rectangle(
            [eye_cx - eye_rx, eye_y - eye_ry, eye_cx + eye_rx, eye_y + eye_ry],
            radius=eye_rx,
            fill=eye_fill,
        )
        # Specular highlight dot
        hl_r = W * 0.017
        d.ellipse(
            [eye_cx - eye_rx * 0.48, eye_y - eye_ry * 0.56,
             eye_cx - eye_rx * 0.48 + hl_r * 2, eye_y - eye_ry * 0.56 + hl_r * 2],
            fill=eye_highlight,
        )

    # Subtle cheeks inside visor
    for cheek_cx in (W * 0.33, W * 0.67):
        d.ellipse(
            [cheek_cx - W * 0.028, W * 0.595, cheek_cx + W * 0.028, W * 0.625],
            fill=cheek_color,
        )

    # Friendly smooth smile curve (drawn with overlapping circles for crisp round caps)
    scx, scy = W * 0.50, W * 0.608
    srx, sry = W * 0.062, W * 0.036
    cap_r = W * 0.0105
    steps = 48
    for i in range(steps + 1):
        deg = lerp(22.0, 158.0, i / steps)
        rad = math.radians(deg)
        sx = scx + srx * math.cos(rad)
        sy = scy + sry * math.sin(rad)
        d.ellipse([sx - cap_r, sy - cap_r, sx + cap_r, sy + cap_r], fill=smile_color)

    # Small chin collar / shoulder hint below head (keeps silhouette grounded)
    d.rounded_rectangle(
        [W * 0.355, W * 0.822, W * 0.645, W * 0.872],
        radius=W * 0.025,
        fill=ear_fill,
    )

    canvas.alpha_composite(fg)

    # Downsample to 1024x1024 opaque RGB (Apple requires no alpha channel on App Store icons)
    final_rgb = canvas.convert("RGB").resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    return final_rgb


def main() -> None:
    APPICON_DIR.mkdir(parents=True, exist_ok=True)
    variants = [
        ("default", "icon-1024.png"),
        ("dark", "icon-1024-dark.png"),
        ("tinted", "icon-1024-tinted.png"),
    ]
    for variant, filename in variants:
        img = draw_robot(variant)
        out_path = APPICON_DIR / filename
        img.save(out_path, format="PNG", optimize=True)
        print(f"Generated {out_path} ({img.size[0]}x{img.size[1]}, mode={img.mode})")

    contents = {
        "images": [
            {
                "filename": "icon-1024.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
            {
                "appearances": [
                    {
                        "appearance": "luminosity",
                        "value": "dark",
                    }
                ],
                "filename": "icon-1024-dark.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
            {
                "appearances": [
                    {
                        "appearance": "luminosity",
                        "value": "tinted",
                    }
                ],
                "filename": "icon-1024-tinted.png",
                "idiom": "universal",
                "platform": "ios",
                "size": "1024x1024",
            },
        ],
        "info": {
            "author": "xcode",
            "version": 1,
        },
    }
    contents_path = APPICON_DIR / "Contents.json"
    contents_path.write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")
    print(f"Updated {contents_path}")


if __name__ == "__main__":
    main()
