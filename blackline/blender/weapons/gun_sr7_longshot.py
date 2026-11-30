"""SR-7 Longshot - long bolt-action sniper rifle. No production sheet exists; the owner picked the name from the brief
(docs/blackline/BRIEF.md) and the main session asked for a long bolt-action rifle with a big scope, a bipod folded
under the barrel, and a Bolt that pivots on its hinge so it can lift and slide.

4.52 studs overall (DMR-14: 3.80), Grip at the origin: muzzle brake front y -3.30, butt pad rear y +1.22, receiver
z 0.12..0.70, bore axis z 0.46, bolt axis z 0.585, scope z 0.94..1.33 with its axis at z 1.12, grip foot z -0.46.
House look: black receiver, scope and grip, a tan forend and stock, steel barrel and bolt with an orange bolt knob
and trigger, glowing '///' on the forend, BLACKLINE stencil, 'SR-7' panel, B charm.
The Bolt is a cylinder lying in an open channel along the top of the receiver, with a handle out to the right
(-X). Its pivot is on its own axis at the handle's station: the handle lifts 60 degrees about that axis in a slot cut
through the receiver's right-hand top corner, then the whole bolt slides back in the channel. It sits above z 0.45
(the top of the 0.9 proxy hand at the Grip), and the lifted knob stays under the scope.
The scope is an open tube, like the DMR-14's. The bipod is folded forward under the barrel and is part of the Body.
"""

import math

ID = "sr7_longshot"
DISPLAY = "SR-7 Longshot"
KIND = "sniper"
CODE = "SR7"
REFERENCE = None

COLORS = {
    "frame":  dict(rgb=(30, 31, 34), rough=0.62, metal=0.10),     # black receiver, scope, grip, muzzle brake
    "tan":    dict(rgb=(196, 166, 118), rough=0.58, metal=0.05),  # forend, stock
    "panel":  dict(rgb=(48, 50, 54), rough=0.50, metal=0.25),     # name panels, mag, butt pad, bipod feet
    "steel":  dict(rgb=(72, 74, 78), rough=0.35, metal=0.90),     # barrel, bolt, bipod legs, charm chain
    "orange": dict(rgb=(236, 108, 22), rough=0.45, metal=0.15),   # bolt knob, trigger
    "dark":   dict(rgb=(12, 12, 14), rough=0.60, metal=0.0),      # bore, ports, channel, well, scope interior
}
GLOW = (255, 122, 26)
ORANGE = (255, 122, 26)
SKINS = [
    dict(tier="standard", glow=GLOW, palette=None),
    dict(tier="rare", glow=(90, 200, 255), palette={"tan": dict(rgb=(224, 228, 232)),          # arctic white
                                                    "orange": dict(rgb=(90, 200, 255))}),
]
WIDTH = 1.15
SIGHT_KIND = "scope"
ADS_VIEW = dict(distance=1.2, fov=30.0)   # the DMR-14's adsDistance / adsFov; Registry.luau has no SR-7 entry yet
FOREARM_R = (20.0, 45.0)
FOREARM_L = (35.0, 25.0)
MAG_SWING = -1.0
BOLT_LIFT = 60.0                          # degrees the bolt handle turns up about the bolt's axis before it slides
PALETTE_SECONDARY = "tan"
NOTES = (
    "Body, Mag, Bolt and Trigger share one material (M_SR7_Body) and one 1024 atlas; Glow has its own. Bolt action: "
    "the Bolt's pivot is on its own axis at the handle's station. To cycle it, turn it +60 degrees about Blender +Y "
    "through the pivot (the handle on the right, -X, side comes up; in Roblox axes that is +60 degrees about +Z), "
    "then slide it back along Blender +Y (Roblox +Z) by up to 0.26; reverse to close. The build checks it clears the "
    "Body through the whole lift and travel. Support is the palm's contact point on the underside of the forend, on "
    "the centre line and 0.02 inside the surface. Sight is on the scope tube's centre line, inside the eyepiece; the "
    "tube is open end to end, so nothing crosses the ADS line. Glow includes a strip on the tube floor, 0.073 under "
    "the line. The Mag is a short box ahead of the trigger guard and rocks forward when it drops (negative rotation "
    "about X). The bipod is folded under the barrel and is part of the Body (it does not deploy). All X dimensions "
    "carry a 1.15 width factor."
)


def build(g):
    # ---- Body ---------------------------------------------------------------------------------------------------------
    g.box("Body", "frame", (-0.17, 0.17), (-0.80, 0.30), (0.12, 0.70), bevel=0.02, name="Receiver")
    plate = [(-0.70, 0.20), (-0.05, 0.20), (-0.05, 0.44), (-0.62, 0.44)]
    g.prism("Body", "panel", plate, "x", 0.16, 0.178, bevel=0.008, name="Plate_L")
    g.prism("Body", "panel", plate, "x", -0.178, -0.16, bevel=0.008, name="Plate_R")
    g.prism("Body", "tan", [(-1.90, 0.26), (-1.82, 0.16), (-0.78, 0.16), (-0.78, 0.60), (-1.90, 0.56)], "x",
            -0.16, 0.16, bevel=0.025, name="Forend")
    # barrel and muzzle brake
    g.cyl("Body", "steel", (0.0, -2.47, 0.46), "y", 0.065, 1.22, seg=12, bevel=0.0, name="Barrel")
    g.box("Body", "frame", (-0.10, 0.10), (-3.30, -3.06), (0.36, 0.56), bevel=0.02, name="MuzzleBrake")
    g.box("Body", "dark", (-0.04, 0.04), (-3.32, -3.00), (0.42, 0.50), cut=True, name="Bore")
    for i, y in enumerate((-3.25, -3.16)):
        g.box("Body", "dark", (-0.20, 0.20), (y, y + 0.04), (0.42, 0.50), cut=True, name=f"BrakePort_{i}")
    # stock with a cheek riser and butt pad
    g.prism("Body", "tan", [(0.30, 0.14), (0.60, 0.06), (1.16, -0.08), (1.16, 0.60), (0.30, 0.60)], "x",
            -0.14, 0.14, bevel=0.025, name="Stock")
    g.box("Body", "frame", (-0.11, 0.11), (0.70, 1.06), (0.59, 0.68), bevel=0.015, name="CheekRiser")
    g.box("Body", "panel", (-0.155, 0.155), (1.14, 1.22), (-0.10, 0.62), bevel=0.03, name="ButtPad")
    # grip and trigger guard
    g.prism("Body", "frame", [(-0.20, 0.14), (0.08, 0.14), (0.24, -0.42), (0.21, -0.46), (-0.02, -0.46),
                              (-0.05, -0.42)], "x", -0.125, 0.125, bevel=0.03, name="Grip")
    g.box("Body", "frame", (-0.045, 0.045), (-0.52, -0.14), (-0.03, 0.01), bevel=0.01, name="GuardBar")
    g.box("Body", "frame", (-0.045, 0.045), (-0.52, -0.48), (-0.03, 0.14), bevel=0.01, name="GuardPost")
    # big scope on two rings: boxed tube, flared objective, eyepiece, turret; cut through from end to end
    g.box("Body", "frame", (-0.07, 0.07), (-0.70, -0.60), (0.69, 0.99), bevel=0.01, name="RingFront")
    g.box("Body", "frame", (-0.14, 0.14), (-0.30, -0.20), (0.69, 0.99), bevel=0.01, name="RingRear")
    g.box("Body", "frame", (-0.15, 0.15), (-0.95, 0.40), (0.97, 1.27), bevel=0.03, name="ScopeBody")
    g.box("Body", "frame", (-0.18, 0.18), (-1.15, -0.93), (0.94, 1.30), bevel=0.03, name="ScopeObjective")
    g.box("Body", "frame", (-0.14, 0.14), (0.38, 0.52), (0.99, 1.25), bevel=0.02, name="ScopeEyepiece")
    g.box("Body", "frame", (-0.05, 0.05), (-0.52, -0.38), (1.26, 1.33), bevel=0.012, name="ScopeTurret")
    g.box("Body", "dark", (-0.105, 0.105), (-1.20, 0.56), (1.035, 1.205), cut=True, name="ScopeBore")
    # bipod folded forward under the barrel
    g.box("Body", "frame", (-0.09, 0.09), (-2.02, -1.89), (0.30, 0.42), bevel=0.012, name="BipodHinge")
    g.box("Body", "steel", (0.03, 0.075), (-2.72, -1.98), (0.30, 0.36), bevel=0.008, name="BipodLeg_L")
    g.box("Body", "steel", (-0.075, -0.03), (-2.72, -1.98), (0.30, 0.36), bevel=0.008, name="BipodLeg_R")
    g.box("Body", "panel", (0.02, 0.085), (-2.80, -2.70), (0.285, 0.375), bevel=0.01, name="BipodFoot_L")
    g.box("Body", "panel", (-0.085, -0.02), (-2.80, -2.70), (0.285, 0.375), bevel=0.01, name="BipodFoot_R")
    # cuts: mag well, the bolt's channel along the top, the handle's slot through the right-hand top corner
    g.box("Body", "dark", (-0.10, 0.10), (-0.785, -0.555), (0.0, 0.17), cut=True, name="MagWell")
    g.box("Body", "dark", (-0.095, 0.095), (-0.40, 0.64), (0.50, 0.72), cut=True, name="BoltChannel")
    g.box("Body", "dark", (-0.30, 0.0), (0.07, 0.64), (0.53, 0.72), cut=True, name="HandleSlot")
    # charm under the bipod hinge, ahead of the support hand
    g.box("Body", "steel", (-0.016, 0.016), (-1.98, -1.94), (0.06, 0.31), bevel=0.006, name="CharmChain")
    g.cyl("Body", "frame", (0.0, -1.96, -0.02), "x", 0.085, 0.05, seg=8, bevel=0.008, name="CharmToken")
    g.zone("charm", (-0.03, -2.05, -0.11), (0.03, -1.87, 0.30))

    # ---- moving parts -------------------------------------------------------------------------------------------------
    g.box("Mag", "panel", (-0.085, 0.085), (-0.775, -0.565), (-0.20, 0.16), bevel=0.015, name="MagBody")
    g.box("Mag", "frame", (-0.10, 0.10), (-0.79, -0.55), (-0.26, -0.19), bevel=0.02, name="MagBase")
    g.pivot("Mag", (0.0, -0.67, 0.16))
    # bolt: body on its axis (z 0.585), handle arm and knob out to the right; pivot on the axis at the handle
    g.cyl("Bolt", "steel", (0.0, -0.05, 0.585), "y", 0.07, 0.60, seg=12, bevel=0.0, name="BoltBody")
    g.box("Bolt", "steel", (-0.27, -0.04), (0.12, 0.18), (0.555, 0.615), bevel=0.008, name="BoltArm")
    g.box("Bolt", "orange", (-0.33, -0.26), (0.09, 0.21), (0.525, 0.645), bevel=0.02, name="BoltKnob")
    g.pivot("Bolt", (0.0, 0.15, 0.585))
    g.prism("Trigger", "orange", [(-0.34, 0.10), (-0.29, 0.10), (-0.31, 0.02), (-0.35, 0.01)], "x", -0.03, 0.03,
            bevel=0.008, name="TriggerBlade")
    g.pivot("Trigger", (0.0, -0.315, 0.10))

    # ---- glow -----------------------------------------------------------------------------------------------------------
    for i in range(3):
        y0 = -1.20 + i * 0.10
        g.glow_side((y0, y0 + 0.065), (0.30, 0.44), 0.16, lean=0.45)       # '///' on the forend
    g.glow_side((0.70, 0.98), (0.48, 0.51), 0.14)                          # stock line
    g.glow_top((-0.07, 0.07), (-0.70, 0.25), 1.035, housing=False)         # scope tube floor

    # ---- sockets --------------------------------------------------------------------------------------------------------
    g.socket("Grip", (0.0, 0.0, 0.0))
    g.socket("Support", (0.0, -1.30, 0.18))       # palm contact: underside of the forend (z 0.16), 0.02 inside
    g.socket("Muzzle", (0.0, -3.30, 0.46))
    g.socket("Sight", (0.0, 0.42, 1.12))          # on the scope tube's centre line, inside the eyepiece
    g.socket("MagWell", (0.0, -0.67, 0.16))
    g.socket("Eject", (-0.17, -0.05, 0.60))
    g.socket("Charm", (0.0, -1.96, 0.30))
    g.socket("Back", (0.0, -0.90, 0.50))


def paint(P):
    P.glow_housings()
    ink = (26, 26, 28)
    for dk, sx in P.sides():
        # forend: BLACKLINE stencil ahead of the glow bars, orange line under them
        P.text("Body", dk, "BLACKLINE", (sx * -1.55, 0.37), 0.08, ink, shear=0.10, bold=0.03, only=("tan",))
        P.line("Body", dk, (sx * -1.84, 0.22), (sx * -0.84, 0.22), 0.018, rgb=ORANGE, only=("tan",))
        # receiver panel: model name; accent line on the receiver
        P.text("Body", dk, "SR-7", (sx * -0.37, 0.32), 0.10, (232, 232, 226), shear=0.10, bold=0.03,
               only=("panel",))
        P.line("Body", dk, (sx * 0.04, 0.20), (sx * 0.22, 0.20), 0.02, rgb=ORANGE, only=("frame",))
        # stock: orange edge line, dark seam
        P.line("Body", dk, (sx * 0.64, 0.10), (sx * 1.08, -0.01), 0.022, rgb=ORANGE, only=("tan",))
        P.line("Body", dk, (sx * 0.44, 0.14), (sx * 0.44, 0.56), 0.014, rgb=(120, 100, 70), height=-0.008,
               only=("tan",))
        # scope: orange ring line behind the objective, range marks
        P.line("Body", dk, (sx * -0.90, 0.99), (sx * -0.90, 1.25), 0.016, rgb=ORANGE, only=("frame",))
        for i in range(4):
            y = -0.10 + i * 0.07
            P.line("Body", dk, (sx * y, 1.08), (sx * y, 1.16), 0.012, rgb=(120, 122, 126), only=("frame",))
        # grip grooves
        for i in range(4):
            z = -0.04 - i * 0.085
            y = -0.17 + (0.14 - z) * 0.28
            P.line("Body", dk, (sx * y, z), (sx * (y + 0.22), z), 0.014, rgb=(16, 17, 19), height=-0.01,
                   only=("frame",))
        # charm token: orange rim, dark face, B
        for r, col in ((0.075, ORANGE), (0.060, (26, 27, 30))):
            pts = [(sx * -1.96 + r * math.cos(i * math.pi / 4 + math.pi / 8),
                    -0.02 + r * math.sin(i * math.pi / 4 + math.pi / 8)) for i in range(8)]
            P.poly("Body", dk, pts, rgb=col)
        P.text("Body", dk, "B", (sx * -1.96, -0.02), 0.075, (236, 236, 232), shear=0.22, bold=0.03)
