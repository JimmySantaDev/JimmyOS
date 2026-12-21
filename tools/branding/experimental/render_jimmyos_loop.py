#!/usr/bin/env python3
"""JimmyOS wordmark loops: frosted ice lettering, no orb.

The wordmark is built once, at twice the GIF size, then reduced:

    purple ice letters (bevel, cracks, inner rim, gloss)
    + clear icicles hanging from the letter bottoms
    + snow caps on every top surface
    + a Santa hat on the final S

Each frame then adds the moving parts on top of that still:
a gloss sweep across the ice, twinkles on the snow, a drop of melt
water on two icicles, and falling snow inside the wordmark's box.

Outputs (GIF89a, 1672x1254, transparency index 0, 30 ms) go to `out/`:

- `jimmyos_ice_loop.gif`           135 frames, the boot splash
- `jimmyos_ice_progress_loop.gif`   90 frames, the resize / OTA lockup
- `JimmyOS-Base.png`               the still wordmark (palette pin)

Copy both GIFs to `package/system/nextui/res/branding/` and run
`python3 scripts/rasterize-zlyme-branding.py` from the repository root.
The splash and progress loops share one still, so the switch between
them does not jump.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

from gif89a import encode_gif89a

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
FONT = HERE / "fonts" / "Fredoka-Bold.ttf"

TEXT = "JimmyOS"
# GIF canvas. Same height as the Zlyme loops, but 4:3 like the screen,
# so the wide wordmark is not shrunk to fit a square.
GW, GH = 1672, 1254
SS = 2               # supersample for the still
CW, CH = GW * SS, GH * SS
WORD_W = 0.78        # wordmark width as a share of the canvas
TRACK = 0.035        # letter spacing, share of the font size
BG = np.array([5, 6, 8], dtype=np.float32)

SPLASH_FRAMES = 135  # 4.5 s at 30 FPS, like the slime loop
PROGRESS_FRAMES = 90  # 3.0 s at 30 FPS, like the stars loop

# Purple ice
ICE_DEEP = np.array([46, 14, 112], dtype=np.float32)
ICE_MID = np.array([132, 70, 226], dtype=np.float32)
ICE_LIGHT = np.array([206, 176, 255], dtype=np.float32)
ICE_EDGE = np.array([236, 224, 255], dtype=np.float32)
OUTLINE = np.array([16, 8, 38], dtype=np.float32)
GLOW = np.array([120, 70, 230], dtype=np.float32)
# Clear icicles (not purple)
ICICLE_CORE = np.array([214, 240, 255], dtype=np.float32)
ICICLE_BODY = np.array([150, 205, 240], dtype=np.float32)
ICICLE_DEEP = np.array([70, 130, 190], dtype=np.float32)
ICICLE_LINE = np.array([14, 30, 58], dtype=np.float32)
# Snow
SNOW_LIT = np.array([252, 253, 255], dtype=np.float32)
SNOW_SHADE = np.array([176, 194, 236], dtype=np.float32)
SNOW_DEEP = np.array([120, 140, 205], dtype=np.float32)
# Santa hat
HAT_RED = np.array([206, 24, 44], dtype=np.float32)
HAT_DARK = np.array([104, 6, 22], dtype=np.float32)
HAT_HI = np.array([255, 96, 104], dtype=np.float32)
FUR_LIT = np.array([255, 255, 255], dtype=np.float32)
FUR_SHADE = np.array([196, 204, 228], dtype=np.float32)

LIGHT = np.array([-0.42, -0.62, 0.66], dtype=np.float32)
LIGHT /= np.linalg.norm(LIGHT)
HALF = LIGHT + np.array([0.0, 0.0, 1.0], dtype=np.float32)
HALF /= np.linalg.norm(HALF)


# --------------------------------------------------------------------------
# small helpers


def _edt(mask: np.ndarray) -> np.ndarray:
    from scipy import ndimage as ndi

    return ndi.distance_transform_edt(mask).astype(np.float32)


def _blur(a: np.ndarray, sigma: float) -> np.ndarray:
    from scipy import ndimage as ndi

    return ndi.gaussian_filter(a.astype(np.float32), sigma)


def _dilate(mask: np.ndarray, r: float) -> np.ndarray:
    return _edt(~mask) <= r


def _noise(shape: tuple[int, int], sigma: float, seed: int) -> np.ndarray:
    rng = np.random.default_rng(seed)
    n = _blur(rng.random(shape, dtype=np.float32), sigma)
    n -= n.min()
    return n / max(float(n.max()), 1e-6)


def _fbm(shape: tuple[int, int], base: float, seed: int, octaves: int = 4) -> np.ndarray:
    acc = np.zeros(shape, dtype=np.float32)
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        acc += amp * _noise(shape, base / (2**o), seed + o)
        tot += amp
        amp *= 0.5
    return acc / tot


def _shade_height(h: np.ndarray, k: float) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Diffuse, specular and facing (nz) from a height field."""
    gy, gx = np.gradient(h * k)
    nz = 1.0 / np.sqrt(gx * gx + gy * gy + 1.0)
    nx, ny = -gx * nz, -gy * nz
    diff = np.clip(nx * LIGHT[0] + ny * LIGHT[1] + nz * LIGHT[2], 0.0, 1.0)
    spec = np.clip(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0.0, 1.0)
    return diff, spec, nz


def _mix(a: np.ndarray, b: np.ndarray, t: np.ndarray) -> np.ndarray:
    return a + (b - a) * t[..., None]


def _voronoi_edges(shape: tuple[int, int], cell: float, seed: int) -> np.ndarray:
    """F2 - F1 distance for a crack pattern, computed at 1/4 size."""
    from scipy.spatial import cKDTree

    h, w = shape
    q = 4
    hh, ww = h // q, w // q
    rng = np.random.default_rng(seed)
    n = int(hh * ww / (cell / q) ** 2)
    pts = rng.random((max(n, 8), 2)) * np.array([ww, hh])
    yy, xx = np.mgrid[0:hh, 0:ww]
    d, _ = cKDTree(pts).query(np.c_[xx.ravel(), yy.ravel()], k=2)
    gap = (d[:, 1] - d[:, 0]).reshape(hh, ww).astype(np.float32)
    im = Image.fromarray(gap).resize((w, h), Image.Resampling.BILINEAR)
    return np.asarray(im, dtype=np.float32) * q


# --------------------------------------------------------------------------
# geometry


class Layout:
    """Letter masks and per-letter boxes on the supersampled canvas."""

    def __init__(self) -> None:
        probe = ImageFont.truetype(str(FONT), 1000)
        widths = [probe.getlength(ch) for ch in TEXT]
        total = sum(widths) + TRACK * 1000 * (len(TEXT) - 1)
        size = int(1000 * (CW * WORD_W) / total)
        self.font = ImageFont.truetype(str(FONT), size)
        self.size = size
        track = TRACK * size
        widths = [self.font.getlength(ch) for ch in TEXT]
        total = sum(widths) + track * (len(TEXT) - 1)
        asc, desc = self.font.getmetrics()
        x = (CW - total) / 2.0
        # Baseline a little below centre; the hat and snow sit above,
        # the icicles and the y below. Final centring happens on the bbox.
        y = CH * 0.5 - asc * 0.62
        img = Image.new("L", (CW, CH), 0)
        dr = ImageDraw.Draw(img)
        self.boxes: list[tuple[str, float, float, np.ndarray]] = []
        for ch, w in zip(TEXT, widths):
            one = Image.new("L", (CW, CH), 0)
            ImageDraw.Draw(one).text((x, y), ch, font=self.font, fill=255)
            m = np.asarray(one) > 127
            self.boxes.append((ch, x, x + w, m))
            dr.text((x, y), ch, font=self.font, fill=255)
            x += w + track
        self.mask = np.asarray(img) > 127
        d = _edt(self.mask)
        self.stroke = float(np.percentile(d[self.mask], 99.5)) * 2.0
        self.baseline = y + asc


# --------------------------------------------------------------------------
# parts


def ice_letters(L: Layout) -> tuple[np.ndarray, np.ndarray]:
    m = L.mask
    d = _edt(m)
    r = L.stroke * 0.5
    t = np.clip(d / r, 0.0, 1.0)
    h = _blur(np.sqrt(t) * (0.85 + 0.15 * t), 1.5 * SS)
    diff, spec, nz = _shade_height(h, r * 1.25)

    shape = m.shape
    frost = _fbm(shape, 18.0 * SS, 11)
    depth = np.clip(t * 1.1 - 0.15 * frost, 0.0, 1.0)

    col = _mix(ICE_MID, ICE_DEEP, depth * 0.75)
    col = _mix(col, ICE_LIGHT, np.clip(diff - 0.35, 0.0, 1.0) * 1.1)
    # Fresnel: ice goes pale toward the edges.
    fres = np.clip(1.0 - nz, 0.0, 1.0) ** 1.6
    col = _mix(col, ICE_EDGE, fres * 0.55)

    # Cracks inside the ice: thin bright lines with a dark shoulder.
    gap = _voronoi_edges(shape, 70.0 * SS, 21)
    wob = (_noise(shape, 6.0 * SS, 22) - 0.5) * 3.0 * SS
    g = gap + wob
    crack = np.exp(-((g / (1.2 * SS)) ** 2))
    shoulder = np.exp(-((g / (4.0 * SS)) ** 2)) - crack
    inside = np.clip((t - 0.12) / 0.25, 0.0, 1.0)
    col = col * (1.0 - 0.28 * (shoulder * inside)[..., None])
    col = _mix(col, ICE_EDGE, crack * inside * 0.5)

    # Fine frost speckle.
    sp = _noise(shape, 0.9 * SS, 31)
    speck = np.clip((sp - 0.80) * 6.0, 0.0, 1.0) * inside
    col = _mix(col, ICE_EDGE, speck * 0.6)

    # Bright inner rim, like the slime lettering's lit lip.
    rim = np.exp(-(((d - 0.16 * r) / (0.07 * r)) ** 2))
    col = _mix(col, ICE_EDGE, rim * np.clip(diff * 1.3, 0.0, 1.0) * 0.55)

    # Gloss: one tight highlight, one broad sheen.
    col = col + (spec**70)[..., None] * 255.0 * 0.95
    col = col + (spec**12)[..., None] * np.array([90, 70, 120], np.float32) * 0.5
    return np.clip(col, 0, 255), h


def icicles(L: Layout, seed: int = 5) -> tuple[np.ndarray, list[tuple[float, float]]]:
    """Mask of tapered icicles under the letter bottoms, and their tips."""
    rng = np.random.default_rng(seed)
    m = L.mask
    below = np.zeros_like(m)
    below[:-1] = m[1:]
    bottom = m & ~below
    img = Image.new("L", (CW, CH), 0)
    dr = ImageDraw.Draw(img)
    tips: list[tuple[float, float]] = []
    st = L.stroke
    per = {"J": 3, "i": 2, "m": 4, "y": 1, "O": 4, "S": 3}
    for ch, x0, x1, lm in L.boxes:
        lb = bottom & lm
        ys, xs = np.where(lb)
        if xs.size == 0:
            continue
        # Only edges that face down near the bottom of this letter's body
        # (skip the y's tail, use its arms; skip the J's top bar).
        lowest = ys.max()
        if ch == "y":
            arm = ys < L.baseline - st * 0.2
            ys, xs = ys[arm], xs[arm]
            if xs.size == 0:
                continue
            lowest = ys.max()
        keep = ys >= lowest - st * 0.55
        ys, xs = ys[keep], xs[keep]
        order = np.argsort(xs)
        ys, xs = ys[order], xs[order]
        n = per.get(ch, 2)
        span = xs.max() - xs.min()
        picks = []
        for k in range(n):
            target = xs.min() + span * (k + 0.5) / n + rng.uniform(-0.12, 0.12) * span / n
            j = int(np.argmin(np.abs(xs - target)))
            picks.append((float(xs[j]), float(ys[j])))
        for px, py in picks:
            length = st * rng.uniform(0.75, 1.65)
            w = st * rng.uniform(0.13, 0.20)
            bend = rng.uniform(-0.06, 0.06) * length
            pts_l, pts_r = [], []
            steps = 24
            for s in range(steps + 1):
                u = s / steps
                # Tapered profile with two soft ridges, like refrozen drips.
                prof = (1.0 - u) ** 1.15 * (1.0 + 0.10 * np.sin(u * np.pi * 3.0))
                cx = px + bend * u * u
                cy = py - st * 0.08 + u * length
                pts_l.append((cx - w * prof, cy))
                pts_r.append((cx + w * prof, cy))
            dr.polygon(pts_l + pts_r[::-1], fill=255)
            tips.append((px + bend, py - st * 0.08 + length))
    mask = np.asarray(img.filter(ImageFilter.GaussianBlur(0.8 * SS))) > 110
    return mask, tips


def icicle_color(mask: np.ndarray) -> np.ndarray:
    d = _edt(mask)
    r = max(float(d.max()), 1.0)
    t = np.clip(d / (r * 0.9), 0.0, 1.0)
    h = _blur(np.sqrt(t), 1.0 * SS)
    diff, spec, nz = _shade_height(h, r * 1.4)
    col = _mix(ICICLE_DEEP, ICICLE_BODY, np.clip(diff * 1.2, 0.0, 1.0))
    # Clear core runs down the middle.
    col = _mix(col, ICICLE_CORE, np.clip((t - 0.45) / 0.4, 0.0, 1.0) * 0.6)
    fres = np.clip(1.0 - nz, 0.0, 1.0) ** 1.5
    col = _mix(col, ICICLE_CORE, fres * 0.35)
    col = col + (spec**55)[..., None] * 255.0
    streak = _noise(mask.shape, 1.2 * SS, 41)
    streak = np.asarray(
        Image.fromarray((streak * 255).astype(np.uint8)).resize(
            (mask.shape[1] // 8, mask.shape[0]), Image.Resampling.BILINEAR
        ).resize((mask.shape[1], mask.shape[0]), Image.Resampling.BILINEAR),
        dtype=np.float32,
    ) / 255.0
    col = col * (0.92 + 0.12 * streak[..., None])
    return np.clip(col, 0, 255)


def snow_caps(L: Layout, hat_zone: np.ndarray, seed: int = 9) -> np.ndarray:
    """Lumpy snow sitting on every upward-facing edge."""
    m = L.mask
    st = L.stroke
    h, w = m.shape
    rng = np.random.default_rng(seed)
    base = rng.random(w).astype(np.float32)
    from scipy import ndimage as ndi

    prof = ndi.gaussian_filter1d(base, st * 0.22)
    prof = (prof - prof.min()) / max(float(prof.max() - prof.min()), 1e-6)
    thick = st * (0.16 + 0.24 * prof)  # per-column snow depth
    kmax = int(thick.max()) + 1
    snow = np.zeros_like(m)
    up = m.copy()
    for k in range(1, kmax + 1):
        up = np.zeros_like(m)
        up[:-k] = m[k:]
        band = up & ~m & (k <= thick)[None, :]
        snow |= band
    # Settle into the letter a little so there is no gap.
    sink = int(st * 0.07)
    down = np.zeros_like(m)
    down[sink:] = snow[:-sink]
    snow |= down & m
    # Soften into rounded drifts, then add a few overhang lumps.
    snow = _blur(snow, st * 0.045) > 0.5
    ys, xs = np.where(snow & ~_dilate(m, 1) & (_blur(snow, 3) < 0.6))
    if xs.size:
        for i in rng.choice(xs.size, min(40, xs.size), replace=False):
            rr = st * rng.uniform(0.04, 0.08)
            yy, xx = ys[i], xs[i]
            y0, y1 = int(max(0, yy - rr)), int(min(h, yy + rr + 1))
            x0, x1 = int(max(0, xx - rr)), int(min(w, xx + rr + 1))
            gy, gx = np.mgrid[y0:y1, x0:x1]
            snow[y0:y1, x0:x1] |= (gy - yy) ** 2 + (gx - xx) ** 2 <= rr * rr
    snow &= ~hat_zone
    return snow


def snow_color(snow: np.ndarray, letters: np.ndarray, st: float) -> np.ndarray:
    d = _edt(snow)
    t = np.clip(d / (st * 0.14), 0.0, 1.0)
    bumps = _fbm(snow.shape, 5.0 * SS, 51, 3)
    h = _blur(np.sqrt(t) + 0.10 * bumps, 1.2 * SS)
    diff, spec, nz = _shade_height(h, st * 0.25)
    col = _mix(SNOW_SHADE, SNOW_LIT, np.clip(diff * 1.25 - 0.05, 0.0, 1.0))
    # Contact shadow where snow sits on ice.
    near = _blur(letters & ~snow, 2.5 * SS)
    col = _mix(col, SNOW_DEEP, np.clip(near * 1.4, 0.0, 1.0) * 0.55)
    col = col + (spec**40)[..., None] * 40.0
    glit = _noise(snow.shape, 0.6 * SS, 57)
    col = _mix(col, SNOW_LIT, np.clip((glit - 0.86) * 9.0, 0.0, 1.0))
    return np.clip(col, 0, 255)


class Hat:
    """Santa hat over the final S: cone, fur band and pom-pom."""

    def __init__(self, L: Layout) -> None:
        ch, x0, x1, lm = L.boxes[-1]
        ys, xs = np.where(lm)
        top, bot = ys.min(), ys.max()
        left, right = xs.min(), xs.max()
        w = right - left
        cx = (left + right) / 2.0
        ang = np.deg2rad(-14.0)
        ca, sa = np.cos(ang), np.sin(ang)

        def rot(px: float, py: float, ox: float, oy: float) -> tuple[float, float]:
            dx, dy = px - ox, py - oy
            return ox + dx * ca - dy * sa, oy + dx * sa + dy * ca

        band_cy = top + w * 0.10
        ox, oy = cx, band_cy
        bw, bh = w * 0.62, w * 0.17

        # Cone: from the band up, flopping over to the right.
        cone = Image.new("L", (CW, CH), 0)
        pts = []
        steps = 40
        tip = (cx + w * 0.95, top - w * 0.30)
        ctrl = (cx + w * 0.10, top - w * 1.05)
        for s in range(steps + 1):
            u = s / steps
            # Left edge: band-left -> control -> tip (quadratic Bezier)
            p0 = (cx - bw * 0.92, band_cy - bh * 0.3)
            bx = (1 - u) ** 2 * p0[0] + 2 * (1 - u) * u * ctrl[0] + u * u * tip[0]
            by = (1 - u) ** 2 * p0[1] + 2 * (1 - u) * u * ctrl[1] + u * u * tip[1]
            pts.append(rot(bx, by, ox, oy))
        for s in range(steps, -1, -1):
            u = s / steps
            p0 = (cx + bw * 0.92, band_cy - bh * 0.3)
            c2 = (cx + w * 0.55, top - w * 0.55)
            t2 = (tip[0] - w * 0.02, tip[1] + w * 0.10)
            bx = (1 - u) ** 2 * p0[0] + 2 * (1 - u) * u * c2[0] + u * u * t2[0]
            by = (1 - u) ** 2 * p0[1] + 2 * (1 - u) * u * c2[1] + u * u * t2[1]
            pts.append(rot(bx, by, ox, oy))
        ImageDraw.Draw(cone).polygon(pts, fill=255)
        self.cone = np.asarray(cone.filter(ImageFilter.GaussianBlur(1.0 * SS))) > 120

        # Fur band: a fluffy rounded bar.
        band = Image.new("L", (CW, CH), 0)
        bpts = []
        for s in range(72):
            th = 2 * np.pi * s / 72
            # Superellipse for a soft bar.
            c, si = np.cos(th), np.sin(th)
            px = cx + bw * np.sign(c) * abs(c) ** 0.45
            py = band_cy + bh * np.sign(si) * abs(si) ** 0.8
            bpts.append(rot(px, py, ox, oy))
        ImageDraw.Draw(band).polygon(bpts, fill=255)
        fluff = _noise((CH, CW), 2.2 * SS, 61)
        b = _blur(np.asarray(band) > 127, 2.0 * SS)
        self.band = (b + (fluff - 0.5) * 0.55) > 0.5

        # Pom-pom at the tip.
        tx, ty = rot(tip[0], tip[1] + w * 0.04, ox, oy)
        pr = w * 0.19
        yy, xx = np.mgrid[0:CH, 0:CW]
        dd = np.hypot(xx - tx, yy - ty) / pr
        fl = _noise((CH, CW), 1.8 * SS, 67)
        self.pom = (1.0 - dd + (fl - 0.5) * 0.45) > 0.0
        self.pom_c = (tx, ty, pr)
        self.cone &= ~self.band
        self.mask = self.cone | self.band | self.pom
        # Keep snow off the S top under the hat.
        self.zone = _dilate(self.mask, w * 0.05) | (
            (yy < top + w * 0.28) & (xx > left - w * 0.1) & (xx < right + w * 0.1)
        )
        self.w = w
        self.rot = (ca, sa)

    def color(self) -> np.ndarray:
        w = self.w
        col = np.zeros((CH, CW, 3), dtype=np.float32)
        # Velvet cone.
        d = _edt(self.cone)
        t = np.clip(d / (w * 0.22), 0.0, 1.0)
        h = _blur(np.sqrt(t), 2.0 * SS)
        diff, spec, nz = _shade_height(h, w * 0.30)
        nap = _fbm((CH, CW), 3.0 * SS, 71, 3)
        red = _mix(HAT_DARK, HAT_RED, np.clip(diff * 1.25 - 0.05, 0.0, 1.0))
        red = _mix(red, HAT_HI, np.clip((spec**8) * 0.8, 0.0, 1.0))
        # Velvet sheen at grazing angles.
        red = _mix(red, HAT_HI, np.clip(1.0 - nz, 0.0, 1.0) ** 2 * 0.35)
        red = red * (0.90 + 0.16 * nap[..., None])
        # Two soft folds along the flop.
        yy, xx = np.mgrid[0:CH, 0:CW].astype(np.float32)
        tx, ty, pr = self.pom_c
        ang = np.arctan2(yy - ty, xx - tx)
        fold = 0.5 + 0.5 * np.sin(ang * 9.0 + np.hypot(xx - tx, yy - ty) / (w * 0.09))
        red = red * (0.86 + 0.14 * fold[..., None])
        col[self.cone] = red[self.cone]
        # Fur.
        for part, sigma in ((self.band, 0.12), (self.pom, 0.16)):
            d = _edt(part)
            t = np.clip(d / (w * sigma), 0.0, 1.0)
            tuft = _fbm((CH, CW), 1.6 * SS, 81 + int(sigma * 100), 3)
            h = _blur(np.sqrt(t) + 0.22 * tuft, 1.2 * SS)
            diff, spec, nz = _shade_height(h, w * 0.18)
            fur = _mix(FUR_SHADE, FUR_LIT, np.clip(diff * 1.3 - 0.05, 0.0, 1.0))
            fur = fur * (0.90 + 0.12 * tuft[..., None])
            col[part] = fur[part]
        # Shadow of the band on the cone.
        sh = _blur(self.band, 3.0 * SS)
        shift = np.zeros_like(sh)
        shift[: -int(2 * SS)] = sh[int(2 * SS) :]
        col[self.cone] *= (1.0 - 0.35 * np.clip(shift[self.cone], 0, 1))[..., None]
        return np.clip(col, 0, 255)


# --------------------------------------------------------------------------
# still


class Still:
    def __init__(self) -> None:
        L = Layout()
        self.L = L
        print(f"layout font={L.size}px stroke={L.stroke:.0f}px (x{SS})")
        hat = Hat(L)
        ice_mask, tips = icicles(L)
        ice_mask &= ~L.mask
        snow = snow_caps(L, hat.zone)
        snow &= ~hat.mask

        letters_rgb, _ = ice_letters(L)
        icicle_rgb = icicle_color(ice_mask)
        snow_rgb = snow_color(snow, L.mask, L.stroke)
        hat_rgb = hat.color()

        body = L.mask | ice_mask | snow | hat.mask
        outline_r = L.stroke * 0.045
        outline = _dilate(body, outline_r)
        glow = _blur(_dilate(body, outline_r), L.stroke * 0.12) * 0.55

        rgb = np.zeros((CH, CW, 3), dtype=np.float32) + BG
        rgb = rgb + (GLOW - BG) * glow[..., None]
        # Icicles take a cold navy outline; the rest uses the purple one.
        ol_col = np.where(_dilate(ice_mask, outline_r * 1.5)[..., None], ICICLE_LINE, OUTLINE)
        rgb[outline] = ol_col[outline]
        for part, col in ((L.mask, letters_rgb), (ice_mask, icicle_rgb), (snow, snow_rgb), (hat.mask, hat_rgb)):
            soft = np.clip(_blur(part, 0.7 * SS), 0.0, 1.0)
            soft = np.where(part, np.maximum(soft, 0.5), soft) * part
            rgb = rgb * (1.0 - soft[..., None]) + col * soft[..., None]
        # Alpha: everything the glow reaches is opaque; the rest is empty.
        vis = (glow > 0.035) | outline
        alpha = np.where(vis, 255.0, 0.0)

        # Reduce to the GIF size and centre the wordmark.
        big = np.dstack([np.clip(rgb, 0, 255), alpha]).astype(np.uint8)
        im = Image.fromarray(big, "RGBA").resize((GW, GH), Image.Resampling.LANCZOS)
        a = np.asarray(im)
        ys, xs = np.where(a[..., 3] >= 128)
        dx = int(round(GW / 2 - (xs.min() + xs.max()) / 2))
        dy = int(round(GH / 2 - (ys.min() + ys.max()) / 2))
        canvas = Image.new("RGBA", (GW, GH), (0, 0, 0, 0))
        canvas.paste(im, (dx, dy))
        arr = np.array(canvas, dtype=np.float32)
        arr[..., 3] = np.where(arr[..., 3] >= 128, 255.0, 0.0)
        arr[arr[..., 3] == 0, :3] = 0.0
        self.rgba = arr

        def small(mask: np.ndarray) -> np.ndarray:
            m = Image.fromarray((mask * 255).astype(np.uint8)).resize((GW, GH), Image.Resampling.BILINEAR)
            c = Image.new("L", (GW, GH), 0)
            c.paste(m, (dx, dy))
            return np.asarray(c, dtype=np.float32) / 255.0

        self.ice = small(L.mask)
        self.snow = small(snow)
        self.word = small(body)
        self.tips = [((x / SS) + dx, (y / SS) + dy) for x, y in tips]
        ys, xs = np.where(self.rgba[..., 3] > 0)
        self.box = (int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1)
        sys_, sxs = np.where(self.snow > 0.6)
        rng = np.random.default_rng(97)
        pick = rng.choice(sxs.size, 14, replace=False)
        self.twinkles = [(float(sxs[i]), float(sys_[i]), rng.uniform(0, 1), rng.uniform(5, 9)) for i in pick]
        iys, ixs = np.where(self.ice > 0.9)
        pick = rng.choice(ixs.size, 6, replace=False)
        self.twinkles += [(float(ixs[i]), float(iys[i]), rng.uniform(0, 1), rng.uniform(5, 8)) for i in pick]
        print(f"still box={self.box} tips={len(self.tips)}")


# --------------------------------------------------------------------------
# frames


def _disc(
    arr: np.ndarray, x: float, y: float, r: float, col: np.ndarray, a: float, clip: tuple[int, int, int, int]
) -> None:
    # Stay inside the opaque motion box: a pixel painted outside it
    # could never be cleared again (see Motion.base).
    cx0, cy0, cx1, cy1 = clip
    x0, x1 = int(max(cx0, x - r - 2)), int(min(cx1, x + r + 3))
    y0, y1 = int(max(cy0, y - r - 2)), int(min(cy1, y + r + 3))
    if x0 >= x1 or y0 >= y1:
        return
    gy, gx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    cov = np.clip(r + 0.5 - np.hypot(gx - x, gy - y), 0.0, 1.0) * a
    sub = arr[y0:y1, x0:x1]
    under = np.where(sub[..., 3:4] > 0, sub[..., :3], BG)
    sub[..., :3] = under * (1 - cov[..., None]) + col * cov[..., None]
    sub[..., 3] = np.where(cov > 0.35, 255.0, sub[..., 3])


def _star(arr: np.ndarray, x: float, y: float, size: float, a: float) -> None:
    if a <= 0.02:
        return
    h, w = arr.shape[:2]
    r = int(size * 2.2) + 2
    x0, x1 = int(max(0, x - r)), int(min(w, x + r + 1))
    y0, y1 = int(max(0, y - r)), int(min(h, y + r + 1))
    gy, gx = np.mgrid[y0:y1, x0:x1].astype(np.float32)
    dx, dy = np.abs(gx - x), np.abs(gy - y)
    ray = np.exp(-dy / 0.9) * np.clip(1 - dx / (size * 2.2), 0, 1) + np.exp(-dx / 0.9) * np.clip(
        1 - dy / (size * 2.2), 0, 1
    )
    core = np.exp(-(dx * dx + dy * dy) / (size * 0.35) ** 2)
    v = np.clip((ray + core) * a, 0.0, 1.0)
    sub = arr[y0:y1, x0:x1]
    on = sub[..., 3] > 0
    v = v * on
    sub[..., :3] = sub[..., :3] * (1 - v[..., None]) + np.array([255, 255, 255], np.float32) * v[..., None]


class Motion:
    def __init__(self, still: Still, n: int, snow_cycles: int, flakes: int, glints: int, seed: int) -> None:
        self.s = still
        self.n = n
        self.glints = glints
        rng = np.random.default_rng(seed)
        x0, y0, x1, y1 = still.box
        pad = 18
        self.area = (x0 - pad, y0 - pad, x1 + pad, y1 + pad)
        ax0, ay0, ax1, ay1 = self.area
        hgt = ay1 - ay0
        self.flakes = []
        for _ in range(flakes):
            r = rng.choice([2.2, 3.0, 3.8, 4.8], p=[0.35, 0.3, 0.22, 0.13])
            self.flakes.append(
                dict(
                    x=rng.uniform(ax0 + 8, ax1 - 8),
                    y=rng.uniform(0, hgt),
                    cyc=int(rng.choice([1, 2]) * snow_cycles),
                    r=float(r),
                    sway=rng.uniform(3, 9),
                    ph=rng.uniform(0, 2 * np.pi),
                    front=rng.random() < 0.4,
                )
            )
        self.hgt = hgt
        # GIF frames here use disposal 1 with index 0 meaning "keep the
        # previous pixel", so a pixel can never go back to transparent.
        # Snow and drips move, so their box is opaque canvas colour.
        # It composites to the same #050608 the rasterizer paints.
        self.base = still.rgba.copy()
        box = self.base[ay0:ay1, ax0:ax1]
        empty = box[..., 3] == 0
        box[empty, :3] = BG
        box[empty, 3] = 255.0
        tips = sorted(still.tips, key=lambda p: p[1])[-6:]
        rng.shuffle(tips)
        self.drips = [(tips[0], 0.05), (tips[1], 0.55)]
        diag = (np.mgrid[0:GH, 0:GW][1] + np.mgrid[0:GH, 0:GW][0] * 0.55).astype(np.float32)
        self.diag = diag
        self.dmin = float(diag[still.ice > 0.5].min())
        self.dmax = float(diag[still.ice > 0.5].max())

    def frame(self, i: int) -> np.ndarray:
        s = self.s
        t = i / self.n
        arr = self.base.copy()
        ax0, ay0, ax1, ay1 = self.area

        # Snow behind the wordmark.
        for f in self.flakes:
            if f["front"]:
                continue
            self._flake(arr, f, t, behind=True)

        # Gloss sweep across the ice (glints per loop).
        u = (t * self.glints) % 1.0
        if u < 0.42:
            pos = self.dmin - 120 + (self.dmax - self.dmin + 240) * (u / 0.42)
            band = np.exp(-(((self.diag - pos) / 34.0) ** 2)) + 0.35 * np.exp(
                -(((self.diag - pos + 70) / 14.0) ** 2)
            )
            k = (band * s.ice * 0.55)[..., None]
            arr[..., :3] = arr[..., :3] * (1 - k) + np.array([246, 238, 255], np.float32) * k

        # Twinkles on snow and ice.
        for x, y, ph, size in s.twinkles:
            a = np.sin(np.pi * ((t * 2 + ph) % 1.0)) ** 8
            _star(arr, x, y, size, a)

        # Melt water forming and falling off two icicles.
        for (tx, ty), start in self.drips:
            v = (t - start) % 1.0
            col = np.array([214, 240, 255], np.float32)
            if v < 0.55:
                r = 1.2 + 3.4 * (v / 0.55)
                _disc(arr, tx, ty + r * 0.6, r, col, 1.0, self.area)
            elif v < 0.75:
                w = (v - 0.55) / 0.2
                y = ty + 3 + w * w * (ay1 - ty)
                _disc(arr, tx, y, 3.6, col, (1.0 - 0.3 * w) * min(1.0, (ay1 - y) / 20.0), self.area)

        # Snow in front.
        for f in self.flakes:
            if f["front"]:
                self._flake(arr, f, t, behind=False)
        return arr

    def _flake(self, arr: np.ndarray, f: dict, t: float, behind: bool) -> None:
        ax0, ay0, ax1, ay1 = self.area
        y = ay0 + (f["y"] + f["cyc"] * self.hgt * t) % self.hgt
        x = f["x"] + f["sway"] * np.sin(2 * np.pi * f["cyc"] * t + f["ph"])
        x = min(max(x, ax0 + f["r"] + 1), ax1 - f["r"] - 1)
        if behind and self.s.word[int(min(y, GH - 1)), int(x)] > 0.2:
            return
        col = np.array([238, 242, 255], np.float32)
        # Fade in at the top of the box and out at the bottom.
        edge = min(y - ay0, ay1 - y) / 24.0
        _disc(arr, x, y, f["r"], col, 0.95 * float(np.clip(edge, 0.0, 1.0)), self.area)


def render(still: Still, n: int, dest: Path, snow_cycles: int, flakes: int, glints: int, seed: int) -> None:
    mo = Motion(still, n, snow_cycles, flakes, glints, seed)
    frames = []
    for i in range(n):
        frames.append(Image.fromarray(np.clip(mo.frame(i), 0, 255).astype(np.uint8), "RGBA"))
        if i % 15 == 0 or i + 1 == n:
            print(f"{dest.stem} {i + 1}/{n}")
    encode_gif89a(frames, dest, palette_base=OUT / "JimmyOS-Base.png")


def main() -> None:
    OUT.mkdir(exist_ok=True)
    still = Still()
    Image.fromarray(np.clip(still.rgba, 0, 255).astype(np.uint8), "RGBA").save(OUT / "JimmyOS-Base.png")
    print(f"wrote {OUT / 'JimmyOS-Base.png'}")
    render(still, SPLASH_FRAMES, OUT / "jimmyos_ice_loop.gif", 1, 46, 1, 101)
    render(still, PROGRESS_FRAMES, OUT / "jimmyos_ice_progress_loop.gif", 2, 70, 2, 202)


if __name__ == "__main__":
    main()
