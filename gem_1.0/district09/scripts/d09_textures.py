"""District 09 - procedural, tileable PBR-lite textures (numpy -> PNG).

Every texture is generated from seeded FFT noise, so it tiles seamlessly in both directions and is reproducible.
Each entry writes <name>_col.png (sRGB base colour) and, where it has relief, <name>_nrm.png (OpenGL normal map).
The SAME PNGs are used by the Blender render materials and shipped with the GLBs, so Roblox gets what the renders show.
"""
import os
import numpy as np
import bpy

N = 1024


def hexc(h):
    h = h.lstrip('#')
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], np.float32)


def fnoise(n, beta=2.0, seed=0, aniso=(1.0, 1.0)):
    """Periodic fractal noise, zero mean / unit std. aniso=(ax, ay): larger ay => smoother along v (streaks)."""
    rng = np.random.default_rng(seed)
    w = rng.standard_normal((n, n))
    F = np.fft.rfft2(w)
    ky = np.fft.fftfreq(n)[:, None] * aniso[1]
    kx = np.fft.rfftfreq(n)[None, :] * aniso[0]
    k = np.sqrt(kx * kx + ky * ky)
    k[0, 0] = 1.0
    F *= 1.0 / k ** (beta / 2.0)
    F[0, 0] = 0
    r = np.fft.irfft2(F, s=(n, n))
    return ((r - r.mean()) / (r.std() + 1e-9)).astype(np.float32)


def ridge(n, seed, width=0.035, beta=2.2):
    """Thin crack network: 1 on cracks, 0 elsewhere (periodic)."""
    a = np.abs(fnoise(n, beta, seed))
    a = a / (a.max() + 1e-9)
    return np.clip(1.0 - a / width, 0, 1) ** 2


def smooth(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def grid(n):
    v, u = np.mgrid[0:n, 0:n].astype(np.float32) / n
    return u, v


def lerp(a, b, t):
    t = t[..., None] if np.ndim(t) == 2 else t
    return a * (1 - t) + b * t


def normal_from_height(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * strength
    nz = np.ones_like(h)
    l = np.sqrt(dx * dx + dy * dy + nz * nz)
    return np.stack([-dx / l, -dy / l, nz / l], -1) * 0.5 + 0.5


def save_png(path, rgb, colorspace='sRGB'):
    n = rgb.shape[0]
    name = os.path.basename(path)
    img = bpy.data.images.get(name)
    if img:
        bpy.data.images.remove(img)
    img = bpy.data.images.new(name, n, n, alpha=False)
    px = np.ones((n, n, 4), np.float32)
    px[..., :3] = np.clip(rgb, 0, 1)
    img.pixels.foreach_set(px.ravel())
    img.filepath_raw = path
    img.file_format = 'PNG'
    img.save()
    bpy.data.images.remove(img)


# ---------------------------------------------------------------------------------------------------------------- #
# generators: each returns (rgb, height or None)

def tex_brick(seed, base, var=0.13, cols=8, rows=24, mortar='#8f867a', burnt=0.18, streak=0.5, soot=0.0):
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
    lum = 1.0 + var * tab[bid, 0]
    burnt_mask = (tab[bid, 1] > (1.6 - burnt * 4)).astype(np.float32)
    c = hexc(base)[None, None, :] * lum[..., None]
    c = lerp(c, c * np.array([0.62, 0.55, 0.52]), burnt_mask * 0.8)
    c = c * (1 + 0.04 * tab[bid, 2][..., None] * np.array([1.0, -0.5, -1.0]))  # hue drift
    # mortar
    mt_x = 0.0065 * cols
    mt_y = 0.0065 * rows
    ex = np.minimum(xin, 1 - xin)
    ey = np.minimum(yin, 1 - yin)
    edge = np.minimum(ex / mt_x, ey / mt_y)
    chip = fnoise(n, 1.6, seed + 1)
    mort = 1 - smooth(edge, 0.75 + 0.15 * np.clip(chip, -1, 1), 1.05 + 0.1 * np.clip(chip, -1, 1))
    fine = fnoise(n, 1.2, seed + 2)
    c = c * (1 + 0.06 * fine[..., None])
    mc = hexc(mortar)[None, None, :] * (1 + 0.08 * fine[..., None])
    rgb = lerp(c, mc, mort)
    # edge darkening on bricks
    rgb = rgb * (1 - 0.18 * (1 - smooth(edge, 1.0, 2.5)) * (1 - mort))[..., None]
    # efflorescence / grime streaks (vertical)
    st = fnoise(n, 2.2, seed + 3, aniso=(1, 9))
    s = smooth(st, 0.6, 2.2) * streak
    rgb = lerp(rgb, rgb * np.array([0.55, 0.52, 0.50]), s)
    pale = smooth(fnoise(n, 2.6, seed + 4), 1.2, 2.4) * 0.35
    rgb = lerp(rgb, np.array([0.78, 0.74, 0.68]), pale)
    if soot:
        rgb = rgb * (1 - soot * smooth(fnoise(n, 2.8, seed + 5), -0.5, 1.5))[..., None]
    h = (1 - mort) * (0.8 + 0.2 * smooth(edge, 1.0, 3.0)) + 0.05 * fine
    return rgb, h


def tex_stucco(seed, base, reveal_brick=None, patch=0.35, crack=0.6, streak=0.35):
    n = N
    lo = fnoise(n, 3.2, seed)
    mid = fnoise(n, 2.2, seed + 1)
    hi = fnoise(n, 1.0, seed + 2)
    b = hexc(base)
    rgb = np.broadcast_to(b, (n, n, 3)) * (1 + 0.07 * lo + 0.035 * mid + 0.03 * hi)[..., None]
    # repaint patches (slightly different tone)
    rp = smooth(fnoise(n, 3.4, seed + 3), 0.4, 0.55)
    rgb = lerp(rgb, rgb * np.array([1.05, 1.03, 0.98]), rp * 0.6)
    h = 0.6 + 0.04 * mid + 0.02 * hi
    if reveal_brick is not None and patch > 0:
        m = fnoise(n, 3.0, seed + 4) + 0.4 * fnoise(n, 1.6, seed + 5)
        pm = smooth(m, 1.75 - patch, 1.85 - patch)
        border = smooth(m, 1.55 - patch, 1.75 - patch) - pm
        brgb, bh = reveal_brick
        rgb = lerp(rgb, rgb * 0.72, np.clip(border, 0, 1) * 0.8)
        rgb = lerp(rgb, brgb, pm)
        h = h * (1 - pm) + bh * 0.45 * pm
    cr = ridge(n, seed + 6, 0.03) * smooth(fnoise(n, 3.0, seed + 7), 0.2, 0.8) * crack
    rgb = rgb * (1 - 0.55 * cr)[..., None]
    h = h - 0.15 * cr
    st = fnoise(n, 2.2, seed + 8, aniso=(1, 10))
    rgb = lerp(rgb, rgb * np.array([0.6, 0.58, 0.55]), smooth(st, 0.5, 2.0) * streak)
    return rgb, h


def tex_concrete(seed, base, streak=0.35, chips=0.5):
    n = N
    lo = fnoise(n, 3.0, seed)
    hi = fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.06 * lo + 0.05 * hi)[..., None]
    pits = smooth(fnoise(n, 0.6, seed + 2), 2.2, 3.0)
    rgb = rgb * (1 - 0.35 * pits)[..., None]
    st = fnoise(n, 2.2, seed + 3, aniso=(1, 9))
    rgb = lerp(rgb, rgb * 0.62, smooth(st, 0.6, 2.2) * streak)
    ch = smooth(fnoise(n, 2.4, seed + 4), 1.6, 1.9) * chips
    rgb = lerp(rgb, rgb * 0.8, ch)
    h = 0.5 + 0.05 * lo + 0.04 * hi - 0.3 * pits - 0.2 * ch
    return rgb, h


def tex_sidewalk(seed, base='#9B978E', slabs=4):
    n = N
    u, v = grid(n)
    rng = np.random.default_rng(seed)
    gx = u * slabs
    gy = v * slabs
    ix = np.floor(gx).astype(int)
    iy = np.floor(gy).astype(int)
    fx = gx - ix
    fy = gy - iy
    tab = rng.standard_normal((slabs * slabs, 2)).astype(np.float32)
    sid = iy * slabs + ix
    lo = fnoise(n, 3.0, seed + 1)
    hi = fnoise(n, 0.9, seed + 2)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.05 * tab[sid, 0] + 0.05 * lo + 0.06 * hi)[..., None]
    e = np.minimum(np.minimum(fx, 1 - fx), np.minimum(fy, 1 - fy))
    joint = 1 - smooth(e, 0.006, 0.016)
    rgb = lerp(rgb, rgb * 0.45, joint)
    cr = ridge(n, seed + 3, 0.025) * smooth(fnoise(n, 3.0, seed + 4), 0.6, 1.0)
    rgb = rgb * (1 - 0.5 * cr)[..., None]
    gum = smooth(fnoise(n, 0.3, seed + 5), 3.0, 3.4)
    stains = smooth(fnoise(n, 3.0, seed + 6), 0.8, 2.0) * 0.35
    rgb = rgb * (1 - 0.5 * gum - stains)[..., None]
    h = 0.6 - 0.5 * joint - 0.3 * cr + 0.03 * hi
    return rgb, h


def tex_asphalt(seed, base='#45464A'):
    n = N
    lo = fnoise(n, 3.2, seed)
    mid = fnoise(n, 2.0, seed + 1)
    hi = fnoise(n, 0.2, seed + 2)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.10 * lo + 0.05 * mid + 0.10 * hi)[..., None]
    worn = smooth(fnoise(n, 3.0, seed + 3), 0.3, 1.4)
    rgb = lerp(rgb, rgb * 1.22, worn * 0.6)
    tar = smooth(fnoise(n, 3.6, seed + 4), 1.3, 1.4)
    rgb = lerp(rgb, rgb * 0.55, tar * 0.8)
    cr = ridge(n, seed + 5, 0.03) * smooth(fnoise(n, 3.0, seed + 6), -0.2, 0.6)
    cr2 = ridge(n, seed + 7, 0.02, beta=2.6) * smooth(fnoise(n, 3.0, seed + 8), 0.4, 1.0)
    crk = np.clip(cr + cr2, 0, 1)
    rgb = rgb * (1 - 0.75 * crk)[..., None]
    oil = smooth(fnoise(n, 2.8, seed + 9), 1.6, 2.4)
    rgb = rgb * (1 - 0.35 * oil)[..., None]
    h = 0.5 + 0.06 * hi + 0.04 * mid - 0.5 * crk - 0.05 * tar
    return rgb, h


def tex_roof(seed, base='#77777A'):
    n = N
    u, v = grid(n)
    lo = fnoise(n, 3.2, seed)
    hi = fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.08 * lo + 0.04 * hi)[..., None]
    seam = 1 - smooth(np.abs(((v * 4) % 1) - 0.5), 0.47, 0.49)
    rgb = lerp(rgb, rgb * 1.12, (1 - seam))
    puddle = smooth(fnoise(n, 3.4, seed + 2), 0.9, 1.5)
    rgb = lerp(rgb, rgb * np.array([0.7, 0.7, 0.68]), puddle * 0.7)
    tar = ridge(n, seed + 3, 0.02) * 0.6
    rgb = rgb * (1 - 0.5 * tar)[..., None]
    h = 0.5 + 0.03 * hi + 0.2 * (1 - seam)
    return rgb, h


def tex_paint_metal(seed, base, rust=0.35, streak=0.4):
    n = N
    lo = fnoise(n, 2.8, seed)
    hi = fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.06 * lo + 0.04 * hi)[..., None]
    rm = smooth(fnoise(n, 2.2, seed + 2) + 0.5 * hi, 1.9 - rust, 2.2 - rust)
    rc = lerp(hexc('#7A4A2C')[None, None], hexc('#4A2E1E')[None, None], smooth(hi, -1, 1))
    rgb = lerp(rgb, rc, rm)
    st = fnoise(n, 2.2, seed + 3, aniso=(1, 10))
    rgb = lerp(rgb, rgb * np.array([0.75, 0.62, 0.52]), smooth(st, 0.8, 2.4) * streak)
    h = 0.5 + 0.1 * rm + 0.02 * hi
    return rgb, h


def tex_rust(seed):
    n = N
    a = fnoise(n, 2.0, seed)
    b = fnoise(n, 1.0, seed + 1)
    c1, c2, c3 = hexc('#8A4F2A'), hexc('#5A3420'), hexc('#3A2A22')
    rgb = lerp(np.broadcast_to(c1, (n, n, 3)), c2[None, None], smooth(a, -1, 1))
    rgb = lerp(rgb, c3[None, None], smooth(b, 0.8, 2.0))
    return rgb, 0.5 + 0.1 * a + 0.08 * b


def tex_burnt(seed):
    n = N
    a = fnoise(n, 2.2, seed)
    b = fnoise(n, 1.0, seed + 1)
    soot = hexc('#2A2624')
    rust = hexc('#7A4A2C')
    rgb = lerp(np.broadcast_to(rust, (n, n, 3)), soot[None, None], smooth(a, -0.6, 0.8))
    rgb = lerp(rgb, hexc('#A0683A')[None, None], smooth(b, 1.4, 2.4) * 0.6)
    pale = smooth(fnoise(n, 3.0, seed + 2), 1.4, 2.2)
    rgb = lerp(rgb, hexc('#8C8378')[None, None], pale * 0.6)
    return rgb, 0.5 + 0.1 * a + 0.05 * b


def tex_carpaint(seed, base, rust=0.3, dirt=0.4):
    n = N
    lo = fnoise(n, 3.0, seed)
    hi = fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.05 * lo)[..., None]
    rm = smooth(fnoise(n, 2.4, seed + 2) + 0.4 * hi, 1.9 - rust, 2.1 - rust)
    rgb = lerp(rgb, hexc('#6E3F22')[None, None] * (1 + 0.2 * hi[..., None]), rm)
    d = smooth(fnoise(n, 2.6, seed + 3, aniso=(1, 4)), 0.0, 1.8) * dirt
    rgb = lerp(rgb, rgb * np.array([0.62, 0.56, 0.48]), d)
    return rgb, 0.5 + 0.08 * rm


def tex_galv(seed, base='#B9BBB8'):
    n = N
    lo = fnoise(n, 3.0, seed)
    sp = fnoise(n, 1.4, seed + 1, aniso=(1, 3))
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.06 * lo + 0.05 * sp)[..., None]
    st = fnoise(n, 2.2, seed + 2, aniso=(1, 10))
    rgb = lerp(rgb, rgb * np.array([0.6, 0.56, 0.5]), smooth(st, 0.5, 2.2) * 0.55)
    return rgb, 0.5 + 0.03 * sp


def tex_wood_grain(seed, base, along='v', planks=0, gap='#2a1d14', var=0.12):
    n = N
    u, v = grid(n)
    an = (12, 1) if along == 'u' else (1, 12)
    g = fnoise(n, 2.0, seed, aniso=an)
    g2 = fnoise(n, 1.2, seed + 1, aniso=an)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.10 * g + 0.05 * g2)[..., None]
    h = 0.5 + 0.03 * g2
    if planks:
        rng = np.random.default_rng(seed + 2)
        across = v if along == 'u' else u
        lengthwise = u if along == 'u' else v
        idx = np.floor(across * planks).astype(int)
        f = across * planks - idx
        tab = rng.standard_normal((planks, 3))
        # butt joints staggered per plank
        jl = (lengthwise + tab[idx, 1] * 0.37) % 0.5 / 0.5
        rgb = rgb * (1 + var * tab[idx, 0])[..., None]
        seam = 1 - smooth(np.minimum(f, 1 - f), 0.01, 0.03)
        butt = 1 - smooth(np.minimum(jl, 1 - jl), 0.003, 0.008)
        s = np.clip(seam + butt, 0, 1)
        rgb = lerp(rgb, hexc(gap)[None, None], s * 0.85)
        h = h - 0.4 * s
    return rgb, h


def tex_plain(seed, base, amp=0.04, beta=2.6):
    n = N
    lo = fnoise(n, beta, seed)
    hi = fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + amp * lo + amp * 0.5 * hi)[..., None]
    return rgb, None


def tex_fabric(seed, base):
    n = N
    u, v = grid(n)
    w = 0.5 + 0.5 * np.sin(u * np.pi * 2 * 256) * np.sin(v * np.pi * 2 * 256)
    lo = fnoise(n, 2.8, seed)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.05 * lo + 0.05 * (w - 0.5))[..., None]
    return rgb, 0.5 + 0.1 * w


def tex_stripes(seed, a, b, count=8):
    n = N
    u, v = grid(n)
    s = (np.floor(u * count * 2) % 2).astype(np.float32)
    rgb = lerp(np.broadcast_to(hexc(a), (n, n, 3)), hexc(b)[None, None], s)
    lo = fnoise(n, 2.6, seed)
    st = fnoise(n, 2.2, seed + 1, aniso=(1, 6))
    rgb = rgb * (1 + 0.05 * lo)[..., None]
    rgb = lerp(rgb, rgb * np.array([0.62, 0.58, 0.52]), smooth(st, 0.3, 2.0) * 0.6)
    return rgb, None


def tex_grate(seed, base='#34322F'):
    n = N
    u, v = grid(n)
    bars = 16
    fx = (u * bars) % 1
    fy = (v * bars * 4) % 1
    holes = (smooth(np.abs(fx - 0.5), 0.36, 0.30) * smooth(np.abs(fy - 0.5), 0.40, 0.32))
    rgb, _ = tex_paint_metal(seed, base, rust=0.5, streak=0.2)
    rgb = lerp(rgb, rgb * 0.35, holes)
    return rgb, 1 - holes


def tex_cardboard(seed):
    n = N
    lo = fnoise(n, 2.8, seed)
    rgb = np.broadcast_to(hexc('#A88458'), (n, n, 3)) * (1 + 0.08 * lo)[..., None]
    wet = smooth(fnoise(n, 3.0, seed + 1), 1.0, 1.8)
    return lerp(rgb, rgb * 0.7, wet), None


def tex_window_blinds(seed):
    n = N
    u, v = grid(n)
    slat = (v * 48) % 1
    rgb = lerp(np.broadcast_to(hexc('#d9d3c3'), (n, n, 3)), hexc('#9d968a')[None, None], smooth(slat, 0.75, 0.95))
    return rgb, None


# ---------------------------------------------------------------------------------------------------------------- #

def build_all(out_dir, only=None, force=False):
    os.makedirs(out_dir, exist_ok=True)
    jobs = {}
    br_red = tex_brick(11, '#8A4A36', var=0.15)
    jobs['brick_red'] = (lambda: br_red, 7.0)
    jobs['brick_brown'] = (lambda: tex_brick(12, '#6E4534', var=0.11), 7.0)
    jobs['brick_dark'] = (lambda: tex_brick(13, '#7A3B2E', burnt=0.3, soot=0.25), 7.0)
    jobs['brick_orange'] = (lambda: tex_brick(14, '#A65A3C', var=0.15), 7.0)
    jobs['stucco_cream'] = (lambda: tex_stucco(21, '#CFC2A6', reveal_brick=br_red, patch=0.12), 5.0)
    jobs['stucco_tan'] = (lambda: tex_stucco(22, '#B8A283', reveal_brick=br_red, patch=0.08), 5.0)
    jobs['stucco_grey'] = (lambda: tex_stucco(23, '#9A968C', reveal_brick=br_red, patch=0.1), 5.0)
    jobs['concrete_trim'] = (lambda: tex_concrete(31, '#BDB3A0'), 4.0)
    jobs['concrete_dark'] = (lambda: tex_concrete(32, '#8E8a82', streak=0.5), 4.0)
    jobs['sidewalk'] = (lambda: tex_sidewalk(41), 5.0)
    jobs['asphalt'] = (lambda: tex_asphalt(42, '#4b4c4e'), 4.0)
    jobs['roof'] = (lambda: tex_roof(43, '#56575a'), 3.0)
    jobs['metal_dark'] = (lambda: tex_paint_metal(51, '#34322F'), 3.0)
    jobs['rust'] = (lambda: tex_rust(52), 3.0)
    jobs['galv'] = (lambda: tex_galv(53), 2.0)
    jobs['dumpster_green'] = (lambda: tex_paint_metal(54, '#3F6B45', rust=0.45, streak=0.6), 3.0)
    jobs['metal_grey'] = (lambda: tex_paint_metal(55, '#6d6f6c', rust=0.3), 3.0)
    jobs['burnt'] = (lambda: tex_burnt(56), 3.0)
    jobs['car_beige'] = (lambda: tex_carpaint(57, '#B9A27E', rust=0.5), 2.0)
    jobs['car_white'] = (lambda: tex_carpaint(58, '#C9C4B6', rust=0.35, dirt=0.6), 2.0)
    jobs['car_blue'] = (lambda: tex_carpaint(59, '#4C5E70', rust=0.25), 2.0)
    jobs['wood_pole'] = (lambda: tex_wood_grain(61, '#5B4634'), 2.0)
    jobs['wood_floor'] = (lambda: tex_wood_grain(62, '#7A5236', along='u', planks=10, var=0.16), 3.0)
    jobs['wood_light'] = (lambda: tex_wood_grain(63, '#9a7652'), 2.0)
    jobs['wood_bench'] = (lambda: tex_wood_grain(64, '#8a5a34', along='u'), 2.0)
    jobs['wall_paint'] = (lambda: tex_plain(71, '#D9BE94', amp=0.035), 0)
    jobs['fe_metal'] = (lambda: tex_paint_metal(57, '#4a3428', rust=0.55, streak=0.3), 3.0)
    jobs['cabinet'] = (lambda: tex_plain(72, '#E4DCC8', amp=0.025), 0)
    jobs['fabric'] = (lambda: tex_fabric(73, '#B9B2A6'), 1.0)
    jobs['fabric_brown'] = (lambda: tex_fabric(74, '#6b5a4a'), 1.0)
    jobs['awning_red'] = (lambda: tex_stripes(81, '#B5372E', '#E6DED0'), 0)
    jobs['awning_teal'] = (lambda: tex_stripes(82, '#4E8C86', '#E6DED0'), 0)
    jobs['awning_green'] = (lambda: tex_stripes(83, '#5d7a4a', '#d8c79a', count=6), 0)
    jobs['grate'] = (lambda: tex_grate(84), 3.0)
    jobs['cardboard'] = (lambda: tex_cardboard(85), 0)
    jobs['blinds'] = (lambda: tex_window_blinds(86), 0)
    jobs['rubber'] = (lambda: tex_plain(87, '#202020', amp=0.08), 0)
    done = []
    for name, (fn, strength) in jobs.items():
        if only and name not in only:
            continue
        col = os.path.join(out_dir, name + '_col.png')
        nrm = os.path.join(out_dir, name + '_nrm.png')
        if not force and os.path.exists(col):
            done.append(name)
            continue
        rgb, h = fn()
        save_png(col, rgb)
        if h is not None and strength:
            save_png(nrm, normal_from_height(h.astype(np.float32), strength * N / 256.0), 'Non-Color')
        done.append(name)
        print('[tex]', name)
    return done
