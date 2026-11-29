"""BLACKLINE gear lane generator: melee items and gadgets.

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup --python-exit-code 1 ^
        --python blackline/blender/gear/build_gear.py -- [--only shadow_tanto] [--renders] [--no-export]

For each asset: build parts + sockets -> shared UV atlas -> painted PBR textures + skin PNGs -> materials ->
<id>.rig.json -> <id>.glb (+ re-import verification, raises on failure) -> <id>.blend -> optional Cycles-CPU QC renders
(hero, side/top ortho, hands rig check, moved-parts rig check, skin strip, reference comparison).
Outputs: blackline/assets/<melee|gadgets>/<id>/
"""
import argparse
import math
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
for m in [k for k in sys.modules if k.startswith("gear_")]:
    del sys.modules[m]

import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import gear_lib as gl  # noqa: E402

ASSETS = ["shadow_tanto", "recon_drone", "breach_charge", "phantom_karambit", "decoy_projector", "ghost_module"]
MODULES = {"shadow_tanto": "gear_tanto", "recon_drone": "gear_drone", "breach_charge": "gear_charge",
           "phantom_karambit": "gear_karambit", "decoy_projector": "gear_decoy", "ghost_module": "gear_ghost"}


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--only", default="")
    p.add_argument("--renders", action="store_true")
    p.add_argument("--no-export", action="store_true")
    p.add_argument("--samples", type=int, default=48)
    p.add_argument("--threads", type=int, default=4)
    return p.parse_args(argv)


# ----------------------------------------------------------------------------------------------------------------------
def frame(asset):
    mn, mx = asset.rig["bboxMin"], asset.rig["bboxMax"]
    c = Vector([(a + b) / 2 for a, b in zip(mn, mx)])
    size = max(b - a for a, b in zip(mn, mx))
    return c, size, mn, mx


def renders(asset, spec, args):
    scene = bpy.context.scene
    gl.setup_cycles(scene, samples=args.samples, threads=args.threads)
    rc = gl.gk.new_collection("RENDER_RIG")
    c, size, mn, mx = frame(asset)
    gl.studio(scene, rc, size, mn[2] - 0.22 * size)
    rdir = asset.out / "renders"
    shots = {}
    hero_dir = Vector(spec.get("hero_dir", (1.0, 0.30, 0.55))).normalized()
    dist = spec.get("hero_dist", 1.9)  # camera distance in multiples of the largest bbox side
    hero = gl.cam_look(scene, rc, "CAM_Hero", c + hero_dir * size * dist, c, up=spec.get("hero_up", (0, 0, 1)), lens=50)
    gl.do_render(scene, hero, rdir / "hero.png")
    shots["hero"] = rdir / "hero.png"
    side = gl.cam_look(scene, rc, "CAM_Side", c + Vector((size * 3, 0, 0)), c, ortho=size * 1.15)
    gl.do_render(scene, side, rdir / "side_ortho.png")
    top = gl.cam_look(scene, rc, "CAM_Top", c + Vector((0, 0, size * 3)), c, up=(-1, 0, 0), ortho=size * 1.15)
    gl.do_render(scene, top, rdir / "top_ortho.png")

    # --- rig check 1: proxy hands at Grip (+ Support)
    skin_mat = gl.bpy.data.materials.new("M_Skin")
    skin_mat.use_nodes = True
    skin_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*gl.srgb_to_lin(gl.hexc("#E0B48C")), 1)
    sleeve_mat = gl.bpy.data.materials.new("M_Sleeve")
    sleeve_mat.use_nodes = True
    sleeve_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (*gl.srgb_to_lin(gl.hexc("#2B2D31")), 1)
    hands = []
    wear = spec.get("wear_proxy")  # worn items: a torso block behind the mount instead of a hand
    if wear:
        torso_mat = gl.bpy.data.materials.new("M_Torso")
        torso_mat.use_nodes = True
        torso_mat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (
            *gl.srgb_to_lin(gl.hexc("#6E747C")), 1)
        tp = gl.Part("Torso_Proxy")
        p = Vector(asset.sockets["Grip"])
        tp.cbox(p + Vector((0, wear["size"][1] / 2, 0)) + Vector(wear.get("offset", (0, 0, 0))), wear["size"], "skin")
        ob = tp.to_object(rc)
        ob.data.materials.append(torso_mat)
        hands.append(ob)
    for s in ([] if wear else spec.get("hand_sockets", ["Grip"])):
        if s not in asset.sockets:
            continue
        p = Vector(asset.sockets[s])
        hp = gl.Part(f"Hand_{s}")
        hp.cbox(p, (0.9, 0.9, 0.9), "skin")
        sp = gl.Part(f"Sleeve_{s}")
        sp.cbox(p + Vector((0, 0.45 + 1.3, -0.15)), (1.0, 2.6, 1.0), "sleeve")
        for prt, mat in ((hp, skin_mat), (sp, sleeve_mat)):
            ob = prt.to_object(rc)
            ob.data.materials.append(mat)
            hands.append(ob)
    for o in asset.objects.values():  # make the item readable through the proxy hand
        pass
    hcam_dir = Vector(spec.get("hands_dir", (1.0, -0.75, 0.55))).normalized()
    hc = Vector((c.x, (mn[1] + 1.6) / 2, c.z))
    span = (1.6 - mn[1])
    if "hands_target" in spec:  # items held from above (charge handle): aim at the item, not along the arm
        hc = Vector(spec["hands_target"])
    hcam = gl.cam_look(scene, rc, "CAM_Hands", hc + hcam_dir * span * spec.get("hands_dist", 1.7), hc, lens=40)
    gl.do_render(scene, hcam, rdir / "rigcheck_hands.png")
    for ob in hands:
        ob.hide_render = True

    # --- rig check 2: moved parts
    moves = spec.get("rig_moves", {})
    saved = {}
    for name, (axis, deg, offset) in moves.items():
        ob = asset.objects[name]
        saved[name] = ob.matrix_world.copy()
        rot = Matrix.Rotation(math.radians(deg), 4, axis)
        ob.matrix_world = Matrix.Translation(ob.matrix_world.translation + Vector(offset)) @ (
            ob.matrix_world.to_3x3().to_4x4() @ rot)
    if moves:
        mcam = gl.cam_look(scene, rc, "CAM_Moved", c + Vector(spec.get("moved_dir", (1.0, 0.6, 0.9))).normalized()
                           * size * dist, c, lens=50)
        gl.do_render(scene, mcam, rdir / "rigcheck_moved.png")
        for name, m in saved.items():
            asset.objects[name].matrix_world = m

    # --- skin strip
    if spec["category"] == "melee" or spec.get("skin_strip"):
        node = asset.materials["main"].node_tree.nodes["BaseColor"]
        glow_bsdf = asset.materials["glow"].node_tree.nodes["Principled BSDF"]
        scene.render.resolution_x, scene.render.resolution_y = 960, 540
        paths = []
        for sk in spec["skins"]:
            node.image = asset.skin_imgs[sk["tier"]]
            col = gl.srgb_to_lin([v / 255.0 for v in sk["glow"]])
            glow_bsdf.inputs["Emission Color"].default_value = (*col, 1)
            glow_bsdf.inputs["Base Color"].default_value = (*col, 1)
            glow_bsdf.inputs["Emission Strength"].default_value = 0.6 if sk["tier"] == "standard" else 9.0
            pth = rdir / f"skin_{sk['tier']}.png"
            gl.do_render(scene, hero, pth)
            paths.append(pth)
        gl.tile_images(paths, rdir / "skin_strip.png", cols=4)
        node.image = asset.base_img
        scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    # --- comparison with the sheet's final panel
    ref = gl.REF_DIR / spec["reference"]
    gl.gkr.compare(ref, shots["hero"], rdir / "compare_hero.png", height=600, crop=spec.get("ref_crop"))

    # --- UI icon: 256x256 orthographic front view on a transparent background
    if spec.get("icon"):
        for ob in rc.objects:
            if ob.name.startswith("Floor"):
                ob.hide_render = True
        scene.render.film_transparent = True
        scene.render.resolution_x = scene.render.resolution_y = 256
        ext = max(mx[0] - mn[0], mx[2] - mn[2])
        icam = gl.cam_look(scene, rc, "CAM_Icon", c + Vector((0, -size * 3, 0)), c, ortho=ext * 1.12)
        gl.do_render(scene, icam, rdir / "icon.png")
        scene.render.film_transparent = False
        scene.render.resolution_x, scene.render.resolution_y = 1280, 720


# ----------------------------------------------------------------------------------------------------------------------
def build_one(asset_id, args):
    t0 = time.time()
    gl.gk.reset_scene()
    mod = __import__(MODULES[asset_id])
    spec = mod.SPEC
    asset = gl.Asset(spec)
    asset.ensure_tracker()
    asset.build()
    asset.texture()
    rig = asset.write_rig()
    L = rig["bboxMax"][1] - rig["bboxMin"][1]
    W = rig["bboxMax"][0] - rig["bboxMin"][0]
    gl.log(f"{asset_id}: {rig['trisTotal']} tris (budget {spec['budget']}), size X {W:.3f} Y {L:.3f} Z "
           f"{rig['bboxMax'][2] - rig['bboxMin'][2]:.3f}")
    asset.save_blend()
    if args.renders:
        renders(asset, spec, args)
        asset.save_blend()
    if not args.no_export:
        glb = asset.export()
        asset.verify(glb)
    gl.log(f"{asset_id} done in {time.time() - t0:.0f}s")


def main():
    args = parse()
    ids = [args.only] if args.only else ASSETS
    for i in ids:
        if i not in MODULES:
            raise SystemExit(f"unknown asset {i}")
        build_one(i, args)


main()
