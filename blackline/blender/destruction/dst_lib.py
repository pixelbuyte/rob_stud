"""BLACKLINE destruction lane: shared library (Blender 5.2, headless).

Implements docs/blackline/ASSET_CONTRACT.md for destruction modules:
  * 1 Blender unit = 1 stud, Z up, the module front faces -Y, origin bottom-centre on the floor
    (exceptions are written into each rig.json "origin" field: door leaves on the hinge line, ceiling lamp on its mount).
  * One object per state (State0_Intact ...), every static or moving part its own object, Debris_NN chunks with
    their origin on their own centroid.
  * Collision is DATA, not mesh: each state lists oriented boxes {center, size, rotation} in rig.json. The .blend keeps
    Col_<state> box proxies in a hidden collection for QC renders only; they are never exported.
  * One material per object. Every object of a module shares one auto-composed 1024 px (or 512 px) atlas
    (base colour + packed ORM + tangent normal), so the Roblox side batches state swaps on one texture.
  * Deterministic: every random draw comes from random.Random(seed) and geometry is emitted in a fixed order.
  * Export -> re-import into an empty scene -> verify names / tris / origins / textures, raise on any failure.
  * QC renders: Cycles on the CPU, 960 x 540, 32 samples (lane brief), one process at a time.
"""
import hashlib
import json
import math
import os
import random
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
sys.path.insert(0, str(REPO / "gem_1.0" / "common"))
from gemkit import core as gk  # noqa: E402  (read-only reuse: scene reset)
from gemkit import texgen as tg  # noqa: E402  (read-only reuse: periodic noise)

OUT_ROOT = REPO / "blackline" / "assets" / "destruction"
REF_DIR = REPO / "docs" / "blackline" / "reference"
TRACKER_TEMPLATE = REPO / "docs" / "blackline" / "trackers" / "TEMPLATE.md"
TRI_BUDGET = 3000  # contract: destruction module, per state

PALETTE = {
    "graphite": "#2B2D31", "offwhite": "#E6E4DE", "orange": "#FF7A1A", "olive": "#5C6340", "tan": "#C8A97A",
}


def log(msg):
    print(f"[destruction] {msg}", flush=True)


def hexc(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], np.float32)


def srgb_to_lin(c):
    c = np.asarray(c, np.float64)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def r4(v):
    return [round(float(x), 4) for x in v]


def rot_xyz(rx=0.0, ry=0.0, rz=0.0):
    """3x3 rotation from XYZ Euler angles in degrees (Blender convention)."""
    from mathutils import Euler
    return Euler((math.radians(rx), math.radians(ry), math.radians(rz)), "XYZ").to_matrix()


# ======================================================================================================================
# Geometry: a bmesh with a per-face region tag (which atlas swatch the face samples)
# ======================================================================================================================
class Geo:
    def __init__(self, regions):
        self.bm = bmesh.new()
        self.rl = self.bm.faces.layers.int.new("rgn")
        self.regions = regions  # name -> int

    def tag(self, faces, region):
        idx = self.regions[region]
        for f in faces:
            f[self.rl] = idx

    def _verts(self, pts):
        return [self.bm.verts.new(Vector(p)) for p in pts]

    def face(self, pts, region):
        vs = self._verts(pts)
        f = self.bm.faces.new(vs)
        self.tag([f], region)
        return f

    def cbox(self, center, size, region, chamfer=0.0, rot=None, regions=None):
        """Box (optionally with a one-segment chamfer on every edge). regions: optional {'+x','-x','+y','-y','+z','-z'}
        overrides for the six main faces; chamfer faces use `region`. rot: 3x3 Matrix about the centre."""
        c = Vector(center)
        hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
        ch = min(chamfer, hx * 0.45, hy * 0.45, hz * 0.45)
        R = rot if rot is not None else Matrix.Identity(3)
        regions = regions or {}

        def P(x, y, z):
            return c + R @ Vector((x, y, z))

        if ch <= 1e-6:
            corners = [P(sx * hx, sy * hy, sz * hz) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
            vs = [self.bm.verts.new(p) for p in corners]

            def V(sx, sy, sz):
                return vs[((sx + 1) // 2) * 4 + ((sy + 1) // 2) * 2 + (sz + 1) // 2]

            quads = {
                "+x": (V(1, -1, -1), V(1, 1, -1), V(1, 1, 1), V(1, -1, 1)),
                "-x": (V(-1, 1, -1), V(-1, -1, -1), V(-1, -1, 1), V(-1, 1, 1)),
                "+y": (V(1, 1, -1), V(-1, 1, -1), V(-1, 1, 1), V(1, 1, 1)),
                "-y": (V(-1, -1, -1), V(1, -1, -1), V(1, -1, 1), V(-1, -1, 1)),
                "+z": (V(-1, -1, 1), V(1, -1, 1), V(1, 1, 1), V(-1, 1, 1)),
                "-z": (V(-1, 1, -1), V(1, 1, -1), V(1, -1, -1), V(-1, -1, -1)),
            }
            out = []
            for k, q in quads.items():
                f = self.bm.faces.new(q)
                self.tag([f], regions.get(k, region))
                out.append(f)
            return out
        # chamfered box: the convex hull of the 24 inset corner points
        pts = []
        for sx in (-1, 1):
            for sy in (-1, 1):
                for sz in (-1, 1):
                    pts.append(P(sx * hx, sy * (hy - ch), sz * (hz - ch)))
                    pts.append(P(sx * (hx - ch), sy * hy, sz * (hz - ch)))
                    pts.append(P(sx * (hx - ch), sy * (hy - ch), sz * hz))
        faces = self.hull(pts, region)
        if regions:
            Ri = R.inverted()
            for f in faces:
                f.normal_update()  # hull faces have no normal yet: without this the region override never applied
                n = Ri @ f.normal
                ax = max(range(3), key=lambda i: abs(n[i]))
                if abs(n[ax]) > 0.99:
                    key = ("+" if n[ax] > 0 else "-") + "xyz"[ax]
                    if key in regions:
                        self.tag([f], regions[key])
        return faces

    def hull(self, pts, region):
        """Convex hull of points -> closed, watertight faces (coplanar triangles merged)."""
        tmp = bmesh.new()
        for p in pts:
            tmp.verts.new(Vector(p))
        res = bmesh.ops.convex_hull(tmp, input=list(tmp.verts), use_existing_faces=False)
        kill = list({g for g in res["geom_interior"] + res["geom_unused"]
                     if isinstance(g, bmesh.types.BMVert) and g.is_valid})
        if kill:
            bmesh.ops.delete(tmp, geom=kill, context="VERTS")
        bmesh.ops.dissolve_limit(tmp, angle_limit=math.radians(0.5), verts=list(tmp.verts), edges=list(tmp.edges))
        return self.merge(tmp, region)

    def merge(self, other, region=None, keep_tags=False):
        """Append another bmesh (closed or not). Returns the new faces."""
        other_rl = other.faces.layers.int.get("rgn") if keep_tags else None
        vmap = {}
        for v in other.verts:
            vmap[v] = self.bm.verts.new(v.co)
        new = []
        for f in other.faces:
            try:
                nf = self.bm.faces.new([vmap[v] for v in f.verts])
            except ValueError:
                continue
            if other_rl is not None:
                nf[self.rl] = f[other_rl]
            elif region is not None:
                self.tag([nf], region)
            new.append(nf)
        other.free()
        return new

    def cyl(self, p0, p1, r, sides, region, caps=True, r1=None):
        p0, p1 = Vector(p0), Vector(p1)
        axis = (p1 - p0)
        L = axis.length
        if L < 1e-6:
            return []
        z = axis / L
        x = z.orthogonal().normalized()
        y = z.cross(x)
        ra, rb = r, (r1 if r1 is not None else r)
        ring0, ring1 = [], []
        for i in range(sides):
            a = 2 * math.pi * i / sides
            d = x * math.cos(a) + y * math.sin(a)
            ring0.append(self.bm.verts.new(p0 + d * ra))
            ring1.append(self.bm.verts.new(p1 + d * rb))
        out = []
        for i in range(sides):
            j = (i + 1) % sides
            out.append(self.bm.faces.new((ring0[i], ring0[j], ring1[j], ring1[i])))
        if caps:
            out.append(self.bm.faces.new(list(reversed(ring0))))
            out.append(self.bm.faces.new(ring1))
        self.tag(out, region)
        return out

    def prism_xz(self, poly, y0, y1, front, back, side):
        """Extrude a convex-or-simple XZ polygon (CCW seen from -Y) between y0 (front) and y1 (back)."""
        fr = [self.bm.verts.new((x, y0, z)) for x, z in poly]
        bk = [self.bm.verts.new((x, y1, z)) for x, z in poly]
        out = []
        f = self.bm.faces.new(fr)
        self.tag([f], front)
        out.append(f)
        f = self.bm.faces.new(list(reversed(bk)))
        self.tag([f], back)
        out.append(f)
        n = len(poly)
        for i in range(n):
            j = (i + 1) % n
            f = self.bm.faces.new((fr[j], fr[i], bk[i], bk[j]))
            self.tag([f], side)
            out.append(f)
        return out

    def transform(self, M, faces=None):
        verts = set()
        for f in (faces if faces is not None else self.bm.faces):
            verts.update(f.verts)
        bmesh.ops.transform(self.bm, matrix=M, verts=list(verts))

    def cleanup(self):
        bmesh.ops.remove_doubles(self.bm, verts=list(self.bm.verts), dist=1e-5)
        bmesh.ops.dissolve_degenerate(self.bm, dist=1e-5, edges=list(self.bm.edges))
        self.bm.normal_update()


def closed_manifold(bm):
    return all(len(e.link_faces) == 2 for e in bm.edges)


def boolean_subtract(target, cutters):
    """target minus cutters (both Geo) with the exact solver. Returns a new Geo; face tags survive where the solver
    propagates them, but callers re-classify faces anyway (see dst_wall.classify)."""
    def to_ob(geo, name):
        me = bpy.data.meshes.new(name)
        geo.bm.to_mesh(me)
        ob = bpy.data.objects.new(name, me)
        bpy.context.scene.collection.objects.link(ob)
        return ob

    tgt = to_ob(target, "_bool_target")
    cut = to_ob(cutters, "_bool_cutter")
    mod = tgt.modifiers.new("cut", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    try:
        mod.solver = "EXACT"
    except TypeError:
        pass
    mod.object = cut
    dg = bpy.context.evaluated_depsgraph_get()
    ev = tgt.evaluated_get(dg)
    me = bpy.data.meshes.new_from_object(ev)
    out = Geo(target.regions)
    out.bm.free()
    out.bm = bmesh.new()
    out.bm.from_mesh(me)
    out.rl = out.bm.faces.layers.int.get("rgn") or out.bm.faces.layers.int.new("rgn")
    for ob in (tgt, cut):
        m = ob.data
        bpy.data.objects.remove(ob, do_unlink=True)
        bpy.data.meshes.remove(m)
    bpy.data.meshes.remove(me)
    target.bm.free()
    cutters.bm.free()
    out.bm.normal_update()
    return out


# ----------------------------------------------------------------------------------------------------------------------
# Seeded convex fracture with bmesh.ops.bisect_plane (watertight by construction on a convex slab)
# ----------------------------------------------------------------------------------------------------------------------
def slab_bmesh(lo, hi):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    lo, hi = Vector(lo), Vector(hi)
    for v in bm.verts:
        v.co = Vector((lo.x if v.co.x < 0 else hi.x, lo.y if v.co.y < 0 else hi.y, lo.z if v.co.z < 0 else hi.z))
    return bm


def voronoi_cells(lo, hi, sites):
    """One closed convex bmesh per site: the slab [lo, hi] cut by the bisector plane of every other site."""
    cells = []
    for i, si in enumerate(sites):
        si = Vector(si)
        bm = slab_bmesh(lo, hi)
        # nearest sites first: they cut the most, so later planes usually miss entirely
        order = sorted((j for j in range(len(sites)) if j != i), key=lambda j: (Vector(sites[j]) - si).length)
        for j in order:
            sj = Vector(sites[j])
            no = (sj - si).normalized()
            co = (si + sj) * 0.5
            if all((v.co - co).dot(no) <= 1e-6 for v in bm.verts):
                continue  # plane misses the current cell
            res = bmesh.ops.bisect_plane(bm, geom=list(bm.verts) + list(bm.edges) + list(bm.faces), dist=1e-6,
                                         plane_co=co, plane_no=no, clear_outer=True, clear_inner=False)
            cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge) and e.is_valid]
            boundary = [e for e in cut if len(e.link_faces) == 1]
            if boundary:
                bmesh.ops.contextual_create(bm, geom=boundary)
            if len(bm.verts) < 4:
                break
        bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=1e-5)
        bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(0.5), verts=list(bm.verts), edges=list(bm.edges))
        bm.normal_update()
        if len(bm.faces) >= 4 and not closed_manifold(bm):
            raise RuntimeError(f"fracture cell {i} is not watertight")
        cells.append(bm if len(bm.faces) >= 4 else None)
    return cells


def bm_centroid(bm):
    return sum((v.co for v in bm.verts), Vector()) / max(1, len(bm.verts))


def bm_bounds(bm):
    lo = Vector((min(v.co.x for v in bm.verts), min(v.co.y for v in bm.verts), min(v.co.z for v in bm.verts)))
    hi = Vector((max(v.co.x for v in bm.verts), max(v.co.y for v in bm.verts), max(v.co.z for v in bm.verts)))
    return lo, hi


def bm_planes(bm):
    return [(f.calc_center_median().copy(), f.normal.copy()) for f in bm.faces]


def point_in_planes(p, planes, eps=1e-4):
    return all((p - c).dot(n) <= eps for c, n in planes)


def bm_copy(bm):
    out = bm.copy()
    return out


# ======================================================================================================================
# Texture atlas (one per module): procedural swatches composed into base colour, ORM and normal images
# ======================================================================================================================
def _normal_from_height(h, studs_per_px, strength=1.0):
    gy, gx = np.gradient(h)
    k = strength / max(studs_per_px, 1e-6)
    dx = gx * k
    dy = -gy * k  # row 0 is the top of the image, +v is up
    l = np.sqrt(dx * dx + dy * dy + 1.0)
    return np.stack([0.5 - 0.5 * dx / l, 0.5 - 0.5 * dy / l, 0.5 + 0.5 / l], -1)


def noise(w, h, seed, beta=2.0, fmin=1.0, aniso=(1.0, 1.0)):
    n = 1 << int(math.ceil(math.log2(max(w, h, 8))))
    return tg.fbm(n, seed, beta=beta, fmin=fmin, aniso=aniso)[:h, :w]


class Atlas:
    """Named UV rectangles (u0, v0, u1, v1; v up) each filled by a generator gen(w, h, seed) ->
    dict(albedo=(h,w,3) sRGB 0..1, height=(h,w) studs, rough=(h,w), metal=(h,w), alpha=(h,w) optional).
    mode 'planar': faces map by asset XZ (or XY) into the rectangle: planar=(axis_u, axis_v, lo_u, lo_v, hi_u, hi_v).
    mode 'fit': faces project on their dominant axis; `studs` is the size the swatch represents."""

    def __init__(self, name, size=1024, seed=1):
        self.name = name
        self.size = size
        self.seed = seed
        self.regions = {}
        self.order = []

    def region(self, name, rect, gen, mode="fit", studs=4.0, planar=None, normal_strength=1.0):
        self.regions[name] = dict(rect=rect, gen=gen, mode=mode, studs=studs, planar=planar, ns=normal_strength)
        self.order.append(name)

    def index(self):
        return {n: i for i, n in enumerate(self.order)}

    def by_index(self, i):
        return self.regions[self.order[i]]

    def paint(self, tex_dir):
        S = self.size
        albedo = np.zeros((S, S, 3), np.float32) + 0.5
        orm = np.zeros((S, S, 3), np.float32)
        orm[..., 0] = 1.0
        orm[..., 1] = 0.6
        nrm = np.zeros((S, S, 3), np.float32)
        nrm[..., 0] = 0.5
        nrm[..., 1] = 0.5
        nrm[..., 2] = 1.0
        alpha = np.ones((S, S), np.float32)
        for k, name in enumerate(self.order):
            r = self.regions[name]
            u0, v0, u1, v1 = r["rect"]
            x0, x1 = int(round(u0 * S)), int(round(u1 * S))
            y0, y1 = int(round((1 - v1) * S)), int(round((1 - v0) * S))
            w, h = x1 - x0, y1 - y0
            out = r["gen"](w, h, self.seed * 101 + k * 7)
            albedo[y0:y1, x0:x1] = np.clip(out["albedo"], 0, 1)
            orm[y0:y1, x0:x1, 1] = np.clip(out.get("rough", np.full((h, w), 0.6)), 0.03, 1)
            orm[y0:y1, x0:x1, 2] = np.clip(out.get("metal", np.zeros((h, w))), 0, 1)
            if r["mode"] == "planar":
                pl = r["planar"]
                spp = max((pl[4] - pl[2]) / max(w, 1), (pl[5] - pl[3]) / max(h, 1))
            else:
                spp = r["studs"] / max(w, h)
            hgt = out.get("height", np.zeros((h, w), np.float32))
            nrm[y0:y1, x0:x1] = _normal_from_height(hgt, spp, r["ns"] * out.get("ns", 1.0))
            if "alpha" in out:
                alpha[y0:y1, x0:x1] = out["alpha"]
        tex_dir.mkdir(parents=True, exist_ok=True)
        base = np.concatenate([albedo, alpha[..., None]], -1) if (alpha < 0.999).any() else albedo
        paths = {
            "color": tex_dir / f"T_{self.name}_Color.png",
            "orm": tex_dir / f"T_{self.name}_ORM.png",
            "normal": tex_dir / f"T_{self.name}_Normal.png",
        }
        tg.save_png(base, paths["color"])
        tg.save_png(orm, paths["orm"], non_color=True)
        tg.save_png(nrm, paths["normal"], non_color=True)
        return paths


def uv_unwrap(geo, atlas, bm=None):
    """Write one UV layer from the per-face region tags (asset-space coordinates, before any pivot shift)."""
    bm = bm or geo.bm
    rl = bm.faces.layers.int.get("rgn")
    uvl = bm.loops.layers.uv.get("UVMap") or bm.loops.layers.uv.new("UVMap")
    for f in bm.faces:
        reg = atlas.by_index(f[rl])
        u0, v0, u1, v1 = reg["rect"]
        pad_u = 1.5 / atlas.size
        pad_v = 1.5 / atlas.size
        if reg["mode"] == "planar":
            au, av, lu, lv, hu, hv = reg["planar"]
            for lp in f.loops:
                co = lp.vert.co
                s = (co[au] - lu) / (hu - lu)
                t = (co[av] - lv) / (hv - lv)
                s = min(max(s, 0.0), 1.0)
                t = min(max(t, 0.0), 1.0)
                lp[uvl].uv = (u0 + pad_u + s * (u1 - u0 - 2 * pad_u), v0 + pad_v + t * (v1 - v0 - 2 * pad_v))
            continue
        n = f.normal
        ax = max(range(3), key=lambda i: abs(n[i]))
        a, b = [(1, 2), (0, 2), (0, 1)][ax]
        if ax == 2:
            a, b = 0, 1
        if reg["mode"] == "tile":
            S = reg["studs"]
            for lp in f.loops:
                lp[uvl].uv = (lp.vert.co[a] / S, lp.vert.co[b] / S)
            continue
        coords = [(lp.vert.co[a], lp.vert.co[b]) for lp in f.loops]
        mn_a = min(c[0] for c in coords)
        mn_b = min(c[1] for c in coords)
        ext = max(max(c[0] for c in coords) - mn_a, max(c[1] for c in coords) - mn_b, 1e-6)
        S = reg["studs"]
        scale = 1.0 / S if ext <= S else 1.0 / ext
        span_a = (max(c[0] for c in coords) - mn_a) * scale
        span_b = (max(c[1] for c in coords) - mn_b) * scale
        # deterministic offset inside the swatch so neighbouring faces sample different areas
        h = (int(abs(f.calc_center_median().x) * 977 + abs(f.calc_center_median().y) * 613
                 + abs(f.calc_center_median().z) * 389)) % 1000 / 1000.0
        off_a = (1.0 - span_a) * h
        off_b = (1.0 - span_b) * ((h * 7.31) % 1.0)
        for lp, (ca, cb) in zip(f.loops, coords):
            s = off_a + (ca - mn_a) * scale
            t = off_b + (cb - mn_b) * scale
            lp[uvl].uv = (u0 + pad_u + s * (u1 - u0 - 2 * pad_u), v0 + pad_v + t * (v1 - v0 - 2 * pad_v))


def load_image(path, non_color=False):
    img = bpy.data.images.load(str(path), check_existing=True)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    return img


def make_material(name, paths, alpha=False, emission=None, emission_strength=0.0, flat=None):
    """Principled BSDF wired for glTF: base colour (+alpha), ORM (G rough, B metal), normal map.
    flat=(rgb, rough, metal) makes an untextured material (used for Glow parts)."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (500, 0)
    p = nt.nodes.new("ShaderNodeBsdfPrincipled")
    p.location = (200, 0)
    nt.links.new(p.outputs["BSDF"], out.inputs["Surface"])
    if flat is not None:
        rgb, rough, metal = flat
        p.inputs["Base Color"].default_value = (*srgb_to_lin(hexc(rgb)), 1)
        p.inputs["Roughness"].default_value = rough
        p.inputs["Metallic"].default_value = metal
    else:
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = load_image(paths["color"])
        t.location = (-400, 250)
        nt.links.new(t.outputs["Color"], p.inputs["Base Color"])
        if alpha:
            nt.links.new(t.outputs["Alpha"], p.inputs["Alpha"])
            try:
                m.surface_render_method = "BLENDED"
            except Exception:
                pass
        t2 = nt.nodes.new("ShaderNodeTexImage")
        t2.image = load_image(paths["orm"], True)
        t2.location = (-400, -50)
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        sep.location = (-150, -50)
        nt.links.new(t2.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], p.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], p.inputs["Metallic"])
        t3 = nt.nodes.new("ShaderNodeTexImage")
        t3.image = load_image(paths["normal"], True)
        t3.location = (-400, -350)
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.location = (-150, -350)
        nt.links.new(t3.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], p.inputs["Normal"])
    if emission is not None:
        p.inputs["Emission Color"].default_value = (*srgb_to_lin(hexc(emission)), 1.0)
        p.inputs["Emission Strength"].default_value = emission_strength
    return m


# ======================================================================================================================
# Swatch generators (sRGB albedo, height in studs, roughness, metalness). All deterministic from `seed`.
# ======================================================================================================================
def gen_concrete(base="#8E8D88", streaks=0.35, pits=0.012, tie_holes=None, cracks=0.0, damage_spots=None,
                 planar=None, stain=0.25):
    """Cast concrete. tie_holes=(pitch_u, pitch_v) in studs draws formwork tie holes and panel seams.
    damage_spots=[(x, z, r)] in asset studs (needs planar) paints scorched pock rings and chip halos."""
    def g(w, h, seed):
        b = hexc(base)
        n1 = noise(w, h, seed, beta=2.2, fmin=2)
        n2 = noise(w, h, seed + 1, beta=1.4, fmin=16)
        st = noise(w, h, seed + 2, beta=2.6, fmin=1, aniso=(4.0, 0.4))
        val = 1.0 + 0.07 * n1 + 0.035 * n2 + streaks * 0.06 * st
        alb = np.clip(b[None, None, :] * val[..., None], 0, 1)
        rng = np.random.default_rng(seed)
        pit = (rng.random((h, w)) < pits).astype(np.float32)
        pit = tg.blur(pit, 1) if min(w, h) > 4 else pit
        height = 0.004 * n1 + 0.002 * n2 - 0.02 * pit
        alb *= (1.0 - 0.35 * np.clip(pit * 3, 0, 1))[..., None]
        dirt = np.clip(noise(w, h, seed + 3, beta=3.0, fmin=1) * 0.5 + 0.2, 0, 1) * stain
        alb *= (1.0 - 0.25 * dirt)[..., None]
        if planar is not None and (tie_holes or cracks or damage_spots):
            lu, lv, hu, hv = planar
            uu = np.linspace(lu, hu, w)[None, :].repeat(h, 0)
            vv = np.linspace(hv, lv, h)[:, None].repeat(w, 1)
            if tie_holes:
                pu, pv = tie_holes
                du = np.abs(((uu - lu) / pu + 0.5) % 1.0 - 0.5) * pu
                dv = np.abs(((vv - lv) / pv + 0.5) % 1.0 - 0.5) * pv
                hole = np.clip(1.0 - np.sqrt(du ** 2 + dv ** 2) / 0.07, 0, 1)
                alb *= (1.0 - 0.55 * hole)[..., None]
                height -= 0.03 * hole
                seam_u = np.abs(((uu - lu) / (pu * 2) + 0.0) % 1.0)
                seam = np.clip(1.0 - np.minimum(seam_u, 1 - seam_u) * (pu * 2) / 0.03, 0, 1)
                seam_v = np.abs(((vv - lv) / (pv * 2)) % 1.0)
                seam = np.maximum(seam, np.clip(1.0 - np.minimum(seam_v, 1 - seam_v) * (pv * 2) / 0.03, 0, 1))
                alb *= (1.0 - 0.18 * seam)[..., None]
                height -= 0.01 * seam
            if cracks:
                n = 1 << int(math.ceil(math.log2(max(w, h))))
                cr = tg.cracks(n, seed + 9, count=30, width=1.2, coverage=0.55 - cracks * 0.25)[:h, :w]
                alb *= (1.0 - 0.55 * cr)[..., None]
                height -= 0.025 * cr
            for (x, z, r) in (damage_spots or []):
                d = np.sqrt((uu - x) ** 2 + (vv - z) ** 2)
                halo = np.clip(1.0 - d / (r * 2.6), 0, 1) ** 1.5
                core = np.clip(1.0 - d / (r * 0.9), 0, 1)
                chip = np.clip(1.0 - np.abs(d - r * 1.3) / (r * 0.5), 0, 1) * 0.6
                alb = alb * (1.0 - 0.45 * halo)[..., None] + 0.12 * chip[..., None]
                alb *= (1.0 - 0.5 * core)[..., None]
                height -= 0.04 * core
        rough = np.clip(0.82 + 0.08 * n2, 0, 1)
        return dict(albedo=alb, height=height, rough=rough, metal=np.zeros((h, w), np.float32))
    return g


def gen_core(base="#A8A49B", aggregate="#6F6B63"):
    """Broken concrete core: rough, light, with aggregate stones."""
    def g(w, h, seed):
        n1 = noise(w, h, seed, beta=1.6, fmin=6)
        n2 = noise(w, h, seed + 1, beta=2.4, fmin=1)
        n = 1 << int(math.ceil(math.log2(max(w, h, 8))))
        f1, f2 = tg.worley(n, seed + 2, max(12, (w * h) // 900))
        f1 = f1[:h, :w]
        f2 = f2[:h, :w]
        stone = np.clip(1.0 - (f2 - f1) / 3.0, 0, 1)
        agg = (f1 < (np.percentile(f1, 35))).astype(np.float32)
        alb = hexc(base)[None, None, :] * (1 + 0.1 * n1[..., None] + 0.05 * n2[..., None])
        alb = alb * (1 - agg[..., None] * 0.6) + hexc(aggregate)[None, None, :] * agg[..., None] * 0.6
        alb *= (1.0 - 0.25 * stone)[..., None]
        height = 0.03 * n1 + 0.02 * agg - 0.02 * stone
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=np.full((h, w), 0.93, np.float32),
                    metal=np.zeros((h, w), np.float32))
    return g


def gen_block(base="#8A8882", mortar="#B8B3A8", bw=1.0, bh=0.5, studs=3.0):
    """Exposed cinder block (seen through missing concrete)."""
    def g(w, h, seed):
        su = studs / max(w, h)
        x = np.arange(w)[None, :].repeat(h, 0) * su
        y = (h - 1 - np.arange(h))[:, None].repeat(w, 1) * su
        row = np.floor(y / bh)
        xo = x + (row % 2) * bw * 0.5
        du = np.abs((xo / bw) % 1.0 - 0.5) * bw
        dv = np.abs((y / bh) % 1.0 - 0.5) * bh
        joint = np.clip(1.0 - np.minimum(bw / 2 - du, bh / 2 - dv) / 0.04, 0, 1)
        n1 = noise(w, h, seed, beta=1.5, fmin=8)
        tintv = noise(w, h, seed + 1, beta=3.0, fmin=1) * 0.05
        alb = hexc(base)[None, None, :] * (1 + 0.08 * n1[..., None] + tintv[..., None])
        alb = alb * (1 - joint[..., None]) + hexc(mortar)[None, None, :] * joint[..., None]
        height = -0.03 * joint + 0.004 * n1
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=np.full((h, w), 0.9, np.float32),
                    metal=np.zeros((h, w), np.float32))
    return g


def gen_metal(base="#3A3D42", rust=0.0, rough=0.45, metal=0.85, scratches=0.3, paint=False):
    def g(w, h, seed):
        n1 = noise(w, h, seed, beta=2.0, fmin=2)
        n2 = noise(w, h, seed + 1, beta=1.2, fmin=24, aniso=(1.0, 6.0))
        alb = hexc(base)[None, None, :] * (1 + 0.06 * n1[..., None] + 0.03 * n2[..., None])
        rmask = np.zeros((h, w), np.float32)
        if rust > 0:
            rmask = np.clip(tg.u01(noise(w, h, seed + 2, beta=2.6, fmin=2)) * 1.6 - (1.0 - rust), 0, 1)
            alb = alb * (1 - rmask[..., None]) + hexc("#6B3A22")[None, None, :] * rmask[..., None] * (
                1 + 0.2 * n1[..., None])
        scr = np.clip(n2 * scratches - 0.4, 0, 1)
        alb = alb + scr[..., None] * 0.12
        r = np.clip(rough + 0.08 * n1 + 0.4 * rmask, 0, 1)
        m = np.clip(metal * (1 - rmask) * (0.6 if paint else 1.0) + scr * 0.3, 0, 1)
        return dict(albedo=np.clip(alb, 0, 1), height=0.003 * n1 + 0.01 * rmask, rough=r, metal=m, ns=0.25)
    return g


def gen_wood(base="#6A4127", dark="#3B2214", grain_dir="v", plank=None, varnish=0.35, raw=False):
    """Wood grain. grain_dir 'v' runs grain along +v. plank=width in px-relative units for plank seams."""
    def g(w, h, seed):
        aniso = (6.0, 0.25) if grain_dir == "v" else (0.25, 6.0)
        gn = noise(w, h, seed, beta=2.2, fmin=1, aniso=aniso)
        fine = noise(w, h, seed + 1, beta=1.1, fmin=20, aniso=aniso)
        rings = 0.5 + 0.5 * np.sin(gn * 5.0 + fine * 0.6)
        b, d = hexc(base), hexc(dark)
        alb = b[None, None, :] * (1 - rings[..., None] * 0.45) + d[None, None, :] * rings[..., None] * 0.45
        if raw:
            alb = alb * 0.55 + hexc("#C9A36E")[None, None, :] * 0.45
        height = 0.004 * rings + 0.002 * fine
        if plank:
            coord = np.arange(w if grain_dir == "v" else h)
            seam = (np.abs((coord / plank) % 1.0 - 0.0) < (1.5 / plank)).astype(np.float32)
            seam = seam[None, :].repeat(h, 0) if grain_dir == "v" else seam[:, None].repeat(w, 1)
            alb *= (1 - 0.5 * seam)[..., None]
            height -= 0.02 * seam
        rough = np.clip((0.75 if raw else 0.55 - varnish * 0.3) + 0.1 * fine, 0, 1)
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=rough, metal=np.zeros((h, w), np.float32), ns=0.3)
    return g


def gen_plastic(base="#26282C", rough=0.55, speck=0.0):
    def g(w, h, seed):
        n1 = noise(w, h, seed, beta=1.8, fmin=4)
        alb = hexc(base)[None, None, :] * (1 + 0.04 * n1[..., None])
        if speck:
            rng = np.random.default_rng(seed)
            sp = (rng.random((h, w)) < speck).astype(np.float32) * 0.15
            alb = alb + sp[..., None]
        return dict(albedo=np.clip(alb, 0, 1), height=0.0015 * n1, rough=np.clip(rough + 0.05 * n1, 0, 1),
                    metal=np.zeros((h, w), np.float32), ns=0.12)
    return g


def gen_fabric(base="#2E3136"):
    def g(w, h, seed):
        n1 = noise(w, h, seed, beta=1.0, fmin=30)
        x = np.arange(w)[None, :].repeat(h, 0)
        y = np.arange(h)[:, None].repeat(w, 1)
        weave = 0.5 + 0.25 * (np.sin(x * 1.7) + np.sin(y * 1.7))
        alb = hexc(base)[None, None, :] * (0.85 + 0.15 * weave[..., None] + 0.05 * n1[..., None])
        return dict(albedo=np.clip(alb, 0, 1), height=0.002 * weave, rough=np.full((h, w), 0.95, np.float32),
                    metal=np.zeros((h, w), np.float32), ns=0.6)
    return g


def gen_glass(tint="#CFE3E8", cracked=False, alpha=0.35, crack_center=(0.5, 0.5)):
    def g(w, h, seed):
        alb = np.broadcast_to(hexc(tint), (h, w, 3)).copy()
        a = np.full((h, w), alpha, np.float32)
        n1 = noise(w, h, seed, beta=2.5, fmin=1)
        alb *= (1 + 0.03 * n1[..., None])
        height = np.zeros((h, w), np.float32)
        if cracked:
            # radial + ring cracks around an impact point
            cx, cy = crack_center[0] * w, (1 - crack_center[1]) * h
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            ang = np.arctan2(yy - cy, xx - cx)
            dist = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2) / max(w, h)
            rng = np.random.default_rng(seed)
            spokes = np.zeros((h, w), np.float32)
            for a0 in rng.random(13) * 2 * math.pi:
                da = np.abs(((ang - a0 + math.pi) % (2 * math.pi)) - math.pi)
                spokes = np.maximum(spokes, np.clip(1 - da * dist * max(w, h) / 1.3, 0, 1) * (dist < 0.75))
            rings = np.zeros((h, w), np.float32)
            for r0 in (0.05, 0.11, 0.19, 0.3):
                wob = r0 * (1 + 0.15 * np.sin(ang * 7 + r0 * 40))
                rings = np.maximum(rings, np.clip(1 - np.abs(dist - wob) * max(w, h) / 1.2, 0, 1))
            cr = np.clip(spokes + rings * 0.8, 0, 1)
            alb = alb * (1 - cr[..., None]) + cr[..., None] * 0.97
            a = np.clip(a + cr * 0.6, 0, 1)
            height = -0.01 * cr
        return dict(albedo=np.clip(alb, 0, 1), height=height, rough=np.full((h, w), 0.06, np.float32),
                    metal=np.zeros((h, w), np.float32), alpha=a, ns=0.3)
    return g


def gen_floor(base="#6B6A66", stripe=None):
    """Polished warehouse concrete, with an optional yellow hazard stripe band across v (stripe=(v0, v1))."""
    def g(w, h, seed):
        out = gen_concrete(base=base, streaks=0.1, pits=0.006, stain=0.45)(w, h, seed)
        out["rough"] = np.clip(0.35 + 0.25 * tg.u01(noise(w, h, seed + 5, beta=2.8, fmin=1)), 0, 1)
        return out
    return g


def gen_flat(rgb, rough=0.6, metal=0.0):
    def g(w, h, seed):
        return dict(albedo=np.broadcast_to(hexc(rgb), (h, w, 3)).copy(), height=np.zeros((h, w), np.float32),
                    rough=np.full((h, w), rough, np.float32), metal=np.full((h, w), metal, np.float32))
    return g


def gen_stencil(base_gen, text_rgb="#E6E4DE", marks=()):
    """Wrap a generator and paint simple geometric stencil marks: ('bar', u0, v0, u1, v1) or ('chev', u, v, s)
    in 0..1 swatch coordinates (original marks only: '///' chevrons and bars, no real brands)."""
    def g(w, h, seed):
        out = base_gen(w, h, seed)
        alb = out["albedo"]
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        u = xx / w
        v = 1 - yy / h
        mask = np.zeros((h, w), np.float32)
        for m in marks:
            if m[0] == "bar":
                _, a0, b0, a1, b1 = m
                mask = np.maximum(mask, ((u >= a0) & (u <= a1) & (v >= b0) & (v <= b1)).astype(np.float32))
            elif m[0] == "slash":
                _, cu, cv, s = m
                for k in range(3):
                    off = cu + k * s * 0.55
                    band = np.abs((u - off) - (v - cv) * 0.6) < s * 0.14
                    inside = (np.abs(v - cv) < s * 0.5)
                    mask = np.maximum(mask, (band & inside).astype(np.float32))
        wear = tg.u01(noise(w, h, seed + 77, beta=1.5, fmin=8)) > 0.25
        mask *= wear
        alb[:] = alb * (1 - mask[..., None] * 0.9) + hexc(text_rgb)[None, None, :] * mask[..., None] * 0.9
        return out
    return g


# ======================================================================================================================
# Module: collects objects, states, collision boxes, sockets; writes blend, glb, rig.json, renders, tracker
# ======================================================================================================================
def source_hash():
    h = hashlib.sha256()
    for p in sorted(HERE.glob("*.py")):
        h.update(p.name.encode())
        h.update(p.read_bytes())
    return h.hexdigest()[:16]


class Module:
    def __init__(self, mid, display, kind, material_category, atlas, ref, seed, origin_note="bottom-centre on floor"):
        self.id = mid
        self.display = display
        self.kind = kind
        self.matcat = material_category
        self.atlas = atlas
        self.ref = ref
        self.seed = seed
        self.origin_note = origin_note
        self.out = OUT_ROOT / mid
        self.out.mkdir(parents=True, exist_ok=True)
        (self.out / "renders").mkdir(exist_ok=True)
        self.scene = gk.reset_scene()
        self.coll = bpy.data.collections.new(f"{mid}_Parts")
        self.scene.collection.children.link(self.coll)
        self.col_coll = bpy.data.collections.new(f"{mid}_Collision")
        self.scene.collection.children.link(self.col_coll)
        self.sock_coll = bpy.data.collections.new(f"{mid}_Sockets")
        self.scene.collection.children.link(self.sock_coll)
        self.objects = {}       # name -> object
        self.part_meta = {}     # name -> extra rig fields (role, showIn, attach, glowColor, ...)
        self.states = []        # list of dict
        self.debris = []        # list of names
        self.sockets = {}
        self.extra = {}
        self.static_collision = []  # boxes that never change (frames); rig.json "staticCollision"
        self.materials = {}
        self.paths = None

    # ---- materials -------------------------------------------------------------------------------------------------
    def paint(self):
        self.paths = self.atlas.paint(self.out / "textures")
        self.materials["main"] = make_material(f"M_{self.id}", self.paths)
        return self.paths

    def material(self, key="main", **kw):
        if key not in self.materials:
            self.materials[key] = make_material(f"M_{self.id}_{key}", self.paths, **kw)
        return self.materials[key]

    # ---- parts -----------------------------------------------------------------------------------------------------
    def add_part(self, name, geo, pivot=(0, 0, 0), material="main", role="static", atlas=None, **meta):
        geo.cleanup()
        uv_unwrap(geo, atlas or self.atlas)
        bmesh.ops.triangulate(geo.bm, faces=list(geo.bm.faces), quad_method="BEAUTY", ngon_method="BEAUTY")
        # boolean output can leave slivers the glTF round trip drops: collapse them, then drop zero-area faces
        bmesh.ops.dissolve_degenerate(geo.bm, dist=2e-4, edges=list(geo.bm.edges))
        bmesh.ops.triangulate(geo.bm, faces=list(geo.bm.faces), quad_method="BEAUTY", ngon_method="BEAUTY")
        slivers = [f for f in geo.bm.faces if f.calc_area() < 1e-7]
        seen = set()
        for f in geo.bm.faces:  # duplicate faces (same vertex set): glTF import validate() would drop them
            key = frozenset(tuple(round(c, 5) for c in v.co) for v in f.verts)
            if key in seen and f not in slivers:
                slivers.append(f)
            seen.add(key)
        if slivers:
            bmesh.ops.delete(geo.bm, geom=slivers, context="FACES_ONLY")
        loose = [v for v in geo.bm.verts if not v.link_faces]
        if loose:
            bmesh.ops.delete(geo.bm, geom=loose, context="VERTS")
        piv = Vector(pivot)
        bmesh.ops.translate(geo.bm, vec=-piv, verts=list(geo.bm.verts))
        me = bpy.data.meshes.new(name)
        geo.bm.to_mesh(me)
        geo.bm.free()
        for poly in me.polygons:
            poly.use_smooth = False
        ob = bpy.data.objects.new(name, me)
        ob.location = piv
        mat = self.materials[material] if isinstance(material, str) else material
        me.materials.append(mat)
        self.coll.objects.link(ob)
        self.objects[name] = ob
        self.part_meta[name] = dict(role=role, **meta)
        tris = tri_count(ob)
        if tris > TRI_BUDGET:
            raise RuntimeError(f"{self.id}/{name}: {tris} tris over the {TRI_BUDGET} budget")
        return ob

    def add_state(self, name, label, parts, durability, collision, traversable=False, opening=None, debris=(),
                  effect="dust", **extra):
        self.states.append(dict(name=name, index=len(self.states), label=label, parts=list(parts),
                                durability=durability, collision=collision, traversable=traversable,
                                opening=opening, debris=list(debris), effect=effect, **extra))

    def add_debris(self, name, geo, mass=None):
        # origin on the chunk's own centroid
        c = bm_centroid(geo.bm)
        ob = self.add_part(name, geo, pivot=c, role="debris")
        self.debris.append(name)
        return ob

    def socket(self, name, pos):
        e = bpy.data.objects.new(f"S_{name}", None)
        e.empty_display_type = "SPHERE"
        e.empty_display_size = 0.15
        e.location = Vector(pos)
        self.sock_coll.objects.link(e)
        self.sockets[name] = r4(pos)

    # ---- collision proxies (QC only, never exported) -------------------------------------------------------------
    def build_collision_proxies(self):
        sets = [dict(name=st["name"], collision=st["collision"]) for st in self.states]
        if self.static_collision:
            sets.append(dict(name="Static", collision=self.static_collision))
        for st in sets:
            if not st["collision"]:
                continue
            bm = bmesh.new()
            for b in st["collision"]:
                R = rot_xyz(*b.get("rotation", (0, 0, 0)))
                tmp = Geo({"c": 0})
                tmp.cbox(b["center"], b["size"], "c", rot=R)
                vmap = {v: bm.verts.new(v.co) for v in tmp.bm.verts}
                for f in tmp.bm.faces:
                    bm.faces.new([vmap[v] for v in f.verts])
                tmp.bm.free()
            me = bpy.data.meshes.new(f"Col_{st['name']}")
            bm.to_mesh(me)
            bm.free()
            ob = bpy.data.objects.new(f"Col_{st['name']}", me)
            ob.display_type = "WIRE"
            ob.hide_render = True
            self.col_coll.objects.link(ob)

    # ---- rig.json --------------------------------------------------------------------------------------------------
    def rig(self):
        bpy.context.view_layer.update()  # refresh matrix_world of freshly placed objects
        parts = {}
        all_lo = Vector((1e9, 1e9, 1e9))
        all_hi = Vector((-1e9, -1e9, -1e9))
        for name, ob in self.objects.items():
            lo, hi = world_bounds(ob)
            all_lo = Vector(map(min, all_lo, lo))
            all_hi = Vector(map(max, all_hi, hi))
            meta = dict(self.part_meta[name])
            show = [s["index"] for s in self.states if name in s["parts"]]
            if self.part_meta[name].get("role") == "static":
                show = []  # never changes state: always visible (Phase B convention)
            parts[name] = dict(pivot=r4(ob.location), bboxMin=r4(lo), bboxMax=r4(hi), tris=tri_count(ob),
                               material=ob.data.materials[0].name, showIn=show, **meta)
        debris = []
        for name in self.debris:
            ob = self.objects[name]
            lo, hi = world_bounds(ob)
            size = hi - lo
            debris.append(dict(name=name, offset=r4(ob.location), size=r4(size), tris=tri_count(ob),
                               mass=round(float(size.x * size.y * size.z) * 0.6, 3)))
        state_tris = {}
        for s in self.states:
            state_tris[s["name"]] = sum(parts[p]["tris"] for p in s["parts"] if p in parts)
        rig = {
            "id": self.id,
            "displayName": self.display,
            "category": "destruction",
            "kind": self.kind,
            "contract": 1,
            "origin": self.origin_note,
            "materialCategory": self.matcat,
            "trisTotal": sum(p["tris"] for p in parts.values()),
            "trisPerState": state_tris,
            "bboxMin": r4(all_lo),
            "bboxMax": r4(all_hi),
            "parts": parts,
            "sockets": self.sockets,
            "states": self.states,
            "debris": debris,
            "staticCollision": self.static_collision,
            "maxDurability": sum(s["durability"] for s in self.states),
            "fullDestructionAllowed": True,
            "resetState": self.states[0]["name"] if self.states else None,
            "seed": self.seed,
            "sourceHash": source_hash(),
            "axes": "Blender (x,y,z) -> Roblox (-x, z, y) relative to the model (contract section 2)",
        }
        rig.update(self.extra)
        for name, s in state_tris.items():
            if s > TRI_BUDGET:
                raise RuntimeError(f"{self.id}: state {name} has {s} tris (budget {TRI_BUDGET})")
        return rig

    # ---- export + verify -------------------------------------------------------------------------------------------
    def export(self):
        self.build_collision_proxies()
        self.rig_data = self.rig()
        (self.out / f"{self.id}.rig.json").write_text(json.dumps(self.rig_data, indent=1), encoding="utf-8")
        glb = self.out / f"{self.id}.glb"
        bpy.context.view_layer.update()
        for o in bpy.context.scene.objects:
            if o is not None:
                o.select_set(False)
        meshes = list(self.objects.values())
        for o in meshes:
            o.select_set(True)
        bpy.context.view_layer.objects.active = meshes[0]
        res = bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", use_selection=True, export_yup=True,
                                        export_apply=True, export_materials="EXPORT", export_cameras=False,
                                        export_lights=False, export_extras=False, export_animations=False,
                                        export_image_format="AUTO")
        if "FINISHED" not in res:
            raise RuntimeError(f"glTF export failed: {glb}")
        for o in meshes:
            o.select_set(False)
        log(f"exported {glb.name} ({glb.stat().st_size // 1024} KB), {len(meshes)} objects")
        bpy.ops.wm.save_as_mainfile(filepath=str(self.out / f"{self.id}.blend"), compress=True, copy=True)
        return glb

    def verify(self, glb):
        """Re-import the GLB into a separate scene: names, triangle counts, origins, bounds, textures."""
        expect = self.rig_data["parts"]
        before = set(bpy.data.objects)
        main_scene = bpy.context.window.scene if bpy.context.window else bpy.context.scene
        tmp = bpy.data.scenes.new("Verify")
        if bpy.context.window:
            bpy.context.window.scene = tmp
        # object names are global: park the originals so the imported copies keep their exact names
        for name, ob in self.objects.items():
            ob.name = f"__src_{name}"
        bpy.ops.import_scene.gltf(filepath=str(glb))
        obs = {o.name: o for o in tmp.objects if o.type == "MESH"}
        errors = []
        if set(obs) != set(expect):
            errors.append(f"part names {sorted(obs)} != {sorted(expect)}")
        for n, e in expect.items():
            o = obs.get(n)
            if o is None:
                continue
            o.data.calc_loop_triangles()
            t = len(o.data.loop_triangles)
            if t != e["tris"]:
                errors.append(f"{n}: {t} tris != {e['tris']}")
            loc = o.matrix_world.translation
            if (loc - Vector(e["pivot"])).length > 1e-3:
                errors.append(f"{n}: origin {r4(loc)} != {e['pivot']}")
            lo, hi = world_bounds(o)
            if max(abs(a - b) for a, b in zip(list(lo) + list(hi), e["bboxMin"] + e["bboxMax"])) > 2e-3:
                errors.append(f"{n}: bbox {r4(lo)}..{r4(hi)} != {e['bboxMin']}..{e['bboxMax']}")
            mats = [m for m in o.data.materials if m]
            if len(mats) != 1:
                errors.append(f"{n}: {len(mats)} materials (want 1)")
            elif e.get("textured", True):
                imgs = [nd for nd in mats[0].node_tree.nodes if nd.type == "TEX_IMAGE" and nd.image]
                if not imgs:
                    errors.append(f"{n}: material {mats[0].name} lost its textures")
        # clean up the verify scene and everything it imported
        for o in list(tmp.objects):
            bpy.data.objects.remove(o, do_unlink=True)
        if bpy.context.window:
            bpy.context.window.scene = main_scene
        bpy.data.scenes.remove(tmp)
        for o in set(bpy.data.objects) - before:
            if o.name in bpy.data.objects:
                bpy.data.objects.remove(o, do_unlink=True)
        for name, ob in self.objects.items():
            ob.name = name
        if errors:
            raise RuntimeError(f"{self.id} GLB verify failed:\n  " + "\n  ".join(errors))
        log(f"verified {glb.name}: {len(expect)} parts, names/tris/origins/bounds/textures OK")


def tri_count(ob):
    me = ob.data
    me.calc_loop_triangles()
    return len(me.loop_triangles)


def world_bounds(ob):
    M = ob.matrix_world
    pts = [M @ v.co for v in ob.data.vertices]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def box(center, size, rotation=(0, 0, 0), attach="Root", collide=True, query=True, material=None):
    """Collision box record for rig.json (Blender asset space)."""
    b = dict(center=r4(center), size=r4(size), rotation=r4(rotation), attach=attach)
    if not collide:
        b["collide"] = False
    if not query:
        b["query"] = False
    if material:
        b["material"] = material
    return b


# ======================================================================================================================
# Rendering (Cycles CPU, 960 x 540, 32 samples)
# ======================================================================================================================
class Stage:
    """Builds a temporary render scene from linked copies of a module's objects."""

    def __init__(self, mod, samples=32, res=(960, 540), threads=4):
        self.mod = mod
        self.scene = bpy.data.scenes.new(f"{mod.id}_QC")
        sc = self.scene
        sc.render.engine = "CYCLES"
        sc.cycles.device = "CPU"
        sc.cycles.samples = samples
        sc.cycles.use_denoising = os.environ.get("BL_DENOISE", "1") == "1"  # BL_DENOISE=0 when RAM is short
        try:
            sc.cycles.denoiser = "OPENIMAGEDENOISE"
        except Exception:
            pass
        sc.cycles.use_adaptive_sampling = True
        sc.render.threads_mode = "FIXED"
        sc.render.threads = threads
        sc.render.resolution_x, sc.render.resolution_y = res
        sc.render.resolution_percentage = 100
        sc.view_settings.view_transform = "AgX"
        try:
            sc.view_settings.look = "AgX - Medium High Contrast"
        except Exception:
            pass
        sc.render.image_settings.file_format = "PNG"
        self.coll = sc.collection
        self.temp = []
        self._col_mat = None

    def world(self, color="#B9BEC6", strength=0.45):
        w = bpy.data.worlds.new(f"{self.mod.id}_World")
        w.use_nodes = True
        bg = w.node_tree.nodes.get("Background")
        bg.inputs["Color"].default_value = (*srgb_to_lin(hexc(color)), 1)
        bg.inputs["Strength"].default_value = strength
        self.scene.world = w

    def light(self, name, loc, energy, size, color="#FFFFFF", target=(0, 0, 0)):
        ld = bpy.data.lights.new(name, "AREA")
        ld.energy = energy
        ld.size = size
        ld.color = tuple(srgb_to_lin(hexc(color)))
        ob = bpy.data.objects.new(name, ld)
        ob.location = Vector(loc)
        ob.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        self.coll.objects.link(ob)

    def floor(self, z=0.0, size=200, color="#8C8B87"):
        me = bpy.data.meshes.new("QC_Floor")
        s = size
        me.from_pydata([(-s, -s, z), (s, -s, z), (s, s, z), (-s, s, z)], [], [(0, 1, 2, 3)])
        m = bpy.data.materials.new("QC_FloorMat")
        m.use_nodes = True
        pb = m.node_tree.nodes["Principled BSDF"]
        pb.inputs["Base Color"].default_value = (*srgb_to_lin(hexc(color)), 1)
        pb.inputs["Roughness"].default_value = 0.7
        me.materials.append(m)
        ob = bpy.data.objects.new("QC_Floor", me)
        self.coll.objects.link(ob)
        return ob

    def place(self, name, offset=(0, 0, 0), rot=None, about=None):
        """Linked copy of a module object, moved by `offset` (and rotated by rot about `about`)."""
        src = self.mod.objects[name]
        ob = src.copy()
        ob.name = f"QC_{name}_{len(self.temp)}"
        M = Matrix.Translation(Vector(offset))
        if rot is not None:
            pivot = Vector(about if about is not None else src.location)
            M = M @ Matrix.Translation(pivot) @ rot.to_4x4() @ Matrix.Translation(-pivot)
        ob.matrix_world = M @ src.matrix_world
        self.coll.objects.link(ob)
        self.temp.append(ob)
        return ob

    def collision(self, boxes, offset=(0, 0, 0), color="#FF7A1A", leaf_rot=None, leaf_pivot=None):
        if self._col_mat is None:
            m = bpy.data.materials.new("QC_Collision")
            m.use_nodes = True
            nt = m.node_tree
            pb = nt.nodes["Principled BSDF"]
            pb.inputs["Base Color"].default_value = (*srgb_to_lin(hexc(color)), 1)
            pb.inputs["Alpha"].default_value = 0.38
            pb.inputs["Emission Color"].default_value = (*srgb_to_lin(hexc(color)), 1)
            pb.inputs["Emission Strength"].default_value = 0.6
            try:
                m.surface_render_method = "BLENDED"
            except Exception:
                pass
            self._col_mat = m
        for b in boxes:
            g = Geo({"c": 0})
            g.cbox(b["center"], b["size"], "c", rot=rot_xyz(*b.get("rotation", (0, 0, 0))))
            me = bpy.data.meshes.new("QC_Col")
            g.bm.to_mesh(me)
            g.bm.free()
            me.materials.append(self._col_mat)
            ob = bpy.data.objects.new("QC_Col", me)
            M = Matrix.Translation(Vector(offset))
            if leaf_rot is not None and b.get("attach", "Root") != "Root":  # any hinged part (Leaf, Door, Lid...)
                pv = Vector(leaf_pivot)
                M = M @ Matrix.Translation(pv) @ leaf_rot.to_4x4() @ Matrix.Translation(-pv)
            ob.matrix_world = M
            self.coll.objects.link(ob)

    def label_cam(self, name, loc, target, lens=50, ortho=None):
        cd = bpy.data.cameras.new(name)
        cd.clip_start = 0.05
        cd.clip_end = 1000
        if ortho:
            cd.type = "ORTHO"
            cd.ortho_scale = ortho
        else:
            cd.lens = lens
        ob = bpy.data.objects.new(name, cd)
        self.coll.objects.link(ob)
        d = (Vector(target) - Vector(loc)).normalized()
        up = Vector((0, 0, 1)) if abs(d.z) < 0.99 else Vector((0, 1, 0))
        right = d.cross(up).normalized()
        upc = right.cross(d).normalized()
        m = Matrix((right, upc, -d)).transposed().to_4x4()
        m.translation = Vector(loc)
        ob.matrix_world = m
        return ob

    def render(self, cam, fname):
        self.scene.camera = cam
        path = self.mod.out / "renders" / fname
        self.scene.render.filepath = str(path)
        win = bpy.context.window
        if win:
            prev = win.scene
            win.scene = self.scene
        bpy.ops.render.render(write_still=True, scene=self.scene.name)
        if win:
            win.scene = prev
        log(f"render {self.mod.id}/renders/{fname}")
        return path

    def clear(self):
        """Remove everything placed for a shot except lights/world/floor (keeps cameras out too)."""
        for ob in list(self.coll.objects):
            if ob.name.startswith(("QC_", "Cam_")) and ob.name != "QC_Floor":
                bpy.data.objects.remove(ob, do_unlink=True)
        self.temp = []

    def dispose(self):
        for ob in list(self.coll.objects):
            bpy.data.objects.remove(ob, do_unlink=True)
        bpy.data.scenes.remove(self.scene)


def default_studio(stage, extent, center=(0, 0, 0), warm="#FFF1E0", cool="#DCE6FF"):
    """Soft key / fill / rim around a subject of size `extent` (studs)."""
    c = Vector(center)
    e = extent
    stage.world()
    stage.light("Key", c + Vector((0.9 * e, -1.4 * e, 1.2 * e)), 70 * e * e, 0.8 * e, warm, c)
    stage.light("Fill", c + Vector((-1.4 * e, -0.9 * e, 0.6 * e)), 28 * e * e, 1.0 * e, cool, c)
    stage.light("Rim", c + Vector((-0.4 * e, 1.6 * e, 1.0 * e)), 55 * e * e, 0.6 * e, "#FFFFFF", c)


# ======================================================================================================================
# Tracker
# ======================================================================================================================
def write_tracker(mod, rows, budget_note):
    """rows: {step: (ticked, notes)} for steps 1..9. Steps 10..12 are always left for the main session."""
    steps = [
        "Reference analysed (proportions, parts, palette and markings written down)",
        "Blockout (primitive proxy, correct length against R15)",
        "Geometry (refined silhouette, separated exterior panels)",
        "Surface details (bevels, grooves, vents, markings)",
        "UV mapping (no overlaps except mirrored trims, even texel density)",
        "Materials (PBR maps, palette, skins)",
        "Optimisation (under the triangle budget, parts merged, no hidden faces)",
        "Animation preparation (pivots, sockets, both rig-check renders)",
        "Blender render (hero shot, orthographics, compared with the sheet)",
        "Roblox import (MeshParts, rig built, scale checked in game)",
        "Shop / loadout integration",
        "Gameplay testing (held, fired or swung, reloaded, seen from a second client)",
    ]
    lines = [
        f"# {mod.display} (`{mod.id}`): asset tracker",
        "",
        f"Reference: `docs/blackline/reference/{mod.ref}` · Lane: destruction · Budget: {budget_note}",
        "",
        "Generated by `blackline/blender/destruction/build_destruction.py` (re-running the build rewrites this file;",
        "steps 10-12 belong to the main session, so record them in `TRACKER_MAIN.md` next to this file if you",
        "prefer not to have them overwritten).",
        "",
        "| # | Step | Owner | Status | Notes / evidence |",
        "|---|---|---|---|---|",
    ]
    for i, s in enumerate(steps, 1):
        owner = "lane" if i <= 9 else "main"
        ticked, notes = rows.get(i, (False, ""))
        if i == 11:
            notes = notes or "n/a for environment modules (no shop item); placement in maps instead"
        lines.append(f"| {i} | {s} | {owner} | {'☑' if ticked else '☐'} | {notes} |")
    lines += [
        "",
        "Reset for the next asset: when all 12 are ticked, note the time spent and anything worth reusing, then start",
        "the next tracker.",
        "",
    ]
    (mod.out / "TRACKER.md").write_text("\n".join(lines), encoding="utf-8")
