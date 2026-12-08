"""BLACKLINE / Ashwater Caldera - reproducible Blender kit for the enterable buildings (Blender 5.2, headless).

Builds the modular visual skin for every enterable building on the Ashwater Caldera map: three wall families
(corrugated shipyard steel, harbour concrete, resort stucco), each as a plain wall, a wall with a door and a wall
with a window, plus floors, a stair, a safety rail, a roof panel, a roof hatch, a ladder, a roller-door frame, a
steel column, pier pieces, a bollard, a tunnel portal and a parasol. One GLB per module, a JSON manifest, an
editable .blend and a preview render.

THE KIT IS SKIN ONLY. In Roblox every module is placed with CanCollide = false and CanQuery = false over a gameplay
shell of anchored Studio parts (built by tools/studio/ashwater/AshwaterBuilder.luau). The openings below are the
contract the shell uses, so a visible doorway is always a real doorway:

    door opening    x in [-3, 3], z in [0, 8]        (6 x 8 studs, centred in an 8-stud panel)
    window opening  x in [-2, 2], z in [4, 7]        (4 x 3 studs, sill at 4)
    roller door     x in [-5, 5], z in [0, 9]        (10 x 9 studs, in a 12-stud frame)
    roof hatch      x in [-2, 2], y in [-2, 2]       (4 x 4 studs through the curb)
    tunnel portal   x in [-10, 10], z in [0, 15]
The build fails if any face reaches into one of these openings.

HOW TO RUN (from the repo root):

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 --python tools/blender/build_ashwater_kit.py
    ... -- --preview           (also render previews/kit_overview.png with Workbench)

OUTPUTS (paths resolved from this file):
    assets/blender/ashwater_kit.blend              editable scene, modules laid out in rows
    assets/kit/ashwater/<Module>.glb               one GLB per module, objects at the world origin
    assets/kit/ashwater/kit_manifest.json          unit / axes / origin + per-module size, roles, triangles, openings
    assets/kit/ashwater/AW_Kit_All.glb             every module in one file, all at the origin (one Studio import;
                                                   objects are named <Module>_<Role>, split by name in Studio)
    assets/kit/ashwater/previews/kit_overview.png  preview render (Workbench, with --preview)

KIT CONTRACT (same as tools/blender/build_station_kit.py, whose geometry helpers this script reuses):
  * 1 Blender unit = 1 stud, +Z up, front (exterior face) toward -Y. GLBs are exported +Y up.
  * Origin = bottom-centre of the bounding box; the box equals MODULES[name]["size"] = (W along X, H along Z,
    D along Y) within 0.01 studs.
  * One mesh object per material role, "<Module>_<Role>", identity transform, one material "M_<Role>".
  * Grid: 8-stud wall panels, 12-stud storeys, 1-stud wall thickness.
  * Modules with tiles_x=True meet flush side by side along X.

REUSE NOTE: the ModuleKit primitives, materials, checks and export come from build_station_kit.py. This script
imports that module and swaps its ROLES table for the Ashwater palette before building; build_station_kit.py itself
is not modified and its own outputs are not touched.
"""

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Vector

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_station_kit as sk  # noqa: E402  (geometry helpers; its main() only runs as __main__)

REPO_ROOT = Path(__file__).resolve().parents[2]
BLEND_PATH = REPO_ROOT / "assets" / "blender" / "ashwater_kit.blend"
KIT_DIR = REPO_ROOT / "assets" / "kit" / "ashwater"
MANIFEST_PATH = KIT_DIR / "kit_manifest.json"
PREVIEW_DIR = KIT_DIR / "previews"
PREVIEW_PATH = PREVIEW_DIR / "kit_overview.png"

# Ashwater palette: volcanic harbour. sRGB 0-255.
ROLES = {
    "Steel":      dict(rgb=(112, 120, 126), roughness=0.55, metallic=0.45),   # corrugated cladding
    "Rust":       dict(rgb=(146, 80, 44),   roughness=0.85, metallic=0.2),
    "Concrete":   dict(rgb=(132, 132, 128), roughness=0.9),
    "Dark":       dict(rgb=(34, 36, 40),    roughness=0.6),
    "Stucco":     dict(rgb=(228, 216, 192), roughness=0.85),
    "Terracotta": dict(rgb=(178, 92, 60),   roughness=0.8),
    "Wood":       dict(rgb=(118, 82, 54),   roughness=0.75),
    "Teal":       dict(rgb=(38, 108, 116),  roughness=0.5),
    "Hazard":     dict(rgb=(240, 170, 30),  roughness=0.5),
    "Grate":      dict(rgb=(88, 94, 100),   roughness=0.5, metallic=0.6),
    "Basalt":     dict(rgb=(54, 52, 54),    roughness=0.95),
}

DOOR = (-3.0, 3.0, 0.0, 8.0)
WINDOW = (-2.0, 2.0, 4.0, 7.0)
ROLLER = (-5.0, 5.0, 0.0, 9.0)
PORTAL = (-10.0, 10.0, 0.0, 15.0)

MODULES = {
    # name                       size (W, H, D)          tiles    budget   clear opening (x0, x1, z0, z1)
    "AW_WallCorr":         dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000),
    "AW_WallCorrDoor":     dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=DOOR),
    "AW_WallCorrWindow":   dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=WINDOW),
    "AW_WallConc":         dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000),
    "AW_WallConcDoor":     dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=DOOR),
    "AW_WallConcWindow":   dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=WINDOW),
    "AW_WallStucco":       dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000),
    "AW_WallStuccoDoor":   dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=DOOR),
    "AW_WallStuccoWindow": dict(size=(8, 12, 1),    tiles_x=True,  tri_budget=3000, opening=WINDOW),
    "AW_FloorGrate":       dict(size=(8, 0.5, 8),   tiles_x=True,  tri_budget=3000),
    "AW_FloorTile":        dict(size=(8, 0.5, 8),   tiles_x=True,  tri_budget=3000),
    "AW_Stair":            dict(size=(4, 15.5, 16), tiles_x=False, tri_budget=3000),
    "AW_Rail":             dict(size=(8, 3.5, 0.5), tiles_x=True,  tri_budget=3000),
    "AW_RoofCorr":         dict(size=(8, 1, 8),     tiles_x=True,  tri_budget=3000),
    "AW_RoofHatch":        dict(size=(6, 5, 6),     tiles_x=False, tri_budget=3000),
    "AW_Ladder":           dict(size=(2, 12, 0.6),  tiles_x=False, tri_budget=3000),
    "AW_RollerDoor":       dict(size=(12, 12, 1.5), tiles_x=False, tri_budget=3000, opening=ROLLER),
    "AW_Column":           dict(size=(1, 12, 1),    tiles_x=False, tri_budget=3000),
    "AW_PierDeck":         dict(size=(16, 1, 16),   tiles_x=True,  tri_budget=3000),
    "AW_PierPile":         dict(size=(1.6, 14, 1.6), tiles_x=False, tri_budget=3000),
    "AW_Bollard":          dict(size=(1, 1.5, 1),   tiles_x=False, tri_budget=3000),
    "AW_TunnelPortal":     dict(size=(28, 22, 4),   tiles_x=False, tri_budget=3000, opening=PORTAL),
    "AW_Parasol":          dict(size=(7, 7, 7),     tiles_x=False, tri_budget=3000),
}

LAYOUT_ROWS = [
    ["AW_Bollard", "AW_Ladder", "AW_Column", "AW_PierPile", "AW_Rail", "AW_RoofHatch", "AW_Parasol", "AW_Stair"],
    ["AW_WallCorr", "AW_WallCorrDoor", "AW_WallCorrWindow", "AW_WallConc", "AW_WallConcDoor", "AW_WallConcWindow",
     "AW_WallStucco", "AW_WallStuccoDoor", "AW_WallStuccoWindow"],
    ["AW_FloorGrate", "AW_FloorTile", "AW_RoofCorr", "AW_PierDeck", "AW_RollerDoor", "AW_TunnelPortal"],
]
ROW_GAP, ROW_DEPTH_GAP = 3.0, 6.0


def log(msg):
    print(f"[ashwater-kit] {msg}", flush=True)


def rects_minus(rect, hole):
    return sk._subtract_rect(rect, hole) if hole else [rect]


# ----------------------------------------------------------------------------------------------------------------------
# Walls. Exterior face = -Y (y = -0.5), interior face = +Y (y = +0.5). Panel 8 x 12 x 1.
# ----------------------------------------------------------------------------------------------------------------------
def frame_opening(k, hole, role, t=0.25, sill_role=None):
    """Frame around an opening, just outside it (never inside the clear window), full wall depth plus a lip."""
    x0, x1, z0, z1 = hole
    hd = k.D / 2
    k.box(role, (x0 - t, x0), (-hd, hd), (z0, z1 + t), bevel=0.05, axes="y")
    k.box(role, (x1, x1 + t), (-hd, hd), (z0, z1 + t), bevel=0.05, axes="y")
    k.box(role, (x0 - t, x1 + t), (-hd, hd), (z1, z1 + t), bevel=0.05, axes="y")
    if z0 > 0:
        k.box(sill_role or role, (x0 - t, x1 + t), (-hd, hd), (z0 - t, z0), bevel=0.05, axes="y")


def build_wall(k, family, hole):
    W, H, D = k.W, k.H, k.D
    hw, hd = W / 2, D / 2
    if family == "corr":
        core, plinth_role, plinth_h = "Steel", "Concrete", 1.5
        # Concrete upstand: full depth.
        for r in rects_minus((-hw, hw, 0.0, plinth_h), hole):
            k.box(plinth_role, (r[0], r[1]), (-hd, hd), (r[2], r[3]))
        # Cladding sheet (interior face flat) between the upstand and the flashing.
        for r in rects_minus((-hw, hw, plinth_h, H - 0.4), hole):
            k.box(core, (r[0], r[1]), (-hd + 0.15, hd), (r[2], r[3]))
        # Exterior corrugation: ribs every 0.5 studs, clipped around the opening.
        x = -hw + 0.125
        i = 0
        while x + 0.25 <= hw + 1e-6:
            for r in rects_minus((x, x + 0.25, plinth_h, H - 0.4), hole):
                k.box("Rust" if (i % 11 == 4) else core, (r[0], r[1]), (-hd, -hd + 0.15), (r[2], r[3]))
            x += 0.5
            i += 1
        # Rusty flashing cap and a mid girt line on the interior.
        k.box("Rust", (-hw, hw), (-hd, hd), (H - 0.4, H))
        for r in rects_minus((-hw, hw, 6.6, 7.0), hole):
            k.box("Rust", (r[0], r[1]), (hd - 0.12, hd), (r[2], r[3]))
        if hole:
            frame_opening(k, hole, "Dark", sill_role="Rust")
    elif family == "conc":
        for r in rects_minus((-hw, hw, 0.0, H), hole):
            k.box("Concrete", (r[0], r[1]), (-hd + 0.08, hd), (r[2], r[3]))
        # Exterior face in board-formed bands with dark joints and a teal service stripe.
        bands = [(0.0, 1.0, "Dark"), (1.0, 3.0, "Concrete"), (3.0, 3.4, "Teal"), (3.4, 6.0, "Concrete"),
                 (6.0, 6.1, "Dark"), (6.1, 9.0, "Concrete"), (9.0, 9.1, "Dark"), (9.1, H - 0.5, "Concrete"),
                 (H - 0.5, H, "Dark")]
        for z0, z1, role in bands:
            for r in rects_minus((-hw, hw, z0, z1), hole):
                k.box(role, (r[0], r[1]), (-hd, -hd + 0.08), (r[2], r[3]))
        if hole:
            frame_opening(k, hole, "Hazard" if hole == DOOR else "Dark", t=0.3)
    elif family == "stucco":
        for r in rects_minus((-hw, hw, 0.0, H), hole):
            k.box("Stucco", (r[0], r[1]), (-hd + 0.1, hd), (r[2], r[3]))
        # Terracotta skirting, stone-coloured cornice (exterior) and a timber picture rail inside.
        for r in rects_minus((-hw, hw, 0.0, 1.2), hole):
            k.box("Terracotta", (r[0], r[1]), (-hd, -hd + 0.1), (r[2], r[3]))
        for r in rects_minus((-hw, hw, 1.2, H - 0.8), hole):
            k.box("Stucco", (r[0], r[1]), (-hd, -hd + 0.1), (r[2], r[3]))
        k.box("Terracotta", (-hw, hw), (-hd, -hd + 0.1), (H - 0.8, H), bevel=0.04, axes="x")
        for r in rects_minus((-hw, hw, 8.6, 8.8), hole):
            k.box("Wood", (r[0], r[1]), (hd - 0.1, hd), (r[2], r[3]))
        if hole:
            frame_opening(k, hole, "Wood", t=0.3, sill_role="Terracotta")
    else:
        raise ValueError(family)


def wall_builder(family, hole):
    return lambda k: build_wall(k, family, hole)


# ----------------------------------------------------------------------------------------------------------------------
# Floors, stair, rail, roof
# ----------------------------------------------------------------------------------------------------------------------
def build_floor_grate(k):
    hw, hd, H = k.W / 2, k.D / 2, k.H
    k.box("Grate", (-hw, hw), (-hd, hd), (0.0, H - 0.1))
    # Raised anti-slip bars along X on the walking face.
    y = -hd + 0.25
    while y + 0.15 <= hd - 0.1:
        k.box("Steel", (-hw, hw), (y, y + 0.15), (H - 0.1, H))
        y += 0.5
    k.box("Hazard", (-hw, hw), (hd - 0.1, hd), (H - 0.1, H))


def build_floor_tile(k):
    hw, hd, H = k.W / 2, k.D / 2, k.H
    k.box("Dark", (-hw, hw), (-hd, hd), (0.0, H - 0.05))
    n = 4
    s = k.W / n
    for i in range(n):
        for j in range(n):
            role = "Stucco" if (i + j) % 2 == 0 else "Terracotta"
            x0, y0 = -hw + i * s, -hd + j * s
            k.box(role, (x0 + 0.04, x0 + s - 0.04), (y0 + 0.04, y0 + s - 0.04), (H - 0.1, H))


def build_stair(k):
    """Steel stair rising toward +Y: 16 treads, 0.75 rise x 1 run, top tread at z = 12 (y 7..8); hand rails reach
    z = 15.5. In Roblox its collision is an invisible ramp wedge."""
    hd = k.D / 2
    for i in range(16):
        z = (i + 1) * 0.75
        y0 = -hd + i
        k.box("Grate", (-1.75, 1.75), (y0, y0 + 1.0), (z - 0.15, z))
        k.box("Hazard", (-1.75, 1.75), (y0, y0 + 0.12), (z - 0.15, z))
    stringer = [(-8.0, 0.0), (-6.6, 0.0), (8.0, 11.0), (8.0, 12.0), (7.0, 12.0), (-8.0, 0.75)]
    for s in (-1, 1):
        k.prism("Steel", stringer, "x", s * 1.75, s * 2.0)
        rail = [(-8.0, 3.2), (8.0, 15.2), (8.0, 15.5), (-8.0, 3.5)]
        k.prism("Hazard", rail, "x", s * 1.8, s * 2.0)
        for y in (-7.8, -1.0, 6.0):
            zb = max(0.0, (y + 8.0) * 0.75)
            zt = 3.2 + (y + 8.0) * 0.75
            k.box("Steel", (s * 1.8, s * 2.0), (y, y + 0.2), (zb, zt))


def build_rail(k):
    hw = k.W / 2
    k.box("Hazard", (-hw, hw), (-0.25, 0.25), (3.2, 3.5), bevel=0.06, axes="x")
    k.box("Steel", (-hw, hw), (-0.08, 0.08), (1.6, 1.75))
    k.box("Steel", (-hw, hw), (-0.05, 0.05), (0.0, 0.35))
    for x in (-3.5, 0.0, 3.5):
        k.box("Steel", (x - 0.12, x + 0.12), (-0.12, 0.12), (0.0, 3.2))


def build_roof_corr(k):
    hw, hd = k.W / 2, k.D / 2
    k.box("Concrete", (-hw, hw), (-hd, hd), (0.0, 0.6))
    x = -hw + 0.35
    i = 0
    while x + 0.3 <= hw - 0.05:
        k.box("Rust" if i % 5 == 2 else "Steel", (x, x + 0.3), (-hd, hd), (0.6, 1.0))
        x += 1.0
        i += 1


def build_roof_hatch(k):
    """Curb around a 4 x 4 hole with the lid hinged open at +Y. Clear: x, y in [-2, 2] (all z)."""
    k.box("Concrete", (-3.0, 3.0), (-3.0, -2.0), (0.0, 1.0))
    k.box("Concrete", (-3.0, 3.0), (2.0, 3.0), (0.0, 1.0))
    k.box("Concrete", (-3.0, -2.0), (-2.0, 2.0), (0.0, 1.0))
    k.box("Concrete", (2.0, 3.0), (-2.0, 2.0), (0.0, 1.0))
    k.box("Hazard", (-2.3, 2.3), (-2.3, -2.0), (1.0, 1.15))
    k.box("Hazard", (-2.3, 2.3), (2.0, 2.3), (1.0, 1.15))
    k.box("Hazard", (-2.3, -2.0), (-2.0, 2.0), (1.0, 1.15))
    k.box("Hazard", (2.0, 2.3), (-2.0, 2.0), (1.0, 1.15))
    # Lid standing up, slightly past vertical, plus its hinge and stay arm.
    k.box("Steel", (-2.1, 2.1), (2.3, 2.55), (1.15, 5.0), bevel=0.05, axes="y")
    k.box("Rust", (-1.6, 1.6), (2.55, 2.65), (1.6, 4.6))
    k.cyl("Dark", (0.0, 2.4, 1.15), "x", 0.15, 4.4, seg=8)
    k.box("Dark", (1.9, 2.0), (2.0, 2.3), (1.15, 3.5))


def build_ladder(k):
    hd = k.D / 2
    for s in (-1, 1):
        k.box("Steel", (s * 0.8, s * 1.0), (-hd, hd), (0.0, 12.0))
    z = 0.6
    while z < 11.8:
        k.cyl("Hazard", (0.0, 0.0, z), "x", 0.08, 1.6, seg=8)
        z += 1.0


def build_roller_door(k):
    """Frame with the shutter rolled up in the header. Clear opening x in [-5, 5], z in [0, 9]."""
    hd = k.D / 2
    for s in (-1, 1):
        k.box("Dark", (s * 5.0, s * 6.0), (-hd, hd), (0.0, 12.0))
        k.box("Hazard", (s * 5.0, s * 6.0), (-hd, -hd + 0.1), (0.0, 0.6))
        k.box("Hazard", (s * 5.0, s * 6.0), (-hd, -hd + 0.1), (1.2, 1.8))
        k.box("Hazard", (s * 5.0, s * 6.0), (-hd, -hd + 0.1), (2.4, 3.0))
        k.box("Steel", (s * 5.0, s * 5.3), (-hd + 0.1, hd - 0.1), (0.0, 9.0))  # guide channel inside the frame
    k.box("Steel", (-6.0, 6.0), (-hd, hd), (9.0, 12.0), bevel=0.06, axes="x")
    k.cyl("Rust", (0.0, 0.0, 10.4), "x", 0.7, 10.0, seg=12)
    k.box("Dark", (-5.0, 5.0), (-hd, hd), (9.0, 9.25))  # shutter bottom bar, tucked into the header


def build_column(k):
    k.box("Steel", (-0.5, 0.5), (-0.5, -0.38), (0.0, 12.0))
    k.box("Steel", (-0.5, 0.5), (0.38, 0.5), (0.0, 12.0))
    k.box("Rust", (-0.08, 0.08), (-0.38, 0.38), (0.0, 12.0))
    k.box("Dark", (-0.5, 0.5), (-0.5, 0.5), (0.0, 0.3))


def build_pier_deck(k):
    hw, hd = k.W / 2, k.D / 2
    for x in (-6.0, 0.0, 6.0):
        k.box("Dark", (x - 0.5, x + 0.5), (-hd, hd), (0.0, 0.45))
    for j in range(16):
        y0 = -hd + j + 0.05
        k.box("Wood", (-hw, hw), (y0, y0 + 0.9), (0.45, 1.0))


def build_pier_pile(k):
    k.cyl("Wood", (0.0, 0.0, 7.0), "z", 0.8, 14.0, seg=12)
    k.box("Dark", (-0.55, 0.55), (-0.55, 0.55), (13.0, 14.0))


def build_bollard(k):
    k.lathe_z("Dark", 0.0, 0.0, [(0.0, 0.0), (0.5, 0.0), (0.5, 0.2), (0.32, 0.3), (0.3, 1.1), (0.45, 1.3),
                                 (0.45, 1.5), (0.0, 1.5)], seg=12)


def build_tunnel_portal(k):
    """Concrete portal for the North Road tunnels. Clear opening x in [-10, 10], z in [0, 15]."""
    hd = k.D / 2
    for r in rects_minus((-14.0, 14.0, 0.0, 22.0), PORTAL):
        k.box("Concrete", (r[0], r[1]), (-hd + 0.4, hd), (r[2], r[3]))
    # Front ring and hazard chevrons around the mouth.
    for r in rects_minus((-11.0, 11.0, 0.0, 16.0), PORTAL):
        k.box("Dark", (r[0], r[1]), (-hd, -hd + 0.4), (r[2], r[3]))
    k.stripes((-11.0, 11.0, 16.0, 17.2), "y", -hd, -hd + 0.4, 1.2)
    k.box("Basalt", (-14.0, 14.0), (-hd, hd), (20.5, 22.0), bevel=0.2, axes="x")
    for s in (-1, 1):
        k.box("Basalt", (s * 11.0, s * 14.0), (-hd, -hd + 0.4), (0.0, 20.5))


def build_parasol(k):
    k.cyl("Wood", (0.0, 0.0, 3.0), "z", 0.12, 6.0, seg=8)
    k.lathe_z("Dark", 0.0, 0.0, [(0.0, 0.0), (1.0, 0.0), (1.0, 0.3), (0.0, 0.3)], seg=12)
    seg = 12
    for i in range(seg):
        a0, a1 = 2 * math.pi * i / seg, 2 * math.pi * (i + 1) / seg
        role = "Stucco" if i % 2 == 0 else "Terracotta"
        bm = k.bm(role)
        r = 3.5
        apex = bm.verts.new((0.0, 0.0, 7.0))
        p0 = bm.verts.new((r * math.sin(a0), r * math.cos(a0), 5.4))
        p1 = bm.verts.new((r * math.sin(a1), r * math.cos(a1), 5.4))
        q0 = bm.verts.new((r * math.sin(a0), r * math.cos(a0), 5.2))
        q1 = bm.verts.new((r * math.sin(a1), r * math.cos(a1), 5.2))
        bm.faces.new((apex, p1, p0))
        bm.faces.new((p0, p1, q1, q0))
        bm.faces.new((apex, q0, q1))


BUILDERS = {
    "AW_WallCorr": wall_builder("corr", None),
    "AW_WallCorrDoor": wall_builder("corr", DOOR),
    "AW_WallCorrWindow": wall_builder("corr", WINDOW),
    "AW_WallConc": wall_builder("conc", None),
    "AW_WallConcDoor": wall_builder("conc", DOOR),
    "AW_WallConcWindow": wall_builder("conc", WINDOW),
    "AW_WallStucco": wall_builder("stucco", None),
    "AW_WallStuccoDoor": wall_builder("stucco", DOOR),
    "AW_WallStuccoWindow": wall_builder("stucco", WINDOW),
    "AW_FloorGrate": build_floor_grate,
    "AW_FloorTile": build_floor_tile,
    "AW_Stair": build_stair,
    "AW_Rail": build_rail,
    "AW_RoofCorr": build_roof_corr,
    "AW_RoofHatch": build_roof_hatch,
    "AW_Ladder": build_ladder,
    "AW_RollerDoor": build_roller_door,
    "AW_Column": build_column,
    "AW_PierDeck": build_pier_deck,
    "AW_PierPile": build_pier_pile,
    "AW_Bollard": build_bollard,
    "AW_TunnelPortal": build_tunnel_portal,
    "AW_Parasol": build_parasol,
}


def check_hatch_clear(objects):
    """No face may cross the 4 x 4 hatch hole in plan."""
    for obj in objects:
        mesh = obj.data
        for poly in mesh.polygons:
            xs = [mesh.vertices[i].co.x for i in poly.vertices]
            ys = [mesh.vertices[i].co.y for i in poly.vertices]
            if min(xs) < 2.0 - 1e-4 and max(xs) > -2.0 + 1e-4 and min(ys) < 2.0 - 1e-4 and max(ys) > -2.0 + 1e-4:
                raise RuntimeError(f"{obj.name}: face {poly.index} crosses the roof hatch hole")


def layout(objects_by_module, scene):
    corners, y_cursor = [], 0.0
    for row in LAYOUT_ROWS:
        sizes = [tuple(float(v) for v in MODULES[m]["size"]) for m in row]
        row_w = sum(s[0] for s in sizes) + ROW_GAP * (len(row) - 1)
        row_d = max(s[2] for s in sizes)
        cy, x = y_cursor + row_d / 2, -row_w / 2
        for name, (W, H, D) in zip(row, sizes):
            empty = bpy.data.objects.new(f"KIT_{name}", None)
            empty.empty_display_type = "PLAIN_AXES"
            bpy.data.collections[f"KIT_{name}"].objects.link(empty)
            for obj in objects_by_module[name]:
                obj.parent = empty
            cx = x + W / 2
            empty.location = (cx, cy, 0.0)
            x += W + ROW_GAP
            corners += [Vector((cx + sx * W / 2, cy + sy * D / 2, z)) for sx in (-1, 1) for sy in (-1, 1)
                        for z in (0.0, H)]
        y_cursor += row_d + ROW_DEPTH_GAP
    return corners


def main():
    args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    preview = "--preview" in args
    if not bpy.app.background:
        raise RuntimeError("build_ashwater_kit.py wipes the scene; run it with blender --background")
    if set(MODULES) ^ set(BUILDERS):
        raise RuntimeError(f"MODULES and BUILDERS disagree: {sorted(set(MODULES) ^ set(BUILDERS))}")

    # Swap the station kit's palette for ours (ModuleKit, build_materials and check_module read sk.ROLES).
    sk.ROLES.clear()
    sk.ROLES.update(ROLES)

    scene = sk.reset_to_empty_scene()
    sk.configure_scene(scene)
    scene.name = "AshwaterKit"
    materials = sk.build_materials()
    for folder in (KIT_DIR, PREVIEW_DIR, BLEND_PATH.parent):
        folder.mkdir(parents=True, exist_ok=True)

    manifest, objects_by_module, rows = {}, {}, []
    total_tris = 0
    for name, spec in MODULES.items():
        kit = sk.ModuleKit(name, spec)
        BUILDERS[name](kit)
        collection = bpy.data.collections.new(f"KIT_{name}")
        scene.collection.children.link(collection)
        objects = kit.finalize(materials, collection)
        size, tris, roles, err = sk.check_module(name, spec, objects)
        if spec.get("opening"):
            sk.check_clear_opening(objects, spec["opening"])
        if name == "AW_RoofHatch":
            check_hatch_clear(objects)
        sk.export_glb(objects, KIT_DIR / f"{name}.glb")
        entry = {"file": f"{name}.glb", "size": list(spec["size"]), "roles": roles, "triangles": tris,
                 "tiles_x": spec["tiles_x"]}
        if spec.get("opening"):
            entry["opening_xz"] = list(spec["opening"])
        manifest[name] = entry
        objects_by_module[name] = objects
        rows.append((name, size, err, tris))
        total_tris += tris

    # One combined file for a single Studio import (all modules overlap at the origin; the scene origin is every
    # module's pivot). Exported before layout() spreads them out for the preview.
    sk.export_glb([o for objs in objects_by_module.values() for o in objs], KIT_DIR / "AW_Kit_All.glb")

    MANIFEST_PATH.write_text(json.dumps({
        "unit": "stud", "blender_up": "+Z", "front": "-Y (exterior face)", "origin": "bottom-center",
        "skin_only": "place with CanCollide=false, CanQuery=false over the Studio-part shell",
        "total_triangles": total_tris, "modules": manifest}, indent=2) + "\n", encoding="utf-8", newline="\n")

    corners = layout(objects_by_module, scene)
    stage = sk.build_preview_stage(scene)
    world = scene.world
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.35, 0.42, 0.5, 1.0)
    cam = sk.add_camera(stage, "PREVIEW_Camera", corners, yaw=24.0, elev=26.0, pull=0.04)
    scene.camera = cam
    scene.render.resolution_x, scene.render.resolution_y = (1280, 720)
    sk.BLEND_PATH = BLEND_PATH  # save_blend() reads the module global
    sk.save_blend()
    for name, size, err, tris in rows:
        log(f"{name:<20} {' x '.join(f'{v:g}' for v in (round(c, 3) for c in size)):<18} err {err:.1e} tris {tris}")
    log(f"total triangles {total_tris}; wrote {len(rows)} GLBs to {KIT_DIR}; blend {BLEND_PATH}")
    if preview:
        # Workbench (flat material colours): EEVEE crashes this PC's AMD driver (atio6axx.dll) and Cycles crashed
        # in Embree / ran OIDN out of memory, neither catchable from Python. The preview is optional (--preview).
        kit_colls = [bpy.data.collections[f"KIT_{n}"] for n in MODULES]
        for coll in kit_colls:
            coll.hide_render = False
        scene.render.engine = "BLENDER_WORKBENCH"
        shading = scene.display.shading
        shading.light, shading.color_type = "STUDIO", "MATERIAL"
        shading.show_shadows, shading.show_cavity = True, True
        scene.render.filepath = str(PREVIEW_PATH)
        bpy.ops.render.render(write_still=True)
        log(f"preview {PREVIEW_PATH}")


if __name__ == "__main__":
    main()
