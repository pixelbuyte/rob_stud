"""BLACKLINE / NIGHTSHIFT combat bike + rider armor plates (owner reference sheets 2026-12-02/03).

Built by following the installed skills (.claude/skills): blender-director -> vehicle-artist -> hard-surface
-> materials -> qa-review. Proportions are locked to the in-game part model (src/shared/Vehicles/BikeModel.luau)
so the mesh can replace it 1:1.

Run (headless):
  "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup \
      --python-exit-code 1 --python blackline/blender/vehicles/build_nightshift.py

Outputs (blackline/assets/vehicles/nightshift/): nightshift.blend, nightshift.glb, rider_armor.glb,
nightshift.rig.json (sockets), renders/*.png, report.json.
Contract (docs/blackline/ASSET_CONTRACT.md): 1 unit = 1 stud, Z up, front toward -Y, origin bottom-centre.
Game mapping: Blender (x, y, z) = game (x, -z, y)... i.e. game model-space front -Z is Blender -Y.
"""
import bpy, bmesh, math, os, json
from mathutils import Vector, Matrix

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", ".."))
OUT = os.path.join(ROOT, "blackline", "assets", "vehicles", "nightshift")
os.makedirs(os.path.join(OUT, "renders"), exist_ok=True)

# ---- proportions (locked; same numbers as BikeModel.luau) ------------------------------------------------
AXLE_Z = 1.55
WHEEL_R = 1.55
WHEEL_W = 0.95
FRONT_Y = -3.25
REAR_Y = 3.25
TRI_BUDGET = 25000  # Roblox hero vehicle

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene

def collection(name):
    c = bpy.data.collections.new(name)
    scene.collection.children.link(c)
    return c

COL_BIKE = collection("COL_Nightshift")
COL_ARMOR = collection("COL_RiderArmor")
COL_STAGE = collection("COL_Stage")

def mat(name, color, metal=0.0, rough=0.5, emit=None, strength=0.0, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Metallic"].default_value = metal
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*emit, 1)
        b.inputs["Emission Strength"].default_value = strength
    if alpha < 1:
        b.inputs["Alpha"].default_value = alpha
        m.blend_method = "BLEND" if hasattr(m, "blend_method") else None
    return m

# Sheet palette: graphite composite, brushed dark metal, flexible black padding, orange accent (restrained).
M_GRAPHITE = mat("M_Graphite_Composite", (0.030, 0.032, 0.036), metal=0.2, rough=0.55)
M_METAL = mat("M_Brushed_DarkMetal", (0.10, 0.105, 0.115), metal=0.9, rough=0.32)
M_PAD = mat("M_Black_Padding", (0.012, 0.012, 0.014), rough=0.9)
M_RUBBER = mat("M_Tyre", (0.015, 0.015, 0.017), rough=0.85)
M_ORANGE = mat("M_Orange_Accent", (1.0, 0.27, 0.03), emit=(1.0, 0.30, 0.04), strength=5.0)
M_GLASS = mat("M_Smoked_Canopy", (0.02, 0.025, 0.03), metal=0.0, rough=0.05, alpha=0.6)
M_HEAD = mat("M_Headlight", (1.0, 0.9, 0.75), emit=(1.0, 0.88, 0.72), strength=8.0)
M_TEAM = mat("M_TeamLight", (0.9, 0.9, 0.9), emit=(1.0, 1.0, 1.0), strength=4.0)  # recoloured per team in game

def shade(obj, bevel=0.05, segments=2, mirror=False):
    for p in obj.data.polygons:
        p.use_smooth = True
    if mirror:
        m = obj.modifiers.new("Mirror", "MIRROR")
        m.use_axis[0] = True
    if bevel:
        b = obj.modifiers.new("Bevel", "BEVEL")
        b.width = bevel
        b.segments = segments
        b.limit_method = "ANGLE"
        b.angle_limit = math.radians(35)
        b.harden_normals = True
    w = obj.modifiers.new("WeightedNormal", "WEIGHTED_NORMAL")
    w.keep_sharp = True
    return obj

def box(name, size, loc, material, col=COL_BIKE, bevel=0.05, mirror=False, taper=None, rot=None):
    """size/loc in Blender axes (X right, Y back(+)/front(-), Z up). taper keys act on top verts."""
    me = bpy.data.meshes.new(name)
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    t = taper or {}
    for v in bm.verts:
        v.co.x *= size[0]; v.co.y *= size[1]; v.co.z *= size[2]
        if v.co.z > 0:
            v.co.x *= t.get("top_x", 1)
            if v.co.y < 0:
                v.co.y += t.get("top_front", 0)
                v.co.z += t.get("dz_front", 0)
            else:
                v.co.y -= t.get("top_back", 0)
                v.co.z += t.get("dz_back", 0)
        else:
            v.co.x *= t.get("bot_x", 1)
            if v.co.y < 0:
                v.co.y += t.get("bot_front", 0)
    bm.to_mesh(me); bm.free()
    o = bpy.data.objects.new(name, me)
    o.location = loc
    if rot:
        o.rotation_euler = rot
    col.objects.link(o)
    o.data.materials.append(material)
    return shade(o, bevel=bevel, mirror=mirror)

def link_active(col):
    o = bpy.context.active_object
    for c in o.users_collection:
        c.objects.unlink(o)
    col.objects.link(o)
    return o

def cyl(name, r, depth, loc, material, axis="X", verts=40, col=COL_BIKE, bevel=0.02):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=depth, location=loc)
    o = link_active(col)
    o.name = name
    if axis == "X":
        o.rotation_euler = (0, math.radians(90), 0)
    elif axis == "Y":
        o.rotation_euler = (math.radians(90), 0, 0)
    o.data.materials.append(material)
    return shade(o, bevel=bevel)

def tube(name, major, minor, loc, material, sx=1.0, col=COL_BIKE, seg=64, ring=14):
    bpy.ops.mesh.primitive_torus_add(major_segments=seg, minor_segments=ring, major_radius=major, minor_radius=minor, location=loc)
    o = link_active(col)
    o.name = name
    o.rotation_euler = (0, math.radians(90), 0)
    o.scale = (1, 1, sx)  # local Z = world X after the Y rotation: width only
    o.data.materials.append(material)
    for p in o.data.polygons:
        p.use_smooth = True
    return o

def empty(name, loc, parent=None, col=COL_BIKE):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = "ARROWS"
    e.empty_display_size = 0.3
    e.location = loc
    col.objects.link(e)
    if parent:
        e.parent = parent
        e.matrix_parent_inverse = parent.matrix_world.inverted()
    return e

def parent_to(child, par):
    child.parent = par
    child.matrix_parent_inverse = par.matrix_world.inverted()

# ---- wheels: hubless, orange ring, separate objects (spin) -----------------------------------------------
def wheel(tag, y):
    root = bpy.data.objects.new(f"SM_Nightshift_Wheel_{tag}", None)
    root.empty_display_type = "CIRCLE"
    root.location = (0, y, AXLE_Z)
    COL_BIKE.objects.link(root)
    tyre = tube(f"SM_Nightshift_Wheel_{tag}_Tyre", WHEEL_R - 0.36, 0.36, (0, y, AXLE_Z), M_RUBBER, sx=1.3)
    rim = tube(f"SM_Nightshift_Wheel_{tag}_Rim", WHEEL_R - 0.78, 0.13, (0, y, AXLE_Z), M_METAL, sx=3.2, ring=10)
    ring_l = tube(f"SM_Nightshift_Light_Ring_{tag}_L", WHEEL_R - 0.62, 0.035, (-0.4, y, AXLE_Z), M_ORANGE, seg=96, ring=6)
    ring_r = tube(f"SM_Nightshift_Light_Ring_{tag}_R", WHEEL_R - 0.62, 0.035, (0.4, y, AXLE_Z), M_ORANGE, seg=96, ring=6)
    # inner gear teeth (hubless motor ring), one instanced tooth radially arrayed
    tooth = box(f"SM_Nightshift_Wheel_{tag}_Tooth", (0.55, 0.08, 0.14), (0, y, AXLE_Z), M_METAL, bevel=0.0)
    tooth.data.transform(Matrix.Translation((0, 0, WHEEL_R - 0.98)))
    pivot = bpy.data.objects.new(f"Pivot_Teeth_{tag}", None)
    pivot.location = (0, y, AXLE_Z)
    pivot.rotation_euler = (math.radians(360 / 36), 0, 0)
    COL_BIKE.objects.link(pivot)
    arr = tooth.modifiers.new("Radial", "ARRAY")
    arr.count = 36
    arr.use_relative_offset = False
    arr.use_object_offset = True
    arr.offset_object = pivot
    tooth.modifiers.move(tooth.modifiers.find("Radial"), 0)
    for o in (tyre, rim, ring_l, ring_r, tooth, pivot):
        parent_to(o, root)
    return root

wheel("F", FRONT_Y)
wheel("R", REAR_Y)

# ---- body (centreline mirror) ---------------------------------------------------------------------------
body = []
body.append(box("SM_Nightshift_Body_Belly", (1.0, 5.6, 0.5), (0, 0, 1.15), M_PAD, bevel=0.05, taper={"bot_x": 0.8}))
body.append(box("SM_Nightshift_Body_HullMid", (1.55, 3.2, 1.25), (0, -0.4, 2.45), M_GRAPHITE, bevel=0.07, taper={"top_x": 0.82}))
# Long low fairing sweeping down toward the front wheel (sheet panel 02/07 silhouette).
body.append(box("SM_Nightshift_Body_Fairing", (1.5, 3.0, 1.25), (0, -3.0, 2.35), M_GRAPHITE, bevel=0.07,
                taper={"top_x": 0.6, "top_front": 1.5, "dz_front": -0.55, "bot_x": 0.85, "bot_front": 0.6}))
body.append(box("SM_Nightshift_Body_FairingLow", (1.3, 1.7, 0.7), (0, -2.75, 1.55), M_METAL, bevel=0.04, taper={"top_front": 0.4}))
body.append(box("SM_Nightshift_Body_Tank", (1.3, 2.0, 0.55), (0, -0.7, 3.3), M_METAL, bevel=0.08, taper={"top_x": 0.75, "top_front": 0.3}))
for i, (y, z, sy, sz) in enumerate([(-0.9, 2.3, 2.6, 1.05), (0.9, 2.0, 1.4, 0.8)]):
    body.append(box(f"SM_Nightshift_Body_SidePanel_{i}", (0.14, sy, sz), (0.84, y, z), M_METAL, bevel=0.03, mirror=True, taper={"top_front": 0.35}))
body.append(box("SM_Nightshift_Body_Swingarm", (0.22, 3.2, 0.42), (0.62, 1.75, 1.6), M_PAD, bevel=0.04, mirror=True, taper={"top_back": 0.6}))
body.append(box("SM_Nightshift_Body_Fork", (0.22, 2.3, 0.4), (0.62, -2.55, 2.15), M_PAD, bevel=0.03, mirror=True, rot=(math.radians(-30), 0, 0)))
body.append(box("SM_Nightshift_Body_Engine", (1.25, 1.1, 1.1), (0, 1.0, 1.85), M_METAL, bevel=0.05))
for k in range(4):
    body.append(cyl(f"SM_Nightshift_Body_Pipe_{k}", 0.06, 1.9, (0.45 + k * 0.07, 1.6, 2.2 + k * 0.08), M_METAL, axis="Y", verts=12, bevel=0.0))
body.append(box("SM_Nightshift_Body_Tail", (1.1, 2.0, 0.55), (0, 2.75, 3.35), M_GRAPHITE, bevel=0.06,
                taper={"top_x": 0.7, "top_back": 0.35, "dz_back": 0.1, "bot_x": 0.8}, rot=(math.radians(6), 0, 0)))
body.append(box("SM_Nightshift_Body_Handlebar", (2.1, 0.16, 0.16), (0, -1.15, 3.7), M_PAD, bevel=0.03))
# Orange accents: restrained lines along the fairing edge, vents, tail stripe.
accents = []
accents.append(box("SM_Nightshift_Light_Accent", (0.05, 3.4, 0.1), (0.92, -0.8, 2.95), M_ORANGE, bevel=0.0, mirror=True))
for k in range(4):
    accents.append(box(f"SM_Nightshift_Light_Vent_{k}", (0.05, 0.75, 0.07), (0.92, 0.55, 1.75 + k * 0.16), M_ORANGE, bevel=0.0, mirror=True))
accents.append(box("SM_Nightshift_Light_TailStripe", (1.12, 1.2, 0.05), (0, 2.55, 3.66), M_ORANGE, bevel=0.0))
canopy = box("SM_Nightshift_Glass_Canopy", (1.15, 2.1, 0.1), (0, -2.1, 3.55), M_GLASS, bevel=0.03, taper={"top_x": 0.7, "top_front": 0.5},
             rot=(math.radians(-22), 0, 0))
seat = box("SM_Nightshift_Body_Seat", (1.15, 1.7, 0.35), (0, 1.05, 3.05), M_PAD, bevel=0.1, taper={"top_x": 0.85})
head = box("SM_Nightshift_Light_Head", (0.7, 0.08, 0.12), (0, -4.25, 2.15), M_HEAD, bevel=0.0)
tail_light = box("SM_Nightshift_Light_Tail", (0.7, 0.06, 0.12), (0, 3.78, 3.35), M_TEAM, bevel=0.0)

# ---- side gun pods (combat kit sheet): separate objects with Muzzle sockets ------------------------------
pods = {}
for side in (-1, 1):
    tag = "R" if side > 0 else "L"
    pod = box(f"SM_Nightshift_Pod_{tag}", (0.72, 1.5, 0.62), (side * 1.28, -0.6, 1.95), M_GRAPHITE, bevel=0.06,
              taper={"top_x": 0.85, "top_front": 0.15})
    plate = box(f"SM_Nightshift_Pod_{tag}_Plate", (0.08, 0.9, 0.5), (side * 1.66, -0.5, 1.95), M_METAL, bevel=0.02)
    lens = box(f"SM_Nightshift_Pod_{tag}_Lens", (0.4, 0.06, 0.3), (side * 1.28, -1.37, 1.95), M_ORANGE, bevel=0.0)
    stripe = box(f"SM_Nightshift_Pod_{tag}_Stripe", (0.06, 1.1, 0.08), (side * 1.65, -0.6, 2.13), M_ORANGE, bevel=0.0)
    barrel = cyl(f"SM_Nightshift_Pod_{tag}_Barrel", 0.09, 0.5, (side * 1.28, -1.6, 1.8), M_METAL, axis="Y", verts=16)
    for o in (plate, lens, stripe, barrel):
        parent_to(o, pod)
    empty(f"Socket_Muzzle_{tag}", (side * 1.28, -1.9, 1.8), parent=pod)
    pods[tag] = pod
empty("Socket_Seat", (0, 1.05, 3.25))

# ---- rider armor plates (rider armor sheet), modelled around an R15-size proxy for fit checks -------------
def plate(name, size, loc):
    p = box(f"SM_RiderArmor_{name}", size, loc, M_GRAPHITE, col=COL_ARMOR, bevel=0.06, taper={"top_x": 0.8, "bot_x": 0.85})
    face = box(f"SM_RiderArmor_{name}_Face", (size[0] * 0.78, size[1] * 0.45, size[2] * 0.7), (loc[0], loc[1] - size[1] * 0.45, loc[2]), M_METAL, col=COL_ARMOR, bevel=0.03)
    accent = box(f"SM_RiderArmor_{name}_Accent", (size[0] * 0.5, 0.05, 0.07), (loc[0], loc[1] - size[1] * 0.75, loc[2] + size[2] * 0.25), M_ORANGE, col=COL_ARMOR, bevel=0.0)
    parent_to(face, p)
    parent_to(accent, p)
    return p

armor = [
    plate("Chest", (1.25, 0.22, 0.75), (0, -0.62, 4.0)),
    plate("Thigh_L", (0.72, 0.24, 0.9), (-0.5, -0.55, 2.35)),
    plate("Thigh_R", (0.72, 0.24, 0.9), (0.5, -0.55, 2.35)),
    plate("Shin_L", (0.66, 0.24, 0.8), (-0.5, -0.5, 1.05)),
    plate("Shin_R", (0.66, 0.24, 0.8), (0.5, -0.5, 1.05)),
]
for a in armor:
    a.location.x += 4.5  # stand the armor set beside the bike for the turnaround render

# ---- stage + render (lookdev: studio like the sheet) -----------------------------------------------------
bpy.ops.mesh.primitive_plane_add(size=80)
floor = link_active(COL_STAGE)
floor.data.materials.append(mat("M_Stage", (0.75, 0.74, 0.72), rough=0.6))
world = bpy.data.worlds.new("World")
scene.world = world
world.use_nodes = True
world.node_tree.nodes["Background"].inputs[0].default_value = (0.8, 0.8, 0.8, 1)
world.node_tree.nodes["Background"].inputs[1].default_value = 0.5

def light(name, loc, rot, energy, size):
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = energy
    ld.size = size
    lo = bpy.data.objects.new(name, ld)
    lo.location = loc
    lo.rotation_euler = rot
    COL_STAGE.objects.link(lo)

light("Key", (9, -7, 10), (math.radians(45), 0, math.radians(50)), 2600, 7)
light("Rim", (-8, 8, 7), (math.radians(60), 0, math.radians(-135)), 1500, 5)
light("Fill", (-6, -9, 4), (math.radians(75), 0, math.radians(-40)), 700, 9)
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
cam.data.lens = 50
COL_STAGE.objects.link(cam)
scene.camera = cam
engines = [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines else ("BLENDER_EEVEE" if "BLENDER_EEVEE" in engines else "CYCLES")
scene.render.resolution_x, scene.render.resolution_y = 1600, 900

def shoot(tag, loc, target, hide_armor=False):
    COL_ARMOR.hide_render = hide_armor
    cam.location = loc
    cam.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    scene.render.filepath = os.path.join(OUT, "renders", f"nightshift_{tag}.png")
    bpy.ops.render.render(write_still=True)

shoot("34_front", (11.0, -10.5, 5.0), (0.6, -0.3, 2.0), hide_armor=True)
shoot("side", (16.0, 0.0, 3.0), (0, 0, 2.0), hide_armor=True)
shoot("armor_set", (12.0, -9.0, 4.5), (2.4, 0, 2.3))

# ---- QA report (qa-review / validation-checklist) --------------------------------------------------------
dg = bpy.context.evaluated_depsgraph_get()
def tris_of(objs):
    total, rows = 0, []
    for o in objs:
        if o.type != "MESH":
            continue
        me = o.evaluated_get(dg).to_mesh()
        t = sum(len(p.vertices) - 2 for p in me.polygons)
        o.evaluated_get(dg).to_mesh_clear()
        total += t
        rows.append((o.name, t))
    return total, rows
bike_tris, bike_rows = tris_of(COL_BIKE.all_objects)
armor_tris, _ = tris_of(COL_ARMOR.all_objects)
low = min((o.matrix_world @ Vector(c)).z for o in COL_BIKE.all_objects if o.type == "MESH" for c in o.bound_box)
report = {
    "asset": "nightshift",
    "skills": ["blender-director", "vehicle-artist", "hard-surface", "materials", "lookdev", "qa-review"],
    "bike_triangles": bike_tris, "armor_triangles": armor_tris, "budget": TRI_BUDGET,
    "within_budget": bike_tris <= TRI_BUDGET,
    "grounded": abs(low) < 0.05, "lowest_z": round(low, 3),
    "separate_systems": {k: k in bpy.data.objects for k in ("SM_Nightshift_Wheel_F", "SM_Nightshift_Wheel_R", "SM_Nightshift_Pod_L", "SM_Nightshift_Pod_R", "SM_Nightshift_Glass_Canopy", "SM_Nightshift_Light_Tail")},
    "materials": sorted({m.name for m in bpy.data.materials if m.users and not m.name.startswith("M_Stage")}),
    "heaviest": sorted(bike_rows, key=lambda r: -r[1])[:6],
}
with open(os.path.join(OUT, "report.json"), "w") as f:
    json.dump(report, f, indent=2)
rig = {"id": "nightshift", "units": "studs", "up": "Z", "front": "-Y",
       "sockets": {n.replace("Socket_", ""): list(bpy.data.objects[n].matrix_world.translation) for n in bpy.data.objects.keys() if n.startswith("Socket_")}}
with open(os.path.join(OUT, "nightshift.rig.json"), "w") as f:
    json.dump(rig, f, indent=2)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "nightshift.blend"))
def export(col, path):
    bpy.ops.object.select_all(action="DESELECT")
    for o in col.all_objects:
        o.select_set(True)
    bpy.ops.export_scene.gltf(filepath=path, use_selection=True, export_apply=True, export_yup=True)
for a in armor:
    a.location.x -= 4.5
export(COL_BIKE, os.path.join(OUT, "nightshift.glb"))
export(COL_ARMOR, os.path.join(OUT, "rider_armor.glb"))
print("NIGHTSHIFT_REPORT", json.dumps({k: report[k] for k in ("bike_triangles", "armor_triangles", "within_budget", "grounded")}))
