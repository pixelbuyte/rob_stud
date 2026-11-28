"""Canal Ward - extra tileable textures (stone quay, setts, corrugated metal, containers, tarp, hull) and the
Roblox weather particle sprites (RGBA PNG). Reuses District 09's seeded FFT noise helpers."""
import os

import bpy
import numpy as np

import d09_textures as Tx
from d09_textures import N, fnoise, grid, hexc, lerp, normal_from_height, ridge, save_png, smooth


def tex_quay_stone(seed, base='#7d7a72', rows=6, cols=3):
    """Ashlar blocks: staggered courses, per-block tone, chipped arrises, dark joints, salt/algae streaks."""
    n = N
    u, v = grid(n)
    rng = np.random.default_rng(seed)
    row = np.floor(v * rows)
    yin = v * rows - row
    xb = u * cols + (row % 2) * 0.5
    col = np.floor(xb) % cols
    xin = xb - np.floor(xb)
    bid = (row * cols + col).astype(np.int32)
    tab = rng.standard_normal((rows * cols, 3)).astype(np.float32)
    c = hexc(base)[None, None, :] * (1 + 0.10 * tab[bid, 0])[..., None]
    c = c * (1 + 0.035 * tab[bid, 1][..., None] * np.array([1.0, 0.2, -0.8]))
    ex = np.minimum(xin, 1 - xin) / cols
    ey = np.minimum(yin, 1 - yin) / rows
    edge = np.minimum(ex, ey) * n            # distance to joint in px
    chip = fnoise(n, 1.4, seed + 1)
    joint = 1 - smooth(edge, 2.0 + 2.0 * np.clip(chip, 0, 1), 5.0 + 2.5 * np.clip(chip, 0, 1))
    pit = fnoise(n, 0.8, seed + 2)
    lo = fnoise(n, 2.6, seed + 3)
    c = c * (1 + 0.07 * pit + 0.06 * lo)[..., None]
    rgb = lerp(c, hexc('#3b3935')[None, None], joint)
    st = fnoise(n, 2.2, seed + 4, aniso=(1, 9))
    rgb = lerp(rgb, rgb * np.array([0.62, 0.66, 0.6]), smooth(st, 0.5, 2.2) * 0.6)
    cr = ridge(n, seed + 5, 0.02) * smooth(fnoise(n, 3.0, seed + 6), 0.4, 1.2)
    rgb = rgb * (1 - 0.6 * cr)[..., None]
    h = (1 - joint) * (0.75 + 0.25 * smooth(edge, 3, 14)) + 0.04 * pit - 0.3 * cr
    return rgb, h


def tex_cobble(seed, base='#6f6a63', rows=10, cols=8):
    """Granite setts: domed stones in staggered rows, deep dark gaps (they hold the rain), varied tones."""
    n = N
    u, v = grid(n)
    rng = np.random.default_rng(seed)
    row = np.floor(v * rows)
    yin = v * rows - row
    jitter = rng.uniform(0, 1, rows).astype(np.float32)
    xb = u * cols + jitter[row.astype(np.int32)]
    col = np.floor(xb) % cols
    xin = xb - np.floor(xb)
    bid = (row * cols + col).astype(np.int32)
    tab = rng.standard_normal((rows * cols, 3)).astype(np.float32)
    dx = (xin - 0.5) * 2
    dy = (yin - 0.5) * 2
    r = np.maximum(np.abs(dx) ** 3 + np.abs(dy) ** 3, 0) ** (1 / 3)
    wob = fnoise(n, 1.8, seed + 1) * 0.06
    gap = smooth(r + wob, 0.78, 0.94)
    dome = np.clip(1 - r * r, 0, 1)
    tone = 1 + 0.16 * tab[bid, 0]
    c = hexc(base)[None, None, :] * tone[..., None]
    c = c * (1 + 0.06 * tab[bid, 1][..., None] * np.array([1.0, 0.4, -0.6]))
    gr = fnoise(n, 0.3, seed + 2)
    c = c * (1 + 0.08 * gr)[..., None]
    rgb = lerp(c, hexc('#26241f')[None, None], gap)
    h = dome * (1 - gap) * 0.8 + 0.03 * gr
    return rgb, h


def tex_paving(seed, base='#8a857c', k=3):
    """Large promenade flags (3x3 per tile) with worn edges."""
    n = N
    u, v = grid(n)
    rng = np.random.default_rng(seed)
    fx, fy = (u * k) % 1, (v * k) % 1
    bid = (np.floor(v * k) * k + np.floor(u * k)).astype(np.int32)
    tab = rng.standard_normal((k * k, 2)).astype(np.float32)
    edge = np.minimum(np.minimum(fx, 1 - fx), np.minimum(fy, 1 - fy)) * n / k
    joint = 1 - smooth(edge, 1.5, 4.0)
    lo = fnoise(n, 2.8, seed + 1)
    hi = fnoise(n, 0.6, seed + 2)
    c = hexc(base)[None, None, :] * (1 + 0.07 * tab[bid, 0] + 0.07 * lo + 0.05 * hi)[..., None]
    rgb = lerp(c, hexc('#3d3a35')[None, None], joint * 0.85)
    stain = smooth(fnoise(n, 3.2, seed + 3), 0.8, 1.8)
    rgb = lerp(rgb, rgb * 0.72, stain * 0.7)
    h = (1 - joint) * 0.8 + 0.03 * hi
    return rgb, h


def tex_corrugated(seed, base='#8d9094', waves=10, rust=0.35):
    """Galvanised corrugated sheet: vertical sine ridges, rust runs from the fixings."""
    n = N
    u, v = grid(n)
    wave = 0.5 + 0.5 * np.sin(u * waves * 2 * np.pi)
    rgb, _ = Tx.tex_paint_metal(seed, base, rust=rust, streak=0.7)
    rgb = rgb * (0.86 + 0.2 * wave)[..., None]
    fix = smooth(np.abs(((v * 2) % 1) - 0.5), 0.47, 0.5) * smooth(wave, 0.9, 1.0)
    runs = smooth(fnoise(n, 2.0, seed + 9, aniso=(1, 14)), 0.9, 2.0)
    rgb = lerp(rgb, hexc('#6e4128')[None, None], np.clip(fix + runs * 0.5, 0, 1) * 0.7)
    return rgb, wave


def tex_container(seed, base):
    """Shipping-container side: trapezoidal vertical corrugation, chipped paint, rust bleeding at the bottom."""
    n = N
    u, v = grid(n)
    p = (u * 9) % 1
    trap = np.clip(np.minimum(p, 1 - p) * 5 - 0.6, 0, 1)
    rgb, _ = Tx.tex_paint_metal(seed, base, rust=0.3, streak=0.5)
    rgb = rgb * (0.8 + 0.25 * trap)[..., None]
    chip = smooth(fnoise(n, 1.6, seed + 4), 1.7, 1.9)
    rgb = lerp(rgb, hexc('#5a3a28')[None, None], chip)
    return rgb, trap


def tex_tarp(seed, a='#b03a32', b='#e2dccd', count=6):
    rgb, _ = Tx.tex_stripes(seed, a, b, count=count)
    wr = fnoise(N, 1.4, seed + 3)
    return rgb * (1 + 0.05 * wr)[..., None], 0.5 + 0.2 * wr


def tex_hull(seed, base='#3d5a6c'):
    """Painted clinker planks (horizontal), scuffs."""
    n = N
    u, v = grid(n)
    pl = (v * 8) % 1
    rgb, _ = Tx.tex_paint_metal(seed, base, rust=0.15, streak=0.4)
    rgb = rgb * (0.82 + 0.22 * smooth(pl, 0.0, 0.9))[..., None]
    scuff = smooth(fnoise(n, 1.8, seed + 2), 1.4, 1.9)
    rgb = lerp(rgb, hexc('#c9c2b0')[None, None], scuff * 0.6)
    return rgb, pl


def build_all(out_dir, force=False):
    os.makedirs(out_dir, exist_ok=True)
    jobs = {
        'quay_stone': (lambda: tex_quay_stone(101), 6.0),
        'cobble': (lambda: tex_cobble(102), 7.0),
        'paving': (lambda: tex_paving(103), 4.0),
        'iron_green': (lambda: Tx.tex_paint_metal(104, '#2f4a3e', rust=0.3, streak=0.4), 2.0),
        'corrugated': (lambda: tex_corrugated(105), 6.0),
        'container_red': (lambda: tex_container(106, '#8a3a2c'), 6.0),
        'container_blue': (lambda: tex_container(107, '#2f5873'), 6.0),
        'container_teal': (lambda: tex_container(108, '#3d6e68'), 6.0),
        'tarp_stripe': (lambda: tex_tarp(109), 2.0),
        'boat_hull': (lambda: tex_hull(110), 3.0),
        'crane_yellow': (lambda: Tx.tex_paint_metal(111, '#c99a2a', rust=0.4, streak=0.6), 2.0),
    }
    for name, (fn, strength) in jobs.items():
        col = os.path.join(out_dir, name + '_col.png')
        if not force and os.path.exists(col):
            continue
        rgb, h = fn()
        save_png(col, rgb)
        if h is not None and strength:
            save_png(os.path.join(out_dir, name + '_nrm.png'),
                     normal_from_height(np.asarray(h, np.float32), strength * N / 256.0), 'Non-Color')
        print('[tex]', name, flush=True)


# ------------------------------------------------------------------------------------------------ Roblox sprites
def save_rgba(path, rgba):
    h, w = rgba.shape[:2]
    name = os.path.basename(path)
    img = bpy.data.images.get(name)
    if img:
        bpy.data.images.remove(img)
    img = bpy.data.images.new(name, w, h, alpha=True)
    img.pixels.foreach_set(np.ascontiguousarray(np.clip(rgba, 0, 1)[::-1], dtype=np.float32).ravel())
    img.filepath_raw = path
    img.file_format = 'PNG'
    img.save()
    bpy.data.images.remove(img)


def build_sprites(out_dir):
    """White RGBA sprites (colour is set by the ParticleEmitter): rain streak, splash crown, ripple ring, drip, mist."""
    os.makedirs(out_dir, exist_ok=True)
    out = {}

    def put(name, a):
        rgba = np.ones(a.shape + (4,), np.float32)
        rgba[..., 3] = np.clip(a, 0, 1)
        p = os.path.join(out_dir, name + '.png')
        save_rgba(p, rgba)
        out[name] = p

    # rain streak 64x512: thin bright core, soft falloff, fading head and tail
    H, W = 512, 64
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    xc = np.abs(x - W / 2 + 0.5) / (W / 2)
    t = y / H
    put('rain_streak', np.exp(-(xc / 0.18) ** 2) * np.sin(np.pi * t) ** 0.6 * (0.35 + 0.65 * t))
    # splash crown 256: ring of droplets + low sheet
    S = 256
    y, x = np.mgrid[0:S, 0:S].astype(np.float32)
    cx, cy = (x - S / 2) / (S / 2), (y - S / 2) / (S / 2)
    r = np.sqrt(cx * cx + cy * cy)
    ang = np.arctan2(cy, cx)
    crown = np.exp(-((r - 0.62) / 0.08) ** 2) * (0.55 + 0.45 * np.cos(ang * 9) ** 8)
    drops = np.zeros_like(r)
    rng = np.random.default_rng(5)
    for _ in range(14):
        a = rng.uniform(0, 2 * np.pi)
        rr = rng.uniform(0.7, 0.92)
        px, py = rr * np.cos(a), rr * np.sin(a)
        drops = np.maximum(drops, np.exp(-(((cx - px) ** 2 + (cy - py) ** 2) / 0.0025)))
    put('splash', np.clip(crown + drops, 0, 1) * (r < 1))
    # ripple ring 256 (for puddles, drawn flat)
    ring = np.exp(-((r - 0.8) / 0.05) ** 2) + 0.45 * np.exp(-((r - 0.55) / 0.04) ** 2)
    put('ripple', np.clip(ring, 0, 1) * (r < 1))
    # drip 64x128: teardrop
    H, W = 128, 64
    y, x = np.mgrid[0:H, 0:W].astype(np.float32)
    dx = (x - W / 2 + 0.5) / (W / 2)
    dy = (y - H * 0.7) / (H * 0.3)
    body = np.clip(1 - (dx ** 2 + np.maximum(dy, -3) ** 2 * np.where(dy < 0, 0.12, 1.0)), 0, 1)
    put('drip', body ** 0.5)
    # mist 256: soft noise puff
    m = np.exp(-(r / 0.7) ** 2) * (0.6 + 0.4 * smooth(fnoise(S, 2.6, 9), -1.0, 1.5))
    put('mist', m)
    return out
