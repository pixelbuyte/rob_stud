"""Throwable gadgets: Smoke Grenade (SMOKE) and Flashbang (FLASH). Fictional game props, exterior only.

There are no reference sheets for these. They are designed from the main session's brief, in the chunky sci-fi style of
breach_charge and decoy_projector, and the brief's gadget list calls them "Smoke Canister" and "Flash Pulse".

Shared layout (canister stands on Z, front -Y):
  * Body: the canister with a chamfered bottom cap, a coloured band, a stencil on the front, a shoulder, and a chunky
    fuze head with a pin housing on the asset's left (+X).
  * Pin: the pull ring and its short rod. Origin is at the hole in the pin housing; pulled out along +X.
  * Spoon: a strap over the fuze and down the back (+Y). Origin is on its hinge at the top-back of the fuze; it flips
    off about local X (positive rotation swings its lower end away from the body).
  * Glow: a small indicator light on the front of the fuze.
Origin = Grip = centre of the canister body, where the hand closes over the spoon.
Smoke: cool grey, orange band, "SMK" stencil, ribbed armour, vent holes in the base (Vent socket).
Flash: black, white band, "FLASH" stencil, stubbier, two rings of vent holes (Core socket at the body centre).
"""
import math

from mathutils import Vector

from gear_lib import Decal, Part, hexc

# --------------------------------------------------------------------------------------------------------------------
# stencil font: strokes as rectangles on a grid of unit squares, letters 5 units tall
FONT = {
    "S": (3, [(0, 4, 3, 5), (0, 2.5, 1, 4), (0, 2, 3, 3), (2, 1, 3, 2.5), (0, 0, 3, 1)]),
    "M": (5, [(0, 0, 1, 5), (4, 0, 5, 5), (1, 3.5, 2, 4.5), (3, 3.5, 4, 4.5), (2, 2.5, 3, 3.5)]),
    "K": (3, [(0, 0, 1, 5), (1, 2, 2, 3), (2, 3, 3, 5), (2, 0, 3, 2)]),
    "F": (3, [(0, 0, 1, 5), (1, 4, 3, 5), (1, 2, 2.5, 3)]),
    "L": (3, [(0, 0, 1, 5), (1, 0, 3, 1)]),
    "A": (3, [(0, 0, 1, 4), (2, 0, 3, 4), (0.5, 4, 2.5, 5), (1, 2, 2, 3)]),
    "H": (3, [(0, 0, 1, 5), (2, 0, 3, 5), (1, 2, 2, 3)]),
}


def stencil(text, cx, cz, h, color, region, off):
    """Front-facing (-Y) stencil text centred on (cx, cz); +X is the viewer's right from the front."""
    u = h / 5.0
    total = sum(FONT[c][0] for c in text) + (len(text) - 1)
    x = cx - total * u / 2
    out = []
    for c in text:
        w, strokes = FONT[c]
        for (x0, z0, x1, z1) in strokes:
            pts = [(x + x0 * u, 0, cz - h / 2 + z0 * u), (x + x1 * u, 0, cz - h / 2 + z0 * u),
                   (x + x1 * u, 0, cz - h / 2 + z1 * u), (x + x0 * u, 0, cz - h / 2 + z1 * u)]
            out.append(Decal([tuple(Vector(p) + off) for p in pts], [(1, -1)], color, regions=[region]))
        x += (w + 1) * u
    return out


def hole(r, a, z, rr, off, region, color="hole"):
    """A round vent hole painted on a cylinder of radius r at angle a (radians) and height z."""
    p = Vector((r * math.cos(a), r * math.sin(a), z))
    t = Vector((-math.sin(a), math.cos(a), 0))
    up = Vector((0, 0, 1))
    pts = [tuple(p + t * rr * math.cos(k * math.pi / 4) + up * rr * math.sin(k * math.pi / 4) + off) for k in range(8)]
    c, s = math.cos(a), math.sin(a)
    side = (0, 1 if c > 0 else -1) if abs(c) >= abs(s) else (1, 1 if s > 0 else -1)
    return Decal(pts, [side], color, height=-1.0, regions=[region])


# --------------------------------------------------------------------------------------------------------------------
def fuze_parts(top_z, body_r, glow):
    """Fuze head on Body + Pin + Spoon. Returns (fuze geometry callback, pin Part, spoon Part, pin hole)."""
    hole_p = Vector((0.092, 0.0, top_z + 0.045))
    hinge = Vector((0.0, 0.072, top_z + 0.082))

    def fuze(body):
        body.cyl((0, 0, top_z), (0, 0, top_z + 0.075), 0.075, "metal", segs=10)
        body.cyl((0, 0, top_z + 0.075), (0, 0, top_z + 0.088), 0.060, "frame", segs=10, r1=0.045)
        body.cbox((0.068, 0.0, top_z + 0.045), (0.048, 0.056, 0.056), "frame")    # pin housing (+X)
        body.cbox((0.0, 0.066, top_z + 0.070), (0.07, 0.02, 0.03), "frame")       # spoon hinge lug (+Y)

    pin = Part("Pin", pivot=tuple(hole_p), bevel=0.0, smooth_angle=40)
    pin.cyl(tuple(hole_p + Vector((-0.012, 0, 0))), tuple(hole_p + Vector((0.016, 0, 0))), 0.009, "ring", segs=6)
    rc = hole_p + Vector((0.050, 0.0, -0.030))
    pin.ring_solid(tuple(rc), 0.044, 0.031, 0.006, "ring", segs=12, plane="XZ")

    spoon = Part("Spoon", pivot=tuple(hinge), bevel=0.0, smooth_angle=30)
    yb = body_r + 0.016
    zt = top_z + 0.092
    spoon.beam((0, -0.035, zt), (0, 0.092, zt), 0.062, 0.014, "spoon")
    spoon.beam((0, 0.088, zt), (0, yb, top_z + 0.030), 0.062, 0.014, "spoon", up=(0, 1, 0))
    spoon.beam((0, yb, top_z + 0.034), (0, yb + 0.004, top_z - 0.27), 0.058, 0.014, "spoon", up=(0, 1, 0))

    glow.cbox((0.0, -0.077, top_z + 0.040), (0.030, 0.008, 0.018), "glow")
    return fuze, pin, spoon, hole_p, hinge


def finish(parts, grip_local, extra_sockets):
    off = -grip_local
    for p in parts.values():
        p.shift(off)
    for static in ("Body", "Glow"):
        parts[static].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0)}
    for k, v in extra_sockets.items():
        sockets[k] = tuple(Vector(v) + off)
    return parts, sockets


# ===================================================================================================================
# Smoke grenade
S_R, S_TOP = 0.135, 0.45
S_GRIP = Vector((0.0, 0.0, 0.24))


def build_smoke():
    body = Part("Body", bevel=0.008, bevel_segments=1, smooth_angle=34)
    glow = Part("Glow", glow=True, smooth_angle=60)
    body.cyl((0, 0, 0.040), (0, 0, S_TOP - 0.03), S_R, "shell", segs=14)
    body.cyl((0, 0, 0.0), (0, 0, 0.050), S_R + 0.012, "frame", segs=14)                    # base cap
    body.cyl((0, 0, 0.050), (0, 0, 0.062), S_R + 0.012, "frame", segs=14, r1=S_R)          # base chamfer
    body.cyl((0, 0, 0.300), (0, 0, 0.355), S_R + 0.007, "band", segs=14)                    # orange band
    body.cyl((0, 0, S_TOP - 0.03), (0, 0, S_TOP), S_R, "frame", segs=14, r1=0.095)         # shoulder
    # armour ribs at +-30 deg off the X axis (front stays clear for the stencil, back for the spoon)
    for k in range(4):
        a = math.radians((30, 150, 210, 330)[k])
        c, s = math.cos(a), math.sin(a)
        pts = []
        for (rr, w) in ((S_R - 0.01, 0.040), (S_R + 0.020, 0.026)):
            for z in (0.075, 0.285):
                for sgn in (-1, 1):
                    pts.append((c * rr - s * w / 2 * sgn, s * rr + c * w / 2 * sgn, z))
        body.hull(pts, "frame")
    fuze, pin, spoon, hole_p, hinge = fuze_parts(S_TOP, S_R, glow)
    fuze(body)
    parts = {"Body": body, "Pin": pin, "Spoon": spoon, "Glow": glow}
    return finish(parts, S_GRIP, {"Pin": hole_p, "Vent": (0.0, 0.0, 0.0)})


def smoke_decals():
    off = -S_GRIP
    d = stencil("SMK", 0.0, 0.195, 0.056, "stencil", "shell", off)
    for k in range(6):   # vent holes in the base
        a = 2 * math.pi * k / 6
        p = Vector((0.07 * math.cos(a), 0.07 * math.sin(a), 0.0))
        pts = [tuple(p + Vector((0.018 * math.cos(j * math.pi / 4), 0.018 * math.sin(j * math.pi / 4), 0)) + off)
               for j in range(8)]
        d.append(Decal(pts, [(2, -1)], "hole", height=-1.0, regions=["frame"]))
    for k in range(8):       # orange tick marks around the base cap
        a = 2 * math.pi * k / 8 + math.pi / 8
        d.append(hole(S_R + 0.012, a, 0.025, 0.008, off, "frame", color="band"))
    return d


SMOKE = {
    "id": "smoke_grenade",
    "displayName": "Smoke Grenade",
    "category": "gadgets",
    "kind": "throwable_smoke",
    "reference": "gadget_breaching_charge.png",   # no sheet for this item: compare against the gadget style
    "ref_crop": (0.57, 0.44, 0.995, 0.78),
    "budget": 1500,
    "mat_prefix": "Smoke",
    "atlas": 1024,
    "build": build_smoke,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.55, "metal": 0.35},
        "band": {"color": "band", "rough": 0.45, "metal": 0.2},
        "frame": {"color": "frame", "rough": 0.55, "metal": 0.3},
        "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
        "ring": {"color": "ring", "rough": 0.25, "metal": 1.0},
        "spoon": {"color": "spoon", "rough": 0.40, "metal": 0.85},
    },
    "decals": smoke_decals(),
    "skins": [{"tier": "standard", "glow": [255, 122, 26],
               "palette": {"shell": hexc("#8E949A"), "band": hexc("#FF7A1A"), "frame": hexc("#2B2D31"),
                           "metal": hexc("#8A9098"), "ring": hexc("#C2C6CC"), "spoon": hexc("#6E747C"),
                           "stencil": hexc("#1B1D20"), "hole": hexc("#0E0F11")}}],
    "palette_keys": {"primary": "shell", "secondary": "frame", "accent": "band"},
    "hand_sockets": ["Grip"],
    "hands_alpha": 0.35,
    "hands_dir": (1.0, -1.1, 0.55),
    "hands_target": (0.0, 0.0, 0.05),
    "hands_dist": 1.1,
    "hero_dir": (0.9, -1.1, 0.45),
    "hero_dist": 3.6,
    "moved_dir": (1.0, -0.6, 0.5),
    "rig_moves": {"Pin": ("Y", 25, (0.12, 0, 0)), "Spoon": ("X", 50, (0, 0, 0))},
    "rig_extra": {
        "pin": {"part": "Pin", "pullDir": [1, 0, 0], "pullDist": 0.12},
        "spoon": {"part": "Spoon", "axis": "X", "releaseDeg": 50},
        "vent": {"socket": "Vent", "dir": [0, 0, -1]},
    },
    "glow_strength": 3.0,
    "icon": True,
    "notes": "Throwable smoke canister, fictional prop. Grip = canister centre. Pin pulls out along +X from its hole "
             "(Pin socket = Pin origin). Spoon flips off about local X at its hinge (positive = away from the body). "
             "Vent = centre of the base, smoke leaves along -Z (or emit radially there). No reference sheet: designed "
             "from the brief.",
}


# ===================================================================================================================
# Flashbang
F_R, F_TOP = 0.160, 0.36
F_GRIP = Vector((0.0, 0.0, 0.19))


def build_flash():
    body = Part("Body", bevel=0.008, bevel_segments=1, smooth_angle=34)
    glow = Part("Glow", glow=True, smooth_angle=60)
    body.cyl((0, 0, 0.040), (0, 0, F_TOP - 0.035), F_R, "shell", segs=14)
    body.cyl((0, 0, 0.0), (0, 0, 0.050), F_R + 0.010, "frame", segs=14)                    # base ring
    body.cyl((0, 0, 0.050), (0, 0, 0.060), F_R + 0.010, "frame", segs=14, r1=F_R)
    body.cyl((0, 0, 0.215), (0, 0, 0.255), F_R + 0.006, "band", segs=14)                    # white band
    body.cyl((0, 0, 0.270), (0, 0, F_TOP - 0.035), F_R + 0.010, "vent", segs=14)            # upper vent ring
    body.cyl((0, 0, 0.065), (0, 0, 0.100), F_R + 0.008, "vent", segs=14)                    # lower vent ring
    body.cyl((0, 0, F_TOP - 0.035), (0, 0, F_TOP), F_R + 0.010, "frame", segs=14, r1=0.095)  # shoulder
    fuze, pin, spoon, hole_p, hinge = fuze_parts(F_TOP, F_R + 0.010, glow)
    fuze(body)
    parts = {"Body": body, "Pin": pin, "Spoon": spoon, "Glow": glow}
    return finish(parts, F_GRIP, {"Pin": hole_p, "Core": (0.0, 0.0, 0.18)})


def flash_decals():
    off = -F_GRIP
    d = stencil("FLASH", 0.0, 0.158, 0.046, "stencil", "shell", off)
    # vent holes: upper ring (12 around), lower ring (10 around, skipping the front under the stencil is not needed)
    for k in range(12):
        a = 2 * math.pi * k / 12 + math.pi / 12
        d.append(hole(F_R + 0.010, a, 0.2925, 0.012, off, "vent"))
    for k in range(10):
        a = 2 * math.pi * k / 10
        d.append(hole(F_R + 0.008, a, 0.0825, 0.009, off, "vent"))
    return d


FLASH = {
    "id": "flashbang",
    "displayName": "Flashbang",
    "category": "gadgets",
    "kind": "throwable_flash",
    "reference": "gadget_breaching_charge.png",   # no sheet for this item: compare against the gadget style
    "ref_crop": (0.57, 0.44, 0.995, 0.78),
    "budget": 1500,
    "mat_prefix": "Flash",
    "atlas": 1024,
    "build": build_flash,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.50, "metal": 0.30},
        "band": {"color": "band", "rough": 0.50, "metal": 0.1},
        "vent": {"color": "vent", "rough": 0.45, "metal": 0.6},
        "frame": {"color": "frame", "rough": 0.55, "metal": 0.3},
        "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
        "ring": {"color": "ring", "rough": 0.25, "metal": 1.0},
        "spoon": {"color": "spoon", "rough": 0.40, "metal": 0.85},
    },
    "decals": flash_decals(),
    "skins": [{"tier": "standard", "glow": [230, 240, 255],
               "palette": {"shell": hexc("#1E2023"), "band": hexc("#E6E4DE"), "vent": hexc("#3A3E44"),
                           "frame": hexc("#2B2D31"), "metal": hexc("#8A9098"), "ring": hexc("#C2C6CC"),
                           "spoon": hexc("#6E747C"), "stencil": hexc("#E6E4DE"), "hole": hexc("#08090A")}}],
    "palette_keys": {"primary": "shell", "secondary": "frame", "accent": "band"},
    "hand_sockets": ["Grip"],
    "hands_alpha": 0.35,
    "hands_dir": (1.0, -1.1, 0.55),
    "hands_target": (0.0, 0.0, 0.03),
    "hands_dist": 1.1,
    "hero_dir": (0.9, -1.1, 0.45),
    "hero_dist": 3.6,
    "moved_dir": (1.0, -0.6, 0.5),
    "rig_moves": {"Pin": ("Y", 25, (0.12, 0, 0)), "Spoon": ("X", 50, (0, 0, 0))},
    "rig_extra": {
        "pin": {"part": "Pin", "pullDir": [1, 0, 0], "pullDist": 0.12},
        "spoon": {"part": "Spoon", "axis": "X", "releaseDeg": 50},
        "flash": {"socket": "Core"},
    },
    "glow_strength": 3.0,
    "icon": True,
    "notes": "Throwable flash grenade, fictional prop. Grip = canister centre. Pin pulls out along +X from its hole "
             "(Pin socket = Pin origin). Spoon flips off about local X at its hinge (positive = away from the body). "
             "Core = centre of the canister, for the flash VFX. No reference sheet: designed from the brief.",
}
