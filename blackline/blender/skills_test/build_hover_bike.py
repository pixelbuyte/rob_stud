"""BLACKLINE skills test: H-01 "Horizon" sci-fi bike, built by following the installed blender-skills
(.claude/skills: blender-director -> vehicle-artist -> hard-surface -> materials -> qa-review).

Run (headless, Blender 5.2):
  "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup \
      --python-exit-code 1 --python blackline/blender/skills_test/build_hover_bike.py

Outputs (next to this file):
  hover_bike.blend, hover_bike.glb, renders/hover_bike_34.png, renders/hover_bike_side.png, report.json

Skill rules applied:
  vehicle-artist : proportions locked first (length/wheelbase/wheel size below), centreline symmetry, object split
                   SM_Bike_Body / SM_Bike_Wheel_F / SM_Bike_Wheel_R / SM_Bike_Light_* / SM_Bike_Cables, wheels separate.
  hard-surface   : primary volumes -> panel breaks -> bevel (tiered widths) -> weighted normals; greebles instanced in
                   COL_Greebles; cutters in COL_Booleans named SM_Cutter_*; modifiers stay live until export.
  naming         : SM_ prefix, M_ materials, COL_ collections.
  qa-review      : report.json with per-object triangle counts, budget check, transforms applied, origin check.
Units follow docs/blackline/ASSET_CONTRACT.md: 1 Blender unit = 1 stud, Z up, front toward -Y, origin bottom-centre.
"""
import bpy, bmesh, math, os, json
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_RENDERS = os.path.join(HERE, "renders")
os.makedirs(OUT_RENDERS, exist_ok=True)

# ---- 1. Proportions (vehicle-artist: lock before detail) -------------------------------------------
LENGTH = 9.0          # studs, nose to tail
WHEEL_R = 1.45        # outer tyre radius
WHEEL_W = 0.85        # tyre width (X)
WHEELBASE = 6.2       # axle to axle (Y)
FRONT_Y = -WHEELBASE / 2
REAR_Y = WHEELBASE / 2
AXLE_Z = WHEEL_R
TRI_BUDGET = 60000    # hero prop budget (references/polycount-budgets.md: hero vehicle, PC/console)

# ---- scene reset ----------------------------------------------------------------------------------
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.unit_settings.system = "NONE"

def collection(name, parent=None):
    col = bpy.data.collections.new(name)
    (parent or scene.collection).children.link(col)
    return col

COL_BIKE = collection("COL_Bike")
COL_GREEBLES = collection("COL_Greebles")
COL_BOOL = collection("COL_Booleans")
COL_BOOL.hide_render = True
COL_STAGE = collection("COL_Stage")

def link(obj, col):
    for c in obj.users_collection:
        c.objects.unlink(obj)
    col.objects.link(obj)
    return obj

# ---- materials (materials skill: PBR, few slots, emissive separated) ------------------------------
def mat(name, color, metal=0.0, rough=0.5, emit=None, strength=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    return m

M_ARMOR = mat("M_Armor_Gunmetal", (0.32, 0.34, 0.37), metal=0.75, rough=0.38)
M_DARK = mat("M_Frame_Dark", (0.05, 0.055, 0.06), metal=0.6, rough=0.45)
M_RED = mat("M_Accent_Red", (0.62, 0.08, 0.04), metal=0.3, rough=0.35)
M_RUBBER = mat("M_Tyre_Rubber", (0.025, 0.025, 0.028), rough=0.85)
M_SEAT = mat("M_Seat_Leather", (0.07, 0.075, 0.09), rough=0.6)
M_GLOW = mat("M_Light_Teal", (0.4, 0.9, 1.0), emit=(0.45, 0.92, 1.0), strength=6.0)
M_GLOW_RED = mat("M_Light_Red", (1.0, 0.15, 0.05), emit=(1.0, 0.18, 0.05), strength=8.0)
M_CABLE_R = mat("M_Cable_Red", (0.45, 0.05, 0.03), rough=0.5)
M_CABLE_K = mat("M_Cable_Black", (0.03, 0.03, 0.035), rough=0.55)
M_CHROME = mat("M_Chrome", (0.8, 0.8, 0.82), metal=1.0, rough=0.15)

# ---- helpers ----------------------------------------------------------------------------------------
def add_mods(obj, bevel=0.06, segments=2, weighted=True, mirror=False):
    if mirror:
        m = obj.modifiers.new("Mirror", "MIRROR")
        m.use_axis[0] = True
        m.use_clip = True
    if bevel:
        b = obj.modifiers.new("Bevel", "BEVEL")
        b.width = bevel
        b.segments = segments
        b.limit_method = "ANGLE"
        b.angle_limit = math.radians(35)
        b.harden_normals = True
    if weighted:
        w = obj.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
        w.keep_sharp = True
    return obj

def shade_smooth(obj):
    for p in obj.data.polygons:
        p.use_smooth = True

def box(name, size, loc, material, col=COL_BIKE, bevel=0.06, mirror=False, taper=None):
    """Box with optional taper: dict of {'top_y': (front, back) shrink, 'top_x': factor} applied to top verts."""
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co.x *= size[0]; v.co.y *= size[1]; v.co.z *= size[2]
        if taper and v.co.z > 0:
            if "top_x" in taper:
                v.co.x *= taper["top_x"]
            if "top_y_front" in taper and v.co.y < 0:
                v.co.y += taper["top_y_front"]
            if "top_y_back" in taper and v.co.y > 0:
                v.co.y -= taper["top_y_back"]
            if "top_dz_front" in taper and v.co.y < 0:
                v.co.z += taper["top_dz_front"]
            if "top_dz_back" in taper and v.co.y > 0:
                v.co.z += taper["top_dz_back"]
        if taper and v.co.z < 0 and "bot_x" in taper:
            v.co.x *= taper["bot_x"]
    bm.to_mesh(me); bm.free()
    obj = bpy.data.objects.new(name, me)
    obj.location = loc
    col.objects.link(obj)
    obj.data.materials.append(material)
    shade_smooth(obj)
    add_mods(obj, bevel=bevel, mirror=mirror)
    return obj

def cylinder(name, r, depth, loc, material, axis="X", verts=32, col=COL_BIKE, bevel=0.03):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    if axis == "X":
        obj.rotation_euler = (0, math.radians(90), 0)
    elif axis == "Y":
        obj.rotation_euler = (math.radians(90), 0, 0)
    link(obj, col)
    obj.data.materials.append(material)
    shade_smooth(obj)
    add_mods(obj, bevel=bevel, segments=2)
    return obj

def torus(name, major, minor, loc, material, col=COL_BIKE, seg=64, ring=16):
    bpy.ops.mesh.primitive_torus_add(major_segments=seg, minor_segments=ring, major_radius=major, minor_radius=minor, location=loc)
    obj = bpy.context.active_object
    obj.name = name
    obj.rotation_euler = (0, math.radians(90), 0)
    link(obj, col)
    obj.data.materials.append(material)
    shade_smooth(obj)
    return obj

def parent(child, par):
    child.parent = par
    child.matrix_parent_inverse = par.matrix_world.inverted()

# ---- 2. Wheels (separate objects, hubless) ----------------------------------------------------------
def wheel(tag, y):
    root = bpy.data.objects.new(f"SM_Bike_Wheel_{tag}", None)
    root.empty_display_type = "CIRCLE"
    root.location = (0, y, AXLE_Z)
    COL_BIKE.objects.link(root)
    tyre = torus(f"SM_Bike_Wheel_{tag}_Tyre", WHEEL_R - 0.27, 0.27, (0, y, AXLE_Z), M_RUBBER)
    tyre.scale = (1.0, 1.0, 1.25)  # local Z = world X after the Y rotation: widen only, keep radius (stays grounded)
    rim = torus(f"SM_Bike_Wheel_{tag}_Rim", WHEEL_R - 0.62, 0.1, (0, y, AXLE_Z), M_DARK)
    rim.scale = (1, 1, 3.2)
    glow = torus(f"SM_Bike_Light_Wheel_{tag}", WHEEL_R - 0.5, 0.035, (0.36, y, AXLE_Z), M_GLOW, seg=96, ring=8)
    glow2 = torus(f"SM_Bike_Light_Wheel_{tag}_L", WHEEL_R - 0.5, 0.035, (-0.36, y, AXLE_Z), M_GLOW, seg=96, ring=8)
    # Gear teeth ring: one tooth + radial array (instanced detail, hard-surface greeble rule)
    tooth = box(f"SM_Greeble_Tooth_{tag}", (0.5, 0.09, 0.16), (0, y, AXLE_Z + WHEEL_R - 0.86), M_CHROME, col=COL_GREEBLES, bevel=0.01)
    pivot = bpy.data.objects.new(f"SM_Pivot_Teeth_{tag}", None)
    pivot.location = (0, y, AXLE_Z)
    COL_GREEBLES.objects.link(pivot)
    pivot.rotation_euler = (math.radians(360 / 40), 0, 0)
    arr = tooth.modifiers.new("RadialArray", "ARRAY")
    arr.count = 40
    arr.use_relative_offset = False
    arr.use_object_offset = True
    arr.offset_object = pivot
    # array origin must sit at the axle for object-offset rotation
    tooth.location = (0, y, AXLE_Z)
    tooth.data.transform(__import__("mathutils").Matrix.Translation((0, 0, WHEEL_R - 0.86)))
    tooth.modifiers.move(tooth.modifiers.find("RadialArray"), 0)
    for o in (tyre, rim, glow, glow2, tooth, pivot):
        parent(o, root)
    return root

wheel_f = wheel("F", FRONT_Y)
wheel_r = wheel("R", REAR_Y)

# ---- 3. Body primary volumes (mirror across X) -----------------------------------------------------
body_parts = []
# Main spine / tank
body_parts.append(box("SM_Bike_Body_Tank", (1.25, 3.0, 1.0), (0, -0.6, 3.05), M_ARMOR, bevel=0.08,
                      taper={"top_x": 0.7, "top_y_front": 0.5, "top_dz_back": -0.25}))
# Front fairing wedge (long, low, sweeping toward the front wheel like the clay reference)
body_parts.append(box("SM_Bike_Body_Fairing", (1.35, 3.4, 1.1), (0, -2.55, 2.55), M_ARMOR, bevel=0.07,
                      taper={"top_x": 0.55, "top_y_front": 1.6, "top_dz_front": -0.55, "bot_x": 0.9}))
# Windscreen fin
body_parts.append(box("SM_Bike_Body_Screen", (0.9, 1.6, 0.12), (0, -2.15, 3.42), M_DARK, bevel=0.03,
                      taper={"top_x": 0.6, "top_y_front": 0.6}))
bpy.data.objects["SM_Bike_Body_Screen"].rotation_euler = (math.radians(-24), 0, 0)
# Side armour panels (one side + mirror)
for i, (y, z, sy, sz) in enumerate([(-1.2, 2.25, 2.2, 1.0), (0.6, 2.0, 1.6, 0.85)]):
    body_parts.append(box(f"SM_Bike_Body_SidePanel_{i}", (0.16, sy, sz), (0.72, y, z), M_ARMOR, bevel=0.04, mirror=True,
                          taper={"top_y_front": 0.35}))
# Belly pan / lower frame rail
body_parts.append(box("SM_Bike_Body_Belly", (0.9, 4.6, 0.35), (0, -0.2, 1.0), M_DARK, bevel=0.05,
                      taper={"bot_x": 0.8}))
# Seat
seat = box("SM_Bike_Body_Seat", (0.95, 2.0, 0.32), (0, 1.25, 3.25), M_SEAT, bevel=0.12,
           taper={"top_x": 0.85, "top_y_back": 0.2})
body_parts.append(seat)
# Tail section with H-01 fin
tail = box("SM_Bike_Body_Tail", (1.05, 2.3, 0.75), (0, 2.75, 3.6), M_ARMOR, bevel=0.06,
           taper={"top_x": 0.6, "top_y_back": 0.4, "top_dz_back": 0.15, "bot_x": 0.75})
tail.rotation_euler = (math.radians(-8), 0, 0)
body_parts.append(tail)
body_parts.append(box("SM_Bike_Body_TailRedPanel", (0.05, 1.0, 0.22), (0.47, 2.25, 3.32), M_RED, bevel=0.01, mirror=True))
# Swingarm to rear wheel
body_parts.append(box("SM_Bike_Body_Swingarm", (0.22, 3.0, 0.45), (0.62, 1.7, 1.55), M_DARK, bevel=0.05, mirror=True,
                      taper={"top_y_back": 0.6}))
# Front fork arms to front wheel
body_parts.append(box("SM_Bike_Body_Fork", (0.18, 1.8, 0.4), (0.62, -2.3, 1.95), M_DARK, bevel=0.04, mirror=True))
bpy.data.objects["SM_Bike_Body_Fork"].rotation_euler = (math.radians(-28), 0, 0)
# Engine drum cover (round, with HORIZON badge area) + red bolt cap
eng = cylinder("SM_Bike_Body_EngineCover", 0.82, 0.3, (0.7, 0.2, 2.05), M_ARMOR, verts=48, bevel=0.04)
body_parts.append(eng)
body_parts.append(cylinder("SM_Bike_Body_EngineCover_L", 0.82, 0.3, (-0.7, 0.2, 2.05), M_ARMOR, verts=48, bevel=0.04))
body_parts.append(cylinder("SM_Bike_Body_EngineRing", 0.62, 0.34, (0.72, 0.2, 2.05), M_DARK, verts=48, bevel=0.02))
body_parts.append(cylinder("SM_Bike_Body_BoltCap", 0.14, 0.2, (0.88, 1.05, 2.25), M_RED, verts=24, bevel=0.02))
# Exhaust / side rail with HORIZON lettering area
body_parts.append(box("SM_Bike_Body_SideRail", (0.14, 3.6, 0.28), (0.82, -0.6, 1.3), M_ARMOR, bevel=0.03, mirror=True))
# Handlebars + grips
body_parts.append(cylinder("SM_Bike_Body_Handlebar", 0.07, 2.2, (0, -1.25, 3.8), M_DARK, axis="X", verts=16, bevel=0.0))
for sx in (1, -1):
    body_parts.append(cylinder(f"SM_Bike_Body_Grip_{'R' if sx > 0 else 'L'}", 0.11, 0.45, (sx * 1.0, -1.25, 3.8), M_RUBBER, axis="X", verts=16, bevel=0.0))
# Radiator fins (array greeble) on both sides
fin = box("SM_Greeble_RadiatorFin", (0.06, 0.9, 0.05), (0.78, -1.45, 1.75), M_CHROME, col=COL_GREEBLES, bevel=0.0, mirror=True)
fa = fin.modifiers.new("FinArray", "ARRAY")
fa.count = 7
fa.relative_offset_displace = (0, 0, 2.6)
fin.modifiers.move(fin.modifiers.find("FinArray"), 0)
# Panel bolts (instanced)
for i, (y, z) in enumerate([(-2.0, 2.65), (-0.4, 2.65), (0.9, 2.35), (-1.9, 1.85), (1.6, 3.15)]):
    box(f"SM_Greeble_Bolt_{i}", (0.06, 0.08, 0.08), (0.81, y, z), M_CHROME, col=COL_GREEBLES, bevel=0.0, mirror=True)

# Lights
head = box("SM_Bike_Light_Head", (0.7, 0.08, 0.14), (0, -4.25, 2.35), M_GLOW, bevel=0.02)
head.rotation_euler = (math.radians(-20), 0, 0)
box("SM_Bike_Light_Tail", (0.6, 0.06, 0.08), (0, 3.62, 3.62), M_GLOW_RED, bevel=0.01)
box("SM_Bike_Light_TailStripe", (0.04, 1.4, 0.06), (0.44, 2.9, 3.98), M_GLOW, bevel=0.0, mirror=True)

# "H-01" decal on the tail (text -> mesh, so it exports)
bpy.ops.object.text_add(location=(0.53, 2.75, 3.72))
txt = bpy.context.active_object
txt.data.body = "H-01"
txt.data.size = 0.42
txt.data.extrude = 0.012
txt.data.align_x = "CENTER"
txt.rotation_euler = (math.radians(90), 0, math.radians(90))
bpy.ops.object.convert(target="MESH")
txt = bpy.context.active_object
txt.name = "SM_Bike_Decal_H01"
link(txt, COL_BIKE)
txt.data.materials.append(M_CHROME)

# ---- 4. Cables (hard-surface: curve + bevel) ----------------------------------------------------------
def cable(name, pts, radius, material):
    cu = bpy.data.curves.new(name, "CURVE")
    cu.dimensions = "3D"
    cu.bevel_depth = radius
    cu.bevel_resolution = 3
    sp = cu.splines.new("BEZIER")
    sp.bezier_points.add(len(pts) - 1)
    for bp, p in zip(sp.bezier_points, pts):
        bp.co = p
        bp.handle_left_type = bp.handle_right_type = "AUTO"
    obj = bpy.data.objects.new(name, cu)
    obj.data.materials.append(material)
    COL_BIKE.objects.link(obj)
    return obj

cables = []
for i in range(7):
    off = (i - 3) * 0.075
    red = i % 2 == 0
    pts = [
        (0.55 + off * 0.3, -0.2, 2.75 + off),
        (0.85 + off * 0.2, 0.7, 2.95 + off * 0.6),
        (0.75, 1.7 + i * 0.05, 3.05 - abs(off)),
        (0.6 + off * 0.4, 2.6 + i * 0.06, 2.65 + off * 0.5),
        (0.35 + off * 0.3, 3.05, 2.2 + off),
    ]
    cables.append(cable(f"SM_Bike_Cable_{i}", pts, 0.035 if red else 0.03, M_CABLE_R if red else M_CABLE_K))

# ---- 5. Stage, lights, camera (lookdev: neutral studio like the reference viewport) ----------------
bpy.ops.mesh.primitive_plane_add(size=80, location=(0, 0, 0))
floor = bpy.context.active_object
floor.name = "Stage_Floor"
link(floor, COL_STAGE)
floor.data.materials.append(mat("M_Stage", (0.18, 0.18, 0.19), rough=0.7))

world = bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.16, 0.165, 0.17, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.6

def area_light(name, loc, rot, energy, size, color=(1, 1, 1)):
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = energy
    ld.size = size
    ld.color = color
    lo = bpy.data.objects.new(name, ld)
    lo.location = loc
    lo.rotation_euler = rot
    COL_STAGE.objects.link(lo)

area_light("Key", (9, -6, 10), (math.radians(45), 0, math.radians(55)), 2200, 6)
area_light("Rim", (-8, 8, 7), (math.radians(60), 0, math.radians(-135)), 1600, 5, (0.75, 0.9, 1.0))
area_light("Fill", (6, 10, 3), (math.radians(80), 0, math.radians(150)), 500, 8)

cam_data = bpy.data.cameras.new("Cam")
cam_data.lens = 50
cam = bpy.data.objects.new("Cam", cam_data)
COL_STAGE.objects.link(cam)
scene.camera = cam

def aim(obj, target):
    d = Vector(target) - obj.location
    obj.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()

# ---- 6. Render ----------------------------------------------------------------------------------------
engines = [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines else ("BLENDER_EEVEE" if "BLENDER_EEVEE" in engines else "CYCLES")
if scene.render.engine == "CYCLES":
    scene.cycles.samples = 64
scene.render.resolution_x = 1600
scene.render.resolution_y = 900
scene.render.film_transparent = False
scene.view_settings.view_transform = "AgX" if "AgX" in [v.identifier for v in scene.view_settings.bl_rna.properties["view_transform"].enum_items] else "Filmic"

for tag, loc in (("34", (11.5, 8.5, 4.6)), ("side", (15.5, 0.2, 3.2))):
    cam.location = loc
    aim(cam, (0, 0.2, 2.2))
    scene.render.filepath = os.path.join(OUT_RENDERS, f"hover_bike_{tag}.png")
    bpy.ops.render.render(write_still=True)

# ---- 7. QA report (qa-review / validation-checklist) ------------------------------------------------
depsgraph = bpy.context.evaluated_depsgraph_get()
rows, total = [], 0
for obj in list(COL_BIKE.all_objects) + list(COL_GREEBLES.all_objects):
    if obj.type not in ("MESH", "CURVE"):
        continue
    ev = obj.evaluated_get(depsgraph)
    me = ev.to_mesh()
    tris = sum(len(p.vertices) - 2 for p in me.polygons)
    ev.to_mesh_clear()
    total += tris
    rows.append({"name": obj.name, "tris": tris, "material": obj.data.materials[0].name if obj.data.materials else None,
                 "scale_applied": all(abs(s - 1) < 1e-4 for s in obj.scale)})
min_z = min((obj.matrix_world @ Vector(c)).z for obj in COL_BIKE.all_objects if obj.type == "MESH" for c in obj.bound_box)
report = {
    "asset": "SM_Bike_H01",
    "skills_used": ["blender-director", "vehicle-artist", "hard-surface", "materials", "lookdev", "qa-review"],
    "engine": scene.render.engine,
    "triangles_total": total,
    "triangle_budget": TRI_BUDGET,
    "within_budget": total <= TRI_BUDGET,
    "objects": len(rows),
    "lowest_point_z": round(min_z, 3),
    "grounded": abs(min_z) < 0.05,
    "wheels_separate": all(n in bpy.data.objects for n in ("SM_Bike_Wheel_F", "SM_Bike_Wheel_R")),
    "materials": sorted({r["material"] for r in rows if r["material"]}),
    "unapplied_scale": [r["name"] for r in rows if not r["scale_applied"]],
    "heaviest": sorted(rows, key=lambda r: -r["tris"])[:6],
}
with open(os.path.join(HERE, "report.json"), "w") as f:
    json.dump(report, f, indent=2)

# ---- 8. Save + export (modifiers applied on export only) -------------------------------------------
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "hover_bike.blend"))
COL_STAGE.hide_viewport = True
for o in COL_STAGE.all_objects:
    o.select_set(False)
bpy.ops.object.select_all(action="DESELECT")
for o in list(COL_BIKE.all_objects) + list(COL_GREEBLES.all_objects):
    if o.type in ("MESH", "CURVE", "EMPTY"):
        o.select_set(True)
bpy.ops.export_scene.gltf(filepath=os.path.join(HERE, "hover_bike.glb"), use_selection=True, export_apply=True, export_yup=True)
print("BIKE_REPORT", json.dumps({k: report[k] for k in ("triangles_total", "within_budget", "objects", "grounded", "engine")}))
