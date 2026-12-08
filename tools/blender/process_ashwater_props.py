"""BLACKLINE / Ashwater Caldera - normalise the Tripo props for Roblox (Blender 5.2, headless).

Reads the raw Tripo GLBs in assets/kit/ashwater/tripo_raw/ (see docs/blackline/maps/ashwater/TRIPO_LEDGER.md),
and for each prop in PROPS:
  * joins its meshes into one object named after the prop, applies transforms,
  * turns it so its long horizontal axis follows Blender Y when `long_axis_y` is set (the boat lies along the dock),
  * scales it uniformly so the measured dimension (`fit`: "height" = Z, "length" = longest horizontal side)
    equals `size` studs,
  * moves the origin to the bottom centre (min Z = 0, centred on X and Y),
  * decimates above `tri_budget` triangles, downsizes textures to 1024 px,
  * exports assets/kit/ashwater/props/<id>.glb (+Y up, JPEG textures) and records it in props_manifest.json.
It also writes props/AW_Props_All.glb (every prop at the origin, one object per prop, for a single Studio import)
and saves assets/blender/ashwater_props.blend with every prop laid out in a row.

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 --python tools/blender/process_ashwater_props.py

Same contract as the kit: 1 unit = 1 stud, Z up, front toward -Y, origin bottom-centre. Missing raw files are
skipped with a warning, so the script can run while generation is still in progress.
"""

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

REPO_ROOT = Path(__file__).resolve().parents[2]
RAW_DIR = REPO_ROOT / "assets" / "kit" / "ashwater" / "tripo_raw"
OUT_DIR = REPO_ROOT / "assets" / "kit" / "ashwater" / "props"
MANIFEST = OUT_DIR / "props_manifest.json"
BLEND_PATH = REPO_ROOT / "assets" / "blender" / "ashwater_props.blend"

PROPS = {
    #  id                     fit        size   long_axis_y  tri_budget
    "aw_boat_hull":      dict(fit="length", size=44.0, long_axis_y=True,  tri_budget=8000),
    "aw_winch":          dict(fit="length", size=8.0,  long_axis_y=False, tri_budget=6000),
    "aw_relay_tower":    dict(fit="height", size=48.0, long_axis_y=False, tri_budget=8000),
    "aw_reception_desk": dict(fit="length", size=12.0, long_axis_y=False, tri_budget=6000),
    "aw_lobby_sofa":     dict(fit="length", size=8.0,  long_axis_y=False, tri_budget=5000),
    "aw_market_stall":   dict(fit="length", size=10.0, long_axis_y=False, tri_budget=6000),
    "aw_rock_a":         dict(fit="length", size=18.0, long_axis_y=False, tri_budget=5000),
    "aw_rock_b":         dict(fit="length", size=16.0, long_axis_y=False, tri_budget=5000),
    "aw_tetrapod":       dict(fit="length", size=7.0,  long_axis_y=False, tri_budget=4000),
    "aw_buoy":           dict(fit="height", size=6.0,  long_axis_y=False, tri_budget=4000),
}
TEXTURE_MAX = 1024


def log(msg):
    print(f"[ashwater-props] {msg}", flush=True)


def clear_scene():
    for coll in (bpy.data.objects, bpy.data.meshes, bpy.data.materials, bpy.data.images, bpy.data.collections):
        for block in list(coll):
            coll.remove(block)


def bounds(obj):
    pts = [obj.matrix_world @ v.co for v in obj.data.vertices]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def tri_count(obj):
    obj.data.calc_loop_triangles()
    return len(obj.data.loop_triangles)


def process(pid, spec, collection):
    raw = RAW_DIR / f"{pid}.glb"
    if not raw.exists():
        log(f"{pid}: {raw.name} not downloaded yet, skipped")
        return None
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(raw))
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    if not meshes:
        raise RuntimeError(f"{pid}: no mesh in {raw.name}")
    # Bake the importer's hierarchy into the meshes, then drop empties.
    for o in meshes:
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
    for o in new:
        if o.type != "MESH":
            bpy.data.objects.remove(o)
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    obj.name = pid
    obj.data.name = pid

    lo, hi = bounds(obj)
    dims = hi - lo
    if spec["long_axis_y"] and dims.x > dims.y:
        obj.data.transform(Matrix.Rotation(math.radians(90.0), 4, "Z"))
        lo, hi = bounds(obj)
        dims = hi - lo
    measured = dims.z if spec["fit"] == "height" else max(dims.x, dims.y)
    k = spec["size"] / measured
    center = (lo + hi) / 2
    obj.data.transform(Matrix.Translation(Vector((-center.x, -center.y, -lo.z))))
    obj.data.transform(Matrix.Scale(k, 4))
    obj.data.update()

    tris = tri_count(obj)
    if tris > spec["tri_budget"]:
        mod = obj.modifiers.new("Decimate", "DECIMATE")
        mod.ratio = spec["tri_budget"] / tris
        bpy.ops.object.modifier_apply(modifier=mod.name)
        tris = tri_count(obj)
    for mat in obj.data.materials:
        if mat and mat.node_tree:
            for node in mat.node_tree.nodes:
                img = getattr(node, "image", None)
                if img is not None and max(img.size) > TEXTURE_MAX:
                    w, h = img.size
                    s = TEXTURE_MAX / max(w, h)
                    img.scale(max(1, int(w * s)), max(1, int(h * s)))
    for c in list(obj.users_collection):
        c.objects.unlink(obj)
    collection.objects.link(obj)

    lo, hi = bounds(obj)
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out = OUT_DIR / f"{pid}.glb"
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=str(out), export_format="GLB", use_selection=True, export_yup=True,
                              export_apply=True, export_image_format="JPEG", export_cameras=False,
                              export_lights=False)
    size = hi - lo
    log(f"{pid}: {size.x:.2f} x {size.z:.2f} x {size.y:.2f} studs (W x H x D), {tris} tris, "
        f"{out.stat().st_size / 1024:.0f} KB")
    return {"file": f"props/{out.name}", "size_whd": [round(size.x, 3), round(size.z, 3), round(size.y, 3)],
            "triangles": tris, "source": f"tripo_raw/{raw.name}"}


def main():
    if not bpy.app.background:
        raise RuntimeError("run headless (blender --background)")
    clear_scene()
    scene = bpy.context.scene
    scene.unit_settings.system, scene.unit_settings.scale_length = "METRIC", 1.0
    collection = bpy.data.collections.new("PROPS")
    scene.collection.children.link(collection)
    manifest = {}
    x = 0.0
    done = []
    for pid, spec in PROPS.items():
        entry = process(pid, spec, collection)
        if entry:
            manifest[pid] = entry
            done.append(bpy.data.objects[pid])
    if done:
        bpy.ops.object.select_all(action="DESELECT")
        for o in done:
            o.select_set(True)
        bpy.context.view_layer.objects.active = done[0]
        bpy.ops.export_scene.gltf(filepath=str(OUT_DIR / "AW_Props_All.glb"), export_format="GLB", use_selection=True,
                                  export_yup=True, export_apply=True, export_image_format="JPEG",
                                  export_cameras=False, export_lights=False)
    for pid, entry in manifest.items():
        obj = bpy.data.objects[pid]
        w = entry["size_whd"][0]
        obj.location.x = x + w / 2  # layout only; the GLB was exported at the origin
        x += w + 4
    MANIFEST.write_text(json.dumps({"unit": "stud", "up": "+Z (Blender)", "front": "-Y", "origin": "bottom-center",
                                    "props": manifest}, indent=2) + "\n", encoding="utf-8", newline="\n")
    BLEND_PATH.parent.mkdir(parents=True, exist_ok=True)
    if BLEND_PATH.exists():
        BLEND_PATH.unlink()
    bpy.ops.wm.save_as_mainfile(filepath=str(BLEND_PATH), check_existing=False)
    log(f"{len(manifest)}/{len(PROPS)} props exported to {OUT_DIR}; blend {BLEND_PATH}")


if __name__ == "__main__":
    main()
