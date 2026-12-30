#!/usr/bin/env python3
"""Generate the game's bicycle logo and Android launcher icons.

Everything is drawn procedurally with Pillow (4x supersampling) in the game's
dusk palette, so the icons can be regenerated any time:

    python3 tools/gen_app_icon.py
    godot --headless --path . --import

Outputs:
    icon.png                             512x512 project icon
    assets/icon/icon_1024.png            1024x1024 source / store preview
    assets/icon/launcher_192.png         legacy Android launcher icon
    assets/icon/adaptive_foreground_432.png
    assets/icon/adaptive_background_432.png
    assets/icon/adaptive_monochrome_432.png
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "icon"
SS = 4  # supersampling factor for crisp anti-aliased edges

# Dusk palette matching the game's UI ("Alto's Odyssey" dusk glass).
SKY_TOP = (14, 21, 44)
SKY_MID = (43, 43, 86)
SKY_LOW = (121, 74, 96)
HORIZON = (231, 138, 92)
SUN = (255, 198, 122)
CREAM = (255, 247, 234)
NAVY = (13, 21, 38)
HILL_FAR = (28, 34, 62)
HILL_NEAR = (16, 22, 42)


def _lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def _gradient(size: int) -> Image.Image:
    img = Image.new("RGB", (1, size))
    px = img.load()
    for y in range(size):
        t = y / max(1, size - 1)
        if t < 0.42:
            c = _lerp(SKY_TOP, SKY_MID, t / 0.42)
        elif t < 0.72:
            c = _lerp(SKY_MID, SKY_LOW, (t - 0.42) / 0.30)
        elif t < 0.86:
            c = _lerp(SKY_LOW, HORIZON, (t - 0.72) / 0.14)
        else:
            c = _lerp(HORIZON, (150, 82, 78), (t - 0.86) / 0.14)
        px[0, y] = c
    return img.resize((size, size), Image.NEAREST)


def _rounded_mask(size: int, radius_frac: float = 0.22) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    d = ImageDraw.Draw(mask)
    r = int(round(size * radius_frac))
    d.rounded_rectangle([0, 0, size - 1, size - 1], radius=r, fill=255)
    return mask


def _draw_scene(size: int, rounded: bool = True) -> Image.Image:
    """Full icon: dusk sky, stars, sun, hills and a cream mountain bike."""
    S = size * SS
    img = _gradient(S).convert("RGBA")

    # Sun glow + disc low on the horizon.
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    cx, cy = int(S * 0.70), int(S * 0.70)
    for rad, alpha in ((int(S * 0.36), 38), (int(S * 0.27), 62), (int(S * 0.20), 95)):
        gd.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=(*SUN, alpha))
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.045))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)
    sr = int(S * 0.125)
    d.ellipse([cx - sr, cy - sr, cx + sr, cy + sr], fill=(*SUN, 255))

    # A few quiet stars in the upper sky.
    for sx, sy, sr2, a in (
        (0.16, 0.16, 0.006, 180), (0.31, 0.10, 0.004, 140), (0.50, 0.19, 0.005, 150),
        (0.72, 0.11, 0.006, 170), (0.86, 0.24, 0.004, 130), (0.10, 0.31, 0.004, 120),
        (0.42, 0.07, 0.003, 110), (0.62, 0.27, 0.003, 100),
    ):
        r = max(1, int(S * sr2))
        d.ellipse([int(S * sx) - r, int(S * sy) - r, int(S * sx) + r, int(S * sy) + r],
                  fill=(*CREAM, a))

    # Far and near hill ridges.
    def hill(base_y: float, amp: float, phase: float, color):
        pts = [(0, S), (0, int(S * base_y))]
        steps = 64
        for i in range(steps + 1):
            t = i / steps
            y = base_y - amp * (0.55 * math.sin(t * math.pi * 1.7 + phase)
                                + 0.30 * math.sin(t * math.pi * 3.3 + phase * 2.0)
                                + 0.15 * math.sin(t * math.pi * 6.1))
            pts.append((int(S * t), int(S * y)))
        pts += [(S, S)]
        d.polygon(pts, fill=color)

    hill(0.79, 0.045, 0.6, HILL_FAR)
    hill(0.85, 0.035, 2.4, HILL_NEAR)

    # Bicycle emblem in the middle-lower area.
    bike_scale = 0.78
    bike_cx = 0.50
    bike_cy = 0.575
    _draw_bike(img, S, bike_scale, bike_cx, bike_cy)

    img = img.resize((size, size), Image.LANCZOS).convert("RGBA")
    if rounded:
        img.putalpha(_rounded_mask(size, 0.22))
    return img


def _stroke(d: ImageDraw.ImageDraw, pts, width: float, color, S: int) -> None:
    w = max(1, int(round(width * S)))
    d.line(pts, fill=color, width=w, joint="curve")
    rad = w / 2.0
    for x, y in pts:
        d.ellipse([x - rad, y - rad, x + rad, y + rad], fill=color)


def draw_bike_layers(draw_fn, S: int, scale: float, cx: float, cy: float,
                     color_main, color_shadow=None, alpha: int = 255) -> None:
    """Draws a clean side-view mountain bike in normalized canvas coords.

    All geometry is defined around a 1.0-wide frame then scaled/centred.
    """
    # Geometry in local units (bike width ~0.86 units, wheels centered y=0.63).
    rear = (-0.285, 0.175)
    front = (0.285, 0.175)
    bb = (-0.075, 0.175)
    seat_top = (-0.170, -0.145)
    head_top = (0.150, -0.165)
    head_bot = (0.175, -0.085)
    wheel_r = 0.205

    def pt(p):
        return (S * (cx + p[0] * scale), S * (cy + p[1] * scale))

    def w(v):
        return v * scale

    def draw_pass(col, extra: float, offset_px: float):
        ox, oy = offset_px, offset_px
        ls = lambda p: (pt(p)[0] + ox, pt(p)[1] + oy)
        # wheels
        for hub in (rear, front):
            hx, hy = ls(hub)
            r = S * w(wheel_r)
            rr = r
            draw_fn.ellipse([hx - rr, hy - rr, hx + rr, hy + rr],
                            outline=col, width=max(1, int(round(S * w(0.050 + extra)))))
            # rim
            rim_r = r * 0.82
            draw_fn.ellipse([hx - rim_r, hy - rim_r, hx + rim_r, hy + rim_r],
                            outline=col, width=max(1, int(round(S * w(0.014 + extra * 0.35)))))
            # spokes
            for k in range(8):
                a = math.pi * k / 4.0 + 0.15
                draw_fn.line([hx + math.cos(a) * rim_r, hy + math.sin(a) * rim_r,
                              hx - math.cos(a) * rim_r, hy - math.sin(a) * rim_r],
                             fill=col, width=max(1, int(round(S * w(0.008 + extra * 0.2)))))
            # hub
            hub_r = S * w(0.030 + extra * 0.4)
            draw_fn.ellipse([hx - hub_r, hy - hub_r, hx + hub_r, hy + hub_r], fill=col)
        # frame tubes
        frame_w = 0.036 + extra
        for a, b in (
            (rear, seat_top),      # seat stay
            (rear, bb),            # chain stay
            (bb, seat_top),        # seat tube
            (seat_top, head_top),  # top tube
            (bb, head_bot),        # down tube
            (head_bot, front),     # fork
            (head_top, head_bot),  # head tube
        ):
            _stroke(draw_fn, [ls(a), ls(b)], w(frame_w), col, S)
        # handlebar + stem
        stem_top = (head_top[0] - 0.015, head_top[1] - 0.070)
        bar_l = (head_top[0] - 0.085, head_top[1] - 0.090)
        bar_r = (head_top[0] + 0.070, head_top[1] - 0.080)
        _stroke(draw_fn, [ls(head_top), ls(stem_top), ls((bar_l[0] + 0.02, bar_l[1] + 0.015))],
                w(0.030 + extra), col, S)
        _stroke(draw_fn, [ls(bar_l), ls(stem_top), ls(bar_r)], w(0.036 + extra), col, S)
        # saddle + seat post
        post_top = (seat_top[0] - 0.025, seat_top[1] - 0.060)
        _stroke(draw_fn, [ls(seat_top), ls(post_top)], w(0.026 + extra), col, S)
        _stroke(draw_fn, [ls((post_top[0] - 0.070, post_top[1] + 0.012)),
                          ls((post_top[0] + 0.060, post_top[1] - 0.006))],
                w(0.044 + extra), col, S)
        # crankset + pedal
        hx, hy = ls(bb)
        cr = S * w(0.058 + extra * 0.5)
        draw_fn.ellipse([hx - cr, hy - cr, hx + cr, hy + cr], outline=col,
                        width=max(1, int(round(S * w(0.020 + extra * 0.5)))))
        crank_end = (bb[0] + 0.075, bb[1] + 0.085)
        _stroke(draw_fn, [ls(bb), ls(crank_end)], w(0.026 + extra), col, S)
        pedal_l = (crank_end[0] - 0.045, crank_end[1] + 0.005)
        pedal_r = (crank_end[0] + 0.055, crank_end[1] + 0.005)
        _stroke(draw_fn, [ls(pedal_l), ls(pedal_r)], w(0.030 + extra), col, S)

    if color_shadow is not None:
        draw_pass(color_shadow + (alpha,), 0.026, S * 0.007)
    draw_pass(color_main + (alpha,), 0.0, 0.0)


def _draw_bike(img: Image.Image, S: int, scale: float, cx: float, cy: float) -> None:
    d = ImageDraw.Draw(img)
    draw_bike_layers(d, S, scale, cx, cy, CREAM, NAVY, 255)


def _draw_adaptive_bg(size: int) -> Image.Image:
    S = size * SS
    img = _gradient(S).convert("RGBA")
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    cx, cy = int(S * 0.72), int(S * 0.72)
    for rad, alpha in ((int(S * 0.42), 36), (int(S * 0.30), 58), (int(S * 0.21), 90)):
        gd.ellipse([cx - rad, cy - rad, cx + rad, cy + rad], fill=(*SUN, alpha))
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.05))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)
    sr = int(S * 0.13)
    d.ellipse([cx - sr, cy - sr, cx + sr, cy + sr], fill=(*SUN, 255))

    def hill(base_y: float, amp: float, phase: float, color):
        pts = [(0, S), (0, int(S * base_y))]
        steps = 64
        for i in range(steps + 1):
            t = i / steps
            y = base_y - amp * (0.55 * math.sin(t * math.pi * 1.7 + phase)
                                + 0.30 * math.sin(t * math.pi * 3.3 + phase * 2.0)
                                + 0.15 * math.sin(t * math.pi * 6.1))
            pts.append((int(S * t), int(S * y)))
        pts += [(S, S)]
        d.polygon(pts, fill=color)

    hill(0.80, 0.045, 0.4, HILL_FAR)
    hill(0.87, 0.035, 2.2, HILL_NEAR)
    return img.resize((size, size), Image.LANCZOS).convert("RGBA")


def _draw_adaptive_foreground(size: int, mono: bool = False) -> Image.Image:
    S = size * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    # Keep the bike inside the adaptive-icon safe zone (central ~62%).
    if mono:
        draw_bike_layers(d, S, 0.60, 0.50, 0.525, (255, 255, 255), None, 255)
    else:
        draw_bike_layers(d, S, 0.60, 0.50, 0.515, CREAM, NAVY, 255)
    return img.resize((size, size), Image.LANCZOS).convert("RGBA")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    master = _draw_scene(1024, rounded=True)
    master.save(OUT / "icon_1024.png")
    master.resize((512, 512), Image.LANCZOS).save(ROOT / "icon.png")
    master.resize((192, 192), Image.LANCZOS).save(OUT / "launcher_192.png")
    _draw_adaptive_bg(432).save(OUT / "adaptive_background_432.png")
    _draw_adaptive_foreground(432, mono=False).save(OUT / "adaptive_foreground_432.png")
    _draw_adaptive_foreground(432, mono=True).save(OUT / "adaptive_monochrome_432.png")
    print("wrote icon.png and assets/icon/*.png")


if __name__ == "__main__":
    main()
