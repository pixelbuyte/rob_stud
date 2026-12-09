"""Ember Isle kit: turns the raw Tripo GLBs into Roblox-ready modules and builds the Blender-made pieces.

    blender --background --python-exit-code 1 --python tools/blender/build_emberisle_kit.py [-- --only id1,id2] [-- --renders]

Inputs   assets/kit/shared/tripo_raw/<id>.glb, assets/kit/emberisle/tripo_raw/<id>.glb (Tripo Smart Mesh P1, meshopt)
Outputs  assets/kit/shared/<id>.glb and assets/kit/emberisle/<id>.glb (one module per file, no compression)
         assets/blender/emberisle_kit.blend (editable, every module in its own collection)
         assets/kit/emberisle/kit_report.json (dimensions, triangles, materials per module)
         assets/kit/emberisle/previews/<id>.png with --renders (Workbench, quick)

Conventions (CLAUDE.md / ASSET_CONTRACT): 1 Blender unit = 1 stud, Z up, front toward -Y, origin bottom-centre.
Tripo models arrive normalised to a unit box with their front toward -Y in Blender after glTF import; each entry in
MODULES gives the target size in studs and an optional yaw fix (degrees) found by looking at the previews.
Building skins are decorative: Studio sets them CanCollide=false / CanQuery=false and the gameplay shell is
anchored parts (see tools/emberisle/README in docs/blackline/maps/emberisle/README.md).
"""
from __future__ import annotations

import bmesh
import bpy
import json
import math
import sys
from pathlib import Path

from mathutils import Matrix, Vector

ROOT = Path(__file__).resolve().parents[2]
KIT = ROOT / "assets" / "kit"
BLEND = ROOT / "assets" / "blender" / "emberisle_kit.blend"
REPORT = KIT / "emberisle" / "kit_report.json"
SHELLS = {k: v for k, v in json.loads((ROOT / "tools" / "emberisle" / "shells.json").read_text()).items() if not k.startswith("_")}
FLOOR = 0.2  # the Studio shell's floor top sits this far above the skin's base (see EmberIsleBuilder shell())

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ONLY = set(argv[argv.index("--only") + 1].split(",")) if "--only" in argv else None
RENDERS = "--renders" in argv

# id: lane, fit mode, target, yaw fix. fit: "long" = longest horizontal side, "height" = Z, "box" = exact X,Y,Z.
MODULES: dict[str, dict] = {
    # shared kit (also used by Ashwater)
    "container_stack":  {"lane": "shared", "fit": "long", "size": 40},
    "harbor_crane":     {"lane": "shared", "fit": "height", "size": 70},
    "patrol_boat":      {"lane": "shared", "fit": "long", "size": 48},
    "jersey_barrier":   {"lane": "shared", "fit": "long", "size": 9},
    "sandbags_crates":  {"lane": "shared", "fit": "long", "size": 9},
    "fuel_tank":        {"lane": "shared", "fit": "long", "size": 16},
    "generator":        {"lane": "shared", "fit": "long", "size": 10},
    "floodlight_tower": {"lane": "shared", "fit": "height", "size": 30},
    "street_lamp":      {"lane": "shared", "fit": "height", "size": 18},
    "chain_fence":      {"lane": "shared", "fit": "long", "size": 12},
    "palm":             {"lane": "shared", "fit": "height", "size": 26},
    # Ember Isle props
    "cable_winch":      {"lane": "emberisle", "fit": "long", "size": 14},
    "armored_truck":    {"lane": "emberisle", "fit": "long", "size": 16},
    # Ember Isle building skins (fitted to the gameplay shells' footprints)
    "red_base":         {"lane": "emberisle", "fit": "box", "size": [96, 52, 34]},
    "warehouse":        {"lane": "emberisle", "fit": "box", "size": [84, 50, 30]},
    "resort_villa":     {"lane": "emberisle", "fit": "box", "size": [72, 50, 30]},
    "town_house":       {"lane": "emberisle", "fit": "box", "size": [36, 28, 26]},
    "tunnel_portal":    {"lane": "emberisle", "fit": "box", "size": [36, 14, 24]},
    # Volcano props (raw in tripo_raw/volcano; P2 = Smart Mesh Nexus v2, P1 = Nexus v1). Sizes in studs.
    "mine_entrance":    {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 22},
    "watchtower":       {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 30},
    "freight_lift":     {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 24},
    "cable_car":        {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 12},
    "pipe_manifold":    {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 16},
    "fan_generator":    {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 12},
    "boulder":          {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 9},
    "cliff_chunk":      {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 16},
    "lava_slab":        {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 10},
    "sulfur_rock":      {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 6},
    "lava_channel":     {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 16},
    "tunnel_segment":   {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 16},
    "blast_door":       {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 14},
    "vault_door":       {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 10},
    "wellhead":         {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 9},
    "pylon_top":        {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 22},
    "console":          {"lane": "emberisle", "raw": "volcano", "fit": "long", "size": 6},
    "beacon":           {"lane": "emberisle", "raw": "volcano", "fit": "height", "size": 8},
}
# Tripo P1 puts the picture's front face toward Blender +X; -90 deg about Z turns it to -Y. Per-module overrides
# below were set by checking the previews (assets/kit/emberisle/previews).
YAW_DEFAULT = -90.0
YAW: dict[str, float] = {}


def clean_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    s = bpy.context.scene
    s.unit_settings.system = "NONE"


def collection(name: str) -> bpy.types.Collection:
    col = bpy.data.collections.get(name) or bpy.data.collections.new(name)
    if col.name not in bpy.context.scene.collection.children:
        bpy.context.scene.collection.children.link(col)
    return col


def tris_of(obj: bpy.types.Object) -> int:
    return sum(len(p.vertices) - 2 for p in obj.data.polygons)


def bounds(obj: bpy.types.Object) -> tuple[Vector, Vector]:
    # from the vertices, not obj.bound_box (stale right after mesh.transform until the depsgraph updates)
    mw = obj.matrix_world
    pts = [mw @ v.co for v in obj.data.vertices] if obj.type == "MESH" else [mw @ Vector(c) for c in obj.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


def import_tripo(mid: str, spec: dict) -> bpy.types.Object:
    path = KIT / spec["lane"] / "tripo_raw" / spec.get("raw", "") / f"{mid}.glb"
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(path))
    new = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in new if o.type == "MESH"]
    bpy.ops.object.select_all(action="DESELECT")
    for o in meshes:
        o.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    obj = bpy.context.view_layer.objects.active
    # unparent from glTF empties, keep world transform, then drop the empties
    mw = obj.matrix_world.copy()
    obj.parent = None
    obj.matrix_world = mw
    for o in new:
        if o is not obj:
            bpy.data.objects.remove(o, do_unlink=True)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    obj.name = mid
    obj.data.name = mid
    return obj


def fit(obj: bpy.types.Object, mid: str, spec: dict) -> None:
    yaw = YAW.get(mid, YAW_DEFAULT)
    if yaw:
        obj.data.transform(Matrix.Rotation(math.radians(yaw), 4, "Z"))
    lo, hi = bounds(obj)
    size = hi - lo
    if spec["fit"] == "box":
        sx, sy, sz = (spec["size"][0] / size.x, spec["size"][1] / size.y, spec["size"][2] / size.z)
    else:
        ref = max(size.x, size.y) if spec["fit"] == "long" else size.z
        sx = sy = sz = spec["size"] / ref
    centre = Vector(((lo.x + hi.x) / 2, (lo.y + hi.y) / 2, lo.z))
    obj.data.transform(Matrix.Translation(-centre))
    obj.data.transform(Matrix.Diagonal((sx, sy, sz, 1.0)))
    obj.matrix_world = Matrix.Identity(4)


def shape_skin(obj: bpy.types.Object, spec: dict) -> None:
    """Fit a building skin round its Studio shell (tools/emberisle/shells.json): slice it at the part roof and cut
    every shell opening through it, so a doorway you see is a doorway you can walk through.
    Building local -> Blender: x -> X, front (+z) -> -Y, up -> Z."""
    hw, hd, roof = spec["w"] / 2, spec["d"] / 2, spec["roof"]
    # 0. Optional: scale each axis so the median wall (area weighted, outward faces between the
    #    floor and the roof) sits 0.6 stud outside the shell's face. Clamped so odd shapes stay sane.
    def median_face(axis: int) -> float:
        vals = []
        for p in obj.data.polygons:
            c, n = p.center, p.normal
            if 1.0 < c.z < roof - 1 and abs(n[axis]) > 0.7 and c[axis] * n[axis] > 0:
                vals.append((abs(c[axis]), p.area))
        vals.sort()
        tot, acc = sum(a for _, a in vals), 0.0
        for v, a in vals:
            acc += a
            if acc >= tot / 2:
                return v
        return 1.0
    # Tried for every skin on 2026-12-07: stepped facades (bases, resort) end up inside the shell and the result
    # is worse, so it is off unless a building opts in with "fit_scale": true.
    kx = ky = 1.0
    if spec.get("fit_scale"):
        kx = min(1.5, max(0.9, (hw + 0.6) / median_face(0)))
        ky = min(1.5, max(0.9, (hd + 0.6) / median_face(1)))
        obj.data.transform(Matrix.Diagonal((kx, ky, 1.0, 1.0)))
    if spec.get("slice"):
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
        bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(0, 0, spec["slice"]), plane_no=(0, 0, 1), clear_outer=True)
        bm.to_mesh(obj.data)
        bm.free()
    sw, sd = spec["skin_size"][0] / 2 + 3, spec["skin_size"][1] / 2 + 3
    bm = bmesh.new()
    bm.from_mesh(obj.data)

    def split(faces: list, co, no) -> None:
        if faces:
            es = list({e for f in faces for e in f.edges})
            vs = list({v for f in faces for v in f.verts})
            bmesh.ops.bisect_plane(bm, geom=faces + es + vs, plane_co=co, plane_no=no)

    # 1. Nothing of the skin may sit inside the shell's rooms (Tripo facades step in and out, and a wall you can
    #    see but walk through is worse than a plain one): split at the shell's faces, drop what is inside.
    #    Also drop what sticks out more than BAND studs (it would be geometry you can walk through).
    band = 4.0
    for co, no in (((-hw, 0, 0), (1, 0, 0)), ((hw, 0, 0), (1, 0, 0)), ((0, -hd, 0), (0, 1, 0)),
                   ((0, hd, 0), (0, 1, 0)), ((0, 0, FLOOR + 0.05), (0, 0, 1)), ((0, 0, roof), (0, 0, 1)),
                   ((-hw - band, 0, 0), (1, 0, 0)), ((hw + band, 0, 0), (1, 0, 0)),
                   ((0, -hd - band, 0), (0, 1, 0)), ((0, hd + band, 0), (0, 1, 0))):
        split(bm.faces[:], co, no)

    def drop(c) -> bool:
        inside = abs(c.x) < hw - 1e-3 and abs(c.y) < hd - 1e-3 and FLOOR + 0.05 < c.z < roof - 1e-3
        return inside or abs(c.x) > hw + band + 1e-3 or abs(c.y) > hd + band + 1e-3
    gone = [f for f in bm.faces if drop(f.calc_center_median())]
    bmesh.ops.delete(bm, geom=gone, context="FACES")
    removed_inside = len(gone)

    # 2. Openings: clear everything outside the shell in front of each one, from the skin's edge to the wall.
    boxes = []
    for face, ops in spec["openings"].items():
        for u0, u1, v0, v1 in ops:
            z0, z1 = v0 + FLOOR, v1 + FLOOR
            if face == "front":
                boxes.append(("x", (u0, -sd, z0), (u1, -hd + 0.01, z1)))
            elif face == "back":
                boxes.append(("x", (u0, hd - 0.01, z0), (u1, sd, z1)))
            elif face == "left":
                boxes.append(("y", (-sw, -u1, z0), (-hw + 0.01, -u0, z1)))
            else:
                boxes.append(("y", (hw - 0.01, -u1, z0), (sw, -u0, z1)))
    removed = 0
    for axis, lo, hi in boxes:
        def near() -> list:
            out = []
            for f in bm.faces:
                vs = [v.co for v in f.verts]
                if all(min(c[i] for c in vs) <= hi[i] + 0.5 and max(c[i] for c in vs) >= lo[i] - 0.5 for i in range(3)):
                    out.append(f)
            return out
        k = 0 if axis == "x" else 1
        n = (1, 0, 0) if axis == "x" else (0, 1, 0)
        for co, no in ((tuple(lo[i] if i == k else 0 for i in range(3)), n), (tuple(hi[i] if i == k else 0 for i in range(3)), n),
                       ((0, 0, lo[2]), (0, 0, 1)), ((0, 0, hi[2]), (0, 0, 1))):
            split(near(), co, no)
        dead = [f for f in near() if all(lo[i] - 1e-3 <= f.calc_center_median()[i] <= hi[i] + 1e-3 for i in range(3))]
        bmesh.ops.delete(bm, geom=dead, context="FACES")
        removed += len(dead)
    bm.to_mesh(obj.data)
    bm.free()
    print(f"SKIN {obj.name}: sliced at {spec.get('slice')}, {removed_inside} faces inside the shell or past the band removed, "
          f"{len(boxes)} openings cleared ({removed} faces), {tris_of(obj)} tris, scale x {kx:.2f} y {ky:.2f}")


def recolor_red_to_blue(img: bpy.types.Image) -> bpy.types.Image:
    """Copy of a texture with saturated reds turned to the BLUE team colour; greys and yellows untouched."""
    out = img.copy()
    out.name = img.name.replace("Color", "ColorBlue")
    import numpy as np  # bundled with Blender; a Python list of a 2K texture's floats ran out of memory
    px = np.empty(len(out.pixels), dtype=np.float32)
    out.pixels.foreach_get(px)
    rgba = px.reshape(-1, 4)
    r, g, b = rgba[:, 0].copy(), rgba[:, 1].copy(), rgba[:, 2].copy()
    mx, mn = np.maximum(np.maximum(r, g), b), np.minimum(np.minimum(r, g), b)
    sel = (mx > 0.12) & (r == mx) & ((mx - mn) / np.maximum(mx, 1e-6) > 0.35) & (g < r * 0.75)
    # hue ~0 -> ~220 deg: swap red into blue, keep value
    rgba[sel, 0] = mn[sel] * 0.9
    rgba[sel, 1] = mn[sel] + (mx[sel] - mn[sel]) * 0.35
    rgba[sel, 2] = mx[sel]
    out.pixels.foreach_set(px)
    out.pack()
    return out


def make_blue_base(red: bpy.types.Object) -> bpy.types.Object:
    blue = red.copy()
    blue.data = red.data.copy()
    blue.name = blue.data.name = "blue_base"
    # mirror on X so the BLUE compound is the RED one reflected across the map's centre line
    blue.data.transform(Matrix.Diagonal((-1.0, 1.0, 1.0, 1.0)))
    blue.data.flip_normals()
    for slot_i, mat in enumerate(blue.data.materials):
        if mat is None:
            continue
        m2 = mat.copy()
        m2.name = mat.name + "_blue"
        for node in m2.node_tree.nodes:
            if node.type == "TEX_IMAGE" and node.image and "Color" in node.image.name:
                node.image = recolor_red_to_blue(node.image)
        blue.data.materials[slot_i] = m2
    return blue


# ---------- Blender-made modules ----------

def box(bm: bmesh.types.BMesh, c, s) -> None:
    geom = bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(s), verts=geom["verts"])
    bmesh.ops.translate(bm, vec=Vector(c), verts=geom["verts"])


def cyl(bm, c, r, h, seg=12) -> None:
    geom = bmesh.ops.create_cone(bm, cap_ends=True, segments=seg, radius1=r, radius2=r, depth=h)
    bmesh.ops.translate(bm, vec=Vector((c[0], c[1], c[2] + h / 2)), verts=geom["verts"])


def cone(bm, c, r1, r2, h, seg=12) -> None:
    geom = bmesh.ops.create_cone(bm, cap_ends=True, segments=seg, radius1=r1, radius2=r2, depth=h)
    bmesh.ops.translate(bm, vec=Vector((c[0], c[1], c[2] + h / 2)), verts=geom["verts"])


def material(name: str, rgb, rough=0.8, metal=0.0, emit=0.0) -> bpy.types.Material:
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    p = m.node_tree.nodes.get("Principled BSDF")
    p.inputs["Base Color"].default_value = (*rgb, 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    if emit:
        p.inputs["Emission Color"].default_value = (*rgb, 1)
        p.inputs["Emission Strength"].default_value = emit
    return m


def mesh_from_parts(name: str, parts: list[tuple[str, callable]]) -> bpy.types.Object:
    """parts: (material name, fn(bm)) built into one mesh with one material slot per name."""
    me = bpy.data.meshes.new(name)
    obj = bpy.data.objects.new(name, me)
    bm = bmesh.new()
    names: list[str] = []
    for mname, fn in parts:
        n0 = len(bm.faces)
        fn(bm)
        bm.faces.ensure_lookup_table()
        if mname not in names:
            names.append(mname)
        for f in bm.faces[n0:]:
            f.material_index = names.index(mname)
    bm.to_mesh(me)
    bm.free()
    for n in names:
        me.materials.append(bpy.data.materials[n])
    return obj


def build_procedural() -> list[tuple[str, str, bpy.types.Object]]:
    material("ei_concrete", (0.55, 0.55, 0.53))
    material("ei_concrete_dark", (0.33, 0.33, 0.33))
    material("ei_steel", (0.25, 0.26, 0.28), 0.5, 0.8)
    material("ei_rail", (0.18, 0.19, 0.2), 0.45, 0.9)
    material("ei_red", (0.7, 0.06, 0.05), 0.5)
    material("ei_orange", (0.95, 0.35, 0.05), 0.6)
    material("ei_white", (0.9, 0.9, 0.88), 0.6)
    material("ei_leaf", (0.15, 0.4, 0.1), 0.9)
    material("ei_lamp", (1.0, 0.8, 0.45), 0.4, 0.0, 6.0)
    out = []

    # Bridge deck span: 24 long (along Y, front -Y), 22 wide, 2 thick deck, railings both sides.
    def span(bm):
        box(bm, (0, 0, -1.0), (22, 24, 2))
    def span_kerb(bm):
        for sx in (-1, 1):
            box(bm, (sx * 10.5, 0, 0.4), (1.0, 24, 0.8))
    def span_rail(bm):
        for sx in (-1, 1):
            box(bm, (sx * 10.8, 0, 3.6), (0.4, 24, 0.4))
            box(bm, (sx * 10.8, 0, 2.2), (0.25, 24, 0.25))
            for y in range(-12, 12, 4):
                box(bm, (sx * 10.8, y + 2, 2.0), (0.35, 0.35, 3.6))
    out.append(("emberisle", "bridge_span", mesh_from_parts("bridge_span", [("ei_concrete", span), ("ei_concrete_dark", span_kerb), ("ei_rail", span_rail)])))

    # Bridge pier: arched concrete pier 20 wide, 6 deep, 40 tall (origin bottom-centre, top at Z=40).
    def pier(bm):
        box(bm, (-7.5, 0, 20), (5, 6, 40))
        box(bm, (7.5, 0, 20), (5, 6, 40))
        box(bm, (0, 0, 37.5), (20, 6, 5))
    out.append(("emberisle", "bridge_pier", mesh_from_parts("bridge_pier", [("ei_concrete", pier)])))

    def planter(bm):
        box(bm, (0, 0, 1.0), (6, 3, 2))
    def shrubs(bm):
        for x in (-1.8, 0, 1.8):
            g = bmesh.ops.create_icosphere(bm, subdivisions=1, radius=1.3)
            bmesh.ops.translate(bm, vec=Vector((x, 0, 2.6)), verts=g["verts"])
    out.append(("emberisle", "planter", mesh_from_parts("planter", [("ei_concrete", planter), ("ei_leaf", shrubs)])))

    def hydrant(bm):
        cyl(bm, (0, 0, 0), 0.45, 2.2, 10)
        cyl(bm, (0, 0, 2.2), 0.55, 0.3, 10)
        box(bm, (0, 0, 1.4), (1.6, 0.4, 0.4))
    out.append(("emberisle", "hydrant", mesh_from_parts("hydrant", [("ei_red", hydrant)])))

    def tcone(bm):
        box(bm, (0, 0, 0.1), (1.4, 1.4, 0.2))
        cone(bm, (0, 0, 0.2), 0.6, 0.12, 2.0, 10)
    out.append(("emberisle", "traffic_cone", mesh_from_parts("traffic_cone", [("ei_orange", tcone)])))

    def rb_board(bm):
        box(bm, (0, 0, 2.6), (6, 0.3, 1.4))
    def rb_legs(bm):
        for x in (-2.6, 2.6):
            box(bm, (x, 0, 1.3), (0.3, 1.6, 2.6))
    out.append(("emberisle", "road_barrier", mesh_from_parts("road_barrier", [("ei_white", rb_board), ("ei_steel", rb_legs)])))

    # Lava channel strip, 8 x 24, emissive, for the visual-only lava rivers.
    def lava(bm):
        box(bm, (0, 0, 0.15), (8, 24, 0.3))
    material("ei_lava", (1.0, 0.32, 0.05), 0.3, 0.0, 8.0)
    out.append(("emberisle", "lava_strip", mesh_from_parts("lava_strip", [("ei_lava", lava)])))
    return out


def export(obj: bpy.types.Object, lane: str) -> Path:
    path = KIT / lane / f"{obj.name}.glb"
    path.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.export_scene.gltf(filepath=str(path), export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_texcoords=True, export_normals=True,
                              export_materials="EXPORT", export_image_format="AUTO")
    return path


def render_preview(obj: bpy.types.Object, path: Path) -> None:
    scene = bpy.context.scene
    for o in scene.objects:
        o.hide_render = o is not obj
    lo, hi = bounds(obj)
    c = (lo + hi) / 2
    r = (hi - lo).length
    cam_data = bpy.data.cameras.get("prev_cam") or bpy.data.cameras.new("prev_cam")
    cam = bpy.data.objects.get("prev_cam") or bpy.data.objects.new("prev_cam", cam_data)
    if cam.name not in scene.collection.objects:
        scene.collection.objects.link(cam)
    # three-quarter view from the front (-Y) left
    cam.location = c + Vector((-0.55, -0.85, 0.45)).normalized() * r * 1.25
    cam.rotation_euler = (c - cam.location).to_track_quat("-Z", "Y").to_euler()
    scene.camera = cam
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "TEXTURE"
    scene.display.shading.show_backface_culling = True
    scene.render.resolution_x = scene.render.resolution_y = 512
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True)


def main() -> None:
    clean_scene()
    report = {}
    built: list[tuple[str, str, bpy.types.Object]] = []
    for mid, spec in MODULES.items():
        if ONLY and mid not in ONLY and not (mid == "red_base" and "blue_base" in ONLY):
            continue
        obj = import_tripo(mid, spec)
        if mid in SHELLS:
            spec = dict(spec, size=SHELLS[mid]["skin_size"])
        fit(obj, mid, spec)
        if mid in SHELLS:
            shape_skin(obj, SHELLS[mid])
        built.append((spec["lane"], mid, obj))
        if mid == "red_base":
            built.append(("emberisle", "blue_base", make_blue_base(obj)))
    if not ONLY:
        built += build_procedural()
    for lane, mid, obj in built:
        col = collection(f"{lane}:{mid}")
        for c in obj.users_collection:
            c.objects.unlink(obj)
        col.objects.link(obj)
        path = export(obj, lane)
        lo, hi = bounds(obj)
        report[mid] = {"lane": lane, "file": str(path.relative_to(ROOT)).replace("\\", "/"), "tris": tris_of(obj),
                       "size": [round(v, 2) for v in (hi - lo)], "materials": [m.name for m in obj.data.materials if m]}
        if RENDERS:
            render_preview(obj, KIT / "emberisle" / "previews" / f"{mid}.png")
        print(f"MODULE {mid:18s} {lane:9s} tris {report[mid]['tris']:6d} size {report[mid]['size']}")
    if not ONLY:
        BLEND.parent.mkdir(parents=True, exist_ok=True)
        bpy.ops.file.pack_all()
        bpy.ops.wm.save_as_mainfile(filepath=str(BLEND))
        REPORT.write_text(json.dumps(report, indent=1))
    else:
        # --only: update just these modules' entries; the .blend is only written by a full run
        merged = json.loads(REPORT.read_text()) if REPORT.exists() else {}
        merged.update(report)
        REPORT.write_text(json.dumps(merged, indent=1))
    print("DONE", len(report))


main()
