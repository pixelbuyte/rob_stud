"""BLACKLINE melee power animations - shared library (Blender 5.2, headless).

One blocky R15 rig, built from the Roblox joint table (r15_dims.json when present, else the standard R15 block
numbers below), animated through IK controls and baked to a named FK Action per power, then exported as data the game
plays by setting Motor6D.Transform (no animation upload).

Axes. 1 Blender unit = 1 stud, Z up, the character faces -Y, its right-hand side is -X (the asset contract).
Roblox (x, y, z) = Blender (-x, z, y); the matrix M below maps one to the other both ways (it is its own inverse).

Rig. One bone per R15 part, named after the part (LowerTorso, RightUpperArm, ...). A bone's head is the pivot of the
Motor6D that moves that part (Root, Waist, RightShoulder, ...). The parts are boxes parented to their bones. The
HumanoidRootPart bone never moves: the game moves the root, the animation moves everything under it.

Controls (empties, keyed per pose): CTL_Foot.L / .R (ankle position, foot orientation), CTL_Grip.R (the weapon: its
origin is the weapon's Grip socket, its rotation the weapon's, which the right hand copies), CTL_Hand.L (left wrist),
the knee and elbow poles, and the torso bones keyed directly (LowerTorso location + rotation, UpperTorso and Head
rotation). The legs and arms are two-bone IK chains.

Export (<power>.anim.json, Roblox axes and studs):
  joints   per sample, per Motor6D name: [px, py, pz, qx, qy, qz, qw] = Motor6D.Transform
           (Part1 = Part0 * C0 * Transform * C1:Inverse())
  weapon   per sample: the weapon Grip relative to UpperTorso, [px, py, pz, qx, qy, qz, qw] (for BlacklineHold)
  parts    per sample, weapon sub-part offsets (the baton's telescoping Shaft_Inner)
  fp       per sample: the weapon Grip in camera space for the first-person viewmodel, before Config.Viewmodel.Scale,
           plus the left hand target
  cues     Windup / Impact or Launch / Recover in seconds; the impact time equals Powers.windup
"""

import json
import math
import sys
from pathlib import Path

import bmesh
import bpy
from mathutils import Euler, Matrix, Quaternion, Vector

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
ASSETS = REPO / "blackline" / "assets"
OUT = ASSETS / "anim"
FPS = 30
STUDS_PER_M = 3.57
M3 = Matrix(((-1.0, 0.0, 0.0), (0.0, 0.0, 1.0), (0.0, 1.0, 0.0)))   # Blender <-> Roblox (self-inverse)
M4 = M3.to_4x4()


def log(msg):
    print(f"[anim] {msg}", flush=True)


def r2b(v):
    return Vector((-v[0], v[2], v[1]))


def b2r(v):
    return [-v[0], v[2], v[1]]


def to_roblox(mat):
    """A Blender-space 4x4 transform as the same transform in Roblox space."""
    return M4 @ mat @ M4


def cf_list(mat):
    """Roblox-space 4x4 -> [px, py, pz, qx, qy, qz, qw] (CFrame.new(x, y, z, qX, qY, qZ, qW))."""
    t = mat.to_translation()
    q = mat.to_quaternion()
    if q.w < 0:
        q.negate()
    return [round(t.x, 4), round(t.y, 4), round(t.z, 4), round(q.x, 5), round(q.y, 5), round(q.z, 5), round(q.w, 5)]


# ======================================================================================================================
# R15 joint table (Roblox space). Standard R15 block; replaced by blackline/assets/anim/r15_dims.json when it exists
# (main session dumps it from a default R15 in Studio).
# ======================================================================================================================
DEFAULT_PARTS = {
    "HumanoidRootPart": (2.0, 2.0, 1.0),
    "LowerTorso": (2.0, 0.4, 1.0), "UpperTorso": (2.0, 1.6, 1.0), "Head": (1.2, 1.2, 1.2),
    "LeftUpperArm": (1.0, 1.169, 1.0), "LeftLowerArm": (1.0, 1.052, 1.0), "LeftHand": (1.0, 0.3, 1.0),
    "RightUpperArm": (1.0, 1.169, 1.0), "RightLowerArm": (1.0, 1.052, 1.0), "RightHand": (1.0, 0.3, 1.0),
    "LeftUpperLeg": (1.0, 1.217, 1.0), "LeftLowerLeg": (1.0, 1.193, 1.0), "LeftFoot": (1.0, 0.3, 1.0),
    "RightUpperLeg": (1.0, 1.217, 1.0), "RightLowerLeg": (1.0, 1.193, 1.0), "RightFoot": (1.0, 0.3, 1.0),
}
# (Motor6D name, Part0, Part1, C0 position, C1 position); every C0 / C1 rotation is identity on the R15 block rig
DEFAULT_JOINTS = [
    ("Root", "HumanoidRootPart", "LowerTorso", (0, -1.0, 0), (0, -0.2, 0)),
    ("Waist", "LowerTorso", "UpperTorso", (0, 0.2, 0), (0, -0.8, 0)),
    ("Neck", "UpperTorso", "Head", (0, 0.8, 0), (0, -0.5, 0)),
    ("LeftShoulder", "UpperTorso", "LeftUpperArm", (-1.0, 0.563, 0), (0.5, 0.394, 0)),
    ("LeftElbow", "LeftUpperArm", "LeftLowerArm", (0, -0.334, 0), (0, 0.259, 0)),
    ("LeftWrist", "LeftLowerArm", "LeftHand", (0, -0.501, 0), (0, 0.125, 0)),
    ("RightShoulder", "UpperTorso", "RightUpperArm", (1.0, 0.563, 0), (-0.5, 0.394, 0)),
    ("RightElbow", "RightUpperArm", "RightLowerArm", (0, -0.334, 0), (0, 0.259, 0)),
    ("RightWrist", "RightLowerArm", "RightHand", (0, -0.501, 0), (0, 0.125, 0)),
    ("LeftHip", "LowerTorso", "LeftUpperLeg", (-0.5, -0.2, 0), (0, 0.42, 0)),
    ("LeftKnee", "LeftUpperLeg", "LeftLowerLeg", (0, -0.414, 0), (0, 0.294, 0)),
    ("LeftAnkle", "LeftLowerLeg", "LeftFoot", (0, -0.547, 0), (0, 0.101, 0)),
    ("RightHip", "LowerTorso", "RightUpperLeg", (0.5, -0.2, 0), (0, 0.42, 0)),
    ("RightKnee", "RightUpperLeg", "RightLowerLeg", (0, -0.414, 0), (0, 0.294, 0)),
    ("RightAnkle", "RightLowerLeg", "RightFoot", (0, -0.547, 0), (0, 0.101, 0)),
]
# Where the weapon's Grip socket sits on the right hand (Roblox, relative to the RightHand centre). Standard R15:
# RightGripAttachment at (0, -0.15, 0); the fist closes a little above that.
DEFAULT_GRIP = (0.0, -0.1, 0.0)
# The tail of each limb chain: the joint whose pivot ends that bone (for the IK chains)
TAIL_JOINT = {"LowerTorso": "Waist", "UpperTorso": "Neck", "LeftUpperArm": "LeftElbow", "LeftLowerArm": "LeftWrist",
              "RightUpperArm": "RightElbow", "RightLowerArm": "RightWrist", "LeftUpperLeg": "LeftKnee",
              "LeftLowerLeg": "LeftAnkle", "RightUpperLeg": "RightKnee", "RightLowerLeg": "RightAnkle"}


class R15:
    """The rest pose in Roblox and Blender space, computed from the joint table."""

    def __init__(self):
        dims_path = OUT / "r15_dims.json"
        self.source = "standard R15 block (no r15_dims.json yet)"
        parts, joints, grip = dict(DEFAULT_PARTS), list(DEFAULT_JOINTS), DEFAULT_GRIP
        hip_height = None
        if dims_path.exists():
            # Studio dump (main session): parts {name: {size, posFromRoot}}, motors {name: {part0, part1, c0: {pos},
            # c1: {pos}}}, hipHeight, rightGripAttachment {pos}; every rig attachment has identity rotation
            d = json.loads(dims_path.read_text(encoding="utf-8"))
            for k, v in d.get("parts", {}).items():
                if k in parts:
                    parts[k] = tuple(v["size"] if isinstance(v, dict) else v)
            motors = d.get("motors", {})
            joints = [(n, p0, p1, tuple(motors[n]["c0"]["pos"]), tuple(motors[n]["c1"]["pos"])) if n in motors
                      else (n, p0, p1, c0, c1) for n, p0, p1, c0, c1 in joints]
            if "rightGripAttachment" in d:
                grip = tuple(d["rightGripAttachment"]["pos"])
            hip_height = d.get("hipHeight")
            self.source = "r15_dims.json (Studio dump of the bots' default R15)"
        self.parts, self.joints, self.grip = parts, joints, grip
        self.joint_of = {p1: (n, p0, Vector(c0), Vector(c1)) for n, p0, p1, c0, c1 in joints}
        # rest centres, Roblox space. The Humanoid holds the root's centre at HipHeight + half the root's height above
        # the floor; without a HipHeight, the feet's soles are put on y = 0.
        centre = {"HumanoidRootPart": Vector((0, 0, 0))}
        for n, p0, p1, c0, c1 in joints:
            centre[p1] = centre[p0] + Vector(c0) - Vector(c1)
        sole = min(centre[f].y - parts[f][1] / 2 for f in ("LeftFoot", "RightFoot"))
        if hip_height is not None:
            self.hrp_y = hip_height + parts["HumanoidRootPart"][1] / 2
        else:
            self.hrp_y = -sole
        self.sole_gap = self.hrp_y + sole          # soles' height above the floor at rest (0 when they touch)
        self.hip_height = self.hrp_y - parts["HumanoidRootPart"][1] / 2
        self.centre_r = {k: v + Vector((0, self.hrp_y, 0)) for k, v in centre.items()}
        self.pivot_r = {n: self.centre_r[p0] + Vector(c0) for n, p0, p1, c0, c1 in joints}
        self.centre_b = {k: r2b(v) for k, v in self.centre_r.items()}
        self.pivot_b = {n: r2b(v) for n, v in self.pivot_r.items()}
        self.grip_b = r2b(self.centre_r["RightHand"] + Vector(grip))
        # front-bottom edge centre of each foot: the point that stays on the floor (a lifted heel pivots about it)
        self.toe_b = {f: self.centre_b[f] + Vector((0, -parts[f][2] / 2, -parts[f][1] / 2))
                      for f in ("LeftFoot", "RightFoot")}
        self.eye_b = r2b(self.centre_r["Head"] + Vector((0, 0.1, -0.25)))   # where the first-person camera sits


# ======================================================================================================================
# Scene
# ======================================================================================================================
def reset_scene():
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o, do_unlink=True)
    for coll in (bpy.data.meshes, bpy.data.materials, bpy.data.armatures, bpy.data.actions, bpy.data.cameras,
                 bpy.data.lights, bpy.data.images, bpy.data.curves):
        for item in list(coll):
            coll.remove(item)
    for c in list(bpy.data.collections):
        bpy.data.collections.remove(c)
    scene = bpy.context.scene
    scene.render.fps = FPS
    scene.render.fps_base = 1.0
    scene.unit_settings.system = "NONE"
    return scene


def collection(name, parent=None):
    c = bpy.data.collections.new(name)
    (parent or bpy.context.scene.collection).children.link(c)
    return c


def material(name, rgb, emit=0.0, rough=0.6, alpha=1.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    lin = [((c / 255.0) / 12.92 if c / 255.0 <= 0.04045 else ((c / 255.0 + 0.055) / 1.055) ** 2.4) for c in rgb]
    b.inputs["Base Color"].default_value = (*lin, 1.0)
    b.inputs["Roughness"].default_value = rough
    if emit:
        b.inputs["Emission Color"].default_value = (*lin, 1.0)
        b.inputs["Emission Strength"].default_value = emit
    if alpha < 1.0:
        b.inputs["Alpha"].default_value = alpha
        m.surface_render_method = "BLENDED"
    m.diffuse_color = (*lin, 1.0)
    return m


def box(name, size_b, centre_b, mat, coll, bevel=0.04):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    for v in bm.verts:
        v.co = Vector((v.co.x * size_b[0], v.co.y * size_b[1], v.co.z * size_b[2]))
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(mat)
    o = bpy.data.objects.new(name, me)
    o.location = centre_b
    coll.objects.link(o)
    if bevel:
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width, mod.segments = bevel, 2
    return o


def empty(name, loc, coll, size=0.15, shape="PLAIN_AXES"):
    e = bpy.data.objects.new(name, None)
    e.empty_display_type = shape
    e.empty_display_size = size
    e.location = loc
    e.rotation_mode = "QUATERNION"
    coll.objects.link(e)
    return e


# ======================================================================================================================
# Rig
# ======================================================================================================================
SUIT = (34, 36, 42)
SLEEVE = (210, 212, 216)
SKIN = (236, 214, 178)
PART_COLOR = {"Head": SKIN, "LeftHand": SKIN, "RightHand": SKIN, "LeftLowerArm": SLEEVE, "RightLowerArm": SLEEVE}


class Rig:
    def __init__(self, scene, r15, coll):
        self.r15, self.scene = r15, scene
        arm_data = bpy.data.armatures.new("R15")
        arm = bpy.data.objects.new("R15", arm_data)
        coll.objects.link(arm)
        bpy.context.view_layer.objects.active = arm
        arm.select_set(True)
        bpy.ops.object.mode_set(mode="EDIT")
        eb = arm_data.edit_bones
        hrp = eb.new("HumanoidRootPart")
        hrp.head = r15.centre_b["HumanoidRootPart"]
        hrp.tail = hrp.head + Vector((0, 0, 0.6))
        hrp.use_deform = False
        for n, p0, p1, c0, c1 in r15.joints:
            b = eb.new(p1)
            b.head = r15.pivot_b[n]
            if p1 in TAIL_JOINT:
                b.tail = r15.pivot_b[TAIL_JOINT[p1]]
            elif p1 == "Head":
                b.tail = b.head + Vector((0, 0, 1.0))
            elif p1.endswith("Hand"):
                b.tail = b.head + Vector((0, 0, -0.3))
            else:                                   # feet point forward
                b.tail = b.head + Vector((0, -0.45, -0.1))
            b.parent = eb[p0]
            b.use_connect = False
        bpy.ops.object.mode_set(mode="OBJECT")
        arm.select_set(False)
        self.arm = arm
        for pb in arm.pose.bones:
            pb.rotation_mode = "QUATERNION"
        # parts: boxes parented to their bones, keeping their rest placement
        self.part_objs = {}
        mats = {}
        for part, size in r15.parts.items():
            if part == "HumanoidRootPart":
                continue
            col = PART_COLOR.get(part, SUIT)
            if col not in mats:
                mats[col] = material(f"M_R15_{len(mats)}", col)
            o = box(f"P_{part}", (size[0], size[2], size[1]), r15.centre_b[part], mats[col], coll)
            self.parent_to_bone(o, part)
            self.part_objs[part] = o
        bpy.context.view_layer.update()

    def parent_to_bone(self, obj, bone):
        bpy.context.view_layer.update()            # a fresh object's matrix_world is stale until evaluated
        world = obj.matrix_world.copy()
        obj.parent = self.arm
        obj.parent_type = "BONE"
        obj.parent_bone = bone
        bpy.context.view_layer.update()
        obj.matrix_world = world

    def rest(self, bone):
        return self.arm.data.bones[bone].matrix_local.copy()

    # ------------------------------------------------------------------ controls
    def add_controls(self, coll):
        """Control empties (keyed per pose; the solver reads them, there are no constraints):
        CTL_Foot.L/.R    ankle position and foot orientation (feet stay flat)
        CTL_Grip.R       the weapon: origin = its Grip socket, rotation = the weapon's (the right hand follows)
        CTL_Hand.L       left wrist position and hand orientation
        POLE_Elbow.L/.R  where each elbow points (knees point along their foot)
        Rotations on the foot / hand / grip controls are stored on top of their bone's rest orientation, so the
        identity pose of a control is the rest pose."""
        r = self.r15
        c = {}
        for side, s in (("L", 1.0), ("R", -1.0)):
            word = "Left" if side == "L" else "Right"
            c[f"Foot.{side}"] = empty(f"CTL_Foot.{side}", r.toe_b[f"{word}Foot"], coll, 0.3, "CUBE")
            c[f"Elbow.{side}"] = empty(f"POLE_Elbow.{side}", r.pivot_b[f"{word}Elbow"] + Vector((0.8 * s, 1.2, -0.4)),
                                       coll, 0.1)
        c["Grip.R"] = empty("CTL_Grip.R", r.grip_b, coll, 0.25, "ARROWS")
        c["Hand.L"] = empty("CTL_Hand.L", r.pivot_b["LeftWrist"], coll, 0.25, "ARROWS")
        self.ctl_rest = {}
        for key, bone in (("Foot.L", "LeftFoot"), ("Foot.R", "RightFoot"), ("Grip.R", "RightHand"),
                          ("Hand.L", "LeftHand")):
            self.ctl_rest[key] = self.rest(bone).to_quaternion()
            c[key].rotation_quaternion = self.ctl_rest[key]
        bpy.context.view_layer.update()
        self.ctl = c

    def attach_weapon(self, weapon_id, coll, tip_socket="Tip"):
        """Imports the weapon GLB, puts its Grip on the right hand's grip point, scaled by its displayScale."""
        rig = json.loads((ASSETS / "melee" / weapon_id / f"{weapon_id}.rig.json").read_text(encoding="utf-8"))
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=str(ASSETS / "melee" / weapon_id / f"{weapon_id}.glb"))
        new = [o for o in bpy.data.objects if o not in before]
        holder = empty("Weapon", Vector((0, 0, 0)), coll, 0.2, "ARROWS")
        for o in new:
            for uc in o.users_collection:
                uc.objects.unlink(o)
            coll.objects.link(o)
            if o.parent is None or o.parent not in new:
                o.parent = holder
        scale = WEAPON_SCALE.get(weapon_id, 1.0)
        holder.matrix_world = Matrix.Translation(self.r15.grip_b) @ Matrix.Scale(scale, 4)
        self.weapon_rest_world = holder.matrix_world.copy()
        self.parent_to_bone(holder, "RightHand")
        self.weapon, self.weapon_rig, self.weapon_scale = holder, rig, scale
        self.weapon_parts = {o.name.split(".")[0]: o for o in new if o.type == "MESH"}
        self.part_rest_loc = {n: o.location.copy() for n, o in self.weapon_parts.items()}
        self.tip_asset = Vector(rig["sockets"][tip_socket])        # weapon asset space (Blender axes, unscaled)
        self.tip_local = self.tip_asset * scale                     # the same, scaled as drawn
        bpy.context.view_layer.update()
        return holder


# Registry.luau displayScale (the weapon is drawn this much larger in the hand)
WEAPON_SCALE = {"tactical_baton": 1.6, "frost_axe": 1.25, "shadow_tanto": 1.6, "obsidian_blade": 1.2,
                "crimson_fang": 1.45}


def floor(coll, size=40.0):
    bm = bmesh.new()
    bmesh.ops.create_grid(bm, x_segments=int(size / 2), y_segments=int(size / 2), size=size / 2)
    me = bpy.data.meshes.new("Floor")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(material("M_Floor", (92, 96, 104), rough=0.9))
    o = bpy.data.objects.new("Floor", me)
    coll.objects.link(o)
    return o


# ======================================================================================================================
# Poses
# ======================================================================================================================
def look_rotation(direction, up_hint):
    """Rotation whose asset -Y axis points along `direction` and whose +Z leans toward `up_hint` (weapon frames)."""
    fwd = Vector(direction).normalized()
    up = Vector(up_hint)
    up = (up - fwd * up.dot(fwd)).normalized()
    y = -fwd
    x = y.cross(up).normalized()
    z = x.cross(y)
    return Matrix((x, y, z)).transposed().to_quaternion()


class Pose:
    """One key pose. Distances in studs (Blender space), angles in degrees.
      root      (x, y, z) offset of the LowerTorso from rest, and (pitch, roll, yaw) of the pelvis
      chest     (pitch, roll, yaw) of the UpperTorso; head the same for the Head
      foot_l/_r (x, y, yaw[, heel[, lift]]): toe line on the floor at (x, y), turned by yaw; heel = heel lift in
                degrees (the foot pivots on its toe line); lift = toe line height above the floor (jumps, stomps)
      tip       where the weapon's tip goes (x, y, z), with `blade` its direction and `up` the weapon's +Z hint;
                or grip (x, y, z) with blade / up
      hand_l    (x, y, z) left wrist, hand_l_rot (pitch, roll, yaw)
      shaft     telescoping weapon part slide (0 rest .. 1 deployed), when the weapon has one"""

    def __init__(self, frame, **kw):
        self.frame = frame
        self.__dict__.update(kw)


def euler_q(pyr):
    """(pitch, roll, yaw) degrees -> Rz(yaw) @ Rx(pitch) @ Ry(roll): turn, then lean about the turned body."""
    p, r, y = (math.radians(a) for a in pyr)
    return Euler((p, r, y), "YXZ").to_quaternion()


def _cont(rig, key, q):
    """q with its sign chosen next to the previous key of the same channel, so a smoothed curve between two keys
    turns the short way (poses are applied in frame order)."""
    last = rig.__dict__.setdefault("_last_q", {}).get(key)
    q = q.copy()
    if last is not None and last.dot(q) < 0:
        q.negate()
    rig._last_q[key] = q.copy()
    return q


def apply_pose(rig, pose, tip_local):
    """Keys every control and torso bone for one pose. tip_local: the weapon tip in weapon space (scaled)."""
    r15, c, pbs = rig.r15, rig.ctl, rig.arm.pose.bones
    f = pose.frame
    lt = pbs["LowerTorso"]
    lt.location = rig.rest("LowerTorso").to_3x3().inverted() @ Vector(pose.root[0])
    lt.rotation_quaternion = _cont(rig, "LowerTorso", local_rot(rig, "LowerTorso", euler_q(pose.root[1])))
    pbs["UpperTorso"].rotation_quaternion = _cont(rig, "UpperTorso", local_rot(rig, "UpperTorso", euler_q(pose.chest)))
    pbs["Head"].rotation_quaternion = _cont(rig, "Head",
                                            local_rot(rig, "Head", euler_q(getattr(pose, "head", (0, 0, 0)))))
    for bone in ("LowerTorso", "UpperTorso", "Head"):
        pbs[bone].keyframe_insert("rotation_quaternion", frame=f)
    lt.keyframe_insert("location", frame=f)
    for side, key, word in (("L", "foot_l", "Left"), ("R", "foot_r", "Right")):
        foot = getattr(pose, key)
        x, y, yaw = foot[:3]
        heel = foot[3] if len(foot) > 3 else 0.0          # heel lift in degrees: the foot pivots on its toe line
        lift = foot[4] if len(foot) > 4 else 0.0          # toe line height above the floor (off the ground)
        ankle_rest, toe_rest = r15.pivot_b[f"{word}Ankle"], r15.toe_b[f"{word}Foot"]
        r_yaw = Matrix.Rotation(math.radians(yaw), 3, "Z")
        r_foot = r_yaw @ Matrix.Rotation(math.radians(heel), 3, "X")
        toe = Vector((x, y, ankle_rest.z + lift)) + r_yaw @ (toe_rest - ankle_rest)
        e = c[f"Foot.{side}"]
        e.location = toe                                  # the control sits on the toe line; the ankle follows
        e.rotation_quaternion = _cont(rig, f"Foot.{side}", r_foot.to_quaternion() @ rig.ctl_rest[f"Foot.{side}"])
        e.keyframe_insert("location", frame=f)
        e.keyframe_insert("rotation_quaternion", frame=f)
    rot = look_rotation(pose.blade, pose.up)
    if hasattr(pose, "tip"):
        grip = Vector(pose.tip) - rot.to_matrix() @ tip_local
    else:
        grip = Vector(pose.grip)
    g = c["Grip.R"]
    g.location = grip
    g.rotation_quaternion = _cont(rig, "Grip.R", rot @ rig.ctl_rest["Grip.R"])
    g.keyframe_insert("location", frame=f)
    g.keyframe_insert("rotation_quaternion", frame=f)
    for side, key, default in (("L", "elbow_l", (0.8, 1.2, -0.4)), ("R", "elbow_r", (-0.8, 1.2, -0.4))):
        word = "Left" if side == "L" else "Right"
        pole = c[f"Elbow.{side}"]
        pole.location = r15.pivot_b[f"{word}Elbow"] + Vector(getattr(pose, key, default))
        pole.keyframe_insert("location", frame=f)
    h = c["Hand.L"]
    if hasattr(pose, "hand_l_weapon"):
        # two-handed: the left fist closes on this point of the weapon (asset space, unscaled), in the weapon's
        # orientation, at the same wrist-to-fist offset as the right hand
        fist = grip + rot.to_matrix() @ (Vector(pose.hand_l_weapon) * rig.weapon_scale)
        h.location = fist - rot.to_matrix() @ (r15.grip_b - r15.pivot_b["RightWrist"])
        h.rotation_quaternion = _cont(rig, "Hand.L", rot @ rig.ctl_rest["Hand.L"])
    else:
        h.location = Vector(pose.hand_l)
        h.rotation_quaternion = _cont(rig, "Hand.L",
                                      euler_q(getattr(pose, "hand_l_rot", (0, 0, 0))) @ rig.ctl_rest["Hand.L"])
    h.keyframe_insert("location", frame=f)
    h.keyframe_insert("rotation_quaternion", frame=f)
    if "Shaft_Inner" in rig.weapon_parts:
        slide = getattr(pose, "shaft", 0.0) * BATON_EXTEND
        for name in ("Shaft_Inner", "Coil"):
            o = rig.weapon_parts.get(name)
            if o is not None:
                o.location = rig.part_rest_loc[name] + Vector((0, -slide, 0))
                o.keyframe_insert("location", frame=f)


BATON_EXTEND = 0.62   # tactical_baton.rig.json: TipExtended - Tip along -Y


def local_rot(rig, bone, world_q):
    """A world-space (rest-relative) rotation as the pose bone's local quaternion."""
    rest = rig.rest(bone).to_quaternion()
    return rest.inverted() @ world_q @ rest


def set_interpolation(objs, mode, keep_linear_into=None):
    for o in objs:
        ad = o.animation_data
        if not ad or not ad.action:
            continue
        for fc in fcurves_of(ad.action):
            for kp in fc.keyframe_points:
                kp.interpolation = mode
                if mode == "BEZIER":
                    kp.handle_left_type = kp.handle_right_type = "AUTO_CLAMPED"
            if keep_linear_into is not None:
                for kp in fc.keyframe_points:
                    if keep_linear_into[0] <= kp.co.x < keep_linear_into[1]:
                        kp.interpolation = "LINEAR"


def fcurves_of(action):
    """F-curves of an action (Blender 5 layered actions, or the legacy list)."""
    if hasattr(action, "layers") and len(action.layers):
        out = []
        for layer in action.layers:
            for strip in layer.strips:
                for bag in strip.channelbags:
                    out.extend(bag.fcurves)
        return out
    return list(action.fcurves)


# ======================================================================================================================
# Evaluation, checks, export
# ======================================================================================================================
def _frame(d, ref):
    """Orthonormal frame (columns): x along d, y toward ref (perpendicular part), z = x cross y."""
    x = d.normalized()
    y = ref - x * ref.dot(x)
    if y.length < 1e-6:
        y = Vector((0, 0, 1)) - x * x.z
    y.normalize()
    z = x.cross(y)
    return Matrix((x, y, z)).transposed()


def two_bone(a, target, l1, l2, pole):
    """Analytic two-bone IK: returns (middle joint, reachable end). The chain bends toward `pole`."""
    d = target - a
    dist = max(min(d.length, l1 + l2 - 1e-4), abs(l1 - l2) + 1e-4)
    dn = d.normalized() if d.length > 1e-6 else Vector((0, 0, -1))
    along = (l1 * l1 - l2 * l2 + dist * dist) / (2 * dist)
    h = math.sqrt(max(l1 * l1 - along * along, 0.0))
    p = pole - dn * pole.dot(dn)
    if p.length < 1e-6:
        p = Vector((0, -1, 0)) - dn * dn.y
    p.normalize()
    return a + dn * along + p * h, a + dn * dist


# (upper bone, lower bone, end bone, end control, rest bend reference) per limb; the rest bend reference is the
# direction the joint points at rest: knees forward (-Y), elbows back (+Y)
LIMBS = [("LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "Foot.L", Vector((0, -1, 0))),
         ("RightUpperLeg", "RightLowerLeg", "RightFoot", "Foot.R", Vector((0, -1, 0))),
         ("LeftUpperArm", "LeftLowerArm", "LeftHand", "Hand.L", Vector((0, 1, 0))),
         ("RightUpperArm", "RightLowerArm", "RightHand", "Grip.R", Vector((0, 1, 0)))]


def solve(rig, scene, t):
    """Evaluates the controls and torso keys at time t and solves the limbs. Returns {bone: pose matrix} in armature
    (= world) space for every bone; the rig's own pose is left alone."""
    scene.frame_set(int(math.floor(t * FPS)), subframe=t * FPS - math.floor(t * FPS))
    bpy.context.view_layer.update()
    arm, pbs, r15 = rig.arm, rig.arm.pose.bones, rig.r15
    pose = {"HumanoidRootPart": rig.rest("HumanoidRootPart")}
    for b in ("LowerTorso", "UpperTorso", "Head"):
        pose[b] = pbs[b].matrix.copy()

    def delta(bone):
        return pose[bone] @ rig.rest(bone).inverted()

    for upper, lower, end, ctl_key, bend_ref in LIMBS:
        parent = rig.arm.data.bones[upper].parent.name
        a = delta(parent) @ rig.arm.data.bones[upper].head_local
        knee_rest = rig.arm.data.bones[lower].head_local
        end_rest = rig.arm.data.bones[end].head_local
        l1 = (knee_rest - rig.arm.data.bones[upper].head_local).length
        l2 = (end_rest - knee_rest).length
        ctl = rig.ctl[ctl_key]
        c_rot = (ctl.matrix_world.to_quaternion() @ rig.ctl_rest[ctl_key].inverted()).to_matrix()
        if ctl_key == "Grip.R":
            # the wrist sits at its rest offset from the grip, turned with the weapon
            target = ctl.matrix_world.translation + c_rot @ (end_rest - r15.grip_b)
        elif ctl_key.startswith("Foot"):
            # foot controls sit on the toe line, so a heel lift or a blend between poses can never slide the toes
            target = ctl.matrix_world.translation + c_rot @ (end_rest - r15.toe_b[end])
        else:
            target = ctl.matrix_world.translation.copy()
        if ctl_key.startswith("Foot"):
            pole_dir = c_rot @ Vector((0, -1, 0.05))           # the knee points along the foot
        else:
            side = "L" if ctl_key.endswith("L") else "R"
            pole_dir = rig.ctl[f"Elbow.{side}"].matrix_world.translation - rig.arm.data.bones[lower].head_local
        knee, end_pt = two_bone(a, target, l1, l2, pole_dir)
        up_rest = (knee_rest - rig.arm.data.bones[upper].head_local)
        lo_rest = (end_rest - knee_rest)
        r_up = _frame(knee - a, pole_dir) @ _frame(up_rest, bend_ref).transposed()
        r_lo = _frame(end_pt - knee, pole_dir) @ _frame(lo_rest, bend_ref).transposed()
        for bone, rot, head in ((upper, r_up, a), (lower, r_lo, knee), (end, c_rot, end_pt)):
            rest3 = rig.rest(bone).to_3x3()
            m = (rot @ rest3).to_4x4()
            m.translation = head
            pose[bone] = m
    return pose


def part_world_b(rig, part, pose):
    """World matrix (Blender) of an R15 part in a solved pose: its bone's delta applied to its rest centre."""
    if part == "HumanoidRootPart":
        return Matrix.Translation(rig.r15.centre_b[part])
    return pose[part] @ rig.rest(part).inverted() @ Matrix.Translation(rig.r15.centre_b[part])


def weapon_world_b(rig, pose):
    hand_delta = pose["RightHand"] @ rig.rest("RightHand").inverted()
    return hand_delta @ rig.weapon_rest_world


def sample(rig, scene, t):
    """The exported quantities at time t: joint transforms, weapon, probes."""
    pose = solve(rig, scene, t)
    r15 = rig.r15
    world_r = {p: to_roblox(part_world_b(rig, p, pose)) for p in r15.parts}
    joints = {}
    for n, p0, p1, c0, c1 in r15.joints:
        tr = Matrix.Translation(Vector(c0)).inverted() @ world_r[p0].inverted() @ world_r[p1] @ \
            Matrix.Translation(Vector(c1))
        joints[n] = cf_list(tr)
    weapon_b = weapon_world_b(rig, pose)
    weapon_unscaled = weapon_b @ Matrix.Scale(1.0 / rig.weapon_scale, 4)
    weapon_rel = world_r["UpperTorso"].inverted() @ to_roblox(weapon_unscaled)
    tip_b = weapon_b @ rig.tip_asset
    feet = {f: part_world_b(rig, f, pose) @ (rig.r15.toe_b[f] - rig.r15.centre_b[f]) for f in ("LeftFoot", "RightFoot")}
    lowest, lowest_part = 99.0, ""
    for p, size in r15.parts.items():
        if p == "HumanoidRootPart":
            continue
        m = part_world_b(rig, p, pose)
        sx, sy, sz = size[0] / 2, size[2] / 2, size[1] / 2
        for cx in (-sx, sx):
            for cy in (-sy, sy):
                for cz in (-sz, sz):
                    z = (m @ Vector((cx, cy, cz))).z
                    if z < lowest:
                        lowest, lowest_part = z, p
    parts = {}
    for name, o in rig.weapon_parts.items():
        if name in rig.part_rest_loc and (o.location - rig.part_rest_loc[name]).length > 1e-6:
            d = o.location - rig.part_rest_loc[name]
            parts[name] = [round(-d.x, 4), round(d.z, 4), round(d.y, 4)]
    return dict(pose=pose, joints=joints, weapon=cf_list(weapon_rel), tip=tip_b, feet=feet, lowest=lowest,
                lowest_part=lowest_part, parts=parts)


def run_checks(rig, scene, spec, t_end):
    """The sheet checks, measured on the solved rig: the tip meets the floor at the contact time, the planted feet
    stay still, nothing goes through the floor, the tip never goes below it, the wrist reaches its target."""
    problems, info = [], {}
    contact = spec.CONTACT_SECONDS
    s = sample(rig, scene, contact)
    info["tipAtContact"] = [round(v, 3) for v in s["tip"]]
    if spec.CONTACT_KIND == "floor":
        if not (-0.03 <= s["tip"].z <= 0.06):
            problems.append(f"the weapon tip is at z {s['tip'].z:+.3f} at the contact time {contact:.3f} s, not on "
                            f"the floor")
        ahead = -s["tip"].y
        info["tipAhead"] = round(ahead, 3)
        want = spec.IMPACT_AHEAD_M * STUDS_PER_M
        if abs(ahead - want) > 0.7:
            problems.append(f"the tip meets the floor {ahead:.2f} studs ahead of the root; the server puts the impact "
                            f"{want:.2f} ahead (Powers.impactAhead)")
    elif spec.CONTACT_KIND == "launch":
        # the dash: at the launch time the blade is thrust forward, clear of the floor; the game moves the body
        ahead = -s["tip"].y
        info["tipAhead"] = round(ahead, 3)
        if ahead < spec.LAUNCH_REACH:
            problems.append(f"at the launch time the blade tip is only {ahead:.2f} studs ahead (want at least "
                            f"{spec.LAUNCH_REACH})")
        if s["tip"].z < 0.3:
            problems.append(f"at the launch time the blade tip is {s['tip'].z:.2f} above the floor")
    # planted windows: {foot: [(t0, t1), ...]} seconds; a foot in a window must not move and must stay on the floor
    # (its toe line at z 0). Without spec.PLANTED, the PLANTED_FEET stay planted for the whole clip.
    windows = getattr(spec, "PLANTED", None) or {f: [(0.0, t_end)] for f in spec.PLANTED_FEET}
    ref, drift, off_floor = {}, {f: 0.0 for f in windows}, {f: 0.0 for f in windows}
    lowest, tip_low, reach_err, reach_l = 99.0, 99.0, 0.0, 0.0
    worst = {}
    for i in range(int(round(t_end * FPS)) + 1):
        t = i / FPS
        s = sample(rig, scene, t)
        for f, spans in windows.items():
            for k, (a, b) in enumerate(spans):
                if a - 1e-6 <= t <= b + 1e-6:
                    p = s["feet"][f]
                    if (f, k) not in ref:
                        ref[(f, k)] = p.copy()
                    drift[f] = max(drift[f], (p - ref[(f, k)]).length)
                    off_floor[f] = max(off_floor[f], abs(p.z))
        if s["lowest"] < lowest:
            lowest, worst["lowest"] = s["lowest"], (round(t, 3), s["lowest_part"])
        tip_low = min(tip_low, s["tip"].z)
        g = rig.ctl["Grip.R"].matrix_world.translation
        grip_now = weapon_world_b(rig, s["pose"]).translation
        if (grip_now - g).length > reach_err:
            reach_err, worst["grip"] = (grip_now - g).length, round(t, 3)
        e_l = (s["pose"]["LeftHand"].translation - rig.ctl["Hand.L"].matrix_world.translation).length
        if e_l > 0.08:
            worst.setdefault("leftHandShort", []).append([round(t, 3), round(e_l, 3)])
        reach_l = max(reach_l, e_l)
    info["plantedWindows"] = {f: [[round(a, 3), round(b, 3)] for a, b in spans] for f, spans in windows.items()}
    info["plantedFootDrift"] = {k: round(v, 4) for k, v in drift.items()}
    info["plantedFootOffFloor"] = {k: round(v, 4) for k, v in off_floor.items()}
    info["lowestBodyPoint"] = round(lowest, 3)
    info["lowestTip"] = round(tip_low, 3)
    info["gripReachError"] = round(reach_err, 4)
    info["leftHandReachError"] = round(reach_l, 4)
    info["where"] = worst                    # when (s) and which part for the worst values above
    for f, d in drift.items():
        if d > 0.02:
            problems.append(f"the planted {f} moves {d:.3f} studs")
    for f, d in off_floor.items():
        if d > 0.03:
            problems.append(f"the planted {f} is {d:.3f} studs off the floor")
    if getattr(spec, "LEFT_HAND_STRICT", False) and reach_l > 0.08:
        problems.append(f"the left hand falls {reach_l:.3f} studs short of its target (two-handed grip)")
    # R15 limbs are drawn as boxes here; the game's rounded block meshes sit inside them, and the foot covers the
    # shin's lower corners, so a box corner may dip a little
    if lowest < -FLOOR_TOLERANCE:
        problems.append(f"a body part goes {-lowest:.3f} studs through the floor")
    if tip_low < -0.04:
        problems.append(f"the weapon tip goes {-tip_low:.3f} studs through the floor")
    if reach_err > 0.05:
        problems.append(f"the right hand falls {reach_err:.3f} studs short of the weapon control (out of reach); "
                        f"0.05 is allowed, a smoothed curve can pass just outside the arm between keys")
    return info, problems


FLOOR_TOLERANCE = 0.12

BONE_ORDER = ["LowerTorso", "UpperTorso", "Head", "LeftUpperArm", "LeftLowerArm", "LeftHand", "RightUpperArm",
              "RightLowerArm", "RightHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot", "RightUpperLeg",
              "RightLowerLeg", "RightFoot"]


def bake(rig, scene, name, f_end, extra_times=()):
    """Writes the solved pose at every frame (and at `extra_times`, seconds) as one named FK Action on the armature:
    rotation_quaternion on every bone, location on LowerTorso. The control Action stays on the armature."""
    arm = rig.arm
    ctl_action = arm.animation_data.action if arm.animation_data else None
    slot = arm.animation_data.action_slot if arm.animation_data and hasattr(arm.animation_data, "action_slot") else None
    times = sorted({i / FPS for i in range(f_end + 1)} | set(extra_times))
    solved = [(t, solve(rig, scene, t)) for t in times]
    rest = {b: rig.rest(b) for b in BONE_ORDER + ["HumanoidRootPart"]}
    action = bpy.data.actions.new(name)
    action.use_fake_user = True
    arm.animation_data.action = action
    pbs = arm.pose.bones
    last = {}
    for t, pose in solved:
        f = t * FPS
        for b in BONE_ORDER:
            parent = arm.data.bones[b].parent.name
            basis = (pose[parent] @ rest[parent].inverted() @ rest[b]).inverted() @ pose[b]
            pb = pbs[b]
            q = basis.to_quaternion()
            if b in last and last[b].dot(q) < 0:
                q.negate()                         # neighbouring keys on the same hemisphere: no flips between frames
            last[b] = q.copy()
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=f)
            if b == "LowerTorso":
                pb.location = basis.to_translation()
                pb.keyframe_insert("location", frame=f)
    for fc in fcurves_of(action):
        for kp in fc.keyframe_points:
            kp.interpolation = "LINEAR"
    if ctl_action is not None:
        ctl_action.use_fake_user = True
        arm.animation_data.action = ctl_action
        if slot is not None:
            try:
                arm.animation_data.action_slot = slot
            except (AttributeError, TypeError, RuntimeError):
                pass
    return action


def export(rig, scene, spec, path, t_end, fp_track, cues, checks):
    times = sorted({round(i / FPS, 5) for i in range(int(round(t_end * FPS)) + 1)} | {round(spec.CONTACT_SECONDS, 5)})
    frames = []
    for t in times:
        s = sample(rig, scene, t)
        entry = dict(t=t, joints=s["joints"], weapon=s["weapon"])
        if s["parts"]:
            entry["parts"] = s["parts"]
        fp = fp_track(t)
        if fp:
            entry["fp"] = fp
        frames.append(entry)
    data = dict(
        power=spec.POWER, weapon=spec.WEAPON, action=spec.ACTION, fps=FPS, duration=round(t_end, 4),
        rig=rig.r15.source, hipHeight=round(rig.r15.hip_height, 4),
        note=("Roblox axes and studs. joints[name] = Motor6D.Transform as CFrame.new(x, y, z, qX, qY, qZ, qW). weapon "
              "= the weapon Grip relative to UpperTorso (not scaled; the mesh is drawn at displayScale). parts = "
              "weapon sub-part offsets from rest in weapon space. fp = first-person: grip = weapon Grip in camera "
              "space before Config.Viewmodel.Scale, hand_l = left wrist target in the same space. Samples are every "
              "1/30 s plus the exact impact time."),
        cues=cues, contactSeconds=spec.CONTACT_SECONDS, checks=checks, samples=frames)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, separators=(",", ":")) + "\n", encoding="utf-8")
    return data


def play(rig, action):
    """Shows a baked Action on the armature (for renders): assigns it and leaves the controls alone."""
    rig.arm.animation_data.action = action
    slots = getattr(action, "slots", None)
    if slots is not None and len(slots):
        try:
            rig.arm.animation_data.action_slot = slots[0]
        except (AttributeError, TypeError, RuntimeError):
            pass


# ======================================================================================================================
# First-person track: key poses in camera space, interpolated with smoothstep between keys (crisp into contact)
# ======================================================================================================================
def fp_hand(pos, euler, along):
    """First-person left wrist target for a two-handed grip: `along` studs down the handle from the Grip (the weapon's
    asset +Y, which is +Z in Roblox weapon space), a little below the handle, in the camera space of fp keys."""
    p, y, r = (math.radians(a) for a in euler)
    q = Euler((p, y, r), "YXZ").to_quaternion()
    return tuple(round(v, 4) for v in Vector(pos) + q @ Vector((0.0, -0.08, along)))


def fp_interpolator(keys, contact):
    """keys: [(t, grip_pos (x, y, z), grip_euler_deg (pitch, yaw, roll), hand_l or None)], Roblox camera space."""
    keys = sorted(keys, key=lambda k: k[0])

    def q_of(e):
        p, y, r = (math.radians(a) for a in e)
        return Euler((p, y, r), "YXZ").to_quaternion()

    def at(t):
        if t <= keys[0][0]:
            a = b = keys[0]
            u = 0.0
        elif t >= keys[-1][0]:
            a = b = keys[-1]
            u = 0.0
        else:
            i = max(j for j in range(len(keys)) if keys[j][0] <= t)
            a, b = keys[i], keys[i + 1]
            u = (t - a[0]) / (b[0] - a[0])
            if abs(b[0] - contact) < 1e-6:
                u = u * u                       # accelerate into the contact: no ease-out before the hit
            else:
                u = u * u * (3 - 2 * u)
        pos = Vector(a[1]).lerp(Vector(b[1]), u)
        q = q_of(a[2]).slerp(q_of(b[2]), u)
        m = Matrix.Translation(pos) @ q.to_matrix().to_4x4()
        out = dict(grip=cf_list(m))
        if a[3] is not None and b[3] is not None:
            out["hand_l"] = [round(v, 4) for v in Vector(a[3]).lerp(Vector(b[3]), u)]
        return out
    return at


# ======================================================================================================================
# Preview renders (Cycles CPU, low samples)
# ======================================================================================================================
def setup_render(scene, w=640, h=360, samples=10):
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.cycles.max_bounces = 3
    scene.render.resolution_x, scene.render.resolution_y = w, h
    scene.render.resolution_percentage = 100
    scene.view_settings.view_transform = "Standard"
    world = bpy.data.worlds.new("ANIM_World")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.42, 0.44, 0.48, 1.0)
    bg.inputs["Strength"].default_value = 0.9
    scene.world = world


def add_lights(coll):
    for name, loc, energy in (("Key", (6, -7, 9), 1400.0), ("Fill", (-7, -3, 4), 400.0), ("Rim", (0, 8, 6), 700.0)):
        d = bpy.data.lights.new(name, "AREA")
        d.energy, d.size = energy, 6.0
        o = bpy.data.objects.new(name, d)
        o.location = loc
        o.rotation_euler = (Vector((0, -1, 1.8)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        coll.objects.link(o)


def camera(coll, name, loc, target, lens=40.0, fov_deg=None):
    d = bpy.data.cameras.new(name)
    if fov_deg is not None:
        d.sensor_fit = "VERTICAL"
        d.angle_y = math.radians(fov_deg)
    else:
        d.lens = lens
    d.clip_start = 0.05
    o = bpy.data.objects.new(name, d)
    o.location = loc
    o.rotation_euler = (Vector(target) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
    coll.objects.link(o)
    return o


def render_clip(scene, cam, path_stem, f_start, f_end):
    """Renders frames to PNGs and an MP4 next to them."""
    scene.camera = cam
    scene.frame_start, scene.frame_end = f_start, f_end
    frames_dir = path_stem.parent / (path_stem.name + "_frames")
    frames_dir.mkdir(parents=True, exist_ok=True)
    scene.render.image_settings.file_format = "PNG"
    scene.render.filepath = str(frames_dir / "f_")
    bpy.ops.render.render(animation=True)
    # stitch the PNGs into an MP4 with Blender's sequencer (no external ffmpeg needed)
    stitch(scene, frames_dir, path_stem.with_suffix(".mp4"), f_start, f_end)


def stitch(scene, frames_dir, out_path, f_start, f_end):
    """PNG frames -> H.264 MP4. Uses ffmpeg from PATH when there is one; otherwise Blender's sequencer
    (Blender 5 needs image_settings.media_type = 'VIDEO' before the FFMPEG format exists)."""
    import shutil
    import subprocess
    files = sorted(frames_dir.glob("f_*.png"))
    if not files:
        return
    exe = shutil.which("ffmpeg")
    if exe:
        first = int(files[0].stem.split("_")[1])
        subprocess.run([exe, "-y", "-loglevel", "error", "-framerate", str(FPS), "-start_number", str(first),
                        "-i", str(frames_dir / "f_%04d.png"), "-c:v", "libx264", "-pix_fmt", "yuv420p",
                        "-crf", "18", str(out_path)], check=True)
        return
    tmp = bpy.data.scenes.new("Stitch")
    tmp.render.fps = FPS
    tmp.render.resolution_x, tmp.render.resolution_y = scene.render.resolution_x, scene.render.resolution_y
    tmp.render.resolution_percentage = 100
    se = tmp.sequence_editor_create()
    strips = se.strips if hasattr(se, "strips") else se.sequences
    strip = strips.new_image("frames", str(files[0]), 1, 1)
    for f in files[1:]:
        strip.elements.append(f.name)
    tmp.frame_start, tmp.frame_end = 1, len(files)
    if hasattr(tmp.render.image_settings, "media_type"):
        tmp.render.image_settings.media_type = "VIDEO"
    tmp.render.image_settings.file_format = "FFMPEG"
    tmp.render.ffmpeg.format = "MPEG4"
    tmp.render.ffmpeg.codec = "H264"
    tmp.render.ffmpeg.constant_rate_factor = "HIGH"
    tmp.render.filepath = str(out_path)
    tmp.render.use_sequencer = True
    with bpy.context.temp_override(scene=tmp):
        bpy.ops.render.render(animation=True, scene=tmp.name)
    bpy.data.scenes.remove(tmp)
