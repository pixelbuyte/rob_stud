"""R-90 Striker - compact close-range rifle (bullpup). Reference: docs/blackline/reference/weapon_r90_striker.png.

Measured from the sheet's 3/4 final view (about 400 px per stud at 3.03 studs overall, Grip at the origin):
  muzzle tip y -1.78, rear y +1.25, body z 0.13..0.74, rail top z 0.89, optic top z 1.18, grip foot z -0.57.
Layout: orange wedge muzzle shroud, off-white upper shell over a black body, boxed optic on a top rail, a
triangular thumbhole grip (front leg is the pistol grip), and the mag behind the grip under the rear block.
The bolt handle and ejection port are on the right side of the rear block (the sheet shows the left side only).
The optic is a short open frame, as compact as the sheet's (0.28 long around a 0.21 x 0.18 window before WIDTH),
with no lens or panel, so the ADS camera looks straight through it. Its lights are a three-sided rim on the frame's
front face and a bar on each outer side. Nothing glows inside the window; from the aiming eye only a thin sliver of
each side bar's rear edge shows beside the frame.
"""

import math

ID = "r90_striker"
DISPLAY = "R-90 Striker"
KIND = "rifle"
CODE = "R90"
REFERENCE = "weapon_r90_striker.png"

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black body, rail, grip, rear block
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # graphite inset panels, mag
    "white":  dict(rgb=(226, 226, 222), rough=0.40, metal=0.10),  # upper shell
    "orange": dict(rgb=(236, 108, 22), rough=0.45, metal=0.15),   # muzzle shroud
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # bolt, trigger, charm chain
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, port, well, optic interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(190, 120, 255),
         palette={"orange": dict(rgb=(112, 64, 196)), "white": dict(rgb=(214, 216, 226))}),
]
WIDTH = 1.15
SIGHT_KIND = "optic"
ADS_VIEW = dict(distance=1.3, fov=58.0)   # mirrors adsDistance / adsFov in src/shared/Weapons/Registry.luau
FOREARM_R = (20.0, 45.0)
FOREARM_L = (35.0, 25.0)
MAG_SWING = 1.0                     # mag rocks back (bottom away from the grip) when it drops
PALETTE_SECONDARY = "white"
NOTES = (
    "Body, Mag, Bolt and Trigger share one material (M_R90_Body) and one 1024 atlas. Support is the "
    "palm's contact point on the underside of the fore-end, on the centre line (0.02 inside the surface): a hand "
    "centred on it wraps the fore-end. The optic is a short open frame (no glass, lens plane or panel): Sight is "
    "the centre of its opening, 0.121 from each side wall and 0.09 from roof and floor, mid-way along the frame, "
    "and the ADS line along -Y passes through it without touching anything. Nothing glows inside the window: the "
    "optic's lights are a three-sided rim on the frame's front face and a bar on each outer side (from the "
    "aiming eye only a thin sliver of each bar's rear edge shows beside the frame). Bullpup layout: the Mag is "
    "BEHIND the grip (MagWell y +0.85) "
    "and rocks back when it drops (positive rotation about X). The Bolt handle and ejection port are on the right "
    "side (-X) of the rear block; the Bolt travels +0.25 on Y inside the port. All X dimensions carry a 1.15 "
    "width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.box("Body", "frame", (-0.19, 0.19), (-1.08, 0.50), (0.13, 0.74), bevel=0.015, name="Core")
    g.prism("Body", "panel", [(-0.95, 0.20), (0.40, 0.20), (0.40, 0.50), (-0.84, 0.50)], "x", -0.198, 0.198,
            bevel=0.012, name="MidPanel")
    g.prism("Body", "white", [(-1.08, 0.36), (-0.93, 0.74), (0.70, 0.74), (0.56, 0.50), (0.26, 0.50), (0.18, 0.42),
                              (-0.08, 0.42), (-0.16, 0.50), (-0.86, 0.50), (-0.98, 0.36)], "x", -0.208, 0.208,
            bevel=0.015, name="UpperShell")
    g.frustum("Body", "orange", -1.06, (-0.20, 0.20, 0.13, 0.74), -1.78, (-0.12, 0.12, 0.25, 0.52), bevel=0.055,
              name="Shroud")
    g.box("Body", "dark", (-0.075, 0.075), (-1.80, -1.45), (0.30, 0.47), cut=True, name="ShroudBore")
    g.box("Body", "frame", (-0.214, 0.214), (-1.10, -1.02), (0.11, 0.76), bevel=0.015, name="Collar")
    # top rail with teeth, optic base and the optic: a short open frame (window 0.21 x 0.18 before WIDTH, centre
    # z 1.045) with all four walls from its front face to its back face
    g.box("Body", "frame", (-0.09, 0.09), (-1.00, 0.59), (0.74, 0.85), bevel=0.01, name="Rail")
    for i, y in enumerate((-0.92, -0.72, -0.52, -0.34, -0.16, 0.42)):
        g.box("Body", "frame", (-0.09, 0.09), (y, y + 0.10), (0.84, 0.89), bevel=0.008, name=f"RailTooth_{i}")
    g.box("Body", "frame", (-0.12, 0.12), (-0.04, 0.34), (0.84, 0.93), bevel=0.012, name="OpticBase")
    g.prism("Body", "frame", [(0.02, 0.92), (0.30, 0.92), (0.30, 1.15), (0.27, 1.18), (0.05, 1.18),
                              (0.02, 1.15)], "x", -0.14, 0.14, bevel=0.015, name="OpticHood")
    g.box("Body", "dark", (-0.105, 0.105), (-0.02, 0.34), (0.955, 1.135), cut=True, name="OpticWindow")
    # rear block with an inset panel for the model number
    g.prism("Body", "frame", [(0.46, 0.12), (1.19, 0.12), (1.25, 0.20), (1.25, 0.76), (1.17, 0.83), (0.60, 0.83),
                              (0.46, 0.70)], "x", -0.214, 0.214, bevel=0.025, name="RearBlock")
    g.prism("Body", "panel", [(0.62, 0.28), (1.17, 0.28), (1.17, 0.50), (0.70, 0.50)], "x", -0.222, 0.222,
            bevel=0.01, name="RearPanel")
    # fore-end, trigger guard, thumbhole grip
    g.prism("Body", "frame", [(-1.30, 0.08), (-1.22, 0.0), (-0.44, 0.0), (-0.44, 0.2), (-1.30, 0.2)], "x",
            -0.17, 0.17, bevel=0.02, name="ForeEnd")
    g.box("Body", "frame", (-0.045, 0.045), (-0.46, -0.12), (-0.02, 0.02), bevel=0.01, name="GuardBar")
    g.prism("Body", "frame", [(-0.17, 0.18), (0.07, 0.18), (0.27, -0.50), (0.02, -0.50)], "x", -0.125, 0.125,
            bevel=0.03, name="GripFront")
    g.prism("Body", "frame", [(0.40, 0.18), (0.62, 0.18), (0.34, -0.53), (0.12, -0.53)], "x", -0.125, 0.125,
            bevel=0.03, name="GripRear")
    g.box("Body", "frame", (-0.13, 0.13), (0.0, 0.34), (-0.57, -0.47), bevel=0.03, name="GripFoot")
    # cuts: mag well under the rear block, ejection port / bolt channel on the right side
    g.box("Body", "dark", (-0.14, 0.14), (0.63, 1.07), (0.05, 0.18), cut=True, name="MagWell")
    g.box("Body", "dark", (-0.26, -0.175), (0.56, 1.00), (0.50, 0.62), cut=True, name="Port")
    # charm under the shroud, in front of the support hand
    g.box("Body", "steel", (-0.018, 0.018), (-1.54, -1.50), (-0.05, 0.23), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -1.52, -0.14), "x", 0.10, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -1.62, -0.24), (0.03, -1.42, 0.21))

    # ---- moving parts -------------------------------------------------------------------------------------------------
    g.box("Mag", "panel", (-0.13, 0.13), (0.64, 1.06), (-0.30, 0.17), bevel=0.02, name="MagBody")
    g.box("Mag", "frame", (-0.14, 0.14), (0.62, 1.08), (-0.36, -0.28), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, 0.85, 0.17))
    g.box("Bolt", "steel", (-0.268, -0.182), (0.60, 0.70), (0.52, 0.60), bevel=0.012, name="BoltHandle")
    g.pivot("Bolt", (-0.225, 0.65, 0.56))
    g.prism("Trigger", "steel", [(-0.36, 0.12), (-0.31, 0.12), (-0.33, 0.04), (-0.37, 0.03)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.335, 0.12))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -0.70 + i * 0.135
        g.glow_side((y0, y0 + 0.09), (0.33, 0.46), 0.198, lean=0.45)       # the '///' light bars
    g.glow_side((0.80, 1.08), (0.715, 0.765), 0.214)                       # rear block top strip
    # optic lights, all facing away from the aiming eye: a rim on the frame's front face, a bar on each outer side
    g.glow_front((-0.124, -0.108), (0.965, 1.125), 0.02)
    g.glow_front((0.108, 0.124), (0.965, 1.125), 0.02)
    g.glow_front((-0.124, 0.124), (0.937, 0.952), 0.02)
    g.glow_side((0.09, 0.23), (1.01, 1.08), 0.14)

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -0.96, 0.02))       # palm contact: underside of the fore-end (z 0.0), 0.02 inside
    g.socket("Muzzle", (0.0, -1.78, 0.385))
    g.socket("Sight", (0.0, 0.16, 1.045))         # centre of the optic's opening, mid-way along the frame
    g.socket("MagWell", (0.0, 0.85, 0.17))
    g.socket("Eject", (-0.214, 0.80, 0.56))
    g.socket("Charm", (0.0, -1.52, 0.22))
    g.socket("Back", (0.0, -0.20, 0.45))


def paint(P):
    P.glow_housings()
    ink = (22, 22, 24)
    for dk, sx in P.sides():
        P.text("Body", dk, "BLACKLINE", (sx * -0.56, 0.625), 0.075, ink, shear=0.10, only=("white",))
        P.text("Body", dk, "B", (sx * 0.05, 0.575), 0.17, ink, shear=0.22, bold=0.035, only=("white",))
        # model number: "R-90 ///" reads left to right on both sides
        ac = sx * 0.90
        P.text("Body", dk, "R-90", (ac - 0.09, 0.39), 0.105, (236, 236, 232), shear=0.12, only=("panel",))
        P.slashes("Body", dk, (ac + 0.17, 0.39), 0.105, ORANGE, only=("panel",))
        # orange accents
        P.line("Body", dk, (sx * 0.62, 0.225), (sx * 1.14, 0.225), 0.03, rgb=ORANGE, only=("frame",))
        P.line("Body", dk, (sx * -0.24, 0.31), (sx * -0.10, 0.31), 0.022, rgb=ORANGE, only=("panel",))
        P.line("Body", dk, (sx * 0.30, 0.49), (sx * 0.38, 0.33), 0.03, rgb=ORANGE, only=("panel",))
        # shroud seam and screws
        P.line("Body", dk, (sx * -1.20, 0.20), (sx * -1.70, 0.30), 0.012, rgb=(150, 62, 10), height=-0.008,
               only=("orange",))
        for y, z in ((-1.14, 0.66), (-1.14, 0.22)):
            pts = [(sx * y + 0.014 * math.cos(i * math.pi / 3), z + 0.014 * math.sin(i * math.pi / 3))
                   for i in range(6)]
            P.poly("Body", dk, pts, rgb=(110, 48, 10), height=-0.008, only=("orange",))
        # grip grooves on the front leg
        for i in range(4):
            z = -0.06 - i * 0.08
            y = -0.10 + (0.18 - z) * 0.31
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.20), z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.086, ORANGE), (0.070, (26, 27, 30))):
            pts = [(sx * -1.52 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.14 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -1.52, -0.14), 0.085, (236, 236, 232), shear=0.22, bold=0.03)
        # mag ribs
        for z in (-0.02, -0.10, -0.18):
            P.line("Mag", dk, (sx * 0.68, z), (sx * 1.02, z), 0.016, rgb=(20, 21, 23), height=-0.01, only=("panel",))
    P.slashes("Body", "ZP", (0.88, 0.0), 0.10, ORANGE, only=("frame",))
