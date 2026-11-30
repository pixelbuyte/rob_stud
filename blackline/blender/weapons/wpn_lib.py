"""BLACKLINE weapons lane - shared Blender helpers (Blender 5.2, headless).

Follows docs/blackline/ASSET_CONTRACT.md (contract 1):
  * 1 BU = 1 stud, Z up, front = -Y, right-hand side = -X, origin = Grip socket.
  * Every moving part is its own object with its origin on its hinge / rest point.
  * Sockets are empties S_<Name> (not exported), written to <id>.rig.json.

How a gun is built (see gun_*.py for the specs):
  1. The spec adds *pieces*: boxes, extruded profiles and cylinders, each tagged with the part it belongs to
     (Body, Mag, Bolt, Trigger ...) and a colour key. Pieces stay in the .blend as editable source objects, each
     with a live Bevel modifier (collection SRC_<Part>).
  2. Per part, the bevelled pieces are boolean-unioned (exact solver) into one closed mesh, so there are no interior
     or hidden faces, and "cut" pieces are subtracted (bore, ports).
  3. UVs: every face goes to one of six orthographic charts per part (left, right, top, bottom, front, back), all
     packed into ONE atlas at the same texel density and shared by every non-glow part. Faces that are hidden behind
     others along their chart axis are moved to a flat colour swatch, so nothing visible overlaps.
  4. The atlas is painted by rasterising the charts: flat palette colour per piece, panel grooves where pieces meet,
     edge highlights, cavity shading from the depth buffer, grunge, then the spec's markings (text, stripes) drawn
     in gun coordinates. Base colour, normal and ORM maps come out of the same pass; skins are palette swaps.
  5. Glow strips are a separate untextured part (Neon in Roblox).
"""

import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
GEMKIT = REPO / "gem_1.0" / "common"
if str(GEMKIT) not in sys.path:
    sys.path.insert(0, str(GEMKIT))
from gemkit import texgen as tg  # noqa: E402  (read-only reuse: periodic noise, PNG writer, normal map)

ASSETS = REPO / "blackline" / "assets" / "weapons"
ATLAS = 1024
SWATCH = 16          # px per colour swatch (row along the bottom of the atlas)
PAD = 6              # px between charts

HOUSE = {
    "graphite": (43, 45, 49), "offwhite": (230, 228, 222), "orange": (255, 122, 26), "olive": (92, 99, 64),
    "tan": (200, 169, 122),
}
# smg and sniper are not in ASSET_CONTRACT.md yet (2026-11-29): the lane chose these and flagged them to main.
LENGTH_RANGE = {"rifle": (3.0, 3.4), "shotgun": (2.6, 3.0), "dmr": (3.6, 4.0), "sidearm": (1.2, 1.5),
                "smg": (2.3, 2.9), "sniper": (4.2, 4.8)}
TRI_BUDGET = {"rifle": 4000, "shotgun": 3500, "dmr": 4500, "sidearm": 2500, "smg": 4000, "sniper": 4500}

# chart direction -> (toward viewer, screen right, screen up); right x up = toward viewer, so text is never mirrored
DIRS = {
    "XP": (Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))),      # gun's left side, muzzle on the left
    "XN": (Vector((-1, 0, 0)), Vector((0, -1, 0)), Vector((0, 0, 1))),    # gun's right side, muzzle on the right
    "ZP": (Vector((0, 0, 1)), Vector((0, 1, 0)), Vector((-1, 0, 0))),     # top
    "ZN": (Vector((0, 0, -1)), Vector((0, 1, 0)), Vector((1, 0, 0))),     # bottom
    "YN": (Vector((0, -1, 0)), Vector((1, 0, 0)), Vector((0, 0, 1))),     # front (muzzle end)
    "YP": (Vector((0, 1, 0)), Vector((-1, 0, 0)), Vector((0, 0, 1))),     # back (butt end)
}
DIR_ORDER = ("XP", "XN", "ZP", "ZN", "YN", "YP")
DIR_BIAS = {"XP": 0.02, "XN": 0.02, "ZP": 0.01, "ZN": 0.01, "YN": 0.0, "YP": 0.0}


def log(msg):
    print(f"[weapons] {msg}", flush=True)


def reset_scene():
    """Empty the scene in-process (never read_factory_settings: it wipes installed extensions)."""
    scene = bpy.context.scene
    for other in list(bpy.data.scenes):
        if other != scene:
            bpy.data.scenes.remove(other)
    for attr in ("objects", "collections", "meshes", "curves", "cameras", "lights", "materials", "images",
                 "node_groups", "worlds", "fonts", "textures"):
        blocks = getattr(bpy.data, attr, None)
        if blocks is None:
            continue
        for b in list(blocks):
            try:
                blocks.remove(b)
            except (RuntimeError, ReferenceError):
                pass
    scene.unit_settings.system = "NONE"
    return scene


def _collection(name, parent=None):
    coll = bpy.data.collections.get(name) or bpy.data.collections.new(name)
    parent = parent or bpy.context.scene.collection
    if coll.name not in parent.children:
        parent.children.link(coll)
    return coll


def srgb_lin(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


# ----------------------------------------------------------------------------------------------------------------------
# Gun builder
# ----------------------------------------------------------------------------------------------------------------------
class Gun:
    """Collects pieces, glow strips, sockets and pivots for one weapon, then builds its parts."""

    def __init__(self, gid, display, kind, code, colors, glow_rgb, width=1.0):
        self.id, self.display, self.kind, self.code = gid, display, kind, code
        self.width = width                    # X scale applied to every piece, glow strip, socket, pivot and zone
        self.colors = colors                  # key -> dict(rgb=(r,g,b) 0-255, rough=, metal=)
        self.color_keys = list(colors)
        self.glow_rgb = glow_rgb
        self.pieces = []                      # dict(name, part, col, cut, obj)
        self.glow = []                        # (dir key, (a0, a1, b0, b1) chart rect, surface depth, proud)
        self.sockets = {}
        self.pivots = {"Body": Vector((0, 0, 0)), "Glow": Vector((0, 0, 0))}
        self.zones = {}                       # named AABBs for rig checks, e.g. "charm"
        self.root = _collection(f"SRC_{gid}")
        self.mats = {}
        for key, spec in colors.items():
            m = bpy.data.materials.new(f"SRC_{key}")
            rgb = tuple(srgb_lin(c) for c in spec["rgb"])
            m.diffuse_color = (*rgb, 1.0)
            bsdf = m.node_tree.nodes.get("Principled BSDF")
            if bsdf:
                bsdf.inputs["Base Color"].default_value = (*rgb, 1.0)
            self.mats[key] = m

    # -- pieces ---------------------------------------------------------------------------------------------------
    def _add(self, bm, part, col, bevel, cut, name):
        if col not in self.colors:
            raise ValueError(f"unknown colour key {col!r}")
        if self.width != 1.0:                  # spec dimensions are measured off the sheet; width is a chunkiness factor
            for v in bm.verts:
                v.co.x *= self.width
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        idx = len(self.pieces)
        name = name or f"{part}_{idx:02d}_{col}"
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        obj = bpy.data.objects.new(name, me)
        _collection(f"SRC_{self.id}_{part}{'_cut' if cut else ''}", self.root).objects.link(obj)
        me.materials.append(self.mats[col])
        if bevel > 0 and not cut:
            mod = obj.modifiers.new("Bevel", "BEVEL")
            mod.width = bevel
            mod.segments = 1
            mod.limit_method = "ANGLE"
            mod.angle_limit = math.radians(40.0)
        obj.hide_render = True
        self.pieces.append(dict(name=name, part=part, col=col, cut=cut, obj=obj))
        return obj

    def box(self, part, col, x, y, z, bevel=0.02, cut=False, name=None):
        (x0, x1), (y0, y1), (z0, z1) = sorted(x), sorted(y), sorted(z)
        bm = bmesh.new()
        vs = [bm.verts.new(c) for c in ((x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                                        (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))]
        for f in ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)):
            bm.faces.new([vs[i] for i in f])
        return self._add(bm, part, col, bevel, cut, name)

    def prism(self, part, col, pts, axis, a0, a1, bevel=0.02, cut=False, name=None):
        """Extrude a closed polygon along an axis. pts are (y, z) for axis 'x', (x, z) for 'y', (x, y) for 'z'."""
        a0, a1 = sorted((a0, a1))

        def to3(u, v, w):
            return (w, u, v) if axis == "x" else ((u, w, v) if axis == "y" else (u, v, w))

        bm = bmesh.new()
        bot = [bm.verts.new(to3(u, v, a0)) for u, v in pts]
        top = [bm.verts.new(to3(u, v, a1)) for u, v in pts]
        bm.faces.new(top)
        bm.faces.new(bot[::-1])
        n = len(pts)
        for j in range(n):
            k = (j + 1) % n
            bm.faces.new((bot[j], bot[k], top[k], top[j]))
        return self._add(bm, part, col, bevel, cut, name)

    def cyl(self, part, col, center, axis, radius, length, seg=12, bevel=0.015, cut=False, name=None, r2=None):
        rot = {"x": Matrix.Rotation(math.radians(90), 4, "Y"), "y": Matrix.Rotation(math.radians(-90), 4, "X"),
               "z": Matrix.Identity(4)}[axis]
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=seg, radius1=radius,
                              radius2=radius if r2 is None else r2, depth=length,
                              matrix=Matrix.Translation(Vector(center)) @ rot)
        return self._add(bm, part, col, bevel, cut, name)

    def loft(self, part, col, y0, pts0, y1, pts1, bevel=0.02, cut=False, name=None):
        """Loft along Y between two (x, z) outlines with the same number of points (tapered octagonal noses)."""
        bm = bmesh.new()
        r0 = [bm.verts.new((x, y0, z)) for x, z in pts0]
        r1 = [bm.verts.new((x, y1, z)) for x, z in pts1]
        bm.faces.new(r0)
        bm.faces.new(r1[::-1])
        n = len(r0)
        for j in range(n):
            k = (j + 1) % n
            bm.faces.new((r0[j], r1[j], r1[k], r0[k]))
        return self._add(bm, part, col, bevel, cut, name)

    def frustum(self, part, col, y0, rect0, y1, rect1, bevel=0.02, cut=False, name=None):
        """Tapered block along Y: rectangle rect0 = (x0, x1, z0, z1) at y0 lofted to rect1 at y1 (muzzle shrouds)."""
        bm = bmesh.new()
        ring = []
        for y, (xa, xb, za, zb) in ((y0, rect0), (y1, rect1)):
            ring.append([bm.verts.new(c) for c in ((xa, y, za), (xb, y, za), (xb, y, zb), (xa, y, zb))])
        bm.faces.new(ring[0])
        bm.faces.new(ring[1][::-1])
        for j in range(4):
            k = (j + 1) % 4
            bm.faces.new((ring[0][j], ring[1][j], ring[1][k], ring[0][k]))
        return self._add(bm, part, col, bevel, cut, name)

    # -- glow, sockets, pivots -------------------------------------------------------------------------------------
    # A glow entry is (chart direction, polygon in chart coordinates, depth of the surface it sits on, proud).
    def glow_side(self, y, z, x_surface, proud=0.012, both=True, side=1, lean=0.0):
        """Glow strip on a side face: rectangle y x z on the plane |x| = x_surface, standing `proud` off it.
        `lean` shears it into a '/' bar: the top edge is shifted toward the muzzle by lean * height on the left
        side and mirrored on the right, so the bars lean the same way as the painted '///' marks."""
        (y0, y1), (z0, z1) = sorted(y), sorted(z)
        for s in ((1, -1) if both else (side,)):
            # chart XN runs right = -Y, so the same span of the gun is (-y1, -y0) there
            a0, a1 = (y0, y1) if s > 0 else (-y1, -y0)
            sh = lean * (z1 - z0)
            pts = [(a0, z0), (a1, z0), (a1 + sh, z1), (a0 + sh, z1)]
            self.glow.append(("XP" if s > 0 else "XN", pts, x_surface * self.width, proud, True))

    def _glow_rect(self, dkey, a0, a1, b0, b1, surf, proud, housing=True):
        self.glow.append((dkey, [(a0, b0), (a1, b0), (a1, b1), (a0, b1)], surf, proud, housing))

    def glow_top(self, x, y, z_surface, proud=0.012, housing=True):
        """Glow strip on a top face. Chart ZP runs right = +Y, up = -X."""
        (x0, x1), (y0, y1) = sorted(v * self.width for v in x), sorted(y)
        self._glow_rect("ZP", y0, y1, -x1, -x0, z_surface, proud, housing)

    def glow_back(self, x, z, y_surface, proud=0.012):
        """Glow strip on a rear face (facing +Y). Chart YP runs right = -X, up = +Z."""
        (x0, x1), (z0, z1) = sorted(v * self.width for v in x), sorted(z)
        self._glow_rect("YP", -x1, -x0, z0, z1, y_surface, proud)

    def glow_front(self, x, z, y_surface, proud=0.012):
        """Glow strip on a front face (facing -Y). Chart YN runs right = +X, up = +Z."""
        (x0, x1), (z0, z1) = sorted(v * self.width for v in x), sorted(z)
        self._glow_rect("YN", x0, x1, z0, z1, -y_surface, proud)

    def _wx(self, pos):
        return Vector((pos[0] * self.width, pos[1], pos[2]))

    def socket(self, name, pos):
        self.sockets[name] = self._wx(pos)

    def pivot(self, part, pos):
        self.pivots[part] = self._wx(pos)

    def zone(self, name, lo, hi):
        self.zones[name] = (self._wx(lo), self._wx(hi))

    # -- parts ----------------------------------------------------------------------------------------------------
    def build_parts(self):
        """Union each part's bevelled pieces (minus its cuts). Returns {part: (mesh in asset space, piece index per
        polygon)}. Piece identity rides through the boolean as the material index."""
        out = {}
        parts = []
        for p in self.pieces:
            if p["part"] not in parts:
                parts.append(p["part"])
        scene_coll = bpy.context.scene.collection
        dg = bpy.context.evaluated_depsgraph_get()
        for part in parts:
            adds = [(i, p) for i, p in enumerate(self.pieces) if p["part"] == part and not p["cut"]]
            cuts = [(i, p) for i, p in enumerate(self.pieces) if p["part"] == part and p["cut"]]
            tmp_objs, tmp_colls = [], []

            def staged(i, p):
                """Copy of a piece with its bevel applied and every face tagged with the piece index."""
                dg.update()
                me = bpy.data.meshes.new_from_object(p["obj"].evaluated_get(dg))
                me.materials.clear()
                for _ in range(len(self.pieces)):
                    me.materials.append(None)
                for poly in me.polygons:
                    poly.material_index = i
                o = bpy.data.objects.new(f"TMP_{p['name']}", me)
                tmp_objs.append(o)
                return o

            base = staged(*adds[0])
            scene_coll.objects.link(base)
            if len(adds) > 1:
                ca = bpy.data.collections.new(f"TMP_add_{part}")
                scene_coll.children.link(ca)
                tmp_colls.append(ca)
                for i, p in adds[1:]:
                    ca.objects.link(staged(i, p))
                m = base.modifiers.new("Union", "BOOLEAN")
                m.operation, m.operand_type, m.collection, m.solver = "UNION", "COLLECTION", ca, "EXACT"
            if cuts:
                cc = bpy.data.collections.new(f"TMP_cut_{part}")
                scene_coll.children.link(cc)
                tmp_colls.append(cc)
                for i, p in cuts:
                    cc.objects.link(staged(i, p))
                m = base.modifiers.new("Cut", "BOOLEAN")
                m.operation, m.operand_type, m.collection, m.solver = "DIFFERENCE", "COLLECTION", cc, "EXACT"
            bpy.context.view_layer.update()
            dg = bpy.context.evaluated_depsgraph_get()
            raw = bpy.data.meshes.new_from_object(base.evaluated_get(dg))
            # Which piece does each face come from? Material indices do not survive the boolean reliably, so match
            # geometrically on the raw result: a face lies on the surface of its source piece (normal reversed for
            # cut pieces). The piece index then rides on material_index so the dissolve below never merges faces
            # of different pieces.
            trees = []
            for o in tmp_objs:
                m_o = o.data
                trees.append(BVHTree.FromPolygons([v.co.copy() for v in m_o.vertices],
                                                  [tuple(p.vertices) for p in m_o.polygons], epsilon=0.0))
            order = [i for i, _ in adds] + [i for i, _ in cuts]
            is_cut = [False] * len(adds) + [True] * len(cuts)
            raw.calc_loop_triangles()
            probe = {}
            for lt in raw.loop_triangles:
                if lt.polygon_index not in probe:
                    vs = [raw.vertices[v].co for v in lt.vertices]
                    probe[lt.polygon_index] = (vs[0] + vs[1] + vs[2]) / 3.0
            raw_piece = []
            for poly in raw.polygons:
                pt = probe.get(poly.index, poly.center)
                best, best_score = order[0], 1e9
                for k, t in enumerate(trees):
                    loc, nrm, _, dist = t.find_nearest(pt)
                    if loc is None:
                        continue
                    align = nrm.dot(poly.normal) * (-1.0 if is_cut[k] else 1.0)
                    score = dist + (0.0 if align > 0.7 else 1.0)
                    if score < best_score - 1e-7:
                        best, best_score = order[k], score
                raw_piece.append(best)
            bm = bmesh.new()
            bm.from_mesh(raw)
            bpy.data.meshes.remove(raw)
            bm.faces.ensure_lookup_table()
            for f, pi in zip(bm.faces, raw_piece):
                f.material_index = pi
            bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
            bmesh.ops.dissolve_degenerate(bm, dist=1e-5, edges=bm.edges)
            bmesh.ops.dissolve_limit(bm, angle_limit=math.radians(0.5), verts=bm.verts, edges=bm.edges,
                                     delimit={"MATERIAL"})
            bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
            bm.faces.ensure_lookup_table()
            piece_of = np.array([f.material_index for f in bm.faces], np.int32)
            for f in bm.faces:
                f.material_index = 0
            final = bpy.data.meshes.new(part)
            bm.to_mesh(final)
            bm.free()
            out[part] = (final, piece_of)
            for o in tmp_objs:
                me_o = o.data
                bpy.data.objects.remove(o)
                bpy.data.meshes.remove(me_o)
            for c in tmp_colls:
                bpy.data.collections.remove(c)
        return out

    def build_glow_mesh(self):
        """All glow strips as one mesh of open caps (front + four rims, no hidden back face)."""
        bm = bmesh.new()
        for dkey, pts, surf, proud, _ in self.glow:
            n, right, up = DIRS[dkey]
            base = n * surf
            top = n * (surf + proud)
            c = [right * a + up * b for a, b in pts]
            lo = [bm.verts.new(base + p) for p in c]
            hi = [bm.verts.new(top + p) for p in c]
            bm.faces.new(hi)
            for j in range(len(c)):
                k = (j + 1) % len(c)
                bm.faces.new((lo[j], lo[k], hi[k], hi[j]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        me = bpy.data.meshes.new("Glow")
        bm.to_mesh(me)
        bm.free()
        return me


# ----------------------------------------------------------------------------------------------------------------------
# Atlas: charts, packing, rasterising, UVs
# ----------------------------------------------------------------------------------------------------------------------
class Chart:
    def __init__(self, part, dkey):
        self.part, self.dkey = part, dkey
        self.amin = self.bmin = 1e9
        self.amax = self.bmax = -1e9
        self.ox = self.oy = 0
        self.faces = []            # global face ids

    def grow(self, a, b):
        self.amin, self.amax = min(self.amin, a), max(self.amax, a)
        self.bmin, self.bmax = min(self.bmin, b), max(self.bmax, b)


class Atlas:
    """Six-direction orthographic charts for every part, packed into one square atlas and rasterised."""

    def __init__(self, gun, part_meshes, size=ATLAS):
        self.gun, self.N = gun, size
        self.parts = part_meshes
        self.charts = {}
        self.face_part, self.face_poly, self.face_chart, self.face_piece = [], [], [], []
        self._assign()
        self._pack()
        self._raster()
        self._write_uvs()

    def _assign(self):
        for part, (me, piece_of) in self.parts.items():
            for poly in me.polygons:
                n = poly.normal
                best = max(DIR_ORDER, key=lambda k: n.dot(DIRS[k][0]) + DIR_BIAS[k])
                key = (part, best)
                ch = self.charts.get(key)
                if ch is None:
                    ch = self.charts[key] = Chart(part, best)
                _, right, up = DIRS[best]
                for vi in poly.vertices:
                    co = me.vertices[vi].co
                    ch.grow(co.dot(right), co.dot(up))
                ch.faces.append(len(self.face_part))
                self.face_part.append(part)
                self.face_poly.append(poly.index)
                self.face_chart.append(key)
                self.face_piece.append(int(piece_of[poly.index]))

    def _pack(self):
        usable_h = self.N - SWATCH - 2 * PAD
        charts = sorted(self.charts.values(), key=lambda c: -(c.bmax - c.bmin))

        def try_pack(s):
            x = y = PAD
            row_h = 0
            pos = []
            for c in charts:
                w = int(math.ceil((c.amax - c.amin) * s)) + 2
                h = int(math.ceil((c.bmax - c.bmin) * s)) + 2
                if w + 2 * PAD > self.N:
                    return None
                if x + w + PAD > self.N:
                    x = PAD
                    y += row_h + PAD
                    row_h = 0
                if y + h + PAD > usable_h:
                    return None
                pos.append((x, y))
                x += w + PAD
                row_h = max(row_h, h)
            return pos

        lo, hi = 10.0, 900.0
        best = None
        for _ in range(40):
            mid = (lo + hi) / 2
            p = try_pack(mid)
            if p:
                best, lo = (mid, p), mid
            else:
                hi = mid
        if best is None:
            raise RuntimeError("atlas packing failed")
        self.scale, pos = best
        for c, (x, y) in zip(charts, pos):
            c.ox, c.oy = x + 1, y + 1

    def to_px(self, ch, a, b):
        return ch.ox + (a - ch.amin) * self.scale, ch.oy + (ch.bmax - b) * self.scale

    def _raster(self):
        N = self.N
        self.fid = np.full((N, N), -1, np.int32)
        self.depth = np.full((N, N), -1e9, np.float32)
        covered = np.zeros(len(self.face_part), np.int64)
        for key, ch in self.charts.items():
            me, _ = self.parts[ch.part]
            n, right, up = DIRS[ch.dkey]
            me.calc_loop_triangles()
            local = {self.face_poly[f]: f for f in ch.faces}
            for lt in me.loop_triangles:
                f = local.get(lt.polygon_index)
                if f is None:
                    continue
                cos = [me.vertices[v].co for v in lt.vertices]
                px = [self.to_px(ch, co.dot(right), co.dot(up)) for co in cos]
                d = [co.dot(n) for co in cos]
                covered[f] += self._tri(px, d, f)
        owned = np.bincount(self.fid[self.fid >= 0], minlength=len(self.face_part))
        self.hidden = (covered >= 4) & (owned < 0.35 * covered)
        # hidden faces give their texels back (they keep showing the winner's colour, which is what covers them)

    def _tri(self, px, d, f):
        N = self.N
        (xa, ya), (xb, yb), (xc, yc) = px
        x0, x1 = max(int(math.floor(min(xa, xb, xc))), 0), min(int(math.ceil(max(xa, xb, xc))) + 1, N)
        y0, y1 = max(int(math.floor(min(ya, yb, yc))), 0), min(int(math.ceil(max(ya, yb, yc))) + 1, N)
        if x1 <= x0 or y1 <= y0:
            return 0
        den = (yb - yc) * (xa - xc) + (xc - xb) * (ya - yc)
        if abs(den) < 1e-9:
            return 0
        X, Y = np.meshgrid(np.arange(x0, x1) + 0.5, np.arange(y0, y1) + 0.5)
        w0 = ((yb - yc) * (X - xc) + (xc - xb) * (Y - yc)) / den
        w1 = ((yc - ya) * (X - xc) + (xa - xc) * (Y - yc)) / den
        w2 = 1.0 - w0 - w1
        inside = (w0 >= -1e-4) & (w1 >= -1e-4) & (w2 >= -1e-4)
        if not inside.any():
            return 0
        dd = (w0 * d[0] + w1 * d[1] + w2 * d[2]).astype(np.float32)
        sub_d = self.depth[y0:y1, x0:x1]
        sub_f = self.fid[y0:y1, x0:x1]
        win = inside & (dd > sub_d + 1e-5)
        sub_d[win] = dd[win]
        sub_f[win] = f
        return int(inside.sum())

    def swatch_px(self, col_key):
        i = self.gun.color_keys.index(col_key)
        return PAD + i * (SWATCH + 2) + SWATCH / 2, self.N - PAD - SWATCH / 2

    def _write_uvs(self):
        N = self.N
        layers = {part: me.uv_layers.new(name="UVMap") for part, (me, _) in self.parts.items()}
        for f, part in enumerate(self.face_part):
            me, _ = self.parts[part]
            poly = me.polygons[self.face_poly[f]]
            ch = self.charts[self.face_chart[f]]
            _, right, up = DIRS[ch.dkey]
            uvl = layers[part].data
            if self.hidden[f]:
                cx, cy = self.swatch_px(self.gun.pieces[self.face_piece[f]]["col"])
                k = len(poly.loop_indices)
                for j, li in enumerate(poly.loop_indices):
                    t = 2 * math.pi * j / k
                    uvl[li].uv = ((cx + 4 * math.cos(t)) / N, 1.0 - (cy + 4 * math.sin(t)) / N)
                continue
            for li in poly.loop_indices:
                co = me.vertices[me.loops[li].vertex_index].co
                x, y = self.to_px(ch, co.dot(right), co.dot(up))
                uvl[li].uv = (x / N, 1.0 - y / N)


# ----------------------------------------------------------------------------------------------------------------------
# Painter
# ----------------------------------------------------------------------------------------------------------------------
_TEXT_CACHE = {}


def text_tris(s, offset=0.0):
    """Triangles (T, 3, 2) of a text string from Blender's built-in font, normalised to cap height 1, x from 0."""
    key = (s, offset)
    if key in _TEXT_CACHE:
        return _TEXT_CACHE[key]
    cu = bpy.data.curves.new("TXT", "FONT")
    cu.body = s
    cu.size = 1.0
    cu.offset = offset
    cu.fill_mode = "FRONT"
    ob = bpy.data.objects.new("TXT", cu)
    bpy.context.scene.collection.objects.link(ob)
    dg = bpy.context.evaluated_depsgraph_get()
    dg.update()
    me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
    me.calc_loop_triangles()
    tris = np.array([[me.vertices[v].co.xy[:] for v in lt.vertices] for lt in me.loop_triangles], np.float32)
    bpy.data.meshes.remove(me)
    bpy.data.objects.remove(ob)
    bpy.data.curves.remove(cu)
    if len(tris):
        lo = tris.reshape(-1, 2).min(0)
        hi = tris.reshape(-1, 2).max(0)
        tris = (tris - lo) / max(hi[1] - lo[1], 1e-6)
    _TEXT_CACHE[key] = tris
    return tris


class Painter:
    """Paints base colour, roughness, metalness and height into the atlas, in chart (gun) coordinates."""

    def __init__(self, atlas, palette=None):
        self.at = atlas
        g = atlas.gun
        N = atlas.N
        self.N = N
        colors = dict(g.colors)
        if palette:
            colors = {k: {**v, **palette.get(k, {})} for k, v in colors.items()}
        self.colors = colors
        piece_col = np.array([g.color_keys.index(p["col"]) for p in g.pieces], np.int32)
        face_piece = np.array(atlas.face_piece, np.int32)
        valid = atlas.fid >= 0
        self.valid = valid
        fidc = np.where(valid, atlas.fid, 0)
        self.piece = np.where(valid, face_piece[fidc], -1)
        self.ckey = np.where(valid, piece_col[np.maximum(self.piece, 0)], -1)
        lut = np.array([[c / 255.0 for c in colors[k]["rgb"]] for k in g.color_keys], np.float32)
        self.rgb = np.zeros((N, N, 3), np.float32)
        self.rgb[valid] = lut[self.ckey[valid]]
        self.rough = np.full((N, N), 0.6, np.float32)
        self.metal = np.zeros((N, N), np.float32)
        self.rough[valid] = np.array([colors[k].get("rough", 0.55) for k in g.color_keys], np.float32)[self.ckey[valid]]
        self.metal[valid] = np.array([colors[k].get("metal", 0.0) for k in g.color_keys], np.float32)[self.ckey[valid]]
        self.height = np.zeros((N, N), np.float32)

    # -- automatic surface treatment ---------------------------------------------------------------------------------
    def auto_details(self, seed=7):
        N, valid, piece = self.N, self.valid, self.piece
        d = np.where(valid, self.at.depth, 0.0)
        edge = np.zeros((N, N), bool)
        higher = np.zeros((N, N), bool)
        for ax, sh in ((0, 1), (0, -1), (1, 1), (1, -1)):
            nv = np.roll(valid, sh, ax)
            npiece = np.roll(piece, sh, ax)
            nd = np.roll(d, sh, ax)
            both = valid & nv
            step = both & ((piece != npiece) | (np.abs(d - nd) > 0.03))
            edge |= step & (d <= nd)                # the lower side of a step carries the dark groove
            higher |= step & (d > nd)
            higher |= valid & ~nv                   # outer silhouette counts as a raised edge
        groove = tg.blur(edge.astype(np.float32), 1)
        groove = np.clip(groove * 2.2, 0, 1)
        hi = np.clip(tg.blur(higher.astype(np.float32), 2) * 2.5, 0, 1) * (1 - groove)
        # cavity: lower than the neighbourhood -> darker
        filled = np.where(valid, d, d[valid].mean() if valid.any() else 0.0)
        cav = np.clip((tg.blur(filled, 10) - filled) / 0.10, 0, 1) * valid
        grime = tg.fbm(N, seed, beta=2.4, fmin=2)
        fine = tg.fbm(N, seed + 1, beta=1.0, fmin=60)
        lum = self.rgb.mean(-1, keepdims=True)
        self.rgb *= (1 - 0.28 * cav)[..., None]
        self.rgb *= (1 + 0.045 * grime + 0.02 * fine)[..., None]
        self.rgb = self.rgb * (1 - 0.6 * groove[..., None])
        self.rgb = np.clip(self.rgb + (0.07 + 0.10 * lum) * hi[..., None], 0, 1)
        self.height -= 0.014 * groove
        self.rough = np.clip(self.rough + 0.06 * fine + 0.12 * cav - 0.08 * hi, 0.08, 1.0)

    # -- geometry in chart space ---------------------------------------------------------------------------------------
    def _mask(self, pts_px, ss=3):
        """Anti-aliased coverage of triangles (T, 3, 2) in pixel coordinates -> (y0, x0, alpha patch)."""
        tris = np.asarray(pts_px, np.float32)
        lo = np.floor(tris.reshape(-1, 2).min(0)).astype(int) - 1
        hi = np.ceil(tris.reshape(-1, 2).max(0)).astype(int) + 1
        x0, y0 = max(lo[0], 0), max(lo[1], 0)
        x1, y1 = min(hi[0], self.N), min(hi[1], self.N)
        if x1 <= x0 or y1 <= y0:
            return None
        W, H = (x1 - x0) * ss, (y1 - y0) * ss
        cov = np.zeros((H, W), bool)
        X, Y = np.meshgrid((np.arange(W) + 0.5) / ss + x0, (np.arange(H) + 0.5) / ss + y0)
        for (xa, ya), (xb, yb), (xc, yc) in tris:
            den = (yb - yc) * (xa - xc) + (xc - xb) * (ya - yc)
            if abs(den) < 1e-9:
                continue
            w0 = ((yb - yc) * (X - xc) + (xc - xb) * (Y - yc)) / den
            w1 = ((yc - ya) * (X - xc) + (xa - xc) * (Y - yc)) / den
            cov |= (w0 >= 0) & (w1 >= 0) & (w0 + w1 <= 1)
        a = cov.reshape(y1 - y0, ss, x1 - x0, ss).mean((1, 3)).astype(np.float32)
        return y0, x0, a

    def _apply(self, m, rgb, alpha, only, rough, metal, height):
        if m is None:
            return
        y0, x0, a = m
        h, w = a.shape
        sl = (slice(y0, y0 + h), slice(x0, x0 + w))
        a = a * alpha * self.valid[sl]
        if only:
            keys = [self.at.gun.color_keys.index(k) for k in only]
            a = a * np.isin(self.ckey[sl], keys)
        if rgb is not None:
            c = np.array(rgb, np.float32) / 255.0
            self.rgb[sl] = self.rgb[sl] * (1 - a[..., None]) + c * a[..., None]
        if rough is not None:
            self.rough[sl] = self.rough[sl] * (1 - a) + rough * a
        if metal is not None:
            self.metal[sl] = self.metal[sl] * (1 - a) + metal * a
        if height is not None:
            self.height[sl] += height * a

    def chart(self, part, dkey):
        return self.at.charts.get((part, dkey))

    def poly(self, part, dkey, pts, rgb=None, alpha=1.0, only=None, rough=None, metal=None, height=None):
        """Fill a convex or star-shaped polygon given in chart coordinates (studs): fan-triangulated."""
        ch = self.chart(part, dkey)
        if ch is None:
            return
        px = [self.at.to_px(ch, a, b) for a, b in pts]
        tris = [(px[0], px[i], px[i + 1]) for i in range(1, len(px) - 1)]
        self._apply(self._mask(tris), rgb, alpha, only, rough, metal, height)

    def rect(self, part, dkey, a, b, **kw):
        (a0, a1), (b0, b1) = sorted(a), sorted(b)
        self.poly(part, dkey, [(a0, b0), (a1, b0), (a1, b1), (a0, b1)], **kw)

    def line(self, part, dkey, p0, p1, width, **kw):
        (a0, b0), (a1, b1) = p0, p1
        dx, dy = a1 - a0, b1 - b0
        L = math.hypot(dx, dy) or 1.0
        nx, ny = -dy / L * width / 2, dx / L * width / 2
        self.poly(part, dkey, [(a0 + nx, b0 + ny), (a1 + nx, b1 + ny), (a1 - nx, b1 - ny), (a0 - nx, b0 - ny)], **kw)

    def text(self, part, dkey, s, center, height, rgb, shear=0.0, bold=0.02, rot=0.0, **kw):
        """Text centred at `center` (chart coordinates), cap height `height` studs, turned `rot` degrees
        counter-clockwise as seen on that side of the gun."""
        ch = self.chart(part, dkey)
        if ch is None:
            return
        tris = text_tris(s, bold).copy()
        if not len(tris):
            return
        tris[..., 0] += shear * tris[..., 1]
        w = tris[..., 0].max() - tris[..., 0].min()
        tris[..., 0] -= tris[..., 0].min() + w / 2
        tris[..., 1] -= 0.5
        tris *= height
        if rot:
            c, s_ = math.cos(math.radians(rot)), math.sin(math.radians(rot))
            x, y = tris[..., 0].copy(), tris[..., 1].copy()
            tris[..., 0] = x * c - y * s_
            tris[..., 1] = x * s_ + y * c
        px = np.empty_like(tris)
        px[..., 0] = ch.ox + (center[0] + tris[..., 0] - ch.amin) * self.at.scale
        px[..., 1] = ch.oy + (ch.bmax - (center[1] + tris[..., 1])) * self.at.scale
        self._apply(self._mask(px), rgb, kw.pop("alpha", 1.0), kw.pop("only", None), kw.pop("rough", None),
                    kw.pop("metal", None), kw.pop("height", None))

    def slashes(self, part, dkey, center, height, rgb, count=3, lean=0.45, gap=0.55, **kw):
        """The house '///' mark: `count` leaning bars centred at `center`."""
        w = height * 0.32
        pitch = w * (1 + gap)
        total = pitch * (count - 1) + w + lean * height
        x = center[0] - total / 2
        for i in range(count):
            a0 = x + i * pitch
            self.poly(part, dkey, [(a0, center[1] - height / 2), (a0 + w, center[1] - height / 2),
                                   (a0 + w + lean * height, center[1] + height / 2),
                                   (a0 + lean * height, center[1] + height / 2)], rgb=rgb, **kw)

    def sides(self, part="Body"):
        """Yields (dkey, sx) for both side charts: use a = sx * y so a marking lands on the same spot of the gun
        on its left and right side while text still reads left to right."""
        return (("XP", 1.0), ("XN", -1.0))

    def glow_housings(self, part="Body", margin=0.022):
        """Dark bezel painted under every glow strip so the Neon part reads as an inset light."""
        for dkey, pts, _, _, housing in self.at.gun.glow:
            if not housing:                    # e.g. a strip inside a hood: its chart texel belongs to the hood top
                continue
            ca = sum(p[0] for p in pts) / len(pts)
            cb = sum(p[1] for p in pts) / len(pts)
            grown = []
            for a, b in pts:                       # push each corner away from the centroid by the margin
                da, db = a - ca, b - cb
                grown.append((a + math.copysign(margin, da), b + math.copysign(margin, db)))
            self.poly(part, dkey, grown, rgb=(14, 14, 16), rough=0.4, height=-0.01)

    # -- output --------------------------------------------------------------------------------------------------------
    def finish(self):
        """Swatches, edge padding (dilate colours into empty texels), final arrays."""
        N = self.N
        g = self.at.gun
        for k in g.color_keys:
            cx, cy = self.at.swatch_px(k)
            y0, x0 = int(cy - SWATCH / 2), int(cx - SWATCH / 2)
            self.rgb[y0:y0 + SWATCH, x0:x0 + SWATCH] = np.array(self.colors[k]["rgb"], np.float32) / 255.0
            self.rough[y0:y0 + SWATCH, x0:x0 + SWATCH] = self.colors[k].get("rough", 0.55)
            self.metal[y0:y0 + SWATCH, x0:x0 + SWATCH] = self.colors[k].get("metal", 0.0)
            self.valid[y0:y0 + SWATCH, x0:x0 + SWATCH] = True
        filled = self.valid.copy()
        rgb, rough, metal = self.rgb, self.rough, self.metal
        for _ in range(8):
            acc = np.zeros_like(rgb)
            accr = np.zeros_like(rough)
            accm = np.zeros_like(metal)
            cnt = np.zeros((N, N), np.float32)
            for ax, sh in ((0, 1), (0, -1), (1, 1), (1, -1)):
                f = np.roll(filled, sh, ax)
                acc += np.roll(rgb, sh, ax) * f[..., None]
                accr += np.roll(rough, sh, ax) * f
                accm += np.roll(metal, sh, ax) * f
                cnt += f
            grow = ~filled & (cnt > 0)
            rgb[grow] = acc[grow] / cnt[grow][..., None]
            rough[grow] = accr[grow] / cnt[grow]
            metal[grow] = accm[grow] / cnt[grow]
            filled |= grow
        rgb[~filled] = np.array(self.colors[g.color_keys[0]]["rgb"], np.float32) / 255.0
        return np.clip(rgb, 0, 1), np.clip(rough, 0.05, 1), np.clip(metal, 0, 1), self.height

    def save(self, color_path, normal_path=None, orm_path=None):
        rgb, rough, metal, height = self.finish()
        tg.save_png(rgb, color_path)
        if normal_path:
            tg.save_png(tg.normal_map(height, self.N / self.at.scale, 1.0), normal_path, non_color=True)
        if orm_path:
            orm = np.stack([np.ones_like(rough), rough, metal], -1)
            tg.save_png(orm, orm_path, non_color=True)


# ----------------------------------------------------------------------------------------------------------------------
# Materials, final objects
# ----------------------------------------------------------------------------------------------------------------------
def body_material(name, color_path, normal_path, orm_path):
    mat = bpy.data.materials.new(name)
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    def img(path, non_color):
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(str(path), check_existing=False)
        n.image.colorspace_settings.name = "Non-Color" if non_color else "sRGB"
        return n

    col = img(color_path, False)
    nt.links.new(col.outputs["Color"], bsdf.inputs["Base Color"])
    orm = img(orm_path, True)
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(orm.outputs["Color"], sep.inputs["Color"])
    nt.links.new(sep.outputs["Green"], bsdf.inputs["Roughness"])
    nt.links.new(sep.outputs["Blue"], bsdf.inputs["Metallic"])
    nrm = img(normal_path, True)
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(nrm.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    return mat


def glow_material(name, rgb, strength=2.2):
    mat = bpy.data.materials.new(name)
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    lin = (*[srgb_lin(c) for c in rgb], 1.0)
    bsdf.inputs["Base Color"].default_value = lin
    bsdf.inputs["Emission Color"].default_value = lin
    bsdf.inputs["Emission Strength"].default_value = strength
    bsdf.inputs["Roughness"].default_value = 0.3
    return mat


def flat_material(name, rgb, rough=0.7):
    mat = bpy.data.materials.new(name)
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*[srgb_lin(c) for c in rgb], 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    return mat


def make_part_object(name, mesh, pivot, material, collection):
    """Final part: mesh moved so its origin is the pivot, object placed at the pivot, one material, sharp edges."""
    mesh.materials.clear()
    mesh.materials.append(material)
    for p in mesh.polygons:
        p.material_index = 0
        p.use_smooth = True
    mesh.transform(Matrix.Translation(-Vector(pivot)))
    mesh.set_sharp_from_angle(angle=math.radians(35.0))
    mesh.name = name
    obj = bpy.data.objects.new(name, mesh)
    obj.location = Vector(pivot)
    collection.objects.link(obj)
    return obj


def tri_count(mesh):
    return sum(len(p.vertices) - 2 for p in mesh.polygons)


def world_bbox(obj):
    cos = [obj.matrix_world @ v.co for v in obj.data.vertices]
    lo = [round(min(c[i] for c in cos), 4) for i in range(3)]
    hi = [round(max(c[i] for c in cos), 4) for i in range(3)]
    return lo, hi


def mesh_issues(mesh):
    """Geometry rules from the contract: no zero-area faces, closed manifold (no interior or loose faces)."""
    bm = bmesh.new()
    bm.from_mesh(mesh)
    issues = []
    zero = sum(1 for f in bm.faces if f.calc_area() < 1e-8)
    if zero:
        issues.append(f"{zero} zero-area faces")
    open_e = sum(1 for e in bm.edges if len(e.link_faces) != 2)
    if open_e:
        issues.append(f"{open_e} non-manifold edges")
    bm.free()
    return issues


# ----------------------------------------------------------------------------------------------------------------------
# Rig check: proxy hands and moved parts
# ----------------------------------------------------------------------------------------------------------------------
def _bvh(obj, matrix=None):
    m = matrix if matrix is not None else obj.matrix_world
    verts = [m @ v.co for v in obj.data.vertices]
    polys = [tuple(p.vertices) for p in obj.data.polygons]
    return BVHTree.FromPolygons(verts, polys, epsilon=0.0)


def _box_object(name, size, matrix, material, collection):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size[0], v.co.y * size[1], v.co.z * size[2]))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material)
    obj = bpy.data.objects.new(name, me)
    obj.matrix_world = matrix
    collection.objects.link(obj)
    return obj


def _sleeve_matrix(c, yaw, pitch, out_sign):
    """Sleeve box (long axis = local Y) starting 0.4 behind the hand centre `c`, running back (+Y), `yaw` degrees
    outward (out_sign = -1 right arm, +1 left arm) and `pitch` degrees down."""
    y, p = math.radians(yaw), math.radians(pitch)
    dv = Vector((out_sign * math.sin(y) * math.cos(p), math.cos(y) * math.cos(p), -math.sin(p)))
    q = Vector((0, 1, 0)).rotation_difference(dv)
    return Matrix.Translation(Vector(c) + dv * (0.4 + 1.3)) @ q.to_matrix().to_4x4(), dv


def _box_bvh(size, matrix):
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    vs = [matrix @ Vector((sx * hx, sy * hy, sz * hz)) for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    polys = [(0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)]
    return BVHTree.FromPolygons(vs, polys, epsilon=0.0)


def _left_held(support_part, cup):
    """Parts the left hand holds: the Body, the moving support part if there is one, and for a sidearm the Mag."""
    return ["Body"] + ([support_part] if support_part else []) + (["Mag"] if cup else [])


def build_proxy_hands(gun, collection, parts, prefer_r=(20.0, 45.0), prefer_l=(35.0, 25.0), cup=False):
    """Contract rig check 1: a 0.9 cube hand at Grip and Support, each with a 1 x 1 x 2.6 sleeve running back from
    it. A forearm cannot run straight back through the stock or the mag, so each sleeve takes the direction nearest
    its preferred (yaw out, pitch down) that touches no part of the gun and no other proxy. The search covers 0 to
    80 degrees outward and 0 to 90 degrees down (straight down is allowed: on a compact gun it is the only way a
    1 x 1 forearm clears the other hand). The pair of directions with the smallest total deviation wins.
    `cup=True` (sidearm hold): the left hand cups the right one from below, so each wrist starts against the
    other hand; a sleeve may then touch the other hand, but not the other sleeve.
    The overlap tests see surfaces crossing, not containment: a part wholly inside a hand cube is not reported.
    Returns (objects, {side: (yaw, pitch)}, problems)."""
    skin = flat_material("PROXY_Skin", (242, 204, 140))
    cloth = flat_material("PROXY_Sleeve", (38, 40, 44))
    trees = [_bvh(o) for n, o in parts.items() if n not in ("Glow", "Trigger")]
    objs, chosen, problems = {}, {}, []
    for side, sock in (("R", "Grip"), ("L", "Support")):
        c = gun.sockets[sock]
        # cupped hands overlap; 0.004 off the left hand's width keeps their side faces from being coplanar, which
        # renders as black noise
        size = (0.896, 0.9, 0.9) if cup and side == "L" else (0.9, 0.9, 0.9)
        objs[f"Hand_{side}"] = _box_object(f"PROXY_Hand_{side}", size, Matrix.Translation(c), skin, collection)
    hand_tree = {s: _bvh(objs[f"Hand_{s}"]) for s in ("R", "L")}
    # every direction that clears the gun for each arm, nearest the preferred one first; then the pair of
    # directions with the smallest total deviation whose sleeves do not touch each other
    cand = {}
    for side, sock, pref, sign in (("R", "Grip", prefer_r, -1.0), ("L", "Support", prefer_l, 1.0)):
        c = gun.sockets[sock]
        other = hand_tree["L" if side == "R" else "R"]
        found = []
        for yaw in range(0, 81, 5):
            for pitch in range(0, 91, 5):
                m, _ = _sleeve_matrix(c, yaw, pitch, sign)
                t = _box_bvh((1.0, 2.6, 1.0), m)
                if any(t.overlap(x) for x in trees) or (not cup and t.overlap(other)):
                    continue
                found.append((abs(yaw - pref[0]) + abs(pitch - pref[1]), yaw, pitch, m, t))
        found.sort(key=lambda e: e[:3])
        cand[side] = found
        if not found:
            problems.append(f"Sleeve_{side}: no forearm direction clears the gun")
    best = None
    for r in cand["R"]:
        if best is not None and r[0] >= best[0]:
            break
        for le in cand["L"]:
            if best is not None and r[0] + le[0] >= best[0]:
                break
            if not r[4].overlap(le[4]):
                best = (r[0] + le[0], r, le)
                break
    if best is None and cand["R"] and cand["L"]:
        problems.append("no pair of forearm directions keeps the two sleeves apart")
    for side, sock, pref, sign, pick in (("R", "Grip", prefer_r, -1.0, best[1] if best else None),
                                         ("L", "Support", prefer_l, 1.0, best[2] if best else None)):
        if pick is None:
            pick = cand[side][0] if cand[side] else (
                0, pref[0], pref[1], _sleeve_matrix(gun.sockets[sock], pref[0], pref[1], sign)[0], None)
        chosen[side] = (pick[1], pick[2])
        objs[f"Sleeve_{side}"] = _box_object(f"PROXY_Sleeve_{side}", (1.0, 2.6, 1.0), pick[3], cloth, collection)
    return objs, chosen, problems


def check_hands(gun, parts, proxies, support_part=None, cup=False):
    """Returns problems: floating hands (no contact with what they hold), hands or sleeves cutting through parts.
    The right hand holds the Body. The left hand holds the Body, or `support_part` when the support grip is a
    moving part (a shotgun's Pump). `cup=True` is the sidearm hold from the contract: the left hand sits under the
    grip cupping the right hand, so the two hands overlap and the left palm is against the Mag's base plate."""
    issues = []
    trees = {n: _bvh(o) for n, o in parts.items() if n != "Glow"}
    pt = {n: _bvh(o) for n, o in proxies.items()}
    for side in ("R", "L"):
        held = _left_held(support_part, cup) if side == "L" else ["Body"] + (["Mag"] if cup else [])
        if not any(pt[f"Hand_{side}"].overlap(trees[h]) for h in held if h in trees):
            issues.append(f"Hand_{side} floats: no contact with {' or '.join(held)}")
        for n, t in trees.items():
            if n not in held and pt[f"Hand_{side}"].overlap(t):
                issues.append(f"Hand_{side} clips {n}")
            if pt[f"Sleeve_{side}"].overlap(t):
                issues.append(f"Sleeve_{side} clips {n}")
    hands_touch = bool(pt["Hand_R"].overlap(pt["Hand_L"]))
    if hands_touch and not cup:
        issues.append("hands overlap each other")
    if cup and not hands_touch:
        issues.append("sidearm support hand does not reach the grip hand")
    pairs = [("Sleeve_R", "Sleeve_L")] + ([] if cup else [("Sleeve_R", "Hand_L"), ("Sleeve_L", "Hand_R")])
    for a, b in pairs:
        if pt[a].overlap(pt[b]):
            issues.append(f"{a} overlaps {b}")
    for zname, (lo, hi) in gun.zones.items():
        for side in ("R", "L"):
            c = gun.sockets["Grip" if side == "R" else "Support"]
            if all(c[i] - 0.45 < hi[i] and c[i] + 0.45 > lo[i] for i in range(3)):
                issues.append(f"Hand_{side} overlaps the {zname}")
    return issues


def bolt_matrix(pivot, travel, lift):
    """A bolt-action bolt: turned `lift` degrees about the bore axis through its pivot (the handle comes up on the
    right, -X, side), then slid `travel` back along +Y."""
    return Matrix.Translation(pivot + Vector((0, travel, 0))) @ Matrix.Rotation(math.radians(lift), 4, "Y")


def moved_matrices(gun, parts, mag_sign=1.0, bolt_lift=0.0):
    """Contract rig check 2: mag 0.6 down and rotated 25 deg about its pivot; bolt or slide 0.25 back (+Y). A
    bolt-action bolt (`bolt_lift` > 0) is also turned up by that many degrees about its hinge first."""
    out = {}
    for name, obj in parts.items():
        piv = gun.pivots.get(name, Vector((0, 0, 0)))
        if name in ("Mag", "Pump"):
            if name == "Mag":
                out[name] = (Matrix.Translation(piv + Vector((0, 0, -0.6)))
                             @ Matrix.Rotation(math.radians(25.0 * mag_sign), 4, "X"))
            else:
                out[name] = Matrix.Translation(piv + Vector((0, 0.25, 0)))
        elif name == "Bolt" and bolt_lift:
            out[name] = bolt_matrix(piv, 0.25, bolt_lift)
        elif name in ("Bolt", "Slide"):
            out[name] = Matrix.Translation(piv + Vector((0, 0.25, 0)))
        elif name == "Trigger":
            out[name] = Matrix.Translation(piv) @ Matrix.Rotation(math.radians(-18.0), 4, "X")
    return out


# How far the game slides each part back, in asset studs: the larger of the reload rack and the fire kick in
# src/client/Controllers/ViewmodelController.luau as it stood on 2026-11-28. The contract's moved pose is 0.25;
# each part has to clear the Body over whichever is larger.
GAME_TRAVEL = {"Bolt": 0.26, "Slide": 0.22, "Pump": 0.34}


def part_travel(name):
    return max(0.25, GAME_TRAVEL.get(name, 0.0))


def check_moved(gun, parts, moved, bolt_lift=0.0):
    """The Mag in the contract's moved pose, and each sliding part over its whole travel (the contract's 0.25 or
    the game's own travel, whichever is larger), must not cut the Body. A bolt-action bolt is also checked while
    it turns up through its lift at rest, and lifted over its whole travel."""
    issues = []
    body = _bvh(parts["Body"])
    for name, m in moved.items():
        if name == "Mag":
            hit = _bvh(parts[name], m).overlap(body)
            if hit:
                issues.append(f"Mag still cuts the Body when dropped 0.6 and rotated ({len(hit)} pairs)")
        elif name in ("Bolt", "Slide", "Pump"):
            travel = part_travel(name)
            piv = gun.pivots[name]
            poses = [(0.0, frac * travel) for frac in (0.0, 0.25, 0.5, 0.75, 1.0)]
            if name == "Bolt" and bolt_lift:
                poses = ([(bolt_lift * f, 0.0) for f in (0.0, 0.25, 0.5, 0.75, 1.0)]
                         + [(bolt_lift, frac * travel) for frac in (0.25, 0.5, 0.75, 1.0)])
            for lift, t in poses:
                hit = _bvh(parts[name], bolt_matrix(piv, t, lift)).overlap(body)
                if hit:
                    issues.append(f"{name} cuts the Body turned {lift:.0f} deg and {t:.3f} into its {travel} "
                                  f"travel ({len(hit)} pairs)")
                    break
    return issues


# ----------------------------------------------------------------------------------------------------------------------
# Sight line (aim-down-sights rule from the main session, 2026-11-28) and the Support hold point
# ----------------------------------------------------------------------------------------------------------------------
# In ADS the game puts the camera on the line through the Sight socket along the gun's forward axis. The first-person
# copy is drawn at Config.Viewmodel.Scale (0.45) with Sight `adsDistance` asset studs in front of the eye (1.2 to 1.7
# for the five blasters, which is 0.54 to 0.77 world studs), and that puts the eye behind the whole gun. So the rule
# is checked along the gun's full length: nothing may cross the line from a stud behind the butt to a stud past the
# muzzle.
IRON_RISE = 0.05           # iron sights: Sight is this far above the rear sight's top edge
SIGHT_KINDS = ("iron", "optic", "scope")
_SIGHT_MIN_CLEAR = {"iron": IRON_RISE - 0.005, "optic": 0.04, "scope": 0.04}
_SIL_RES = 0.002           # end-on silhouette grid, studs per cell
SUPPORT_MAX_GAP = 0.03     # Support has to be this close to the surface the left hand holds


def _world_tris(obj, matrix=None):
    m = matrix if matrix is not None else obj.matrix_world
    obj.data.calc_loop_triangles()
    vs = [m @ v.co for v in obj.data.vertices]
    return [(vs[t.vertices[0]], vs[t.vertices[1]], vs[t.vertices[2]]) for t in obj.data.loop_triangles]


def _silhouette(objs, lo, hi, res=_SIL_RES, pad=0.03):
    """The gun seen end-on (every triangle projected along Y) as a boolean grid: rows are Z, columns are X. Grid node
    (j, i) is the point x = x0 + i * res, z = z0 + j * res. Returns (occupied, x0, z0)."""
    x0, z0 = lo[0] - pad, lo[2] - pad
    nx = int(math.ceil((hi[0] - lo[0] + 2 * pad) / res)) + 1
    nz = int(math.ceil((hi[2] - lo[2] + 2 * pad) / res)) + 1
    occ = np.zeros((nz, nx), dtype=bool)
    for obj in objs:
        for a, b, c in _world_tris(obj):
            ax, az = (a.x - x0) / res, (a.z - z0) / res
            bx, bz = (b.x - x0) / res, (b.z - z0) / res
            cx, cz = (c.x - x0) / res, (c.z - z0) / res
            den = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
            if abs(den) < 1e-9:
                continue                                  # seen edge-on: covers no area
            i0, i1 = max(int(math.floor(min(ax, bx, cx))), 0), min(int(math.ceil(max(ax, bx, cx))), nx - 1)
            j0, j1 = max(int(math.floor(min(az, bz, cz))), 0), min(int(math.ceil(max(az, bz, cz))), nz - 1)
            if i1 < i0 or j1 < j0:
                continue
            px, pz = np.meshgrid(np.arange(i0, i1 + 1, dtype=float), np.arange(j0, j1 + 1, dtype=float))
            w1 = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / den
            w2 = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / den
            occ[j0:j1 + 1, i0:i1 + 1] |= (w1 >= -1e-6) & (w2 >= -1e-6) & (1.0 - w1 - w2 >= -1e-6)
    return occ, x0, z0


def _see_through(occ, x0, z0, p, res=_SIL_RES):
    """What the end-on view shows at point p (x, z): 'solid' if something covers it, 'open' if the free space around
    it reaches the edge of the picture (open sky), else the enclosed see-through hole it sits in, as
    dict(x=(min, max), z=(min, max), fill=share of the hole's bounding rectangle that is actually open)."""
    nz, nx = occ.shape
    i, j = int(round((p[0] - x0) / res)), int(round((p[1] - z0) / res))
    if not (0 <= i < nx and 0 <= j < nz):
        return "open"
    if occ[j, i]:
        return "solid"
    seen = np.zeros_like(occ)
    seen[j, i] = True
    stack = [(j, i)]
    imin = imax = i
    jmin = jmax = j
    count = 0
    while stack:
        a, b = stack.pop()
        if a == 0 or b == 0 or a == nz - 1 or b == nx - 1:
            return "open"
        count += 1
        imin, imax, jmin, jmax = min(imin, b), max(imax, b), min(jmin, a), max(jmax, a)
        for da, db in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            c, d = a + da, b + db
            if not occ[c, d] and not seen[c, d]:
                seen[c, d] = True
                stack.append((c, d))
    # the hole's edges lie half a cell outside the outermost free nodes
    return dict(x=(x0 + (imin - 0.5) * res, x0 + (imax + 0.5) * res),
                z=(z0 + (jmin - 0.5) * res, z0 + (jmax + 0.5) * res),
                fill=count / float((imax - imin + 1) * (jmax - jmin + 1)))


def check_sight(gun, parts, kind, moved=None, gun_kind=None):
    """The ADS rule, measured on the final part meshes (nothing is read from the spec):
      every kind  Sight is on the bore line (same x as the Muzzle socket). Nothing, Glow included, crosses the line
                  through Sight along Y anywhere along the gun, at rest or in the rig check's moved pose (`moved`:
                  slide, bolt or pump back, mag dropped and turned, trigger pulled). Only the crossing test is
                  repeated in the moved pose; the clearance and the end-on tests are taken at rest. Nothing comes
                  closer to the line than the minimum clearance for the kind.
      iron        Seen end-on, the socket has free space around it that reaches the edge of the picture (no closed
                  frame around the line). The rear sight is a pair of ears of equal height, next to the bore line on
                  either side at the socket's own station, with a notch between them; the socket is 0.05 above the
                  ears' top edge; and ahead of it on the bore line a front sight rises level with the ears.
      optic       Seen end-on, the socket sits in an enclosed see-through hole (an open frame: no glass, lens plane
                  or panel) and is at the centre of that hole, Glow counted as an obstruction. The hole is as large
                  as the frame's walls at the socket and at least 97% of its bounding rectangle is open, so nothing
                  narrows or partly covers the window anywhere along its length. The socket is mid-way along the
                  run of the frame that has all four walls.
      scope       As optic, but the hole and its centre are taken on the tube walls without Glow ("on the tube's
                  centre line") and the socket may be anywhere along the tube. Only the marksman rifle may use it.
                  The rule lets the tube stay closed, because the game hides the model behind the scope overlay;
                  this build keeps the tube open and holds it to that, so a closed tube needs this check changed.
    Returns (info, problems)."""
    info, problems = dict(kind=kind), []
    if kind not in SIGHT_KINDS:
        return info, [f"SIGHT_KIND {kind!r} is not one of {SIGHT_KINDS}"]
    if kind == "scope" and gun_kind not in ("dmr", "sniper"):
        problems.append('SIGHT_KIND "scope" is only for the marksman and sniper rifles: the game hides the model '
                        "behind a scope overlay on those alone")
    s = Vector(gun.sockets["Sight"])
    trees = {n: _bvh(o) for n, o in parts.items()}
    solid = {n: t for n, t in trees.items() if n != "Glow"}
    boxes = [world_bbox(o) for o in parts.values()]
    lo = [min(b[0][i] for b in boxes) for i in range(3)]
    hi = [max(b[1][i] for b in boxes) for i in range(3)]
    if "Muzzle" not in gun.sockets:
        problems.append("there is no Muzzle socket to take the bore line from")
    bore_x = gun.sockets["Muzzle"].x if "Muzzle" in gun.sockets else 0.0
    if abs(s.x - bore_x) > 1e-6:
        problems.append(f"Sight x {s.x:+.4f} is off the bore line (Muzzle x {bore_x:+.4f})")

    # 1. nothing crosses the line, from a stud behind the butt to a stud past the muzzle
    start = Vector((s.x, hi[1] + 1.0, s.z))
    reach = hi[1] - lo[1] + 2.0
    fwd = Vector((0, -1, 0))
    info["line"] = dict(fromY=round(start.y, 3), toY=round(start.y - reach, 3))
    crossings = []
    for n, t in trees.items():
        loc = t.ray_cast(start, fwd, reach)[0]
        if loc is not None:
            crossings.append((n, round(loc.y, 4)))
    info["crossings"] = crossings
    if crossings:
        problems.append("the sight line is crossed by " + ", ".join(f"{n} at y {y:+.3f}" for n, y in crossings))
    moved_hits = [n for n, m in (moved or {}).items()
                  if n in parts and _bvh(parts[n], m).ray_cast(start, fwd, reach)[0] is not None]
    info["crossingsMoved"] = moved_hits
    if moved_hits:
        problems.append("the sight line is crossed in the moved pose by " + ", ".join(moved_hits))

    # 2. how close anything comes to the line
    best = (None, None, None)
    y = start.y
    while y >= start.y - reach:
        p = Vector((s.x, y, s.z))
        for n, t in trees.items():
            hit = t.find_nearest(p, 0.6)
            if hit[0] is not None and (best[0] is None or hit[3] < best[0]):
                best = (hit[3], n, y)
        y -= 0.01
    info["clearance"] = None if best[0] is None else dict(distance=round(best[0], 4), part=best[1],
                                                           y=round(best[2], 3))
    if best[0] is not None and best[0] < _SIGHT_MIN_CLEAR[kind] and not crossings:
        problems.append(f"{best[1]} comes within {best[0]:.3f} of the sight line at y {best[2]:+.2f} "
                        f"(minimum {_SIGHT_MIN_CLEAR[kind]:.3f})")

    # 3. what kind of sight the geometry really is: open sky above the socket, or an enclosed see-through hole
    occ, x0, z0 = _silhouette([o for n, o in parts.items() if not (kind == "scope" and n == "Glow")], lo, hi)
    view = _see_through(occ, x0, z0, (s.x, s.z))
    info["endOn"] = view if isinstance(view, str) else "hole"

    if kind == "iron":
        if view != "open":
            problems.append("seen end-on the socket is not in open sky: " +
                            ("it is inside solid geometry" if view == "solid" else
                             "there is a closed frame around the line, so this is an optic, not iron sights"))
        # the rear sight: ears either side of the bore line at the socket's station, a notch between them
        pts = {"L": [], "C": [], "R": []}

        def note(x, yy, z):
            off = x - s.x
            pts["C" if abs(off) <= 0.008 else ("L" if off > 0 else "R")].append((abs(off), yy, z))
        for i in range(-7, 8):
            for j in range(-50, 51):
                o = Vector((s.x + j * 0.005, s.y + i * 0.01, hi[2] + 1.0))
                for t in solid.values():
                    loc = t.ray_cast(o, Vector((0, 0, -1)), hi[2] - lo[2] + 2.0)[0]
                    if loc is not None:
                        note(o.x, o.y, loc.z)
        for n, obj in parts.items():
            if n == "Glow":
                continue
            for v in obj.data.vertices:
                w = obj.matrix_world @ v.co
                if abs(w.y - s.y) <= 0.07 and abs(w.x - s.x) <= 0.25:
                    note(w.x, w.y, w.z)
        tops = {k: (max(p[2] for p in v) if v else None) for k, v in pts.items()}
        ears = [v for v in (tops["L"], tops["R"]) if v is not None]
        top = max(ears) if ears else None
        info["rearSightTop"] = None if top is None else round(top, 4)
        info["notchFloor"] = None if tops["C"] is None else round(tops["C"], 4)
        if tops["L"] is None or tops["R"] is None or abs(tops["L"] - tops["R"]) > 0.003:
            problems.append(f"the rear sight is not a pair of ears either side of the bore line (tops left "
                            f"{tops['L']}, right {tops['R']})")
        else:
            if tops["C"] is not None and top - tops["C"] < 0.03:
                problems.append(f"there is no notch on the bore line under the socket (ears {top:.3f}, between "
                                f"them {tops['C']:.3f}): this is not a rear sight")
            # each ear's top: how near the bore line it comes, and whether it stands at the socket's own station
            inner = {}
            for k in ("L", "R"):
                level = [p for p in pts[k] if p[2] >= top - 0.003]
                inner[k] = min(p[0] for p in level)
                if not (min(p[1] for p in level) - 1e-6 <= s.y <= max(p[1] for p in level) + 1e-6):
                    problems.append("the socket is not at the station of the rear sight's ears along Y")
            info["notchWidth"] = round(inner["L"] + inner["R"], 3)
            if max(inner.values()) > 0.15 or abs(inner["L"] - inner["R"]) > 0.01:
                problems.append(f"the rear sight's ears are not next to the bore line on both sides (inner edges "
                                f"{inner['L']:.3f} left, {inner['R']:.3f} right of it)")
        if top is not None and abs(s.z - (top + IRON_RISE)) > 0.003:
            problems.append(f"Sight z {s.z:.3f} is not {IRON_RISE} above the rear sight's top edge ({top:.3f})")
        # a front sight: ahead of the rear sight, the highest thing on the bore line stands level with the ears
        front = None
        yy = s.y - 0.15
        while yy >= lo[1]:
            for t in solid.values():
                loc = t.ray_cast(Vector((s.x, yy, hi[2] + 1.0)), Vector((0, 0, -1)), hi[2] - lo[2] + 2.0)[0]
                if loc is not None and (front is None or loc.z > front[0]):
                    front = (loc.z, yy)
            yy -= 0.01
        info["frontSightTop"] = None if front is None else round(front[0], 4)
        if top is not None and (front is None or front[0] < top - 0.003):
            problems.append("there is no front sight on the bore line level with the rear sight "
                            f"(highest point ahead {None if front is None else round(front[0], 3)}, ears {top:.3f})")
    else:
        wide = tall = None
        if view == "solid":
            problems.append("seen end-on the socket is behind solid geometry")
        elif view == "open":
            problems.append("there is no closed frame around the sight line: seen end-on the socket is in open sky")
        else:
            cx, cz = (view["x"][0] + view["x"][1]) / 2, (view["z"][0] + view["z"][1]) / 2
            wide, tall = view["x"][1] - view["x"][0], view["z"][1] - view["z"][0]
            info["window"] = dict(width=round(wide, 3), height=round(tall, 3), offX=round(s.x - cx, 4),
                                  offZ=round(s.z - cz, 4), open=round(view["fill"], 3))
            if abs(s.x - cx) > 0.004 or abs(s.z - cz) > 0.004:
                problems.append(f"Sight is not at the centre of the see-through opening: off by {s.x - cx:+.4f} in "
                                f"X and {s.z - cz:+.4f} in Z")
            if view["fill"] < 0.97:
                problems.append(f"only {view['fill'] * 100:.0f}% of the window's {wide:.3f} x {tall:.3f} rectangle is "
                                f"open: something covers part of it")

        # the frame's walls at the socket, and how far along Y all four of them run
        def walls(p):
            out = []
            for d in ((1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1)):
                ds = [t.ray_cast(p, Vector(d), 0.6)[3] for t in solid.values()]
                ds = [v for v in ds if v is not None]
                out.append(round(min(ds), 4) if ds else None)
            return out
        w = walls(s)
        info["opening"] = dict(left=w[0], right=w[1], up=w[2], down=w[3])
        if None in w:
            missing = [n for n, v in zip(("left", "right", "up", "down"), w) if v is None]
            problems.append(f"Sight is not inside the optic's frame: no wall {', '.join(missing)}")
        else:
            if wide is not None and (abs(w[0] + w[1] - wide) > 0.012 or abs(w[2] + w[3] - tall) > 0.012):
                problems.append(f"the see-through opening ({wide:.3f} x {tall:.3f}) is not the frame's opening at "
                                f"the socket ({w[0] + w[1]:.3f} x {w[2] + w[3]:.3f}): something narrows the window "
                                f"or the walls do not close around it")

            def edge(sign):
                yy = s.y
                for step in (0.01, 0.001):
                    while abs(yy - s.y) < 3.0 and None not in walls(Vector((s.x, yy + sign * step, s.z))):
                        yy += sign * step
                return yy
            run = (edge(-1.0), edge(1.0))
            info["frameY"] = [round(run[0], 3), round(run[1], 3)]
            if kind == "optic" and abs(s.y - (run[0] + run[1]) / 2) > 0.01:
                problems.append(f"Sight y {s.y:+.3f} is not mid-way along the frame (y {run[0]:+.3f} to {run[1]:+.3f})")
    return info, problems


def _support_inside(gun, parts, held, s, g):
    """Support inside a vertical foregrip, like Grip inside the pistol grip: walls of the held part on all four
    sides of it within 0.2 (it is inside a grip that thin), ahead of the Grip by 0.5 to 2.2."""
    problems = []
    if abs(s.x - g.x) > 1e-6:
        problems.append(f"Support x {s.x:+.4f} is off the centre line")
    best = None
    for n in held:
        if n not in parts:
            continue
        t = _bvh(parts[n])
        dists = []
        for d in (Vector((1, 0, 0)), Vector((-1, 0, 0)), Vector((0, 1, 0)), Vector((0, -1, 0))):
            hit = t.ray_cast(s, d, 0.2)
            dists.append(hit[3] if hit[0] is not None and hit[1].dot(d) > 0 else None)
        if None not in dists:
            best = (min(dists), n)
            break
    if best is None:
        return None, None, problems + [f"Support is not inside a grip of {' or '.join(held)} (walls on all four "
                                       f"sides within 0.2)"]
    ahead, dist = g.y - s.y, (s - g).length
    if not (0.5 <= ahead <= 2.2 and dist <= 2.2):
        problems.append(f"Support is {ahead:+.2f} ahead of the Grip ({dist:.2f} away): not where a left arm holds "
                        f"a long gun")
    return round(best[0], 4), best[1], problems


def check_support(gun, parts, support_part=None, cup=False, face="under"):
    """The game centres the first-person hand block on Support and pulls the third-person palm onto it, so the
    socket is the palm's contact point on the part the left hand holds. `face` says which surface the palm is on:
    "under" (the underside of a handguard, a Pump, or a sidearm's mag base plate) or "front" (the front strap of a
    sidearm's grip, under the trigger guard). Measured on the meshes:
      - Support is on the centre line (same x as Grip);
      - from the socket toward that face (down, or forward along -Y), the held part's surface is within 0.03 and
        faces that way, and behind the socket there is at least 0.05 of the part (the palm is on that face, not on
        another one or in a side wall);
      - it is where an arm can hold it: ahead of the Grip by 0.5 to 2.2 on a long gun, within 0.8 of the Grip for
        the sidearm's cupped hold.
    Returns (gap, held part, problems)."""
    held = [support_part] if support_part else (["Mag", "Body"] if cup else ["Body"])
    s = Vector(gun.sockets["Support"])
    g = Vector(gun.sockets["Grip"])
    problems = []
    if face not in ("under", "front", "inside"):
        return None, None, [f"SUPPORT_FACE {face!r} is not 'under', 'front' or 'inside'"]
    if face == "inside":
        return _support_inside(gun, parts, held, s, g)
    d = Vector((0, 0, -1)) if face == "under" else Vector((0, -1, 0))
    label = "underside" if face == "under" else "front"
    if abs(s.x - g.x) > 1e-6:
        problems.append(f"Support x {s.x:+.4f} is off the centre line")
    best = None
    for n in held:
        if n not in parts:
            continue
        t = _bvh(parts[n])
        out = t.ray_cast(s, d, 1.0)
        back = t.ray_cast(s, -d, 3.0)
        if out[0] is not None and (best is None or out[3] < best[0]):
            best = (out[3], n, out[1].dot(d), back[3])
    if best is None:
        return None, None, problems + [f"there is no {label} surface of {' or '.join(held)} next to Support"]
    gap, name, facing, behind = best
    if gap > SUPPORT_MAX_GAP:
        problems.append(f"Support is {gap:.3f} from the {label} of {name} (at most {SUPPORT_MAX_GAP}): a hand "
                        f"centred on the socket would not be holding it")
    if facing < 0.7:
        problems.append(f"the surface of {name} next to Support does not face {'down' if face == 'under' else 'forward'} "
                        f"({facing:+.2f}): this is not its {label}")
    if behind is None or behind < 0.05:
        problems.append(f"there is less than 0.05 of {name} behind Support: the socket is not on its {label}")
    ahead, dist = g.y - s.y, (s - g).length
    if cup:
        if dist > 0.8:
            problems.append(f"Support is {dist:.2f} from the Grip: too far for the sidearm's cupped hold")
    elif not (0.5 <= ahead <= 2.2 and dist <= 2.2):
        problems.append(f"Support is {ahead:+.2f} ahead of the Grip ({dist:.2f} away): not where a left arm holds "
                        f"a long gun")
    return round(gap, 4), name, problems


# ----------------------------------------------------------------------------------------------------------------------
# Export, rig.json, verification
# ----------------------------------------------------------------------------------------------------------------------
def export_glb(path, objects):
    path.parent.mkdir(parents=True, exist_ok=True)
    for o in bpy.context.scene.objects:
        o.select_set(False)
    for o in objects:
        o.hide_set(False)
        o.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    res = bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
        export_cameras=False, export_lights=False, export_extras=False, export_animations=False,
        export_materials="EXPORT", export_image_format="AUTO", export_tangents=False)
    if "FINISHED" not in res:
        raise RuntimeError(f"glTF export failed: {path}")
    for o in objects:
        o.select_set(False)


def verify_glb(path, rig):
    """Re-import the GLB and check part names, triangle counts, pivots/bounds (origin still the Grip), textures."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    new = [o for o in bpy.data.objects if o not in before]
    errors = []
    meshes = {o.name.split(".")[0]: o for o in new if o.type == "MESH"}
    extra = [o.name for o in new if o.type != "MESH"]
    if extra:
        errors.append(f"non-mesh objects in the GLB: {extra}")
    if set(meshes) != set(rig["parts"]):
        errors.append(f"part names {sorted(meshes)} != rig.json {sorted(rig['parts'])}")
    for name, spec in rig["parts"].items():
        o = meshes.get(name)
        if o is None:
            continue
        tris = tri_count(o.data)
        if tris != spec["tris"]:
            errors.append(f"{name}: {tris} tris in GLB, {spec['tris']} in rig.json")
        if (Vector(o.matrix_world.translation) - Vector(spec["pivot"])).length > 1e-3:
            errors.append(f"{name}: pivot {tuple(round(v, 4) for v in o.matrix_world.translation)} != {spec['pivot']}")
        lo, hi = world_bbox(o)
        if max(abs(a - b) for a, b in zip(lo + hi, spec["bboxMin"] + spec["bboxMax"])) > 2e-3:
            errors.append(f"{name}: bounds {lo}..{hi} != rig.json {spec['bboxMin']}..{spec['bboxMax']}")
        if "material" in spec:
            imgs = [n.image for m in o.data.materials if m for n in m.node_tree.nodes
                    if n.type == "TEX_IMAGE" and n.image]
            if len(imgs) < 3:
                errors.append(f"{name}: {len(imgs)} textures came through, expected 3")
            elif max(imgs[0].size) > 1024:
                errors.append(f"{name}: texture larger than 1024 px")
            if not o.data.uv_layers:
                errors.append(f"{name}: no UVs")
    for o in new:
        data = o.data
        bpy.data.objects.remove(o)
        if isinstance(data, bpy.types.Mesh):
            bpy.data.meshes.remove(data)
    return errors


def write_rig(path, rig):
    path.write_text(json.dumps(rig, indent=2) + "\n", encoding="utf-8")


# ----------------------------------------------------------------------------------------------------------------------
# Cycles renders (CPU only: three lanes share this machine's integrated GPU)
# ----------------------------------------------------------------------------------------------------------------------
def setup_cycles(scene, samples=48):
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_adaptive_sampling = True
    scene.cycles.use_denoising = True
    try:
        scene.cycles.denoiser = "OPENIMAGEDENOISE"
    except TypeError:
        pass
    scene.cycles.max_bounces = 4
    scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "Standard"
    try:
        scene.view_settings.look = "None"
    except TypeError:
        pass
    scene.render.image_settings.file_format = "PNG"
    world = bpy.data.worlds.new("WPN_World")
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.72, 0.73, 0.75, 1.0)
    bg.inputs["Strength"].default_value = 0.85
    scene.world = world


def add_lights(collection):
    for name, loc, energy, size, rgb in (("Key", (4.0, -5.0, 6.0), 900.0, 5.0, (1.0, 0.97, 0.93)),
                                         ("Fill", (-5.0, -2.0, 2.5), 250.0, 6.0, (0.9, 0.94, 1.0)),
                                         ("Rim", (-1.0, 5.0, 4.0), 500.0, 4.0, (1.0, 1.0, 1.0))):
        d = bpy.data.lights.new(name, "AREA")
        d.energy, d.size, d.color = energy, size, rgb
        o = bpy.data.objects.new(name, d)
        o.location = loc
        o.rotation_euler = (Vector((0, -0.5, 0.2)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        collection.objects.link(o)


def camera(collection, name, location, target, ortho=None, lens=70.0, rotation=None):
    d = bpy.data.cameras.new(name)
    if ortho:
        d.type, d.ortho_scale = "ORTHO", ortho
    else:
        d.lens = lens
    d.clip_start, d.clip_end = 0.05, 200.0
    o = bpy.data.objects.new(name, d)
    o.location = location
    if rotation is not None:
        o.rotation_euler = rotation
    else:
        o.rotation_euler = (Vector(target) - Vector(location)).to_track_quat("-Z", "Y").to_euler()
    collection.objects.link(o)
    return o


def render(scene, cam, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    scene.camera = cam
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)
