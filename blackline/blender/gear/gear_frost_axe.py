"""Frost Axe (melee_frost_axe.png). One-handed crescent axe, a fictional cosmetic melee item.

Haft along Y with the head at the front (-Y). The crescent bit hangs below the head (-Z, the cutting side, like the
knives' edges) with an upper horn forward and a lower horn swept back toward the hand. A short spike sits on the back
of the head (+Z) and a point on its front. A star emblem is set into the socket on both faces. The grip is wrapped
with raised bands and metal collars, and there is a diamond gem under a pommel cap. Ice shards float along the back of
the blade, as in the sheet's "exterior meshes" stage.
Origin = Grip = centre of the wrapped grip.
Parts:
  * Body: everything solid.
  * Glow: ONLY the icy strip along the cutting edge, on both faces and wrapping the edge. It is a separate part so the
    game can flare it during the special slam (owner request).
  * Crystal: other emissive ice (star emblems, pommel gem, floating shards). It stays lit and does not flare.
Sockets: Grip, Tip (furthest point of the cutting edge, for hit traces), ImpactPoint (centre of the axe head, for the
~18-stud slam), Back.
Length 1.514 studs. The contract has no axe row; this is chosen from the sheet's third-person panel.
"""
import math

from gear_lib import Decal, Part, Sheet, hexc


def bez(p0, p1, p2, n):
    out = []
    for k in range(n + 1):
        t = k / n
        a, b, c = (1 - t) ** 2, 2 * (1 - t) * t, t * t
        out.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))
    return out


ID = "frost_axe"
HEAD_Y = -0.68                       # centre of the head socket
S1, S2 = (-0.600, -0.080), (-0.760, -0.080)
U, L = (-0.985, 0.105), (-0.490, -0.470)
N = 12
TOP = bez(S2, (-0.900, -0.075), U, 4)          # socket front-bottom -> upper horn (curls up past the head)
EDGE = bez(U, (-1.120, -0.330), L, N)           # cutting edge: upper horn -> lower horn
BACK = bez(L, (-0.585, -0.300), S1, 4)          # concave beard back to the socket
C = (-0.730, -0.230)
GRIND = [(e[0] + (C[0] - e[0]) * 0.20, e[1] + (C[1] - e[1]) * 0.20) for e in EDGE]
EDGE_MID = EDGE[N // 2]


def build():
    body = Part("Body", bevel=0.007, bevel_segments=1, smooth_angle=32)
    glow = Part("Glow", glow=True, smooth_angle=50)
    cry = Part("Crystal", glow=True, smooth_angle=10)

    # --- crescent bit: flat body + grind band to the edge
    sh = Sheet()
    sh.poly([S1] + TOP + GRIND + [L] + BACK[1:-1], "blade")
    sh.strip(GRIND, EDGE, "edge")
    thick = {S1: 0.032, S2: 0.032}
    for p in TOP[1:-1] + BACK[1:-1]:
        thick[p] = 0.026
    for p in GRIND:
        thick[p] = 0.018
    for p in EDGE:
        thick[p] = 0.005
    thick[U] = thick[L] = 0.004

    def half(u, v):
        best, bd = 0.02, 1e9
        for (pu, pv), h in thick.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = h, d
        return best
    body.solid(sh, "YZ", half)

    # --- head socket block, front point, back spike
    body.hull([(x, y, z) for x in (-0.062, 0.062) for y in (-0.585, -0.775) for z in (-0.095, 0.095)] +
              [(x, y, 0.0) for x in (-0.05, 0.05) for y in (-0.57, -0.79)], "metal")
    body.hull([(x, -0.775, z) for x in (-0.05, 0.05) for z in (-0.07, 0.07)] + [(0, -0.885, 0.0)], "metal")
    body.poly_solid([(-0.605, 0.090), (-0.765, 0.090), (-0.715, 0.165), (-0.680, 0.285), (-0.640, 0.160)], "YZ",
                    0.026, "metal")

    # --- haft, wrap bands, collars, pommel cap
    body.cyl((0, -0.585, 0), (0, 0.30, 0), 0.040, "haft", segs=8)
    for y in (-0.205, -0.105, -0.005, 0.095, 0.195):
        body.cyl((0, y - 0.018, 0), (0, y + 0.018, 0), 0.047, "wrap", segs=8)
    for (y0, y1, r) in ((-0.320, -0.285, 0.052), (-0.600, -0.565, 0.055), (0.285, 0.325, 0.054)):
        body.cyl((0, y0, 0), (0, y1, 0), r, "collar", segs=8)
    body.cyl((0, 0.325, 0), (0, 0.375, 0), 0.050, "metal", segs=8, r1=0.030)

    # --- glow: icy strip along the cutting edge, wrapping it (slightly proud of both faces)
    inner = [(e[0] + (g[0] - e[0]) * 0.85, e[1] + (g[1] - e[1]) * 0.85) for e, g in zip(EDGE, GRIND)]
    gs = Sheet()
    gs.strip(inner[1:-1], EDGE[1:-1], "glow")
    gth = {p: 0.0075 for p in EDGE}
    gth.update({p: 0.0185 for p in inner})

    def ghalf(u, v):
        best, bd = 0.01, 1e9
        for (pu, pv), h in gth.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = h, d
        return best
    glow.solid(gs, "YZ", ghalf)

    # --- crystal: star emblems on both faces of the socket, pommel gem, floating shards behind the blade
    star = []
    for k in range(16):
        a = math.pi / 2 + k * math.pi / 8
        r = 0.075 if k % 2 == 0 else 0.030
        if k % 4 == 2:
            r = 0.050
        star.append((HEAD_Y + math.cos(a) * r, math.sin(a) * r))
    for s in (1, -1):
        cry.poly_solid(star, "YZ", 0.004, "glow", center=s * 0.066)
    cry.hull([(0, 0.375, 0), (0, 0.505, 0)] + [(dx, 0.430, dz) for (dx, dz) in
                                              ((0.034, 0), (-0.034, 0), (0, 0.034), (0, -0.034))], "glow")
    for (y, z, ln, ang) in ((-0.555, -0.420, 0.085, -50), (-0.505, -0.300, 0.065, -35), (-0.880, 0.120, 0.075, 35),
                            (-0.960, -0.050, 0.060, 10)):
        a = math.radians(ang)
        dy, dz = math.cos(a) * ln / 2, math.sin(a) * ln / 2     # half-length along the shard
        w = ln * 0.22
        ny, nz = -math.sin(a) * w, math.cos(a) * w               # across the shard, in the YZ plane
        cry.hull([(0, y - dy, z - dz), (0, y + dy, z + dz), (0, y + ny, z + nz), (0, y - ny, z - nz),
                  (w * 0.6, y, z), (-w * 0.6, y, z)], "glow")

    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": (0.0, EDGE_MID[0], EDGE_MID[1]),
               "ImpactPoint": (0.0, HEAD_Y, -0.05), "Back": (0.0, 0.10, 0.05)}
    return {"Body": body, "Glow": glow, "Crystal": cry}, sockets


def _decals():
    X = [(0, 1), (0, -1)]
    d = []
    # ice veins on the blade flat (darker cracks)
    for (a, b) in (((-0.70, -0.12), (-0.80, -0.26)), ((-0.80, -0.26), (-0.86, -0.36)), ((-0.68, -0.20), (-0.62, -0.34)),
                   ((-0.76, -0.18), (-0.90, -0.14)), ((-0.84, -0.30), (-0.76, -0.40))):
        n = (-(b[1] - a[1]), b[0] - a[0])
        ln = math.hypot(*n)
        n = (n[0] / ln * 0.004, n[1] / ln * 0.004)
        d.append(Decal([(0, a[0] + n[0], a[1] + n[1]), (0, b[0] + n[0], b[1] + n[1]), (0, b[0] - n[0], b[1] - n[1]),
                        (0, a[0] - n[0], a[1] - n[1])], X, "vein", height=-0.8, regions=["blade"]))
    # panel grooves on the socket block
    for z in (-0.06, 0.06):
        d.append(Decal([(0, -0.59, z), (0, -0.77, z), (0, -0.77, z + 0.004), (0, -0.59, z + 0.004)], X, "groove",
                       height=-1.0, regions=["metal"]))
    return d


def _skin(tier, blade, edge, metal, haft, wrap, collar, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "metal": hexc(metal), "haft": hexc(haft), "wrap": hexc(wrap),
           "collar": hexc(collar), "vein": hexc(blade) * 0.72, "groove": hexc("#141518")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Frost Axe",
    "category": "melee",
    "kind": "axe",
    "reference": "melee_frost_axe.png",
    "ref_crop": (0.50, 0.44, 0.60, 0.71),
    "budget": 2000,
    "mat_prefix": "FrostAxe",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.20, "metal": 0.15},
        "edge": {"color": "edge", "rough": 0.12, "metal": 0.2},
        "metal": {"color": "metal", "rough": 0.40, "metal": 0.85},
        "haft": {"color": "haft", "rough": 0.70, "metal": 0.1},
        "wrap": {"color": "wrap", "rough": 0.60, "metal": 0.1},
        "collar": {"color": "collar", "rough": 0.30, "metal": 0.95},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#7FC4EA", "#D8F2FF", "#3A3F47", "#2B2D31", "#3F7FB5", "#8A9098", "#7AD8FF"),
        _skin("rare", "#B79AE8", "#EDE2FF", "#3A3647", "#2B2A31", "#7A5CC0", "#9A90AE", "#B47AFF"),
        _skin("premium", "#A9DDF4", "#E8F8FF", "#C9A04A", "#2E2A24", "#C9A04A", "#E0C27A", "#FFD27A"),
        _skin("animated", "#8ACDF0", "#E2F6FF", "#3A3F47", "#2B2D31", "#4C93C9", "#8A9098", "#6FE0FF",
              animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "metal", "accent": "wrap"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.30, 0.45),
    "hero_up": (0.0, -0.35, 1.0),
    "hero_dist": 2.0,
    "glow_strength": 3.0,
    "rig_extra": {
        "slam": {"socket": "ImpactPoint", "radiusStuds": 18, "flarePart": "Glow"},
        "crystal": {"part": "Crystal", "note": "always-on ice glow (emblems, gem, shards); does not flare"},
    },
    "notes": "Melee axe: Body + Glow + Crystal. Glow is ONLY the icy strip along the cutting edge (flare it for the "
             "slam). Crystal is the always-on ice (star emblems, pommel gem, floating shards); colour it from the same "
             "glowColor. ImpactPoint = centre of the head for the ~18-stud slam. Tip = furthest point of the cutting "
             "edge. Length 1.514 studs (no contract row for axes).",
}
