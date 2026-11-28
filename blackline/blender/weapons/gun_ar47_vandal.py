"""AR-47 Vandal - assault rifle. Reference: docs/blackline/reference/weapon_ar47_vandal.png.

Measured from the sheet's side view (332 px per stud at 3.30 studs overall, Grip at the origin):
  muzzle tip y -2.29, butt y +1.01, barrel axis z 0.35, hump top z 0.78, mag bottom z -0.50, grip bottom z -0.34.
The sheet's side view shows the gun's LEFT side (+X, muzzle on the left). The bolt handle and ejection port are on
the right side (-X), which the sheet does not show.
Hand fit drives three dimensions: the handguard underside between the collar and the mag is 0.9 long (one R15 hand),
the charm hangs in front of that hand, and the mag sits clear of both hands.
"""

import math

ID = "ar47_vandal"
DISPLAY = "AR-47 Vandal"
KIND = "rifle"
CODE = "AR47"
REFERENCE = "weapon_ar47_vandal.png"

COLORS = {
    "frame":  dict(rgb=(38, 40, 44), rough=0.62, metal=0.10),     # graphite structure, grip, stock pad
    "panel":  dict(rgb=(60, 63, 68), rough=0.50, metal=0.30),     # lighter graphite shells
    "red":    dict(rgb=(142, 43, 37), rough=0.45, metal=0.20),    # stepped top cover
    "plate":  dict(rgb=(212, 200, 180), rough=0.50, metal=0.0),   # bone marking plate
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # barrel, bolt, trigger, charm chain
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, port, well interiors
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(60, 220, 255),
         palette={"red": dict(rgb=(28, 118, 132)), "plate": dict(rgb=(226, 230, 232))}),
]
WIDTH = 1.15                        # X scale: the sheet's in-game panel shows the rifle about half a hand wide
SIGHT_KIND = "iron"                 # rear notch + front post; Sight sits 0.05 above the rear sight's top edge
ADS_VIEW = dict(distance=1.4, fov=52.0)   # mirrors adsDistance / adsFov in src/shared/Weapons/Registry.luau
FOREARM_R = (20.0, 45.0)            # preferred proxy forearm (yaw out, pitch down); the rig check picks the
FOREARM_L = (35.0, 25.0)            # nearest direction that clears the gun
MAG_SWING = -1.0                    # mag rocks forward (bottom toward the muzzle) when it drops
PALETTE_SECONDARY = "red"
NOTES = (
    "Body, Mag, Bolt and Trigger share one material (M_AR47_Body) and one 1024 atlas, so a skin PNG recolours all "
    "of them. Support is the palm's contact point on the underside of the handguard, on the centre line (0.02 "
    "inside the surface): a hand centred on it wraps the handguard. Iron sights only (rear notch and front post on the "
    "hump, both tops at z 0.845): Sight is on the bore line (x = 0) at the rear sight, 0.05 above its top edge, so "
    "the ADS line along -Y clears the front post by 0.05 and nothing crosses it. The Bolt handle and ejection port are on the right side (-X); the Bolt "
    "travels +0.25 on Y inside the port. The Mag rocks forward when it drops (negative rotation about X at its "
    "pivot). The Mag's orange stripe is painted, not part of Glow, because Glow does not move with the Mag. "
    "Trigger rotates about X at its pin. All X dimensions carry a 1.15 width factor."
)


def build(g):
    # ---- Body: structure ------------------------------------------------------------------------------------------
    g.prism("Body", "frame", [(-2.02, 0.26), (-1.96, 0.20), (-1.10, 0.20), (-1.02, 0.105), (0.12, 0.105),
                              (0.12, 0.50), (-2.02, 0.50)], "x", -0.16, 0.16, bevel=0.015, name="Core")
    g.prism("Body", "panel", [(-2.00, 0.25), (-1.95, 0.19), (-1.20, 0.19), (-1.10, 0.30), (-1.10, 0.44),
                              (-2.00, 0.44)], "x", -0.19, 0.19, name="HandguardShell")
    g.prism("Body", "frame", [(-1.16, 0.29), (-1.03, 0.13), (-0.62, 0.13), (-0.50, 0.29), (-0.62, 0.44),
                              (-1.03, 0.44)], "x", -0.205, 0.205, name="HexBlock")
    g.prism("Body", "panel", [(-0.50, 0.20), (-0.44, 0.12), (0.10, 0.12), (0.14, 0.20), (0.14, 0.46),
                              (-0.50, 0.46)], "x", -0.185, 0.185, name="ReceiverShell")
    g.box("Body", "frame", (-0.18, 0.18), (-1.98, -0.05), (0.44, 0.53), bevel=0.012, name="UnderRail")
    g.prism("Body", "red", [(-1.90, 0.50), (-1.90, 0.56), (-1.86, 0.59), (-1.55, 0.59), (-1.50, 0.65),
                            (-1.19, 0.65), (-1.14, 0.71), (-0.84, 0.71), (-0.78, 0.78), (-0.26, 0.78),
                            (-0.12, 0.60), (-0.12, 0.50)], "x", -0.165, 0.165, name="TopCover")
    # marking plates, proud of the receiver shell on both sides
    plate = [(-0.57, 0.235), (-0.45, 0.445), (0.13, 0.445), (0.13, 0.30), (0.07, 0.235)]
    g.prism("Body", "plate", plate, "x", 0.16, 0.212, bevel=0.012, name="Plate_L")
    g.prism("Body", "plate", plate, "x", -0.212, -0.16, bevel=0.012, name="Plate_R")
    # stock, butt pad, top strip
    g.prism("Body", "panel", [(0.10, 0.30), (0.10, 0.55), (0.95, 0.55), (1.00, 0.49), (1.00, -0.04),
                              (0.96, -0.08), (0.80, -0.08), (0.66, 0.10), (0.50, 0.26), (0.28, 0.30)],
            "x", -0.13, 0.13, name="Stock")
    g.box("Body", "frame", (-0.15, 0.15), (0.92, 1.01), (-0.08, 0.55), bevel=0.03, name="ButtPad")
    g.box("Body", "red", (-0.12, 0.12), (0.18, 0.72), (0.53, 0.60), bevel=0.015, name="StockStrip")
    g.box("Body", "frame", (-0.142, 0.142), (0.24, 0.70), (0.45, 0.545), bevel=0.012, name="CheekRiser")
    # layered detail: dark rail along the handguard's lower edge, steel cross-bolt bosses on the hex block
    g.prism("Body", "frame", [(-1.92, 0.185), (-1.24, 0.185), (-1.19, 0.245), (-1.92, 0.245)], "x", -0.202, 0.202,
            bevel=0.012, name="HandguardRail")
    for i, (y, z) in enumerate(((-1.02, 0.29), (-0.64, 0.29))):
        g.cyl("Body", "steel", (0.0, y, z), "x", 0.038, 0.44, seg=8, bevel=0.008, name=f"CrossBolt_{i}")
    # grip and trigger guard
    g.prism("Body", "frame", [(-0.19, 0.14), (0.10, 0.14), (0.27, -0.30), (0.24, -0.34), (0.0, -0.34),
                              (-0.04, -0.30)], "x", -0.12, 0.12, bevel=0.03, name="Grip")
    g.box("Body", "frame", (-0.045, 0.045), (-0.46, -0.10), (-0.012, 0.03), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.46, -0.42), (-0.012, 0.13), bevel=0.01, name="GuardPost")
    # barrel group
    g.box("Body", "frame", (-0.205, 0.205), (-2.16, -1.96), (0.17, 0.50), bevel=0.03, name="Collar")
    g.cyl("Body", "steel", (0.0, -2.10, 0.35), "y", 0.085, 0.22, seg=8, name="Barrel")
    g.cyl("Body", "steel", (0.0, -2.24, 0.35), "y", 0.115, 0.10, seg=8, bevel=0.02, name="MuzzleBlock")
    g.cyl("Body", "dark", (0.0, -2.25, 0.35), "y", 0.05, 0.12, seg=8, cut=True, name="Bore")
    # iron sights on the hump: rear notch at its back, front post at its front; both tops at z = 0.845, which is
    # 0.05 under the Sight socket's line (ADS rule: nothing may cross that line)
    g.box("Body", "frame", (0.05, 0.12), (-0.42, -0.30), (0.77, 0.845), bevel=0.01, name="RearSight_L")
    g.box("Body", "frame", (-0.12, -0.05), (-0.42, -0.30), (0.77, 0.845), bevel=0.01, name="RearSight_R")
    g.box("Body", "frame", (-0.03, 0.03), (-0.76, -0.70), (0.77, 0.845), bevel=0.008, name="FrontPost")
    # cuts: mag well, ejection port / bolt channel on the right side
    g.box("Body", "dark", (-0.125, 0.125), (-1.01, -0.48), (0.04, 0.17), cut=True, name="MagWell")
    g.box("Body", "dark", (-0.23, -0.165), (-1.09, -0.65), (0.27, 0.43), cut=True, name="Port")
    # charm: chain link from the collar, octagonal token (joined into Body, hangs at the Charm socket)
    g.box("Body", "steel", (-0.018, 0.018), (-2.13, -2.09), (-0.02, 0.19), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -2.11, -0.11), "x", 0.10, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -2.21, -0.21), (0.03, -2.01, 0.17))

    # ---- moving parts -----------------------------------------------------------------------------------------------
    g.prism("Mag", "panel", [(-0.99, 0.16), (-0.49, 0.16), (-0.63, -0.44), (-1.07, -0.44)], "x", -0.115, 0.115,
            name="MagBody")
    g.box("Mag", "frame", (-0.125, 0.125), (-1.09, -0.61), (-0.50, -0.43), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, -0.74, 0.16))
    g.box("Bolt", "steel", (-0.25, -0.172), (-1.05, -0.93), (0.30, 0.40), bevel=0.012, name="BoltHandle")
    g.pivot("Bolt", (-0.21, -0.99, 0.35))
    g.prism("Trigger", "steel", [(-0.30, 0.10), (-0.25, 0.10), (-0.27, 0.03), (-0.31, 0.02)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.275, 0.10))

    # ---- glow strips (Neon in Roblox) ---------------------------------------------------------------------------------
    g.glow_side((-1.76, -1.25), (0.285, 0.33), 0.19)          # handguard
    g.glow_side((-0.88, -0.46), (0.465, 0.515), 0.18)         # under the hump
    g.glow_side((0.20, 0.63), (0.39, 0.42), 0.13)             # stock

    # ---- sockets ------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -1.55, 0.205))      # palm contact: underside of the handguard (z 0.185), 0.02 inside
    g.socket("Muzzle", (0.0, -2.29, 0.35))
    g.socket("Sight", (0.0, -0.36, 0.895))        # at the rear sight, 0.05 above its top edge, on the bore line
    g.socket("MagWell", (0.0, -0.74, 0.16))
    g.socket("Eject", (-0.205, -0.80, 0.35))
    g.socket("Charm", (0.0, -2.11, 0.17))
    g.socket("Back", (0.0, -0.60, 0.30))


def paint(P):
    P.glow_housings()
    ink = (26, 26, 28)
    for dk, sx in P.sides():
        # marking plate: "/// AR-47" reads left to right on both sides
        cx = sx * -0.22 - (0.0 if sx > 0 else 0.12)      # keep clear of the plate's slanted (muzzle) end
        P.slashes("Body", dk, (cx - 0.15, 0.335), 0.11, ink, only=("plate",))
        P.text("Body", dk, "AR-47", (cx + 0.14, 0.335), 0.09, ink, shear=0.12, only=("plate",))
        # house wordmark on the stock
        P.text("Body", dk, "BLACKLINE", (sx * 0.45, 0.325), 0.04, (150, 152, 156), only=("panel",))
        # orange accents: stock rear line, collar ring, handguard vents
        P.line("Body", dk, (sx * 0.78, 0.50), (sx * 0.78, 0.18), 0.022, rgb=ORANGE, only=("panel",))
        P.line("Body", dk, (sx * 0.78, 0.18), (sx * 0.86, 0.02), 0.022, rgb=ORANGE, only=("panel",))
        P.line("Body", dk, (sx * -2.06, 0.20), (sx * -2.06, 0.48), 0.02, rgb=ORANGE, only=("frame",))
        for i in range(3):
            y = -1.86 + i * 0.09
            P.line("Body", dk, (sx * y, 0.375), (sx * (y + 0.04), 0.425), 0.022, rgb=(14, 14, 16), height=-0.012,
                   only=("panel",))
        # grip grooves
        for i in range(4):
            z = -0.02 - i * 0.07
            P.line("Body", dk, (sx * (-0.08 + i * 0.027), z), (sx * (0.16 + i * 0.027), z), 0.014,
                   rgb=(20, 21, 23), height=-0.01, only=("frame",))
        # charm token: orange rim and X
        for r, col in ((0.086, ORANGE), (0.070, (30, 31, 34))):
            pts = [(sx * -2.11 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.11 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.line("Body", dk, (sx * -2.15, -0.15), (sx * -2.07, -0.07), 0.022, rgb=ORANGE)
        P.line("Body", dk, (sx * -2.15, -0.07), (sx * -2.07, -0.15), 0.022, rgb=ORANGE)
        # mag: orange stripe along its slant, on the mag's own charts
        P.poly("Mag", dk, [(sx * -0.80, 0.04), (sx * -0.74, 0.04), (sx * -0.84, -0.38), (sx * -0.90, -0.38)],
               rgb=ORANGE, only=("panel",))
        # cooling slots on the hump, serial on the handguard, plate screws
        for i in range(3):
            y = -0.66 + i * 0.10
            P.line("Body", dk, (sx * y, 0.655), (sx * (y + 0.045), 0.725), 0.026, rgb=(52, 16, 14), height=-0.012,
                   only=("red",))
        P.text("Body", dk, "SN 0047-BL", (sx * -1.40, 0.397), 0.032, (128, 130, 134), only=("panel",))
        for y, z in ((-0.42, 0.415), (0.10, 0.415), (0.05, 0.265)):
            pts = [(sx * y + 0.013 * math.cos(i * math.pi / 3), z + 0.013 * math.sin(i * math.pi / 3))
                   for i in range(6)]
            P.poly("Body", dk, pts, rgb=(60, 58, 54), height=-0.008, only=("plate",))
    # top: seam down the cover, small house mark on the hump
    P.line("Body", "ZP", (-1.85, 0.0), (-0.30, 0.0), 0.012, rgb=(92, 28, 24), height=-0.008, only=("red",))
    P.slashes("Body", "ZP", (-0.62, 0.0), 0.10, (34, 14, 12), only=("red",))
