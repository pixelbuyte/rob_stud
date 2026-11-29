"""Decoy Projector (decoy_projector.png, PROJECTOR UNIT views). Belt-worn holographic projector, a fictional prop.

Rugged box with a chamfered (octagonal) section and armoured corner caps. It has a raised bezel around a glowing front
Screen showing a "two people" icon, with an orange accent strip above the screen and a carry rail on top. The emitter
block on the asset's right (-X) carries the EmitterLens and a cyan light bar, matching the sheet's three-quarter view
where that block is on the left of the image. There are cyan bars on both side faces, and a belt clip on the back (+Y).
Front (screen) faces -Y. Origin = Grip = outer face of the belt clip, the point that sits against the hip.
Parts: Body, Screen (own texture, emissive), EmitterLens (glow; tilts about local X to aim, origin at the lens rear
centre), Glow. The sheet shows no lid or screen flap, so none is modelled.
"""
from mathutils import Vector

from gear_lib import Decal, Part, Sheet, hexc

ID = "decoy_projector"

W, HZ, D = 0.30, 0.25, 0.13          # half width (X), half height (Z), half depth (Y) of the case
BX = -W - 0.05                        # emitter block centre X (asset's right side)
LENS = Vector((BX, -D - 0.004, 0.115))  # EmitterLens pivot: rear centre of the lens
CLIP_Y = D + 0.071                     # outer face of the belt clip
GRIP_LOCAL = Vector((0.0, CLIP_Y, 0.0))


def octa(hw, hh, c):
    return [(hw, hh - c), (hw - c, hh), (-hw + c, hh), (-hw, hh - c), (-hw, -hh + c), (-hw + c, -hh), (hw - c, -hh),
            (hw, -hh + c)]


def build():
    body = Part("Body", bevel=0.010, bevel_segments=1, smooth_angle=30)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- case shell + inset back plate
    body.poly_solid(octa(W, HZ, 0.07), "XZ", D, "shell")
    body.poly_solid(octa(W - 0.03, HZ - 0.03, 0.06), "XZ", 0.010, "frame", center=D + 0.006)

    # --- front bezel ring around the screen recess
    sh = Sheet()
    sh.ring(octa(0.25, 0.20, 0.05), octa(0.205, 0.158, 0.03), "frame")
    body.solid(sh, "XZ", 0.02, center=-D - 0.010)
    body.poly_solid(octa(0.21, 0.162, 0.03), "XZ", 0.004, "frame", center=-D - 0.003)

    # --- armoured corner caps over the full depth, with a bolt on the front of each
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * W, sz * HZ
            pts = []
            for y in (-D - 0.025, D + 0.012):
                pts += [(cx + sx * 0.025, y, cz - sz * 0.13), (cx - sx * 0.13, y, cz + sz * 0.025),
                        (cx + sx * 0.025, y, cz - sz * 0.04), (cx - sx * 0.04, y, cz + sz * 0.025),
                        (cx - sx * 0.10, y, cz - sz * 0.015), (cx - sx * 0.015, y, cz - sz * 0.10)]
            body.hull(pts, "armor")
            body.bevel_on = False
            body.cyl((cx - sx * 0.045, -D - 0.025, cz - sz * 0.045), (cx - sx * 0.045, -D - 0.036, cz - sz * 0.045),
                     0.014, "metal", segs=6, smooth=False)
            body.bevel_on = True

    # --- orange accent strip above the screen, carry rail on top
    body.cbox((0.0, -D - 0.004, 0.222), (0.16, 0.012, 0.022), "accent")
    body.hull([(x, y, z) for x in (-0.17, 0.17) for y in (-0.055, 0.055) for z in (HZ - 0.01, HZ + 0.035)] +
              [(x, y, HZ + 0.045) for x in (-0.15, 0.15) for y in (-0.04, 0.04)], "frame")

    # --- emitter block on the asset's right (-X): lens housing on its front face
    body.hull([(x, y, z) for x in (-W + 0.01, BX - 0.05) for y in (-D + 0.005, D - 0.02) for z in (-0.17, 0.17)] +
              [(x, -D - 0.008, z) for x in (-W + 0.01, BX - 0.035) for z in (-0.155, 0.155)], "frame")
    body.ring_solid((LENS.x, -D - 0.010, LENS.z), 0.042, 0.030, 0.010, "metal", segs=12, plane="XZ")

    # --- belt clip on the back: bridge at the top, spring plate hanging down with a gap for the belt
    body.hull([(x, y, z) for x in (-0.10, 0.10) for y in (D + 0.008, CLIP_Y) for z in (0.13, 0.19)], "frame")
    body.cbox((0.0, CLIP_Y - 0.011, -0.01), (0.20, 0.022, 0.38), "metal")
    body.bevel_on = False
    for k in range(3):
        body.cbox((0.0, CLIP_Y + 0.002, -0.12 + k * 0.06), (0.14, 0.006, 0.02), "rubber")
    body.bevel_on = True

    # --- glow: cyan bars on the emitter block front and on both side faces
    glow.cbox((BX, -D - 0.014, -0.045), (0.032, 0.012, 0.19), "glow")
    glow.cbox((W + 0.006, -0.02, 0.0), (0.012, 0.035, 0.22), "glow")
    glow.cbox((BX - 0.056, -0.02, 0.0), (0.012, 0.035, 0.22), "glow")

    # --- emitter lens: hexagonal glass, origin at its rear centre so it tilts in its housing
    lens = Part("EmitterLens", pivot=tuple(LENS), glow=True, smooth_angle=20)
    lens.cyl(tuple(LENS), (LENS.x, LENS.y - 0.016, LENS.z), 0.029, "glow", segs=6, r1=0.021, smooth=False)

    # --- screen (own texture: "two people" icon on a dark display)
    scr = Part("Screen", bevel=0.0, smooth_angle=60)
    scr.own_texture = True
    scr.poly_solid(octa(0.198, 0.153, 0.028), "XZ", 0.003, "screen", center=-D - 0.010)

    parts = {"Body": body, "Screen": scr, "EmitterLens": lens, "Glow": glow}
    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    for static in ("Body", "Glow", "Screen"):
        parts[static].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0),
               "Emitter": tuple(Vector((LENS.x, LENS.y - 0.016, LENS.z)) + off),
               "ScreenIcon": tuple(Vector((0.0, -D - 0.013, 0.0)) + off)}
    return parts, sockets


# ---------------------------------------------------------------------------------------------------------------------
OFF = -GRIP_LOCAL
F = [(1, -1)]
B = [(1, 1)]


def P(x, y, z):
    return (x + OFF.x, y + OFF.y, z + OFF.z)


def _person(dx, dz, s=1.0):
    """Head + shoulders silhouette around (dx, dz), as (x, z) polygons."""
    head = [(dx + 0.036 * s * c, dz + 0.05 * s + 0.036 * s * n) for (c, n) in
            [(1, 0), (0.71, 0.71), (0, 1), (-0.71, 0.71), (-1, 0), (-0.71, -0.71), (0, -1), (0.71, -0.71)]]
    sh = [(-0.07, -0.10), (0.07, -0.10), (0.07, -0.045), (0.05, -0.015), (0.02, -0.002), (-0.02, -0.002),
          (-0.05, -0.015), (-0.07, -0.045)]
    body = [(dx + x * s, dz + z * s) for (x, z) in sh]
    return head, body


def _screen_frame():
    d = []
    ys = -D - 0.013
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * 0.165, sz * 0.12
            pts = [P(cx + 0.008 * c, ys, cz + 0.008 * n) for (c, n) in
                   [(1, 0), (0.7, 0.7), (0, 1), (-0.7, 0.7), (-1, 0), (-0.7, -0.7), (0, -1), (0.7, -0.7)]]
            d.append(Decal(pts, F, "dot", regions=["screen"]))
    return d


def _icon_two_people():
    ys = -D - 0.013
    d = []
    # back figure (left, slightly higher), then the front figure with a dark outline so the two read separately
    for (dx, dz, s, outline) in ((-0.040, 0.012, 0.92, False), (0.035, -0.010, 1.0, True)):
        head, body = _person(dx, dz, s)
        if outline:
            ho, bo = _person(dx, dz, s * 1.16)
            d.append(Decal([P(x, ys, z) for (x, z) in ho], F, "screen", regions=["screen"]))
            d.append(Decal([P(x, ys, z) for (x, z) in bo], F, "screen", regions=["screen"]))
        d.append(Decal([P(x, ys, z) for (x, z) in head], F, "icon", regions=["screen"]))
        d.append(Decal([P(x, ys, z) for (x, z) in body], F, "icon", regions=["screen"]))
    return d


def _icon_hourglass():
    ys = -D - 0.013

    def q(pts, col):
        return Decal([P(x, ys, z) for (x, z) in pts], F, col, regions=["screen"])
    return [
        q([(-0.065, 0.098), (0.065, 0.098), (0.065, 0.118), (-0.065, 0.118)], "icon"),
        q([(-0.065, -0.118), (0.065, -0.118), (0.065, -0.098), (-0.065, -0.098)], "icon"),
        q([(-0.052, 0.098), (0.052, 0.098), (0.010, 0.0), (-0.010, 0.0)], "icon"),
        q([(-0.010, 0.0), (0.010, 0.0), (0.052, -0.098), (-0.052, -0.098)], "icon"),
        q([(-0.034, 0.088), (0.034, 0.088), (0.003, 0.012), (-0.003, 0.012)], "screen"),
        q([(-0.003, -0.012), (0.003, -0.012), (0.034, -0.088), (-0.034, -0.088)], "screen"),
        q([(-0.030, -0.086), (0.030, -0.086), (0.0, -0.045)], "sand"),
        q([(-0.016, 0.060), (0.016, 0.060), (0.0, 0.035)], "sand"),
    ]


def _shell_decals():
    d = []
    # panel grooves on the front shell, either side of the bezel
    for sx in (-1, 1):
        x0, x1 = sorted((sx * 0.255, sx * 0.285))
        d.append(Decal([P(x0, -D, -0.12), P(x1, -D, -0.12), P(x1, -D, -0.118), P(x0, -D, -0.118)], F, "groove",
                       height=-1.0, regions=["shell"]))
        d.append(Decal([P(x0, -D, 0.12), P(x1, -D, 0.12), P(x1, -D, 0.122), P(x0, -D, 0.122)], F, "groove",
                       height=-1.0, regions=["shell"]))
    # vent slots on the emitter block front, below the light bar
    for k in range(3):
        z = -0.155 + k * 0.014
        d.append(Decal([P(BX - 0.03, -D, z), P(BX + 0.03, -D, z), P(BX + 0.03, -D, z + 0.006),
                        P(BX - 0.03, -D, z + 0.006)], F, "groove", height=-1.0, regions=["frame"]))
    # orange wear marks on the corner caps (front faces), as on the sheet
    for sx in (-1, 1):
        for sz in (-1, 1):
            cx, cz = sx * 0.222, sz * 0.248
            d.append(Decal([P(cx - 0.016, -D - 0.025, cz - 0.006), P(cx + 0.016, -D - 0.025, cz - 0.006),
                            P(cx + 0.016, -D - 0.025, cz + 0.006), P(cx - 0.016, -D - 0.025, cz + 0.006)], F, "tag",
                           regions=["armor"]))
    # orange tag on the back plate (below the clip), slot in the top rail
    d.append(Decal([P(-0.07, D, -0.215), P(0.07, D, -0.215), P(0.07, D, -0.19), P(-0.07, D, -0.19)], B, "tag",
                   regions=["frame"]))
    d.append(Decal([P(-0.10, 0, HZ + 0.045), P(0.10, 0, HZ + 0.045), P(0.10, 0.012, HZ + 0.045),
                    P(-0.10, 0.012, HZ + 0.045)], [(2, 1)], "groove", height=-1.0, regions=["frame"]))
    return d


DECALS_READY = _shell_decals() + _screen_frame() + _icon_two_people()
DECALS_COOLDOWN = _shell_decals() + _screen_frame() + _icon_hourglass()


def _skin(tier):
    pal = {"shell": hexc("#5A5751"), "armor": hexc("#3A3936"), "frame": hexc("#1E2023"), "metal": hexc("#8A9098"),
           "rubber": hexc("#151617"), "accent": hexc("#FF7A1A"), "screen": hexc("#081018"), "icon": hexc("#EAF6FF"),
           "sand": hexc("#35C8FF"), "groove": hexc("#141618"), "tag": hexc("#FF7A1A"), "dot": hexc("#3E4852")}
    return {"tier": tier, "palette": pal, "glow": [53, 200, 255]}


SPEC = {
    "id": ID,
    "displayName": "Decoy Projector",
    "category": "gadgets",
    "kind": "decoy_projector",
    "reference": "decoy_projector.png",
    "ref_crop": (0.012, 0.625, 0.148, 0.782),
    "budget": 3000,
    "mat_prefix": "Decoy",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.55, "metal": 0.45},
        "armor": {"color": "armor", "rough": 0.50, "metal": 0.40},
        "frame": {"color": "frame", "rough": 0.60, "metal": 0.20},
        "metal": {"color": "metal", "rough": 0.30, "metal": 0.95},
        "rubber": {"color": "rubber", "rough": 0.85, "metal": 0.0},
        "accent": {"color": "accent", "rough": 0.45, "metal": 0.2},
        "screen": {"color": "screen", "rough": 0.15, "metal": 0.0},
    },
    "decals": DECALS_READY,
    "own_variants": {"Screen": {"cooldown": DECALS_COOLDOWN}},
    "skins": [_skin("standard")],
    "palette_keys": {"primary": "shell", "secondary": "frame", "accent": "accent"},
    "hand_sockets": ["Grip"],
    "wear_proxy": {"size": (1.6, 1.0, 1.4)},
    "hero_dir": (-0.85, -1.0, 0.45),
    "hero_dist": 2.4,
    "hands_dir": (-1.0, -1.1, 0.45),
    "hands_target": (-0.05, -0.25, 0.0),
    "hands_dist": 1.5,
    "moved_dir": (-0.7, -1.0, 0.35),
    "rig_moves": {"EmitterLens": ("X", 20, (0, 0, 0))},
    "rig_extra": {
        "emitter": {"part": "EmitterLens", "axis": "X", "minDeg": -15, "maxDeg": 25, "socket": "Emitter",
                    "beamDir": [0, -1, 0]},
        "screenStates": {"ready": f"textures/{ID}_screen.png", "cooldown": f"textures/{ID}_screen_cooldown.png"},
        "wear": {"mount": "hip", "socket": "Grip", "note": "Grip is the clip's outer face; the back (+Y) faces the body"},
    },
    "glow_strength": 3.0,
    "icon": True,
    "notes": "Belt-worn ability device, fictional prop. Grip = outer face of the belt clip (it sits on the hip, back "
             "faces +Y). Emitter = front of the hexagonal lens on the asset's right; the beam leaves along -Y. "
             "EmitterLens tilts about local X to aim (origin at the lens rear centre). ScreenIcon = centre of the "
             "front screen surface. Screen has its own emissive texture; textures/" + ID + "_screen_cooldown.png is "
             "the hourglass state on the same UVs for the cooldown phase.",
}
