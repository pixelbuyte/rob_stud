"""P-9 Sidekick - light, fast semi-auto pistol. No production sheet exists; the owner picked the name from the brief
(docs/blackline/BRIEF.md, secondary weapons) and the main session asked for the Titan-12 / R-90 look, smaller and
slimmer than the Titan-12.

1.24 studs overall (Titan-12: 1.44), 0.38 wide before the 1.15 width factor (Titan-12: 0.39 frame, 0.40 muzzle
block), Grip at the origin: slide front y -0.96, rear y +0.28, frame z 0.11..0.45, slide z 0.46..0.64, sights to
z 0.70, mag base z -0.44.
Black frame and graphite slide, white panels over the grip, orange slide face, trigger and accents, glowing '///' on
the frame, BLACKLINE stencil on the slide, and a B charm ahead of the trigger guard.
As on the Titan-12, the Slide is a hollow shell over a barrel that belongs to the Body, so it can travel 0.25 back
without cutting anything; the Mag sits in a real well through the grip; the slide starts above z 0.45, the top of the
0.9 proxy hand at the Grip.
Support is on the front strap of the grip, under the trigger guard (main session, 2026-11-29).
"""

import math

ID = "p9_sidekick"
DISPLAY = "P-9 Sidekick"
KIND = "sidearm"
CODE = "P9"
REFERENCE = None

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black frame, grip, sights
    "slide":  dict(rgb=(44, 46, 50), rough=0.45, metal=0.35),     # graphite slide
    "panel":  dict(rgb=(52, 54, 58), rough=0.50, metal=0.25),     # mag
    "white":  dict(rgb=(226, 226, 222), rough=0.40, metal=0.10),  # side panels over the grip
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # barrel, charm chain
    "accent": dict(rgb=(255, 122, 26), rough=0.45, metal=0.10),   # trigger
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, well, slide interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(90, 200, 255), palette={"white": dict(rgb=(52, 78, 112)),       # navy panels, cyan glow
                                                    "accent": dict(rgb=(90, 200, 255))}),
]
WIDTH = 1.15
SIGHT_KIND = "iron"
ADS_VIEW = dict(distance=1.7, fov=62.0)   # Titan-12's adsDistance / adsFov; Registry.luau has no P-9 entry yet
FOREARM_R = (25.0, 5.0)
FOREARM_L = (35.0, 40.0)
MAG_SWING = 1.0
SUPPORT_CUPS = True
SUPPORT_FACE = "front"
PALETTE_SECONDARY = "white"
NOTES = (
    "Parts are Body, Slide, Mag, Trigger and Glow. Body, Slide, Mag and Trigger share one material (M_P9_Body) and "
    "one 1024 atlas; Glow has its own. The Slide is a hollow shell over a barrel that is part of the Body; it travels "
    "+0.25 on Y from its pivot at rest and carries the iron sights (rear ears and front post, both tops at z 0.70). "
    "Iron sights: Sight is on the bore line (x = 0) at the rear sight, 0.05 above its top edge, so the ADS line along "
    "-Y clears the front post by 0.05 and nothing crosses it; the sights move with the Slide when it cycles, the "
    "socket does not. Support is the left palm's contact point on the front strap of the grip, under the trigger "
    "guard, on the centre line and 0.02 inside the surface. The Mag sits in a slanted well through the grip; its pivot "
    "is its top centre; slide it out along Blender (0, 0.27, -0.96), which is Roblox (0, -0.96, 0.27), for about 0.5 "
    "before swinging it. The ejection port is on the right side (-X) of the Slide. All X dimensions carry a 1.15 "
    "width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.prism("Body", "frame", [(-0.90, 0.20), (-0.86, 0.14), (-0.46, 0.14), (-0.46, 0.11), (0.28, 0.11),
                              (0.28, 0.45), (-0.90, 0.45)], "x", -0.165, 0.165, bevel=0.02, name="Frame")
    g.box("Body", "steel", (-0.08, 0.08), (-0.95, -0.15), (0.47, 0.60), bevel=0.012, name="Barrel")
    g.box("Body", "dark", (-0.045, 0.045), (-0.97, -0.80), (0.49, 0.58), cut=True, name="Bore")
    # white side panels over the grip
    plate = [(-0.08, 0.18), (0.24, 0.18), (0.24, 0.40), (-0.03, 0.40)]
    g.prism("Body", "white", plate, "x", 0.135, 0.175, bevel=0.01, name="Plate_L")
    g.prism("Body", "white", plate, "x", -0.175, -0.135, bevel=0.01, name="Plate_R")
    # slim grip with a mag well through it; its front strap carries the Support socket
    g.prism("Body", "frame", [(-0.19, 0.14), (0.09, 0.14), (0.22, -0.38), (-0.05, -0.38)], "x", -0.11, 0.11,
            bevel=0.025, name="Grip")
    g.prism("Body", "dark", [(-0.10, 0.12), (0.07, 0.12), (0.185, -0.40), (0.025, -0.40)], "x", -0.08, 0.08,
            cut=True, name="MagWell")
    g.box("Body", "frame", (-0.04, 0.04), (-0.44, -0.12), (-0.05, -0.015), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.04, 0.04), (-0.44, -0.40), (-0.05, 0.14), bevel=0.01, name="GuardPost")
    # charm under the dust cover, ahead of both hands
    g.box("Body", "steel", (-0.016, 0.016), (-0.69, -0.65), (-0.10, 0.14), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -0.67, -0.17), "x", 0.075, 0.045, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -0.75, -0.25), (0.03, -0.59, 0.12))

    # ---- Slide: hollow shell (open at the front and underneath), iron sights on top, port on the right ---------------
    g.box("Slide", "slide", (-0.165, 0.165), (-0.96, 0.28), (0.46, 0.64), bevel=0.02, name="SlideShell")
    g.box("Slide", "dark", (-0.105, 0.105), (-0.97, 0.08), (0.45, 0.61), cut=True, name="SlideChannel")
    g.box("Slide", "dark", (-0.175, -0.10), (-0.30, -0.10), (0.52, 0.61), cut=True, name="EjectPort")
    g.box("Slide", "frame", (0.04, 0.10), (0.12, 0.24), (0.63, 0.70), bevel=0.008, name="RearSight_L")
    g.box("Slide", "frame", (-0.10, -0.04), (0.12, 0.24), (0.63, 0.70), bevel=0.008, name="RearSight_R")
    g.box("Slide", "frame", (-0.03, 0.03), (-0.93, -0.85), (0.63, 0.70), bevel=0.008, name="FrontSight")
    g.pivot("Slide", (0.0, -0.34, 0.55))

    # ---- Mag: follows the grip's slant inside the well, base plate under the grip -------------------------------------
    g.prism("Mag", "panel", [(-0.088, 0.10), (0.062, 0.10), (0.172, -0.39), (0.032, -0.39)], "x", -0.068, 0.068,
            bevel=0.01, name="MagBody")
    g.box("Mag", "frame", (-0.115, 0.115), (-0.05, 0.22), (-0.44, -0.385), bevel=0.018, name="MagBase")
    g.pivot("Mag", (0.0, -0.013, 0.10))
    g.prism("Trigger", "accent", [(-0.31, 0.11), (-0.27, 0.11), (-0.29, 0.03), (-0.32, 0.02)], "x", -0.025, 0.025,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.29, 0.10))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -0.82 + i * 0.09
        g.glow_side((y0, y0 + 0.055), (0.22, 0.34), 0.165, lean=0.45)       # '///' on the frame
    g.glow_side((0.04, 0.24), (0.13, 0.155), 0.165)                         # strip under the white panels

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -0.10, -0.12))      # palm contact: front strap of the grip (y -0.12 here), 0.02 inside
    g.socket("Muzzle", (0.0, -0.96, 0.535))
    g.socket("Sight", (0.0, 0.18, 0.75))          # at the rear sight, 0.05 above its top edge, on the bore line
    g.socket("MagWell", (0.0, -0.013, 0.10))
    g.socket("Eject", (-0.165, -0.20, 0.565))
    g.socket("Charm", (0.0, -0.67, 0.14))


def paint(P):
    P.glow_housings()
    ink = (22, 22, 24)
    chalk = (230, 230, 226)
    # slide face: orange (chart YN: a = x, b = z)
    P.rect("Slide", "YN", (-0.30, 0.30), (0.40, 0.70), rgb=ORANGE, only=("slide",))
    for dk, sx in P.sides():
        # slide: BLACKLINE stencil, '///' on the left (the right side has the ejection port there), serrations
        P.text("Slide", dk, "BLACKLINE", (sx * -0.62, 0.55), 0.06, chalk, shear=0.10, bold=0.025, only=("slide",))
        if sx > 0:
            P.slashes("Slide", dk, (-0.20, 0.55), 0.065, ORANGE, only=("slide",))
        for i in range(5):
            y = 0.06 + i * 0.035
            P.line("Slide", dk, (sx * y, 0.49), (sx * y, 0.62), 0.012, rgb=(18, 18, 20), height=-0.01,
                   only=("slide",))
        # white panel: model name; frame: orange accent line over the glow bars
        P.text("Body", dk, "P-9", (sx * 0.10, 0.29), 0.075, ink, shear=0.10, bold=0.03, only=("white",))
        P.line("Body", dk, (sx * -0.86, 0.40), (sx * -0.52, 0.40), 0.016, rgb=ORANGE, only=("frame",))
        # grip: orange line down its back edge, grooves
        P.line("Body", dk, (sx * 0.06, 0.10), (sx * 0.18, -0.34), 0.02, rgb=ORANGE, only=("frame",))
        for i in range(4):
            z = -0.04 - i * 0.075
            y = -0.15 + (0.14 - z) * 0.27
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.16), z), 0.013, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.066, ORANGE), (0.053, (26, 27, 30))):
            pts = [(sx * -0.67 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.17 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -0.67, -0.17), 0.066, (236, 236, 232), shear=0.22, bold=0.03)
