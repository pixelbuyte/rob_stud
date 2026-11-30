"""BLACKLINE credit chip (Blender 5.2, headless): the octagonal "CR" currency token from credit_chip.png.

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/hq/build_credit_chip.py -- [--no-render]

Parts (one material each):
  Rim    amber brass: bevelled octagonal rim with three engraved notches centred on its bottom flat, plus the raised
         "CR" letters on both faces
  Face   graphite inset face (lower than the rim, as on the sheet)
The chip stands upright with its front face towards -Y (the sheet's front view) and its notches at the bottom.
Origin: the chip's centre (so a pickup can spin it about Z). Output: blackline/assets/hq/credit_chip/
  credit_chip.glb / .blend / .rig.json, icon.png (256 px front view, transparent background), renders/, TRACKER.md
"""
import json
import math
import sys
import traceback
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUT = REPO / "blackline" / "assets" / "hq" / "credit_chip"
ID = "credit_chip"

R_OUT = 0.8      # rim corner radius (flat-to-flat 1.48 studs)
R_IN = 0.6       # inset face corner radius
T_RIM = 0.2      # rim thickness (Y)
T_FACE = 0.13    # inset face thickness: 0.035 lower than the rim on each side
LET_H = 0.46     # letter height
LET_T = 0.035    # letter relief above the face
STROKE = 0.085


def log(m):
    print(f"[chip] {m}", flush=True)


def lin(h):
    h = h.lstrip("#")
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


def r4(v):
    return [round(float(x), 4) for x in v]


def reset():
    sc = bpy.context.scene
    for attr in ("objects", "meshes", "materials", "cameras", "lights", "worlds", "images", "collections"):
        for b in list(getattr(bpy.data, attr)):
            try:
                getattr(bpy.data, attr).remove(b)
            except (RuntimeError, ReferenceError):
                pass
    return sc


def material(name, color, metal, rough):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*lin(color), 1)
    p.inputs["Metallic"].default_value = metal
    p.inputs["Roughness"].default_value = rough
    return m


def octa(r, k):
    """Corner k of an octagon with flats at top / bottom / sides (corners at 22.5 + 45k degrees), in XZ."""
    a = math.radians(22.5 + 45 * k)
    return r * math.cos(a), r * math.sin(a)


def rim_bm():
    """Closed octagonal ring swept along a bevelled profile (radius, y)."""
    prof = [(R_IN, -T_RIM / 2), (R_OUT - 0.05, -T_RIM / 2), (R_OUT, -T_RIM / 2 + 0.05), (R_OUT, T_RIM / 2 - 0.05),
            (R_OUT - 0.05, T_RIM / 2), (R_IN, T_RIM / 2)]
    bm = bmesh.new()
    rings = []
    for k in range(8):
        cx, cz = octa(1.0, k)
        rings.append([bm.verts.new((cx * r, y, cz * r)) for r, y in prof])
    n = len(prof)
    for k in range(8):
        a, b = rings[k], rings[(k + 1) % 8]
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    return bm


def prism_octagon(bm, r, y0, y1):
    f = [bm.verts.new((octa(r, k)[0], y0, octa(r, k)[1])) for k in range(8)]
    b = [bm.verts.new((octa(r, k)[0], y1, octa(r, k)[1])) for k in range(8)]
    bm.faces.new(f)
    bm.faces.new(list(reversed(b)))
    for k in range(8):
        j = (k + 1) % 8
        bm.faces.new((f[k], f[j], b[j], b[k]))


def box(bm, cx, cz, w, h, y0, y1, rot=0.0):
    c = Vector((cx, 0, cz))
    R = Matrix.Rotation(rot, 3, "Y")
    pts = []
    for sx, sz in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
        p = c + R @ Vector((sx * w / 2, 0, sz * h / 2))
        pts.append(p)
    f = [bm.verts.new((p.x, y0, p.z)) for p in pts]
    b = [bm.verts.new((p.x, y1, p.z)) for p in pts]
    bm.faces.new(f)
    bm.faces.new(list(reversed(b)))
    for k in range(4):
        j = (k + 1) % 4
        bm.faces.new((f[k], f[j], b[j], b[k]))


def prism(bm, poly, y0, y1):
    """Extrude a simple XZ polygon between y0 and y1 (closed shell)."""
    f = [bm.verts.new((x, y0, z)) for x, z in poly]
    b = [bm.verts.new((x, y1, z)) for x, z in poly]
    faces = [bm.faces.new(f), bm.faces.new(list(reversed(b)))]
    n = len(poly)
    for k in range(n):
        j = (k + 1) % n
        faces.append(bm.faces.new((f[k], f[j], b[j], b[k])))
    bmesh.ops.recalc_face_normals(bm, faces=faces)


def letters(bm, y0, y1, mirror=False):
    """Blocky 'CR' as non-overlapping extruded outlines (no coplanar overlaps, so no z-fighting).
    mirror=True for the back face, so it reads correctly from +Y."""
    s, h, w, c = STROKE, LET_H, 0.3, 0.09
    gap = 0.07
    cx = -(w + gap) / 2
    C = [(cx + w / 2, h / 2), (cx - w / 2 + c, h / 2), (cx - w / 2, h / 2 - c), (cx - w / 2, -h / 2 + c),
         (cx - w / 2 + c, -h / 2), (cx + w / 2, -h / 2), (cx + w / 2, -h / 2 + s),
         (cx - w / 2 + s + c * 0.4, -h / 2 + s), (cx - w / 2 + s, -h / 2 + s + c * 0.4),
         (cx - w / 2 + s, h / 2 - s - c * 0.4), (cx - w / 2 + s + c * 0.4, h / 2 - s), (cx + w / 2, h / 2 - s)]
    x0 = (w + gap) / 2 - w / 2
    xr = x0 + w
    zm = -0.01
    stem = [(x0, -h / 2), (x0 + s, -h / 2), (x0 + s, h / 2), (x0, h / 2)]
    bowl = [(x0 + s, h / 2), (x0 + s, h / 2 - s), (xr - s, h / 2 - s), (xr - s, zm + s), (x0 + s, zm + s),
            (x0 + s, zm), (xr - c, zm), (xr, zm + c), (xr, h / 2 - c), (xr - c, h / 2)]
    leg = [(x0 + s + 0.03, zm), (x0 + s + 0.03 + s * 1.25, zm), (xr, -h / 2), (xr - s * 1.25, -h / 2)]
    for poly in (C, stem, bowl, leg):
        if mirror:
            poly = [(-x, z) for x, z in reversed(poly)]
        prism(bm, poly, y0, y1)


def notch_cutter():
    """Three short parallel vertical cuts centred on the rim's bottom flat, through the front and back faces."""
    bm = bmesh.new()
    zb = -R_OUT * math.cos(math.radians(22.5))
    for dx in (-0.07, 0.0, 0.07):
        box(bm, dx, zb + 0.06, 0.035, 0.15, -T_RIM, T_RIM)
    return bm


def to_object(name, bm, mat, coll):
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def build():
    sc = reset()
    sc.unit_settings.system = "NONE"
    coll = bpy.data.collections.new(ID)
    sc.collection.children.link(coll)
    brass = material("M_credit_chip_Brass", "#C8922E", 1.0, 0.32)
    graphite = material("M_credit_chip_Graphite", "#26272A", 0.55, 0.72)
    # rim minus the notches (exact boolean, baked here)
    rim_ob = to_object("Rim_src", rim_bm(), brass, coll)
    cut_ob = to_object("Notch_cut", notch_cutter(), brass, coll)
    mod = rim_ob.modifiers.new("notch", "BOOLEAN")
    mod.operation = "DIFFERENCE"
    mod.object = cut_ob
    dg = bpy.context.evaluated_depsgraph_get()
    me = bpy.data.meshes.new_from_object(rim_ob.evaluated_get(dg))
    bpy.data.objects.remove(rim_ob, do_unlink=True)
    bpy.data.objects.remove(cut_ob, do_unlink=True)
    bm = bmesh.new()
    bm.from_mesh(me)
    bpy.data.meshes.remove(me)
    letters(bm, -T_FACE / 2 - LET_T, -T_FACE / 2 + 0.005)            # front
    letters(bm, T_FACE / 2 - 0.005, T_FACE / 2 + LET_T, mirror=True)   # back
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    rim = to_object("Rim", bm, brass, coll)
    bm = bmesh.new()
    prism_octagon(bm, R_IN + 0.01, -T_FACE / 2, T_FACE / 2)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    face = to_object("Face", bm, graphite, coll)
    for o in (rim, face):
        for p in o.data.polygons:
            p.use_smooth = False
    return sc, coll, [rim, face]


def tris(o):
    o.data.calc_loop_triangles()
    return len(o.data.loop_triangles)


def bounds(o):
    pts = [o.matrix_world @ v.co for v in o.data.vertices]
    return (Vector([min(p[i] for p in pts) for i in range(3)]), Vector([max(p[i] for p in pts) for i in range(3)]))


def export(sc, obs):
    OUT.mkdir(parents=True, exist_ok=True)
    glb = OUT / f"{ID}.glb"
    for o in sc.objects:
        o.select_set(False)
    for o in obs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = obs[0]
    res = bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", use_selection=True, export_yup=True,
                                    export_apply=True, export_materials="EXPORT", export_cameras=False,
                                    export_lights=False, export_extras=False, export_animations=False)
    if "FINISHED" not in res:
        raise RuntimeError("export failed")
    expect = {o.name: tris(o) for o in obs}
    for o in obs:
        o.name = "__src_" + o.name
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(glb))
    new = [o for o in bpy.data.objects if o not in before]
    got = {o.name: tris(o) for o in new if o.type == "MESH"}
    for o in new:
        bpy.data.objects.remove(o, do_unlink=True)
    for o in obs:
        o.name = o.name[len("__src_"):]
    if got != expect:
        raise RuntimeError(f"GLB verify failed: {got} != {expect}")
    log(f"exported + verified {glb.name}: {expect}")
    parts = {}
    lo_all, hi_all = Vector((9, 9, 9)), Vector((-9, -9, -9))
    for o in obs:
        lo, hi = bounds(o)
        lo_all = Vector(map(min, lo_all, lo))
        hi_all = Vector(map(max, hi_all, hi))
        m = o.data.materials[0]
        p = m.node_tree.nodes["Principled BSDF"]
        col = [round(x ** (1 / 2.2) * 255) for x in p.inputs["Base Color"].default_value[:3]]
        parts[o.name] = dict(pivot=[0, 0, 0], bboxMin=r4(lo), bboxMax=r4(hi), tris=tris(o), material=m.name,
                             color=col, metallic=p.inputs["Metallic"].default_value,
                             roughness=round(p.inputs["Roughness"].default_value, 2))
    rig = dict(id=ID, displayName="Credit Chip", category="hq", kind="currency_token", contract=1,
               origin="the chip's centre (spin axis = Z); front face towards -Y; notches at the bottom (-Z)",
               trisTotal=sum(p["tris"] for p in parts.values()), bboxMin=r4(lo_all), bboxMax=r4(hi_all),
               size=r4(hi_all - lo_all), parts=parts, sockets=dict(Center=[0, 0, 0]),
               icon="icon.png", palette=dict(brass=[200, 146, 46], graphite=[38, 39, 42]),
               notes="sheet credit_chip.png: octagonal, bevelled brass rim, lower graphite inset face, raised CR on "
                     "both faces, triple notch on the bottom rim")
    (OUT / f"{ID}.rig.json").write_text(json.dumps(rig, indent=1), encoding="utf-8")
    bpy.ops.wm.save_as_mainfile(filepath=str(OUT / f"{ID}.blend"), compress=True, copy=True)
    return rig


def render(sc, obs):
    (OUT / "renders").mkdir(exist_ok=True)
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 64
    sc.cycles.use_denoising = False
    sc.render.threads_mode = "FIXED"
    sc.render.threads = 4
    sc.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("ChipWorld")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.55, 0.55, 0.58, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.6
    sc.world = w
    for nm, loc, e, sz in (("Key", (1.6, -2.6, 2.2), 60, 1.6), ("Fill", (-2.4, -1.6, 0.6), 22, 2.0),
                           ("Rim", (0.4, 2.4, 1.8), 40, 1.0)):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = e
        ld.size = sz
        ob = bpy.data.objects.new(nm, ld)
        ob.location = loc
        ob.rotation_euler = (-Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)

    def cam(name, loc, ortho=None, lens=60):
        cd = bpy.data.cameras.new(name)
        if ortho:
            cd.type = "ORTHO"
            cd.ortho_scale = ortho
        else:
            cd.lens = lens
        ob = bpy.data.objects.new(name, cd)
        sc.collection.objects.link(ob)
        d = (-Vector(loc)).normalized()
        up = Vector((0, 0, 1)) if abs(d.z) < 0.99 else Vector((0, 1, 0))
        right = d.cross(up).normalized()
        m = Matrix((right, right.cross(d).normalized(), -d)).transposed().to_4x4()
        m.translation = Vector(loc)
        ob.matrix_world = m
        return ob

    def shot(c, path, res, transparent=False):
        sc.camera = c
        sc.render.resolution_x, sc.render.resolution_y = res
        sc.render.film_transparent = transparent
        sc.render.image_settings.color_mode = "RGBA" if transparent else "RGB"
        sc.render.filepath = str(path)
        bpy.ops.render.render(write_still=True)
        log(f"render {path.name}")

    shot(cam("Cam_Icon", (0, -10, 0), ortho=1.62), OUT / "icon.png", (256, 256), transparent=True)
    shot(cam("Cam_Front", (0, -10, 0), ortho=1.9), OUT / "renders" / "01_front_ortho.png", (960, 540))
    shot(cam("Cam_Hero", (-2.4, -4.4, 1.7), lens=70), OUT / "renders" / "02_hero.png", (960, 540))
    shot(cam("Cam_Edge", (0, -0.0001, -10), ortho=1.9), OUT / "renders" / "03_edge_bottom.png", (960, 540))


def tracker(rig, rendered):
    renders = sorted(p.name for p in (OUT / "renders").glob("*.png")) if rendered else []
    rows = [
        ("Reference analysed (proportions, parts, palette and markings written down)", True,
         "credit_chip.png: 8-sided flat token, bevelled rim, lower inset face, raised CR, triple notch centred on the "
         "bottom rim; amber brass rim + letters, graphite inset face"),
        ("Blockout (primitive proxy, correct length against R15)", True,
         f"size {rig['size']} studs (about the width of an R15 hand); coin-like thickness"),
        ("Geometry (refined silhouette, separated exterior panels)", True, "Rim (with CR + notches) and Face parts"),
        ("Surface details (bevels, grooves, vents, markings)", True,
         "bevelled rim edges, engraved triple notch (exact boolean), raised CR on both faces"),
        ("UV mapping (no overlaps except mirrored trims, even texel density)", True,
         "n/a: flat PBR factors per material (no textures needed at this size)"),
        ("Materials (PBR maps, palette, skins)", True, "amber brass (metallic 1, rough 0.32), graphite (0.55 / 0.72)"),
        ("Optimisation (under the triangle budget, parts merged, no hidden faces)", rig["trisTotal"] < 2000,
         f"{rig['trisTotal']} tris"),
        ("Animation preparation (pivots, sockets, both rig-check renders)", True,
         "origin at the centre so a pickup spins about Z; no moving parts"),
        ("Blender render (hero shot, orthographics, compared with the sheet)", bool(renders),
         "renders: " + ", ".join(renders) + "; icon.png 256 px transparent front view. Vs sheet: same octagon, "
         "CR mark and notch layout; letters are blocky stroke boxes"),
        ("Roblox import (MeshParts, rig built, scale checked in game)", False, ""),
        ("Shop / loadout integration", False, "HUD balance / reward popup use icon.png"),
        ("Gameplay testing (held, fired or swung, reloaded, seen from a second client)", False, ""),
    ]
    lines = [f"# Credit Chip (`{ID}`): asset tracker", "",
             "Reference: `docs/blackline/reference/credit_chip.png` · Lane: hq · Budget: 2,000 tris", "",
             "Generated by `blackline/blender/hq/build_credit_chip.py` (steps 10-12 belong to the main session).", "",
             "| # | Step | Owner | Status | Notes / evidence |", "|---|---|---|---|---|"]
    for i, (s, ok, n) in enumerate(rows, 1):
        lines.append(f"| {i} | {s} | {'lane' if i <= 9 else 'main'} | {'☑' if ok else '☐'} | {n} |")
    (OUT / "TRACKER.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    sc, coll, obs = build()
    rig = export(sc, obs)
    rendered = "--no-render" not in argv
    if rendered:
        render(sc, obs)
    tracker(rig, rendered)
    log(f"done: {rig['trisTotal']} tris, size {rig['size']}")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
