"""Blacksite map assembly: every placement of a kit module (module, position, Z rotation, zone).

Site plan (studs, +X east, +Y north/back, gate on the south fence):
    fence            X -160..160, Y -144..144, gate X 24..48 on the south edge, gravel apron outside
    W1 warehouse     5 bays along Y at X -146..-98, Y -100..-20  (docks face east; furnished interior)
    W2 warehouse     5 bays along Y at X -138..-90, Y -4..76     (docks face east; racks visible inside)
    W3 warehouse     5 bays along X at X -70..10,  Y 86..134     (docks face south)
    admin HQ         X 22..58, Y -14..10, two storeys (upper floor X 22..46, terrace X 46..58)
    road loop        centreline X -24..96, Y -68..52 (24 wide), spur to the gate along X = 36
    container yard   X 108..156 (stacks, open container, site cabin)
Warehouse local frame: long axis = local X (length n*16), span 48 along local Y, local -Y wall = "south" (the
dock side). Modules with "origin" eave/top/center are placed at that reference (see bs_kit docstring).
"""

import math
import random

from bs_kit import AD_PLINTH, AD_STOREY, BAY, SLOPE, WH_EAVE, WH_FLOOR, WH_RISE, WH_SPAN

PLACEMENTS = []      # (module, (x, y, z), rot_deg, zone)

# Bottom of the roof purlins (they sit at |y| = 3, 9, 15, 21 under each roof half) - hang points for lights/ducts
PURLIN_Y = 9.0
PURLIN_Z = WH_EAVE + WH_RISE - 9.0 * SLOPE - 0.9      # 24.85
DUCT_Z = WH_EAVE + WH_RISE - 15.0 * SLOPE - 0.9       # 23.35 (purlin at |y| = 15)


def put(module, x, y, z=0.0, rot=0.0, zone="Site"):
    PLACEMENTS.append((module, (round(x, 4), round(y, 4), round(z, 4)), float(rot) % 360.0, zone))


class Frame:
    """Local -> world transform for a building."""

    def __init__(self, cx, cy, rot, zone):
        self.cx, self.cy, self.rot, self.zone = cx, cy, rot, zone
        self.c, self.s = math.cos(math.radians(rot)), math.sin(math.radians(rot))

    def put(self, module, x, y, z=0.0, r=0.0):
        put(module, self.cx + x * self.c - y * self.s, self.cy + x * self.s + y * self.c, z, r + self.rot, self.zone)


# ----------------------------------------------------------------------------------------------------------------------
# Warehouse
# ----------------------------------------------------------------------------------------------------------------------
BAY_MODULE = {"S": "WH_BaySolid", "W": "WH_BayWindow", "K": "WH_BayDock", "O": "WH_BayDockOpen",
              "V": "WH_BayDrive", "D": "WH_BayDoor"}


def warehouse(zone, cx, cy, rot, south, north, west, east, letter, lights=True):
    f = Frame(cx, cy, rot, zone)
    n = len(south)
    L = n * BAY
    hs = WH_SPAN / 2
    xs = [-L / 2 + BAY / 2 + i * BAY for i in range(n)]
    for i, x in enumerate(xs):
        f.put(BAY_MODULE[south[i]], x, -hs, 0, 0)
        f.put(BAY_MODULE[north[i]], x, hs, 0, 180)
        f.put("WH_Floor", x, 0, 0)
        f.put("WH_RoofEndL" if i == 0 else ("WH_RoofEndR" if i == n - 1 else "WH_Roof"), x, 0, WH_EAVE, 0)
        f.put("WH_RoofEndR" if i == 0 else ("WH_RoofEndL" if i == n - 1 else "WH_Roof"), x, 0, WH_EAVE, 180)
        f.put("WH_Ridge", x, 0, WH_EAVE, 0)
        if lights:
            for y in (-PURLIN_Y, PURLIN_Y):       # hung from the purlins at |y| = 9
                f.put("HighBayLight", x, y, PURLIN_Z)
    for j in range(1, n):
        x = -L / 2 + j * BAY
        f.put("WH_Truss", x, 0, WH_EAVE)
        for y in (-8.0, 8.0):
            f.put("WH_Column", x, y, WH_FLOOR)
    ys = [-hs + BAY / 2 + i * BAY for i in range(3)]
    for i, y in enumerate(ys):
        f.put(BAY_MODULE[west[i]], -L / 2, -y, 0, -90)
        f.put(BAY_MODULE[east[i]], L / 2, y, 0, 90)
    f.put("WH_GableTop", -L / 2, 0, WH_EAVE, -90)
    f.put("WH_GableTop", L / 2, 0, WH_EAVE, 90)
    for x in (-L / 2, L / 2):
        for y in (-hs, hs):
            f.put("WH_Corner", x, y, 0)
    # letters on both gables, on the olive cladding band (17..21.4, face 0.2 proud of the wall line)
    f.put(f"Sign_{letter}", -L / 2 - 0.22, 0, 17.4, -90)
    f.put(f"Sign_{letter}", L / 2 + 0.22, 0, 17.4, 90)
    # docks: platform in front of dock bays (and solid bays sandwiched between docks); steps at run ends
    dockish = [c in "KO" for c in south]
    run = []
    for i in range(n):
        filled = dockish[i] or (0 < i < n - 1 and dockish[i - 1] and dockish[i + 1])
        if filled:
            run.append(i)
        if run and (not filled or i == n - 1):
            for k in run:
                f.put("WH_Dock", xs[k], -hs, 0)
            x0 = xs[run[0]] - BAY / 2
            x1 = xs[run[-1]] + BAY / 2
            f.put("WH_DockSteps", x0, -hs - 4.0, 0, -90)
            f.put("WH_DockSteps", x1, -hs - 4.0, 0, 90)
            run = []
    # dock signs + lamps over the dock doors, lamps by other doors
    dock_no = 1
    for i, c in enumerate(south):
        if c in "KO":
            f.put(f"Sign_Dock0{min(dock_no, 3)}", xs[i], -hs - 0.22, 18.6)
            dock_no += 1
        if c in "KOV":
            f.put("WallLamp", xs[i] - 6.4, -hs - 0.22, 18.0)
    return f, xs


def furnish_w1(f):
    """Warehouse interior (the reference's 'detailed interior'). Local frame: x along the hall (-40..40), y across
    (-23..23, dock wall at -23), floor at 4. Columns at x = -24, -8, 8, 24 and y = +/-8; the drive ramp occupies
    x -39..-26.5, |y| < 6 (west gable). The central aisle |y| < 6 is kept walkable; machines sit in the bays
    between the column rows and the walls, racks line the north wall, the loading side is mid-shift clutter."""
    z = WH_FLOOR
    for x in (-33.0, -24.0, -15.0):
        f.put("PalletRackFull", x, 20.6, z)
    for x in (15.0, 24.0):
        f.put("PalletRackSparse", x, 20.6, z)
    f.put("PalletRackFull", 33.0, 20.6, z)
    f.put("Workbench", -4.0, 21.0, z)
    f.put("ShelfUnit", -38.95, 14.0, z, 90)
    f.put("ShelfUnit", -38.95, -14.5, z, 90)
    f.put("ShelfUnit", 38.95, -14.0, z, -90)
    # machines (north band between the column row and the racks, south band clear of the open dock doors)
    f.put("MachineTool", -18.0, 13.6, z, 180)
    f.put("Generator", 2.0, 13.2, z, 0)
    f.put("Compressor", 17.5, 13.0, z, 0)
    f.put("Generator", 0.0, -15.5, z, 0)
    f.put("MachineTool", 30.0, -1.5, z, 90)
    # loading side: forklift caught mid-load at the open dock door, pallets waiting
    f.put("Forklift", -15.0, -15.5, z, -90)
    f.put("PalletBoxes", -31.0, -17.5, z, 10)
    f.put("PalletBoxes", -26.0, -18.0, z, -5)
    f.put("Pallet", -35.0, -10.5, z, 3)
    f.put("CrateLarge", 6.5, -20.0, z, 12)
    f.put("CrateMedium", 9.6, -15.0, z, -20)
    f.put("CrateMedium", 9.5, -15.0, z + 3.0, 15)
    f.put("CrateLong", 30.0, -17.0, z, 90)
    f.put("DrumPallet", 34.5, -10.0, z, 0)
    f.put("DrumRust", 31.0, -11.5, z)
    f.put("DrumBlue", 36.6, -5.5, z)
    # aisle storytelling: dropped load, cones around a cracked slab
    f.put("CrateMilitary", 20.0, 4.0, z, 30)
    f.put("DebrisPipes", 10.0, 3.0, z, 70)
    f.put("DebrisConcrete", -30.0, 11.0, z, 0)
    f.put("TrafficCone", -6.0, -11.0, z)
    f.put("TrafficCone", -3.0, -10.0, z)
    # clutter against column bases and walls (reference: crowded, not a showroom)
    f.put("DrumRust", -22.3, -9.9, z)
    f.put("CrateMedium", 10.2, 10.2, z, 25)
    f.put("PipeStack", -6.0, -20.5, z, 0)
    f.put("CableSpool", 14.0, -9.0, z, 70)
    f.put("PalletBoxes", 26.5, -12.0, z, -10)
    f.put("DebrisPipes", -12.0, 6.5, z, 20)
    f.put("CinderBlocks", -30.0, 16.0, z, 0)
    f.put("Pallet", 37.0, 9.0, z, 30)
    f.put("Pallet", 37.2, 9.1, z + 0.6, 50)
    # services: duct under the purlin at y = 15 (north half), wall pipes above the racks
    for x in (-32.0, -16.0, 0.0, 16.0, 32.0):
        f.put("DuctRun", x, 15.0, DUCT_Z)
    for x in (-24.0, 8.0):
        f.put("PipeRun", x, 23.0, 15.5, 0)


def furnish_w2(f):
    z = WH_FLOOR
    for x in (-30.0, -21.0, -12.0, 12.0, 21.0, 30.0):
        f.put("PalletRackFull" if x < 0 else "PalletRackSparse", x, 20.6, z)
    for x in (-30.0, -21.0, 21.0):
        f.put("PalletRackSparse", x, -3.0, z, 180)
    f.put("PalletBoxes", 3.0, -14.0, z, 20)
    f.put("Forklift", 8.0, -4.0, z, -60)
    f.put("CrateLarge", -4.0, -16.0, z)


# ----------------------------------------------------------------------------------------------------------------------
# Admin HQ
# ----------------------------------------------------------------------------------------------------------------------
def admin():
    """Admin HQ (reference panel 5): four 12-stud bays on a 2.4 plinth; the upper storey covers the west three bays
    and the east bay is a one-storey wing whose roof is a railed terrace reached by the north steel stair.
    Interiors are dark (abandoned): no interior lights, only exterior wall packs and the canopy lamps."""
    zone = "Admin"
    z0 = AD_PLINTH
    z1 = AD_PLINTH + AD_STOREY
    z2 = AD_PLINTH + 2 * AD_STOREY
    xs = (20.0, 32.0, 44.0, 56.0)          # footprint X 14..62, Y -14..10
    ys = (-8.0, 4.0)
    up = xs[:3]                             # upper storey X 14..50
    for x in xs:
        for y in ys:
            put("AD_GroundSlab", x, y, 0, 0, zone)
            put("AD_FloorSlab" if x in up else "AD_RoofSlab", x, y, z1, 0, zone)
            if x in up:
                put("AD_RoofSlab", x, y, z2, 0, zone)
    # ground storey
    for x, m in zip(xs, ("AD_BayWindow", "AD_BayEntrance", "AD_BayWindow", "AD_BayShutter")):
        put(m, x, -14, z0, 0, zone)
    for x, m in zip(xs, ("AD_BaySolid", "AD_BayWindowBoarded", "AD_BayWindow", "AD_BaySolid")):
        put(m, x, 10, z0, 180, zone)
    for y, m in zip(ys, ("AD_BayWindow", "AD_BaySolid")):
        put(m, 14, y, z0, -90, zone)
    for y, m in zip(ys, ("AD_BayWindowBoarded", "AD_BaySolid")):
        put(m, 62, y, z0, 90, zone)
    for x, y in ((14, -14), (62, -14), (62, 10), (14, 10)):
        put("AD_Corner", x, y, z0, 0, zone)
    for y in ys:
        put("AD_InteriorWall", 38, y, z0, 90, zone)
        put("AD_InteriorWall", 50, y, z0, 90, zone)
    # upper storey
    for x, m in zip(up, ("AD_BayWindowBroken", "AD_BayWindow", "AD_BayWindow")):
        put(m, x, -14, z1, 0, zone)
    for x, m in zip(up, ("AD_BayWindow", "AD_BaySolid", "AD_BayWindowBroken")):
        put(m, x, 10, z1, 180, zone)
    for y, m in zip(ys, ("AD_BayWindow", "AD_BayWindow")):
        put(m, 14, y, z1, -90, zone)
    for y, m in zip(ys, ("AD_BayWindow", "AD_BayDoor")):
        put(m, 50, y, z1, 90, zone)
    for x, y in ((14, -14), (50, -14), (50, 10), (14, 10)):
        put("AD_Corner", x, y, z1, 0, zone)
    # parapet on the upper roof
    for x in up:
        put("AD_Parapet", x, -14, z2, 0, zone)
        put("AD_Parapet", x, 10, z2, 180, zone)
    for y in ys:
        put("AD_Parapet", 14, y, z2, -90, zone)
        put("AD_Parapet", 50, y, z2, 90, zone)
    for x, y in ((14, -14), (50, -14), (50, 10), (14, 10)):
        put("AD_ParapetCorner", x, y, z2, 0, zone)
    # terrace on the east wing: railing south + east, open to the stair landing on the north
    put("AD_Railing", 56, -13.6, z1, 0, zone)
    for y in ys:
        put("AD_Railing", 61.6, y, z1, 90, zone)
    put("AD_EntryStairs", 32, -14, 0, 0, zone)
    # external steel stair on the north side: flight 1 (x 30..40), landing, flight 2 (x 44.4..54.4), landing tower
    put("SteelStair", 40.0, 14.0, 0, -90, zone)
    put("SteelLanding", 42.2, 14.0, 0, 0, zone)
    put("SteelStair", 54.4, 14.0, 6.6, -90, zone)
    put("SteelLanding", 56.6, 13.0, 0, 0, zone)
    put("SteelLanding", 56.6, 13.0, 6.6, 0, zone)
    # rooftop plant (upper roof) and terrace clutter
    put("HVACUnit", 24.0, 0.0, z2, 90, zone)
    put("ACCondenser", 38.0, -9.0, z2, 0, zone)
    put("ACCondenser", 38.0, -4.5, z2, 0, zone)
    put("ACCondenser", 44.0, 5.5, z2, 180, zone)
    put("AntennaMast", 17.5, 6.5, z2, 0, zone)
    put("RoofLamp", 47.5, -12.0, z2, 0, zone)
    put("RoofLamp", 16.5, -12.0, z2, 0, zone)
    put("CrateMilitary", 59.0, 4.0, z1, 70, zone)
    put("CrateMedium", 54.5, 6.5, z1, 15, zone)
    put("ACCondenser", 58.0, -9.0, z1, 0, zone)
    put("DrumRust", 53.5, -10.5, z1, 0, zone)
    # interior (dark): ground-floor offices and a store room behind the shutter. Interior faces: west x = 14.95,
    # east x = 61.05, north y = 9.05; upper east wall x = 49.05.
    put("OfficeDesk", 19.0, -8.5, z0, 0, zone)
    put("OfficeChair", 19.5, -11.0, z0, 160, zone)
    put("OfficeDesk", 19.5, 2.0, z0, 180, zone)
    put("FilingCabinet", 15.0, 7.6, z0, 90, zone)
    put("FilingCabinet", 15.0, 5.6, z0, 90, zone)
    put("OfficeDesk", 44.0, 3.5, z0, 90, zone)
    put("OfficeChair", 47.0, 1.5, z0, -60, zone)
    put("FilingCabinet", 61.0, 4.5, z0, -90, zone)
    put("ShelfUnit", 56.0, 9.0, z0, 0, zone)
    put("CrateMedium", 55.0, -8.5, z0, 25, zone)
    put("PalletBoxes", 58.0, -2.0, z0, 5, zone)
    put("OfficeDesk", 22.0, -6.0, z1, 0, zone)
    put("OfficeChair", 23.0, -8.7, z1, 200, zone)
    put("FilingCabinet", 49.0, 7.0, z1, -90, zone)
    put("OfficeDesk", 40.0, 4.0, z1, 180, zone)
    # around the building
    put("ACCondenser", 60.5, 12.0, 0, 180, zone)
    put("ACCondenser", 28.0, 11.6, 0, 180, zone)
    put("ElecCabinet", 13.95, 1.5, 0, -90, zone)        # solid west bay, clear of the window bay
    put("WallLamp", 14.0, 7.0, 9.5, -90, zone)
    put("WallLamp", 56.0, -14.0, 11.5, 0, zone)
    put("WallLamp", 44.0, 10.0, 9.5, 180, zone)
    put("Sign_NoSmoking", 50.0, -14.65, 5.5, 0, zone)
    put("Sign_Danger", 13.4, -2.0, 6.0, -90, zone)


def admin_compound():
    """Chain-link compound around the HQ (X 0..80, Y -38..32) with a 30-stud gated opening at the front."""
    zone = "Fence"
    x0, x1, y0, y1 = 0.0, 80.0, -38.0, 32.0
    x = x0 + 5
    while x < x1:
        if not (20 < x < 50):
            put("FencePanel", x, y0, 0, 0, zone)
        put("FencePanel", x, y1, 0, 180, zone)
        x += 10
    y = y0 + 5
    while y < y1:
        put("FencePanel", x0, y, 0, -90, zone)
        put("FencePanel", x1, y, 0, 90, zone)
        y += 10
    for px, py in ((x0, y0), (x1, y0), (x1, y1), (x0, y1), (20.0, y0)):
        put("FencePost", px, py, 0, 0, zone)
    put("JerseyBarrier", 17.0, -41.0, 0, 0, "Props")
    put("JerseyBarrier", 53.0, -41.0, 0, 0, "Props")
    put("RoadBarrier", 47.0, -35.0, 0, 70, "Props")
    put("LightPole", 56.0, -32.0, 0, -127, "Props")     # forecourt light, head toward the entrance


def workshop():
    """Single-storey maintenance workshop (NE corner, X 100..148, Y 96..120) with a blue-grey corrugated roof -
    the reference top-down's blue-roofed shed. Built from the admin storey bays on a thin floor plate."""
    zone = "Workshop"
    z0 = 0.25
    zr = z0 + AD_STOREY
    xs = (106.0, 118.0, 130.0, 142.0)
    ys = (102.0, 114.0)
    for x in xs:
        for y in ys:
            put("WS_Floor", x, y, 0, 0, zone)
            put("WS_Roof", x, y, zr, 0, zone)
    for x, m in zip(xs, ("AD_BayShutter", "AD_BayShutter", "AD_BayWindowBroken", "AD_BaySolid")):
        put(m, x, 96, z0, 0, zone)
        put("WS_RoofEdge", x, 96, zr, 0, zone)
    for x, m in zip(xs, ("AD_BaySolid", "AD_BayWindow", "AD_BaySolid", "AD_BaySolid")):
        put(m, x, 120, z0, 180, zone)
        put("WS_RoofEdge", x, 120, zr, 180, zone)
    for y, m in zip(ys, ("AD_BayWindow", "AD_BaySolid")):
        put(m, 100, y, z0, -90, zone)
        put("WS_RoofEdge", 100, y, zr, -90, zone)
    for y, m in zip(ys, ("AD_BaySolid", "AD_BayDoor")):
        put(m, 148, y, z0, 90, zone)
        put("WS_RoofEdge", 148, y, zr, 90, zone)
    for x, y in ((100, 96), (148, 96), (148, 120), (100, 120)):
        put("AD_Corner", x, y, z0, 0, zone)
    put("ACCondenser", 112.0, 116.0, zr, 0, zone)
    put("ACCondenser", 136.0, 104.0, zr, 90, zone)
    put("Workbench", 118.0, 117.2, z0, 0, zone)
    put("MachineTool", 132.0, 112.0, z0, 180, zone)
    put("ShelfUnit", 106.0, 119.0, z0, 0, zone)
    put("Generator", 110.0, 106.0, z0, 90, zone)
    put("PalletBoxes", 124.0, 104.0, z0, 15, zone)
    put("CableSpool", 103.0, 90.0, 0, 30, "Props")
    put("CableSpool", 106.5, 88.5, 0, -10, "Props")
    put("PipeStack", 130.0, 90.0, 0, 0, "Props")
    put("WallLamp", 112.0, 96.0, 10.0, 0, zone)
    put("WallLamp", 136.0, 96.0, 10.0, 0, zone)
    put("Sign_Authorized", 130.0, 95.35, 7.0, 0, zone)


# ----------------------------------------------------------------------------------------------------------------------
# Site
# ----------------------------------------------------------------------------------------------------------------------
SITE = (-160.0, 160.0, -144.0, 144.0)
GATE = (24.0, 48.0)
LOOP = (-24.0, 96.0, -68.0, 52.0)     # road centreline rectangle
R_CURVE = 28.0


def ground():
    """Yard slabs (each turned by a deterministic multiple of 90 deg so the stain pattern never lines up) and one
    32-stud ring of gravel outside the fence."""
    rnd = random.Random(1701)
    x0, x1, y0, y1 = SITE
    for ix in range(int((x1 - x0) / 32)):
        for iy in range(int((y1 - y0) / 32)):
            put("GroundSlab", x0 + 16 + ix * 32, y0 + 16 + iy * 32, 0, rnd.choice((0, 90, 180, 270)), "Ground")
    gx0, gx1, gy0, gy1 = x0 - 32, x1 + 32, y0 - 32, y1 + 32
    for ix in range(int((gx1 - gx0) / 32)):
        for iy in range(int((gy1 - gy0) / 32)):
            cx, cy = gx0 + 16 + ix * 32, gy0 + 16 + iy * 32
            if x0 < cx < x1 and y0 < cy < y1:
                continue
            put("GroundGravel", cx, cy, 0, rnd.choice((0, 90, 180, 270)), "Ground")


def roads():
    lx0, lx1, ly0, ly1 = LOOP
    r = R_CURVE
    zone = "Ground"
    # straights along X (south and north legs)
    for y in (ly0, ly1):
        x = lx0 + r + 8
        while x < lx1 - r:
            m = "RoadStraight"
            if y == ly0 and GATE[0] - 8 < x < GATE[1] + 8:
                m = "RoadJunction"
            put(m, x, y, 0, 0, zone)
            x += 16
    # straights along Y (west and east legs)
    for xx in (lx0, lx1):
        y = ly0 + r + 8
        while y < ly1 - r:
            put("RoadStraight", xx, y, 0, 90, zone)
            y += 16
    # corners (curve module spans 0..90 deg around its centre)
    put("RoadCurve", lx1 - r, ly1 - r, 0, 0, zone)      # NE
    put("RoadCurve", lx0 + r, ly1 - r, 0, 90, zone)     # NW
    put("RoadCurve", lx0 + r, ly0 + r, 0, 180, zone)    # SW
    put("RoadCurve", lx1 - r, ly0 + r, 0, 270, zone)    # SE
    # spur to the gate
    gx = (GATE[0] + GATE[1]) / 2
    y = SITE[2] + 8
    while y < ly0 - 12:
        put("RoadStraight", gx, y, 0, 90, zone)
        y += 16


def fence():
    x0, x1, y0, y1 = SITE
    zone = "Fence"
    damaged = {(-95.0, y0), (125.0, y1), (x0, 41.0)}
    x = x0 + 5
    while x < x1:
        if not (GATE[0] - 2 < x < GATE[1] + 2):
            put("FencePanelDamaged" if (x, y0) in damaged else "FencePanel", x, y0, 0, 0, zone)
        put("FencePanelDamaged" if (x, y1) in damaged else "FencePanel", x, y1, 0, 180, zone)
        x += 10
    y = y0 + 5
    while y < y1:
        put("FencePanelDamaged" if (x0, y) in damaged else "FencePanel", x0, y, 0, -90, zone)
        put("FencePanel", x1, y, 0, 90, zone)
        y += 10
    # corner posts + the post closing the west side of the gate opening (x = 20; the east side at x = 50 is the
    # next panel's own post)
    for px, py in ((x0, y0), (x1, y0), (x1, y1), (x0, y1), (GATE[0] - 4.0, y0)):
        put("FencePost", px, py, 0, 0, zone)
    put("FenceGate", GATE[1] + 11.0, y0 + 1.2, 0, 0, zone)      # slid open to the east


def site_dressing():
    """Yard props. Containers stand singly or in pairs across the site as cover (reference top-down), clutter is
    clustered against walls, docks and fences, and ground decals break up the slab grid."""
    zone = "Props"
    # gate: booth west of the spur road, boom across the inbound lane
    put("GuardBooth", 12.0, -128.0, 0, 0, zone)
    put("BoomGate", 21.5, -131.0, 0, 0, zone)
    put("SignPost", 54.0, -122.0, 0, 0, zone)
    put("JerseyBarrier", 2.0, -136.0, 0, 0, zone)
    put("JerseyBarrier", 55.0, -137.0, 0, 90, zone)
    # street lights; the lamp head is on the pole's local -Y (0 = head south, 180 = north, 90 = east, -90 = west)
    for (x, y, r) in ((-6.0, -84.0, 180), (62.0, -84.0, 180), (112.0, -20.0, -90), (112.0, 30.0, -90),
                      (20.0, 68.0, 0), (-40.0, 10.0, 90), (-40.0, -40.0, 90), (52.0, -112.0, -90),
                      (-70.0, -126.0, 0), (150.0, -100.0, 90), (-90.0, 72.0, 90), (60.0, 100.0, 0)):
        put("LightPole", x, y, 0, r, zone)
    # containers as cover: singles and pairs spread over the yards
    for m, x, y, z, r in (("Container20_Orange", -72.0, -94.0, 0.0, 15), ("Container40_Blue", -60.0, 50.0, 0.0, 80),
                          ("Container20_Grey", 2.0, -120.0, 0.0, 95),
                          ("Container20_Orange", 70.0, 18.0, 0.0, 90), ("Container20_Orange", 70.0, 18.0, 8.6, 90),
                          ("Container20_Blue", 73.0, -8.0, 0.0, 85),
                          ("Container40_Orange", 124.0, 60.0, 0.0, 90), ("Container40_Green", 124.0, 60.0, 8.6, 92),
                          ("Container40_Blue", 150.0, 72.0, 0.0, 90), ("Container20_Grey", 146.0, 30.0, 0.0, 0),
                          ("Container20_Orange", 138.0, 6.0, 0.0, 90), ("Container40_OpenGreen", 132.0, -12.0, 0.0, 180),
                          ("Container40_Green", 126.0, -50.0, 0.0, 85), ("Container20_Blue", 148.0, -62.0, 0.0, 0),
                          ("Container20_Grey", 148.0, -62.0, 8.6, 0)):
        put(m, x, y, z, r, zone)
    # dock apron between W1/W2 and the loop - abandoned mid-shift
    put("ScrapHeap", -26.0, -108.0, 0, 15, zone)
    put("Forklift", -76.0, -40.0, 0, -100, zone)
    put("PalletBoxes", -86.0, -70.0, 0, 5, zone)
    put("PalletBoxes", -86.0, -65.5, 0, -8, zone)
    put("Pallet", -80.5, -66.0, 0, 20, zone)
    put("Pallet", -80.3, -66.2, 0.6, 35, zone)
    put("CrateLarge", -86.6, 18.0, 4.0, 8, zone)          # waiting on the W2 dock
    put("CrateLarge", -86.4, 22.6, 4.0, -12, zone)
    put("CrateMedium", -86.5, 20.3, 8.0, 30, zone)
    put("CrateLong", -66.0, -2.0, 0, 70, zone)
    put("DrumPallet", -72.0, 52.0, 0, 0, zone)
    put("DrumRust", -73.0, 56.5, 0, 0, zone)
    put("DrumRed", -69.0, 56.0, 0, 0, zone)
    put("TrafficCone", -60.0, -86.0, 0, 0, zone)
    put("TrafficCone", -55.0, -88.0, 0, 0, zone)
    put("TrafficCone", -50.0, -86.5, 0, 0, zone)
    put("RoadBarrier", -46.0, -100.0, 0, 30, zone)
    put("DebrisConcrete", -40.0, -94.0, 0, 0, zone)
    put("JerseyBarrier", -44.0, 20.0, 0, 90, zone)
    put("JerseyBarrier", -44.6, 27.0, 0, 84, zone)
    put("Generator", -60.0, -30.0, 0, 90, zone)
    put("Transformer", -72.0, 74.0, 0, 0, zone)
    put("CinderBlocks", -66.0, -12.0, 0, 10, zone)
    put("CableSpool", -70.5, -15.0, 0, 60, zone)
    put("PipeStack", -52.0, -55.0, 0, 75, zone)
    # in front of the W3 docks
    put("PalletBoxes", -40.0, 72.0, 0, 8, zone)
    put("Pallet", -35.0, 72.5, 0, -12, zone)
    put("DrumRust", -45.0, 74.5, 0, 0, zone)
    put("CrateLong", 22.0, 76.0, 0, 15, zone)
    put("PalletBoxes", 30.0, 76.0, 0, 0, zone)
    # front yard by W1
    put("Dumpster", -122.0, -112.0, 0, 0, zone)
    put("Dumpster", -110.0, -113.0, 0, 8, zone)
    put("PortaPotty", -150.0, -130.0, 0, 45, zone)
    put("TireStack", -90.0, -128.0, 0, 0, zone)
    put("TireStack", -86.6, -126.0, 0, 0, zone)
    put("DebrisPipes", -100.0, -132.0, 0, 20, zone)
    put("DebrisConcrete", -99.0, -138.2, 0, 40, zone)      # by the torn fence panel
    put("RoadBarrier", -94.0, -134.0, 0, 0, zone)
    put("CinderBlocks", -80.0, -118.0, 0, 5, zone)
    put("CableSpool", -74.0, -116.5, 0, -25, zone)
    put("PipeStack", -58.0, -132.0, 0, 10, zone)
    # alleys
    put("Dumpster", -132.0, -12.0, 0, 90, zone)            # between W1 and W2
    put("TireStack", -106.0, -12.0, 0, 0, zone)
    put("Dumpster", -10.0, 139.0, 0, 180, zone)            # behind W3
    put("Dumpster", 20.0, 138.0, 0, 172, zone)
    put("TireStack", 30.0, 139.0, 0, 0, zone)
    put("DebrisPipes", -40.0, 139.0, 0, 5, zone)
    put("CinderBlocks", 2.0, 139.0, 0, 0, zone)
    put("ACCondenser", -55.0, 135.4, 0, 180, zone)
    put("ACCondenser", -50.0, 135.4, 0, 180, zone)
    put("DebrisPipes", 100.0, -140.0, 0, 0, zone)          # behind W4
    put("TireStack", 150.0, -128.0, 0, 0, zone)
    # around the admin compound
    put("JerseyBarrier", 8.0, -26.0, 0, 0, zone)
    put("JerseyBarrier", 66.0, -26.0, 0, 0, zone)
    put("JerseyBarrier", 72.0, -26.0, 0, 0, zone)
    put("Transformer", 5.0, -2.0, 0, 90, zone)
    put("CrateLarge", 62.5, 26.0, 0, 15, zone)
    # east yard
    put("PortableCabin", 78.0, 120.0, 0, 0, zone)
    put("PortaPotty", 95.0, 120.0, 0, 0, zone)
    put("CrateMilitary", 136.0, 40.0, 0, 20, zone)
    put("CrateMilitary", 136.4, 40.2, 2.0, 35, zone)
    put("PalletBoxes", 134.0, 55.0, 0, 10, zone)
    put("DrumPallet", 116.0, 40.0, 0, 0, zone)
    put("DrumBlue", 112.0, 44.0, 0, 0, zone)
    put("Generator", 104.0, 84.0, 0, 0, zone)
    put("Transformer", 104.0, 74.0, 0, 0, zone)
    put("TrafficCone", 116.0, -24.0, 0, 0, zone)
    put("TrafficCone", 112.0, -28.0, 0, 0, zone)
    put("CinderBlocks", 142.0, -30.0, 0, 20, zone)
    # puddles: a few, in the low spots (on the asphalt they sit on the 0.06 road surface)
    for (x, y, r, z) in ((-60, -60, 10, 0.0), (30, -100, 0, 0.065), (100, -30, 40, 0.065), (-74, 10, 60, 0.0),
                         (-110, -126, 0, 0.0), (130, 20, 90, 0.0)):
        put("Puddle", x, y, z, r, zone)
    # concrete repair patches and wind-blown dirt (ground decals, clear of building footprints)
    for (x, y, r) in ((-70, -90, 10), (-40, -125, 75), (-10, -96, 30), (5, -132, 0), (-70, -50, 60), (-56, -10, 20),
                      (-48, 30, 100), (-66, 62, 45), (-4, -48, 15), (-6, 20, 80), (-20, 74, 5), (40, 76, 120),
                      (120, 20, 30), (140, -30, 70), (120, -80, 0)):
        put("GroundPatch", x, y, 0.0, r, "Ground")
    for (x, y, r) in ((-94, -104, 20), (-142, -106, 0), (-120, -12, 90), (14, 140, 0), (-150, 90, 90),
                      (152, -120, 90), (90, -140, 0), (156, 40, 90), (-86, 80, 30), (2, -140, 0), (-150, -60, 90)):
        put("DirtPatch", x, y, 0.0, r, "Ground")


def warehouse_dressing(w1, w2, w3):
    f1, _ = w1
    f2, _ = w2
    f3, _ = w3
    # Wall faces in warehouse-local y: concrete at |y| = 24.0 (z < 17), cladding at |y| = 24.2 (z 17..21.4).
    # Pipe runs sit at z 15.5 on the concrete, under the flashing.
    # W1: pipe run + valve + cabinet on the north (alley) wall
    for x in (-24.0, -8.0, 8.0):
        f1.put("PipeRun", x, 24.0, 15.5, 180)
    f1.put("PipeValve", 27.0, 24.0, 0, 180)
    f1.put("ElecCabinet", 31.0, 24.0, 0, 180)
    # W1 dock face (reference: cabinets, conduit, pipes, extract fan and warning signs between the dock doors)
    f1.put("ElecCabinet", 0.0, -24.0, WH_FLOOR, 0)
    f1.put("PipeRun", 0.0, -24.0, 15.5, 0)
    f1.put("Sign_Authorized", 6.0, -24.0, 7.0, 0)
    f1.put("Sign_NoSmoking", -5.0, -24.0, 6.3, 0)
    f1.put("WallVentFan", 32.0, -24.0, 14.5, 0)
    # W1 dock top (z 4): cargo waiting by the doors
    f1.put("PalletBoxes", -37.5, -29.5, WH_FLOOR, 6)
    f1.put("CableSpool", -8.5, -28.5, WH_FLOOR, 0)
    f1.put("DrumRust", 8.5, -26.0, WH_FLOOR, 0)
    f1.put("DrumBlue", 10.6, -26.6, WH_FLOOR, 0)
    # W2 alley and yard walls (cabinet sits between the two windows of the last bay, conduits in the gap)
    for x in (-16.0, 0.0):
        f2.put("PipeRun", x, 24.0, 15.5, 180)
    f2.put("ElecCabinet", 32.0, -24.0, 0, 0)
    f2.put("Sign_Authorized", 36.0, -24.0, 6.0, 0)
    f2.put("CinderBlocks", 4.0, -28.5, WH_FLOOR, 0)
    f2.put("PalletBoxes", -38.0, -29.5, WH_FLOOR, -4)
    # W3 yard face: pipes, valve riser + cabinet on the concrete of the first (solid) bay; dock cargo
    f3.put("PipeRun", 32.0, -24.0, 15.5, 0)
    f3.put("PipeValve", -33.0, -24.0, 0, 0)
    f3.put("ElecCabinet", -37.5, -24.0, 0, 0)
    f3.put("PalletBoxes", -21.5, -29.5, WH_FLOOR, 4)
    f3.put("DrumPallet", 8.0, -29.0, WH_FLOOR, 0)


def warehouse_w4():
    """South-east warehouse W4 (the reference top-down's bottom-right building): docks face north onto the loop
    road, racks inside, cargo and services on the dock wall."""
    w4 = warehouse("W4", 100.0, -112.0, 180, south="SKOKW", north="SWSWS", west="SDS", east="SWS", letter="B4",
                   lights=False)
    f, _ = w4
    z = WH_FLOOR
    for x in (-30.0, -21.0, 21.0, 30.0):
        f.put("PalletRackSparse", x, 20.6, z)
    f.put("PalletBoxes", -8.0, -16.0, z, 10)
    f.put("CrateLong", 6.0, -15.0, z, 80)
    f.put("PipeStack", 0.0, 8.0, z, 0)
    f.put("PalletBoxes", -10.0, -27.0, z, 5)         # on the dock top
    f.put("CableSpool", 9.0, -27.5, z, 0)
    f.put("ElecCabinet", -36.0, -24.0, 0, 0)          # solid first bay, at ground level
    f.put("WallVentFan", 32.0, -24.0, 14.5, 0)        # between the windows of the last bay
    f.put("PipeRun", -32.0, -24.0, 15.5, 0)
    return w4


def build_layout():
    PLACEMENTS.clear()
    ground()
    roads()
    fence()
    w1 = warehouse("W1", -122.0, -60.0, 90, south="KOWOW", north="SWDWS", west="SVS", east="WDW", letter="B1")
    furnish_w1(w1[0])
    w2 = warehouse("W2", -114.0, 36.0, 90, south="KKSOW", north="SSWSS", west="SDS", east="SWS", letter="B2",
                   lights=False)
    furnish_w2(w2[0])
    w3 = warehouse("W3", -30.0, 110.0, 0, south="SOKKW", north="SWSWS", west="SWS", east="DWS", letter="B3",
                   lights=False)
    warehouse_dressing(w1, w2, w3)
    warehouse_w4()
    admin()
    admin_compound()
    workshop()
    site_dressing()
    return list(PLACEMENTS)


# Camera presets for the QC renders (Blender world coordinates)
QC_SHOTS = {
    # name: dict(kind, location, target, lens or ortho_scale, note)
    "01_isometric": dict(kind="ortho", location=(-330.0, -300.0, 300.0), target=(0.0, 0.0, 0.0), ortho=350.0,
                         res=(1600, 1000), note="Isometric 3D overview (reference panel 1)"),
    "02_topdown": dict(kind="ortho", location=(0.0, 0.0, 400.0), target=(0.0, 0.0, 0.0), ortho=330.0,
                       res=(1200, 1100), note="Orthographic top-down (reference panel 2)"),
    "03_loading_docks": dict(kind="persp", location=(-58.0, -49.0, 6.5), target=(-98.0, -76.0, 9.0), lens=24.0,
                             res=(1600, 1000), note="Ground-level exterior at the W1 loading docks"),
    # W1 local (x, y) -> world (-122 - y, -60 + x); camera in the central aisle just past the drive ramp
    "04_interior": dict(kind="persp", location=(-120.0, -85.0, 8.8), target=(-123.0, -30.0, 9.6), lens=18.0,
                        res=(1600, 1000), note="Warehouse W1 interior, eye level above the 4-stud floor"),
    "05_eye_level_admin": dict(kind="persp", location=(30.0, -56.0, 4.6), target=(35.0, -12.0, 9.5), lens=24.0,
                               res=(1600, 1000), note="Roblox character eye level (4.6 studs) - admin facade"),
}
