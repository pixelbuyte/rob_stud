"""Tactical Tablet (production sheet "Tactical Tablet" panel and the TABLET turnaround). Fictional prop.

A rugged tablet: a graphite chamfered slab with chunky corner bumpers, a raised bezel around the screen, rubber side
grips standing off both ends, a raised battery panel with vents on the back, and two buttons and an antenna nub on the
top edge. Accents are restrained orange, painted on.
The screen faces the holder. The contract's front (-Y) points away from the player, so the screen is on the +Y face.
Origin = Grip = Grip_R, the right-hand side grip (the asset's right is -X). Grip_L is the left-hand grip on +X.
Screen socket = centre of the screen surface.
Parts: Body; Screen (own emissive texture: a tactical map UI). Two materials, as on the sheet. There is no Glow part.
"""
from mathutils import Vector

from gear_lib import Decal, Part, Sheet, hexc

ID = "tactical_tablet"
W, H, T = 0.50, 0.34, 0.045          # body half width (X), half height (Z), half thickness (Y)
GX = W + 0.075                         # side grip bar centre X
GRIP_LOCAL = Vector((-GX, 0.0, 0.0))   # Grip_R


def octa(hw, hh, c):
    return [(hw, hh - c), (hw - c, hh), (-hw + c, hh), (-hw, hh - c), (-hw, -hh + c), (-hw + c, -hh), (hw - c, -hh),
            (hw, -hh + c)]


def build():
    body = Part("Body", bevel=0.010, bevel_segments=2, smooth_angle=30)
    body.poly_solid(octa(W, H, 0.06), "XZ", T, "shell")
    # raised bezel on the screen side (+Y) and the screen recess floor
    sh = Sheet()
    sh.ring(octa(W - 0.035, H - 0.035, 0.05), octa(W - 0.095, H - 0.075, 0.03), "bezel")
    body.solid(sh, "XZ", 0.008, center=T + 0.005)
    # chunky corner bumpers, full depth plus a lip on both faces
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * W, sz * H
            pts = []
            for y in (-T - 0.016, T + 0.018):
                pts += [(cx + sx * 0.02, y, cz - sz * 0.14), (cx - sx * 0.14, y, cz + sz * 0.02),
                        (cx + sx * 0.02, y, cz - sz * 0.04), (cx - sx * 0.04, y, cz + sz * 0.02),
                        (cx - sx * 0.11, y, cz - sz * 0.01), (cx - sx * 0.01, y, cz - sz * 0.11)]
            body.hull(pts, "bumper")
    # side grips: rubber bar standing off each end on two bridges
    for sx in (-1, 1):
        body.hull([(sx * x, y, z) for x in (W - 0.01, GX - 0.01) for y in (-0.03, 0.03) for z in (0.17, 0.24)], "bumper")
        body.hull([(sx * x, y, z) for x in (W - 0.01, GX - 0.01) for y in (-0.03, 0.03) for z in (-0.24, -0.17)], "bumper")
        body.cyl((sx * GX, 0, -0.25), (sx * GX, 0, 0.25), 0.038, "grip", segs=8)
    # back battery panel, top buttons and antenna nub
    body.cbox((0.0, -T - 0.007, -0.01), (0.60, 0.014, 0.40), "panel")
    body.bevel_on = False
    for x in (-0.20, -0.12):
        body.cbox((x, 0.0, H + 0.008), (0.05, 0.035, 0.016), "panel")
    body.cyl((0.30, 0, H), (0.30, 0, H + 0.05), 0.018, "bumper", segs=8)
    body.bevel_on = True

    scr = Part("Screen", bevel=0.0, smooth_angle=60)
    scr.own_texture = True
    scr.poly_solid(octa(W - 0.1, H - 0.08, 0.028), "XZ", 0.002, "screen", center=T + 0.002)

    parts = {"Body": body, "Screen": scr}
    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
        p.pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Grip_R": (0.0, 0.0, 0.0), "Grip_L": tuple(Vector((GX, 0, 0)) + off),
               "Screen": tuple(Vector((0.0, T + 0.004, 0.0)) + off)}
    return parts, sockets


OFF = -GRIP_LOCAL
SCR = [(1, 1)]      # the screen face (+Y)
BK = [(1, -1)]      # the back face (-Y)


def P(x, y, z):
    return (x + OFF.x, y + OFF.y, z + OFF.z)


def _quad(x0, z0, x1, z1, y, sides, col, reg, **kw):
    return Decal([P(x0, y, z0), P(x1, y, z0), P(x1, y, z1), P(x0, y, z1)], sides, col, regions=[reg], **kw)


def _decals():
    d = []
    ys = T + 0.004
    # --- screen UI: header bar, map blocks and roads, orange route, waypoint, side list
    d.append(_quad(-0.39, 0.20, 0.39, 0.255, ys, SCR, "ui_bar", "screen"))
    for k in range(3):
        x = -0.37 + k * 0.025
        d.append(Decal([P(x, ys, 0.21), P(x + 0.012, ys, 0.21), P(x + 0.024, ys, 0.245), P(x + 0.012, ys, 0.245)],
                       SCR, "ui_orange", regions=["screen"]))
    for k in range(4):
        d.append(_quad(0.20 + k * 0.045, 0.215, 0.235 + k * 0.045, 0.24, ys, SCR, "ui_text", "screen"))
    for (x0, z0, x1, z1) in ((-0.36, 0.08, -0.22, 0.17), (-0.18, 0.10, -0.05, 0.17), (-0.36, -0.10, -0.25, 0.04),
                             (-0.20, -0.22, -0.02, -0.08), (0.01, 0.02, 0.12, 0.17), (0.02, -0.22, 0.12, -0.04)):
        d.append(_quad(x0, z0, x1, z1, ys, SCR, "ui_block", "screen"))
    for (x0, z0, x1, z1) in ((-0.39, 0.055, 0.15, 0.07), (-0.24, -0.25, -0.225, 0.19), (-0.04, -0.25, -0.025, 0.19)):
        d.append(_quad(x0, z0, x1, z1, ys, SCR, "ui_road", "screen"))
    route = [(-0.33, -0.18), (-0.30, 0.0), (-0.12, 0.03), (-0.10, 0.12), (0.06, 0.12)]
    for (a, b) in zip(route[:-1], route[1:]):
        dx, dz = b[0] - a[0], b[1] - a[1]
        ln = (dx * dx + dz * dz) ** 0.5
        nx, nz = -dz / ln * 0.006, dx / ln * 0.006
        d.append(Decal([P(a[0] + nx, ys, a[1] + nz), P(b[0] + nx, ys, b[1] + nz), P(b[0] - nx, ys, b[1] - nz),
                        P(a[0] - nx, ys, a[1] - nz)], SCR, "ui_orange", regions=["screen"]))
    d.append(Decal([P(0.06, ys, 0.155), P(0.085, ys, 0.12), P(0.06, ys, 0.085), P(0.035, ys, 0.12)], SCR, "ui_orange",
                   regions=["screen"]))
    for (x, z) in ((-0.33, -0.18), (-0.14, -0.15)):
        d.append(Decal([P(x - 0.012, ys, z - 0.012), P(x + 0.012, ys, z - 0.012), P(x + 0.012, ys, z + 0.012),
                        P(x - 0.012, ys, z + 0.012)], SCR, "ui_text", regions=["screen"]))
    d.append(_quad(0.17, -0.25, 0.39, 0.18, ys, SCR, "ui_panel", "screen"))
    for k in range(5):
        z = 0.13 - k * 0.07
        d.append(_quad(0.19, z, 0.31, z + 0.022, ys, SCR, "ui_text", "screen"))
        d.append(_quad(0.33, z, 0.37, z + 0.022, ys, SCR, "ui_orange" if k == 1 else "ui_dim", "screen"))
    # --- body: orange strip under the screen, orange inserts on the bumpers, back vents and stripe
    d.append(_quad(-0.10, -H + 0.045, 0.10, -H + 0.058, T + 0.013, SCR, "accent", "bezel"))
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * (W - 0.06), sz * (H - 0.055)
            d.append(_quad(cx - 0.02, cz - 0.006, cx + 0.02, cz + 0.006, T + 0.018, SCR, "accent", "bumper"))
    yb = -T - 0.014
    for k in range(6):
        z = 0.12 - k * 0.025
        d.append(_quad(-0.22, z, 0.0, z + 0.008, yb, BK, "groove", "panel", height=-1.0))
    d.append(_quad(0.08, -0.17, 0.26, -0.15, yb, BK, "accent", "panel"))
    # grip ridges
    for sx in (-1, 1):
        for k in range(7):
            z = -0.18 + k * 0.06
            d.append(_quad(sx * GX - 0.04, z, sx * GX + 0.04, z + 0.012, -0.04, BK, "groove", "grip", height=-1.0))
            d.append(_quad(sx * GX - 0.04, z, sx * GX + 0.04, z + 0.012, 0.04, SCR, "groove", "grip", height=-1.0))
    return d


def _skin(tier):
    pal = {"shell": hexc("#2A2C2F"), "bezel": hexc("#1B1C1E"), "bumper": hexc("#161719"), "grip": hexc("#141516"),
           "panel": hexc("#24262A"), "accent": hexc("#FF7A1A"), "groove": hexc("#0F1011"),
           "screen": hexc("#0A1118"), "ui_bar": hexc("#1A2430"), "ui_block": hexc("#18222C"), "ui_road": hexc("#3A4A5A"),
           "ui_orange": hexc("#FF8A2A"), "ui_text": hexc("#DDE6EE"), "ui_dim": hexc("#3E4B58"),
           "ui_panel": hexc("#111A23")}
    return {"tier": tier, "palette": pal, "glow": [255, 138, 42]}


SPEC = {
    "id": ID,
    "displayName": "Tactical Tablet",
    "category": "gadgets",
    "kind": "tablet",
    "reference": None,    # the production sheets were supplied outside the repo
    "budget": 3200,
    "mat_prefix": "Tablet",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.55, "metal": 0.35},
        "bezel": {"color": "bezel", "rough": 0.50, "metal": 0.2},
        "bumper": {"color": "bumper", "rough": 0.80, "metal": 0.0},
        "grip": {"color": "grip", "rough": 0.90, "metal": 0.0},
        "panel": {"color": "panel", "rough": 0.55, "metal": 0.4},
        "screen": {"color": "screen", "rough": 0.12, "metal": 0.0},
    },
    "decals": _decals(),
    "skins": [_skin("standard")],
    "palette_keys": {"primary": "shell", "secondary": "bumper", "accent": "accent"},
    "hand_sockets": ["Grip_R", "Grip_L"],
    "hero_dir": (0.6, 1.0, 0.45),
    "hero_dist": 2.0,
    "hands_dir": (0.35, -1.0, 0.55),     # from the back of the tablet: both fists on the grips, sleeves running away
    "hands_target": (GX, 0.0, 0.0),
    "hands_dist": 1.9,
    "icon_dir": (0.35, 1.0, 0.30),
    "rig_extra": {"screen": {"part": "Screen", "socket": "Screen", "faces": [0, 1, 0],
                             "note": "the screen faces the holder (+Y); animation idle/tap/swipe drive the screen UI"},
                  "hold": {"right": "Grip_R", "left": "Grip_L"}},
    "icon": True,
    "notes": "Rugged tablet, fictional prop. Body + Screen (two materials). Origin = Grip = Grip_R (right-hand side grip, "
             "-X); Grip_L = left-hand grip (+X). The screen faces the holder (+Y); Screen socket = centre of the screen "
             "surface. Screen has its own emissive tactical-map texture.",
}
