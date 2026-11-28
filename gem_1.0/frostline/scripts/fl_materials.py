"""FROSTLINE - shared material library + procedural tileable textures baked to PNG (numpy).

Every role is one Principled material "M_<Role>" with one albedo PNG in ../textures/T_<Role>.png
(512 px; box-projected UVs map 1 UV unit = 8 studs, so 64 px per stud). The same PNGs are what Roblox
gets (SurfaceAppearance ColorMap / MeshPart TextureID), so renders and the game match.
"""
import os

import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TEX_DIR = os.path.normpath(os.path.join(HERE, "..", "textures"))
N = 512


def hexrgb(h):
    h = h.lstrip('#')
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)


# role: base sRGB hex, roughness, metallic, texture generator, emission strength, bump
PALETTE = {  # hexes from docs/design_breakdown.md (sheet swatches sampled by the Fable art pass)
    "PanelBlue":  ("#5A7488", 0.65, 0.00, "panel", 0.0, 0.12),
    "PanelLight": ("#94A6B0", 0.65, 0.00, "panel", 0.0, 0.12),
    "Pilaster":   ("#44596D", 0.60, 0.00, "grain", 0.0, 0.10),
    "Ice":        ("#DCE9F2", 0.10, 0.00, "flat", 0.0, 0.00),
    "Paint":      ("#C9B84A", 0.55, 0.00, "worn", 0.0, 0.00),
    "Studio":     ("#C9CED4", 0.80, 0.00, "flat", 0.0, 0.00),
    "WainInt":    ("#5E4840", 0.65, 0.00, "grain", 0.0, 0.10),
    "BeamInt":    ("#3A3230", 0.70, 0.00, "grain", 0.0, 0.10),
    "MatInt":     ("#4A3E3C", 0.90, 0.00, "grain", 0.0, 0.10),
    "PanelNavy":  ("#445871", 0.50, 0.15, "panel", 0.0, 0.25),
    "Trim":       ("#2E3A4C", 0.50, 0.20, "grain", 0.0, 0.15),
    "Accent":     ("#C9A93A", 0.55, 0.05, "chipped", 0.0, 0.15),
    "Hazard":     ("#DECC46", 0.50, 0.10, "hazard", 0.0, 0.10),
    "HazardDark": ("#1E2228", 0.60, 0.00, "grain", 0.0, 0.10),
    "Concrete":   ("#868692", 0.85, 0.00, "concrete", 0.0, 0.35),
    "Snow":       ("#E6EBEF", 0.65, 0.00, "snow", 0.0, 0.30),
    "SnowDirty":  ("#C9D2DA", 0.70, 0.00, "snow", 0.0, 0.30),
    "Road":       ("#7F8FA3", 0.30, 0.00, "road", 0.0, 0.30),
    "Metal":      ("#9AA4AE", 0.35, 0.90, "brushed", 0.0, 0.10),
    "Grate":      ("#4A5360", 0.50, 0.80, "grate", 0.0, 0.40),
    "Glass":      ("#1F3346", 0.08, 0.20, "glass", 0.0, 0.00),
    "GlassClear": ("#9FB6C8", 0.04, 0.00, "flat", 0.0, 0.00),
    "TankPaint":  ("#A3B3BD", 0.45, 0.15, "grain", 0.0, 0.10),
    "GlassLit":   ("#F2A04C", 0.10, 0.00, "glass", 1.2, 0.00),
    "RollUp":     ("#445871", 0.45, 0.50, "slats", 0.0, 0.30),
    "Wood":       ("#7A5A45", 0.75, 0.00, "planks", 0.0, 0.40),
    "Rubber":     ("#24282D", 0.80, 0.00, "grain", 0.0, 0.10),
    "Pine":       ("#2B4248", 0.80, 0.00, "needles", 0.0, 0.50),
    "Bark":       ("#4A3A32", 0.90, 0.00, "bark", 0.0, 0.50),
    "Rock":       ("#6A7F96", 0.90, 0.00, "rock", 0.0, 0.60),
    "BarrelBlue": ("#3F5F8A", 0.40, 0.40, "chipped", 0.0, 0.15),
    "BarrelRed":  ("#9A5A38", 0.75, 0.10, "chipped", 0.0, 0.15),
    "Console":    ("#3A4450", 0.45, 0.30, "grain", 0.0, 0.10),
    "FloorInt":   ("#654B44", 0.45, 0.00, "tiles", 0.0, 0.30),
    "WallInt":    ("#7F6257", 0.70, 0.00, "panel", 0.0, 0.15),
    "CeilInt":    ("#5A4A48", 0.80, 0.00, "tiles", 0.0, 0.20),
    "WoodInt":    ("#694531", 0.60, 0.00, "planks", 0.0, 0.20),
    "Screen":     ("#4FD6E8", 0.20, 0.00, "screen", 6.0, 0.00),
    "ScreenGreen":("#7BE08A", 0.25, 0.00, "screen", 4.0, 0.00),
    "Lamp":       ("#FFC98A", 0.30, 0.00, "flat", 4.0, 0.00),
    "LampCool":   ("#DCEBFF", 0.30, 0.00, "flat", 8.0, 0.00),
    "Beacon":     ("#FF3A2A", 0.30, 0.00, "flat", 10.0, 0.00),
    "Fence":      ("#7E8790", 0.45, 0.80, "chainlink", 0.0, 0.00),
    "Sign":       ("#F2F4F6", 0.40, 0.00, "flat", 0.0, 0.00),
    "Cloth":      ("#3D556E", 0.90, 0.00, "grain", 0.0, 0.20),
}

_cache = {}


# --------------------------------------------------------------------------- numpy texture synthesis

def _spectral(n, beta=2.0, seed=0, fmin=1, fmax=None, aniso=(1.0, 1.0)):
    """Tileable fractal noise in [0,1] via random-phase spectrum (wraps perfectly)."""
    r = np.random.default_rng(seed)
    f = np.fft.fftfreq(n) * n
    fx, fy = np.meshgrid(f * aniso[0], f * aniso[1])
    k = np.sqrt(fx ** 2 + fy ** 2)
    amp = np.zeros_like(k)
    mask = (k >= fmin) & ((k <= fmax) if fmax else True)
    amp[mask] = k[mask] ** (-beta / 2.0 * 2)
    phase = r.uniform(0, 2 * np.pi, k.shape)
    field = np.real(np.fft.ifft2(amp * np.exp(1j * phase)))
    field -= field.min()
    field /= max(field.max(), 1e-6)
    return field.astype(np.float32)


def _grid():
    y, x = np.mgrid[0:N, 0:N].astype(np.float32)
    return x, y


def gen(kind, base, seed):
    x, y = _grid()
    lo = _spectral(N, 2.0, seed, 1, 12)
    hi = _spectral(N, 1.0, seed + 1, 24, 200)
    val = 1.0 + (lo - 0.5) * 0.10 + (hi - 0.5) * 0.05
    alpha = np.ones((N, N), np.float32)
    col = np.ones((N, N, 3), np.float32) * base

    if kind == "panel":
        # vertical insulated-panel seams every 2 studs (128 px), fine ribs, streaky grime
        sx = x % 256  # seams every 4 studs
        seam = np.where(sx < 4, 0.86, np.where(sx < 7, 1.04, 1.0))
        rib = 1.0
        streak = _spectral(N, 2.0, seed + 5, 1, 40, aniso=(1.0, 12.0))
        grime = 1.0 - 0.10 * np.clip(streak - 0.45, 0, 1) * 2
        hy = y % 256
        hseam = 1.0
        val = val * seam * rib * grime * hseam
    elif kind == "worn":
        wm = _spectral(N, 1.0, seed + 31, 6, 120) > 0.62
        col[wm] = hexrgb("#9AA5B2")
    elif kind == "slats":
        sy = y % 48
        val = val * np.where(sy < 4, 0.70, np.where(sy < 8, 1.08, 1.0))
    elif kind == "grain":
        val = 1.0 + (lo - 0.5) * 0.12 + (hi - 0.5) * 0.10
    elif kind == "chipped":
        chips = _spectral(N, 1.2, seed + 7, 8, 120)
        m = chips > 0.86
        val = val * np.where(m, 0.70, 1.0)
        col[m] = np.array([0.353, 0.373, 0.40])
    elif kind == "hazard":
        stripe = ((x + y) // 64) % 2
        col[:] = np.where(stripe[..., None] == 0, base, hexrgb("#24272B"))
        chips = _spectral(N, 1.2, seed + 7, 8, 120) > 0.75
        col[chips] = col[chips] * 0.6 + 0.2
    elif kind == "concrete":
        blot = _spectral(N, 2.5, seed + 3, 1, 30)
        val = 1.0 + (blot - 0.5) * 0.22 + (hi - 0.5) * 0.12
        pores = _spectral(N, 0.5, seed + 9, 100, 256) > 0.82
        val = val * np.where(pores, 0.85, 1.0)
        joint = ((x % 256) < 2) | ((y % 256) < 2)
        val = val * np.where(joint, 0.75, 1.0)
    elif kind == "snow":
        val = 1.0 + (lo - 0.5) * 0.07 + (hi - 0.5) * 0.04
        cool = (lo - 0.5)[..., None] * np.array([-0.04, -0.015, 0.02])
        col = col + cool
        sparkle = _spectral(N, 0.2, seed + 11, 150, 256) > 0.93
        val = val * np.where(sparkle, 1.04, 1.0)
    elif kind == "road":
        # x = along road (tiles), y = across road (0..1 over full width)
        v = y / N
        wob = (_spectral(N, 2.0, seed + 2, 1, 6)[:, :1].T - 0.5) * 0.02  # small lateral wobble
        wob = np.repeat(_spectral(N, 2.0, seed + 2, 1, 6)[0:1, :] - 0.5, N, axis=0) * 0.03
        track = np.zeros_like(v)
        for c in (0.27, 0.37, 0.63, 0.73):
            track += np.exp(-((v - c - wob) / 0.028) ** 2)
        track = np.clip(track, 0, 1)
        tread = 0.0
        edge = np.clip(1.0 - np.minimum(v, 1 - v) / 0.12, 0, 1)
        ice = _spectral(N, 2.0, seed + 4, 2, 40)
        val = 1.0 + (hi - 0.5) * 0.10 - track * (0.16 + tread) + edge * 0.25 + (ice - 0.5) * 0.10
        snowm = np.clip((_spectral(N, 2.0, seed + 21, 2, 30) - 0.55) * 6, 0, 1) * 0.7
        col = col * (1 - snowm[..., None]) + hexrgb("#D5DDE5") * snowm[..., None] / np.maximum(val[..., None], 0.5)
        col = col + (track[..., None] * np.array([-0.05, -0.03, 0.0]))
    elif kind == "brushed":
        br = _spectral(N, 1.0, seed + 6, 4, 220, aniso=(1.0, 20.0))
        val = 1.0 + (br - 0.5) * 0.12 + (lo - 0.5) * 0.08
    elif kind == "grate":
        hole = ((x % 16) > 3) & ((y % 16) > 3)
        val = np.where(hole, 0.45, 1.05) * (1.0 + (hi - 0.5) * 0.1)
    elif kind == "glass":
        val = 0.85 + (y / N) * 0.3 + (lo - 0.5) * 0.08
    elif kind == "planks":
        py = y % 85
        gap = np.where(py < 3, 0.45, 1.0)
        plank_id = (y // 85).astype(np.int32)
        tint = 1.0 + ((plank_id * 7919) % 13 - 6) / 6.0 * 0.07
        grainf = _spectral(N, 1.5, seed + 8, 2, 200, aniso=(16.0, 1.0))
        val = gap * tint * (1.0 + (grainf - 0.5) * 0.30)
    elif kind == "needles":
        nd = _spectral(N, 0.8, seed + 12, 30, 256)
        val = 0.85 + (nd - 0.5) * 0.45 + (lo - 0.5) * 0.15
    elif kind == "bark":
        bk = _spectral(N, 1.2, seed + 13, 4, 200, aniso=(1.0, 10.0))
        val = 0.75 + bk * 0.5
    elif kind == "rock":
        r1 = _spectral(N, 1.8, seed + 14, 2, 120)
        cr = _spectral(N, 1.0, seed + 15, 20, 200)
        val = 0.70 + r1 * 0.5 - (cr > 0.8) * 0.2
    elif kind == "tiles":
        joint = ((x % 128) < 3) | ((y % 128) < 3)
        tid = ((x // 128) * 3 + (y // 128) * 5) % 7
        val = np.where(joint, 0.6, 1.0 + (tid - 3) * 0.012) * (1.0 + (hi - 0.5) * 0.06)
    elif kind == "screen":
        col[:] = hexrgb("#0E2233")
        lines = ((y % 48) < 4) & ((x % 512) < 380)
        bars = ((x % 64) < 30) & (y < 140) & (y > 40) & (((x // 64) * 37 % 100) > (y - 40))
        wave = np.abs(y - (300 + 40 * np.sin(x / 40.0))) < 3
        m = lines | bars | wave
        col[m] = base
        border = (x < 8) | (x > N - 9) | (y < 8) | (y > N - 9)
        col[border] = base * 0.6
        val = np.ones_like(val)
    elif kind == "chainlink":
        a = (x + y) % 32
        b = (x - y) % 32
        wire = (a < 3) | (b < 3)
        alpha = np.where(wire, 1.0, 0.0).astype(np.float32)
        val = np.ones_like(val)
    elif kind == "flat":
        val = np.ones_like(val)

    rgb = np.clip(col * val[..., None], 0, 1)
    return np.dstack([rgb, alpha]).astype(np.float32)


def bake_texture(role):
    base_hex, _r, _m, kind, _e, _b = PALETTE[role]
    seed = sum(ord(c) for c in role)
    os.makedirs(TEX_DIR, exist_ok=True)
    path = os.path.join(TEX_DIR, f"T_{role}.png")
    img = bpy.data.images.get(f"T_{role}")
    if img is None:
        arr = gen(kind, hexrgb(base_hex), seed)
        img = bpy.data.images.new(f"T_{role}", N, N, alpha=True)
        img.pixels.foreach_set(arr.ravel())
        img.filepath_raw = path
        img.file_format = 'PNG'
        img.save()
        img.filepath = path
    return img


# --------------------------------------------------------------------------- materials

def mat(role):
    name = f"M_{role}"
    m = bpy.data.materials.get(name)
    if m is not None:
        return m
    base_hex, rough, metal, kind, emis, bump = PALETTE[role]
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    out.location = (600, 0)
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    bsdf.location = (300, 0)
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    img = bake_texture(role)
    tex = nt.nodes.new('ShaderNodeTexImage')
    tex.image = img
    tex.location = (-300, 0)
    nt.links.new(tex.outputs['Color'], bsdf.inputs['Base Color'])
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    m.diffuse_color = (*[c ** 2.2 for c in hexrgb(base_hex)], 1.0)
    if emis > 0:
        nt.links.new(tex.outputs['Color'], bsdf.inputs['Emission Color'])
        bsdf.inputs['Emission Strength'].default_value = emis
    if bump > 0:
        bp = nt.nodes.new('ShaderNodeBump')
        bp.location = (0, -250)
        bp.inputs['Strength'].default_value = bump
        bp.inputs['Distance'].default_value = 0.02
        nt.links.new(tex.outputs['Color'], bp.inputs['Height'])
        nt.links.new(bp.outputs['Normal'], bsdf.inputs['Normal'])
    if role == "Fence":
        nt.links.new(tex.outputs['Alpha'], bsdf.inputs['Alpha'])
        try:
            m.surface_render_method = 'DITHERED'
        except Exception:
            pass
    if role == "Snow" or role == "SnowDirty":
        try:
            bsdf.inputs['Subsurface Weight'].default_value = 0.08
            bsdf.inputs['Subsurface Radius'].default_value = (0.6, 0.8, 1.0)
        except Exception:
            pass
    if role == "GlassClear":
        bsdf.inputs['Alpha'].default_value = 0.12
        try:
            m.surface_render_method = 'BLENDED'
        except Exception:
            pass
    if role in ("Glass",):
        bsdf.inputs['Specular IOR Level'].default_value = 0.8
    return m
