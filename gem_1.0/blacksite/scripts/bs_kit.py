"""Blacksite modular kit - every reusable asset of Map 01 (abandoned industrial HQ), built procedurally.

Conventions (shared by all gem maps): 1 BU = 1 stud, +Z up, front/exterior = -Y, origin bottom-center unless the
module says otherwise in MODULES[...]["origin"]:
    "eave"   roof pieces: z = 0 is the warehouse eave line (place at z = WH_EAVE)
    "top"    slabs / hanging fixtures: z = 0 is the top / attachment point
    "center" road curve: origin at the curve centre
Grids: warehouse bays 16 studs (walls 1 thick, outer face on y = 0, interior toward +Y), admin bays 12 studs,
storey 11, fences 10. Player scale: character 5 studs, doors 4 x 7.5, warehouse floor/dock at 4 studs.

Each builder takes a gemkit.core.Kit. Materials are bs_materials.MATERIALS keys.
"""

import math
import random

from mathutils import Vector

from bs_signs import sign_uv, sign_aspect

# ----------------------------------------------------------------------------------------------------------------------
# Dimensions
# ----------------------------------------------------------------------------------------------------------------------
BAY = 16.0
WH_FLOOR = 4.0          # warehouse floor / dock height
WH_CONC = 17.0          # top of the tilt-up concrete (olive cladding band 17..22, as on the reference)
WH_EAVE = 22.0
WH_RISE = 6.0           # ridge = eave + rise (span 48 -> pitch 14 deg)
WH_SPAN = 48.0
SLOPE = WH_RISE / (WH_SPAN / 2)
AD_BAY = 12.0
AD_STOREY = 11.0
AD_PLINTH = 2.4
FENCE = 10.0


def _sub_rect(r, hole):
    x0, x1, z0, z1 = r
    hx0, hx1, hz0, hz1 = hole
    if hx0 >= x1 or hx1 <= x0 or hz0 >= z1 or hz1 <= z0:
        return [r]
    out = []
    if x0 < hx0:
        out.append((x0, hx0, z0, z1))
    if hx1 < x1:
        out.append((hx1, x1, z0, z1))
    mx0, mx1 = max(x0, hx0), min(x1, hx1)
    if z0 < hz0:
        out.append((mx0, mx1, z0, hz0))
    if hz1 < z1:
        out.append((mx0, mx1, hz1, z1))
    return out


def _sub_all(rects, holes):
    for h in holes:
        nxt = []
        for r in rects:
            nxt += _sub_rect(r, h)
        rects = nxt
    return [r for r in rects if r[1] - r[0] > 1e-3 and r[3] - r[2] > 1e-3]


def wall_rects(k, role, rect, y0, y1, holes=(), bevel=0.05):
    for x0, x1, z0, z1 in _sub_all([rect], holes):
        k.box(role, (x0, x1), (y0, y1), (z0, z1), bevel=bevel)


def sign_plate(k, name, cx, cz, height, y=0.0, depth=0.08, backing="Galvanized"):
    """Wall sign facing -Y whose back sits on plane y. Width from the atlas cell aspect."""
    w = height * sign_aspect(name)
    k.box(backing, (cx - w / 2, cx + w / 2), (y - depth, y), (cz - height / 2, cz + height / 2), bevel=0.015)
    k.panel_y("Signs", (cx - w / 2 + 0.03, cx + w / 2 - 0.03), (cz - height / 2 + 0.03, cz + height / 2 - 0.03),
              y - depth - 0.006, sign_uv(name))


def window_glazed(k, x0, x1, z0, z1, y_face=0.0, depth=1.0, mullions=2, frame="DarkMetal", sill="ConcreteWall",
                  broken=False):
    """Glazing + frame inside an opening (x0..x1, z0..z1) of a wall whose exterior face is y_face."""
    t = 0.18
    yg = y_face + depth * 0.4
    k.box(frame, (x0, x1), (yg - 0.12, yg + 0.12), (z0, z0 + t))
    k.box(frame, (x0, x1), (yg - 0.12, yg + 0.12), (z1 - t, z1))
    k.box(frame, (x0, x0 + t), (yg - 0.12, yg + 0.12), (z0, z1))
    k.box(frame, (x1 - t, x1), (yg - 0.12, yg + 0.12), (z0, z1))
    n = mullions + 1
    for i in range(1, n):
        x = x0 + (x1 - x0) * i / n
        k.box(frame, (x - t / 2, x + t / 2), (yg - 0.1, yg + 0.1), (z0, z1))
    panes = [(x0 + (x1 - x0) * i / n, x0 + (x1 - x0) * (i + 1) / n) for i in range(n)]
    for i, (a, b) in enumerate(panes):
        if broken and i % 2 == 1:
            # smashed pane: an empty dark opening with small jagged slivers still held by the frame corners
            h = z1 - z0
            k.prism("Glass", [(a + t / 2, z0 + t), (a + t / 2 + (b - a) * 0.28, z0 + t), (a + t / 2, z0 + t + h * 0.22)],
                    "y", yg - 0.03, yg + 0.03)
            k.prism("Glass", [(b - t / 2, z1 - t), (b - t / 2 - (b - a) * 0.22, z1 - t), (b - t / 2, z1 - t - h * 0.3)],
                    "y", yg - 0.03, yg + 0.03)
            continue
        k.box("Glass", (a + t / 2, b - t / 2), (yg - 0.03, yg + 0.03), (z0 + t, z1 - t))
    if sill:
        k.box(sill, (x0 - 0.3, x1 + 0.3), (y_face - 0.35, y_face + depth * 0.4), (z0 - 0.3, z0), bevel=0.05)


# ======================================================================================================================
# WAREHOUSE
# ======================================================================================================================
def _wh_bay(k, holes=(), clad_holes=None):
    """Common 16-stud warehouse wall bay: two tilt-up concrete panels (0..14) with a V-joint, olive corrugated
    cladding (14..22), flashing, gutter, and a steel pilaster on the bay's left edge (x = -8)."""
    clad_holes = holes if clad_holes is None else clad_holes
    # concrete panels with a joint at x = 0
    for x0, x1 in ((-8.0, -0.07), (0.07, 8.0)):
        wall_rects(k, "ConcreteWall", (x0, x1, 0.0, WH_CONC), 0.0, 1.0, holes, bevel=0.06)
    wall_rects(k, "ConcreteWall", (-0.07, 0.07, 0.0, WH_CONC), 0.25, 1.0, holes, bevel=0)
    # cladding band, slightly proud of the concrete
    wall_rects(k, "OliveCladding", (-8.0, 8.0, WH_CONC, WH_EAVE - 0.6), -0.2, 0.7, clad_holes, bevel=0)
    # flashing between concrete and cladding
    k.box("OliveMetal", (-8, 8), (-0.42, 0.05), (WH_CONC - 0.25, WH_CONC + 0.12), bevel=0.04)
    # eave gutter + fascia
    k.box("OliveMetal", (-8, 8), (-0.9, 0.7), (WH_EAVE - 0.9, WH_EAVE), bevel=0.06)
    k.box("DarkMetal", (-8, 8), (-0.8, -0.2), (WH_EAVE - 0.02, WH_EAVE + 0.05))
    # pilaster (structural column expressed on the facade)
    k.box("OliveMetal", (-8.55, -7.45), (-0.75, 0.2), (0.0, WH_EAVE - 0.9), bevel=0.08)
    k.box("OliveMetal", (-8.75, -7.25), (-0.95, 0.2), (0.0, 0.45), bevel=0.05)          # base plate
    # interior: wall girt at cladding line
    k.box("DarkMetal", (-8, 8), (1.0, 1.4), (WH_CONC - 0.4, WH_CONC + 0.4))


def _rollup(k, x0, x1, z0, z1, open_=False):
    """Roll-up door in an opening, exterior frame, shutter (closed) or rolled coil (open), hood inside."""
    f = 0.45
    k.box("OliveMetal", (x0 - f, x0), (-0.35, 1.0), (z0, z1 + f), bevel=0.04)
    k.box("OliveMetal", (x1, x1 + f), (-0.35, 1.0), (z0, z1 + f), bevel=0.04)
    k.box("OliveMetal", (x0 - f, x1 + f), (-0.35, 1.0), (z1, z1 + f), bevel=0.04)
    k.box("DarkMetal", (x0 - 0.15, x0 + 0.1), (1.0, 1.5), (z0, z1))     # guide rails inside
    k.box("DarkMetal", (x1 - 0.1, x1 + 0.15), (1.0, 1.5), (z0, z1))
    k.box("OliveMetal", (x0 - 0.4, x1 + 0.4), (1.0, 2.6), (z1 + 0.1, z1 + 1.8), bevel=0.08)   # hood
    if open_:
        k.cyl("Shutter", ((x0 + x1) / 2, 1.8, z1 + 0.9), "x", 0.7, x1 - x0 - 0.2, seg=12)
        k.box("DarkMetal", (x0, x1), (1.1, 1.4), (z1 - 0.35, z1))
    else:
        # slatted steel curtain (its own material: horizontal ribs in the normal map), bottom bar, handle, lock
        k.box("Shutter", (x0, x1), (1.0, 1.3), (z0 + 0.3, z1))
        k.box("DarkMetal", (x0, x1), (0.95, 1.35), (z0, z0 + 0.3))
        k.box("DarkMetal", (-0.6 + (x0 + x1) / 2, 0.6 + (x0 + x1) / 2), (0.85, 1.0), (z0 + 0.9, z0 + 1.1))
        k.box("Galvanized", (x1 - 1.1, x1 - 0.7), (0.88, 1.0), (z0 + 0.35, z0 + 0.75))


def wh_bay_solid(k):
    _wh_bay(k)
    k.col_box((-8, 8), (0, 1), (0, WH_EAVE))


def wh_bay_window(k):
    holes = [(-6.0, -1.5, 9.0, 12.4), (1.5, 6.0, 9.0, 12.4)]
    _wh_bay(k, holes)
    for x0, x1, z0, z1 in holes:
        window_glazed(k, x0, x1, z0, z1, 0.0, 1.0, mullions=2, broken=(x0 > 0))
    k.col_box((-8, 8), (0, 1), (0, WH_EAVE))


def _wh_dock_bay(k, open_):
    hole = (-5.0, 5.0, WH_FLOOR, 16.0)
    _wh_bay(k, [hole])
    _rollup(k, -5.0, 5.0, WH_FLOOR, 16.0, open_=open_)
    # bumpers' backing plate and dock seal pads around the door
    k.box("Rubber", (-6.2, -5.45), (-0.6, 0.0), (WH_FLOOR, 14.0), bevel=0.1)
    k.box("Rubber", (5.45, 6.2), (-0.6, 0.0), (WH_FLOOR, 14.0), bevel=0.1)
    k.box("Rubber", (-6.2, 6.2), (-0.7, 0.0), (16.5, 17.5), bevel=0.1)
    if open_:
        k.col_box((-8, -5), (0, 1), (0, WH_EAVE))
        k.col_box((5, 8), (0, 1), (0, WH_EAVE))
        k.col_box((-5, 5), (0, 1), (16, WH_EAVE))
        k.col_box((-5, 5), (0, 1), (0, WH_FLOOR))
    else:
        k.col_box((-8, 8), (0, 1), (0, WH_EAVE))


def wh_bay_dock(k):
    _wh_dock_bay(k, False)


def wh_bay_dock_open(k):
    _wh_dock_bay(k, True)


def wh_bay_drive(k):
    """Ground-level drive-in door (open) with a concrete ramp up to the 4-stud floor inside."""
    hole = (-6.0, 6.0, 0.0, 15.0)
    _wh_bay(k, [hole])
    _rollup(k, -6.0, 6.0, 0.0, 15.0, open_=True)
    # bollards guarding the jambs
    for x in (-7.1, 7.1):
        k.cyl("PaintYellow", (x, -0.9, 2.0), "z", 0.4, 4.0, seg=12)
        k.cyl("PaintYellow", (x, -0.9, 4.05), "z", 0.3, 0.1, seg=12)
    # ramp inside: from z=0 at the door to the floor (4) over 12 studs
    k.prism("ConcreteFloor", [(0.0, 0.0), (12.5, WH_FLOOR), (12.5, 0.0)], "x", -6, 6)
    k.box("Hazard", (-6, 6), (0.0, 0.6), (0.0, 0.03))
    k.col_box((-8, -6), (0, 1), (0, WH_EAVE))
    k.col_box((6, 8), (0, 1), (0, WH_EAVE))
    k.col_box((-6, 6), (0, 1), (15, WH_EAVE))
    k.col_hexa([(-6, 0, 0), (6, 0, 0), (6, 12.5, 0), (-6, 12.5, 0),
                (-6, 0, 0.05), (6, 0, 0.05), (6, 12.5, WH_FLOOR), (-6, 12.5, WH_FLOOR)])


def wh_bay_door(k):
    """Personnel door at floor level (open, swung in) with a stoop and steps down along -X, canopy and lamp."""
    hole = (2.0, 6.0, WH_FLOOR, WH_FLOOR + 7.5)
    _wh_bay(k, [hole])
    x0, x1, z0, z1 = hole
    k.box("DarkMetal", (x0 - 0.3, x0), (-0.2, 1.0), (z0, z1 + 0.3))
    k.box("DarkMetal", (x1, x1 + 0.3), (-0.2, 1.0), (z0, z1 + 0.3))
    k.box("DarkMetal", (x0 - 0.3, x1 + 0.3), (-0.2, 1.0), (z1, z1 + 0.3))
    # door leaf swung open 100 deg into the building
    with k.xf(loc=(x0 + 0.05, 1.0, z0), rot_z=100):
        k.box("OliveMetal", (0.0, 3.9), (0.0, 0.18), (0.02, 7.4), bevel=0.03)
        k.box("Glass", (1.0, 2.9), (-0.02, 0.2), (4.6, 6.6))
        k.cyl("Galvanized", (3.5, -0.25, 3.8), "z", 0.06, 0.6, seg=8)
    # stoop: landing at door level, steps descending toward -X
    k.box("ConcreteWall", (0.5, 7.5), (-5.0, 0.0), (0.0, WH_FLOOR), bevel=0.06)
    k.box("ConcreteGround", (0.5, 7.5), (-5.0, 0.0), (WH_FLOOR - 0.05, WH_FLOOR))
    steps = 6
    rise = WH_FLOOR / steps
    for i in range(steps):
        xs = 0.5 - (steps - i) * 1.0
        k.box("ConcreteWall", (xs, xs + 1.0), (-5.0, -1.0), (0.0, rise * (i + 1)), bevel=0.04)
    # handrail along the open (-Y) edge
    for x in (-5.4, 0.6, 7.3):
        z = WH_FLOOR if x > 0 else rise
        k.cyl("Galvanized", (x, -4.8, z + 1.75), "z", 0.1, 3.5, seg=8)
    k.cyl_between("Galvanized", (-5.4, -4.8, rise + 3.4), (0.6, -4.8, WH_FLOOR + 3.4), 0.09)
    k.cyl_between("Galvanized", (0.6, -4.8, WH_FLOOR + 3.4), (7.3, -4.8, WH_FLOOR + 3.4), 0.09)
    # canopy + lamp
    k.box("OliveMetal", (1.0, 7.0), (-2.6, 0.0), (z1 + 1.2, z1 + 1.6), bevel=0.05)
    k.beam_between("DarkMetal", (1.4, -2.4, z1 + 1.2), (1.4, 0.0, z1 - 1.0), 0.15, 0.15)
    k.beam_between("DarkMetal", (6.6, -2.4, z1 + 1.2), (6.6, 0.0, z1 - 1.0), 0.15, 0.15)
    k.box("DarkMetal", (3.4, 4.6), (-1.0, -0.1), (z1 + 0.7, z1 + 1.2))
    k.box("LampWarm", (3.5, 4.5), (-0.95, -0.15), (z1 + 0.65, z1 + 0.7))
    k.anchor("light", (4.0, -0.6, z1 + 0.5), kind="spot", color=(255, 210, 150), brightness=2.5, range=20,
             angle=110, face="down")
    sign_plate(k, "FireExit", 4.0, z1 + 2.6, 1.4, y=-0.2)
    k.col_box((-8, 2), (0, 1), (0, WH_EAVE))
    k.col_box((6, 8), (0, 1), (0, WH_EAVE))
    k.col_box((2, 6), (0, 1), (z1, WH_EAVE))
    k.col_box((0.5, 7.5), (-5.0, 0.0), (0.0, WH_FLOOR))
    for i in range(steps):
        xs = 0.5 - (steps - i) * 1.0
        k.col_box((xs, xs + 1.0), (-5.0, -1.0), (0.0, rise * (i + 1)))


def wh_corner(k):
    k.box("OliveMetal", (-0.85, 0.85), (-0.85, 0.85), (0.0, WH_EAVE), bevel=0.1)
    k.box("OliveMetal", (-1.0, 1.0), (-1.0, 1.0), (0.0, 0.5), bevel=0.06)
    k.box("OliveMetal", (-1.0, 1.0), (-1.0, 1.0), (WH_EAVE - 0.9, WH_EAVE), bevel=0.06)
    k.col_box((-0.85, 0.85), (-0.85, 0.85), (0, WH_EAVE))


def wh_gable_top(k):
    """Triangular gable infill above the eave (place at z = WH_EAVE), span 48 along X; vent louvre + barge."""
    h = WH_RISE
    half = WH_SPAN / 2
    k.prism("OliveCladding", [(-half, 0.0), (half, 0.0), (0.0, h)], "y", -0.2, 0.7)
    for s in (-1, 1):
        k.beam_between("OliveMetal", (s * (half + 1.0), -0.5, -0.25), (0.0, -0.5, h + 0.12), 0.9, 0.5,
                       up=(0, -1, 0))
    # louvred vent near the apex
    k.box("DarkMetal", (-2.0, 2.0), (-0.45, 0.1), (h - 4.2, h - 1.9), bevel=0.05)
    for i in range(5):
        z = h - 4.0 + i * 0.42
        k.box("OliveMetal", (-1.8, 1.8), (-0.65, -0.3), (z, z + 0.18))
    k.col_hexa([(-half, 0, 0), (half, 0, 0), (half, 0.7, 0), (-half, 0.7, 0),
                (-0.5, 0, h), (0.5, 0, h), (0.5, 0.7, h), (-0.5, 0.7, h)])


def _roof_z(y):
    """Underside of the roof sheet (y in -25..0), relative to the eave."""
    return WH_RISE + SLOPE * y


def _wh_roof(k, barge=0):
    t = 0.3
    k.prism("RoofSheet", [(-25.0, _roof_z(-25.0)), (0.0, WH_RISE), (0.0, WH_RISE + t),
                          (-25.0, _roof_z(-25.0) + t)], "x", -8, 8)
    # skylight: a raised fiberglass panel mid-slope
    ya, yb = -17.0, -10.0
    for x0, x1 in ((-3.2, 3.2),):
        za, zb = _roof_z(ya) + t, _roof_z(yb) + t
        k.hexa("OliveMetal", [(x0, ya, za - 0.05), (x1, ya, za - 0.05), (x1, yb, zb - 0.05), (x0, yb, zb - 0.05),
                              (x0, ya, za + 0.25), (x1, ya, za + 0.25), (x1, yb, zb + 0.25), (x0, yb, zb + 0.25)])
        k.hexa("Fiberglass", [(x0 + 0.3, ya + 0.3, za + 0.2), (x1 - 0.3, ya + 0.3, za + 0.2),
                              (x1 - 0.3, yb - 0.3, zb + 0.2), (x0 + 0.3, yb - 0.3, zb + 0.2),
                              (x0 + 0.3, ya + 0.3, za + 0.32), (x1 - 0.3, ya + 0.3, za + 0.32),
                              (x1 - 0.3, yb - 0.3, zb + 0.32), (x0 + 0.3, yb - 0.3, zb + 0.32)])
    # purlins under the sheet
    for yc in (-21.0, -15.0, -9.0, -3.0):
        z = _roof_z(yc)
        k.box("DarkMetal", (-8, 8), (yc - 0.25, yc + 0.25), (z - 0.9, z - 0.02))
    if barge:
        x0 = -8.0 if barge < 0 else 7.6
        k.hexa("OliveMetal", [(x0, -25.4, _roof_z(-25.4) - 0.4), (x0 + 0.4, -25.4, _roof_z(-25.4) - 0.4),
                              (x0 + 0.4, 0.0, WH_RISE - 0.4), (x0, 0.0, WH_RISE - 0.4),
                              (x0, -25.4, _roof_z(-25.4) + t + 0.15), (x0 + 0.4, -25.4, _roof_z(-25.4) + t + 0.15),
                              (x0 + 0.4, 0.0, WH_RISE + t + 0.15), (x0, 0.0, WH_RISE + t + 0.15)])
    k.col_hexa([(-8, -25, _roof_z(-25)), (8, -25, _roof_z(-25)), (8, 0, WH_RISE), (-8, 0, WH_RISE),
                (-8, -25, _roof_z(-25) + t), (8, -25, _roof_z(-25) + t), (8, 0, WH_RISE + t),
                (-8, 0, WH_RISE + t)])


def wh_roof(k):
    _wh_roof(k, 0)


def wh_roof_end_l(k):
    _wh_roof(k, -1)


def wh_roof_end_r(k):
    _wh_roof(k, +1)


def wh_ridge(k):
    r = WH_RISE + 0.3
    k.prism("OliveMetal", [(-1.3, r - 1.3 * SLOPE), (-1.3, r - 1.3 * SLOPE + 0.18), (0.0, r + 0.22),
                           (1.3, r - 1.3 * SLOPE + 0.18), (1.3, r - 1.3 * SLOPE), (0.0, r + 0.04)], "x", -8, 8)
    # roof ventilator on the ridge
    k.lathe("Galvanized", 0.0, 0.0, [(0.0, 0.0), (0.7, 0.0), (0.7, 0.9), (1.0, 1.0), (1.0, 1.6), (0.6, 2.0),
                                      (0.0, 2.05)], seg=12, z0=r)


def wh_truss(k):
    """Roof truss at a bay line (z = 0 at the eave; spans the 46-stud interior along Y)."""
    half = WH_SPAN / 2 - 1.0
    zt = -1.6  # bottom chord
    for s in (-1, 1):
        y0 = s * half
        k.beam_between("DarkMetal", (0, y0, _roof_z(-half) - 1.4), (0, 0.0, WH_RISE - 1.4), 0.5, 0.9)
        for f in (0.2, 0.45, 0.7):
            y = y0 * (1 - f)
            ztop = _roof_z(-abs(y)) - 1.4
            k.beam_between("DarkMetal", (0, y, zt + 0.3), (0, y * 0.88, ztop), 0.25, 0.25)
    k.box("DarkMetal", (-0.25, 0.25), (-half, half), (zt - 0.35, zt + 0.35))
    k.box("DarkMetal", (-0.25, 0.25), (-0.25, 0.25), (zt, WH_RISE - 1.4))
    # knee braces down to the wall pilasters
    for s in (-1, 1):
        k.beam_between("DarkMetal", (0, s * half, -4.0), (0, s * (half - 3.5), zt), 0.3, 0.3)


def wh_column(k):
    """Interior steel column (floor to truss), I-section with base plate; place at z = WH_FLOOR."""
    h = WH_EAVE - WH_FLOOR - 1.95
    k.box("DarkMetal", (-0.75, 0.75), (-0.55, -0.35), (0.3, h), bevel=0.03)
    k.box("DarkMetal", (-0.75, 0.75), (0.35, 0.55), (0.3, h), bevel=0.03)
    k.box("DarkMetal", (-0.12, 0.12), (-0.35, 0.35), (0.3, h))
    k.box("DarkMetal", (-1.1, 1.1), (-0.9, 0.9), (0.0, 0.3), bevel=0.04)          # base plate
    for x in (-0.95, 0.95):                                                          # anchor bolts
        for y in (-0.7, 0.7):
            k.cyl("Galvanized", (x, y, 0.38), "z", 0.06, 0.16, seg=6)
    k.box("DarkMetal", (-0.85, 0.85), (-0.65, 0.65), (h - 0.25, h))                # cap plate under the truss
    k.col_box((-0.75, 0.75), (-0.55, 0.55), (0, h))


def wh_floor(k):
    """Interior floor slab for one bay: 16 x 46, top at 4."""
    k.box("ConcreteFloor", (-8, 8), (-23, 23), (WH_FLOOR - 0.1, WH_FLOOR))
    k.box("ConcreteWall", (-8, 8), (-23, 23), (0.0, WH_FLOOR - 0.1))
    k.col_box((-8, 8), (-23, 23), (0, WH_FLOOR))


def wh_dock(k):
    """Loading dock platform 16 x 8 x 4 in front of a wall (wall face at y = 0, platform toward -Y)."""
    d = 8.0
    k.box("ConcreteGround", (-8, 8), (-d, 0.0), (WH_FLOOR - 0.45, WH_FLOOR))
    for x0, x1 in ((-8.0, -5.5), (-1.25, 1.25), (5.5, 8.0)):
        k.box("ConcreteWall", (x0, x1), (-d, 0.0), (0.0, WH_FLOOR - 0.45))
    k.box("Debris", (-5.5, 5.5), (-1.2, 0.0), (0.0, WH_FLOOR - 0.45))      # dark pit back wall
    k.box("ConcreteGround", (-5.5, 5.5), (-d, 0.0), (0.0, 0.05))
    k.box("DarkMetal", (-8, 8), (-d - 0.12, -d + 0.2), (WH_FLOOR - 0.6, WH_FLOOR + 0.02))
    k.box("Hazard", (-8, 8), (-d + 0.2, -d + 0.8), (WH_FLOOR, WH_FLOOR + 0.02))
    for x in (-3.4, 3.4):
        k.box("Rubber", (x - 0.6, x + 0.6), (-d - 0.7, -d - 0.12), (WH_FLOOR - 2.2, WH_FLOOR - 0.6), bevel=0.12)
    k.col_box((-8, 8), (-d, 0), (0, WH_FLOOR))


def wh_dock_steps(k):
    """Concrete steps up to the dock (4 studs); bottom step toward -Y, top meets the dock at y = 0."""
    steps, run = 6, 1.0
    rise = WH_FLOOR / steps
    for i in range(steps):
        y0 = -steps * run + i * run
        k.box("ConcreteWall", (-2.2, 2.2), (y0, 0.0), (0.0, rise * (i + 1)), bevel=0.04)
        k.box("Hazard", (-2.2, 2.2), (y0, y0 + 0.25), (rise * (i + 1), rise * (i + 1) + 0.02))
    for x in (-2.0, 2.0):
        k.cyl("Galvanized", (x, -5.6, rise + 1.75), "z", 0.1, 3.5, seg=8)
        k.cyl("Galvanized", (x, -0.3, WH_FLOOR + 1.75), "z", 0.1, 3.5, seg=8)
        k.cyl_between("Galvanized", (x, -5.6, rise + 3.4), (x, -0.3, WH_FLOOR + 3.4), 0.09)
        k.cyl_between("Galvanized", (x, -5.6, rise + 1.8), (x, -0.3, WH_FLOOR + 1.8), 0.06)
    for i in range(steps):
        y0 = -steps * run + i * run
        k.col_box((-2.2, 2.2), (y0, y0 + run), (0, rise * (i + 1)))


# ======================================================================================================================
# ADMIN BUILDING (frame + infill, 12-stud bays, 11-stud storeys)
# ======================================================================================================================
def _ad_bay(k, holes=()):
    k.box("OliveMetal", (-6.7, -5.3), (-0.6, 0.95), (0.0, AD_STOREY), bevel=0.06)          # column
    k.box("OliveMetal", (-6.0, 6.0), (-0.45, 0.95), (AD_STOREY - 1.4, AD_STOREY), bevel=0.06)  # floor band
    wall_rects(k, "ConcreteWall", (-5.3, 5.3, 0.0, AD_STOREY - 1.4), 0.0, 0.8, holes, bevel=0.04)
    wall_rects(k, "Plaster", (-5.3, 5.3, 0.0, AD_STOREY - 1.4), 0.8, 0.95, holes, bevel=0)
    k.box("ConcreteWall", (-6.0, 6.0), (-0.25, 0.0), (0.0, 0.35))                            # base course


def ad_bay_solid(k):
    _ad_bay(k)
    # downpipe and a wall-mounted condenser to break up the blank panel
    k.cyl("DarkMetal", (4.4, -0.35, AD_STOREY / 2 - 0.2), "z", 0.22, AD_STOREY - 0.4, seg=8)
    k.col_box((-6.7, 6), (-0.6, 0.95), (0, AD_STOREY))


def ad_bay_window(k, broken=False, boarded=False):
    hole = (-5.0, 5.0, 3.2, 8.2)
    _ad_bay(k, [hole])
    window_glazed(k, *hole, y_face=0.0, depth=0.95, mullions=4, sill="OliveMetal", broken=broken)
    if boarded:
        rnd = random.Random(7)
        for i in range(4):
            z = 3.8 + i * 1.15
            a = rnd.uniform(-6, 6)
            with k.xf(loc=(0.0, -0.15, z), rot_y=a):
                k.box("Wood", (-3.8 + rnd.uniform(-0.4, 0.4), 3.8), (-0.12, 0.0), (-0.4, 0.4), bevel=0.03)
    k.col_box((-6.7, 6), (-0.6, 0.95), (0, AD_STOREY))


def ad_bay_window_broken(k):
    ad_bay_window(k, broken=True)


def ad_bay_window_boarded(k):
    ad_bay_window(k, boarded=True)


def ad_bay_entrance(k):
    """Glass double doors + sidelights, canopy with the site sign, lamp."""
    hole = (-4.0, 4.0, 0.0, 8.0)
    _ad_bay(k, [hole])
    x0, x1, z0, z1 = hole
    y = 0.35
    k.box("DarkMetal", (x0, x1), (y - 0.15, y + 0.15), (z1 - 0.3, z1))
    for x in (x0, -2.5, -0.05, 0.05, 2.5, x1 - 0.25):
        k.box("DarkMetal", (x, x + 0.25), (y - 0.15, y + 0.15), (z0, z1))
    k.box("DarkMetal", (x0, x1), (y - 0.15, y + 0.15), (7.4, 7.65))
    for a, b in ((x0 + 0.25, -2.5), (2.75, x1 - 0.25)):
        k.box("Glass", (a, b), (y - 0.03, y + 0.03), (0.3, 7.4))
    # door leaves: left closed, right ajar
    k.box("Glass", (-2.25, -0.05), (y - 0.03, y + 0.03), (0.2, 7.4))
    k.cyl("Galvanized", (-0.5, y - 0.3, 3.8), "z", 0.06, 1.6, seg=8)
    with k.xf(loc=(2.5, y, 0.0), rot_z=-65):
        k.box("DarkMetal", (-2.45, 0.0), (-0.08, 0.08), (0.1, 7.4))
        k.box("Glass", (-2.25, -0.2), (-0.03, 0.03), (0.3, 7.2))
    # canopy
    k.box("OliveMetal", (-5.0, 5.0), (-4.5, 0.0), (8.6, 9.3), bevel=0.06)
    k.box("DarkMetal", (-4.8, 4.8), (-4.3, -0.2), (8.5, 8.6))
    sign_plate(k, "Blacksite", 0.0, 8.95, 0.6, y=-4.5, depth=0.02, backing="OliveMetal")
    for x in (-2.5, 2.5):
        k.box("LampWarm", (x - 0.4, x + 0.4), (-2.6, -1.8), (8.42, 8.5))
        k.anchor("light", (x, -2.2, 8.2), kind="spot", color=(255, 226, 192), brightness=2.0, range=18,
                 angle=120, face="down")
    k.col_box((-6.7, -4), (-0.6, 0.95), (0, AD_STOREY))
    k.col_box((4, 6), (-0.6, 0.95), (0, AD_STOREY))
    k.col_box((-4, 4), (-0.6, 0.95), (8, AD_STOREY))
    k.col_box((-5, 5), (-4.5, 0), (8.6, 9.3))


def ad_bay_shutter(k):
    hole = (-4.0, 4.0, 0.0, 8.0)
    _ad_bay(k, [hole])
    _rollup(k, -4.0, 4.0, 0.0, 8.0, open_=False)
    k.col_box((-6.7, 6), (-0.6, 0.95), (0, AD_STOREY))


def ad_corner(k):
    k.box("OliveMetal", (-0.95, 0.95), (-0.95, 0.95), (0.0, AD_STOREY), bevel=0.08)
    k.col_box((-0.95, 0.95), (-0.95, 0.95), (0, AD_STOREY))


def ad_parapet(k):
    k.box("OliveMetal", (-6.0, 6.0), (-0.6, 0.95), (0.0, 2.2), bevel=0.05)
    k.box("Galvanized", (-6.0, 6.0), (-0.75, 1.1), (2.2, 2.45), bevel=0.04)
    k.col_box((-6, 6), (-0.6, 0.95), (0, 2.45))


def ad_parapet_corner(k):
    k.box("OliveMetal", (-0.95, 0.95), (-0.95, 0.95), (0.0, 2.2), bevel=0.05)
    k.box("Galvanized", (-1.1, 1.1), (-1.1, 1.1), (2.2, 2.45), bevel=0.04)
    k.col_box((-0.95, 0.95), (-0.95, 0.95), (0, 2.45))


def ad_roof_slab(k):
    """12 x 12 roof slab, origin at its TOP (z = 0); membrane on top, plaster ceiling below."""
    k.box("RoofMembrane", (-6, 6), (-6, 6), (-0.12, 0.0))
    k.box("ConcreteWall", (-6, 6), (-6, 6), (-1.3, -0.12))
    k.box("Plaster", (-6, 6), (-6, 6), (-1.4, -1.3))
    k.col_box((-6, 6), (-6, 6), (-1.4, 0))


def ad_floor_slab(k):
    """12 x 12 intermediate floor, origin at its top; concrete floor finish on top, plaster ceiling below."""
    k.box("ConcreteFloor", (-6, 6), (-6, 6), (-0.12, 0.0))
    k.box("ConcreteWall", (-6, 6), (-6, 6), (-1.3, -0.12))
    k.box("Plaster", (-6, 6), (-6, 6), (-1.4, -1.3))
    k.col_box((-6, 6), (-6, 6), (-1.4, 0))


def ad_ground_slab(k):
    """Ground-floor plinth 12 x 12 x AD_PLINTH (bottom-center origin)."""
    k.box("ConcreteFloor", (-6, 6), (-6, 6), (AD_PLINTH - 0.12, AD_PLINTH))
    k.box("ConcreteWall", (-6, 6), (-6, 6), (0.0, AD_PLINTH - 0.12))
    k.col_box((-6, 6), (-6, 6), (0, AD_PLINTH))


def _rail_run(k, x0, x1, y, z, h=3.5, posts=3.0):
    n = max(1, int(round((x1 - x0) / posts)))
    for i in range(n + 1):
        x = x0 + (x1 - x0) * i / n
        k.cyl("Galvanized", (x, y, z + h / 2), "z", 0.1, h, seg=8)
    k.cyl("Galvanized", ((x0 + x1) / 2, y, z + h), "x", 0.11, x1 - x0, seg=8)
    k.cyl("Galvanized", ((x0 + x1) / 2, y, z + h * 0.5), "x", 0.07, x1 - x0, seg=8)
    k.box("Galvanized", (x0, x1), (y - 0.05, y + 0.05), (z + 0.1, z + 0.35))


def ad_railing(k):
    _rail_run(k, -6.0, 6.0, 0.0, 0.0)
    k.col_box((-6, 6), (-0.15, 0.15), (0, 3.6))


def ad_entry_stairs(k):
    """Entrance steps: 4 steps up to the plinth (AD_PLINTH), 7 wide, with side cheek walls and handrails."""
    steps = 4
    rise = AD_PLINTH / steps
    for i in range(steps):
        y0 = -steps * 1.1 + i * 1.1
        k.box("ConcreteWall", (-3.5, 3.5), (y0, 0.0), (0.0, rise * (i + 1)), bevel=0.04)
    for s in (-1, 1):
        x = s * 3.9
        k.prism("ConcreteWall", [(-steps * 1.1, 0.0), (0.0, 0.0), (0.0, AD_PLINTH + 0.5),
                                 (-steps * 1.1, 0.6)], "x", x - 0.4, x + 0.4)
        k.cyl_between("Galvanized", (x, -steps * 1.1 + 0.3, 3.9), (x, -0.2, AD_PLINTH + 3.4), 0.09)
        k.cyl("Galvanized", (x, -steps * 1.1 + 0.3, 2.25), "z", 0.1, 3.3, seg=8)
        k.cyl("Galvanized", (x, -0.2, AD_PLINTH + 0.5 + 1.45), "z", 0.1, 2.9, seg=8)
    for i in range(steps):
        y0 = -steps * 1.1 + i * 1.1
        k.col_box((-3.5, 3.5), (y0, y0 + 1.1), (0, rise * (i + 1)))
    k.col_box((-4.3, -3.5), (-4.4, 0), (0, AD_PLINTH + 0.5))
    k.col_box((3.5, 4.3), (-4.4, 0), (0, AD_PLINTH + 0.5))


def ad_interior_wall(k):
    """12-wide interior partition with a door opening (plaster both sides)."""
    holes = [(1.5, 5.5, 0.0, 7.5)]
    wall_rects(k, "Plaster", (-6.0, 6.0, 0.0, AD_STOREY - 1.4), -0.25, 0.25, holes, bevel=0.02)
    k.box("DarkMetal", (1.3, 1.5), (-0.3, 0.3), (0, 7.7))
    k.box("DarkMetal", (5.5, 5.7), (-0.3, 0.3), (0, 7.7))
    k.box("DarkMetal", (1.3, 5.7), (-0.3, 0.3), (7.5, 7.7))
    k.col_box((-6, 1.5), (-0.25, 0.25), (0, AD_STOREY - 1.4))
    k.col_box((5.5, 6), (-0.25, 0.25), (0, AD_STOREY - 1.4))
    k.col_box((1.5, 5.5), (-0.25, 0.25), (7.5, AD_STOREY - 1.4))


def ad_bay_door(k):
    """Storey bay with a single steel door (open, swung inside) - terrace / side access."""
    hole = (-2.0, 2.0, 0.0, 7.5)
    _ad_bay(k, [hole])
    x0, x1, z0, z1 = hole
    k.box("DarkMetal", (x0 - 0.3, x0), (-0.15, 0.95), (z0, z1 + 0.3))
    k.box("DarkMetal", (x1, x1 + 0.3), (-0.15, 0.95), (z0, z1 + 0.3))
    k.box("DarkMetal", (x0 - 0.3, x1 + 0.3), (-0.15, 0.95), (z1, z1 + 0.3))
    with k.xf(loc=(x0 + 0.05, 0.95, z0), rot_z=95):
        k.box("OliveMetal", (0.0, 3.9), (0.0, 0.18), (0.02, 7.4), bevel=0.03)
        k.cyl("Galvanized", (3.5, -0.2, 3.8), "z", 0.06, 0.6, seg=8)
    k.box("DarkMetal", (-0.6, 0.6), (-0.9, -0.15), (z1 + 0.5, z1 + 1.0), bevel=0.05)
    k.box("LampWarm", (-0.5, 0.5), (-0.85, -0.2), (z1 + 0.46, z1 + 0.5))
    k.anchor("light", (0.0, -0.6, z1 + 0.3), kind="spot", color=(255, 226, 192), brightness=1.5, range=16,
             angle=110, face="down")
    k.col_box((-6.7, x0), (-0.6, 0.95), (0, AD_STOREY))
    k.col_box((x1, 6), (-0.6, 0.95), (0, AD_STOREY))
    k.col_box((x0, x1), (-0.6, 0.95), (z1, AD_STOREY))


def office_desk(k):
    """Steel office desk 6 x 3 (user side -Y): laminate top, drawer pedestal, CRT-era monitor, papers."""
    k.box("Wood", (-3.0, 3.0), (-1.5, 1.5), (2.45, 2.65), bevel=0.04)
    k.box("Galvanized", (1.0, 2.9), (-1.4, 1.4), (0.0, 2.45), bevel=0.04)
    for i in range(3):
        k.box("DarkMetal", (1.1, 2.8), (-1.45, -1.4), (0.35 + i * 0.75, 0.42 + i * 0.75))
    k.box("Galvanized", (-2.9, -2.7), (-1.4, 1.4), (0.0, 2.45))
    k.box("Galvanized", (-2.9, 1.0), (1.2, 1.4), (0.8, 2.45))
    k.box("DarkMetal", (-1.6, 0.4), (0.0, 1.3), (2.65, 4.2), bevel=0.12)
    k.box("Glass", (-1.4, 0.2), (-0.03, 0.0), (2.95, 4.0))
    k.box("DarkMetal", (-1.4, 0.2), (-0.9, -0.3), (2.65, 2.72), bevel=0.02)
    rnd = random.Random(61)
    for i in range(4):
        with k.xf(loc=(rnd.uniform(0.6, 2.4), rnd.uniform(-1.1, 0.9), 2.65 + 0.012 * i), rot_z=rnd.uniform(-35, 35)):
            k.box("PaintWhite", (-0.42, 0.42), (-0.55, 0.55), (0.0, 0.012))
    k.cyl("RedPaint", (-2.4, -0.8, 2.85), "z", 0.18, 0.4, seg=8)
    k.col_box((-3, 3), (-1.5, 1.5), (0, 2.65))


def office_chair(k):
    """Swivel chair (faces -Y): 5-star base, fabric seat and back."""
    for a in range(5):
        with k.xf(loc=(0.0, 0.0, 0.0), rot_z=a * 72):
            k.box("DarkMetal", (-0.08, 0.08), (0.0, 1.0), (0.18, 0.3))
            k.cyl("Rubber", (0.0, 0.95, 0.1), "x", 0.1, 0.16, seg=8)
    k.cyl("Galvanized", (0.0, 0.0, 0.9), "z", 0.1, 1.2, seg=8)
    k.box("Fabric", (-0.95, 0.95), (-0.95, 0.85), (1.5, 1.85), bevel=0.12)
    k.box("DarkMetal", (-0.08, 0.08), (0.85, 1.0), (1.6, 2.4))
    k.box("Fabric", (-0.85, 0.85), (0.9, 1.15), (2.2, 3.9), bevel=0.12)
    k.col_box((-0.95, 0.95), (-0.95, 1.15), (0, 3.9))


def filing_cabinet(k):
    """Four-drawer filing cabinet, back on y = 0, front -Y; one drawer left pulled open."""
    w, d, h = 1.8, 2.2, 4.4
    k.box("OliveMetal", (-w / 2, w / 2), (-d, 0.0), (0.0, h), bevel=0.05)
    for i in range(4):
        z = 0.2 + i * 1.05
        if i == 2:
            k.box("OliveMetal", (-w / 2 + 0.1, w / 2 - 0.1), (-d - 1.4, -d + 0.2), (z, z + 0.9))
            k.box("PaintWhite", (-w / 2 + 0.2, w / 2 - 0.2), (-d - 1.3, -d + 0.1), (z + 0.9, z + 1.0))
        else:
            k.box("OliveMetal", (-w / 2 + 0.08, w / 2 - 0.08), (-d - 0.06, -d), (z, z + 0.95))
        k.box("Galvanized", (-0.3, 0.3), (-d - 0.2 - (1.4 if i == 2 else 0.0), -d - 0.06 - (1.4 if i == 2 else 0.0)),
              (z + 0.6, z + 0.72))
    k.col_box((-w / 2, w / 2), (-d, 0), (0, h))


def steel_stair(k):
    """Straight steel flight rising 6.6 over 10 steps toward +Y (bottom at y = -10), stringers, rails."""
    steps, rise, run, w = 10, 0.66, 1.0, 4.0
    L = steps * run
    H = steps * rise
    for s in (-1, 1):
        x = s * (w / 2)
        # channel stringer: flat foot on the ground, plumb cut at the top where it meets the landing
        k.prism("DarkMetal", [(-L, 0.0), (-L + 1.4, 0.0), (0.0, H - 0.9), (0.0, H + 0.25), (-L, 0.95)], "x",
                x - 0.125, x + 0.125)
        k.cyl_between("Galvanized", (x, -L + 0.3, 3.4), (x, -0.3, H + 3.4), 0.09)
        for f in (0.05, 0.5, 0.95):
            y = -L + L * f
            k.cyl("Galvanized", (x, y, steps * rise * f + 1.8), "z", 0.08, 3.4, seg=8)
    for i in range(steps):
        y0 = -L + i * run
        z = (i + 1) * rise
        k.box("Galvanized", (-w / 2 + 0.15, w / 2 - 0.15), (y0, y0 + run * 0.9), (z - 0.12, z))
        k.box("Hazard", (-w / 2 + 0.15, w / 2 - 0.15), (y0, y0 + 0.15), (z, z + 0.01))
        k.col_box((-w / 2, w / 2), (y0, y0 + run), (0, z))


def steel_landing(k):
    """4 x 6 steel landing at 6.6 on four posts (stair turn)."""
    h = 6.6
    k.box("Galvanized", (-2.2, 2.2), (-3.0, 3.0), (h - 0.2, h), bevel=0.03)
    k.box("DarkMetal", (-2.2, 2.2), (-3.0, 3.0), (h - 0.6, h - 0.2))
    for x in (-2.0, 2.0):
        for y in (-2.8, 2.8):
            k.box("DarkMetal", (x - 0.2, x + 0.2), (y - 0.2, y + 0.2), (0.0, h - 0.6))
    k.col_box((-2.2, 2.2), (-3, 3), (h - 0.6, h))
    for x in (-2.0, 2.0):
        for y in (-2.8, 2.8):
            k.col_box((x - 0.2, x + 0.2), (y - 0.2, y + 0.2), (0, h - 0.6))


# ======================================================================================================================
# SITE: ground, road, fence, lights
# ======================================================================================================================
def ground_slab(k):
    """32 x 32 yard slab, origin at its top (z = 0)."""
    k.box("ConcreteGround", (-16, 16), (-16, 16), (-1.0, 0.0))
    k.col_box((-16, 16), (-16, 16), (-1, 0))


def ground_gravel(k):
    k.box("Gravel", (-16, 16), (-16, 16), (-1.2, -0.2))
    k.col_box((-16, 16), (-16, 16), (-1.2, -0.2))


def road_straight(k, edges=(-1, 1)):
    """16-long (X) x 24-wide road surface on top of the yard, white edge lines, centre dashes."""
    k.box("Asphalt", (-8, 8), (-12, 12), (0.0, 0.06))
    for s in edges:
        k.box("PaintWhite", (-8, 8), (s * 10.6 - 0.25, s * 10.6 + 0.25), (0.06, 0.075))
    for x0 in (-6.0, 2.0):
        k.box("PaintWhite", (x0, x0 + 4.0), (-0.22, 0.22), (0.06, 0.075))
    k.col_box((-8, 8), (-12, 12), (0.0, 0.06))


def road_junction(k):
    """Road segment for a T-junction: the -Y edge line is left out where the side road joins."""
    road_straight(k, edges=(1,))


def road_curve(k):
    """Quarter-circle road, origin at the circle centre; centreline radius 28 (inner 16, outer 40), from +X (0 deg)
    to +Y (90 deg)."""
    seg = 16
    r_in, r_out = 16.0, 40.0

    def ring(r0, r1, a0, a1, role, z0, z1, n):
        for i in range(n):
            t0 = math.radians(a0 + (a1 - a0) * i / n)
            t1 = math.radians(a0 + (a1 - a0) * (i + 1) / n)
            c = [(r0 * math.cos(t0), r0 * math.sin(t0)), (r1 * math.cos(t0), r1 * math.sin(t0)),
                 (r1 * math.cos(t1), r1 * math.sin(t1)), (r0 * math.cos(t1), r0 * math.sin(t1))]
            k.hexa(role, [(x, y, z0) for x, y in c] + [(x, y, z1) for x, y in c])

    ring(r_in, r_out, 0, 90, "Asphalt", 0.0, 0.06, seg)
    ring(r_in + 1.15, r_in + 1.65, 0, 90, "PaintWhite", 0.06, 0.075, seg)
    ring(r_out - 1.65, r_out - 1.15, 0, 90, "PaintWhite", 0.06, 0.075, seg)
    rc = (r_in + r_out) / 2
    arc = math.radians(90) * rc
    nd = int(arc / 8)
    for i in range(nd):
        a0 = 90 * (i * 8 + 2) / (arc)
        a1 = 90 * (i * 8 + 6) / (arc)
        ring(rc - 0.22, rc + 0.22, a0 * 1.0, a1 * 1.0, "PaintWhite", 0.06, 0.075, 2)


def curb(k):
    k.box("ConcreteWall", (-8, 8), (-0.5, 0.5), (0.0, 0.6), bevel=0.12, axes="x")
    k.col_box((-8, 8), (-0.5, 0.5), (0, 0.6))


def fence_panel(k, damaged=False):
    """10-wide chain-link panel (post at x = -5), outside toward -Y; barbed wire arm leans outward."""
    k.box("ConcreteWall", (-5.0, 5.0), (-0.45, 0.45), (0.0, 0.5), bevel=0.06, axes="x")
    k.cyl("Galvanized", (-5.0, 0.0, 5.4), "z", 0.25, 10.8, seg=12)
    k.cyl("Galvanized", (-5.0, 0.0, 10.85), "z", 0.3, 0.12, seg=12)
    k.cyl("Galvanized", (0.0, 0.0, 9.9), "x", 0.13, 10.0, seg=8)
    k.cyl("Galvanized", (0.0, 0.0, 0.75), "x", 0.05, 10.0, seg=6)
    k.cyl_between("Galvanized", (-5.0, 0.0, 10.6), (-5.0, -1.3, 11.9), 0.08)
    for i, f in enumerate((0.3, 0.65, 1.0)):
        k.cyl("Galvanized", (0.0, -1.3 * f, 10.6 + 1.3 * f), "x", 0.035, 10.0, seg=6)
    if damaged:
        hole = (-1.2, 3.6, 0.6, 5.2)
        for x0, x1, z0, z1 in _sub_all([(-5.0, 5.0, 0.55, 9.85)], [hole]):
            k.box("ChainLink", (x0, x1), (-0.02, 0.02), (z0, z1))
        # peeled-back flap of mesh
        with k.xf(loc=(3.6, 0.0, 0.6), rot_z=-40):
            k.box("ChainLink", (-2.6, 0.0), (-0.02, 0.02), (0.0, 3.4))
    else:
        k.box("ChainLink", (-5.0, 5.0), (-0.02, 0.02), (0.55, 9.85))
    k.col_box((-5, 5), (-0.3, 0.3), (0, 12))


def fence_panel_damaged(k):
    fence_panel(k, damaged=True)


def fence_post(k):
    k.cyl("Galvanized", (0.0, 0.0, 5.4), "z", 0.3, 10.8, seg=12)
    k.cyl("ConcreteWall", (0.0, 0.0, 0.3), "z", 0.6, 0.6, seg=12)
    k.cyl_between("Galvanized", (0.0, 0.0, 10.6), (0.0, -1.3, 11.9), 0.08)
    k.col_box((-0.3, 0.3), (-0.3, 0.3), (0, 12))


def fence_gate(k):
    """20-wide sliding gate leaf (frame + mesh) on two wheels; slides along X."""
    w, h = 20.0, 9.5
    k.cyl("Galvanized", (0.0, 0.0, 0.8), "x", 0.2, w, seg=8)
    k.cyl("Galvanized", (0.0, 0.0, h), "x", 0.2, w, seg=8)
    for x in (-w / 2, 0.0, w / 2):
        k.cyl("Galvanized", (x, 0.0, (h + 0.8) / 2), "z", 0.2, h - 0.8, seg=8)
    k.cyl_between("Galvanized", (-w / 2, 0.0, 0.8), (0.0, 0.0, h), 0.12)
    k.cyl_between("Galvanized", (0.0, 0.0, 0.8), (w / 2, 0.0, h), 0.12)
    k.box("ChainLink", (-w / 2, w / 2), (-0.02, 0.02), (0.8, h))
    for x in (-w / 2 + 1.5, w / 2 - 1.5):
        k.cyl("DarkMetal", (x, 0.0, 0.45), "y", 0.4, 0.3, seg=12)
    for x in (-w / 2, w / 2):
        k.cyl_between("Galvanized", (x, 0.0, h), (x, -0.5, h + 0.9), 0.06)
    k.cyl("Galvanized", (0.0, -0.5, h + 0.8), "x", 0.035, w, seg=6)
    k.col_box((-w / 2, w / 2), (-0.3, 0.3), (0, h + 0.4))


def light_pole(k):
    """Street light: 24 tall pole on a concrete footing, cobra head over -Y."""
    k.cyl("ConcreteWall", (0.0, 0.0, 0.7), "z", 0.85, 1.4, seg=12)
    k.cyl("DarkMetal", (0.0, 0.0, 12.7), "z", 0.32, 22.6, seg=12, r2=0.2)
    k.box("Galvanized", (-0.45, 0.45), (0.25, 0.75), (4.0, 5.6), bevel=0.05)
    k.cyl_between("DarkMetal", (0.0, 0.0, 23.2), (0.0, -6.0, 24.1), 0.13)
    k.cyl_between("DarkMetal", (0.0, 0.0, 21.6), (0.0, -2.8, 23.6), 0.08)
    with k.xf(loc=(0.0, -6.6, 24.0), rot_x=-6):
        k.lathe("DarkMetal", 0.0, 0.0, [(0.0, 0.25), (0.9, 0.0), (1.25, -0.1), (1.0, -0.45), (0.0, -0.5)], seg=12)
        k.cyl("LampWarm", (0.0, 0.0, -0.47), "z", 0.85, 0.06, seg=12)
    k.anchor("light", (0.0, -6.6, 23.2), kind="spot", color=(255, 222, 186), brightness=4.0, range=60, angle=120,
             face="down")
    k.col_box((-0.85, 0.85), (-0.85, 0.85), (0, 1.4))
    k.col_box((-0.32, 0.32), (-0.32, 0.32), (0, 24))


def wall_lamp(k):
    """Wall pack light; back on y = 0 (mount on a wall face), shines down/forward."""
    k.box("DarkMetal", (-0.7, 0.7), (-1.0, 0.0), (-0.5, 0.5), bevel=0.08)
    k.box("DarkMetal", (-0.6, 0.6), (-1.25, -0.9), (0.15, 0.45), bevel=0.04)
    k.box("LampWarm", (-0.55, 0.55), (-0.95, -0.15), (-0.52, -0.48))
    k.anchor("light", (0.0, -1.2, -0.8), kind="spot", color=(255, 226, 192), brightness=2.5, range=28,
             angle=120, face="down")
    k.col_box((-0.7, 0.7), (-1.0, 0), (-0.5, 0.5))


def strip_light(k, hang=1.2):
    """Hanging fluorescent fixture, origin at the ceiling attachment point (z = 0); chains `hang` studs long."""
    z = -hang
    k.box("Galvanized", (-3.0, 3.0), (-0.35, 0.35), (z - 0.3, z), bevel=0.05)
    k.box("LampCool", (-2.9, 2.9), (-0.22, 0.22), (z - 0.36, z - 0.3))
    for x in (-2.4, 2.4):
        k.cyl("DarkMetal", (x, 0.0, z / 2), "z", 0.04, hang, seg=4)
    k.anchor("light", (0.0, 0.0, z - 0.6), kind="surface", color=(226, 236, 248), brightness=1.3, range=26,
             angle=150, face="down")


def high_bay_light(k):
    """Warehouse high-bay fluorescent: same fixture on 7-stud chains, hung from a roof purlin."""
    strip_light(k, hang=7.0)


def roof_lamp(k):
    """Floodlight on a short mast for the admin roof edge (the arm overhangs -Y)."""
    k.box("DarkMetal", (-0.6, 0.6), (-0.6, 0.6), (0.0, 0.2))
    k.cyl("DarkMetal", (0.0, 0.0, 3.0), "z", 0.15, 6.0, seg=8)
    k.cyl_between("DarkMetal", (0.0, 0.0, 5.8), (0.0, -2.2, 6.2), 0.1)
    with k.xf(loc=(0.0, -2.6, 6.1), rot_x=-25):
        k.box("DarkMetal", (-0.6, 0.6), (-0.4, 0.4), (-0.4, 0.4), bevel=0.06)
        k.box("LampWarm", (-0.5, 0.5), (-0.35, 0.35), (-0.45, -0.4))
    k.anchor("light", (0.0, -2.8, 5.6), kind="spot", color=(255, 228, 196), brightness=3.0, range=45, angle=90,
             face="down")


# ======================================================================================================================
# CONTAINERS, CABIN, BOOTH
# ======================================================================================================================
def _container(k, L, mat, open_door=False):
    W, H = 8.0, 8.6
    hl, hw = L / 2, W / 2
    p = 0.55
    for x in (-hl, hl - p):
        for y in (-hw, hw - p):
            k.box(mat, (x, x + p), (y, y + p), (0.0, H), bevel=0.04)
            for z in (0.0, H - 0.5):
                k.box("DarkMetal", (x - 0.02, x + p + 0.02), (y - 0.02, y + p + 0.02), (z, z + 0.5))
    for y in (-hw, hw - 0.5):
        k.box(mat, (-hl + p, hl - p), (y, y + 0.5), (0.0, 0.6), bevel=0.03)
        k.box(mat, (-hl + p, hl - p), (y, y + 0.5), (H - 0.5, H), bevel=0.03)
    k.box(mat, (-hl + p, hl - p), (-hw + 0.12, -hw + 0.32), (0.6, H - 0.5))
    k.box(mat, (-hl + p, hl - p), (hw - 0.32, hw - 0.12), (0.6, H - 0.5))
    k.box(mat, (-hl + p, hl - p), (-hw + 0.3, hw - 0.3), (H - 0.42, H - 0.12))
    k.box(mat, (-hl + 0.12, -hl + 0.32), (-hw + p, hw - p), (0.6, H - 0.5))
    k.box("DarkMetal", (-hl + p, hl - p), (-hw + 0.3, hw - 0.3), (0.2, 0.6))
    k.box(mat, (hl - p, hl - 0.1), (-hw + p, hw - p), (H - 0.9, H - 0.5))
    k.box(mat, (hl - p, hl - 0.1), (-hw + p, hw - p), (0.0, 0.6))
    # doors at +X
    xd = hl - 0.25
    leaves = [(-hw + p, 0.0), (0.0, hw - p)]
    for i, (y0, y1) in enumerate(leaves):
        if open_door and i == 1:
            with k.xf(loc=(xd, y1, 0.6), rot_z=-105):
                k.box(mat, (-0.05, 0.12), (-(y1 - y0), 0.0), (0.0, H - 1.5))
                for yb in (-(y1 - y0) * 0.3, -(y1 - y0) * 0.75):
                    k.cyl("DarkMetal", (0.3, yb, (H - 1.5) / 2), "z", 0.07, H - 1.6, seg=6)
            continue
        k.box(mat, (xd - 0.08, xd + 0.08), (y0, y1), (0.6, H - 0.9))
        for yb in (y0 + (y1 - y0) * 0.3, y0 + (y1 - y0) * 0.75):
            k.cyl("DarkMetal", (xd + 0.25, yb, (H - 0.3) / 2 + 0.1), "z", 0.07, H - 1.1, seg=6)
            k.box("DarkMetal", (xd + 0.1, xd + 0.45), (yb - 0.12, yb + 0.12), (3.4, 4.2))
    if open_door:
        k.box("DarkMetal", (-hl + 0.4, hl - 0.4), (-hw + 0.35, hw - 0.35), (0.6, 0.7))
        k.col_box((-hl, hl), (-hw, hw), (H - 0.5, H))
        k.col_box((-hl, hl), (-hw, -hw + 0.4), (0, H))
        k.col_box((-hl, hl), (hw - 0.4, hw), (0, H))
        k.col_box((-hl, -hl + 0.4), (-hw, hw), (0, H))
        k.col_box((-hl, hl), (-hw, hw), (0, 0.6))
    else:
        k.col_box((-hl, hl), (-hw, hw), (0, H))


def _container_fn(L, mat, open_door=False):
    return lambda k: _container(k, L, mat, open_door)


def portable_cabin(k):
    """Site office cabin (24 x 9 x 9) on blocks, windows, door with steps, AC unit; front -Y."""
    L, W, H = 24.0, 9.0, 8.8
    z0 = 1.0
    for x in (-10.5, 0.0, 10.5):
        for y in (-3.5, 3.5):
            k.box("ConcreteWall", (x - 0.8, x + 0.8), (y - 0.8, y + 0.8), (0.0, z0), bevel=0.05)
    holes = [(-9.0, -4.5, z0 + 3.2, z0 + 6.6), (-1.5, 2.5, z0, z0 + 7.5), (5.0, 9.5, z0 + 3.2, z0 + 6.6)]
    wall_rects(k, "ContainerGrey", (-L / 2, L / 2, z0, z0 + H), -W / 2, -W / 2 + 0.3, holes, bevel=0)
    k.box("ContainerGrey", (-L / 2, L / 2), (W / 2 - 0.3, W / 2), (z0, z0 + H))
    k.box("ContainerGrey", (-L / 2, -L / 2 + 0.3), (-W / 2, W / 2), (z0, z0 + H))
    k.box("ContainerGrey", (L / 2 - 0.3, L / 2), (-W / 2, W / 2), (z0, z0 + H))
    k.box("Galvanized", (-L / 2 - 0.2, L / 2 + 0.2), (-W / 2 - 0.2, W / 2 + 0.2), (z0 + H, z0 + H + 0.35), bevel=0.05)
    k.box("DarkMetal", (-L / 2, L / 2), (-W / 2, W / 2), (z0 - 0.2, z0 + 0.15))
    k.box("ConcreteFloor", (-L / 2 + 0.3, L / 2 - 0.3), (-W / 2 + 0.3, W / 2 - 0.3), (z0 + 0.15, z0 + 0.25))
    for x0, x1, a, b in (holes[0], holes[2]):
        window_glazed(k, x0, x1, a, b, -W / 2, 0.3, mullions=1, frame="Galvanized", sill=None)
        for i in range(4):  # security bars
            x = x0 + (x1 - x0) * (i + 0.5) / 4
            k.cyl("DarkMetal", (x, -W / 2 - 0.2, (a + b) / 2), "z", 0.05, b - a, seg=6)
    x0, x1, a, b = holes[1]
    with k.xf(loc=(x0, -W / 2 + 0.15, a), rot_z=-80):
        k.box("ContainerGrey", (0.0, 3.9), (-0.08, 0.08), (0.0, 7.4))
    # steps
    for i in range(2):
        k.box("Galvanized", (x0 - 0.5, x1 + 0.5), (-W / 2 - 3.0 + i * 1.2, -W / 2), (0.0, 0.5 * (i + 1)),
              bevel=0.03)
    k.box("Galvanized", (x0 - 0.8, x1 + 0.8), (-W / 2 - 1.8, -W / 2), (z0 - 0.15, z0), bevel=0.03)
    # AC unit on the end wall + sign
    with k.xf(loc=(L / 2, 2.0, z0 + 5.5), rot_z=90):
        k.box("Galvanized", (-1.4, 1.4), (-1.6, 0.0), (-1.1, 1.1), bevel=0.08)
        k.cyl("DarkMetal", (0.0, -1.62, 0.0), "y", 0.85, 0.05, seg=16)
    sign_plate(k, "Authorized", 4.0, z0 + 7.6, 0.9, y=-W / 2)
    k.col_box((-L / 2, L / 2), (-W / 2, W / 2), (0, z0 + H + 0.35))
    k.col_box((x0 - 0.8, x1 + 0.8), (-W / 2 - 3.0, -W / 2), (0, z0))


def guard_booth(k):
    """Gatehouse 7 x 7 x 9: concrete base, glazed upper walls, flat roof with overhang."""
    s = 3.5
    k.box("ConcreteWall", (-s, s), (-s, s), (0.0, 0.6), bevel=0.05)
    k.box("ConcreteFloor", (-s + 0.3, s - 0.3), (-s + 0.3, s - 0.3), (0.6, 0.7))
    # lower walls
    for (x0, x1, y0, y1) in ((-s, s, -s, -s + 0.4), (-s, s, s - 0.4, s), (-s, -s + 0.4, -s, s)):
        k.box("OliveMetal", (x0, x1), (y0, y1), (0.6, 3.8), bevel=0.04)
    k.box("OliveMetal", (s - 0.4, s), (-s, -0.8), (0.6, 3.8), bevel=0.04)   # door gap on +X side
    # windows band
    for (x0, x1, y) in ((-s, s, -s + 0.2), (-s, s, s - 0.2)):
        k.box("Glass", (x0 + 0.3, x1 - 0.3), (y - 0.04, y + 0.04), (3.8, 7.2))
    k.box("Glass", (-s + 0.16, -s + 0.24), (-s + 0.3, s - 0.3), (3.8, 7.2))
    for x in (-s, s - 0.3):
        for y in (-s, s - 0.3):
            k.box("DarkMetal", (x, x + 0.3), (y, y + 0.3), (0.6, 7.6))
    k.box("OliveMetal", (-s - 0.8, s + 0.8), (-s - 0.8, s + 0.8), (7.6, 8.4), bevel=0.06)
    k.box("DarkMetal", (-s + 0.3, s - 0.3), (-s + 0.3, s - 0.3), (7.4, 7.6))
    # counter + monitor inside
    k.box("Wood", (-s + 0.4, s - 0.4), (-s + 0.4, -s + 1.6), (3.0, 3.2))
    k.box("DarkMetal", (-1.0, 0.2), (-s + 0.9, -s + 1.2), (3.2, 4.2))
    k.box("LampWarm", (-2.0, 2.0), (-0.3, 0.3), (7.3, 7.4))
    k.anchor("light", (0.0, 0.0, 7.0), kind="point", color=(255, 226, 192), brightness=1.5, range=14)
    sign_plate(k, "Authorized", 0.0, 8.0, 0.7, y=-s - 0.8, depth=0.02, backing="OliveMetal")
    k.col_box((-s, s), (-s, s), (0, 8.4))


def boom_gate(k):
    """Boom barrier: post with counterweight and a striped arm along +X (10 long), resting slightly raised."""
    k.box("OliveMetal", (-0.6, 0.6), (-0.6, 0.6), (0.0, 3.4), bevel=0.06)
    k.box("DarkMetal", (-1.4, -0.6), (-0.3, 0.3), (2.8, 3.6), bevel=0.04)
    with k.xf(loc=(0.6, 0.0, 3.2), rot_y=-8):
        k.box("BarrierStripe", (0.0, 11.0), (-0.18, 0.18), (-0.2, 0.2), bevel=0.05)
    k.col_box((-0.6, 0.6), (-0.6, 0.6), (0, 3.6))


# ======================================================================================================================
# PROPS
# ======================================================================================================================
def _crate(k, w, d, h, mat="Wood", frame_mat=None):
    frame_mat = frame_mat or mat
    k.box(mat, (-w / 2 + 0.12, w / 2 - 0.12), (-d / 2 + 0.12, d / 2 - 0.12), (0.12, h - 0.12))
    t = 0.3
    for x in (-w / 2, w / 2 - t):
        for y in (-d / 2, d / 2 - t):
            k.box(frame_mat, (x, x + t), (y, y + t), (0.0, h), bevel=0.04)
    for z in (0.0, h - t):
        for y in (-d / 2, d / 2 - t):
            k.box(frame_mat, (-w / 2 + t, w / 2 - t), (y, y + t), (z, z + t), bevel=0.04)
        for x in (-w / 2, w / 2 - t):
            k.box(frame_mat, (x, x + t), (-d / 2 + t, d / 2 - t), (z, z + t), bevel=0.04)
    # diagonal braces on the long faces
    for y, s in ((-d / 2 - 0.02, 1), (d / 2 + 0.02, -1)):
        k.beam_between(frame_mat, (-w / 2 + t, y, t), (w / 2 - t, y, h - t), 0.3, 0.12, up=(0, s, 0))
    k.col_box((-w / 2, w / 2), (-d / 2, d / 2), (0, h))


def crate_large(k):
    _crate(k, 4.0, 4.0, 4.0)


def crate_medium(k):
    _crate(k, 3.0, 3.0, 3.0)


def crate_long(k):
    _crate(k, 6.0, 3.0, 2.6)


def crate_military(k):
    """Olive ammo/equipment case with latches and stencil band."""
    w, d, h = 4.5, 2.4, 2.0
    k.box("OliveMetal", (-w / 2, w / 2), (-d / 2, d / 2), (0.0, h - 0.5), bevel=0.08)
    k.box("OliveMetal", (-w / 2 - 0.05, w / 2 + 0.05), (-d / 2 - 0.05, d / 2 + 0.05), (h - 0.55, h), bevel=0.08)
    for x in (-1.4, 1.4):
        k.box("DarkMetal", (x - 0.25, x + 0.25), (-d / 2 - 0.12, -d / 2), (h - 0.9, h - 0.35))
    for x in (-w / 2 - 0.1, w / 2 + 0.1):
        k.box("DarkMetal", (x - 0.08, x + 0.08), (-0.5, 0.5), (h - 0.8, h - 0.6))
    k.box("PaintYellow", (-1.0, 1.0), (-d / 2 - 0.01, -d / 2), (0.5, 0.75))
    k.col_box((-w / 2, w / 2), (-d / 2, d / 2), (0, h))


def pallet(k):
    for x in (-1.8, 0.0, 1.8):
        k.box("Wood", (x - 0.3, x + 0.3), (-2.0, 2.0), (0.0, 0.4), bevel=0.03)
    for i in range(7):
        x = -2.0 + 0.3 + i * (3.4 / 6)
        k.box("Wood", (x - 0.25, x + 0.25), (-2.0, 2.0), (0.4, 0.6), bevel=0.02)
    for y in (-1.8, 1.8):
        k.box("Wood", (-2.0, 2.0), (y - 0.2, y + 0.2), (0.0, 0.1))
    k.col_box((-2, 2), (-2, 2), (0, 0.6))


def pallet_boxes(k):
    """Pallet with shrink-wrapped cardboard boxes (warehouse clutter)."""
    pallet(k)
    rnd = random.Random(11)
    for lx in (-1, 1):
        for ly in (-1, 1):
            hgt = rnd.choice((1.2, 1.5, 1.8))
            k.box("Cardboard", (lx * 0.95 - 0.92, lx * 0.95 + 0.92), (ly * 0.95 - 0.92, ly * 0.95 + 0.92),
                  (0.6, 0.6 + hgt), bevel=0.04)
            k.box("Cardboard", (lx * 0.95 - 0.7, lx * 0.95 + 0.7), (ly * 0.95 - 0.7, ly * 0.95 + 0.7),
                  (0.6 + hgt, 0.6 + hgt + 1.0), bevel=0.04)
    k.col_box((-2, 2), (-2, 2), (0, 3.4))


def _drum(k, mat):
    k.lathe(mat, 0.0, 0.0, [(0.0, 0.0), (1.05, 0.0), (1.1, 0.1), (1.1, 1.0), (1.17, 1.07), (1.1, 1.14),
                            (1.1, 2.06), (1.17, 2.13), (1.1, 2.2), (1.1, 3.1), (1.04, 3.2), (0.0, 3.15)], seg=16)
    k.cyl("DarkMetal", (0.5, 0.3, 3.2), "z", 0.15, 0.08, seg=8)
    k.col_box((-1.1, 1.1), (-1.1, 1.1), (0, 3.2))


def drum_rust(k):
    _drum(k, "DarkMetal")


def drum_blue(k):
    _drum(k, "BluePaint")


def drum_red(k):
    _drum(k, "RedPaint")


def drum_pallet(k):
    pallet(k)
    for i, (x, y) in enumerate(((-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0))):
        with k.xf(loc=(x, y, 0.6), scale=(0.85, 0.85, 0.9)):
            k.lathe(("BluePaint", "DarkMetal", "BluePaint", "RedPaint")[i], 0.0, 0.0,
                    [(0.0, 0.0), (1.05, 0.0), (1.1, 0.1), (1.1, 1.0), (1.17, 1.07), (1.1, 1.14), (1.1, 2.06),
                     (1.17, 2.13), (1.1, 2.2), (1.1, 3.1), (1.04, 3.2), (0.0, 3.15)], seg=12)
    k.col_box((-2, 2), (-2, 2), (0, 3.5))


def jersey_barrier(k):
    pts = [(-1.0, 0.0), (1.0, 0.0), (1.0, 0.3), (0.42, 0.95), (0.3, 2.8), (-0.3, 2.8), (-0.42, 0.95),
           (-1.0, 0.3)]
    k.prism("ConcreteWall", pts, "x", -3.0, 3.0)
    for x in (-1.6, 1.6):
        k.box("DarkMetal", (x - 0.4, x + 0.4), (-1.01, 1.01), (0.0, 0.25))
    k.col_box((-3, 3), (-1, 1), (0, 2.8))


def road_barrier(k):
    """Striped A-frame road barrier, 6 wide."""
    for x in (-2.6, 2.6):
        k.beam_between("DarkMetal", (x, -0.9, 0.0), (x, 0.0, 3.4), 0.2, 0.2)
        k.beam_between("DarkMetal", (x, 0.9, 0.0), (x, 0.0, 3.4), 0.2, 0.2)
        k.box("DarkMetal", (x - 0.15, x + 0.15), (-1.0, 1.0), (0.0, 0.15))
    for z in (2.0, 3.0):
        k.box("BarrierStripe", (-3.0, 3.0), (-0.45 + (3.4 - z) * 0.26 - 0.1, -0.45 + (3.4 - z) * 0.26), (z - 0.35,
              z + 0.35), bevel=0.03)
    k.col_box((-3, 3), (-1, 1), (0, 3.4))


def traffic_cone(k):
    k.box("Rubber", (-0.8, 0.8), (-0.8, 0.8), (0.0, 0.15), bevel=0.08)
    k.lathe("OrangePaint", 0.0, 0.0, [(0.62, 0.15), (0.52, 0.9), (0.40, 1.4), (0.0, 2.3)], seg=12)
    k.lathe("PaintWhite", 0.0, 0.0, [(0.47, 0.0), (0.44, 0.35), (0.0, 0.35)], seg=12, z0=0.95)
    k.col_box((-0.6, 0.6), (-0.6, 0.6), (0, 2.3))


def pipe_run(k):
    """16-long wall pipe run (back on y = 0): two pipes on brackets, flange joints; place at any height."""
    for x in (-6.0, 2.0):
        k.box("DarkMetal", (x - 0.15, x + 0.15), (-2.2, 0.0), (-0.15, 0.15))
        k.box("DarkMetal", (x - 0.15, x + 0.15), (-0.2, 0.0), (-1.0, 1.0))
    k.cyl("Galvanized", (0.0, -0.9, 0.55), "x", 0.42, 16.0, seg=12)
    k.cyl("Galvanized", (0.0, -1.7, 0.55), "x", 0.3, 16.0, seg=12)
    for x in (-8.0 + 0.15, 0.0):
        k.cyl("OrangePaint", (x, -0.9, 0.55), "x", 0.58, 0.3, seg=12)
        k.cyl("OrangePaint", (x + 4.0, -1.7, 0.55), "x", 0.44, 0.3, seg=12)


def pipe_valve(k):
    """Vertical riser with a red hand-wheel valve and flange, back on y = 0 (wall-mounted, 14 tall)."""
    k.cyl("Galvanized", (0.0, -0.9, 7.0), "z", 0.42, 14.0, seg=12)
    k.cyl("OrangePaint", (0.0, -0.9, 3.4), "z", 0.6, 0.3, seg=12)
    k.box("DarkMetal", (-0.5, 0.5), (-1.4, -0.4), (3.6, 5.0), bevel=0.06)
    k.cyl("DarkMetal", (0.0, -1.6, 4.3), "y", 0.12, 0.6, seg=8)
    k.elbow("RedPaint", (0.0, -2.0, 4.3), "xz", 0.75, 0.08, 0, 360, seg=16, seg_minor=6)
    for z in (1.5, 10.0):
        k.box("DarkMetal", (-0.15, 0.15), (-1.5, 0.0), (z - 0.15, z + 0.15))
    k.col_box((-0.6, 0.6), (-1.6, 0), (0, 14))


def duct_run(k):
    """Orange round ventilation duct, 16 long along X, hung on straps from a purlin 5 studs above its centre
    (origin at the strap tops, z = 0; place the run directly under a purlin)."""
    zc = -5.0
    k.cyl("OrangePaint", (0.0, 0.0, zc), "x", 1.1, 16.0, seg=16)
    for x in (-7.9, 0.0):
        k.cyl("DarkMetal", (x, 0.0, zc), "x", 1.2, 0.25, seg=16)
    for x in (-4.0, 4.0):
        k.cyl("DarkMetal", (x, 0.0, zc), "x", 1.16, 0.12, seg=16)
        k.cyl("DarkMetal", (x, 0.0, (zc + 1.16) / 2), "z", 0.05, -(zc + 1.16), seg=4)
        k.box("DarkMetal", (x - 0.3, x + 0.3), (-0.3, 0.3), (-0.12, 0.0))


def hvac_unit(k):
    """Rooftop package HVAC unit 8 x 5 x 4 with condenser fans, louvres and duct drop."""
    k.box("DarkMetal", (-4.2, 4.2), (-2.7, 2.7), (0.0, 0.4))
    k.box("Galvanized", (-4.0, 4.0), (-2.5, 2.5), (0.4, 4.0), bevel=0.1)
    for x in (-1.3, 1.3):
        k.box("DarkMetal", (x - 0.02, x + 0.02), (-2.55, -2.5), (0.5, 3.9))
    for i in range(7):
        z = 0.9 + i * 0.35
        k.box("DarkMetal", (-3.7, -1.6), (-2.62, -2.48), (z, z + 0.14))
    for x in (-2.0, 2.0):
        k.cyl("DarkMetal", (x, 0.0, 4.15), "z", 1.4, 0.3, seg=16)
        k.cyl("Galvanized", (x, 0.0, 4.32), "z", 1.3, 0.05, seg=16)
        for a in (0, 60, 120):
            with k.xf(loc=(x, 0.0, 4.36), rot_z=a):
                k.box("DarkMetal", (-1.25, 1.25), (-0.05, 0.05), (0.0, 0.05))
    k.box("Galvanized", (2.6, 3.8), (1.2, 2.4), (4.0, 4.7), bevel=0.05)
    k.col_box((-4.2, 4.2), (-2.7, 2.7), (0, 4.5))


def ac_condenser(k):
    """Small split-system condenser (3 x 1.5 x 2.6), fan on -Y."""
    k.box("PaintWhite", (-1.5, 1.5), (-0.75, 0.75), (0.25, 2.6), bevel=0.1)
    k.cyl("DarkMetal", (-0.3, -0.77, 1.45), "y", 0.9, 0.06, seg=16)
    for i in range(5):
        k.box("DarkMetal", (-1.2, 0.6), (-0.82, -0.78), (0.7 + i * 0.38, 0.74 + i * 0.38))
    k.box("DarkMetal", (-1.4, 1.4), (-0.6, 0.6), (0.0, 0.25))
    k.cyl("Galvanized", (1.2, 0.8, 1.0), "y", 0.08, 0.6, seg=6)
    k.col_box((-1.5, 1.5), (-0.75, 0.75), (0, 2.6))


def antenna_mast(k):
    """Rooftop comms mast (12 tall) with dish and guy-plate."""
    k.box("DarkMetal", (-0.7, 0.7), (-0.7, 0.7), (0.0, 0.2))
    k.cyl("Galvanized", (0.0, 0.0, 6.0), "z", 0.12, 12.0, seg=8)
    for z in (4.0, 8.0, 11.0):
        k.cyl("Galvanized", (0.0, 0.0, z), "x", 0.05, 2.4 if z < 11 else 1.4, seg=6)
    with k.xf(loc=(0.0, -0.5, 7.0), rot_x=80):
        k.lathe("PaintWhite", 0.0, 0.0, [(0.0, 0.0), (0.6, 0.06), (1.0, 0.25), (1.02, 0.3), (0.0, 0.08)], seg=16)
    k.cyl("RedPaint", (0.0, 0.0, 12.1), "z", 0.14, 0.25, seg=8)


def elec_cabinet(k):
    """Outdoor electrical cabinet 3 x 1.2 x 5 against a wall (back on y = 0), conduits rising to 9."""
    k.box("DarkMetal", (-1.6, 1.6), (-1.3, 0.0), (0.0, 0.3))
    k.box("Galvanized", (-1.5, 1.5), (-1.25, 0.0), (0.3, 5.0), bevel=0.06)
    k.box("DarkMetal", (-0.02, 0.02), (-1.28, -1.24), (0.4, 4.9))
    for x in (-0.3, 0.3):
        k.box("DarkMetal", (x - 0.06, x + 0.06), (-1.4, -1.25), (2.4, 3.0))
    for i in range(4):
        k.box("DarkMetal", (-1.2, -0.4), (-1.29, -1.25), (0.8 + i * 0.25, 0.9 + i * 0.25))
    sign_plate(k, "Danger", 0.75, 3.9, 0.55, y=-1.25, depth=0.01)
    for x in (-0.9, 0.0, 0.9):
        k.cyl("DarkMetal", (x, -0.4, 6.9), "z", 0.13, 3.8, seg=8)
        for z in (6.0, 7.8):
            k.box("DarkMetal", (x - 0.2, x + 0.2), (-0.65, 0.0), (z - 0.08, z + 0.08))     # conduit straps
    # wall-mounted junction box the conduits run into
    k.box("Galvanized", (-1.15, 1.15), (-0.75, 0.0), (8.8, 10.2), bevel=0.05)
    k.box("DarkMetal", (-0.95, 0.95), (-0.8, -0.74), (9.0, 10.0))
    k.col_box((-1.6, 1.6), (-1.3, 0), (0, 5))


def transformer(k):
    """Pad-mounted transformer (6 x 4.5 x 5) with cooling fins and a fenced warning sign."""
    k.box("ConcreteWall", (-3.5, 3.5), (-2.8, 2.8), (0.0, 0.5), bevel=0.06)
    k.box("OliveMetal", (-2.6, 2.6), (-1.8, 1.8), (0.5, 4.8), bevel=0.1)
    for i in range(9):
        x = -2.2 + i * 0.55
        k.box("OliveMetal", (x - 0.06, x + 0.06), (-2.4, -1.8), (1.0, 4.0))
        k.box("OliveMetal", (x - 0.06, x + 0.06), (1.8, 2.4), (1.0, 4.0))
    for x in (-1.4, 0.0, 1.4):
        k.cyl("Galvanized", (x, 0.0, 5.2), "z", 0.25, 0.8, seg=8)
        k.cyl("PaintWhite", (x, 0.0, 5.7), "z", 0.18, 0.4, seg=8)
    sign_plate(k, "Danger", 0.0, 3.2, 0.8, y=-2.4, depth=0.02)
    k.col_box((-3.5, 3.5), (-2.8, 2.8), (0, 5))


def generator(k):
    """Diesel generator set on a skid (8 x 3.6 x 4.6): engine, radiator, alternator, exhaust."""
    k.box("DarkMetal", (-4.0, 4.0), (-1.8, 1.8), (0.0, 0.5), bevel=0.05)
    k.box("OliveMetal", (-3.6, 0.8), (-1.4, 1.4), (0.5, 3.4), bevel=0.15)
    k.box("DarkMetal", (-3.4, 0.6), (-1.45, -1.4), (1.0, 2.6))
    k.cyl("OliveMetal", (2.2, 0.0, 2.0), "x", 1.25, 2.6, seg=16)
    k.box("Galvanized", (-4.0, -3.6), (-1.6, 1.6), (0.5, 4.2), bevel=0.05)
    for i in range(10):
        k.box("DarkMetal", (-4.08, -3.98), (-1.4, 1.4), (0.8 + i * 0.32, 0.9 + i * 0.32))
    k.cyl("DarkMetal", (-1.0, 0.6, 4.2), "z", 0.25, 1.8, seg=8)
    k.elbow("DarkMetal", (-1.0, 0.0, 5.1), "yz", 0.6, 0.25, 0, 90, seg=4)
    k.box("DarkMetal", (0.8, 3.6), (1.4, 1.75), (0.5, 1.4))
    k.box("RedPaint", (-2.6, -1.6), (-1.48, -1.42), (2.7, 3.2))
    k.col_box((-4, 4), (-1.8, 1.8), (0, 4.4))


def compressor(k):
    """Horizontal air receiver with motor and belt guard (6.5 x 2.6 x 4.2)."""
    for x in (-2.2, 2.2):
        k.box("DarkMetal", (x - 0.3, x + 0.3), (-1.2, 1.2), (0.0, 0.9))
    k.cyl("Galvanized", (0.0, 0.0, 2.0), "x", 1.2, 5.6, seg=16)
    k.box("OliveMetal", (-2.5, -0.5), (-1.0, 0.6), (3.2, 4.3), bevel=0.12)
    k.cyl("DarkMetal", (1.0, -0.2, 3.7), "y", 0.8, 1.4, seg=16)
    k.box("OrangePaint", (0.2, 1.8), (0.55, 0.85), (3.1, 4.4), bevel=0.06)
    k.cyl("DarkMetal", (2.9, 0.0, 3.3), "z", 0.25, 0.4, seg=8)
    k.col_box((-3.25, 3.25), (-1.3, 1.3), (0, 4.4))


def machine_tool(k):
    """Industrial lathe/mill block (7 x 3 x 5) on a cabinet base with control box."""
    k.box("OliveMetal", (-3.5, 3.5), (-1.3, 1.3), (0.0, 2.6), bevel=0.1)
    k.box("DarkMetal", (-3.3, 3.3), (-1.0, 0.6), (2.6, 3.0))
    k.box("OliveMetal", (-3.4, -1.6), (-1.2, 1.2), (3.0, 5.0), bevel=0.12)
    k.cyl("Galvanized", (-1.2, -0.2, 3.9), "x", 0.6, 0.8, seg=16)
    k.cyl("DarkMetal", (0.8, -0.2, 3.9), "x", 0.18, 3.6, seg=8)
    k.box("OliveMetal", (1.6, 2.6), (-0.9, 0.5), (3.0, 4.4), bevel=0.08)
    k.box("DarkMetal", (2.6, 3.4), (-1.4, -0.8), (3.6, 5.2), bevel=0.04)
    k.box("RedPaint", (2.8, 3.1), (-1.45, -1.4), (4.6, 4.9))
    k.box("Hazard", (-3.5, 3.5), (-1.31, -1.29), (0.0, 0.35))
    k.col_box((-3.5, 3.5), (-1.4, 1.3), (0, 5))


def workbench(k):
    """Steel workbench 7 x 3 with timber top, vise, pegboard and tools."""
    k.box("Wood", (-3.5, 3.5), (-1.5, 1.5), (3.0, 3.35), bevel=0.04)
    for x in (-3.2, 3.2):
        for y in (-1.2, 1.2):
            k.box("DarkMetal", (x - 0.15, x + 0.15), (y - 0.15, y + 0.15), (0.0, 3.0))
    k.box("DarkMetal", (-3.3, 3.3), (-1.3, 1.3), (0.8, 0.95))
    k.box("RedPaint", (1.0, 3.1), (-1.2, 1.2), (0.95, 2.7), bevel=0.06)
    for i in range(3):
        k.box("DarkMetal", (1.1, 3.0), (-1.25, -1.2), (1.4 + i * 0.5, 1.45 + i * 0.5))
    k.box("Cardboard", (-3.5, 3.5), (1.4, 1.55), (3.35, 6.5))
    k.box("DarkMetal", (-2.8, -1.8), (-1.6, -0.9), (3.35, 3.85), bevel=0.04)
    k.cyl("DarkMetal", (-2.3, -1.8, 3.6), "y", 0.06, 0.8, seg=6)
    for x in (-1.0, -0.2, 0.6):
        k.box("DarkMetal", (x, x + 0.15), (1.2, 1.4), (4.4, 5.6))
    k.box("DarkMetal", (-0.5, 0.6), (-0.4, 0.4), (3.35, 3.75), bevel=0.03)
    k.col_box((-3.5, 3.5), (-1.5, 1.5), (0, 3.4))


def pallet_rack(k, full=True):
    """Pallet racking bay 9 wide x 3.6 deep x 12 high: blue uprights, orange beams, 3 levels of goods."""
    w, d, h = 9.0, 3.6, 12.0
    for x in (-w / 2, w / 2 - 0.3):
        for y in (-d / 2, d / 2 - 0.3):
            k.box("BluePaint", (x, x + 0.3), (y, y + 0.3), (0.0, h), bevel=0.03)
        for z in (1.0, 4.0, 7.0, 10.0):
            k.beam_between("BluePaint", (x + 0.15, -d / 2 + 0.3, z), (x + 0.15, d / 2 - 0.3, z + 1.6), 0.1, 0.1)
    levels = (0.0, 4.0, 8.0)
    for z in levels[1:]:
        for y in (-d / 2, d / 2 - 0.3):
            k.box("OrangePaint", (-w / 2 + 0.3, w / 2 - 0.3), (y, y + 0.3), (z - 0.45, z), bevel=0.03)
        k.box("Galvanized", (-w / 2 + 0.3, w / 2 - 0.3), (-d / 2 + 0.3, d / 2 - 0.3), (z - 0.12, z - 0.05))
    rnd = random.Random(23 if full else 29)
    for z in levels:
        for xc in (-2.2, 2.2):
            if not full and rnd.random() < 0.45:
                continue
            kind = rnd.random()
            k.box("Wood", (xc - 1.9, xc + 1.9), (-1.6, 1.6), (z + 0.05, z + 0.45), bevel=0.02)
            if kind < 0.6:
                hh = rnd.uniform(1.8, 3.0)
                k.box("Cardboard", (xc - 1.8, xc + 1.8), (-1.5, 1.5), (z + 0.45, z + 0.45 + hh), bevel=0.05)
                k.box("Cardboard", (xc - 1.82, xc + 1.82), (-1.0, -0.6), (z + 0.45, z + 0.45 + hh + 0.02))
            else:
                for dx in (-0.95, 0.95):
                    k.cyl("BluePaint" if kind < 0.8 else "DarkMetal", (xc + dx, 0.0, z + 0.45 + 1.4), "z", 0.85,
                          2.8, seg=12)
    k.col_box((-w / 2, w / 2), (-d / 2, d / 2), (0, h))


def pallet_rack_full(k):
    pallet_rack(k, True)


def pallet_rack_sparse(k):
    pallet_rack(k, False)


def shelf_unit(k):
    """Light steel shelving 6 x 2 x 7.5 with bins and parts boxes (against a wall, back on y = 0)."""
    w, d, h = 6.0, 2.0, 7.5
    for x in (-w / 2, w / 2 - 0.2):
        for y in (-d, -0.2):
            k.box("Galvanized", (x, x + 0.2), (y, y + 0.2), (0.0, h))
    rnd = random.Random(31)
    for i, z in enumerate((0.4, 2.2, 4.0, 5.8, 7.3)):
        k.box("Galvanized", (-w / 2, w / 2), (-d, 0.0), (z, z + 0.12), bevel=0.02)
        if z > 7:
            continue
        x = -w / 2 + 0.3
        while x < w / 2 - 1.0:
            bw = rnd.uniform(0.8, 1.6)
            bh = rnd.uniform(0.6, 1.4)
            mat = rnd.choice(("Cardboard", "Cardboard", "BluePaint", "RedPaint"))
            k.box(mat, (x, x + bw), (-d + 0.2, -0.2), (z + 0.12, z + 0.12 + bh), bevel=0.04)
            x += bw + rnd.uniform(0.1, 0.6)
    k.col_box((-w / 2, w / 2), (-d, 0), (0, h))


def dumpster(k):
    """Industrial waste skip 8 x 5 x 4.6 with sloped front, lids and casters."""
    pts = [(-2.5, 0.6), (2.5, 0.6), (2.5, 4.4), (-3.1, 4.4)]
    k.prism("ContainerGreen", pts, "x", -4.0, 4.0)
    k.box("DarkMetal", (-4.15, 4.15), (-3.25, 2.65), (4.3, 4.6), bevel=0.05)
    with k.xf(loc=(0.0, 2.6, 4.6), rot_x=-12):
        k.box("Rubber", (-4.0, 0.0), (-5.8, 0.0), (0.0, 0.15), bevel=0.04)
    k.box("Rubber", (0.0, 4.0), (-3.2, 2.6), (4.6, 4.75), bevel=0.04)
    for x in (-3.2, 3.2):
        for y in (-1.8, 1.8):
            k.cyl("DarkMetal", (x, y, 0.35), "y", 0.32, 0.3, seg=12)
            k.box("DarkMetal", (x - 0.25, x + 0.25), (y - 0.25, y + 0.25), (0.6, 0.8))
    for x in (-4.05, 4.05):
        k.box("DarkMetal", (x - 0.1, x + 0.1), (-1.0, 1.0), (2.8, 3.2))
    k.col_box((-4.15, 4.15), (-3.2, 2.6), (0, 4.7))


def forklift(k):
    """Counterbalance forklift (7.5 long) with overhead guard, mast and forks toward -Y."""
    k.box("PaintYellow", (-1.7, 1.7), (-1.5, 3.4), (0.7, 2.8), bevel=0.2)
    k.box("DarkMetal", (-1.8, 1.8), (2.6, 4.0), (0.6, 3.4), bevel=0.25)
    k.box("Fabric", (-0.8, 0.8), (1.0, 2.2), (2.8, 3.4), bevel=0.15)
    k.box("Fabric", (-0.8, 0.8), (2.0, 2.4), (3.4, 4.8), bevel=0.12)
    for x in (-1.5, 1.5):
        for y in (-0.8, 2.4):
            k.box("DarkMetal", (x - 0.12, x + 0.12), (y - 0.12, y + 0.12), (2.8, 7.0))
    k.box("DarkMetal", (-1.6, 1.6), (-0.9, 2.5), (6.9, 7.2))
    for i in range(5):
        y = -0.6 + i * 0.7
        k.box("DarkMetal", (-1.5, 1.5), (y - 0.06, y + 0.06), (7.0, 7.25))
    for x in (-1.1, 1.1):
        k.box("DarkMetal", (x - 0.2, x + 0.2), (-1.9, -1.6), (0.3, 7.6))
    k.box("DarkMetal", (-1.3, 1.3), (-2.05, -1.85), (1.0, 2.6))
    for x in (-0.8, 0.8):
        k.box("DarkMetal", (x - 0.25, x + 0.25), (-5.4, -2.0), (0.6, 0.78))
        k.box("DarkMetal", (x - 0.25, x + 0.25), (-2.2, -2.0), (0.6, 2.4))
    with k.xf(loc=(0.0, 0.6, 3.4), rot_x=-25):
        k.cyl("Rubber", (0.0, 0.0, 0.45), "z", 0.06, 0.9, seg=6)
        k.cyl("Rubber", (0.0, 0.0, 0.9), "z", 0.45, 0.08, seg=12)
    for x in (-1.65, 1.65):
        k.cyl("Rubber", (x, -0.6, 0.85), "x", 0.85, 0.7, seg=16)
        k.cyl("Galvanized", (x * 1.01, -0.6, 0.85), "x", 0.4, 0.72, seg=12)
        k.cyl("Rubber", (x, 2.9, 0.65), "x", 0.65, 0.6, seg=16)
    k.box("LampWarm", (-1.4, -1.0), (-1.0, -0.8), (6.5, 6.8))
    k.col_box((-1.8, 1.8), (-2.1, 4.0), (0, 7.2))
    k.col_box((-1.1, 1.1), (-5.4, -2.1), (0, 1.0))


def porta_potty(k):
    k.box("BluePaint", (-2.0, 2.0), (-2.0, 2.0), (0.3, 7.6), bevel=0.15)
    k.box("PaintWhite", (-2.15, 2.15), (-2.15, 2.15), (7.6, 8.2), bevel=0.2)
    k.box("DarkMetal", (-2.1, 2.1), (-2.1, 2.1), (0.0, 0.3))
    k.box("BluePaint", (-1.5, 1.5), (-2.1, -2.0), (0.6, 7.2), bevel=0.04)
    k.box("PaintWhite", (0.9, 1.3), (-2.18, -2.1), (3.6, 4.0))
    k.cyl("DarkMetal", (1.4, 1.4, 8.6), "z", 0.15, 1.2, seg=8)
    for i in range(4):
        k.box("DarkMetal", (-1.0, 1.0), (-2.05, -2.0), (6.4 + i * 0.2, 6.48 + i * 0.2))
    k.col_box((-2.1, 2.1), (-2.1, 2.1), (0, 8.2))


def tire_stack(k):
    for i, (dx, dy) in enumerate(((0.0, 0.0), (0.15, -0.1), (-0.12, 0.08))):
        z = 0.42 + i * 0.84
        k.elbow("Rubber", (dx, dy, z), "xy", 1.05, 0.42, 0, 360, seg=16, seg_minor=8)
    k.col_box((-1.6, 1.6), (-1.6, 1.6), (0, 2.5))


def debris_concrete(k):
    """Broken slab pieces with exposed rebar (scattered rubble, about 6 x 5)."""
    rnd = random.Random(41)
    for i in range(6):
        x, y = rnd.uniform(-2.4, 2.4), rnd.uniform(-2.0, 2.0)
        w, d, h = rnd.uniform(0.8, 2.4), rnd.uniform(0.6, 1.8), rnd.uniform(0.3, 0.7)
        with k.xf(loc=(x, y, h * 0.5), rot_z=rnd.uniform(0, 180), rot_x=rnd.uniform(-12, 12)):
            k.box("ConcreteWall", (-w / 2, w / 2), (-d / 2, d / 2), (-h / 2, h / 2), bevel=0.1)
            if i % 2 == 0:
                k.cyl_between("DarkMetal", (-w / 2, 0.0, 0.0), (-w / 2 - 0.9, 0.2, 0.5),
                              0.05, seg=4)
    k.col_box((-3, 3), (-2.5, 2.5), (0, 0.6))


def debris_pipes(k):
    rnd = random.Random(43)
    for i in range(4):
        with k.xf(loc=(rnd.uniform(-1.5, 1.5), rnd.uniform(-1.0, 1.0), 0.0), rot_z=rnd.uniform(-30, 30)):
            r = rnd.choice((0.3, 0.42, 0.55))
            k.cyl("Galvanized" if i % 2 else "DarkMetal", (0.0, 0.0, r + (0.6 if i == 3 else 0.0)), "x", r,
                  rnd.uniform(4.0, 7.0), seg=12)
    k.col_box((-3.5, 3.5), (-1.5, 1.5), (0, 1.4))


def scrap_heap(k):
    """Pile of scrapped machinery: bent sheets, beams, a drum and a broken housing (yard landmark)."""
    rnd = random.Random(47)
    k.prism("Debris", [(-5.0, 0.0), (5.0, 0.0), (3.0, 1.4), (-2.5, 1.8)], "y", -3.5, 3.5)
    with k.xf(loc=(-1.0, 0.5, 1.4), rot_z=20, rot_y=-14):
        k.box("OliveMetal", (-2.0, 2.0), (-1.4, 1.4), (0.0, 2.4), bevel=0.15)
        k.box("DarkMetal", (-2.1, -1.2), (-1.5, 1.5), (0.4, 2.0))
    for i in range(5):
        with k.xf(loc=(rnd.uniform(-3.5, 3.5), rnd.uniform(-2.5, 2.5), rnd.uniform(0.8, 1.8)),
                  rot_z=rnd.uniform(0, 180), rot_y=rnd.uniform(-35, 35)):
            if i % 2:
                k.box("DarkMetal", (-3.0, 3.0), (-0.25, 0.25), (-0.3, 0.3))
            else:
                k.box("RoofSheet", (-2.0, 2.0), (-1.5, 1.5), (-0.05, 0.05))
    with k.xf(loc=(3.2, -1.6, 1.1), rot_y=88):
        k.lathe("RedPaint", 0.0, 0.0, [(0.0, 0.0), (1.1, 0.0), (1.1, 3.2), (0.0, 3.2)], seg=12, z0=-1.1)
    k.col_box((-5, 5), (-3.5, 3.5), (0, 2.4))


def puddle(k):
    """Shallow rain puddle decal (irregular, about 7 x 5), 0.02 thick."""
    rnd = random.Random(53)
    pts = []
    for i in range(14):
        a = 2 * math.pi * i / 14
        r = 1.0 + 0.25 * math.sin(a * 3 + 1.3) + rnd.uniform(-0.08, 0.08)
        pts.append((3.5 * r * math.cos(a), 2.4 * r * math.sin(a)))
    k.prism("Water", pts, "z", 0.0, 0.025)


def _blob(seed, rx, ry, n=16, wobble=0.22):
    rnd = random.Random(seed)
    ph = rnd.uniform(0, 6.28)
    pts = []
    for i in range(n):
        a = 2 * math.pi * i / n
        r = 1.0 + wobble * math.sin(a * 3 + ph) + rnd.uniform(-wobble * 0.4, wobble * 0.4)
        pts.append((rx * r * math.cos(a), ry * r * math.sin(a)))
    return pts


def ground_patch(k):
    """Darker poured-concrete repair patch (about 10 x 6) on the yard slab - breaks up the joint grid without reading
    as a hole (the reference shows patched, stained slabs rather than black asphalt)."""
    k.prism("ConcreteFloor", _blob(61, 5.0, 3.0, n=18, wobble=0.12), "z", 0.0, 0.03)


def dirt_patch(k):
    """Blown-in dirt and grit (about 11 x 7) collecting against walls and in corners."""
    k.prism("Gravel", _blob(67, 5.5, 3.5, n=18, wobble=0.25), "z", 0.0, 0.04)


def cable_spool(k):
    """Wooden cable drum standing on its rims (axis along X), cable still wound on."""
    r, w = 1.7, 2.2
    for x in (-w / 2 + 0.15, w / 2 - 0.15):
        k.cyl("Wood", (x, 0.0, r), "x", r, 0.3, seg=16)
    k.cyl("DarkMetal", (0.0, 0.0, r), "x", 1.15, w - 0.6, seg=16)
    k.cyl("Wood", (0.0, 0.0, r), "x", 0.5, w + 0.1, seg=12)
    k.col_box((-w / 2, w / 2), (-r, r), (0, 2 * r))


def cinder_blocks(k):
    """Stack of concrete blocks on a pallet, top course partly taken."""
    pallet(k)
    rnd = random.Random(71)
    for layer in range(3):
        for ix in range(2):
            for iy in range(3):
                if layer == 2 and rnd.random() < 0.45:
                    continue
                x = -0.95 + ix * 1.9
                y = -1.25 + iy * 1.25
                z = 0.6 + layer * 0.95
                k.box("ConcreteWall", (x - 0.9, x + 0.9), (y - 0.58, y + 0.58), (z, z + 0.9), bevel=0.04)
    k.col_box((-2, 2), (-2, 2), (0, 3.5))


def pipe_stack(k):
    """Spare pipe sections stacked on timber bearers (10 long)."""
    for x in (-3.0, 3.0):
        k.box("Wood", (x - 0.3, x + 0.3), (-1.9, 1.9), (0.0, 0.45), bevel=0.03)
    r = 0.42
    rows = [(-1.3, -0.45, 0.4, 1.25), (-0.88, 0.0, 0.85), (-0.44, 0.44)]
    for j, ys in enumerate(rows):
        for y in ys:
            k.cyl("Galvanized" if (j + int(y * 10)) % 3 else "DarkMetal", (0.0, y, 0.45 + r + j * 2 * r * 0.87), "x",
                  r, 10.0 - j * 0.4, seg=12)
    k.col_box((-5, 5), (-1.9, 1.9), (0, 0.45 + 2 * r * 2.8))


def wall_vent_fan(k):
    """Louvred extract fan box on a wall (back on y = 0, origin at its centre)."""
    k.box("Galvanized", (-1.6, 1.6), (-0.7, 0.0), (-1.6, 1.6), bevel=0.06)
    k.cyl("DarkMetal", (0.0, -0.72, 0.0), "y", 1.25, 0.04, seg=16)
    for i in range(5):
        z = -1.0 + i * 0.5
        k.box("DarkMetal", (-1.3, 1.3), (-0.8, -0.72), (z - 0.05, z + 0.05))
    k.cyl("DarkMetal", (0.0, -0.82, 0.0), "y", 0.25, 0.08, seg=8)
    k.col_box((-1.6, 1.6), (-0.7, 0.0), (-1.6, 1.6))


def ws_floor(k):
    """Workshop floor plate 12 x 12 (0.25 thick, sits on the yard)."""
    k.box("ConcreteFloor", (-6, 6), (-6, 6), (0.0, 0.25))
    k.col_box((-6, 6), (-6, 6), (0, 0.25))


def ws_roof(k):
    """Workshop roof bay 12 x 12: blue-grey corrugated sheet on two steel beams (origin at the sheet top)."""
    k.box("RoofBlue", (-6, 6), (-6, 6), (-0.3, 0.0))
    for y in (-3.0, 3.0):
        k.box("DarkMetal", (-6, 6), (y - 0.25, y + 0.25), (-1.3, -0.3))
    k.col_box((-6, 6), (-6, 6), (-0.3, 0.0))


def ws_roof_edge(k):
    """Workshop roof edge: fascia + gutter, 12 long, mounted on the wall top (exterior toward -Y)."""
    k.box("OliveMetal", (-6, 6), (-0.9, 0.1), (-0.6, 0.35), bevel=0.05)
    k.box("DarkMetal", (-6, 6), (-1.1, -0.85), (-0.5, 0.2))


def sign_post(k):
    """Freestanding speed sign on a galvanised post."""
    k.cyl("Galvanized", (0.0, 0.0, 3.5), "z", 0.12, 7.0, seg=8)
    sign_plate(k, "Speed10", 0.0, 6.0, 1.6, y=-0.15, depth=0.05)
    k.col_box((-0.15, 0.15), (-0.15, 0.15), (0, 7))


def _sign_module(name, height):
    def fn(k):
        sign_plate(k, name, 0.0, height / 2, height, y=0.0, depth=0.06)
    return fn


def scale_figure(k):
    """Render-only blocky avatar (5.2 studs) for scale in QC renders - not exported to Roblox."""
    k.box("FigureLegs", (-1.0, -0.02), (-0.5, 0.5), (0.0, 2.0))
    k.box("FigureLegs", (0.02, 1.0), (-0.5, 0.5), (0.0, 2.0))
    k.box("FigureTorso", (-1.0, 1.0), (-0.5, 0.5), (2.0, 4.0), bevel=0.03)
    k.box("Figure", (-2.0, -1.0), (-0.5, 0.5), (2.0, 4.0), bevel=0.03)
    k.box("Figure", (1.0, 2.0), (-0.5, 0.5), (2.0, 4.0), bevel=0.03)
    k.box("Figure", (-0.6, 0.6), (-0.6, 0.6), (4.0, 5.2), bevel=0.15, seg=2)


# ----------------------------------------------------------------------------------------------------------------------
# Registry. category drives the Blender collection, the Roblox folder and the doc table.
# ----------------------------------------------------------------------------------------------------------------------
def _m(fn, cat, desc, origin="bottom", export=True):
    return dict(fn=fn, category=cat, desc=desc, origin=origin, export=export)


MODULES = {
    # Warehouse
    "WH_BaySolid":      _m(wh_bay_solid, "Warehouse", "16-wide wall bay: tilt-up concrete, olive cladding, pilaster"),
    "WH_BayWindow":     _m(wh_bay_window, "Warehouse", "Wall bay with two high windows (one broken)"),
    "WH_BayDock":       _m(wh_bay_dock, "Warehouse", "Wall bay with closed roll-up dock door (sill at 4)"),
    "WH_BayDockOpen":   _m(wh_bay_dock_open, "Warehouse", "Wall bay with open roll-up dock door"),
    "WH_BayDrive":      _m(wh_bay_drive, "Warehouse", "Ground-level drive-in door (open) with interior ramp"),
    "WH_BayDoor":       _m(wh_bay_door, "Warehouse", "Personnel door (open) with stoop, steps, canopy, lamp"),
    "WH_Corner":        _m(wh_corner, "Warehouse", "Corner column"),
    "WH_GableTop":      _m(wh_gable_top, "Warehouse", "Gable triangle above eave, louvre, barge flashing", "eave"),
    "WH_Roof":          _m(wh_roof, "Warehouse", "Half-span roof bay with skylight and purlins", "eave"),
    "WH_RoofEndL":      _m(wh_roof_end_l, "Warehouse", "Roof bay with barge trim on -X", "eave"),
    "WH_RoofEndR":      _m(wh_roof_end_r, "Warehouse", "Roof bay with barge trim on +X", "eave"),
    "WH_Ridge":         _m(wh_ridge, "Warehouse", "Ridge cap with roof ventilator", "eave"),
    "WH_Truss":         _m(wh_truss, "Warehouse", "Interior roof truss across the 48 span", "eave"),
    "WH_Column":        _m(wh_column, "Warehouse", "Interior steel column (place at floor level 4)"),
    "WH_Floor":         _m(wh_floor, "Warehouse", "Interior floor slab bay 16 x 46, top at 4"),
    "WH_Dock":          _m(wh_dock, "Warehouse", "Loading dock platform 16 x 8 x 4 with bumpers"),
    "WH_DockSteps":     _m(wh_dock_steps, "Warehouse", "Concrete steps up to the dock with rails"),
    # Admin
    "AD_BaySolid":      _m(ad_bay_solid, "Admin", "12-wide storey bay: olive frame + concrete infill"),
    "AD_BayWindow":     _m(ad_bay_window, "Admin", "Storey bay with ribbon window"),
    "AD_BayWindowBroken": _m(ad_bay_window_broken, "Admin", "Ribbon window with shattered panes"),
    "AD_BayWindowBoarded": _m(ad_bay_window_boarded, "Admin", "Ribbon window boarded up"),
    "AD_BayEntrance":   _m(ad_bay_entrance, "Admin", "Glass entrance doors, canopy, site sign, lamps"),
    "AD_BayShutter":    _m(ad_bay_shutter, "Admin", "Storey bay with roll-up shutter"),
    "AD_Corner":        _m(ad_corner, "Admin", "Frame corner column (one storey)"),
    "AD_Parapet":       _m(ad_parapet, "Admin", "Roof parapet 12 wide with coping"),
    "AD_ParapetCorner": _m(ad_parapet_corner, "Admin", "Parapet corner"),
    "AD_RoofSlab":      _m(ad_roof_slab, "Admin", "12 x 12 roof slab (origin at top)", "top"),
    "AD_FloorSlab":     _m(ad_floor_slab, "Admin", "12 x 12 upper floor slab (origin at top)", "top"),
    "AD_GroundSlab":    _m(ad_ground_slab, "Admin", "12 x 12 ground-floor plinth, top at 2.4"),
    "AD_Railing":       _m(ad_railing, "Admin", "Terrace railing 12 wide"),
    "AD_EntryStairs":   _m(ad_entry_stairs, "Admin", "Entrance steps up to the plinth"),
    "AD_InteriorWall":  _m(ad_interior_wall, "Admin", "Interior partition with doorway"),
    "AD_BayDoor":       _m(ad_bay_door, "Admin", "Storey bay with an open steel door and lamp"),
    "OfficeDesk":       _m(office_desk, "Admin", "Steel office desk with monitor and papers"),
    "OfficeChair":      _m(office_chair, "Admin", "Swivel office chair"),
    "FilingCabinet":    _m(filing_cabinet, "Admin", "Filing cabinet, one drawer open"),
    "SteelStair":       _m(steel_stair, "Admin", "Steel stair flight, rise 6.6"),
    "SteelLanding":     _m(steel_landing, "Admin", "Steel landing at 6.6"),
    # Site
    "GroundSlab":       _m(ground_slab, "Site", "32 x 32 yard slab (origin at top)", "top"),
    "GroundGravel":     _m(ground_gravel, "Site", "32 x 32 gravel outside the fence (top at -0.2)", "top"),
    "RoadStraight":     _m(road_straight, "Site", "Road 16 long x 24 wide with markings"),
    "RoadJunction":     _m(road_junction, "Site", "Road segment open on -Y for a T-junction"),
    "RoadCurve":        _m(road_curve, "Site", "Quarter-circle road, centreline radius 28", "center"),
    "Curb":             _m(curb, "Site", "Concrete curb 16 long"),
    "FencePanel":       _m(fence_panel, "Site", "Chain-link panel 10 wide with barbed wire"),
    "FencePanelDamaged": _m(fence_panel_damaged, "Site", "Chain-link panel with a torn hole"),
    "FencePost":        _m(fence_post, "Site", "End / corner fence post"),
    "FenceGate":        _m(fence_gate, "Site", "Sliding gate leaf 20 wide"),
    "LightPole":        _m(light_pole, "Site", "Street light 24 tall"),
    "WallLamp":         _m(wall_lamp, "Site", "Wall pack light (origin = mounting point on the wall)", "mount"),
    "StripLight":       _m(strip_light, "Site", "Hanging fluorescent fixture (1.2 chains)", "top"),
    "HighBayLight":     _m(high_bay_light, "Warehouse", "Fluorescent on 7-stud chains (hang from a purlin)", "top"),
    "RoofLamp":         _m(roof_lamp, "Site", "Roof floodlight mast"),
    "GuardBooth":       _m(guard_booth, "Site", "Gatehouse"),
    "BoomGate":         _m(boom_gate, "Site", "Boom barrier"),
    "SignPost":         _m(sign_post, "Site", "Speed sign on a post"),
    "Puddle":           _m(puddle, "Site", "Rain puddle decal"),
    "GroundPatch":      _m(ground_patch, "Site", "Concrete repair patch decal"),
    "DirtPatch":        _m(dirt_patch, "Site", "Dirt / grit patch decal"),
    "WS_Floor":         _m(ws_floor, "Admin", "Workshop floor plate 12 x 12"),
    "WS_Roof":          _m(ws_roof, "Admin", "Workshop corrugated roof bay 12 x 12 (origin at top)", "top"),
    "WS_RoofEdge":      _m(ws_roof_edge, "Admin", "Workshop fascia + gutter 12 (origin = wall top)", "mount"),
    "CableSpool":       _m(cable_spool, "Props", "Wooden cable drum"),
    "CinderBlocks":     _m(cinder_blocks, "Props", "Pallet of concrete blocks"),
    "PipeStack":        _m(pipe_stack, "Props", "Spare pipes on bearers"),
    "WallVentFan":      _m(wall_vent_fan, "Props", "Louvred wall extract fan (origin = centre on wall)", "mount"),
    # Containers
    "Container40_Orange": _m(_container_fn(40.0, "ContainerOrange"), "Containers", "40 ft container, orange"),
    "Container40_Green":  _m(_container_fn(40.0, "ContainerGreen"), "Containers", "40 ft container, green"),
    "Container40_Blue":   _m(_container_fn(40.0, "ContainerBlue"), "Containers", "40 ft container, blue"),
    "Container20_Orange": _m(_container_fn(20.0, "ContainerOrange"), "Containers", "20 ft container, orange"),
    "Container20_Grey":   _m(_container_fn(20.0, "ContainerGrey"), "Containers", "20 ft container, grey"),
    "Container20_Blue":   _m(_container_fn(20.0, "ContainerBlue"), "Containers", "20 ft container, blue"),
    "Container40_OpenGreen": _m(_container_fn(40.0, "ContainerGreen", True), "Containers",
                                "40 ft container, door open (walk-in cover)"),
    "PortableCabin":    _m(portable_cabin, "Containers", "Site office cabin with steps and AC"),
    # Props
    "CrateLarge":       _m(crate_large, "Props", "Wooden crate 4"),
    "CrateMedium":      _m(crate_medium, "Props", "Wooden crate 3"),
    "CrateLong":        _m(crate_long, "Props", "Long wooden crate 6 x 3"),
    "CrateMilitary":    _m(crate_military, "Props", "Olive equipment case"),
    "Pallet":           _m(pallet, "Props", "Pallet 4 x 4"),
    "PalletBoxes":      _m(pallet_boxes, "Props", "Pallet of cardboard boxes"),
    "DrumRust":         _m(drum_rust, "Props", "Steel drum"),
    "DrumBlue":         _m(drum_blue, "Props", "Blue drum"),
    "DrumRed":          _m(drum_red, "Props", "Red drum"),
    "DrumPallet":       _m(drum_pallet, "Props", "Four drums on a pallet"),
    "JerseyBarrier":    _m(jersey_barrier, "Props", "Concrete jersey barrier 6"),
    "RoadBarrier":      _m(road_barrier, "Props", "Striped A-frame barrier"),
    "TrafficCone":      _m(traffic_cone, "Props", "Traffic cone"),
    "PipeRun":          _m(pipe_run, "Props", "Wall pipe run 16 (origin = mounting line on the wall)", "mount"),
    "PipeValve":        _m(pipe_valve, "Props", "Vertical riser with valve"),
    "DuctRun":          _m(duct_run, "Props", "Orange duct 16 (origin at hanger tops)", "top"),
    "HVACUnit":         _m(hvac_unit, "Props", "Rooftop HVAC unit"),
    "ACCondenser":      _m(ac_condenser, "Props", "Small AC condenser"),
    "AntennaMast":      _m(antenna_mast, "Props", "Rooftop antenna mast"),
    "ElecCabinet":      _m(elec_cabinet, "Props", "Electrical cabinet with conduits"),
    "Transformer":      _m(transformer, "Props", "Pad-mount transformer"),
    "Generator":        _m(generator, "Props", "Diesel generator set"),
    "Compressor":       _m(compressor, "Props", "Air compressor"),
    "MachineTool":      _m(machine_tool, "Props", "Industrial machine tool"),
    "Workbench":        _m(workbench, "Props", "Workbench with pegboard"),
    "PalletRackFull":   _m(pallet_rack_full, "Props", "Pallet racking bay, loaded"),
    "PalletRackSparse": _m(pallet_rack_sparse, "Props", "Pallet racking bay, half empty"),
    "ShelfUnit":        _m(shelf_unit, "Props", "Steel shelving with bins"),
    "Dumpster":         _m(dumpster, "Props", "Waste skip"),
    "Forklift":         _m(forklift, "Props", "Forklift"),
    "PortaPotty":       _m(porta_potty, "Props", "Portable toilet"),
    "TireStack":        _m(tire_stack, "Props", "Stack of tyres"),
    "DebrisConcrete":   _m(debris_concrete, "Props", "Concrete rubble (tilted chunks bed 0.13 into the ground)", "ground"),
    "DebrisPipes":      _m(debris_pipes, "Props", "Loose pipes"),
    "ScrapHeap":        _m(scrap_heap, "Props", "Scrap pile landmark"),
    # Signs
    "Sign_Danger":      _m(_sign_module("Danger", 1.4), "Signs", "Danger high voltage"),
    "Sign_Authorized":  _m(_sign_module("Authorized", 1.6), "Signs", "Authorized personnel only"),
    "Sign_NoSmoking":   _m(_sign_module("NoSmoking", 1.4), "Signs", "No smoking"),
    "Sign_B4":          _m(_sign_module("B4", 4.0), "Signs", "Building letter B4"),
    "Sign_Dock01":      _m(_sign_module("Dock01", 3.0), "Signs", "Dock 01"),
    "Sign_Dock02":      _m(_sign_module("Dock02", 3.0), "Signs", "Dock 02"),
    "Sign_Dock03":      _m(_sign_module("Dock03", 3.0), "Signs", "Dock 03"),
    "Sign_B1":          _m(_sign_module("B1", 4.0), "Signs", "Building letter B1"),
    "Sign_B2":          _m(_sign_module("B2", 4.0), "Signs", "Building letter B2"),
    "Sign_B3":          _m(_sign_module("B3", 4.0), "Signs", "Building letter B3"),
    # Render-only
    "ScaleFigure":      _m(scale_figure, "Reference", "Render-only 5.2-stud avatar", export=False),
}
