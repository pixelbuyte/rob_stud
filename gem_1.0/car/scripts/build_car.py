"""Stylized compact coupe for Roblox - reproducible Blender build (Blender 5.2 LTS, headless).

An original (no real brand / model) chunky fastback hatch: pontoon fenders that rise above a sunken hood, a glass
cabin with a simple interior (two seats, dashboard, steering wheel), round headlights, bar taillights, chrome
bumpers, dark arch flares and hub-capped wheels with a tread suggestion. All geometry is procedural (lofts, lathes,
sweeps, bevelled boxes, one exact boolean): this script is the source of truth. Tweak a constant and rerun.

HOW TO RUN (Blender is not on PATH):

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 --python gem_1.0/car/scripts/build_car.py

    Faster iteration without the four renders:   ... --python gem_1.0/car/scripts/build_car.py -- --skip-render

Outputs (resolved from this file, never from the CWD; every run overwrites them cleanly):

    car/export/CarBody.glb         everything except the wheels, origin = ground centre
    car/export/CarWheel.glb        ONE wheel centred on its own origin, axle along X (use it four times)
    car/export/car_manifest.json   measured bounds, wheel positions, roles, triangle counts, clearance check
    car/blend/car.blend            editable scene (body + hidden wheel master + preview stage)
    car/renders/car_front34.png, car_rear34.png, car_side.png, car_top.png   (EEVEE, 1280x720)

CONTRACT (the Roblox vehicle code depends on this - keep it stable):
  * 1 Blender unit = 1 stud, +Z up. Car length along Y, FRONT toward -Y. Ground at Z = 0, origin at ground centre.
    GLBs are written with export_yup=True, so in glTF space up is +Y and the car's front points to +Z.
    Driver's side (left-hand drive) is +X.
  * Wheels: radius 1.5, width 1.2, centres at X = +/-3.0, Y = -4.6 (front) / +4.4 (rear), Z = 1.5.
    The arches clear a wheel that steers +/-30 deg (front) and travels +/-0.5 vertically; the build measures the
    smallest body-to-wheel gap over that whole envelope and fails below MIN_WHEEL_GAP.
  * One mesh object per material role, named "CarBody_<Role>" / "CarWheel_<Role>" (mesh datablock has the same name),
    identity transforms, no modifiers, no parents. Roles: Paint, Glass, Chrome, Dark, Rubber, Light, TailLight,
    Interior (see ROLES for colours). Paint is the tintable body colour.
  * Budgets: body <= 12,000 triangles, wheel <= 1,500 (the build fails above them).

BLENDER 5.2 NOTES (inherited from tools/blender/build_station_kit.py):
  * NEVER call bpy.ops.wm.read_factory_settings(): it resets preferences and uninstalls the user's extensions.
    reset_to_empty_scene() clears the startup data in-process instead, and the script refuses to run inside an
    interactive session.
  * Materials always have node trees in 5.x; bmesh.ops.bevel's element order is not deterministic, so every piece
    is copied into its role mesh in a canonical (position-sorted) order; EEVEE ("BLENDER_EEVEE") renders in background.
"""

import hashlib
import json
import math
import struct
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

# ----------------------------------------------------------------------------------------------------------------------
# Paths
# ----------------------------------------------------------------------------------------------------------------------
CAR_DIR = Path(__file__).resolve().parents[1]
EXPORT_DIR = CAR_DIR / "export"
BLEND_PATH = CAR_DIR / "blend" / "car.blend"
RENDER_DIR = CAR_DIR / "renders"
MANIFEST_PATH = EXPORT_DIR / "car_manifest.json"
RENDER_RESOLUTION = (1280, 720)

# ----------------------------------------------------------------------------------------------------------------------
# Contract numbers
# ----------------------------------------------------------------------------------------------------------------------
WHEEL_R = 1.5
WHEEL_HALF_W = 0.6
WHEEL_X = 3.0
FRONT_Y = -4.6
REAR_Y = 4.4
WHEEL_Z = 1.5
STEER_DEG = 30.0
TRAVEL = 0.5
BODY_TRI_BUDGET = 12000
WHEEL_TRI_BUDGET = 1500
MIN_WHEEL_GAP = 0.06        # smallest allowed body-to-wheel distance over the steer / travel envelope
WELL_CLEAR_R = 0.14         # the wheel wells are cut with a wheel inflated by this much radially ...
WELL_CLEAR_W = 0.12         # ... and this much sideways (inboard)

# Material roles: rgb = sRGB 0-255. Dict order is the canonical object order.
ROLES = {
    "Paint":     dict(rgb=(200, 50, 45),   roughness=0.32, metallic=0.1),
    "Glass":     dict(rgb=(70, 98, 110),  roughness=0.05, alpha=0.5),
    "Chrome":    dict(rgb=(222, 224, 230), roughness=0.16, metallic=1.0),
    "Dark":      dict(rgb=(30, 32, 36),    roughness=0.6),
    "Rubber":    dict(rgb=(20, 20, 22),    roughness=0.85),
    "Light":     dict(rgb=(255, 250, 235), roughness=0.2, emission=4.0),
    "TailLight": dict(rgb=(215, 20, 18),   roughness=0.25, emission=1.2),
    "Interior":  dict(rgb=(60, 62, 70),    roughness=0.75),
}

# ----------------------------------------------------------------------------------------------------------------------
# Design parameters (studs)
# ----------------------------------------------------------------------------------------------------------------------
# Lower body loft. One key per row: y, half-width w, underside zb, hood / belt / deck height h, crown of the top.
BODY_KEYS = [
    (-7.30, 2.95, 1.00, 2.95, 0.03),
    (-7.22, 3.10, 0.92, 3.02, 0.04),
    (-7.00, 3.30, 0.82, 3.08, 0.06),
    (-6.50, 3.46, 0.74, 3.14, 0.08),
    (-5.60, 3.56, 0.70, 3.22, 0.10),
    (-4.60, 3.60, 0.70, 3.30, 0.10),
    (-3.60, 3.56, 0.70, 3.38, 0.10),
    (-2.70, 3.50, 0.70, 3.47, 0.06),
    (-1.50, 3.46, 0.70, 3.50, 0.00),
    (1.50, 3.46, 0.70, 3.50, 0.00),
    (2.80, 3.50, 0.70, 3.50, 0.00),
    (4.40, 3.60, 0.70, 3.50, 0.04),
    (5.60, 3.54, 0.72, 3.48, 0.06),
    (6.50, 3.42, 0.78, 3.44, 0.06),
    (7.00, 3.28, 0.86, 3.34, 0.05),
    (7.22, 3.08, 0.95, 3.22, 0.04),
    (7.30, 2.93, 1.02, 3.14, 0.03),
]
SHOULDER_R = 0.45       # horizontal radius of the rounded shoulder between side and top
SHOULDER_RZ = 0.35      # vertical radius of the same
HUMP_ZC = 2.0           # fender hump = half ellipse over each wheel: centre height,
HUMP_RZ = 2.05          # vertical radius (fender top = HUMP_ZC + HUMP_RZ),
HUMP_RY = 2.45          # half length along the car
HUMP_XI = 1.5           # the hump rises from the hood valley between |x| = HUMP_XI and HUMP_XI + HUMP_RAMP
HUMP_RAMP = 0.6

# Cabin tub cut out of the lower body (dark walls / floor), then filled with the interior.
TUB = dict(x=2.7, y0=-2.2, y1=2.3, floor=1.3)

# Greenhouse: rounded-rectangle rings at the belt and at the roof edge, linked point by point.
GH_Z_BELT = 3.42
GH_Z_ROOF = 5.22
GH_BELT = dict(hw=3.05, yf=-2.6, yr=6.0, r=0.8, bow_f=0.25, bow_r=0.2, keys=(1.0, 1.3, 2.7))
GH_ROOF = dict(hw=2.55, yf=-0.7, yr=3.8, r=0.6, bow_f=0.15, bow_r=0.12, keys=(1.15, 1.45, 2.75))
GH_NF, GH_NC = 3, 4                      # segments across half the windshield / per corner arc
GH_SIDE_SUB = (2, 1, 2, 2)               # door glass, B pillar, quarter glass, C pillar
GH_WALL_T = (0.0, 0.08, 0.36, 0.63, 0.9, 1.0)       # sill | three glass bands | header
GH_ROOF_RINGS = ((0.28, 5.38), (0.8, 5.47), (1.5, 5.5))   # (inset from the roof edge, z): rounded roof
GH_FRAME_T = 0.12                        # pillar / roof thickness (inward)
TOTAL_HEIGHT = 5.5

EPS = 1e-6


def log(msg):
    print(f"[car] {msg}", flush=True)


# ----------------------------------------------------------------------------------------------------------------------
# Small math helpers
# ----------------------------------------------------------------------------------------------------------------------
def pchip(xs, ys):
    """Monotone cubic interpolant (Fritsch-Carlson) through (xs, ys); clamps outside the range. No overshoot,
    so the body keys can be edited freely without the loft wobbling between them."""
    n = len(xs)
    h = [xs[i + 1] - xs[i] for i in range(n - 1)]
    d = [(ys[i + 1] - ys[i]) / h[i] for i in range(n - 1)]
    m = [0.0] * n
    m[0], m[-1] = d[0], d[-1]
    for i in range(1, n - 1):
        if d[i - 1] * d[i] > 0.0:
            w1, w2 = 2.0 * h[i] + h[i - 1], h[i] + 2.0 * h[i - 1]
            m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])

    def f(x):
        if x <= xs[0]:
            return ys[0]
        if x >= xs[-1]:
            return ys[-1]
        i = max(k for k in range(n - 1) if xs[k] <= x)
        t = (x - xs[i]) / h[i]
        t2, t3 = t * t, t * t * t
        return ((2 * t3 - 3 * t2 + 1) * ys[i] + (t3 - 2 * t2 + t) * h[i] * m[i]
                + (-2 * t3 + 3 * t2) * ys[i + 1] + (t3 - t2) * h[i] * m[i + 1])
    return f


def smoothstep(a, b, x):
    t = min(1.0, max(0.0, (x - a) / (b - a)))
    return t * t * (3.0 - 2.0 * t)


def srgb_to_linear(c8):
    c = c8 / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def rot_x(deg):
    return Matrix.Rotation(math.radians(deg), 4, "X")


# ----------------------------------------------------------------------------------------------------------------------
# Lower body surface model. Everything that sits ON the body (seams, handles, lamps) asks these functions where the
# surface is, so moving a key in BODY_KEYS moves the details with it.
# ----------------------------------------------------------------------------------------------------------------------
_KY = [k[0] for k in BODY_KEYS]
body_w = pchip(_KY, [k[1] for k in BODY_KEYS])
body_zb = pchip(_KY, [k[2] for k in BODY_KEYS])
body_h = pchip(_KY, [k[3] for k in BODY_KEYS])
body_crown = pchip(_KY, [k[4] for k in BODY_KEYS])


def hump_rise(y):
    """How far the fender hump stands above the local hood / belt height at station y (smooth, >= 0)."""
    top = -1e9
    for yc in (FRONT_Y, REAR_Y):
        u = (y - yc) / HUMP_RY
        if abs(u) < 1.0:
            top = max(top, HUMP_ZC + HUMP_RZ * math.sqrt(1.0 - u * u))
    d = top - body_h(y)
    if d < -50.0:
        return 0.0
    return 0.5 * (d + math.sqrt(d * d + 0.1 * 0.1))     # smooth max(d, 0): the hump melts into the shoulder


def body_top(x, y):
    """Height of the body's top surface (hood, fender, belt, deck) at |x|, y. Valid for |x| <= w - SHOULDER_R."""
    x = abs(x)
    w = body_w(y)
    return (body_h(y) + body_crown(y) * (1.0 - (x / w) ** 2)
            + hump_rise(y) * smoothstep(HUMP_XI, HUMP_XI + HUMP_RAMP, x))


def body_section(y):
    """Half cross-section (x >= 0) at station y as 17 (x, z) points, from the underside centre, up the flank and
    over the shoulder to the top centre. Indices 2..10 (rocker -> shoulder top) rise monotonically in z."""
    w, zb = body_w(y), body_zb(y)
    r, rz = SHOULDER_R, SHOULDER_RZ
    zs = body_top(w - r, y)                 # height where the shoulder meets the top
    z1, z2 = zb + 0.3, zs - rz              # flank runs between the rocker round and the shoulder round
    pts = [(0.0, zb), (0.55 * w, zb), (w - 0.5, zb), (w - 0.22, zb + 0.07)]
    for f in (0.0, 0.3, 0.6, 1.0):          # barrel-shaped flank, widest at 60 % of its height
        pts.append((w - 0.09 * (f / 0.6 - 1.0) ** 2, z1 + (z2 - z1) * f))
    for a in (30.0, 60.0, 90.0):
        ar = math.radians(a)
        pts.append(((w - r) + (r - 0.04) * math.cos(ar), z2 + rz * math.sin(ar)))
    for x in (HUMP_XI + HUMP_RAMP, HUMP_XI + HUMP_RAMP * 2 / 3, HUMP_XI + HUMP_RAMP / 3, HUMP_XI, 0.5 * HUMP_XI, 0.0):
        pts.append((x, body_top(x, y)))
    return pts


def side_x(y, z):
    """x of the body's outer skin (+X side) at station y and height z (rocker to shoulder top)."""
    pts = body_section(y)[2:11]
    if z <= pts[0][1]:
        return pts[0][0]
    for (x0, z0), (x1, z1) in zip(pts, pts[1:]):
        if z <= z1:
            return x0 + (x1 - x0) * (z - z0) / max(z1 - z0, EPS)
    return pts[-1][0]


def body_stations():
    ys = [-7.30, -7.22, -7.05, -6.8, -6.5]
    ys += [round(-6.2 + 0.3 * i, 4) for i in range(12)]            # -6.2 .. -2.9  front fender
    ys += [-2.6, -2.2, -1.5, -0.5, 0.5, 1.5, 2.0]
    ys += [round(2.3 + 0.3 * i, 4) for i in range(15)]             # 2.3 .. 6.5    rear fender
    ys += [6.8, 7.05, 7.22, 7.30]
    return ys


# ----------------------------------------------------------------------------------------------------------------------
# Geometry kit: one bmesh per material role; every piece is built in a scratch bmesh and copied in canonically.
# ----------------------------------------------------------------------------------------------------------------------
_HEX_FACES = ((0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7))


class Kit:
    def __init__(self, name):
        self.name = name
        self.layers = {}

    def bm(self, role):
        if role not in ROLES:
            raise ValueError(f"unknown material role {role!r}")
        if role not in self.layers:
            self.layers[role] = bmesh.new()
        return self.layers[role]

    def add(self, role, tmp, mirror=False, xf=None, sharp=35.0, orient=True):
        """Copy the scratch piece `tmp` into the role mesh (and free it).

        orient: the piece is a closed solid - make its normals point outward.
        sharp:  edges whose faces meet at more than this angle (degrees) are marked sharp; everything else is
                smooth shaded. Marked per piece, so a faceted tyre and a soft body can share one role mesh.
        mirror: also add the x -> -x mirror image.
        Vertices are sorted by position and faces by vertex index first, so the output does not depend on the
        element order bmesh operators happen to produce.
        """
        if xf is not None:
            tmp.transform(xf)
        if orient:
            bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces[:])
        tmp.normal_update()
        limit = math.radians(sharp)
        order = sorted(tmp.verts, key=lambda v: (round(v.co.x, 5), round(v.co.y, 5), round(v.co.z, 5)))
        index = {v: i for i, v in enumerate(order)}
        polys = []
        for f in tmp.faces:
            ids = [index[v] for v in f.verts]
            start = ids.index(min(ids))
            polys.append(ids[start:] + ids[:start])
        polys.sort()
        sharp_edges = sorted(tuple(sorted((index[e.verts[0]], index[e.verts[1]]))) for e in tmp.edges
                             if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > limit)
        coords = [v.co.copy() for v in order]
        tmp.free()
        bm = self.bm(role)
        for sign in ((1.0, -1.0) if mirror else (1.0,)):
            verts = [bm.verts.new((co.x * sign, co.y, co.z)) for co in coords]
            for ids in polys:
                loop = [verts[i] for i in (ids if sign > 0 else reversed(ids))]
                try:
                    bm.faces.new(loop).smooth = True
                except ValueError:
                    pass                      # degenerate duplicate face (never expected; keeps the build going)
            for a, b in sharp_edges:
                e = bm.edges.get((verts[a], verts[b]))
                if e is not None:
                    e.smooth = False

    # -- primitives -----------------------------------------------------------------------------------------------
    def box(self, role, x, y, z, bevel=0.0, seg=1, mirror=False, xf=None, sharp=35.0):
        """Axis-aligned box over the (min, max) ranges, optionally bevelled (seg=1 chamfer, seg>=2 rounded) and
        then transformed by `xf`."""
        (x0, x1), (y0, y1), (z0, z1) = sorted(x), sorted(y), sorted(z)
        if min(x1 - x0, y1 - y0, z1 - z0) <= EPS:
            raise ValueError(f"degenerate box {x} {y} {z}")
        tmp = bmesh.new()
        vs = [tmp.verts.new(c) for c in ((x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                                         (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1))]
        for face in _HEX_FACES:
            tmp.faces.new([vs[i] for i in face])
        if bevel > 0.0:
            offset = min(bevel, 0.45 * min(x1 - x0, y1 - y0, z1 - z0))
            bmesh.ops.bevel(tmp, geom=tmp.edges[:], offset=offset, offset_type="OFFSET", segments=seg,
                            profile=0.5, affect="EDGES", clamp_overlap=True)
        self.add(role, tmp, mirror=mirror, xf=xf, sharp=sharp)

    def lathe(self, role, profile, seg=16, xf=None, mirror=False, sharp=35.0):
        """Solid of revolution around local +Z. profile = [(radius, height), ...]; a radius of 0 makes a pole,
        open ends are capped. `xf` places it (e.g. rot_x(90) points local +Z toward world -Y)."""
        tmp = bmesh.new()
        rings = []
        for r, h in profile:
            if r <= EPS:
                rings.append([tmp.verts.new((0.0, 0.0, h))])
            else:
                rings.append([tmp.verts.new((r * math.cos(2 * math.pi * i / seg), r * math.sin(2 * math.pi * i / seg), h))
                              for i in range(seg)])
        for a, b in zip(rings, rings[1:]):
            for i in range(seg):
                j = (i + 1) % seg
                if len(a) == 1 and len(b) == 1:
                    continue
                if len(a) == 1:
                    tmp.faces.new((a[0], b[i], b[j]))
                elif len(b) == 1:
                    tmp.faces.new((a[i], a[j], b[0]))
                else:
                    tmp.faces.new((a[i], a[j], b[j], b[i]))
        for ring in (rings[0], rings[-1]):
            if len(ring) > 1:
                tmp.faces.new(ring)
        self.add(role, tmp, mirror=mirror, xf=xf, sharp=sharp)

    def cyl(self, role, p0, p1, radius, seg=12, mirror=False, sharp=35.0):
        """Capped cylinder from point p0 to point p1."""
        p0, p1 = Vector(p0), Vector(p1)
        axis = p1 - p0
        xf = Matrix.Translation(p0) @ axis.to_track_quat("Z", "Y").to_matrix().to_4x4()
        self.lathe(role, [(radius, 0.0), (radius, axis.length)], seg=seg, xf=xf, mirror=mirror, sharp=sharp)

    def torus(self, role, major, minor, seg_major=16, seg_minor=6, xf=None, mirror=False):
        """Ring around local +Z, placed by `xf`."""
        tmp = bmesh.new()
        rings = []
        for i in range(seg_major):
            t = 2.0 * math.pi * i / seg_major
            rings.append([tmp.verts.new(((major + minor * math.cos(2 * math.pi * j / seg_minor)) * math.cos(t),
                                         (major + minor * math.cos(2 * math.pi * j / seg_minor)) * math.sin(t),
                                         minor * math.sin(2 * math.pi * j / seg_minor)))
                          for j in range(seg_minor)])
        for i in range(seg_major):
            r0, r1 = rings[i], rings[(i + 1) % seg_major]
            for j in range(seg_minor):
                k = (j + 1) % seg_minor
                tmp.faces.new((r0[j], r1[j], r1[k], r0[k]))
        self.add(role, tmp, mirror=mirror, xf=xf, sharp=60.0)

    def sweep(self, role, path, profile, up=(0, 0, 1), mirror=False, sharp=35.0):
        """Sweep a closed 2D profile [(a, b), ...] along an open polyline. b is measured along `up`, a along
        tangent x up (to the right of travel when up is +Z); corners are mitred. Ends are capped."""
        up = Vector(up).normalized()
        pts = [Vector(p) for p in path]
        sides = []
        for p, q in zip(pts, pts[1:]):
            sides.append((q - p).normalized().cross(up).normalized())
        frames = []
        for i, p in enumerate(pts):
            if 0 < i < len(pts) - 1:
                s = (sides[i - 1] + sides[i]).normalized()
                s = s / max(0.35, s.dot(sides[i]))
            else:
                s = sides[0] if i == 0 else sides[-1]
            frames.append((p, s, up))
        self.sweep_frames(role, frames, profile, mirror=mirror, sharp=sharp)

    def sweep_frames(self, role, frames, profile, mirror=False, sharp=35.0):
        """Like sweep(), but with an explicit (origin, a_axis, b_axis) frame per path point."""
        tmp = bmesh.new()
        rings = [[tmp.verts.new(Vector(p) + Vector(a_ax) * a + Vector(b_ax) * b) for a, b in profile]
                 for p, a_ax, b_ax in frames]
        n = len(profile)
        for r0, r1 in zip(rings, rings[1:]):
            for j in range(n):
                k = (j + 1) % n
                tmp.faces.new((r0[j], r0[k], r1[k], r1[j]))
        tmp.faces.new(rings[0])
        tmp.faces.new(rings[-1])
        self.add(role, tmp, mirror=mirror, sharp=sharp)

    def ribbon(self, role, frames, half_w=0.024, sink=0.03, proud=0.02, mirror=False):
        """Thin dark strip lying on a surface (a panel seam). frames = (point on surface, across, normal)."""
        self.sweep_frames(role, frames, [(-half_w, -sink), (half_w, -sink), (half_w, proud), (-half_w, proud)],
                          mirror=mirror)

    def shell(self, role, pos, nrm, faces, outer=0.0, thick=0.1, sharp=35.0):
        """Give a patch of a surface thickness: `faces` (tuples of indices into pos / nrm) become the outer skin,
        pushed `outer` inward along the vertex normals; a flipped copy `thick` further in is the inner skin and
        open borders are closed with rim quads. This is how pillars, roof and glass become visible from inside
        the cabin without relying on double-sided rendering."""
        tmp = bmesh.new()
        used = sorted({i for f in faces for i in f})
        vo = {i: tmp.verts.new(pos[i] - nrm[i] * outer) for i in used}
        vi = {i: tmp.verts.new(pos[i] - nrm[i] * (outer + thick)) for i in used}
        count = {}
        for f in faces:
            for a, b in zip(f, f[1:] + f[:1]):
                key = (min(a, b), max(a, b))
                count[key] = count.get(key, 0) + 1
        for f in faces:
            tmp.faces.new([vo[i] for i in f])
            tmp.faces.new([vi[i] for i in reversed(f)])
            for a, b in zip(f, f[1:] + f[:1]):
                if count[(min(a, b), max(a, b))] == 1:
                    tmp.faces.new((vo[b], vo[a], vi[a], vi[b]))
        self.add(role, tmp, sharp=sharp, orient=False)

    # -- output ---------------------------------------------------------------------------------------------------
    def finalize(self, materials, collection):
        """One object "<Name>_<Role>" per role, identity transform, box-projected UVs."""
        objects = []
        for role in ROLES:
            bm = self.layers.pop(role, None)
            if bm is None or not bm.faces:
                continue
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
                raise RuntimeError(f"name clash: wanted {name!r}, got {obj.name!r} / {mesh.name!r}")
            objects.append(obj)
        return objects


def box_project_uvs(bm, studs_per_uv=4.0):
    """World-scale box projection so Roblox surface materials have something to map to."""
    uv_layer = bm.loops.layers.uv.verify()
    k = 1.0 / studs_per_uv
    for f in bm.faces:
        n = f.normal
        for loop in f.loops:
            co = loop.vert.co
            if abs(n.x) >= abs(n.y) and abs(n.x) >= abs(n.z):
                uv = (co.y if n.x > 0 else -co.y, co.z)
            elif abs(n.y) >= abs(n.z):
                uv = (-co.x if n.y > 0 else co.x, co.z)
            else:
                uv = (co.x, co.y if n.z > 0 else -co.y)
            loop[uv_layer].uv = (uv[0] * k, uv[1] * k)


# ----------------------------------------------------------------------------------------------------------------------
# Lower body: loft, then one exact boolean that cuts the four wheel wells and the cabin tub.
# ----------------------------------------------------------------------------------------------------------------------
def loft_body():
    """Closed solid of the lower body (no wells, no tub yet)."""
    bm = bmesh.new()
    rings = []
    for y in body_stations():
        half = body_section(y)
        ring = [(x, y, z) for x, z in half] + [(-x, y, z) for x, z in reversed(half[1:-1])]
        rings.append([bm.verts.new(p) for p in ring])
    n = len(rings[0])
    for a, b in zip(rings, rings[1:]):
        for j in range(n):
            k = (j + 1) % n
            bm.faces.new((a[j], a[k], b[k], b[j]))
    bm.faces.new(rings[0])
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def wheel_points(yc, side, steer_deg, travel, radius, half_in, half_out, seg):
    """Rim points of a wheel (two circles) on the given side (+1 / -1), steered about Z and moved vertically."""
    c, s = math.cos(math.radians(steer_deg)), math.sin(math.radians(steer_deg))
    out = []
    for lx in (-half_in, half_out):
        for k in range(seg):
            a = 2.0 * math.pi * k / seg
            ly, lz = radius * math.cos(a), radius * math.sin(a)
            x, y = lx * c - ly * s, lx * s + ly * c
            out.append(Vector((side * (WHEEL_X + x), yc + y, WHEEL_Z + travel + lz)))
    return out


def build_cutters():
    """One mesh holding five disjoint closed volumes: the convex hull of each wheel's swept envelope (steer x
    travel, inflated by the well clearance and extended outboard) and the cabin tub box."""
    bm = bmesh.new()
    hull_tops = []
    for yc, steers in ((FRONT_Y, (-30, -20, -10, 0, 10, 20, 30)), (REAR_Y, (0,))):
        for side in (1.0, -1.0):
            tmp = bmesh.new()
            for steer in steers:
                for travel in (-TRAVEL, TRAVEL):
                    for p in wheel_points(yc, side, steer * STEER_DEG / 30.0, travel, WHEEL_R + WELL_CLEAR_R,
                                          WHEEL_HALF_W + WELL_CLEAR_W, WHEEL_HALF_W + 0.7, 24):
                        tmp.verts.new(p)
            res = bmesh.ops.convex_hull(tmp, input=tmp.verts[:])
            junk = [v for v in tmp.verts if not v.link_faces]      # samples that ended up inside the hull
            bmesh.ops.delete(tmp, geom=junk, context="VERTS")
            bmesh.ops.recalc_face_normals(tmp, faces=tmp.faces[:])
            hull_tops += [v.co.copy() for v in tmp.verts]
            mesh = bpy.data.meshes.new("tmp_hull")
            tmp.to_mesh(mesh)
            tmp.free()
            bm.from_mesh(mesh)
            bpy.data.meshes.remove(mesh)
    # The wells must stay under the fender skin: check the hull against the analytic top surface.
    worst = 9.0
    for co in hull_tops:
        if abs(co.x) < body_w(co.y) - SHOULDER_R and -7.3 < co.y < 7.3:
            worst = min(worst, body_top(co.x, co.y) - co.z)
    if worst < 0.12:
        raise RuntimeError(f"wheel well would pierce the fender top (thinnest skin {worst:.3f})")
    log(f"thinnest fender skin above a wheel well: {worst:.3f}")
    x, y0, y1, z0 = TUB["x"], TUB["y0"], TUB["y1"], TUB["floor"]
    vs = [bm.verts.new(c) for c in ((-x, y0, z0), (x, y0, z0), (x, y1, z0), (-x, y1, z0),
                                    (-x, y0, 4.8), (x, y0, 4.8), (x, y1, 4.8), (-x, y1, 4.8))]
    for face in _HEX_FACES:
        bm.faces.new([vs[i] for i in face])
    return bm


def boolean_difference(body_bm, cutter_bm, materials):
    """body - cutters with the exact solver. Faces that come from the cutters (well and tub walls) keep the
    cutter's material, so they can be split off into the Dark role. Returns {"Paint": bmesh, "Dark": bmesh}."""
    scene = bpy.context.scene
    objs = []
    for name, bm, role in (("tmp_body", body_bm, "Paint"), ("tmp_cutters", cutter_bm, "Dark")):
        mesh = bpy.data.meshes.new(name)
        bm.to_mesh(mesh)
        bm.free()
        mesh.materials.append(materials[role])
        obj = bpy.data.objects.new(name, mesh)
        scene.collection.objects.link(obj)
        objs.append(obj)
    body, cutters = objs
    mod = body.modifiers.new("cut", "BOOLEAN")
    mod.operation, mod.operand_type, mod.object, mod.solver = "DIFFERENCE", "OBJECT", cutters, "EXACT"
    mod.material_mode = "TRANSFER"
    depsgraph = bpy.context.evaluated_depsgraph_get()
    depsgraph.update()
    evaluated = body.evaluated_get(depsgraph)
    mesh = evaluated.to_mesh()
    names = [m.name for m in mesh.materials]
    src = bmesh.new()
    src.from_mesh(mesh)
    evaluated.to_mesh_clear()
    out = {}
    for role in ("Paint", "Dark"):
        part = bmesh.new()
        vmap = {}
        for f in src.faces:
            if names[f.material_index] != f"M_{role}":
                continue
            part.faces.new([vmap.setdefault(v.index, part.verts.new(v.co)) if v.index not in vmap else vmap[v.index]
                            for v in f.verts])
        out[role] = part
    src.free()
    for obj in objs:
        mesh = obj.data
        bpy.data.objects.remove(obj)
        bpy.data.meshes.remove(mesh)
    if not out["Dark"].faces or not out["Paint"].faces:
        raise RuntimeError("boolean cut produced no well / tub faces")
    return out


# ----------------------------------------------------------------------------------------------------------------------
# Greenhouse (pillars, roof, glass)
# ----------------------------------------------------------------------------------------------------------------------
def gh_ring_half(spec):
    """Half outline (x >= 0) of a greenhouse ring, front centre -> +X side -> rear centre."""
    hw, yf, yr, r = spec["hw"], spec["yf"], spec["yr"], spec["r"]
    xe = hw - r
    pts = []
    for k in range(GH_NF + 1):
        x = xe * k / GH_NF
        pts.append((x, yf - spec["bow_f"] * (1.0 - (x / xe) ** 2)))
    for k in range(1, GH_NC + 1):
        a = math.radians(-90.0 + 90.0 * k / GH_NC)
        pts.append((xe + r * math.cos(a), yf + r + r * math.sin(a)))
    keys = [yf + r, *spec["keys"], yr - r]
    for j, sub in enumerate(GH_SIDE_SUB):
        for k in range(1, sub + 1):
            pts.append((hw, keys[j] + (keys[j + 1] - keys[j]) * k / sub))
    for k in range(1, GH_NC + 1):
        a = math.radians(90.0 * k / GH_NC)
        pts.append((xe + r * math.cos(a), yr - r + r * math.sin(a)))
    for k in range(1, GH_NF + 1):
        x = xe * (1.0 - k / GH_NF)
        pts.append((x, yr + spec["bow_r"] * (1.0 - (x / xe) ** 2)))
    return pts


def gh_tags_half():
    """What each segment of the half ring is: glass (ws / door / qtr / rw) or a pillar (A / B / C)."""
    tags = ["ws"] * GH_NF + ["ws", "A", "A", "door"]
    for tag, sub in zip(("door", "B", "qtr", "C"), GH_SIDE_SUB):
        tags += [tag] * sub
    return tags + ["C", "C", "C", "rw"] + ["rw"] * GH_NF


def build_greenhouse(kit):
    belt, roof = gh_ring_half(GH_BELT), gh_ring_half(GH_ROOF)
    tags = gh_tags_half()
    m = len(belt) - 1
    full = lambda half: half + [(-x, y) for x, y in reversed(half[1:-1])]   # noqa: E731 - counter-clockwise ring
    belt, roof = full(belt), full(roof)
    tags = tags + tags[::-1]
    n = len(belt)
    assert len(tags) == n and n == 2 * m

    levels = []
    for t in GH_WALL_T:                     # belt -> roof edge; s(t) keeps the glass convex (tumblehome)
        s = 0.6 * t + 0.4 * t * t
        z = GH_Z_BELT + (GH_Z_ROOF - GH_Z_BELT) * t
        level = [Vector((bx + (rx - bx) * s, by + (ry - by) * s, z)) for (bx, by), (rx, ry) in zip(belt, roof)]
        # Over the rear wheels the C pillar's foot is lifted into the fender hump, so that it does not hang down
        # into the wheel well (the well reaches 3.64 at full bump; the hump skin there is above 3.9).
        for p, (bx, by) in zip(level, belt):
            if abs(by - REAR_Y) < 1.0 and abs(bx) > 2.2:
                p.z = max(p.z, 3.72 + 0.5 * t)
        levels.append(level)
    cy, hl, hw = 0.5 * (GH_ROOF["yf"] + GH_ROOF["yr"]), 0.5 * (GH_ROOF["yr"] - GH_ROOF["yf"]), GH_ROOF["hw"]
    for inset, z in GH_ROOF_RINGS:          # roof rings shrink toward the centre and rise to TOTAL_HEIGHT
        levels.append([Vector((x * (hw - inset) / hw, cy + (y - cy) * (hl - inset) / hl, z)) for x, y in roof])

    pos = [p for level in levels for p in level]
    vid = lambda lv, i: lv * n + (i % n)    # noqa: E731
    frame, glass = [], []
    for lv in range(len(levels) - 1):
        for i in range(n):
            quad = (vid(lv, i), vid(lv, i + 1), vid(lv + 1, i + 1), vid(lv + 1, i))
            is_glass = 1 <= lv <= len(GH_WALL_T) - 3 and tags[i] not in ("A", "B", "C")
            (glass if is_glass else frame).append(quad)
    frame.append(tuple(vid(len(levels) - 1, i) for i in range(n)))      # flat roof centre

    scratch = bmesh.new()                   # vertex normals of the whole canopy, shared by frame and glass
    sv = [scratch.verts.new(p) for p in pos]
    for f in frame + glass:
        scratch.faces.new([sv[i] for i in f])
    scratch.normal_update()
    nrm = [v.normal.copy() for v in sv]
    scratch.free()

    kit.shell("Paint", pos, nrm, frame, outer=0.0, thick=GH_FRAME_T, sharp=40.0)
    kit.shell("Glass", pos, nrm, glass, outer=0.035, thick=0.05, sharp=40.0)
    top = max(p.z for p in pos)
    if abs(top - TOTAL_HEIGHT) > 1e-6:
        raise RuntimeError(f"roof top is {top}, expected {TOTAL_HEIGHT}")


# ----------------------------------------------------------------------------------------------------------------------
# Body details
# ----------------------------------------------------------------------------------------------------------------------
def arch_path(yc, flat, ay, az, x):
    """Wheel arch outline in the plane X = x, front foot -> over the top -> rear foot. It is the silhouette of the
    inflated, steered wheel at full bump: an ellipse (ay, az) split by a flat of half-length `flat`."""
    zc = WHEEL_Z + TRAVEL
    foot = 0.8
    pts = [Vector((x, yc - flat - ay, foot))]
    steps = 9
    for k in range(steps + 1):
        a = math.radians(180.0 - 90.0 * k / steps)
        pts.append(Vector((x, yc - flat + ay * math.cos(a), zc + az * math.sin(a))))
    for k in range(0 if flat > EPS else 1, steps + 1):
        a = math.radians(90.0 - 90.0 * k / steps)
        pts.append(Vector((x, yc + flat + ay * math.cos(a), zc + az * math.sin(a))))
    pts.append(Vector((x, yc + flat + ay, foot)))
    return pts


def build_arch_flares(kit):
    """Dark bolt-on flares around the four arches. Their inner edge sits 0.03 inside the boolean cut, so the cut
    edge in the paint is never visible."""
    rr = WHEEL_R + WELL_CLEAR_R
    lat = WHEEL_HALF_W + WELL_CLEAR_W
    s30 = math.sin(math.radians(STEER_DEG))
    c30 = math.cos(math.radians(STEER_DEG))
    # a > 0 points into the opening, b is along +X around x = 3.52
    profile = [(-0.22, -0.12), (0.03, -0.12), (0.03, 0.08), (0.0, 0.12), (-0.18, 0.12), (-0.22, 0.07)]
    kit.sweep("Dark", arch_path(FRONT_Y, lat * s30, rr * c30, rr, 3.52), profile, up=(1, 0, 0), mirror=True)
    kit.sweep("Dark", arch_path(REAR_Y, 0.0, rr, rr, 3.52), profile, up=(1, 0, 0), mirror=True)


def bumper_path(half, z):
    return [Vector((x, y, z)) for x, y in half] + [Vector((-x, y, z)) for x, y in reversed(half)]


def build_exterior(kit):
    # -- bumpers: chrome bars that wrap the corners, with a rubber rub strip -----------------------------------
    bar = [(-0.11, -0.15), (-0.05, -0.21), (0.05, -0.21), (0.11, -0.15), (0.11, 0.15), (0.05, 0.21), (-0.05, 0.21),
           (-0.11, 0.15)]
    strip = [(-0.14, -0.05), (-0.09, -0.05), (-0.09, 0.05), (-0.14, 0.05)]
    front = [(3.47, -6.62), (3.42, -6.9), (3.24, -7.16), (2.98, -7.33), (2.4, -7.39), (1.2, -7.39)]
    rear = [(3.47, 6.38), (3.40, 6.85), (3.22, 7.14), (2.96, 7.33), (2.4, 7.39), (1.2, 7.39)]
    kit.sweep("Chrome", bumper_path(front, 1.42), bar)
    kit.sweep("Chrome", bumper_path(rear, 1.47), bar)
    kit.sweep("Rubber", bumper_path(front, 1.42), [(-a, b) for a, b in reversed(strip)])
    kit.sweep("Rubber", bumper_path(rear, 1.47), strip)
    # lower valance / air dam under the front bumper
    kit.box("Dark", (-2.3, 2.3), (-7.34, -7.1), (0.95, 1.25), bevel=0.06)

    # -- grille ---------------------------------------------------------------------------------------------
    kit.box("Chrome", (-1.58, 1.58), (-7.35, -7.2), (1.82, 2.74), bevel=0.1, seg=2)
    kit.box("Dark", (-1.48, 1.48), (-7.385, -7.2), (1.92, 2.64), bevel=0.06)
    for zc in (2.1, 2.28, 2.46):
        kit.box("Chrome", (-1.42, 1.42), (-7.42, -7.36), (zc - 0.035, zc + 0.035))

    # -- headlights: chrome bezel + emissive dome lens, pointing to -Y -----------------------------------------
    for sx in (1.0, -1.0):
        xf = Matrix.Translation((sx * 2.3, -7.3, 2.42)) @ rot_x(90.0)
        kit.lathe("Chrome", [(0.56, -0.2), (0.56, 0.05), (0.5, 0.1), (0.43, 0.1), (0.43, 0.03), (0.0, 0.03)],
                  seg=20, xf=xf)
        kit.lathe("Light", [(0.43, 0.0), (0.41, 0.07), (0.31, 0.13), (0.16, 0.165), (0.0, 0.175)], seg=20, xf=xf,
                  sharp=50.0)
        # small parking lamp under each headlight
        kit.box("Light", (sx * 2.0, sx * 2.6), (-7.37, -7.25), (1.72, 1.86), bevel=0.04)

    # -- rear: taillight bars in chrome frames, plate, hatch handle, exhaust -----------------------------------
    kit.box("Chrome", (1.22, 2.68), (7.2, 7.33), (2.3, 2.86), bevel=0.06, mirror=True)
    kit.box("TailLight", (1.3, 2.6), (7.24, 7.385), (2.37, 2.79), bevel=0.07, seg=2, mirror=True)
    kit.box("Chrome", (-0.82, 0.82), (7.25, 7.345), (1.86, 2.32), bevel=0.04)
    kit.box("Dark", (-0.74, 0.74), (7.3, 7.365), (1.92, 2.26))
    kit.box("Chrome", (-0.5, 0.5), (7.26, 7.37), (2.52, 2.62), bevel=0.03)
    kit.cyl("Chrome", (-1.9, 6.9, 0.98), (-1.9, 7.46, 0.98), 0.17, seg=12)
    kit.cyl("Dark", (-1.9, 7.3, 0.98), (-1.9, 7.465, 0.98), 0.12, seg=12)

    # -- side skirts, mirrors, door handles ---------------------------------------------------------------------
    kit.box("Dark", (3.2, 3.5), (-2.72, 2.66), (0.68, 1.02), bevel=0.06, mirror=True)
    kit.box("Dark", (3.08, 3.45), (-1.78, -1.56), (3.42, 3.76), bevel=0.04, mirror=True)
    kit.box("Paint", (3.3, 3.86), (-1.92, -1.5), (3.62, 4.02), bevel=0.11, seg=2, mirror=True)
    kit.box("Chrome", (3.37, 3.79), (-1.52, -1.47), (3.69, 3.95), mirror=True)
    hx = side_x(0.65, 3.02)
    kit.box("Chrome", (hx - 0.03, hx + 0.075), (0.32, 0.95), (2.96, 3.08), bevel=0.03, mirror=True)

    # -- panel seams (thin dark strips on the paint) ------------------------------------------------------------
    X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
    for y in (-2.3, 1.15):                                  # door front / rear edge, wrapping onto the shoulder
        outline = [p for p in body_section(y)[4:11] if p[1] > 1.2]
        pts = [Vector((side_x(y, 1.12), y, 1.12))] + [Vector((x, y, z)) for x, z in outline]
        frames = []
        for i, p in enumerate(pts):
            t = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
            frames.append((p, Y, Vector((t.z, 0.0, -t.x))))
        kit.ribbon("Dark", frames, mirror=True)
    kit.ribbon("Dark", [(Vector((side_x(y, 1.12), y, 1.12)), Z, X) for y in (-2.32, -1.2, 0.0, 1.17)], mirror=True)
    hood_x = HUMP_XI - 0.08                                  # hood shut lines along the valley edges ...
    ys = [-2.9 - 0.35 * i for i in range(13)]                # -2.9 .. -7.1
    kit.ribbon("Dark", [(Vector((hood_x, y, body_top(hood_x, y))), X, Z) for y in ys], mirror=True)
    for y, x_end in ((-7.1, hood_x), (6.62, 2.3)):           # ... across the nose, and the hatch line on the deck
        xs = [x_end * (k / 4.0 - 1.0) for k in range(9)]
        kit.ribbon("Dark", [(Vector((x, y, body_top(x, y))), Y, Z) for x in xs])
    # wipers resting on the cowl
    for x0, x1 in ((0.4, 1.9), (-1.5, 0.0)):
        kit.cyl("Rubber", (x0, -2.99, 3.585), (x1, -2.93, 3.6), 0.03, seg=6)


def build_interior(kit):
    # dashboard with an instrument binnacle on the driver's (+X) side
    kit.box("Dark", (-2.68, 2.68), (-2.19, -1.42), (2.5, 3.44), bevel=0.14, seg=2)
    kit.box("Dark", (0.8, 1.9), (-1.8, -1.3), (3.25, 3.62), bevel=0.1, seg=2)
    # steering wheel: rim + hub + spokes + column, tilted toward the driver
    xf = Matrix.Translation((1.35, -0.92, 3.18)) @ rot_x(-66.0)
    kit.torus("Dark", 0.52, 0.075, seg_major=16, seg_minor=6, xf=xf)
    kit.lathe("Dark", [(0.0, -0.75), (0.09, -0.75), (0.09, -0.05), (0.17, -0.05), (0.17, 0.05), (0.0, 0.05)],
              seg=10, xf=xf)
    kit.box("Dark", (-0.5, 0.5), (-0.06, 0.06), (-0.03, 0.03), xf=xf)
    kit.box("Dark", (-0.06, 0.06), (-0.5, 0.0), (-0.03, 0.03), xf=xf)
    # centre console and gear lever
    kit.box("Dark", (-0.36, 0.36), (-1.5, 1.45), (1.3, 2.05), bevel=0.08)
    kit.cyl("Chrome", (0.0, -0.35, 2.0), (0.0, -0.25, 2.5), 0.045, seg=8)
    kit.lathe("Dark", [(0.0, -0.1), (0.1, -0.05), (0.1, 0.05), (0.0, 0.1)], seg=8,
              xf=Matrix.Translation((0.0, -0.24, 2.56)))
    # two seats: cushion, reclined backrest, headrest
    back = Matrix.Translation((0.0, 1.22, 2.05)) @ rot_x(-12.0)
    kit.box("Interior", (0.45, 2.25), (-0.35, 1.5), (1.3, 2.28), bevel=0.16, seg=2, mirror=True)
    kit.box("Interior", (0.5, 2.2), (0.0, 0.46), (0.0, 2.15), bevel=0.16, seg=2, mirror=True, xf=back)
    kit.box("Interior", (0.93, 1.77), (0.06, 0.42), (2.24, 2.82), bevel=0.14, seg=2, mirror=True, xf=back)
    kit.cyl("Chrome", (1.1, 1.71, 4.1), (1.1, 1.73, 4.3), 0.035, seg=6, mirror=True)
    kit.cyl("Chrome", (1.6, 1.71, 4.1), (1.6, 1.73, 4.3), 0.035, seg=6, mirror=True)
    # parcel shelf over the rear wheel housings
    # (the full-width slab stays above the wells' bump travel; only its front lip and centre reach down)
    kit.box("Dark", (-2.72, 2.72), (2.3, 4.9), (3.8, 4.04), bevel=0.06)
    kit.box("Dark", (-2.72, 2.72), (2.3, 2.6), (3.4, 3.9), bevel=0.06)
    kit.box("Dark", (-2.0, 2.0), (4.85, 5.3), (3.4, 4.04), bevel=0.06)


def build_body(kit, materials):
    parts = boolean_difference(loft_body(), build_cutters(), materials)
    kit.add("Paint", parts["Paint"], sharp=38.0, orient=False)
    kit.add("Dark", parts["Dark"], sharp=38.0, orient=False)
    build_greenhouse(kit)
    build_arch_flares(kit)
    build_exterior(kit)
    build_interior(kit)


# ----------------------------------------------------------------------------------------------------------------------
# Wheel (centred on the origin, axle along X, symmetric so it can be used on either side without mirroring)
# ----------------------------------------------------------------------------------------------------------------------
def build_wheel(kit):
    seg = 32
    # tyre cross-section (x, radius), around the outside then back through the bore. Rows flagged True are the
    # shoulders: every other step they are pulled in, which reads as chunky tread blocks without extra geometry.
    profile = [(-0.50, 0.92, 0), (-0.60, 1.15, 0), (-0.58, 1.38, 0.09), (-0.46, 1.50, 0.02), (-0.07, 1.50, 0),
               (-0.045, 1.42, 0), (0.045, 1.42, 0), (0.07, 1.50, 0), (0.46, 1.50, 0.02), (0.58, 1.38, 0.09),
               (0.60, 1.15, 0), (0.50, 0.92, 0)]
    tmp = bmesh.new()
    rings = []
    for i in range(seg):
        a = 2.0 * math.pi * i / seg
        ring = []
        for x, r, notch in profile:
            rr = r - (notch if i % 2 == 1 else 0.0)
            ring.append(tmp.verts.new((x, rr * math.cos(a), rr * math.sin(a))))
        rings.append(ring)
    n = len(profile)
    for i in range(seg):
        r0, r1 = rings[i], rings[(i + 1) % seg]
        for j in range(n):
            k = (j + 1) % n
            tmp.faces.new((r0[j], r0[k], r1[k], r1[j]))
    kit.add("Rubber", tmp, sharp=16.0)

    to_x = Matrix.Rotation(math.radians(90.0), 4, "Y")      # lathe axis (local +Z) -> world +X
    kit.lathe("Dark", [(0.0, -0.4), (0.8, -0.4), (0.93, -0.52), (0.93, 0.52), (0.8, 0.4), (0.0, 0.4)], seg=16, xf=to_x)
    for side in (1.0, -1.0):
        xf = to_x @ Matrix.Scale(side, 4, (0, 0, 1))
        # chrome hubcap dome with a raised centre cap
        kit.lathe("Chrome", [(0.0, 0.38), (0.76, 0.38), (0.72, 0.47), (0.6, 0.53), (0.22, 0.56), (0.2, 0.6), (0.0, 0.6)],
                  seg=16, xf=xf)
        for k in range(5):                                   # five dark vent slots
            spin = Matrix.Rotation(2.0 * math.pi * k / 5.0, 4, "X")
            kit.box("Dark", (side * 0.5, side * 0.555), (-0.07, 0.07), (0.34, 0.6), xf=spin)


# ----------------------------------------------------------------------------------------------------------------------
# Scene, materials, checks, export
# ----------------------------------------------------------------------------------------------------------------------
_PURGE_COLLECTIONS = ("objects", "collections", "meshes", "curves", "metaballs", "lattices", "armatures", "cameras",
                      "lights", "lightprobes", "speakers", "volumes", "pointclouds", "hair_curves", "grease_pencils",
                      "materials", "textures", "images", "node_groups", "worlds", "actions", "particles", "texts",
                      "cache_files", "movieclips", "masks", "sounds", "fonts")


def reset_to_empty_scene():
    """Empty whatever the user's startup file loaded, in-process only (never read_factory_settings - see the
    module docstring). Preferences, add-ons and extensions are left untouched."""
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
    scene.name = "Car"
    units = scene.unit_settings
    units.system, units.scale_length, units.length_unit = "METRIC", 1.0, "METERS"   # 1 unit = 1 stud
    scene.cursor.location = (0.0, 0.0, 0.0)
    r = scene.render
    r.use_border = False
    r.film_transparent = False
    r.resolution_x, r.resolution_y = RENDER_RESOLUTION
    r.resolution_percentage = 100
    r.pixel_aspect_x = r.pixel_aspect_y = 1.0
    r.use_simplify = False
    r.use_motion_blur = False
    r.use_stamp = False
    r.use_compositing = False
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


def principled(material):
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
            mat.surface_render_method = "BLENDED"       # glTF exporter writes alphaMode BLEND
        mat.diffuse_color = rgba[:3] + (alpha,)
        materials[role] = mat
    return materials


def measure(objects, prefix):
    """Contract checks for a set of role objects. Returns (lo, hi, {role: triangles})."""
    lo, hi = Vector((math.inf,) * 3), Vector((-math.inf,) * 3)
    tris = {}
    for obj in objects:
        role = obj.name[len(prefix) + 1:]
        if obj.name != f"{prefix}_{role}" or role not in ROLES:
            raise RuntimeError(f"{obj.name}: does not follow {prefix}_<Role>")
        if (obj.location.length > 1e-9 or Vector(obj.rotation_euler).length > 1e-9
                or (obj.scale - Vector((1, 1, 1))).length > 1e-9 or obj.parent or obj.modifiers):
            raise RuntimeError(f"{obj.name}: transform must be identity with no parent / modifiers")
        mesh = obj.data
        for v in mesh.vertices:
            for i in range(3):
                lo[i] = min(lo[i], v.co[i])
                hi[i] = max(hi[i], v.co[i])
        mesh.calc_loop_triangles()
        tris[role] = len(mesh.loop_triangles)
    return lo, hi, tris


def wheel_clearance(body_objects):
    """Smallest distance between the body and a contract-sized wheel over the whole steer / travel envelope."""
    verts, polys = [], []
    for obj in body_objects:
        mesh = obj.data
        mesh.calc_loop_triangles()
        base = len(verts)
        verts += [v.co.copy() for v in mesh.vertices]
        polys += [tuple(base + i for i in t.vertices) for t in mesh.loop_triangles]
    tree = BVHTree.FromPolygons(verts, polys)
    result = {}
    for label, yc, steers in (("front", FRONT_Y, [STEER_DEG * (k / 6.0 - 1.0) for k in range(13)]),
                              ("rear", REAR_Y, [0.0])):
        worst = math.inf
        for side in (1.0, -1.0):
            for steer in steers:
                c, s = math.cos(math.radians(steer)), math.sin(math.radians(steer))
                for travel in (-TRAVEL, -0.5 * TRAVEL, 0.0, 0.5 * TRAVEL, TRAVEL):
                    for lx in (-0.6, -0.3, 0.0, 0.3, 0.6):
                        for radius in ((0.5, 1.0, WHEEL_R) if abs(lx) > 0.59 else (WHEEL_R,)):
                            for k in range(48):
                                a = 2.0 * math.pi * k / 48
                                ly, lz = radius * math.cos(a), radius * math.sin(a)
                                p = Vector((side * (WHEEL_X + lx * c - ly * s), yc + lx * s + ly * c,
                                            WHEEL_Z + travel + lz))
                                hit = tree.find_nearest(p)
                                if hit[3] is not None:
                                    worst = min(worst, hit[3])
        result[label] = round(worst, 4)
    if min(result.values()) < MIN_WHEEL_GAP:
        raise RuntimeError(f"wheel arch clearance too small: {result} (minimum {MIN_WHEEL_GAP})")
    return result


def export_glb(objects, path):
    view_layer = bpy.context.view_layer
    view_layer.update()
    for obj in view_layer.objects:
        obj.select_set(False)
    for obj in objects:
        obj.select_set(True)
    view_layer.objects.active = objects[0]
    result = bpy.ops.export_scene.gltf(
        filepath=str(path), export_format="GLB", use_selection=True, export_yup=True, export_apply=True,
        export_materials="EXPORT", export_cameras=False, export_lights=False, export_animations=False)
    if "FINISHED" not in result:
        raise RuntimeError(f"glTF export failed for {path}: {result}")
    for obj in objects:
        obj.select_set(False)


def inspect_glb(path):
    """Read the GLB back (JSON chunk only): node names and bounds converted back to Blender axes (Z up)."""
    data = path.read_bytes()
    magic, _version, _length = struct.unpack_from("<4sII", data, 0)
    chunk_len, chunk_type = struct.unpack_from("<I4s", data, 12)
    if magic != b"glTF" or chunk_type != b"JSON":
        raise RuntimeError(f"{path.name}: not a GLB")
    gltf = json.loads(data[20:20 + chunk_len])
    lo, hi = [math.inf] * 3, [-math.inf] * 3
    names = []
    for node in gltf["nodes"]:
        if "mesh" not in node:
            raise RuntimeError(f"{path.name}: unexpected non-mesh node {node.get('name')}")
        if any(k in node for k in ("translation", "rotation", "scale", "matrix", "children")):
            raise RuntimeError(f"{path.name}: node {node['name']} is not an identity leaf")
        names.append(node["name"])
        for prim in gltf["meshes"][node["mesh"]]["primitives"]:
            acc = gltf["accessors"][prim["attributes"]["POSITION"]]
            for i in range(3):
                lo[i], hi[i] = min(lo[i], acc["min"][i]), max(hi[i], acc["max"][i])
    # glTF (x, y, z) = Blender (x, z, -y)
    return {"nodes": names,
            "blender_min": [round(lo[0], 4), round(-hi[2], 4), round(lo[1], 4)],
            "blender_max": [round(hi[0], 4), round(-lo[2], 4), round(hi[1], 4)],
            "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)}


# ----------------------------------------------------------------------------------------------------------------------
# Preview stage and renders (never exported)
# ----------------------------------------------------------------------------------------------------------------------
def add_sun(collection, name, direction, strength, color, angle_deg):
    light = bpy.data.lights.new(name, type="SUN")
    light.energy, light.color, light.angle = strength, color, math.radians(angle_deg)
    obj = bpy.data.objects.new(name, light)
    obj.rotation_euler = Vector(direction).normalized().to_track_quat("-Z", "Y").to_euler()
    collection.objects.link(obj)
    return obj


def add_camera(collection, name, corners, yaw, elev, lens=50.0, ortho=False, pull=0.06):
    """Perspective camera looking along yaw (0 = toward +Y, i.e. at the car's front) / elev, framed on `corners`;
    or a top-down orthographic camera with the car's nose pointing right."""
    data = bpy.data.cameras.new(name)
    data.lens, data.clip_start, data.clip_end = lens, 0.1, 2000.0
    cam = bpy.data.objects.new(name, data)
    collection.objects.link(cam)
    center = sum(corners, Vector()) / len(corners)
    if ortho:
        data.type = "ORTHO"
        cam.rotation_euler = (0.0, 0.0, math.radians(-90.0))
        span_x = max(c.x for c in corners) - min(c.x for c in corners)
        span_y = max(c.y for c in corners) - min(c.y for c in corners)
        aspect = RENDER_RESOLUTION[0] / RENDER_RESOLUTION[1]
        data.ortho_scale = max(span_y, span_x * aspect) * (1.0 + 2.0 * pull)
        cam.location = (center.x, center.y, 60.0)
        return cam
    cam.rotation_euler = (math.radians(90.0 - elev), 0.0, -math.radians(yaw))
    bpy.context.view_layer.update()
    flat = [v for c in corners for v in c]
    location, _scale = cam.camera_fit_coords(bpy.context.evaluated_depsgraph_get(), flat)
    location = Vector(location)
    forward = cam.rotation_euler.to_quaternion() @ Vector((0.0, 0.0, -1.0))
    cam.location = location - forward * (pull * (location - center).length)
    return cam


def build_stage(scene, wheel_objects, lo, hi):
    """PREVIEW collection: four wheel instances at the contract positions, neutral ground, studio lights, cameras."""
    coll = bpy.data.collections.new("PREVIEW")
    scene.collection.children.link(coll)
    for label, x, y in (("FL", WHEEL_X, FRONT_Y), ("FR", -WHEEL_X, FRONT_Y), ("RL", WHEEL_X, REAR_Y),
                        ("RR", -WHEEL_X, REAR_Y)):
        for src in wheel_objects:
            inst = bpy.data.objects.new(f"PREVIEW_{label}_{src.name}", src.data)
            inst.location = (x, y, WHEEL_Z)
            coll.objects.link(inst)

    floor_mat = bpy.data.materials.new("PREVIEW_Floor")
    bsdf = principled(floor_mat)
    bsdf.inputs["Base Color"].default_value = (0.2, 0.2, 0.21, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.8
    mesh = bpy.data.meshes.new("PREVIEW_Floor")
    half = 400.0
    mesh.from_pydata([(-half, -half, 0.0), (half, -half, 0.0), (half, half, 0.0), (-half, half, 0.0)], [], [(0, 1, 2, 3)])
    mesh.materials.append(floor_mat)
    coll.objects.link(bpy.data.objects.new("PREVIEW_Floor", mesh))

    world = bpy.data.worlds.new("PREVIEW_World")
    bg = world.node_tree.nodes["Background"]
    bg.inputs["Color"].default_value = (0.62, 0.66, 0.72, 1.0)
    bg.inputs["Strength"].default_value = 0.85
    scene.world = world
    add_sun(coll, "PREVIEW_Key", (0.45, 0.55, -0.7), 3.6, (1.0, 0.96, 0.9), 12.0)
    add_sun(coll, "PREVIEW_Fill", (-0.7, 0.3, -0.45), 1.0, (0.85, 0.9, 1.0), 25.0)
    add_sun(coll, "PREVIEW_Rim", (-0.2, -0.8, -0.5), 1.4, (1.0, 1.0, 1.0), 20.0)

    scene.render.engine = "BLENDER_EEVEE"
    for attr, value in (("taa_render_samples", 48), ("use_shadows", True), ("use_raytracing", False)):
        try:
            setattr(scene.eevee, attr, value)
        except (AttributeError, TypeError):
            pass

    wlo = Vector((min(lo.x, -WHEEL_X - WHEEL_HALF_W), lo.y, 0.0))
    whi = Vector((max(hi.x, WHEEL_X + WHEEL_HALF_W), hi.y, hi.z))
    corners = [Vector((x, y, z)) for x in (wlo.x, whi.x) for y in (wlo.y, whi.y) for z in (wlo.z, whi.z)]
    return coll, {
        "car_front34": add_camera(coll, "CAM_Front34", corners, yaw=-36.0, elev=14.0, lens=55.0),
        "car_rear34": add_camera(coll, "CAM_Rear34", corners, yaw=180.0 + 38.0, elev=16.0, lens=55.0),
        "car_side": add_camera(coll, "CAM_Side", corners, yaw=-90.0, elev=4.0, lens=85.0, pull=0.1),
        "car_top": add_camera(coll, "CAM_Top", corners, yaw=0.0, elev=90.0, ortho=True, pull=0.08),
    }


def _mean_brightness(path):
    img = bpy.data.images.load(str(path), check_existing=False)
    try:
        px = list(img.pixels[:])
        return sum(px[0::4]) / max(1, len(px) // 4)
    finally:
        bpy.data.images.remove(img)


def render_all(scene, cameras):
    """EEVEE stills. A background EEVEE render occasionally comes back black when the GPU is busy with another
    Blender session, so each frame is checked and retried, and falls back to Cycles CPU as a last resort."""
    for name, cam in cameras.items():
        path = RENDER_DIR / f"{name}.png"
        scene.camera = cam
        scene.render.filepath = str(path)
        engine = "EEVEE"
        scene.render.engine = "BLENDER_EEVEE"
        for attempt in range(3):
            bpy.ops.render.render(write_still=True)
            if _mean_brightness(path) > 0.01:
                break
            log(f"{name}: black EEVEE frame (attempt {attempt + 1})")
        else:
            engine = "CYCLES"
            scene.render.engine = "CYCLES"
            scene.cycles.device, scene.cycles.samples, scene.cycles.use_denoising = "CPU", 48, True
            bpy.ops.render.render(write_still=True)
        log(f"rendered {name}.png ({engine})")


def save_blend():
    if BLEND_PATH.exists():
        BLEND_PATH.unlink()         # overwrite cleanly: no .blend1 next to the generated file
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), check_existing=False)


# ----------------------------------------------------------------------------------------------------------------------
def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if not bpy.app.background:
        raise RuntimeError("build_car.py wipes the current scene; run it headless with blender --background")
    scene = reset_to_empty_scene()
    configure_scene(scene)
    materials = build_materials()
    for folder in (EXPORT_DIR, BLEND_PATH.parent, RENDER_DIR):
        folder.mkdir(parents=True, exist_ok=True)

    body_coll = bpy.data.collections.new("CarBody")
    wheel_coll = bpy.data.collections.new("CarWheel")
    scene.collection.children.link(body_coll)
    scene.collection.children.link(wheel_coll)

    body_kit = Kit("CarBody")
    build_body(body_kit, materials)
    body_objects = body_kit.finalize(materials, body_coll)
    wheel_kit = Kit("CarWheel")
    build_wheel(wheel_kit)
    wheel_objects = wheel_kit.finalize(materials, wheel_coll)

    b_lo, b_hi, b_tris = measure(body_objects, "CarBody")
    w_lo, w_hi, w_tris = measure(wheel_objects, "CarWheel")
    if sum(b_tris.values()) > BODY_TRI_BUDGET:
        raise RuntimeError(f"body has {sum(b_tris.values())} triangles (budget {BODY_TRI_BUDGET})")
    if sum(w_tris.values()) > WHEEL_TRI_BUDGET:
        raise RuntimeError(f"wheel has {sum(w_tris.values())} triangles (budget {WHEEL_TRI_BUDGET})")
    want = Vector((WHEEL_HALF_W, WHEEL_R, WHEEL_R))
    if max(abs(w_hi[i] - want[i]) for i in range(3)) > 1e-4 or max(abs(w_lo[i] + want[i]) for i in range(3)) > 1e-4:
        raise RuntimeError(f"wheel bounds {tuple(w_lo)}..{tuple(w_hi)} are not +/-{tuple(want)}")
    if abs(b_lo.z) > 0.75 or abs(b_hi.z - TOTAL_HEIGHT) > 1e-4 or abs(b_lo.x + b_hi.x) > 1e-4:
        raise RuntimeError(f"body bounds off: {tuple(b_lo)}..{tuple(b_hi)}")
    clearance = wheel_clearance(body_objects)

    export_glb(body_objects, EXPORT_DIR / "CarBody.glb")
    export_glb(wheel_objects, EXPORT_DIR / "CarWheel.glb")
    body_glb = inspect_glb(EXPORT_DIR / "CarBody.glb")
    wheel_glb = inspect_glb(EXPORT_DIR / "CarWheel.glb")

    # widest point of the painted shell / flares, ignoring the door mirrors
    shell_half_w = max(abs(v.co.x) for o in body_objects for v in o.data.vertices if not (-2.0 < v.co.y < -1.4
                                                                                           and v.co.z > 3.4))
    r4 = lambda v: [round(c, 4) for c in v]     # noqa: E731
    manifest = {
        "unit": "stud",
        "blender_axes": {"up": "+Z", "front": "-Y", "driver_side": "+X"},
        "gltf_axes": {"up": "+Y", "front": "+Z", "note": "exported with export_yup=True: glTF (x, y, z) = Blender (x, z, -y)"},
        "origin": "ground centre (wheel contact plane at Z = 0)",
        "body": {
            "file": "CarBody.glb",
            "bounds_min": r4(b_lo), "bounds_max": r4(b_hi), "size_xyz": r4(b_hi - b_lo),
            "width_without_mirrors": round(2.0 * shell_half_w, 4),
            "ground_clearance": round(b_lo.z, 4),
            "triangles": sum(b_tris.values()), "triangle_budget": BODY_TRI_BUDGET,
            "roles": b_tris, "objects": [o.name for o in body_objects],
            "glb_check": body_glb,
        },
        "wheel": {
            "file": "CarWheel.glb", "axle": "X", "radius": WHEEL_R, "width": 2.0 * WHEEL_HALF_W,
            "bounds_min": r4(w_lo), "bounds_max": r4(w_hi),
            "triangles": sum(w_tris.values()), "triangle_budget": WHEEL_TRI_BUDGET,
            "roles": w_tris, "objects": [o.name for o in wheel_objects],
            "symmetric": True, "glb_check": wheel_glb,
        },
        "wheel_positions": {
            "FL": [WHEEL_X, FRONT_Y, WHEEL_Z], "FR": [-WHEEL_X, FRONT_Y, WHEEL_Z],
            "RL": [WHEEL_X, REAR_Y, WHEEL_Z], "RR": [-WHEEL_X, REAR_Y, WHEEL_Z],
        },
        "wheelbase": REAR_Y - FRONT_Y, "track": 2.0 * WHEEL_X,
        "arch_clearance": {
            "steer_deg": STEER_DEG, "travel": TRAVEL, "min_gap_front": clearance["front"],
            "min_gap_rear": clearance["rear"],
            "note": "smallest body-to-wheel distance over steer +/-30 deg (front) x travel +/-0.5, measured on the mesh",
        },
        "seats": {"driver": [1.35, 0.6, 2.28], "passenger": [-1.35, 0.6, 2.28],
                  "note": "top centre of each seat cushion (Blender axes); cabin floor is at Z = 1.3"},
        "lights": {"headlights": [[2.3, -7.47, 2.42], [-2.3, -7.47, 2.42]],
                   "taillights": [[1.95, 7.385, 2.58], [-1.95, 7.385, 2.58]]},
        "materials": {role: {"rgb": list(st["rgb"]), **({"alpha": st["alpha"]} if "alpha" in st else {}),
                             **({"emissive": True} if "emission" in st else {})} for role, st in ROLES.items()},
    }
    MANIFEST_PATH.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8", newline="\n")

    # Preview-only data from here on; both GLBs are already written.
    _stage, cameras = build_stage(scene, wheel_objects, b_lo, b_hi)
    wheel_coll.hide_render = True          # the wheel master sits at the origin (inside the body): instances render
    wheel_coll.hide_viewport = True
    scene.camera = cameras["car_front34"]
    scene.render.filepath = "//../renders/car_front34.png"
    save_blend()
    if "--skip-render" not in args:
        render_all(scene, cameras)

    log(f"body  bounds {r4(b_lo)} .. {r4(b_hi)}  size {r4(b_hi - b_lo)}  (shell width {2 * shell_half_w:.3f})")
    log(f"body  triangles {sum(b_tris.values())}: {b_tris}")
    log(f"wheel bounds {r4(w_lo)} .. {r4(w_hi)}  triangles {sum(w_tris.values())}: {w_tris}")
    log(f"arch clearance {clearance}")
    log(f"sha256 body {body_glb['sha256'][:16]}  wheel {wheel_glb['sha256'][:16]}")
    log(f"wrote {EXPORT_DIR}, {BLEND_PATH}, {RENDER_DIR}")


if __name__ == "__main__":
    main()
