"""Raven Blade (melee_raven_blade_stages.jpg, stages 1-8; the sheet is only 512 x 286, so proportions are approximate).

Fixed-blade combat knife: a spear-drop blade with a long fuller and a short false edge on the spine near the tip, an
angular guard with a finger hook and a rivet, a rubber handle with finger grooves and raised ribs, and a pommel cap
with a lanyard hole. Front = tip = -Y. Origin = Grip = centre of the handle.
Glow: a thin inlay strip inside the fuller on both faces. Standard keeps it a dim cool white. The Animated tier turns
it orange, plus an orange edge colour, matching the sheet's "animated FX" variant, which glows orange along the edge.
Tiers per stage 6: Standard graphite, Rare charcoal, Premium desert, Animated (orange FX).
"""
from gear_lib import Decal, Part, Sheet, circle_pts, hexc

ID = "raven_blade"

ROOT = -0.205
TIP = (-0.810, -0.005)
SPINE = [(ROOT, 0.050), (-0.40, 0.050), (-0.57, 0.046), (-0.66, 0.031), (-0.74, 0.013), TIP]
EDGE = [(ROOT, -0.080), (-0.40, -0.082), (-0.57, -0.078), (-0.66, -0.062), (-0.74, -0.036), TIP]
GRIND = [(ROOT, -0.036), (-0.40, -0.038), (-0.57, -0.034), (-0.66, -0.024), (-0.74, -0.010), TIP]
FALSE = (-0.57, 0.030)          # where the false-edge grind starts on the flat


def build():
    body = Part("Body", bevel=0.006, bevel_segments=2, smooth_angle=32)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- blade: flat (spine to grind line) + grind strip down to the edge; spine thins toward the tip (false edge)
    sh = Sheet()
    sh.poly(SPINE[:3] + [FALSE] + GRIND[2::-1], "blade")
    sh.poly([SPINE[2], SPINE[3], SPINE[4], TIP, GRIND[4], GRIND[3], GRIND[2], FALSE], "blade")
    sh.strip(GRIND, EDGE, "edge")
    thick = {}
    for p in SPINE[:3] + GRIND[:3] + [FALSE]:
        thick[p] = 0.022
    for p in SPINE[3:5]:
        thick[p] = 0.007          # false edge
    for p in GRIND[3:5]:
        thick[p] = 0.016
    for p in EDGE:
        thick[p] = 0.004
    thick[TIP] = 0.003

    def half(u, v):
        best, bd = 0.02, 1e9
        for (pu, pv), h in thick.items():
            d = (pu - u) ** 2 + (pv - v) ** 2
            if d < bd:
                best, bd = h, d
        return best
    body.solid(sh, "YZ", half)

    # --- angular guard with a finger hook below the handle
    guard = [(-0.160, 0.074), (-0.212, 0.068), (-0.226, 0.010), (-0.218, -0.112), (-0.192, -0.132), (-0.165, -0.104),
             (-0.160, -0.080)]
    body.poly_solid(guard, "YZ", 0.046, "guard")

    # --- handle core with finger grooves on the underside
    hnd = [(-0.162, 0.060), (0.100, 0.064), (0.290, 0.068), (0.335, 0.058), (0.335, -0.046), (0.300, -0.062),
           (0.230, -0.058), (0.175, -0.070), (0.115, -0.060), (0.055, -0.072), (-0.005, -0.060), (-0.065, -0.074),
           (-0.125, -0.062), (-0.162, -0.078)]
    body.poly_solid(hnd, "YZ", 0.040, "handle")
    # raised grip ribs (separate shells, slightly proud of the core)
    for y in (-0.090, 0.010, 0.110, 0.210):
        rib = [(y, 0.068), (y + 0.028, 0.070), (y + 0.028, -0.066), (y, -0.068)]
        body.poly_solid(rib, "YZ", 0.044, "rib")
    # pommel cap
    pom = [(0.325, 0.072), (0.372, 0.058), (0.386, 0.010), (0.380, -0.040), (0.350, -0.066), (0.325, -0.058)]
    body.poly_solid(pom, "YZ", 0.044, "pommel")

    # --- glow: thin inlay inside the fuller, both faces
    for s in (1, -1):
        strip = [(-0.270, 0.0135), (-0.545, 0.0135), (-0.555, 0.0165), (-0.545, 0.0195), (-0.270, 0.0195)]
        glow.poly_solid(strip, "YZ", 0.0012, "glow", center=s * (0.022 + 0.0006))

    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": (0.0, TIP[0], TIP[1]), "Back": (0.0, 0.10, 0.07)}
    return {"Body": body, "Glow": glow}, sockets


def _decals():
    X = [(0, 1), (0, -1)]
    d = []
    # fuller groove (long, rounded ends)
    d.append(Decal([(0, -0.262, 0.006), (0, -0.560, 0.006), (0, -0.578, 0.0165), (0, -0.560, 0.027),
                    (0, -0.262, 0.027), (0, -0.252, 0.0165)], X, "fuller", height=-1.0, regions=["blade"]))
    # seam between the flat and the grind
    for a, b in zip(GRIND[:-2], GRIND[1:-1]):
        d.append(Decal([(0, a[0], a[1] + 0.002), (0, b[0], b[1] + 0.002), (0, b[0], b[1] + 0.005),
                        (0, a[0], a[1] + 0.005)], X, "seam", height=-0.6, regions=["blade"]))
    # guard rivet and pommel lanyard hole
    for (y, z, r, col, h, reg) in ((-0.193, 0.030, 0.011, "rivet", 1.0, "guard"),
                                   (0.355, 0.000, 0.016, "hole", -1.0, "pommel")):
        d.append(Decal([(0, y + p[0] - 0.0, p[1]) for p in circle_pts(0, z, r, 10)], X, col, height=h,
                       metal=1.0 if col == "rivet" else None, rough=0.3 if col == "rivet" else None, regions=[reg]))
    # grip texture between the ribs: small diagonal grooves
    for k in range(10):
        y = -0.150 + k * 0.045
        d.append(Decal([(0, y, 0.045), (0, y + 0.006, 0.045), (0, y - 0.010, -0.045), (0, y - 0.016, -0.045)], X,
                       "groove", height=-1.0, regions=["handle"]))
    return d


def _skin(tier, blade, edge, guard, handle, rib, glow, animated=False):
    pal = {"blade": hexc(blade), "edge": hexc(edge), "guard": hexc(guard), "handle": hexc(handle), "rib": hexc(rib),
           "pommel": hexc(guard), "fuller": hexc(blade) * 0.78, "seam": hexc("#141518"), "groove": hexc("#101113"),
           "rivet": hexc("#9AA0A8"), "hole": hexc("#0B0B0C")}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Raven Blade",
    "category": "melee",
    "kind": "knife",
    "reference": "melee_raven_blade_stages.jpg",
    "ref_crop": (0.75, 0.08, 1.0, 0.50),
    "budget": 2000,
    "mat_prefix": "Raven",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "blade": {"color": "blade", "rough": 0.38, "metal": 0.85},
        "edge": {"color": "edge", "rough": 0.22, "metal": 1.0},
        "guard": {"color": "guard", "rough": 0.45, "metal": 0.75},
        "handle": {"color": "handle", "rough": 0.85, "metal": 0.0},
        "rib": {"color": "rib", "rough": 0.75, "metal": 0.0},
        "pommel": {"color": "pommel", "rough": 0.45, "metal": 0.75},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#4A4E55", "#A9AEB5", "#2B2D31", "#1C1D20", "#26282C", "#C8CED6"),
        _skin("rare", "#2C2E32", "#8C9198", "#1E1F22", "#3A3C40", "#2A2B2E", "#A0AAB9"),
        _skin("premium", "#C8A97A", "#E3D2B0", "#8F7350", "#B39466", "#9E8158", "#FFAA3C"),
        _skin("animated", "#2A2B2F", "#FF8A2A", "#1E1F22", "#2E2620", "#2A2B2E", "#FF7A1A", animated=True),
    ],
    "palette_keys": {"primary": "blade", "secondary": "handle", "accent": "edge"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, 0.25, 0.50),
    "hero_up": (0.0, -0.45, 1.0),
    "notes": "Melee: Body + Glow. Glow = thin inlay in the fuller on both faces (Neon in Roblox, colour per skin; dim "
             "in Standard). Animated tier = dark blade with an orange edge colour plus \"animated\": true, as drawn on "
             "the sheet; the code should pulse the glow.",
}
