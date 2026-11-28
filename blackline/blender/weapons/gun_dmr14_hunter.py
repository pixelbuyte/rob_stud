"""DMR-14 Hunter - marksman rifle. Reference: docs/blackline/reference/weapon_dmr14_hunter.png.

Measured from the sheet's blockout and detail panels (about 102 px per stud at 3.80 studs overall, Grip at the
origin): muzzle face y -2.98, stock rear y +0.82, arch top z 0.75, scope top z 1.16, grip bottom z -0.38.
The signature shape is the long olive arch: a crescent fore-body whose front end sweeps down to a foot below the
muzzle box, with a concave underside. Behind it sit a black receiver, a boxed scope and an angular stock.
The sheet shows no magazine; a short flush box mag is added ahead of the trigger guard because the rig needs one.
The scope is an open tube, so the ADS camera can look through it; its glow sits on the tube floor.
"""

import math

ID = "dmr14_hunter"
DISPLAY = "DMR-14 Hunter"
KIND = "dmr"
CODE = "DMR14"
REFERENCE = "weapon_dmr14_hunter.png"

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black receiver, stock, grip, scope
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # graphite inset panels, mag
    "olive":  dict(rgb=(92, 99, 64), rough=0.55, metal=0.10),     # arch
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # bolt, trigger, charm chain
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, port, well, scope interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(255, 210, 90), palette={"olive": dict(rgb=(196, 166, 118))}),      # desert tan arch
]
WIDTH = 1.15
SIGHT_KIND = "scope"
ADS_VIEW = dict(distance=1.2, fov=30.0)   # mirrors adsDistance / adsFov in src/shared/Weapons/Registry.luau
FOREARM_R = (20.0, 45.0)
FOREARM_L = (35.0, 25.0)
MAG_SWING = -1.0
PALETTE_SECONDARY = "olive"
NOTES = (
    "Body, Mag, Bolt and Trigger share one material (M_DMR14_Body) and one 1024 atlas. Support is the palm's "
    "contact point on the underside of the arch, on the centre line (0.02 inside the surface): a hand centred on "
    "it wraps the arch. Sight is on the scope tube's centre line, inside the eyepiece. The tube is open end to end "
    "(it did not have to be, since the game hides the model behind the scope overlay at full ADS), so nothing "
    "crosses the line. Glow includes a strip on the tube floor, 0.068 under the line; it shows through the tube "
    "while the ADS blend still draws the model. The Mag is a short flush box ahead of the trigger guard "
    "(the sheet shows none) and rocks forward when it drops (negative rotation about X). The Bolt handle and "
    "ejection port are on the right side (-X), low on the receiver; the Bolt travels +0.25 on Y inside the port. "
    "All X dimensions carry a 1.15 width factor."
)

ARCH = [(-2.90, -0.20), (-2.93, 0.20), (-2.80, 0.36), (-2.50, 0.54), (-2.10, 0.66), (-1.60, 0.73), (-1.10, 0.75),
        (-0.75, 0.73), (-0.75, 0.20), (-1.05, 0.36), (-1.45, 0.43), (-1.90, 0.40), (-2.28, 0.27), (-2.56, 0.08),
        (-2.76, -0.20)]


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.prism("Body", "olive", ARCH, "x", -0.20, 0.20, bevel=0.03, name="Arch")
    # black spine set into the top of the arch (reads as the barrel line), muzzle box at the front
    g.prism("Body", "frame", [(-2.74, 0.40), (-2.46, 0.57), (-2.08, 0.69), (-1.60, 0.76), (-1.10, 0.78),
                              (-0.78, 0.76), (-0.78, 0.70), (-1.10, 0.71), (-1.60, 0.69), (-2.06, 0.62),
                              (-2.42, 0.50), (-2.70, 0.33)], "x", -0.085, 0.085, bevel=0.01, name="Spine")
    g.box("Body", "frame", (-0.13, 0.13), (-2.98, -2.72), (0.20, 0.44), bevel=0.025, name="MuzzleBox")
    g.box("Body", "dark", (-0.07, 0.07), (-3.0, -2.80), (0.255, 0.385), cut=True, name="Bore")
    # receiver with an inset panel for the model number
    g.prism("Body", "frame", [(-0.80, 0.10), (0.30, 0.10), (0.30, 0.76), (-0.72, 0.76), (-0.80, 0.68)], "x",
            -0.205, 0.205, bevel=0.02, name="Receiver")
    g.prism("Body", "panel", [(-0.55, 0.42), (0.22, 0.42), (0.22, 0.66), (-0.47, 0.66)], "x", -0.213, 0.213,
            bevel=0.01, name="ReceiverPanel")
    # scope: mount, boxed tube with a flared objective, eyepiece; cut through so the camera can look along it
    g.box("Body", "frame", (-0.07, 0.07), (-0.45, 0.15), (0.75, 0.89), bevel=0.01, name="ScopeMount")
    g.box("Body", "frame", (-0.14, 0.14), (-0.62, 0.28), (0.88, 1.16), bevel=0.03, name="ScopeBody")
    g.box("Body", "frame", (-0.16, 0.16), (-0.76, -0.60), (0.86, 1.18), bevel=0.025, name="ScopeObjective")
    g.box("Body", "frame", (-0.125, 0.125), (0.26, 0.36), (0.905, 1.135), bevel=0.02, name="ScopeEyepiece")
    g.box("Body", "frame", (-0.05, 0.05), (-0.20, -0.06), (1.15, 1.21), bevel=0.012, name="ScopeTurret")
    g.box("Body", "dark", (-0.09, 0.09), (-0.80, 0.40), (0.94, 1.10), cut=True, name="ScopeBore")
    # stock with an inset panel
    g.prism("Body", "frame", [(0.30, 0.20), (0.30, 0.74), (0.55, 0.74), (0.82, 0.60), (0.82, 0.02), (0.72, -0.06),
                              (0.52, 0.12)], "x", -0.15, 0.15, bevel=0.025, name="Stock")
    g.prism("Body", "panel", [(0.40, 0.24), (0.74, 0.14), (0.74, 0.56), (0.40, 0.56)], "x", -0.158, 0.158,
            bevel=0.01, name="StockPanel")
    # grip and trigger guard
    g.prism("Body", "frame", [(-0.19, 0.14), (0.10, 0.14), (0.27, -0.34), (0.24, -0.38), (0.0, -0.38),
                              (-0.04, -0.34)], "x", -0.12, 0.12, bevel=0.03, name="Grip")
    g.box("Body", "frame", (-0.045, 0.045), (-0.48, -0.10), (-0.012, 0.03), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.48, -0.44), (-0.012, 0.12), bevel=0.01, name="GuardPost")
    # cuts: mag well, ejection port / bolt channel low on the right side
    g.box("Body", "dark", (-0.12, 0.12), (-0.755, -0.495), (0.05, 0.17), cut=True, name="MagWell")
    g.box("Body", "dark", (-0.25, -0.165), (-0.74, -0.28), (0.24, 0.36), cut=True, name="Port")
    # charm under the rear of the arch, between the support hand and the mag
    g.box("Body", "steel", (-0.018, 0.018), (-1.07, -1.03), (0.05, 0.38), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -1.05, -0.04), "x", 0.10, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -1.15, -0.14), (0.03, -0.95, 0.36))

    # ---- moving parts -------------------------------------------------------------------------------------------------
    g.box("Mag", "panel", (-0.11, 0.11), (-0.745, -0.505), (-0.18, 0.16), bevel=0.02, name="MagBody")
    g.box("Mag", "frame", (-0.12, 0.12), (-0.76, -0.49), (-0.23, -0.16), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, -0.625, 0.16))
    g.box("Bolt", "steel", (-0.258, -0.172), (-0.70, -0.60), (0.26, 0.34), bevel=0.012, name="BoltHandle")
    g.pivot("Bolt", (-0.215, -0.65, 0.30))
    g.prism("Trigger", "steel", [(-0.30, 0.09), (-0.25, 0.09), (-0.27, 0.03), (-0.31, 0.02)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.275, 0.09))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -1.06 + i * 0.085
        g.glow_side((y0, y0 + 0.055), (0.50, 0.62), 0.20, lean=0.45)      # '///' on the arch, by the receiver
    g.glow_side((0.34, 0.54), (0.655, 0.685), 0.15)                       # stock top line
    g.glow_top((-0.07, 0.07), (-0.55, 0.20), 0.94, housing=False)         # scope tube floor

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -1.75, 0.43))       # palm contact: underside of the arch (z 0.41 here), 0.02 inside
    g.socket("Muzzle", (0.0, -2.98, 0.32))
    g.socket("Sight", (0.0, 0.30, 1.02))
    g.socket("MagWell", (0.0, -0.625, 0.16))
    g.socket("Eject", (-0.205, -0.42, 0.30))
    g.socket("Charm", (0.0, -1.05, 0.36))
    g.socket("Back", (0.0, -0.90, 0.50))


def paint(P):
    P.glow_housings()
    for dk, sx in P.sides():
        # wordmark following the arch (it climbs toward the receiver on both sides)
        P.text("Body", dk, "BLACKLINE", (sx * -1.84, 0.575), 0.085, (222, 222, 214), shear=0.10, bold=0.03,
               rot=sx * 10.0, only=("olive",))
        # thin orange line just above the arch's lower edge, dark seam on its foot
        pts = [(-2.50, 0.20), (-2.20, 0.36), (-1.88, 0.45), (-1.46, 0.48), (-1.10, 0.42)]
        for (y0, z0), (y1, z1) in zip(pts, pts[1:]):
            P.line("Body", dk, (sx * y0, z0), (sx * y1, z1), 0.02, rgb=ORANGE, only=("olive",))
        P.line("Body", dk, (sx * -2.74, 0.26), (sx * -2.62, 0.02), 0.014, rgb=(52, 57, 36), height=-0.008,
               only=("olive",))
        # model number and accents on the receiver
        P.text("Body", dk, "DMR-14", (sx * -0.165, 0.54), 0.10, (232, 232, 226), shear=0.10, only=("panel",))
        P.line("Body", dk, (sx * -0.62, 0.20), (sx * -0.50, 0.38), 0.022, rgb=ORANGE, only=("frame",))
        # stock: white triangle mark, orange edge lines
        tri = [(sx * 0.57, 0.48), (sx * 0.57 - 0.11, 0.28), (sx * 0.57 + 0.11, 0.28)]
        P.poly("Body", dk, tri, rgb=(230, 230, 224), only=("panel",))
        inner = [(sx * 0.57, 0.415), (sx * 0.57 - 0.062, 0.305), (sx * 0.57 + 0.062, 0.305)]
        P.poly("Body", dk, inner, rgb=(48, 50, 54), only=("panel",))
        P.line("Body", dk, (sx * 0.60, 0.685), (sx * 0.78, 0.59), 0.022, rgb=ORANGE, only=("frame",))
        P.line("Body", dk, (sx * 0.56, 0.12), (sx * 0.70, 0.0), 0.022, rgb=ORANGE, only=("frame",))
        # scope: orange ring line behind the objective, range marks
        P.line("Body", dk, (sx * -0.585, 0.90), (sx * -0.585, 1.14), 0.016, rgb=ORANGE, only=("frame",))
        for i in range(3):
            y = -0.30 + i * 0.07
            P.line("Body", dk, (sx * y, 0.98), (sx * y, 1.06), 0.012, rgb=(120, 122, 126), only=("frame",))
        # grip grooves and orange stripe
        for i in range(4):
            z = -0.03 - i * 0.07
            P.line("Body", dk, (sx * (-0.08 + i * 0.027), z), (sx * (0.16 + i * 0.027), z), 0.014,
                   rgb=(16, 17, 19), height=-0.01, only=("frame",))
        # charm token: orange rim, dark face, white triangle
        for r, col in ((0.086, ORANGE), (0.070, (26, 27, 30))):
            pts = [(sx * -1.05 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.04 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.poly("Body", dk, [(sx * -1.05, 0.005), (sx * -1.05 - 0.045, -0.07), (sx * -1.05 + 0.045, -0.07)],
               rgb=(236, 236, 232))
        # mag ribs
        for z in (0.02, -0.06):
            P.line("Mag", dk, (sx * -0.73, z), (sx * -0.52, z), 0.014, rgb=(20, 21, 23), height=-0.01,
                   only=("panel",))
    # objective rim, seen from the front
    P.rect("Body", "YN", (-0.17, 0.17), (0.87, 0.90), rgb=ORANGE, only=("frame",))
    P.rect("Body", "YN", (-0.17, 0.17), (1.14, 1.17), rgb=ORANGE, only=("frame",))
