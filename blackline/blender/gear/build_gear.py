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

ASSETS = ["shadow_tanto", "recon_drone", "breach_charge", "phantom_karambit", "decoy_projector", "ghost_module",
          "smoke_grenade", "flashbang", "raven_blade", "frost_axe", "tactical_baton", "obsidian_blade",
          "crimson_fang", "field_medkit", "tactical_tablet", "objective_case", "charm_obsidian_tag",
          "charm_arctic_fang", "charm_desert_compass", "charm_crimson_skull"]
MODULES = {"shadow_tanto": "gear_tanto", "recon_drone": "gear_drone", "breach_charge": "gear_charge",
           "phantom_karambit": "gear_karambit", "decoy_projector": "gear_decoy", "ghost_module": "gear_ghost",
           "smoke_grenade": "gear_throwables:SMOKE", "flashbang": "gear_throwables:FLASH",
           "raven_blade": "gear_raven", "frost_axe": "gear_frost_axe", "tactical_baton": "gear_baton",
           "obsidian_blade": "gear_obsidian", "crimson_fang": "gear_fang", "field_medkit": "gear_medkit",
           "tactical_tablet": "gear_tablet", "objective_case": "gear_case",
           "charm_obsidian_tag": "gear_charms:OBSIDIAN", "charm_arctic_fang": "gear_charms:ARCTIC",
           "charm_desert_compass": "gear_charms:DESERT", "charm_crimson_skull": "gear_charms:CRIMSON"}  # module[:SPEC attribute]


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--only", default="")
    p.add_argument("--renders", action="store_true")
    p.add_argument("--no-export", action="store_true")
    p.add_argument("--icon-only", action="store_true", help="render renders/icon.png only; no .blend, no GLB")
    p.add_argument("--samples", type=int, default=48)
    p.add_argument("--threads", type=int, default=4)
    return p.parse_args(argv)


# ----------------------------------------------------------------------------------------------------------------------
def frame(asset):
    mn, mx = asset.rig["bboxMin"], asset.rig["bboxMax"]
    c = Vector([(a + b) / 2 for a, b in zip(mn, mx)])
    size = max(b - a for a, b in zip(mn, mx))
    return c, size, mn, mx


def apply_display_pose(asset, spec):
    """Put moving parts in their in-use pose (spec display_pose). Returns {name: (rest, posed)} matrices."""
    posed = {}
    for name, (axis, deg, offset) in spec.get("display_pose", {}).items():
        ob = asset.objects[name]
        rest = ob.matrix_world.copy()
        ob.matrix_world = Matrix.Translation(ob.matrix_world.translation + Vector(offset)) @ (
            ob.matrix_world.to_3x3().to_4x4() @ Matrix.Rotation(math.radians(deg), 4, axis))
        posed[name] = (rest, ob.matrix_world.copy())
    if posed:
        bpy.context.view_layer.update()
    return posed


def render_icon(asset, spec, scene, rc):
    """renders/icon.png: 256 x 256, transparent, the item filling the frame, flat readable lighting.
    Melee: side view rolled so the item runs corner to corner. Gadgets: front three-quarter view.
    Spec overrides: icon_dir (item -> camera), icon_roll (degrees; the screen-right end rises)."""
    keep = set(asset.objects.values())
    hidden = []
    for ob in scene.objects:
        if ob not in keep and not ob.hide_render:
            ob.hide_render = True
            hidden.append(ob)
    # vertices in world space
    dg = bpy.context.evaluated_depsgraph_get()
    pts = []
    for ob in asset.objects.values():
        ev = ob.evaluated_get(dg)
        me = ev.to_mesh()
        pts += [ob.matrix_world @ v.co for v in me.vertices]
        ev.to_mesh_clear()
    mn = Vector([min(p[i] for p in pts) for i in range(3)])
    mx = Vector([max(p[i] for p in pts) for i in range(3)])
    ext = mx - mn
    melee = spec["category"] == "melee"
    cam_dir = Vector(spec.get("icon_dir", (-1.0, 0.0, 0.0) if melee else (0.35, -1.0, 0.30))).normalized()
    roll = math.radians(spec.get("icon_roll", (45.0 if ext.y > 2.5 * ext.z else 25.0) if melee else 0.0))
    d = -cam_dir
    right = d.cross(Vector((0, 0, 1))).normalized()
    up = right.cross(d).normalized()
    right, up = right * math.cos(roll) - up * math.sin(roll), up * math.cos(roll) + right * math.sin(roll)
    us = [p.dot(right) for p in pts]
    vs = [p.dot(up) for p in pts]
    ws = [p.dot(d) for p in pts]
    uc, vc = (min(us) + max(us)) / 2, (min(vs) + max(vs)) / 2
    span = max(max(us) - min(us), max(vs) - min(vs))
    loc = right * uc + up * vc + d * (min(ws) - span * 3)
    cam = gl.cam_look(scene, rc, "CAM_Icon", loc, loc + d, up=up, ortho=span * 1.06)
    # flat lighting: bright even world + a headlight sun along the view
    w = scene.world or bpy.data.worlds.new("GearWorld")
    scene.world = w
    w.use_nodes = True
    bg = w.node_tree.nodes.get("Background")
    old = (tuple(bg.inputs["Color"].default_value), bg.inputs["Strength"].default_value)
    bg.inputs["Color"].default_value = (1, 1, 1, 1)
    bg.inputs["Strength"].default_value = 0.9
    sd = bpy.data.lights.new("IconSun", "SUN")
    sd.energy = 2.2
    sd.angle = math.radians(20)
    sun = bpy.data.objects.new("IconSun", sd)
    rc.objects.link(sun)
    sun.matrix_world = cam.matrix_world
    scene.render.film_transparent = True
    scene.render.resolution_x = scene.render.resolution_y = spec.get("icon_size", 256)
    gl.do_render(scene, cam, asset.out / "renders" / "icon.png")
    scene.render.film_transparent = False
    bg.inputs["Color"].default_value, bg.inputs["Strength"].default_value = old
    bpy.data.objects.remove(sun)
    for ob in hidden:
        ob.hide_render = False


def icon_only(asset, spec, args):
    scene = bpy.context.scene
    gl.setup_cycles(scene, samples=args.samples, res=(256, 256), threads=args.threads)
    rc = gl.gk.new_collection("RENDER_RIG")
    posed = apply_display_pose(asset, spec)
    render_icon(asset, spec, scene, rc)
    for name, (rest, _) in posed.items():
        asset.objects[name].matrix_world = rest


def renders(asset, spec, args):
    scene = bpy.context.scene
    gl.setup_cycles(scene, samples=args.samples, threads=args.threads)
    rc = gl.gk.new_collection("RENDER_RIG")
    # display pose: show moving parts in their in-use position (e.g. an extended baton) for every shot except the
    # moved-parts check, which then shows the rest pose instead
    posed = apply_display_pose(asset, spec)
    c, size, mn, mx = frame(asset)
    if posed:
        bpy.context.view_layer.update()
        pts = [gl.eval_bbox(o) for o in asset.objects.values()]
        mn = [min(p[0][i] for p in pts) for i in range(3)]
        mx = [max(p[1][i] for p in pts) for i in range(3)]
        c = Vector([(a + b) / 2 for a, b in zip(mn, mx)])
        size = max(b - a for a, b in zip(mn, mx))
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
    if spec.get("hands_alpha"):  # small items sit inside the 0.9-stud proxy fist: see them through it
        skin_mat.node_tree.nodes["Principled BSDF"].inputs["Alpha"].default_value = spec["hands_alpha"]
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
    if not spec.get("skip_hands"):  # e.g. charms: they hang on a gun, no hand holds them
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
    if posed and not moves:  # moved-parts check = the rest pose, against the posed hero
        for name, (rest, _) in posed.items():
            asset.objects[name].matrix_world = rest
    if moves or posed:
        mcam = gl.cam_look(scene, rc, "CAM_Moved", c + Vector(spec.get("moved_dir", (1.0, 0.6, 0.9))).normalized()
                           * size * dist, c, lens=50)
        gl.do_render(scene, mcam, rdir / "rigcheck_moved.png")
        for name, m in saved.items():
            asset.objects[name].matrix_world = m
        for name, (_, pose) in posed.items():
            asset.objects[name].matrix_world = pose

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
        gl.tile_images(paths, rdir / "skin_strip.png", cols=min(4, len(paths)))
        node.image = asset.base_img
        scene.render.resolution_x, scene.render.resolution_y = 1280, 720
    # --- comparison with the sheet's final panel (only when the sheet is in docs/blackline/reference)
    if spec.get("reference") and (gl.REF_DIR / spec["reference"]).exists():
        gl.gkr.compare(gl.REF_DIR / spec["reference"], shots["hero"], rdir / "compare_hero.png", height=600,
                       crop=spec.get("ref_crop"))

    # --- inventory icon (every asset)
    render_icon(asset, spec, scene, rc)
    scene.render.resolution_x, scene.render.resolution_y = 1280, 720

    # back to the rest pose: the .blend and the GLB must match rig.json, not the display pose
    for name, (rest, _) in posed.items():
        asset.objects[name].matrix_world = rest
    bpy.context.view_layer.update()


# ----------------------------------------------------------------------------------------------------------------------
def build_one(asset_id, args):
    t0 = time.time()
    gl.gk.reset_scene()
    mod_name, _, attr = MODULES[asset_id].partition(":")
    spec = getattr(__import__(mod_name), attr or "SPEC")
    asset = gl.Asset(spec)
    asset.ensure_tracker()
    asset.build()
    asset.texture()
    if args.icon_only:  # leave the delivered rig.json, .blend and GLB untouched
        icon_only(asset, spec, args)
        gl.log(f"{asset_id} icon done in {time.time() - t0:.0f}s")
        return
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
        write_report(asset, spec, rig)
    gl.log(f"{asset_id} done in {time.time() - t0:.0f}s")


def write_report(asset, spec, rig):
    """<id>/report.json (qa-review): tris vs budget, origin check, object split, materials. Written only after the
    GLB re-import check passed, so every number here was confirmed against the exported file."""
    import json
    parts = rig["parts"]
    moving = {n: p["pivot"] for n, p in parts.items() if any(abs(v) > 1e-6 for v in p["pivot"]) or n in
              spec.get("rig_moves", {}) or n in spec.get("display_pose", {})}
    rdir = asset.out / "renders"
    report = {
        "asset": asset.id,
        "skills_used": ["prop-artist", "hard-surface", "materials", "qa-review"],
        "engine": "CYCLES (CPU)",
        "triangles_total": rig["trisTotal"],
        "triangle_budget": spec["budget"],
        "within_budget": rig["trisTotal"] <= spec["budget"],
        "objects": [{"name": n, "tris": p["tris"], "material": p["material"], "pivot": p["pivot"]} for n, p in parts.items()],
        "object_split": {"static": [n for n in parts if n not in moving], "separate_pivot": moving},
        "materials": sorted({p["material"] for p in parts.values()}),
        "origin_check": {"origin_is_grip": rig["sockets"].get("Grip") == [0.0, 0.0, 0.0],
                         "body_pivot": parts["Body"]["pivot"], "glb_reimport_verified": True},
        "lowest_point_z": rig["bboxMin"][2],
        "grounded": "n/a: handheld item, origin at the Grip per ASSET_CONTRACT; lowest_point_z is relative to it",
        "size_xyz": [round(b - a, 3) for a, b in zip(rig["bboxMin"], rig["bboxMax"])],
        "sockets": rig["sockets"],
        "renders": sorted(p.name for p in rdir.glob("*.png")),
    }
    (asset.out / "report.json").write_text(json.dumps(report, indent=2), newline="\n")
    gl.log(f"report.json: {rig['trisTotal']}/{spec['budget']} tris, objects {list(parts)}")


def main():
    args = parse()
    ids = [args.only] if args.only else ASSETS
    for i in ids:
        if i not in MODULES:
            raise SystemExit(f"unknown asset {i}")
        build_one(i, args)


main()
