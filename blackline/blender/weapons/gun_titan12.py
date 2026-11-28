"""Titan-12 - sidearm. Reference: docs/blackline/reference/weapon_titan12.png.

Read from the sheet's 3/4 final view and small side view (1.43 studs overall, Grip at the origin):
  muzzle face y -1.11, rear y +0.32, frame z 0.12..0.46, slide z 0.47..0.68, sights to z 0.76, mag base z -0.505.
Chunky pistol: white slide over a black frame, a tall muzzle block with a glowing orange square rim, glowing '///'
on the frame, an orange X emblem, a white 'TITAN-12' plate over the grip, an orange trigger, and a charm hanging
just ahead of the trigger guard.
The Slide is a hollow shell over a fixed barrel that belongs to the Body, so it can travel 0.25 back without
cutting anything, and it uncovers the barrel when it does. The Mag sits inside a real well through the grip and is
shorter than the contract's 0.6 drop, so it is clear of the grip in the moved pose.
The slide starts above z 0.45 (the top of the 0.9 proxy hand at the Grip), and the rear overhang stops at y 0.32 so
a forearm can leave the hand at an angle without cutting the back of the gun.
"""

import math

ID = "titan12"
DISPLAY = "Titan-12"
KIND = "sidearm"
CODE = "TITAN12"
REFERENCE = "weapon_titan12.png"

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black frame, grip, muzzle block, sights
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # mag
    "white":  dict(rgb=(226, 226, 222), rough=0.40, metal=0.10),  # slide, name plates
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # barrel, charm chain
    "accent": dict(rgb=(255, 122, 26), rough=0.45, metal=0.10),   # trigger
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, well, slide interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(90, 200, 255), palette={"white": dict(rgb=(52, 78, 112)),       # navy slide, cyan glow
                                                    "accent": dict(rgb=(90, 200, 255))}),
]
WIDTH = 1.15
SIGHT_KIND = "iron"
ADS_VIEW = dict(distance=1.7, fov=62.0)   # mirrors adsDistance / adsFov in src/shared/Weapons/Registry.luau
FOREARM_R = (25.0, 5.0)
FOREARM_L = (35.0, 40.0)
MAG_SWING = 1.0
SUPPORT_CUPS = True
PALETTE_SECONDARY = "white"
NOTES = (
    "Parts are Body, Slide, Mag, Trigger and Glow. Body, Slide, Mag and Trigger share one material "
    "(M_TITAN12_Body) and one 1024 atlas. The Slide is a hollow shell over a barrel that is part of the Body; it "
    "travels +0.25 on Y from its pivot at rest and carries the iron sights (rear ears and front post, both tops "
    "at z 0.76). Iron sights only: Sight is on the bore line (x = 0) at the rear sight, 0.05 above its top edge, so "
    "the ADS line along -Y clears the front post by 0.05 and nothing crosses it; the sights move with the Slide "
    "when it cycles, the socket does not. Support is the palm's contact point for the contract's sidearm hold (under "
    "the grip, cupping the right hand): the middle of the Mag's base plate, 0.02 inside its underside. A hand "
    "centred on it holds the bottom of the grip and overlaps the right hand. The Mag sits inside a "
    "well through the grip; its pivot is its top centre. The well is slanted: slide the Mag out along Blender "
    "(0, 0.24, -0.97), which is Roblox (0, -0.97, 0.24), for about 0.6 before swinging it. The ejection port is "
    "on the right side (-X) of the Slide. All X dimensions carry a 1.15 width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.prism("Body", "frame", [(-1.10, 0.22), (-1.04, 0.15), (-0.52, 0.15), (-0.52, 0.12), (0.32, 0.12),
                              (0.32, 0.46), (-1.10, 0.46)], "x", -0.195, 0.195, bevel=0.02, name="Frame")
    g.box("Body", "frame", (-0.20, 0.20), (-1.11, -1.02), (0.13, 0.72), bevel=0.02, name="MuzzleBlock")
    g.box("Body", "steel", (-0.10, 0.10), (-1.03, -0.15), (0.45, 0.625), bevel=0.012, name="Barrel")
    g.box("Body", "dark", (-0.11, 0.11), (-1.13, -1.07), (0.43, 0.65), cut=True, name="MuzzleRecess")
    g.box("Body", "dark", (-0.06, 0.06), (-1.13, -0.86), (0.515, 0.595), cut=True, name="Bore")
    # name plates over the grip, proud of the frame on both sides
    plate = [(-0.10, 0.22), (0.28, 0.22), (0.28, 0.42), (-0.04, 0.42)]
    g.prism("Body", "white", plate, "x", 0.16, 0.205, bevel=0.01, name="Plate_L")
    g.prism("Body", "white", plate, "x", -0.205, -0.16, bevel=0.01, name="Plate_R")
    # grip with a mag well cut through it, trigger guard
    g.prism("Body", "frame", [(-0.195, 0.16), (0.105, 0.16), (0.265, -0.44), (-0.015, -0.44)], "x", -0.125, 0.125,
            bevel=0.03, name="Grip")
    g.prism("Body", "dark", [(-0.116, 0.13), (0.082, 0.13), (0.220, -0.46), (0.031, -0.46)], "x", -0.095, 0.095,
            cut=True, name="MagWell")
    g.box("Body", "frame", (-0.045, 0.045), (-0.50, -0.10), (-0.06, -0.02), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.50, -0.45), (-0.06, 0.16), bevel=0.01, name="GuardPost")
    # charm just ahead of the trigger guard, clear of both hands
    g.box("Body", "steel", (-0.018, 0.018), (-0.59, -0.55), (-0.12, 0.17), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -0.57, -0.20), "x", 0.09, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -0.66, -0.29), (0.03, -0.48, 0.15))

    # ---- Slide: hollow shell (open at the front and underneath), iron sights on top, port on the right ---------------
    g.box("Slide", "white", (-0.19, 0.19), (-1.01, 0.32), (0.47, 0.68), bevel=0.02, name="SlideShell")
    g.box("Slide", "dark", (-0.125, 0.125), (-1.02, 0.12), (0.46, 0.645), cut=True, name="SlideChannel")
    g.box("Slide", "dark", (-0.20, -0.12), (-0.36, -0.11), (0.54, 0.64), cut=True, name="EjectPort")
    g.box("Slide", "frame", (0.045, 0.12), (0.14, 0.28), (0.67, 0.76), bevel=0.01, name="RearSight_L")
    g.box("Slide", "frame", (-0.12, -0.045), (0.14, 0.28), (0.67, 0.76), bevel=0.01, name="RearSight_R")
    g.box("Slide", "frame", (-0.035, 0.035), (-0.98, -0.88), (0.67, 0.76), bevel=0.01, name="FrontSight")
    g.box("Slide", "frame", (-0.12, 0.12), (-0.66, -0.20), (0.67, 0.705), bevel=0.01, name="TopRib")
    g.pivot("Slide", (0.0, -0.345, 0.575))

    # ---- Mag: follows the grip's slant inside the well, base plate under the grip -------------------------------------
    g.prism("Mag", "panel", [(-0.099, 0.10), (0.072, 0.10), (0.211, -0.47), (0.052, -0.47)], "x", -0.082, 0.082,
            bevel=0.01, name="MagBody")
    g.box("Mag", "frame", (-0.13, 0.13), (-0.03, 0.28), (-0.505, -0.444), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, -0.0135, 0.10))
    g.prism("Trigger", "accent", [(-0.36, 0.13), (-0.31, 0.13), (-0.33, 0.02), (-0.37, 0.01)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.335, 0.12))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -0.90 + i * 0.10
        g.glow_side((y0, y0 + 0.065), (0.235, 0.385), 0.195, lean=0.45)      # '///' on the frame
    # square rim around the muzzle recess
    g.glow_front((-0.15, 0.15), (0.66, 0.69), -1.11)
    g.glow_front((-0.15, 0.15), (0.39, 0.42), -1.11)
    g.glow_front((-0.15, -0.12), (0.42, 0.66), -1.11)
    g.glow_front((0.12, 0.15), (0.42, 0.66), -1.11)

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, 0.10, -0.485))      # palm contact: underside of the Mag's base plate (z -0.505)
    g.socket("Muzzle", (0.0, -1.11, 0.555))
    g.socket("Sight", (0.0, 0.21, 0.81))          # at the rear sight, 0.05 above its top edge, on the bore line
    g.socket("MagWell", (0.0, -0.0135, 0.10))
    g.socket("Eject", (-0.19, -0.235, 0.59))
    g.socket("Charm", (0.0, -0.57, 0.15))


def paint(P):
    P.glow_housings()
    ink = (22, 22, 24)
    for dk, sx in P.sides():
        # slide: wordmark (plus painted '///' on the left side; the right side has the ejection port there),
        # rear serrations
        if sx > 0:
            P.text("Slide", dk, "BLACKLINE", (-0.58, 0.575), 0.07, ink, shear=0.10, bold=0.03, only=("white",))
            P.slashes("Slide", dk, (-0.16, 0.575), 0.075, ORANGE, only=("white",))
        else:
            P.text("Slide", dk, "BLACKLINE", (0.68, 0.575), 0.07, ink, shear=0.10, bold=0.03, only=("white",))
        for i in range(5):
            y = 0.14 + i * 0.035
            P.line("Slide", dk, (sx * y, 0.50), (sx * y, 0.65), 0.012, rgb=(120, 120, 116), height=-0.01,
                   only=("white",))
        # frame: model name on the plate, orange X emblem, accent line over the glow bars
        P.text("Body", dk, "TITAN-12", (sx * 0.105, 0.32), 0.058, ink, shear=0.10, bold=0.03, only=("white",))
        c = sx * -0.34
        for half, col in ((0.085, ORANGE), (0.062, (30, 31, 34))):
            P.rect("Body", dk, (c - half, c + half), (0.30 - half, 0.30 + half), rgb=col, only=("frame",))
        P.line("Body", dk, (c - 0.045, 0.255), (c + 0.045, 0.345), 0.02, rgb=ORANGE, only=("frame",))
        P.line("Body", dk, (c - 0.045, 0.345), (c + 0.045, 0.255), 0.02, rgb=ORANGE, only=("frame",))
        P.line("Body", dk, (sx * -0.98, 0.425), (sx * -0.66, 0.425), 0.016, rgb=ORANGE, only=("frame",))
        # grip: orange line down its back edge, grooves
        P.line("Body", dk, (sx * 0.075, 0.08), (sx * 0.215, -0.40), 0.022, rgb=ORANGE, only=("frame",))
        for i in range(4):
            z = -0.05 - i * 0.08
            y = -0.14 + (0.16 - z) * 0.30
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.17), z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.078, ORANGE), (0.063, (26, 27, 30))):
            pts = [(sx * -0.57 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.20 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -0.57, -0.20), 0.078, (236, 236, 232), shear=0.22, bold=0.03)
