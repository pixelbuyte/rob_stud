"""gem 1.0 / Map 01 BLACKSITE - one command rebuilds everything from code.

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 ^
        --python gem_1.0/blacksite/scripts/build_blacksite.py -- [flags]

Flags (after "--"):
    --skip-textures   reuse textures/*.png when present (procedural textures take ~45 s)
    --skip-export     do not rewrite the GLBs
    --skip-render     no QC renders
    --shots a,b       render only these QC shots (names from bs_layout.QC_SHOTS, plus "06_kit")
    --samples N       EEVEE samples for the QC renders (default 64)

Outputs (all under gem_1.0/blacksite/):
    textures/T_<Mat>_{Color,Normal,ORM}.png    tileable PBR sets + the sign atlas
    export/modules/<Module>.glb                 one GLB per kit module (objects at the origin)
    export/Blacksite_Kit_<Category>.glb         the kit grouped by category: one node per module -> one Model each
    export/blacksite_layout.json                module bounds (Roblox axes), placements, lights, materials
    export/BlacksiteLayout.luau                 the same data as a Roblox ModuleScript
    blend/blacksite.blend                       scenes "Blacksite_Map" (assembled map) and "Blacksite_Kit"
    renders/*.png, renders/compare_*.png        QC renders and reference | render comparisons
Never calls read_factory_settings (see gemkit.core.reset_scene).
"""

import json
import math
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAP_DIR = HERE.parent
GEM_DIR = MAP_DIR.parent
for p in (GEM_DIR / "common", HERE):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))

import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

from gemkit import core, render as gr  # noqa: E402
from gemkit import materials as gm  # noqa: E402

import bs_kit  # noqa: E402
import bs_layout  # noqa: E402
import bs_render  # noqa: E402
import bs_signs  # noqa: E402
import bs_textures  # noqa: E402
from bs_materials import MATERIALS  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
TEX_DIR = MAP_DIR / "textures"
EXPORT_DIR = MAP_DIR / "export"
BLEND_PATH = MAP_DIR / "blend" / "blacksite.blend"
RENDER_DIR = MAP_DIR / "renders"
REF_DIR = MAP_DIR / "reference"


def arg_value(name, default=None):
    if name in ARGS:
        i = ARGS.index(name)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return default


def to_roblox(v):
    """Blender (x, y, z) studs -> Roblox (x, y, z): X stays, Blender Z is Roblox Y, Blender -Y is Roblox Z."""
    return [round(v[0], 4), round(v[2], 4), round(-v[1], 4)]


def bbox_to_roblox(bb):
    (x0, y0, z0), (x1, y1, z1) = bb
    return [x0, z0, -y1], [x1, z1, -y0]


# ----------------------------------------------------------------------------------------------------------------------
def split_orm(tex_dir, force=False):
    """Roblox SurfaceAppearance wants separate greyscale RoughnessMap / MetalnessMap images; the GLBs carry the packed
    glTF ORM. Write T_<Name>_Roughness.png and T_<Name>_Metalness.png next to each ORM for manual texture setup."""
    from gemkit import texgen as tg
    for orm in sorted(tex_dir.glob("T_*_ORM.png")):
        base = orm.name[:-len("_ORM.png")]
        rough_p, metal_p = tex_dir / f"{base}_Roughness.png", tex_dir / f"{base}_Metalness.png"
        if not force and rough_p.exists() and metal_p.exists() and rough_p.stat().st_mtime >= orm.stat().st_mtime:
            continue
        px = gr.load_rgb(orm)
        tg.save_png(px[:, :, 1], rough_p, non_color=True)
        tg.save_png(px[:, :, 2], metal_p, non_color=True)


def build_kit(scene):
    skip = "--skip-textures" in ARGS
    todo = [n for n in bs_textures.TEXTURES
            if not skip or not all((TEX_DIR / f"T_{n}_{s}.png").exists() for s in ("Color", "Normal", "ORM"))]
    if todo:
        core.log(f"textures: {len(todo)} sets")
        bs_textures.generate_all(TEX_DIR, only=set(todo), log=core.log)
    if not skip or not (TEX_DIR / "T_Signs_Color.png").exists():
        bs_signs.render_atlas(TEX_DIR, log=core.log)
    split_orm(TEX_DIR, force=bool(todo) or not skip)
    mats, colmat = gm.build_materials(MATERIALS, TEX_DIR)
    kit_root = core.new_collection("KIT", scene.collection)
    core.log(f"kit: {len(bs_kit.MODULES)} modules")
    info = core.build_modules(bs_kit.MODULES, MATERIALS, mats, kit_root, colmat)
    return info, kit_root


def export_kit(info):
    mod_dir = EXPORT_DIR / "modules"
    for old in list(mod_dir.glob("*.glb")) + list(EXPORT_DIR.glob("Blacksite_Kit_*.glb")):
        old.unlink()
    for name, m in info.items():
        if bs_kit.MODULES[name]["export"]:
            core.export_glb(mod_dir / f"{name}.glb", m["objects"])
    by_cat = {}
    for name, m in info.items():
        if bs_kit.MODULES[name]["export"]:
            by_cat.setdefault(m["category"], []).append(name)
    for cat, names in by_cat.items():
        objs = []
        for n in names:
            e = bpy.data.objects.get(n) or bpy.data.objects.new(n, None)
            if e.name not in info[n]["collection"].objects:
                info[n]["collection"].objects.link(e)
            for o in info[n]["objects"]:
                o.parent = e
            objs += [e] + info[n]["objects"]
        core.export_glb(EXPORT_DIR / f"Blacksite_Kit_{cat}.glb", objs)
        core.log(f"  Blacksite_Kit_{cat}.glb: {len(names)} modules, "
                 f"{(EXPORT_DIR / f'Blacksite_Kit_{cat}.glb').stat().st_size / 1e6:.1f} MB")


def assemble_map(scene, info):
    placements = bs_layout.build_layout()
    map_root = core.new_collection("MAP", scene.collection)
    zones = {}
    anchors = []
    missing = sorted({p[0] for p in placements if p[0] not in info})
    if missing:
        raise RuntimeError(f"layout uses unknown modules: {missing}")
    for i, (mod, pos, rot, zone) in enumerate(placements):
        coll = zones.get(zone)
        if coll is None:
            coll = zones[zone] = core.new_collection(f"MAP_{zone}", map_root)
        core.place_instance(coll, f"{zone}_{mod}_{i:04d}", info[mod]["collection"], pos, rot)
        rm = Matrix.Rotation(math.radians(rot), 4, "Z")
        for tag, p, data in info[mod]["anchors"]:
            if tag != "light":
                continue
            wp = Vector(pos) + (rm @ p)
            anchors.append(dict(pos=tuple(wp), rot=rot, module=mod, zone=zone, **data))
    core.log(f"map: {len(placements)} placements in {len(zones)} zones, {len(anchors)} lights")
    return placements, anchors


def write_layout_data(info, placements, anchors):
    EXPORT_DIR.mkdir(parents=True, exist_ok=True)
    modules = {}
    for name, m in info.items():
        if not bs_kit.MODULES[name]["export"]:
            continue
        lo, hi = bbox_to_roblox(m["bbox_all"])
        modules[name] = dict(category=m["category"], desc=m["desc"], origin=bs_kit.MODULES[name]["origin"],
                             glb=f"modules/{name}.glb", boundsMin=lo, boundsMax=hi,
                             tris={k: v for k, v in m["stats"]["tris"].items()},
                             materials=m["stats"]["materials"])
    mats = {}
    for name, spec in MATERIALS.items():
        mats[name] = dict(roblox=spec.get("roblox", "SmoothPlastic"), rgb=list(spec.get("rgb", (200, 200, 200))),
                          textured=bool(spec.get("tex")), tile=spec.get("tile"), alpha=spec.get("alpha"),
                          alphaTex=bool(spec.get("alpha_tex")), emissive=bool(spec.get("emission")))
    lights = []
    for a in anchors:
        lights.append(dict(pos=to_roblox(a["pos"]), rotY=round(a.get("rot", 0.0), 3), kind=a.get("kind", "point"),
                           color=list(a.get("color")),
                           brightness=a.get("brightness", 1.0), range=a.get("range", 16), angle=a.get("angle", 90),
                           face=a.get("face", "down"), zone=a["zone"], module=a["module"]))
    data = dict(
        map="Blacksite", unit="stud",
        convention="Roblox axes. Module bounds are relative to the module origin (bottom-centre unless 'origin' "
                   "says eave/top/center). Placement = CFrame.new(pos) * CFrame.Angles(0, rad(rotY), 0) applied "
                   "to the module origin.",
        materials=mats, modules=modules,
        placements=[[m, to_roblox(p), round(r, 3), z] for m, p, r, z in placements],
        lights=lights)
    (EXPORT_DIR / "blacksite_layout.json").write_text(json.dumps(data, indent=1), encoding="utf-8")
    (EXPORT_DIR / "BlacksiteLayout.luau").write_text(to_luau(data), encoding="utf-8")
    core.log(f"layout data: {len(modules)} modules, {len(placements)} placements, {len(lights)} lights")


def _lua(v, ind=""):
    if isinstance(v, dict):
        inner = ind + "\t"
        items = []
        for k, x in v.items():
            key = k if k.isidentifier() else f'["{k}"]'
            items.append(f"{inner}{key} = {_lua(x, inner)},")
        return "{\n" + "\n".join(items) + f"\n{ind}}}"
    if isinstance(v, (list, tuple)):
        flat = all(not isinstance(x, (dict, list, tuple)) or
                   (isinstance(x, (list, tuple)) and all(not isinstance(y, (dict, list, tuple)) for y in x))
                   for x in v)
        if flat:   # primitives or flat lists of primitives (placements, positions) stay on one line
            return "{" + ", ".join(_lua(x, ind) for x in v) + "}"
        inner = ind + "\t"
        return "{\n" + "\n".join(f"{inner}{_lua(x, inner)}," for x in v) + f"\n{ind}}}"
    if isinstance(v, bool):
        return "true" if v else "false"
    if v is None:
        return "nil"
    if isinstance(v, str):
        return '"' + v.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(v, float):
        return repr(round(v, 4))
    return str(v)


def to_luau(data):
    head = ("--!nocheck\n-- GENERATED by gem_1.0/blacksite/scripts/build_blacksite.py - do not edit by hand.\n"
            "-- Blacksite map layout for GemMapBuilder (gem_1.0/common/roblox/GemMapBuilder.luau).\n")
    return head + "return " + _lua(data) + "\n"


# ----------------------------------------------------------------------------------------------------------------------
def kit_scene(info):
    """Second scene laying out every module in category rows (collection instances) with name labels."""
    sc = bpy.data.scenes.get("Blacksite_Kit") or bpy.data.scenes.new("Blacksite_Kit")
    coll = core.new_collection("KIT_SHOWCASE", sc.collection)
    order = ["Warehouse", "Admin", "Site", "Containers", "Props", "Signs", "Reference"]
    y = 0.0
    rows = {}
    for name, m in info.items():
        rows.setdefault(m["category"], []).append(name)
    label_mat = bpy.data.materials.get("M_PaintWhite")
    row_w = 330.0
    max_x = 0.0
    for cat in order:
        names = rows.get(cat, [])
        if not names:
            continue
        x = 0.0
        depth = 0.0
        for n in names:
            (x0, y0, z0), (x1, y1, z1) = info[n]["bbox"]
            w, d = x1 - x0, y1 - y0
            if x > 0 and x + w > row_w:
                y -= depth + 9
                x, depth = 0.0, 0.0
            px = x - x0
            py = y - y1
            pz = -z0 if bs_kit.MODULES[n]["origin"] != "center" else 0.0
            core.place_instance(coll, f"SHOW_{n}", info[n]["collection"], (px, py, pz), 0.0)
            cu = bpy.data.curves.new(f"LBL_{n}", "FONT")
            cu.body = n
            cu.size = 1.3
            t = bpy.data.objects.new(f"LBL_{n}", cu)
            t.location = (x, y - d - 2.0, 0.05)
            if label_mat:
                cu.materials.append(label_mat)
            coll.objects.link(t)
            x += max(w, len(n) * 0.8) + 5
            max_x = max(max_x, x)
            depth = max(depth, d)
        y -= depth + 12
    # camera fitted to the layout: from the front (-Y), 42 deg elevation, orthographic
    elev = math.radians(42.0)
    cx, cy = max_x / 2, y / 2
    width = max_x + 10
    height = (-y + 10) * math.sin(elev) + 24 * math.cos(elev)
    aspect = 1.6
    d = 600.0
    shot = dict(kind="ortho", location=(cx, cy - d * math.cos(elev), d * math.sin(elev)), target=(cx, cy, 0.0),
                ortho=max(width, height * aspect) * 1.03, res=(1600, 1000))
    return sc, shot


def run_renders():
    """One Blender process per QC shot (render_blacksite.py on the saved .blend), then the comparisons."""
    RENDER_DIR.mkdir(parents=True, exist_ok=True)
    only = arg_value("--shots")
    shots = [s for s in bs_render.all_shots() if not only or s in only.split(",")]
    samples = arg_value("--samples", "64")
    failed = []
    for shot in shots:
        t = time.time()
        cmd = [bpy.app.binary_path, "--background", str(BLEND_PATH), "--python-exit-code", "1",
               "--python", str(HERE / "render_blacksite.py"), "--", "--shot", shot, "--samples", samples]
        res = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
        line = next((ln for ln in res.stdout.splitlines() if ln.startswith("[render]")), "")
        core.log(f"  render {shot}: {time.time() - t:.0f}s {line}")
        if res.returncode != 0:
            failed.append(shot)
            core.log("\n".join(ln for ln in (res.stdout + res.stderr).splitlines()
                               if "Error" in ln or "error" in ln)[-2000:])
    for shot in shots:
        if shot in failed or not (RENDER_DIR / f"{shot}.png").exists():
            continue
        ref, crop = bs_render.REFS[shot]
        gr.compare(REF_DIR / ref, RENDER_DIR / f"{shot}.png", RENDER_DIR / f"compare_{shot}.png", height=600,
                   crop=crop)
    allc = [RENDER_DIR / f"compare_{n}.png" for n in bs_render.REFS if (RENDER_DIR / f"compare_{n}.png").exists()]
    if allc:
        gr.contact_sheet(allc, RENDER_DIR / "compare_all.png", cols=2, tile_w=1300)
    if failed:
        raise RuntimeError(f"QC renders failed: {failed}")


def save_blend(map_scene):
    BLEND_PATH.parent.mkdir(parents=True, exist_ok=True)
    if bpy.context.window:
        bpy.context.window.scene = map_scene
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), check_existing=False, compress=True)
    try:
        bpy.ops.file.make_paths_relative()
        bpy.ops.wm.save_mainfile(check_existing=False, compress=True)
    except RuntimeError as ex:
        core.log(f"make_paths_relative skipped ({ex})")
    backup = BLEND_PATH.with_suffix(".blend1")
    if backup.exists():
        backup.unlink()
    core.log(f"saved {BLEND_PATH}")


QC_SKIP = {"Puddle", "GroundPatch", "DirtPatch", "GroundSlab", "GroundGravel", "RoadStraight", "RoadJunction",
           "RoadCurve", "Curb", "StripLight", "HighBayLight", "DuctRun", "PipeRun", "WallLamp", "WallVentFan"}


def _obb(spec_bbox, pos, rot, shrink):
    (x0, y0, _), (x1, y1, _) = spec_bbox
    c, s = math.cos(math.radians(rot)), math.sin(math.radians(rot))
    pts = []
    for x, y in ((x0 + shrink, y0 + shrink), (x1 - shrink, y0 + shrink), (x1 - shrink, y1 - shrink),
                 (x0 + shrink, y1 - shrink)):
        pts.append((pos[0] + x * c - y * s, pos[1] + x * s + y * c))
    return pts


def _obb_overlap(a, b):
    for poly in (a, b):
        for i in range(4):
            ex, ey = poly[(i + 1) % 4][0] - poly[i][0], poly[(i + 1) % 4][1] - poly[i][1]
            nx, ny = -ey, ex
            pa = [p[0] * nx + p[1] * ny for p in a]
            pb = [p[0] * nx + p[1] * ny for p in b]
            if max(pa) <= min(pb) or max(pb) <= min(pa):
                return False
    return True


def layout_qc(placements, info):
    """Flags loose props and containers that interpenetrate each other or a building wall at the same level.
    Buildings are the module-built footprints; props inside a building must stand on its floor (z > 0)."""
    buildings = {"W1": (-146, -98, -100, -20), "W2": (-138, -90, -4, 76), "W3": (-70, 10, 86, 134),
                 "W4": (60, 140, -136, -88), "Admin": (14, 62, -14, 10), "Workshop": (100, 148, 96, 120)}
    obstacles = {"WH_Dock", "WH_DockSteps", "AD_EntryStairs", "SteelStair", "SteelLanding", "LightPole", "FenceGate",
                 "FencePanel", "FencePanelDamaged", "FencePost", "GuardBooth", "BoomGate", "SignPost"}
    items = []
    for i, (m, pos, rot, zone) in enumerate(placements):
        cat = info[m]["category"]
        if m in QC_SKIP or m.startswith("Sign_"):
            continue
        if cat not in ("Props", "Containers") and m not in obstacles:
            continue
        items.append((i, m, pos, rot, _obb(info[m]["bbox_all"], pos, rot, 0.25)))
    issues = []
    for i, m, pos, rot, box in items:
        if pos[2] > 0.2 or m in obstacles:
            continue
        for bname, (bx0, bx1, by0, by1) in buildings.items():
            rect = [(bx0 + 1, by0 + 1), (bx1 - 1, by0 + 1), (bx1 - 1, by1 - 1), (bx0 + 1, by1 - 1)]
            if _obb_overlap(box, rect):
                issues.append(f"{m} #{i} at ({pos[0]:.1f}, {pos[1]:.1f}) stands inside {bname} at ground level")
    for a in range(len(items)):
        ia, ma, pa, _, ba = items[a]
        for b in range(a + 1, len(items)):
            ib, mb, pb, _, bb = items[b]
            if ma in obstacles and mb in obstacles:
                continue
            if abs(pa[2] - pb[2]) > 0.5 and not (ma in obstacles or mb in obstacles):
                continue
            # a prop standing on top of an obstacle (cargo on a dock, crate on a landing) is fine
            if ma in obstacles and pb[2] >= pa[2] + info[ma]["bbox_all"][1][2] - 0.1:
                continue
            if mb in obstacles and pa[2] >= pb[2] + info[mb]["bbox_all"][1][2] - 0.1:
                continue
            if abs(pa[0] - pb[0]) > 50 or abs(pa[1] - pb[1]) > 50:
                continue
            if _obb_overlap(ba, bb):
                issues.append(f"{ma} #{ia} overlaps {mb} #{ib} near ({pa[0]:.1f}, {pa[1]:.1f}, z {pa[2]:.1f})")
    for line in issues:
        core.log("  layout QC: " + line)
    core.log(f"layout QC: {len(items)} loose props checked, {len(issues)} issue(s)")
    return issues


def write_docs(info, placements):
    """docs/KIT.md (module table) and docs/MATERIALS.md (material table), regenerated by every build."""
    doc_dir = MAP_DIR / "docs"
    doc_dir.mkdir(parents=True, exist_ok=True)
    uses = {}
    for m, _, _, _ in placements:
        uses[m] = uses.get(m, 0) + 1
    lines = ["# Blacksite kit modules", "",
             "Generated by `scripts/build_blacksite.py`. Sizes are W x D x H studs (Blender X x Y x Z). Triangles "
             "exclude the collision mesh. Uses = placements in the assembled map.", ""]
    order = ["Warehouse", "Admin", "Site", "Containers", "Props", "Signs", "Reference"]
    for cat in order:
        names = [n for n, m in info.items() if m["category"] == cat]
        if not names:
            continue
        lines += [f"## {cat}", "", "| Module | Size | Tris | Coll. tris | Materials | Uses | Notes |",
                  "|---|---|---:|---:|---|---:|---|"]
        for n in names:
            m = info[n]
            (x0, y0, z0), (x1, y1, z1) = m["bbox"]
            tris = sum(v for r, v in m["stats"]["tris"].items() if r != "Collision")
            col = m["stats"]["tris"].get("Collision", 0)
            note = m["desc"]
            if not bs_kit.MODULES[n]["export"]:
                note += " (not exported)"
            lines.append(f"| `{n}` | {x1 - x0:.1f} x {y1 - y0:.1f} x {z1 - z0:.1f} | {tris} | {col} | "
                         f"{', '.join(m['stats']['materials'])} | {uses.get(n, 0)} | {note} |")
        lines.append("")
    (doc_dir / "KIT.md").write_text("\n".join(lines), encoding="utf-8")
    mlines = ["# Blacksite materials", "",
              "Generated by `scripts/build_blacksite.py` from `bs_materials.py`. Textured materials ship three "
              "maps in `textures/`: `T_<Name>_Color.png` (sRGB), `T_<Name>_Normal.png` (OpenGL / glTF tangent "
              "space) and `T_<Name>_ORM.png` (G = roughness, B = metalness). `Tile` is how many studs one texture "
              "repeat covers (box-projected UVs, so texel density is uniform across modules). Roblox gets the maps as "
              "a SurfaceAppearance through the 3D importer; `Roblox material` is what GemMapBuilder sets on the "
              "MeshPart underneath (footsteps, low-end fallback).", "",
              "| Material | Textures | Tile (studs) | Base colour (sRGB) | Roblox material | Notes |",
              "|---|---|---:|---|---|---|"]
    for name, spec in MATERIALS.items():
        tex = f"T_{spec['tex']}_*" if spec.get("tex") else "none (constant)"
        notes = []
        if spec.get("alpha_tex"):
            notes.append("alpha cut-out (SurfaceAppearance AlphaMode = Transparency)")
        if spec.get("emission"):
            notes.append(f"emissive x{spec['emission']} (Neon in Roblox)")
        if "alpha" in spec:
            notes.append(f"transparent (alpha {spec['alpha']})")
        if spec.get("uv") == "explicit":
            notes.append("atlas UVs (sign cells)")
        if name.startswith("Figure"):
            notes.append("render-only scale figure")
        rgb = spec.get("rgb", (200, 200, 200))
        mlines.append(f"| `M_{name}` | {tex} | {spec.get('tile', '-')} | {rgb[0]}, {rgb[1]}, {rgb[2]} | "
                      f"{spec.get('roblox', 'SmoothPlastic')} | {'; '.join(notes)} |")
    (doc_dir / "MATERIALS.md").write_text("\n".join(mlines) + "\n", encoding="utf-8")


def main():
    core.LOG_PREFIX[0] = "blacksite"
    t0 = time.time()
    scene = core.reset_scene()
    scene.name = "Blacksite_Map"
    info, kit_root = build_kit(scene)
    if "--skip-export" not in ARGS:
        core.log("export")
        export_kit(info)
    placements, anchors = assemble_map(scene, info)
    layout_qc(placements, info)
    write_layout_data(info, placements, anchors)
    write_docs(info, placements)
    kit_sc, kit_shot = kit_scene(info)
    lc = bpy.context.view_layer.layer_collection.children.get("KIT")
    if lc:
        lc.exclude = True
    bs_render.build_rig(scene, kit_sc, anchors, info, kit_shot)
    save_blend(scene)
    total = sum(sum(v for r, v in m["stats"]["tris"].items() if r != "Collision") for m in info.values())
    core.log(f"built in {time.time() - t0:.0f}s - {len(info)} modules, {total} kit triangles")
    if "--skip-render" not in ARGS:
        run_renders()
    core.log(f"done in {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
