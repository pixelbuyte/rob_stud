"""BLACKLINE gear lane: shared library for melee items and gadgets (Blender 5.2, headless).

Implements docs/blackline/ASSET_CONTRACT.md:
  * 1 unit = 1 stud, Z up, front along -Y, right side -X, origin (0,0,0) = Grip socket.
  * Every moving part is its own object with its origin on its hinge; static geometry is joined into Body.
  * One shared, auto-packed UV atlas per asset (Body + moving parts) so a skin PNG re-colours everything.
  * Textures are painted with numpy straight into the UV charts from decals placed in ASSET space
    (so a "///" placed at y=-0.5 on the +X side lands exactly there on the model).
  * PBR: base colour (sRGB), packed metal/rough (G = roughness, B = metallic), tangent-space normal.
  * Bevel modifiers are applied by the GLB exporter (export_apply=True).
  * Sockets are empties S_<Name>; they go to <id>.rig.json, never into the GLB.
  * Export -> re-import into an empty scene -> verify names / tris / origin / textures, raise on failure.
  * QC renders with Cycles on the CPU (contract section 8).
"""
import json
import math
import os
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
from gemkit import render as gkr  # noqa: E402
from gemkit import texgen as tg  # noqa: E402

REF_DIR = REPO / "docs" / "blackline" / "reference"
TRACKER_TEMPLATE = REPO / "docs" / "blackline" / "trackers" / "TEMPLATE.md"
BLENDER_TO_ROBLOX_NOTE = "Blender (x,y,z) -> Roblox (-x, z, y) relative to the model (contract section 2)"


def log(msg):
    print(f"[gear] {msg}", flush=True)


def srgb_to_lin(c):
    c = np.asarray(c, np.float64)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def hexc(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], np.float32)


# ======================================================================================================================
# Geometry
# ======================================================================================================================
class Sheet:
    """A flat 2D mesh (faces may carry region names) that solidify() turns into a solid of varying thickness."""

    def __init__(self):
        self.pts = []
        self.faces = []
        self.freg = []

    def v(self, p):
        for i, q in enumerate(self.pts):
            if abs(q[0] - p[0]) < 1e-7 and abs(q[1] - p[1]) < 1e-7:
                return i
        self.pts.append((float(p[0]), float(p[1])))
        return len(self.pts) - 1

    def poly(self, pts, region):
        idx = [self.v(p) for p in pts]
        # drop consecutive duplicates
        clean = [i for k, i in enumerate(idx) if i != idx[k - 1]]
        if len(clean) >= 3:
            self.faces.append(clean)
            self.freg.append(region)

    def strip(self, a, b, region, closed=False):
        n = len(a)
        rng_ = range(n if closed else n - 1)
        for i in rng_:
            j = (i + 1) % n
            self.poly([a[i], a[j], b[j], b[i]], region)

    def ring(self, outer, inner, region):
        self.strip(outer, inner, region, closed=True)


def circle_pts(cx, cy, r, n, start=0.0, rx=None):
    rx = r if rx is None else rx
    return [(cx + math.cos(start + 2 * math.pi * k / n) * rx, cy + math.sin(start + 2 * math.pi * k / n) * r)
            for k in range(n)]


class Part:
    """bmesh accumulator for one exported object. Faces carry an int 'region' (index into self.regions)."""

    def __init__(self, name, pivot=(0, 0, 0), smooth_angle=34.0, bevel=0.0, bevel_segments=1, glow=False):
        self.name = name
        self.pivot = Vector(pivot)
        self.bm = bmesh.new()
        self.lay = self.bm.faces.layers.int.new("region")
        self.flag = self.bm.faces.layers.int.new("nobev")
        self.bevel_on = True
        self.regions = []
        self.smooth_angle = smooth_angle
        self.bevel = bevel
        self.bevel_segments = bevel_segments
        self.glow = glow

    def rid(self, region):
        if region not in self.regions:
            self.regions.append(region)
        return self.regions.index(region)

    def merge(self, src, region, matrix=None, smooth=False):
        rid = self.rid(region) if isinstance(region, str) else None
        vmap = {}
        for v in src.verts:
            vmap[v] = self.bm.verts.new(matrix @ v.co if matrix is not None else v.co)
        src_lay = src.faces.layers.int.get("sreg")
        for f in src.faces:
            try:
                nf = self.bm.faces.new([vmap[v] for v in f.verts])
            except ValueError:
                continue
            if rid is None:  # per-face region names from a dict
                nf[self.lay] = self.rid(region[f[src_lay]])
            else:
                nf[self.lay] = rid
            nf[self.flag] = 0 if self.bevel_on else 1
            nf.smooth = smooth
        src.free()

    # -- primitives -----------------------------------------------------------------------------------------------
    def box(self, mn, mx, region, matrix=None):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        for v in bm.verts:
            v.co = Vector([mn[i] + (v.co[i] + 0.5) * (mx[i] - mn[i]) for i in range(3)])
        self.merge(bm, region, matrix)

    def cbox(self, c, size, region, matrix=None):
        self.box([c[i] - size[i] / 2 for i in range(3)], [c[i] + size[i] / 2 for i in range(3)], region, matrix)

    def cyl(self, p0, p1, r, region, segs=16, r1=None, cap=True, smooth=True, matrix=None):
        p0, p1 = Vector(p0), Vector(p1)
        axis = p1 - p0
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=segs, radius1=r,
                              radius2=(r if r1 is None else r1), depth=axis.length)
        rot = Vector((0, 0, 1)).rotation_difference(axis.normalized()).to_matrix().to_4x4()
        m = Matrix.Translation((p0 + p1) / 2) @ rot
        if matrix is not None:
            m = matrix @ m
        bm.normal_update()
        for f in bm.faces:
            f.smooth = smooth and abs(f.normal.dot(Vector((0, 0, 1)))) < 0.9
        self.merge_keep_smooth(bm, region, m)

    def merge_keep_smooth(self, src, region, matrix):
        rid = self.rid(region)
        vmap = {v: self.bm.verts.new(matrix @ v.co) for v in src.verts}
        for f in src.faces:
            try:
                nf = self.bm.faces.new([vmap[v] for v in f.verts])
            except ValueError:
                continue
            nf[self.lay] = rid
            nf[self.flag] = 0 if self.bevel_on else 1
            nf.smooth = f.smooth
        src.free()

    def sphere(self, c, r, region, segs=16, rings=8, scale=(1, 1, 1), cut_below=None, matrix=None):
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=r)
        if cut_below is not None:
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-5,
                                   plane_co=(0, 0, cut_below), plane_no=(0, 0, 1), clear_inner=True)
            edges = [e for e in bm.edges if e.is_boundary]
            if edges:
                bmesh.ops.holes_fill(bm, edges=edges, sides=0)
        for f in bm.faces:
            f.smooth = True
        m = Matrix.Translation(c) @ Matrix.Diagonal((*scale, 1))
        if matrix is not None:
            m = matrix @ m
        self.merge_keep_smooth(bm, region, m)

    def solid(self, sheet, plane, half, center=0.0, side_region=None, matrix=None):
        """Extrude a Sheet symmetrically about `center` along the plane normal.
        plane: 'YZ' (sheet u=y, v=z, thickness along X), 'XY' (thickness along Z), 'XZ' (thickness along Y).
        half: float or callable(u, v) -> half thickness (>= 0.002)."""
        hf = half if callable(half) else (lambda u, v, h=half: h)

        def co(u, v, w):
            if plane == "YZ":
                return Vector((w, u, v))
            if plane == "XY":
                return Vector((u, v, w))
            return Vector((u, w, v))  # XZ

        bm = bmesh.new()
        sreg = bm.faces.layers.int.new("sreg")
        names = sorted(set(sheet.freg) | ({side_region} if side_region else set()))
        idx = {n: i for i, n in enumerate(names)}
        fr = [bm.verts.new(co(u, v, center + max(hf(u, v), 0.002))) for (u, v) in sheet.pts]
        bk = [bm.verts.new(co(u, v, center - max(hf(u, v), 0.002))) for (u, v) in sheet.pts]
        edge_use = {}
        for fi, f in enumerate(sheet.faces):
            a = bm.faces.new([fr[i] for i in f])
            a[sreg] = idx[sheet.freg[fi]]
            b = bm.faces.new([bk[i] for i in reversed(f)])
            b[sreg] = idx[sheet.freg[fi]]
            for k in range(len(f)):
                e = (f[k], f[(k + 1) % len(f)])
                key = tuple(sorted(e))
                edge_use.setdefault(key, []).append((e, sheet.freg[fi]))
        for key, uses in edge_use.items():
            if len(uses) != 1:
                continue
            (i, j), reg = uses[0]
            q = bm.faces.new([fr[j], fr[i], bk[i], bk[j]])
            q[sreg] = idx[side_region or reg]
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        self.merge(bm, {i: n for n, i in idx.items()}, matrix)

    def ring_solid(self, c, r_out, r_in, half, region, segs=24, plane="XY", matrix=None, side_region=None):
        sh = Sheet()
        cu, cv = (c[0], c[1]) if plane == "XY" else ((c[1], c[2]) if plane == "YZ" else (c[0], c[2]))
        w = c[2] if plane == "XY" else (c[0] if plane == "YZ" else c[1])
        sh.ring(circle_pts(cu, cv, r_out, segs), circle_pts(cu, cv, r_in, segs), region)
        self.solid(sh, plane, half, center=w, side_region=side_region, matrix=matrix)

    def hull(self, pts, region, matrix=None):
        """Convex hull of 3D points: faceted armour shells."""
        bm = bmesh.new()
        vs = [bm.verts.new(p) for p in pts]
        res = bmesh.ops.convex_hull(bm, input=vs)
        bmesh.ops.delete(bm, geom=[g for g in res.get("geom_interior", []) + res.get("geom_unused", [])
                                   if isinstance(g, bmesh.types.BMVert)], context="VERTS")
        bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(1.0), verts=bm.verts[:], edges=bm.edges[:])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        self.merge(bm, region, matrix)

    def beam(self, p0, p1, w, h, region, up=(0, 0, 1)):
        """Rectangular bar from p0 to p1 (w across, h along `up`)."""
        p0, p1 = Vector(p0), Vector(p1)
        d = (p1 - p0).normalized()
        u = Vector(up)
        if abs(d.dot(u)) > 0.95:
            u = Vector((1, 0, 0))
        side = d.cross(u).normalized() * (w / 2)
        upv = side.cross(d).normalized() * (h / 2)
        pts = [p + s * side + t * upv for p in (p0, p1) for s in (-1, 1) for t in (-1, 1)]
        self.hull(pts, region)

    def shift(self, off):
        off = Vector(off)
        for v in self.bm.verts:
            v.co += off
        self.pivot = self.pivot + off

    def poly_solid(self, pts, plane, half, region, center=0.0, matrix=None, side_region=None):
        sh = Sheet()
        sh.poly(pts, region)
        self.solid(sh, plane, half, center=center, side_region=side_region, matrix=matrix)

    # -- emit -----------------------------------------------------------------------------------------------------
    def to_object(self, coll):
        bm = self.bm
        bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-6)
        # geometry is authored in asset space; move it so the object origin is the pivot
        for v in bm.verts:
            v.co -= self.pivot
        bm.normal_update()
        if self.bevel > 0:  # bevel only hard edges of primitives that opted in (bevel_on)
            ew = bm.edges.layers.float.get("bevel_weight_edge") or bm.edges.layers.float.new("bevel_weight_edge")
            for e in bm.edges:
                lf = e.link_faces
                if len(lf) == 2 and lf[0][self.flag] == 0 and lf[1][self.flag] == 0:
                    try:
                        if e.calc_face_angle() > math.radians(40):
                            e[ew] = 1.0
                    except ValueError:
                        pass
        me = bpy.data.meshes.new(self.name)
        bm.to_mesh(me)
        ob = bpy.data.objects.new(self.name, me)
        ob.location = self.pivot
        coll.objects.link(ob)
        try:
            me.set_sharp_from_angle(angle=math.radians(self.smooth_angle))
        except Exception:
            pass
        if self.bevel > 0:
            mod = ob.modifiers.new("Bevel", "BEVEL")
            mod.width = self.bevel
            mod.segments = self.bevel_segments
            mod.limit_method = "WEIGHT"
            mod.miter_outer = "MITER_ARC"
            mod.use_clamp_overlap = True
        return ob


# ======================================================================================================================
# UV atlas + texture painting
# ======================================================================================================================
def proj(axis, sign, co):
    """Projection used for both UVs and decal painting (non-mirrored as seen from outside)."""
    x, y, z = co
    if axis == 0:
        return (y if sign > 0 else -y, z)
    if axis == 1:
        return (-x if sign > 0 else x, z)
    return (x, y if sign > 0 else -y)


class Chart:
    __slots__ = ("part", "region", "axis", "sign", "faces", "pmin", "pmax", "rect", "scale")


def atlas_uv(parts, size=1024, pad=6, margin=6):
    """Box-project every face of every part (in ASSET space), split into connected charts per (region, axis, sign),
    shelf-pack them into one atlas at a common texel density. Returns the chart list (used by the painter)."""
    charts = []
    for part in parts:
        bm = part.bm
        bm.normal_update()
        uvl = bm.loops.layers.uv.verify()
        groups = {}
        for f in bm.faces:
            n = f.normal
            a = max(range(3), key=lambda i: abs(n[i]))
            s = 1 if n[a] >= 0 else -1
            groups.setdefault((f[part.lay], a, s), []).append(f)
        for (rid, a, s), faces in groups.items():
            fset = set(faces)
            seen = set()
            for f0 in faces:
                if f0 in seen:
                    continue
                comp, stack = [], [f0]
                seen.add(f0)
                while stack:
                    f = stack.pop()
                    comp.append(f)
                    for e in f.edges:
                        for g in e.link_faces:
                            if g in fset and g not in seen:
                                seen.add(g)
                                stack.append(g)
                ps = [proj(a, s, l.vert.co) for f in comp for l in f.loops]
                c = Chart()
                c.part, c.region, c.axis, c.sign, c.faces = part, part.regions[rid], a, s, comp
                c.pmin = (min(p[0] for p in ps), min(p[1] for p in ps))
                c.pmax = (max(p[0] for p in ps), max(p[1] for p in ps))
                charts.append(c)

    def pack(scale):
        order = sorted(charts, key=lambda c: -(c.pmax[1] - c.pmin[1]))
        x = y = margin
        row_h = 0
        rects = {}
        for c in order:
            w = max(2, int(math.ceil((c.pmax[0] - c.pmin[0]) * scale)) + 1)
            h = max(2, int(math.ceil((c.pmax[1] - c.pmin[1]) * scale)) + 1)
            if x + w + margin > size:
                x = margin
                y += row_h + pad
                row_h = 0
            if x + w + margin > size or y + h + margin > size:
                return None
            rects[id(c)] = (x, y, w, h)
            x += w + pad
            row_h = max(row_h, h)
        return rects

    lo, hi = 1.0, 20000.0
    best = None
    for _ in range(40):
        mid = (lo + hi) / 2
        r = pack(mid)
        if r:
            lo, best = mid, (mid, r)
        else:
            hi = mid
    scale, rects = best
    for c in charts:
        c.rect = rects[id(c)]
        c.scale = scale
        uvl = c.part.bm.loops.layers.uv.verify()
        for f in c.faces:
            for l in f.loops:
                u, v = proj(c.axis, c.sign, l.vert.co)
                px = c.rect[0] + (u - c.pmin[0]) * scale + 0.5
                py = c.rect[1] + (v - c.pmin[1]) * scale + 0.5
                l[uvl].uv = (px / size, py / size)
    log(f"atlas: {len(charts)} charts, {scale:.0f} px/stud")
    return charts


def _poly_mask(h, w, poly):
    """Even-odd fill of a pixel-space polygon over an (h, w) grid (pixel centres)."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    xx += 0.5
    yy += 0.5
    inside = np.zeros((h, w), bool)
    n = len(poly)
    for i in range(n):
        x1, y1 = poly[i]
        x2, y2 = poly[(i + 1) % n]
        if y1 == y2:
            continue
        cond = ((y1 > yy) != (y2 > yy))
        xint = (x2 - x1) * (yy - y1) / (y2 - y1) + x1
        inside ^= cond & (xx < xint)
    return inside


def stroke_poly(p0, p1, width):
    (x0, y0), (x1, y1) = p0, p1
    dx, dy = x1 - x0, y1 - y0
    L = math.hypot(dx, dy) or 1e-9
    nx, ny = -dy / L * width / 2, dx / L * width / 2
    return [(x0 + nx, y0 + ny), (x1 + nx, y1 + ny), (x1 - nx, y1 - ny), (x0 - nx, y0 - ny)]


class Decal:
    """A flat mark in asset space. pts: list of 3D points (or 2D in the plane of `axis`, given as plane coords).
    sides: list of (axis, sign) charts it may land on. paint: palette key for colour, plus optional overrides."""

    def __init__(self, pts3, sides, color, rough=None, metal=None, height=0.0, regions=None, glow=False):
        self.pts3 = pts3
        self.sides = sides
        self.color = color
        self.rough = rough
        self.metal = metal
        self.height = height
        self.regions = regions
        self.glow = glow


def paint_atlas(charts, size, region_mats, decals, palette, seed=1, wear=0.35):
    """Return albedo (H,W,3 sRGB 0..1), rough, metal, height arrays (top row = v=1)."""
    H = W = size
    alb = np.zeros((H, W, 3), np.float32)
    rough = np.full((H, W), 0.6, np.float32)
    metal = np.zeros((H, W), np.float32)
    height = np.zeros((H, W), np.float32)
    n_lo = tg.u01(tg.fbm(size, seed, beta=2.2, fmin=2, fmax=40))
    n_hi = tg.u01(tg.fbm(size, seed + 7, beta=1.0, fmin=60, fmax=400))
    for c in charts:
        x, y, w, h = c.rect
        rm = region_mats[c.region]
        col = palette[rm["color"]] if isinstance(rm["color"], str) else np.asarray(rm["color"], np.float32)
        x0, y0, x1, y1 = max(0, x - 3), max(0, y - 3), min(W, x + w + 3), min(H, y + h + 3)
        alb[y0:y1, x0:x1] = col
        rough[y0:y1, x0:x1] = rm.get("rough", 0.6)
        metal[y0:y1, x0:x1] = rm.get("metal", 0.0)
    # decals
    for d in decals:
        for c in charts:
            if (c.axis, c.sign) not in d.sides:
                continue
            if d.regions and c.region not in d.regions:
                continue
            x, y, w, h = c.rect
            pp = []
            for p in d.pts3:
                u, v = proj(c.axis, c.sign, p)
                pp.append(((u - c.pmin[0]) * c.scale + 0.5, (v - c.pmin[1]) * c.scale + 0.5))
            xs = [q[0] for q in pp]
            ys = [q[1] for q in pp]
            if max(xs) < 0 or min(xs) > w or max(ys) < 0 or min(ys) > h:
                continue
            m = _poly_mask(h, w, pp)
            if not m.any():
                continue
            sl = (slice(y, y + h), slice(x, x + w))
            col = palette[d.color] if isinstance(d.color, str) else np.asarray(d.color, np.float32)
            alb[sl][m] = col
            if d.rough is not None:
                rough[sl][m] = d.rough
            if d.metal is not None:
                metal[sl][m] = d.metal
            height[sl][m] += d.height
    # variation + edge-ish wear from noise
    shade = 0.92 + 0.10 * n_lo[..., None] + 0.04 * (n_hi[..., None] - 0.5)
    alb = np.clip(alb * shade, 0, 1)
    rough = np.clip(rough + (n_hi - 0.5) * 0.12 + (n_lo - 0.5) * 0.08, 0.05, 1.0)
    scratches = tg.u01(tg.fbm(size, seed + 13, beta=0.8, fmin=80, fmax=500, aniso=(1.0, 12.0)))
    sm = (scratches > 0.86) & (metal > 0.5)
    alb[sm] = np.clip(alb[sm] * (1 + wear * 0.6), 0, 1)
    rough[sm] *= 0.7
    return alb, rough, metal, height


def normal_from_height(height, strength=2.0):
    h = tg.blur(height, 1) if hasattr(tg, "blur") else height
    gy, gx = np.gradient(h)
    nx, ny, nz = -gx * strength, -gy * strength, np.ones_like(h)
    L = np.sqrt(nx * nx + ny * ny + nz * nz)
    return np.dstack([nx / L * 0.5 + 0.5, ny / L * 0.5 + 0.5, nz / L * 0.5 + 0.5]).astype(np.float32)


def save_img(arr, path, non_color=False):
    """arr: (H,W,3) or (H,W) floats, row 0 = v=0 (bottom). Saves PNG via Blender."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    if arr.ndim == 2:
        arr = np.dstack([arr, arr, arr])
    h, w = arr.shape[:2]
    img = bpy.data.images.new(path.stem, w, h, alpha=False)
    if non_color:
        img.colorspace_settings.name = "Non-Color"
    rgba = np.dstack([np.clip(arr, 0, 1), np.ones((h, w), np.float32)]).astype(np.float32)
    img.pixels.foreach_set(rgba.ravel())
    img.filepath_raw = str(path)
    img.file_format = "PNG"
    img.save()
    img.filepath = str(path)
    return img


def make_material(name, base_img, mr_img=None, normal_img=None, emission=None, emission_strength=0.0,
                  rough=0.5, metal=0.0):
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
    if base_img is not None:
        t = nt.nodes.new("ShaderNodeTexImage")
        t.name = "BaseColor"
        t.image = base_img
        t.location = (-400, 200)
        nt.links.new(t.outputs["Color"], p.inputs["Base Color"])
    if mr_img is not None:
        t2 = nt.nodes.new("ShaderNodeTexImage")
        t2.image = mr_img
        t2.image.colorspace_settings.name = "Non-Color"
        t2.location = (-400, -100)
        sep = nt.nodes.new("ShaderNodeSeparateColor")
        sep.location = (-150, -100)
        nt.links.new(t2.outputs["Color"], sep.inputs["Color"])
        nt.links.new(sep.outputs["Green"], p.inputs["Roughness"])
        nt.links.new(sep.outputs["Blue"], p.inputs["Metallic"])
    else:
        p.inputs["Roughness"].default_value = rough
        p.inputs["Metallic"].default_value = metal
    if normal_img is not None:
        t3 = nt.nodes.new("ShaderNodeTexImage")
        t3.image = normal_img
        t3.image.colorspace_settings.name = "Non-Color"
        t3.location = (-400, -400)
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nm.location = (-150, -400)
        nt.links.new(t3.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], p.inputs["Normal"])
    if emission is not None:
        p.inputs["Emission Color"].default_value = (*srgb_to_lin(emission), 1.0)
        p.inputs["Emission Strength"].default_value = emission_strength
    return m


# ======================================================================================================================
# Asset pipeline
# ======================================================================================================================
def tri_count_eval(ob):
    dg = bpy.context.evaluated_depsgraph_get()
    me = ob.evaluated_get(dg).to_mesh()
    me.calc_loop_triangles()
    n = len(me.loop_triangles)
    ob.evaluated_get(dg).to_mesh_clear()
    return n


def eval_bbox(ob):
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg)
    me = ev.to_mesh()
    pts = [ob.matrix_world @ v.co for v in me.vertices]
    ev.to_mesh_clear()
    mn = [min(p[i] for p in pts) for i in range(3)]
    mx = [max(p[i] for p in pts) for i in range(3)]
    return mn, mx


def r4(v):
    return [round(float(x), 4) for x in v]


class Asset:
    """Holds one asset's parts, sockets, skins and does texturing, export, rig.json, verification and renders."""

    def __init__(self, spec):
        self.spec = spec
        self.id = spec["id"]
        self.out = REPO / "blackline" / "assets" / spec["category"] / self.id
        self.out.mkdir(parents=True, exist_ok=True)
        (self.out / "renders").mkdir(exist_ok=True)
        (self.out / "skins").mkdir(exist_ok=True)
        self.tex_dir = self.out / "textures"
        self.parts = {}
        self.objects = {}
        self.sockets = {}
        self.coll = gk.new_collection(f"ASSET_{self.id}")

    # ---- build --------------------------------------------------------------------------------------------------
    def build(self):
        self.parts, self.sockets = self.spec["build"]()
        atlas_parts = [p for p in self.parts.values() if not p.glow and not getattr(p, "own_texture", False)]
        size = self.spec.get("atlas", 1024)
        self.charts = atlas_uv(atlas_parts, size=size)
        self.atlas_size = size
        # own-texture parts (e.g. a screen) get their own small atlas
        self.own_charts = {}
        for p in self.parts.values():
            if getattr(p, "own_texture", False):
                self.own_charts[p.name] = atlas_uv([p], size=512)
        for p in self.parts.values():
            if p.glow:  # glow parts: trivial UVs
                uvl = p.bm.loops.layers.uv.verify()
                for f in p.bm.faces:
                    for l in f.loops:
                        l[uvl].uv = (0.5, 0.5)
        for name, p in self.parts.items():
            self.objects[name] = p.to_object(self.coll)
        for sname, co in self.sockets.items():
            e = bpy.data.objects.new(f"S_{sname}", None)
            e.empty_display_type = "ARROWS"
            e.empty_display_size = 0.15
            e.location = co
            self.coll.objects.link(e)

    def texture(self):
        spec = self.spec
        tiers = spec["skins"]  # ordered list of dicts: tier, palette, glow
        self.materials = {}
        base_imgs = {}
        for i, sk in enumerate(tiers):
            alb, rough, metal, height = paint_atlas(self.charts, self.atlas_size, spec["region_mats"],
                                                    spec["decals"], sk["palette"], seed=11)
            if i == 0:
                self.tex_dir.mkdir(exist_ok=True)
                mr = np.dstack([np.zeros_like(rough), rough, metal])
                self.mr_img = save_img(mr, self.tex_dir / f"{self.id}_mr.png", non_color=True)
                self.nrm_img = save_img(normal_from_height(height, spec.get("normal_strength", 3.0)),
                                        self.tex_dir / f"{self.id}_normal.png", non_color=True)
                self.base_img = save_img(alb, self.tex_dir / f"{self.id}_basecolor.png")
            base_imgs[sk["tier"]] = save_img(alb, self.out / "skins" / f"{self.id}_{sk['tier']}.png")
        self.skin_imgs = base_imgs
        main = make_material(f"M_{spec['mat_prefix']}_Main", self.base_img, self.mr_img, self.nrm_img)
        self.materials["main"] = main
        std = tiers[0]
        glow_mat = make_material(f"M_{spec['mat_prefix']}_Glow", None, emission=np.array(std["glow"]) / 255.0,
                                 emission_strength=spec.get("glow_strength", 0.6), rough=0.4)
        glow_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (
            *srgb_to_lin(np.array(std["glow"]) / 255.0), 1)
        self.materials["glow"] = glow_mat
        for name, ob in self.objects.items():
            p = self.parts[name]
            if p.glow:
                ob.data.materials.append(glow_mat)
            elif getattr(p, "own_texture", False):
                ob.data.materials.append(self.own_material(p))
            else:
                ob.data.materials.append(main)

    def own_material(self, p):
        charts = self.own_charts[p.name]
        alb, rough, metal, height = paint_atlas(charts, 512, self.spec["region_mats"], self.spec["decals"],
                                                self.spec["skins"][0]["palette"], seed=5)
        img = save_img(alb, self.tex_dir / f"{self.id}_{p.name.lower()}.png")
        # alternate states of the same part (e.g. a screen's cooldown icon): same UVs, different decals
        for state, decals in self.spec.get("own_variants", {}).get(p.name, {}).items():
            va, _, _, _ = paint_atlas(charts, 512, self.spec["region_mats"], decals,
                                      self.spec["skins"][0]["palette"], seed=5)
            save_img(va, self.tex_dir / f"{self.id}_{p.name.lower()}_{state}.png")
        m = make_material(f"M_{self.spec['mat_prefix']}_{p.name}", img, rough=0.35, metal=0.0,
                          emission=np.array(self.spec["skins"][0]["glow"]) / 255.0, emission_strength=0.0)
        nt = m.node_tree
        pb = nt.nodes["Principled BSDF"]
        nt.links.new(nt.nodes["BaseColor"].outputs["Color"], pb.inputs["Emission Color"])
        pb.inputs["Emission Strength"].default_value = 1.5
        return m

    # ---- reporting ----------------------------------------------------------------------------------------------
    def stats(self):
        parts = {}
        total = 0
        allmn, allmx = [1e9] * 3, [-1e9] * 3
        for name, ob in self.objects.items():
            t = tri_count_eval(ob)
            mn, mx = eval_bbox(ob)
            total += t
            allmn = [min(a, b) for a, b in zip(allmn, mn)]
            allmx = [max(a, b) for a, b in zip(allmx, mx)]
            entry = {"pivot": r4(ob.location), "bboxMin": r4(mn), "bboxMax": r4(mx), "tris": t,
                     "material": ob.data.materials[0].name}
            if self.parts[name].glow or name == "Screen":
                entry["glowColor"] = [int(c) for c in self.spec["skins"][0]["glow"]]
            parts[name] = entry
        return parts, total, allmn, allmx

    def write_rig(self):
        parts, total, mn, mx = self.stats()
        spec = self.spec
        if total > spec["budget"]:
            raise RuntimeError(f"{self.id}: {total} tris over budget {spec['budget']}: " + str({k: v["tris"] for k, v in parts.items()}))
        pal = spec["skins"][0]["palette"]
        rig = {
            "id": self.id, "displayName": spec["displayName"], "category": spec["category"], "kind": spec["kind"],
            "contract": 1, "trisTotal": total, "bboxMin": r4(mn), "bboxMax": r4(mx), "parts": parts,
            "sockets": {k: r4(v) for k, v in self.sockets.items()},
            "palette": {k: [int(round(c * 255)) for c in pal[v]] for k, v in spec["palette_keys"].items()},
            "skins": [dict({"tier": s["tier"], "file": f"skins/{self.id}_{s['tier']}.png",
                            "glowColor": [int(c) for c in s["glow"]]}, **({"animated": True} if s.get("animated") else {}))
                      for s in spec["skins"]],
            "notes": spec.get("notes", ""),
        }
        if spec.get("rig_extra"):
            rig.update(spec["rig_extra"])
        path = self.out / f"{self.id}.rig.json"
        path.write_text(json.dumps(rig, indent=2), newline="\n")   # LF, like the committed files
        log(f"rig.json: {total} tris, parts {list(parts)}")
        self.rig = rig
        return rig

    # ---- export + verify ----------------------------------------------------------------------------------------
    def export(self):
        path = self.out / f"{self.id}.glb"
        for o in bpy.context.view_layer.objects:
            o.select_set(False)
        meshes = list(self.objects.values())
        for o in meshes:
            o.select_set(True)
        bpy.context.view_layer.objects.active = meshes[0]
        bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_yup=True,
                                  export_apply=True, export_materials="EXPORT", export_cameras=False,
                                  export_lights=False, export_extras=False, export_animations=False,
                                  export_image_format="AUTO")
        log(f"exported {path.name} ({path.stat().st_size // 1024} KB)")
        return path

    def save_blend(self):
        bpy.ops.wm.save_as_mainfile(filepath=str(self.out / f"{self.id}.blend"), compress=True, copy=True)

    def verify(self, glb):
        """Re-import the GLB into a fresh scene and check names, tris, origin and textures."""
        expect = {n: (e["tris"], e["pivot"], e["bboxMin"], e["bboxMax"]) for n, e in self.rig["parts"].items()}
        gk.reset_scene()
        bpy.ops.import_scene.gltf(filepath=str(glb))
        obs = {o.name: o for o in bpy.context.scene.objects if o.type == "MESH"}
        errors = []
        if set(obs) != set(expect):
            errors.append(f"part names {sorted(obs)} != {sorted(expect)}")
        for n, (tris, piv, mn, mx) in expect.items():
            o = obs.get(n)
            if o is None:
                continue
            o.data.calc_loop_triangles()
            t = len(o.data.loop_triangles)
            if t != tris:
                errors.append(f"{n}: {t} tris != {tris}")
            loc = o.matrix_world.translation
            if (loc - Vector(piv)).length > 1e-3:
                errors.append(f"{n}: pivot {r4(loc)} != {piv}")
            pts = [o.matrix_world @ v.co for v in o.data.vertices]
            gmn = [min(p[i] for p in pts) for i in range(3)]
            gmx = [max(p[i] for p in pts) for i in range(3)]
            if max(abs(a - b) for a, b in zip(gmn + gmx, mn + mx)) > 2e-3:
                errors.append(f"{n}: bbox {r4(gmn)}..{r4(gmx)} != {mn}..{mx}")
        if "Body" in obs and obs["Body"].matrix_world.translation.length > 1e-4:
            errors.append("Body origin is not the Grip (0,0,0)")
        imgs = [i for i in bpy.data.images if i.size[0] > 0 and i.packed_file is not None]
        if not imgs:
            errors.append("no textures came through")
        if errors:
            raise RuntimeError(f"{self.id} GLB verification failed:\n  " + "\n  ".join(errors))
        log(f"verify OK: {len(obs)} parts, {sum(e[0] for e in expect.values())} tris, {len(imgs)} embedded images")
        return True

    # ---- tracker ------------------------------------------------------------------------------------------------
    def ensure_tracker(self):
        t = self.out / "TRACKER.md"
        if not t.exists():
            txt = TRACKER_TEMPLATE.read_text(encoding="utf-8")
            txt = (txt.replace("<Display Name>", self.spec["displayName"]).replace("<id>", self.id)
                   .replace("<file>", self.spec["reference"]).replace("<weapons | gear | destruction>", "gear")
                   .replace("<n>", f"{self.spec['budget']:,}"))
            t.write_text(txt, encoding="utf-8")


# ======================================================================================================================
# Renders (Cycles CPU, contract section 8)
# ======================================================================================================================
def setup_cycles(scene, samples=48, res=(1280, 720), threads=4):
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = "OPENIMAGEDENOISE"
    except Exception:
        pass
    scene.cycles.use_adaptive_sampling = True
    scene.render.threads_mode = "FIXED"
    scene.render.threads = threads
    scene.render.resolution_x, scene.render.resolution_y = res
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "AgX"
    try:
        scene.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass
    scene.view_settings.exposure = 0.0
    scene.render.image_settings.file_format = "PNG"


def studio(scene, coll, size, floor_z):
    """Light-grey studio like the sheets: soft key, fill, rim, light floor."""
    w = scene.world or bpy.data.worlds.new("GearWorld")
    scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (*srgb_to_lin(hexc("#C9CDD3")), 1)
    bg.inputs["Strength"].default_value = 0.55
    for nm, loc, energy, sz, col in (("Key", (2.2, -1.6, 2.6), 260, 2.0, "#FFF4E8"),
                                     ("Fill", (-2.6, -0.8, 1.2), 90, 2.5, "#E4ECFF"),
                                     ("Rim", (-0.5, 2.8, 1.8), 220, 1.2, "#FFFFFF")):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = energy * size * size
        ld.size = sz * size
        ld.color = tuple(srgb_to_lin(hexc(col)))
        ob = bpy.data.objects.new(nm, ld)
        ob.location = Vector(loc) * size
        ob.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        coll.objects.link(ob)
    me = bpy.data.meshes.new("Floor")
    s = 40 * size
    me.from_pydata([(-s, -s, floor_z), (s, -s, floor_z), (s, s, floor_z), (-s, s, floor_z)], [], [(0, 1, 2, 3)])
    fl = bpy.data.objects.new("Floor", me)
    m = bpy.data.materials.new("M_Floor")
    m.use_nodes = True
    pb = m.node_tree.nodes["Principled BSDF"]
    pb.inputs["Base Color"].default_value = (*srgb_to_lin(hexc("#D6D9DE")), 1)
    pb.inputs["Roughness"].default_value = 0.8
    me.materials.append(m)
    coll.objects.link(fl)
    return fl


def cam_look(scene, coll, name, loc, target, up=(0, 0, 1), lens=50, ortho=None):
    cd = bpy.data.cameras.new(name)
    cd.clip_start = 0.01
    cd.clip_end = 500
    if ortho:
        cd.type = "ORTHO"
        cd.ortho_scale = ortho
    else:
        cd.lens = lens
    ob = bpy.data.objects.new(name, cd)
    coll.objects.link(ob)
    d = (Vector(target) - Vector(loc)).normalized()
    upv = Vector(up)
    right = d.cross(upv).normalized()
    upc = right.cross(d).normalized()
    m = Matrix((right, upc, -d)).transposed().to_4x4()
    m.translation = Vector(loc)
    ob.matrix_world = m
    return ob


def do_render(scene, cam, path):
    scene.camera = cam
    scene.render.filepath = str(path)
    try:
        bpy.ops.render.render(write_still=True)
    except RuntimeError as e:  # the machine is shared: OIDN can run out of memory. Retry once without denoising.
        log(f"render {Path(path).name} failed ({e}); retrying without the denoiser")
        was = scene.cycles.use_denoising
        scene.cycles.use_denoising = False
        bpy.ops.render.render(write_still=True)
        scene.cycles.use_denoising = was
    log(f"render {Path(path).name}")


def tile_images(paths, out, cols=2):
    tiles = [gkr.load_rgb(p) for p in paths]
    h, w = tiles[0].shape[:2]
    rows = math.ceil(len(tiles) / cols)
    sheet = np.full((rows * h, cols * w, 3), 0.8, np.float32)
    for i, t in enumerate(tiles):
        r, c = divmod(i, cols)
        sheet[r * h:(r + 1) * h, c * w:(c + 1) * w] = t
    tg.save_png(sheet, Path(out))
