#!/usr/bin/env python3
"""Re-colour the CC0 Quaternius Ultimate Stylized Nature textures for this game.

The pack ships flat yellow-lime foliage; this script hue-shifts the leaves to
natural forest greens, adds subtle painted mottling + a darker leaf rim so the
low-poly trees and bushes read with more depth under golden-hour light, and
downscales everything to phone-friendly sizes (512 / 256 px).

Usage (needs Pillow):
    python3 tools/recolour_foliage.py <dir with the pack's original PNGs> [out_dir]
    godot --headless --path . --import

Source files expected in <dir>: PineTree_Leaves.png, Bush_Leaves.png, Grass.png,
PineTree_Bark.png, Rocks.png (from the Quaternius pack / GitHub mirror, see
LICENSES.md). Output goes to assets/cc0/quaternius_nature/tex/ by default.
"""
import colorsys
import math
import os
import sys
from PIL import Image, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_OUT = os.path.join(ROOT, "assets", "cc0", "quaternius_nature", "tex")


def _hash2(i: int, j: int, seed: int) -> float:
    n = (i * 374761393 + j * 668265263 + seed * 1442695041) & 0xFFFFFFFF
    n = ((n ^ (n >> 13)) * 1274126177) & 0xFFFFFFFF
    return ((n ^ (n >> 16)) & 0xFFFF) / 65535.0


def _vnoise(x: float, y: float, seed: int) -> float:
    ix, iy = math.floor(x), math.floor(y)
    fx, fy = x - ix, y - iy
    ux, uy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
    a, b = _hash2(ix, iy, seed), _hash2(ix + 1, iy, seed)
    c, d = _hash2(ix, iy + 1, seed), _hash2(ix + 1, iy + 1, seed)
    return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy


def _fbm(x: float, y: float, seed: int) -> float:
    return (0.52 * _vnoise(x * 0.035, y * 0.035, seed)
            + 0.30 * _vnoise(x * 0.085 + 31.0, y * 0.085 + 17.0, seed + 7)
            + 0.18 * _vnoise(x * 0.21 + 7.0, y * 0.21 + 53.0, seed + 13))


def _save(out_path: str, rgbas: list, size: int) -> None:
    res = Image.new("RGBA", (size, size))
    res.putdata(rgbas)
    res.save(out_path)
    opaque = [p for p in rgbas if p[3] > 128]
    avg = tuple(round(sum(p[k] for p in opaque) / len(opaque) / 255.0, 3) for k in range(3))
    print("%s  avg=%s  %d KB" % (os.path.basename(out_path), avg, os.path.getsize(out_path) // 1024))


def recolour(src_path: str, out_path: str, size: int, hue_fn, sat_scale: float,
             val_scale: float) -> None:
    """Plain HSV recolour (bark, rocks): keeps the original painted detail."""
    src = Image.open(src_path).convert("RGBA").resize((size, size), Image.LANCZOS)
    out = []
    for (r, g, b, a) in src.get_flattened_data():
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        h2 = hue_fn(h, s, v)
        s2 = min(max(s * sat_scale, 0.0), 1.0)
        v2 = min(max(v * val_scale, 0.0), 1.0)
        rr, gg, bb = colorsys.hsv_to_rgb(h2 % 1.0, s2, v2)
        out.append((int(rr * 255 + 0.5), int(gg * 255 + 0.5), int(bb * 255 + 0.5), a))
    _save(out_path, out, size)


def enrich(src_path: str, out_path: str, size: int, hue_fn, sat_scale: float,
           val_scale: float, seed: int, rim: float, contrast: float, hshift: float) -> None:
    """Foliage recolour + mottled value/saturation noise + darker silhouette rim."""
    src = Image.open(src_path).convert("RGBA").resize((size, size), Image.LANCZOS)
    eroded = list(src.getchannel("A").filter(ImageFilter.MinFilter(5)).get_flattened_data())
    out = []
    for idx, (r, g, b, a) in enumerate(src.get_flattened_data()):
        if a <= 8:
            out.append((0, 0, 0, 0))
            continue
        x, y = idx % size, idx // size
        h, s, v = colorsys.rgb_to_hsv(r / 255.0, g / 255.0, b / 255.0)
        h2 = hue_fn(h, s, v)
        m = _fbm(float(x), float(y), seed)
        v2 = v * val_scale * (1.0 + contrast * (m - 0.5))
        s2 = s * sat_scale * (1.0 - 0.10 * (m - 0.5))
        edge = eroded[idx] / 255.0
        v2 *= rim + (1.0 - rim) * edge
        rr, gg, bb = colorsys.hsv_to_rgb(
            (h2 + hshift * (m - 0.5)) % 1.0,
            min(max(s2, 0.0), 1.0),
            min(max(v2, 0.0), 1.0))
        out.append((int(rr * 255 + 0.5), int(gg * 255 + 0.5), int(bb * 255 + 0.5), a))
    _save(out_path, out, size)


def pine_hue(h: float, s: float, v: float) -> float:
    # Lime-yellow needles (saturated) -> deep forest green; keep branch browns.
    if s > 0.30:
        return 0.325 + (0.22 - min(h, 0.30)) * 0.30
    return h


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 1
    src_dir = sys.argv[1]
    out_dir = sys.argv[2] if len(sys.argv) > 2 else DEFAULT_OUT
    os.makedirs(out_dir, exist_ok=True)

    enrich(os.path.join(src_dir, "PineTree_Leaves.png"), os.path.join(out_dir, "pinetree_leaves.png"),
           512, pine_hue, 0.70, 0.64, 3, rim=0.66, contrast=0.46, hshift=0.03)
    enrich(os.path.join(src_dir, "Bush_Leaves.png"), os.path.join(out_dir, "bush_leaves.png"),
           512, lambda h, s, v: 0.285 + (0.24 - min(h, 0.30)) * 0.40, 0.46, 0.50, 11,
           rim=0.60, contrast=0.52, hshift=0.03)
    enrich(os.path.join(src_dir, "Grass.png"), os.path.join(out_dir, "grass.png"),
           512, lambda h, s, v: 0.225 + (0.20 - min(h, 0.28)) * 0.50, 0.74, 0.74, 23,
           rim=0.74, contrast=0.36, hshift=0.02)
    recolour(os.path.join(src_dir, "PineTree_Bark.png"), os.path.join(out_dir, "pinetree_bark.png"),
             256, lambda h, s, v: h, 0.90, 1.02)
    recolour(os.path.join(src_dir, "Rocks.png"), os.path.join(out_dir, "rocks.png"),
             256, lambda h, s, v: h, 0.85, 1.04)
    return 0


if __name__ == "__main__":
    sys.exit(main())
