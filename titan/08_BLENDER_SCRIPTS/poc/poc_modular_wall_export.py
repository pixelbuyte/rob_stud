"""PROJECT TITAN - proof of concept: one modular wall module, bmesh -> validated GLB.

Builds a 4.0 m x 0.2 m x 3.2 m wall (X wide, Y thick, Z tall) with a 1.0 m x 2.2 m door
opening, all quads (no n-gons), watertight, origin at bottom-centre, one Principled BSDF
material, box-projected UVs inside 0..1, then scales the mesh data to Roblox studs
(x3.57, matching titan_lib/titan_world.py STUDS_PER_M) and exports one .glb.

Run (Blender 5.2 LTS, background):
  "C:/Program Files/Blender Foundation/Blender 5.2/blender.exe" --background --factory-startup ^
      --python-exit-code 1 --python poc_modular_wall_export.py -- --out <dir>

Everything after "--" is ignored by Blender and read here from sys.argv.
The script raises (exit code 1 via --python-exit-code) if validation fails.
"""

import argparse
import json
import os
import struct
import sys

import bmesh
import bpy
from mathutils import Vector

STUDS_PER_M = 3.57  # project constant (1 stud = 0.28 m -> 3.5714; project rounds to 3.57)

WALL_W, WALL_T, WALL_H = 4.0, 0.2, 3.2  # metres
DOOR_W, DOOR_H = 1.0, 2.2               # metres
MODULE_NAME = "TITAN_Wall_4x3p2_Door"
MAT_NAME = "M_TITAN_PlasterWarm"


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    default_out = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                "..", "..", "19_EXPORTS", "poc"))
    p = argparse.ArgumentParser()
    p.add_argument("--out", default=default_out)
    return p.parse_args(argv)


def reset_scene():
    # Empty scene without relying on the startup file contents.
    bpy.ops.wm.read_factory_settings(use_empty=True)


def build_wall_bmesh():
    """Grid in XZ with the door cell removed; front (y=-t/2) and back (y=+t/2) skins + rim quads."""
    xs = [-WALL_W / 2, -DOOR_W / 2, DOOR_W / 2, WALL_W / 2]
    zs = [0.0, DOOR_H, WALL_H]
    yf, yb = -WALL_T / 2, WALL_T / 2
    bm = bmesh.new()
    F = [[bm.verts.new((x, yf, z)) for z in zs] for x in xs]
    B = [[bm.verts.new((x, yb, z)) for z in zs] for x in xs]
    cells = [(i, j) for i in range(3) for j in range(2) if not (i == 1 and j == 0)]  # (1,0) = door

    front_loops = []
    for i, j in cells:
        loop = [F[i][j], F[i + 1][j], F[i + 1][j + 1], F[i][j + 1]]  # CCW seen from -Y -> normal -Y
        bm.faces.new(loop)
        bm.faces.new([B[i][j + 1], B[i + 1][j + 1], B[i + 1][j], B[i][j]])  # reversed -> normal +Y
        front_loops.append(loop)

    # Boundary edges of the front skin = edges used by exactly one front quad.
    bm.verts.index_update()
    grid = {v.index: (ix, iz) for ix, col in enumerate(F) for iz, v in enumerate(col)}
    edge_use = {}
    for loop in front_loops:
        for a, b in zip(loop, loop[1:] + loop[:1]):
            edge_use.setdefault(frozenset((a.index, b.index)), []).append((a, b))
    for uses in edge_use.values():
        if len(uses) != 1:
            continue
        a, b = uses[0]
        (ai, aj), (bi, bj) = grid[a.index], grid[b.index]
        bm.faces.new([b, a, B[ai][aj], B[bi][bj]])  # outward rim quad
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    return bm


def box_uvs(bm):
    """Planar box projection by dominant normal axis, UVs kept inside 0..1 (Roblox spec)."""
    uv = bm.loops.layers.uv.get("UVMap") or bm.loops.layers.uv.new("UVMap")
    span = max(WALL_W, WALL_H)  # 4 m -> one 0..1 tile; 1024 px map = 256 px/m texel density
    for f in bm.faces:
        n = f.normal
        ax = max(range(3), key=lambda k: abs(n[k]))
        for loop in f.loops:
            x, y, z = loop.vert.co
            if ax == 1:      # front/back
                u, v = (x + WALL_W / 2) / span, z / span
            elif ax == 0:    # jambs / ends
                u, v = (y + WALL_T / 2) / span, z / span
            else:            # top / bottom / lintel underside
                u, v = (x + WALL_W / 2) / span, (y + WALL_T / 2) / span
            loop[uv].uv = (u, v)


def make_material():
    mat = bpy.data.materials.new(MAT_NAME)
    # Blender 5.x: Material.use_nodes is deprecated and always True; node_tree exists by default.
    if mat.node_tree is None and hasattr(mat, "use_nodes"):
        mat.use_nodes = True
    bsdf = next((n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED"), None)
    if bsdf is None:
        bsdf = mat.node_tree.nodes.new("ShaderNodeBsdfPrincipled")
        out = next(n for n in mat.node_tree.nodes if n.type == "OUTPUT_MATERIAL")
        mat.node_tree.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])
    bsdf.inputs["Base Color"].default_value = (0.78, 0.70, 0.58, 1.0)
    bsdf.inputs["Roughness"].default_value = 0.85
    bsdf.inputs["Metallic"].default_value = 0.0
    return mat


def validate(obj):
    """Scene/asset checks that matter for Roblox import. Returns a dict; raises on hard failures."""
    me = obj.data
    bm = bmesh.new()
    bm.from_mesh(me)
    non_manifold = sum(1 for e in bm.edges if len(e.link_faces) != 2)
    ngons = sum(1 for f in bm.faces if len(f.verts) > 4)
    zero_area = sum(1 for f in bm.faces if f.calc_area() < 1e-8)
    loose_verts = sum(1 for v in bm.verts if not v.link_faces)
    tris = sum(len(f.verts) - 2 for f in bm.faces)
    bm.free()
    xs = [v.co.x for v in me.vertices]
    ys = [v.co.y for v in me.vertices]
    zs = [v.co.z for v in me.vertices]
    mw = obj.matrix_world
    report = {
        "faces": len(me.polygons),
        "triangles_after_triangulation": tris,
        "non_manifold_edges": non_manifold,
        "ngons": ngons,
        "zero_area_faces": zero_area,
        "loose_verts": loose_verts,
        "material_slots": [s.material.name if s.material else None for s in obj.material_slots],
        "uv_layers": [l.name for l in me.uv_layers],
        "transforms_applied": (mw.to_scale() - Vector((1, 1, 1))).length < 1e-6
                              and mw.to_translation().length < 1e-6
                              and Vector(mw.to_euler()).length < 1e-6,
        "bounds_studs": {"x": [min(xs), max(xs)], "y": [min(ys), max(ys)], "z": [min(zs), max(zs)]},
        "origin_bottom_centre": abs(min(zs)) < 1e-6 and abs(min(xs) + max(xs)) < 1e-6
                                and abs(min(ys) + max(ys)) < 1e-6,
    }
    hard = [k for k in ("non_manifold_edges", "ngons", "zero_area_faces", "loose_verts") if report[k]]
    if hard or None in report["material_slots"] or not report["material_slots"] \
            or not report["transforms_applied"] or not report["origin_bottom_centre"] \
            or report["triangles_after_triangulation"] > 20000:
        raise RuntimeError("validation failed: " + json.dumps(report))
    return report


def gltf_kwargs(**wanted):
    """Pass only options the installed exporter knows (names changed between 5.2 and 5.3 docs)."""
    props = bpy.ops.export_scene.gltf.get_rna_type().properties.keys()
    missing = [k for k in wanted if k not in props]
    if missing:
        print("POC: exporter lacks options, skipped:", missing)
    return {k: v for k, v in wanted.items() if k in props}


def inspect_glb(path):
    """Read back the GLB JSON chunk: primitive/triangle counts and POSITION bounds (glTF Y-up)."""
    with open(path, "rb") as fh:
        data = fh.read()
    magic, version, length = struct.unpack_from("<4sII", data, 0)
    chunk_len, chunk_type = struct.unpack_from("<I4s", data, 12)
    gj = json.loads(data[20:20 + chunk_len].decode("utf-8"))
    tris, prims, pos_min, pos_max = 0, 0, None, None
    for mesh in gj.get("meshes", []):
        for prim in mesh["primitives"]:
            prims += 1
            idx = prim.get("indices")
            if idx is not None:
                tris += gj["accessors"][idx]["count"] // 3
            acc = gj["accessors"][prim["attributes"]["POSITION"]]
            pos_min, pos_max = acc.get("min"), acc.get("max")
    return {
        "magic": magic.decode(), "gltf_container_version": version, "bytes": length,
        "nodes": [n.get("name") for n in gj.get("nodes", [])],
        "meshes": len(gj.get("meshes", [])), "primitives": prims, "triangles": tris,
        "materials": [m.get("name") for m in gj.get("materials", [])],
        "position_min_yup": pos_min, "position_max_yup": pos_max,
        "extensionsUsed": gj.get("extensionsUsed", []),
        "generator": gj.get("asset", {}).get("generator"),
    }


def main():
    args = parse_args()
    os.makedirs(args.out, exist_ok=True)
    reset_scene()
    print("POC: Blender", bpy.app.version_string)
    # Record which version-sensitive exporter options this build actually has.
    props = set(bpy.ops.export_scene.gltf.get_rna_type().properties.keys())
    probe = ["export_image_add_webp", "export_image_add_compressed_images", "at_collection_center",
             "collection_center_mode", "export_pointclouds", "export_meshopt_compression_enable",
             "export_gn_mesh", "export_gpu_instances", "export_use_gltfpack"]
    print("POC: exporter options present", json.dumps({k: k in props for k in probe}))

    bm = build_wall_bmesh()
    box_uvs(bm)
    # Scale mesh DATA to studs so the object keeps identity transforms (no transform_apply needed).
    bmesh.ops.scale(bm, vec=(STUDS_PER_M,) * 3, verts=bm.verts[:])
    me = bpy.data.meshes.new(MODULE_NAME)
    bm.to_mesh(me)
    bm.free()
    obj = bpy.data.objects.new(MODULE_NAME, me)
    bpy.context.scene.collection.objects.link(obj)
    obj.data.materials.append(make_material())
    obj["titan_module"] = "wall_door"          # exported as glTF extras (export_extras=True)
    obj["titan_studs_per_m"] = STUDS_PER_M

    report = validate(obj)
    print("POC: validation", json.dumps(report))

    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    glb = os.path.join(args.out, MODULE_NAME + ".glb")
    kw = gltf_kwargs(
        filepath=glb, export_format="GLB", use_selection=True, export_apply=True,
        export_yup=True, export_texcoords=True, export_normals=True, export_tangents=False,
        export_materials="EXPORT", export_extras=True, export_cameras=False, export_lights=False,
        export_animations=False, export_draco_mesh_compression_enable=False,
        export_meshopt_compression_enable=False, export_image_format="AUTO",
    )
    result = bpy.ops.export_scene.gltf(**kw)
    print("POC: export result", result)
    if "FINISHED" not in result or not os.path.isfile(glb):
        raise RuntimeError("export failed")
    info = inspect_glb(glb)
    info["file_size_bytes"] = os.path.getsize(glb)
    info["path"] = glb
    print("POC: glb", json.dumps(info))


if __name__ == "__main__":
    main()
