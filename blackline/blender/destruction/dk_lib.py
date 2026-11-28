"""BLACKLINE destruction kit - shared library (Blender 5.2, headless).

Contract (docs/blackline/ASSET_CONTRACT.md + the M2 lane brief):
  * 1 Blender unit = 1 stud, Z up, front along -Y. Destruction modules: origin bottom-centre on the floor
    (wall-mounted / ceiling-mounted pieces document their mount origin in rig.json "origin").
  * One object per state (State0_..State3_), Debris_NN chunks with their origin at their own centroid, extra parts
    (Frame, Leaf, Toggle, Tube ...) with their origin on their pivot.
  * Collision is DATA: oriented boxes per state in rig.json; no collision meshes in the GLB.
  * Everything is deterministic: seeded RNGs, canonical vertex order, no operators that depend on UI state.

Never call bpy.ops.wm.read_factory_settings (it wipes installed extensions); scenes are cleared in-process.
"""
import hashlib
import json
import math
import os
import random

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
ASSETS = os.path.join(REPO, 'blackline', 'assets', 'destruction')
TEX_DIR = os.path.join(ASSETS, '_textures')


def log(*a):
    print('[dk]', *a, flush=True)


# ================================================================================================ scene
def reset_scene():
    if not bpy.app.background:
        raise RuntimeError('refusing to clear an interactive session; run with --background')
    scene = bpy.context.scene
    for s in list(bpy.data.scenes):
        if s != scene:
            bpy.data.scenes.remove(s)
    for attr in ('objects', 'meshes', 'materials', 'images', 'cameras', 'lights', 'curves', 'fonts',
                 'collections', 'node_groups', 'worlds', 'actions', 'textures'):
        coll = getattr(bpy.data, attr)
        for b in list(coll):
            try:
                coll.remove(b)
            except Exception:
                pass
    scene.unit_settings.system = 'METRIC'
    scene.unit_settings.scale_length = 1.0
    return scene


# ================================================================================================ textures
def hexc(h):
    h = h.lstrip('#')
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], np.float32)


def lin(h):
    c = hexc(h)
    return tuple(float(v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4) for v in c) + (1.0,)


def fnoise(n, beta=2.0, seed=0, aniso=(1.0, 1.0)):
    """Periodic fractal noise (zero mean, unit std). aniso (ax, ay): larger ay -> streaks along v."""
    rng = np.random.default_rng(seed)
    F = np.fft.rfft2(rng.standard_normal((n, n)))
    ky = np.fft.fftfreq(n)[:, None] * aniso[1]
    kx = np.fft.rfftfreq(n)[None, :] * aniso[0]
    k = np.sqrt(kx * kx + ky * ky)
    k[0, 0] = 1.0
    F *= 1.0 / k ** (beta / 2.0)
    F[0, 0] = 0
    r = np.fft.irfft2(F, s=(n, n))
    return ((r - r.mean()) / (r.std() + 1e-9)).astype(np.float32)


def smooth(x, a, b):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def lerp(a, b, t):
    t = t[..., None] if np.ndim(t) == 2 else t
    return a * (1 - t) + b * t


def grid(n):
    v, u = np.mgrid[0:n, 0:n].astype(np.float32) / n
    return u, v


def normal_from_height(h, strength):
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * strength
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * strength
    l = np.sqrt(dx * dx + dy * dy + 1.0)
    return np.stack([-dx / l, -dy / l, 1.0 / l], -1) * 0.5 + 0.5


def ridge(n, seed, width=0.03, beta=2.2):
    a = np.abs(fnoise(n, beta, seed))
    a = a / (a.max() + 1e-9)
    return np.clip(1.0 - a / width, 0, 1) ** 2


def tex_concrete(n, seed, base='#8a8986', panels=2, ties=True):
    """Board-formed concrete: panel seams, form-tie holes, mottling, water streaks, pale efflorescence."""
    u, v = grid(n)
    lo, mid, hi = fnoise(n, 3.0, seed), fnoise(n, 1.8, seed + 1), fnoise(n, 0.4, seed + 2)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.07 * lo + 0.04 * mid + 0.05 * hi)[..., None]
    seam = np.minimum(np.abs(((u * panels) % 1) - 0.5), np.abs(((v * panels) % 1) - 0.5))
    seam_m = 1 - smooth(seam, 0.497, 0.4995)
    rgb = lerp(rgb, rgb * 0.62, seam_m * 0.9)
    h = 0.5 + 0.04 * hi + 0.03 * mid - 0.25 * seam_m
    if ties:
        tu = ((u * panels * 3) % 1) - 0.5
        tv = ((v * panels * 3) % 1) - 0.5
        tie = smooth(np.sqrt(tu * tu + tv * tv), 0.06, 0.035)
        rgb = lerp(rgb, rgb * 0.45, tie)
        h -= 0.2 * tie
    st = fnoise(n, 2.2, seed + 3, aniso=(1, 12))
    rgb = lerp(rgb, rgb * np.array([0.7, 0.7, 0.68]), smooth(st, 0.5, 2.2) * 0.55)
    pale = smooth(fnoise(n, 2.8, seed + 4), 1.0, 2.2)
    rgb = lerp(rgb, np.array([0.78, 0.77, 0.74]), pale * 0.25)
    pits = smooth(fnoise(n, 0.1, seed + 5), 2.2, 2.8)
    rgb = rgb * (1 - 0.35 * pits)[..., None]
    h -= 0.15 * pits
    return rgb, h


def tex_cmu(n, seed, base='#7d7a74', cols=6, rows=12, mortar='#9b968c'):
    """Concrete masonry units behind the skin (exposed in chips and breaches)."""
    u, v = grid(n)
    rng = np.random.default_rng(seed)
    row = np.floor(v * rows)
    xb = u * cols + (row % 2) * 0.5
    bid = (row * cols + np.floor(xb) % cols).astype(np.int32)
    tab = rng.standard_normal(rows * cols).astype(np.float32)
    xin, yin = xb - np.floor(xb), v * rows - row
    edge = np.minimum(np.minimum(xin, 1 - xin) * cols, np.minimum(yin, 1 - yin) * rows / 2)
    mort = 1 - smooth(edge, 0.05, 0.09)
    pore = fnoise(n, 0.2, seed + 1)
    c = hexc(base)[None, None] * (1 + 0.1 * tab[bid] + 0.08 * pore)[..., None]
    rgb = lerp(c, hexc(mortar)[None, None] * (1 + 0.05 * pore)[..., None], mort)
    rgb = rgb * (1 - 0.25 * smooth(fnoise(n, 2.6, seed + 2), 0.5, 2.0))[..., None]
    h = (1 - mort) * 0.7 + 0.08 * pore
    return rgb, h


def tex_paint_metal(n, seed, base, rust=0.2, streak=0.3):
    lo, hi = fnoise(n, 2.8, seed), fnoise(n, 1.0, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.05 * lo + 0.03 * hi)[..., None]
    rm = smooth(fnoise(n, 2.2, seed + 2) + 0.5 * hi, 1.9 - rust, 2.2 - rust)
    rgb = lerp(rgb, lerp(hexc('#7A4A2C')[None, None], hexc('#4A2E1E')[None, None], smooth(hi, -1, 1)), rm)
    st = fnoise(n, 2.2, seed + 3, aniso=(1, 10))
    rgb = lerp(rgb, rgb * 0.75, smooth(st, 0.8, 2.4) * streak)
    return rgb, 0.5 + 0.1 * rm + 0.02 * hi


def tex_rust(n, seed):
    a, b = fnoise(n, 2.0, seed), fnoise(n, 0.8, seed + 1)
    rgb = lerp(np.broadcast_to(hexc('#7c4626'), (n, n, 3)), hexc('#3f2618')[None, None], smooth(a, -1, 1))
    return rgb * (1 + 0.1 * b)[..., None], 0.5 + 0.2 * b


def tex_wood(n, seed, base, planks=0, along='v', var=0.12, gap='#24170f'):
    u, v = grid(n)
    a, b = (u, v) if along == 'v' else (v, u)
    rng = np.random.default_rng(seed)
    warp = fnoise(n, 2.8, seed, aniso=(1, 8) if along == 'v' else (8, 1)) * 0.03
    ring = np.sin((a + warp) * 90.0 + fnoise(n, 2.4, seed + 1) * 1.5)
    grain = fnoise(n, 1.2, seed + 2, aniso=(1, 30) if along == 'v' else (30, 1))
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.07 * ring + 0.06 * grain)[..., None]
    h = 0.5 + 0.03 * grain
    if planks:
        pid = np.floor(a * planks).astype(np.int32)
        tab = rng.standard_normal(planks + 1).astype(np.float32)
        rgb = rgb * (1 + var * tab[pid])[..., None]
        e = np.minimum((a * planks) % 1, 1 - (a * planks) % 1)
        g = 1 - smooth(e, 0.01, 0.03)
        rgb = lerp(rgb, hexc(gap)[None, None], g)
        h = h - 0.4 * g
    knots = smooth(fnoise(n, 1.0, seed + 3), 2.6, 3.0)
    rgb = rgb * (1 - 0.35 * knots)[..., None]
    return rgb, h


def tex_plain(n, seed, base, amp=0.04, beta=2.6):
    lo = fnoise(n, beta, seed)
    return np.broadcast_to(hexc(base), (n, n, 3)) * (1 + amp * lo)[..., None], 0.5 + 0.02 * lo


def tex_fabric(n, seed, base):
    u, v = grid(n)
    w = np.sin(u * n * 0.8) * np.sin(v * n * 0.8)
    lo = fnoise(n, 2.6, seed)
    return np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.05 * w + 0.05 * lo)[..., None], 0.5 + 0.1 * w


def tex_painted_block(n, seed, upper='#9c9a95', lower='#4b4e52', split=0.36, cols=4, rows=8):
    """Interior painted CMU: two-tone wall (dark wainscot band), scuffs and stains near the floor."""
    rgb_u, h = tex_cmu(n, seed, base=upper, cols=cols, rows=rows, mortar=upper)
    u, v = grid(n)
    low = (v < split).astype(np.float32)
    rgb_l = rgb_u / hexc(upper)[None, None] * hexc(lower)[None, None]
    rgb = lerp(rgb_u, rgb_l, low)
    scuff = smooth(fnoise(n, 2.0, seed + 5), 1.0, 2.2) * (1 - smooth(v, 0.0, 0.25))
    rgb = lerp(rgb, rgb * 0.6, scuff * 0.6)
    st = fnoise(n, 2.2, seed + 6, aniso=(1, 10))
    rgb = lerp(rgb, rgb * 0.8, smooth(st, 1.0, 2.4) * 0.6)
    return rgb, h


def tex_floor(n, seed, base='#5c5d5f'):
    """Polished warehouse slab: saw cuts, trowel swirl, oil stains (it is very glossy -> wet look in renders)."""
    u, v = grid(n)
    lo, hi = fnoise(n, 3.0, seed), fnoise(n, 0.6, seed + 1)
    rgb = np.broadcast_to(hexc(base), (n, n, 3)) * (1 + 0.08 * lo + 0.03 * hi)[..., None]
    cut = 1 - smooth(np.minimum(np.abs(((u * 2) % 1) - 0.5), np.abs(((v * 2) % 1) - 0.5)), 0.4985, 0.4998)
    rgb = lerp(rgb, rgb * 0.5, cut)
    oil = smooth(fnoise(n, 3.2, seed + 2), 1.4, 2.2)
    rgb = lerp(rgb, rgb * 0.55, oil * 0.8)
    return rgb, 0.5 - 0.3 * cut + 0.02 * hi


def tex_glass_crack(n, seed):
    """Alpha-ish crack overlay for the cracked pane (used as base colour; white cracks on clear glass)."""
    cr = ridge(n, seed, 0.02, 2.0) + ridge(n, seed + 7, 0.015, 2.4) * 0.6
    rgb = np.broadcast_to(hexc('#9fb4bc'), (n, n, 3)) * 1.0
    rgb = lerp(rgb, np.array([0.95, 0.97, 0.98]), np.clip(cr, 0, 1))
    return rgb, 0.5 + 0.3 * np.clip(cr, 0, 1)


TEXTURES = {
    # name: (fn, size, normal strength)
    'concrete': (lambda n: tex_concrete(n, 11), 1024, 3.0),
    'cmu': (lambda n: tex_cmu(n, 12), 1024, 4.0),
    'rebar': (lambda n: tex_rust(n, 13), 256, 2.0),
    'door_wood': (lambda n: tex_wood(n, 14, '#5e3a22', along='v'), 1024, 1.5),
    'frame_wood': (lambda n: tex_wood(n, 15, '#4a2e1b', along='v'), 512, 1.0),
    'desk_wood': (lambda n: tex_wood(n, 16, '#8a5f3c', planks=0, along='u'), 1024, 1.0),
    'crate_wood': (lambda n: tex_wood(n, 17, '#a9814f', planks=4, along='u', var=0.1), 1024, 2.0),
    'metal_dark': (lambda n: tex_paint_metal(n, 18, '#2f3134', rust=0.1), 512, 1.0),
    'metal_grey': (lambda n: tex_paint_metal(n, 19, '#8d9093', rust=0.15), 512, 1.0),
    'metal_white': (lambda n: tex_paint_metal(n, 20, '#d9d8d2', rust=0.05, streak=0.2), 512, 0.5),
    'frame_alu': (lambda n: tex_paint_metal(n, 21, '#3d4044', rust=0.05), 512, 0.5),
    'fabric_dark': (lambda n: tex_fabric(n, 22, '#2b2c30'), 512, 1.0),
    'plastic_off': (lambda n: tex_plain(n, 23, '#e6e4de', 0.03), 256, 0.3),
    'plastic_black': (lambda n: tex_plain(n, 24, '#1f2023', 0.05), 256, 0.3),
    'glass_crack': (lambda n: tex_glass_crack(n, 25), 512, 1.0),
    'wall_paint': (lambda n: tex_painted_block(n, 26), 1024, 3.0),
    'floor': (lambda n: tex_floor(n, 27), 1024, 2.0),
    'ceiling': (lambda n: tex_plain(n, 28, '#3b3c3f', 0.06), 512, 0.5),
}


def build_textures(force=False):
    os.makedirs(TEX_DIR, exist_ok=True)
    for name, (fn, n, strength) in TEXTURES.items():
        col = os.path.join(TEX_DIR, f'{name}_col.png')
        nrm = os.path.join(TEX_DIR, f'{name}_nrm.png')
        if not force and os.path.exists(col) and os.path.exists(nrm):
            continue
        rgb, h = fn(n)
        _save_png(col, rgb)
        _save_png(nrm, normal_from_height(np.asarray(h, np.float32), strength * n / 256.0))
        log('texture', name)


def _save_png(path, rgb):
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


# ================================================================================================ materials
# name: dict(tex, col (fallback/tint), rough, metal, tile (studs per repeat), alpha, emit)
MATS = {
    'M_Concrete': dict(tex='concrete', col='#8a8986', rough=0.88, tile=8.0),
    'M_ConcreteCore': dict(tex='cmu', col='#7d7a74', rough=0.95, tile=4.0),
    'M_Rebar': dict(tex='rebar', col='#6a3d22', rough=0.8, metal=0.4, tile=1.0),
    'M_Pock': dict(col='#2a2a29', rough=0.95),
    'M_Chip': dict(col='#b4b1aa', rough=0.95),
    'M_Glass': dict(col='#9fb7c0', rough=0.03, alpha=0.28),
    'M_GlassCracked': dict(tex='glass_crack', col='#b9ccd2', rough=0.08, alpha=0.4, tile=6.0),
    'M_FrameAlu': dict(tex='frame_alu', col='#3d4044', rough=0.4, metal=0.7, tile=2.0),
    'M_DoorWood': dict(tex='door_wood', col='#5e3a22', rough=0.55, tile=4.0),
    'M_FrameWood': dict(tex='frame_wood', col='#4a2e1b', rough=0.6, tile=4.0),
    'M_Splinter': dict(tex='desk_wood', col='#b88a5c', rough=0.85, tile=2.0),
    'M_MetalBrass': dict(col='#b08d4f', rough=0.3, metal=0.9),
    'M_DeskWood': dict(tex='desk_wood', col='#8a5f3c', rough=0.5, tile=4.0),
    'M_MetalDark': dict(tex='metal_dark', col='#2f3134', rough=0.45, metal=0.6, tile=2.0),
    'M_MetalGrey': dict(tex='metal_grey', col='#8d9093', rough=0.4, metal=0.6, tile=2.0),
    'M_MetalWhite': dict(tex='metal_white', col='#d9d8d2', rough=0.35, metal=0.3, tile=2.0),
    'M_Chrome': dict(col='#c9cbcd', rough=0.15, metal=1.0),
    'M_Fabric': dict(tex='fabric_dark', col='#2b2c30', rough=0.95, tile=1.5),
    'M_PlasticOff': dict(tex='plastic_off', col='#e6e4de', rough=0.35, tile=1.0),
    'M_PlasticBlack': dict(tex='plastic_black', col='#1f2023', rough=0.5, tile=1.0),
    'M_CrateWood': dict(tex='crate_wood', col='#a9814f', rough=0.8, tile=4.0),
    'M_Glow': dict(col='#f4f7ff', rough=0.3, emit=6.0),
    'M_GlowDead': dict(col='#c9ccd0', rough=0.3, alpha=0.7),
    'M_WallPaint': dict(tex='wall_paint', col='#9c9a95', rough=0.85, tile=11.0),
    'M_Floor': dict(tex='floor', col='#5c5d5f', rough=0.22, tile=10.0),
    'M_Ceiling': dict(tex='ceiling', col='#3b3c3f', rough=0.9, tile=8.0),
    'M_HazardYellow': dict(col='#d6a92a', rough=0.6),
    'M_Accent': dict(col='#ff7a1a', rough=0.5),
}


def _img(stem, kind):
    p = os.path.join(TEX_DIR, f'{stem}_{kind}.png')
    if not os.path.exists(p):
        return None
    name = f'{stem}_{kind}.png'
    img = bpy.data.images.get(name) or bpy.data.images.load(p)
    if kind == 'nrm':
        img.colorspace_settings.name = 'Non-Color'
    return img


def material(name):
    m = bpy.data.materials.get(name)
    if m:
        return m
    s = MATS[name]
    m = bpy.data.materials.new(name)
    try:
        m.use_nodes = True
    except Exception:
        pass
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new('ShaderNodeOutputMaterial')
    bsdf = nt.nodes.new('ShaderNodeBsdfPrincipled')
    out.location, bsdf.location = (400, 0), (100, 0)
    nt.links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
    bsdf.inputs['Roughness'].default_value = s.get('rough', 0.8)
    bsdf.inputs['Metallic'].default_value = s.get('metal', 0.0)
    bsdf.inputs['Base Color'].default_value = lin(s['col'])
    m.diffuse_color = lin(s['col'])
    if s.get('tex'):
        img = _img(s['tex'], 'col')
        if img:
            t = nt.nodes.new('ShaderNodeTexImage')
            t.image, t.location = img, (-400, 200)
            nt.links.new(t.outputs['Color'], bsdf.inputs['Base Color'])
        nimg = _img(s['tex'], 'nrm')
        if nimg:
            tn = nt.nodes.new('ShaderNodeTexImage')
            tn.image, tn.location = nimg, (-400, -200)
            nm = nt.nodes.new('ShaderNodeNormalMap')
            nm.location = (-150, -200)
            nt.links.new(tn.outputs['Color'], nm.inputs['Color'])
            nt.links.new(nm.outputs['Normal'], bsdf.inputs['Normal'])
    if s.get('emit'):
        bsdf.inputs['Emission Color'].default_value = lin(s['col'])
        bsdf.inputs['Emission Strength'].default_value = s['emit']
    if s.get('alpha') is not None:
        bsdf.inputs['Alpha'].default_value = s['alpha']
        try:
            m.surface_render_method = 'BLENDED'
        except Exception:
            pass
    return m


# ================================================================================================ mesh builder
class MB:
    """Geometry accumulator in ASSET space (studs). to_object() writes a mesh whose object origin is `pivot`
    while UVs are box-projected from asset-space positions, so every state of a module shares texel placement."""

    def __init__(self):
        self.V = []          # Vector
        self.F = []          # (indices, material, smooth)

    def _add(self, pts):
        i = len(self.V)
        self.V.extend(Vector(p) for p in pts)
        return list(range(i, i + len(pts)))

    def face(self, pts, mat, smooth=False):
        if len(pts) >= 3:
            self.F.append((self._add(pts), mat, smooth))

    def face_out(self, pts, mat, outward, smooth=False):
        """Face whose normal points along `outward` (flips the winding if needed)."""
        pts = [Vector(p) for p in pts]
        n = (pts[1] - pts[0]).cross(pts[2] - pts[0])
        if n.dot(Vector(outward)) < 0:
            pts.reverse()
        self.face(pts, mat, smooth)

    def box(self, mn, mx, mat, bev=0.0, M=None):
        mn, mx = Vector(mn), Vector(mx)
        if bev > 0:
            bm = bmesh.new()
            bmesh.ops.create_cube(bm, size=1.0)
            c, s = (mn + mx) / 2, mx - mn
            for v in bm.verts:
                v.co = Vector((c.x + v.co.x * s.x, c.y + v.co.y * s.y, c.z + v.co.z * s.z))
            b = min(bev, min(s) * 0.45)
            bmesh.ops.bevel(bm, geom=list(bm.edges), offset=b, segments=1, affect='EDGES', profile=0.5)
            self.add_bm(bm, mat, M)
            bm.free()
            return
        x0, y0, z0 = mn
        x1, y1, z1 = mx
        P = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0), (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        if M is not None:
            P = [M @ Vector(p) for p in P]
        for q in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (3, 0, 4, 7)):
            self.face([P[k] for k in q], mat)

    def add_bm(self, bm, mat, M=None, smooth=False):
        base = len(self.V)
        idx = {}
        for k, v in enumerate(bm.verts):
            idx[v] = base + k
            self.V.append((M @ v.co) if M is not None else v.co.copy())
        for f in bm.faces:
            self.F.append(([idx[v] for v in f.verts], mat, smooth))

    def hull(self, pts, mat, M=None, smooth=False):
        bm = bmesh.new()
        for p in pts:
            bm.verts.new(p)
        bmesh.ops.convex_hull(bm, input=list(bm.verts))
        for f in [f for f in bm.faces]:
            pass
        loose = [v for v in bm.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(bm, geom=loose, context='VERTS')
        bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
        self.add_bm(bm, mat, M, smooth)
        bm.free()

    def cyl(self, p0, p1, r, mat, seg=8, cap=True, r1=None, smooth=True):
        p0, p1 = Vector(p0), Vector(p1)
        ax = p1 - p0
        if ax.length < 1e-6:
            return
        R = ax.normalized().to_track_quat('Z', 'Y').to_matrix()
        r1 = r if r1 is None else r1
        ring0 = [p0 + R @ Vector((r * math.cos(2 * math.pi * i / seg), r * math.sin(2 * math.pi * i / seg), 0)) for i in range(seg)]
        ring1 = [p1 + R @ Vector((r1 * math.cos(2 * math.pi * i / seg), r1 * math.sin(2 * math.pi * i / seg), 0)) for i in range(seg)]
        for i in range(seg):
            j = (i + 1) % seg
            self.face([ring0[i], ring0[j], ring1[j], ring1[i]], mat, smooth)
        if cap:
            self.face(list(reversed(ring0)), mat)
            if r1 > 1e-4:
                self.face(ring1, mat)

    def sweep(self, pts, r, mat, seg=6, cap=True):
        pts = [Vector(p) for p in pts]
        rings = []
        for i, p in enumerate(pts):
            d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            R = d.to_track_quat('Z', 'Y').to_matrix()
            rings.append([p + R @ Vector((r * math.cos(2 * math.pi * k / seg), r * math.sin(2 * math.pi * k / seg), 0))
                          for k in range(seg)])
        for a, b in zip(rings, rings[1:]):
            for k in range(seg):
                j = (k + 1) % seg
                self.face([a[k], a[j], b[j], b[k]], mat, True)
        if cap:
            self.face(list(reversed(rings[0])), mat)
            self.face(rings[-1], mat)

    def prism_y(self, poly, y0, y1, mat_front, mat_back=None, mat_side=None, caps=(True, True), sides=None):
        """Extrude a 2D polygon in (x, z) between y0 (front, -Y side) and y1 (back). `sides` = list of booleans
        per edge (False = skip that side face, it is shared with a neighbour)."""
        mat_back = mat_back or mat_front
        mat_side = mat_side or mat_front
        n = len(poly)
        F = [Vector((x, y0, z)) for x, z in poly]
        B = [Vector((x, y1, z)) for x, z in poly]
        if caps[0]:
            self.face_out(F, mat_front, (0, -1, 0))
        if caps[1]:
            self.face_out(B, mat_back, (0, 1, 0))
        cx = sum(p[0] for p in poly) / n
        cz = sum(p[1] for p in poly) / n
        for i in range(n):
            if sides is not None and not sides[i]:
                continue
            j = (i + 1) % n
            mid = (F[i] + F[j]) / 2
            self.face_out([F[i], F[j], B[j], B[i]], mat_side, (mid.x - cx, 0, mid.z - cz))

    def tris(self):
        return sum(len(ix) - 2 for ix, _, _ in self.F)

    def bounds(self):
        if not self.V:
            return Vector((0, 0, 0)), Vector((0, 0, 0))
        xs = [v.x for v in self.V]
        ys = [v.y for v in self.V]
        zs = [v.z for v in self.V]
        return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))

    def to_object(self, name, coll, pivot=(0, 0, 0), sharp=40.0):
        pivot = Vector(pivot)
        bm = bmesh.new()
        uvl = bm.loops.layers.uv.new('UVMap')
        mats = []
        verts = [bm.verts.new(v - pivot) for v in self.V]
        for ix, mname, sm in self.F:
            try:
                f = bm.faces.new([verts[i] for i in ix])
            except ValueError:
                continue
            if mname not in mats:
                mats.append(mname)
            f.material_index = mats.index(mname)
            f.smooth = sm
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bm.normal_update()
        for f in bm.faces:
            tile = MATS[mats[f.material_index]].get('tile', 4.0)
            n = f.normal
            ax = max(range(3), key=lambda i: abs(n[i]))
            for l in f.loops:
                co = l.vert.co + pivot
                if ax == 0:
                    u, v = (co.y if n.x > 0 else -co.y), co.z
                elif ax == 1:
                    u, v = (-co.x if n.y > 0 else co.x), co.z
                else:
                    u, v = co.x, (co.y if n.z > 0 else -co.y)
                l[uvl].uv = (u / tile, v / tile)
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        for mn in mats:
            me.materials.append(material(mn))
        try:
            me.set_sharp_from_angle(angle=math.radians(sharp))
        except Exception:
            pass
        o = bpy.data.objects.new(name, me)
        o.location = pivot
        coll.objects.link(o)
        return o


# ================================================================================================ 2D Voronoi fracture
def clip_poly(poly, tags, n, c, tag):
    """Clip a convex polygon (list of (x, z)) with edge tags against n.p <= c. Returns (poly, tags)."""
    out, otags = [], []
    m = len(poly)
    for i in range(m):
        p, q = poly[i], poly[(i + 1) % m]
        dp = n[0] * p[0] + n[1] * p[1] - c
        dq = n[0] * q[0] + n[1] * q[1] - c
        if dp <= 1e-9:
            out.append(p)
            otags.append(tags[i])
            if dq > 1e-9:
                t = dp / (dp - dq)
                out.append((p[0] + t * (q[0] - p[0]), p[1] + t * (q[1] - p[1])))
                otags.append(tag)
        elif dq <= 1e-9:
            t = dp / (dp - dq)
            out.append((p[0] + t * (q[0] - p[0]), p[1] + t * (q[1] - p[1])))
            otags.append(tags[i])
    # drop near-duplicate points
    clean, ctags = [], []
    for p, t in zip(out, otags):
        if clean and abs(p[0] - clean[-1][0]) < 1e-7 and abs(p[1] - clean[-1][1]) < 1e-7:
            continue
        clean.append(p)
        ctags.append(t)
    if len(clean) > 1 and abs(clean[0][0] - clean[-1][0]) < 1e-7 and abs(clean[0][1] - clean[-1][1]) < 1e-7:
        clean.pop()
        ctags.pop()
    return clean, ctags


def voronoi_rect(x0, z0, x1, z1, sites):
    """Exact Voronoi cells of `sites` clipped to the rectangle. Each cell: dict(site, poly, tags) where tags[i] is
    the neighbour index across edge i (or -1 for the rectangle boundary)."""
    cells = []
    for i, s in enumerate(sites):
        poly = [(x0, z0), (x1, z0), (x1, z1), (x0, z1)]
        tags = [-1, -1, -1, -1]
        for j, t in enumerate(sites):
            if j == i:
                continue
            n = (t[0] - s[0], t[1] - s[1])
            c = n[0] * (s[0] + t[0]) / 2 + n[1] * (s[1] + t[1]) / 2
            poly, tags = clip_poly(poly, tags, n, c, j)
            if len(poly) < 3:
                break
        if len(poly) >= 3:
            cells.append(dict(site=s, poly=poly, tags=tags, index=i))
    return cells


def poly_area(poly):
    a = 0.0
    for i in range(len(poly)):
        x0, z0 = poly[i]
        x1, z1 = poly[(i + 1) % len(poly)]
        a += x0 * z1 - x1 * z0
    return a / 2


def poly_centroid(poly):
    return (sum(p[0] for p in poly) / len(poly), sum(p[1] for p in poly) / len(poly))


def inset_poly(poly, d):
    """Shrink a convex polygon toward its centroid by about d."""
    cx, cz = poly_centroid(poly)
    out = []
    for x, z in poly:
        dx, dz = x - cx, z - cz
        L = math.hypot(dx, dz)
        k = max(0.0, (L - d)) / L if L > 1e-9 else 0
        out.append((cx + dx * k, cz + dz * k))
    return out


def point_in_poly(pt, poly):
    x, z = pt
    inside = False
    n = len(poly)
    for i in range(n):
        x0, z0 = poly[i]
        x1, z1 = poly[(i + 1) % n]
        if (z0 > z) != (z1 > z):
            xi = x0 + (z - z0) * (x1 - x0) / (z1 - z0)
            if x < xi:
                inside = not inside
    return inside


def poly_hits_rect(poly, rx0, rz0, rx1, rz1):
    """True if the convex polygon overlaps the rectangle (SAT on the rect axes + polygon edges)."""
    xs = [p[0] for p in poly]
    zs = [p[1] for p in poly]
    if max(xs) <= rx0 or min(xs) >= rx1 or max(zs) <= rz0 or min(zs) >= rz1:
        return False
    rect = [(rx0, rz0), (rx1, rz0), (rx1, rz1), (rx0, rz1)]
    n = len(poly)
    for i in range(n):
        ex, ez = poly[(i + 1) % n][0] - poly[i][0], poly[(i + 1) % n][1] - poly[i][1]
        ax = (-ez, ex)
        pa = [ax[0] * p[0] + ax[1] * p[1] for p in poly]
        ra = [ax[0] * p[0] + ax[1] * p[1] for p in rect]
        if max(pa) <= min(ra) + 1e-9 or max(ra) <= min(pa) + 1e-9:
            return False
    return True


# ================================================================================================ collision data
def obox(center, size, rot=(0, 0, 0)):
    return dict(center=[round(float(v), 4) for v in center], size=[round(float(v), 4) for v in size],
                rotation=[round(float(v), 3) for v in rot])


def box_mm(mn, mx, rot=(0, 0, 0)):
    mn, mx = Vector(mn), Vector(mx)
    return obox((mn + mx) / 2, mx - mn, rot)


# ================================================================================================ export + verify
def obj_tris(o):
    return sum(len(p.vertices) - 2 for p in o.data.polygons)


def obj_bounds(o):
    cs = [o.matrix_world @ Vector(c) for c in o.bound_box]
    return (Vector((min(c.x for c in cs), min(c.y for c in cs), min(c.z for c in cs))),
            Vector((max(c.x for c in cs), max(c.y for c in cs), max(c.z for c in cs))))


def r3(v):
    return [round(float(x), 4) for x in v]


def export_module(asset_id, objects, rig, out_dir):
    """Write <id>.glb (selected meshes only, modifiers applied, +Y up, no extras) and <id>.rig.json."""
    os.makedirs(out_dir, exist_ok=True)
    bpy.ops.object.select_all(action='DESELECT')
    for o in objects:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    glb = os.path.join(out_dir, asset_id + '.glb')
    res = bpy.ops.export_scene.gltf(filepath=glb, export_format='GLB', use_selection=True, export_yup=True,
                                    export_apply=True, export_materials='EXPORT', export_cameras=False,
                                    export_lights=False, export_extras=False, export_animations=False,
                                    export_image_format='AUTO')
    if 'FINISHED' not in res:
        raise RuntimeError('gltf export failed ' + glb)
    parts = {}
    total = 0
    gmn = Vector((1e9, 1e9, 1e9))
    gmx = -gmn
    for o in objects:
        mn, mx = obj_bounds(o)
        t = obj_tris(o)
        total += t
        gmn = Vector(map(min, gmn, mn))
        gmx = Vector(map(max, gmx, mx))
        mats = [m.name for m in o.data.materials if m]
        p = dict(pivot=r3(o.location), bboxMin=r3(mn), bboxMax=r3(mx), tris=t, materials=mats)
        if any(MATS.get(m, {}).get('emit') for m in mats):
            p['glowColor'] = [int(255 * c) for c in hexc(MATS[next(m for m in mats if MATS[m].get('emit'))]['col'])]
        parts[o.name] = p
    rig = dict(rig)
    rig.update(dict(contract=1, category='destruction', trisTotal=total, bboxMin=r3(gmn), bboxMax=r3(gmx), parts=parts))
    with open(glb, 'rb') as f:
        rig['glbSha256'] = hashlib.sha256(f.read()).hexdigest()
    with open(os.path.join(out_dir, asset_id + '.rig.json'), 'w', encoding='utf-8') as f:
        json.dump(rig, f, indent=1)
    log('exported', asset_id, 'parts', len(parts), 'tris', total)
    return glb, rig


def verify_glb(glb, rig):
    """Re-import into an empty scene and check names, triangle counts, pivots and textures. Returns problems."""
    problems = []
    scene = bpy.data.scenes.new('_verify')
    win_scene = bpy.context.window.scene if bpy.context.window else None
    old = bpy.context.scene
    bpy.context.window.scene = scene if bpy.context.window else None
    try:
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=glb)
        new = [o for o in bpy.data.objects if o not in before and o.type == 'MESH']
        names = {o.name.split('.')[0]: o for o in new}
        for pname, p in rig['parts'].items():
            o = names.get(pname)
            if o is None:
                problems.append(f'missing part {pname}')
                continue
            t = obj_tris(o)
            if t != p['tris']:
                problems.append(f'{pname}: tris {t} != {p["tris"]}')
            loc = o.matrix_world.translation
            if (loc - Vector(p['pivot'])).length > 1e-3:
                problems.append(f'{pname}: pivot {r3(loc)} != {p["pivot"]}')
            for m in o.data.materials:
                if m and MATS.get(m.name.split('.')[0], {}).get('tex'):
                    has = any(n.type == 'TEX_IMAGE' and n.image for n in m.node_tree.nodes)
                    if not has:
                        problems.append(f'{pname}: material {m.name} lost its texture')
        extra = set(names) - set(rig['parts'])
        if extra:
            problems.append(f'unexpected objects {sorted(extra)}')
        for o in new:
            me = o.data
            bpy.data.objects.remove(o)
            if me.users == 0:
                bpy.data.meshes.remove(me)
    finally:
        if bpy.context.window:
            bpy.context.window.scene = old
        bpy.data.scenes.remove(scene)
    return problems


def verify_glb_background(glb, rig):
    """Background mode has no window: import into the current scene inside a temp collection."""
    problems = []
    coll = bpy.data.collections.new('_verify')
    bpy.context.scene.collection.children.link(coll)
    lc = bpy.context.view_layer.layer_collection.children[coll.name]
    old_active = bpy.context.view_layer.active_layer_collection
    bpy.context.view_layer.active_layer_collection = lc
    before = set(bpy.data.objects)
    try:
        bpy.ops.import_scene.gltf(filepath=glb)
        new = [o for o in bpy.data.objects if o not in before]
        meshes = [o for o in new if o.type == 'MESH']
        by = {}
        for o in meshes:
            by[o.name.split('.')[0]] = o
        for pname, p in rig['parts'].items():
            o = by.get(pname)
            if o is None:
                problems.append(f'missing part {pname}')
                continue
            t = obj_tris(o)
            if t != p['tris']:
                problems.append(f'{pname}: tris {t} != {p["tris"]}')
            loc = o.matrix_world.translation
            if (loc - Vector(p['pivot'])).length > 1e-3:
                problems.append(f'{pname}: pivot {r3(loc)} != {p["pivot"]}')
            for m in o.data.materials:
                base = m.name.split('.')[0] if m else ''
                if m and MATS.get(base, {}).get('tex'):
                    if not any(n.type == 'TEX_IMAGE' and n.image for n in m.node_tree.nodes):
                        problems.append(f'{pname}: material {m.name} lost its texture')
        extra = set(by) - set(rig['parts'])
        if extra:
            problems.append(f'unexpected objects {sorted(extra)}')
    finally:
        for o in list(coll.all_objects):
            me = o.data if o.type == 'MESH' else None
            bpy.data.objects.remove(o)
            if me is not None and me.users == 0:
                bpy.data.meshes.remove(me)
        for o in [o for o in bpy.data.objects if o not in before]:
            bpy.data.objects.remove(o)
        bpy.context.view_layer.active_layer_collection = old_active
        bpy.data.collections.remove(coll)
    return problems


# ================================================================================================ render (Cycles CPU)
def setup_cycles(scene, res=(960, 540), samples=32):
    r = scene.render
    r.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = 'OPENIMAGEDENOISE'
        scene.cycles.denoising_prefilter = 'FAST'
    except Exception:
        pass
    scene.cycles.max_bounces = 6
    scene.cycles.use_auto_tile = True
    scene.cycles.tile_size = 256
    r.resolution_x, r.resolution_y = res
    r.resolution_percentage = 100
    r.image_settings.file_format = 'PNG'
    r.film_transparent = False
    vs = scene.view_settings
    vs.view_transform = 'AgX'
    try:
        vs.look = 'AgX - Medium High Contrast'
    except Exception:
        pass


def studio(scene, floor=True, world=0.35, key=900.0):
    """Neutral warehouse-grey studio: floor plane, key area light, rim light, dim world."""
    coll = bpy.data.collections.get('_Studio') or bpy.data.collections.new('_Studio')
    if coll.name not in scene.collection.children:
        scene.collection.children.link(coll)
    w = bpy.data.worlds.get('_StudioWorld') or bpy.data.worlds.new('_StudioWorld')
    scene.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    bg = w.node_tree.nodes.get('Background')
    if bg:
        bg.inputs['Color'].default_value = (0.05, 0.055, 0.06, 1)
        bg.inputs['Strength'].default_value = world
    if floor and not bpy.data.objects.get('_Floor'):
        mb = MB()
        mb.box((-60, -40, -0.2), (60, 40, 0.0), 'M_Floor')
        mb.to_object('_Floor', coll)
    for name, loc, rot, energy, size in (('_Key', (-14, -18, 22), (math.radians(50), 0, math.radians(-35)), key, 14),
                                         ('_Rim', (16, 14, 16), (math.radians(-55), 0, math.radians(150)), key * 0.5, 10),
                                         ('_Fill', (10, -22, 8), (math.radians(75), 0, math.radians(20)), key * 0.25, 12)):
        o = bpy.data.objects.get(name)
        if o is None:
            ld = bpy.data.lights.new(name, 'AREA')
            o = bpy.data.objects.new(name, ld)
            coll.objects.link(o)
        o.data.energy = energy
        o.data.size = size
        o.location = loc
        o.rotation_euler = rot
    return coll


def camera(scene, loc, target, lens=35.0, ortho=None):
    cam = bpy.data.objects.get('_Cam')
    if cam is None:
        cd = bpy.data.cameras.new('_Cam')
        cam = bpy.data.objects.new('_Cam', cd)
        scene.collection.objects.link(cam)
    cam.data.type = 'ORTHO' if ortho else 'PERSP'
    if ortho:
        cam.data.ortho_scale = ortho
    cam.data.lens = lens
    cam.data.clip_end = 1000
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler()
    scene.camera = cam
    return cam


def render(scene, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    log('rendered', path)


def r15_proxy(coll, loc, rot_z=0.0, name='_R15'):
    """Blocky R15-scale figure (5.2 studs tall) for scale and traversal checks."""
    mb = MB()
    x, y, z = loc
    mb.box((x - 0.95, y - 0.5, z + 0.0), (x - 0.05, y + 0.5, z + 2.1), 'M_Fabric')
    mb.box((x + 0.05, y - 0.5, z + 0.0), (x + 0.95, y + 0.5, z + 2.1), 'M_Fabric')
    mb.box((x - 1.0, y - 0.5, z + 2.1), (x + 1.0, y + 0.5, z + 4.1), 'M_Accent')
    mb.box((x - 2.0, y - 0.5, z + 2.2), (x - 1.0, y + 0.5, z + 4.1), 'M_PlasticOff')
    mb.box((x + 1.0, y - 0.5, z + 2.2), (x + 2.0, y + 0.5, z + 4.1), 'M_PlasticOff')
    mb.box((x - 0.55, y - 0.55, z + 4.1), (x + 0.55, y + 0.55, z + 5.2), 'M_PlasticOff', bev=0.15)
    o = mb.to_object(name, coll, pivot=loc)
    o.rotation_euler = (0, 0, rot_z)
    return o


def collision_viz(coll, boxes, name, offset=(0, 0, 0)):
    """Translucent orange boxes showing rig.json collision (render evidence)."""
    m = bpy.data.materials.get('_ColViz')
    if m is None:
        MATS['_ColViz'] = dict(col='#ff7a1a', rough=0.5, alpha=0.35)
        m = material('_ColViz')
    mb = MB()
    for b in boxes:
        c, s = Vector(b['center']) + Vector(offset), Vector(b['size'])
        M = Matrix.Translation(c) @ Matrix.Rotation(math.radians(b['rotation'][2]), 4, 'Z') @ \
            Matrix.Rotation(math.radians(b['rotation'][1]), 4, 'Y') @ Matrix.Rotation(math.radians(b['rotation'][0]), 4, 'X')
        mb.box(-s / 2, s / 2, '_ColViz', M=M)
    return mb.to_object(name, coll)


def write_tracker(out_dir, asset_id, display, budget, ref, rows):
    """TRACKER.md from the template; rows = {step: (done, note)} for steps 1-9 (10-12 belong to main)."""
    steps = ['Reference analysed (proportions, parts, palette and markings written down)',
             'Blockout (primitive proxy, correct size against R15)',
             'Geometry (refined silhouette, separated parts / states)',
             'Surface details (bevels, grooves, damage detail)',
             'UV mapping (no overlaps except mirrored trims, even texel density)',
             'Materials (PBR maps, palette)',
             'Optimisation (under the triangle budget, parts merged, no hidden faces)',
             'Animation preparation (pivots, sockets, state swap / rig-check renders)',
             'Blender render (hero shot, compared with the reference)',
             'Roblox import (MeshParts, rig built, scale checked in game)',
             'Shop / loadout integration (n/a for environment modules: placed by EnvDev / maps)',
             'Gameplay testing (state swaps, collision and sync seen from a second client)']
    L = [f'# {display} (`{asset_id}`): asset tracker', '',
         f'Reference: `{ref}` · Lane: destruction · Budget: {budget}', '',
         '| # | Step | Owner | Status | Notes / evidence |', '|---|---|---|---|---|']
    for i, s in enumerate(steps, 1):
        done, note = rows.get(i, (False, ''))
        owner = 'lane' if i <= 9 else 'main'
        L.append(f'| {i} | {s} | {owner} | {"☑" if done else "☐"} | {note} |')
    L += ['', 'Generated by `blackline/blender/destruction/build_destruction.py`; re-running the build rewrites this file.',
          'Steps 10-12 belong to the main session.', '']
    with open(os.path.join(out_dir, 'TRACKER.md'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(L))
