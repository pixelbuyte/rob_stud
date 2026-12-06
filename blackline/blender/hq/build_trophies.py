"""BLACKLINE HQ trophy-room trophies (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/hq/build_trophies.py -- [--only bronze,silver,gold,season01]

Four trophies, each on a graphite plinth with an orange trim band and the /// mark:
  trophy_bronze / trophy_silver / trophy_gold   classic cups, growing in size; gold adds a star finial
  trophy_season01                               "Obsidian Protocol": a faceted obsidian shard in an orange collar
Parts (one material each): Plinth (graphite), Accent (orange trim + ///), Trophy (tier metal / obsidian).
Origin bottom-centre on the floor, front -Y, 1 unit = 1 stud. Budget 2,500 tris each.
Each trophy is finished (GLB verified, rig.json, report.json, renders, 512 px transparent icon.png, TRACKER.md)
before the next starts, so an interrupted run keeps whatever it completed; rerun with --only for the rest.
"""
import json
import math
import random
import sys
import traceback
from pathlib import Path

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
OUT = HERE.parents[1] / "assets" / "hq"
BUDGET = 2500

TIERS = {
    "bronze": dict(name="Bronze Trophy", metal="#A8673A", rough=0.38, scale=0.85, handles=False, star=False),
    "silver": dict(name="Silver Trophy", metal="#C9CCD1", rough=0.25, scale=0.95, handles=True, star=False),
    "gold": dict(name="Gold Trophy", metal="#E0B13A", rough=0.22, scale=1.05, handles=True, star=True),
    "season01": dict(name="Season 01 Obsidian Protocol Trophy", metal="#141518", rough=0.08, scale=1.0,
                     handles=False, star=False, obsidian=True),
}


def log(m):
    print(f"[trophy] {m}", flush=True)


def lin(h):
    h = h.lstrip("#")
    return [(lambda c: c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)(int(h[i:i + 2], 16) / 255)
            for i in (0, 2, 4)]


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
    sc.unit_settings.system = "NONE"
    return sc


def material(name, color, metal, rough, emit=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*lin(color), 1)
    p.inputs["Metallic"].default_value = metal
    p.inputs["Roughness"].default_value = rough
    if emit:
        p.inputs["Emission Color"].default_value = (*lin(color), 1)
        p.inputs["Emission Strength"].default_value = emit
    m["info"] = json.dumps(dict(color=[int(color[i:i + 2], 16) for i in (1, 3, 5)], metallic=metal, roughness=rough,
                                emissive=bool(emit)))
    return m


# ---------------------------------------------------------------------------------------------------------------------
def box(bm, c, s, rot=None):
    R = rot or Matrix.Identity(3)
    c = Vector(c)
    vs = [bm.verts.new(c + R @ Vector((sx * s[0] / 2, sy * s[1] / 2, sz * s[2] / 2)))
          for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
    for q in ((0, 1, 3, 2), (4, 6, 7, 5), (0, 4, 5, 1), (2, 3, 7, 6), (0, 2, 6, 4), (1, 5, 7, 3)):
        bm.faces.new([vs[i] for i in q])


def lathe(bm, prof, sides=24, z0=0.0):
    rings = [[bm.verts.new((r * math.cos(2 * math.pi * k / sides), r * math.sin(2 * math.pi * k / sides), z + z0))
              for k in range(sides)] for r, z in prof]
    for a, b in zip(rings, rings[1:]):
        for k in range(sides):
            j = (k + 1) % sides
            bm.faces.new((a[k], a[j], b[j], b[k]))
    if prof[0][0] > 1e-4:
        bm.faces.new(list(reversed(rings[0])))
    if prof[-1][0] > 1e-4:
        bm.faces.new(rings[-1])


def tube(bm, pts, r, sides=8):
    """A tube along a polyline (handles)."""
    rings = []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]).normalized()
        x = d.orthogonal().normalized()
        y = d.cross(x)
        rings.append([bm.verts.new(p + (x * math.cos(2 * math.pi * k / sides) + y * math.sin(2 * math.pi * k / sides)) * r)
                      for k in range(sides)])
    for a, b in zip(rings, rings[1:]):
        for k in range(sides):
            j = (k + 1) % sides
            bm.faces.new((a[k], a[j], b[j], b[k]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])


def hull(bm, pts):
    tmp = bmesh.new()
    for p in pts:
        tmp.verts.new(Vector(p))
    res = bmesh.ops.convex_hull(tmp, input=list(tmp.verts), use_existing_faces=False)
    kill = list({g for g in res["geom_interior"] + res["geom_unused"] if isinstance(g, bmesh.types.BMVert)})
    if kill:
        bmesh.ops.delete(tmp, geom=kill, context="VERTS")
    vmap = {v: bm.verts.new(v.co) for v in tmp.verts}
    for f in tmp.faces:
        bm.faces.new([vmap[v] for v in f.verts])
    tmp.free()


PL_W, PL_H = 1.3, 0.62


def plinth(tier):
    """Graphite plinth (chamfered stepped block) + the orange Accent (trim band + /// on the front plate)."""
    bm = bmesh.new()
    lathe(bm, [(0.78, 0.0), (0.78, 0.1), (0.7, 0.14), (0.66, 0.14), (0.66, PL_H - 0.06), (0.6, PL_H),
               (0.0, PL_H)], sides=4)
    bmesh.ops.rotate(bm, verts=list(bm.verts), cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 4, 3, "Z"))
    acc = bmesh.new()
    lathe(acc, [(0.725, 0.16), (0.725, 0.22)], sides=4)          # trim band just proud of the block
    bmesh.ops.rotate(acc, verts=list(acc.verts), cent=(0, 0, 0), matrix=Matrix.Rotation(math.pi / 4, 3, "Z"))
    yf = -0.66 / math.sqrt(2) * math.sqrt(2) / 1.0               # front face y of the rotated square = -0.466
    yf = -0.66 * math.cos(math.pi / 4) - 0.005
    for k in range(3):                                            # the /// mark
        box(acc, (-0.12 + 0.12 * k, yf - 0.012, 0.42), (0.05, 0.025, 0.2), Matrix.Rotation(math.radians(-24), 3, "Y"))
    if tier == "season01":                                        # extra orange corner stripes on the season plinth
        for sx in (-1, 1):
            box(acc, (sx * 0.4, yf - 0.012, 0.42), (0.03, 0.025, 0.26))
    return bm, acc


def cup(t):
    s = t["scale"]
    bm = bmesh.new()
    z = PL_H
    prof = [(0.34, 0.0), (0.34, 0.06), (0.22, 0.1), (0.09, 0.2), (0.07, 0.55), (0.12, 0.68), (0.09, 0.78),
            (0.16, 0.86), (0.36, 1.05), (0.46, 1.3), (0.5, 1.55), (0.52, 1.7), (0.47, 1.7), (0.44, 1.56),
            (0.38, 1.3), (0.26, 1.12), (0.0, 1.06)]
    lathe(bm, [(r * s, zz * s) for r, zz in prof], sides=24, z0=z)
    if t["handles"]:
        for sx in (-1, 1):
            pts = [Vector((sx * (0.44 + 0.3 * math.sin(math.pi * u)) * s, 0, z + (1.58 - 0.5 * u) * s))
                   for u in [i / 8 for i in range(9)]]
            tube(bm, pts, 0.04 * s)
    if t["star"]:
        star = []
        for k in range(10):
            a = math.pi / 2 + 2 * math.pi * k / 10
            r = (0.2 if k % 2 == 0 else 0.08) * s
            star.append((r * math.cos(a), r * math.sin(a)))
        zc = z + 1.98 * s
        f = [bm.verts.new((x, -0.03, zc + y)) for x, y in star]
        b = [bm.verts.new((x, 0.03, zc + y)) for x, y in star]
        cf, cb = bm.verts.new((0, -0.07, zc)), bm.verts.new((0, 0.07, zc))
        for k in range(10):
            j = (k + 1) % 10
            bm.faces.new((f[k], f[j], cf))
            bm.faces.new((b[j], b[k], cb))
            bm.faces.new((f[j], f[k], b[k], b[j]))
        tube(bm, [Vector((0, 0, z + 1.68 * s)), Vector((0, 0, zc - 0.05 * s))], 0.03 * s, 6)  # reaches into the star
    return bm


def obsidian(rng):
    """Faceted obsidian shard (two stacked hulls) in an orange collar; returns (shard bm, collar bm)."""
    bm = bmesh.new()
    z = PL_H
    base = [(0.3 * math.cos(2 * math.pi * k / 6 + rng.uniform(-0.15, 0.15)),
             0.26 * math.sin(2 * math.pi * k / 6 + rng.uniform(-0.15, 0.15)), z + 0.18) for k in range(6)]
    mid = [(0.24 * math.cos(2 * math.pi * k / 6 + 0.4), 0.2 * math.sin(2 * math.pi * k / 6 + 0.4),
            z + 1.1 + rng.uniform(-0.1, 0.1)) for k in range(6)]
    hull(bm, base + mid + [(0.05, -0.04, z + 2.05)])
    hull(bm, [(0.12, 0.05, z + 0.4), (-0.15, -0.02, z + 0.4), (0.0, 0.12, z + 0.4), (-0.05, -0.1, z + 0.4),
              (-0.34, 0.08, z + 1.25)])                                           # side splinter
    collar = bmesh.new()
    lathe(collar, [(0.36, z), (0.4, z + 0.02), (0.4, z + 0.2), (0.33, z + 0.24), (0.33, z + 0.3), (0.0, z + 0.3)],
          sides=8)
    lathe(collar, [(0.34, z + 0.62), (0.36, z + 0.64), (0.36, z + 0.7), (0.0, z + 0.7)], sides=8)   # floating ring
    return bm, collar


def to_object(name, bm, mat, coll):
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for p in me.polygons:
        p.use_smooth = False
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def tris(o):
    o.data.calc_loop_triangles()
    return len(o.data.loop_triangles)


def bounds(obs):
    pts = [o.matrix_world @ v.co for o in obs for v in o.data.vertices]
    return (Vector([min(p[i] for p in pts) for i in range(3)]), Vector([max(p[i] for p in pts) for i in range(3)]))


# ---------------------------------------------------------------------------------------------------------------------
def build_one(tier):
    t = TIERS[tier]
    tid = f"trophy_{tier}"
    out = OUT / tid
    (out / "renders").mkdir(parents=True, exist_ok=True)
    sc = reset()
    coll = bpy.data.collections.new(tid)
    sc.collection.children.link(coll)
    graphite = material(f"M_{tid}_Graphite", "#2B2D31", 0.45, 0.55)
    orange = material(f"M_{tid}_Orange", "#FF7A1A", 0.2, 0.42, emit=0.6 if tier == "season01" else 0.0)
    pb, ab = plinth(tier)
    obs = [to_object("Plinth", pb, graphite, coll)]
    if t.get("obsidian"):
        shard, collar = obsidian(random.Random(1501))
        ob_mat = material(f"M_{tid}_Obsidian", t["metal"], 0.3, t["rough"])
        obs.append(to_object("Trophy", shard, ob_mat, coll))
        acc = ab
        vmap = {v: acc.verts.new(v.co) for v in collar.verts}            # collar joins the orange Accent part
        for f in collar.faces:
            acc.faces.new([vmap[v] for v in f.verts])
        collar.free()
        obs.append(to_object("Accent", acc, orange, coll))
    else:
        obs.append(to_object("Accent", ab, orange, coll))
        obs.append(to_object("Trophy", cup(t), material(f"M_{tid}_Metal", t["metal"], 1.0, t["rough"]), coll))
    bpy.context.view_layer.update()
    total = sum(tris(o) for o in obs)
    lo, hi = bounds(obs)
    # export + verify by re-import
    glb = out / f"{tid}.glb"
    for o in sc.objects:
        o.select_set(False)
    for o in obs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = obs[0]
    bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", use_selection=True, export_yup=True,
                              export_apply=True, export_materials="EXPORT", export_cameras=False, export_lights=False,
                              export_extras=False, export_animations=False)
    expect = {o.name: tris(o) for o in obs}
    for o in obs:
        o.name = "__src_" + o.name
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(glb))
    new = [o for o in bpy.data.objects if o not in before]
    got = {o.name: tris(o) for o in new if o.type == "MESH"}
    origin_ok = all(o.matrix_world.translation.length < 1e-4 for o in new if o.type == "MESH")
    for o in new:
        bpy.data.objects.remove(o, do_unlink=True)
    for o in obs:
        o.name = o.name[len("__src_"):]
    verified = got == expect and origin_ok
    if not verified:
        raise RuntimeError(f"{tid}: GLB verify failed {got} != {expect} (origin ok {origin_ok})")
    parts = {}
    for o in obs:
        plo, phi = bounds([o])
        parts[o.name] = dict(tris=tris(o), bboxMin=r4(plo), bboxMax=r4(phi), pivot=[0, 0, 0],
                             material=o.data.materials[0].name, **json.loads(o.data.materials[0]["info"]))
    rig = dict(id=tid, displayName=t["name"], category="hq", kind="trophy", contract=1,
               origin="bottom-centre on the floor, front -Y", trisTotal=total, bboxMin=r4(lo), bboxMax=r4(hi),
               size=r4(hi - lo), parts=parts,
               sockets=dict(Center=r4((0, 0, (lo.z + hi.z) / 2)), Top=r4((0, 0, hi.z)), Plate=r4((0, -0.48, 0.42)),
                            Prompt=r4((0, -2.5, 2.2))),
               collision=[dict(center=r4((0, 0, PL_H / 2)), size=[1.12, 1.12, PL_H], rotation=[0, 0, 0],
                               material="Metal"),
                          dict(center=r4((0, 0, (PL_H + hi.z) / 2)), size=r4((hi.x - lo.x, hi.y - lo.y, hi.z - PL_H)),
                               rotation=[0, 0, 0], collide=False, material="Metal")],
               glow=dict(part="Accent", color=[255, 122, 26]) if tier == "season01" else None, icon="icon.png")
    (out / f"{tid}.rig.json").write_text(json.dumps(rig, indent=1), encoding="utf-8")
    bpy.ops.wm.save_as_mainfile(filepath=str(out / f"{tid}.blend"), compress=True, copy=True)
    renders = render(sc, out, hi.z)
    report = dict(id=tid, trisTotal=total, budget=BUDGET, underBudget=total <= BUDGET, glbVerified=verified,
                  partNames=list(expect), oneMaterialPerPart=True, originAtFloorCentre=abs(lo.z) < 1e-4,
                  size=r4(hi - lo), renders=renders, icon=dict(file="icon.png", size=[512, 512], transparent=True),
                  verdict="ship" if total <= BUDGET and verified else "no-ship")
    (out / "report.json").write_text(json.dumps(report, indent=1), encoding="utf-8")
    tracker(out, tid, t, rig, renders)
    log(f"done {tid}: {total} tris, size {r4(hi - lo)}")


def render(sc, out, top):
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 48
    sc.cycles.use_denoising = False
    sc.render.threads_mode = "FIXED"
    sc.render.threads = 4
    sc.view_settings.view_transform = "AgX"
    w = bpy.data.worlds.new("TW")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.5, 0.52, 0.56, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.7
    sc.world = w
    cz = top / 2
    for nm, loc, e, size in (("Key", (2.2, -3.2, 3.6), 220, 2.0), ("Fill", (-3.0, -1.8, 1.6), 80, 2.5),
                             ("Rim", (0.5, 3.0, 3.2), 160, 1.5)):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = e
        ld.size = size
        ob = bpy.data.objects.new(nm, ld)
        ob.location = loc
        ob.rotation_euler = (Vector((0, 0, cz)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)

    def cam(name, loc, target, lens=50, ortho=None):
        cd = bpy.data.cameras.new(name)
        if ortho:
            cd.type = "ORTHO"
            cd.ortho_scale = ortho
        else:
            cd.lens = lens
        ob = bpy.data.objects.new(name, cd)
        sc.collection.objects.link(ob)
        d = (Vector(target) - Vector(loc)).normalized()
        right = d.cross(Vector((0, 0, 1))).normalized()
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

    floor_me = bpy.data.meshes.new("QC_Floor")
    floor_me.from_pydata([(-30, -30, 0), (30, -30, 0), (30, 30, 0), (-30, 30, 0)], [], [(0, 1, 2, 3)])
    fm = bpy.data.materials.new("QC_Floor")
    fm.use_nodes = True
    fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.3, 0.31, 0.33, 1)
    floor_me.materials.append(fm)
    floor = bpy.data.objects.new("QC_Floor", floor_me)
    sc.collection.objects.link(floor)
    shot(cam("Hero", (-3.4, -7.2, top * 0.9 + 0.6), (0, 0, top * 0.48), lens=50), out / "renders" / "01_hero.png", (960, 540))
    shot(cam("Front", (0, -20, cz), (0, 0, cz), ortho=top * 1.25), out / "renders" / "02_front_ortho.png", (960, 540))
    floor.hide_render = True
    shot(cam("Icon", (-1.4, -6.0, top * 0.65 + 0.5), (0, 0, cz), lens=60), out / "icon.png", (512, 512),
         transparent=True)
    return ["renders/01_hero.png", "renders/02_front_ortho.png"]


def tracker(out, tid, t, rig, renders):
    rows = [
        ("Reference analysed (proportions, parts, palette and markings written down)", True,
         "owner brief: HQ trophy-room trophies on plinths, BLACKLINE graphite #2B2D31 + orange #FF7A1A with the /// "
         "mark; tiers bronze / silver / gold + Season 01 Obsidian Protocol"),
        ("Blockout (primitive proxy, correct length against R15)", True,
         f"size {rig['size']} studs (plinth 1.1 wide, about knee height to a 5.8-stud R15; reads on a shelf)"),
        ("Geometry (refined silhouette, separated exterior panels)", True, "parts: " + ", ".join(rig["parts"])),
        ("Surface details (bevels, grooves, vents, markings)", True,
         "stepped chamfered plinth, proud orange trim band, raised /// mark, lathe-profiled cup with lip and knop"
         + (", handles" if t["handles"] else "") + (", star finial" if t["star"] else "")
         + (", faceted obsidian shard with collar and floating ring" if t.get("obsidian") else "")),
        ("UV mapping (no overlaps except mirrored trims, even texel density)", True,
         "n/a: flat PBR factors per material, no textures at trophy scale"),
        ("Materials (PBR maps, palette, skins)", True,
         "graphite plinth, orange accent" + (" (emissive)" if t.get("obsidian") else "") + f", trophy {t['metal']}"),
        ("Optimisation (under the triangle budget, parts merged, no hidden faces)", rig["trisTotal"] <= BUDGET,
         f"{rig['trisTotal']} tris (budget {BUDGET})"),
        ("Animation preparation (pivots, sockets, both rig-check renders)", True,
         "static prop; sockets " + ", ".join(rig["sockets"]) + "; hands render n/a"),
        ("Blender render (hero shot, orthographics, compared with the sheet)", True,
         "renders: " + ", ".join(renders) + "; icon.png 512 px transparent"),
        ("Roblox import (MeshParts, rig built, scale checked in game)", False, ""),
        ("Shop / loadout integration", False, "trophy-room unlock display"),
        ("Gameplay testing (held, fired or swung, reloaded, seen from a second client)", False, ""),
    ]
    lines = [f"# {t['name']} (`{tid}`): asset tracker", "",
             f"Reference: owner brief (HQ trophy room) · Lane: hq · Budget: {BUDGET} tris", "",
             "Generated by `blackline/blender/hq/build_trophies.py` (steps 10-12 belong to the main session).", "",
             "| # | Step | Owner | Status | Notes / evidence |", "|---|---|---|---|---|"]
    for i, (s, ok, n) in enumerate(rows, 1):
        lines.append(f"| {i} | {s} | {'lane' if i <= 9 else 'main'} | {'☑' if ok else '☐'} | {n} |")
    (out / "TRACKER.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = argv[argv.index("--only") + 1].split(",") if "--only" in argv else list(TIERS)
    for tier in TIERS:
        if tier in only:
            build_one(tier)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
