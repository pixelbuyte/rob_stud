"""CROSSWIRE / Floodline Station - reproducible Blender asset kit (Blender 5.2 LTS, headless).

Builds sixteen modular, low-poly, stylized pieces of the flooded neon metro station and its outdoor plaza (cream stone
arcade, terracotta paving, blue painted steel, hazard stripes) for the Roblox FPS CROSSWIRE, exports one GLB per module
plus a JSON manifest, saves an editable .blend and renders three preview PNGs.
All geometry is procedural (bmesh boxes, cylinders, bevels, extrusions): this script is the source of truth.
Tweak the MODULES table or a builder function below and rerun.

HOW TO RUN (from the repo root; Blender is not on PATH):

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 --python tools/blender/build_station_kit.py

    Faster iteration without the preview render:
    ... --python tools/blender/build_station_kit.py -- --skip-preview

    Independent check of the exported GLBs (re-imports them into an empty scene):
    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup --python-exit-code 1 --python tools/blender/verify_station_kit.py

Every run regenerates all outputs and overwrites them cleanly (no .blend1 backups). Paths are resolved from this
file (repo root = Path(__file__).resolve().parents[2]), never from the current working directory:

    assets/blender/floodline_station_kit.blend   editable scene; modules laid out in rows for browsing, plus the
                                                 plaza vignette and close-up stages (linked duplicates)
    assets/kit/<Module>.glb                      one GLB per module, its objects at the world origin
    assets/kit/kit_manifest.json                 unit / axes / origin + per-module file, size, roles, triangles
    assets/kit/previews/kit_overview.png         EEVEE render of every module (falls back to Cycles CPU)
    assets/kit/previews/plaza_vignette.png       small assembled plaza made of linked duplicates of the modules
    assets/kit/previews/closeups.png             2 x 2 contact sheet: SignalBooth | BridgeDeckSkin (top view)
                                                                      StoneArch   | Railing
  The vignette / close-up objects are created only after every GLB has been exported, so they never end up in one.

KIT CONTRACT (the Roblox "SkinBinder" depends on this - keep it stable):
  * Units: 1 Blender unit = 1 Roblox stud. Blender +Z is up. GLBs are written with export_yup=True.
  * Each module is built at the world origin. Origin = bottom-center of its bounding box: min Z = 0, centered on X
    and Y. The bounding box is exactly MODULES[name]["size"] = (W along X, H along Z, D along Y); the build fails
    if any axis is off by more than SIZE_TOLERANCE (0.01).
  * Front / display face points to Blender -Y (what Front view shows). Visible detail (enamel, signs, neon, frames)
    sits on the -Y side, plain backing toward +Y. Roblox auto-detects the front from this depth asymmetry on
    WallPanel (Concrete backing), PipeBank (Dark strip + Metal brackets), SignalLamp (Metal bracket), StonePanel
    (Stone backing; Blue frame / Enamel plate / Neon tube in front), TicketKiosk (Glass screen, Enamel plate and
    Neon strips on the -Y face), Awning (Neon underside strip along the -Y front edge; Blue wall beam at +Y) and
    SignalBooth (door, door glass and Neon sign on the -Y face). verify_station_kit.py checks these.
  * One mesh object per material role, named exactly "<Module>_<Role>" (its mesh datablock has the same name).
    Transforms are identity (location 0, rotation 0, scale 1), vertex data is in module space, no modifiers.
  * Roles, one Principled material each named "M_<Role>": Concrete, Enamel, Sign, Metal, Grate, Dark, Neon, Glass,
    Water, Paint, Rust, Stone (cream), Terracotta, Blue (painted steel), Hazard (warning amber), Foliage (base
    colors in ROLES). Neon is its own role because Roblox tints it per use (team teal / amber, magenta for
    switch-controlled geometry).
  * Triangle budget per module is MODULES[name]["tri_budget"] (3,000; SubwayCarShell 10,000); the build fails above it.
  * Modules with tiles_x=True tile side by side along X: nothing is bevelled on the x = +/-W/2 seam planes, so
    neighbours meet flush. PavingTile also tiles along Y (nothing touches its y = +/-D/2 planes but the flat grout bed).
  * Orientation notes: BridgeDeckSkin's inner end (where the two halves meet) is +X and its hinge end is -X; its
    Hazard/Dark warning stripes run along the inner end and both long edges, flush with the deck top (z = H).
    SubwayCarShell's cab and headlights are at +X. StoneArch's opening x in [-2.5, 2.5], z in [0, 7] is clear of
    geometry (checked at build time; Roblox builds matching collision piers). Awning mounts to a wall at +Y.
  * Faces have box-projected UVs (1 UV unit = 4 studs) so Roblox surface materials have something to map to.

RE-EXPORTING: rerun this script (supported path). In the saved .blend each module's objects are parented to an Empty
"KIT_<Module>" that is offset in X / Y for browsing; if you must export one by hand, set that Empty's location to
(0, 0, 0) first, select only its "<Module>_*" children and use glTF 2.0 (.glb) export with Selected Objects, +Y Up,
Apply Modifiers, Materials: Export, cameras and lights off.

WHY THIS SCRIPT DOES NOT CALL bpy.ops.wm.read_factory_settings():
  That operator also resets *preferences*, which disables every installed extension, and Blender's extension wheel
  manager then deletes those extensions' bundled Python wheels from the shared
  %APPDATA%/Blender Foundation/Blender/5.2/extensions/.local site-packages folder. That breaks add-ons (for example
  a blender-mcp bridge) in any interactive Blender session sharing that folder. reset_to_empty_scene() clears the
  startup data in-process instead: same empty scene, no preferences, add-ons or files outside this repo touched.
  For the same reason the script refuses to run inside an interactive (non --background) session, where it would
  wipe the open scene.
"""

import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Vector

# ----------------------------------------------------------------------------------------------------------------------
# Output paths (resolved from this file, not the CWD)
# ----------------------------------------------------------------------------------------------------------------------
REPO_ROOT = Path(__file__).resolve().parents[2]
BLEND_PATH = REPO_ROOT / "assets" / "blender" / "floodline_station_kit.blend"
KIT_DIR = REPO_ROOT / "assets" / "kit"
MANIFEST_PATH = KIT_DIR / "kit_manifest.json"
PREVIEW_DIR = KIT_DIR / "previews"
PREVIEW_PATH = PREVIEW_DIR / "kit_overview.png"
VIGNETTE_PATH = PREVIEW_DIR / "plaza_vignette.png"
CLOSEUPS_PATH = PREVIEW_DIR / "closeups.png"

# ----------------------------------------------------------------------------------------------------------------------
# MODULES table - the contract. size = (W along X, H along Z, D along Y) in studs.
# Builders read W/H/D from here; the bounding-box check guarantees the result still matches after a tweak.
# ----------------------------------------------------------------------------------------------------------------------
MODULES = {
    #  name               size (W, H, D)        tiles along X   triangle budget
    "WallPanel":      dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000),
    "FloorTrim":      dict(size=(8, 0.5, 2),   tiles_x=True,  tri_budget=3000),
    "Railing":        dict(size=(8, 3.5, 0.5), tiles_x=True,  tri_budget=3000),
    "PipeBank":       dict(size=(8, 3, 1.5),   tiles_x=True,  tri_budget=3000),
    "BridgeDeckSkin": dict(size=(12, 1.6, 16), tiles_x=False, tri_budget=3000),
    "ShutterSkin":    dict(size=(6, 10, 0.8),  tiles_x=False, tri_budget=3000),
    "SignalLamp":     dict(size=(2, 4, 1.5),   tiles_x=False, tri_budget=3000),
    "SubwayCarShell": dict(size=(30, 10, 10),  tiles_x=False, tri_budget=10000),
    # Outdoor plaza pass
    "StoneArch":      dict(size=(8, 10, 2),    tiles_x=True,  tri_budget=3000),
    "StonePanel":     dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000),
    "PavingTile":     dict(size=(16, 0.3, 16), tiles_x=True,  tri_budget=3000),
    "SignalBooth":    dict(size=(6, 8, 6),     tiles_x=False, tri_budget=3000),
    "WarningLamp":    dict(size=(1.2, 1.6, 1.2), tiles_x=False, tri_budget=3000),
    "Planter":        dict(size=(8, 3, 3),     tiles_x=False, tri_budget=3000),
    "TicketKiosk":    dict(size=(3, 7, 3),     tiles_x=False, tri_budget=3000),
    "Awning":         dict(size=(10, 1.5, 5),  tiles_x=False, tri_budget=3000),
}
SIZE_TOLERANCE = 0.01
# StoneArch keeps this (x0, x1, z0, z1) window free of geometry so a player-sized collision opening fits.
ARCH_CLEAR_OPENING = (-2.5, 2.5, 0.0, 7.0)

# Material roles. rgb = base color in sRGB 0-255 (converted to linear for the shader). Dict order is the canonical
# role order used for object creation and the manifest "roles" lists.
ROLES = {
    "Concrete": dict(rgb=(120, 124, 130), roughness=0.9),
    "Enamel":   dict(rgb=(232, 226, 210), roughness=0.25),
    "Sign":     dict(rgb=(24, 54, 96),    roughness=0.3),
    "Metal":    dict(rgb=(70, 76, 84),    roughness=0.4, metallic=0.7),
    "Grate":    dict(rgb=(90, 96, 104),   roughness=0.55, metallic=0.6),
    "Dark":     dict(rgb=(28, 30, 34),    roughness=0.6),
    "Neon":     dict(rgb=(235, 250, 255), roughness=0.3, emission=3.0),
    "Glass":    dict(rgb=(120, 170, 190), roughness=0.05, alpha=0.6),
    "Water":    dict(rgb=(40, 120, 130),  roughness=0.05, alpha=0.65),
    "Paint":    dict(rgb=(70, 110, 120),  roughness=0.55),
    "Rust":     dict(rgb=(120, 70, 40),   roughness=0.85, metallic=0.2),
    # Outdoor plaza pass (appended so the existing modules keep their role order)
    "Stone":      dict(rgb=(226, 214, 186), roughness=0.85),
    "Terracotta": dict(rgb=(186, 98, 64),   roughness=0.8),
    "Blue":       dict(rgb=(44, 92, 168),   roughness=0.45, metallic=0.15),
    "Hazard":     dict(rgb=(250, 186, 30),  roughness=0.5),
    "Foliage":    dict(rgb=(74, 128, 64),   roughness=0.8),
}

# Browsing rows in the saved .blend, front (-Y) row first; small pieces up front so the camera sees them up close.
LAYOUT_ROWS = [
    ["WarningLamp", "SignalLamp", "TicketKiosk", "Railing", "FloorTrim", "PipeBank", "Planter", "ShutterSkin",
     "SignalBooth"],
    ["WallPanel", "StonePanel", "StoneArch", "Awning", "PavingTile", "BridgeDeckSkin"],
    ["SubwayCarShell"],
]
ROW_GAP = 3.0          # gap between modules in a row
ROW_DEPTH_GAP = 5.0    # gap between rows
PREVIEW_RESOLUTION = (1280, 720)
VIGNETTE_ORIGIN = Vector((0.0, -160.0, 0.0))   # far in front of the browsing rows
CLOSEUP_ORIGIN = Vector((300.0, 0.0, 0.0))     # close-up stages, spaced CLOSEUP_SPACING apart along +X
CLOSEUP_SPACING = 120.0

EPS = 1e-6


def log(msg):
    print(f"[station-kit] {msg}", flush=True)


# ----------------------------------------------------------------------------------------------------------------------
# Geometry helpers
# ----------------------------------------------------------------------------------------------------------------------
# Hexahedron faces for corners ordered: bottom (x0y0, x1y0, x1y1, x0y1) then top in the same order -> outward normals.
_HEX_FACES = ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7))
# create_cone builds along local Z with its first vertex on local +Y; these rotations keep vertices on the
# cardinal directions, so with segment counts divisible by 4 a cylinder's extents are exactly +/- radius.
_AXIS_ROT = {
    "x": Matrix.Rotation(math.radians(90.0), 4, "Y"),
    "y": Matrix.Rotation(math.radians(-90.0), 4, "X"),
    "z": Matrix.Identity(4),
}
_AXIS_VEC = {"x": Vector((1, 0, 0)), "y": Vector((0, 1, 0)), "z": Vector((0, 0, 1))}


class ModuleKit:
    """Accumulates geometry for one module: one bmesh per material role, all in module space."""

    def __init__(self, name, spec):
        self.name = name
        self.W, self.H, self.D = (float(v) for v in spec["size"])
        self.tiles_x = bool(spec["tiles_x"])
        self.layers = {}

    def bm(self, role):
        if role not in ROLES:
            raise ValueError(f"{self.name}: unknown material role {role!r}")
        if role not in self.layers:
            self.layers[role] = bmesh.new()
        return self.layers[role]

    # -- primitives -----------------------------------------------------------------------------------------------
    def hexa(self, role, corners):
        """Closed six-sided solid from 8 corners (bottom quad then top quad, same winding). Returns its faces."""
        bm = self.bm(role)
        verts = [bm.verts.new(c) for c in corners]
        return [bm.faces.new([verts[i] for i in face]) for face in _HEX_FACES]

    def _on_seam(self, a, b):
        """True if edge a-b lies on a tiling seam plane (x = +/-W/2) of a tiling module."""
        if not self.tiles_x:
            return False
        hw = self.W / 2.0
        return any(abs(a.x - s) < 1e-5 and abs(b.x - s) < 1e-5 for s in (-hw, hw))

    def box(self, role, x, y, z, bevel=0.0, seg=1, axes="xyz"):
        """Axis-aligned box spanning the (min, max) ranges x, y, z (either order).

        bevel: chamfer/round size; only edges parallel to an axis listed in `axes` are bevelled, and never edges on
        a tiling seam plane. Bevelling cuts inward, so the box's bounding box never changes.
        """
        (x0, x1), (y0, y1), (z0, z1) = sorted(x), sorted(y), sorted(z)
        dims = {"x": x1 - x0, "y": y1 - y0, "z": z1 - z0}
        if min(dims.values()) <= EPS:
            raise ValueError(f"{self.name}: degenerate box {x} {y} {z}")
        corners = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                   (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
        if bevel <= 0.0:
            self.hexa(role, corners)
            return
        # Bevel in a scratch bmesh, then copy into the role mesh in a canonical order: bmesh.ops.bevel's element
        # order depends on pointer hashing, which would otherwise make the GLBs differ byte-wise between runs.
        tmp = bmesh.new()
        tmp_verts = [tmp.verts.new(c) for c in corners]
        faces = [tmp.faces.new([tmp_verts[i] for i in face]) for face in _HEX_FACES]
        relevant = {d for a in axes for d in "xyz" if d != a}
        offset = min(bevel, 0.45 * min(dims[d] for d in relevant))
        edges, seen = [], set()
        for face in faces:  # ordered walk keeps the result deterministic
            for e in face.edges:
                if e in seen:
                    continue
                seen.add(e)
                a, b = e.verts[0].co, e.verts[1].co
                d = b - a
                axis = "x" if abs(d.x) > EPS else ("y" if abs(d.y) > EPS else "z")
                if axis in axes and not self._on_seam(a, b):
                    edges.append(e)
        if edges:
            bmesh.ops.bevel(tmp, geom=edges, offset=offset, offset_type="OFFSET", segments=seg,
                            profile=0.5, affect="EDGES", clamp_overlap=True)
        self._append_canonical(role, tmp)
        tmp.free()

    def _append_canonical(self, role, src):
        """Copy a single piece into the role bmesh with a deterministic element order (vertices sorted by
        position - unique within one piece - faces sorted, each face starting at its lowest vertex; winding kept)."""
        order = sorted(src.verts, key=lambda v: (v.co.x, v.co.y, v.co.z))
        index = {v: i for i, v in enumerate(order)}
        polys = []
        for f in src.faces:
            ids = [index[v] for v in f.verts]
            start = ids.index(min(ids))
            polys.append((ids[start:] + ids[:start], f.smooth))
        polys.sort(key=lambda p: p[0])
        bm = self.bm(role)
        new_verts = [bm.verts.new(v.co) for v in order]
        for ids, smooth in polys:
            bm.faces.new([new_verts[i] for i in ids]).smooth = smooth

    def frustum(self, role, xc, yc, z0, z1, half0, half1):
        """Square truncated pyramid (tactile stud): half-width half0 at z0, half1 at z1."""
        self.hexa(role, [(xc - half0, yc - half0, z0), (xc + half0, yc - half0, z0),
                         (xc + half0, yc + half0, z0), (xc - half0, yc + half0, z0),
                         (xc - half1, yc - half1, z1), (xc + half1, yc - half1, z1),
                         (xc + half1, yc + half1, z1), (xc - half1, yc + half1, z1)])

    def cyl(self, role, center, axis, radius, length, seg=16, smooth=True):
        """Capped cylinder along axis 'x'|'y'|'z', centered at `center`. Side faces smooth, caps flat."""
        if seg % 4:
            raise ValueError("cylinder segments must be a multiple of 4 so its extents stay exact")
        bm = self.bm(role)
        mat = Matrix.Translation(Vector(center)) @ _AXIS_ROT[axis]
        verts = bmesh.ops.create_cone(bm, cap_ends=True, cap_tris=False, segments=seg, radius1=radius,
                                      radius2=radius, depth=length, matrix=mat)["verts"]
        axis_vec = _AXIS_VEC[axis]
        for v in verts:
            for f in v.link_faces:
                f.normal_update()
                f.smooth = smooth and abs(f.normal.dot(axis_vec)) < 0.5

    def torus(self, role, center, axis, major, minor, seg_major=16, seg_minor=6, smooth=True):
        """Ring (valve hand wheel) around `axis` through `center`."""
        n, e1, e2 = {"x": ((1, 0, 0), (0, 1, 0), (0, 0, 1)),
                     "y": ((0, 1, 0), (0, 0, 1), (1, 0, 0)),
                     "z": ((0, 0, 1), (1, 0, 0), (0, 1, 0))}[axis]  # right-handed (e1 x e2 = n)
        n, e1, e2, c = Vector(n), Vector(e1), Vector(e2), Vector(center)
        bm = self.bm(role)
        rings = []
        for i in range(seg_major):
            t = 2.0 * math.pi * i / seg_major
            radial = e1 * math.cos(t) + e2 * math.sin(t)
            ring = []
            for j in range(seg_minor):
                p = 2.0 * math.pi * j / seg_minor
                ring.append(bm.verts.new(c + radial * (major + minor * math.cos(p)) + n * (minor * math.sin(p))))
            rings.append(ring)
        for i in range(seg_major):
            r0, r1 = rings[i], rings[(i + 1) % seg_major]
            for j in range(seg_minor):
                k = (j + 1) % seg_minor
                bm.faces.new((r0[j], r1[j], r1[k], r0[k])).smooth = smooth

    def prism(self, role, pts, axis, a0, a1, smooth=False):
        """Extrude a closed 2D polygon along `axis` from a0 to a1.

        pts are (u, v) pairs in the plane across the axis: (y, z) for 'x', (x, z) for 'y', (x, y) for 'z'.
        Concave outlines are fine (caps are planar n-gons).
        """
        pts = [tuple(p) for p in pts]
        a0, a1 = sorted((a0, a1))
        area = sum(u0 * v1 - u1 * v0 for (u0, v0), (u1, v1) in zip(pts, pts[1:] + pts[:1]))
        if area < 0.0:
            pts.reverse()

        def to3(u, v, w):
            return (w, u, v) if axis == "x" else ((u, w, v) if axis == "y" else (u, v, w))

        bm = self.bm(role)
        bot = [bm.verts.new(to3(u, v, a0)) for u, v in pts]
        top = [bm.verts.new(to3(u, v, a1)) for u, v in pts]
        faces = [bm.faces.new(top), bm.faces.new(bot[::-1])]
        for j in range(len(pts)):
            k = (j + 1) % len(pts)
            faces.append(bm.faces.new((bot[j], bot[k], top[k], top[j])))
        if axis == "y":  # (x, z, y) is a left-handed frame: flip so normals point outward
            bmesh.ops.reverse_faces(bm, faces=faces)
        for f in faces:
            f.smooth = smooth

    def loft_x(self, role, stations):
        """Loft a (y, z) cross-section along +X through stations [(x, pts), ...]; both ends capped."""
        first = stations[0][1]
        area = sum(u0 * v1 - u1 * v0 for (u0, v0), (u1, v1) in zip(first, first[1:] + first[:1]))
        order = 1 if area > 0.0 else -1  # we want counter-clockwise seen from +X
        bm = self.bm(role)
        rings = [[bm.verts.new((x, y, z)) for y, z in pts[::order]] for x, pts in stations]
        bm.faces.new(rings[0][::-1])
        bm.faces.new(rings[-1])
        n = len(rings[0])
        for r0, r1 in zip(rings, rings[1:]):
            for j in range(n):
                k = (j + 1) % n
                bm.faces.new((r0[j], r0[k], r1[k], r1[j]))

    def lathe_z(self, role, cx, cy, profile, seg=16, smooth=True):
        """Revolve a (radius, z) profile (bottom to top) around a vertical axis; r = 0 points become poles,
        open ends are capped flat. seg must be a multiple of 4 (vertices on the cardinal directions)."""
        if seg % 4:
            raise ValueError("lathe segments must be a multiple of 4 so its extents stay exact")
        bm = self.bm(role)
        angles = [2.0 * math.pi * i / seg for i in range(seg)]
        rings = []
        for r, z in profile:
            if r <= EPS:
                rings.append([bm.verts.new((cx, cy, z))])
            else:
                rings.append([bm.verts.new((cx + r * math.sin(t), cy + r * math.cos(t), z)) for t in angles])
        faces = []
        for a, b in zip(rings, rings[1:]):
            for i in range(seg):
                j = (i + 1) % seg
                if len(a) == 1 and len(b) == 1:
                    raise ValueError("lathe profile has two consecutive poles")
                if len(a) == 1:
                    faces.append(bm.faces.new((a[0], b[j], b[i])))
                elif len(b) == 1:
                    faces.append(bm.faces.new((a[i], a[j], b[0])))
                else:
                    faces.append(bm.faces.new((a[i], a[j], b[j], b[i])))
        for f in faces:
            f.smooth = smooth
        if len(rings[0]) > 1:
            faces.append(bm.faces.new(rings[0][::-1]))
        if len(rings[-1]) > 1:
            faces.append(bm.faces.new(rings[-1]))
        bmesh.ops.reverse_faces(bm, faces=faces)  # the angle runs clockwise seen from +Z: flip to face outward

    def blob(self, role, center, radius, scale=(1.0, 1.0, 1.0), rot_z=0.0, subdiv=2, top=None):
        """Chunky flat-shaded icosphere (shrubs). If `top` is given the blob is shifted so its highest point is
        exactly there (lets a blob define a module's bounding box top)."""
        tmp = bmesh.new()
        bmesh.ops.create_icosphere(tmp, subdivisions=subdiv, radius=radius)
        mat = Matrix.Rotation(rot_z, 4, "Z") @ Matrix.Diagonal(Vector(scale).to_4d())
        c = Vector(center)
        for v in tmp.verts:
            v.co = mat @ v.co + c
        if top is not None:
            dz = top - max(v.co.z for v in tmp.verts)
            for v in tmp.verts:
                v.co.z += dz
        self._append_canonical(role, tmp)
        tmp.free()

    def stripes(self, rect, axis, a0, a1, width, roles=("Hazard", "Dark"), slope=1.0):
        """Diagonal warning stripes filling the rectangle rect = (u0, u1, v0, v1) exactly, extruded along `axis`
        from a0 to a1 ((u, v) as in prism()). Stripe i covers i*width <= u + slope*v < (i+1)*width and takes
        roles[i % 2]; the pattern is anchored at the module origin, so adjoining bands continue seamlessly."""
        u0, u1, v0, v1 = rect
        cs = [u + slope * v for u in (u0, u1) for v in (v0, v1)]
        for i in range(math.floor(min(cs) / width), math.ceil(max(cs) / width)):
            poly = [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
            poly = _clip_half_plane(poly, 1.0, slope, (i + 1) * width)
            poly = _clip_half_plane(poly, -1.0, -slope, -i * width)
            if len(poly) >= 3 and _poly_area(poly) > 1e-4:
                self.prism(roles[i % len(roles)], poly, axis, a0, a1)

    # -- output ---------------------------------------------------------------------------------------------------
    def finalize(self, materials, collection):
        """Turn each role bmesh into one object "<Module>_<Role>" linked to `collection`."""
        objects = []
        for role in ROLES:  # canonical order
            bm = self.layers.pop(role, None)
            if bm is None:
                continue
            if not bm.faces:
                bm.free()
                continue
            flipped = orient_islands(bm)
            if flipped:
                log(f"{self.name}_{role}: re-oriented {flipped} inside-out piece(s)")
            bm.normal_update()
            box_project_uvs(bm)
            name = f"{self.name}_{role}"
            mesh = bpy.data.meshes.new(name)
            bm.to_mesh(mesh)
            bm.free()
            if mesh.validate(verbose=False):
                log(f"{name}: mesh.validate() repaired invalid geometry")
            mesh.materials.append(materials[role])
            obj = bpy.data.objects.new(name, mesh)
            collection.objects.link(obj)
            if obj.name != name or mesh.name != name:
                raise RuntimeError(f"name clash: wanted {name!r}, got object {obj.name!r} / mesh {mesh.name!r}")
            objects.append(obj)
        return objects


def _clip_half_plane(poly, a, b, c):
    """Sutherland-Hodgman: keep the part of convex polygon `poly` where a*u + b*v <= c; drops duplicate points."""
    out = []
    n = len(poly)
    for i in range(n):
        p, q = poly[i], poly[(i + 1) % n]
        fp, fq = a * p[0] + b * p[1] - c, a * q[0] + b * q[1] - c
        if fp <= 0.0:
            out.append(p)
        if (fp < 0.0 < fq) or (fq < 0.0 < fp):
            t = fp / (fp - fq)
            out.append((p[0] + t * (q[0] - p[0]), p[1] + t * (q[1] - p[1])))
    clean = []
    for p in out:
        if not clean or abs(p[0] - clean[-1][0]) > 1e-7 or abs(p[1] - clean[-1][1]) > 1e-7:
            clean.append(p)
    if len(clean) > 1 and abs(clean[0][0] - clean[-1][0]) <= 1e-7 and abs(clean[0][1] - clean[-1][1]) <= 1e-7:
        clean.pop()
    return clean


def _poly_area(poly):
    return abs(sum(u0 * v1 - u1 * v0 for (u0, v0), (u1, v1) in zip(poly, poly[1:] + poly[:1]))) / 2.0


def _subtract_rect(r, hole):
    """Axis-aligned rectangle r = (x0, x1, z0, z1) minus `hole`, as up to four rectangles."""
    x0, x1, z0, z1 = r
    hx0, hx1, hz0, hz1 = hole
    if hx0 >= x1 or hx1 <= x0 or hz0 >= z1 or hz1 <= z0:
        return [r]
    out = []
    if x0 < hx0:
        out.append((x0, hx0, z0, z1))
    if hx1 < x1:
        out.append((hx1, x1, z0, z1))
    mx0, mx1 = max(x0, hx0), min(x1, hx1)
    if z0 < hz0:
        out.append((mx0, mx1, z0, hz0))
    if hz1 < z1:
        out.append((mx0, mx1, hz1, z1))
    return out


def orient_islands(bm):
    """Make every closed piece face outward (positive signed volume). Returns the number of pieces flipped."""
    seen, flipped = set(), 0
    for start in bm.faces:
        if start in seen:
            continue
        island, stack = [], [start]
        seen.add(start)
        while stack:
            f = stack.pop()
            island.append(f)
            for e in f.edges:
                for g in e.link_faces:
                    if g not in seen:
                        seen.add(g)
                        stack.append(g)
        ref = island[0].verts[0].co.copy()
        volume = 0.0
        for f in island:
            cos = [v.co - ref for v in f.verts]
            for i in range(1, len(cos) - 1):
                volume += cos[0].dot(cos[i].cross(cos[i + 1]))
        if volume < 0.0:
            bmesh.ops.reverse_faces(bm, faces=island)
            flipped += 1
    return flipped


def box_project_uvs(bm, studs_per_uv=4.0):
    """World-scale box projection: each face is mapped from the plane of its dominant normal axis."""
    uv_layer = bm.loops.layers.uv.verify()
    k = 1.0 / studs_per_uv
    for f in bm.faces:
        n = f.normal
        if abs(n.x) >= abs(n.y) and abs(n.x) >= abs(n.z):
            mapping = lambda co: (co.y if n.x > 0 else -co.y, co.z)
        elif abs(n.y) >= abs(n.z):
            mapping = lambda co: (-co.x if n.y > 0 else co.x, co.z)
        else:
            mapping = lambda co: (co.x, co.y if n.z > 0 else -co.y)
        for loop in f.loops:
            u, v = mapping(loop.vert.co)
            loop[uv_layer].uv = (u * k, v * k)


# ----------------------------------------------------------------------------------------------------------------------
# Module builders. Coordinates: X = width (centered), Y = depth (centered, front = -Y), Z = up (0 = floor).
# The pieces listed as "defines ..." are the ones that touch the bounding box faces.
# ----------------------------------------------------------------------------------------------------------------------
def build_wall_panel(k):
    """Metro wall panel: concrete slab + pilaster frame, cream subway-tile band, navy sign, neon strip, dark skirting."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    y_face = -hd + 0.4 * D                  # front face of the backing slab
    pil = 0.4                               # half-pilaster width at each tiling seam
    inner = (-hw + pil, hw - pil)           # span between the pilasters
    plinth_h = H / 15

    # Backing slab: full W x H, defines the +Y back face.
    k.box("Concrete", (-hw, hw), (y_face, hd), (0, H), bevel=0.04, axes="x")
    # Half pilasters at both seams (defines the -Y face): tiled neighbours form one full pilaster over the seam.
    for s in (-1, 1):
        k.box("Concrete", (s * hw, s * (hw - pil)), (-hd, y_face), (plinth_h, H), bevel=0.05)
        k.box("Dark", (s * hw, s * (hw - pil - 0.06)), (-hd, y_face), (0, plinth_h), bevel=0.03)  # plinth
    k.box("Dark", inner, (y_face - 0.15, y_face), (0, plinth_h * 0.85), bevel=0.03, axes="x")  # skirting

    # Dado rail, then the enamel tile band (brick-bond subway tiles with grout gaps showing the slab).
    z_dado = 0.3 * H
    k.box("Concrete", inner, (y_face - 0.22, y_face), (z_dado, z_dado + 0.3), bevel=0.06, seg=2, axes="x")
    z_band0, z_band1 = z_dado + 0.3, 0.68 * H
    zc = (z_band0 + z_band1) / 2
    sign_hw, sign_hh = min(2.5, 0.31 * W), 0.7
    frame = (-(sign_hw + 0.2), sign_hw + 0.2, zc - sign_hh - 0.2, zc + sign_hh + 0.2)
    rows = max(1, round((z_band1 - z_band0) / 0.5))
    pitch_z = (z_band1 - z_band0) / rows
    cols = max(1, round((inner[1] - inner[0]) / 0.9))
    pitch_x = (inner[1] - inner[0]) / cols
    grout = 0.06
    for r in range(rows):
        za, zb = z_band0 + r * pitch_z, z_band0 + (r + 1) * pitch_z
        xs = [inner[0]]
        x = inner[0] + (0.5 * pitch_x if r % 2 else pitch_x)
        while x < inner[1] - 1e-6:
            xs.append(x)
            x += pitch_x
        xs.append(inner[1])
        for xa, xb in zip(xs, xs[1:]):
            x0, x1, z0, z1 = xa + grout / 2, xb - grout / 2, za + grout / 2, zb - grout / 2
            if x0 >= frame[0] and x1 <= frame[1] and z0 >= frame[2] and z1 <= frame[3]:
                continue  # fully hidden behind the sign
            k.box("Enamel", (x0, x1), (y_face - 0.1, y_face), (z0, z1))
    k.box("Enamel", inner, (y_face - 0.16, y_face), (z_band1, z_band1 + 0.22), bevel=0.07, seg=2, axes="x")  # cap

    # Station sign: cream enamel frame with a navy enamel plate on top.
    k.box("Enamel", (frame[0], frame[1]), (y_face - 0.16, y_face), (frame[2], frame[3]), bevel=0.04)
    k.box("Sign", (-sign_hw, sign_hw), (y_face - 0.22, y_face - 0.12), (zc - sign_hh, zc + sign_hh), bevel=0.04)

    # Thin neon tube near the top in a dark housing, then the cornice that completes the frame.
    z_neon = 0.86 * H
    k.box("Dark", inner, (y_face - 0.12, y_face), (z_neon - 0.18, z_neon + 0.18), bevel=0.03, axes="x")
    k.cyl("Neon", (0.0, y_face - 0.17, z_neon), "x", 0.07, inner[1] - inner[0], seg=8)
    k.box("Concrete", (-hw, hw), (-hd + 0.08, y_face), (H - 0.7, H), bevel=0.06, seg=2, axes="x")


def build_floor_trim(k):
    """Platform-edge trim lying on the floor: curb nosing at -Y, tactile strip, recessed drain gutter with water."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    s = D / 2.0
    y_curb = -hd + 0.4 * s
    y_tact = -hd + 1.05 * s
    y_gut0, y_gut1 = y_tact + 0.1 * s, hd - 0.25 * s

    # Curb nosing at the platform edge (defines -Y, the floor and the top).
    k.box("Concrete", (-hw, hw), (-hd, y_curb), (0, H), bevel=0.1, seg=2, axes="x")
    # Tactile strip: concrete bed, cream enamel plate, rows of truncated-pyramid studs up to the top.
    z_plate0, z_plate1 = H - 0.16, H - 0.08
    k.box("Concrete", (-hw, hw), (y_curb, y_tact), (0, z_plate0))
    k.box("Enamel", (-hw, hw), (y_curb + 0.02, y_tact - 0.02), (z_plate0, z_plate1), bevel=0.02, axes="x")
    n_x = max(1, round(W / 0.5))
    pitch = W / n_x
    for row in range(3):
        yc = y_curb + (y_tact - y_curb) * (row + 0.5) / 3
        for i in range(n_x):
            k.frustum("Enamel", -hw + pitch * (i + 0.5), yc, z_plate1, H, 0.075, 0.05)
    # Drain gutter: concrete walls (back wall defines +Y), dark floor, water plane 0.1 below the top.
    k.box("Concrete", (-hw, hw), (y_tact, y_gut0), (0, H), bevel=0.04, axes="x")
    k.box("Concrete", (-hw, hw), (y_gut1, hd), (0, H), bevel=0.04, axes="x")
    k.box("Dark", (-hw, hw), (y_gut0, y_gut1), (0, 0.12))
    k.box("Water", (-hw + 0.005, hw - 0.005), (y_gut0 + 0.005, y_gut1 - 0.005), (H - 0.14, H - 0.1))


def build_railing(k):
    """Blue painted railing: posts at x = +/-W/4 (even 4-stud spacing when tiled), top/mid rails in Blue, metal base
    plates, kick rail and neon channel, neon glow strip under the top rail."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    r_top = 0.13
    for xc in (-W / 4, W / 4):
        k.box("Metal", (xc - 0.22, xc + 0.22), (-hd, hd), (0, 0.08), bevel=0.02)                  # base plate (defines Y)
        k.box("Blue", (xc - 0.1, xc + 0.1), (-0.1, 0.1), (0.08, H - r_top), bevel=0.035, axes="z")   # post
    k.cyl("Blue", (0.0, 0.0, H - r_top), "x", r_top, W, seg=12)                                    # top rail (defines top)
    k.box("Metal", (-hw, hw), (-0.08, 0.08), (H - 0.34, H - 0.24), bevel=0.02, axes="x")          # neon channel
    k.box("Neon", (-hw, hw), (-0.05, 0.05), (H - 0.42, H - 0.34))                                 # glow strip
    k.cyl("Blue", (0.0, 0.0, 0.5 * H), "x", 0.075, W, seg=8)                                      # mid rail
    k.cyl("Metal", (0.0, 0.0, 0.16 * H), "x", 0.05, W, seg=8)                                     # kick rail


def build_pipe_bank(k):
    """Four horizontal pipes on brackets in front of a dark backing strip (+Y), valve wheel and neon conduit in front."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    y_back = hd - 0.2
    k.box("Dark", (-hw, hw), (y_back, hd), (0, H), bevel=0.03, axes="x")  # backing strip (defines +Y, floor, top)
    pipes = [  # (role, radius, y, z) - negative y is toward the front
        ("Rust", 0.42, 0.0 * D, 0.21 * H),
        ("Metal", 0.28, -0.05 * D, 0.5 * H),
        ("Metal", 0.20, 0.08 * D, 0.707 * H),
        ("Rust", 0.13, -0.12 * D, 0.86 * H),
    ]
    for role, r, y, z in pipes:
        k.cyl(role, (0.0, y, z), "x", r, W, seg=16 if r > 0.25 else 12)
    # Flange couplings split across the seams: two tiled halves read as one bolted flange.
    for _, r, y, z in pipes[:2]:
        for s in (-1, 1):
            k.cyl("Metal", (s * (hw - 0.06), y, z), "x", r + 0.07, 0.12, seg=16)
    # Wall brackets at x = +/-W/4: standoff, clamp ring + arm per pipe, top arm carrying the neon conduit.
    y_conduit, z_conduit, r_conduit = -0.28 * D, H - 0.12, 0.05
    for xc in (-W / 4, W / 4):
        k.box("Metal", (xc - 0.09, xc + 0.09), (y_back - 0.2, y_back), (0.12, H - 0.05), bevel=0.03)
        for _, r, y, z in pipes:
            k.cyl("Metal", (xc, y, z), "x", r + 0.035, 0.16, seg=16 if r > 0.25 else 12)
            k.box("Metal", (xc - 0.06, xc + 0.06), (y, y_back - 0.18), (z - 0.05, z + 0.05))
        k.box("Metal", (xc - 0.05, xc + 0.05), (y_conduit - 0.03, y_back - 0.18),
              (z_conduit - r_conduit - 0.08, z_conduit - r_conduit))
    k.cyl("Neon", (0.0, y_conduit, z_conduit), "x", r_conduit, W, seg=8)
    # Valve on pipe 2: bonnet, hub (defines -Y) and a rust-red hand wheel with two spokes.
    _, r2, y2, z2 = pipes[1]
    xv = 0.1 * W
    y_bonnet0, y_hub0, y_front = y2 - r2 + 0.05, -hd + 0.15, -hd
    k.cyl("Rust", (xv, (y_bonnet0 + y_hub0) / 2, z2), "y", 0.09, y_bonnet0 - y_hub0, seg=12)
    k.cyl("Rust", (xv, (y_hub0 + y_front) / 2, z2), "y", 0.06, y_hub0 - y_front, seg=8)
    y_wheel = y_front + 0.06
    k.torus("Rust", (xv, y_wheel, z2), "y", 0.26, 0.035, seg_major=16, seg_minor=6)
    k.box("Rust", (xv - 0.26, xv + 0.26), (y_wheel - 0.02, y_wheel + 0.02), (z2 - 0.025, z2 + 0.025))
    k.box("Rust", (xv - 0.025, xv + 0.025), (y_wheel - 0.02, y_wheel + 0.02), (z2 - 0.26, z2 + 0.26))


def build_bridge_deck(k):
    """One half of the striped retractable bridge deck: grating on top (z = H) framed by bold Hazard/Dark diagonal
    warning stripes along the inner end and both long edges, metal beams/ribs below, neon edges.

    Long edges run along X at y = +/-D/2; the inner end (meets the other half) is +X, the hinge end -X.
    """
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    neon_w, neon_h = 0.25, 0.25
    band, stripe_w, stripe_t = 1.0, 0.9, 0.12   # warning band width, stripe pitch along u + v, stripe thickness
    # Neon edge strips, flush with the walking surface (long edges define +/-Y, inner end defines +X).
    for s in (-1, 1):
        k.box("Neon", (-hw, hw), (s * hd, s * (hd - neon_w)), (H - neon_h, H))
    k.box("Neon", (hw - neon_w, hw), (-hd + neon_w, hd - neon_w), (H - neon_h, H))
    # Dark base under the whole walking surface (grating + stripe bands sit on it).
    ix1, iy0, iy1 = hw - neon_w, -hd + neon_w, hd - neon_w
    k.box("Dark", (-hw, ix1), (iy0, iy1), (H - 0.2, H - stripe_t))
    # Warning stripes, tops flush at z = H: one band inside each long-edge neon strip (full length up to the inner
    # end strip) and one across the inner end between them. One diagonal pattern, so the corners continue.
    for y0, y1 in ((iy0, iy0 + band), (iy1 - band, iy1)):
        k.stripes((-hw, ix1, y0, y1), "z", H - stripe_t, H, stripe_w)
    k.stripes((ix1 - band, ix1, iy0 + band, iy1 - band), "z", H - stripe_t, H, stripe_w)
    # Grating: 4 x 4 panels of bearing bars inside the warning bands, bar tops exactly at z = H.
    gx0, gx1, gy0, gy1 = -hw, ix1 - band, iy0 + band, iy1 - band
    nx, ny, bars, slot = 4, 4, 5, 0.07
    px, py = (gx1 - gx0) / nx, (gy1 - gy0) / ny
    for i in range(nx):
        xa, xb = gx0 + i * px + 0.04, gx0 + (i + 1) * px - 0.04
        for j in range(ny):
            ya, yb = gy0 + j * py + 0.04, gy0 + (j + 1) * py - 0.04
            bw = (yb - ya - slot * (bars - 1)) / bars
            for b in range(bars):
                y0 = ya + b * (bw + slot)
                k.box("Grate", (xa, xb), (y0, y0 + bw), (H - 0.12, H))
    # Side beams (I-section web + bottom flange): full span, define the floor.
    for s in (-1, 1):
        k.box("Metal", (-hw, hw), (s * hd, s * (hd - 0.45)), (0.25, H - neon_h), bevel=0.04, axes="x")
        k.box("Metal", (-hw, hw), (s * hd, s * (hd - 0.8)), (0, 0.25), bevel=0.04, axes="x")
    # Fish-belly underside ribs across the width.
    for i in range(5):
        xc = -hw + W * (i + 0.5) / 5
        profile = [(-hd + 0.45, H - 0.6), (-0.45 * hd, 0.12), (0.45 * hd, 0.12), (hd - 0.45, H - 0.6),
                   (hd - 0.45, H - 0.2), (-hd + 0.45, H - 0.2)]
        k.prism("Metal", profile, "x", xc - 0.14, xc + 0.14)
    # Longitudinal stringers, end beams and hinge barrels on the outer (-X) end.
    for yc in (-hd / 2, 0.0, hd / 2):
        k.box("Metal", (-hw, hw), (yc - 0.12, yc + 0.12), (H - 0.55, H - 0.2), bevel=0.03, axes="x")
    k.box("Metal", (-hw, -hw + 0.4), (-hd + 0.45, hd - 0.45), (0.3, H - 0.2), bevel=0.04)
    k.box("Metal", (hw - 0.4, hw), (-hd + 0.45, hd - 0.45), (0.3, H - neon_h), bevel=0.04)
    for y0, y1 in ((-hd + 1.5, -hd + 4.5), (hd - 4.5, hd - 1.5)):
        k.cyl("Metal", (-hw + 0.25, (y0 + y1) / 2, 0.55), "y", 0.25, y1 - y0, seg=12)


def build_shutter(k):
    """Roller shutter: ribbed metal slats between guide rails, heavy dark bottom bar, neon warning stripes."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    guide_w, bar_h = 0.3, 1.0
    for s in (-1, 1):
        # Guide rail (defines +/-X, floor and top) with a neon strip on both faces (define +/-Y).
        k.box("Metal", (s * hw, s * (hw - guide_w)), (-hd + 0.04, hd - 0.04), (0, H), bevel=0.04, axes="z")
        for t in (-1, 1):
            k.box("Neon", (s * (hw - 0.06), s * (hw - guide_w + 0.06)), (t * hd, t * (hd - 0.04)), (0.15, H - 0.15))
    # Slats: curved profile extruded along X, stacked from the bottom bar to the top; tucked into the guides.
    x0, x1 = -hw + guide_w - 0.08, hw - guide_w + 0.08
    n = max(1, round((H - bar_h) / 0.5))
    p = (H - bar_h) / n
    for i in range(n):
        z0 = bar_h + i * p
        profile = [(-0.09, z0), (0.09, z0), (0.14, z0 + 0.25 * p), (0.14, z0 + 0.75 * p), (0.09, z0 + p),
                   (-0.09, z0 + p), (-0.14, z0 + 0.75 * p), (-0.14, z0 + 0.25 * p)]
        k.prism("Metal", profile, "x", x0, x1)
    # Heavy bottom bar with slanted neon hazard stripes on both faces.
    k.box("Dark", (-hw + guide_w - 0.05, hw - guide_w + 0.05), (-0.24, 0.24), (0, bar_h), bevel=0.06, seg=2)
    stripe_w, slant, pitch = 0.28, 0.32, 0.72
    u0, u1 = -hw + guide_w + 0.12, hw - guide_w - 0.12
    count = max(1, int((u1 - u0 - stripe_w - slant) / pitch) + 1)
    start = (u0 + u1) / 2 - ((count - 1) * pitch + stripe_w + slant) / 2
    z0, z1 = 0.18, bar_h - 0.18
    for t in (-1, 1):
        y0, y1 = sorted((t * 0.24, t * 0.29))
        for i in range(count):
            xa = start + i * pitch
            k.hexa("Neon", [(xa, y0, z0), (xa + stripe_w, y0, z0), (xa + stripe_w, y1, z0), (xa, y1, z0),
                            (xa + slant, y0, z1), (xa + stripe_w + slant, y0, z1),
                            (xa + stripe_w + slant, y1, z1), (xa + slant, y1, z1)])


def build_signal_lamp(k):
    """Railway signal head: dark housing + rounded backboard, three neon lenses with visor hoods (-Y), metal bracket (+Y)."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    y_front = -0.3                     # housing front face
    house_top = 0.825 * H
    k.box("Dark", (-0.31 * W, 0.31 * W), (y_front, 0.3 * D), (0, house_top), bevel=0.1, seg=2)  # housing (floor)
    k.box("Dark", (-hw, hw), (y_front + 0.06, y_front + 0.16), (0.15, house_top - 0.15),
          bevel=0.32, seg=3, axes="y")                                                           # backboard (X)
    r_lens = 0.15 * W
    pitch = (house_top - 0.3) / 3
    for i in range(3):
        zc = 0.15 + pitch * (i + 0.5)
        k.cyl("Neon", (0.0, y_front - 0.04, zc), "y", r_lens, 0.08, seg=16)
        # Visor hood: annular sector over the lens, extruded forward to the front (defines -Y).
        r_in, r_out, a0, a1, steps = r_lens + 0.06, r_lens + 0.12, math.radians(-20), math.radians(200), 10
        angles = [a0 + (a1 - a0) * t / steps for t in range(steps + 1)]
        outline = [(r_out * math.cos(a), zc + r_out * math.sin(a)) for a in angles]
        outline += [(r_in * math.cos(a), zc + r_in * math.sin(a)) for a in reversed(angles)]
        k.prism("Dark", outline, "y", -hd, y_front + 0.01)
    # Mounting bracket: back plate, vertical strap (defines +Y) and top arm (defines the top) with a clamp block.
    y_bp = 0.3 * D
    k.box("Metal", (-0.35, 0.35), (y_bp, y_bp + 0.12), (0.5, house_top - 0.4), bevel=0.03)
    k.box("Metal", (-0.16, 0.16), (y_bp + 0.12, hd), (0.3 * H, H), bevel=0.03)
    k.box("Metal", (-0.16, 0.16), (0.0, hd), (H - 0.22, H), bevel=0.03)
    k.box("Metal", (-0.25, 0.25), (0.05, 0.4), (house_top - 0.02, H - 0.22), bevel=0.03)


def build_subway_car(k):
    """Derailed-metro landmark, upright and intact: rounded painted shell, window band, doors, neon strips,
    bogies, rust-streaked skirt, roof pods, raked cab with headlights at +X. Designed at 30 x 10 x 10;
    positions scale with the MODULES size."""
    L, H, D = k.W, k.H, k.D
    hl, hd = L / 2, D / 2
    sx, sy, sz = L / 30.0, D / 10.0, H / 10.0

    def X(v):
        return v * sx

    def Y(v):
        return v * sy

    def Z(v):
        return v * sz

    # Body shell: rounded cross-section lofted along X, tapering into a raked nose (front face at x_nose).
    right = [(4.30, 2.60), (4.70, 2.75), (4.85, 3.10), (4.85, 7.80)]
    right += [(3.35 + 1.5 * math.cos(math.radians(18 * i)), 7.80 + 1.5 * math.sin(math.radians(18 * i)))
              for i in range(1, 6)]
    profile = [(Y(y), Z(z)) for y, z in right + [(-y, z) for y, z in reversed(right)]]
    z_floor = Z(2.6)

    def taper(ky, kz):
        return [(y * ky, z_floor + (z - z_floor) * kz) for y, z in profile]

    x_rear, x_nose = X(-14.6), X(14.8)
    k.loft_x("Paint", [(x_rear, profile), (X(12.9), profile), (X(14.1), taper(0.965, 0.9)),
                       (x_nose, taper(0.93, 0.8))])

    # Side details (mirrored): doors with recessed dark leaves inside painted frames, then between the doors a
    # dark window band with glass panes, the neon strip under the windows, a metal rub rail (defines +/-Y)
    # and rust streaks running down from it.
    w = Y(4.85)
    doors = [X(-9.0), X(-0.5), X(8.0)]
    half_door, frame = X(1.15), X(0.2)
    intervals, cursor = [], X(-14.2)
    for c in doors:
        intervals.append((cursor, c - half_door - frame))
        cursor = c + half_door + frame
    intervals.append((cursor, X(12.7)))
    for s in (-1, 1):
        def ys(a, b):
            return (s * a, s * b)

        for c in doors:
            k.box("Dark", (c - half_door, c + half_door), ys(w, w + 0.05), (Z(2.95), Z(7.55)))
            for gx0, gx1 in ((c - half_door + 0.15, c - 0.08), (c + 0.08, c + half_door - 0.15)):
                k.box("Glass", (gx0, gx1), ys(w + 0.05, w + 0.08), (Z(5.2), Z(7.25)))
            for fx0, fx1 in ((c - half_door - frame, c - half_door), (c + half_door, c + half_door + frame)):
                k.box("Paint", (fx0, fx1), ys(w - 0.02, w + 0.12), (Z(2.95), Z(7.55)), bevel=0.02)
            k.box("Paint", (c - half_door - frame, c + half_door + frame), ys(w - 0.02, w + 0.12),
                  (Z(7.55), Z(7.75)), bevel=0.02)
        for a, b in intervals:
            k.box("Dark", (a, b), ys(w - 0.02, w + 0.04), (Z(5.25), Z(7.45)))
            n = max(1, round((b - a - 0.35) / 2.35))
            ww = (b - a - 0.35 * (n + 1)) / n
            for i in range(n):
                gx0 = a + 0.35 + i * (ww + 0.35)
                k.box("Glass", (gx0, gx0 + ww), ys(w + 0.04, w + 0.07), (Z(5.45), Z(7.25)))
            k.box("Neon", (a, b), ys(w - 0.02, w + 0.08), (Z(4.95), Z(5.15)))
            k.box("Metal", (a, b), ys(w - 0.02, hd), (Z(3.55), Z(3.8)), bevel=0.03, axes="x")
            for frac, length in ((0.18, 0.45), (0.5, 0.28), (0.83, 0.6)):
                xc = a + (b - a) * frac
                k.box("Rust", (xc - 0.07, xc + 0.07), ys(w - 0.02, w + 0.03), (Z(3.55) - length, Z(3.56)))
        # Rust lower skirt between the bogies and at both ends.
        for a, b in ((X(-7.4), X(7.4)), (X(-14.3), X(-12.9)), (X(12.6), X(13.8))):
            k.box("Rust", (a, b), ys(Y(4.25), Y(4.6)), (Z(2.05), Z(2.75)), bevel=0.03, axes="x")

    # Running gear: two bogies with big wheels touching z = 0 (defines the floor).
    rw = Z(0.95)
    for c in (X(-10.2), X(10.2)):
        for s in (-1, 1):
            k.box("Metal", (c - X(2.4), c + X(2.4)), (s * Y(3.35), s * Y(3.8)), (Z(0.7), Z(1.55)), bevel=0.06)
        for dx in (-X(1.4), X(1.4)):
            for s in (-1, 1):
                k.cyl("Metal", (c + dx, s * Y(3.12), rw), "y", rw, Y(0.32), seg=16)
                k.box("Dark", (c + dx - 0.3, c + dx + 0.3), (s * Y(3.3), s * Y(3.9)), (Z(0.6), Z(1.3)), bevel=0.04)
            k.cyl("Metal", (c + dx, 0.0, rw), "y", Z(0.16), Y(5.9), seg=8)
        k.box("Metal", (c - X(0.45), c + X(0.45)), (-Y(3.4), Y(3.4)), (Z(1.0), Z(1.5)), bevel=0.04)
        k.box("Dark", (c - X(0.9), c + X(0.9)), (-Y(2.6), Y(2.6)), (Z(1.5), Z(2.65)), bevel=0.05)
    for a, b in ((X(-7.2), X(-3.0)), (X(-2.4), X(2.4)), (X(3.0), X(7.2))):
        k.box("Dark", (a, b), (-Y(3.7), Y(3.7)), (Z(1.7), Z(2.65)), bevel=0.06)

    # Roof equipment pods with grilles (grilles define the top).
    for a, b in ((X(-11.5), X(-4.0)), (X(2.5), X(10.0))):
        k.box("Metal", (a, b), (-Y(2.7), Y(2.7)), (Z(9.1), Z(9.85)), bevel=0.25, seg=2)
        k.box("Grate", (a + 0.6, b - 0.6), (-Y(2.1), Y(2.1)), (Z(9.85) - 0.02, H))

    # Cab front (+X): windshield, destination display, headlights, anti-climber, coupler (defines +X).
    xf = x_nose
    k.box("Dark", (xf - 0.05, xf + 0.04), (-Y(3.8), Y(3.8)), (Z(5.0), Z(7.6)))
    k.box("Glass", (xf + 0.04, xf + 0.08), (-Y(3.5), Y(3.5)), (Z(5.3), Z(7.3)))
    k.box("Dark", (xf + 0.04, xf + 0.1), (-0.1, 0.1), (Z(5.3), Z(7.3)))
    k.box("Neon", (xf - 0.02, xf + 0.06), (-Y(1.6), Y(1.6)), (Z(7.66), Z(7.84)))
    for s in (-1, 1):
        k.cyl("Dark", (xf + 0.03, s * Y(3.2), Z(3.95)), "x", Z(0.48), 0.1, seg=16)
        k.cyl("Neon", (xf + 0.1, s * Y(3.2), Z(3.95)), "x", Z(0.32), 0.08, seg=16)
    k.box("Metal", (xf - 0.1, xf + 0.15), (-Y(3.6), Y(3.6)), (Z(2.65), Z(3.15)), bevel=0.04)
    k.cyl("Metal", ((xf - 0.3 + hl - 0.28) / 2, 0.0, Z(2.52)), "x", Z(0.18), (hl - 0.28) - (xf - 0.3), seg=8)
    k.box("Metal", (hl - 0.28, hl), (-0.45, 0.45), (Z(2.2), Z(2.85)), bevel=0.04)

    # Rear end (-X): gangway frame (defines -X) and bellows, coupler, tail lights, rear windows.
    xr = x_rear
    k.box("Dark", (-hl, -hl + 0.15), (-Y(2.0), Y(2.0)), (Z(2.8), Z(8.7)), bevel=0.05)
    k.box("Dark", (-hl + 0.15, xr + 0.05), (-Y(1.75), Y(1.75)), (Z(3.0), Z(8.5)))
    for xa in (-hl + 0.22, -hl + 0.34):
        k.box("Dark", (xa, xa + 0.05), (-Y(1.85), Y(1.85)), (Z(2.9), Z(8.6)))
    k.box("Metal", (-hl, -hl + 0.28), (-0.45, 0.45), (Z(2.2), Z(2.85)), bevel=0.04)
    k.cyl("Metal", ((-hl + 0.28 + xr + 0.3) / 2, 0.0, Z(2.52)), "x", Z(0.18), (xr + 0.3) - (-hl + 0.28), seg=8)
    for s in (-1, 1):
        k.cyl("Neon", (xr - 0.04, s * Y(3.4), Z(4.0)), "x", Z(0.22), 0.08, seg=12)
        k.box("Glass", (xr - 0.05, xr + 0.02), (s * Y(2.4), s * Y(3.9)), (Z(5.4), Z(7.2)))


# ----------------------------------------------------------------------------------------------------------------------
# Outdoor plaza modules
# ----------------------------------------------------------------------------------------------------------------------
def build_stone_arch(k):
    """One bay of a cream stone arcade / viaduct: half-piers (1.5 wide) on both seams on a concrete plinth, a
    segmental arch of alternating-depth voussoirs with a keystone, spandrel wall, string course and cornice.
    The opening ARCH_CLEAR_OPENING (x in [-2.5, 2.5], z in [0, 7]) stays clear: the arch springs at z = 7."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    ox0, ox1, _, z_spring = ARCH_CLEAR_OPENING
    xo = (ox1 - ox0) / 2                       # opening half-width; piers cover |x| >= xo
    z_plinth, z_impost = 0.9, z_spring - 0.4
    z_string, z_cornice = H - 0.8, H - 0.55
    rise, ring = 1.6, 0.55                     # segmental arch rise above the springing line, voussoir depth
    R = (xo * xo + rise * rise) / (2.0 * rise)
    zc = z_spring + rise - R                   # arch circle center (0, zc)
    a_r = math.atan2(z_spring - zc, xo)        # springing angle on the right; left is pi - a_r

    def arc(radius, a0, a1, steps):
        return [(radius * math.cos(a0 + (a1 - a0) * t / steps), zc + radius * math.sin(a0 + (a1 - a0) * t / steps))
                for t in range(steps + 1)]

    for s in (-1, 1):
        # Concrete plinth (defines the floor and +/-Y), rusticated pier courses, impost block. All stay at |x| >= xo.
        k.box("Concrete", (s * hw, s * xo), (-hd, hd), (0, z_plinth), bevel=0.05)
        courses = 6
        pitch = (z_impost - z_plinth) / courses
        for i in range(courses):
            k.box("Stone", (s * hw, s * xo), (-hd + 0.1, hd - 0.1),
                  (z_plinth + i * pitch, z_plinth + (i + 1) * pitch), bevel=0.05)
        k.box("Stone", (s * hw, s * xo), (-hd + 0.05, hd - 0.05), (z_impost, z_spring), bevel=0.04)
    # Spandrel wall: everything between the springing line and the string course, minus the arch hole (cut 0.02
    # wider than the voussoir intrados so no coplanar faces fight under the arch).
    rh = R + 0.02
    xh = math.sqrt(rh * rh - (z_spring - zc) ** 2)
    a_h = math.atan2(z_spring - zc, xh)
    wall = [(-hw, z_spring)] + arc(rh, math.pi - a_h, a_h, 24) + [(hw, z_spring), (hw, z_string), (-hw, z_string)]
    k.prism("Stone", wall, "y", -hd + 0.2, hd - 0.2)
    # Voussoirs (alternating depth reads as separate stones) and the keystone in the middle slot.
    n = 9
    step = (math.pi - 2.0 * a_r) / n
    for i in range(n):
        a0, a1 = a_r + i * step, a_r + (i + 1) * step
        inner = arc(R, a0, a1, 2)
        if i == n // 2:
            kw = 0.45
            k.prism("Stone", inner + [(-kw, z_string), (kw, z_string)], "y", -hd + 0.04, hd - 0.04)
            continue
        depth = hd - (0.12 if i % 2 == 0 else 0.17)
        k.prism("Stone", inner + arc(R + ring, a1, a0, 2), "y", -depth, depth)
    # String course and the projecting cornice (defines the top and +/-Y).
    k.box("Stone", (-hw, hw), (-hd + 0.05, hd - 0.05), (z_string, z_cornice), bevel=0.04, axes="x")
    k.box("Stone", (-hw, hw), (-hd, hd), (z_cornice, H), bevel=0.08, seg=2, axes="x")


def build_stone_panel(k):
    """Cream stone facade panel for station entrances: concrete plinth, ashlar courses in running bond (grooves show
    the backing), coping, and a blue-framed recessed enamel panel with a neon tube under it. Detail on -Y."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    z_plinth, z_band, z_cope = 0.9, H - 1.0, H - 0.65
    y_back = -hd + 0.3 * D                 # front face of the stone backing
    y_face = y_back - 0.12                 # front face of the ashlar blocks
    k.box("Concrete", (-hw, hw), (-hd, hd), (0, z_plinth), bevel=0.06, seg=2, axes="x")   # plinth (floor, +/-Y)
    k.box("Stone", (-hw, hw), (y_back, hd), (z_plinth, z_band))                           # backing (+Y face)
    # Recessed panel window in the ashlar: Blue frame around an enamel plate.
    zc = 0.525 * H
    hole = (-1.75, 1.75, zc - 1.9, zc + 1.9)
    # Ashlar courses, running bond. Joints are 0.05 grooves; a seam only gets a half-groove where a joint falls on it.
    block, groove = 2.0, 0.05
    rows = max(1, round((z_band - z_plinth) / 0.8))
    pitch = (z_band - z_plinth) / rows
    for r in range(rows):
        za, zb = z_plinth + r * pitch, z_plinth + (r + 1) * pitch
        offset = 0.0 if r % 2 == 0 else block / 2
        seam_joint = abs(math.remainder(offset, block)) < 1e-6
        xs = [-hw]
        x = -hw + (offset if offset > 0 else block)
        while x < hw - 1e-6:
            xs.append(x)
            x += block
        xs.append(hw)
        for xa, xb in zip(xs, xs[1:]):
            x0 = xa + (groove / 2 if (xa > -hw + 1e-6 or seam_joint) else 0.0)
            x1 = xb - (groove / 2 if (xb < hw - 1e-6 or seam_joint) else 0.0)
            for px0, px1, pz0, pz1 in _subtract_rect((x0, x1, za + groove / 2, zb - groove / 2), hole):
                if px1 - px0 > 0.04 and pz1 - pz0 > 0.04:
                    k.box("Stone", (px0, px1), (y_face, y_back), (pz0, pz1))
    fx0, fx1, fz0, fz1 = hole
    t = 0.2
    yf = (y_face - 0.1, y_back)
    k.box("Blue", (fx0, fx1), yf, (fz1 - t, fz1), bevel=0.03)
    k.box("Blue", (fx0, fx1), yf, (fz0, fz0 + t), bevel=0.03)
    for xa, xb in ((fx0, fx0 + t), (fx1 - t, fx1)):
        k.box("Blue", (xa, xb), yf, (fz0 + t, fz1 - t), bevel=0.03)
    k.box("Enamel", (fx0 + t + 0.15, fx1 - t - 0.15), (y_back - 0.04, y_back), (fz0 + t + 0.15, fz1 - t - 0.15))
    k.box("Blue", (fx0 + t + 0.15, fx1 - t - 0.15), (y_back - 0.07, y_back - 0.04), (zc - 0.3, zc + 0.3))
    # Neon tube in a blue channel under the panel.
    k.box("Blue", (fx0, fx1), (y_face - 0.06, y_face), (fz0 - 0.36, fz0 - 0.14), bevel=0.02)
    k.cyl("Neon", (0.0, y_face - 0.11, fz0 - 0.25), "x", 0.05, fx1 - fx0 - 0.2, seg=8)
    # Band and coping (coping defines the top and +/-Y).
    k.box("Stone", (-hw, hw), (y_face - 0.08, hd), (z_band, z_cope), bevel=0.04, axes="x")
    k.box("Stone", (-hw, hw), (-hd, hd), (z_cope, H), bevel=0.08, seg=2, axes="x")


def build_paving_tile(k):
    """Terracotta paving field: 7 x 7 pavers of 2 x 2 studs inside a 1-stud soldier-course border, on a concrete
    grout bed showing in recessed joints. Joints at the edges are half-width, so it tiles seamlessly in X and Y."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    grout, chamfer = 0.12, 0.05
    z_bed = H - 0.08
    k.box("Concrete", (-hw, hw), (-hd, hd), (0, z_bed))   # grout bed (defines X, Y and the floor)

    def paver(x0, x1, y0, y1):
        x0, x1, y0, y1 = x0 + grout / 2, x1 - grout / 2, y0 + grout / 2, y1 - grout / 2
        z0, c = z_bed - 0.04, chamfer      # chamfered top edge (the top face defines z = H)
        k.hexa("Terracotta", [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                              (x0 + c, y0 + c, H), (x1 - c, y0 + c, H), (x1 - c, y1 - c, H), (x0 + c, y1 - c, H)])

    border = 1.0
    nx = max(1, round(W / 2.0))
    for i in range(nx):                                    # border along -Y / +Y (full width)
        xa, xb = -hw + W * i / nx, -hw + W * (i + 1) / nx
        paver(xa, xb, -hd, -hd + border)
        paver(xa, xb, hd - border, hd)
    ny = max(1, round((D - 2 * border) / 2.0))
    for j in range(ny):                                    # border along -X / +X
        ya, yb = -hd + border + (D - 2 * border) * j / ny, -hd + border + (D - 2 * border) * (j + 1) / ny
        paver(-hw, -hw + border, ya, yb)
        paver(hw - border, hw, ya, yb)
    fx = max(1, round((W - 2 * border) / 2.0))
    for i in range(fx):                                    # field
        xa, xb = -hw + border + (W - 2 * border) * i / fx, -hw + border + (W - 2 * border) * (i + 1) / fx
        for j in range(ny):
            ya, yb = -hd + border + (D - 2 * border) * j / ny, -hd + border + (D - 2 * border) * (j + 1) / ny
            paver(xa, xb, ya, yb)


def build_signal_booth(k):
    """Small railway signal booth: concrete plinth and step, cream stone walls, chest-height windows with blue frames
    on all four sides (front window shares the -Y face with a blue door), Hazard-striped band, blue fascia,
    terracotta hipped roof with eaves and a neon warning lamp housing on top."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    wall = hw - 0.6                        # 2.4: wall half-size
    z_base, z_sill, z_head, z_fascia, z_eave = 0.6, 2.3, 4.1, 5.15, 5.4

    def face_box(face, u, z, w, role, bevel=0.0):
        """Box on one wall face; u runs left-to-right seen from outside, w is the distance from the center."""
        (u0, u1), (w0, w1) = u, w
        if face == "-y":
            k.box(role, (u0, u1), (-w0, -w1), z, bevel=bevel)
        elif face == "+y":
            k.box(role, (-u0, -u1), (w0, w1), z, bevel=bevel)
        elif face == "+x":
            k.box(role, (w0, w1), (u0, u1), z, bevel=bevel)
        else:
            k.box(role, (-w0, -w1), (-u0, -u1), z, bevel=bevel)

    k.box("Concrete", (-hw + 0.3, hw - 0.3), (-hd + 0.3, hd - 0.3), (0, z_base), bevel=0.06)      # plinth
    k.box("Concrete", (-1.9, -0.4), (-hd, -hd + 0.3), (0, 0.32), bevel=0.04)                      # door step (-Y)
    k.box("Stone", (-wall, wall), (-wall, wall), (z_base, z_sill))                                # lower walls
    k.box("Stone", (-wall, wall), (-wall, wall), (z_head, z_fascia))                              # upper walls
    pier = 0.45
    for sx in (-1, 1):
        for sy in (-1, 1):
            k.box("Stone", (sx * wall, sx * (wall - pier)), (sy * wall, sy * (wall - pier)), (z_sill, z_head))
    k.box("Dark", (-wall + 0.3, wall - 0.3), (-wall + 0.3, wall - 0.3), (z_sill, z_head))      # dark interior
    # Windows: glass pane recessed in each opening, blue sill / head / jambs / mullion around it.
    span = wall - pier
    openings = {"-y": (-0.35, span), "+y": (-span, span), "+x": (-span, span), "-x": (-span, span)}
    for face, (ua, ub) in openings.items():
        face_box(face, (ua, ub), (z_sill, z_head), (wall - 0.15, wall - 0.1), "Glass")
        face_box(face, (ua - 0.1, ub + 0.1), (z_sill - 0.12, z_sill + 0.04), (wall - 0.1, wall + 0.15), "Blue", 0.03)
        face_box(face, (ua - 0.1, ub + 0.1), (z_head - 0.04, z_head + 0.12), (wall - 0.1, wall + 0.12), "Blue", 0.03)
        for ja, jb in ((ua - 0.1, ua + 0.04), (ub - 0.04, ub + 0.1)):
            face_box(face, (ja, jb), (z_sill + 0.04, z_head - 0.04), (wall - 0.1, wall + 0.1), "Blue", 0.02)
        m = (ua + ub) / 2
        face_box(face, (m - 0.05, m + 0.05), (z_sill + 0.04, z_head - 0.04), (wall - 0.12, wall + 0.05), "Blue")
    face_box("-y", (-span, -0.45), (z_sill, z_head), (wall - 0.3, wall), "Stone")        # wall beside the front window
    # Front door (Blue, with a small glass light) and the neon sign above the front window.
    face_box("-y", (-1.75, -0.55), (z_base, 3.9), (wall, wall + 0.08), "Blue", 0.03)
    face_box("-y", (-1.5, -0.8), (2.6, 3.5), (wall + 0.08, wall + 0.1), "Glass")
    face_box("-y", (-1.6, 1.6), (4.5, 4.7), (wall, wall + 0.07), "Neon")
    # Hazard-striped band around the booth below the windows (front/back bands cover the corners).
    zb0, zb1, wb = 1.45, 1.9, wall + 0.06
    for s in (-1, 1):
        k.stripes((-wb, wb, zb0, zb1), "y", s * wall, s * wb, 0.5)
        k.stripes((-wall, wall, zb0, zb1), "x", s * wall, s * wb, 0.5)
    # Blue fascia, terracotta eaves (define +/-X, +/-Y) and hipped roof, lamp housing on the ridge point.
    k.box("Blue", (-wall - 0.1, wall + 0.1), (-wall - 0.1, wall + 0.1), (z_fascia, z_eave), bevel=0.03)
    k.box("Terracotta", (-hw, hw), (-hd, hd), (z_eave, z_eave + 0.22), bevel=0.05)
    z_roof0, z_roof1 = z_eave + 0.22, H - 0.95
    k.frustum("Terracotta", 0.0, 0.0, z_roof0, z_roof1, hw - 0.15, 0.5)
    k.box("Dark", (-0.42, 0.42), (-0.42, 0.42), (z_roof1, z_roof1 + 0.23), bevel=0.03)
    z_lens0, z_lens1 = z_roof1 + 0.23, H - 0.24
    k.cyl("Neon", (0.0, 0.0, (z_lens0 + z_lens1) / 2), "z", 0.28, z_lens1 - z_lens0, seg=16)
    for cx, cy in ((0.33, 0.0), (-0.33, 0.0), (0.0, 0.33), (0.0, -0.33)):
        k.box("Metal", (cx - 0.03, cx + 0.03), (cy - 0.03, cy + 0.03), (z_lens0, z_lens1))
    k.cyl("Dark", (0.0, 0.0, H - 0.12), "z", 0.36, 0.24, seg=16)                                # cap (defines top)


def build_warning_lamp(k):
    """Industrial warning lamp: dark base plate and pedestal, neon dome lens inside a metal cage, dark top hub."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    k.box("Dark", (-hw, hw), (-hd, hd), (0, 0.14), bevel=0.04)                 # base plate (defines X, Y, floor)
    for sx in (-1, 1):
        for sy in (-1, 1):
            k.cyl("Metal", (sx * (hw - 0.14), sy * (hd - 0.14), 0.16), "z", 0.05, 0.04, seg=8)   # bolts
    k.cyl("Dark", (0.0, 0.0, 0.3), "z", 0.3, 0.32, seg=16)                     # pedestal
    k.cyl("Dark", (0.0, 0.0, 0.5), "z", 0.46, 0.08, seg=16)                    # lens seat
    k.lathe_z("Neon", 0.0, 0.0, [(0.4, 0.54), (0.4, 0.96), (0.37, 1.07), (0.29, 1.16), (0.16, 1.22), (0.0, 1.24)])
    r_cage, z_top = 0.48, H - 0.27
    for ang in range(0, 360, 90):
        cx, cy = r_cage * math.cos(math.radians(ang)), r_cage * math.sin(math.radians(ang))
        k.box("Metal", (cx - 0.03, cx + 0.03), (cy - 0.03, cy + 0.03), (0.54, z_top))
    for z in (0.78, 1.08):
        k.torus("Metal", (0.0, 0.0, z), "z", r_cage, 0.03, seg_major=16, seg_minor=4)
    k.box("Metal", (-r_cage - 0.03, r_cage + 0.03), (-0.03, 0.03), (z_top - 0.06, z_top))
    k.box("Metal", (-0.03, 0.03), (-r_cage - 0.03, r_cage + 0.03), (z_top - 0.06, z_top))
    k.cyl("Dark", (0.0, 0.0, (z_top - 0.02 + H) / 2), "z", 0.16, H - z_top + 0.02, seg=16)   # hub (defines top)


def build_planter(k):
    """Cream stone planter box: plinth, walls with ribs, chunky rim, dark soil and low-poly shrubs inside the bounds."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    z_plinth, z_rim0, z_rim1, rim = 0.3, 1.55, 1.85, 0.45
    k.box("Stone", (-hw + 0.1, hw - 0.1), (-hd + 0.1, hd - 0.1), (0, z_plinth), bevel=0.05)
    t, inset = 0.3, 0.15
    for s in (-1, 1):
        k.box("Stone", (-hw + inset, hw - inset), (s * (hd - inset), s * (hd - inset - t)), (z_plinth, z_rim0))
        k.box("Stone", (s * (hw - inset), s * (hw - inset - t)), (-(hd - inset - t), hd - inset - t),
              (z_plinth, z_rim0))
        for xc in (-hw / 2, 0.0, hw / 2):                                       # ribs on the long faces
            k.box("Stone", (xc - 0.15, xc + 0.15), (s * (hd - inset), s * (hd - inset + 0.08)), (z_plinth, z_rim0),
                  bevel=0.03)
        # Rim frame (defines X and Y).
        k.box("Stone", (-hw, hw), (s * hd, s * (hd - rim)), (z_rim0, z_rim1), bevel=0.06)
        k.box("Stone", (s * hw, s * (hw - rim)), (-(hd - rim), hd - rim), (z_rim0, z_rim1), bevel=0.06)
    k.box("Dark", (-(hw - rim), hw - rim), (-(hd - rim), hd - rim), (z_plinth, z_rim1 - 0.15))   # soil
    # Shrubs: (x, y, radius, scale, rot_z, subdiv, top). The middle one defines the top (z = H).
    shrubs = [(-2.6, 0.1, 0.85, (1.0, 0.95, 0.85), 0.3, 2, 2.55),
              (-1.2, -0.2, 0.8, (1.0, 0.9, 0.9), 1.1, 2, 2.5),
              (0.2, 0.05, 1.0, (1.1, 0.95, 0.85), 0.6, 2, H),
              (1.7, 0.2, 0.85, (1.0, 0.95, 0.9), 2.0, 2, 2.7),
              (2.85, -0.15, 0.62, (1.0, 1.0, 0.95), 0.9, 2, 2.35),
              (-1.9, 0.55, 0.45, (1.0, 1.0, 1.0), 0.0, 1, 2.2),
              (1.0, -0.6, 0.45, (1.0, 1.0, 1.0), 0.5, 1, 2.25)]
    for x, y, r, sc, rz, sub, top in shrubs:
        k.blob("Foliage", (x, y, 0.0), r, sc, rz, sub, top=top)


def build_ticket_kiosk(k):
    """Station ticket kiosk: cream stone base, blue body, glass screen in a dark bezel, enamel instruction plate,
    neon sign strip on the -Y face, blue canopy with a neon front edge and a dark cap."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    z_base, z_body, z_canopy0, z_canopy1 = 0.7, 5.6, 6.3, 6.65
    y_front = -1.0
    k.box("Stone", (-hw + 0.15, hw - 0.15), (-hd + 0.15, hd - 0.15), (0, z_base), bevel=0.06)   # base (floor)
    k.box("Blue", (-1.1, 1.1), (y_front, -y_front), (z_base, z_body), bevel=0.08, axes="z")     # body
    k.box("Blue", (-0.7, 0.7), (-0.7, 0.7), (z_body, z_canopy0), bevel=0.04)                    # neck
    k.box("Dark", (-0.9, 0.9), (y_front - 0.03, y_front), (3.05, 4.45))                          # bezel
    k.box("Glass", (-0.75, 0.75), (y_front - 0.05, y_front - 0.03), (3.2, 4.3))                  # screen
    k.box("Enamel", (-0.6, 0.6), (y_front - 0.03, y_front), (2.0, 2.8))                          # instructions
    k.box("Blue", (-0.55, 0.55), (y_front - 0.25, y_front), (1.8, 1.9), bevel=0.02)              # ticket tray
    k.box("Neon", (-0.95, 0.95), (y_front - 0.08, y_front), (4.8, 5.2))                          # sign strip
    # Canopy (defines X and +Y), neon strip on its front edge (defines -Y), dark cap (defines the top).
    k.box("Blue", (-hw, hw), (-hd + 0.08, hd), (z_canopy0, z_canopy1), bevel=0.04)
    k.box("Neon", (-hw + 0.2, hw - 0.2), (-hd, -hd + 0.08), (z_canopy0 + 0.08, z_canopy1 - 0.08))
    k.box("Dark", (-hw + 0.2, hw - 0.2), (-hd + 0.2, hd - 0.2), (z_canopy1, H), bevel=0.05)


def build_awning(k):
    """Station-entrance canopy: blue steel wall beam (+Y), sloped side frames, rafters, gussets and front fascia,
    terracotta roof slab falling toward the front (-Y), neon strip along the underside of the front edge."""
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    yb, yf = hd - 0.2, -hd + 0.15                 # slab back / front edge
    zb_top, zf_top, slab_t = H - 0.15, H - 0.45, 0.2

    def slab_bottom(y):
        return zf_top - slab_t + (y - yf) * (zb_top - zf_top) / (yb - yf)

    k.box("Blue", (-hw, hw), (yb, hd), (0, H), bevel=0.04, axes="x")       # wall beam (defines +Y, floor, top)
    k.prism("Terracotta", [(yf, zf_top - slab_t), (yb, zb_top - slab_t), (yb, zb_top), (yf, zf_top)],
            "x", -hw + 0.25, hw - 0.25)
    for s in (-1, 1):                                                       # side frames (define X and -Y)
        k.prism("Blue", [(-hd, slab_bottom(-hd) - 0.3), (yb, slab_bottom(yb) - 0.3), (yb, zb_top + 0.05),
                         (-hd, zf_top + 0.05)], "x", s * hw, s * (hw - 0.25))
    for xc in (-hw / 2, 0.0, hw / 2):                                       # rafters under the slab
        y0 = -hd + 0.25
        k.prism("Blue", [(y0, slab_bottom(y0) - 0.2), (yb, slab_bottom(yb) - 0.2), (yb, slab_bottom(yb) + 0.02),
                         (y0, slab_bottom(y0) + 0.02)], "x", xc - 0.08, xc + 0.08)
    for xc in (-hw + 0.125, -hw / 2, hw / 2, hw - 0.125):                   # gussets against the wall beam
        k.prism("Blue", [(yb, 0.15), (yb, slab_bottom(yb) - 0.15), (yb - 1.5, slab_bottom(yb - 1.5) - 0.18)],
                "x", xc - 0.06, xc + 0.06)
    k.box("Blue", (-hw + 0.25, hw - 0.25), (-hd, -hd + 0.25), (zf_top - 0.55, zf_top + 0.05), bevel=0.03,
          axes="x")                                                         # front fascia
    yn0, yn1 = -hd + 0.35, -hd + 0.55
    k.box("Neon", (-hw + 0.45, hw - 0.45), (yn0, yn1), (slab_bottom(yn0) - 0.1, slab_bottom(yn0) + 0.02))


BUILDERS = {
    "WallPanel": build_wall_panel,
    "FloorTrim": build_floor_trim,
    "Railing": build_railing,
    "PipeBank": build_pipe_bank,
    "BridgeDeckSkin": build_bridge_deck,
    "ShutterSkin": build_shutter,
    "SignalLamp": build_signal_lamp,
    "SubwayCarShell": build_subway_car,
    "StoneArch": build_stone_arch,
    "StonePanel": build_stone_panel,
    "PavingTile": build_paving_tile,
    "SignalBooth": build_signal_booth,
    "WarningLamp": build_warning_lamp,
    "Planter": build_planter,
    "TicketKiosk": build_ticket_kiosk,
    "Awning": build_awning,
}


# ----------------------------------------------------------------------------------------------------------------------
# Scene setup, materials, checks, export
# ----------------------------------------------------------------------------------------------------------------------
_PURGE_COLLECTIONS = ("objects", "collections", "meshes", "curves", "metaballs", "lattices", "armatures", "cameras",
                      "lights", "lightprobes", "speakers", "volumes", "pointclouds", "hair_curves", "grease_pencils",
                      "materials", "textures", "images", "node_groups", "worlds", "actions", "particles", "texts",
                      "cache_files", "movieclips", "masks", "sounds", "fonts")


def reset_to_empty_scene():
    """Empty whatever the user's startup file loaded, in-process only (see the module docstring for why this
    replaces read_factory_settings). Preferences, add-ons and extensions are left untouched."""
    scene = bpy.context.scene
    for other in list(bpy.data.scenes):
        if other != scene:
            bpy.data.scenes.remove(other)
    if scene.sequence_editor:
        scene.sequence_editor_clear()
    scene.timeline_markers.clear()
    for attr in _PURGE_COLLECTIONS:
        datablocks = getattr(bpy.data, attr, None)
        if datablocks is None:
            continue
        for block in list(datablocks):
            try:
                datablocks.remove(block)
            except (RuntimeError, ReferenceError) as ex:
                log(f"could not remove {attr}:{getattr(block, 'name', '?')} ({ex})")
    bpy.context.view_layer.update()
    return scene


def configure_scene(scene):
    """Explicit scene settings so results do not depend on the user's startup file."""
    scene.name = "FloodlineStationKit"
    units = scene.unit_settings
    units.system, units.scale_length, units.length_unit = "METRIC", 1.0, "METERS"  # 1 unit = 1 stud
    scene.cursor.location = (0.0, 0.0, 0.0)
    r = scene.render
    r.use_border = False
    r.film_transparent = False
    r.resolution_x, r.resolution_y = PREVIEW_RESOLUTION
    r.resolution_percentage = 100
    r.pixel_aspect_x = r.pixel_aspect_y = 1.0
    r.use_simplify = False
    r.use_motion_blur = False
    r.use_stamp = False
    r.use_compositing = True
    r.use_sequencer = False
    r.use_file_extension = True
    r.image_settings.file_format = "PNG"
    r.image_settings.color_mode = "RGB"
    r.image_settings.color_depth = "8"
    vs = scene.view_settings
    vs.view_transform = "AgX"
    vs.look = "AgX - Medium High Contrast"
    vs.exposure, vs.gamma, vs.use_curve_mapping = 0.0, 1.0, False
    scene.display_settings.display_device = "sRGB"


def srgb_to_linear(c8):
    c = c8 / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def principled(material):
    """Return the material's Principled BSDF (Blender 5.x creates node trees by default)."""
    nodes = material.node_tree.nodes
    bsdf = nodes.get("Principled BSDF")
    if bsdf is None:
        bsdf = nodes.new("ShaderNodeBsdfPrincipled")
        out = nodes.get("Material Output") or nodes.new("ShaderNodeOutputMaterial")
        material.node_tree.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    return bsdf


def build_materials():
    materials = {}
    for role, st in ROLES.items():
        mat = bpy.data.materials.new(f"M_{role}")
        bsdf = principled(mat)
        rgba = tuple(srgb_to_linear(c) for c in st["rgb"]) + (1.0,)
        alpha = st.get("alpha", 1.0)
        bsdf.inputs["Base Color"].default_value = rgba
        bsdf.inputs["Metallic"].default_value = st.get("metallic", 0.0)
        bsdf.inputs["Roughness"].default_value = st.get("roughness", 0.5)
        bsdf.inputs["Alpha"].default_value = alpha
        if st.get("emission"):
            bsdf.inputs["Emission Color"].default_value = rgba
            bsdf.inputs["Emission Strength"].default_value = st["emission"]
        if alpha < 1.0:
            mat.surface_render_method = "BLENDED"  # glTF exporter writes alphaMode BLEND
        mat.diffuse_color = rgba[:3] + (alpha,)    # solid-mode viewport color
        materials[role] = mat
    return materials


def check_module(name, spec, objects):
    """Contract checks before export. Returns (measured (W, H, D), triangle count, roles)."""
    W, H, D = (float(v) for v in spec["size"])
    lo, hi = Vector((math.inf,) * 3), Vector((-math.inf,) * 3)
    tris, roles = 0, []
    for obj in objects:
        role = obj.name[len(name) + 1:]
        if obj.name != f"{name}_{role}" or role not in ROLES:
            raise RuntimeError(f"{obj.name}: does not follow <Module>_<Role>")
        if (obj.location.length > 1e-9 or Vector(obj.rotation_euler).length > 1e-9
                or (obj.scale - Vector((1, 1, 1))).length > 1e-9 or obj.parent or obj.modifiers):
            raise RuntimeError(f"{obj.name}: transform must be identity with no parent/modifiers")
        mesh = obj.data
        for v in mesh.vertices:
            for i in range(3):
                lo[i] = min(lo[i], v.co[i])
                hi[i] = max(hi[i], v.co[i])
        mesh.calc_loop_triangles()
        tris += len(mesh.loop_triangles)
        roles.append(role)
    want_lo, want_hi = Vector((-W / 2, -D / 2, 0.0)), Vector((W / 2, D / 2, H))
    err = max(max(abs(lo[i] - want_lo[i]), abs(hi[i] - want_hi[i])) for i in range(3))
    if err > SIZE_TOLERANCE:
        raise RuntimeError(f"{name}: bounds {tuple(lo)}..{tuple(hi)} differ from contract "
                           f"{tuple(want_lo)}..{tuple(want_hi)} (max error {err:.4f})")
    if tris > spec["tri_budget"]:
        raise RuntimeError(f"{name}: {tris} triangles exceeds budget {spec['tri_budget']}")
    size = (hi.x - lo.x, hi.z - lo.z, hi.y - lo.y)  # (W along X, H along Z, D along Y)
    return size, tris, roles, err


def export_glb(objects, path):
    view_layer = bpy.context.view_layer
    view_layer.update()  # resync object bases after the startup-data purge / new collections
    for obj in view_layer.objects:
        if obj is not None:
            obj.select_set(False)
    for obj in objects:
        obj.select_set(True)
    view_layer.objects.active = objects[0]
    result = bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_yup=True, export_apply=True,
        export_materials="EXPORT", export_cameras=False, export_lights=False)
    if "FINISHED" not in result:
        raise RuntimeError(f"glTF export failed for {path}: {result}")
    for obj in objects:
        obj.select_set(False)


def write_manifest(modules):
    data = {
        "unit": "stud",
        "blender_up": "+Z",
        "front": "-Y (Blender front view)",
        "origin": "bottom-center",
        "modules": modules,
    }
    MANIFEST_PATH.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8", newline="\n")




def check_clear_opening(objects, window):
    """Fail if any face's (x, z) bounding box reaches into the interior of the (x0, x1, z0, z1) window."""
    x0, x1, z0, z1 = window
    tol = 1e-4
    for obj in objects:
        mesh = obj.data
        for poly in mesh.polygons:
            xs = [mesh.vertices[i].co.x for i in poly.vertices]
            zs = [mesh.vertices[i].co.z for i in poly.vertices]
            if min(xs) < x1 - tol and max(xs) > x0 + tol and min(zs) < z1 - tol and max(zs) > z0 + tol:
                raise RuntimeError(f"{obj.name}: face {poly.index} intrudes into the clear opening {window}")


# ----------------------------------------------------------------------------------------------------------------------
# Browsing layout, vignette, close-ups and preview renders (only after every GLB has been exported at the origin)
# ----------------------------------------------------------------------------------------------------------------------
def layout_modules(objects_by_module):
    """Parent each module to an Empty "KIT_<Module>" and arrange the Empties in LAYOUT_ROWS (first row in front at
    -Y, each row centered on X). Returns the world bounding-box corners of the arrangement."""
    rows = [[m for m in row if m in MODULES] for row in LAYOUT_ROWS]
    placed = {m for row in rows for m in row}
    extra = [m for m in MODULES if m not in placed]
    if extra:
        rows.append(extra)
    corners, y_cursor = [], 0.0
    for row in rows:
        if not row:
            continue
        sizes = [tuple(float(v) for v in MODULES[m]["size"]) for m in row]
        row_w = sum(s[0] for s in sizes) + ROW_GAP * (len(row) - 1)
        row_d = max(s[2] for s in sizes)
        cy, x = y_cursor + row_d / 2, -row_w / 2
        for name, (W, H, D) in zip(row, sizes):
            empty = bpy.data.objects.new(f"KIT_{name}", None)
            empty.empty_display_type = "PLAIN_AXES"
            empty.empty_display_size = 1.0
            bpy.data.collections[f"KIT_{name}"].objects.link(empty)
            for obj in objects_by_module[name]:
                obj.parent = empty  # empty is still at the origin, so children keep their place
            cx = x + W / 2
            empty.location = (cx, cy, 0.0)
            x += W + ROW_GAP
            corners += [Vector((cx + sx * W / 2, cy + sy * D / 2, z)) for sx in (-1, 1) for sy in (-1, 1)
                        for z in (0.0, H)]
        y_cursor += row_d + ROW_DEPTH_GAP
    return corners


def place_instance(collection, prefix, module, objects_by_module, location, rot_z_deg=0.0, scale=(1.0, 1.0, 1.0)):
    """Linked duplicate of a module (new objects sharing the module's mesh datablocks) under an Empty `prefix`.
    Returns the instance's world bounding-box corners."""
    rot = Euler((0.0, 0.0, math.radians(rot_z_deg)))
    empty = bpy.data.objects.new(prefix, None)
    empty.empty_display_size = 0.5
    collection.objects.link(empty)
    empty.location, empty.rotation_euler, empty.scale = Vector(location), rot, Vector(scale)
    for src in objects_by_module[module]:
        dup = bpy.data.objects.new(f"{prefix}_{src.name[len(module) + 1:]}", src.data)
        collection.objects.link(dup)
        dup.parent = empty
    W, H, D = (float(v) for v in MODULES[module]["size"])
    m = Matrix.LocRotScale(Vector(location), rot, Vector(scale))
    return [m @ Vector((sx * W / 2, sy * D / 2, z)) for sx in (-1, 1) for sy in (-1, 1) for z in (0.0, H)]


def build_vignette(scene, objects_by_module):
    """Small assembled outdoor plaza (linked duplicates, collection "VIGNETTE"), around VIGNETTE_ORIGIN:
    a three-bay stone viaduct carrying a paving strip and a blue railing, a 3 x 2 terracotta paving field in front,
    the striped bridge (two halves meeting), signal booth + warning lamp, planter, ticket kiosk, an awning on a
    short stone facade, a front railing run, and the subway car parked behind the viaduct."""
    coll = bpy.data.collections.new("VIGNETTE")
    scene.collection.children.link(coll)
    corners, count = [], {}

    def put(module, x, y, z=0.0, rot=0.0, scale=(1.0, 1.0, 1.0)):
        count[module] = count.get(module, 0) + 1
        corners.extend(place_instance(coll, f"VIG_{module}_{count[module]:02d}", module, objects_by_module,
                                      VIGNETTE_ORIGIN + Vector((x, y, z)), rot, scale))

    pave = float(MODULES["PavingTile"]["size"][1])
    tile = float(MODULES["PavingTile"]["size"][0])
    for x in (-tile, 0.0, tile):                       # 3 x 2 field: x in [-24, 24], y in [-8, 24]
        for y in (0.0, tile):
            put("PavingTile", x, y)
    arch_w, arch_h, arch_d = (float(v) for v in MODULES["StoneArch"]["size"])
    y_via, deck_d = 1.5 * tile + 2.0, arch_d + 0.6
    for x in (-arch_w, 0.0, arch_w):
        put("StoneArch", x, y_via)
        put("PavingTile", x, y_via, arch_h, scale=(arch_w / tile, deck_d / tile, 1.0))   # paving strip on top
        put("Railing", x, y_via - deck_d / 2 + 0.3, arch_h + pave)
    put("SubwayCarShell", -15.0, y_via + 10.0)
    put("BridgeDeckSkin", -42.0, 8.0)                  # inner end (+X) at x = -36 ...
    put("BridgeDeckSkin", -30.0, 8.0, rot=180.0)       # ... meets the mirrored half
    put("SignalBooth", -16.0, 3.0, pave)
    put("WarningLamp", -12.2, 0.2, pave)
    put("Planter", 2.0, 4.0, pave)
    put("TicketKiosk", 10.0, 10.0, pave)
    for x in (16.0, 24.0):
        put("StonePanel", x, 20.0, pave)
    awn_d = float(MODULES["Awning"]["size"][2])
    put("Awning", 20.0, 20.0 - float(MODULES["StonePanel"]["size"][2]) / 2 - awn_d / 2, pave + 8.6)
    for x in (4.0, 12.0, 20.0):
        put("Railing", x, -7.6, pave)
    return coll, corners


# (module, [(x offset, rot_z), ...], camera settings) - rendered as a 2 x 2 contact sheet, row-major.
CLOSEUPS = [
    ("SignalBooth", [(0.0, 0.0)], dict(yaw=32.0, elev=14.0, lens=50.0)),
    ("BridgeDeckSkin", [(-6.0, 0.0), (6.0, 180.0)], dict(ortho=True)),
    ("StoneArch", [(-4.0, 0.0), (4.0, 0.0)], dict(yaw=26.0, elev=8.0, lens=50.0)),
    ("Railing", [(-4.0, 0.0), (4.0, 0.0)], dict(yaw=34.0, elev=16.0, lens=50.0)),
]
CLOSEUP_TILE = (640, 360)


def add_sun(collection, name, direction, strength, color, angle_deg):
    light = bpy.data.lights.new(name, type="SUN")
    light.energy, light.color, light.angle = strength, color, math.radians(angle_deg)
    obj = bpy.data.objects.new(name, light)
    obj.rotation_euler = Vector(direction).normalized().to_track_quat("-Z", "Y").to_euler()
    collection.objects.link(obj)
    return obj


def add_camera(collection, name, corners, yaw=28.0, elev=17.0, lens=40.0, ortho=False, pull=0.06):
    """Camera framing `corners` (camera_fit_coords): a 3/4 view from the front-left, or a top-down ortho view."""
    data = bpy.data.cameras.new(name)
    data.lens, data.clip_start, data.clip_end = lens, 0.1, 3000.0
    cam = bpy.data.objects.new(name, data)
    collection.objects.link(cam)
    center = sum(corners, Vector()) / len(corners)
    if ortho:  # straight down, image X = world X; ortho_scale spans the wider image axis
        data.type = "ORTHO"
        cam.rotation_euler = (0.0, 0.0, 0.0)
        res = bpy.context.scene.render
        aspect = res.resolution_x / res.resolution_y
        span_x = max(c.x for c in corners) - min(c.x for c in corners)
        span_y = max(c.y for c in corners) - min(c.y for c in corners)
        data.ortho_scale = max(span_x, span_y * aspect) * (1.0 + 2.0 * pull)
        cam.location = (center.x, center.y, max(c.z for c in corners) + 50.0)
        return cam
    cam.rotation_euler = (math.radians(90.0 - elev), 0.0, -math.radians(yaw))
    bpy.context.view_layer.update()
    flat = [v for c in corners for v in c]
    location, _scale = cam.camera_fit_coords(bpy.context.evaluated_depsgraph_get(), flat)
    location = Vector(location)
    forward = cam.rotation_euler.to_quaternion() @ Vector((0.0, 0.0, -1.0))
    cam.location = location - forward * (pull * (location - center).length)
    return cam


def build_preview_stage(scene):
    """Shared preview set in "PREVIEW": dusk sky, daylight-ish warm key + cool rim/fill suns, a large dark floor and an
    optional bloom compositor. Preview only, never exported."""
    coll = bpy.data.collections.new("PREVIEW")
    scene.collection.children.link(coll)

    floor_mat = bpy.data.materials.new("PREVIEW_Floor")
    bsdf = principled(floor_mat)
    bsdf.inputs["Base Color"].default_value = (0.03, 0.032, 0.036, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.7
    bsdf.inputs["Specular IOR Level"].default_value = 0.2  # keep faint neon reflections, no sun glare
    fm = bpy.data.meshes.new("PREVIEW_Floor")
    half = 1200.0
    fm.from_pydata([(-half, -half, -0.002), (half, -half, -0.002), (half, half, -0.002), (-half, half, -0.002)],
                   [], [(0, 1, 2, 3)])
    fm.materials.append(floor_mat)
    coll.objects.link(bpy.data.objects.new("PREVIEW_Floor", fm))

    world = bpy.data.worlds.new("PREVIEW_World")
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.016, 0.024, 0.05, 1.0)   # dark dusk-blue sky: neon still reads
    bg.inputs["Strength"].default_value = 1.0
    scene.world = world

    add_sun(coll, "PREVIEW_Key", (0.45, 0.75, -0.65), 3.2, (1.0, 0.93, 0.82), 2.0)   # warm daylight key
    add_sun(coll, "PREVIEW_Rim", (-0.25, -0.8, -0.5), 1.1, (0.55, 0.8, 1.0), 5.0)
    add_sun(coll, "PREVIEW_Fill", (-0.7, 0.5, -0.35), 0.5, (0.8, 0.85, 1.0), 10.0)

    scene.render.engine = "BLENDER_EEVEE"
    scene.eevee.taa_render_samples = 48
    scene.eevee.use_shadows = True

    # Bloom so the neon reads; optional, skipped if the 5.x compositor API differs.
    try:
        tree = bpy.data.node_groups.new("PREVIEW_Compositor", "CompositorNodeTree")
        tree.interface.new_socket(name="Image", in_out="OUTPUT", socket_type="NodeSocketColor")
        layers = tree.nodes.new("CompositorNodeRLayers")
        glare = tree.nodes.new("CompositorNodeGlare")
        out = tree.nodes.new("NodeGroupOutput")
        glare.inputs["Type"].default_value = "Bloom"
        glare.inputs["Threshold"].default_value = 2.0
        glare.inputs["Strength"].default_value = 0.6
        glare.inputs["Size"].default_value = 0.55
        tree.links.new(layers.outputs["Image"], glare.inputs["Image"])
        tree.links.new(glare.outputs["Image"], out.inputs["Image"])
        scene.compositing_node_group = tree
    except Exception as ex:  # noqa: BLE001 - bloom is cosmetic
        log(f"bloom compositor skipped ({ex})")
        scene.compositing_node_group = None
    return coll


def build_closeups(scene, objects_by_module, camera_collection):
    """One collection "CLOSEUP_<Module>" per CLOSEUPS entry (linked duplicates, far apart) plus its camera."""
    shots = []
    for i, (module, instances, view) in enumerate(CLOSEUPS):
        coll = bpy.data.collections.new(f"CLOSEUP_{module}")
        scene.collection.children.link(coll)
        base = CLOSEUP_ORIGIN + Vector((i * CLOSEUP_SPACING, 0.0, 0.0))
        corners = []
        for j, (dx, rot) in enumerate(instances):
            corners += place_instance(coll, f"CU_{module}_{j + 1:02d}", module, objects_by_module,
                                      base + Vector((dx, 0.0, 0.0)), rot)
        cam = add_camera(camera_collection, f"PREVIEW_Closeup_{module}", corners, pull=0.08, **view)
        shots.append((module, coll, cam))
    return shots


def save_blend():
    if BLEND_PATH.exists():
        BLEND_PATH.unlink()  # overwrite cleanly: no .blend1 backup next to the generated file
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), check_existing=False)


def _load_pixels(path):
    """(height, width, 4) float array of a PNG's stored (display-encoded) values; row 0 is the bottom row."""
    import numpy as np
    img = bpy.data.images.load(str(path), check_existing=False)
    try:
        w, h = img.size
        px = np.empty(w * h * 4, dtype=np.float32)
        img.pixels.foreach_get(px)
        return px.reshape(h, w, 4)
    finally:
        bpy.data.images.remove(img)


def render_still(scene, camera, path, resolution, samples, visible, stage_collections):
    """Render `camera` to `path` with only the `visible` stage collections renderable. EEVEE; falls back to Cycles
    CPU (low samples) if EEVEE errors or produces a black frame."""
    for coll in stage_collections:
        coll.hide_render = coll not in visible
    scene.camera = camera
    scene.render.resolution_x, scene.render.resolution_y = resolution
    scene.render.filepath = str(path)
    try:
        scene.render.engine = "BLENDER_EEVEE"
        scene.eevee.taa_render_samples = samples
        bpy.ops.render.render(write_still=True)
        if float(_load_pixels(path)[:, :, :3].mean()) < 0.002:
            raise RuntimeError("EEVEE produced a black frame")
        return "EEVEE"
    except Exception as ex:  # noqa: BLE001 - any EEVEE failure triggers the fallback
        log(f"EEVEE render of {path.name} failed ({ex}); falling back to Cycles CPU")
        scene.render.engine = "CYCLES"
        scene.cycles.device = "CPU"
        scene.cycles.samples = 32
        scene.cycles.use_denoising = True
        bpy.ops.render.render(write_still=True)
        return "CYCLES"


def compose_contact_sheet(tile_paths, out_path, cols, tile_size):
    """Paste equally sized PNG tiles row-major (first tile top-left) into one PNG with thin dark separators."""
    import numpy as np
    tw, th = tile_size
    rows = math.ceil(len(tile_paths) / cols)
    sheet = np.zeros((rows * th, cols * tw, 4), dtype=np.float32)
    sheet[:, :, :3], sheet[:, :, 3] = 0.03, 1.0
    for i, path in enumerate(tile_paths):
        r, c = divmod(i, cols)
        y0 = (rows - 1 - r) * th  # Blender image rows go bottom-up
        sheet[y0:y0 + th, c * tw:(c + 1) * tw] = _load_pixels(path)
    for c in range(1, cols):
        sheet[:, c * tw - 2:c * tw + 2, :3] = 0.02
    for r in range(1, rows):
        sheet[r * th - 2:r * th + 2, :, :3] = 0.02
    img = bpy.data.images.new("PREVIEW_ContactSheet", cols * tw, rows * th, alpha=False)
    try:
        img.pixels.foreach_set(sheet.ravel())
        img.filepath_raw = str(out_path)
        img.file_format = "PNG"
        img.save()
    finally:
        bpy.data.images.remove(img)


def render_previews(scene, overview_cam, vignette, closeups, stage_collections):
    import tempfile
    kit = [bpy.data.collections[f"KIT_{name}"] for name in MODULES]
    engines = [render_still(scene, overview_cam, PREVIEW_PATH, PREVIEW_RESOLUTION, 48, kit, stage_collections)]
    vig_coll, vig_cam = vignette
    engines.append(render_still(scene, vig_cam, VIGNETTE_PATH, PREVIEW_RESOLUTION, 64, [vig_coll],
                                stage_collections))
    with tempfile.TemporaryDirectory(prefix="station_kit_") as tmp:
        tiles = []
        for module, coll, cam in closeups:
            tile = Path(tmp) / f"closeup_{module}.png"
            engines.append(render_still(scene, cam, tile, CLOSEUP_TILE, 48, [coll], stage_collections))
            tiles.append(tile)
        compose_contact_sheet(tiles, CLOSEUPS_PATH, 2, CLOSEUP_TILE)
    return "/".join(sorted(set(engines)))


# ----------------------------------------------------------------------------------------------------------------------
def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    skip_preview = "--skip-preview" in args
    if not bpy.app.background:
        raise RuntimeError("build_station_kit.py wipes the current scene; run it headless with blender --background "
                           "(see the docstring), never from an interactive session")
    missing = set(MODULES) ^ set(BUILDERS)
    if missing:
        raise RuntimeError(f"MODULES and BUILDERS disagree: {sorted(missing)}")

    scene = reset_to_empty_scene()
    configure_scene(scene)
    materials = build_materials()
    for folder in (KIT_DIR, PREVIEW_DIR, BLEND_PATH.parent):
        folder.mkdir(parents=True, exist_ok=True)

    manifest, objects_by_module, rows = {}, {}, []
    for name, spec in MODULES.items():
        kit = ModuleKit(name, spec)
        BUILDERS[name](kit)
        collection = bpy.data.collections.new(f"KIT_{name}")
        scene.collection.children.link(collection)
        objects = kit.finalize(materials, collection)
        size, tris, roles, err = check_module(name, spec, objects)
        if name == "StoneArch":
            check_clear_opening(objects, ARCH_CLEAR_OPENING)
        export_glb(objects, KIT_DIR / f"{name}.glb")
        manifest[name] = {"file": f"{name}.glb", "size": list(spec["size"]), "roles": roles, "triangles": tris}
        objects_by_module[name] = objects
        rows.append((name, size, err, tris, roles))
    write_manifest(manifest)

    # Everything below only adds preview/browsing data; all GLBs are already written.
    corners = layout_modules(objects_by_module)
    stage = build_preview_stage(scene)
    overview_cam = add_camera(stage, "PREVIEW_Camera", corners, yaw=24.0, elev=24.0, pull=0.04)
    vig_coll, vig_corners = build_vignette(scene, objects_by_module)
    vig_cam = add_camera(stage, "PREVIEW_VignetteCamera", vig_corners, yaw=26.0, elev=24.0, lens=35.0, pull=0.02)
    closeups = build_closeups(scene, objects_by_module, stage)
    stage_collections = ([bpy.data.collections[f"KIT_{name}"] for name in MODULES] + [vig_coll]
                         + [coll for _, coll, _ in closeups])
    # Saved state: F12 renders the overview (vignette / close-up collections are render-hidden, still browsable).
    for coll in stage_collections:
        coll.hide_render = coll in [vig_coll] + [c for _, c, _ in closeups]
    scene.camera = overview_cam
    scene.render.resolution_x, scene.render.resolution_y = PREVIEW_RESOLUTION
    scene.render.filepath = "//../kit/previews/kit_overview.png"  # relative to the saved .blend
    save_blend()
    engine = "skipped" if skip_preview else render_previews(scene, overview_cam, (vig_coll, vig_cam), closeups,
                                                            stage_collections)

    log("module            measured W x H x D        max err   tris  roles")
    for name, size, err, tris, roles in rows:
        dims = " x ".join(f"{v:g}" for v in (round(c, 4) for c in size))
        log(f"{name:<17} {dims:<24} {err:9.2e} {tris:6d}  {', '.join(roles)}")
    log(f"wrote {len(rows)} GLBs + manifest to {KIT_DIR}")
    log(f"saved {BLEND_PATH}")
    log(f"previews ({engine}): {PREVIEW_PATH.name}, {VIGNETTE_PATH.name}, {CLOSEUPS_PATH.name} in {PREVIEW_DIR}")


if __name__ == "__main__":
    main()
