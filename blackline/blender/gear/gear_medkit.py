"""Field Medkit (docs/blackline/HEALTH_PROGRESSION_SPEC.md; idea only from ui_recover_medkit_results.png, panels 01-02).

A soft olive-drab first-aid pouch, a fictional prop. It is a padded rounded box with compression straps down both
sides and two rows of webbing across the lower front. The top flap folds over the front and carries a green cross.
A tab strap hangs from the flap to a two-part buckle on the front, and there is a belt clip on the back (+Y).
Front faces -Y.
Origin = Grip = the middle of the pouch's underside (a palm under the pouch holds it at chest height, as in the
shop preview).
Parts:
  * Body: the pouch, side straps, webbing, the lower (female) buckle and the belt clip.
  * Flap: the lid with its tab strap and upper (male) buckle. Its origin is on the hinge along the top back edge,
    and it opens by rotating about local X (rig.json flap.openAngle, negative = the front lifts up and back).
  * Glow: the cross on the flap. Its origin is on the same hinge, so it rides with the Flap (rig.json flap.riders).
Sockets: Grip, Core (pouch centre, for the heal VFX), Back (outer face of the belt clip, for the hip when holstered).
Skins: standard (olive drab, green cross) and field_medic (tan with a white cross; the Level 5 pouch skin).
"""
from mathutils import Vector

from gear_lib import Decal, Part, hexc

ID = "field_medkit"
W, D, H = 0.42, 0.17, 0.64          # pouch half width (X), half depth (Y), height (Z, from the underside)
HINGE = Vector((0.0, D - 0.005, H))  # flap hinge: top back edge
GRIP_LOCAL = Vector((0.0, 0.0, -0.02))
OPEN = -110.0                        # degrees about local X


def build():
    body = Part("Body", bevel=0.035, bevel_segments=3, smooth_angle=40)

    # --- padded pouch: a soft hull with chamfered corners, the front and back bulging at mid-height
    def section(hw, hd, z, c):
        return [(sx * hw, sy * (hd - c), z) for sx in (-1, 1) for sy in (-1, 1)] + \
               [(sx * (hw - c), sy * hd, z) for sx in (-1, 1) for sy in (-1, 1)]
    body.hull(section(W - 0.025, D - 0.022, 0.0, 0.05) + section(W - 0.004, D, 0.045, 0.055) +
              section(W, D + 0.014, H * 0.5, 0.065) + section(W - 0.004, D - 0.002, H - 0.045, 0.055) +
              section(W - 0.02, D - 0.016, H, 0.05), "fabric")
    body.bevel_on = False
    # compression straps down both sides, webbing rows across the lower front (sitting on the bulge)
    for sx in (-1, 1):
        body.cbox((sx * (W + 0.006), 0.0, H / 2), (0.016, 0.09, H + 0.02), "webbing")
    for z in (0.07, 0.17):
        body.cbox((0.0, -D - 0.013, z), (0.72, 0.016, 0.045), "webbing")
    # lower (female) buckle and its strap stub
    body.cbox((0.0, -D - 0.014, 0.04), (0.07, 0.014, 0.06), "webbing")
    body.cbox((0.0, -D - 0.024, 0.11), (0.11, 0.024, 0.07), "buckle")
    body.bevel_on = True
    # belt clip on the back: bridge at the top, flat plate hanging down with a gap for the belt
    clip_y = D + 0.06
    body.hull([(x, y, z) for x in (-0.11, 0.11) for y in (D - 0.01, clip_y) for z in (0.40, 0.47)], "webbing")
    body.cbox((0.0, clip_y - 0.011, 0.25), (0.20, 0.022, 0.42), "buckle")

    # --- flap: top panel + front drop (overhangs the pouch slightly), tab strap, upper (male) buckle
    flap = Part("Flap", pivot=tuple(HINGE), bevel=0.02, bevel_segments=2, smooth_angle=40)
    flap.cbox((0.0, -0.005, H + 0.02), (2 * W + 0.03, 2 * D + 0.03, 0.04), "flap")
    flap.cbox((0.0, -D - 0.012, H - 0.10), (2 * W + 0.03, 0.03, 0.24), "flap")
    flap.bevel_on = False
    flap.cbox((0.0, -D - 0.029, 0.315), (0.07, 0.008, 0.25), "webbing")   # from under the flap edge to the buckle
    flap.cbox((0.0, -D - 0.031, 0.165), (0.095, 0.02, 0.05), "buckle")
    flap.bevel_on = True

    # --- glow: the cross on the flap front (rides with the Flap)
    glow = Part("Glow", pivot=tuple(HINGE), glow=True, smooth_angle=60)
    cz, cy = H - 0.075, -D - 0.029
    glow.cbox((0.0, cy, cz), (0.17, 0.006, 0.056), "glow")
    glow.cbox((0.0, cy, cz), (0.056, 0.006, 0.17), "glow")

    parts = {"Body": body, "Flap": flap, "Glow": glow}
    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    parts["Body"].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Core": tuple(Vector((0.0, 0.0, H / 2)) + off),
               "Back": tuple(Vector((0.0, clip_y, 0.25)) + off)}
    return parts, sockets


OFF = -GRIP_LOCAL
F = [(1, -1)]


def P(x, y, z):
    return (x + OFF.x, y + OFF.y, z + OFF.z)


def _decals():
    d = []
    # stitched seams: dashed lines around the front face and along the flap's lower edge
    yf = -D
    for k in range(18):
        x = -0.38 + k * 0.045
        for z in (0.025, 0.215):
            d.append(Decal([P(x, yf, z), P(x + 0.025, yf, z), P(x + 0.025, yf, z + 0.004), P(x, yf, z + 0.004)], F,
                           "stitch", height=-0.6, regions=["fabric"]))
        zf = H - 0.215
        d.append(Decal([P(x, yf - 0.027, zf), P(x + 0.025, yf - 0.027, zf), P(x + 0.025, yf - 0.027, zf + 0.004),
                        P(x, yf - 0.027, zf + 0.004)], F, "stitch", height=-0.6, regions=["flap"]))
    # darker patch behind the cross, bar tacks on the webbing rows
    d.append(Decal([P(-0.12, yf, H - 0.195), P(0.12, yf, H - 0.195), P(0.12, yf, H + 0.045), P(-0.12, yf, H + 0.045)],
                   F, "patch", regions=["flap"]))
    for x in (-0.24, -0.08, 0.08, 0.24):
        for z in (0.07, 0.17):
            d.append(Decal([P(x - 0.006, yf, z - 0.02), P(x + 0.006, yf, z - 0.02), P(x + 0.006, yf, z + 0.02),
                            P(x - 0.006, yf, z + 0.02)], F, "stitch", height=-0.8, regions=["webbing"]))
    # drain grommets on the underside
    for x in (-0.25, 0.25):
        pts = [P(x + 0.02 * c, 0.02 * s, 0.0) for (c, s) in
               ((1, 0), (0.7, 0.7), (0, 1), (-0.7, 0.7), (-1, 0), (-0.7, -0.7), (0, -1), (0.7, -0.7))]
        d.append(Decal(pts, [(2, -1)], "buckle", metal=0.8, rough=0.35, height=-1.0, regions=["fabric"]))
    return d


def _skin(tier, fabric, flap, webbing, patch, glow):
    pal = {"fabric": hexc(fabric), "flap": hexc(flap), "webbing": hexc(webbing), "patch": hexc(patch),
           "buckle": hexc("#1A1B1D"), "stitch": hexc(fabric) * 0.7}
    return {"tier": tier, "palette": pal, "glow": glow}


SPEC = {
    "id": ID,
    "displayName": "Field Medkit",
    "category": "gadgets",
    "kind": "medkit",
    "reference": "ui_recover_medkit_results.png",
    "ref_crop": (0.30, 0.39, 0.62, 0.71),
    "budget": 1200,
    "mat_prefix": "Medkit",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "fabric": {"color": "fabric", "rough": 0.92, "metal": 0.0},
        "flap": {"color": "flap", "rough": 0.92, "metal": 0.0},
        "webbing": {"color": "webbing", "rough": 0.85, "metal": 0.0},
        "buckle": {"color": "buckle", "rough": 0.50, "metal": 0.1},
    },
    "decals": _decals(),
    "normal_strength": 4.0,
    "skins": [
        _skin("standard", "#5C6340", "#565D3B", "#3E4430", "#4A5034", [80, 230, 150]),
        _skin("field_medic", "#C8A97A", "#BFA072", "#8F7350", "#B39466", [240, 244, 240]),
    ],
    "skin_strip": True,
    "palette_keys": {"primary": "fabric", "secondary": "webbing", "accent": "patch"},
    "hand_sockets": ["Grip"],
    "hero_dir": (0.75, -1.0, 0.45),
    "hero_dist": 2.6,
    "hands_alpha": 0.35,
    "hands_dir": (1.0, -1.2, 0.5),
    "hands_target": (0.0, 0.0, 0.25),
    "hands_dist": 1.3,
    "moved_dir": (0.9, -1.0, 0.6),
    "rig_moves": {"Flap": ("X", OPEN, (0, 0, 0)), "Glow": ("X", OPEN, (0, 0, 0))},
    "rig_extra": {
        "flap": {"part": "Flap", "axis": "X", "openAngle": OPEN, "riders": ["Glow"],
                 "note": "rotate Flap and Glow together about local X at the shared hinge pivot"},
        "heal": {"socket": "Core"},
    },
    "glow_strength": 3.0,
    "icon": True,
    "notes": "Field Medkit gadget, fictional prop. Grip = middle of the underside (palm under the pouch, held at chest "
             "height). Flap opens about local X at its hinge (openAngle -110: the front lifts up and back); Glow is the "
             "cross on the flap and shares the Flap's pivot, so rotate (or weld) it with the Flap. Core = pouch centre "
             "for the heal VFX. Back = outer face of the belt clip. Skins: standard (olive, green cross) and "
             "field_medic (tan, white cross; Level 5 reward).",
}
