"""Objective Case (production sheet BRIEFCASE turnaround, "Objective Case"). Fictional prop, exterior only.

A rugged hard case standing upright, carried by its top handle (Operations "Courier" mode). It is split front / back:
  * Body is the back half, with the top carry handle on two posts, two latches on the top edge, the hinge knuckles
    along the bottom edge and four feet.
  * Lid is the front half (-Y). Its origin is on the hinge line along the bottom edge, and it opens forward and down
    about local X (rig.json lid.openAngle, positive).
Graphite / charcoal shell with reinforcing ribs, chunky corner guards and an orange stripe with an original `///` mark
across the lid.
Origin = Grip = centre of the carry-handle bar; the Handle socket is the same point.
"""
from mathutils import Vector

from gear_lib import Decal, Part, hexc

ID = "objective_case"
W, H, D = 0.52, 0.62, 0.16          # half width (X), height (Z, from the bottom), half depth (Y) of the closed case
HANDLE_Z = H + 0.085
GRIP_LOCAL = Vector((0.0, 0.0, HANDLE_Z))
HINGE = Vector((0.0, -0.004, -0.004))   # bottom edge, on the seam
OPEN = 95.0


def octa(hw, z0, z1, c):
    return [(hw, z1 - c), (hw - c, z1), (-hw + c, z1), (-hw, z1 - c), (-hw, z0 + c), (-hw + c, z0), (hw - c, z0),
            (hw, z0 + c)]


def shell(part, y0, y1, region):
    """One half of the case: a chamfered slab from y0 to y1, its outer face slightly inset."""
    yc, hd = (y0 + y1) / 2, abs(y1 - y0) / 2
    part.poly_solid(octa(W, 0.0, H, 0.07), "XZ", hd, region, center=yc)


def build():
    body = Part("Body", bevel=0.012, bevel_segments=1, smooth_angle=30)
    lid = Part("Lid", pivot=tuple(HINGE), bevel=0.012, bevel_segments=1, smooth_angle=30)

    # --- shells: back half (Body) and front half (Lid), with a seam lip on the body
    shell(body, 0.0, D, "shell")
    shell(lid, -D, 0.0, "shell")
    body.poly_solid(octa(W - 0.012, 0.012, H - 0.012, 0.06), "XZ", 0.006, "seam", center=0.003)

    # --- reinforcing ribs on the lid front and the body back (unbevelled, to stay in budget)
    body.bevel_on = lid.bevel_on = False
    for sx in (-1, 1):
        for x in (0.20, 0.30):
            lid.cbox((sx * x, -D - 0.008, H / 2), (0.035, 0.016, H - 0.14), "rib")
            body.cbox((sx * x, D + 0.008, H / 2), (0.035, 0.016, H - 0.14), "rib")
    body.bevel_on = lid.bevel_on = True

    # --- corner guards on all eight corners (split between the halves)
    for part, ys in ((body, (0.0, D + 0.014)), (lid, (-D - 0.014, 0.0))):
        for sx in (-1, 1):
            for sz, zc in ((-1, 0.0), (1, H)):
                pts = []
                for y in ys:
                    pts += [(sx * (W + 0.016), y, zc - sz * 0.11), (sx * (W - 0.11), y, zc + sz * 0.016),
                            (sx * (W + 0.016), y, zc - sz * 0.035), (sx * (W - 0.035), y, zc + sz * 0.016),
                            (sx * (W - 0.09), y, zc - sz * 0.012), (sx * (W - 0.012), y, zc - sz * 0.09)]
                part.hull(pts, "guard")

    # --- latches on the top edge (Body; they clip over the lid seam)
    for sx in (-1, 1):
        body.hull([(sx * x, y, z) for x in (0.33, 0.43) for y in (-0.05, 0.03) for z in (H - 0.02, H + 0.035)] +
                  [(sx * x, -0.07, z) for x in (0.345, 0.415) for z in (H - 0.10, H + 0.01)], "latch")

    # --- carry handle: two posts and a rubber-gripped bar
    for sx in (-1, 1):
        body.hull([(sx * x, y, z) for x in (0.13, 0.19) for y in (-0.035, 0.035) for z in (H - 0.01, HANDLE_Z + 0.02)],
                  "frame")
    body.beam((-0.17, 0, HANDLE_Z), (0.17, 0, HANDLE_Z), 0.07, 0.05, "frame")
    body.bevel_on = False
    body.cyl((-0.11, 0, HANDLE_Z), (0.11, 0, HANDLE_Z), 0.034, "rubber", segs=8)
    # hinge knuckles along the bottom seam (alternating halves) and feet
    for k, x in enumerate((-0.36, -0.12, 0.12, 0.36)):
        part = body if k % 2 == 0 else lid
        part.cyl((x - 0.06, HINGE.y, HINGE.z + 0.02), (x + 0.06, HINGE.y, HINGE.z + 0.02), 0.022, "latch", segs=8)
    for sx in (-1, 1):
        for y in (-0.08, 0.08):
            (lid if y < 0 else body).cbox((sx * 0.40, y, -0.012), (0.10, 0.06, 0.024), "rubber")
    body.bevel_on = True

    parts = {"Body": body, "Lid": lid}
    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    parts["Body"].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "Handle": (0.0, 0.0, 0.0),
               "Back": tuple(Vector((0.0, D + 0.02, H * 0.6)) + off),
               "Core": tuple(Vector((0.0, 0.0, H / 2)) + off)}
    return parts, sockets


OFF = -GRIP_LOCAL
F = [(1, -1)]


def P(x, y, z):
    return (x + OFF.x, y + OFF.y, z + OFF.z)


def _decals():
    d = []
    yf = -D
    # orange stripe across the lid front (between the ribs it reads as one band) with a /// mark in the middle
    d.append(Decal([P(-0.52, yf, 0.30), P(0.52, yf, 0.30), P(0.52, yf, 0.36), P(-0.52, yf, 0.36)], F, "accent",
                   regions=["shell"]))
    for k in range(3):
        x = -0.07 + k * 0.05
        d.append(Decal([P(x, yf, 0.40), P(x + 0.025, yf, 0.40), P(x + 0.06, yf, 0.50), P(x + 0.035, yf, 0.50)], F,
                       "accent", regions=["shell"]))
    # panel grooves and a label plate outline
    for z in (0.12, 0.54):
        d.append(Decal([P(-0.15, yf, z), P(0.15, yf, z), P(0.15, yf, z + 0.006), P(-0.15, yf, z + 0.006)], F, "groove",
                       height=-1.0, regions=["shell"]))
    d.append(Decal([P(-0.12, yf, 0.17), P(0.12, yf, 0.17), P(0.12, yf, 0.25), P(-0.12, yf, 0.25)], F, "plate",
                   regions=["shell"]))
    return d


def _skin(tier):
    pal = {"shell": hexc("#2A2C2F"), "rib": hexc("#232528"), "guard": hexc("#1A1B1D"), "seam": hexc("#141516"),
           "latch": hexc("#5A5F66"), "frame": hexc("#1E1F22"), "rubber": hexc("#121314"),
           "accent": hexc("#FF7A1A"), "groove": hexc("#141516"), "plate": hexc("#3A3D42")}
    return {"tier": tier, "palette": pal, "glow": [255, 122, 26]}


SPEC = {
    "id": ID,
    "displayName": "Objective Case",
    "category": "gadgets",
    "kind": "objective_case",
    "reference": None,
    "budget": 2500,
    "mat_prefix": "Case",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.50, "metal": 0.25},
        "rib": {"color": "rib", "rough": 0.50, "metal": 0.25},
        "guard": {"color": "guard", "rough": 0.70, "metal": 0.1},
        "seam": {"color": "seam", "rough": 0.80, "metal": 0.0},
        "latch": {"color": "latch", "rough": 0.30, "metal": 0.95},
        "frame": {"color": "frame", "rough": 0.55, "metal": 0.3},
        "rubber": {"color": "rubber", "rough": 0.90, "metal": 0.0},
    },
    "decals": _decals(),
    "skins": [_skin("standard")],
    "palette_keys": {"primary": "shell", "secondary": "guard", "accent": "accent"},
    "hand_sockets": ["Grip"],
    "hero_dir": (0.75, -1.0, 0.40),
    "hero_dist": 2.4,
    "hands_dir": (1.0, -1.3, 0.35),
    "hands_target": (0.0, 0.0, -0.35),
    "hands_dist": 1.4,
    "moved_dir": (1.0, -0.9, 0.7),
    "rig_moves": {"Lid": ("X", OPEN, (0, 0, 0))},
    "rig_extra": {"lid": {"part": "Lid", "axis": "X", "openAngle": OPEN,
                          "note": "hinge along the bottom edge; positive opens the lid forward and down"},
                  "carry": {"socket": "Handle", "mode": "Courier"}},
    "icon": True,
    "notes": "Objective Case, fictional prop, exterior only. Body (back half, handle, latches) + Lid (front half, origin "
             "on the bottom hinge line, opens +95 deg about local X). Origin = Grip = Handle = centre of the carry "
             "bar. Core = case centre. One material.",
}
