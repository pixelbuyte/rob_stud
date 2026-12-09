"""BLACKLINE melee power animations - build driver (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/anim/build_anims.py -- [--only <power>[,<power>]] [--renders] [--stills]

--renders: contact stills (observer + side) and the observer / first-person MP4s. --stills: the contact stills and
one still per KEY_STILLS time (renders/<power>_keys/), for reviewing the key poses without the videos.

Per power (spec in power_<id>.py), into blackline/assets/anim/<power>/:
  <power>.blend          the R15 rig with the weapon on its grip, the floor, the IK controls with their keys, and two
                         named FK Actions on the armature: <Action>_Blocking (stepped keys) and <Action> (final)
  <power>.anim.json      the export the game plays (see anim_lib's docstring)
  renders/<power>_observer.mp4, renders/<power>_fp.mp4 (with --renders), plus a contact still
It exits non-zero if a check fails: the tip not on the floor at the contact time, a planted foot moving, the body or
the tip going through the floor.
"""

import importlib
import math
import sys
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import anim_lib as A  # noqa: E402

ORDER = ["kinetic_pulse", "glacial_slam", "shadow_dash", "magma_eruption"]
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def arg(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else default


def keyed_objects(rig):
    return [rig.arm] + list(rig.ctl.values()) + list(rig.weapon_parts.values())


def ring(coll, centre, color):
    """Preview ring at the impact point (thin torus, radius 1 stud), for timing the clips."""
    bpy.ops.mesh.primitive_torus_add(major_radius=1.0, minor_radius=0.025, major_segments=64, minor_segments=6,
                                     location=centre)
    o = bpy.context.active_object
    o.name = "FX_Ring"
    for uc in o.users_collection:
        uc.objects.unlink(o)
    coll.objects.link(o)
    o.data.materials.append(A.material("M_FX_Ring", color, emit=6.0))
    return o


def key_ring(o, t_impact, t_active, radius_studs):
    f0, f1 = t_impact * A.FPS, (t_impact + t_active) * A.FPS
    for f, s in ((0, 0.001), (f0 - 0.01, 0.001), (f0, 0.4), (f1, radius_studs), (f1 + 4, radius_studs * 1.02),
                 (f1 + 5, 0.001)):
        o.scale = (s, s, 1.0)
        o.keyframe_insert("scale", frame=f)


def build_fp_preview(rig, spec, coll, fp):
    """A first-person preview: a camera at the eye, the weapon at viewmodel scale driven by the fp track, and a
    blocky sleeve from an off-screen shoulder to the hand (the shape ViewmodelController draws)."""
    eye = rig.r15.eye_b
    cam = A.camera(coll, "CAM_FP", eye, eye + Vector((0, -10, 0)), fov_deg=72)
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(A.ASSETS / "melee" / spec.WEAPON / f"{spec.WEAPON}.glb"))
    new = [o for o in bpy.data.objects if o not in before]
    vm = A.empty("VM_Weapon", Vector((0, 0, 0)), coll, 0.1)
    vm_parts = {}
    for o in new:
        for uc in o.users_collection:
            uc.objects.unlink(o)
        coll.objects.link(o)
        if o.parent is None or o.parent not in new:
            o.parent = vm
        vm_parts[o.name.split(".")[0]] = o
    sleeve = A.box("VM_Sleeve", (1.0, 1.0, 1.0), Vector((0, 0, 0)), A.material("M_VM_Sleeve", (34, 36, 42)), coll, 0)
    hand = A.box("VM_Hand", (1.0, 1.0, 1.0), Vector((0, 0, 0)), A.material("M_VM_Hand", (236, 214, 178)), coll, 0)
    scale = 0.45
    ds = A.WEAPON_SCALE.get(spec.WEAPON, 1.0)
    shoulder_cam = Vector((1.05, -1.9, 0.6)) * scale          # off screen, below and right of the camera
    n = spec.END_FRAME
    for f in range(n + 1):
        t = f / A.FPS
        s = fp(t)
        px, py, pz, qx, qy, qz, qw = s["grip"]
        from mathutils import Quaternion
        g = Matrix.Translation(Vector((px, py, pz)) * scale) @ Quaternion((qw, qx, qy, qz)).to_matrix().to_4x4()
        world = cam.matrix_world @ g @ A.M4 @ Matrix.Scale(scale * ds, 4)
        vm.matrix_world = world
        vm.keyframe_insert("location", frame=f)
        vm.keyframe_insert("rotation_quaternion", frame=f)
        vm.keyframe_insert("scale", frame=f)
        # the baton's shaft follows the third-person timing
        for name in ("Shaft_Inner", "Coil"):
            if name in vm_parts and name in rig.weapon_parts:
                bpy.context.scene.frame_set(f)
                vm_parts[name].location = rig.weapon_parts[name].location.copy()
                vm_parts[name].keyframe_insert("location", frame=f)
        wrist = cam.matrix_world @ g @ Vector((0, 0.08 * scale, 0.05 * scale))
        sh = cam.matrix_world @ shoulder_cam
        d = wrist - sh
        thick = 0.6 * scale
        rot = d.to_track_quat("Z", "Y")
        sleeve.matrix_world = Matrix.Translation(sh + d / 2) @ rot.to_matrix().to_4x4() @ \
            Matrix.Diagonal((thick, thick, max(d.length - 0.25 * scale, 0.05), 1.0))
        hand.matrix_world = Matrix.Translation(wrist) @ rot.to_matrix().to_4x4() @ \
            Matrix.Diagonal((0.5 * scale, 0.5 * scale, 0.5 * scale, 1.0))
        for o in (sleeve, hand):
            o.rotation_mode = "QUATERNION"
            o.keyframe_insert("location", frame=f)
            o.keyframe_insert("rotation_quaternion", frame=f)
            o.keyframe_insert("scale", frame=f)
    return cam, [vm, sleeve, hand] + list(vm_parts.values())


def contact_sheet(paths, out_path, cols=4):
    """Tiles same-size PNGs left to right, top to bottom, into one PNG (the key-pose review sheet)."""
    import numpy as np
    imgs = [bpy.data.images.load(str(p)) for p in paths if Path(p).exists()]
    if not imgs:
        return
    w, h = imgs[0].size
    rows = (len(imgs) + cols - 1) // cols
    sheet = np.zeros((rows * h, cols * w, 4), dtype=np.float32)
    for i, im in enumerate(imgs):
        px = np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)
        r = rows - 1 - i // cols                 # Blender images start at the bottom row
        c = i % cols
        sheet[r * h:(r + 1) * h, c * w:(c + 1) * w] = px
        bpy.data.images.remove(im)
    out = bpy.data.images.new("KeySheet", cols * w, rows * h, alpha=True)
    out.pixels[:] = sheet.ravel()
    out.filepath_raw = str(out_path)
    out.file_format = "PNG"
    out.save()
    bpy.data.images.remove(out)


def build_one(pid, do_renders, do_stills=False):
    spec = importlib.import_module(f"power_{pid}")
    out = A.OUT / pid
    scene = A.reset_scene()
    coll = A.collection(spec.ACTION)
    r15 = A.R15()
    A.log(f"{pid}: rig from {r15.source}; HRP centre {r15.hrp_y:.3f}, HipHeight {r15.hip_height:.3f}")
    rig = A.Rig(scene, r15, coll)
    rig.add_controls(coll)
    rig.attach_weapon(spec.WEAPON, coll, spec.TIP_SOCKET)
    A.floor(coll)
    scene.frame_start, scene.frame_end = 0, spec.END_FRAME

    # 1. block the poses with stepped keys
    for pose in spec.POSES:
        A.apply_pose(rig, pose, rig.tip_local)
    if rig.arm.animation_data and rig.arm.animation_data.action:
        rig.arm.animation_data.action.name = f"{spec.ACTION}_Controls"
    A.set_interpolation(keyed_objects(rig), "CONSTANT")
    block_info, block_problems = A.run_checks(rig, scene, spec, spec.END_FRAME / A.FPS)
    A.log(f"{pid}: blocking {block_info}")
    A.bake(rig, scene, f"{spec.ACTION}_Blocking", spec.END_FRAME, (spec.CONTACT_SECONDS,))

    # 2. smooth the windup and recovery, keep the strike crisp
    A.set_interpolation(keyed_objects(rig), "BEZIER", keep_linear_into=spec.LINEAR_INTO_CONTACT)
    info, problems = A.run_checks(rig, scene, spec, spec.END_FRAME / A.FPS)
    A.log(f"{pid}: final {info}")
    final_action = A.bake(rig, scene, spec.ACTION, spec.END_FRAME, (spec.CONTACT_SECONDS,))

    fp = A.fp_interpolator(spec.FP_KEYS, spec.CONTACT_SECONDS)
    cues = dict(spec.CUES)
    data = A.export(rig, scene, spec, out / f"{pid}.anim.json", spec.END_FRAME / A.FPS, fp, cues, info)
    A.log(f"{pid}: exported {len(data['samples'])} samples to {pid}.anim.json")

    # preview pieces: the ring at the impact point, the first-person rig
    s = A.sample(rig, scene, spec.CONTACT_SECONDS)
    centre = Vector((s["tip"].x, s["tip"].y, 0.02))
    power_color = {"kinetic_pulse": (255, 162, 26), "glacial_slam": (53, 230, 255), "shadow_dash": (150, 80, 255),
                   "magma_eruption": (255, 106, 20)}[pid]
    fx = ring(coll, centre, power_color)
    key_ring(fx, spec.CONTACT_SECONDS, 0.35, 5 * A.STUDS_PER_M)
    fp_cam, fp_objs = build_fp_preview(rig, spec, coll, fp)
    for o in fp_objs:
        o.hide_render = True
        o.hide_viewport = True
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(out / f"{pid}.blend"), check_existing=False, compress=True)
    bak = (out / f"{pid}.blend").with_suffix(".blend1")
    if bak.exists():
        bak.unlink()

    if do_renders or do_stills:
        A.play(rig, final_action)
        A.setup_render(scene)
        A.add_lights(coll)
        rdir = out / "renders"
        obs_at = getattr(spec, "OBSERVER_TARGET", (-0.2, -1.0, 1.4))
        obs = A.camera(coll, "CAM_Observer", Vector((-9.5, -9.5, 4.2)) + Vector(obs_at) - Vector((-0.2, -1.0, 1.4)),
                       Vector(obs_at), lens=32)
        side = A.camera(coll, "CAM_Side", Vector((-13.0, Vector(obs_at).y, 2.6)) + Vector((0, 0, Vector(obs_at).z - 1.4)),
                        Vector(obs_at), lens=32)
        scene.render.image_settings.file_format = "PNG"

        def still(t, cam, path):
            scene.frame_set(int(math.floor(t * A.FPS + 1e-6)), subframe=(t * A.FPS + 1e-6) % 1)
            scene.camera = cam
            scene.render.filepath = str(path)
            bpy.ops.render.render(write_still=True)

        # contact stills (observer and side), then the key poses side by side for review
        still(spec.CONTACT_SECONDS, obs, rdir / f"{pid}_contact.png")
        still(spec.CONTACT_SECONDS, side, rdir / f"{pid}_contact_side.png")
        if do_stills:
            res = (scene.render.resolution_x, scene.render.resolution_y)
            scene.render.resolution_x, scene.render.resolution_y = 400, 300
            kdir = rdir / f"{pid}_keys"
            for cam_name, cam in (("side", side), ("obs", obs)):
                paths = []
                for t in getattr(spec, "KEY_STILLS", ()):
                    paths.append(kdir / f"{cam_name}_{int(round(t * 1000)):04d}.png")
                    still(t, cam, paths[-1])
                contact_sheet(paths, rdir / f"{pid}_keys_{cam_name}.png")
            scene.render.resolution_x, scene.render.resolution_y = res
    if do_renders:
        A.render_clip(scene, obs, rdir / f"{pid}_observer", 0, spec.END_FRAME)
        # first person: hide the third-person body and weapon, show the viewmodel
        for o in list(rig.part_objs.values()) + [rig.weapon] + list(rig.weapon_parts.values()):
            o.hide_render = True
        for o in fp_objs:
            o.hide_render = False
        A.render_clip(scene, fp_cam, rdir / f"{pid}_fp", 0, spec.END_FRAME)
    for p in problems:
        A.log(f"{pid}: PROBLEM {p}")
    A.log(f"{pid}: {'FAILED' if problems else 'ok'}")
    return problems


def main():
    only = arg("--only")
    ids = only.split(",") if only else [p for p in ORDER if (HERE / f"power_{p}.py").exists()]
    failed = {}
    for pid in ids:
        if pid not in ORDER:
            raise SystemExit(f"unknown power {pid!r}; known: {ORDER}")
        problems = build_one(pid, "--renders" in ARGS, "--stills" in ARGS)
        if problems:
            failed[pid] = problems
    if failed:
        raise SystemExit(f"animation checks failed for {sorted(failed)}")


try:
    main()
except SystemExit:
    raise
except BaseException:
    traceback.print_exc()
    sys.exit(1)
