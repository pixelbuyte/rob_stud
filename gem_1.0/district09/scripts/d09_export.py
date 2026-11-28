"""District 09 - Roblox exports.

exports/kit/<Module>.glb        one GLB per kit module, at the origin. One mesh per material, named <Module>_<material>
                                (Roblox MeshParts carry one material each) + <Module>_Collision (box hull).
exports/groups/<Group>.glb      assembled groups (each building, ground, utilities, props, vehicles, apartment), merged per
                                material, origin at the group's footprint centre on the ground, + <Group>_Collision.
exports/layout_manifest.json    every kit instance in the map: kit module, position, rotation (Roblox can clone one
                                imported MeshPart per module instead of importing merged groups).
exports/export_report.json      triangle counts per mesh, file sizes, limit checks.

Axes: Blender +Z up / 1 unit = 1 stud; written with export_yup=True so Roblox sees +Y up.
Any per-material mesh above TRI_LIMIT is split into spatial chunks (_c0, _c1 ...).
"""
import json
import math
import os

import bmesh
import bpy
from mathutils import Matrix, Vector

from d09_lib import ROOT, log

OUT = os.path.join(ROOT, 'exports')
TRI_LIMIT = 20000  # Roblox MeshPart triangle cap (Studio importer); keep each mesh under it


def _clear_tmp():
    for o in list(bpy.data.objects):
        if o.get('_tmp_export'):
            me = o.data
            bpy.data.objects.remove(o)
            if me and me.users == 0:
                bpy.data.meshes.remove(me)


def _collect(objs, origin):
    """Merge objects into per-material bmeshes (world space minus origin)."""
    dg = bpy.context.evaluated_depsgraph_get()
    per = {}
    Mo = Matrix.Translation(-Vector(origin))
    for o in objs:
        if o.type != 'MESH' or o.name.endswith('_Collision'):
            continue
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        M = Mo @ o.matrix_world
        uv = me.uv_layers.active
        for p in me.polygons:
            slot = o.material_slots[p.material_index] if p.material_index < len(o.material_slots) else None
            mname = slot.material.name if slot and slot.material else 'default'
            bm = per.get(mname)
            if bm is None:
                bm = bmesh.new()
                bm.loops.layers.uv.new('UVMap')
                per[mname] = bm
            ul = bm.loops.layers.uv['UVMap']
            vs = [bm.verts.new(M @ me.vertices[i].co) for i in p.vertices]
            try:
                f = bm.faces.new(vs)
            except ValueError:
                continue
            f.smooth = p.use_smooth
            if uv:
                for l, li in zip(f.loops, p.loop_indices):
                    l[ul].uv = uv.data[li].uv
        ev.to_mesh_clear()
    return per


def _chunks(bm):
    """Split a bmesh into pieces under TRI_LIMIT by x/y bins of face centres."""
    bm.faces.ensure_lookup_table()
    tris = sum(len(f.verts) - 2 for f in bm.faces)
    if tris <= TRI_LIMIT:
        return [bm]
    n = math.ceil(tris / (TRI_LIMIT * 0.85))
    cs = [f.calc_center_median() for f in bm.faces]
    xs = [c.x for c in cs]
    ys = [c.y for c in cs]
    axis = 0 if (max(xs) - min(xs)) >= (max(ys) - min(ys)) else 1
    keys = sorted(range(len(cs)), key=lambda i: cs[i][axis])
    per = math.ceil(len(keys) / n)
    out = []
    ul = bm.loops.layers.uv['UVMap']
    for k in range(n):
        nb = bmesh.new()
        nul = nb.loops.layers.uv.new('UVMap')
        for i in keys[k * per:(k + 1) * per]:
            f = bm.faces[i]
            vs = [nb.verts.new(v.co) for v in f.verts]
            nf = nb.faces.new(vs)
            nf.smooth = f.smooth
            for a, b in zip(nf.loops, f.loops):
                a[nul].uv = b[ul].uv
        out.append(nb)
    bm.free()
    return out


def _bbox(objs, origin):
    mn = Vector((1e9, 1e9, 1e9))
    mx = -mn
    for o in objs:
        if o.type != 'MESH' or o.name.endswith('_Collision'):
            continue
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c) - Vector(origin)
            mn = Vector(map(min, mn, w))
            mx = Vector(map(max, mx, w))
    return mn, mx


def _hull_obj(name, mn, mx, coll):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector([mn[i] + (v.co[i] + 0.5) * (mx[i] - mn[i]) for i in range(3)])
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    o = bpy.data.objects.new(name, me)
    coll.objects.link(o)
    o['_tmp_export'] = True
    return o


def export_group(name, objs, origin, path, collision_objs=None, report=None):
    _clear_tmp()
    coll = bpy.data.collections.get('_EXPORT') or bpy.data.collections.new('_EXPORT')
    if coll.name not in bpy.context.scene.collection.children:
        bpy.context.scene.collection.children.link(coll)
    per = _collect(objs, origin)
    made = []
    rows = []
    for mname, bm in sorted(per.items()):
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-4)
        parts = _chunks(bm)
        for i, b in enumerate(parts):
            nm = f'{name}_{mname}' + (f'_c{i}' if len(parts) > 1 else '')
            me = bpy.data.meshes.new(nm)
            b.to_mesh(me)
            b.free()
            me.materials.append(bpy.data.materials.get(mname))
            o = bpy.data.objects.new(nm, me)
            o['_tmp_export'] = True
            coll.objects.link(o)
            made.append(o)
            tris = sum(len(p.vertices) - 2 for p in me.polygons)
            rows.append(dict(mesh=nm, material=mname, tris=tris, ok=tris <= TRI_LIMIT))
    # collision: given proxies (merged) or the bbox
    if collision_objs:
        cper = _collect(collision_objs, origin) if False else None
        for c in collision_objs:
            me = c.data.copy()
            me.transform(Matrix.Translation(-Vector(origin)) @ c.matrix_world)
            me.materials.clear()
            o = bpy.data.objects.new(f'{name}_Collision', me)
            o['_tmp_export'] = True
            coll.objects.link(o)
            made.append(o)
    else:
        mn, mx = _bbox(objs, origin)
        made.append(_hull_obj(f'{name}_Collision', mn, mx, coll))
    bpy.ops.object.select_all(action='DESELECT')
    for o in made:
        o.select_set(True)
    bpy.context.view_layer.objects.active = made[0]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    res = bpy.ops.export_scene.gltf(filepath=path, export_format='GLB', use_selection=True, export_yup=True,
                                    export_apply=True, export_materials='EXPORT', export_cameras=False,
                                    export_lights=False, export_extras=False, export_image_format='JPEG',
                                    export_jpeg_quality=85)
    if 'FINISHED' not in res:
        raise RuntimeError('gltf export failed: ' + path)
    _clear_tmp()
    if report is not None:
        report[name] = dict(file=os.path.relpath(path, ROOT), bytes=os.path.getsize(path), meshes=rows,
                            tris=sum(r['tris'] for r in rows), origin=list(origin))
    return rows


def export_all():
    import d09_kit as K
    report = {'tri_limit': TRI_LIMIT, 'kit': {}, 'groups': {}}
    kit_bounds = {}
    # ---- kit modules (library objects sit at offsets; export each at the origin)
    for o in [o for o in bpy.data.objects if o.name.startswith('KIT_') and o.get('kit')]:
        name = o['kit']
        loc = o.location.copy()
        o.location = (0, 0, 0)
        bpy.context.view_layer.update()
        mn, mx = _bbox([o], (0, 0, 0))
        kit_bounds[name] = dict(min=[round(v, 3) for v in mn], max=[round(v, 3) for v in mx])
        export_group(name, [o], (0, 0, 0), os.path.join(OUT, 'kit', name + '.glb'), report=report['kit'])
        o.location = loc
        bpy.context.view_layer.update()
    log('exported kit', len(report['kit']))
    # ---- assembled groups
    root = bpy.data.collections['D09_Map']
    for c in root.children:
        objs = [o for o in c.all_objects if o.type == 'MESH' and not o.name.endswith('_Collision')]
        if not objs:
            continue
        hulls = [o for o in c.all_objects if o.name.endswith('_Collision')]
        if c.name.startswith('B_'):
            # building origin = footprint centre on the ground
            mn, mx = _bbox(objs, (0, 0, 0))
            origin = ((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, 0.5)
        else:
            origin = (0, 0, 0)
        export_group(c.name, objs, origin, os.path.join(OUT, 'groups', c.name + '.glb'),
                     collision_objs=hulls or None, report=report['groups'])
        log('exported group', c.name)
    # ---- layout manifest (kit instances)
    man = []
    for o in bpy.data.objects:
        if o.get('kit') and not o.name.startswith('KIT_'):
            coll = o.users_collection[0].name if o.users_collection else ''
            ov = {s.material.name for s in o.material_slots if s.link == 'OBJECT' and s.material}
            man.append(dict(kit=o['kit'], group=coll, pos=[round(v, 3) for v in o.location],
                            rot_z_deg=round(math.degrees(o.rotation_euler.z), 2),
                            rot_x_deg=round(math.degrees(o.rotation_euler.x), 2),
                            scale=[round(v, 3) for v in o.scale], material_overrides=sorted(ov)))
    with open(os.path.join(OUT, 'layout_manifest.json'), 'w') as f:
        json.dump(dict(units='1 unit = 1 stud', up='Blender +Z (= Roblox +Y)', note='pos in Blender XYZ; Roblox '
                       'CFrame = (x, z, -y), rotate about Y by rot_z_deg', kit_bounds=kit_bounds, instances=man), f, indent=1)
    over = [(g, m['mesh'], m['tris']) for sec in ('kit', 'groups') for g, r in report[sec].items()
            for m in r['meshes'] if not m['ok']]
    report['over_limit'] = over
    with open(os.path.join(OUT, 'export_report.json'), 'w') as f:
        json.dump(report, f, indent=1)
    log('manifest instances', len(man), 'over-limit meshes', len(over))
    write_material_doc()
    write_luau_layout(man, kit_bounds)


# Roblox Material enum suggestion per kit material (used when a MeshPart is shown without its texture)
ROBLOX_MAT = {
    'brick': 'Brick', 'stucco': 'Plaster', 'trim': 'Concrete', 'concrete': 'Concrete', 'sidewalk': 'Pavement',
    'asphalt': 'Asphalt', 'roof': 'Slate', 'metal': 'Metal', 'fe_metal': 'CorrodedMetal', 'grate': 'DiamondPlate',
    'rust': 'CorrodedMetal', 'galv': 'Metal', 'dumpster': 'Metal', 'burnt': 'CorrodedMetal', 'car': 'SmoothPlastic',
    'rubber': 'Rubber', 'chrome': 'Metal', 'wood': 'Wood', 'glass': 'Glass', 'fabric': 'Fabric', 'curtain': 'Fabric',
    'rug': 'Fabric', 'awning': 'Fabric', 'sign': 'SmoothPlastic', 'paint': 'SmoothPlastic', 'lamp': 'Neon',
    'window_lit': 'Neon', 'cardboard': 'Cardboard', 'trashbag': 'Plastic', 'plastic': 'Plastic', 'ceramic': 'Ceramic',
    'bg_': 'Concrete', 'wall_paint': 'Plaster', 'ceiling': 'Plaster', 'cabinet': 'SmoothPlastic', 'frame': 'Metal',
}


def write_material_doc():
    from d09_lib import MATS
    rows = ['# District 09 - material sheet', '',
            'Generated by `scripts/d09_export.py` from `MATS` in `scripts/d09_lib.py` (the single source of truth).',
            'Colours are sRGB. **Tile** = studs per texture repeat (UVs are box-projected at that scale, so every '
            'module and every building shares the same texel density). Textures live in `textures/` '
            '(`<stem>_col.png` sRGB base colour, `<stem>_nrm.png` OpenGL normal map), are 1024x1024 and tile seamlessly.',
            '', '| Material | Base colour | Texture | Tile (studs) | Roughness | Metallic | Normal | Roblox fallback |',
            '|---|---|---|---|---|---|---|---|']
    for name, s in MATS.items():
        rb = next((v for k, v in ROBLOX_MAT.items() if name.startswith(k)), 'SmoothPlastic')
        tex = s.get('tex') or '-'
        rows.append(f"| `{name}` | `{s['col']}` | {tex} | {s.get('tile', '-') or '-'} | {s.get('rough', 0.8)} | "
                    f"{s.get('metal', 0.0)} | {s.get('nrm', '-')} | {rb} |")
    rows += ['', '## Weathering', '',
             '* Baked into the tileable textures (ships to Roblox): per-brick value/hue jitter, burnt bricks, mortar chips, '
             'vertical soot/efflorescence streaks, stucco repaint patches and spalled patches showing brick, cracks, '
             'asphalt crack networks, tar patches, oil stains, sidewalk joint grime, gum spots, rust blooms on paint.',
             '* Render-only (Blender shader, not exported): a soot band darkening the bottom ~5 studs of facades and an '
             'ambient-occlusion darkening in corners (`weather=True` materials). In Roblox, the engine AO does the second '
             'part; for the first, tint the lowest wall MeshParts slightly darker if wanted.',
             '', '## Rules', '',
             '* One material per MeshPart: every export splits meshes by material (`<Group>_<material>`).',
             '* Emissive materials (`lamp_*`, `window_lit`) should be set to Roblox `Neon` or given a SurfaceLight.',
             '* `glass_clear` is the only transparent material (apartment windows): Transparency 0.8 in Roblox.']
    p = os.path.join(ROOT, 'docs', 'MATERIALS.md')
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'w', encoding='utf-8') as f:
        f.write('\n'.join(rows) + '\n')
    log('wrote', p)


def write_luau_layout(man, kit_bounds):
    """exports/roblox/D09Layout.luau: ModuleScript with every kit instance + kit bounds (Blender coords)."""
    d = os.path.join(OUT, 'roblox')
    os.makedirs(d, exist_ok=True)
    L = ['-- Generated by gem_1.0/district09/scripts/d09_export.py. Blender coords (Z up); see D09Place.server.luau.',
         'return {', '\tbounds = {']
    for k, b in sorted(kit_bounds.items()):
        L.append('\t\t["%s"] = {%s},' % (k, ', '.join('%g' % v for v in b['min'] + b['max'])))
    L += ['\t},', '\t-- {kit, x, y, z, rotZdeg, rotXdeg, group}', '\tinstances = {']
    for m in man:
        x, y, z = m['pos']
        L.append('\t\t{"%s", %g, %g, %g, %g, %g, "%s"},' % (m['kit'], x, y, z, m['rot_z_deg'], m['rot_x_deg'], m['group']))
    L += ['\t},', '}', '']
    with open(os.path.join(d, 'D09Layout.luau'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(L))
    log('wrote D09Layout.luau', len(man))
