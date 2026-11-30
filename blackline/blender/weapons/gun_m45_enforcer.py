"""M45 Enforcer - heavy, hard-hitting pistol. No production sheet exists; the owner picked the name from the brief
(docs/blackline/BRIEF.md, secondary weapons) and the main session asked for a longer slide, a compensator and a big
angular grip, gunmetal with orange.

1.49 studs overall (the sidearm limit is 1.5; Titan-12 is 1.44), 0.46 wide after the 1.15 width factor, Grip at the
origin: compensator front y -1.15, slide y -0.96..+0.34, frame z 0.10..0.455, slide z 0.465..0.69, sights to z 0.76,
mag base z -0.57.
Black frame with an angular beavertail tang behind the grip, gunmetal slide, an orange ported compensator, orange
trigger, dark panels with an orange 'M45' over the grip, glowing '///' on the frame, BLACKLINE stencil on the slide, and a B charm under the dust cover.
As on the Titan-12, the Slide is a hollow shell over a barrel that belongs to the Body, so it can travel 0.25 back
without cutting anything; the compensator is part of the Body and stays put; the Mag sits in a real well through the
grip; the slide starts above z 0.45, the top of the 0.9 proxy hand at the Grip.
Support is on the front strap of the grip, under the trigger guard (main session, 2026-11-29).
"""

import math

ID = "m45_enforcer"
DISPLAY = "M45 Enforcer"
KIND = "sidearm"
CODE = "M45"
REFERENCE = None

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black frame, grip, sights
    "metal":  dict(rgb=(86, 90, 96), rough=0.36, metal=0.75),     # gunmetal slide
    "panel":  dict(rgb=(50, 52, 56), rough=0.50, metal=0.25),     # mag, grip panels
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # barrel, charm chain
    "accent": dict(rgb=(236, 108, 22), rough=0.45, metal=0.15),   # compensator, trigger
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, ports, well, slide interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(255, 210, 90), palette={"metal": dict(rgb=(150, 128, 92)),      # bronze slide, gold glow
                                                    "accent": dict(rgb=(40, 42, 46))}),
]
WIDTH = 1.15
SIGHT_KIND = "iron"
ADS_VIEW = dict(distance=1.7, fov=62.0)   # Titan-12's adsDistance / adsFov; Registry.luau has no M45 entry yet
FOREARM_R = (25.0, 5.0)
FOREARM_L = (35.0, 40.0)
MAG_SWING = 1.0
SUPPORT_CUPS = True
SUPPORT_FACE = "front"
PALETTE_SECONDARY = "metal"
NOTES = (
    "Parts are Body, Slide, Mag, Trigger and Glow. Body, Slide, Mag and Trigger share one material (M_M45_Body) and "
    "one 1024 atlas; Glow has its own. The compensator is part of the Body. The Slide is a hollow shell over a "
    "barrel that is part of the Body; it travels +0.25 on Y from its pivot at rest and carries the iron sights (rear "
    "ears and front post, both tops at z 0.76). Iron sights: Sight is on the bore line (x = 0) at the rear sight, "
    "0.05 above its top edge, so the ADS line along -Y clears the front post by 0.05 and nothing crosses it; the "
    "sights move with the Slide when it cycles, the socket does not. Support is the left palm's contact point on the "
    "front strap of the grip, under the trigger guard, on the centre line and 0.02 inside the surface. The Mag sits "
    "in a slanted well through the grip; its pivot is its top centre; slide it out along Blender (0, 0.25, -0.97), "
    "which is Roblox (0, -0.97, 0.25), for about 0.55 before swinging it. The Mag seats low in the well (its top "
    "is at z -0.02, hidden inside the grip). The ejection port is on the right side "
    "(-X) of the Slide. All X dimensions carry a 1.15 width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.prism("Body", "frame", [(-0.96, 0.22), (-0.90, 0.13), (-0.50, 0.13), (-0.50, 0.10), (0.34, 0.10),
                              (0.34, 0.455), (-0.96, 0.455)], "x", -0.20, 0.20, bevel=0.02, name="Frame")
    g.box("Body", "frame", (-0.11, 0.11), (-0.94, -0.56), (0.07, 0.14), bevel=0.012, name="Rail")
    g.box("Body", "steel", (-0.09, 0.09), (-0.98, -0.15), (0.48, 0.64), bevel=0.012, name="Barrel")
    # ported compensator in front of the slide
    g.box("Body", "accent", (-0.20, 0.20), (-1.15, -0.97), (0.47, 0.66), bevel=0.025, name="Compensator")
    g.box("Body", "dark", (-0.055, 0.055), (-1.17, -0.95), (0.515, 0.615), cut=True, name="Bore")
    for i, y in enumerate((-1.12, -1.05)):
        g.box("Body", "dark", (-0.07, 0.07), (y, y + 0.035), (0.62, 0.68), cut=True, name=f"CompPort_{i}")
    # dark side panels over the grip
    plate = [(-0.12, 0.18), (0.30, 0.18), (0.30, 0.42), (-0.06, 0.42)]
    g.prism("Body", "panel", plate, "x", 0.17, 0.215, bevel=0.01, name="Plate_L")
    g.prism("Body", "panel", plate, "x", -0.215, -0.17, bevel=0.01, name="Plate_R")
    # big angular grip with a flared foot and a mag well through it; its front strap carries the Support socket
    g.prism("Body", "frame", [(-0.22, 0.14), (0.12, 0.14), (0.30, -0.46), (0.28, -0.50), (-0.02, -0.50),
                              (-0.06, -0.40)], "x", -0.135, 0.135, bevel=0.03, name="Grip")
    g.prism("Body", "dark", [(-0.12, 0.12), (0.08, 0.12), (0.245, -0.52), (0.055, -0.52)], "x", -0.10, 0.10,
            cut=True, name="MagWell")
    # angular beavertail tang behind the top of the grip, under the frame's rear
    g.prism("Body", "frame", [(0.10, 0.12), (0.34, 0.12), (0.34, 0.03), (0.27, -0.03), (0.15, 0.02)], "x", -0.14, 0.14,
            bevel=0.02, name="Beavertail")
    g.box("Body", "frame", (-0.045, 0.045), (-0.52, -0.14), (-0.07, -0.025), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.52, -0.47), (-0.07, 0.13), bevel=0.01, name="GuardPost")
    # charm under the rail, ahead of both hands
    g.box("Body", "steel", (-0.018, 0.018), (-0.82, -0.78), (-0.12, 0.09), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -0.80, -0.20), "x", 0.085, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -0.89, -0.29), (0.03, -0.71, 0.09))

    # ---- Slide: long hollow shell, iron sights on top, port on the right -------------------------------------------
    g.box("Slide", "metal", (-0.20, 0.20), (-0.96, 0.34), (0.465, 0.69), bevel=0.022, name="SlideShell")
    g.box("Slide", "dark", (-0.13, 0.13), (-0.97, 0.12), (0.455, 0.655), cut=True, name="SlideChannel")
    g.box("Slide", "dark", (-0.21, -0.12), (-0.36, -0.12), (0.53, 0.66), cut=True, name="EjectPort")
    g.box("Slide", "frame", (0.05, 0.13), (0.18, 0.32), (0.68, 0.76), bevel=0.01, name="RearSight_L")
    g.box("Slide", "frame", (-0.13, -0.05), (0.18, 0.32), (0.68, 0.76), bevel=0.01, name="RearSight_R")
    g.box("Slide", "frame", (-0.035, 0.035), (-0.93, -0.83), (0.68, 0.76), bevel=0.01, name="FrontSight")
    g.pivot("Slide", (0.0, -0.31, 0.5775))

    # ---- Mag: follows the grip's slant inside the well, base plate under the grip -------------------------------------
    g.prism("Mag", "panel", [(-0.075, -0.02), (0.099, -0.02), (0.228, -0.52), (0.062, -0.52)], "x", -0.088, 0.088,
            bevel=0.01, name="MagBody")
    g.box("Mag", "frame", (-0.15, 0.15), (-0.04, 0.30), (-0.57, -0.512), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, 0.012, -0.02))
    g.prism("Trigger", "accent", [(-0.38, 0.10), (-0.33, 0.10), (-0.35, 0.01), (-0.39, 0.0)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.355, 0.09))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -0.86 + i * 0.10
        g.glow_side((y0, y0 + 0.06), (0.22, 0.38), 0.20, lean=0.45)        # '///' on the frame
    g.glow_side((-1.13, -0.99), (0.495, 0.52), 0.20)                        # compensator side strips

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -0.114, -0.15))     # palm contact: front strap of the grip (y -0.134 here), 0.02 inside
    g.socket("Muzzle", (0.0, -1.15, 0.565))
    g.socket("Sight", (0.0, 0.25, 0.81))          # at the rear sight, 0.05 above its top edge, on the bore line
    g.socket("MagWell", (0.0, 0.012, -0.02))
    g.socket("Eject", (-0.20, -0.24, 0.595))
    g.socket("Charm", (0.0, -0.80, 0.09))


def paint(P):
    P.glow_housings()
    chalk = (230, 230, 226)
    for dk, sx in P.sides():
        # slide: BLACKLINE stencil, '///' on the left (the right side has the ejection port there), rear and front
        # serrations
        P.text("Slide", dk, "BLACKLINE", (sx * -0.56, 0.58), 0.06, chalk, shear=0.10, bold=0.028, only=("metal",))
        if sx > 0:
            P.slashes("Slide", dk, (-0.17, 0.58), 0.07, ORANGE, only=("metal",))
        for i in range(6):
            for y0 in ((0.12,) if i > 3 else (0.12, -0.94)):
                y = y0 + i * 0.03
                P.line("Slide", dk, (sx * y, 0.50), (sx * y, 0.66), 0.011, rgb=(40, 42, 46), height=-0.01,
                       only=("metal",))
        # grip panel: model name in orange; frame: orange accent line over the glow bars
        P.text("Body", dk, "M45", (sx * 0.11, 0.30), 0.10, ORANGE, shear=0.12, bold=0.035, only=("panel",))
        P.line("Body", dk, (sx * -0.92, 0.42), (sx * -0.56, 0.42), 0.018, rgb=ORANGE, only=("frame",))
        # compensator: dark seam
        P.line("Body", dk, (sx * -1.06, 0.48), (sx * -1.06, 0.65), 0.014, rgb=(120, 52, 8), height=-0.008,
               only=("accent",))
        # grip: orange line down its back edge, chunky grooves
        P.line("Body", dk, (sx * 0.09, 0.10), (sx * 0.26, -0.44), 0.024, rgb=ORANGE, only=("frame",))
        for i in range(5):
            z = -0.04 - i * 0.08
            y = -0.18 + (0.14 - z) * 0.27
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.20), z), 0.016, rgb=(16, 17, 19), height=-0.012,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.075, ORANGE), (0.060, (26, 27, 30))):
            pts = [(sx * -0.80 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.20 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -0.80, -0.20), 0.075, (236, 236, 232), shear=0.22, bold=0.03)
