"""VX-9 Specter - compact, fast-firing SMG. No production sheet exists; the owner picked the name from the brief
(docs/blackline/BRIEF.md) and the main session asked for an SMG shorter than the R-90 with a vertical foregrip.

2.61 studs overall (R-90: 3.03), Grip at the origin: muzzle shroud front y -1.85, stub stock rear y +0.76, receiver
z 0.13..0.62, top rail to z 0.69, optic to z 0.98, foregrip bottom z -0.38, mag base z -0.56.
House look: black receiver and handguard, white side panels, an orange tapered muzzle shroud, orange foregrip cap
and trigger, glowing '///' on the handguard, a compact open-frame reflex optic, BLACKLINE stencil, B charm.
The mag sits ahead of the trigger guard and rocks forward when it drops. The bolt handle rides in a port on the
right side (-X). The vertical foregrip under the handguard carries the Support socket.
"""

import math

ID = "vx9_specter"
DISPLAY = "VX-9 Specter"
KIND = "smg"
CODE = "VX9"
REFERENCE = None

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black receiver, handguard, grips, optic
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # mag, butt pad
    "white":  dict(rgb=(226, 226, 222), rough=0.40, metal=0.10),  # side panels
    "orange": dict(rgb=(236, 108, 22), rough=0.45, metal=0.15),   # muzzle shroud, foregrip cap, trigger
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # bolt handle, charm chain
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, port, well, optic interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(180, 110, 255), palette={"orange": dict(rgb=(104, 64, 170)),      # violet, violet glow
                                                     "white": dict(rgb=(214, 216, 222))}),
]
WIDTH = 1.15
SIGHT_KIND = "optic"
ADS_VIEW = dict(distance=1.3, fov=58.0)   # the R-90's adsDistance / adsFov; Registry.luau has no VX-9 entry yet
FOREARM_R = (20.0, 45.0)
FOREARM_L = (35.0, 25.0)
MAG_SWING = -1.0                          # mag rocks forward (bottom toward the muzzle) when it drops
SUPPORT_FACE = "inside"
PALETTE_SECONDARY = "white"
NOTES = (
    "Body, Mag, Bolt and Trigger share one material (M_VX9_Body) and one 1024 atlas; Glow has its own. Support is "
    "inside the vertical foregrip, at its centre a third of the way down, the same convention as Grip (the left "
    "hand closes around the foregrip as the right hand closes around the pistol grip). The optic is a compact open "
    "frame (no glass, lens plane or panel): Sight is the centre of its opening and mid-way along the frame, and the "
    "ADS line along -Y passes through it without touching anything; nothing glows inside the window. The Mag sits "
    "ahead of the trigger guard and rocks forward when it drops (negative rotation about X at its pivot). The Bolt "
    "handle and ejection port are on the right side (-X); the Bolt travels +0.25 on Y inside the port. All X "
    "dimensions carry a 1.15 width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.box("Body", "frame", (-0.18, 0.18), (-0.95, 0.40), (0.13, 0.62), bevel=0.02, name="Receiver")
    g.box("Body", "frame", (-0.15, 0.15), (-1.62, -0.93), (0.18, 0.56), bevel=0.02, name="Handguard")
    g.frustum("Body", "orange", -1.60, (-0.16, 0.16, 0.18, 0.56), -1.85, (-0.11, 0.11, 0.25, 0.49), bevel=0.03,
              name="Shroud")
    g.box("Body", "dark", (-0.06, 0.06), (-1.90, -1.65), (0.32, 0.42), cut=True, name="Bore")
    g.box("Body", "frame", (-0.08, 0.08), (-1.45, 0.30), (0.61, 0.69), bevel=0.01, name="Rail")
    # white side panels behind the ejection port
    plate = [(-0.05, 0.30), (0.34, 0.30), (0.34, 0.56), (0.02, 0.56)]
    g.prism("Body", "white", plate, "x", 0.16, 0.195, bevel=0.01, name="Plate_L")
    g.prism("Body", "white", plate, "x", -0.195, -0.16, bevel=0.01, name="Plate_R")
    # compact open-frame reflex optic on the rail
    g.box("Body", "frame", (-0.11, 0.11), (-0.10, 0.26), (0.68, 0.76), bevel=0.012, name="OpticBase")
    g.prism("Body", "frame", [(-0.08, 0.75), (0.24, 0.75), (0.24, 0.95), (0.21, 0.98), (-0.05, 0.98),
                              (-0.08, 0.95)], "x", -0.13, 0.13, bevel=0.012, name="OpticHood")
    g.box("Body", "dark", (-0.095, 0.095), (-0.10, 0.26), (0.785, 0.945), cut=True, name="OpticWindow")
    # stub stock with a butt pad
    g.prism("Body", "frame", [(0.40, 0.20), (0.70, 0.25), (0.70, 0.58), (0.40, 0.58)], "x", -0.12, 0.12,
            bevel=0.02, name="Stock")
    g.box("Body", "panel", (-0.15, 0.15), (0.68, 0.76), (0.18, 0.60), bevel=0.03, name="ButtPad")
    # pistol grip, trigger guard
    g.prism("Body", "frame", [(-0.20, 0.15), (0.08, 0.15), (0.22, -0.45), (-0.04, -0.45)], "x", -0.13, 0.13,
            bevel=0.03, name="Grip")
    g.box("Body", "frame", (-0.045, 0.045), (-0.48, -0.15), (-0.04, 0.0), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.48, -0.44), (-0.04, 0.15), bevel=0.01, name="GuardPost")
    # vertical foregrip with an orange cap
    g.prism("Body", "frame", [(-1.56, 0.20), (-1.34, 0.20), (-1.37, -0.32), (-1.53, -0.32)], "x", -0.085, 0.085,
            bevel=0.025, name="Foregrip")
    g.box("Body", "orange", (-0.095, 0.095), (-1.55, -1.35), (-0.38, -0.31), bevel=0.02, name="ForegripCap")
    # cuts: mag well ahead of the guard, ejection port / bolt channel on the right side
    g.box("Body", "dark", (-0.11, 0.11), (-0.87, -0.58), (0.0, 0.17), cut=True, name="MagWell")
    g.box("Body", "dark", (-0.26, -0.15), (-0.86, -0.42), (0.44, 0.58), cut=True, name="Port")
    # charm under the stock, behind both hands
    g.box("Body", "steel", (-0.016, 0.016), (0.53, 0.57), (0.02, 0.22), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, 0.55, -0.06), "x", 0.08, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, 0.47, -0.14), (0.03, 0.63, 0.20))

    # ---- moving parts -----------------------------------------------------------------------------------------------
    g.prism("Mag", "panel", [(-0.85, 0.16), (-0.60, 0.16), (-0.66, -0.50), (-0.93, -0.50)], "x", -0.09, 0.09,
            bevel=0.012, name="MagBody")
    g.box("Mag", "frame", (-0.11, 0.11), (-0.96, -0.63), (-0.56, -0.49), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, -0.725, 0.16))
    g.box("Bolt", "steel", (-0.25, -0.17), (-0.82, -0.70), (0.47, 0.55), bevel=0.012, name="BoltHandle")
    g.pivot("Bolt", (-0.21, -0.76, 0.51))
    g.prism("Trigger", "orange", [(-0.33, 0.12), (-0.28, 0.12), (-0.30, 0.03), (-0.34, 0.02)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.305, 0.12))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -1.30 + i * 0.11
        g.glow_side((y0, y0 + 0.07), (0.30, 0.44), 0.15, lean=0.45)          # '///' on the handguard
    # optic lights, facing away from the aiming eye: a three-sided rim on the frame's front face, a bar each side
    g.glow_front((-0.115, -0.098), (0.795, 0.935), -0.08)
    g.glow_front((0.098, 0.115), (0.795, 0.935), -0.08)
    g.glow_front((-0.115, 0.115), (0.765, 0.78), -0.08)
    g.glow_side((0.0, 0.14), (0.83, 0.90), 0.13)

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -1.45, 0.02))       # inside the foregrip, a third of the way down
    g.socket("Muzzle", (0.0, -1.85, 0.37))
    g.socket("Sight", (0.0, 0.08, 0.865))         # centre of the optic's opening, mid-way along the frame
    g.socket("MagWell", (0.0, -0.725, 0.16))
    g.socket("Eject", (-0.18, -0.55, 0.51))
    g.socket("Charm", (0.0, 0.55, 0.20))
    g.socket("Back", (0.0, -0.40, 0.45))


def paint(P):
    P.glow_housings()
    ink = (22, 22, 24)
    chalk = (230, 230, 226)
    for dk, sx in P.sides():
        # receiver: BLACKLINE stencil ahead of the panels, model name on the white panel
        P.text("Body", dk, "BLACKLINE", (sx * -0.60, 0.33), 0.06, chalk, shear=0.10, bold=0.025, only=("frame",))
        P.text("Body", dk, "VX-9", (sx * 0.15, 0.43), 0.08, ink, shear=0.10, bold=0.03, only=("white",))
        # handguard: orange line over the glow bars, vent slots behind them
        P.line("Body", dk, (sx * -1.58, 0.51), (sx * -1.00, 0.51), 0.016, rgb=ORANGE, only=("frame",))
        for i in range(3):
            y = -1.04 - i * 0.045
            P.line("Body", dk, (sx * y, 0.25), (sx * y, 0.42), 0.016, rgb=(14, 14, 16), height=-0.012,
                   only=("frame",))
        # shroud seam
        P.line("Body", dk, (sx * -1.70, 0.22), (sx * -1.70, 0.53), 0.014, rgb=(150, 62, 10), height=-0.008,
               only=("orange",))
        # grips: grooves; stock: orange line
        for i in range(4):
            z = 0.02 - i * 0.09
            y = -0.17 + (0.15 - z) * 0.23
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.24), z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        for i in range(4):
            z = 0.10 - i * 0.10
            P.line("Body", dk, (sx * -1.53, z), (sx * -1.37, z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        P.line("Body", dk, (sx * 0.42, 0.52), (sx * 0.66, 0.52), 0.02, rgb=ORANGE, only=("frame",))
        # mag ribs
        for i in range(3):
            z = -0.05 - i * 0.12
            P.line("Mag", dk, (sx * -0.86, z), (sx * -0.65, z), 0.014, rgb=(20, 21, 23), height=-0.01,
                   only=("panel",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.07, ORANGE), (0.056, (26, 27, 30))):
            pts = [(sx * 0.55 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.06 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * 0.55, -0.06), 0.07, (236, 236, 232), shear=0.22, bold=0.03)
    P.slashes("Body", "ZP", (-0.40, 0.0), 0.08, ORANGE, only=("frame",))
