"""District 09 - shared helpers: scene reset, materials, MeshBuilder (bevelled primitives + box UVs), instancing.

Conventions (match the CROSSWIRE kit contract):
  1 Blender unit = 1 Roblox stud, +Z up, module origin = bottom-centre, module front faces -Y.
  Wall modules: front (street) face on y = 0, wall body in y in [0, T], detail protrudes toward -Y.
"""
import math
import os
import random

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
TEX_DIR = os.path.join(ROOT, 'textures')


def log(*a):
    print('[d09]', *a, flush=True)


# ------------------------------------------------------------------------------------------------ scene
_PURGE = ('objects', 'meshes', 'materials', 'textures', 'images', 'cameras', 'lights', 'curves', 'fonts',
          'collections', 'node_groups', 'worlds', 'actions')


def reset_scene():
    """Clear startup data in-process (never read_factory_settings: it wipes the user's extensions)."""
    if not bpy.app.background:
        raise RuntimeError('refusing to wipe an interactive session; run with --background')
    scene = bpy.context.scene
    for other in list(bpy.data.scenes):
        if other != scene:
            bpy.data.scenes.remove(other)
    for attr in _PURGE:
        coll = getattr(bpy.data, attr, None)
        if coll is None:
            continue
        for b in list(coll):
            try:
                coll.remove(b)
            except Exception:
                pass
    scene.name = 'District09'
    us = scene.unit_settings
    us.system, us.scale_length = 'METRIC', 1.0
    return scene


def collection(name, parent=None):
    c = bpy.data.collections.get(name)
    if c is None:
        c = bpy.data.collections.new(name)
        (parent or bpy.context.scene.collection).children.link(c)
    return c


# ------------------------------------------------------------------------------------------------ materials
def srgb(h):
    h = h.lstrip('#')
    out = []
    for i in (0, 2, 4):
        c = int(h[i:i + 2], 16) / 255.0
        out.append(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)
    return (*out, 1.0)


# name: dict(tex=<texture stem or None>, col=hex, rough, tile=studs per texture repeat, metal, nrm=strength,
#            emit=strength, alpha, weather=bool (render-only AO/ground grime))
MATS = {
    'brick_red': dict(tex='brick_red', col='#9C5238', rough=0.9, tile=5.5, nrm=0.8, weather=True),
    'brick_brown': dict(tex='brick_brown', col='#6E4534', rough=0.9, tile=5.5, nrm=0.8, weather=True),
    'brick_dark': dict(tex='brick_dark', col='#7A3B2E', rough=0.9, tile=5.5, nrm=0.8, weather=True),
    'brick_orange': dict(tex='brick_orange', col='#B5623E', rough=0.9, tile=5.5, nrm=0.8, weather=True),
    'stucco_cream': dict(tex='stucco_cream', col='#CFC2A6', rough=0.88, tile=14, nrm=0.5, weather=True),
    'stucco_tan': dict(tex='stucco_tan', col='#B8A283', rough=0.88, tile=14, nrm=0.5, weather=True),
    'stucco_grey': dict(tex='stucco_grey', col='#9A968C', rough=0.88, tile=14, nrm=0.5, weather=True),
    'trim': dict(tex='concrete_trim', col='#BDB3A0', rough=0.8, tile=6, nrm=0.4, weather=True),
    'concrete': dict(tex='concrete_dark', col='#8E8A82', rough=0.9, tile=8, nrm=0.4, weather=True),
    'sidewalk': dict(tex='sidewalk', col='#9B978E', rough=0.9, tile=16, nrm=0.5),
    'asphalt': dict(tex='asphalt', col='#45464A', rough=0.95, tile=32, nrm=0.5),
    'roof': dict(tex='roof', col='#77777A', rough=0.9, tile=16, nrm=0.3),
    'metal_dark': dict(tex='metal_dark', col='#34322F', rough=0.6, tile=6, nrm=0.3, metal=0.4),
    'grate': dict(tex='grate', col='#4a3428', rough=0.6, tile=4, nrm=0.5, metal=0.4),
    'rust': dict(tex='rust', col='#7A4A2C', rough=0.85, tile=4, nrm=0.4),
    'galv': dict(tex='galv', col='#B9BBB8', rough=0.5, tile=4, metal=0.6),
    'metal_grey': dict(tex='metal_grey', col='#6d6f6c', rough=0.55, tile=4, metal=0.3),
    'dumpster': dict(tex='dumpster_green', col='#3F6B45', rough=0.7, tile=6, nrm=0.3),
    'burnt': dict(tex='burnt', col='#5A4234', rough=0.9, tile=6, nrm=0.4),
    'car_beige': dict(tex='car_beige', col='#B9A27E', rough=0.55, tile=10),
    'car_white': dict(tex='car_white', col='#C9C4B6', rough=0.55, tile=10),
    'car_blue': dict(tex='car_blue', col='#4C5E70', rough=0.5, tile=10),
    'rubber': dict(tex='rubber', col='#202020', rough=0.9, tile=4),
    'chrome': dict(col='#8a8c8e', rough=0.3, metal=0.9),
    'wood_pole': dict(tex='wood_pole', col='#5B4634', rough=0.9, tile=6, nrm=0.5),
    'wood_bench': dict(tex='wood_bench', col='#8a5a34', rough=0.75, tile=4, nrm=0.3),
    'wood_light': dict(tex='wood_light', col='#9a7652', rough=0.6, tile=4, nrm=0.2),
    'wood_dark': dict(tex='wood_pole', col='#5A3D28', rough=0.55, tile=4, nrm=0.2),
    'wood_floor': dict(tex='wood_floor', col='#6B4A32', rough=0.45, tile=7, nrm=0.6),
    'frame_dark': dict(col='#3A3632', rough=0.6),
    'frame_cream': dict(col='#D8D0BC', rough=0.6),
    'glass': dict(col='#25313a', rough=0.06, metal=0.0, spec=0.9),
    'glass_shop': dict(col='#2a3036', rough=0.05, spec=0.9, alpha=0.45),
    'shop_back': dict(col='#4A3A2A', rough=0.8, emit=0.35),
    'glass_clear': dict(col='#c8d4dc', rough=0.02, alpha=0.18),
    'blinds': dict(tex='blinds', col='#d9d3c3', rough=0.8, tile=0),
    'curtain': dict(col='#E8E2D4', rough=1.0, alpha=0.85),
    'wall_paint': dict(tex='wall_paint', col='#D9BE94', rough=0.9, tile=10),
    'ceiling': dict(col='#CDB48C', rough=0.95),
    'fe_metal': dict(tex='fe_metal', col='#4a3428', rough=0.65, tile=6, nrm=0.3, metal=0.3),
    'cabinet': dict(tex='cabinet', col='#E4DCC8', rough=0.5, tile=6),
    'fabric': dict(tex='fabric', col='#B9B2A6', rough=1.0, tile=3, nrm=0.2),
    'fabric_brown': dict(tex='fabric_brown', col='#6b5a4a', rough=1.0, tile=3, nrm=0.2),
    'rug': dict(col='#8a5a44', rough=1.0),
    'awning_red': dict(tex='awning_red', col='#B5372E', rough=0.8, tile=16),
    'awning_teal': dict(tex='awning_teal', col='#4E8C86', rough=0.8, tile=16),
    'awning_green': dict(tex='awning_green', col='#5d7a4a', rough=0.8, tile=16),
    'sign_yellow': dict(col='#C9A24A', rough=0.6),
    'sign_red': dict(col='#A03E33', rough=0.6),
    'sign_cream': dict(col='#D9CFAE', rough=0.7),
    'sign_green': dict(col='#5e7a52', rough=0.7),
    'sign_blue': dict(col='#3f566b', rough=0.6),
    'sign_text_dark': dict(col='#1f1c1a', rough=0.6),
    'sign_text_red': dict(col='#9a2a22', rough=0.6),
    'sign_text_white': dict(col='#ece6d8', rough=0.6),
    'paint_white': dict(col='#B4B0A4', rough=0.85),
    'paint_yellow': dict(col='#C9A43A', rough=0.8),
    'hazard': dict(tex='awning_red', col='#E0B43A', rough=0.7, tile=0),
    'cardboard': dict(tex='cardboard', col='#A88458', rough=0.95, tile=3),
    'trashbag': dict(col='#1E1F22', rough=0.35, spec=0.6),
    'plastic_blue': dict(col='#2f4a6a', rough=0.5),
    'plastic_grey': dict(col='#4a4c4e', rough=0.6),
    'lamp_warm': dict(col='#FFE2B0', rough=0.5, emit=6.0),
    'lamp_cool': dict(col='#dfe8ee', rough=0.5, emit=2.0),
    'window_lit': dict(col='#f0c890', rough=0.3, emit=1.6),
    'graffiti_a': dict(col='#2a2a3a', rough=0.7),
    'plant': dict(col='#4f6b3a', rough=0.8),
    'ceramic': dict(col='#e8e4dc', rough=0.25),
    'book_a': dict(col='#7a2e28', rough=0.7),
    'book_b': dict(col='#2e4a5a', rough=0.7),
    'book_c': dict(col='#c9a45a', rough=0.7),
    'black': dict(col='#151515', rough=0.6),
    'bg_building': dict(col='#8E9AA6', rough=0.95),
    'bg_brick': dict(col='#9c938f', rough=0.95),
}


def _img(stem, kind):
    p = os.path.join(TEX_DIR, f'{stem}_{kind}.png')
    if not os.path.exists(p):
        return None
    name = os.path.basename(p)
    img = bpy.data.images.get(name) or bpy.data.images.load(p)
    if kind == 'nrm':
        img.colorspace_settings.name = 'Non-Color'
    return img


def make_materials():
    for name, s in MATS.items():
        m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
        if not m.node_tree:
            try:
                m.use_nodes = True
            except Exception:
                pass
        nt = m.node_tree
        nodes, links = nt.nodes, nt.links
        nodes.clear()
        out = nodes.new('ShaderNodeOutputMaterial')
        out.location = (600, 0)
        bsdf = nodes.new('ShaderNodeBsdfPrincipled')
        bsdf.location = (300, 0)
        links.new(bsdf.outputs['BSDF'], out.inputs['Surface'])
        bsdf.inputs['Roughness'].default_value = s.get('rough', 0.8)
        bsdf.inputs['Metallic'].default_value = s.get('metal', 0.0)
        if 'spec' in s:
            try:
                bsdf.inputs['Specular IOR Level'].default_value = s['spec']
            except KeyError:
                pass
        m.diffuse_color = srgb(s['col'])
        col_socket = None
        img = _img(s['tex'], 'col') if s.get('tex') else None
        if img:
            t = nodes.new('ShaderNodeTexImage')
            t.image = img
            t.location = (-500, 100)
            col_socket = t.outputs['Color']
            nimg = _img(s['tex'], 'nrm') if s.get('nrm') else None
            if nimg:
                tn = nodes.new('ShaderNodeTexImage')
                tn.image = nimg
                tn.location = (-500, -250)
                nm = nodes.new('ShaderNodeNormalMap')
                nm.location = (0, -250)
                nm.inputs['Strength'].default_value = s['nrm']
                links.new(tn.outputs['Color'], nm.inputs['Color'])
                links.new(nm.outputs['Normal'], bsdf.inputs['Normal'])
        else:
            rgb = nodes.new('ShaderNodeRGB')
            rgb.outputs[0].default_value = srgb(s['col'])
            rgb.location = (-500, 100)
            col_socket = rgb.outputs[0]
        if s.get('weather'):
            # render-only weathering: darken near the ground (soot band) and in occluded corners.
            geo = nodes.new('ShaderNodeNewGeometry')
            geo.location = (-900, -500)
            sep = nodes.new('ShaderNodeSeparateXYZ')
            sep.location = (-700, -500)
            links.new(geo.outputs['Position'], sep.inputs[0])
            mr = nodes.new('ShaderNodeMapRange')
            mr.location = (-500, -500)
            mr.inputs['From Min'].default_value = 0.4
            mr.inputs['From Max'].default_value = 5.0
            mr.inputs['To Min'].default_value = 0.68
            mr.inputs['To Max'].default_value = 1.0
            links.new(sep.outputs['Z'], mr.inputs['Value'])
            ao = nodes.new('ShaderNodeAmbientOcclusion')
            ao.location = (-500, -800)
            ao.inputs['Distance'].default_value = 2.5
            mr2 = nodes.new('ShaderNodeMapRange')
            mr2.location = (-300, -800)
            mr2.inputs['To Min'].default_value = 0.55
            links.new(ao.outputs['AO'], mr2.inputs['Value'])
            mul = nodes.new('ShaderNodeMath')
            mul.operation = 'MULTIPLY'
            mul.location = (-300, -500)
            links.new(mr.outputs['Result'], mul.inputs[0])
            links.new(mr2.outputs['Result'], mul.inputs[1])
            mix = nodes.new('ShaderNodeMix')
            mix.data_type = 'RGBA'
            mix.blend_type = 'MULTIPLY'
            mix.location = (0, 100)
            mix.inputs['Factor'].default_value = 1.0
            links.new(col_socket, mix.inputs['A'])
            cr = nodes.new('ShaderNodeCombineColor')
            cr.location = (-150, -400)
            for i in range(3):
                links.new(mul.outputs[0], cr.inputs[i])
            links.new(cr.outputs[0], mix.inputs['B'])
            col_socket = mix.outputs['Result']
        links.new(col_socket, bsdf.inputs['Base Color'])
        if s.get('emit'):
            bsdf.inputs['Emission Color'].default_value = srgb(s['col'])
            bsdf.inputs['Emission Strength'].default_value = s['emit']
        if s.get('alpha') is not None:
            bsdf.inputs['Alpha'].default_value = s['alpha']
            try:
                m.surface_render_method = 'BLENDED'
            except Exception:
                pass
            if name == 'glass_clear':
                bsdf.inputs['Transmission Weight'].default_value = 0.0
    log('materials', len(MATS))


def mat(name):
    return bpy.data.materials[name]


# ------------------------------------------------------------------------------------------------ mesh builder
class MB:
    """Accumulates geometry into one bmesh with per-face material names, then writes a mesh."""

    def __init__(self):
        self.bm = bmesh.new()
        self.mats = []
        self.uvl = self.bm.loops.layers.uv.new('UVMap')

    def mi(self, m):
        if m not in self.mats:
            self.mats.append(m)
        return self.mats.index(m)

    # -- raw polys
    def poly(self, pts, m, center=None, smooth=False):
        vs = [self.bm.verts.new(p) for p in pts]
        try:
            f = self.bm.faces.new(vs)
        except ValueError:
            return None
        f.material_index = self.mi(m)
        f.smooth = smooth
        if center is not None:
            f.normal_update()
            fc = f.calc_center_median()
            if f.normal.dot(fc - Vector(center)) < 0:
                f.normal_flip()
        return f

    def _xf(self, p, M):
        return (M @ Vector(p)) if M is not None else Vector(p)

    def box(self, mn, mx, m, bev=0.06, M=None, faces='all'):
        """Axis-aligned chamfered box between corners mn and mx (then transformed by matrix M)."""
        mn, mx = Vector(mn), Vector(mx)
        c = (mn + mx) / 2
        h = (mx - mn) / 2
        b = min(bev, h.x * 0.45, h.y * 0.45, h.z * 0.45)
        if b <= 1e-4:
            corners = [Vector((sx * h.x, sy * h.y, sz * h.z)) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
            idx = lambda sx, sy, sz: ((sx > 0) * 4 + (sy > 0) * 2 + (sz > 0))
            vs = [self._xf(c + p, M) for p in corners]
            cc = self._xf(c, M)
            quads = {
                '-x': [(-1, -1, -1), (-1, 1, -1), (-1, 1, 1), (-1, -1, 1)],
                '+x': [(1, -1, -1), (1, 1, -1), (1, 1, 1), (1, -1, 1)],
                '-y': [(-1, -1, -1), (1, -1, -1), (1, -1, 1), (-1, -1, 1)],
                '+y': [(-1, 1, -1), (1, 1, -1), (1, 1, 1), (-1, 1, 1)],
                '-z': [(-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1)],
                '+z': [(-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)],
            }
            for k, q in quads.items():
                if faces != 'all' and k not in faces:
                    continue
                self.poly([vs[idx(*s)] for s in q], m, center=cc)
            return
        cc = self._xf(c, M)
        V = {}
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    V[(sx, sy, sz, 'x')] = c + Vector((sx * h.x, sy * (h.y - b), sz * (h.z - b)))
                    V[(sx, sy, sz, 'y')] = c + Vector((sx * (h.x - b), sy * h.y, sz * (h.z - b)))
                    V[(sx, sy, sz, 'z')] = c + Vector((sx * (h.x - b), sy * (h.y - b), sz * h.z))
        g = lambda *k: self._xf(V[k], M)
        for s in (-1, 1):
            self.poly([g(s, -1, -1, 'x'), g(s, 1, -1, 'x'), g(s, 1, 1, 'x'), g(s, -1, 1, 'x')], m, cc)
            self.poly([g(-1, s, -1, 'y'), g(1, s, -1, 'y'), g(1, s, 1, 'y'), g(-1, s, 1, 'y')], m, cc)
            self.poly([g(-1, -1, s, 'z'), g(1, -1, s, 'z'), g(1, 1, s, 'z'), g(-1, 1, s, 'z')], m, cc)
        for a in (-1, 1):
            for bb in (-1, 1):
                # edges along z (x=a, y=bb)
                self.poly([g(a, bb, -1, 'x'), g(a, bb, -1, 'y'), g(a, bb, 1, 'y'), g(a, bb, 1, 'x')], m, cc)
                # edges along y (x=a, z=bb)
                self.poly([g(a, -1, bb, 'x'), g(a, -1, bb, 'z'), g(a, 1, bb, 'z'), g(a, 1, bb, 'x')], m, cc)
                # edges along x (y=a, z=bb)
                self.poly([g(-1, a, bb, 'y'), g(-1, a, bb, 'z'), g(1, a, bb, 'z'), g(1, a, bb, 'y')], m, cc)
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    self.poly([g(sx, sy, sz, 'x'), g(sx, sy, sz, 'y'), g(sx, sy, sz, 'z')], m, cc)

    def boxc(self, center, size, m, bev=0.06, M=None, faces='all'):
        c, s = Vector(center), Vector(size) / 2
        self.box(c - s, c + s, m, bev, M, faces)

    def cyl(self, p0, p1, r, m, seg=12, cap=True, r1=None, smooth=True, bev=0.0):
        """Cylinder (or cone if r1) from p0 to p1."""
        p0, p1 = Vector(p0), Vector(p1)
        ax = p1 - p0
        L = ax.length
        if L < 1e-6:
            return
        q = ax.normalized().to_track_quat('Z', 'Y')
        R = q.to_matrix().to_4x4()
        M = Matrix.Translation(p0) @ R
        r1 = r if r1 is None else r1
        rings = []
        prof = [(0.0, r), (L, r1)]
        if bev > 0:
            b = min(bev, r * 0.4, L * 0.3)
            prof = [(0.0, r - b), (b, r), (L - b, r1), (L, r1 - b)]
        for z, rr in prof:
            ring = []
            for i in range(seg):
                a = 2 * math.pi * i / seg
                ring.append(self.bm.verts.new(M @ Vector((rr * math.cos(a), rr * math.sin(a), z))))
            rings.append(ring)
        mi = self.mi(m)
        for k in range(len(rings) - 1):
            A, B = rings[k], rings[k + 1]
            for i in range(seg):
                j = (i + 1) % seg
                f = self.bm.faces.new((A[i], A[j], B[j], B[i]))
                f.material_index = mi
                f.smooth = smooth
        if cap:
            f = self.bm.faces.new(list(reversed(rings[0])))
            f.material_index = mi
            f = self.bm.faces.new(rings[-1])
            f.material_index = mi

    def prism(self, prof, x0, x1, m, axis='x', M=None, cap=True, smooth=False):
        """Extrude a 2D profile [(a, b), ...] (CCW) along an axis between x0 and x1.
        axis 'x': profile in (y, z). axis 'y': profile in (x, z). axis 'z': profile in (x, y)."""
        def P(t, a, b):
            if axis == 'x':
                return self._xf((t, a, b), M)
            if axis == 'y':
                return self._xf((a, t, b), M)
            return self._xf((a, b, t), M)
        n = len(prof)
        A = [self.bm.verts.new(P(x0, *p)) for p in prof]
        B = [self.bm.verts.new(P(x1, *p)) for p in prof]
        mi = self.mi(m)
        flip = (axis == 'y') != (x1 < x0)
        for i in range(n):
            j = (i + 1) % n
            q = (A[i], A[j], B[j], B[i])
            f = self.bm.faces.new(tuple(reversed(q)) if flip else q)
            f.material_index = mi
            f.smooth = smooth
        if cap:
            ca = A if flip else list(reversed(A))
            cb = list(reversed(B)) if flip else B
            for ring in (ca, cb):
                f = self.bm.faces.new(ring)
                f.material_index = mi
        return A, B

    def sweep(self, pts, r, m, seg=6, smooth=True):
        """Tube along a polyline."""
        pts = [Vector(p) for p in pts]
        rings = []
        for i, p in enumerate(pts):
            if i == 0:
                d = pts[1] - pts[0]
            elif i == len(pts) - 1:
                d = pts[-1] - pts[-2]
            else:
                d = (pts[i + 1] - pts[i - 1])
            d.normalize()
            q = d.to_track_quat('Z', 'Y')
            R = q.to_matrix()
            ring = [self.bm.verts.new(p + R @ Vector((r * math.cos(2 * math.pi * k / seg),
                                                        r * math.sin(2 * math.pi * k / seg), 0))) for k in range(seg)]
            rings.append(ring)
        mi = self.mi(m)
        for a, b in zip(rings, rings[1:]):
            for k in range(seg):
                j = (k + 1) % seg
                f = self.bm.faces.new((a[k], a[j], b[j], b[k]))
                f.material_index = mi
                f.smooth = smooth

    def wall(self, w, h, t, m, openings=(), x0=None, z0=0.0, y0=0.0, reveal=None):
        """Wall slab x in [x0, x0+w] (default centred), z in [z0, z0+h], y in [y0, y0+t] with rectangular
        openings [(ox0, oz0, ox1, oz1)] in absolute coords. Grid-decomposed: no internal faces."""
        if x0 is None:
            x0 = -w / 2
        xs = sorted({x0, x0 + w, *[o[0] for o in openings], *[o[2] for o in openings]})
        zs = sorted({z0, z0 + h, *[o[1] for o in openings], *[o[3] for o in openings]})
        rv = reveal or m

        def inside(cx, cz):
            for o in openings:
                if o[0] <= cx <= o[2] and o[1] <= cz <= o[3]:
                    return True
            return False
        for i in range(len(xs) - 1):
            for k in range(len(zs) - 1):
                cx, cz = (xs[i] + xs[i + 1]) / 2, (zs[k] + zs[k + 1]) / 2
                if inside(cx, cz):
                    continue
                a, b, c, d = xs[i], xs[i + 1], zs[k], zs[k + 1]
                self.poly([(a, y0, c), (b, y0, c), (b, y0, d), (a, y0, d)], m, center=(cx, y0 + 1, cz))
                self.poly([(a, y0 + t, c), (b, y0 + t, c), (b, y0 + t, d), (a, y0 + t, d)], m, center=(cx, y0, cz))
        for o in openings:
            ox0, oz0, ox1, oz1 = o
            cx, cz = (ox0 + ox1) / 2, (oz0 + oz1) / 2
            ym = (y0, y0 + t)
            if oz0 > z0 + 1e-4:
                self.poly([(ox0, ym[0], oz0), (ox1, ym[0], oz0), (ox1, ym[1], oz0), (ox0, ym[1], oz0)], rv, center=(cx, y0, cz))
            if oz1 < z0 + h - 1e-4:
                self.poly([(ox0, ym[0], oz1), (ox1, ym[0], oz1), (ox1, ym[1], oz1), (ox0, ym[1], oz1)], rv, center=(cx, y0, cz))
            self.poly([(ox0, ym[0], oz0), (ox0, ym[1], oz0), (ox0, ym[1], oz1), (ox0, ym[0], oz1)], rv, center=(cx, y0, cz))
            self.poly([(ox1, ym[0], oz0), (ox1, ym[1], oz0), (ox1, ym[1], oz1), (ox1, ym[0], oz1)], rv, center=(cx, y0, cz))
        # outer perimeter
        X0, X1, Z0, Z1 = x0, x0 + w, z0, z0 + h
        cen = ((X0 + X1) / 2, y0 + t / 2, (Z0 + Z1) / 2)
        bottoms = [(a, b) for a, b in zip(xs, xs[1:]) if not inside((a + b) / 2, Z0 + 1e-3)]
        tops = [(a, b) for a, b in zip(xs, xs[1:]) if not inside((a + b) / 2, Z1 - 1e-3)]
        for a, b in bottoms:
            self.poly([(a, y0, Z0), (b, y0, Z0), (b, y0 + t, Z0), (a, y0 + t, Z0)], m, center=cen)
        for a, b in tops:
            self.poly([(a, y0, Z1), (b, y0, Z1), (b, y0 + t, Z1), (a, y0 + t, Z1)], m, center=cen)
        for X in (X0, X1):
            for c, d in zip(zs, zs[1:]):
                if inside(X + (1e-3 if X == X0 else -1e-3), (c + d) / 2):
                    continue
                self.poly([(X, y0, c), (X, y0 + t, c), (X, y0 + t, d), (X, y0, d)], m, center=cen)

    def text(self, s, size, m, M, extrude=0.06, align='CENTER', font_bold=True):
        """3D text converted to mesh, placed by matrix M (text plane XZ, facing -Y)."""
        cu = bpy.data.curves.new('tmp_txt', 'FONT')
        cu.body = s
        cu.size = size
        cu.extrude = extrude
        cu.align_x = align
        cu.align_y = 'CENTER'
        try:
            cu.offset = 0.012 * size if font_bold else 0
        except Exception:
            pass
        ob = bpy.data.objects.new('tmp_txt', cu)
        bpy.context.scene.collection.objects.link(ob)
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        R = Matrix.Rotation(math.pi / 2, 4, 'X')  # text XY plane -> XZ plane facing -Y
        mi = self.mi(m)
        vmap = {}
        for v in me.vertices:
            vmap[v.index] = self.bm.verts.new(M @ R @ v.co)
        for p in me.polygons:
            try:
                f = self.bm.faces.new([vmap[i] for i in p.vertices])
                f.material_index = mi
            except ValueError:
                pass
        bpy.data.objects.remove(ob)
        bpy.data.curves.remove(cu)
        bpy.data.meshes.remove(me)

    def merge_mb(self, other, M=None):
        vm = {}
        for v in other.bm.verts:
            vm[v] = self.bm.verts.new(self._xf(v.co, M))
        for f in other.bm.faces:
            try:
                nf = self.bm.faces.new([vm[v] for v in f.verts])
            except ValueError:
                continue
            nf.material_index = self.mi(other.mats[f.material_index])
            nf.smooth = f.smooth

    def to_mesh(self, name, sharp_angle=35.0):
        bm = self.bm
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
        bm.normal_update()
        # box-project UVs with per-material texel scale
        for f in bm.faces:
            mname = self.mats[f.material_index]
            tile = MATS.get(mname, {}).get('tile', 4) or 0
            n = f.normal
            ax = max(range(3), key=lambda i: abs(n[i]))
            for l in f.loops:
                co = l.vert.co
                if ax == 0:
                    u, v = (co.y if n.x > 0 else -co.y), co.z
                elif ax == 1:
                    u, v = (-co.x if n.y > 0 else co.x), co.z
                else:
                    u, v = co.x, (co.y if n.z > 0 else -co.y)
                if tile:
                    l[self.uvl].uv = (u / tile, v / tile)
                else:
                    l[self.uvl].uv = (u, v)
        me = bpy.data.meshes.get(name)
        if me:
            me.name = name + '_old'
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        for mn in self.mats:
            me.materials.append(mat(mn))
        try:
            me.set_sharp_from_angle(angle=math.radians(sharp_angle))
        except Exception:
            pass
        return me


# ------------------------------------------------------------------------------------------------ objects
def obj(name, me, coll, loc=(0, 0, 0), rot_z=0.0, scale=None):
    o = bpy.data.objects.new(name, me)
    o.location = loc
    o.rotation_euler = (0, 0, rot_z)
    if scale:
        o.scale = scale
    coll.objects.link(o)
    return o


def override_mats(o, mapping):
    """Swap materials on a linked-duplicate object without touching the shared mesh."""
    if not mapping:
        return
    for i, slot in enumerate(o.material_slots):
        src = o.data.materials[i]
        if src and src.name in mapping:
            slot.link = 'OBJECT'
            slot.material = mat(mapping[src.name])


def rotz(deg):
    return Matrix.Rotation(math.radians(deg), 4, 'Z')


def T(x, y, z):
    return Matrix.Translation((x, y, z))
