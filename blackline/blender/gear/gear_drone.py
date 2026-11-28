"""Recon Drone (gadget_recon_drone.png): the gear lane's real rig test.

Quad X layout, nose along -Y. Parts: Body (chassis, top cover, arms, motor pods, rotor guards, skids, antennas, yoke),
Rotor_FL/FR/BL/BR (3-blade props; origin on the hub, spin about local Z), Gimbal (camera ball; origin on its pitch
axle, pitches about local X), Lens (rides with the gimbal: same origin), Glow (orange accent strips).
Left = +X (the asset's right-hand side is -X, contract section 2): FL = (+X, -Y), FR = (-X, -Y), BL = (+X, +Y),
BR = (-X, +Y).
Modelled around the chassis centre, then shifted so the Grip (rear edge of the chassis, where the hand holds it before
launch) is the origin.
"""
import math

from mathutils import Vector

from gear_lib import Decal, Part, Sheet, circle_pts, hexc

ID = "recon_drone"

HX, HY = 0.90, 0.72           # hub offsets -> rotor span 2 * (0.90 + 0.46) = 2.72 studs
HUB_Z = 0.10                  # top of the motor pod = rotor hub plane
GUARD_R_OUT, GUARD_R_IN = 0.46, 0.425
S = 1.22                      # chassis scale: the sheet body is bigger relative to the rotors
GIMBAL = Vector((0.0, -0.58, -0.25))   # pitch axle centre (local)
GIMBAL_R = 0.165
GRIP_LOCAL = Vector((0.0, 1.00, 0.025))
HUBS = {"FL": (HX, -HY), "FR": (-HX, -HY), "BL": (HX, HY), "BR": (-HX, HY)}


def C(pts):
    return [(x * S, y * S, z * S) for (x, y, z) in pts]


def build():
    body = Part("Body", bevel=0.012, bevel_segments=1, smooth_angle=30)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- chassis: faceted lower hull + armoured top cover (separate shells, slight overlap)
    body.hull(C([(sx * 0.27, y, -0.12) for sx in (-1, 1) for y in (-0.40, 0.44)] +
              [(sx * 0.33, y, 0.02) for sx in (-1, 1) for y in (-0.52, 0.50)] +
              [(sx * 0.24, y, 0.10) for sx in (-1, 1) for y in (-0.46, 0.46)]), "frame")
    body.hull(C([(sx * 0.30, y, 0.06) for sx in (-1, 1) for y in (-0.50, 0.48)] +
              [(sx * 0.22, -0.58, 0.04) for sx in (-1, 1)] +
              [(sx * 0.20, y, 0.24) for sx in (-1, 1) for y in (-0.34, 0.36)] +
              [(sx * 0.10, -0.44, 0.20) for sx in (-1, 1)]), "shell")
    # rear battery pack + top vent block
    body.hull(C([(sx * 0.17, y, z) for sx in (-1, 1) for y in (0.40, 0.58) for z in (-0.06, 0.14)]), "frame")
    body.cbox((0.0, 0.05 * S, 0.255 * S), (0.22 * S, 0.30 * S, 0.04), "metal")
    # side armour panels (olive accent plates on the hull flanks)
    for sx in (-1, 1):
        body.hull(C([(sx * 0.335, y, z) for y in (-0.36, 0.30) for z in (-0.06, 0.04)] +
                    [(sx * 0.30, y, z) for y in (-0.40, 0.34) for z in (-0.08, 0.06)]), "olive")

    # --- arms, motor pods, guards, struts
    for key, (hx, hy) in HUBS.items():
        sx, sy = (1 if hx > 0 else -1), (1 if hy > 0 else -1)
        root = Vector((sx * 0.26 * S, sy * 0.30 * S, 0.0))
        hub = Vector((hx, hy, 0.0))
        body.beam(root, hub - (hub - root).normalized() * 0.06, 0.12, 0.10, "frame")
        body.cyl((hx, hy, -0.06), (hx, hy, HUB_Z - 0.01), 0.085, "metal", segs=12)
        body.cyl((hx, hy, -0.09), (hx, hy, -0.06), 0.07, "frame", segs=12)
        body.bevel_on = False
        body.ring_solid((hx, hy, 0.05), GUARD_R_OUT, GUARD_R_IN, 0.055, "frame", segs=24)
        # two struts from the motor pod to the guard (outboard side)
        out = Vector((sx, sy, 0)).normalized()
        for ang in (-50, 50):
            dv = Vector((out.x * math.cos(math.radians(ang)) - out.y * math.sin(math.radians(ang)),
                         out.x * math.sin(math.radians(ang)) + out.y * math.cos(math.radians(ang)), 0))
            body.beam(hub + dv * 0.08 + Vector((0, 0, -0.02)), hub + dv * (GUARD_R_IN + 0.01) + Vector((0, 0, 0.02)),
                      0.035, 0.03, "frame")
        # glow: outboard arc on the guard rim + strip along the arm top
        a0 = math.atan2(sy, sx)
        arc_o, arc_i = [], []
        for k in range(7):
            a = a0 - math.radians(55) + math.radians(110) * k / 6
            arc_o.append((hx + math.cos(a) * (GUARD_R_OUT + 0.006), hy + math.sin(a) * (GUARD_R_OUT + 0.006)))
            arc_i.append((hx + math.cos(a) * (GUARD_R_OUT - 0.004), hy + math.sin(a) * (GUARD_R_OUT - 0.004)))
        sh = Sheet()
        sh.strip(arc_o, arc_i, "glow")
        glow.solid(sh, "XY", 0.022, center=0.05)
        body.bevel_on = True
        a_mid = root + (hub - root) * 0.25
        a_end = root + (hub - root) * 0.70
        glow.beam(a_mid + Vector((0, 0, 0.052)), a_end + Vector((0, 0, 0.052)), 0.03, 0.008, "glow")

    # --- landing skids
    body.bevel_on = False
    for sx in (-1, 1):
        x = sx * 0.24 * S
        zs = -0.38 * S
        body.beam((x, -0.34 * S, zs), (x, 0.34 * S, zs), 0.05, 0.05, "frame")
        body.beam((x, -0.34 * S, zs), (x, -0.44 * S, zs + 0.08), 0.05, 0.05, "frame")
        body.beam((x, 0.34 * S, zs), (x, 0.44 * S, zs + 0.08), 0.05, 0.05, "frame")
        for y in (-0.20 * S, 0.22 * S):
            body.beam((x, y, zs), (sx * 0.18 * S, y, -0.10 * S), 0.045, 0.045, "frame")

    # --- antennas (rear top)
    for sx in (-1, 1):
        body.cyl((sx * 0.13 * S, 0.30 * S, 0.24 * S), (sx * 0.15 * S, 0.36 * S, 0.56 * S), 0.02, "metal", segs=8)
        body.cyl((sx * 0.15 * S, 0.36 * S, 0.56 * S), (sx * 0.15 * S, 0.365 * S, 0.60 * S), 0.03, "frame", segs=8)

    body.bevel_on = True
    # --- gimbal yoke (static, part of Body)
    for sx in (-1, 1):
        body.beam((sx * 0.205, GIMBAL.y + 0.06, -0.10), (sx * 0.205, GIMBAL.y, GIMBAL.z), 0.04, 0.07, "frame")
    body.beam((-0.225, GIMBAL.y + 0.07, -0.11), (0.225, GIMBAL.y + 0.07, -0.11), 0.09, 0.06, "frame")

    # --- chassis glow strips (front flanks + rear light bar)
    for sx in (-1, 1):
        glow.beam((sx * 0.336 * S, -0.30 * S, -0.015 * S), (sx * 0.336 * S, 0.10 * S, -0.015 * S), 0.012, 0.03, "glow")
    glow.beam((-0.12 * S, 0.585 * S, 0.08 * S), (0.12 * S, 0.585 * S, 0.08 * S), 0.03, 0.014, "glow")
    glow.beam((-0.08 * S, -0.585 * S, 0.035 * S), (0.08 * S, -0.585 * S, 0.035 * S), 0.03, 0.014, "glow")

    parts = {"Body": body}

    # --- rotors: hub cap + 3 pitched blades, origin on the hub (top of the motor pod)
    for key, (hx, hy) in HUBS.items():
        r = Part(f"Rotor_{key}", pivot=(hx, hy, HUB_Z), bevel=0.0, smooth_angle=40)
        r.cyl((hx, hy, HUB_Z), (hx, hy, HUB_Z + 0.05), 0.055, "metal", segs=12)
        r.sphere((hx, hy, HUB_Z + 0.05), 0.04, "hubcap", segs=10, rings=4, scale=(1, 1, 0.6), cut_below=0)
        spin = 1 if key in ("FL", "BR") else -1
        for k in range(3):
            a = math.radians(30 + 120 * k)
            ca, sa = math.cos(a), math.sin(a)
            pitch = 0.012 * spin
            pts = []
            for (t, w0) in ((0.045, 0.030), (0.20, 0.040), (0.37, 0.026)):
                for s in (-1, 1):
                    px = hx + ca * t - sa * s * w0
                    py = hy + sa * t + ca * s * w0
                    pz = HUB_Z + 0.025 + s * pitch
                    pts += [(px, py, pz - 0.006), (px, py, pz + 0.006)]
            r.hull(pts, "blade")
        parts[f"Rotor_{key}"] = r

    # --- gimbal: camera ball + axle stubs; Lens: barrel + glass (same pivot so it rides with the gimbal)
    gim = Part("Gimbal", pivot=tuple(GIMBAL), bevel=0.0, smooth_angle=50)
    gim.sphere(tuple(GIMBAL), GIMBAL_R, "frame", segs=16, rings=10)
    gim.cyl((-0.20, GIMBAL.y, GIMBAL.z), (0.20, GIMBAL.y, GIMBAL.z), 0.04, "metal", segs=12)
    gim.cyl((0, GIMBAL.y - 0.02, GIMBAL.z + 0.14), (0, GIMBAL.y + 0.08, GIMBAL.z + 0.14), 0.035, "metal", segs=10)
    parts["Gimbal"] = gim
    lens = Part("Lens", pivot=tuple(GIMBAL), bevel=0.0, smooth_angle=50)
    lens.cyl((0, GIMBAL.y - 0.12, GIMBAL.z), (0, GIMBAL.y - 0.205, GIMBAL.z), 0.105, "metal", segs=16)
    lens.cyl((0, GIMBAL.y - 0.205, GIMBAL.z), (0, GIMBAL.y - 0.218, GIMBAL.z), 0.112, "frame", segs=16)
    lens.cyl((0, GIMBAL.y - 0.190, GIMBAL.z), (0, GIMBAL.y - 0.212, GIMBAL.z), 0.080, "glass", segs=16)
    parts["Lens"] = lens
    parts["Glow"] = glow

    eye_local = Vector((0, GIMBAL.y - 0.212, GIMBAL.z))
    off = -GRIP_LOCAL
    for p in parts.values():
        p.shift(off)
    for static in ("Body", "Glow"):  # static parts keep their origin on the Grip
        parts[static].pivot = Vector((0.0, 0.0, 0.0))
    sockets = {"Grip": (0.0, 0.0, 0.0), "CameraEye": tuple(eye_local + off)}
    return parts, sockets


def _decals():
    off = -GRIP_LOCAL
    Z = [(2, 1)]
    d = []

    def P(x, y, z, s=S):
        return (x * s + off.x, y * s + off.y, z * s + off.z)
    # winged emblem on the top cover (original mark: two swept wings around a chevron)
    wing_l = [(0.0, -0.16), (0.05, -0.10), (0.15, -0.20), (0.11, -0.05), (0.03, 0.00), (0.0, -0.04)]
    for s in (1, -1):
        d.append(Decal([P(s * x, y, 0.24) for (x, y) in (wing_l if s > 0 else wing_l[::-1])], Z, "mark",
                       regions=["shell"]))
    d.append(Decal([P(-0.035, 0.02, 0.24), P(0.035, 0.02, 0.24), P(0.0, 0.09, 0.24)], Z, "mark", regions=["shell"]))
    # panel grooves on the top cover
    for (x0, y0, x1, y1) in ((-0.20, 0.16, 0.20, 0.17), (-0.20, -0.28, 0.20, -0.27), (-0.005, 0.17, 0.005, 0.34)):
        d.append(Decal([P(x0, y0, 0.24), P(x1, y0, 0.24), P(x1, y1, 0.24), P(x0, y1, 0.24)], Z, "groove",
                       height=-1.0, regions=["shell"]))
    # vent slots on the top vent block
    for k in range(5):
        y = -0.07 + k * 0.05
        d.append(Decal([P(-0.09, y, 0.28), P(0.09, y, 0.28), P(0.09, y + 0.018, 0.28), P(-0.09, y + 0.018, 0.28)], Z,
                       "groove", height=-1.0, regions=["metal"]))
    # orange accent panels on the shell front flanks
    for s in (1, -1):
        d.append(Decal([P(s * 0.20, -0.30, 0.24), P(s * 0.27, -0.30, 0.24), P(s * 0.27, -0.12, 0.24),
                        P(s * 0.20, -0.12, 0.24)], Z, "accent", regions=["shell"]))
    # lens glass: blue iris
    lens_y = GIMBAL.y - 0.212
    pts = [P(math.cos(a) * 0.04, lens_y, GIMBAL.z + math.sin(a) * 0.04, 1.0) for a in [k * math.pi / 8 for k in range(16)]]
    d.append(Decal(pts, [(1, -1)], "iris", rough=0.05, regions=["glass"]))
    return d


SPEC = {
    "id": ID,
    "displayName": "Recon Drone",
    "category": "gadgets",
    "kind": "drone",
    "reference": "gadget_recon_drone.png",
    "ref_crop": (0.0, 0.69, 0.27, 0.99),
    "budget": 5000,
    "mat_prefix": "Drone",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "shell": {"color": "shell", "rough": 0.45, "metal": 0.35},
        "frame": {"color": "frame", "rough": 0.60, "metal": 0.15},
        "olive": {"color": "olive", "rough": 0.55, "metal": 0.2},
        "metal": {"color": "metal", "rough": 0.32, "metal": 0.9},
        "blade": {"color": "blade", "rough": 0.50, "metal": 0.1},
        "hubcap": {"color": "hubcap", "rough": 0.20, "metal": 0.3},
        "glass": {"color": "glass", "rough": 0.05, "metal": 0.0},
    },
    "decals": _decals(),
    "skins": [{"tier": "standard", "glow": [255, 122, 26], "palette": {
        "shell": hexc("#2B2D31"), "frame": hexc("#1D1E21"), "olive": hexc("#4A4F38"), "metal": hexc("#7C828A"),
        "blade": hexc("#18191B"), "hubcap": hexc("#3CA6FF"), "glass": hexc("#0B1622"), "iris": hexc("#2E8CFF"),
        "mark": hexc("#E6E4DE"), "groove": hexc("#141517"), "accent": hexc("#FF7A1A")}}],
    "palette_keys": {"primary": "shell", "secondary": "olive", "accent": "accent"},
    "hand_sockets": ["Grip"],
    "hero_dir": (1.0, -0.9, 0.75),
    "hands_dir": (1.0, 1.1, 0.8),
    "moved_dir": (1.0, -1.0, 0.9),
    "rig_moves": {"Rotor_FL": ("Z", 45, (0, 0, 0)), "Rotor_FR": ("Z", 45, (0, 0, 0)), "Rotor_BL": ("Z", 45, (0, 0, 0)),
                  "Rotor_BR": ("Z", 45, (0, 0, 0)), "Gimbal": ("X", 30, (0, 0, 0)), "Lens": ("X", 30, (0, 0, 0))},
    "rig_extra": {"rotorSpin": {"Rotor_FL": 1, "Rotor_BR": 1, "Rotor_FR": -1, "Rotor_BL": -1},
                  "gimbal": {"part": "Gimbal", "axis": "X", "minDeg": -60, "maxDeg": 20, "riders": ["Lens"]}},
    "glow_strength": 6.0,
    "notes": "Rotors spin about their local Z (hub origin). Gimbal pitches about local X at its axle; Lens shares the "
             "Gimbal pivot and must be rotated with it (weld Lens to Gimbal). Glow = orange guard arcs, arm strips "
             "and chassis light bars. Grip = rear edge of the chassis, where the hand holds it before launch.",
}
