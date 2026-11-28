"""Canal Ward - render-only rain: wet shading, distance/height fog, rain streaks lit by nearby lamps and neon, splashes
and puddle/canal ripples, drips off awnings and the market eaves, downpipe gushes, steam, lamp haze cones, lightning.

Nothing here is exported: the GLBs carry the plain materials and real puddle meshes, and Roblox gets its weather from
tools/roblox (particles, lighting, sound). Everything built here goes into the CW_RenderFX collection, rebuilt per shot
because streak density, facing and fade depend on the camera.
"""
import math
import random

import bpy
import numpy as np
from mathutils import Vector

from cw_common import WET, Lb, log

FX_COLL = 'CW_RenderFX'


# ------------------------------------------------------------------------------------------------ node helpers
def _sock(node, ident, out=False):
    for s in (node.outputs if out else node.inputs):
        if s.identifier == ident:
            return s
    raise KeyError(ident)


def _n(nt, kind, loc=(0, 0), **vals):
    n = nt.nodes.new(kind)
    n.location = loc
    for k, v in vals.items():
        n.inputs[k].default_value = v
    return n


def _math(nt, op, a, b=None, loc=(0, 0)):
    m = nt.nodes.new('ShaderNodeMath')
    m.operation = op
    m.location = loc
    for i, v in enumerate((a, b)):
        if v is None:
            continue
        if isinstance(v, (int, float)):
            m.inputs[i].default_value = v
        else:
            nt.links.new(v, m.inputs[i])
    return m.outputs[0]


def _maprange(nt, v, fmin, fmax, tmin=0.0, tmax=1.0, loc=(0, 0)):
    m = nt.nodes.new('ShaderNodeMapRange')
    m.location = loc
    m.clamp = True
    m.inputs['From Min'].default_value = fmin
    m.inputs['From Max'].default_value = fmax
    m.inputs['To Min'].default_value = tmin
    m.inputs['To Max'].default_value = tmax
    nt.links.new(v, m.inputs['Value'])
    return m.outputs['Result']


def _noise(nt, vec, scale, detail=3.0, rough=0.55, mapping=None, loc=(0, 0)):
    if mapping is not None:
        mp = nt.nodes.new('ShaderNodeMapping')
        mp.inputs['Scale'].default_value = mapping
        nt.links.new(vec, mp.inputs['Vector'])
        vec = mp.outputs['Vector']
    nz = nt.nodes.new('ShaderNodeTexNoise')
    nz.location = loc
    nz.inputs['Scale'].default_value = scale
    nz.inputs['Detail'].default_value = detail
    nz.inputs['Roughness'].default_value = rough
    nt.links.new(vec, nz.inputs['Vector'])
    return nz.outputs['Fac']


def _bsdf(m):
    for n in m.node_tree.nodes:
        if n.type == 'BSDF_PRINCIPLED':
            return n
    return None


def _mul_color(nt, bsdf, factor_socket):
    """Base Color *= factor (scalar socket)."""
    src = bsdf.inputs['Base Color'].links[0].from_socket if bsdf.inputs['Base Color'].is_linked else None
    mix = nt.nodes.new('ShaderNodeMix')
    mix.data_type = 'RGBA'
    mix.blend_type = 'MULTIPLY'
    _sock(mix, 'Factor_Float').default_value = 1.0
    if src is not None:
        nt.links.new(src, _sock(mix, 'A_Color'))
    else:
        _sock(mix, 'A_Color').default_value = bsdf.inputs['Base Color'].default_value
    comb = nt.nodes.new('ShaderNodeCombineColor')
    for i in range(3):
        nt.links.new(factor_socket, comb.inputs[i])
    nt.links.new(comb.outputs[0], _sock(mix, 'B_Color'))
    nt.links.new(_sock(mix, 'Result_Color', out=True), bsdf.inputs['Base Color'])


# ------------------------------------------------------------------------------------------------ wet shading
def _wet_ground(m):
    nt = m.node_tree
    bsdf = _bsdf(m)
    r0 = bsdf.inputs['Roughness'].default_value
    geo = _n(nt, 'ShaderNodeNewGeometry', (-1600, -900))
    pos = geo.outputs['Position']
    mask = _maprange(nt, _noise(nt, pos, 1.0, 4.0, 0.55, mapping=(0.05, 0.05, 0.05)), 0.53, 0.6)        # puddles
    sheen = _maprange(nt, _noise(nt, pos, 1.0, 2.0, 0.5, mapping=(0.35, 0.35, 0.35)), 0.3, 0.7)        # damp/wet
    rough_wet = _math(nt, 'MULTIPLY', _math(nt, 'SUBTRACT', 1.0, _math(nt, 'MULTIPLY', sheen, 0.45)), r0 * 0.5)
    mixr = nt.nodes.new('ShaderNodeMix')
    mixr.data_type = 'FLOAT'
    nt.links.new(mask, _sock(mixr, 'Factor_Float'))
    nt.links.new(rough_wet, _sock(mixr, 'A_Float'))
    _sock(mixr, 'B_Float').default_value = 0.03
    nt.links.new(_sock(mixr, 'Result_Float', out=True), bsdf.inputs['Roughness'])
    dark = _math(nt, 'SUBTRACT', 0.66, _math(nt, 'MULTIPLY', mask, 0.26))
    _mul_color(nt, bsdf, dark)
    # flatten the normal map inside puddles, add fine rain ripples there
    nsrc = bsdf.inputs['Normal'].links[0].from_socket if bsdf.inputs['Normal'].is_linked else geo.outputs['Normal']
    mixn = nt.nodes.new('ShaderNodeMix')
    mixn.data_type = 'VECTOR'
    nt.links.new(mask, _sock(mixn, 'Factor_Float'))
    nt.links.new(nsrc, _sock(mixn, 'A_Vector'))
    nt.links.new(geo.outputs['Normal'], _sock(mixn, 'B_Vector'))
    bump = _n(nt, 'ShaderNodeBump', (-200, -700), Distance=0.05)
    nt.links.new(_math(nt, 'MULTIPLY', mask, 0.35), bump.inputs['Strength'])
    nt.links.new(_noise(nt, pos, 2.6, 2.0, 0.6), bump.inputs['Height'])
    nt.links.new(_sock(mixn, 'Result_Vector', out=True), bump.inputs['Normal'])
    nt.links.new(bump.outputs['Normal'], bsdf.inputs['Normal'])


def _wet_wall(m):
    nt = m.node_tree
    bsdf = _bsdf(m)
    r0 = bsdf.inputs['Roughness'].default_value
    geo = _n(nt, 'ShaderNodeNewGeometry', (-1600, -900))
    pos = geo.outputs['Position']
    streak = _maprange(nt, _noise(nt, pos, 1.0, 3.0, 0.5, mapping=(1.1, 1.1, 0.05)), 0.42, 0.72)
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(pos, sep.inputs[0])
    splash = _maprange(nt, sep.outputs['Z'], 0.5, 3.0, 1.0, 0.0)
    wet = _math(nt, 'MAXIMUM', streak, splash)
    nt.links.new(_math(nt, 'MAXIMUM', _math(nt, 'MULTIPLY', _math(nt, 'SUBTRACT', 1.0, _math(nt, 'MULTIPLY', wet, 0.55)),
                                                   r0 * 0.82), 0.16), bsdf.inputs['Roughness'])
    _mul_color(nt, bsdf, _math(nt, 'SUBTRACT', 0.8, _math(nt, 'MULTIPLY', wet, 0.2)))


def _wet_gloss(m):
    nt = m.node_tree
    bsdf = _bsdf(m)
    if not bsdf.inputs['Roughness'].is_linked:
        bsdf.inputs['Roughness'].default_value = max(0.1, bsdf.inputs['Roughness'].default_value * 0.45)
    v = _n(nt, 'ShaderNodeValue', (-600, -600))
    v.outputs[0].default_value = 0.82
    _mul_color(nt, bsdf, v.outputs[0])


def _ripple_surface(m, strength, scale_big, scale_fine):
    nt = m.node_tree
    bsdf = _bsdf(m)
    geo = _n(nt, 'ShaderNodeNewGeometry', (-1200, -600))
    pos = geo.outputs['Position']
    h = _math(nt, 'ADD', _math(nt, 'MULTIPLY', _noise(nt, pos, scale_big, 3.0, 0.5), 1.0),
              _math(nt, 'MULTIPLY', _noise(nt, pos, scale_fine, 2.0, 0.65), 0.6))
    bump = _n(nt, 'ShaderNodeBump', (-200, -600), Strength=strength, Distance=0.1)
    nt.links.new(h, bump.inputs['Height'])
    nt.links.new(bump.outputs['Normal'], bsdf.inputs['Normal'])


def wetify():
    n = 0
    for group, fn in (('ground', _wet_ground), ('wall', _wet_wall), ('gloss', _wet_gloss)):
        for name in WET[group]:
            m = bpy.data.materials.get(name)
            if m is None or m.get('wet'):
                continue
            fn(m)
            m['wet'] = True
            n += 1
    _ripple_surface(bpy.data.materials['water'], 0.22, 0.25, 9.0)
    _ripple_surface(bpy.data.materials['puddle'], 0.12, 0.8, 14.0)
    log('wet materials', n)


# ------------------------------------------------------------------------------------------------ fog
def add_fog(color, density=0.006, strength=1.0, height=70.0, floor=0.45):
    """Exponential distance fog, thicker near the ground, mixed into every surface (the world volume renders black
    on this machine's EEVEE). FX materials handle their own fade."""
    col = Lb.srgb(color)
    for m in bpy.data.materials:
        if m.get('fx') or m.get('fog') or not m.node_tree:
            continue
        nt = m.node_tree
        out = next((n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL'), None)
        if out is None or not out.inputs['Surface'].is_linked:
            continue
        sh = out.inputs['Surface'].links[0].from_socket
        cam = _n(nt, 'ShaderNodeCameraData', (-400, 600))
        geo = _n(nt, 'ShaderNodeNewGeometry', (-400, 800))
        sep = nt.nodes.new('ShaderNodeSeparateXYZ')
        nt.links.new(geo.outputs['Position'], sep.inputs[0])
        f = _math(nt, 'SUBTRACT', 1.0, _math(nt, 'EXPONENT', _math(nt, 'MULTIPLY', cam.outputs['View Distance'], -density)))
        hz = _maprange(nt, sep.outputs['Z'], 0.0, height, 1.0, floor)
        fac = _math(nt, 'MINIMUM', _math(nt, 'MULTIPLY', f, hz), 0.97)
        em = _n(nt, 'ShaderNodeEmission', (200, 500))
        em.inputs['Color'].default_value = col
        em.inputs['Strength'].default_value = strength
        mix = nt.nodes.new('ShaderNodeMixShader')
        mix.location = (450, 300)
        nt.links.new(fac, mix.inputs['Fac'])
        nt.links.new(sh, mix.inputs[1])
        nt.links.new(em.outputs['Emission'], mix.inputs[2])
        nt.links.new(mix.outputs['Shader'], out.inputs['Surface'])
        m['fog'] = True


# ------------------------------------------------------------------------------------------------ FX materials
def _fx_mat(name, kind, strength, alpha, fade_far):
    m = bpy.data.materials.get(name)
    if m:
        return m
    m = bpy.data.materials.new(name)
    m['fx'] = True
    try:
        m.use_nodes = True
    except Exception:
        pass
    nt = m.node_tree
    nt.nodes.clear()
    out = _n(nt, 'ShaderNodeOutputMaterial', (900, 0))
    attr = nt.nodes.new('ShaderNodeAttribute')
    attr.attribute_name = 'rcol'
    attr.location = (-600, 200)
    em = _n(nt, 'ShaderNodeEmission', (300, 150), Strength=strength)
    nt.links.new(attr.outputs['Color'], em.inputs['Color'])
    tr = _n(nt, 'ShaderNodeBsdfTransparent', (300, -50))
    uv = nt.nodes.new('ShaderNodeUVMap')
    uv.uv_map = 'UVMap'
    sepu = nt.nodes.new('ShaderNodeSeparateXYZ')
    nt.links.new(uv.outputs['UV'], sepu.inputs[0])
    u, v = sepu.outputs['X'], sepu.outputs['Y']
    if kind == 'streak':
        across = _math(nt, 'POWER', _math(nt, 'SUBTRACT', 1.0, _math(nt, 'ABSOLUTE', _math(nt, 'SUBTRACT',
                                                                                             _math(nt, 'MULTIPLY', u, 2.0), 1.0))), 0.7)
        along = _math(nt, 'SINE', _math(nt, 'MULTIPLY', v, math.pi))
        a = _math(nt, 'MULTIPLY', across, along)
    elif kind == 'steam':
        uv2 = nt.nodes.new('ShaderNodeUVMap')
        uv2.uv_map = 'UVOff'
        d = _math(nt, 'LENGTH', None) if False else None
        cx = _math(nt, 'SUBTRACT', u, 0.5)
        cy = _math(nt, 'SUBTRACT', v, 0.5)
        r = _math(nt, 'SQRT', _math(nt, 'ADD', _math(nt, 'MULTIPLY', cx, cx), _math(nt, 'MULTIPLY', cy, cy)))
        radial = _maprange(nt, r, 0.5, 0.1, 0.0, 1.0)
        nz = _maprange(nt, _noise(nt, uv2.outputs['UV'], 3.0, 4.0, 0.6), 0.35, 0.75)
        a = _math(nt, 'MULTIPLY', radial, nz)
    elif kind == 'cone':
        lw = nt.nodes.new('ShaderNodeLayerWeight')
        lw.inputs['Blend'].default_value = 0.35
        face = _math(nt, 'SUBTRACT', 1.0, lw.outputs['Facing'])
        a = _math(nt, 'MULTIPLY', _math(nt, 'POWER', _math(nt, 'SUBTRACT', 1.0, v), 1.6), _math(nt, 'POWER', face, 1.5))
    else:
        a = _math(nt, 'ADD', u, 1.0) if False else None
        val = _n(nt, 'ShaderNodeValue')
        val.outputs[0].default_value = 1.0
        a = val.outputs[0]
    cam = _n(nt, 'ShaderNodeCameraData', (-600, -300))
    fade = _maprange(nt, cam.outputs['View Distance'], fade_far * 0.35, fade_far, 1.0, 0.0)
    near = _maprange(nt, cam.outputs['View Distance'], 0.4, 1.4, 0.0, 1.0)
    a = _math(nt, 'MULTIPLY', _math(nt, 'MULTIPLY', _math(nt, 'MULTIPLY', a, fade), near), alpha)
    mix = nt.nodes.new('ShaderNodeMixShader')
    mix.location = (650, 0)
    nt.links.new(a, mix.inputs['Fac'])
    nt.links.new(tr.outputs['BSDF'], mix.inputs[1])
    nt.links.new(em.outputs['Emission'], mix.inputs[2])
    nt.links.new(mix.outputs['Shader'], out.inputs['Surface'])
    try:
        m.surface_render_method = 'BLENDED'
    except Exception:
        pass
    try:
        m.use_backface_culling = False
    except Exception:
        pass
    return m


def _bolt_mat():
    m = bpy.data.materials.get('fx_bolt') or bpy.data.materials.new('fx_bolt')
    m['fx'] = True
    try:
        m.use_nodes = True
    except Exception:
        pass
    nt = m.node_tree
    nt.nodes.clear()
    out = _n(nt, 'ShaderNodeOutputMaterial', (400, 0))
    em = _n(nt, 'ShaderNodeEmission', (100, 0), Strength=60.0)
    em.inputs['Color'].default_value = (0.75, 0.82, 1.0, 1.0)
    nt.links.new(em.outputs['Emission'], out.inputs['Surface'])
    return m


# ------------------------------------------------------------------------------------------------ mesh writer
class FxMesh:
    def __init__(self):
        self.v, self.f, self.uv, self.uv2, self.col = [], [], [], [], []

    def quad(self, pts, uvs, col, uv2=None):
        i = len(self.v)
        self.v.extend(pts)
        self.f.append((i, i + 1, i + 2, i + 3))
        self.uv.extend(uvs)
        self.uv2.extend(uv2 or uvs)
        self.col.extend([col] * 4)

    def tri(self, pts, uvs, col):
        i = len(self.v)
        self.v.extend(pts)
        self.f.append((i, i + 1, i + 2))
        self.uv.extend(uvs)
        self.uv2.extend(uvs)
        self.col.extend([col] * 3)

    def build(self, name, mat, coll):
        if not self.f:
            return None
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(p) for p in self.v], [], self.f)
        # loops follow face vertex order, and every face owns its own verts -> per-vertex data maps 1:1 to loops
        lv = np.empty(len(me.loops), np.int64)
        me.loops.foreach_get('vertex_index', lv)
        uv = np.asarray(self.uv, np.float32)[lv]
        uvl = me.uv_layers.new(name='UVMap')
        uvl.data.foreach_set('uv', uv.ravel())
        uv2 = np.asarray(self.uv2, np.float32)[lv]
        uvl2 = me.uv_layers.new(name='UVOff')
        uvl2.data.foreach_set('uv', uv2.ravel())
        ca = me.color_attributes.new('rcol', 'FLOAT_COLOR', 'CORNER')
        c = np.ones((len(lv), 4), np.float32)
        c[:, :3] = np.asarray(self.col, np.float32)[lv]
        ca.data.foreach_set('color', c.ravel())
        me.materials.append(mat)
        o = bpy.data.objects.new(name, me)
        coll.objects.link(o)
        o.visible_shadow = False
        return o


# ------------------------------------------------------------------------------------------------ lighting of FX
class LightField:
    """Cheap per-point illumination from the scene's lamps and neon (inverse-square, no occlusion) + ambient."""

    def __init__(self, lights, ambient=(0.035, 0.042, 0.05), gain=1.0):
        self.P = np.array([tuple(L['loc']) for L in lights], np.float32).reshape(-1, 3)
        self.C = np.array([Lb.srgb(L['color'])[:3] for L in lights], np.float32).reshape(-1, 3)
        self.E = np.array([L['energy'] for L in lights], np.float32) / 1000.0
        self.amb = np.array(ambient, np.float32)
        self.gain = gain

    def at(self, pts):
        pts = np.asarray(pts, np.float32).reshape(-1, 3)
        out = np.repeat(self.amb[None], len(pts), 0)
        for k in range(0, len(self.P), 32):
            d2 = ((pts[:, None, :] - self.P[None, k:k + 32, :]) ** 2).sum(-1)
            w = self.E[None, k:k + 32] * 3.0 / (d2 + 6.0)
            out += (w[..., None] * self.C[None, k:k + 32, :]).sum(1)
        return np.minimum(out * self.gain, 1.5)


# ------------------------------------------------------------------------------------------------ builders
def _coll():
    c = bpy.data.collections.get(FX_COLL)
    if c is None:
        c = bpy.data.collections.new(FX_COLL)
        bpy.context.scene.collection.children.link(c)
    return c


def clear_fx():
    c = bpy.data.collections.get(FX_COLL)
    if not c:
        return
    for o in list(c.objects):
        me = o.data
        bpy.data.objects.remove(o)
        if me and me.users == 0:
            bpy.data.meshes.remove(me)


def _ray(scene, dg, origin, direction, dist=1e4):
    return scene.ray_cast(dg, Vector(origin), Vector(direction).normalized(), distance=dist)


COVER_KITS = {'Awning_16', 'Awning_Box_8', 'Shelter', 'Umbrella_Patio', 'Container_20', 'MarketStall', 'Dumpster',
              'Car_Sedan', 'Car_Sedan_Blue', 'Car_Van', 'JibCrane'}


class CoverMap:
    """Analytic shelter test (scene.ray_cast costs ~3 ms per call here): world-space boxes from the building collision
    hulls, awnings, the market canopy, bridges and big props. A point is sheltered when it sits inside a box footprint
    between the box bottom and top."""

    def __init__(self):
        rows = []
        for o in bpy.data.objects:
            if o.type != 'MESH' or o.name.startswith(('KIT_', 'FX_')):
                continue
            n, k = o.name, o.get('kit')
            if not (n.endswith('_Collision') or k in COVER_KITS or n in ('MarketCanopy', 'Footbridge', 'RoadBridge')):
                continue
            cs = [o.matrix_world @ Vector(c) for c in o.bound_box]
            x0, x1 = min(c.x for c in cs), max(c.x for c in cs)
            y0, y1 = min(c.y for c in cs), max(c.y for c in cs)
            z0, z1 = -20.0, max(c.z for c in cs)
            if n == 'RoadBridge':
                z1 = 0.4
            elif n == 'Footbridge':
                z1 = 3.6
            rows.append((x0, x1, y0, y1, z0, z1))
        self.B = np.array(rows, np.float32).reshape(-1, 6)

    def covered(self, pts):
        P = np.asarray(pts, np.float32).reshape(-1, 3)
        out = np.zeros(len(P), bool)
        for k in range(0, len(self.B), 64):
            b = self.B[k:k + 64]
            inside = ((P[:, None, 0] >= b[None, :, 0]) & (P[:, None, 0] <= b[None, :, 1]) &
                      (P[:, None, 1] >= b[None, :, 2]) & (P[:, None, 1] <= b[None, :, 3]) &
                      (P[:, None, 2] >= b[None, :, 4]) & (P[:, None, 2] <= b[None, :, 5]))
            out |= inside.any(1)
        return out


def _frustum_dirs(cam, scene):
    cd = cam.data
    asp = scene.render.resolution_x / scene.render.resolution_y
    if cd.type == 'ORTHO':
        return None
    tx = math.tan(cd.angle / 2) if asp >= 1 else math.tan(cd.angle / 2) * asp
    ty = tx / asp
    return tx, ty


def build_rain(scene, cam, lights, count=60000, near=1.2, far=160.0, wind=(0.22, 0.08), seed=1, gain=1.0,
               alpha=0.55, ortho_box=None):
    """Streak quads inside the camera view (or inside a box for ortho shots), skipping sheltered spots."""
    coll = _coll()
    rnd = np.random.default_rng(seed)
    dg = bpy.context.evaluated_depsgraph_get()
    cm = cam.matrix_world
    cpos = cm.translation.copy()
    D = Vector((wind[0], wind[1], -1.0)).normalized()
    fr = _frustum_dirs(cam, scene)
    pts = []
    depth = []
    if fr is not None:
        tx, ty = fr
        u = rnd.random(count)
        d = near + (far - near) * u ** (1 / 2.2)          # density ~ d^1.2: few near streaks, many far
        x = rnd.uniform(-1.15, 1.15, count) * d * tx
        y = rnd.uniform(-1.15, 1.15, count) * d * ty
        for i in range(count):
            pts.append(cm @ Vector((x[i], y[i], -d[i])))
            depth.append(d[i])
    else:
        (x0, x1), (y0, y1), (z0, z1) = ortho_box
        for i in range(count):
            p = Vector((rnd.uniform(x0, x1), rnd.uniform(y0, y1), rnd.uniform(z0, z1)))
            pts.append(p)
            depth.append((p - cpos).length)
    cov = CoverMap().covered([tuple(p) for p in pts])
    keep_p = [p for p, c in zip(pts, cov) if not c and p.z > -9.0]
    keep_d = [d for p, d, c in zip(pts, depth, cov) if not c and p.z > -9.0]
    lf = LightField(lights, gain=gain)
    cols = lf.at([tuple(p) for p in keep_p])
    fx = FxMesh()
    ortho = fr is None
    for p, d, c in zip(keep_p, keep_d, cols):
        L = (0.9 + 0.012 * d) * (rnd.uniform(0.7, 1.3))
        w = (0.006 + 0.0011 * d) if not ortho else 0.12
        view = (p - cpos).normalized() if not ortho else (cm.to_3x3() @ Vector((0, 0, -1)))
        side = D.cross(view)
        if side.length < 1e-4:
            continue
        side = side.normalized() * (w / 2)
        a, b = p - D * (L / 2), p + D * (L / 2)
        fx.quad([a - side, a + side, b + side, b - side], [(0, 1), (1, 1), (1, 0), (0, 0)], tuple(c))
    m = _fx_mat('fx_rain', 'streak', 1.0, alpha, far)
    o = fx.build('FX_Rain', m, coll)
    log('rain streaks', len(fx.f), 'of', count)
    return o


def build_splashes(scene, cam, lights, count=6000, far=70.0, seed=2, gain=1.0):
    """Crown splashes on open ground, ripple rings on water and puddles, inside the camera view."""
    coll = _coll()
    rnd = random.Random(seed)
    dg = bpy.context.evaluated_depsgraph_get()
    cm = cam.matrix_world
    cpos = cm.translation.copy()
    fr = _frustum_dirs(cam, scene)
    lf = LightField(lights, gain=gain)
    spl, rip = FxMesh(), FxMesh()
    hits = []
    for i in range(count):
        if fr is not None:
            tx, ty = fr
            d = cm.to_3x3() @ Vector((rnd.uniform(-1.05, 1.05) * tx, rnd.uniform(-1.05, 1.05) * ty, -1.0))
            ok, loc, nrm, idx, ob, _ = _ray(scene, dg, cpos, d, far)
        else:
            o = cm @ Vector((rnd.uniform(-1, 1) * cam.data.ortho_scale / 2, rnd.uniform(-0.6, 0.6) * cam.data.ortho_scale / 2, 0))
            ok, loc, nrm, idx, ob, _ = _ray(scene, dg, o, cm.to_3x3() @ Vector((0, 0, -1)), 2000)
        if not ok or nrm.z < 0.8 or ob.name.startswith('FX_'):
            continue
        mname = ''
        if ob.material_slots and idx < len(ob.data.polygons):
            mi = ob.data.polygons[idx].material_index
            if mi < len(ob.material_slots) and ob.material_slots[mi].material:
                mname = ob.material_slots[mi].material.name
        hits.append((loc.copy(), mname in ('water', 'puddle')))
    if hits:
        cov = CoverMap().covered([tuple(h[0] + Vector((0, 0, 0.2))) for h in hits])
        hits = [h for h, c in zip(hits, cov) if not c]
    cols = lf.at([tuple(h[0]) for h in hits]) if hits else []
    for (p, wet), c in zip(hits, cols):
        dist = (p - cpos).length
        s = 1.0 + dist * 0.012
        if wet:
            r = rnd.uniform(0.15, 0.75) * s
            wdt = 0.05 * s
            n = 14
            for k in range(n):
                a0, a1 = 2 * math.pi * k / n, 2 * math.pi * (k + 1) / n
                pts = [p + Vector((math.cos(a) * rr, math.sin(a) * rr, 0.02)) for a, rr in
                       ((a0, r - wdt), (a1, r - wdt), (a1, r + wdt), (a0, r + wdt))]
                rip.quad(pts, [(0, 0.5), (0, 0.5), (1, 0.5), (1, 0.5)], tuple(c * 0.6))
        else:
            r = rnd.uniform(0.04, 0.09) * s
            h = rnd.uniform(0.08, 0.16) * s
            n = 7
            for k in range(n):
                a = 2 * math.pi * (k + rnd.random() * 0.4) / n
                base1 = p + Vector((math.cos(a - 0.25) * r * 0.6, math.sin(a - 0.25) * r * 0.6, 0.02))
                base2 = p + Vector((math.cos(a + 0.25) * r * 0.6, math.sin(a + 0.25) * r * 0.6, 0.02))
                tip = p + Vector((math.cos(a) * r * 1.6, math.sin(a) * r * 1.6, h * rnd.uniform(0.6, 1.0)))
                spl.tri([base1, base2, tip], [(0.3, 0.5), (0.7, 0.5), (0.5, 0.5)], tuple(c))
    m1 = _fx_mat('fx_splash', 'flat', 0.5, 0.25, far)
    m2 = _fx_mat('fx_ripple', 'streak', 0.8, 0.55, far)
    spl.build('FX_Splashes', m1, coll)
    rip.build('FX_Ripples', m2, coll)
    log('splashes', len(spl.f) // 7, 'ripples', len(rip.f) // 14)


def _drip_column(fx, scene, dg, top, lf, rnd, streams=1, length=(0.4, 0.9), dense=1.0):
    hit = _ray(scene, dg, Vector(top) - Vector((0, 0, 0.05)), (0, 0, -1), 60)
    if not hit[0]:
        return
    zb = hit[1].z
    zt = top[2]
    if zt - zb < 0.6:
        return
    n = max(1, int((zt - zb) / 1.6 * dense))
    c = tuple(lf.at([top])[0] * 1.3)
    for k in range(n):
        z = rnd.uniform(zb + 0.2, zt - 0.2)
        L = rnd.uniform(*length)
        p = Vector((top[0] + rnd.uniform(-0.03, 0.03), top[1] + rnd.uniform(-0.03, 0.03), z))
        w = 0.05
        fx.quad([p + Vector((-w, 0, -L / 2)), p + Vector((w, 0, -L / 2)), p + Vector((w, 0, L / 2)), p + Vector((-w, 0, L / 2))],
                [(0, 0), (1, 0), (1, 1), (0, 1)], c)
        fx.quad([p + Vector((0, -w, -L / 2)), p + Vector((0, w, -L / 2)), p + Vector((0, w, L / 2)), p + Vector((0, -w, L / 2))],
                [(0, 0), (1, 0), (1, 1), (0, 1)], c)


def build_drips(scene, cam, lights, anchors, radius=90.0, seed=3, gain=1.0):
    """Drip curtains off awnings, the shelter, the market eaves and window AC units; gushes from downpipe shoes."""
    coll = _coll()
    rnd = random.Random(seed)
    dg = bpy.context.evaluated_depsgraph_get()
    cpos = cam.matrix_world.translation
    lf = LightField(lights, gain=gain)
    fx = FxMesh()
    edges = []   # (p0, p1, spacing)
    for o in bpy.data.objects:
        k = o.get('kit')
        if not k or o.name.startswith('KIT_'):
            continue
        M = o.matrix_world
        if (M.translation - cpos).length > radius:
            continue
        if k == 'Awning_16':
            edges.append((M @ Vector((-8.1, -3.66, -0.95)), M @ Vector((8.1, -3.66, -0.95)), 0.7))
        elif k == 'Awning_Box_8':
            edges.append((M @ Vector((-4.1, -2.72, -0.25)), M @ Vector((4.1, -2.72, -0.25)), 0.8))
        elif k == 'Shelter':
            edges.append((M @ Vector((-5.3, -2.6, 7.95)), M @ Vector((5.3, -2.6, 7.95)), 0.8))
        elif k == 'Umbrella_Patio':
            for a in range(0, 360, 45):
                r = M @ Vector((3.2 * math.cos(math.radians(a)), 3.2 * math.sin(math.radians(a)), 5.15))
                _drip_column(fx, scene, dg, r, lf, rnd, dense=0.7)
        elif k in ('Win_AC', 'AC_Wall'):
            if rnd.random() < 0.5:
                _drip_column(fx, scene, dg, M @ Vector((0.6, -1.6, 2.3 if k == 'Win_AC' else -0.1)), lf, rnd, dense=0.5)
        elif k == 'Downpipe_Shoe':
            _gush(fx, M, lf, rnd)
    for x0, x1, y, z in anchors.get('market_eaves', []):
        edges.append((Vector((x0, y, z)), Vector((x1, y, z)), 0.45))
    for p0, p1, sp in edges:
        n = int((p1 - p0).length / sp)
        for i in range(n):
            t = (i + rnd.random()) / max(1, n)
            _drip_column(fx, scene, dg, p0.lerp(p1, t), lf, rnd, dense=1.0)
    fx.build('FX_Drips', _fx_mat('fx_drip', 'streak', 1.2, 0.7, radius), coll)


def _gush(fx, M, lf, rnd):
    """Water sheet from a downpipe shoe outlet (local (0, -1.6, 0.3), pointing -Y) onto the ground."""
    c = tuple(lf.at([tuple(M.translation)])[0] * 1.2)
    for k in range(8):
        t0, t1 = k / 8, (k + 1) / 8
        def P(t, off):
            return M @ Vector((off, -1.7 - 0.9 * t, 0.3 - 0.32 * t * t))
        for off in (-0.12, 0.0, 0.12):
            fx.quad([P(t0, off - 0.06), P(t0, off + 0.06), P(t1, off + 0.08), P(t1, off - 0.08)],
                    [(0, 0.1), (1, 0.1), (1, 0.9), (0, 0.9)], c)


def build_steam(scene, cam, lights, anchors, wind=(0.4, 0.15), seed=4):
    coll = _coll()
    rnd = random.Random(seed)
    cpos = cam.matrix_world.translation
    lf = LightField(lights, gain=0.6)
    fx = FxMesh()
    for (x, y, z) in anchors.get('steam', []):
        base = Vector((x, y, z))
        if (base - cpos).length > 160:
            continue
        for k in range(12):
            t = k / 11
            c = base + Vector((wind[0] * 14 * t * t + rnd.uniform(-0.4, 0.4), wind[1] * 14 * t * t + rnd.uniform(-0.4, 0.4),
                               0.6 + 13.0 * t))
            s = 1.2 + 4.5 * t
            view = (c - cpos)
            view.z = 0
            if view.length < 1e-3:
                continue
            side = view.normalized().cross(Vector((0, 0, 1))) * s
            up = Vector((0, 0, s))
            col = lf.at([tuple(c)])[0] * (1.0 - 0.6 * t)
            o = (rnd.random() * 7, rnd.random() * 7)
            fx.quad([c - side - up, c + side - up, c + side + up, c - side + up], [(0, 0), (1, 0), (1, 1), (0, 1)],
                    tuple(col), uv2=[(o[0], o[1]), (o[0] + 1, o[1]), (o[0] + 1, o[1] + 1), (o[0], o[1] + 1)])
    fx.build('FX_Steam', _fx_mat('fx_steam', 'steam', 0.9, 0.35, 220), coll)


def build_cones(cam, lights, far=140.0):
    """Faint haze cones under the lamps: light scattering in the rain."""
    coll = _coll()
    cpos = cam.matrix_world.translation
    fx = FxMesh()
    for L in lights:
        if L['tag'] not in ('lamp', 'street'):
            continue
        p = L['loc']
        if (p - cpos).length > far:
            continue
        h = p.z - 0.5
        r_top, r_bot = (0.4, 3.6) if L['tag'] == 'lamp' else (0.7, 6.5)
        c = tuple(np.array(Lb.srgb(L['color'])[:3]) * (1.0 if L['tag'] == 'lamp' else 1.2))
        n = 18
        for k in range(n):
            a0, a1 = 2 * math.pi * k / n, 2 * math.pi * (k + 1) / n
            t0 = p + Vector((math.cos(a0) * r_top, math.sin(a0) * r_top, -0.3))
            t1 = p + Vector((math.cos(a1) * r_top, math.sin(a1) * r_top, -0.3))
            b1 = p + Vector((math.cos(a1) * r_bot, math.sin(a1) * r_bot, -h))
            b0 = p + Vector((math.cos(a0) * r_bot, math.sin(a0) * r_bot, -h))
            fx.quad([t0, t1, b1, b0], [(0, 0), (1, 0), (1, 1), (0, 1)], c)
    fx.build('FX_Cones', _fx_mat('fx_cone', 'cone', 0.12, 0.3, far), coll)


def build_lightning(origin=(-30.0, 260.0, 190.0), end=(10.0, 230.0, 40.0), seed=6):
    coll = _coll()
    rnd = random.Random(seed)
    from d09_lib import MB
    b = MB()

    def bolt(a, c, depth, r):
        pts = [Vector(a)]
        n = 14
        for i in range(1, n):
            t = i / n
            p = Vector(a).lerp(Vector(c), t) + Vector((rnd.uniform(-1, 1), rnd.uniform(-1, 1), rnd.uniform(-0.5, 0.5))) * 9.0 * (1 - t * 0.3)
            pts.append(p)
            if depth < 2 and rnd.random() < 0.18:
                bolt(p, p + Vector((rnd.uniform(-40, 40), rnd.uniform(-20, 20), -rnd.uniform(30, 70))), depth + 1, r * 0.5)
        pts.append(Vector(c))
        b.sweep(pts, r, 'black', seg=5)
    bolt(origin, end, 0, 0.9)
    me = b.to_mesh('FX_Lightning')
    me.materials.clear()
    me.materials.append(_bolt_mat())
    o = bpy.data.objects.new('FX_Lightning', me)
    coll.objects.link(o)
    o.visible_shadow = False
    return o
