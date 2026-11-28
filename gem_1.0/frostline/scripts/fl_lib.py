"""FROSTLINE - core helpers (Blender 5.2, headless).

Mesh building (bmesh with per-face material roles), bevels, box UVs, scene reset, collections.
1 Blender unit = 1 Roblox stud, +Z up, module fronts face -Y, origins bottom-centre.
"""
import math
import random

import bmesh
import bpy
from mathutils import Matrix, Vector, noise

UV_STUDS = 8.0  # 1 UV unit = 8 studs for box-projected tiling textures


# --------------------------------------------------------------------------- scene

def reset_scene():
    """Empty the startup scene in-process (never read_factory_settings: it wipes user prefs/add-ons)."""
    scene = bpy.context.scene
    for ob in list(bpy.data.objects):
        bpy.data.objects.remove(ob, do_unlink=True)
    for coll in list(bpy.data.collections):
        bpy.data.collections.remove(coll)
    for block in (bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.cameras,
                  bpy.data.lights, bpy.data.curves, bpy.data.node_groups, bpy.data.textures):
        for item in list(block):
            try:
                block.remove(item)
            except Exception:
                pass
    for w in list(bpy.data.worlds):
        bpy.data.worlds.remove(w)
    scene.world = bpy.data.worlds.new("FL_World")
    return scene


def collection(name, parent=None):
    coll = bpy.data.collections.get(name)
    if coll is None:
        coll = bpy.data.collections.new(name)
        (parent or bpy.context.scene.collection).children.link(coll)
    return coll


# --------------------------------------------------------------------------- mesh builder

class MB:
    """Accumulates bmesh geometry with material roles. Call .obj() to emit a mesh object."""

    def __init__(self):
        self.bm = bmesh.new()
        self.roles = []

    def mi(self, role):
        if role not in self.roles:
            self.roles.append(role)
        return self.roles.index(role)

    # -- low level -------------------------------------------------------
    def _merge(self, src, role, matrix=None):
        idx = self.mi(role)
        vmap = {}
        for v in src.verts:
            co = v.co if matrix is None else matrix @ v.co
            vmap[v] = self.bm.verts.new(co)
        uv_src = src.loops.layers.uv.active
        uv_dst = self.bm.loops.layers.uv.verify() if uv_src else None
        for f in src.faces:
            try:
                nf = self.bm.faces.new([vmap[v] for v in f.verts])
            except ValueError:
                continue
            nf.material_index = idx
            nf.smooth = f.smooth
            if uv_src:
                for l_new, l_old in zip(nf.loops, f.loops):
                    l_new[uv_dst].uv = l_old[uv_src].uv
        src.free()

    @staticmethod
    def _bevel(bm, width, segs=1, only_vertical=False):
        if width <= 0:
            return
        edges = bm.edges[:]
        if only_vertical:
            edges = [e for e in edges if abs((e.verts[0].co - e.verts[1].co).normalized().z) > 0.99]
        bmesh.ops.bevel(bm, geom=edges, offset=width, offset_type='OFFSET', segments=segs,
                        profile=0.5, affect='EDGES', clamp_overlap=True)

    # -- primitives ------------------------------------------------------
    def box(self, x0, y0, z0, x1, y1, z1, role, bevel=0.0, segs=1, matrix=None, vbevel=False, smooth=False):
        bm = bmesh.new()
        bmesh.ops.create_cube(bm, size=1.0)
        sx, sy, sz = (x1 - x0), (y1 - y0), (z1 - z0)
        for v in bm.verts:
            v.co = Vector((x0 + (v.co.x + 0.5) * sx, y0 + (v.co.y + 0.5) * sy, z0 + (v.co.z + 0.5) * sz))
        b = min(bevel, sx * 0.45, sy * 0.45, sz * 0.45)
        self._bevel(bm, b, segs, only_vertical=vbevel)
        if smooth:
            for f in bm.faces:
                f.smooth = True
        self._merge(bm, role, matrix)

    def cbox(self, cx, cy, z0, w, d, h, role, **kw):
        self.box(cx - w / 2, cy - d / 2, z0, cx + w / 2, cy + d / 2, z0 + h, role, **kw)

    def cyl(self, p0, p1, r, role, segs=12, r1=None, cap=True, bevel=0.0, smooth=True):
        """Cylinder (or cone if r1) from point p0 to p1."""
        p0, p1 = Vector(p0), Vector(p1)
        axis = p1 - p0
        length = axis.length
        bm = bmesh.new()
        bmesh.ops.create_cone(bm, cap_ends=cap, cap_tris=False, segments=segs,
                              radius1=r, radius2=(r if r1 is None else r1), depth=length)
        if bevel > 0 and cap:
            bm.normal_update()
            ring = [e for e in bm.edges if len(e.link_faces) == 2 and
                    any(abs(fc.normal.z) > 0.9 for fc in e.link_faces) and
                    any(abs(fc.normal.z) < 0.5 for fc in e.link_faces)]
            bmesh.ops.bevel(bm, geom=ring, offset=bevel, offset_type='OFFSET', segments=1,
                            profile=0.5, affect='EDGES', clamp_overlap=True)
        bm.normal_update()
        for f in bm.faces:
            f.smooth = smooth and abs(f.normal.z) < 0.9
        rot = Vector((0, 0, 1)).rotation_difference(axis.normalized()).to_matrix().to_4x4()
        m = Matrix.Translation((p0 + p1) / 2) @ rot
        self._merge(bm, role, m)

    def sphere(self, c, r, role, segs=12, rings=8, scale=(1, 1, 1), cut_below=None, smooth=True):
        bm = bmesh.new()
        bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=r)
        if cut_below is not None:
            # remove geometry below local z (before scaling): keeps a dome
            bmesh.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], dist=1e-4,
                                   plane_co=(0, 0, cut_below), plane_no=(0, 0, 1), clear_inner=True)
            edges = [e for e in bm.edges if e.is_boundary]
            if edges:
                bmesh.ops.holes_fill(bm, edges=edges, sides=0)
        for f in bm.faces:
            f.smooth = smooth
        m = Matrix.Translation(c) @ Matrix.Diagonal((*scale, 1))
        self._merge(bm, role, m)

    def poly_extrude(self, pts2d, z0, z1, role, plane='XZ', offset=0.0, bevel=0.0):
        """Extrude a 2D polygon. plane='XZ' -> polygon in X/Z, extruded along +Y from offset by (z1-z0)."""
        bm = bmesh.new()
        n = len(pts2d)
        if plane == 'XZ':
            a = [bm.verts.new((p[0], z0, p[1])) for p in pts2d]
            b = [bm.verts.new((p[0], z1, p[1])) for p in pts2d]
        elif plane == 'YZ':
            a = [bm.verts.new((z0, p[0], p[1])) for p in pts2d]
            b = [bm.verts.new((z1, p[0], p[1])) for p in pts2d]
        else:  # XY, extrude along Z
            a = [bm.verts.new((p[0], p[1], z0)) for p in pts2d]
            b = [bm.verts.new((p[0], p[1], z1)) for p in pts2d]
        bm.faces.new(a[::-1])
        bm.faces.new(b)
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        if bevel > 0:
            self._bevel(bm, bevel)
        self._merge(bm, role)

    def tube_path(self, pts, r, role, segs=10, closed=False):
        """Swept circle along a polyline (pipes). Joints are mitred by averaging directions."""
        pts = [Vector(p) for p in pts]
        bm = bmesh.new()
        rings = []
        for i, p in enumerate(pts):
            if i == 0:
                d = (pts[1] - p).normalized()
            elif i == len(pts) - 1:
                d = (p - pts[i - 1]).normalized()
            else:
                d = ((pts[i + 1] - p).normalized() + (p - pts[i - 1]).normalized()).normalized()
            q = Vector((0, 0, 1)).rotation_difference(d)
            ring = []
            for k in range(segs):
                a = 2 * math.pi * k / segs
                ring.append(bm.verts.new(p + q @ Vector((math.cos(a) * r, math.sin(a) * r, 0))))
            rings.append(ring)
        for i in range(len(rings) - 1):
            for k in range(segs):
                k2 = (k + 1) % segs
                f = bm.faces.new((rings[i][k], rings[i][k2], rings[i + 1][k2], rings[i + 1][k]))
                f.smooth = True
        if not closed:
            bm.faces.new(rings[0][::-1])
            bm.faces.new(rings[-1])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        self._merge(bm, role)

    def heightfield(self, x0, y0, x1, y1, nx, ny, f, zbot, role, matrix=None):
        """Grid top surface z=f(x,y) closed with a skirt down to zbot and a flat bottom."""
        bm = bmesh.new()
        grid = []
        for j in range(ny + 1):
            row = []
            for i in range(nx + 1):
                x = x0 + (x1 - x0) * i / nx
                y = y0 + (y1 - y0) * j / ny
                row.append(bm.verts.new((x, y, f(x, y))))
            grid.append(row)
        for j in range(ny):
            for i in range(nx):
                fc = bm.faces.new((grid[j][i], grid[j][i + 1], grid[j + 1][i + 1], grid[j + 1][i]))
                fc.smooth = True
        if zbot is not None:
            ring = ([grid[0][i] for i in range(nx + 1)] + [grid[j][nx] for j in range(1, ny + 1)] +
                    [grid[ny][i] for i in range(nx - 1, -1, -1)] + [grid[j][0] for j in range(ny - 1, 0, -1)])
            bot = [bm.verts.new((v.co.x, v.co.y, zbot)) for v in ring]
            n = len(ring)
            for k in range(n):
                k2 = (k + 1) % n
                bm.faces.new((ring[k2], ring[k], bot[k], bot[k2]))
            bm.faces.new(bot)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
        self._merge(bm, role, matrix)

    def pillow(self, x0, y0, x1, y1, z, t, overhang=0.3, res=1.0, seed=0.0, role="Snow", droop=0.25, lump=0.15):
        """Rounded snow cap sitting on rect [x0,x1]x[y0,y1] at height z, thickness t, soft overhanging lip."""
        ox0, oy0, ox1, oy1 = x0 - overhang, y0 - overhang, x1 + overhang, y1 + overhang
        nx = max(2, int(round((ox1 - ox0) / res)))
        ny = max(2, int(round((oy1 - oy0) / res)))
        rr = max(t * 1.3, 0.3)

        def f(x, y):
            d = min(x - ox0, ox1 - x, y - oy0, oy1 - y)
            s = min(1.0, max(0.0, d / rr))
            s = s * s * (3 - 2 * s)
            h = t * (0.12 + 0.88 * s)
            h += lump * t * fbm(x * 0.15, y * 0.15, 2, seed)
            outside = max(x0 - x, x - x1, y0 - y, y - y1, 0.0)
            return z + h - droop * t * min(1.0, outside / max(overhang, 1e-3)) ** 1.5

        self.heightfield(ox0, oy0, ox1, oy1, nx, ny, f, z - 0.08, role)

    def text(self, body, size, depth, role, matrix):
        cu = bpy.data.curves.new("tmp_txt", 'FONT')
        cu.body = body
        cu.size = size
        cu.extrude = depth
        cu.align_x = 'CENTER'
        cu.align_y = 'CENTER'
        ob = bpy.data.objects.new("tmp_txt", cu)
        bpy.context.scene.collection.objects.link(ob)
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(ob.evaluated_get(dg))
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-4)
        rot = Matrix.Rotation(math.radians(90), 4, 'X')
        self._merge(bm, role, matrix @ rot)
        bpy.data.objects.remove(ob)
        bpy.data.curves.remove(cu)
        bpy.data.meshes.remove(me)

    def add_mb(self, other, matrix=None):
        """Merge another MB (keeps roles)."""
        for f in other.bm.faces:
            pass
        src = other.bm.copy()
        role_by_idx = list(other.roles)
        # merge per role
        for ri, role in enumerate(role_by_idx):
            sub = src.copy()
            bmesh.ops.delete(sub, geom=[f for f in sub.faces if f.material_index != ri], context='FACES')
            self._merge(sub, role, matrix)
        src.free()

    # -- emit -------------------------------------------------------------
    def obj(self, name, coll=None, uv=True, uv_scale=UV_STUDS, sharp_angle=35.0, keep_uv=False):
        from fl_materials import mat
        bm = self.bm
        bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-5)
        if uv and not keep_uv:
            box_uv(bm, uv_scale)
        me = bpy.data.meshes.new(name)
        bm.to_mesh(me)
        bm.free()
        for r in self.roles:
            me.materials.append(mat(r))
        try:
            me.set_sharp_from_angle(angle=math.radians(sharp_angle))
        except Exception:
            pass
        if "Snow" in self.roles and "sharp_edge" in me.attributes:
            si = self.roles.index("Snow")
            hard = set()
            for p in me.polygons:
                if p.material_index != si:
                    hard.update(p.edge_keys)
            att = me.attributes["sharp_edge"].data
            for e in me.edges:
                if e.key not in hard:
                    att[e.index].value = False
        ob = bpy.data.objects.new(name, me)
        (coll or bpy.context.scene.collection).objects.link(ob)
        return ob


def box_uv(bm, scale=UV_STUDS):
    uvl = bm.loops.layers.uv.verify()
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for l in f.loops:
            co = l.vert.co
            if az >= ax and az >= ay:
                u, v = co.x, co.y
            elif ax >= ay:
                u, v = co.y * (1 if n.x > 0 else -1), co.z
            else:
                u, v = co.x * (-1 if n.y > 0 else 1), co.z
            l[uvl].uv = (u / scale, v / scale)


# --------------------------------------------------------------------------- object helpers

def instance(src, name, loc=(0, 0, 0), rot_z=0.0, coll=None, scale=1.0):
    """Linked duplicate (shares mesh data) - reuse meshes."""
    ob = bpy.data.objects.new(name, src.data)
    ob.location = loc
    ob.rotation_euler = (0, 0, math.radians(rot_z))
    if scale != 1.0:
        ob.scale = (scale, scale, scale) if not isinstance(scale, tuple) else scale
    (coll or bpy.context.scene.collection).objects.link(ob)
    return ob


def rng(seed):
    return random.Random(seed)


def fbm(x, y, octaves=4, seed=0.0):
    v, amp, f = 0.0, 1.0, 1.0
    for _ in range(octaves):
        v += amp * noise.noise(Vector((x * f + seed, y * f - seed, seed * 0.37)))
        amp *= 0.5
        f *= 2.0
    return v
