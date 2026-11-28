"""Objective Breaching Charge (gadget_breaching_charge.png). A fictional game prop: exterior shell only, no explosive
parts, wiring or mechanisms.

Hard case with chamfered (octagonal) silhouette, orange armour corner caps, hazard-striped lower plate, raised display
bezel with a glowing Screen (emblem + ///), orange side light bars, top carry handle, and two side clamps that swing
open about vertical hinges at the back corners. Front (screen) faces -Y; the back face (+Y) is the side that touches
the wall (Mount socket). Origin = Grip = centre of the handle bar.
Parts: Body, Screen (glow, own texture), Clamp_L (+X side, the asset's left), Clamp_R (-X), Glow.
"""
import math

from mathutils import Vector

from gear_lib import Decal, Part, Sheet, hexc

ID = "breach_charge"

W, HZ, D = 0.60, 0.40, 0.20     # half width (X), half height (Z), half depth (Y) of the case
GRIP_LOCAL = Vector((0.0, 0.0, 0.66))
HINGE_X, HINGE_Y = 0.655, 0.215


def octa(hw, hh, c):
    return [(hw, hh - c), (hw - c, hh), (-hw + c, hh), (-hw, hh - c), (-hw, -hh + c), (-hw + c, -hh), (hw - c, -hh),
            (hw, -hh + c)]


def build():
    body = Part("Body", bevel=0.012, bevel_segments=1, smooth_angle=30)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- case shell (octagonal section, extruded along Y)
    body.poly_solid(octa(W, HZ, 0.13), "XZ", D, "shell")
    # back plate (slightly inset, darker) + rubber mount pads
    body.poly_solid(octa(W - 0.04, HZ - 0.04, 0.11), "XZ", 0.012, "frame", center=D + 0.008)
    for sx in (-1, 1):
        for sz in (-1, 1):
            body.cbox((sx * 0.38, D + 0.030, sz * 0.24), (0.14, 0.02, 0.10), "rubber")

    # --- front display bezel (raised ring) around the screen recess
    sh = Sheet()
    sh.ring(octa(0.40, 0.24, 0.06), octa(0.32, 0.17, 0.035), "frame")
    body.solid(sh, "XZ", 0.03, center=-D - 0.01)
    body.poly_solid(octa(0.33, 0.18, 0.035), "XZ", 0.006, "frame", center=-D - 0.004)

    # --- armour corner caps (orange in the default colourway)
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * W, sz * HZ
            pts = []
            for y in (-D - 0.035, D - 0.06):
                pts += [(cx + sx * 0.03, y, cz - sz * 0.20), (cx - sx * 0.20, y, cz + sz * 0.03),
                        (cx + sx * 0.03, y, cz - sz * 0.05), (cx - sx * 0.05, y, cz + sz * 0.03),
                        (cx - sx * 0.16, y, cz - sz * 0.02), (cx - sx * 0.02, y, cz - sz * 0.16)]
            body.hull(pts, "armor")
            # bolt
            body.bevel_on = False
            body.cyl((cx - sx * 0.07, -D - 0.035, cz - sz * 0.07), (cx - sx * 0.07, -D - 0.050, cz - sz * 0.07),
                     0.022, "metal", segs=8)
            body.bevel_on = True

    # --- lower armour plate with hazard stripes (angled skirt across the bottom front)
    body.hull([(x, y, z) for x in (-0.36, 0.36) for (y, z) in ((-D - 0.04, -0.26), (-D - 0.04, -0.36),
                                                                 (-D + 0.02, -0.40), (-D + 0.02, -0.24))], "hazard")

    # --- side vents (raised ribs on the flanks, behind the clamps)
    body.bevel_on = False
    for sx in (-1, 1):
        for k in range(4):
            z = -0.15 + k * 0.10
            body.cbox((sx * (W + 0.006), 0.0, z), (0.02, 0.22, 0.035), "frame")

    body.bevel_on = True
    # --- carry handle: posts + bar (rubber grip sleeve on the bar)
    for sx in (-1, 1):
        body.hull([(sx * x, y, z) for x in (0.28, 0.36) for y in (-0.06, 0.06) for z in (HZ - 0.02, HZ + 0.02)] +
                  [(sx * x, y, GRIP_LOCAL.z + 0.03) for x in (0.24, 0.32) for y in (-0.05, 0.05)], "frame")
    body.beam((-0.30, 0, GRIP_LOCAL.z), (0.30, 0, GRIP_LOCAL.z), 0.10, 0.085, "frame")
    body.bevel_on = False
    body.cyl((-0.20, 0, GRIP_LOCAL.z), (0.20, 0, GRIP_LOCAL.z), 0.058, "rubber", segs=10)
    body.bevel_on = True

    # --- glow: vertical light bars flanking the bezel + short top bar
    for sx in (-1, 1):
        glow.cbox((sx * 0.47, -D - 0.006, 0.0), (0.035, 0.016, 0.30), "glow")
    glow.cbox((0.0, -D - 0.038, 0.205), (0.20, 0.012, 0.018), "glow")

    # --- screen (own texture: emblem + /// on a dark display)
    scr = Part("Screen", bevel=0.0, smooth_angle=60)
    scr.own_texture = True
    scr.poly_solid(octa(0.315, 0.165, 0.03), "XZ", 0.004, "screen", center=-D - 0.012)

    # --- clamps: L-bracket hugging the side, lip wrapping to the back; hinge = vertical axis at the back corner
    parts = {"Body": body}
    for name, sx in (("Clamp_L", 1), ("Clamp_R", -1)):
        c = Part(name, pivot=(sx * HINGE_X, HINGE_Y, 0.0), bevel=0.01, smooth_angle=30)
        x0 = sx * (W + 0.03)
        c.hull([(x0 + sx * dx, y, z) for dx in (0.0, 0.05) for y in (-0.14, HINGE_Y + 0.02) for z in (-0.30, 0.30)],
               "clamp")
        c.hull([(x0 + sx * dx, y, z) for dx in (-0.06, 0.05) for y in (HINGE_Y, HINGE_Y + 0.06) for z in (-0.30, 0.30)],
               "clamp")
        # grip teeth on the outer face
        c.bevel_on = False
        for k in range(5):
            z = -0.20 + k * 0.10
            c.cbox((x0 + sx * 0.06, -0.02, z), (0.02, 0.20, 0.03), "metal")
        # hinge knuckle
        c.cyl((sx * HINGE_X, HINGE_Y, -0.32), (sx * HINGE_X, HINGE_Y, 0.32), 0.03, "metal", segs=8)
        parts[name] = c
    parts["Screen"] = scr
    parts["Glow"] = glow

    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    for static in ("Body", "Glow", "Screen"):
        parts[static].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Mount": tuple(Vector((0.0, D + 0.04, 0.0)) + off),
               "Back": tuple(Vector((0.0, D + 0.04, 0.20)) + off)}
    return parts, sockets


def _decals():
    off = -GRIP_LOCAL
    F = [(1, -1)]
    d = []

    def P(x, y, z):
        return (x + off.x, y + off.y, z + off.z)
    # hazard stripes on the skirt (front-facing and angled faces)
    for k in range(-6, 7):
        x = k * 0.075
        d.append(Decal([P(x, -0.25, -0.24), P(x + 0.035, -0.25, -0.24), P(x - 0.10, -0.25, -0.41),
                        P(x - 0.135, -0.25, -0.41)], F + [(2, -1)], "stripe", regions=["hazard"]))
    # emblem (original winged chevron) + /// on the screen
    ys = -D - 0.017
    wing = [(0.0, 0.10), (0.03, 0.045), (0.10, 0.11), (0.075, 0.00), (0.02, -0.035), (0.0, 0.00)]
    for s in (1, -1):
        pts = [P(s * x, ys, z) for (x, z) in (wing if s > 0 else wing[::-1])]
        d.append(Decal(pts, F, "emblem", regions=["screen"]))
    for k in range(3):
        x = -0.05 + k * 0.04
        d.append(Decal([P(x, ys, -0.12), P(x + 0.018, ys, -0.12), P(x + 0.042, ys, -0.06), P(x + 0.024, ys, -0.06)],
                       F, "emblem", regions=["screen"]))
    # screen frame line + scan lines
    for k in range(6):
        z = -0.15 + k * 0.06
        d.append(Decal([P(-0.30, ys, z), P(0.30, ys, z), P(0.30, ys, z + 0.004), P(-0.30, ys, z + 0.004)], F,
                       "scan", regions=["screen"]))
    # panel grooves on the front shell
    for (x0, z0, x1, z1) in ((-0.58, 0.27, -0.42, 0.28), (0.42, 0.27, 0.58, 0.28), (-0.58, -0.28, -0.42, -0.27),
                             (0.42, -0.28, 0.58, -0.27)):
        d.append(Decal([P(x0, -0.25, z0), P(x1, -0.25, z0), P(x1, -0.25, z1), P(x0, -0.25, z1)], F, "groove",
                       height=-1.0, regions=["shell"]))
    # urban camo blotches (same colour as the shell in the other colourways)
    import random
    r = random.Random(7)
    for _ in range(36):
        cx, cz = r.uniform(-0.6, 0.6), r.uniform(-0.4, 0.4)
        rad = r.uniform(0.04, 0.09)
        pts = []
        for k in range(7):
            a = 2 * math.pi * k / 7
            rr = rad * r.uniform(0.6, 1.3)
            pts.append((cx + math.cos(a) * rr, cz + math.sin(a) * rr))
        for side in ((1, -1), (1, 1)):
            yy = -0.25 if side[1] < 0 else 0.25
            d.append(Decal([P(x, yy, z) for (x, z) in pts], [side], "camo", regions=["shell"]))
        top = [(cx + math.cos(2 * math.pi * k / 7) * rad, (cz / 0.4) * 0.2) for k in range(7)]
        d.append(Decal([P(x, y, 0.40) for (x, y) in top], [(2, 1)], "camo", regions=["shell"]))
    return d


def _skin(tier, shell, armor, frame, camo=None, clamp=None):
    pal = {"shell": hexc(shell), "armor": hexc(armor), "frame": hexc(frame), "camo": hexc(camo or shell),
           "clamp": hexc(clamp or armor), "metal": hexc("#80868E"), "rubber": hexc("#151617"),
           "hazard": hexc("#1B1C1F"), "stripe": hexc("#FF7A1A"), "groove": hexc("#121315"),
           "screen": hexc("#0D1014"), "emblem": hexc("#FF8A2A"), "scan": hexc("#1A1E24")}
    return {"tier": tier, "palette": pal, "glow": [255, 122, 26]}


SPEC = {
    "id": ID,
    "displayName": "Objective Breaching Charge",
    "category": "gadgets",
    "kind": "breaching_charge",
    "reference": "gadget_breaching_charge.png",
    "ref_crop": (0.57, 0.44, 0.995, 0.78),
    "budget": 2500,
    "mat_prefix": "Charge",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.55, "metal": 0.25},
        "armor": {"color": "armor", "rough": 0.45, "metal": 0.30},
        "frame": {"color": "frame", "rough": 0.60, "metal": 0.15},
        "clamp": {"color": "clamp", "rough": 0.45, "metal": 0.35},
        "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
        "rubber": {"color": "rubber", "rough": 0.85, "metal": 0.0},
        "hazard": {"color": "hazard", "rough": 0.55, "metal": 0.2},
        "screen": {"color": "screen", "rough": 0.15, "metal": 0.0},
    },
    "decals": _decals(),
    "skins": [
        _skin("default", "#2B2D31", "#FF7A1A", "#1D1E21"),
        _skin("desert", "#C8A97A", "#8F7350", "#6B5A42"),
        _skin("olive", "#5C6340", "#FF7A1A", "#2E3124"),
        _skin("urban", "#A7ABB1", "#E6E4DE", "#3A3D42", camo="#5E6268", clamp="#3A3D42"),
    ],
    "skin_strip": True,
    "palette_keys": {"primary": "shell", "secondary": "frame", "accent": "armor"},
    "hand_sockets": ["Grip"],
    "hero_dir": (0.9, -1.0, 0.55),
    "hero_dist": 2.7,
    "hands_dir": (1.0, -1.4, 0.35),
    "hands_target": (0.0, 0.0, -0.40),
    "hands_dist": 2.2,
    "moved_dir": (0.55, -0.45, 1.6),
    "rig_moves": {"Clamp_L": ("Z", 30, (0, 0, 0)), "Clamp_R": ("Z", -30, (0, 0, 0))},
    "rig_extra": {"clamps": {"Clamp_L": {"axis": "Z", "openDeg": 30}, "Clamp_R": {"axis": "Z", "openDeg": -30}}},
    "glow_strength": 6.0,
    "notes": "Fictional prop, exterior only. Clamps hinge about local Z at the back corners (positive Clamp_L / "
             "negative Clamp_R opens them outward). Mount = centre of the back face, which faces +Y. Colourways are "
             "full-atlas base-colour skins (Body, clamps and Screen share the atlas except Screen, which has its own "
             "emblem texture).",
}
