"""BLACKLINE weapon inventory icons - renders renders/icon.png for each gun from its exported GLB, the same mesh the
game imports (docs/blackline/EQUIPMENT_SPEC.md section 1: "the inventory icon ... rendered from the same model").

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/weapons/render_icons.py -- [--only <id>[,<id>]]

Per weapon: blackline/assets/weapons/<id>/renders/icon.png, 256 x 128, transparent background, pure orthographic side
view with the muzzle to the right (the gun's right-hand side, so painted text reads the right way round), the gun
filling the frame with a 4-pixel margin, flat lighting, and a 1-pixel dark outline so the silhouette reads on any
slot colour. It is rendered with Cycles on the CPU at four times the size and averaged down, so edges stay clean at
the 30 px height the quickbar shows it at.
The script reads <id>.glb and writes only renders/icon.png. It exits non-zero if a GLB is missing or an icon comes
out empty, cut off at the frame edge, or the wrong size.
"""

import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import wpn_lib as W  # noqa: E402

ORDER = ["ar47_vandal", "r90_striker", "sg12_breaker", "dmr14_hunter", "titan12", "p9_sidekick", "m45_enforcer",
         "vx9_specter", "sr7_longshot"]
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ICON_W, ICON_H, SUPER, MARGIN = 256, 128, 4, 4
OUTLINE_RGB, OUTLINE_ALPHA = (0.012, 0.012, 0.014), 0.9     # linear colour of the 1-pixel silhouette outline


def arg(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else default


def render_icon(gid):
    glb = W.ASSETS / gid / f"{gid}.glb"
    if not glb.exists():
        return [f"no GLB at {glb}"]
    scene = W.reset_scene()
    bpy.ops.import_scene.gltf(filepath=str(glb))
    meshes = [o for o in scene.objects if o.type == "MESH"]
    if not meshes:
        return ["the GLB has no meshes"]
    pts = [o.matrix_world @ v.co for o in meshes for v in o.data.vertices]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    length, height = hi.y - lo.y, hi.z - lo.z
    # orthographic scale is the frame's width in studs; fit whichever of length and height is tighter
    inner_w, inner_h = ICON_W - 2 * MARGIN, ICON_H - 2 * MARGIN
    studs_per_px = max(length / inner_w, height / inner_h)
    cy, cz = (lo.y + hi.y) / 2, (lo.z + hi.z) / 2

    W.setup_cycles(scene, 24)
    scene.render.resolution_x, scene.render.resolution_y = ICON_W * SUPER, ICON_H * SUPER
    scene.render.film_transparent = True
    scene.render.image_settings.color_mode = "RGBA"
    scene.cycles.use_denoising = False
    scene.cycles.filter_width = 1.0
    # flat, readable light: an even white surround, plus one soft light from the camera's side for a little form
    bg = scene.world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (1.0, 1.0, 1.0, 1.0)
    bg.inputs["Strength"].default_value = 1.6
    coll = W._collection(f"ICON_{gid}")
    sun = bpy.data.lights.new("IconSun", "SUN")
    sun.energy, sun.angle = 2.0, 1.0
    so = bpy.data.objects.new("IconSun", sun)
    so.rotation_euler = (Vector((0.9, 0.15, -0.45))).to_track_quat("-Z", "Y").to_euler()
    coll.objects.link(so)
    # camera on the gun's right-hand side (-X) looking along +X: screen right is -Y, the muzzle
    cam = W.camera(coll, "CAM_icon", (lo.x - 10.0, cy, cz), (0.0, cy, cz), ortho=studs_per_px * ICON_W)

    tmp = Path(tempfile.gettempdir()) / f"blackline_icon_{gid}.png"
    W.render(scene, cam, tmp)
    img = bpy.data.images.load(str(tmp))
    big = np.array(img.pixels[:], dtype=np.float64).reshape(ICON_H * SUPER, ICON_W * SUPER, 4)
    bpy.data.images.remove(img)
    tmp.unlink()
    # average the supersampled picture down with premultiplied alpha, so edges do not pick up a dark fringe
    a = big[..., 3:4]
    pre = (big[..., :3] * a).reshape(ICON_H, SUPER, ICON_W, SUPER, 3).mean(axis=(1, 3))
    alpha = a.reshape(ICON_H, SUPER, ICON_W, SUPER, 1).mean(axis=(1, 3))
    # a 1-pixel dark outline under the gun, so white and black parts both keep their silhouette on any slot colour
    halo = alpha[..., 0].copy()
    padded = np.pad(alpha[..., 0], 1)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            halo = np.maximum(halo, padded[1 + dy:1 + dy + ICON_H, 1 + dx:1 + dx + ICON_W])
    halo = halo[..., None] * OUTLINE_ALPHA
    pre = pre + np.array(OUTLINE_RGB) * halo * (1.0 - alpha)
    alpha = alpha + halo * (1.0 - alpha)
    rgb = np.where(alpha > 1e-6, pre / np.maximum(alpha, 1e-6), 0.0)
    small = np.concatenate([rgb, alpha], axis=2)

    problems = []
    rows = np.where(alpha[..., 0].max(axis=1) > 0.02)[0]
    cols = np.where(alpha[..., 0].max(axis=0) > 0.02)[0]
    if not len(rows) or not len(cols):
        problems.append("the icon is empty")
    else:
        if rows[0] == 0 or rows[-1] == ICON_H - 1 or cols[0] == 0 or cols[-1] == ICON_W - 1:
            problems.append("the gun touches the edge of the frame")
        fill_w, fill_h = (cols[-1] - cols[0] + 1) / ICON_W, (rows[-1] - rows[0] + 1) / ICON_H
        if max(fill_w, fill_h) < 0.90:
            problems.append(f"the gun does not fill the frame ({fill_w:.0%} of the width, {fill_h:.0%} of the height)")
        W.log(f"{gid}: icon covers {fill_w:.0%} of the width and {fill_h:.0%} of the height, "
              f"{(alpha[..., 0] > 0.5).mean():.0%} of the pixels")
    out = W.ASSETS / gid / "renders" / "icon.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    res = bpy.data.images.new(f"icon_{gid}", ICON_W, ICON_H, alpha=True)
    res.alpha_mode = "STRAIGHT"
    res.pixels.foreach_set(small.astype(np.float32).ravel())
    res.filepath_raw = str(out)
    res.file_format = "PNG"
    res.save()
    bpy.data.images.remove(res)
    check = bpy.data.images.load(str(out))
    if tuple(check.size) != (ICON_W, ICON_H) or check.channels != 4:
        problems.append(f"icon.png is {tuple(check.size)} with {check.channels} channels")
    bpy.data.images.remove(check)
    return problems


def main():
    only = arg("--only")
    ids = only.split(",") if only else list(ORDER)
    failed = {}
    for gid in ids:
        if gid not in ORDER:
            raise SystemExit(f"unknown weapon id {gid!r}; known: {ORDER}")
        problems = render_icon(gid)
        for p in problems:
            W.log(f"{gid}: PROBLEM {p}")
        W.log(f"{gid}: icon {'FAILED' if problems else 'ok'}")
        if problems:
            failed[gid] = problems
    if failed:
        raise SystemExit(f"icons failed for {sorted(failed)}")


try:
    main()
except SystemExit:
    raise
except BaseException:
    import traceback
    traceback.print_exc()
    sys.exit(1)
