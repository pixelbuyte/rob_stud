"""Obsidian Blade (melee_obsidian_blade.png for the look; power_obsidian_magma_eruption.png for the size).

A long jagged greatsword of faceted volcanic glass, a fictional cosmetic melee item. The power sheet shows it nearly as
long as the operator is tall and held in both hands, so it is modelled as a greatsword, not a short sword.
Blade along -Y; the edges are its top (+Z) and bottom (-Z); diamond cross-section (thick centre ridge, thin edges).
The outline is jagged, with notches at different stations on each edge. The crossguard's horns sweep toward the blade,
with a diamond gem on both faces. The long grip has a raised spiral wrap, and the pommel is a glowing diamond in a
metal cap.
Glow (lava orange in Standard): cracks across the blade facets on both faces (a main zig-zag crack with branches; the
game flares them for Magma Eruption), the guard gems and the pommel gem.
Origin = Grip = centre of the grip. Length 3.55 studs (the contract has no sword row; rifles are 3.0-3.4).
Tiers per the sheet: Standard (black, orange), Rare (steel blue), Premium (gold), Animated (violet).
"""
import math

from mathutils import Vector

from gear_lib import Decal, Part, Sheet, hexc

ID = "obsidian_blade"
STATIONS = [-0.40, -0.58, -0.76, -0.94, -1.12, -1.30, -1.48, -1.66, -1.84, -2.02, -2.20, -2.38, -2.56, -2.72]
TOPZ = [0.13, 0.19, 0.15, 0.21, 0.17, 0.20, 0.15, 0.19, 0.14, 0.17, 0.12, 0.14, 0.09, 0.07]
BOTZ = [-0.13, -0.16, -0.20, -0.15, -0.19, -0.14, -0.18, -0.13, -0.17, -0.12, -0.15, -0.10, -0.11, -0.05]
TIP = (-2.95, 0.0)
SHIFT = Vector((0.0, -0.06, 0.0))     # the grip centre is at y = +0.06 in the authoring coordinates below
RIDGE = [0.050 * (1 - 0.5 * i / (len(STATIONS) - 1)) for i in range(len(STATIONS))]
EDGE_HALF = 0.006
# main crack zig-zags along the blade and crosses the ridge every second segment; short branches run to the edges
CRACKS = [
    [(-0.50, 0.040), (-0.70, 0.085), (-0.90, -0.045), (-1.10, -0.090), (-1.30, 0.040), (-1.50, 0.080),
     (-1.70, -0.040), (-1.90, -0.075), (-2.10, 0.035), (-2.30, 0.060), (-2.50, -0.025), (-2.70, -0.010)],
    [(-0.70, 0.085), (-0.80, 0.140)],
    [(-1.10, -0.090), (-1.20, -0.150)],
    [(-1.50, 0.080), (-1.60, 0.140)],
    [(-1.90, -0.075), (-1.99, -0.115)],
    [(-2.30, 0.060), (-2.37, 0.105)],
]


def surf(y, z):
    """Half thickness of the faceted blade at (y, z): linear from the ridge (z = 0) to the edge."""
    ys = STATIONS + [TIP[0]]
    rs = RIDGE + [0.003]
    zt = TOPZ + [0.0005]
    zb = BOTZ + [-0.0005]
    i = max(0, min(len(ys) - 2, next((k for k in range(len(ys) - 1) if ys[k] >= y >= ys[k + 1]), len(ys) - 2)))
    t = (ys[i] - y) / (ys[i] - ys[i + 1])
    r = rs[i] + (rs[i + 1] - rs[i]) * t
    edge = (zt[i] + (zt[i + 1] - zt[i]) * t) if z >= 0 else (zb[i] + (zb[i + 1] - zb[i]) * t)
    f = min(abs(z / edge), 1.0)
    return r + (EDGE_HALF - r) * f


def crack(part, path, s, w=0.016):
    """Glow slabs along a (y, z) path on face s (+1 / -1), sitting just proud of the faceted surface."""
    pts = []
    for a, b in zip(path[:-1], path[1:]):
        pts.append(a)
        if a[1] * b[1] < 0:   # crosses the ridge: add the crossing point so the slab folds over the ridge
            tz = a[1] / (a[1] - b[1])
            pts.append((a[0] + (b[0] - a[0]) * tz, 0.0))
    pts.append(path[-1])
    for a, b in zip(pts[:-1], pts[1:]):
        dy, dz = b[0] - a[0], b[1] - a[1]
        ln = math.hypot(dy, dz) or 1.0
        ny, nz = -dz / ln * w / 2, dy / ln * w / 2
        hull = []
        for p in (a, b):
            for sg in (-1, 1):
                y, z = p[0] + sg * ny, p[1] + sg * nz
                for off in (-0.003, 0.004):      # sunk a little into the facet, a little proud of it
                    hull.append((s * (surf(y, z) + off), y, z))
        part.hull(hull, "glow")


def build():
    body = Part("Body", bevel=0.006, bevel_segments=1, smooth_angle=12)   # low smooth angle: keep facets crisp
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- blade: two strips (centre ridge -> top edge, centre ridge -> bottom edge) sharing the ridge vertices
    C = [(y, 0.0) for y in STATIONS] + [TIP]
    T = list(zip(STATIONS, TOPZ)) + [TIP]
    B = list(zip(STATIONS, BOTZ)) + [TIP]
    sh = Sheet()
    sh.strip(C, T, "blade")
    sh.strip(B, C, "blade")
    thick = {p: RIDGE[i] for i, p in enumerate(C[:-1])}
    for p in T[:-1] + B[:-1]:
        thick[p] = EDGE_HALF
    thick[TIP] = 0.003

    def half(u, v):
        best, bd = 0.02, 1e9
        for (pu, pv), h in thick.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = h, d
        return best
    body.solid(sh, "YZ", half, side_region="edge")

    # --- crossguard with horns sweeping toward the blade
    guard = [(-0.26, 0.09), (-0.30, 0.19), (-0.40, 0.29), (-0.58, 0.42), (-0.46, 0.23), (-0.42, 0.14),
             (-0.42, -0.14), (-0.46, -0.23), (-0.58, -0.42), (-0.40, -0.29), (-0.30, -0.19), (-0.26, -0.09)]
    body.poly_solid(guard, "YZ", 0.070, "guard")
    body.cyl((0, -0.26, 0), (0, -0.22, 0), 0.075, "metal", segs=8)               # grip ferrule

    # --- long grip core + raised spiral wrap (beams along a helix)
    body.cyl((0, -0.22, 0), (0, 0.34, 0), 0.055, "grip", segs=8)
    n, turns = 24, 4.0
    helix = []
    for k in range(n + 1):
        t = k / n
        a = t * turns * 2 * math.pi
        helix.append((math.cos(a) * 0.058, -0.20 + t * 0.52, math.sin(a) * 0.058))
    body.bevel_on = False
    for a, b in zip(helix[:-1], helix[1:]):
        body.beam(a, b, 0.030, 0.016, "wrap", up=(a[0], 0, a[2]))
    body.bevel_on = True

    # --- pommel cap + glowing gem
    body.cyl((0, 0.34, 0), (0, 0.40, 0), 0.072, "metal", segs=8, r1=0.060)
    glow.hull([(0, 0.39, 0), (0, 0.60, 0), (0.055, 0.48, 0), (-0.055, 0.48, 0), (0, 0.48, 0.065),
               (0, 0.48, -0.065)], "glow")

    # --- glow: guard gems (both faces) and the lava cracks (both faces)
    for s in (1, -1):
        glow.poly_solid([(-0.270, 0.0), (-0.330, 0.070), (-0.395, 0.0), (-0.330, -0.070)], "YZ", 0.005, "glow",
                        center=s * 0.072)
        for path in CRACKS:
            crack(glow, path, s)
    parts = {"Body": body, "Glow": glow}
    for p in parts.values():
        p.shift(SHIFT)
    parts["Body"].pivot = Vector((0, 0, 0))
    parts["Glow"].pivot = Vector((0, 0, 0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": tuple(Vector((0.0, TIP[0], TIP[1])) + SHIFT),
               "Back": tuple(Vector((0.0, -0.90, 0.06)) + SHIFT)}
    return parts, sockets


def _decals():
    X = [(0, 1), (0, -1)]
    d = []

    def P(y, z):
        return (0, y + SHIFT.y, z)
    # facet scratches / darker veins on the blade
    for (a, b) in (((-0.55, -0.08), (-0.80, -0.11)), ((-0.95, 0.10), (-1.25, 0.13)), ((-1.40, -0.07), (-1.65, -0.09)),
                   ((-1.75, 0.08), (-2.05, 0.10)), ((-2.15, -0.06), (-2.45, -0.04))):
        d.append(Decal([P(a[0], a[1] - 0.005), P(b[0], b[1] - 0.005), P(b[0], b[1] + 0.005), P(a[0], a[1] + 0.005)],
                       X, "vein", height=-0.8, regions=["blade"]))
    # guard grooves
    for z in (0.20, -0.20):
        d.append(Decal([P(-0.33, z - 0.006), P(-0.45, z * 1.35 - 0.006), P(-0.45, z * 1.35 + 0.006),
                        P(-0.33, z + 0.006)], X, "groove", height=-1.0, regions=["guard"]))
    return d


def _skin(tier, blade, edge, guard, grip, wrap, metal, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "guard": hexc(guard), "grip": hexc(grip), "wrap": hexc(wrap),
           "metal": hexc(metal), "vein": hexc(blade) * 0.7, "groove": hexc("#101012")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Obsidian Blade",
    "category": "melee",
    "kind": "greatsword",
    "reference": "melee_obsidian_blade.png",
    "ref_crop": (0.55, 0.52, 0.67, 0.91),
    "budget": 2000,
    "mat_prefix": "Obsidian",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.18, "metal": 0.35},
        "edge": {"color": "edge", "rough": 0.15, "metal": 0.5},
        "guard": {"color": "guard", "rough": 0.35, "metal": 0.7},
        "grip": {"color": "grip", "rough": 0.80, "metal": 0.0},
        "wrap": {"color": "wrap", "rough": 0.55, "metal": 0.4},
        "metal": {"color": "metal", "rough": 0.35, "metal": 0.9},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#1E1C22", "#3A3640", "#2A2730", "#16151A", "#2E2B33", "#4A4650", "#FF6E1E"),
        _skin("rare", "#1C2433", "#4A6E9A", "#23324A", "#14181F", "#2E3A4E", "#5A6A80", "#3C96FF"),
        _skin("premium", "#B88A3A", "#E8C878", "#8A6A2A", "#1E1A14", "#C9A04A", "#D8B460", "#FFBE5A"),
        _skin("animated", "#2A2038", "#5A4A78", "#30254A", "#17131F", "#3A2D55", "#5A4A70", "#B05AFF",
              animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "guard", "accent": "edge"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.25, 0.50),
    "hero_up": (0.0, -0.45, 1.0),
    "glow_strength": 3.0,
    "rig_extra": {"magma": {"ability": "Magma Eruption", "socket": "Tip", "flarePart": "Glow"}},
    "notes": "Melee greatsword: Body + Glow (lava cracks on the blade facets, guard gems, pommel gem; Neon in Roblox, "
             "colour per skin; flare it for Magma Eruption). Faceted diamond-section blade, 3.55 studs long as on the "
             "power sheet (no contract row for swords). Tip = blade tip.",
}
