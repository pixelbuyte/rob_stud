"""BLACKLINE creator mode - the Building Slash swing (docs/blackline/TRUE_SLASH.md 5). Blender 5.2, headless.

    blender --background --factory-startup --python-exit-code 1 ^
        --python blackline/blender/anim/creator_slash.py -- [--renders] [--stills]

Not a melee power: it has no weapon of its own. The creator swings whatever is in the right hand (in a match the
held gun, in HQ empty hands) along a fast forehand arc from over the right shoulder down across the body to the left
hip; the energy blade itself is CreatorFx (the server's cut plane), so this clip only sells the motion. A stand-in
blade (a thin box, 3.2 studs, origin = grip) is drawn on the hand for the checks and the renders; the weapon GLBs
are not needed (they are generated files and are not in every clone).

Timing (30 fps): f0 ready, f3 cocked over the right shoulder, f5 = Impact (0.1667 s, the blade leaves: the client
sends the Slash action on this cue), f8 follow-through low left, f12 settle, f20 back to ready, f24 end. Feet planted
the whole time (front foot left, back foot right, the kinetic-pulse stance).

Outputs, into blackline/assets/anim/creator_slash/:
  creator_slash.blend, creator_slash.anim.json (anim_lib's export: joints, weapon grip, fp grip, cues)
  renders/creator_slash_contact.png, _contact_side.png, _keys_side.png, _keys_obs.png, _keys_fp.png (with --stills),
  renders/creator_slash_observer.mp4 (with --renders)
Then `lune run tools/blackline/anim2luau.luau creator_slash` writes src/shared/Weapons/AnimData/creator_slash.luau.
Coordinates: studs, Blender axes (facing -Y, right side -X, floor z = 0). Root offsets are from the rest pose.
"""

import math
import sys
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Matrix, Quaternion, Vector  # noqa: E402

import anim_lib as A  # noqa: E402
from anim_lib import Pose  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []

# ---- spec (the same fields build_anims reads from a power_<id>.py) ----------------------------------------------------
POWER = "creator_slash"
WEAPON = "creator_blade_proxy"
ACTION = "CreatorSlash"
CONTACT_SECONDS = 5 / 30          # the Impact cue: the blade leaves here
CONTACT_KIND = "slash"            # no floor contact: only the general checks (feet, floor, reach)
END_FRAME = 24
PLANTED_FEET = ("LeftFoot", "RightFoot")
CUES = {"Windup": 0.0, "Impact": CONTACT_SECONDS, "Recover": 12 / 30, "End": END_FRAME / 30}
KEY_STILLS = (0.0, 3 / 30, CONTACT_SECONDS, 8 / 30, 12 / 30, 20 / 30)
OBSERVER_TARGET = (-0.2, -1.0, 2.6)
BLADE_LENGTH = 3.2                # stand-in blade, studs (asset -Y from the grip)
TRAIL_FROM, TRAIL_TO = 3 / 30, 10 / 30
CRIMSON = (255, 40, 72)

FOOT_L = (0.75, -0.55, 18.0)      # left foot forward, toe out
FOOT_R = (-0.7, 0.3, -20.0)       # right foot back


def heel(foot, degrees):
    return foot + (degrees,)


POSES = [
    # 01 Ready: relaxed, hand low at the right side
    Pose(0, root=((0, 0, -0.15), (3, 0, -6)), chest=(3, 0, -4), head=(-2, 0, 8), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.15, -0.55, 2.5), blade=(-0.1, -0.85, -0.5), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.25)),
    # 02 Cocked: pelvis and chest wind right, the hand high over the right shoulder, blade pointing up and back,
    #    the left hand forward as a guard
    Pose(3, root=((0, 0.08, -0.28), (-4, 0, -16)), chest=(-8, 0, -20), head=(4, 0, 30), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 14), grip=(-1.15, 0.55, 5.0), blade=(0.15, 0.45, 0.88), up=(-0.9, 0.3, 0.0),
         hand_l=(1.05, -1.25, 3.55), elbow_r=(-1.0, 0.6, 0.6)),
    # 03 Impact: the blade crosses the centre line in front of the chest, edge leading, body square to the aim
    Pose(5, root=((0, -0.12, -0.36), (8, 0, 4)), chest=(10, 0, 8), head=(-10, 0, -10), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 22), grip=(-0.45, -1.6, 3.75), blade=(0.55, -0.75, -0.35), up=(0.2, 0.25, 1.0),
         hand_l=(1.25, -0.35, 3.05)),
    # 04 Follow-through: carried low across to the left hip, pelvis and chest unwound left, the left arm thrown back
    Pose(8, root=((0, -0.2, -0.46), (14, 0, 16)), chest=(14, 0, 22), head=(-14, 0, -30), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 30), grip=(0.25, -1.15, 2.75), blade=(0.8, 0.1, -0.6), up=(0.2, -1.0, 0.1),
         hand_l=(1.4, 0.55, 3.05), elbow_r=(0.4, -0.6, -0.4)),
    # 05 Settle: the follow-through eases, the hand stays low left
    Pose(12, root=((0, -0.16, -0.4), (11, 0, 14)), chest=(11, 0, 18), head=(-11, 0, -26), foot_l=FOOT_L,
         foot_r=heel(FOOT_R, 24), grip=(0.15, -1.1, 2.8), blade=(0.75, 0.2, -0.62), up=(0.2, -1.0, 0.1),
         hand_l=(1.3, 0.4, 2.9), elbow_r=(0.4, -0.6, -0.4)),
    # 06 Recover, then hold the ready stance to the end
    Pose(20, root=((0, 0, -0.15), (3, 0, -6)), chest=(3, 0, -4), head=(-2, 0, 8), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.15, -0.55, 2.5), blade=(-0.1, -0.85, -0.5), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.25)),
    Pose(24, root=((0, 0, -0.15), (3, 0, -6)), chest=(3, 0, -4), head=(-2, 0, 8), foot_l=FOOT_L, foot_r=FOOT_R,
         grip=(-1.15, -0.55, 2.5), blade=(-0.1, -0.85, -0.5), up=(0, -1, 0.2), hand_l=(1.05, -0.5, 2.25)),
]
LINEAR_INTO_CONTACT = (3, 5)       # the strike accelerates from the cock into the impact, no ease-out before it

# First person, Roblox camera space (x right, y up, -z forward), studs before Config.Viewmodel.Scale; rest =
# Registry hipOffset (0.68, -0.6, -1.7). Euler (pitch, yaw, roll) degrees. The held weapon is drawn up into the top
# right, whips through the centre on the Impact beat and ends low left, clear of the crosshair before and after.
# Roll stays 0: fp_interpolator applies it last, about the view axis, so it would swing the blade's direction;
# pitch and yaw alone aim it (cocked: up and right over the shoulder; impact: across to the left; then down-left).
FP_KEYS = [
    (0.0, (0.68, -0.6, -1.7), (-12, 0, 0), None),
    (3 / 30, (1.05, 0.35, -1.25), (75, -25, 0), None),
    (CONTACT_SECONDS, (0.15, -0.1, -2.05), (-15, 60, 0), None),
    (8 / 30, (-0.85, -0.7, -1.6), (-45, 50, 0), None),
    (12 / 30, (-0.8, -0.75, -1.65), (-42, 48, 0), None),
    (20 / 30, (0.68, -0.6, -1.7), (-12, 0, 0), None),
    (END_FRAME / 30, (0.68, -0.6, -1.7), (-12, 0, 0), None),
]


class Spec:
    pass


SPEC = Spec()
for _k, _v in list(globals().items()):
    if _k.isupper():
        setattr(SPEC, _k, _v)


# ---- the stand-in blade --------------------------------------------------------------------------------------------
def blade_mesh(name, coll, length, mat):
    """A thin tapered box from the grip (origin) along asset -Y: the energy edge stand-in."""
    bm = bmesh.new()
    w, t = 0.16, 0.05
    verts = [
        bm.verts.new((-t, 0.0, -w)), bm.verts.new((t, 0.0, -w)), bm.verts.new((t, 0.0, w)), bm.verts.new((-t, 0.0, w)),
        bm.verts.new((-t * 0.4, -length, -w * 0.15)), bm.verts.new((t * 0.4, -length, -w * 0.15)),
        bm.verts.new((t * 0.4, -length, w * 0.5)), bm.verts.new((-t * 0.4, -length, w * 0.5)),
    ]
    for f in ((0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)):
        bm.faces.new([verts[i] for i in f])
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    me.materials.append(mat)
    o = bpy.data.objects.new(name, me)
    coll.objects.link(o)
    return o


def attach_blade(rig, coll):
    """What Rig.attach_weapon sets up, for a procedural blade (scale 1, tip at the blade end)."""
    holder = A.empty("Weapon", Vector((0, 0, 0)), coll, 0.2, "ARROWS")
    mat = A.material("M_CreatorBlade", CRIMSON, emit=4.0)
    blade = blade_mesh("CreatorBlade", coll, BLADE_LENGTH, mat)
    blade.parent = holder
    holder.matrix_world = Matrix.Translation(rig.r15.grip_b)
    rig.weapon_rest_world = holder.matrix_world.copy()
    rig.parent_to_bone(holder, "RightHand")
    rig.weapon, rig.weapon_rig, rig.weapon_scale = holder, {"sockets": {"Tip": [0, -BLADE_LENGTH, 0]}}, 1.0
    rig.weapon_parts = {}
    rig.part_rest_loc = {}
    rig.tip_asset = Vector((0.0, -BLADE_LENGTH, 0.0))
    rig.tip_local = rig.tip_asset.copy()
    bpy.context.view_layer.update()
    return holder


def trail_ribbon(rig, scene, coll):
    """The swept blade between TRAIL_FROM and TRAIL_TO as an emissive ribbon (renders only), shown from the cock
    through the follow-through."""
    times = [TRAIL_FROM + i * (TRAIL_TO - TRAIL_FROM) / 24 for i in range(25)]
    rows = []
    for t in times:
        pose = A.solve(rig, scene, t)
        w = A.weapon_world_b(rig, pose)
        rows.append((w @ Vector((0, -1.4, 0)), w @ rig.tip_asset))
    bm = bmesh.new()
    vs = [(bm.verts.new(a), bm.verts.new(b)) for a, b in rows]
    for i in range(len(vs) - 1):
        bm.faces.new((vs[i][0], vs[i][1], vs[i + 1][1], vs[i + 1][0]))
    me = bpy.data.meshes.new("FX_SlashTrail")
    bm.to_mesh(me)
    bm.free()
    me.materials.append(A.material("M_FX_SlashTrail", CRIMSON, emit=2.5, alpha=0.32))
    o = bpy.data.objects.new("FX_SlashTrail", me)
    coll.objects.link(o)
    for f, hidden in ((0, True), (4, False), (10, True)):
        o.hide_render = hidden
        o.keyframe_insert("hide_render", frame=f)
    return o


def fp_preview(rig, coll, fp):
    """First-person preview: a camera at the eye and the stand-in blade at viewmodel scale on the fp track."""
    eye = rig.r15.eye_b
    cam = A.camera(coll, "CAM_FP", eye, eye + Vector((0, -10, 0)), fov_deg=72)
    bpy.context.view_layer.update()
    vm = A.empty("VM_Weapon", Vector((0, 0, 0)), coll, 0.1)
    blade = blade_mesh("VM_Blade", coll, BLADE_LENGTH, A.material("M_CreatorBlade", CRIMSON, emit=4.0))
    blade.parent = vm
    hand = A.box("VM_Hand", (1.0, 1.0, 1.0), Vector((0, 0, 0)), A.material("M_VM_Hand", (236, 214, 178)), coll, 0)
    hand.parent = vm
    scale = 0.45
    for f in range(END_FRAME + 1):
        s = fp(f / A.FPS)
        px, py, pz, qx, qy, qz, qw = s["grip"]
        g = Matrix.Translation(Vector((px, py, pz)) * scale) @ Quaternion((qw, qx, qy, qz)).to_matrix().to_4x4()
        vm.matrix_world = cam.matrix_world @ g @ A.M4 @ Matrix.Scale(scale, 4)
        for path in ("location", "rotation_quaternion", "scale"):
            vm.keyframe_insert(path, frame=f)
    hand.scale = (0.3, 0.3, 0.3)
    return cam, [vm, blade, hand]


def main():
    do_renders = "--renders" in ARGS
    do_stills = "--stills" in ARGS or do_renders
    pid = POWER
    out = A.OUT / pid
    scene = A.reset_scene()
    coll = A.collection(ACTION)
    r15 = A.R15()
    A.log(f"{pid}: rig from {r15.source}; HRP centre {r15.hrp_y:.3f}, HipHeight {r15.hip_height:.3f}")
    rig = A.Rig(scene, r15, coll)
    rig.add_controls(coll)
    attach_blade(rig, coll)
    A.floor(coll)
    scene.frame_start, scene.frame_end = 0, END_FRAME

    keyed = [rig.arm] + list(rig.ctl.values())
    for pose in POSES:
        A.apply_pose(rig, pose, rig.tip_local)
    if rig.arm.animation_data and rig.arm.animation_data.action:
        rig.arm.animation_data.action.name = f"{ACTION}_Controls"
    A.set_interpolation(keyed, "CONSTANT")
    block_info, _ = A.run_checks(rig, scene, SPEC, END_FRAME / A.FPS)
    A.log(f"{pid}: blocking {block_info}")
    A.bake(rig, scene, f"{ACTION}_Blocking", END_FRAME, (CONTACT_SECONDS,))
    A.set_interpolation(keyed, "BEZIER", keep_linear_into=LINEAR_INTO_CONTACT)
    info, problems = A.run_checks(rig, scene, SPEC, END_FRAME / A.FPS)
    A.log(f"{pid}: final {info}")
    final_action = A.bake(rig, scene, ACTION, END_FRAME, (CONTACT_SECONDS,))

    fp = A.fp_interpolator(FP_KEYS, CONTACT_SECONDS)
    data = A.export(rig, scene, SPEC, out / f"{pid}.anim.json", END_FRAME / A.FPS, fp, dict(CUES), info)
    A.log(f"{pid}: exported {len(data['samples'])} samples to {pid}.anim.json")

    trail = trail_ribbon(rig, scene, coll)
    fp_cam, fp_objs = fp_preview(rig, coll, fp)
    for o in fp_objs:
        o.hide_render = True
        o.hide_viewport = True
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(out / f"{pid}.blend"), check_existing=False, compress=True)
    bak = (out / f"{pid}.blend").with_suffix(".blend1")
    if bak.exists():
        bak.unlink()

    if do_stills:
        A.play(rig, final_action)
        A.setup_render(scene)
        A.add_lights(coll)
        rdir = out / "renders"
        obs_at = Vector(OBSERVER_TARGET)
        obs = A.camera(coll, "CAM_Observer", Vector((-7.5, -9.0, 4.4)) + obs_at - Vector((-0.2, -1.0, 1.4)), obs_at,
                       lens=32)
        side = A.camera(coll, "CAM_Side", Vector((-12.0, obs_at.y, 3.2)), obs_at, lens=32)
        front = A.camera(coll, "CAM_Front", Vector((0.5, -12.0, 3.4)), obs_at, lens=32)
        scene.render.image_settings.file_format = "PNG"

        def still(t, cam, path):
            scene.frame_set(int(math.floor(t * A.FPS + 1e-6)), subframe=(t * A.FPS + 1e-6) % 1)
            scene.camera = cam
            scene.render.filepath = str(path)
            bpy.ops.render.render(write_still=True)

        still(CONTACT_SECONDS, obs, rdir / f"{pid}_contact.png")
        still(CONTACT_SECONDS, side, rdir / f"{pid}_contact_side.png")
        res = (scene.render.resolution_x, scene.render.resolution_y)
        scene.render.resolution_x, scene.render.resolution_y = 400, 300
        kdir = rdir / f"{pid}_keys"
        for cam_name, cam in (("side", side), ("obs", obs), ("front", front)):
            paths = []
            for t in KEY_STILLS:
                paths.append(kdir / f"{cam_name}_{int(round(t * 1000)):04d}.png")
                still(t, cam, paths[-1])
            build_sheet(paths, rdir / f"{pid}_keys_{cam_name}.png", cols=3)
        # first person: the body and the third-person blade hidden, the viewmodel blade shown
        hidden = list(rig.part_objs.values()) + [o for o in rig.weapon.children] + [trail]
        trail.animation_data_clear()
        for o in hidden:
            o.hide_render = True
        for o in fp_objs:
            o.hide_render = False
        paths = []
        for t in KEY_STILLS:
            paths.append(kdir / f"fp_{int(round(t * 1000)):04d}.png")
            still(t, fp_cam, paths[-1])
        build_sheet(paths, rdir / f"{pid}_keys_fp.png", cols=3)
        for o in hidden:
            o.hide_render = False
        for o in fp_objs:
            o.hide_render = True
        scene.render.resolution_x, scene.render.resolution_y = res
        if do_renders:
            A.render_clip(scene, obs, rdir / f"{pid}_observer", 0, END_FRAME)
    for p in problems:
        A.log(f"{pid}: PROBLEM {p}")
    A.log(f"{pid}: {'FAILED' if problems else 'ok'}")
    if problems:
        raise SystemExit(f"animation checks failed for {pid}")


def build_sheet(paths, out_path, cols):
    """Tiles same-size PNGs into one sheet (build_anims.contact_sheet; that module runs its build on import)."""
    import numpy as np
    imgs = [bpy.data.images.load(str(p)) for p in paths if Path(p).exists()]
    if not imgs:
        return
    w, h = imgs[0].size
    rows = (len(imgs) + cols - 1) // cols
    sheet = np.zeros((rows * h, cols * w, 4), dtype=np.float32)
    for i, im in enumerate(imgs):
        px = np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)
        r = rows - 1 - i // cols
        c = i % cols
        sheet[r * h:(r + 1) * h, c * w:(c + 1) * w] = px
        bpy.data.images.remove(im)
    out = bpy.data.images.new("KeySheet", cols * w, rows * h, alpha=True)
    out.pixels[:] = sheet.ravel()
    out.filepath_raw = str(out_path)
    out.file_format = "PNG"
    out.save()
    bpy.data.images.remove(out)


try:
    main()
except SystemExit:
    raise
except BaseException:
    traceback.print_exc()
    sys.exit(1)
