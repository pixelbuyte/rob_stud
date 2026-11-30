"""Tactical Baton (melee_tactical_baton.png). Telescoping baton, a fictional cosmetic melee item.

Axis along Y, striking end at the front (-Y). Body is the handle: a pommel cap with an orange triangle emblem on its
end face, a knurled rubber grip, metal collars with orange rings, and the front collar the shaft slides out of.
Shaft_Inner is the telescoping section: an inner tube with two collars (orange painted rings) and a chamfered tip cap
with a triangle on its end. Its origin is at the base (rear end) of the tube, and it slides along -Y.
REST POSE = COLLAPSED (the shaft sits inside the handle, only the tip cap shows). Extended = Shaft_Inner moved
EXTEND studs along -Y, which matches the sheet. Hero, orthos, skins and icon show the extended pose;
rigcheck_moved.png shows the collapsed rest pose.
Origin = Grip = centre of the knurled grip.
Glow: the orange accent rings on the handle and the pommel triangle. The game can colour them per skin.
Sockets: Grip, Tip (tip cap end at REST; it moves with Shaft_Inner, so add EXTEND along -Y when deployed),
TipExtended (same point when extended), Back.
Length: 0.88 collapsed, 1.50 extended. The contract has no baton row.
"""

from gear_lib import Decal, Part, Sheet, hexc

ID = "tactical_baton"
EXTEND = 0.62
BASE_Y = 0.18          # Shaft_Inner rear end (its origin) at rest
TIP_Y = -0.525         # tip cap end at rest
COIL_Y = -0.470        # Coil centre (its origin) at rest, on the tip cap


def build():
    body = Part("Body", bevel=0.006, bevel_segments=1, smooth_angle=34)
    glow = Part("Glow", glow=True, smooth_angle=60)

    # --- handle: pommel cap, grip, collars (cylinders along Y)
    body.cyl((0, 0.300, 0), (0, 0.362, 0), 0.062, "cap", segs=8, r1=0.050)          # pommel cap (chamfered end)
    body.cyl((0, 0.262, 0), (0, 0.300, 0), 0.062, "metal", segs=8)
    body.cyl((0, -0.215, 0), (0, 0.262, 0), 0.056, "grip", segs=10)                  # knurled grip
    body.cyl((0, -0.300, 0), (0, -0.215, 0), 0.062, "metal", segs=8)                  # collar with ring
    body.cyl((0, -0.395, 0), (0, -0.300, 0), 0.054, "tube", segs=10)
    body.cyl((0, -0.440, 0), (0, -0.395, 0), 0.060, "metal", segs=8)                  # front collar
    # flat grip plates on the collar section (the sheet's slotted panels)
    for s in (1, -1):
        body.cbox((s * 0.050, -0.348, 0.0), (0.012, 0.07, 0.042), "cap")

    # --- glow: rings and pommel triangle
    glow.cyl((0, 0.248, 0), (0, 0.262, 0), 0.0585, "glow", segs=8)
    glow.cyl((0, -0.265, 0), (0, -0.250, 0), 0.0635, "glow", segs=8)
    tri_o = [(0.0, 0.030), (-0.027, -0.017), (0.027, -0.017)]
    tri_i = [(0.0, 0.017), (-0.015, -0.009), (0.015, -0.009)]
    ts = Sheet()
    ts.ring(tri_o, tri_i, "glow")
    glow.solid(ts, "XZ", 0.002, center=0.3635)

    # --- Shaft_Inner (rest = collapsed): tube, two collars, tip cap
    sh = Part("Shaft_Inner", pivot=(0.0, BASE_Y, 0.0), bevel=0.005, bevel_segments=1, smooth_angle=34)
    sh.cyl((0, -0.445, 0), (0, BASE_Y, 0), 0.040, "inner", segs=10)
    for y in (-0.10, 0.06):
        sh.cyl((0, y - 0.022, 0), (0, y + 0.022, 0), 0.047, "metal", segs=8)
        sh.cyl((0, y - 0.006, 0), (0, y + 0.006, 0), 0.048, "accent", segs=8)
    sh.cyl((0, -0.495, 0), (0, -0.445, 0), 0.058, "cap", segs=8)
    sh.cyl((0, TIP_Y, 0), (0, -0.495, 0), 0.048, "cap", segs=8, r1=0.058)

    # --- Coil (Kinetic Pulse): three emissive rings on the tip cap; rides with Shaft_Inner (weld it to the shaft)
    coil = Part("Coil", pivot=(0.0, COIL_Y, 0.0), glow=True, smooth_angle=60)
    for y in (COIL_Y + 0.016, COIL_Y, COIL_Y - 0.016):
        coil.cyl((0, y - 0.0035, 0), (0, y + 0.0035, 0), 0.0605, "glow", segs=8)

    sockets = {"Grip": (0.0, 0.0, 0.0), "Tip": (0.0, TIP_Y, 0.0), "TipExtended": (0.0, TIP_Y - EXTEND, 0.0),
               "Back": (0.0, 0.10, 0.06)}
    return {"Body": body, "Shaft_Inner": sh, "Coil": coil, "Glow": glow}, sockets


def _decals():
    d = []
    # knurling: crossed diagonal grooves on all four sides of the grip
    sides = [(0, 1), (0, -1), (2, 1), (2, -1)]
    for k in range(16):
        y = -0.20 + k * 0.029
        for s in sides:
            ax, sg = s
            if ax == 0:
                pts = [(sg * 0.056, y, -0.05), (sg * 0.056, y + 0.006, -0.05), (sg * 0.056, y + 0.028, 0.05),
                       (sg * 0.056, y + 0.022, 0.05)]
            else:
                pts = [(-0.05, y, sg * 0.056), (-0.05, y + 0.006, sg * 0.056), (0.05, y + 0.028, sg * 0.056),
                       (0.05, y + 0.022, sg * 0.056)]
            d.append(Decal(pts, [s], "knurl", height=-1.0, regions=["grip"]))
    # slot lines on the side plates and the triangle on the tip cap end (-Y face)
    for s in (1, -1):
        d.append(Decal([(s * 0.057, -0.375, -0.004), (s * 0.057, -0.322, -0.004), (s * 0.057, -0.322, 0.004),
                        (s * 0.057, -0.375, 0.004)], [(0, s)], "accent", regions=["cap"]))
    tri = [(0.0, TIP_Y, 0.028), (0.026, TIP_Y, -0.016), (-0.026, TIP_Y, -0.016)]
    d.append(Decal(tri, [(1, -1)], "accent", regions=["cap"]))
    tri_in = [(0.0, TIP_Y, 0.015), (0.014, TIP_Y, -0.008), (-0.014, TIP_Y, -0.008)]
    d.append(Decal(tri_in, [(1, -1)], "cap", regions=["cap"]))
    return d


def _skin(tier, grip, tube, metal, cap, inner, accent, glow, animated=False):
    pal = {"grip": hexc(grip), "tube": hexc(tube), "metal": hexc(metal), "cap": hexc(cap), "inner": hexc(inner),
           "accent": hexc(accent), "knurl": hexc(grip) * 0.55}
    s = {"tier": tier, "palette": pal, "glow": [int(c) for c in hexc(glow) * 255]}
    if animated:
        s["animated"] = True
    return s


SPEC = {
    "id": ID,
    "displayName": "Tactical Baton",
    "category": "melee",
    "kind": "baton",
    "reference": "melee_tactical_baton.png",
    "ref_crop": (0.62, 0.43, 0.76, 0.80),
    "budget": 2000,
    "mat_prefix": "Baton",
    "atlas": 1024,
    "build": build,
    "region_mats": {
        "grip": {"color": "grip", "rough": 0.85, "metal": 0.0},
        "tube": {"color": "tube", "rough": 0.45, "metal": 0.6},
        "metal": {"color": "metal", "rough": 0.35, "metal": 0.9},
        "cap": {"color": "cap", "rough": 0.50, "metal": 0.5},
        "inner": {"color": "inner", "rough": 0.30, "metal": 0.95},
        "accent": {"color": "accent", "rough": 0.40, "metal": 0.2},
    },
    "decals": _decals(),
    "skins": [
        _skin("standard", "#1C1D20", "#2B2D31", "#3A3D42", "#24262A", "#4A4E55", "#FF7A1A", "#FF7A1A"),
        _skin("rare", "#1A1E24", "#2E3846", "#4A5666", "#26303C", "#6A7888", "#3C8CFF", "#3C8CFF"),
        _skin("premium", "#22201D", "#E6E4DE", "#C9A04A", "#D8D4CA", "#C9A04A", "#C9A04A", "#FFBE50"),
        _skin("animated", "#1B1822", "#3A2A5C", "#4A3A6A", "#2E2545", "#5A4A7A", "#A856FF", "#A856FF",
              animated=True),
    ],
    "palette_keys": {"primary": "tube", "secondary": "grip", "accent": "accent"},
    "hand_sockets": ["Grip"],
    "display_pose": {"Shaft_Inner": ("Y", 0, (0.0, -EXTEND, 0.0)), "Coil": ("Y", 0, (0.0, -EXTEND, 0.0))},
    "hero_dir": (1.0, 0.35, 0.55),
    "hero_up": (0.0, -0.40, 1.0),
    "hero_dist": 1.7,
    "moved_dir": (1.0, 0.35, 0.55),
    "rig_extra": {
        "shaft": {"part": "Shaft_Inner", "axis": [0, -1, 0], "extendDist": EXTEND, "restState": "collapsed",
                  "tipSocketMoves": True, "riders": ["Coil"]},
        # Kinetic Pulse (EQUIPMENT_SPEC.md section 3): a ground slam; the baton tip strikes the floor and a 5 m
        # ring (5 x 3.57 = 17.85 studs) spreads from the floor impact point after a 0.35 s windup
        "coil": {"part": "Coil", "ridesWith": "Shaft_Inner", "ability": "Kinetic Pulse", "power": "kinetic_pulse",
                 "socket": "TipExtended", "radiusStuds": 17.85, "windupSeconds": 0.35},
    },
    "notes": "Melee baton: Body (handle) + Shaft_Inner (telescoping, origin at its rear end, slides EXTEND studs along "
             "-Y to deploy; rest = collapsed) + Coil (emissive rings on the tip cap, rides with Shaft_Inner; light it for "
             "Kinetic Pulse, the ground slam) + Glow (orange rings and pommel triangle). Tip is the tip-cap end at "
             "rest; TipExtended is the same point when deployed. Length 0.88 collapsed, 1.50 extended.",
}
