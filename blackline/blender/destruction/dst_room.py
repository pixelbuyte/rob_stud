"""test_room_shell: the 40 x 40 x 11 interactive test room (floor, ceiling, walls with openings for the modules).

Openings (interior faces at +-20, walls 1 stud thick, centred on +-20.5):
  north  8 x 11 slot for wall_concrete at x = 0
  east   6 x 4 slot for window_glass, sill at z = 3
  west   4.6 x 7.8 slot for door_wood (frame outer size)
  south  6 x 8 open entrance (from the spawn side)
"slots" in rig.json say which module goes where (Blender space, rotation about Z in degrees); EnvDev.luau builds the
room from them. Shell parts use tiling textures (one material per part); everything else is gameplay-free dressing.
"""
import math
import random
from pathlib import Path

import bpy
from mathutils import Matrix, Vector

import dst_lib as L

ID = "test_room_shell"
SEED = 9001
R = 20.0     # interior half-size
T = 1.0      # wall thickness
H = 11.0     # storey height (floor to ceiling)

SLOTS = [
    dict(name="BreachWall", kit="wall_concrete", position=[0, R + T / 2, 0], rotationZ=0),
    dict(name="Window", kit="window_glass", position=[R + T / 2, 0, 3.0], rotationZ=-90),
    dict(name="Door", kit="door_wood", position=[-(R + T / 2), 0, 0], rotationZ=90),
    dict(name="LightSwitch", kit="light_switch", position=[-R, 3.6, 4.0], rotationZ=90,
         attributes=dict(Circuit="TestRoom")),
    dict(name="LampA", kit="ceiling_lamp", position=[0, 7, H], rotationZ=0, attributes=dict(Circuit="TestRoom")),
    dict(name="LampB", kit="ceiling_lamp", position=[0, -7, H], rotationZ=0, attributes=dict(Circuit="TestRoom")),
    dict(name="Desk", kit="desk_office", position=[-12, 17, 0], rotationZ=0),
    dict(name="Chair", kit="office_chair", position=[-12, 13.6, 0], rotationZ=180),
    dict(name="CrateA", kit="crate_wood", position=[12, 13, 0], rotationZ=0),
    dict(name="CrateB", kit="crate_wood", position=[15.6, 12.4, 0], rotationZ=14),
    dict(name="CrateC", kit="crate_wood", position=[13.5, -11, 0], rotationZ=-8),
]
# Studio-part fixtures EnvDev adds (no Blender module yet): alarm button + beacon, emergency light
# aliases the Phase B converter reads: module, rotation (deg about Z), group
for _s in SLOTS:
    _s["module"] = _s["kit"]
    _s["rotation"] = _s["rotationZ"]
    _s["group"] = "TestRoom"
FIXTURES = [
    dict(name="AlarmButton", kind="alarm_button", position=[-R, -4.0, 4.0], rotationZ=90),
    dict(name="AlarmBeacon", kind="alarm_beacon", position=[-R, -6.5, 8.6], rotationZ=90),
    dict(name="EmergencyLight", kind="emergency_light", position=[0, -R, 9.2], rotationZ=0),
]


def wall_pieces():
    """(centre, size) boxes for the four walls with their openings."""
    o = R + T / 2
    pieces = []
    # north: slot x in [-4, 4]
    pieces += [((-(R + T + 4) / 2, o, H / 2), (R + T - 4, T, H)), (((R + T + 4) / 2, o, H / 2), (R + T - 4, T, H))]
    # south: entrance x in [-3, 3], z in [0, 8]
    pieces += [((-(R + T + 3) / 2, -o, H / 2), (R + T - 3, T, H)), (((R + T + 3) / 2, -o, H / 2), (R + T - 3, T, H)),
               ((0, -o, (8 + H) / 2), (6, T, H - 8))]
    # east: window y in [-3, 3], z in [3, 7]
    pieces += [((o, -(R + 3) / 2, H / 2), (T, R - 3, H)), ((o, (R + 3) / 2, H / 2), (T, R - 3, H)),
               ((o, 0, 1.5), (T, 6, 3)), ((o, 0, (7 + H) / 2), (T, 6, H - 7))]
    # west: door y in [-2.3, 2.3], z in [0, 7.8]
    pieces += [((-o, -(R + 2.3) / 2, H / 2), (T, R - 2.3, H)), ((-o, (R + 2.3) / 2, H / 2), (T, R - 2.3, H)),
               ((-o, 0, (7.8 + H) / 2), (T, 4.6, H - 7.8))]
    return pieces


def tile_atlas(name, gen, studs, size=512):
    A = L.Atlas(name, size, seed=SEED + len(name))
    A.region("t", (0.0, 0.0, 1.0, 1.0), gen, mode="tile", studs=studs)
    return A


def build():
    walls_a = tile_atlas("test_room_walls", L.gen_block(base="#8F8E89", mortar="#A9A79F", bw=1.15, bh=0.575,
                                                       studs=4.6), 4.6)
    floor_a = tile_atlas("test_room_floor", L.gen_floor("#5E5D59"), 10.0, 1024)
    ceil_a = tile_atlas("test_room_ceiling", L.gen_concrete(base="#4A4A48", streaks=0.6, stain=0.5), 8.0)
    trim_a = tile_atlas("test_room_trim", L.gen_metal(base="#3B3E43", rust=0.15, rough=0.55), 2.0)
    mod = L.Module(ID, "Interactive Test Room Shell", "shell", "concrete", walls_a, "env_interaction_test_room.png",
                   SEED)
    mats = {}
    for key, A in (("walls", walls_a), ("floor", floor_a), ("ceiling", ceil_a), ("trim", trim_a)):
        paths = A.paint(mod.out / "textures")
        mats[key] = L.make_material(f"M_{ID}_{key}", paths)
    mats["marking"] = L.make_material(f"M_{ID}_marking", None, flat=("#E0A81E", 0.6, 0.0))

    g = L.Geo({"t": 0})
    for c, s in wall_pieces():
        g.cbox(c, s, "t")
    mod.add_part("Shell_Walls", g, material=mats["walls"], atlas=walls_a)
    g = L.Geo({"t": 0})
    g.cbox((0, 0, -0.5), (2 * (R + T), 2 * (R + T), 1.0), "t")
    mod.add_part("Shell_Floor", g, material=mats["floor"], atlas=floor_a)
    g = L.Geo({"t": 0})
    g.cbox((0, 0, H + 0.5), (2 * (R + T), 2 * (R + T), 1.0), "t")
    mod.add_part("Shell_Ceiling", g, material=mats["ceiling"], atlas=ceil_a)
    g = L.Geo({"t": 0})
    for x in (-10, 0, 10):
        g.cbox((x, 0, H - 0.4), (0.5, 2 * R, 0.8), "t")
        g.cbox((x, 0, H - 0.78), (1.0, 2 * R, 0.06), "t")
    g.cyl((R - 0.4, -R + 0.5, 9.6), (R - 0.4, R - 0.5, 9.6), 0.2, 8, "t")
    g.cyl((R - 0.75, -R + 0.5, 9.6), (R - 0.75, R - 0.5, 9.6), 0.12, 8, "t")
    g.cyl((-R + 0.3, -R + 0.5, 9.2), (-R + 0.3, R - 0.5, 9.2), 0.1, 6, "t")
    g.cyl((-R + 0.5, R - 0.4, 10.2), (R - 0.5, R - 0.4, 10.2), 0.15, 8, "t")  # high enough to clear the breach
    mod.add_part("Shell_Trim", g, material=mats["trim"], atlas=trim_a)
    g = L.Geo({"t": 0})
    for y in (R - 2.2, R - 1.7):  # hazard lines in front of the breach wall
        g.cbox((0, y, 0.01), (9.0, 0.22, 0.02), "t")
    g.cbox((0, -R + 2.0, 0.01), (7.0, 0.22, 0.02), "t")
    mod.add_part("Shell_Markings", g, material=mats["marking"], atlas=trim_a, textured=False)

    boxes = [L.box((0, 0, -0.5), (2 * (R + T), 2 * (R + T), 1.0), material="Concrete"),
             L.box((0, 0, H + 0.5), (2 * (R + T), 2 * (R + T), 1.0), material="Concrete")]
    boxes += [L.box(c, s, material="Concrete") for c, s in wall_pieces()]
    parts = ["Shell_Walls", "Shell_Floor", "Shell_Ceiling", "Shell_Trim", "Shell_Markings"]
    mod.add_state("State0_Default", "Default", parts, 0, boxes, effect="none")
    mod.socket("Center", (0, 0, 0))
    mod.socket("PlayerStart", (0, -R + 4, 0))
    mod.extra.update(dict(size=[2 * (R + T), 2 * (R + T), H + 1], interior=[2 * R, 2 * R, H], slots=SLOTS,
                          fixtures=FIXTURES,
                          protected=[L.box((0, -R + 4, 4), (12, 8, 8), material="ForceField")],
                          note="the shell is structural: never tag it destructible"))
    return mod


# ----------------------------------------------------------------------------------------------------------------------
def import_module(stage, kit, keep, M, extra=None):
    """Import a module GLB into the stage scene, keep only `keep` objects, transform them by M (and extra[name])."""
    glb = L.OUT_ROOT / kit / f"{kit}.glb"
    if not glb.exists():
        L.log(f"room render: {glb.name} missing, skipped")
        return []
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(glb))
    new = [o for o in bpy.data.objects if o not in before]
    out = []
    for o in new:
        base = o.name.split(".")[0]
        for c in list(o.users_collection):
            c.objects.unlink(o)
        if o.type != "MESH" or base not in keep:
            bpy.data.objects.remove(o, do_unlink=True)
            continue
        stage.coll.objects.link(o)
        Mx = extra.get(base) if extra else None
        o.matrix_world = M @ (Mx if Mx is not None else Matrix.Identity(4)) @ o.matrix_world
        o.name = f"QC_{kit}_{base}"
        out.append(o)
    return out


def slot_matrix(slot):
    return Matrix.Translation(Vector(slot["position"])) @ Matrix.Rotation(math.radians(slot["rotationZ"]), 4, "Z")


def render(mod):
    st = L.Stage(mod)
    st.world("#20232A", 0.25)
    for name in ("Shell_Walls", "Shell_Floor", "Shell_Ceiling", "Shell_Trim", "Shell_Markings"):
        st.place(name)
    # daylight through the breach / window / entrance and two soft fill panels under the ceiling
    st.light("Sun_N", (2, 40, 14), 9000, 14, "#DCE6FF", (0, 0, 2))
    st.light("Sun_E", (40, 0, 9), 5000, 8, "#DCE6FF", (0, 0, 2))
    st.light("Fill_A", (0, 7, 9.6), 2600, 4.0, "#EEF4FF", (0, 7, 0))
    st.light("Fill_B", (0, -7, 9.6), 2600, 4.0, "#EEF4FF", (0, -7, 0))
    st.light("Alarm", (-19.3, -6.5, 8.6), 180, 0.6, "#FF2A1A", (0, -6.5, 4))
    slots = {s["name"]: s for s in SLOTS}
    hinge = Vector((1.98, 0, 0))
    door_open = Matrix.Translation(hinge) @ Matrix.Rotation(math.radians(-70), 4, "Z") @ Matrix.Translation(-hinge)
    tipped = Matrix.Translation((0, 0, 0.95)) @ Matrix.Rotation(math.radians(82), 4, "Y")
    # scene A: the reference moment (breached wall, shattered glass, open door, tipped chair, broken crate + lamp)
    picks = {
        "BreachWall": (["State3_Breached"], None),
        "Window": (["Frame", "State2_Shattered"], None),
        "Door": (["Frame", "State0_Intact"], {"State0_Intact": door_open}),
        "LightSwitch": (["Plate", "Toggle"], None),
        "LampA": (["State0_Intact", "Tube"], None),
        "LampB": (["State1_Broken"], None),
        "Desk": (["State1_Broken"], None),
        "Chair": (["State0_Intact"], {"State0_Intact": tipped}),
        "CrateA": (["State0_Intact"], None),
        "CrateB": (["State1_Broken"], None),
        "CrateC": (["State0_Intact"], None),
    }
    for name, (keep, extra) in picks.items():
        s = slots[name]
        import_module(st, s["kit"], keep, slot_matrix(s), extra)
    cam = st.label_cam("Cam_Room", (14, -17, 5.2), (-2, 6, 3.6), lens=20)
    st.render(cam, "01_room_reacted.png")
    cam = st.label_cam("Cam_Breach", (2.5, 4, 4.8), (0, 24, 3.6), lens=24)
    st.render(cam, "02_room_breach_view.png")
    # top orthographic with the shell collision (ceiling boxes skipped so the plan reads)
    st.collision([b for b in mod.states[0]["collision"] if 0 < b["center"][2] < H])  # walls only (floor z-fights)
    for o in list(st.coll.objects):
        if o.name.startswith("QC_Shell_Ceiling") or o.name.startswith("QC_Shell_Trim"):
            o.hide_render = True
    cam = st.label_cam("Cam_Top", (0, 0, 60), (0, 0, 0), ortho=46)
    st.render(cam, "03_plan_collision.png")
    st.dispose()
