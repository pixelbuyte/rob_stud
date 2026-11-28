"""FROSTLINE - Roblox export.

exports/kit/<Module>.glb       one per kit module: one mesh per material "<Module>_<Role>" + "<Module>_Collision" (boxes)
exports/groups/<Group>.glb     logical assembled groups (each building, yard props, trees, drifts) built from the
                               same split kit meshes (shared mesh data) + unique meshes for that group
exports/unique/<Group>.glb     unique (non-kit) meshes: Terrain chunks, Roads, Backdrop, roofs/plinths, interior shell
exports/manifest.json          units/axes, per-mesh triangle counts, roles, textures
exports/roblox/FrostlinePlacements.luau   every kit placement (Roblox coordinates) for FrostlinePlacer.server.luau
Axis: Blender (x, y, z) Z-up -> glTF/Roblox (x, z, -y); a Blender Z rotation of t deg = Roblox Y rotation of t deg.
"""
import json
import math
import os

import bmesh
import bpy
from mathutils import Matrix

import fl_assemble
import fl_shots

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "exports"))
TRI_WARN = 10000

_split_cache = {}   # module -> list of (role, mesh) incl. ("Collision", mesh)
_tmp = None


def tmp_coll():
    global _tmp
    if _tmp is None:
        _tmp = bpy.data.collections.new("EXPORT_TMP")
        bpy.context.scene.collection.children.link(_tmp)
    return _tmp


def tri_count(me):
    return sum(len(p.vertices) - 2 for p in me.polygons)


def split_mesh(src_me, base):
    """Split a multi-material mesh into single-material meshes named <base>_<Role>."""
    out = []
    for mi, m in enumerate(src_me.materials):
        bm = bmesh.new()
        bm.from_mesh(src_me)
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f.material_index != mi], context='FACES')
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
        if not bm.faces:
            bm.free()
            continue
        for f in bm.faces:
            f.material_index = 0
        role = m.name[2:] if m.name.startswith("M_") else m.name
        me = bpy.data.meshes.new(f"{base}_{role}")
        bm.to_mesh(me)
        bm.free()
        me.materials.append(m)
        out.append((role, me))
    return out


def box_mesh(name, boxes):
    bm = bmesh.new()
    for (x0, y0, z0, x1, y1, z1) in boxes:
        r = bmesh.ops.create_cube(bm, size=1.0)
        for v in r["verts"]:
            v.co.x = x0 + (v.co.x + 0.5) * (x1 - x0)
            v.co.y = y0 + (v.co.y + 0.5) * (y1 - y0)
            v.co.z = z0 + (v.co.z + 0.5) * (z1 - z0)
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    return me


def kit_parts(name, ob, colliders):
    if name in _split_cache:
        return _split_cache[name]
    parts = split_mesh(ob.data, name)
    if colliders is None:
        bb = ob.bound_box
        colliders = [(min(v[0] for v in bb), min(v[1] for v in bb), min(v[2] for v in bb),
                      max(v[0] for v in bb), max(v[1] for v in bb), max(v[2] for v in bb))]
    parts.append(("Collision", box_mesh(f"{name}_Collision", colliders)))
    _split_cache[name] = parts
    return parts


def export_selected(objs, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_yup=True,
                              export_apply=True, export_materials='EXPORT', export_cameras=False,
                              export_lights=False, export_extras=True)


def clear_tmp():
    c = tmp_coll()
    for o in list(c.objects):
        bpy.data.objects.remove(o, do_unlink=True)


def export_all(scene, kit_objs, meta):
    fl_shots.strip_fog()
    manifest = {"units": "1 unit = 1 stud", "up": "+Y in GLB (Blender +Z)", "front": "-Z in GLB (Blender -Y)",
                "origin": "bottom-centre of each kit module", "kit": {}, "unique": {}, "groups": {},
                "textures": sorted(os.listdir(os.path.normpath(os.path.join(HERE, "..", "textures"))))}
    tc = tmp_coll()
    # ---- kit modules
    for name, ob in kit_objs.items():
        clear_tmp()
        parts = kit_parts(name, ob, meta[name]["colliders"])
        objs = []
        info = {"category": meta[name]["category"], "meshes": {}}
        for role, me in parts:
            o = bpy.data.objects.new(me.name, me)
            tc.objects.link(o)
            objs.append(o)
            t = tri_count(me)
            info["meshes"][me.name] = t
            if t > TRI_WARN:
                print("WARN tris", me.name, t)
        bb = ob.bound_box
        info["size_xyz"] = [round(max(v[i] for v in bb) - min(v[i] for v in bb), 2) for i in range(3)]
        export_selected(objs, os.path.join(OUT, "kit", f"{name}.glb"))
        manifest["kit"][name] = info
    clear_tmp()
    # ---- unique meshes per group
    for grp, obs in fl_assemble.UNIQUE.items():
        objs = []
        for ob in obs:
            parts = split_mesh(ob.data, ob.name)
            for role, me in parts:
                o = bpy.data.objects.new(me.name, me)
                o.matrix_world = ob.matrix_world
                tc.objects.link(o)
                objs.append(o)
                manifest["unique"][me.name] = tri_count(me)
            if grp not in ("Terrain", "Roads", "Backdrop", "A_Interior"):
                bb = ob.bound_box
                box = (min(v[0] for v in bb), min(v[1] for v in bb), min(v[2] for v in bb),
                       max(v[0] for v in bb), max(v[1] for v in bb), max(v[2] for v in bb))
                o = bpy.data.objects.new(f"{ob.name}_Collision", box_mesh(f"{ob.name}_Collision", [box]))
                o.matrix_world = ob.matrix_world
                tc.objects.link(o)
                objs.append(o)
        if objs:
            export_selected(objs, os.path.join(OUT, "unique", f"{grp}.glb"))
        clear_tmp()
    # ---- assembled logical groups (shared kit mesh data)
    groups = {}
    for rec in fl_assemble.PLACEMENTS:
        groups.setdefault(rec[1], []).append(rec)
    for grp, recs in groups.items():
        objs = []
        for k, rec in enumerate(recs):
            mod, _g, x, y, z, rot = rec[:6]
            s = rec[6] if len(rec) > 6 else 1.0
            M = Matrix.Translation((x, y, z)) @ Matrix.Rotation(math.radians(rot), 4, 'Z') @ Matrix.Scale(s, 4)
            for role, me in kit_parts(mod, kit_objs[mod], meta[mod]["colliders"]):
                o = bpy.data.objects.new(f"{mod}_{k:03d}_{role}", me)
                o.matrix_world = M
                tc.objects.link(o)
                objs.append(o)
        for ob in fl_assemble.UNIQUE.get(grp, []):
            for role, me in split_mesh(ob.data, ob.name):
                o = bpy.data.objects.new(me.name, me)
                o.matrix_world = ob.matrix_world
                tc.objects.link(o)
                objs.append(o)
        export_selected(objs, os.path.join(OUT, "groups", f"{grp}.glb"))
        manifest["groups"][grp] = len(recs)
        clear_tmp()
    # ---- placements for Roblox (x, z, -y)
    lines = ["-- Generated by fl_export.py. {module, x, y, z, rotY, scale} in Roblox studs (Y up).", "return {"]
    for rec in fl_assemble.PLACEMENTS:
        mod, grp, x, y, z, rot = rec[:6]
        s = rec[6] if len(rec) > 6 else 1.0
        lines.append(f'\t{{"{mod}", "{grp}", {x:.3f}, {z:.3f}, {-y:.3f}, {rot:.2f}, {s:.3f}}},')
    lines.append("}")
    os.makedirs(os.path.join(OUT, "roblox"), exist_ok=True)
    with open(os.path.join(OUT, "roblox", "FrostlinePlacements.luau"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(OUT, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=1)
    print(f"EXPORT: {len(kit_objs)} kit GLBs, {len(fl_assemble.UNIQUE)} unique, {len(groups)} groups, "
          f"{len(fl_assemble.PLACEMENTS)} placements")
