"""Procedural, seamlessly tiling PBR textures with numpy (bundled with Blender) - no downloads, fully reproducible.

All noise is periodic by construction (spectral synthesis on an FFT grid, toroidal Worley distance), so every map
tiles. Arrays are (rows, cols) with row 0 at the TOP of the image; save_png flips for Blender.
Height maps are in studs; normal_map() turns them into OpenGL/glTF tangent-space normals (+Y = up in the image).
Colors are authored in display (sRGB) space, 0..1.
"""

import numpy as np

import bpy


def _freq(n):
    f = np.fft.fftfreq(n) * n
    fx, fy = np.meshgrid(f, f)
    return fx, fy


def fbm(n, seed, beta=2.0, fmin=1.0, fmax=None, aniso=(1.0, 1.0)):
    """Periodic fractal noise, standardised (mean 0, std 1). beta: spectral slope (higher = smoother).
    aniso=(ax, ay): weights on x/y frequency; ay > ax stretches features vertically (streaks)."""
    rng = np.random.default_rng(seed)
    F = np.fft.fft2(rng.standard_normal((n, n)).astype(np.float32))
    fx, fy = _freq(n)
    r = np.sqrt((fx * aniso[0]) ** 2 + (fy * aniso[1]) ** 2)
    r[0, 0] = 1.0
    amp = r ** (-beta / 2.0)
    amp[r < fmin] = 0.0
    if fmax is not None:
        amp *= np.exp(-np.maximum(0.0, r - fmax) / max(1.0, fmax * 0.25))
    amp[0, 0] = 0.0
    out = np.real(np.fft.ifft2(F * amp)).astype(np.float32)
    s = out.std()
    return out / s if s > 0 else out


def u01(x, lo=-2.5, hi=2.5):
    """Map a standardised noise to 0..1."""
    return np.clip((x - lo) / (hi - lo), 0.0, 1.0)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def grid(n):
    """Pixel-center coordinates in 0..1: (u, v) with v up (row 0 = v near 1)."""
    c = (np.arange(n, dtype=np.float32) + 0.5) / n
    u, vv = np.meshgrid(c, c)
    return u, 1.0 - vv


def worley(n, seed, count, warp=None):
    """Periodic Worley noise -> (F1, F2) distances in pixels. warp: (du, dv) pixel offsets for organic cells."""
    rng = np.random.default_rng(seed)
    pts = rng.random((count, 2)) * n
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32)
    if warp is not None:
        xx = xx + warp[0]
        yy = yy + warp[1]
    f1 = np.full((n, n), 1e9, np.float32)
    f2 = np.full((n, n), 1e9, np.float32)
    for px, py in pts:
        dx = np.abs(xx - px) % n
        dx = np.minimum(dx, n - dx)
        dy = np.abs(yy - py) % n
        dy = np.minimum(dy, n - dy)
        d = np.sqrt(dx * dx + dy * dy)
        f2 = np.where(d < f1, f1, np.minimum(f2, d))
        f1 = np.minimum(f1, d)
    return f1, f2


def cracks(n, seed, count=24, width=1.6, coverage=0.45, warp_amp=18.0):
    """Thin periodic crack network (0..1 mask, 1 = crack), partially masked so cracks start and stop."""
    w = (fbm(n, seed + 1, beta=2.6, fmin=2) * warp_amp, fbm(n, seed + 2, beta=2.6, fmin=2) * warp_amp)
    f1, f2 = worley(n, seed, count, warp=w)
    edge = 1.0 - smoothstep(0.0, width, f2 - f1)
    detail = fbm(n, seed + 3, beta=1.6, fmin=8)
    edge *= smoothstep(-0.6, 0.6, detail)                  # jagged, broken lines
    mask = smoothstep(coverage - 0.15, coverage + 0.15, u01(fbm(n, seed + 4, beta=3.0, fmin=1)))
    return np.clip(edge * mask, 0, 1)


def speckle(n, seed, density=0.02, size=1):
    rng = np.random.default_rng(seed)
    m = (rng.random((n, n)) < density).astype(np.float32)
    if size > 1:
        acc = m.copy()
        for dx in range(size):
            for dy in range(size):
                acc = np.maximum(acc, np.roll(np.roll(m, dx, 1), dy, 0))
        m = acc
    return m


def blur(a, radius=1):
    """Periodic box blur (cheap)."""
    out = a.copy()
    for _ in range(radius):
        out = (out + np.roll(out, 1, 0) + np.roll(out, -1, 0) + np.roll(out, 1, 1) + np.roll(out, -1, 1)) / 5.0
    return out


def lines_mask(coord, period, width):
    """1 near multiples of `period` in a 0..1 coordinate (periodic), width in the same units."""
    d = np.abs(((coord / period + 0.5) % 1.0) - 0.5) * period
    return 1.0 - smoothstep(width * 0.5, width, d)


def normal_map(height, studs_per_tile, strength=1.0):
    """Height (studs) -> tangent-space normal map RGB (OpenGL / glTF convention)."""
    n = height.shape[0]
    k = n / studs_per_tile * strength
    dhdu = (np.roll(height, -1, 1) - np.roll(height, 1, 1)) * 0.5 * k
    dhdv = -(np.roll(height, -1, 0) - np.roll(height, 1, 0)) * 0.5 * k
    nz = np.ones_like(height)
    l = np.sqrt(dhdu ** 2 + dhdv ** 2 + 1.0)
    return np.stack([0.5 - 0.5 * dhdu / l, 0.5 - 0.5 * dhdv / l, 0.5 + 0.5 * nz / l], -1)


def cavity(height, radius=3):
    """Positive where the surface is lower than its neighbourhood (dirt collects there) -> 0..1."""
    d = blur(height, radius) - height
    s = d.std() + 1e-6
    return np.clip(d / (3 * s), 0, 1)


def mix(a, b, t):
    t = t[..., None] if (np.ndim(t) == 2 and np.ndim(a) == 3) else t
    return a * (1 - t) + b * t


def color(rgb, n):
    return np.broadcast_to(np.array(rgb, np.float32), (n, n, 3)).copy()


def tint(base_rgb, variation, amount):
    """base color with a scalar variation field (std-1 noise) applied as brightness."""
    return np.clip(np.array(base_rgb, np.float32) * (1.0 + amount * variation[..., None]), 0, 1)


def save_png(arr, path, non_color=False):
    """arr: (n, n) or (n, n, 3|4) float 0..1, row 0 = top. Writes an 8-bit PNG via Blender's image API."""
    path.parent.mkdir(parents=True, exist_ok=True)
    a = np.asarray(arr, np.float32)
    if a.ndim == 2:
        a = np.stack([a, a, a], -1)
    h, w = a.shape[:2]
    if a.shape[2] == 3:
        a = np.concatenate([a, np.ones((h, w, 1), np.float32)], -1)
    img = bpy.data.images.new(path.stem, width=w, height=h, alpha=True, float_buffer=False)
    img.colorspace_settings.name = "Non-Color" if non_color else "sRGB"
    img.pixels.foreach_set(np.ascontiguousarray(np.clip(a[::-1], 0, 1)).ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    bpy.data.images.remove(img)


def write_set(tex_dir, name, albedo, height, rough, metal, studs, normal_strength=1.0, alpha=None):
    """Write T_<name>_Color.png (+alpha), _Normal.png and _ORM.png (R=1, G=roughness, B=metalness)."""
    n = albedo.shape[0]
    col = albedo if alpha is None else np.concatenate([albedo, alpha[..., None]], -1)
    save_png(col, tex_dir / f"T_{name}_Color.png")
    save_png(normal_map(height, studs, normal_strength), tex_dir / f"T_{name}_Normal.png", non_color=True)
    orm = np.stack([np.ones((n, n), np.float32), np.clip(rough, 0.02, 1), np.clip(metal, 0, 1)], -1)
    save_png(orm, tex_dir / f"T_{name}_ORM.png", non_color=True)
