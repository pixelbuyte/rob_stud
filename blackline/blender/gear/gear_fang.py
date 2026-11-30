"""Crimson Fang (melee_crimson_fang.png). A long claw blade, a fictional cosmetic melee item.

A sweeping claw blade curving down to the tip at the front (-Y), with the edge on the inner (lower) curve and three
swept fins on the spine. It has an angular bolster, an armoured top plate with a small fin, and a handle whose rear
end curls down and forward into a hook (karambit-style). Glow (red in Standard): "///" bars on the top plate on both
faces and a thin accent along the grind line.
Origin = Grip = centre of the handle. Length 1.20 studs (karambit class, 0.9-1.2).
Tiers per the sheet: Standard (crimson), Rare (blue-violet), Premium (gold), Animated (magenta).
"""
from gear_lib import Decal, Part, Sheet, hexc


def bez(p0, p1, p2, n):
    out = []
    for k in range(n + 1):
        t = k / n
        a, b, c = (1 - t) ** 2, 2 * (1 - t) * t, t * t
        out.append((a * p0[0] + b * p1[0] + c * p2[0], a * p0[1] + b * p1[1] + c * p2[1]))
    return out


ID = "crimson_fang"
N = 10
TIP = (-0.860, -0.300)
SPINE = bez((-0.130, 0.080), (-0.560, 0.125), TIP, N)
EDGE = bez((-0.130, -0.050), (-0.480, -0.020), TIP, N)
GRIND = [(s[0] + (e[0] - s[0]) * 0.60, s[1] + (e[1] - s[1]) * 0.60) for s, e in zip(SPINE, EDGE)]
GRIND[-1] = TIP


def build():
    body = Part("Body", bevel=0.006, bevel_segments=2, smooth_angle=30)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- blade: flat (spine side) in two polys + grind strip to the inner edge, thinning toward the tip
    sh = Sheet()
    h = N // 2
    sh.poly(SPINE[:h + 1] + GRIND[h::-1], "blade")
    sh.poly(SPINE[h:-1] + [TIP] + GRIND[-2:h - 1:-1], "blade")
    sh.strip(GRIND, EDGE, "edge")
    thick = {}
    for i in range(N + 1):
        t = i / N
        thick[SPINE[i]] = 0.026 * (1 - 0.65 * t)
        thick[GRIND[i]] = 0.022 * (1 - 0.65 * t)
        thick[EDGE[i]] = 0.004
    thick[TIP] = 0.003

    def half(u, v):
        best, bd = 0.02, 1e9
        for (pu, pv), hh in thick.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = hh, d
        return best
    body.solid(sh, "YZ", half)

    # --- three swept fins on the spine (pointing back and up)
    for i, ln in ((2, 0.085), (4, 0.100), (6, 0.080)):
        a, b = SPINE[i - 1], SPINE[i + 1]
        m = SPINE[i]
        apex = (m[0] + ln * 0.85, m[1] + ln * 0.75)
        body.poly_solid([a, b, apex], "YZ", 0.010, "fin")

    # --- bolster, handle core, armoured top plate (+ fin), hooked rear
    body.poly_solid([(-0.100, 0.098), (-0.165, 0.092), (-0.195, 0.040), (-0.185, -0.062), (-0.145, -0.078),
                     (-0.100, -0.064)], "YZ", 0.050, "plate")
    body.poly_solid([(-0.140, 0.085), (0.000, 0.080), (0.210, 0.062), (0.215, -0.035), (0.110, -0.055),
                     (0.000, -0.050), (-0.100, -0.060), (-0.140, -0.055)], "YZ", 0.040, "handle")
    body.poly_solid([(-0.120, 0.112), (0.100, 0.104), (0.165, 0.076), (0.120, 0.048), (-0.090, 0.048)], "YZ", 0.046,
                    "plate")
    body.poly_solid([(0.020, 0.100), (0.100, 0.098), (0.150, 0.170)], "YZ", 0.012, "fin")
    body.poly_solid([(0.190, 0.064), (0.290, 0.050), (0.340, -0.030), (0.330, -0.130), (0.275, -0.200),
                     (0.200, -0.215), (0.238, -0.160), (0.268, -0.095), (0.262, -0.040), (0.200, -0.030)], "YZ",
                    0.036, "hook")

    # --- glow: /// on the top plate (both faces) + accent stroke along the grind line
    for s in (1, -1):
        xp = s * (0.046 + 0.0012)
        for k in range(3):
            y0 = -0.080 + k * 0.036
            glow.poly_solid([(y0, 0.056), (y0 + 0.016, 0.056), (y0 + 0.038, 0.098), (y0 + 0.022, 0.098)], "YZ",
                            0.0012, "glow", center=xp)
        acc_a = [(g[0], g[1] + 0.006) for g in GRIND[1:N - 1]]
        acc_b = [(g[0], g[1] + 0.012) for g in GRIND[1:N - 1]]
        ags = Sheet()
        ags.strip(acc_a, acc_b, "glow")
        glow.solid(ags, "YZ", 0.0012, center=s * (0.022 + 0.0012))

    # Shadow Dash trail: a Trail runs between these, across the blade at mid-length (widest usable point)
    k = N // 2
    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": (0.0, TIP[0], TIP[1]), "Back": (0.0, 0.0, 0.11),
               "TrailTop": (0.0, SPINE[k][0], SPINE[k][1]), "TrailBottom": (0.0, EDGE[k][0], EDGE[k][1])}
    return {"Body": body, "Glow": glow}, sockets


def _decals():
    X = [(0, 1), (0, -1)]
    d = []
    # seam under the spine bevel
    for i in range(N - 2):
        a, b = SPINE[i], SPINE[i + 1]
        d.append(Decal([(0, a[0], a[1] - 0.016), (0, b[0], b[1] - 0.016), (0, b[0], b[1] - 0.020),
                        (0, a[0], a[1] - 0.020)], X, "seam", height=-1.0, regions=["blade"]))
    # grip grooves on the handle, rivets on the bolster
    for k in range(7):
        y = -0.090 + k * 0.040
        d.append(Decal([(0, y, 0.040), (0, y + 0.008, 0.040), (0, y - 0.012, -0.045), (0, y - 0.020, -0.045)], X,
                       "groove", height=-1.0, regions=["handle"]))
    import math
    for (y, z) in ((-0.160, 0.055), (-0.165, -0.050)):
        pts = [(0, y + math.cos(a) * 0.008, z + math.sin(a) * 0.008) for a in [k * math.pi / 4 for k in range(8)]]
        d.append(Decal(pts, X, "rivet", metal=1.0, rough=0.3, height=1.0, regions=["plate"]))
    return d


def _skin(tier, blade, edge, handle, plate, fin, hook, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "handle": hexc(handle), "plate": hexc(plate), "fin": hexc(fin),
           "hook": hexc(hook), "seam": hexc("#120E10"), "groove": hexc("#0E0C0D"), "rivet": hexc("#9AA0A8")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Crimson Fang",
    "category": "melee",
    "kind": "claw",
    "reference": "melee_crimson_fang.png",
    "ref_crop": (0.465, 0.43, 0.715, 0.70),
    "budget": 2000,
    "mat_prefix": "Fang",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.30, "metal": 0.8},
        "edge": {"color": "edge", "rough": 0.20, "metal": 0.9},
        "handle": {"color": "handle", "rough": 0.80, "metal": 0.0},
        "plate": {"color": "plate", "rough": 0.40, "metal": 0.7},
        "fin": {"color": "fin", "rough": 0.35, "metal": 0.8},
        "hook": {"color": "hook", "rough": 0.40, "metal": 0.7},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#6E1418", "#E0364A", "#1C1416", "#2A2024", "#8A1A20", "#2A2024", "#FF283C"),
        _skin("rare", "#1E2A6E", "#6A8CFF", "#151722", "#22263A", "#2E3E9A", "#22263A", "#5A82FF"),
        _skin("premium", "#C9A04A", "#FFE1A0", "#2A241A", "#8A6A2A", "#D8B460", "#8A6A2A", "#FFAA3C"),
        _skin("animated", "#6A1458", "#FF5AD8", "#1E121C", "#2E1A2A", "#9A1A80", "#2E1A2A", "#FF3CDC",
              animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "plate", "accent": "edge"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.15, 0.35),
    "hero_up": (0.0, 0.0, 1.0),
    "rig_extra": {"shadowDash": {"ability": "Shadow Dash", "trail": ["TrailTop", "TrailBottom"], "glowPart": "Glow"}},
    "notes": "Melee claw: Body + Glow (/// bars on the top plate and the grind-line accent, both faces; Neon in "
             "Roblox, colour per skin). Animated tier = magenta base colour + \"animated\": true, as on the sheet.",
}
