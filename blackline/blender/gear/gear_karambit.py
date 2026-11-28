"""Phantom Karambit (melee_phantom_karambit.png, stages sheet melee_phantom_karambit_stages_v1.jpg).

Claw blade hooking down to the tip (front, -Y), edge on the inner (concave) curve, angular bolster, handle with an
armoured top panel (/// + triangle), thick finger ring at the back. Origin = centre of the handle (Grip).
Glow (violet in the Standard tier): ring inner band, /// marks, triangle, grind-line accent on both faces.
"""
import math

from gear_lib import Decal, Part, Sheet, circle_pts, hexc

ID = "phantom_karambit"


def bez(p0, p1, p2, n):
    out = []
    for k in range(n + 1):
        t = k / n
        a = (1 - t) ** 2
        b = 2 * (1 - t) * t
        c = t * t
        out.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))
    return out


N = 9
# Deep claw: the tip drops well below the handle and curls slightly back toward it, as on the sheet.
TIP = (-0.560, -0.420)
SPINE = bez((-0.150, 0.070), (-0.640, 0.140), TIP, N)          # outer (convex) curve
EDGE = bez((-0.150, -0.045), (-0.440, -0.010), TIP, N)         # inner (concave) cutting edge
GRIND = [(s[0] + (e[0] - s[0]) * 0.58, s[1] + (e[1] - s[1]) * 0.58) for s, e in zip(SPINE, EDGE)]
GRIND[-1] = TIP
RING_C = (0.300, -0.010)
RING_RO, RING_RI = 0.118, 0.074


def build():
    body = Part("Body", bevel=0.006, bevel_segments=2, smooth_angle=32)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- blade: flat (spine side) + grind strip to the inner edge, thinning toward the tip
    sh = Sheet()
    flat = SPINE[:-1] + [TIP] + GRIND[-2::-1]
    sh.poly(SPINE[:N // 2 + 1] + GRIND[N // 2::-1], "blade")
    sh.poly(SPINE[N // 2:-1] + [TIP] + GRIND[-2:N // 2 - 1:-1], "blade")
    sh.strip(GRIND, EDGE, "edge")
    thick = {}
    for i in range(N + 1):
        t = i / N
        thick[SPINE[i]] = 0.024 * (1 - 0.65 * t)
        thick[GRIND[i]] = 0.022 * (1 - 0.65 * t)
        thick[EDGE[i]] = 0.004
    thick[TIP] = 0.003

    def half(u, v):
        best, bd = 0.02, 1e9
        for (pu, pv), h in thick.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = h, d
        return best
    body.solid(sh, "YZ", half)

    # --- bolster (angular block over the blade root)
    bol = [(-0.120, 0.095), (-0.185, 0.090), (-0.215, 0.050), (-0.205, -0.065), (-0.160, -0.085), (-0.120, -0.075)]
    body.poly_solid(bol, "YZ", 0.050, "panel")

    # --- handle core (slightly drooping toward the ring)
    hnd = [(-0.125, 0.064), (0.060, 0.066), (0.200, 0.052), (0.220, -0.040), (0.120, -0.070), (0.030, -0.058),
           (-0.060, -0.072), (-0.125, -0.066)]
    body.poly_solid(hnd, "YZ", 0.040, "handle")
    # armoured top panel (separate shell, the sheet's raised /// plate)
    top = [(-0.110, 0.100), (0.080, 0.096), (0.150, 0.072), (0.130, 0.040), (-0.090, 0.040), (-0.125, 0.060)]
    body.poly_solid(top, "YZ", 0.047, "panel")
    # side scale plates
    sp = [(-0.100, 0.030), (0.120, 0.034), (0.165, -0.010), (0.110, -0.050), (-0.090, -0.054)]
    body.poly_solid(sp, "YZ", 0.046, "plate")

    # --- finger ring (thick, slightly faceted)
    rs = Sheet()
    rs.ring(circle_pts(RING_C[0], RING_C[1], RING_RO, 20), circle_pts(RING_C[0], RING_C[1], RING_RI, 20), "ring")
    body.solid(rs, "YZ", 0.050)
    parts = {"Body": body}

    # --- glow: inner ring band, /// on the top panel and side plates, triangle, grind accent
    gr = Sheet()
    gr.ring(circle_pts(RING_C[0], RING_C[1], RING_RI + 0.004, 20), circle_pts(RING_C[0], RING_C[1], RING_RI - 0.006, 20),
            "glow")
    glow.solid(gr, "YZ", 0.030)
    for s in (1, -1):
        xp = s * (0.047 + 0.0012)
        for k in range(3):
            y0 = -0.080 + k * 0.034
            bar = [(y0, 0.050), (y0 + 0.016, 0.050), (y0 + 0.036, 0.090), (y0 + 0.020, 0.090)]
            glow.poly_solid(bar, "YZ", 0.0012, "glow", center=xp)
        tri_o = [(0.040, 0.012), (0.090, 0.012), (0.065, -0.030)]
        tri_i = [(0.050, 0.006), (0.080, 0.006), (0.065, -0.018)]
        ts = Sheet()
        ts.ring(tri_o, tri_i, "glow")
        glow.solid(ts, "YZ", 0.0012, center=s * (0.046 + 0.0012))
        # grind accent: thin stroke just on the flat side of the grind line
        acc_a = [(g[0], g[1] + 0.006) for g in GRIND[1:N - 1]]
        acc_b = [(g[0], g[1] + 0.012) for g in GRIND[1:N - 1]]
        ags = Sheet()
        ags.strip(acc_a, acc_b, "glow")
        glow.solid(ags, "YZ", 0.0012, center=s * (0.020 + 0.0012))
    parts["Glow"] = glow

    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": (0.0, TIP[0], TIP[1]), "Back": (0.0, 0.0, 0.10)}
    return parts, sockets


def _decals():
    X = [(0, 1), (0, -1)]
    d = []
    # grip texture: diagonal grooves on the side plates
    for k in range(8):
        y = -0.08 + k * 0.028
        d.append(Decal([(0, y, 0.025), (0, y + 0.008, 0.025), (0, y - 0.02, -0.045), (0, y - 0.028, -0.045)], X,
                       "groove", height=-1.0, regions=["plate"]))
    # seam between the spine bevel and the flat
    for i in range(N - 2):
        a, b = SPINE[i], SPINE[i + 1]
        d.append(Decal([(0, a[0], a[1] - 0.016), (0, b[0], b[1] - 0.016), (0, b[0], b[1] - 0.020),
                        (0, a[0], a[1] - 0.020)], X, "seam", height=-1.0, regions=["blade"]))
    # rivets on the bolster
    for (y, z) in ((-0.165, 0.060), (-0.170, -0.050)):
        pts = [(0, y + math.cos(a) * 0.008, z + math.sin(a) * 0.008) for a in [k * math.pi / 4 for k in range(8)]]
        d.append(Decal(pts, X, "rivet", metal=1.0, rough=0.3, height=1.0, regions=["panel"]))
    return d


def _skin(tier, blade, edge, handle, panel, plate, ring, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "handle": hexc(handle), "panel": hexc(panel),
           "plate": hexc(plate), "ring": hexc(ring), "groove": hexc("#101012"), "seam": hexc("#141418"),
           "rivet": hexc("#9AA0A8")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Phantom Karambit",
    "category": "melee",
    "kind": "karambit",
    "reference": "melee_phantom_karambit.png",
    "ref_crop": (0.45, 0.37, 0.75, 0.76),
    "budget": 2000,
    "mat_prefix": "Karambit",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.36, "metal": 0.85},
        "edge": {"color": "edge", "rough": 0.22, "metal": 1.0},
        "handle": {"color": "handle", "rough": 0.80, "metal": 0.0},
        "panel": {"color": "panel", "rough": 0.42, "metal": 0.7},
        "plate": {"color": "plate", "rough": 0.70, "metal": 0.1},
        "ring": {"color": "ring", "rough": 0.45, "metal": 0.6},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#24232A", "#8E8A98", "#18171C", "#2E2D35", "#1E1D22", "#26252C", "#9B4DFF"),
        _skin("rare", "#B9BCC6", "#E2E4EA", "#2A2833", "#D2D4DA", "#3A3448", "#BFC2CA", "#7A3CFF"),
        _skin("premium", "#1E1C1A", "#D9AE4C", "#151413", "#C8962F", "#24211D", "#C8962F", "#A45CFF"),
        _skin("animated", "#2B1F42", "#B58CFF", "#1A1524", "#3A2A5C", "#231B33", "#3A2A5C", "#B46BFF",
              animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "panel", "accent": "edge"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.15, 0.35),
    "hero_up": (0.0, 0.0, 1.0),
    "notes": "Melee: Body + Glow (violet Neon in Standard). Animated skin is a violet base colour plus "
             "\"animated\": true, as drawn on the sheet. Finger ring at the back of the handle; Back socket on the "
             "top panel.",
}
