"""FROSTLINE - modular kit (every piece procedural, bevelled, UV'd, one material role per face).

Contract: origin bottom-centre (min z = 0, centred X/Y unless noted), front faces -Y, 1 unit = 1 stud.
Each builder returns (MB, colliders) where colliders is a list of boxes (x0,y0,z0,x1,y1,z1) used to build the
"<Module>_Collision" mesh at export; None means "use the bounding box".
Categories: struct (walls/roofs/plinth/stairs), services, comms, lights, props, interior, nature.
"""
import math

from mathutils import Matrix, Vector

from fl_lib import MB, fbm, rng

KIT = {}  # name -> (builder, category)


def module(category):
    def deco(fn):
        KIT[fn.__name__[2:]] = (fn, category)
        return fn
    return deco


H = 12.0   # storey height
T = 1.0    # wall thickness


# ============================================================================ walls
def _wall_frame(mb, w, h, opening, role="PanelBlue"):
    """Wall slab w x h, thickness 1 (y -0.5..0.5) with an optional rectangular opening (ox0, oz0, ox1, oz1)."""
    x0, x1 = -w / 2, w / 2
    if opening is None:
        mb.box(x0, -0.5, 0, x1, 0.5, h, role, bevel=0.05)
        return
    ox0, oz0, ox1, oz1 = opening
    if ox0 > x0:
        mb.box(x0, -0.5, 0, ox0, 0.5, h, role, bevel=0.05)
    if ox1 < x1:
        mb.box(ox1, -0.5, 0, x1, 0.5, h, role, bevel=0.05)
    if oz0 > 0:
        mb.box(ox0, -0.5, 0, ox1, 0.5, oz0, role, bevel=0.05)
    if oz1 < h:
        mb.box(ox0, -0.5, oz1, ox1, 0.5, h, role, bevel=0.05)


def _window(mb, ox0, oz0, ox1, oz1, lit=False, mullions=1, frame=0.4, snow=True, clear=False):
    g = "GlassClear" if clear else ("GlassLit" if lit else "Glass")
    f = frame
    # deep frame (navy) projecting slightly
    mb.box(ox0 - f, -0.75, oz1, ox1 + f, -0.25, oz1 + f, "Trim", bevel=0.08)          # head
    mb.box(ox0 - f, -0.75, oz0 - f, ox0, -0.25, oz1, "Trim", bevel=0.08)              # jambs
    mb.box(ox1, -0.75, oz0 - f, ox1 + f, -0.25, oz1, "Trim", bevel=0.08)
    mb.box(ox0 - f - 0.2, -0.95, oz0 - f, ox1 + f + 0.2, -0.25, oz0, "Trim", bevel=0.08)  # sill
    mb.box(ox0, -0.05, oz0, ox1, 0.05, oz1, g)                                          # glass recessed
    w = ox1 - ox0
    for k in range(1, mullions + 1):
        x = ox0 + w * k / (mullions + 1)
        mb.box(x - 0.12, -0.2, oz0, x + 0.12, 0.0, oz1, "Trim")
    if lit:  # inner warm back-box so lit windows read with depth
        mb.box(ox0, 0.05, oz0, ox1, 0.5, oz0 + 0.1, "Trim")
    if snow:
        mb.pillow(ox0 - f - 0.1, -0.95, ox1 + f + 0.1, -0.3, oz0, 0.25, overhang=0.05, res=0.6, role="Snow", lump=0.3)


def _seams_and_pilasters(mb, w, h):
    # vertical panel groove strips every 4 studs (geometry so they read at distance)
    n = int(round(w / 4))
    for k in range(1, n):
        x = -w / 2 + 4 * k
        mb.box(x - 0.075, -0.54, 0.0, x + 0.075, -0.5, h, "Pilaster")


@module("struct")
def k_Wall_Solid_8():
    mb = MB()
    _wall_frame(mb, 8, H, None)
    _seams_and_pilasters(mb, 8, H)
    return mb, None


@module("struct")
def k_Wall_SolidLight_8():
    mb = MB()
    _wall_frame(mb, 8, H, None, role="PanelLight")
    _seams_and_pilasters(mb, 8, H)
    return mb, None


@module("struct")
def k_Wall_Solid_4():
    mb = MB()
    _wall_frame(mb, 4, H, None)
    return mb, None


@module("struct")
def k_Wall_Window_8():
    mb = MB()
    op = (-3, 4.0, 3, 7.5)
    _wall_frame(mb, 8, H, op)
    _window(mb, *op, lit=False)
    return mb, [(-4, -0.5, 0, 4, 0.5, H)]


@module("struct")
def k_Wall_WindowLit_8():
    mb = MB()
    op = (-3, 4.0, 3, 7.5)
    _wall_frame(mb, 8, H, op)
    _window(mb, *op, lit=True)
    return mb, [(-4, -0.5, 0, 4, 0.5, H)]


@module("struct")
def k_Wall_WindowBig_16():
    mb = MB()
    op = (-6, 3.5, 6, 9.5)
    _wall_frame(mb, 16, H, op)
    _window(mb, *op, lit=False, mullions=2, frame=0.6, clear=True)
    for x in (-6, 6):
        mb.box(x - 0.08, -0.56, 0, x + 0.08, -0.5, 3.5, "Trim")
    return mb, [(-8, -0.5, 0, 8, 0.5, H)]


@module("struct")
def k_Wall_Slit_4():
    mb = MB()
    op = (-1, 5.0, 1, 8.5)
    _wall_frame(mb, 4, H, op)
    _window(mb, *op, lit=False, mullions=0, frame=0.3)
    return mb, [(-2, -0.5, 0, 2, 0.5, H)]


@module("struct")
def k_Wall_Door_8():
    mb = MB()
    op = (-2, 0, 2, 7.5)
    _wall_frame(mb, 8, H, op)
    # frame + leaf
    mb.box(-2.5, -0.8, 0, -2.0, 0.0, 8.0, "Trim", bevel=0.08)
    mb.box(2.0, -0.8, 0, 2.5, 0.0, 8.0, "Trim", bevel=0.08)
    mb.box(-2.5, -0.8, 7.5, 2.5, 0.0, 8.0, "Trim", bevel=0.08)
    mb.box(-2.0, -0.15, 0, 2.0, 0.15, 7.5, "PanelNavy", bevel=0.05)
    mb.box(-0.6, -0.2, 4.6, 0.6, -0.1, 6.2, "Glass")
    mb.box(1.3, -0.45, 3.4, 1.6, -0.15, 3.6, "Metal")
    mb.box(-1.95, -0.2, 0, 1.95, -0.1, 1.0, "Metal")  # kick plate
    # canopy + lamp
    mb.box(-3.0, -2.4, 8.4, 3.0, -0.5, 8.9, "Trim", bevel=0.1)
    mb.pillow(-3.0, -2.4, 3.0, -0.5, 8.9, 0.45, overhang=0.15, res=0.6)
    mb.box(-0.5, -1.0, 8.0, 0.5, -0.6, 8.4, "LampCool")
    # door sign plate
    mb.box(2.8, -0.65, 6.0, 3.8, -0.5, 7.0, "Accent", bevel=0.04)
    return mb, [(-4, -0.5, 7.5, 4, 0.5, H), (-4, -0.5, 0, -2, 0.5, 7.5), (2, -0.5, 0, 4, 0.5, 7.5)]


@module("struct")
def k_Wall_DoubleDoor_8():
    mb = MB()
    op = (-3.5, 0, 3.5, 7.5)
    _wall_frame(mb, 8, H, op)
    mb.box(-4.0, -0.8, 7.5, 4.0, 0.0, 8.1, "Trim", bevel=0.08)
    for s in (-1, 1):
        x0, x1 = (-3.5, -0.05) if s < 0 else (0.05, 3.5)
        mb.box(x0, -0.15, 0, x1, 0.15, 7.5, "PanelNavy", bevel=0.05)
        cx = (x0 + x1) / 2
        mb.box(cx - 0.6, -0.2, 4.4, cx + 0.6, -0.1, 6.3, "Glass")
        mb.box(cx + s * -1.1 - 0.15, -0.45, 3.4, cx + s * -1.1 + 0.15, -0.15, 3.6, "Metal")
    mb.box(-4.0, -0.9, 8.4, 4.0, -0.5, 9.8, "Accent", bevel=0.06)  # sign band
    mb.text("A-01", 1.0, 0.05, "HazardDark", Matrix.Translation((0, -0.92, 9.1)))
    return mb, [(-4, -0.5, 7.5, 4, 0.5, H)]


@module("struct")
def k_Wall_Louvre_8():
    mb = MB()
    op = (-3, 3, 3, 8)
    _wall_frame(mb, 8, H, op)
    mb.box(-3.3, -0.8, 2.7, 3.3, -0.3, 3.0, "Trim")
    mb.box(-3.3, -0.8, 8.0, 3.3, -0.3, 8.3, "Trim")
    mb.box(-3.0, 0.1, 3, 3.0, 0.3, 8, "Trim")
    for k in range(10):
        z = 3.25 + k * 0.5
        mb.box(-3, -0.35, z - 0.08, 3, 0.1, z + 0.16, "Metal", matrix=None)
    mb.box(-4, -0.7, 0, 4, -0.5, 0.9, "Hazard")
    return mb, [(-4, -0.5, 0, 4, 0.5, H)]


@module("struct")
def k_Wall_Accent_8():
    mb = MB()
    _wall_frame(mb, 8, H, None)
    _seams_and_pilasters(mb, 8, H)
    mb.box(-1.2, -0.62, 4.5, 1.2, -0.5, 7.5, "Accent", bevel=0.05)
    mb.text("03", 1.6, 0.05, "HazardDark", Matrix.Translation((0, -0.64, 6.0)))
    return mb, None


@module("struct")
def k_Wall_Garage_16():
    """16 wide x 14 high garage wall with a 12 x 10 slatted roll-up door, housing, hazard jambs."""
    mb = MB()
    h = 14.0
    op = (-6, 0, 6, 10)
    _wall_frame(mb, 16, h, op)
    for x in (-4, 4):
        mb.box(x - 0.08, -0.56, 10, x + 0.08, -0.5, h, "Trim")
    # roll-up curtain: slats
    n = int(10 / 0.75)
    for k in range(n):
        z0 = k * 0.75
        mb.box(-6, -0.15 - (0.06 if k % 2 else 0), z0, 6, 0.1, z0 + 0.75, "RollUp")
    mb.box(-6, -0.3, 0, 6, 0.1, 0.35, "Rubber")
    mb.box(-0.6, -0.35, 0.9, 0.6, -0.15, 1.2, "Metal")
    # housing box + guide rails
    mb.box(-6.6, -1.5, 10.0, 6.6, -0.5, 11.5, "Trim", bevel=0.15)
    mb.box(-6.6, -0.9, 0, -6.0, -0.5, 10, "Metal")
    mb.box(6.0, -0.9, 0, 6.6, -0.5, 10, "Metal")
    # hazard jamb strips
    mb.box(-7.4, -0.75, 0, -6.6, -0.5, 10, "Hazard")
    mb.box(6.6, -0.75, 0, 7.4, -0.5, 10, "Hazard")
    mb.pillow(-6.6, -1.5, 6.6, -0.5, 11.5, 0.5, overhang=0.15, res=0.7)
    # flood light above
    mb.box(-1.0, -1.4, 12.0, 1.0, -0.5, 12.8, "Trim", bevel=0.1)
    mb.box(-0.8, -1.45, 12.05, 0.8, -1.35, 12.5, "LampCool")
    return mb, [(-8, -0.5, 10, 8, 0.5, h), (-8, -0.5, 0, -6, 0.5, 10), (6, -0.5, 0, 8, 0.5, 10), (-6, -0.2, 0, 6, 0.2, 10)]


@module("struct")
def k_Wall_GarageFill_16():
    """Plain 16 x 14 garage-height wall (side walls of the garage)."""
    mb = MB()
    _wall_frame(mb, 16, 14.0, None)
    _seams_and_pilasters(mb, 16, 14.0)
    return mb, None


@module("struct")
def k_Wall_GarageFill_8():
    mb = MB()
    _wall_frame(mb, 8, 14.0, None)
    _seams_and_pilasters(mb, 8, 14.0)
    return mb, None


@module("struct")
def k_Wall_GarageWindow_8():
    mb = MB()
    op = (-3, 6.0, 3, 9.5)
    _wall_frame(mb, 8, 14.0, op)
    _window(mb, *op, lit=False)
    return mb, [(-4, -0.5, 0, 4, 0.5, 14)]


@module("struct")
def k_Pilaster_12():
    mb = MB()
    mb.box(-0.3, -0.75, 0, 0.3, -0.45, H, "Pilaster", bevel=0.08)
    return mb, None


@module("struct")
def k_Pilaster_14():
    mb = MB()
    mb.box(-0.3, -0.75, 0, 0.3, -0.45, 14, "Pilaster", bevel=0.08)
    return mb, None


@module("struct")
def k_Corner_12():
    mb = MB()
    mb.box(-0.8, -0.8, 0, 0.8, 0.8, H, "Pilaster", bevel=0.3, vbevel=True)
    return mb, None


@module("struct")
def k_Corner_14():
    mb = MB()
    mb.box(-0.8, -0.8, 0, 0.8, 0.8, 14, "Pilaster", bevel=0.3, vbevel=True)
    return mb, None


@module("struct")
def k_Band_Base_8():
    mb = MB()
    mb.box(-4, -0.75, 0, 4, -0.45, 1.5, "Trim", bevel=0.08)
    return mb, None


@module("struct")
def k_Band_Top_8():
    mb = MB()
    mb.box(-4, -0.75, 0, 4, -0.45, 1.0, "Trim", bevel=0.08)
    return mb, None


@module("struct")
def k_Parapet_8():
    mb = MB()
    mb.box(-4, -0.5, 0, 4, 0.5, 1.5, "PanelLight", bevel=0.05)
    mb.box(-4, -0.65, 1.5, 4, 0.65, 1.8, "Trim", bevel=0.08)
    return mb, None


@module("struct")
def k_RoofHatch_4():
    mb = MB()
    mb.box(-2, -2, 0, 2, 2, 1.2, "PanelLight", bevel=0.1)
    mb.box(-2.1, -2.1, 1.2, 2.1, 2.1, 1.5, "Trim", bevel=0.08)
    mb.box(1.4, -1.0, 1.5, 1.6, 1.0, 1.7, "Metal")
    return mb, None


@module("struct")
def k_Plinth_8x8():
    mb = MB()
    mb.box(-4, -4, 0, 4, 4, 4, "Concrete", bevel=0.12)
    mb.box(-4, -4.05, 3.7, 4, -3.9, 4.0, "Hazard")
    return mb, None


# ============================================================================ circulation
def _rail_post(mb, x, y, z, h=3.5, role="Accent"):
    mb.cyl((x, y, z), (x, y, z + h), 0.15, role, segs=8)


@module("struct")
def k_Railing_8():
    mb = MB()
    for x in (-4, 0, 4):
        _rail_post(mb, x, 0, 0)
    for z in (1.8, 3.5):
        mb.cyl((-4, 0, z), (4, 0, z), 0.13, "Accent", segs=8)
    mb.box(-4, -0.06, 0, 4, 0.06, 0.25, "Accent")
    # broken snow ridge on top rail
    r = rng(8)
    x = -4.0
    while x < 4:
        L = r.uniform(1.0, 2.6)
        mb.cyl((x, 0, 3.65), (min(x + L, 4), 0, 3.65), 0.17, "Snow", segs=6)
        x += L + r.uniform(0.6, 1.6)
    return mb, [(-4, -0.15, 0, 4, 0.15, 3.6)]


@module("struct")
def k_Railing_4():
    mb = MB()
    for x in (-2, 2):
        _rail_post(mb, x, 0, 0)
    for z in (1.8, 3.5):
        mb.cyl((-2, 0, z), (2, 0, z), 0.13, "Accent", segs=8)
    mb.box(-2, -0.06, 0, 2, 0.06, 0.25, "Accent")
    return mb, [(-2, -0.15, 0, 2, 0.15, 3.6)]


def _stair(mb, width, rise, run, steps):
    """Metal stair rising toward +Y; bottom tread at y=-run/2."""
    y0 = -run / 2
    dz = rise / steps
    dy = run / steps
    hw = width / 2
    for k in range(steps):
        z = (k + 1) * dz
        y = y0 + k * dy
        mb.box(-hw + 0.3, y, z - 0.18, hw - 0.3, y + dy + 0.05, z, "Grate", bevel=0.03)
        mb.box(-hw + 0.3, y - 0.02, z - 0.06, hw - 0.3, y + 0.12, z + 0.02, "Hazard")
    # stringers (yellow) as sloped extrusions
    for sx in (-hw, hw - 0.3):
        pts = [(y0 - 0.2, 0), (y0 + 0.6, 0), (y0 + run + 0.2, rise - 0.2), (y0 + run + 0.2, rise + 0.3),
               (y0 + run - 0.4, rise + 0.3), (y0 - 0.2, 0.6)]
        mb.poly_extrude(pts, sx, sx + 0.3, "Accent", plane='YZ')
    # handrails
    for sx in (-hw + 0.15, hw - 0.15):
        mb.cyl((sx, y0, 3.5), (sx, y0 + run, rise + 3.5), 0.13, "Accent", segs=8)
        mb.cyl((sx, y0, 1.8), (sx, y0 + run, rise + 1.8), 0.11, "Accent", segs=8)
        for t in (0.0, 0.5, 1.0):
            yy = y0 + run * t
            zz = rise * t
            mb.cyl((sx, yy, zz), (sx, yy, zz + 3.5), 0.14, "Accent", segs=8)
        mb.cyl((sx, y0 + 0.3, 3.62), (sx, y0 + run * 0.45, rise * 0.45 + 3.62), 0.16, "Snow", segs=6)


@module("struct")
def k_Stair_6():
    mb = MB()
    _stair(mb, 6, 4, 8, 8)
    return mb, [(-3, -4, 0, 3, 4, 4)]


@module("struct")
def k_Stair_4():
    mb = MB()
    _stair(mb, 4, 4, 8, 8)
    return mb, [(-2, -4, 0, 2, 4, 4)]


@module("struct")
def k_StairTall_4():
    mb = MB()
    _stair(mb, 4, 12, 22, 24)
    return mb, [(-2, -11, 0, 2, 11, 12)]


@module("struct")
def k_LadderCage_14():
    mb = MB()
    for x in (-0.8, 0.8):
        mb.box(x - 0.1, -0.1, 0, x + 0.1, 0.1, 15.5, "Accent")
    for k in range(1, 28):
        mb.cyl((-0.8, 0, k * 0.5), (0.8, 0, k * 0.5), 0.06, "Metal", segs=6)
    for k in range(6):
        z = 3 + k * 2.4
        pts = []
        for a in range(0, 181, 30):
            r = math.radians(a)
            pts.append((math.cos(r) * 1.2, -1.2 * math.sin(r) - 0.0, z))
        mb.tube_path(pts, 0.07, "Accent", segs=6)
    for x in (-1.2, 1.2, 0):
        y = -1.2 if x == 0 else 0
        mb.cyl((x, y, 3), (x, y, 15), 0.06, "Accent", segs=6)
    return mb, [(-1.2, -1.2, 0, 1.2, 0.2, 15.5)]


@module("struct")
def k_Catwalk_8():
    mb = MB()
    mb.box(-4, -2, 0, 4, 2, 0.35, "Grate", bevel=0.03)
    mb.box(-4, -2.1, -0.4, 4, -1.9, 0.35, "Trim")
    mb.box(-4, 1.9, -0.4, 4, 2.1, 0.35, "Trim")
    return mb, None


# ============================================================================ services
@module("services")
def k_Pipe_8():
    mb = MB()
    mb.cyl((-4, 0, 0.6), (4, 0, 0.6), 0.5, "Metal", segs=12)
    for x in (-3.8, 3.8):
        mb.cyl((x - 0.15, 0, 0.6), (x + 0.15, 0, 0.6), 0.68, "Trim", segs=12)
    mb.cyl((-3.0, 0, 1.08), (1.5, 0, 1.08), 0.2, "Snow", segs=6)
    return mb, None


@module("services")
def k_PipeElbow():
    mb = MB()
    pts = []
    R = 1.5
    for a in range(0, 91, 15):
        t = math.radians(a)
        pts.append((-R + R * math.cos(t) * 0 + (R - R * math.cos(t)) - R, 0, 0.6 + R * math.sin(t)))
    pts = [(-2 + R * (1 - math.cos(math.radians(a))) * 0 + R * math.sin(math.radians(a)) - R, 0,
            0.6 + R * (1 - math.cos(math.radians(a)))) for a in range(0, 91, 15)]
    pts = [(-2.0, 0, 0.6)] + pts + [(pts[-1][0], 0, pts[-1][2] + 2.0)]
    mb.tube_path(pts, 0.5, "Metal", segs=12)
    return mb, None


@module("services")
def k_PipeRack_8():
    """Two portal frames carrying three pipes along X (8 long, 4.5 high)."""
    mb = MB()
    for x in (-3.5, 3.5):
        for y in (-1.6, 1.6):
            mb.box(x - 0.25, y - 0.25, 0, x + 0.25, y + 0.25, 4.0, "Trim", bevel=0.05)
        mb.box(x - 0.3, -1.9, 3.7, x + 0.3, 1.9, 4.1, "Trim", bevel=0.05)
    for y, r, role in ((-1.1, 0.45, "Metal"), (0.0, 0.55, "BarrelBlue"), (1.1, 0.35, "Accent")):
        mb.cyl((-4, y, 4.1 + r), (4, y, 4.1 + r), r, role, segs=12)
        mb.cyl((-3.6, y, 4.1 + 2 * r + 0.08), (2.0, y, 4.1 + 2 * r + 0.08), r * 0.45, "Snow", segs=6)
    return mb, [(-4, -2, 0, 4, 2, 5.4)]


@module("services")
def k_DuctRound_8():
    mb = MB()
    mb.cyl((-4, 0, 2.2), (4, 0, 2.2), 2.0, "Metal", segs=20)
    for x in range(-4, 5, 2):
        mb.cyl((x - 0.15, 0, 2.2), (x + 0.15, 0, 2.2), 2.12, "Metal", segs=20)
    for x in (-2.5, 2.5):
        mb.box(x - 0.3, -1.6, 0, x + 0.3, 1.6, 0.9, "Trim")
    mb.sphere((0, 0, 4.0), 1.0, "Snow", segs=10, rings=6, scale=(3.6, 1.0, 0.35), cut_below=0)
    return mb, None


@module("services")
def k_DuctElbow():
    mb = MB()
    R = 3.0
    pts = [(-4 + R * math.sin(math.radians(a)), -R + R * math.cos(math.radians(a)) + R - R, 2.2)
           for a in range(0, 91, 10)]
    pts = [(-4 + R * math.sin(math.radians(a)), R * (1 - math.cos(math.radians(a))), 2.2) for a in range(0, 91, 10)]
    pts = [(-6, 0, 2.2)] + pts + [(pts[-1][0], pts[-1][1] + 2, 2.2)]
    mb.tube_path(pts, 2.0, "Metal", segs=20)
    mb.box(-5.3, -1.6, 0, -4.7, 1.6, 0.9, "Trim")
    return mb, None


@module("services")
def k_HVAC_Box():
    mb = MB()
    mb.box(-3, -2, 0, 3, 2, 3.2, "PanelLight", bevel=0.15)
    mb.box(-3.05, -2.05, 0, 3.05, 2.05, 0.4, "Trim")
    for x in (-1.4, 1.4):
        mb.cyl((x, 0, 3.2), (x, 0, 3.45), 1.2, "Trim", segs=16)
        mb.cyl((x, 0, 3.45), (x, 0, 3.5), 1.05, "Grate", segs=16)
    for k in range(6):
        z = 0.8 + k * 0.35
        mb.box(-2.6, -2.12, z, 2.6, -2.0, z + 0.15, "Trim")
    mb.pillow(-3, -2, 3, 2, 3.5, 0.6, overhang=0.15, res=0.6)
    return mb, None


@module("services")
def k_VentMushroom():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 2.0), 0.6, "Metal", segs=12)
    mb.cyl((0, 0, 2.0), (0, 0, 2.6), 1.0, "Metal", segs=12, r1=0.4)
    mb.sphere((0, 0, 2.55), 0.8, "Snow", segs=10, rings=6, scale=(1, 1, 0.45), cut_below=0)
    return mb, None


@module("services")
def k_ExhaustStack():
    mb = MB()
    mb.box(-1.0, -1.0, 0, 1.0, 1.0, 0.6, "Trim", bevel=0.1)
    mb.cyl((0, 0, 0.6), (0, 0, 6.0), 0.75, "Metal", segs=14)
    mb.cyl((0, 0, 5.6), (0, 0, 6.2), 0.85, "Trim", segs=14)
    for z in (2.0, 4.0):
        mb.cyl((0, 0, z), (0, 0, z + 0.2), 0.82, "Trim", segs=14)
    return mb, None


@module("services")
def k_LouvreBox():
    mb = MB()
    mb.box(-2, -1.5, 0, 2, 1.5, 3, "PanelNavy", bevel=0.12)
    for k in range(5):
        z = 0.6 + k * 0.45
        mb.box(-1.6, -1.62, z, 1.6, -1.45, z + 0.2, "Trim")
    mb.pillow(-2, -1.5, 2, 1.5, 3.0, 0.55, overhang=0.12, res=0.6)
    return mb, None


@module("services")
def k_TankHorizontal():
    mb = MB()
    r, L = 3.0, 16.0
    mb.cyl((-L / 2 + 1.2, 0, 4.0), (L / 2 - 1.2, 0, 4.0), r, "TankPaint", segs=24)
    for s in (-1, 1):
        mb.sphere((s * (L / 2 - 1.2), 0, 4.0), r, "TankPaint", segs=24, rings=12, scale=(0.4, 1, 1))
    for x in (-5, 5):
        mb.poly_extrude([(-2.6, 0), (2.6, 0), (2.6, 1.6), (1.5, 2.2), (-1.5, 2.2), (-2.6, 1.6)],
                        x - 0.6, x + 0.6, "Concrete", plane='YZ')
    for x in (-3, 3):
        mb.cyl((x - 0.12, 0, 4.0), (x + 0.12, 0, 4.0), r + 0.08, "Trim", segs=24)
    mb.cyl((2.0, 0, 7.0), (2.0, 0, 7.6), 0.5, "Metal", segs=10)
    mb.cyl((2.0, 0, 7.6), (2.0, 0, 7.7), 0.9, "Accent", segs=12)
    mb.box(-6.5, -0.15, 7.0, -6.3, 0.15, 7.4, "Accent")
    mb.text("FUEL", 1.4, 0.05, "Trim", Matrix.Translation((-1.5, -3.02, 4.2)))
    mb.sphere((0, 0, 6.9), 1.0, "Snow", segs=16, rings=6, scale=(6.0, 1.9, 0.45), cut_below=0)
    return mb, [(-8, -3, 0, 8, 3, 7.2)]


@module("services")
def k_TankVertical():
    mb = MB()
    r = 4.0
    mb.cyl((0, 0, 0), (0, 0, 0.5), r + 0.4, "Concrete", segs=24)
    mb.cyl((0, 0, 0.5), (0, 0, 12), r, "TankPaint", segs=24)
    mb.sphere((0, 0, 12), r, "TankPaint", segs=24, rings=10, scale=(1, 1, 0.3), cut_below=0)
    for z in (3, 6.5, 10):
        mb.cyl((0, 0, z), (0, 0, z + 0.25), r + 0.07, "Trim", segs=24)
    # ladder
    for x in (-0.5, 0.5):
        mb.box(x - 0.08, -r - 0.6, 0.5, x + 0.08, -r - 0.45, 13.2, "Accent")
    for k in range(2, 26):
        mb.cyl((-0.5, -r - 0.52, k * 0.5), (0.5, -r - 0.52, k * 0.5), 0.05, "Metal", segs=6)
    mb.sphere((0, 0, 12.6), r * 0.95, "Snow", segs=20, rings=8, scale=(1, 1, 0.35), cut_below=0)
    mb.text("H2O-2", 1.3, 0.05, "Trim", Matrix.Translation((0, -r - 0.01, 8.0)))
    return mb, [(-r, -r, 0, r, r, 13.5)]


@module("services")
def k_Generator():
    mb = MB()
    mb.box(-5, -2.5, 0, 5, 2.5, 0.5, "Trim", bevel=0.08)
    mb.box(-4.8, -2.3, 0.5, 4.8, 2.3, 5.2, "PanelNavy", bevel=0.2)
    for x in (-3.5, -1.5, 0.5):
        for k in range(6):
            z = 1.2 + k * 0.55
            mb.box(x, -2.42, z, x + 1.6, -2.28, z + 0.25, "Trim")
    mb.box(2.4, -2.45, 2.0, 4.2, -2.28, 4.4, "Console", bevel=0.05)
    mb.box(2.7, -2.5, 3.4, 3.9, -2.44, 4.1, "ScreenGreen")
    mb.cyl((3.5, 1.2, 5.2), (3.5, 1.2, 7.5), 0.4, "Metal", segs=10)
    mb.box(-5, -2.6, 0.5, -4.4, -2.3, 1.0, "Hazard")
    mb.pillow(-4.8, -2.3, 4.8, 2.3, 5.2, 0.8, overhang=0.2, res=0.7)
    return mb, [(-5, -2.5, 0, 5, 2.5, 5.8)]


@module("services")
def k_GasRack():
    mb = MB()
    mb.box(-2, -1, 0, 2, 1, 0.3, "Trim")
    for x in (-2, 2):
        mb.box(x - 0.1, -1, 0, x + 0.1 * (1 if x < 0 else -1) + (0.1 if x < 0 else -0.1) * 0, 1, 4.5, "Accent")
    mb.box(-2, -1.0, 2.5, 2, -0.9, 2.7, "Accent")
    for k, x in enumerate((-1.3, -0.4, 0.5, 1.4)):
        role = "BarrelBlue" if k % 2 else "Metal"
        mb.cyl((x, 0.1, 0.3), (x, 0.1, 3.9), 0.4, role, segs=10)
        mb.sphere((x, 0.1, 3.9), 0.4, role, segs=10, rings=5, cut_below=0)
    return mb, [(-2, -1, 0, 2, 1, 4.5)]


# ============================================================================ comms
def _lattice(mb, w0, w1, z0, z1, braces=True):
    """Square lattice section: 4 legs tapering from half-width w0 to w1 between z0 and z1, X bracing."""
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    for cx, cy in corners:
        mb.cyl((cx * w0, cy * w0, z0), (cx * w1, cy * w1, z1), 0.3, "Metal", segs=6)
    if braces:
        for i in range(4):
            a, b = corners[i], corners[(i + 1) % 4]
            mb.cyl((a[0] * w0, a[1] * w0, z0), (b[0] * w1, b[1] * w1, z1), 0.14, "Metal", segs=4)
            mb.cyl((b[0] * w0, b[1] * w0, z0), (a[0] * w1, a[1] * w1, z1), 0.14, "Metal", segs=4)
            mb.cyl((a[0] * w1, a[1] * w1, z1), (b[0] * w1, b[1] * w1, z1), 0.1, "Metal", segs=4)


@module("comms")
def k_LatticeTower_44():
    mb = MB()
    segs = [(4.0, 3.4, 0, 11), (3.4, 2.8, 11, 22), (2.8, 2.2, 22, 33), (2.2, 1.6, 33, 42)]
    for w0, w1, z0, z1 in segs:
        _lattice(mb, w0, w1, z0, z1)
    for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        mb.box(x * 4 - 0.6, y * 4 - 0.6, 0, x * 4 + 0.6, y * 4 + 0.6, 0.8, "Concrete", bevel=0.1)
    # platforms
    for z, hw in ((22, 4.2), (42, 3.0)):
        mb.box(-hw, -hw, z, hw, hw, z + 0.3, "Grate")
        for s in (-1, 1):
            mb.cyl((-hw, s * hw, z + 2.2), (hw, s * hw, z + 2.2), 0.1, "Accent", segs=6)
            mb.cyl((s * hw, -hw, z + 2.2), (s * hw, hw, z + 2.2), 0.1, "Accent", segs=6)
            for t in (-1, 1):
                mb.cyl((s * hw, t * hw, z), (s * hw, t * hw, z + 2.2), 0.08, "Accent", segs=6)
        mb.pillow(-hw + 0.3, -hw + 0.3, hw - 0.3, hw - 0.3, z + 0.3, 0.35, overhang=0.0, res=1.0, lump=0.4)
    # mast + antennas + beacon
    mb.cyl((0, 0, 42), (0, 0, 50), 0.25, "Metal", segs=8)
    mb.sphere((0, 0, 50.2), 0.45, "Beacon", segs=10, rings=6)
    for a in (0, 120, 240):
        r = math.radians(a)
        mb.box(math.cos(r) * 1.7 - 0.3, math.sin(r) * 1.7 - 0.15, 43, math.cos(r) * 1.7 + 0.3,
               math.sin(r) * 1.7 + 0.15, 46.5, "PanelLight", bevel=0.05)
    # ladder up one face
    for x in (-0.5, 0.5):
        mb.cyl((x, -4.0, 0), (x, -1.7, 42), 0.06, "Metal", segs=4)
    # small dish on the mid platform
    _dish(mb, 2.5, (2.0, -2.5, 22.3), tilt=25, yaw=200)
    return mb, [(-4.6, -4.6, 0, 4.6, 4.6, 0.8), (-0.4, -0.4, 0, 0.4, 0.4, 50)]


def _dish(mb, d, base, tilt=30, yaw=0, role="Metal", ped=True):
    """Parabolic dish of diameter d on a short yoke; base = (x, y, z) of the pedestal foot."""
    bx, by, bz = base
    r = d / 2
    ph = d * 0.45
    if ped:
        mb.cyl((bx, by, bz), (bx, by, bz + ph), d * 0.07, "Trim", segs=10)
        mb.box(bx - d * 0.15, by - d * 0.15, bz, bx + d * 0.15, by + d * 0.15, bz + 0.25, "Trim")
    # dish surface: shallow cone/paraboloid fan
    rot = (Matrix.Translation((bx, by, bz + ph + r * 0.3)) @ Matrix.Rotation(math.radians(yaw), 4, 'Z') @
           Matrix.Rotation(math.radians(90 - tilt), 4, 'X'))
    dmb = MB()
    segs = 20
    rings = 4
    for k in range(rings):
        r0 = r * k / rings
        r1 = r * (k + 1) / rings
        z0 = -0.35 * r * (r0 / r) ** 2
        z1 = -0.35 * r * (r1 / r) ** 2
        dmb.cyl((0, 0, z0 - 0.01), (0, 0, z1), r0 if r0 > 0 else 0.05, "Sign", segs=segs, r1=r1, cap=False)
    dmb.cyl((0, 0, -0.35 * r - 0.08), (0, 0, -0.35 * r + 0.02), r + 0.08, "Metal", segs=segs, cap=True)
    for a in (0, 120, 240):
        t = math.radians(a)
        dmb.cyl((math.cos(t) * r * 0.95, math.sin(t) * r * 0.95, 0), (0, 0, r * 0.9), 0.05, "Metal", segs=4)
    dmb.sphere((0, 0, r * 0.9), 0.18, "Trim", segs=8, rings=4)
    mb.add_mb(dmb, rot)


@module("comms")
def k_DishLarge():
    mb = MB()
    _dish(mb, 8, (0, 0, 0), tilt=35, yaw=200)
    return mb, [(-1, -1, 0, 1, 1, 4)]


@module("comms")
def k_DishMedium():
    mb = MB()
    _dish(mb, 5, (0, 0, 0), tilt=30, yaw=160)
    return mb, [(-0.8, -0.8, 0, 0.8, 0.8, 3)]


@module("comms")
def k_DishSmall():
    mb = MB()
    _dish(mb, 3, (0, 0, 0), tilt=20, yaw=210)
    return mb, [(-0.5, -0.5, 0, 0.5, 0.5, 2)]


@module("comms")
def k_WhipAntenna():
    mb = MB()
    mb.box(-0.4, -0.4, 0, 0.4, 0.4, 0.4, "Trim", bevel=0.05)
    mb.cyl((0, 0, 0.4), (0, 0, 10.0), 0.1, "Metal", segs=6, r1=0.04)
    mb.sphere((0, 0, 10.0), 0.12, "Beacon", segs=6, rings=4)
    return mb, [(-0.4, -0.4, 0, 0.4, 0.4, 10)]


@module("comms")
def k_Mast_20():
    mb = MB()
    mb.box(-0.8, -0.8, 0, 0.8, 0.8, 0.5, "Concrete", bevel=0.1)
    mb.cyl((0, 0, 0.5), (0, 0, 20), 0.3, "Metal", segs=8, r1=0.18)
    for z in (8, 14):
        mb.cyl((-1.2, 0, z), (1.2, 0, z), 0.07, "Metal", segs=4)
    mb.box(0.3, -0.25, 15.5, 0.8, 0.25, 18.5, "PanelLight", bevel=0.05)
    mb.box(-0.8, -0.25, 15.5, -0.3, 0.25, 18.5, "PanelLight", bevel=0.05)
    mb.sphere((0, 0, 20.1), 0.25, "Beacon", segs=8, rings=4)
    for a in (0, 120, 240):  # guy wires
        t = math.radians(a)
        mb.cyl((0, 0, 16), (math.cos(t) * 7, math.sin(t) * 7, 0.2), 0.03, "Metal", segs=3)
    return mb, [(-0.8, -0.8, 0, 0.8, 0.8, 20)]


# ============================================================================ lights & signs
@module("lights")
def k_LampPost():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 0.6), 0.7, "Concrete", segs=12)
    mb.cyl((0, 0, 0.6), (0, 0, 16), 0.25, "Trim", segs=10, r1=0.18)
    mb.tube_path([(0, 0, 15.2), (0, -0.6, 15.9), (0, -1.6, 16.2), (0, -3.0, 16.2)], 0.12, "Trim", segs=8)
    mb.box(-0.6, -3.8, 15.7, 0.6, -2.2, 16.3, "Trim", bevel=0.12)
    mb.box(-0.5, -3.7, 15.62, 0.5, -2.3, 15.72, "LampCool")
    mb.sphere((0, -3.0, 16.3), 0.9, "Snow", segs=10, rings=5, scale=(0.75, 1.0, 0.35), cut_below=0)
    return mb, [(-0.7, -0.7, 0, 0.7, 0.7, 16)]


@module("lights")
def k_WallLight():
    mb = MB()
    mb.box(-0.7, -0.6, 0, 0.7, 0.0, 0.6, "Trim", bevel=0.1)
    mb.box(-0.55, -0.62, 0.1, 0.55, -0.55, 0.45, "LampCool")
    return mb, None


@module("lights")
def k_FloodLight():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 1.0), 0.15, "Trim", segs=6)
    m = Matrix.Translation((0, 0, 1.4)) @ Matrix.Rotation(math.radians(-20), 4, 'X')
    sub = MB()
    sub.box(-1.0, -0.5, -0.6, 1.0, 0.5, 0.6, "Trim", bevel=0.1)
    sub.box(-0.85, -0.55, -0.45, 0.85, -0.48, 0.45, "LampCool")
    mb.add_mb(sub, m)
    return mb, None


@module("lights")
def k_Beacon():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 0.3), 0.35, "Trim", segs=10)
    mb.sphere((0, 0, 0.45), 0.3, "Beacon", segs=10, rings=6)
    return mb, None


@module("lights")
def k_Sign_Frostline():
    mb = MB()
    mb.box(-8, -0.3, 0, 8, 0.1, 2.6, "Trim", bevel=0.08)
    mb.box(-7.8, -0.35, 0.15, 7.8, -0.3, 2.45, "Accent")
    mb.text("FROSTLINE", 1.7, 0.08, "HazardDark", Matrix.Translation((0, -0.38, 1.3)))
    mb.pillow(-8, -0.3, 8, 0.1, 2.6, 0.3, overhang=0.1, res=0.5)
    return mb, None


@module("lights")
def k_Sign_Garage():
    mb = MB()
    mb.box(-3, -0.2, 0, 3, 0.1, 1.6, "Accent", bevel=0.06)
    mb.text("GARAGE", 0.9, 0.06, "HazardDark", Matrix.Translation((0, -0.24, 0.8)))
    return mb, None


@module("lights")
def k_Sign_Plate():
    mb = MB()
    mb.box(-1, -0.1, 0, 1, 0.05, 2, "Sign", bevel=0.04)
    mb.box(-0.85, -0.14, 0.15, 0.85, -0.1, 0.5, "Hazard")
    mb.text("!", 1.0, 0.05, "HazardDark", Matrix.Translation((0, -0.14, 1.25)))
    return mb, None


# ============================================================================ props
def _crate(mb, w, d, h, role="Wood", frame="Wood", snow=True, seed=0):
    mb.box(-w / 2, -d / 2, 0, w / 2, d / 2, h, role, bevel=0.08)
    e = 0.22
    for sx in (-1, 1):
        for sy in (-1, 1):
            xa, xb = sorted((sx * (w / 2 + 0.05), sx * (w / 2 - e)))
            ya, yb = sorted((sy * (d / 2 + 0.05), sy * (d / 2 - e)))
            mb.box(xa, ya, 0, xb, yb, h, frame)
    for z in (0.0, h - 0.3):
        mb.box(-w / 2 - 0.05, -d / 2 - 0.05, z, w / 2 + 0.05, d / 2 + 0.05, z + 0.3, frame, bevel=0.04)
    # diagonal brace on the front
    L = math.hypot(w, h) - 0.6
    ang = math.atan2(h, w)
    m = Matrix.Translation((0, -d / 2 - 0.04, h / 2)) @ Matrix.Rotation(-ang, 4, 'Y')
    sub = MB()
    sub.box(-L / 2, -0.06, -0.15, L / 2, 0.06, 0.15, frame)
    mb.add_mb(sub, m)
    if snow:
        mb.pillow(-w / 2, -d / 2, w / 2, d / 2, h, 0.7, overhang=0.25, res=0.5, seed=seed, lump=0.25)


@module("props")
def k_CrateWood_4():
    mb = MB()
    _crate(mb, 4, 4, 4, seed=1)
    return mb, None


@module("props")
def k_CrateWood_6x4():
    mb = MB()
    _crate(mb, 6, 4, 4, seed=2)
    return mb, None


@module("props")
def k_CrateWood_3():
    mb = MB()
    _crate(mb, 3, 3, 2.6, seed=3)
    return mb, None


@module("props")
def k_CrateMetal_4():
    mb = MB()
    mb.box(-2, -2, 0, 2, 2, 3.4, "PanelNavy", bevel=0.12)
    for z in (0.2, 3.0):
        mb.box(-2.05, -2.05, z, 2.05, 2.05, z + 0.25, "Trim", bevel=0.05)
    mb.box(-1.3, -2.1, 1.4, 1.3, -2.0, 2.2, "Accent")
    mb.pillow(-2, -2, 2, 2, 3.4, 0.7, overhang=0.2, res=0.5, seed=4)
    return mb, None


@module("props")
def k_Pallet():
    mb = MB()
    for y in (-1.6, 0, 1.6):
        mb.box(-2, y - 0.4, 0, 2, y + 0.4, 0.35, "Wood")
    for x in range(5):
        xx = -1.8 + x * 0.9
        mb.box(xx - 0.35, -2, 0.35, xx + 0.35, 2, 0.55, "Wood")
    return mb, None


@module("props")
def k_Barrel():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 3.2), 1.1, "BarrelBlue", segs=16)
    for z in (0.9, 2.2):
        mb.cyl((0, 0, z), (0, 0, z + 0.15), 1.16, "BarrelBlue", segs=16)
    mb.cyl((0, 0, 3.2), (0, 0, 3.3), 1.05, "Trim", segs=16)
    mb.cyl((0.5, 0.2, 3.3), (0.5, 0.2, 3.4), 0.18, "Metal", segs=8)
    mb.sphere((0, 0, 3.3), 1.05, "Snow", segs=14, rings=6, scale=(1.05, 1.05, 0.4), cut_below=0)
    return mb, [(-1.1, -1.1, 0, 1.1, 1.1, 3.3)]


@module("props")
def k_BarrelRed():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 3.2), 1.1, "BarrelRed", segs=16)
    for z in (0.9, 2.2):
        mb.cyl((0, 0, z), (0, 0, z + 0.15), 1.16, "BarrelRed", segs=16)
    mb.cyl((0, 0, 3.2), (0, 0, 3.3), 1.05, "Trim", segs=16)
    return mb, [(-1.1, -1.1, 0, 1.1, 1.1, 3.3)]


@module("props")
def k_BarrierYellow_8():
    mb = MB()
    pts = [(-4, 0, 0), (-4, 0, 3.0), (-3.6, 0, 3.4), (3.6, 0, 3.4), (4, 0, 3.0), (4, 0, 0)]
    mb.tube_path(pts, 0.2, "Accent", segs=8)
    mb.cyl((-4, 0, 1.6), (4, 0, 1.6), 0.16, "Accent", segs=8)
    for x in (-4, 4):
        mb.box(x - 0.4, -0.4, 0, x + 0.4, 0.4, 0.15, "Trim")
    return mb, [(-4.2, -0.3, 0, 4.2, 0.3, 3.5)]


@module("props")
def k_Bollard():
    mb = MB()
    mb.cyl((0, 0, 0), (0, 0, 3.5), 0.4, "Accent", segs=12)
    for z in (2.2, 2.9):
        mb.cyl((0, 0, z), (0, 0, z + 0.3), 0.42, "HazardDark", segs=12)
    mb.sphere((0, 0, 3.5), 0.4, "Snow", segs=10, rings=5, scale=(1.05, 1.05, 0.6), cut_below=0)
    return mb, None


@module("props")
def k_JerseyBarrier_8():
    mb = MB()
    prof = [(-1.0, 0), (1.0, 0), (1.0, 0.3), (0.45, 1.0), (0.3, 3.0), (-0.3, 3.0), (-0.45, 1.0), (-1.0, 0.3)]
    mb.poly_extrude(prof, -4, 4, "Concrete", plane='YZ', bevel=0.05)
    mb.box(-4, -0.42, 2.0, 4, -0.36, 2.6, "Hazard")
    mb.pillow(-3.9, -0.3, 3.9, 0.3, 3.0, 0.35, overhang=0.12, res=0.5)
    return mb, None


@module("props")
def k_CableReel():
    mb = MB()
    for x in (-1.1, 1.1):
        mb.cyl((x - 0.12, 0, 2.0), (x + 0.12, 0, 2.0), 2.0, "Wood", segs=18)
    mb.cyl((-1.0, 0, 2.0), (1.0, 0, 2.0), 1.4, "Rubber", segs=16)
    return mb, None


def _container(mb, role, label):
    L, W, Hc = 20.0, 8.0, 8.5
    mb.box(-L / 2, -W / 2, 0, L / 2, W / 2, Hc, role, bevel=0.1)
    # corrugation ribs on long sides
    n = 24
    for k in range(n):
        x = -L / 2 + 0.6 + k * (L - 1.2) / (n - 1)
        for s in (-1, 1):
            mb.box(x - 0.18, s * W / 2 - 0.12, 0.6, x + 0.18, s * W / 2 + 0.12, Hc - 0.6, role)
    # frame rails + corner castings
    for z in (0.0, Hc - 0.5):
        for s in (-1, 1):
            mb.box(-L / 2, s * W / 2 - 0.25, z, L / 2, s * W / 2 + 0.25, z + 0.5, "Trim")
    for sx in (-1, 1):
        for sy in (-1, 1):
            xa, xb = sorted((sx * (L / 2 + 0.05), sx * (L / 2 - 0.45)))
            ya, yb = sorted((sy * (W / 2 + 0.05), sy * (W / 2 - 0.45)))
            mb.box(xa, ya, 0, xb, yb, Hc, "Trim")
    # doors (+X end): lock rods
    for y in (-2.6, -1.0, 1.0, 2.6):
        mb.cyl((L / 2 + 0.12, y, 0.5), (L / 2 + 0.12, y, Hc - 0.5), 0.08, "Metal", segs=6)
    mb.text(label, 1.4, 0.05, "Sign", Matrix.Translation((-4, -W / 2 - 0.13, 6.4)))
    mb.pillow(-L / 2, -W / 2, L / 2, W / 2, Hc, 1.1, overhang=0.35, res=0.8, seed=hash(label) % 7, lump=0.25)


@module("props")
def k_Container_Blue():
    mb = MB()
    _container(mb, "PanelBlue", "FRL-0317")
    return mb, [(-10, -4, 0, 10, 4, 8.5)]


@module("props")
def k_Container_Navy():
    mb = MB()
    _container(mb, "PanelNavy", "FRL-1102")
    return mb, [(-10, -4, 0, 10, 4, 8.5)]


@module("props")
def k_Container_Rust():
    mb = MB()
    _container(mb, "BarrelRed", "NSK-9")
    return mb, [(-10, -4, 0, 10, 4, 8.5)]


@module("props")
def k_SnowVehicle():
    """Tracked snowcat (16 x 8 x 9), front toward -X, yellow plough."""
    mb = MB()
    # tracks
    for s in (-1, 1):
        y0 = s * 3.0
        mb.box(-7.0, y0 - 1.1, 0, 6.5, y0 + 1.1, 2.4, "Rubber", bevel=0.9, segs=3)
        for x in (-5, -2.5, 0, 2.5, 5):
            mb.cyl((x, y0 - 1.15, 1.2), (x, y0 + 1.15, 1.2), 0.9, "Trim", segs=12)
        mb.pillow(-6.4, y0 - 1.0, 6.0, y0 + 1.0, 2.4, 0.3, overhang=0.05, res=0.8, role="SnowDirty")
    # body + cab
    mb.box(-6.5, -2.4, 2.2, 6.0, 2.4, 4.8, "PanelLight", bevel=0.35, segs=2)
    mb.box(-6.0, -2.3, 4.8, 1.5, 2.3, 8.4, "PanelBlue", bevel=0.35, segs=2)
    mb.box(1.5, -2.3, 4.8, 6.0, 2.3, 6.8, "PanelNavy", bevel=0.3)
    # windows
    mb.box(-6.08, -1.9, 5.6, -5.9, 1.9, 7.7, "Glass")
    for s in (-1, 1):
        mb.box(-5.4, s * 2.32 - 0.05, 5.6, 0.8, s * 2.32 + 0.05, 7.7, "Glass")
    # plough
    pts = [(-0.0, 0.4), (0.9, 0.4), (1.3, 1.6), (1.0, 3.0), (0.4, 3.3)]
    pts = [(-p[0] - 7.0, p[1]) for p in pts][::-1]
    blade = [(-9.2, 0.3), (-8.4, 0.3), (-7.9, 1.4), (-8.1, 3.0), (-8.8, 3.4), (-9.0, 3.0), (-8.6, 1.7)]
    mb.poly_extrude([(p[0], p[1]) for p in blade], -4.2, 4.2, "Accent", plane='XZ')
    mb.box(-8.0, -1.4, 1.2, -6.4, 1.4, 1.8, "Trim")
    # light bar, beacon, roof rack
    mb.box(-5.5, -1.6, 8.4, -4.5, 1.6, 8.8, "Trim")
    for y in (-1.0, 0, 1.0):
        mb.box(-5.6, y - 0.3, 8.45, -5.5, y + 0.3, 8.75, "LampCool")
    mb.cyl((0.5, 0, 8.4), (0.5, 0, 8.8), 0.3, "Beacon", segs=10)
    mb.pillow(-5.2, -2.0, 1.2, 2.0, 8.4, 0.8, overhang=0.25, res=0.6, seed=3)
    mb.pillow(2.0, -2.2, 5.8, 2.2, 6.8, 0.6, overhang=0.2, res=0.6, seed=5)
    mb.text("FRL-03", 0.9, 0.05, "Trim", Matrix.Translation((3.5, -2.32, 3.5)))
    return mb, [(-9.2, -4.1, 0, 6.5, 4.1, 8.6)]


@module("props")
def k_FencePanel_8():
    mb = MB()
    for x in (-4, 4):
        mb.cyl((x, 0, 0), (x, 0, 8.5), 0.2, "Metal", segs=8)
        mb.sphere((x, 0, 8.55), 0.3, "Snow", segs=8, rings=4, cut_below=0)
    for z in (0.3, 8.0):
        mb.cyl((-4, 0, z), (4, 0, z), 0.08, "Metal", segs=6)
    mb.box(-4, -0.03, 0.3, 4, 0.03, 8.0, "Fence")
    # barbed top arms
    mb.cyl((-4, 0, 8.5), (-4, -0.9, 9.3), 0.05, "Metal", segs=4)
    mb.cyl((4, 0, 8.5), (4, -0.9, 9.3), 0.05, "Metal", segs=4)
    for z, y in ((8.8, -0.35), (9.15, -0.75)):
        mb.cyl((-4, y, z), (4, y, z), 0.03, "Metal", segs=3)
    return mb, [(-4, -0.2, 0, 4, 0.2, 8.5)]


@module("props")
def k_GuardBooth():
    mb = MB()
    mb.box(-5, -4, 0, 5, 4, 0.5, "Concrete", bevel=0.1)
    mb.box(-4.5, -3.5, 0.5, 4.5, 3.5, 3.5, "PanelBlue", bevel=0.1)
    for x0, x1 in ((-4.5, -3.8), (3.8, 4.5)):
        mb.box(x0, -3.5, 3.5, x1, 3.5, 7.5, "PanelBlue")
    mb.box(-4.5, 2.8, 3.5, 4.5, 3.5, 7.5, "PanelBlue")
    mb.box(-3.8, -3.3, 3.5, 3.8, 2.8, 7.4, "Glass")
    mb.box(-4.7, -3.7, 7.5, 4.7, 3.7, 8.5, "Trim", bevel=0.12)
    mb.box(-4.5, -3.55, 0.5, 4.5, -3.45, 1.4, "Hazard")
    mb.pillow(-4.7, -3.7, 4.7, 3.7, 8.5, 1.0, overhang=0.35, res=0.6, seed=6)
    mb.box(-1.0, -4.0, 6.8, 1.0, -3.6, 7.4, "LampCool")
    # barrier arm
    mb.box(5.2, -0.5, 0, 6.2, 0.5, 3.5, "Accent", bevel=0.1)
    for k in range(7):
        x0 = 6.2 + k * 2
        mb.box(x0, -0.15, 3.0, x0 + 2, 0.15, 3.4, "Accent" if k % 2 == 0 else "HazardDark")
    return mb, [(-5, -4, 0, 5, 4, 8.5), (5.2, -0.5, 0, 6.2, 0.5, 3.5)]


@module("props")
def k_OctagonHut():
    mb = MB()
    R = 8.0
    n = 8
    hh = 9.0
    for k in range(n):
        a0 = 2 * math.pi * (k + 0.5) / n
        a1 = 2 * math.pi * (k + 1.5) / n
        p0 = Vector((math.cos(a0) * R, math.sin(a0) * R, 0))
        p1 = Vector((math.cos(a1) * R, math.sin(a1) * R, 0))
        mid = (p0 + p1) / 2
        L = (p1 - p0).length
        ang = math.atan2(p1.y - p0.y, p1.x - p0.x)
        m = Matrix.Translation(mid) @ Matrix.Rotation(ang, 4, 'Z')
        sub = MB()
        sub.box(-L / 2, -0.5, 0, L / 2, 0.5, hh, "PanelNavy")
        for t in (-0.25, 0.25):
            sub.box(t * L - 0.08, 0.5, 0, t * L + 0.08, 0.58, hh, "Trim")
        sub.box(-L / 2, 0.45, 0, L / 2, 0.75, 1.4, "Trim")
        if k % 2 == 0 and k != 6:
            sub.box(-1.6, 0.52, 4.0, 1.6, 0.6, 6.6, "GlassLit" if k == 2 else "Glass")
            sub.box(-1.9, 0.5, 3.7, 1.9, 0.9, 4.0, "Trim")
        if k == 6:
            sub.box(-1.8, 0.5, 0, 1.8, 0.62, 7.2, "PanelLight")
            sub.box(-2.1, 0.5, 7.2, 2.1, 1.0, 7.6, "Trim")
        # flip so detail faces outward (+local y points outward after rotation with ang)
        mb.add_mb(sub, m @ Matrix.Rotation(math.radians(180), 4, 'Z') @ Matrix.Rotation(math.radians(180), 4, 'Z'))
    mb.cyl((0, 0, hh), (0, 0, hh + 0.8), R + 0.5, "Trim", segs=8)
    mb.cyl((0, 0, hh + 0.8), (0, 0, hh + 2.6), R, "PanelLight", segs=8, r1=R * 0.35)
    mb.cyl((0, 0, hh + 2.6), (0, 0, hh + 4.0), 0.9, "Metal", segs=10)
    mb.cyl((0, 0, hh + 4.0), (0, 0, hh + 4.4), 1.5, "Metal", segs=10, r1=0.6)
    mb.cyl((0, 0, hh + 0.9), (0, 0, hh + 3.0), R + 0.6, "Snow", segs=16, r1=R * 0.45)
    return mb, [(-R, -R, 0, R, R, hh + 2.6)]


# ============================================================================ interior
@module("interior")
def k_Console():
    mb = MB()
    mb.box(-3, -1.5, 0, 3, 1.2, 0.3, "Trim")
    mb.box(-3, -1.0, 0.3, 3, 1.5, 2.8, "Console", bevel=0.08)
    mb.poly_extrude([(-1.7, 2.6), (1.5, 2.6), (1.5, 3.4), (-1.3, 3.0)], -3, 3, "Console", plane='YZ')
    # sloped desk face with buttons/screen
    m = Matrix.Translation((0, -0.15, 3.25)) @ Matrix.Rotation(math.radians(9), 4, 'X')
    sub = MB()
    sub.box(-2.7, -1.3, -0.02, 2.7, 1.3, 0.04, "Trim")
    for k in range(8):
        sub.box(-2.4 + k * 0.6, -1.0, 0.04, -2.1 + k * 0.6, -0.6, 0.1, "Accent" if k % 3 == 0 else "ScreenGreen")
    sub.box(-1.2, -0.3, 0.04, 1.2, 0.9, 0.06, "Screen")
    mb.add_mb(sub, m)
    # upright twin monitors
    for x in (-1.5, 1.5):
        mb.box(x - 1.3, 1.0, 3.4, x + 1.3, 1.4, 5.3, "Console", bevel=0.08)
        mb.box(x - 1.15, 0.98, 3.55, x + 1.15, 1.0, 5.15, "Screen")
    mb.box(-3.05, -1.05, 1.0, 3.05, -0.95, 1.2, "Trim")
    return mb, [(-3, -1.5, 0, 3, 1.5, 5.3)]


@module("interior")
def k_Desk():
    mb = MB()
    mb.box(-4, -1.75, 3.0, 4, 1.75, 3.3, "WoodInt", bevel=0.06)
    for x in (-3.7, 3.7):
        for y in (-1.45, 1.45):
            mb.box(x - 0.15, y - 0.15, 0, x + 0.15, y + 0.15, 3.0, "Metal")
    mb.box(1.2, -1.5, 0.3, 3.6, 1.5, 3.0, "Console", bevel=0.05)
    for z in (0.9, 1.8, 2.6):
        mb.box(1.5, -1.56, z, 3.3, -1.5, z + 0.12, "Metal")
    mb.box(-2.0, 0.6, 3.3, 0.6, 1.2, 3.4, "Trim")
    mb.box(-1.7, 0.85, 3.4, -1.5, 1.05, 4.2, "Trim")
    mb.box(-2.7, 0.8, 4.2, -0.5, 1.0, 5.6, "Console")
    mb.box(-2.6, 0.78, 4.3, -0.6, 0.8, 5.5, "Screen")
    mb.box(-2.2, -0.6, 3.3, -0.4, 0.1, 3.38, "Trim")
    return mb, None


@module("interior")
def k_Workbench():
    mb = MB()
    mb.box(-5, -2, 3.1, 5, 2, 3.4, "WoodInt", bevel=0.06)
    mb.box(-4.8, -1.8, 0.8, 4.8, 1.8, 1.0, "WoodInt")
    for x in (-4.7, 4.7):
        for y in (-1.7, 1.7):
            mb.box(x - 0.18, y - 0.18, 0, x + 0.18, y + 0.18, 3.1, "Console")
    # clutter
    r = rng(21)
    for k in range(7):
        w = r.uniform(0.5, 1.4)
        d = r.uniform(0.4, 1.0)
        h = r.uniform(0.3, 1.1)
        x = -4.2 + k * 1.3 + r.uniform(-0.2, 0.2)
        y = r.uniform(-1.2, 1.0)
        role = r.choice(["Console", "Wood", "WoodInt", "Cloth"])
        mb.box(x - w / 2, y - d / 2, 3.4, x + w / 2, y + d / 2, 3.4 + h, role, bevel=0.05)
    mb.box(-3.5, -1.4, 1.0, -1.0, 1.2, 2.6, "Wood", bevel=0.05)
    mb.box(1.0, -1.2, 1.0, 3.6, 1.0, 2.0, "BarrelBlue", bevel=0.05)
    return mb, None


@module("interior")
def k_ShelfUnit():
    mb = MB()
    for x in (-3, 3):
        for y in (-0.9, 0.9):
            mb.box(x - 0.12, y - 0.12, 0, x + 0.12, y + 0.12, 9, "Metal")
    r = rng(5)
    for k, z in enumerate((0.4, 2.6, 4.8, 7.0, 8.8)):
        mb.box(-3.1, -1.0, z, 3.1, 1.0, z + 0.15, "WoodInt")
        if z < 8.5:
            x = -2.8
            while x < 2.5:
                w = r.uniform(0.6, 1.6)
                h = r.uniform(0.6, 1.8)
                role = r.choice(["Wood", "Console", "Metal", "Cloth", "WoodInt", "Wood"])
                if r.random() > 0.15:
                    mb.box(x, -0.8, z + 0.15, min(x + w, 2.9), r.uniform(0.2, 0.8), z + 0.15 + h, role, bevel=0.04)
                x += w + r.uniform(0.05, 0.4)
    mb.box(-3.1, 0.9, 0, 3.1, 1.0, 9, "Console")
    return mb, [(-3.1, -1.0, 0, 3.1, 1.0, 9)]


@module("interior")
def k_Locker():
    mb = MB()
    mb.box(-1, -1, 0, 1, 1, 7.5, "PanelLight", bevel=0.06)
    mb.box(-0.9, -1.05, 0.2, 0.9, -1.0, 7.3, "PanelBlue")
    for z in (6.2, 6.5, 6.8):
        mb.box(-0.6, -1.08, z, 0.6, -1.05, z + 0.12, "Trim")
    mb.box(0.55, -1.12, 3.5, 0.7, -1.05, 4.2, "Metal")
    return mb, None


@module("interior")
def k_Chair():
    mb = MB()
    mb.cyl((0, 0, 0.2), (0, 0, 2.0), 0.12, "Metal", segs=8)
    for a in range(5):
        t = 2 * math.pi * a / 5
        mb.cyl((0, 0, 0.25), (math.cos(t) * 1.0, math.sin(t) * 1.0, 0.15), 0.08, "Trim", segs=6)
    mb.box(-0.9, -0.9, 2.0, 0.9, 0.9, 2.4, "Cloth", bevel=0.15)
    mb.box(-0.85, 0.7, 2.4, 0.85, 0.95, 4.2, "Cloth", bevel=0.15)
    return mb, None


@module("interior")
def k_ServerRack():
    mb = MB()
    mb.box(-1.25, -1.5, 0, 1.25, 1.5, 8, "Console", bevel=0.08)
    for k in range(12):
        z = 0.6 + k * 0.6
        mb.box(-1.05, -1.56, z, 1.05, -1.5, z + 0.45, "Trim")
        mb.box(0.6, -1.6, z + 0.15, 0.75, -1.56, z + 0.3, "ScreenGreen" if k % 3 else "Screen")
    return mb, None


@module("interior")
def k_CeilingLight():
    mb = MB()
    mb.box(-3, -1, 0, 3, 1, 0.3, "BeamInt", bevel=0.05)
    mb.box(-2.8, -0.8, -0.02, 2.8, 0.8, 0.02, "Lamp")
    return mb, None


@module("interior")
def k_WallMonitor():
    mb = MB()
    mb.box(-2.5, -0.2, 0, 2.5, 0.0, 3, "Console", bevel=0.06)
    mb.box(-2.3, -0.22, 0.2, 2.3, -0.2, 2.8, "Screen")
    return mb, None


# ============================================================================ nature
def _pine(mb, height, radius, tiers, seed):
    r = rng(seed)
    trunk_h = height * 0.12
    mb.cyl((0, 0, -0.5), (0, 0, trunk_h + 1.0), radius * 0.09, "Bark", segs=8, r1=radius * 0.07)
    z = trunk_h
    th = (height - trunk_h) / (tiers * 0.72 + 0.3)
    segs = 14
    for k in range(tiers):
        t = k / max(1, tiers - 1)
        rad = radius * (1.0 - 0.78 * t) * r.uniform(0.92, 1.05)
        h = th * (1.05 - 0.25 * t)
        top = z + h
        _tier(mb, z, top, rad, segs, r, "Pine", droop=0.35 * h)
        # snow shelf on the upper part of the tier
        sz = z + h * 0.42
        _tier(mb, z + h * 0.30, top + 0.15, rad * 0.86, segs, r, "Snow", droop=0.22 * h, jag=0.16, lift=0.12)
        z = z + h * 0.62
    mb.cyl((0, 0, z + th * 0.05), (0, 0, z + th * 0.05 + 1.5), radius * 0.09, "Pine", segs=8, r1=0.02)


def _tier(mb, z0, z1, rad, segs, r, role, droop=0.5, jag=0.22, lift=0.0):
    """Drooping jagged cone: apex at z1, rim at z0 alternating radius; underside slightly concave."""
    import bmesh as _bm
    bm = _bm.new()
    apex = bm.verts.new((0, 0, z1))
    under = bm.verts.new((0, 0, z0 + (z1 - z0) * 0.28))
    rim = []
    off = r.uniform(0, 6.28)
    for i in range(segs * 2):
        a = off + math.pi * i / segs
        rr = rad * (1.0 if i % 2 == 0 else 1.0 - jag) * r.uniform(0.9, 1.08)
        zz = z0 - (droop if i % 2 == 0 else droop * 0.3) + lift * r.uniform(-1, 1) * 0.3
        rim.append(bm.verts.new((math.cos(a) * rr, math.sin(a) * rr, zz)))
    n = len(rim)
    for i in range(n):
        f = bm.faces.new((rim[i], rim[(i + 1) % n], apex))
        f.smooth = True
        g = bm.faces.new((rim[(i + 1) % n], rim[i], under))
        g.smooth = True
    mb._merge(bm, role)


@module("nature")
def k_Pine_S():
    mb = MB()
    _pine(mb, 16, 4.5, 5, 11)
    return mb, [(-0.6, -0.6, 0, 0.6, 0.6, 16)]


@module("nature")
def k_Pine_M():
    mb = MB()
    _pine(mb, 26, 6.5, 6, 23)
    return mb, [(-0.8, -0.8, 0, 0.8, 0.8, 26)]


@module("nature")
def k_Pine_L():
    mb = MB()
    _pine(mb, 38, 9.0, 7, 37)
    return mb, [(-1.0, -1.0, 0, 1.0, 1.0, 38)]


def _rock(mb, w, d, h, seed):
    import bmesh as _bm
    bm = _bm.new()
    _bm.ops.create_icosphere(bm, subdivisions=2, radius=1.0)
    for v in bm.verts:
        n = v.co.normalized()
        k = 1.0 + 0.28 * fbm(n.x * 1.7 + seed, n.y * 1.7, 3, seed) + 0.12 * (1 if n.z > 0.6 else 0)
        v.co = Vector((n.x * w / 2 * k, n.y * d / 2 * k, max(n.z * h * k, -0.5) + 0.0))
    for f in bm.faces:
        f.smooth = False
    mb._merge(bm, "Rock")
    mb.sphere((0, 0, h * 0.82), 1.0, "Snow", segs=12, rings=6, scale=(w * 0.38, d * 0.36, h * 0.28), cut_below=0)


@module("nature")
def k_Rock_M():
    mb = MB()
    _rock(mb, 10, 8, 6, 3.0)
    return mb, None


@module("nature")
def k_Rock_L():
    mb = MB()
    _rock(mb, 20, 14, 12, 7.0)
    return mb, None


def _drift(mb, L, D, Hd, seed):
    """Wind drift wedge lying along X, highest at y=+D/2 (against a wall at +Y), tapering to -Y."""
    def f(x, y):
        u = (y + D / 2) / D            # 0 at open edge, 1 at wall
        ex = 1.0 - (abs(x) / (L / 2)) ** 2.2
        ex = max(ex, 0.0)
        prof = (max(u, 0.0) ** 1.6)
        return -0.3 + Hd * prof * ex ** 0.6 * (1 + 0.12 * fbm(x * 0.2, y * 0.2, 2, seed))
    mb.heightfield(-L / 2, -D / 2, L / 2, D / 2, max(4, int(L / 1.2)), max(3, int(D / 1.2)), f, -0.4, "Snow")


@module("nature")
def k_SnowDrift_S():
    mb = MB()
    _drift(mb, 8, 5, 2, 1)
    return mb, None


@module("nature")
def k_SnowDrift_M():
    mb = MB()
    _drift(mb, 16, 8, 4, 2)
    return mb, None


@module("nature")
def k_SnowDrift_L():
    mb = MB()
    _drift(mb, 28, 12, 6, 3)
    return mb, None


@module("nature")
def k_IcicleRow_4():
    mb = MB()
    r = rng(13)
    x = -1.8
    while x < 1.9:
        L = r.uniform(0.6, 1.5)
        rad = r.uniform(0.1, 0.17)
        mb.cyl((x, 0, 0), (x, 0, -L), rad, "Ice", segs=5, r1=0.01)
        x += r.uniform(0.45, 0.8)
    return mb, None


@module("nature")
def k_SnowMound_4():
    mb = MB()
    mb.pillow(-2, -2, 2, 2, 0, 0.9, overhang=0.2, res=0.5, seed=9)
    return mb, None
