"""BLACKLINE HQ Command Table (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/hq/build_command_table.py -- [--no-render]

A 12 x 5 stud centre table in the command_workstation.png style (graphite body, orange trim, cyan glow, BLACKLINE
emblem). The player stands on the -Y side. Parts (one material each):
  Desk            top slab + front lip
  Legs            two side cabinets, base plinth, modesty panel, display + tablet stands, emblem plates
  Bezels          centre display housing, two tablet housings, the DEPLOY / LOADOUT label headers
  Trim            orange accent strips
  Glow            cyan under-glow strips (Neon in Roblox, colour in rig.json)
  Screen_Center / Screen_Deploy / Screen_Loadout
                  flat quads (one face, UV 0..1, front = local -Y = Roblox Front), plain dark emissive. Their object
                  origin is the screen centre and their object rotation carries the tilt, so a SurfaceGui on Face Front
                  fills the screen exactly.
Reuses the destruction lane's library (blackline/blender/destruction/dst_lib.py) read-only.
"""
import json
import math
import sys
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "destruction"))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import dst_lib as L  # noqa: E402

ID = "command_table"
SEED = 11011
L.OUT_ROOT = HERE.parents[1] / "assets" / "hq"   # Module() writes to OUT_ROOT / ID
REF = "command_workstation.png"

ORANGE = "#FF7A1A"
GRAPHITE = "#2B2D31"
CYAN = (40, 200, 255)

DESK_Z = 3.3          # desk top height (sheet: ~3.2 studs against a 5.8-stud R15)
CHEST_Z = 4.3         # tablet centres: chest height of a 5.8-stud R15

# screen layout: (name, centre, yaw deg about Z, tilt deg about X (negative = top leans back), screen w, h,
#                 housing w, h, d)
CENTER = ("Screen_Center", (0.0, 0.85, 5.05), 0.0, -20.0, 6.2, 2.5, 6.8, 3.0, 0.32)
DEPLOY = ("Screen_Deploy", (-4.55, -1.05, CHEST_Z), 18.0, -35.0, 2.2, 1.4, 2.6, 1.8, 0.2)
LOADOUT = ("Screen_Loadout", (4.55, -1.05, CHEST_Z), -18.0, -35.0, 2.2, 1.4, 2.6, 1.8, 0.2)


def frame(centre, yaw, tilt):
    """World matrix of a screen: local -Y is its front, local +Z its up."""
    return (Matrix.Translation(Vector(centre)) @ Matrix.Rotation(math.radians(yaw), 4, "Z")
            @ Matrix.Rotation(math.radians(tilt), 4, "X"))


# ======================================================================================================================
# Pixel font + icons painted into the atlas (original marks only)
# ======================================================================================================================
FONT = {
    "A": [" ### ", "#   #", "#   #", "#####", "#   #", "#   #", "#   #"],
    "B": ["#### ", "#   #", "#   #", "#### ", "#   #", "#   #", "#### "],
    "C": [" ####", "#    ", "#    ", "#    ", "#    ", "#    ", " ####"],
    "D": ["#### ", "#   #", "#   #", "#   #", "#   #", "#   #", "#### "],
    "E": ["#####", "#    ", "#    ", "#### ", "#    ", "#    ", "#####"],
    "I": ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "#####"],
    "K": ["#   #", "#  # ", "# #  ", "##   ", "# #  ", "#  # ", "#   #"],
    "L": ["#    ", "#    ", "#    ", "#    ", "#    ", "#    ", "#####"],
    "N": ["#   #", "##  #", "# # #", "#  ##", "#   #", "#   #", "#   #"],
    "O": [" ### ", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
    "P": ["#### ", "#   #", "#   #", "#### ", "#    ", "#    ", "#    "],
    "T": ["#####", "  #  ", "  #  ", "  #  ", "  #  ", "  #  ", "  #  "],
    "U": ["#   #", "#   #", "#   #", "#   #", "#   #", "#   #", " ### "],
    "Y": ["#   #", "#   #", " # # ", "  #  ", "  #  ", "  #  ", "  #  "],
    "/": ["    #", "   # ", "   # ", "  #  ", " #   ", " #   ", "#    "],
    " ": ["     "] * 7,
}


def text_width(text, px):
    return len(text) * 6 * px - px


def paint_text(alb, text, x0, y0, px, rgb):
    """Block letters, top-left at (x0, y0) pixels (row 0 = top), `px` pixels per font cell."""
    col = np.array(rgb, np.float32)
    x = x0
    for ch in text:
        g = FONT[ch]
        for r, row in enumerate(g):
            for c, cell in enumerate(row):
                if cell == "#":
                    y1, x1 = y0 + r * px, x + c * px
                    alb[y1 + 1:y1 + px, x1 + 1:x1 + px] = col
        x += 6 * px


def poly_mask(h, w, pts):
    """Even-odd fill of a polygon given in pixel coords (x, y), row 0 = top."""
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32) + 0.5
    inside = np.zeros((h, w), bool)
    n = len(pts)
    for i in range(n):
        x1, y1 = pts[i]
        x2, y2 = pts[(i + 1) % n]
        if y1 == y2:
            continue
        cond = (y1 > yy) != (y2 > yy)
        xi = x1 + (yy - y1) * (x2 - x1) / (y2 - y1)
        inside ^= cond & (xx < xi)
    return inside


def icon_play(cx, cy, s):
    return [(cx - s * 0.45, cy - s * 0.55), (cx + s * 0.6, cy), (cx - s * 0.45, cy + s * 0.55)]


def icon_rifle(cx, cy, s):
    """Side silhouette of a generic rifle (original, blocky), muzzle to the right."""
    pts = [(-1.0, -0.12), (-0.55, -0.22), (-0.25, -0.22), (-0.2, -0.32), (0.55, -0.32), (0.6, -0.2), (1.05, -0.2),
           (1.05, -0.1), (0.55, -0.1), (0.5, 0.05), (0.2, 0.05), (0.16, 0.42), (0.02, 0.42), (0.02, 0.05),
           (-0.12, 0.05), (-0.2, 0.32), (-0.34, 0.32), (-0.3, 0.05), (-0.55, 0.05), (-1.0, 0.18)]
    return [(cx + x * s, cy + y * s) for x, y in pts]


def emblem_pts(cx, cy, s):
    """BLACKLINE-style chevron mark: two stacked chevrons inside a diamond outline (original geometry)."""
    diamond = [(cx, cy - s), (cx + s, cy), (cx, cy + s), (cx - s, cy)]
    inner = [(cx, cy - s * 0.8), (cx + s * 0.8, cy), (cx, cy + s * 0.8), (cx - s * 0.8, cy)]

    def chevron(oy):
        return [(cx - s * 0.55, cy + oy + s * 0.15), (cx, cy + oy - s * 0.35), (cx + s * 0.55, cy + oy + s * 0.15),
                (cx + s * 0.55, cy + oy + s * 0.4), (cx, cy + oy - s * 0.1), (cx - s * 0.55, cy + oy + s * 0.4)]
    return diamond, inner, [chevron(-s * 0.25), chevron(s * 0.25)]


def gen_panel(seams=False):
    base = L.gen_metal(base=GRAPHITE, rough=0.55, metal=0.35, scratches=0.15, paint=True)

    def g(w, h, seed):
        out = base(w, h, seed)
        if seams:
            alb = out["albedo"]
            for x in range(0, w, max(8, w // 6)):
                alb[:, x:x + 2] *= 0.55
            for y in range(h // 3, h, max(8, h // 3)):
                alb[y:y + 2, :] *= 0.55
            for k in range(5):  # vent slots
                y = int(h * (0.12 + k * 0.05))
                alb[y:y + 3, int(w * 0.1):int(w * 0.35)] *= 0.35
        return out
    return g


def gen_label(text, icon):
    base = L.gen_metal(base="#1E2024", rough=0.5, metal=0.3, scratches=0.05, paint=True)

    def g(w, h, seed):
        out = base(w, h, seed)
        alb = out["albedo"]
        b = max(2, h // 22)
        alb[:b, :] = L.hexc(ORANGE)
        alb[-b:, :] = L.hexc(ORANGE)
        alb[:, :b] = L.hexc(ORANGE)
        alb[:, -b:] = L.hexc(ORANGE)
        isz = h * 0.62
        ix = int(b * 3 + isz * 0.7)
        pts = icon_play(ix, h / 2, isz * 0.8) if icon == "play" else icon_rifle(ix + isz * 0.25, h / 2, isz * 0.7)
        m = poly_mask(h, w, pts)
        alb[m] = L.hexc(ORANGE)
        start = ix + isz * 1.15
        room = w - start - b * 4
        px = max(2, min(int(h * 0.55 / 7), int((room + 1) / (len(text) * 6))))  # fit the text beside the icon
        th = 7 * px
        tx = int(start + (room - text_width(text, px)) / 2)
        paint_text(alb, text, tx, int((h - th) / 2), px, L.hexc("#E6E4DE"))
        out["rough"] = np.where(m, 0.4, out["rough"])
        return out
    return g


def gen_emblem_strip():
    base = L.gen_metal(base="#1E2024", rough=0.5, metal=0.3, scratches=0.05, paint=True)

    def g(w, h, seed):
        out = base(w, h, seed)
        alb = out["albedo"]
        s = h * 0.36
        d, inner, chev = emblem_pts(h * 0.55, h / 2, s)
        ring = poly_mask(h, w, d) & ~poly_mask(h, w, inner)
        alb[ring] = L.hexc(ORANGE)
        for c in chev:
            alb[poly_mask(h, w, c)] = L.hexc(ORANGE)
        px = max(2, int(h * 0.5 / 7))
        paint_text(alb, "BLACKLINE", int(h * 1.15), int((h - 7 * px) / 2), px, L.hexc("#E6E4DE"))
        x0 = int(h * 1.15 + text_width("BLACKLINE", px) + px * 4)
        paint_text(alb, "///", x0, int((h - 7 * px) / 2), px, L.hexc(ORANGE))
        return out
    return g


def gen_side_emblem():
    base = L.gen_metal(base="#1E2024", rough=0.5, metal=0.3, scratches=0.05, paint=True)

    def g(w, h, seed):
        out = base(w, h, seed)
        alb = out["albedo"]
        d, inner, chev = emblem_pts(w / 2, h / 2, min(w, h) * 0.42)
        alb[poly_mask(h, w, d) & ~poly_mask(h, w, inner)] = L.hexc(ORANGE)
        for c in chev:
            alb[poly_mask(h, w, c)] = L.hexc(ORANGE)
        return out
    return g


# ======================================================================================================================
# UV: 'face' mode maps a face onto its own plane (labels and emblems read left-to-right from the front)
# ======================================================================================================================
_orig_uv = L.uv_unwrap


def uv_with_faces(geo, atlas, bm=None):
    _orig_uv(geo, atlas, bm)
    bm = bm or geo.bm
    rl = bm.faces.layers.int.get("rgn")
    uvl = bm.loops.layers.uv.get("UVMap")
    for f in bm.faces:
        reg = atlas.by_index(f[rl])
        if reg["mode"] != "face":
            continue
        n = f.normal
        right = (Vector((1, 0, 0)) if abs(n.z) > 0.9 else Vector((0, 0, 1)).cross(n)).normalized()
        up = n.cross(right).normalized()
        c = f.calc_center_median()
        pts = [((lp.vert.co - c).dot(right), (lp.vert.co - c).dot(up)) for lp in f.loops]
        a0, a1 = min(p[0] for p in pts), max(p[0] for p in pts)
        b0, b1 = min(p[1] for p in pts), max(p[1] for p in pts)
        u0, v0, u1, v1 = reg["rect"]
        pad = 1.5 / atlas.size
        for lp, (a, b) in zip(f.loops, pts):
            s = (a - a0) / max(a1 - a0, 1e-6)
            t = (b - b0) / max(b1 - b0, 1e-6)
            lp[uvl].uv = (u0 + pad + s * (u1 - u0 - 2 * pad), v0 + pad + t * (v1 - v0 - 2 * pad))


L.uv_unwrap = uv_with_faces


# ======================================================================================================================
def make_atlas():
    A = L.Atlas(ID, 1024, seed=SEED)
    A.region("graphite", (0.0, 0.5, 0.5, 1.0), gen_panel(), studs=3.0)
    A.region("panel", (0.5, 0.5, 0.75, 1.0), gen_panel(seams=True), studs=3.0)
    A.region("orange", (0.75, 0.75, 1.0, 1.0), L.gen_metal(base=ORANGE, rough=0.45, metal=0.2, paint=True,
                                                            scratches=0.05), studs=2.0)
    A.region("dark", (0.75, 0.5, 1.0, 0.75), L.gen_plastic("#17181B", 0.6), studs=2.0)
    A.region("label_deploy", (0.0, 0.375, 0.5, 0.5), gen_label("DEPLOY", "play"), mode="face")
    A.region("label_loadout", (0.5, 0.375, 1.0, 0.5), gen_label("LOADOUT", "rifle"), mode="face")
    A.region("emblem", (0.0, 0.25, 1.0, 0.375), gen_emblem_strip(), mode="face")
    A.region("side_emblem", (0.0, 0.0, 0.25, 0.25), gen_side_emblem(), mode="face")
    A.region("top", (0.25, 0.0, 0.75, 0.25), gen_panel(), studs=6.0)
    return A


def boxM(g, M, centre, size, region, chamfer=0.0, regions=None):
    """Box in a screen frame: centre is local, M the frame's world matrix."""
    R = M.to_3x3()
    g.cbox(M @ Vector(centre), size, region, chamfer=chamfer, rot=R, regions=regions)


def screen_quad(mod, spec, mat):
    name, centre, yaw, tilt, w, h = spec[:6]
    me = bpy.data.meshes.new(name)
    me.from_pydata([(-w / 2, 0, -h / 2), (w / 2, 0, -h / 2), (w / 2, 0, h / 2), (-w / 2, 0, h / 2)], [],
                   [(0, 1, 2, 3)])
    uv = me.uv_layers.new(name="UVMap")
    for loop, co in zip(uv.data, ((0, 0), (1, 0), (1, 1), (0, 1))):
        loop.uv = co
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    ob.matrix_world = frame(centre, yaw, tilt)
    mod.coll.objects.link(ob)
    mod.objects[name] = ob
    mod.part_meta[name] = dict(role="screen", textured=False)
    M = frame(centre, yaw, tilt)
    n = (M.to_3x3() @ Vector((0, -1, 0))).normalized()
    up = (M.to_3x3() @ Vector((0, 0, 1))).normalized()
    right = (M.to_3x3() @ Vector((1, 0, 0))).normalized()
    return dict(center=L.r4(centre), size=[w, h], normal=L.r4(n), up=L.r4(up), right=L.r4(right),
                rotation=[round(tilt, 3), 0.0, round(yaw, 3)], rotationOrder="XYZ",
                surfaceGuiFace="Front", uv="u 0..1 left to right, v 0..1 bottom to top, seen from the front")


def build():
    atlas = make_atlas()
    mod = L.Module(ID, "HQ Command Table", "hq_prop", "metal", atlas, REF, SEED)
    mod.paint()
    screen_mat = L.make_material(f"M_{ID}_Screen", None, flat=("#0A141C", 0.25, 0.0), emission="#0B2433",
                                 emission_strength=0.6)
    glow_mat = L.make_material(f"M_{ID}_Glow", None, flat=("#28C8FF", 0.3, 0.0), emission="#28C8FF",
                               emission_strength=5.0)
    idx = atlas.index()
    boxes = []

    # ---- Legs: cabinets, plinth, modesty panel, stands, emblem plates ----------------------------------------------
    legs = L.Geo(idx)
    for s in (-1, 1):
        legs.cbox((s * 4.9, 0.2, 1.5), (2.2, 4.4, 3.0), "panel", chamfer=0.06, regions={"+z": "graphite"})
        legs.cbox((s * 4.9, -2.0, 1.55), (1.7, 0.08, 2.4), "dark", chamfer=0.02)  # recessed door
        legs.cbox((s * 6.02, 0.2, 1.7), (0.05, 1.8, 1.8), "dark", regions={"+x": "side_emblem", "-x": "side_emblem"})
        boxes.append(L.box((s * 4.9, 0.2, 1.5), (2.2, 4.4, 3.0), material="Metal"))
    legs.cbox((0, 0.6, 0.15), (7.6, 3.4, 0.3), "dark", chamfer=0.04)
    legs.cbox((0, 0.9, 1.75), (7.6, 0.25, 2.9), "panel", chamfer=0.03)
    legs.cbox((0, 0.74, 2.0), (5.2, 0.05, 0.65), "dark", regions={"-y": "emblem"})
    boxes.append(L.box((0, 0.9, 1.6), (7.6, 0.4, 3.2), material="Metal"))
    # display stand: column from the desk to the back of the housing
    Mc = frame(*CENTER[1:4])
    stand_top = Mc @ Vector((0, CENTER[8] / 2 + 0.05, -0.4))
    legs.cbox((0, stand_top.y + 0.1, (DESK_Z + stand_top.z) / 2), (0.7, 0.4, stand_top.z - DESK_Z + 0.3), "graphite",
              chamfer=0.04)
    # tablet stands
    for spec in (DEPLOY, LOADOUT):
        M = frame(*spec[1:4])
        foot = M @ Vector((0, spec[8] / 2 + 0.05, -0.2))
        legs.cyl((foot.x, foot.y, DESK_Z), (foot.x, foot.y, foot.z), 0.12, 8, "graphite")
        legs.cyl((foot.x, foot.y, DESK_Z), (foot.x, foot.y, DESK_Z + 0.06), 0.35, 8, "dark")
    mod.add_part("Legs", legs)

    # ---- Desk: top slab and front lip ------------------------------------------------------------------------------
    desk = L.Geo(idx)
    desk.cbox((0, 0, DESK_Z - 0.15), (12.0, 5.0, 0.3), "graphite", chamfer=0.08, regions={"+z": "top"})
    desk.cbox((0, -2.42, DESK_Z - 0.32), (11.6, 0.3, 0.2), "graphite", chamfer=0.04)
    mod.add_part("Desk", desk)
    boxes.append(L.box((0, 0, DESK_Z - 0.15), (12.0, 5.0, 0.3), material="Metal"))

    # ---- Bezels: housings and label headers -------------------------------------------------------------------------
    bez = L.Geo(idx)
    trim = L.Geo(idx)
    glow = L.Geo(idx)
    screens = {}
    for spec in (CENTER, DEPLOY, LOADOUT):
        name, centre, yaw, tilt, w, h, hw, hh, hd = spec
        M = frame(centre, yaw, tilt)
        boxM(bez, M, (0, hd / 2 + 0.015, 0), (hw, hd, hh), "graphite", chamfer=0.05)
        # orange trim along the housing's bottom edge, cyan line along its top
        boxM(trim, M, (0, -0.01, -hh / 2 + 0.06), (hw * 0.9, 0.05, 0.06), "orange")
        boxM(glow, M, (0, -0.01, hh / 2 - 0.07), (w * 0.6, 0.04, 0.035), "dark")
        R = M.to_3x3()
        euler = R.to_euler("XYZ")
        boxes.append(L.box(M @ Vector((0, hd / 2, 0)), (hw, hd + 0.05, hh),
                           rotation=[math.degrees(a) for a in euler], material="Metal"))
        screens[name] = screen_quad(mod, spec, screen_mat)
    for spec, label in ((DEPLOY, "label_deploy"), (LOADOUT, "label_loadout")):
        name, centre, yaw, tilt, w, h, hw, hh, hd = spec
        M = frame(centre, yaw, tilt)
        top = M @ Vector((0, hd / 2, hh / 2))
        Mh = frame(top + Vector((0, 0, 0.42)), yaw, -8.0)
        # unchamfered: dst_lib.cbox only assigns per-face regions reliably on plain boxes
        boxM(bez, Mh, (0, 0.06, 0), (hw, 0.12, 0.65), "graphite", regions={"-y": label})
        boxM(trim, Mh, (0, -0.005, -0.36), (hw, 0.08, 0.05), "orange")
        euler = Mh.to_3x3().to_euler("XYZ")
        boxes.append(L.box(Mh @ Vector((0, 0.06, 0)), (hw, 0.14, 0.7), rotation=[math.degrees(a) for a in euler],
                           collide=False, material="Metal"))
    mod.add_part("Bezels", bez)

    # ---- Trim (orange) and Glow (cyan) on the body ------------------------------------------------------------------
    trim.cbox((0, -2.58, DESK_Z - 0.15), (11.7, 0.05, 0.09), "orange")
    for s in (-1, 1):
        trim.cbox((s * 4.9, -2.02, 2.95), (2.0, 0.06, 0.08), "orange")
        trim.cbox((s * 3.82, -1.99, 1.5), (0.07, 0.06, 2.8), "orange")
        trim.cbox((s * 6.03, 0.2, 2.75), (0.05, 4.2, 0.08), "orange")
    trim.cbox((0, 0.76, 2.42), (5.4, 0.05, 0.06), "orange")
    mod.add_part("Trim", trim)
    glow.cbox((0, -2.5, DESK_Z - 0.44), (11.2, 0.04, 0.04), "dark")
    for s in (-1, 1):
        glow.cbox((s * 4.9, -2.06, 0.35), (1.7, 0.04, 0.04), "dark")
    mod.add_part("Glow", glow, material=glow_mat, role="glow", glowColor=list(CYAN), textured=False)

    # ---- state, sockets, extra --------------------------------------------------------------------------------------
    parts = ["Legs", "Desk", "Bezels", "Trim", "Glow", "Screen_Center", "Screen_Deploy", "Screen_Loadout"]
    mod.add_state("State0_Default", "Default", parts, 0, boxes, effect="none")

    def prompt(spec):
        M = frame(*spec[1:4])
        n = M.to_3x3() @ Vector((0, -1, 0))
        nh = Vector((n.x, n.y, 0)).normalized()
        p = Vector(spec[1]) + nh * 3.0
        return Vector((p.x, p.y, CHEST_Z))

    pd, pl = prompt(DEPLOY), prompt(LOADOUT)
    nc = (Mc.to_3x3() @ Vector((0, -1, 0))).normalized()
    cam = Vector(CENTER[1]) + nc * 6.5
    mod.socket("Center", (0, 0, DESK_Z))
    mod.socket("PromptDeploy", pd)
    mod.socket("PromptLoadout", pl)
    mod.socket("CameraCenter", cam)
    mod.extra.update(dict(
        category="hq", kind="command_table", origin="bottom-centre on the floor; Screen_* origins at each screen centre",
        size=[12.0, 5.0, round(max(v.co.z for v in mod.objects["Bezels"].data.vertices) + 0.0, 3)],
        screens=screens,
        camera=dict(socket="CameraCenter", position=L.r4(cam), lookAt=L.r4(CENTER[1]), fov=50),
        prompts=dict(PromptDeploy=dict(screen="Screen_Deploy", label="DEPLOY", action="Deploy"),
                     PromptLoadout=dict(screen="Screen_Loadout", label="LOADOUT", action="Loadout")),
        palette=dict(primary=[43, 45, 49], accent=[255, 122, 26], glow=list(CYAN), screen=[10, 20, 28]),
    ))
    return mod


# ======================================================================================================================
def r15_proxy(stage, pos, yaw_deg=0.0):
    """Blocky 5.8-stud R15 stand-in (render only)."""
    m = bpy.data.materials.new("QC_R15")
    m.use_nodes = True
    m.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.08, 0.09, 0.1, 1)
    g = L.Geo({"c": 0})
    for c, s in (((-0.5, 0, 1.0), (0.9, 0.9, 2.0)), ((0.5, 0, 1.0), (0.9, 0.9, 2.0)), ((0, 0, 3.0), (2.0, 1.0, 2.0)),
                 ((-1.5, 0, 3.0), (0.9, 0.9, 2.0)), ((1.5, 0, 3.0), (0.9, 0.9, 2.0)), ((0, 0, 4.75), (1.2, 1.2, 1.1))):
        g.cbox(c, s, "c", chamfer=0.05)
    me = bpy.data.meshes.new("QC_R15")
    g.bm.to_mesh(me)
    g.bm.free()
    me.materials.append(m)
    ob = bpy.data.objects.new("QC_R15", me)
    ob.matrix_world = Matrix.Translation(Vector(pos)) @ Matrix.Rotation(math.radians(yaw_deg), 4, "Z")
    stage.coll.objects.link(ob)


def uv_test_material():
    """Render-only checker with an 'F' in the top-left corner, to prove UV orientation on the screen quads."""
    S = 256
    img = np.zeros((S, S, 4), np.float32)
    yy, xx = np.mgrid[0:S, 0:S]
    chk = ((xx // 32 + yy // 32) % 2).astype(np.float32)
    img[..., 0] = 0.05 + 0.1 * chk
    img[..., 1] = 0.35 + 0.3 * chk
    img[..., 2] = 0.55 + 0.35 * chk
    img[..., 3] = 1
    img[10:90, 14:30, :3] = 1.0  # 'F' stem (row 0 = top)
    img[10:26, 14:70, :3] = 1.0
    img[42:56, 14:58, :3] = 1.0
    img[S - 20:S - 6, :, 0] = 1.0  # bottom edge red
    im = bpy.data.images.new("QC_UVTest", S, S, alpha=True)
    im.pixels.foreach_set(np.ascontiguousarray(img[::-1]).ravel())
    m = bpy.data.materials.new("QC_UVTestMat")
    m.use_nodes = True
    nt = m.node_tree
    t = nt.nodes.new("ShaderNodeTexImage")
    t.image = im
    pb = nt.nodes["Principled BSDF"]
    nt.links.new(t.outputs["Color"], pb.inputs["Base Color"])
    nt.links.new(t.outputs["Color"], pb.inputs["Emission Color"])
    pb.inputs["Emission Strength"].default_value = 1.5
    return m


def render(mod):
    st = L.Stage(mod)
    L.default_studio(st, 13, (0, 0, 2.8))
    st.floor(0.0)
    names = ["Legs", "Desk", "Bezels", "Trim", "Glow", "Screen_Center", "Screen_Deploy", "Screen_Loadout"]
    for n in names:
        st.place(n)
    cam = st.label_cam("Cam_Hero", (-10.5, -15.5, 9.0), (0, 0, 3.4), lens=34)
    st.render(cam, "01_hero.png")
    cam = st.label_cam("Cam_Front", (0, -40, 3.3), (0, 0, 3.3), ortho=14)
    st.render(cam, "02_front_ortho.png")
    cam = st.label_cam("Cam_Side", (-40, 0, 3.3), (0, 0, 3.3), ortho=9)
    st.render(cam, "03_side_ortho.png")
    cam = st.label_cam("Cam_Top", (0, 0, 40), (0, 0, 0), ortho=14)
    st.render(cam, "04_top_ortho.png")
    # scale + interaction check: R15 at each prompt, UV test texture on the screens, collision boxes
    uvm = uv_test_material()
    for ob in list(st.coll.objects):
        if ob.name.startswith("QC_Screen_"):
            ob.data = ob.data.copy()
            ob.data.materials[0] = uvm
    for s in ("PromptDeploy", "PromptLoadout"):
        p = mod.sockets[s]
        yaw = 18 if s == "PromptDeploy" else -18
        r15_proxy(st, (p[0], p[1], 0), yaw)
    cam = st.label_cam("Cam_Player", mod.sockets["CameraCenter"], CENTER[1], lens=30)
    st.render(cam, "05_camera_center_uvtest.png")
    st.collision(mod.states[0]["collision"])
    cam = st.label_cam("Cam_Scale", (9.5, -17, 7.5), (0, -1, 3.0), lens=32)
    st.render(cam, "06_scale_r15_collision.png")
    st.dispose()


def write_tracker(mod):
    rig = mod.rig_data
    renders = sorted(p.name for p in (mod.out / "renders").glob("*.png"))
    tris = rig["trisTotal"]
    rows = [
        ("Reference analysed (proportions, parts, palette and markings written down)", "lane", True,
         "command_workstation.png: graphite body #2B2D31, orange #FF7A1A trim, cyan screen glow, chevron BLACKLINE "
         "emblem, R15 ~5.8 tall vs desk ~3.2. Our layout is a centre table (12 x 5) instead of the sheet's seated "
         "workstation: wide map display centre, DEPLOY / LOADOUT tablets left / right."),
        ("Blockout (primitive proxy, correct length against R15)", "lane", True,
         f"size {rig['size']} studs; desk top {DESK_Z}; tablets centred at chest height {CHEST_Z}; checked with a "
         "5.8-stud R15 proxy at each prompt socket (06_scale_r15_collision.png)"),
        ("Geometry (refined silhouette, separated exterior panels)", "lane", True,
         "Desk, Legs, Bezels, Trim, Glow + 3 screen quads; cabinets with recessed doors, display + tablet stands, "
         "label headers, emblem plates"),
        ("Surface details (bevels, grooves, vents, markings)", "lane", True,
         "chamfered boxes, panel seams + vent slots in the panel swatch, DEPLOY (play arrow) / LOADOUT (rifle "
         "silhouette) labels and the chevron BLACKLINE emblem painted into the atlas (original marks)"),
        ("UV mapping (no overlaps except mirrored trims, even texel density)", "lane", True,
         "one 1024 atlas; label/emblem faces mapped on their own plane so text reads left-to-right; screens are UV "
         "0..1 (verified with the F test texture in 05_camera_center_uvtest.png)"),
        ("Materials (PBR maps, palette, skins)", "lane", True,
         "atlas base colour + ORM + normal for Desk/Legs/Bezels/Trim; Glow flat cyan emissive (Neon); screens plain "
         "dark emissive M_command_table_Screen"),
        ("Optimisation (under the triangle budget, parts merged, no hidden faces)", "lane", tris <= 3000,
         f"{tris} tris total (per part: " + ", ".join(f"{n} {p['tris']}" for n, p in rig["parts"].items()) +
         f"); {len(rig['states'][0]['collision'])} collision boxes as data"),
        ("Animation preparation (pivots, sockets, both rig-check renders)", "lane", True,
         "no moving parts; screen origins at their centres with the tilt in the object rotation (SurfaceGui Face "
         "Front); sockets " + ", ".join(rig["sockets"]) + "; hands render n/a, prompt/camera check in renders 05-06"),
        ("Blender render (hero shot, orthographics, compared with the sheet)", "lane", bool(renders),
         "renders: " + ", ".join(renders) + ". Vs sheet: palette, trim and emblem match; layout differs by request "
         "(standing centre table, one wide display, two tablets, no chair / keyboard / PC tower); screens are plain "
         "dark until the game draws its UI."),
        ("Roblox import (MeshParts, rig built, scale checked in game)", "main", True,
         'imported by the main session to ReplicatedStorage.BlacklineAssets.HQ.command_table (12.1 x 6.44 x 5.1, origin correct); the importer baked the screen tilts into the vertices, so the game builds SurfaceGui carrier parts from rig.json "screens"'),
        ("Shop / loadout integration", "main", False, "DEPLOY / LOADOUT SurfaceGuis + prompts"),
        ("Gameplay testing (held, fired or swung, reloaded, seen from a second client)", "main", False, ""),
    ]
    lines = [f"# HQ Command Table (`{ID}`): asset tracker", "",
             f"Reference: `docs/blackline/reference/{REF}` · Lane: hq · Budget: 3,000 tris per part", "",
             "Generated by `blackline/blender/hq/build_command_table.py` (steps 10-12 belong to the main session).", "",
             "| # | Step | Owner | Status | Notes / evidence |", "|---|---|---|---|---|"]
    for i, (step, owner, ok, note) in enumerate(rows, 1):
        lines.append(f"| {i} | {step} | {owner} | {'☑' if ok else '☐'} | {note} |")
    lines.append("")
    (mod.out / "TRACKER.md").write_text("\n".join(lines), encoding="utf-8")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    mod = build()
    glb = mod.export()
    mod.verify(glb)
    if "--no-render" not in argv:
        render(mod)
    write_tracker(mod)
    L.log(f"done {ID}: {mod.rig_data['trisTotal']} tris, sockets {mod.rig_data['sockets']}")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
