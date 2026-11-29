"""Ghost Module (ghost_module.png, MODULE 3D MODEL row, 5. FINAL (TEXTURED); VARIANTS row). Chest/shoulder-mounted
cloaking module, a fictional prop.

Chamfered octagonal block (front face inset from the back, so every edge reads as a bevel), with a raised front plate
that has corner bolts and a raised winged emblem. Two vertical blue light bars flank the plate. There are side grip
pods, a top rail with a short blue strip, a vent block underneath and a mount plate on the back (+Y).
Front faces -Y. Origin = Grip = centre of the back mount plate (where it attaches to the vest). Core socket = centre
of the module, for the cloak VFX.
Parts: Body, LightBar_L (+X, the asset's left), LightBar_R (-X), Glow (top strip). Each light bar's origin is at its
centre so the game can pulse or scale it.
Variants (cosmetic, same UVs): default (blue), crimson (red), void (violet), arctic (white shell, cyan).
"""
from mathutils import Vector

from gear_lib import Decal, Part, hexc

ID = "ghost_module"

W, H, D = 0.25, 0.28, 0.11          # half width (X), half height (Z), half depth (Y)
MOUNT_Y = D + 0.024
GRIP_LOCAL = Vector((0.0, MOUNT_Y, 0.0))
BAR_X, BAR_Z, BAR_H = 0.192, 0.0, 0.25


def octa(hw, hh, c):
    return [(hw, hh - c), (hw - c, hh), (-hw + c, hh), (-hw, hh - c), (-hw, -hh + c), (-hw + c, -hh), (hw - c, -hh),
            (hw, -hh + c)]


# Original winged crest: a short centre spike between two swept wings, tapering to a point below.
EMBLEM_R = [(0.0, 0.075), (0.026, 0.012), (0.058, 0.040), (0.098, 0.100), (0.090, 0.010), (0.062, -0.040),
            (0.030, -0.070), (0.0, -0.118)]
EMBLEM = EMBLEM_R + [(-x, z) for (x, z) in reversed(EMBLEM_R[1:-1])]


def build():
    body = Part("Body", bevel=0.010, bevel_segments=1, smooth_angle=30)

    # --- shell: hull of an inset front octagon, a full octagon just behind it, and the full back octagon
    pts = [(x, -D, z) for (x, z) in octa(W - 0.035, H - 0.035, 0.075)]
    pts += [(x, -D + 0.035, z) for (x, z) in octa(W, H, 0.09)]
    pts += [(x, D, z) for (x, z) in octa(W, H, 0.09)]
    body.hull(pts, "shell")

    # --- raised front plate with corner bolts, raised emblem
    body.poly_solid(octa(0.165, 0.20, 0.05), "XZ", 0.008, "plate", center=-D - 0.006)
    body.bevel_on = False
    for sx in (-1, 1):
        for sz in (-1, 1):
            body.cyl((sx * 0.130, -D - 0.014, sz * 0.165), (sx * 0.130, -D - 0.020, sz * 0.165), 0.011, "metal",
                     segs=6, smooth=False)
    body.bevel_on = True
    body.poly_solid(EMBLEM, "XZ", 0.006, "emblem", center=-D - 0.019)

    # --- side grip pods (vertical bars on the flanks)
    for sx in (-1, 1):
        body.hull([(sx * x, y, z) for x in (W - 0.02, W + 0.035) for y in (-0.06, 0.05) for z in (-0.15, 0.15)] +
                  [(sx * (W + 0.05), y, z) for y in (-0.04, 0.03) for z in (-0.12, 0.12)], "frame")

    # --- top rail, bottom vent block, back mount plate
    body.hull([(x, y, z) for x in (-0.12, 0.12) for y in (-0.05, 0.05) for z in (H - 0.02, H + 0.03)] +
              [(x, y, H + 0.04) for x in (-0.10, 0.10) for y in (-0.035, 0.035)], "frame")
    body.cbox((0.0, -0.01, -H - 0.010), (0.18, 0.09, 0.026), "frame")
    body.poly_solid(octa(0.17, 0.19, 0.05), "XZ", 0.012, "frame", center=D + 0.012)
    body.bevel_on = False
    for sx in (-1, 1):
        for sz in (-1, 1):
            body.cyl((sx * 0.12, MOUNT_Y, sz * 0.14), (sx * 0.12, MOUNT_Y + 0.006, sz * 0.14), 0.012, "metal", segs=6,
                     smooth=False)
    body.bevel_on = True

    parts = {"Body": body}
    # --- light bars (separate parts, origin at each bar's centre)
    for name, sx in (("LightBar_L", 1), ("LightBar_R", -1)):
        c = (sx * BAR_X, -D - 0.006, BAR_Z)
        lb = Part(name, pivot=c, glow=True, smooth_angle=60)
        lb.cbox(c, (0.026, 0.014, BAR_H), "glow")
        parts[name] = lb
    glow = Part("Glow", glow=True, smooth_angle=60)
    glow.cbox((0.0, -0.051, H + 0.012), (0.15, 0.008, 0.014), "glow")
    parts["Glow"] = glow

    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    for static in ("Body", "Glow"):
        parts[static].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Core": tuple(Vector((0.0, 0.0, 0.0)) + off)}
    return parts, sockets


OFF = -GRIP_LOCAL
F = [(1, -1)]


def P(x, y, z):
    return (x + OFF.x, y + OFF.y, z + OFF.z)


def _decals():
    d = []
    ye = -D - 0.025
    # emblem eye slits (dark), slanted
    for s in (1, -1):
        pts = [(0.012, 0.006), (0.048, 0.020), (0.044, 0.004), (0.014, -0.006)]
        pts = [(s * x, z) for (x, z) in pts]
        if s < 0:
            pts = pts[::-1]
        d.append(Decal([P(x, ye, z) for (x, z) in pts], F, "eye", regions=["emblem"]))
    # panel lines on the front plate
    yp = -D - 0.014
    for z in (-0.150, 0.150):
        d.append(Decal([P(-0.10, yp, z), P(0.10, yp, z), P(0.10, yp, z + 0.003), P(-0.10, yp, z + 0.003)], F, "groove",
                       height=-1.0, regions=["plate"]))
    # grooves across the side pods and vent slots under the module
    for sx in (-1, 1):
        for k in range(4):
            z = -0.09 + k * 0.06
            d.append(Decal([P(sx * (W + 0.05), -0.05, z), P(sx * (W + 0.05), 0.04, z), P(sx * (W + 0.05), 0.04, z + 0.008),
                            P(sx * (W + 0.05), -0.05, z + 0.008)], [(0, sx)], "groove", height=-1.0, regions=["frame"]))
    for k in range(5):
        x = -0.07 + k * 0.035
        d.append(Decal([P(x, -0.045, -H - 0.023), P(x + 0.015, -0.045, -H - 0.023), P(x + 0.015, 0.025, -H - 0.023),
                        P(x, 0.025, -H - 0.023)], [(2, -1)], "groove", height=-1.0, regions=["frame"]))
    return d


def _skin(tier, shell, plate, frame, emblem, glow):
    pal = {"shell": hexc(shell), "plate": hexc(plate), "frame": hexc(frame), "emblem": hexc(emblem),
           "metal": hexc("#8A9098"), "eye": hexc("#16181B"), "groove": hexc("#121315")}
    return {"tier": tier, "palette": pal, "glow": glow}


SPEC = {
    "id": ID,
    "displayName": "Ghost Module",
    "category": "gadgets",
    "kind": "ghost_module",
    "reference": "ghost_module.png",
    "ref_crop": (0.328, 0.595, 0.397, 0.707),
    "budget": 3000,
    "mat_prefix": "Ghost",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.55, "metal": 0.35},
        "plate": {"color": "plate", "rough": 0.60, "metal": 0.25},
        "frame": {"color": "frame", "rough": 0.55, "metal": 0.30},
        "emblem": {"color": "emblem", "rough": 0.40, "metal": 0.6},
        "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
    },
    "decals": _decals(),
    "skins": [
        _skin("default", "#2B2D31", "#1C1E21", "#3A3D42", "#D9D9D6", [47, 140, 255]),
        _skin("crimson", "#2E2A2B", "#1E1B1C", "#5A2228", "#D9D4D2", [255, 48, 48]),
        _skin("void", "#2C2A31", "#1D1B22", "#46335F", "#DAD6E0", [168, 72, 255]),
        _skin("arctic", "#DCDEE1", "#2A2D31", "#A9AEB5", "#E8E8E4", [79, 216, 255]),
    ],
    "skin_strip": True,
    "palette_keys": {"primary": "shell", "secondary": "plate", "accent": "emblem"},
    "hand_sockets": ["Grip"],
    "wear_proxy": {"size": (2.0, 1.0, 2.0)},
    "hero_dir": (0.75, -1.0, 0.35),
    "hero_dist": 2.6,
    "hands_dir": (1.0, -1.2, 0.5),
    "hands_target": (0.0, -0.2, 0.0),
    "hands_dist": 1.6,
    "rig_moves": {},
    "rig_extra": {
        "lightBars": {"parts": ["LightBar_L", "LightBar_R"], "pulse": True},
        "cloak": {"socket": "Core"},
        "wear": {"mount": "chest", "socket": "Grip", "note": "Grip is the centre of the back mount plate; +Y faces the body"},
    },
    "glow_strength": 3.0,
    "icon": True,
    "notes": "Chest/shoulder-mounted ability device, fictional prop. Grip = centre of the back mount plate. Core = "
             "module centre for the cloak VFX. LightBar_L / LightBar_R are separate glow parts (origin at each bar's "
             "centre) so the game can pulse them; Glow is the short top strip. Variants are cosmetic base-colour skins "
             "with their own glow colour.",
}
