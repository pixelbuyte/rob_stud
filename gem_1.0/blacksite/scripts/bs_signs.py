"""Signage atlas for Blacksite: renders T_Signs_Color.png (1024 x 1024, 4 x 4 cells of 256 px) from Blender text
objects with flat emission colours, plus a flat normal map and ORM. Sign modules map their front quad to a cell
rectangle with SIGN_UV[name] -> (u0, v0, u1, v1).

All sign text is original (fictional "Blacksite" site); no real brands.
"""

import math
from pathlib import Path

import bpy
import numpy as np

from gemkit import texgen as tg

ATLAS = 1024
CELLS = 4

# name: (col, row, wcells, hcells, background rgb, header (rgb, text, text rgb) | None, body text, body rgb, size)
SIGNS = {
    "Danger":     (0, 0, 2, 1, (0.92, 0.92, 0.90), ((0.70, 0.08, 0.06), "DANGER", (1, 1, 1)),
                   "HIGH VOLTAGE\nKEEP OUT", (0.05, 0.05, 0.05), 0.20),
    "Authorized": (2, 0, 2, 1, (0.95, 0.75, 0.10), ((0.05, 0.05, 0.05), "WARNING", (0.95, 0.75, 0.10)),
                   "AUTHORIZED\nPERSONNEL ONLY", (0.05, 0.05, 0.05), 0.20),
    "NoSmoking":  (0, 1, 1, 1, (0.93, 0.93, 0.91), ((0.70, 0.08, 0.06), "NO", (1, 1, 1)),
                   "SMOKING", (0.70, 0.08, 0.06), 0.22),
    "FireExit":   (1, 1, 1, 1, (0.05, 0.45, 0.20), None, "FIRE\nEXIT", (1, 1, 1), 0.36),
    "Dock01":     (2, 1, 1, 1, (0.12, 0.13, 0.12), None, "DOCK\n01", (0.95, 0.80, 0.20), 0.38),
    "Dock02":     (3, 1, 1, 1, (0.12, 0.13, 0.12), None, "DOCK\n02", (0.95, 0.80, 0.20), 0.38),
    "Dock03":     (0, 2, 1, 1, (0.12, 0.13, 0.12), None, "DOCK\n03", (0.95, 0.80, 0.20), 0.38),
    "B4":         (1, 2, 1, 1, (0.30, 0.33, 0.23), None, "B4", (0.88, 0.86, 0.78), 0.85),
    "Speed10":    (2, 2, 1, 1, (0.95, 0.95, 0.93), None, "10", (0.05, 0.05, 0.05), 0.75),
    "B1":         (3, 2, 1, 1, (0.30, 0.33, 0.23), None, "B1", (0.88, 0.86, 0.78), 0.85),
    "Blacksite":  (0, 3, 2, 1, (0.14, 0.15, 0.13), ((0.75, 0.55, 0.10), "BLACKSITE", (0.08, 0.08, 0.08)),
                   "INDUSTRIAL  HQ\nADMIN  - RECEPTION", (0.88, 0.86, 0.80), 0.20),
    "B2":         (2, 3, 1, 1, (0.30, 0.33, 0.23), None, "B2", (0.88, 0.86, 0.78), 0.85),
    "B3":         (3, 3, 1, 1, (0.30, 0.33, 0.23), None, "B3", (0.88, 0.86, 0.78), 0.85),
}


def sign_uv(name, inset=0.004):
    col, row, wc, hc = SIGNS[name][:4]
    u0 = col / CELLS + inset
    u1 = (col + wc) / CELLS - inset
    v1 = 1.0 - row / CELLS - inset
    v0 = 1.0 - (row + hc) / CELLS + inset
    return (u0, v0, u1, v1)


def sign_aspect(name):
    s = SIGNS[name]
    return s[2] / s[3]


def _emit_mat(name, rgb):
    m = bpy.data.materials.new(name)
    nt = m.node_tree
    nt.nodes.clear()
    o = nt.nodes.new("ShaderNodeOutputMaterial")
    e = nt.nodes.new("ShaderNodeEmission")
    lin = [c ** 2.2 for c in rgb]
    e.inputs["Color"].default_value = (*lin, 1.0)
    e.inputs["Strength"].default_value = 1.0
    nt.links.new(e.outputs[0], o.inputs[0])
    return m


def _plane(coll, name, x0, y0, x1, y1, z, mat):
    me = bpy.data.meshes.new(name)
    me.from_pydata([(x0, y0, z), (x1, y0, z), (x1, y1, z), (x0, y1, z)], [], [(0, 1, 2, 3)])
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def _text(coll, name, body, x, y, z, size, mat, max_w):
    cu = bpy.data.curves.new(name, "FONT")
    cu.body = body
    cu.size = size
    cu.align_x = "CENTER"
    cu.align_y = "CENTER"
    cu.space_line = 0.95
    try:
        cu.font = bpy.data.fonts.load("<builtin>")
    except Exception:  # noqa: BLE001
        pass
    ob = bpy.data.objects.new(name, cu)
    ob.location = (x, y, z)
    ob.data.materials.append(mat)
    coll.objects.link(ob)
    bpy.context.view_layer.update()
    w = ob.dimensions.x
    if w > max_w:
        s = max_w / w
        ob.scale = (s, s, 1)
    return ob


def render_atlas(tex_dir, log=print):
    """Render the atlas in a temporary scene (removed afterwards)."""
    main = bpy.context.window.scene if bpy.context.window else bpy.context.scene
    sc = bpy.data.scenes.new("SignAtlas")
    coll = sc.collection
    # 1 BU = one cell (cells span x 0..4, y 0..4 with row 0 at the top)
    for name, (col, row, wc, hc, bg, header, body, body_rgb, size) in SIGNS.items():
        x0, x1 = col, col + wc
        y1, y0 = CELLS - row, CELLS - row - hc
        m = 0.03
        _plane(coll, f"bg_{name}", x0 + m, y0 + m, x1 - m, y1 - m, 0.0, _emit_mat(f"bg_{name}", bg))
        # thin dark border
        _plane(coll, f"bd_{name}", x0, y0, x1, y1, -0.01, _emit_mat(f"bd_{name}", (0.08, 0.08, 0.08)))
        top = y1 - m
        if header:
            hrgb, htext, htrgb = header
            hh = 0.30 * hc
            _plane(coll, f"hd_{name}", x0 + m, top - hh, x1 - m, top, 0.01, _emit_mat(f"hd_{name}", hrgb))
            _text(coll, f"ht_{name}", htext, (x0 + x1) / 2, top - hh / 2, 0.02, hh * 0.7,
                  _emit_mat(f"htm_{name}", htrgb), (x1 - x0) * 0.85)
            top -= hh
        _text(coll, f"bt_{name}", body, (x0 + x1) / 2, (y0 + m + top) / 2, 0.02, size,
              _emit_mat(f"btm_{name}", body_rgb), (x1 - x0) * 0.86)
    cam_data = bpy.data.cameras.new("SignCam")
    cam_data.type = "ORTHO"
    cam_data.ortho_scale = CELLS
    cam = bpy.data.objects.new("SignCam", cam_data)
    cam.location = (CELLS / 2, CELLS / 2, 10)
    coll.objects.link(cam)
    sc.camera = cam
    w = bpy.data.worlds.new("SignWorld")
    w.color = (0, 0, 0)
    sc.world = w
    sc.render.engine = "BLENDER_EEVEE"
    sc.eevee.taa_render_samples = 16
    sc.render.resolution_x = sc.render.resolution_y = ATLAS
    sc.render.resolution_percentage = 100
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    out = tex_dir / "T_Signs_Color.png"
    sc.render.filepath = str(out)
    if bpy.context.window:
        bpy.context.window.scene = sc
    bpy.ops.render.render(write_still=True, scene=sc.name)
    if bpy.context.window:
        bpy.context.window.scene = main
    # dirt pass: multiply in some grime so signs are not pristine
    img = bpy.data.images.load(str(out))
    px = np.array(img.pixels[:], np.float32).reshape(ATLAS, ATLAS, 4)[::-1, :, :3]
    bpy.data.images.remove(img)
    grime = tg.u01(tg.fbm(ATLAS, 900, beta=2.4, fmin=4), -1.0, 3.0)
    streak = tg.u01(tg.fbm(ATLAS, 901, beta=2.2, fmin=4, aniso=(1, 6)), 0.0, 3.0)
    px = px * (1 - 0.22 * grime[..., None]) * (1 - 0.18 * streak[..., None])
    tg.save_png(px, out)
    flat = np.zeros((256, 256), np.float32)
    tg.save_png(tg.normal_map(flat, 1.0), tex_dir / "T_Signs_Normal.png", non_color=True)
    orm = np.stack([np.ones((256, 256)), np.full((256, 256), 0.55), np.zeros((256, 256))], -1)
    tg.save_png(orm, tex_dir / "T_Signs_ORM.png", non_color=True)
    # clean up the temporary scene and its data
    for ob in list(coll.objects):
        data = ob.data
        bpy.data.objects.remove(ob)
        if isinstance(data, bpy.types.Mesh):
            bpy.data.meshes.remove(data)
        elif isinstance(data, bpy.types.Curve):
            bpy.data.curves.remove(data)
        elif isinstance(data, bpy.types.Camera):
            bpy.data.cameras.remove(data)
    for m in [m for m in bpy.data.materials if m.name.startswith(("bg_", "bd_", "hd_", "htm_", "btm_"))]:
        bpy.data.materials.remove(m)
    bpy.data.worlds.remove(w)
    bpy.data.scenes.remove(sc)
    log("  texture Signs (atlas 1024px, %d signs)" % len(SIGNS))
