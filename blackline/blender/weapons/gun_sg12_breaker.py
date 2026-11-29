"""SG-12 Breaker - pump shotgun. Reference: docs/blackline/reference/weapon_sg12_breaker.png.

Measured from the sheet's side view (420 px per stud at 2.80 studs overall, Grip at the origin):
  muzzle face y -2.07, stock rear y +0.73, muzzle block z 0.02..0.78, body top z 0.72, grip foot z -0.45.
The big orange octagonal muzzle block is the signature shape. The design has no magazine, so the moving part is
`Pump`: the lower fore-end with its white vented side plates, which slides 0.25 back toward the receiver. The
support hand holds the Pump. Shells load through a port under the barrel housing (MagWell socket).
The ejection port is on the right side (-X), where the left side carries the glowing '///' bars.
The charm hangs under the muzzle block: on the sheet it hangs from the trigger guard, which is inside the right
hand of a blocky R15 character.
The small hooded box on the top block (detail, final and first-person panels) is the sight. It is built as an open
frame, with no lens or panel, so the ADS camera looks straight through it; its orange lights are on the frame's outer
sides, facing away from the aiming eye, which sees only a thin sliver of their rear edges beside the frame.
"""

import math

ID = "sg12_breaker"
DISPLAY = "SG-12 Breaker"
KIND = "shotgun"
CODE = "SG12"
REFERENCE = "weapon_sg12_breaker.png"

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black body, grip, stock, pump block
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # graphite pad
    "white":  dict(rgb=(226, 226, 222), rough=0.40, metal=0.10),  # upper shell, badge plates, pump plates
    "orange": dict(rgb=(236, 108, 22), rough=0.45, metal=0.15),   # muzzle block, grip foot
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # trigger, charm chain
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, ports
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(120, 255, 140),
         palette={"orange": dict(rgb=(52, 140, 72)), "white": dict(rgb=(216, 222, 214))}),
]
WIDTH = 1.15
SIGHT_KIND = "optic"                # the sheet's hooded box sight, as an open frame
ADS_VIEW = dict(distance=1.4, fov=62.0)   # mirrors adsDistance / adsFov in src/shared/Weapons/Registry.luau
FOREARM_R = (20.0, 45.0)
FOREARM_L = (35.0, 25.0)
SUPPORT_PART = "Pump"
PALETTE_SECONDARY = "white"
NOTES = (
    "Parts are Body, Pump, Trigger and Glow: there is no Mag. Body, Pump and Trigger share one material "
    "(M_SG12_Body) and one 1024 atlas. Pump is the lower fore-end; it slides back along +Y from its pivot at "
    "rest with 0.36 of room behind it (the game racks it 0.32 and kicks it 0.34), and the Support socket is on it, "
    "so move the left hand with the Pump. Support is the palm's contact point "
    "on the underside of the Pump, on the centre line (0.02 inside the surface): a hand centred on it wraps the "
    "Pump. MagWell is the shell loading port under the barrel housing, in the gap the Pump slides into; there is no "
    "magazine to seat. The sight is the boxed frame on the top block, open front to back (no glass, lens plane or "
    "panel): Sight is the centre of its opening, 0.115 from each side wall and 0.08 from roof and floor, mid-way "
    "along the frame, and the ADS line along -Y passes through it without touching anything. There is no front "
    "post. The frame's orange lights are on its outer sides. The ejection port "
    "is on the right side (-X); the glowing '///' bars are on the left side only. All X dimensions carry a 1.15 "
    "width factor."
)


def _octagon(hw, z0, z1, ch):
    return [(-hw + ch, z0), (hw - ch, z0), (hw, z0 + ch), (hw, z1 - ch), (hw - ch, z1), (-hw + ch, z1),
            (-hw, z1 - ch), (-hw, z0 + ch)]


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.box("Body", "frame", (-0.185, 0.185), (-1.45, -0.56), (0.21, 0.70), bevel=0.015, name="Core")
    g.prism("Body", "white", [(-1.44, 0.30), (-1.44, 0.72), (-0.42, 0.72), (-0.62, 0.30)], "x", -0.20, 0.20,
            bevel=0.015, name="UpperShell")
    g.prism("Body", "frame", [(-0.60, 0.15), (0.37, 0.15), (0.37, 0.72), (-0.46, 0.72), (-0.60, 0.50)], "x",
            -0.205, 0.205, bevel=0.02, name="RearBody")
    # muzzle block: octagonal drum with a tapered nose, black collar behind it
    g.prism("Body", "orange", _octagon(0.265, 0.02, 0.78, 0.12), "y", -1.90, -1.39, bevel=0.025, name="MuzzleBlock")
    g.loft("Body", "orange", -1.90, _octagon(0.265, 0.02, 0.78, 0.12), -2.07, _octagon(0.20, 0.12, 0.68, 0.09),
           bevel=0.02, name="MuzzleNose")
    g.cyl("Body", "dark", (0.0, -1.92, 0.40), "y", 0.14, 0.34, seg=8, cut=True, name="Bore")
    g.box("Body", "frame", (-0.215, 0.215), (-1.44, -1.36), (0.19, 0.74), bevel=0.015, name="Collar")
    # badge plates on both sides of the rear body
    plate = [(-0.25, 0.42), (-0.17, 0.62), (0.33, 0.62), (0.35, 0.55), (0.27, 0.35), (-0.20, 0.35)]
    g.prism("Body", "white", plate, "x", 0.18, 0.222, bevel=0.012, name="Badge_L")
    g.prism("Body", "white", plate, "x", -0.222, -0.18, bevel=0.012, name="Badge_R")
    # top rail, and the sheet's boxed sight on its block: an open frame (window 0.20 x 0.16 before WIDTH, centre
    # z 0.915) that the ADS camera looks straight through. Nothing ahead of it reaches the sight line; from the eye
    # the top of the muzzle block (z 0.78) shows in the lowest part of the window, 0.135 under the line.
    g.box("Body", "frame", (-0.08, 0.08), (-1.13, -0.51), (0.70, 0.79), bevel=0.01, name="Rail")
    g.box("Body", "frame", (-0.13, 0.13), (-0.24, 0.10), (0.70, 0.81), bevel=0.015, name="SightBlock")
    g.prism("Body", "frame", [(-0.17, 0.79), (0.07, 0.79), (0.07, 1.01), (0.05, 1.03), (-0.15, 1.03),
                              (-0.17, 1.01)], "x", -0.13, 0.13, bevel=0.012, name="SightHood")
    g.box("Body", "dark", (-0.10, 0.10), (-0.21, 0.11), (0.835, 0.995), cut=True, name="SightWindow")
    # stock stub with a butt pad
    g.prism("Body", "frame", [(0.33, 0.13), (0.70, 0.20), (0.70, 0.55), (0.64, 0.60), (0.33, 0.60)], "x",
            -0.16, 0.16, bevel=0.02, name="Stock")
    g.box("Body", "panel", (-0.175, 0.175), (0.64, 0.73), (0.17, 0.57), bevel=0.03, name="ButtPad")
    # grip with an orange foot, trigger guard
    g.prism("Body", "frame", [(-0.23, 0.17), (0.13, 0.17), (0.27, -0.30), (-0.11, -0.30)], "x", -0.13, 0.13,
            bevel=0.03, name="Grip")
    g.prism("Body", "orange", [(-0.13, -0.27), (0.28, -0.27), (0.31, -0.45), (-0.09, -0.45)], "x", -0.14, 0.14,
            bevel=0.025, name="GripFoot")
    g.box("Body", "frame", (-0.045, 0.045), (-0.60, -0.17), (-0.03, 0.01), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.60, -0.56), (-0.03, 0.17), bevel=0.01, name="GuardPost")
    # cuts: ejection port (right side), shell loading port under the barrel housing
    g.box("Body", "dark", (-0.26, -0.17), (-0.86, -0.62), (0.43, 0.57), cut=True, name="EjectPort")
    g.box("Body", "dark", (-0.10, 0.10), (-0.84, -0.64), (0.19, 0.27), cut=True, name="LoadPort")
    # charm under the muzzle block, ahead of the support hand
    g.box("Body", "steel", (-0.018, 0.018), (-1.85, -1.81), (-0.22, 0.05), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -1.83, -0.30), "x", 0.10, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -1.93, -0.40), (0.03, -1.73, 0.02))

    # ---- moving parts -------------------------------------------------------------------------------------------------
    # The Pump stops 0.36 short of the trigger guard: the game racks it 0.32 and kicks it 0.34 (ViewmodelController).
    g.prism("Pump", "frame", [(-1.37, 0.0), (-1.31, -0.07), (-1.02, -0.07), (-0.96, 0.0), (-0.96, 0.20),
                              (-1.37, 0.20)], "x", -0.225, 0.225, bevel=0.02, name="PumpBlock")
    g.box("Pump", "white", (0.215, 0.245), (-1.35, -0.98), (0.03, 0.35), bevel=0.012, name="PumpPlate_L")
    g.box("Pump", "white", (-0.245, -0.215), (-1.35, -0.98), (0.03, 0.35), bevel=0.012, name="PumpPlate_R")
    g.pivot("Pump", (0.0, -1.165, 0.07))
    g.prism("Trigger", "steel", [(-0.42, 0.14), (-0.37, 0.14), (-0.39, 0.05), (-0.43, 0.04)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.395, 0.14))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -0.90 + i * 0.10
        g.glow_side((y0, y0 + 0.07), (0.445, 0.575), 0.20, both=False, side=1, lean=0.45)   # '///' on the left side
    g.glow_top((-0.07, 0.07), (-0.44, -0.32), 0.72)          # top light ahead of the sight (the frame hides it in ADS)
    g.glow_side((-0.12, 0.02), (0.87, 0.95), 0.13)           # lights on the outside of the sight frame, both sides

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -1.165, -0.05))     # palm contact: underside of the Pump (z -0.07), 0.02 inside
    g.socket("Muzzle", (0.0, -2.07, 0.40))
    g.socket("Sight", (0.0, -0.05, 0.915))        # centre of the sight frame's opening, mid-way along the frame
    g.socket("MagWell", (0.0, -0.74, 0.21))
    g.socket("Eject", (-0.20, -0.74, 0.50))
    g.socket("Charm", (0.0, -1.83, 0.02))
    g.socket("Back", (0.0, -0.60, 0.45))


def paint(P):
    P.glow_housings()
    ink = (22, 22, 24)
    for dk, sx in P.sides():
        P.text("Body", dk, "SG-12", (sx * -1.13, 0.51), 0.12, ink, shear=0.14, bold=0.03, only=("white",))
        P.text("Body", dk, "B", (sx * 0.05, 0.485), 0.17, ink, shear=0.22, bold=0.035, only=("white",))
        for y, z in ((-0.15, 0.585), (0.29, 0.585), (0.24, 0.385), (-0.17, 0.385)):
            pts = [(sx * y + 0.013 * math.cos(i * math.pi / 3), z + 0.013 * math.sin(i * math.pi / 3))
                   for i in range(6)]
            P.poly("Body", dk, pts, rgb=(70, 70, 68), height=-0.008, only=("white",))
        # muzzle block: ring seam near its rear, panel line along the middle
        P.line("Body", dk, (sx * -1.47, 0.06), (sx * -1.47, 0.74), 0.014, rgb=(150, 62, 10), height=-0.008,
               only=("orange",))
        P.line("Body", dk, (sx * -1.50, 0.40), (sx * -1.86, 0.40), 0.012, rgb=(150, 62, 10), height=-0.008,
               only=("orange",))
        # orange accents on the rear body, grip grooves
        P.line("Body", dk, (sx * -0.50, 0.26), (sx * -0.36, 0.26), 0.022, rgb=ORANGE, only=("frame",))
        P.line("Body", dk, (sx * 0.40, 0.24), (sx * 0.62, 0.28), 0.02, rgb=ORANGE, only=("frame",))
        for i in range(4):
            z = 0.02 - i * 0.07
            y = -0.17 + (0.17 - z) * 0.30
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.26), z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.086, ORANGE), (0.070, (26, 27, 30))):
            pts = [(sx * -1.83 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.30 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -1.83, -0.30), 0.085, (236, 236, 232), shear=0.22, bold=0.03)
        # pump plates: three leaning vent slots and corner screws
        for i in range(3):
            a = sx * -1.165 + (i - 1) * 0.085
            P.poly("Pump", dk, [(a - 0.045, 0.13), (a - 0.010, 0.13), (a + 0.035, 0.27), (a + 0.0, 0.27)],
                   rgb=(18, 18, 20), height=-0.012, only=("white",))
        for y, z in ((-1.31, 0.31), (-1.02, 0.31), (-1.02, 0.07), (-1.31, 0.07)):
            pts = [(sx * y + 0.012 * math.cos(i * math.pi / 3), z + 0.012 * math.sin(i * math.pi / 3))
                   for i in range(6)]
            P.poly("Pump", dk, pts, rgb=(70, 70, 68), height=-0.008, only=("white",))
    # right side only: small painted '///' under the model number (the left side has the glowing bars instead).
    # Chart XN runs a = -y, so a = 1.20 is gun y = -1.20.
    P.slashes("Body", "XN", (1.20, 0.385), 0.06, ORANGE, only=("white",))
    P.slashes("Body", "ZP", (-0.82, 0.0), 0.06, ORANGE, only=("frame",))
