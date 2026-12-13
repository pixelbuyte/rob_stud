"""BLACKLINE creator-slash VFX textures (Blender 5.2, headless, procedural numpy -> PNG, no external images).

    blender.exe --background --factory-startup --python-exit-code 1 ^
        --python blackline/blender/vfx/slash_vfx.py -- [--seed N]

Output, in blackline/assets/vfx/slash/:
  crack_01..04.png        512 RGBA  dark fracture decals: branching cracks radiating from a straight cut line (along U,
                                    through the centre); near-black cores, soft dusty alpha falloff, transparent outside
  crack_hot_01..02.png    512 RGBA  the SAME crack geometry as crack_01 / crack_02 with glowing cores (white-hot at the cut
                                    line, cooling to dark char at the branch tips): cross-fade hot -> cold as a cut cools
  cut_glow.png            256 RGBA  hot centre line along U fading to every edge (cut-face overlay)
  slash_trail.png        1024x128   blade streak along U: white-hot core, crimson (220,20,50) falloff, tapered ends
  dust_puff.png           256 RGBA  soft grey puff         ash_puff.png  256 RGBA  dark grey puff
  spark.png                64 RGBA  bright point + horizontal streak
  ember.png                64 RGBA  warm dot
  lava_blob.png           128 RGBA  glowing orange-red blob with darker crust spots
  vfx.json                          sizes, intended Roblox use, hot -> cold pairing
  renders/vfx_sheet.png             contact sheet (numpy composite of the saved PNGs, read back from disk)
Images are straight (non-premultiplied) alpha; RGB is defined under transparent pixels (no dark fringes when filtered).
Deterministic: the same --seed gives byte-identical PNGs.
"""
import json
import math
import sys
import traceback
from pathlib import Path

import bpy
import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUT = REPO / "blackline" / "assets" / "vfx" / "slash"
SEED = 7331

CRIMSON = np.array([220, 20, 50], np.float32) / 255.0
HOT = np.array([255, 190, 120], np.float32) / 255.0
WHITE_HOT = np.array([1.0, 0.97, 0.90], np.float32)


def log(msg):
    print(f"[slash_vfx] {msg}", flush=True)


# ======================================================================================================================
# Image IO (Blender images, straight alpha)
# ======================================================================================================================
def save_png(arr, path):
    """arr: H x W x 4 float in 0..1, row 0 = top of the image."""
    arr = np.clip(np.asarray(arr, np.float32), 0.0, 1.0)
    h, w = arr.shape[:2]
    im = bpy.data.images.new(path.stem, w, h, alpha=True)
    im.alpha_mode = "STRAIGHT"
    im.pixels.foreach_set(np.ascontiguousarray(arr[::-1]).ravel())
    im.filepath_raw = str(path)
    im.file_format = "PNG"
    im.save()
    bpy.data.images.remove(im)
    return arr


def load_png(path):
    im = bpy.data.images.load(str(path), check_existing=False)
    w, h = im.size
    a = np.empty(w * h * 4, np.float32)
    im.pixels.foreach_get(a)
    depth, channels = im.depth, im.channels
    bpy.data.images.remove(im)
    return a.reshape(h, w, 4)[::-1].copy(), depth, channels


# ======================================================================================================================
# Small numpy toolbox
# ======================================================================================================================
def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def value_noise(rng, h, w, cells_y, cells_x=None):
    cells_x = cells_x or cells_y
    g = rng.random((cells_y + 1, cells_x + 1)).astype(np.float32)
    ys = (np.arange(h) + 0.5) / h * cells_y
    xs = (np.arange(w) + 0.5) / w * cells_x
    y0 = np.minimum(ys.astype(int), cells_y - 1)
    x0 = np.minimum(xs.astype(int), cells_x - 1)
    fy = ys - y0
    fx = xs - x0
    fy = (fy * fy * (3 - 2 * fy))[:, None]
    fx = (fx * fx * (3 - 2 * fx))[None, :]
    a = g[y0][:, x0]
    b = g[y0][:, x0 + 1]
    c = g[y0 + 1][:, x0]
    d = g[y0 + 1][:, x0 + 1]
    return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy


def fbm(rng, h, w, base=4, octaves=4, gain=0.5):
    out = np.zeros((h, w), np.float32)
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        out += amp * value_noise(rng, h, w, base * 2 ** o)
        tot += amp
        amp *= gain
    return out / tot


def ramp(t, stops):
    """Piecewise-linear colour ramp. stops: [(pos, (r,g,b)), ...] sorted by pos."""
    t = np.clip(t, 0.0, 1.0)
    pos = np.array([p for p, _ in stops], np.float32)
    cols = np.array([c for _, c in stops], np.float32)
    out = np.empty(t.shape + (3,), np.float32)
    for ch in range(3):
        out[..., ch] = np.interp(t, pos, cols[:, ch])
    return out


def rgba(rgb, alpha):
    return np.concatenate([rgb, alpha[..., None]], -1).astype(np.float32)


def grid(h, w):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    return yy + 0.5, xx + 0.5


# ======================================================================================================================
# Crack decals: a straight cut line plus recursive random-walk fracture branches, rasterised as distance fields
# ======================================================================================================================
class Crack:
    """Segments: (x0, y0, x1, y1, width_px, strength, heat). Heat 1 = on the cut line, decays along each branch."""

    def __init__(self, rng, size=512):
        self.rng = rng
        self.size = size
        self.c = size / 2.0
        self.rmax = 0.47 * size
        self.segs = []

    def cut_line(self, length, angle=0.0, w=3.2, offset=(0.0, 0.0)):
        cx, cy = self.c + offset[0], self.c + offset[1]
        dx, dy = math.cos(angle), math.sin(angle)
        n = 40
        pts = [(cx + dx * length * (i / n - 0.5), cy + dy * length * (i / n - 0.5)) for i in range(n + 1)]
        for i in range(n):
            t = (i + 0.5) / n
            wi = 0.9 + (w - 0.9) * math.sin(math.pi * t) ** 0.6
            self.segs.append((*pts[i], *pts[i + 1], wi, 1.0, 1.0))
        self.line = (cx, cy, dx, dy, length, angle)

    def point_on_line(self, t):
        cx, cy, dx, dy, length, _ = self.line
        return cx + dx * length * (t - 0.5), cy + dy * length * (t - 0.5)

    def grow(self, x, y, ang, w, length, depth=0, dist0=0.0, fork_p=0.10, decay=0.90, heat_len=70.0,
             wobble=0.10, pull=0.30, kink=0.28):
        """Angular fracture: long straight steps, small wobble, occasional sharp kinks, few forks."""
        rng = self.rng
        base = ang
        travelled = 0.0
        while travelled < length and w > 0.42:
            step = rng.uniform(9.0, 22.0)
            ang += rng.normal(0.0, wobble) + pull * (base - ang)
            if rng.random() < kink:
                ang += (1.0 if rng.random() < 0.5 else -1.0) * rng.uniform(0.35, 0.7)
            nx, ny = x + math.cos(ang) * step, y + math.sin(ang) * step
            if math.hypot(nx - self.c, ny - self.c) > self.rmax:
                break
            remain = length - travelled
            s = min(1.0, 0.3 + remain / 30.0)
            heat = math.exp(-(dist0 + travelled) / heat_len)
            self.segs.append((x, y, nx, ny, w, s, heat))
            if depth < 2 and rng.random() < fork_p:
                side = 1.0 if rng.random() < 0.5 else -1.0
                self.grow(nx, ny, ang + side * rng.uniform(0.45, 0.95), w * 0.7, remain * rng.uniform(0.35, 0.7),
                          depth + 1, dist0 + travelled, fork_p * 0.7, decay, heat_len, wobble, pull, kink)
            x, y = nx, ny
            travelled += step
            w *= decay

    def branches(self, n, side_bias=0.5, lmin=50, lmax=150, wmin=1.4, wmax=2.6, spread=0.85, lean=1.1, t0=0.08,
                 t1=0.92, **kw):
        rng = self.rng
        _, _, _, _, _, angle = self.line
        for _ in range(n):
            t = rng.uniform(t0, t1)
            x, y = self.point_on_line(t)
            side = 1.0 if rng.random() < side_bias else -1.0
            a = angle + side * math.pi / 2 + rng.uniform(-spread, spread) * 0.6 + side * (t - 0.5) * lean * -1.0
            self.grow(x, y, a, rng.uniform(wmin, wmax), rng.uniform(lmin, lmax), **kw)

    def end_fans(self, n_each, lmin=40, lmax=120, wmin=1.2, wmax=2.2, **kw):
        rng = self.rng
        _, _, _, _, _, angle = self.line
        for end, sgn in ((0.0, -1.0), (1.0, 1.0)):
            x, y = self.point_on_line(end)
            for k in range(n_each):
                a = angle + (0 if sgn > 0 else math.pi) + rng.uniform(-1.3, 1.3)
                self.grow(x, y, a, rng.uniform(wmin, wmax), rng.uniform(lmin, lmax), **kw)

    def hairlines(self, n, lmin=12, lmax=40):
        rng = self.rng
        _, _, _, _, _, angle = self.line
        for _ in range(n):
            t = rng.uniform(0.05, 0.95)
            x, y = self.point_on_line(t)
            side = 1.0 if rng.random() < 0.5 else -1.0
            a = angle + side * math.pi / 2 + rng.uniform(-1.0, 1.0)
            self.grow(x, y, a, rng.uniform(0.9, 1.25), rng.uniform(lmin, lmax), depth=2, fork_p=0.0)

    def raster(self):
        H = W = self.size
        cov = np.zeros((H, W), np.float32)     # core coverage (x strength)
        cen = np.zeros((H, W), np.float32)     # centre-weighted heat (white-hot at the core of hot lines)
        hot = np.zeros((H, W), np.float32)     # coverage x heat
        halo = np.zeros((H, W), np.float32)    # soft dusty falloff
        ghalo = np.zeros((H, W), np.float32)   # glow falloff (x heat)
        for (x0, y0, x1, y1, w, s, h) in self.segs:
            hw = 0.5 * w
            sig = 2.2 * w + 2.0
            pad = int(math.ceil(2.6 * sig + hw + 2))
            xa, xb = max(0, int(min(x0, x1)) - pad), min(W, int(max(x0, x1)) + pad + 1)
            ya, yb = max(0, int(min(y0, y1)) - pad), min(H, int(max(y0, y1)) + pad + 1)
            if xa >= xb or ya >= yb:
                continue
            yy, xx = np.mgrid[ya:yb, xa:xb].astype(np.float32)
            yy += 0.5
            xx += 0.5
            dx, dy = x1 - x0, y1 - y0
            l2 = dx * dx + dy * dy + 1e-9
            t = np.clip(((xx - x0) * dx + (yy - y0) * dy) / l2, 0.0, 1.0)
            d = np.hypot(xx - (x0 + t * dx), yy - (y0 + t * dy))
            if hw >= 0.5:
                c = np.clip(hw + 0.5 - d, 0.0, 1.0)
            else:
                c = np.clip(1.0 - d, 0.0, 1.0) * (2.0 * hw)
            c *= s
            g = s * np.exp(-(d / sig) ** 2)
            ce = h * np.clip(1.0 - d / (hw + 0.8), 0.0, 1.0) ** 0.7
            sl = (slice(ya, yb), slice(xa, xb))
            np.maximum(cov[sl], c, out=cov[sl])
            np.maximum(cen[sl], ce, out=cen[sl])
            np.maximum(hot[sl], c * h, out=hot[sl])
            np.maximum(halo[sl], g, out=halo[sl])
            np.maximum(ghalo[sl], g * h, out=ghalo[sl])
        return dict(cov=cov, cen=cen, hot=hot, halo=halo, ghalo=ghalo)


def crack_cold(f, rng):
    cov, halo = f["cov"], f["halo"]
    core_col = np.array([0.045, 0.040, 0.036], np.float32)
    dust_col = np.array([0.13, 0.12, 0.11], np.float32)
    halo_a = 0.30 * halo
    alpha = np.maximum(cov, halo_a)
    k = np.where(alpha > 1e-4, cov / np.maximum(alpha, 1e-4), 0.0)[..., None]
    rgb = dust_col * (1 - k) + core_col * k
    return rgba(rgb, alpha)


def crack_hot(f, rng):
    cov, cen, hot, ghalo = f["cov"], f["cen"], f["hot"], f["ghalo"]
    heat = np.where(cov > 1e-4, hot / np.maximum(cov, 1e-4), 0.0)
    t = np.clip(0.55 * heat + 0.5 * cen, 0.0, 1.0)
    core_rgb = ramp(t, [(0.0, (0.07, 0.035, 0.03)), (0.25, (0.45, 0.07, 0.02)), (0.5, (0.95, 0.36, 0.06)),
                        (0.75, tuple(HOT)), (1.0, tuple(WHITE_HOT))])
    glow_a = 0.55 * ghalo
    glow_rgb = ramp(np.clip(ghalo * 1.2, 0, 1), [(0.0, (0.60, 0.10, 0.03)), (1.0, (1.0, 0.50, 0.16))])
    dust_a = 0.22 * f["halo"] * (1.0 - np.clip(ghalo * 3, 0, 1))
    alpha = np.maximum(np.maximum(cov, glow_a), dust_a)
    wc = cov
    wg = glow_a * (1 - cov)
    wd = dust_a * (1 - cov) * (1 - glow_a)
    tot = np.maximum(wc + wg + wd, 1e-4)[..., None]
    rgb = (core_rgb * wc[..., None] + glow_rgb * wg[..., None]
           + np.array([0.12, 0.10, 0.09], np.float32) * wd[..., None]) / tot
    rgb = np.where(alpha[..., None] > 1e-4, rgb, np.array([0.6, 0.12, 0.04], np.float32))
    return rgba(rgb, alpha)


CRACK_VARIANTS = {
    # id: (description, builder)
    1: "balanced: medium cracks on both sides, a few forks",
    2: "long and sparse: fewer, longer cracks with more forks",
    3: "one-sided: cut line above centre, heavy cracking below it",
    4: "short cut with radiating fans at both ends",
}


def build_crack(variant, seed):
    rng = np.random.default_rng(seed * 100 + variant)
    ck = Crack(rng)
    if variant == 1:
        ck.cut_line(0.84 * ck.size, angle=0.0)
        ck.branches(14, 0.5, 50, 150, wmin=2.0, wmax=3.0)
        ck.hairlines(8)
    elif variant == 2:
        ck.cut_line(0.86 * ck.size, angle=0.0, w=3.4)
        ck.branches(8, 0.5, 120, 230, wmin=2.2, wmax=3.2, fork_p=0.2)
        ck.hairlines(6)
    elif variant == 3:
        ck.cut_line(0.82 * ck.size, angle=0.0, offset=(0, -0.12 * ck.size))
        ck.branches(13, 0.85, 70, 200, wmin=2.0, wmax=3.0, fork_p=0.14)
        ck.hairlines(12, 10, 30)
    else:
        ck.cut_line(0.52 * ck.size, angle=0.0, w=3.0)
        ck.branches(7, 0.5, 40, 110, wmin=1.8, wmax=2.8, t0=0.15, t1=0.85)
        ck.end_fans(5, 60, 160, wmin=1.8, wmax=2.8, fork_p=0.14)
        ck.hairlines(6)
    return ck


# ======================================================================================================================
# Glows, trail, puffs, particles
# ======================================================================================================================
def make_cut_glow(rng, size=256):
    yy, xx = grid(size, size)
    v = (yy - size / 2) / (size / 2)
    u = xx / size
    flick = 0.88 + 0.12 * value_noise(rng, 1, size, 1, 10)[0][None, :]
    core = np.exp(-(v / 0.035) ** 2)
    mid = np.exp(-(v / 0.16) ** 2)
    wide = np.exp(-(v / 0.42) ** 2)
    ends = smoothstep(0.0, 0.2, u) * smoothstep(1.0, 0.8, u)
    I = np.clip(core * 1.0 + mid * 0.6 + wide * 0.32, 0, 1) * ends * flick
    rgb = ramp(I, [(0.0, (0.60, 0.10, 0.04)), (0.3, (0.95, 0.40, 0.10)), (0.6, tuple(HOT)), (0.9, tuple(WHITE_HOT)),
                   (1.0, (1.0, 1.0, 0.97))])
    alpha = np.clip(I * 1.15, 0, 1) ** 0.9
    edge = smoothstep(1.0, 0.86, np.abs(v))
    return rgba(rgb, alpha * edge)


def make_slash_trail(rng, w=1024, h=128):
    yy, xx = grid(h, w)
    u = xx / w
    v = (yy - h / 2) / (h / 2)
    a, b = 0.9, 1.8                               # beta-like taper, peak at u = a / (a + b) = 0.33
    T = (u ** a) * ((1 - u) ** b)
    up = a / (a + b)
    T = T / ((up ** a) * ((1 - up) ** b))
    T = np.clip(T, 0, 1)
    core_w = 0.085 * T + 1e-3
    glow_w = 0.46 * T + 1e-3
    core = np.exp(-(v / core_w) ** 2) * np.sqrt(T)
    streak = 0.72 + 0.28 * value_noise(rng, h, 1, 22, 1)[:, :1]           # speed lines constant along U
    breakup = 0.78 + 0.22 * fbm(rng, h, w, base=6, octaves=3)
    tail = 1.0 - 0.35 * smoothstep(0.55, 1.0, u) * (1 - breakup)
    glow = np.exp(-(np.abs(v) / glow_w) ** 1.3) * np.sqrt(T) * streak * tail
    alpha = np.clip(core * 1.2 + glow * 1.3, 0, 1) * smoothstep(1.0, 0.82, np.abs(v))
    crim_rgb = ramp(np.clip(glow * 1.1, 0, 1), [(0.0, (0.50, 0.02, 0.10)), (0.6, tuple(CRIMSON)),
                                                (1.0, (1.0, 0.30, 0.38))])
    k = np.clip(core * 1.4, 0, 1)[..., None]
    rgb = crim_rgb * (1 - k) + np.array([1.0, 0.98, 0.98], np.float32) * k
    rgb = np.where(alpha[..., None] > 1e-3, rgb, CRIMSON)
    return rgba(rgb, alpha)


def make_puff(rng, size, dark):
    yy, xx = grid(size, size)
    u = xx / size - 0.5
    v = yy / size - 0.5
    dens = np.zeros((size, size), np.float32)
    nb = 7
    for k in range(nb):
        a = 2 * math.pi * k / nb + rng.uniform(-0.4, 0.4)
        r0 = rng.uniform(0.04, 0.16) if k else 0.0
        cx, cy = r0 * math.cos(a), r0 * math.sin(a) + 0.03
        rad = rng.uniform(0.13, 0.21)
        dens = np.maximum(dens, np.exp(-(((u - cx) ** 2 + (v - cy) ** 2) / rad ** 2) * 1.6))
    n = fbm(rng, size, size, base=5, octaves=4)
    wisp = 0.45 if dark else 0.32
    d = dens + wisp * (n - 0.5)
    r = np.hypot(u, v)
    a = smoothstep(0.30, 0.72, d) * smoothstep(0.5, 0.36, r)
    # fake top-left key light: brighter where density falls off toward the light
    sh = 6
    lit = np.clip(0.55 + 2.2 * (d - np.roll(np.roll(d, sh, 0), sh, 1)), 0, 1)
    lit = 0.6 * lit + 0.4 * smoothstep(0.35, -0.3, v + u * 0.5)
    if dark:
        rgb = ramp(lit, [(0.0, (0.10, 0.095, 0.09)), (1.0, (0.33, 0.315, 0.30))])
        a = a * 0.88
    else:
        rgb = ramp(lit, [(0.0, (0.50, 0.48, 0.46)), (1.0, (0.86, 0.84, 0.80))])
        a = a * 0.92
    return rgba(rgb, a)


def make_spark(rng, size=64):
    yy, xx = grid(size, size)
    dx = xx - size / 2
    dy = yy - size / 2
    r = np.hypot(dx, dy)
    I = (np.exp(-(dx / 15.0) ** 2 - (dy / 1.7) ** 2) + np.exp(-(r / 3.2) ** 2)
         + 0.35 * np.exp(-(dx / 1.5) ** 2 - (dy / 7.5) ** 2) + 0.35 * np.exp(-(r / 9.0) ** 2))
    I = np.clip(I, 0, 1) * smoothstep(size / 2, size / 2 - 5, np.maximum(np.abs(dx), np.abs(dy)))
    rgb = ramp(I, [(0.0, (1.0, 0.55, 0.18)), (0.5, (1.0, 0.82, 0.55)), (0.85, (1.0, 0.97, 0.9)), (1.0, (1, 1, 1))])
    return rgba(rgb, I)


def make_ember(rng, size=64):
    yy, xx = grid(size, size)
    r = np.hypot(xx - size / 2, yy - size / 2)
    core = np.exp(-(r / 4.8) ** 2)
    halo = 0.6 * np.exp(-(r / 12.5) ** 2)
    I = np.clip(core + halo, 0, 1) * smoothstep(size / 2, size / 2 - 4, r)
    rgb = ramp(np.clip(core * 1.2, 0, 1), [(0.0, (1.0, 0.40, 0.07)), (0.5, (1.0, 0.66, 0.30)), (1.0, (1.0, 0.93, 0.74))])
    return rgba(rgb, I)


def make_lava_blob(rng, size=128):
    yy, xx = grid(size, size)
    dx = (xx - size / 2) / (size / 2)
    dy = (yy - size / 2) / (size / 2)
    r = np.hypot(dx, dy)
    th = np.arctan2(dy, dx)
    R = 0.74 + sum(rng.uniform(0.02, 0.05) * np.sin(k * th + rng.uniform(0, 2 * math.pi)) for k in (2, 3, 5, 7))
    inside = smoothstep(R + 0.035, R - 0.035, r)
    t = np.clip(1.0 - r / R, 0, 1)
    n = fbm(rng, size, size, base=4, octaves=3)
    heat = np.clip(t * 0.9 + 0.25 * (n - 0.5) + 0.1, 0, 1)
    rgb = ramp(heat, [(0.0, (0.62, 0.08, 0.03)), (0.35, (0.95, 0.30, 0.05)), (0.7, (1.0, 0.58, 0.14)),
                      (1.0, (1.0, 0.88, 0.52))])
    # crust plates: Voronoi cells, ~45 % of them dark, shrunk so glowing seams stay between them
    pts = rng.uniform(-0.8, 0.8, (30, 2))
    d = np.stack([np.hypot(dx - p[0], dy - p[1]) for p in pts], 0)
    order = np.argsort(d, 0)
    f1 = np.take_along_axis(d, order[:1], 0)[0]
    f2 = np.take_along_axis(d, order[1:2], 0)[0]
    cell = order[0]
    crusty = rng.random(len(pts)) < 0.4
    plate = smoothstep(0.07, 0.15, f2 - f1) * crusty[cell] * smoothstep(0.2, 0.45, r / R)
    crust_rgb = ramp(n, [(0.0, (0.10, 0.04, 0.03)), (1.0, (0.28, 0.08, 0.04))])
    p = plate[..., None] * 0.85
    rgb = rgb * (1 - p) + crust_rgb * p
    halo = 0.5 * np.exp(-((np.maximum(r - R, 0)) / 0.12) ** 2) * (r > R)
    alpha = np.maximum(inside, halo) * smoothstep(1.0, 0.92, r)
    out_rgb = np.array([0.95, 0.30, 0.06], np.float32)
    rgb = np.where(inside[..., None] > 0.01, rgb, out_rgb)
    return rgba(rgb, alpha)


# ======================================================================================================================
# Contact sheet (built from the PNGs read back from disk)
# ======================================================================================================================
def checker(h, w, c0, c1, cell=16):
    yy, xx = np.mgrid[0:h, 0:w]
    m = ((yy // cell + xx // cell) % 2).astype(np.float32)[..., None]
    return np.array(c0, np.float32) * (1 - m) + np.array(c1, np.float32) * m


def over(bg, img):
    a = img[..., 3:4]
    return bg * (1 - a) + img[..., :3] * a


def upscale(img, k):
    return np.repeat(np.repeat(img, k, 0), k, 1) if k > 1 else img


def contact_sheet(files, path):
    LIGHT = ((0.60, 0.60, 0.59), (0.70, 0.70, 0.69))
    DARK = ((0.06, 0.06, 0.07), (0.10, 0.10, 0.11))
    cell, gut = 256, 16
    rows = [
        [("crack_01", LIGHT), ("crack_02", LIGHT), ("crack_03", LIGHT), ("crack_04", LIGHT)],
        [("crack_hot_01", DARK), ("crack_hot_02", DARK), ("cut_glow", DARK), ("dust_puff", LIGHT)],
        [("spark", DARK), ("ember", DARK), ("lava_blob", DARK), ("ash_puff", LIGHT)],
    ]
    W = 4 * cell + 5 * gut
    H = 3 * cell + 128 + 5 * gut
    sheet = np.zeros((H, W, 3), np.float32) + 0.03
    for r, row in enumerate(rows):
        for c, (name, bgc) in enumerate(row):
            img = files[name]
            k = max(1, cell // img.shape[0])
            img = upscale(img, k)
            if img.shape[0] > cell:
                s = img.shape[0] // cell
                img = img[::s, ::s]
            y0, x0 = gut + r * (cell + gut), gut + c * (cell + gut)
            bg = checker(cell, cell, *bgc)
            sheet[y0:y0 + cell, x0:x0 + cell] = over(bg, img)
    trail = files["slash_trail"]
    y0 = gut + 3 * (cell + gut)
    tw = W - 2 * gut
    tr = trail[:, :: max(1, trail.shape[1] // tw)][:, :tw] if trail.shape[1] > tw else trail
    sheet[y0:y0 + tr.shape[0], gut:gut + tr.shape[1]] = over(checker(tr.shape[0], tr.shape[1], *DARK), tr)
    save_png(np.concatenate([sheet, np.ones(sheet.shape[:2] + (1,), np.float32)], -1), path)
    return sheet.shape


# ======================================================================================================================
def main(argv):
    seed = SEED
    if "--seed" in argv:
        seed = int(argv[argv.index("--seed") + 1])
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "renders").mkdir(exist_ok=True)
    written = {}

    def put(name, arr):
        p = OUT / f"{name}.png"
        written[name] = save_png(arr, p)
        log(f"wrote {p.name} {arr.shape[1]}x{arr.shape[0]}")

    fields = {}
    for v in (1, 2, 3, 4):
        ck = build_crack(v, seed)
        fields[v] = ck.raster()
        log(f"crack_{v:02d}: {len(ck.segs)} segments")
        put(f"crack_{v:02d}", crack_cold(fields[v], None))
    for v in (1, 2):
        put(f"crack_hot_{v:02d}", crack_hot(fields[v], None))
    put("cut_glow", make_cut_glow(np.random.default_rng(seed + 11)))
    put("slash_trail", make_slash_trail(np.random.default_rng(seed + 12)))
    put("dust_puff", make_puff(np.random.default_rng(seed + 13), 256, dark=False))
    put("spark", make_spark(np.random.default_rng(seed + 14)))
    put("ember", make_ember(np.random.default_rng(seed + 15)))
    put("lava_blob", make_lava_blob(np.random.default_rng(seed + 16)))
    put("ash_puff", make_puff(np.random.default_rng(seed + 17), 256, dark=True))

    # verify: read every PNG back from disk, check size, 8-bit RGBA, alpha survived, border transparent
    files, report = {}, {}
    for name, ref in written.items():
        img, depth, channels = load_png(OUT / f"{name}.png")
        files[name] = img
        err = float(np.abs(img - np.round(ref * 255) / 255).max())
        border = float(max(img[0, :, 3].max(), img[-1, :, 3].max(), img[:, 0, 3].max(), img[:, -1, 3].max()))
        report[name] = dict(size=[img.shape[1], img.shape[0]], depth=depth, channels=channels, roundtrip_err=err,
                            alpha_max=round(float(img[..., 3].max()), 3), alpha_mean=round(float(img[..., 3].mean()), 4),
                            border_alpha_max=round(border, 4))
        if img.shape[:2] != ref.shape[:2] or channels != 4 or err > 1.5 / 255:
            raise RuntimeError(f"{name}: PNG round-trip failed {report[name]}")
        if border > 0.02:
            raise RuntimeError(f"{name}: non-transparent border {border}")
        if report[name]["alpha_max"] < 0.5:
            raise RuntimeError(f"{name}: nearly empty alpha {report[name]}")
    log("round-trip OK: " + ", ".join(f"{k} a_mean={v['alpha_mean']}" for k, v in report.items()))
    shp = contact_sheet(files, OUT / "renders" / "vfx_sheet.png")
    log(f"wrote renders/vfx_sheet.png {shp[1]}x{shp[0]}")

    meta = {
        "kit": "slash",
        "seed": seed,
        "generator": "blackline/blender/vfx/slash_vfx.py",
        "alpha": "straight (not premultiplied); RGB defined under transparent pixels",
        "colours": {"slash": [220, 20, 50], "cutHot": [255, 190, 120]},
        "textures": {
            "crack_01": {"size": [512, 512], "use": "Decal on the cut surface; cut line runs along U through the centre",
                         "style": CRACK_VARIANTS[1]},
            "crack_02": {"size": [512, 512], "use": "Decal", "style": CRACK_VARIANTS[2]},
            "crack_03": {"size": [512, 512], "use": "Decal", "style": CRACK_VARIANTS[3] + " (cut line 61 px above centre)"},
            "crack_04": {"size": [512, 512], "use": "Decal", "style": CRACK_VARIANTS[4]},
            "crack_hot_01": {"size": [512, 512], "use": "Decal, freshly cut; same geometry as crack_01",
                             "coolsTo": "crack_01"},
            "crack_hot_02": {"size": [512, 512], "use": "Decal, freshly cut; same geometry as crack_02",
                             "coolsTo": "crack_02"},
            "cut_glow": {"size": [256, 256], "use": "Decal / SurfaceGui on a cut face; hot line along U",
                         "lightEmission": 1},
            "slash_trail": {"size": [1024, 128], "use": "Beam or Trail texture, streak along U, widest at U=0.33",
                            "lightEmission": 1},
            "dust_puff": {"size": [256, 256], "use": "ParticleEmitter (concrete dust)"},
            "ash_puff": {"size": [256, 256], "use": "ParticleEmitter (basalt ash)"},
            "spark": {"size": [64, 64], "use": "ParticleEmitter, streak along U (use VelocityPerpendicular/Parallel)",
                      "lightEmission": 1},
            "ember": {"size": [64, 64], "use": "ParticleEmitter", "lightEmission": 1},
            "lava_blob": {"size": [128, 128], "use": "ParticleEmitter / BillboardGui lava gob", "lightEmission": 0.6},
        },
        "verify": report,
    }
    (OUT / "vfx.json").write_text(json.dumps(meta, indent=1), encoding="utf-8")
    log("wrote vfx.json")


if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    try:
        main(argv)
    except Exception:
        traceback.print_exc()
        sys.exit(1)
