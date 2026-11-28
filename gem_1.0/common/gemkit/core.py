"""Geometry kit: build one modular asset as one bmesh per material, then turn it into Roblox-ready mesh objects.

A module is described by a builder function `build(k)` that calls primitives on a Kit:

    k.box("Concrete", (-4, 4), (0, 1), (0, 12), bevel=0.1)       # axis-aligned box from ranges, chamfered
    with k.xf(loc=(0, 0, 12), rot_z=90):                          # transform stack for sub-assemblies
        k.cyl("DarkMetal", (0, 0, 0), "x", 0.3, 6)
    k.col_box((-4, 4), (0, 1), (0, 12))                           # simplified collision (exported as _Collision)

Every face gets box-projected UVs at the material's texel scale (MATERIALS[name]["tile"] studs per UV unit), except
materials listed with uv="explicit" (sign atlas), whose faces carry the UVs given to k.quad().
"""

import math
from contextlib import contextmanager

import bmesh
import bpy
from mathutils import Matrix, Vector

EPS = 1e-6
_HEX_FACES = ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7))
_AXIS_ROT = {
    "x": Matrix.Rotation(math.radians(90.0), 4, "Y"),
    "y": Matrix.Rotation(math.radians(-90.0), 4, "X"),
    "z": Matrix.Identity(4),
}
_AXIS_VEC = {"x": Vector((1, 0, 0)), "y": Vector((0, 1, 0)), "z": Vector((0, 0, 1))}

LOG_PREFIX = ["gem"]


def log(msg):
    print(f"[{LOG_PREFIX[0]}] {msg}", flush=True)


# ----------------------------------------------------------------------------------------------------------------------
# Scene
# ----------------------------------------------------------------------------------------------------------------------
_PURGE = ("objects", "collections", "meshes", "curves", "metaballs", "lattices", "armatures", "cameras", "lights",
          "lightprobes", "speakers", "volumes", "pointclouds", "hair_curves", "grease_pencils", "materials", "textures",
          "images", "node_groups", "worlds", "actions", "particles", "texts", "cache_files", "movieclips", "masks",
          "sounds", "fonts")


def reset_scene():
    """Empty the startup scene in-process. Never bpy.ops.wm.read_factory_settings(): that resets preferences and
    can uninstall the user's extensions (blender_mcp). Refuses to run in an interactive session."""
    if not bpy.app.background:
        raise RuntimeError("run this build headless: blender --background --python-exit-code 1 --python <script>")
    scene = bpy.context.scene
    for other in list(bpy.data.scenes):
        if other != scene:
            bpy.data.scenes.remove(other)
    for attr in _PURGE:
        blocks = getattr(bpy.data, attr, None)
        if blocks is None:
            continue
        for b in list(blocks):
            try:
                blocks.remove(b)
            except (RuntimeError, ReferenceError):
                pass
    scene.unit_settings.system = "NONE"
    bpy.context.view_layer.update()
    return scene


def new_collection(name, parent=None):
    coll = bpy.data.collections.get(name) or bpy.data.collections.new(name)
    parent = parent or bpy.context.scene.collection
    if coll.name not in parent.children:
        parent.children.link(coll)
    return coll


# ----------------------------------------------------------------------------------------------------------------------
# Kit
# ----------------------------------------------------------------------------------------------------------------------
class Kit:
    """Accumulates one module: role (material) -> bmesh, in module space, plus collision boxes."""

    def __init__(self, name, materials):
        self.name = name
        self.materials = materials          # name -> spec dict (needs "tile", optional "uv")
        self.layers = {}
        self.collision = bmesh.new()
        self._stack = [Matrix.Identity(4)]
        self.anchors = []                   # (kind, Vector, dict) e.g. lights, for the Roblox layout

    # -- transform stack ------------------------------------------------------------------------------------------
    @property
    def M(self):
        return self._stack[-1]

    @contextmanager
    def xf(self, loc=(0, 0, 0), rot_z=0.0, rot_x=0.0, rot_y=0.0, scale=None):
        m = Matrix.Translation(Vector(loc))
        if rot_z:
            m = m @ Matrix.Rotation(math.radians(rot_z), 4, "Z")
        if rot_y:
            m = m @ Matrix.Rotation(math.radians(rot_y), 4, "Y")
        if rot_x:
            m = m @ Matrix.Rotation(math.radians(rot_x), 4, "X")
        if scale is not None:
            m = m @ Matrix.Diagonal(Vector(scale).to_4d())
        self._stack.append(self.M @ m)
        try:
            yield
        finally:
            self._stack.pop()

    def bm(self, role):
        if role not in self.materials:
            raise ValueError(f"{self.name}: unknown material {role!r}")
        if role not in self.layers:
            self.layers[role] = bmesh.new()
        return self.layers[role]

    def anchor(self, tag, pos, **data):
        """Named point in module space (e.g. tag "light" with kind/color/range) exported with every placement."""
        self.anchors.append((tag, self.M @ Vector(pos), data))

    # -- internal -------------------------------------------------------------------------------------------------
    def _append(self, dst, src, smooth_axis=None):
        """Copy scratch bmesh `src` into `dst` through the current matrix, in canonical (deterministic) order."""
        m = self.M
        flip = m.to_3x3().determinant() < 0
        order = sorted(src.verts, key=lambda v: (round(v.co.x, 5), round(v.co.y, 5), round(v.co.z, 5)))
        index = {v: i for i, v in enumerate(order)}
        polys = []
        for f in src.faces:
            ids = [index[v] for v in f.verts]
            s = ids.index(min(ids))
            ids = ids[s:] + ids[:s]
            if flip:
                ids = [ids[0]] + ids[1:][::-1]
            polys.append((ids, f.smooth))
        polys.sort(key=lambda p: p[0])
        nv = [dst.verts.new(m @ v.co) for v in order]
        for ids, smooth in polys:
            try:
                dst.faces.new([nv[i] for i in ids]).smooth = smooth
            except ValueError:
                pass  # duplicate face (degenerate input) - skip

    @staticmethod
    def _hexa(tmp, corners):
        vs = [tmp.verts.new(c) for c in corners]
        return [tmp.faces.new([vs[i] for i in f]) for f in _HEX_FACES]

    # -- primitives -----------------------------------------------------------------------------------------------
    def box(self, role, x, y, z, bevel=0.0, seg=1, axes="xyz"):
        """Axis-aligned (in the current frame) box from (min, max) ranges; `bevel` chamfers edges parallel to
        the listed axes, cutting inward (bounding box unchanged)."""
        (x0, x1), (y0, y1), (z0, z1) = sorted(x), sorted(y), sorted(z)
        dims = {"x": x1 - x0, "y": y1 - y0, "z": z1 - z0}
        if min(dims.values()) <= EPS:
            raise ValueError(f"{self.name}: degenerate box {x} {y} {z}")
        corners = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                   (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        tmp = bmesh.new()
        faces = self._hexa(tmp, corners)
        if bevel > 0.0:
            relevant = {d for a in axes for d in "xyz" if d != a}
            off = min(bevel, 0.45 * min(dims[d] for d in relevant)) if relevant else 0
            edges, seen = [], set()
            for f in faces:
                for e in f.edges:
                    if e in seen:
                        continue
                    seen.add(e)
                    d = e.verts[1].co - e.verts[0].co
                    ax = "x" if abs(d.x) > EPS else ("y" if abs(d.y) > EPS else "z")
                    if ax in axes:
                        edges.append(e)
            if edges and off > 0:
                bmesh.ops.bevel(tmp, geom=edges, offset=off, offset_type="OFFSET", segments=seg, profile=0.5,
                                affect="EDGES", clamp_overlap=True)
                if seg > 1:
                    for f in tmp.faces:
                        f.smooth = False
        self._append(self.bm(role), tmp)
        tmp.free()

    def boxc(self, role, center, size, bevel=0.0, seg=1, axes="xyz"):
        """Box from center + size."""
        c, s = center, size
        self.box(role, (c[0] - s[0] / 2, c[0] + s[0] / 2), (c[1] - s[1] / 2, c[1] + s[1] / 2),
                 (c[2] - s[2] / 2, c[2] + s[2] / 2), bevel=bevel, seg=seg, axes=axes)

    def hexa(self, role, corners):
        tmp = bmesh.new()
        self._hexa(tmp, corners)
        self._append(self.bm(role), tmp)
        tmp.free()

    def cyl(self, role, center, axis, radius, length, seg=12, smooth=True, r2=None, caps=True):
        """Cylinder (or cone when r2 is given) along local axis, centered at `center`."""
        tmp = bmesh.new()
        mat = Matrix.Translation(Vector(center)) @ _AXIS_ROT[axis]
        bmesh.ops.create_cone(tmp, cap_ends=caps, cap_tris=False, segments=seg, radius1=radius,
                              radius2=radius if r2 is None else r2, depth=length, matrix=mat)
        av = _AXIS_VEC[axis]
        for f in tmp.faces:
            f.normal_update()
            f.smooth = smooth and abs(f.normal.dot(av)) < 0.7
        self._append(self.bm(role), tmp)
        tmp.free()

    def cyl_between(self, role, p0, p1, radius, seg=8, smooth=True):
        """Cylinder from point p0 to p1 (any direction)."""
        p0, p1 = Vector(p0), Vector(p1)
        d = p1 - p0
        L = d.length
        if L < EPS:
            return
        q = Vector((0, 0, 1)).rotation_difference(d.normalized())
        tmp = bmesh.new()
        mat = Matrix.Translation((p0 + p1) / 2) @ q.to_matrix().to_4x4()
        bmesh.ops.create_cone(tmp, cap_ends=True, cap_tris=False, segments=seg, radius1=radius, radius2=radius,
                              depth=L, matrix=mat)
        dn = d.normalized()
        for f in tmp.faces:
            f.normal_update()
            f.smooth = smooth and abs(f.normal.dot(dn)) < 0.7
        self._append(self.bm(role), tmp)
        tmp.free()

    def beam_between(self, role, p0, p1, w, h, up=(0, 0, 1)):
        """Rectangular beam (w across, h along `up`) from p0 to p1 - for bracing, ramps, stair stringers."""
        p0, p1 = Vector(p0), Vector(p1)
        d = (p1 - p0)
        if d.length < EPS:
            return
        fwd = d.normalized()
        upv = Vector(up)
        side = fwd.cross(upv)
        if side.length < 1e-4:
            side = fwd.cross(Vector((1, 0, 0)))
        side.normalize()
        upn = side.cross(fwd).normalized()
        hw, hh = side * (w / 2), upn * (h / 2)
        cs = [p0 - hw - hh, p0 + hw - hh, p1 + hw - hh, p1 - hw - hh,
              p0 - hw + hh, p0 + hw + hh, p1 + hw + hh, p1 - hw + hh]
        tmp = bmesh.new()
        self._hexa(tmp, cs)
        self._fix_orientation(tmp)
        self._append(self.bm(role), tmp)
        tmp.free()

    @staticmethod
    def _fix_orientation(tmp):
        tmp.normal_update()
        c = sum((v.co for v in tmp.verts), Vector()) / max(1, len(tmp.verts))
        vol = 0.0
        for f in tmp.faces:
            cos = [v.co - c for v in f.verts]
            for i in range(1, len(cos) - 1):
                vol += cos[0].dot(cos[i].cross(cos[i + 1]))
        if vol < 0:
            bmesh.ops.reverse_faces(tmp, faces=list(tmp.faces))

    def prism(self, role, pts, axis, a0, a1, smooth=False):
        """Extrude closed 2D polygon pts along axis from a0 to a1. pts are (y,z) for 'x', (x,z) for 'y', (x,y) for
        'z'. Concave outlines OK (caps are n-gons)."""
        pts = [tuple(p) for p in pts]
        a0, a1 = sorted((a0, a1))
        area = sum(u0 * v1 - u1 * v0 for (u0, v0), (u1, v1) in zip(pts, pts[1:] + pts[:1]))
        if area < 0.0:
            pts.reverse()

        def to3(u, v, w):
            return (w, u, v) if axis == "x" else ((u, w, v) if axis == "y" else (u, v, w))

        tmp = bmesh.new()
        bot = [tmp.verts.new(to3(u, v, a0)) for u, v in pts]
        top = [tmp.verts.new(to3(u, v, a1)) for u, v in pts]
        faces = [tmp.faces.new(top), tmp.faces.new(bot[::-1])]
        for j in range(len(pts)):
            k = (j + 1) % len(pts)
            faces.append(tmp.faces.new((bot[j], bot[k], top[k], top[j])))
        if axis == "y":
            bmesh.ops.reverse_faces(tmp, faces=faces)
        for f in faces:
            f.smooth = smooth
        self._append(self.bm(role), tmp)
        tmp.free()

    def lathe(self, role, cx, cy, profile, seg=12, smooth=True, z0=0.0):
        """Revolve (radius, z) profile around a vertical axis at (cx, cy). r=0 -> pole; ends capped."""
        tmp = bmesh.new()
        angs = [2 * math.pi * i / seg for i in range(seg)]
        rings = []
        for r, z in profile:
            if r <= EPS:
                rings.append([tmp.verts.new((cx, cy, z0 + z))])
            else:
                rings.append([tmp.verts.new((cx + r * math.cos(t), cy + r * math.sin(t), z0 + z)) for t in angs])
        faces = []
        for a, b in zip(rings, rings[1:]):
            for i in range(seg):
                j = (i + 1) % seg
                if len(a) == 1:
                    faces.append(tmp.faces.new((a[0], b[j], b[i])))
                elif len(b) == 1:
                    faces.append(tmp.faces.new((a[i], a[j], b[0])))
                else:
                    faces.append(tmp.faces.new((a[i], a[j], b[j], b[i])))
        for f in faces:
            f.smooth = smooth
        if len(rings[0]) > 1:
            tmp.faces.new(rings[0][::-1])
        if len(rings[-1]) > 1:
            tmp.faces.new(rings[-1])
        self._fix_orientation(tmp)
        self._append(self.bm(role), tmp)
        tmp.free()

    def elbow(self, role, center, plane, major, minor, a0, a1, seg=6, seg_minor=8):
        """Partial torus (pipe bend). plane = 'xy'|'xz'|'yz': the bend circle's plane; angles in degrees measured
        from the plane's first axis toward its second."""
        e1, e2 = {"xy": ((1, 0, 0), (0, 1, 0)), "xz": ((1, 0, 0), (0, 0, 1)), "yz": ((0, 1, 0), (0, 0, 1))}[plane]
        e1, e2 = Vector(e1), Vector(e2)
        n = e1.cross(e2)
        c = Vector(center)
        tmp = bmesh.new()
        closed = abs(a1 - a0) >= 359.999          # full torus (tyre, hand wheel): wrap the last ring to the first
        rings = []
        for i in range(seg if closed else seg + 1):
            t = math.radians(a0 + (a1 - a0) * i / seg)
            radial = e1 * math.cos(t) + e2 * math.sin(t)
            ring = []
            for j in range(seg_minor):
                p = 2 * math.pi * j / seg_minor
                ring.append(tmp.verts.new(c + radial * (major + minor * math.cos(p)) + n * (minor * math.sin(p))))
            rings.append(ring)
        for i in range(seg):
            r0, r1 = rings[i], rings[(i + 1) % len(rings)]
            for j in range(seg_minor):
                k = (j + 1) % seg_minor
                tmp.faces.new((r0[j], r1[j], r1[k], r0[k])).smooth = True
        self._fix_orientation_open(tmp, c, e1, e2, major)
        self._append(self.bm(role), tmp)
        tmp.free()

    @staticmethod
    def _fix_orientation_open(tmp, c, e1, e2, major):
        """Open tube: normals must point away from the tube's center line."""
        tmp.normal_update()
        tmp.faces.ensure_lookup_table()
        f = tmp.faces[0]
        fc = f.calc_center_median()
        rel = fc - c
        rad = (e1 * rel.dot(e1) + e2 * rel.dot(e2))
        if rad.length > EPS:
            core = c + rad.normalized() * major
            if f.normal.dot(fc - core) < 0:
                bmesh.ops.reverse_faces(tmp, faces=list(tmp.faces))

    def quad(self, role, corners, uvs):
        """Single face (decal/sign) with explicit UVs. corners counter-clockwise seen from the front."""
        bm = self.bm(role)
        uv = bm.loops.layers.uv.verify()
        vs = [bm.verts.new(self.M @ Vector(c)) for c in corners]
        f = bm.faces.new(vs)
        for loop, t in zip(f.loops, uvs):
            loop[uv].uv = t
        f.smooth = False
        return f

    def panel_y(self, role, x, z, y, uvrect, front=-1):
        """Sign quad in an XZ plane at depth y, facing -Y (front=-1) or +Y. uvrect = (u0, v0, u1, v1)."""
        (x0, x1), (z0, z1) = sorted(x), sorted(z)
        u0, v0, u1, v1 = uvrect
        if front < 0:
            cs = [(x0, y, z0), (x1, y, z0), (x1, y, z1), (x0, y, z1)]
            uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
        else:
            cs = [(x1, y, z0), (x0, y, z0), (x0, y, z1), (x1, y, z1)]
            uvs = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
        return self.quad(role, cs, uvs)

    # -- collision ------------------------------------------------------------------------------------------------
    def col_box(self, x, y, z):
        (x0, x1), (y0, y1), (z0, z1) = sorted(x), sorted(y), sorted(z)
        tmp = bmesh.new()
        self._hexa(tmp, [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                         (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)])
        self._append(self.collision, tmp)
        tmp.free()

    def col_boxc(self, center, size):
        c, s = center, size
        self.col_box((c[0] - s[0] / 2, c[0] + s[0] / 2), (c[1] - s[1] / 2, c[1] + s[1] / 2),
                     (c[2] - s[2] / 2, c[2] + s[2] / 2))

    def col_hexa(self, corners):
        tmp = bmesh.new()
        self._hexa(tmp, corners)
        self._fix_orientation(tmp)
        self._append(self.collision, tmp)
        tmp.free()

    # -- output ---------------------------------------------------------------------------------------------------
    def finalize(self, bl_materials, collection, collision_material=None):
        """One object per material ("<Module>_<Mat>") + "<Module>_Collision". Returns (objects, stats)."""
        objs, stats = [], {"tris": {}, "materials": []}
        for role in self.materials:  # canonical order = material table order
            bm = self.layers.pop(role, None)
            if bm is None or not bm.faces:
                if bm:
                    bm.free()
                continue
            bm.normal_update()
            spec = self.materials[role]
            if spec.get("uv") != "explicit":
                box_project_uvs(bm, spec.get("tile", 4.0), spec.get("uv_rot", False))
            name = f"{self.name}_{role}"
            obj = _bm_to_object(bm, name, collection, bl_materials[role])
            stats["tris"][role] = tri_count(obj.data)
            stats["materials"].append(role)
            objs.append(obj)
        if self.collision.faces:
            name = f"{self.name}_Collision"
            obj = _bm_to_object(self.collision, name, collection, collision_material)
            obj.hide_render = True
            obj.display_type = "WIRE"
            obj["gem_collision"] = True
            stats["tris"]["Collision"] = tri_count(obj.data)
            objs.append(obj)
        else:
            self.collision.free()
        return objs, stats


def _bm_to_object(bm, name, collection, material):
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.validate(verbose=False)
    if material is not None:
        mesh.materials.append(material)
    obj = bpy.data.objects.new(name, mesh)
    collection.objects.link(obj)
    return obj


def tri_count(mesh):
    return sum(len(p.vertices) - 2 for p in mesh.polygons)


def box_project_uvs(bm, studs_per_uv=4.0, rotate=False):
    """World-scale box projection. Walls: U runs horizontally, V = height. Floors/roofs: U = x, V = y
    (rotate=True swaps them, e.g. for corrugated roofs whose ribs must run down a slope along X)."""
    uvl = bm.loops.layers.uv.verify()
    k = 1.0 / studs_per_uv
    for f in bm.faces:
        n = f.normal
        ax, ay, az = abs(n.x), abs(n.y), abs(n.z)
        for loop in f.loops:
            co = loop.vert.co
            if az >= ax and az >= ay:
                u, v = (co.x, co.y if n.z > 0 else -co.y)
                if rotate:
                    u, v = v, -u
            elif ax >= ay:
                u, v = (co.y if n.x > 0 else -co.y, co.z)
            else:
                u, v = (-co.x if n.y > 0 else co.x, co.z)
            loop[uvl].uv = (u * k, v * k)


# ----------------------------------------------------------------------------------------------------------------------
# Module registry / building
# ----------------------------------------------------------------------------------------------------------------------
def build_modules(modules, materials, bl_materials, parent_collection, collision_material, tri_limit=10000):
    """modules: {name: dict(fn=builder, category=str, ...)}. Creates collection KIT_<name> per module holding its
    objects at the origin. Returns {name: info} with objects, bbox, tris, anchors."""
    out = {}
    for name, spec in modules.items():
        k = Kit(name, materials)
        spec["fn"](k)
        coll = new_collection(f"KIT_{name}", parent_collection)
        objs, stats = k.finalize(bl_materials, coll, collision_material)
        if not objs:
            raise RuntimeError(f"module {name} produced no geometry")
        vis = [o for o in objs if not o.get("gem_collision")]
        bb = bbox_of(vis)
        if spec.get("origin", "bottom") == "bottom" and abs(bb[0][2]) > 0.051:
            log(f"WARNING {name}: min Z = {bb[0][2]:.3f} (origin should be bottom-center)")
        for o in objs:
            t = tri_count(o.data)
            if t > tri_limit:
                raise RuntimeError(f"{o.name}: {t} triangles > per-mesh limit {tri_limit}")
        out[name] = dict(objects=objs, collection=coll, bbox=bb, bbox_all=bbox_of(objs), stats=stats,
                         anchors=k.anchors, category=spec.get("category", "Props"), desc=spec.get("desc", ""))
        tot = sum(v for r, v in stats["tris"].items() if r != "Collision")
        log(f"  {name:<26} {tot:6d} tris  mats={','.join(stats['materials'])}")
    return out


def bbox_of(objs):
    lo = Vector((1e9, 1e9, 1e9))
    hi = Vector((-1e9, -1e9, -1e9))
    for o in objs:
        for v in o.data.vertices:
            co = o.matrix_world @ v.co
            lo = Vector((min(lo.x, co.x), min(lo.y, co.y), min(lo.z, co.z)))
            hi = Vector((max(hi.x, co.x), max(hi.y, co.y), max(hi.z, co.z)))
    return (tuple(round(c, 4) for c in lo), tuple(round(c, 4) for c in hi))


def export_glb(path, objects):
    """Export exactly `objects` (at their current transforms) to a GLB, +Y up, materials + textures embedded."""
    path.parent.mkdir(parents=True, exist_ok=True)
    for o in bpy.context.scene.objects:
        o.select_set(False)
    view_layer = bpy.context.view_layer
    for o in objects:
        o.select_set(True)
    view_layer.objects.active = objects[0]
    res = bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_yup=True, export_apply=True,
        export_materials="EXPORT", export_cameras=False, export_lights=False, export_extras=True,
        export_image_format="AUTO")
    if "FINISHED" not in res:
        raise RuntimeError(f"glTF export failed: {path}")
    for o in objects:
        o.select_set(False)


def place_instance(collection, name, kit_collection, loc, rot_z_deg=0.0, scale=1.0):
    """Collection instance (Blender's equivalent of a Roblox clone of a kit module)."""
    e = bpy.data.objects.new(name, None)
    e.instance_type = "COLLECTION"
    e.instance_collection = kit_collection
    e.location = Vector(loc)
    e.rotation_euler = (0.0, 0.0, math.radians(rot_z_deg))
    if scale != 1.0:
        e.scale = (scale, scale, scale)
    collection.objects.link(e)
    return e
