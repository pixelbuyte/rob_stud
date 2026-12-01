"""PROJECT TITAN - asymmetric axis probe (Studio test S01b).

Answers: which way do Blender axes land in Roblox through the GemMap importer? The probe is asymmetric on every
axis, built in metres with Blender axes (+X east, +Y north/back, -Y front, +Z up), scaled to studs (x3.57) and
exported as ONE GLB whose glTF scene is named after the module (S01 showed the scene name becomes the root name).

Parts (each its own object + material, so each imports as a named MeshPart):
  PROBE_BASE           grey  plate 4 x 2 x 0.2 m centred on the origin            (x -2..2, y -1..1, z 0..0.2)
  PROBE_POST_PLUS_X    red   post 0.4 x 0.4 x 3.0 m at the +X (east) end          (x 1.6..2.0, centre y 0)
  PROBE_ARROW_MINUS_Y  blue  wedge pointing to -Y (front), tip at y = -1.4 m      (z 0.2..0.6)
  PROBE_NUB_PLUS_Y     green box sticking out of the +Y (back) edge, on the -X side (x -1.5..-0.9, y 1.0..1.4)

Predicted Roblox positions (studs) of the part centres:
                         contract (-x, z, y)        naive (x, z, -y)
  red post  (+X)         X = -6.43                  X = +6.43
  blue tip  (-Y)         Z = -5.00 (Roblox front)   Z = +5.00
  green nub (+Y, -X)     X = +4.28, Z = +4.28       X = -4.28, Z = -4.28

Run (Blender 5.2 LTS):
  "C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" --background --factory-startup ^
      --python-exit-code 1 --python poc_axis_probe_export.py -- --out <dir>
"""
import argparse
import json
import os
import struct
import sys

import bmesh
import bpy

STUDS_PER_M = 3.57
MODULE_ID = "TITAN_AxisProbe"
COLOURS = {"PROBE_BASE": (0.5, 0.5, 0.5), "PROBE_POST_PLUS_X": (0.85, 0.1, 0.1),
           "PROBE_ARROW_MINUS_Y": (0.1, 0.3, 0.9), "PROBE_NUB_PLUS_Y": (0.1, 0.75, 0.2)}


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    default_out = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "19_EXPORTS", "poc"))
    p = argparse.ArgumentParser()
    p.add_argument("--out", default=default_out)
    return p.parse_args(argv)


def box(bm, x0, x1, y0, y1, z0, z1):
    v = [bm.verts.new(c) for c in [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
                                   (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]]
    for f in [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]:
        bm.faces.new([v[i] for i in f])


def wedge(bm):
    base = [(-0.5, -0.2), (0.5, -0.2), (0.0, -1.4)]
    lo = [bm.verts.new((x, y, 0.2)) for x, y in base]
    hi = [bm.verts.new((x, y, 0.6)) for x, y in base]
    bm.faces.new([lo[0], lo[2], lo[1]])
    bm.faces.new([hi[0], hi[1], hi[2]])
    for i in range(3):
        j = (i + 1) % 3
        bm.faces.new([lo[i], lo[j], hi[j], hi[i]])


def make_obj(name, build):
    bm = bmesh.new()
    build(bm)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bmesh.ops.scale(bm, vec=(STUDS_PER_M,) * 3, verts=bm.verts[:])
    me = bpy.data.meshes.new("ME_" + name)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(obj)
    mat = bpy.data.materials.new("M_" + name)
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = (*COLOURS[name], 1.0)
    mat.diffuse_color = (*COLOURS[name], 1.0)
    obj.data.materials.append(mat)
    return obj


def check(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bad = sum(1 for e in bm.edges if len(e.link_faces) != 2)
    tris = sum(len(f.verts) - 2 for f in bm.faces)
    bm.free()
    if bad:
        raise RuntimeError(f"{obj.name}: {bad} non-manifold edges")
    xs = [v.co.x for v in obj.data.vertices]
    ys = [v.co.y for v in obj.data.vertices]
    zs = [v.co.z for v in obj.data.vertices]
    return {"tris": tris, "centre_blender_studs": [round((min(xs) + max(xs)) / 2, 3), round((min(ys) + max(ys)) / 2, 3),
                                                   round((min(zs) + max(zs)) / 2, 3)]}


def main():
    args = parse_args()
    os.makedirs(args.out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.name = MODULE_ID          # glTF scene name -> Roblox root name (S01 finding)
    objs = [make_obj("PROBE_BASE", lambda bm: box(bm, -2.0, 2.0, -1.0, 1.0, 0.0, 0.2)),
            make_obj("PROBE_POST_PLUS_X", lambda bm: box(bm, 1.6, 2.0, -0.2, 0.2, 0.2, 3.2)),
            make_obj("PROBE_ARROW_MINUS_Y", wedge),
            make_obj("PROBE_NUB_PLUS_Y", lambda bm: box(bm, -1.5, -0.9, 1.0, 1.4, 0.0, 0.4))]
    report = {o.name: check(o) for o in objs}
    print("PROBE: parts", json.dumps(report))
    vl = bpy.context.view_layer
    vl.update()
    names = {o.name for o in objs}
    print("PROBE: view layer objects", [o.name for o in vl.objects])
    for o in vl.objects:
        o.select_set(o.name in names)
    vl.objects.active = vl.objects[objs[0].name]
    sel = [o.name for o in bpy.context.view_layer.objects if o.select_get()]
    print("PROBE: selected", sel)
    if len(sel) != len(objs):
        raise RuntimeError("selection failed")
    props = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    want = dict(filepath=os.path.join(args.out, MODULE_ID + ".glb"), export_format="GLB", use_selection=True,
                export_apply=True, export_yup=True, export_materials="EXPORT", export_extras=False,
                export_cameras=False, export_lights=False, export_animations=False,
                export_draco_mesh_compression_enable=False)
    res = bpy.ops.export_scene.gltf(**{k: v for k, v in want.items() if k in props})
    glb = want["filepath"]
    if "FINISHED" not in res or not os.path.isfile(glb):
        raise RuntimeError("export failed")
    data = open(glb, "rb").read()
    n = struct.unpack_from("<I", data, 12)[0]
    gj = json.loads(data[20:20 + n])
    scenes = [s.get("name") for s in gj.get("scenes", [])]
    if scenes != [MODULE_ID]:
        raise RuntimeError(f"scene name not set: {scenes}")
    print("PROBE: glb", json.dumps({"path": glb, "bytes": len(data), "scenes": scenes,
                                     "nodes": [nd.get("name") for nd in gj["nodes"]],
                                     "materials": [m.get("name") for m in gj.get("materials", [])]}))


if __name__ == "__main__":
    main()
