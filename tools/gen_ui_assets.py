#!/usr/bin/env python3
"""Generates the transparent "Alto's Odyssey" dusk-glass UI art in assets/ui/.

Run from the project root:  python3 tools/gen_ui_assets.py   (needs Pillow)

Style: translucent frosted circles with a thin white rim and crisp white glyphs,
soft dusk-navy drop shadow, warm amber/coral glass only while pressed.
Touch button PNGs are drawn at 2x display size (TouchScreenButton scale 0.5):
    texture px = 2 * (circle radius + 10 px shadow margin)
"""
from math import cos, sin, radians
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

OUT = Path(__file__).resolve().parent.parent / "assets" / "ui"
SS = 2  # extra supersampling on top of the 2x texture resolution

INK = (255, 255, 255, 245)
RIM = (255, 255, 255, 217)
RIM_PRESSED = (255, 247, 234, 255)
RIM_PRESSED_INNER = (255, 247, 234, 70)
FILL = (255, 255, 255, 33)
SHADOW = (11, 22, 34, 95)
AMBER = (244, 162, 97)    # dusk amber (pedal, steering)
CORAL = (231, 111, 81)    # burnt coral (brake)
GLASS = (255, 255, 255)   # plain glass (reset)


# --------------------------------------------------------------------------- #
# Touch buttons
# --------------------------------------------------------------------------- #
def _thick_polyline(draw, pts, width, color):
    w = max(1, int(round(width)))
    draw.line(pts, fill=color, width=w, joint="curve")
    rad = w / 2.0
    for x, y in pts:
        draw.ellipse([x - rad, y - rad, x + rad, y + rad], fill=color)


def glyph_pedal(draw, c, r, ink):
    """Bold rounded triangle pointing up: go / pedal."""
    pts = [(c + 0.0 * r, c - 0.46 * r), (c - 0.38 * r, c + 0.27 * r), (c + 0.38 * r, c + 0.27 * r)]
    gx = sum(p[0] for p in pts) / 3.0
    gy = sum(p[1] for p in pts) / 3.0
    k = 0.80
    inner = [(gx + (x - gx) * k, gy + (y - gy) * k) for x, y in pts]
    stroke = 0.17 * r
    draw.polygon(inner, fill=ink)
    _thick_polyline(draw, inner + [inner[0]], stroke, ink)


def glyph_brake(draw, c, r, ink):
    """Rounded square: stop / brake."""
    half = 0.34 * r
    draw.rounded_rectangle([c - half, c - half, c + half, c + half], radius=0.11 * r, fill=ink)


def glyph_steer(draw, c, r, ink, direction):
    """Double chevron pointing direction (+1 right, -1 left)."""
    s = float(direction)
    width = 0.145 * r
    for tip_x, wing_x in ((0.34, 0.0), (-0.02, -0.36)):
        pts = [
            (c + wing_x * s * r, c - 0.36 * r),
            (c + tip_x * s * r, c),
            (c + wing_x * s * r, c + 0.36 * r),
        ]
        _thick_polyline(draw, pts, width, ink)


def glyph_shift(draw, c, r, ink, direction):
    """Double chevron pointing up (+1 = upshift) or down (-1 = downshift)."""
    s = float(direction)
    width = 0.15 * r
    for offset in (-0.15, 0.17):
        y = c + offset * s * r
        pts = [
            (c - 0.34 * r, y + 0.16 * s * r),
            (c, y - 0.18 * s * r),
            (c + 0.34 * r, y + 0.16 * s * r),
        ]
        _thick_polyline(draw, pts, width, ink)


def glyph_reset(draw, c, r, ink):
    """Near-full circle with an arrowhead: reset."""
    ring_r = 0.34 * r
    width = 0.135 * r
    start_deg, end_deg = -45.0, 225.0  # gap at the top, arrow climbs clockwise
    box = [c - ring_r, c - ring_r, c + ring_r, c + ring_r]
    draw.arc(box, start_deg, end_deg, fill=ink, width=int(round(width)))
    for deg in (start_deg, end_deg):
        px = c + ring_r * cos(radians(deg))
        py = c + ring_r * sin(radians(deg))
        rad = width / 2.0
        draw.ellipse([px - rad, py - rad, px + rad, py + rad], fill=ink)
    # Arrowhead at the end of the arc, pointing along the clockwise tangent.
    theta = radians(end_deg)
    px, py = c + ring_r * cos(theta), c + ring_r * sin(theta)
    tx, ty = -sin(theta), cos(theta)  # clockwise tangent
    rx, ry = cos(theta), sin(theta)   # outward radial
    base_x, base_y = px - tx * 0.04 * r, py - ty * 0.04 * r
    tip = (px + tx * 0.24 * r, py + ty * 0.24 * r)
    b1 = (base_x + rx * 0.20 * r, base_y + ry * 0.20 * r)
    b2 = (base_x - rx * 0.20 * r, base_y - ry * 0.20 * r)
    draw.polygon([tip, b1, b2], fill=ink)


def glyph_hand(draw, c, r, ink):
    """Pointing hand: index finger sticking up, folded fingers and thumb."""
    # Index finger (raised, upper-left of the palm).
    fx = c - 0.14 * r
    draw.rounded_rectangle([fx - 0.085 * r, c - 0.46 * r, fx + 0.085 * r, c + 0.14 * r],
                           radius=0.085 * r, fill=ink)
    # Three folded knuckles to the right.
    for dx, dy in ((0.075, -0.09), (0.215, 0.00), (0.35, 0.11)):
        draw.rounded_rectangle([c + (dx - 0.08) * r, c + dy * r,
                                c + (dx + 0.08) * r, c + 0.28 * r],
                               radius=0.08 * r, fill=ink)
    # Palm.
    draw.rounded_rectangle([c - 0.23 * r, c - 0.03 * r, c + 0.43 * r, c + 0.36 * r],
                           radius=0.14 * r, fill=ink)
    # Thumb angled out to the left.
    p0 = (c - 0.14 * r, c + 0.17 * r)
    p1 = (c - 0.44 * r, c + 0.03 * r)
    _thick_polyline(draw, [p0, p1], 0.17 * r, ink)
    for x, y in (p0, p1):
        rad = 0.085 * r
        draw.ellipse([x - rad, y - rad, x + rad, y + rad], fill=ink)


def glyph_ride(draw, c, r, ink):
    """Simple side-on bicycle: ride it / get off it."""
    w = max(1, int(round(0.085 * r)))
    hub_r = 0.17 * r
    rear = (c - 0.29 * r, c + 0.17 * r)
    front = (c + 0.29 * r, c + 0.17 * r)
    for hx, hy in (rear, front):
        draw.ellipse([hx - hub_r, hy - hub_r, hx + hub_r, hy + hub_r], outline=ink, width=w)
    seat = (c - 0.10 * r, c - 0.15 * r)
    bb = (c + 0.00 * r, c + 0.17 * r)
    head = (c + 0.21 * r, c - 0.15 * r)
    lw = 0.075 * r
    _thick_polyline(draw, [rear, seat, bb, rear], lw, ink)
    _thick_polyline(draw, [bb, head], lw, ink)
    _thick_polyline(draw, [seat, head], lw, ink)
    _thick_polyline(draw, [head, front], lw, ink)
    _thick_polyline(draw, [seat, (c - 0.21 * r, c - 0.23 * r)], lw, ink)   # saddle
    _thick_polyline(draw, [head, (c + 0.27 * r, c - 0.24 * r), (c + 0.36 * r, c - 0.22 * r)], lw, ink)  # bar


def round_button(slug, radius, glyph, accent, pressed):
    """One state of a circular glass button. radius is in texture px."""
    margin = 10
    size = 2 * radius + 2 * margin
    m = size * SS
    c = m / 2.0
    r = radius * SS

    # Soft drop shadow, offset downward.
    shadow = Image.new("RGBA", (m, m), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    off = 0.035 * r
    sr = r * 0.97
    sd.ellipse([c - sr, c - sr + off, c + sr, c + sr + off], fill=SHADOW)
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=0.05 * r))
    img = Image.alpha_composite(Image.new("RGBA", (m, m), (0, 0, 0, 0)), shadow)

    draw = ImageDraw.Draw(img)
    if pressed:
        alpha = 75 if accent is GLASS else (128 if accent is CORAL else 112)
        fill = accent + (alpha,)
        rim = RIM_PRESSED
        rim_w = 7.0 * SS
        inner_w = 3.0 * SS
    else:
        fill = FILL
        rim = RIM
        rim_w = 5.0 * SS
        inner_w = 0.0

    draw.ellipse([c - r, c - r, c + r, c + r], fill=fill)
    if pressed:
        ir = r * 0.90
        draw.ellipse([c - ir, c - ir, c + ir, c + ir], outline=RIM_PRESSED_INNER, width=int(round(inner_w)))
    rim_r = r - rim_w / 2.0
    draw.ellipse([c - rim_r, c - rim_r, c + rim_r, c + rim_r], outline=rim, width=int(round(rim_w)))

    glyph(draw, c, r, INK)
    img = img.resize((size, size), Image.LANCZOS)
    img.save(OUT / f"{slug}.png")


def build_touch_buttons():
    specs = [
        ("touch_pedal", 170, glyph_pedal, AMBER),
        ("touch_brake", 128, glyph_brake, CORAL),
        ("touch_steer_left", 136, lambda d, c, r, ink: glyph_steer(d, c, r, ink, -1), AMBER),
        ("touch_steer_right", 136, lambda d, c, r, ink: glyph_steer(d, c, r, ink, 1), AMBER),
        ("touch_reset", 84, glyph_reset, GLASS),
        ("touch_interact", 112, glyph_hand, AMBER),
        ("touch_shift_up", 96, lambda d, c, r, ink: glyph_shift(d, c, r, ink, 1), AMBER),
        ("touch_shift_down", 96, lambda d, c, r, ink: glyph_shift(d, c, r, ink, -1), AMBER),
    ]
    for slug, radius, glyph, accent in specs:
        round_button(f"{slug}_normal", radius, glyph, accent, pressed=False)
        round_button(f"{slug}_pressed", radius, glyph, accent, pressed=True)


# --------------------------------------------------------------------------- #
# 9-slice capsule for Theme StyleBoxTexture (generic buttons)
# --------------------------------------------------------------------------- #
def capsule(name, fill, rim, rim_w):
    size = 96
    m = size * SS
    img = Image.new("RGBA", (m, m), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    edge = m - 1
    radius = 22 * SS
    draw.rounded_rectangle([1 * SS, 1 * SS, edge - 1 * SS, edge - 1 * SS], radius=radius, fill=fill)
    draw.rounded_rectangle([1 * SS, 1 * SS, edge - 1 * SS, edge - 1 * SS], radius=radius,
                           outline=rim, width=int(round(rim_w * SS)))
    img.resize((size, size), Image.LANCZOS).save(OUT / f"{name}.png")


def build_capsules():
    capsule("button_normal", FILL, RIM, 2.5)
    capsule("button_hover", (255, 255, 255, 56), RIM, 2.5)
    capsule("button_pressed", AMBER + (120,), RIM_PRESSED, 3.0)
    capsule("button_disabled", (255, 255, 255, 16), (255, 255, 255, 84), 2.5)


# --------------------------------------------------------------------------- #
# v0.2 survival HUD, bag and item art
# --------------------------------------------------------------------------- #
def _round_glass(size, radius, fill, rim, rim_w, shadow=True):
    """Supersampled translucent rounded square with a rim and soft shadow."""
    m = size * SS
    img = Image.new("RGBA", (m, m), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)
    edge = m - 1
    r = radius * SS
    draw.rounded_rectangle([1 * SS, 1 * SS, edge - 1 * SS, edge - 1 * SS], radius=r, fill=fill)
    draw.rounded_rectangle([1 * SS, 1 * SS, edge - 1 * SS, edge - 1 * SS], radius=r,
                           outline=rim, width=int(round(rim_w * SS)))
    return img.resize((size, size), Image.LANCZOS)


def glyph_bolt(draw, c, r, ink):
    """Lightning bolt: stamina."""
    pts = [(0.12, -0.46), (-0.26, 0.06), (-0.02, 0.06), (-0.14, 0.46), (0.28, -0.08), (0.04, -0.08), (0.20, -0.46)]
    draw.polygon([(c + x * r, c + y * r) for x, y in pts], fill=ink)


def glyph_drop(draw, c, r, ink):
    """Water droplet: hydration."""
    pts = [(0.0, -0.46), (0.24, -0.02), (0.30, 0.18), (0.20, 0.38), (0.0, 0.46), (-0.20, 0.38), (-0.30, 0.18), (-0.24, -0.02)]
    draw.polygon([(c + x * r, c + y * r) for x, y in pts], fill=ink)
    draw.ellipse([c - 0.30 * r, c - 0.02 * r, c + 0.32 * r, c + 0.50 * r], fill=ink)
    # small highlight cut-out
    draw.ellipse([c - 0.14 * r, c + 0.10 * r, c - 0.02 * r, c + 0.28 * r], fill=(0, 0, 0, 0))


def glyph_hunger(draw, c, r, ink):
    """Drumstick: hunger."""
    draw.ellipse([c - 0.34 * r, c - 0.42 * r, c + 0.30 * r, c + 0.16 * r], fill=ink)
    _thick_polyline(draw, [(c + 0.12 * r, c - 0.06 * r), (c + 0.38 * r, c + 0.30 * r)], 0.14 * r, ink)
    for dx, dy in ((0.34, 0.18), (0.46, 0.34)):
        bx, by = c + dx * r, c + dy * r
        draw.ellipse([bx - 0.13 * r, by - 0.13 * r, bx + 0.13 * r, by + 0.13 * r], fill=ink)


def glyph_bag(draw, c, r, ink):
    """Backpack / bag: inventory."""
    w = 0.055 * r
    # handle arc
    draw.arc([c - 0.20 * r, c - 0.46 * r, c + 0.20 * r, c + 0.02 * r], 180, 360, fill=ink, width=int(round(w * 1.6)))
    draw.rounded_rectangle([c - 0.34 * r, c - 0.14 * r, c + 0.34 * r, c + 0.40 * r], radius=0.12 * r, outline=ink, width=int(round(w * 1.5)))
    draw.rounded_rectangle([c - 0.16 * r, c + 0.08 * r, c + 0.16 * r, c + 0.24 * r], radius=0.04 * r, fill=ink)


def glyph_wrench(draw, c, r, ink):
    """Wrench: bike status / repair."""
    _thick_polyline(draw, [(c - 0.32 * r, c + 0.32 * r), (c + 0.10 * r, c - 0.10 * r)], 0.18 * r, ink)
    jx, jy = c + 0.20 * r, c - 0.20 * r
    jr = 0.25 * r
    draw.ellipse([jx - jr, jy - jr, jx + jr, jy + jr], fill=ink)
    # Open jaw: cut a notch toward the upper right.
    draw.polygon([(jx + 0.02 * r, jy - 0.02 * r), (jx + 0.34 * r, jy - 0.34 * r),
                  (jx + 0.34 * r, jy - 0.04 * r)], fill=(0, 0, 0, 0))


def glyph_scrap(draw, c, r, ink):
    """Bent cog: scrap."""
    import math
    pts = []
    teeth = 8
    for i in range(teeth * 2):
        ang = 2 * math.pi * i / (teeth * 2)
        rad = (0.46 if i % 2 == 0 else 0.34) * r
        pts.append((c + math.cos(ang) * rad, c + math.sin(ang) * rad))
    draw.polygon(pts, fill=ink)
    draw.ellipse([c - 0.16 * r, c - 0.16 * r, c + 0.16 * r, c + 0.16 * r], fill=(0, 0, 0, 0))


def glyph_berries(draw, c, r, ink):
    """Three berries with a leaf."""
    for bx, by, br in ((-0.20, 0.08, 0.22), (0.18, 0.12, 0.22), (0.0, -0.14, 0.22)):
        draw.ellipse([c + (bx - br) * r, c + (by - br) * r, c + (bx + br) * r, c + (by + br) * r], fill=ink)
    draw.ellipse([c - 0.30 * r, c - 0.44 * r, c + 0.10 * r, c - 0.24 * r], fill=ink)


def glyph_can(draw, c, r, ink):
    """Food can."""
    draw.rounded_rectangle([c - 0.30 * r, c - 0.36 * r, c + 0.30 * r, c + 0.36 * r], radius=0.08 * r, outline=ink, width=int(round(0.10 * r)))
    draw.rectangle([c - 0.22 * r, c - 0.10 * r, c + 0.22 * r, c + 0.04 * r], fill=ink)
    draw.ellipse([c - 0.30 * r, c - 0.44 * r, c + 0.30 * r, c - 0.28 * r], outline=ink, width=int(round(0.08 * r)))


def glyph_bottle(draw, c, r, ink, full=True):
    """Water bottle (full = solid) or empty bottle outline."""
    neck = [(c - 0.11 * r, c - 0.46 * r), (c + 0.11 * r, c - 0.46 * r), (c + 0.11 * r, c - 0.26 * r),
            (c + 0.28 * r, c - 0.06 * r), (c + 0.28 * r, c + 0.40 * r), (c - 0.28 * r, c + 0.40 * r),
            (c - 0.28 * r, c - 0.06 * r), (c - 0.11 * r, c - 0.26 * r)]
    if full:
        draw.polygon(neck, fill=ink)
        draw.ellipse([c - 0.12 * r, c - 0.50 * r, c + 0.12 * r, c - 0.36 * r], fill=ink)
        # highlight stripe
        draw.rectangle([c - 0.16 * r, c + 0.02 * r, c - 0.08 * r, c + 0.28 * r], fill=(0, 0, 0, 0))
    else:
        draw.line(neck + [neck[0]], fill=ink, width=int(round(0.09 * r)), joint="curve")
        draw.rectangle([c - 0.12 * r, c - 0.50 * r, c + 0.12 * r, c - 0.42 * r], fill=ink)
        # dashed water line low inside
        draw.line([(c - 0.20 * r, c + 0.26 * r), (c + 0.20 * r, c + 0.26 * r)], fill=ink, width=int(round(0.07 * r)))


def glyph_wheel(draw, c, r, ink):
    """Bicycle wheel: tyre ring, hub and four spokes."""
    for rad, w in ((0.42, 0.11), (0.09, 0.16)):
        rr = rad * r
        width = max(1, int(round(w * r)))
        draw.ellipse([c - rr, c - rr, c + rr, c + rr], outline=ink, width=width)
    for i in range(4):
        ang = radians(45 + i * 90)
        dx, dy = cos(ang) * 0.38 * r, sin(ang) * 0.38 * r
        draw.line([(c - dx, c - dy), (c + dx, c + dy)], fill=ink, width=max(1, int(round(0.04 * r))))


def glyph_chain(draw, c, r, ink):
    """Two chain links."""
    _thick_polyline(draw, [(c - 0.38 * r, c), (c + 0.38 * r, c)], 0.11 * r, ink)
    for dx in (-0.24, 0.0, 0.24):
        draw.ellipse([c + (dx - 0.17) * r, c - 0.30 * r, c + (dx + 0.17) * r, c + 0.30 * r],
                     outline=ink, width=max(1, int(round(0.09 * r))))


def glyph_brakes(draw, c, r, ink):
    """Disc brake rotor: ring with cut-outs and a hub."""
    rr = 0.44 * r
    draw.ellipse([c - rr, c - rr, c + rr, c + rr], outline=ink, width=int(round(0.10 * r)))
    for i in range(6):
        ang = radians(i * 60)
        px, py = c + cos(ang) * 0.29 * r, c + sin(ang) * 0.29 * r
        draw.ellipse([px - 0.055 * r, py - 0.055 * r, px + 0.055 * r, py + 0.055 * r], fill=ink)
    draw.ellipse([c - 0.13 * r, c - 0.13 * r, c + 0.13 * r, c + 0.13 * r], fill=ink)
    # caliper block
    draw.rounded_rectangle([c + 0.24 * r, c - 0.20 * r, c + 0.46 * r, c + 0.20 * r], radius=0.05 * r, fill=ink)


def glyph_fork(draw, c, r, ink):
    """Fork and frame head tube: two blade legs meeting a crown."""
    _thick_polyline(draw, [(c - 0.26 * r, c + 0.42 * r), (c - 0.20 * r, c - 0.02 * r), (c, c - 0.22 * r)], 0.11 * r, ink)
    _thick_polyline(draw, [(c + 0.26 * r, c + 0.42 * r), (c + 0.20 * r, c - 0.02 * r), (c, c - 0.22 * r)], 0.11 * r, ink)
    _thick_polyline(draw, [(c, c - 0.20 * r), (c, c - 0.44 * r)], 0.16 * r, ink)


def build_survival_assets():
    # Bar capsules (9-slice, 64 x 24 px, margins 11): dark glass track and
    # coloured fills.
    def bar(name, fill, rim, rim_w=1.6):
        w, h = 64, 24
        img = Image.new("RGBA", (w * SS, h * SS), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        r = 11 * SS
        draw.rounded_rectangle([1 * SS, 1 * SS, (w - 1) * SS, (h - 1) * SS], radius=r, fill=fill)
        draw.rounded_rectangle([1 * SS, 1 * SS, (w - 1) * SS, (h - 1) * SS], radius=r,
                               outline=rim, width=int(round(rim_w * SS)))
        img.resize((w, h), Image.LANCZOS).save(OUT / f"{name}.png")
    bar("bar_bg", (11, 22, 34, 175), (255, 255, 255, 130))
    bar("bar_fill_stamina", AMBER + (250,), (255, 244, 220, 255))
    bar("bar_fill_hydration", (111, 192, 238, 245), (226, 244, 255, 255))
    bar("bar_fill_hunger", (242, 153, 106, 245), (255, 232, 214, 255))

    icons = [
        ("icon_stamina", glyph_bolt),
        ("icon_hydration", glyph_drop),
        ("icon_hunger", glyph_hunger),
    ]
    for name, glyph in icons:
        size = 64
        img = Image.new("RGBA", (size * SS, size * SS), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        c = size * SS / 2.0
        glyph(draw, c, c * 0.86, INK)
        img.resize((size, size), Image.LANCZOS).save(OUT / f"{name}.png")

    # Round touch buttons for bag and bike status.
    round_button("touch_bag_normal", 84, glyph_bag, GLASS, pressed=False)
    round_button("touch_bag_pressed", 84, glyph_bag, GLASS, pressed=True)
    round_button("touch_status_normal", 104, glyph_wrench, AMBER, pressed=False)
    round_button("touch_status_pressed", 104, glyph_wrench, AMBER, pressed=True)

    # Glass panel for the inventory (9-slice).
    panel = _round_glass(96, 22, (13, 24, 38, 200), (255, 255, 255, 150), 2.5)
    panel.save(OUT / "panel_glass.png")

    # Item icons: 128 px rounded glass tile with a white glyph and a soft tint.
    items = [
        ("item_scrap", glyph_scrap, (255, 255, 255)),
        ("item_berries", glyph_berries, (231, 111, 140)),
        ("item_canned_food", glyph_can, (244, 162, 97)),
        ("item_water_bottle", lambda d, c, r, ink: glyph_bottle(d, c, r, ink, full=True), (111, 192, 238)),
        ("item_empty_bottle", lambda d, c, r, ink: glyph_bottle(d, c, r, ink, full=False), (255, 255, 255)),
        ("item_part_wheel", glyph_wheel, (190, 200, 212)),
        ("item_part_chain", glyph_chain, (190, 200, 212)),
        ("item_part_brakes", glyph_brakes, (231, 111, 81)),
        ("item_part_fork", glyph_fork, (190, 200, 212)),
    ]
    for name, glyph, tint in items:
        size = 128
        bg = _round_glass(size, 26, (255, 255, 255, 34), (255, 255, 255, 150), 3.0)
        img = Image.new("RGBA", (size * SS, size * SS), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        c = size * SS / 2.0
        glyph(draw, c, c * 0.62, tint + (250,))
        glyph_img = img.resize((size, size), Image.LANCZOS)
        Image.alpha_composite(bg, glyph_img).save(OUT / f"{name}.png")


def build_crosshair_assets():
    """Screen-centre aim dot: white with a subtle dark rim, larger amber while
    a target is active. 28 x 28 transparent PNG, centred in the texture."""
    for name, fill, rim, dot_r, rim_r in [
        ("crosshair_dot", (255, 255, 255, 240), (11, 22, 34, 150), 2.6, 4.1),
        ("crosshair_dot_active", AMBER + (255,), (11, 22, 34, 175), 4.1, 5.6),
    ]:
        size = 28
        ss = 8
        img = Image.new("RGBA", (size * ss, size * ss), (0, 0, 0, 0))
        draw = ImageDraw.Draw(img)
        c = size * ss / 2.0
        rr = rim_r * ss
        draw.ellipse([c - rr, c - rr, c + rr, c + rr], fill=rim)
        dr = dot_r * ss
        draw.ellipse([c - dr, c - dr, c + dr, c + dr], fill=fill)
        img = img.resize((size, size), Image.LANCZOS)
        img.save(OUT / f"{name}.png")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    build_touch_buttons()
    build_capsules()
    build_survival_assets()
    build_crosshair_assets()
    for path in sorted(OUT.glob("*.png")):
        print("wrote", path.relative_to(OUT.parent.parent))


if __name__ == "__main__":
    main()
