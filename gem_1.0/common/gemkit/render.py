"""QC render helpers: cameras, light rigs (from module light anchors), EEVEE settings, reference comparisons."""

import math
from pathlib import Path

import bpy
import numpy as np
from mathutils import Vector

from . import texgen as tg


def look_at(obj, target):
    d = Vector(target) - obj.location
    obj.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def make_camera(scene, name, shot, collection):
    cam_data = bpy.data.cameras.get(name) or bpy.data.cameras.new(name)
    cam = bpy.data.objects.get(name) or bpy.data.objects.new(name, cam_data)
    if cam.name not in collection.objects:
        collection.objects.link(cam)
    cam.location = Vector(shot["location"])
    look_at(cam, shot["target"])
    if shot["kind"] == "ortho":
        cam_data.type = "ORTHO"
        cam_data.ortho_scale = shot["ortho"]
    else:
        cam_data.type = "PERSP"
        cam_data.lens = shot.get("lens", 28.0)
    cam_data.clip_start = 0.1
    cam_data.clip_end = 3000.0
    return cam


def setup_eevee(scene, samples=64):
    scene.render.engine = "BLENDER_EEVEE"
    ee = scene.eevee
    ee.taa_render_samples = samples
    for attr, val in (("use_shadows", True), ("use_raytracing", True), ("shadow_ray_count", 2),
                      ("shadow_step_count", 8), ("use_fast_gi", True), ("fast_gi_distance", 12.0)):
        if hasattr(ee, attr):
            try:
                setattr(ee, attr, val)
            except (TypeError, AttributeError):
                pass
    scene.render.film_transparent = False
    scene.view_settings.view_transform = "AgX"
    try:
        scene.view_settings.look = "AgX - Medium High Contrast"
    except TypeError:
        pass
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_mode = "RGB"


def world_rig(scene, sky_rgb, ambient_rgb, strength_cam=1.0, strength_light=1.0, name="GEM_World"):
    """World: what the camera sees (sky gradient) differs from what lights the scene (ambient)."""
    w = bpy.data.worlds.get(name) or bpy.data.worlds.new(name)
    scene.world = w
    nt = w.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputWorld")
    lp = nt.nodes.new("ShaderNodeLightPath")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    sep = nt.nodes.new("ShaderNodeSeparateXYZ")
    ramp = nt.nodes.new("ShaderNodeValToRGB")
    nt.links.new(tc.outputs["Generated"], sep.inputs[0])
    nt.links.new(sep.outputs["Z"], ramp.inputs[0])
    ramp.color_ramp.elements[0].position = 0.45
    ramp.color_ramp.elements[0].color = (*[c * 1.6 for c in sky_rgb], 1)
    ramp.color_ramp.elements[1].position = 0.8
    ramp.color_ramp.elements[1].color = (*[c * 0.5 for c in sky_rgb], 1)
    bg_cam = nt.nodes.new("ShaderNodeBackground")
    bg_cam.inputs["Strength"].default_value = strength_cam
    nt.links.new(ramp.outputs["Color"], bg_cam.inputs["Color"])
    bg_amb = nt.nodes.new("ShaderNodeBackground")
    bg_amb.inputs["Color"].default_value = (*ambient_rgb, 1)
    bg_amb.inputs["Strength"].default_value = strength_light
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(lp.outputs["Is Camera Ray"], mix.inputs[0])
    nt.links.new(bg_amb.outputs[0], mix.inputs[1])
    nt.links.new(bg_cam.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return w


def sun(collection, name, rot_deg, energy, rgb, angle_deg=3.0):
    data = bpy.data.lights.get(name) or bpy.data.lights.new(name, "SUN")
    data.energy = energy
    data.color = rgb
    data.angle = math.radians(angle_deg)
    obj = bpy.data.objects.get(name) or bpy.data.objects.new(name, data)
    if obj.name not in collection.objects:
        collection.objects.link(obj)
    obj.rotation_euler = tuple(math.radians(a) for a in rot_deg)
    return obj


def anchor_lights(collection, anchors, scale=1.0, max_lights=400):
    """Blender lights for the module light anchors placed in the map. anchors: list of dicts with world pos,
    kind (spot | point | surface), color (0-255), brightness, range, angle."""
    made = []
    for i, a in enumerate(anchors[:max_lights]):
        kind = a.get("kind", "point")
        col = tuple(c / 255.0 for c in a.get("color", (255, 255, 255)))
        rng = a.get("range", 20.0)
        b = a.get("brightness", 1.0)
        if kind == "spot":
            data = bpy.data.lights.new(f"L{i:03d}", "SPOT")
            data.spot_size = math.radians(min(170.0, a.get("angle", 90.0)))
            data.spot_blend = 0.6
            data.energy = 60.0 * b * rng * scale
        elif kind == "surface":
            data = bpy.data.lights.new(f"L{i:03d}", "AREA")
            data.shape = "RECTANGLE"
            data.size, data.size_y = 5.8, 0.5
            data.energy = 45.0 * b * rng * scale
        else:
            data = bpy.data.lights.new(f"L{i:03d}", "POINT")
            data.energy = 40.0 * b * rng * scale
            data.shadow_soft_size = 0.3
        data.color = col
        if hasattr(data, "use_custom_distance"):
            data.use_custom_distance = True
            data.cutoff_distance = rng * 1.6
        obj = bpy.data.objects.new(f"L{i:03d}", data)
        obj.location = Vector(a["pos"])
        obj.rotation_euler = (0.0, 0.0, math.radians(a.get("rot", 0.0)))
        collection.objects.link(obj)
        made.append(obj)
    return made


def render(scene, camera, path, res, samples=None):
    scene.camera = camera
    scene.render.resolution_x, scene.render.resolution_y = res
    scene.render.resolution_percentage = 100
    if samples:
        scene.eevee.taa_render_samples = samples
    scene.render.filepath = str(path)
    bpy.ops.render.render(write_still=True, scene=scene.name)


def load_rgb(path, size=None):
    img = bpy.data.images.load(str(path), check_existing=False)
    if size:
        img.scale(*size)
    w, h = img.size
    px = np.array(img.pixels[:], np.float32).reshape(h, w, 4)[::-1, :, :3]
    bpy.data.images.remove(img)
    return px


def resize(a, h, w):
    """Bilinear resize of an (H, W, C) array."""
    ys = np.linspace(0, a.shape[0] - 1, h)
    xs = np.linspace(0, a.shape[1] - 1, w)
    y0 = np.floor(ys).astype(int)
    x0 = np.floor(xs).astype(int)
    y1 = np.minimum(y0 + 1, a.shape[0] - 1)
    x1 = np.minimum(x0 + 1, a.shape[1] - 1)
    fy = (ys - y0)[:, None, None]
    fx = (xs - x0)[None, :, None]
    top = a[y0][:, x0] * (1 - fx) + a[y0][:, x1] * fx
    bot = a[y1][:, x0] * (1 - fx) + a[y1][:, x1] * fx
    return (top * (1 - fy) + bot * fy).astype(np.float32)


def compare(ref_path, render_path, out_path, height=600, crop=None):
    """Side-by-side: reference (left, optionally cropped to fractions (x0, y0, x1, y1) from the top-left) |
    render (right), both scaled to `height`, thin divider."""
    a = load_rgb(ref_path)
    if crop:
        h, w = a.shape[:2]
        a = a[int(crop[1] * h):int(crop[3] * h), int(crop[0] * w):int(crop[2] * w)]
    b = load_rgb(render_path)
    a = resize(a, height, max(1, int(a.shape[1] * height / a.shape[0])))
    b = resize(b, height, max(1, int(b.shape[1] * height / b.shape[0])))
    gap = np.full((height, 8, 3), 0.05, np.float32)
    tg.save_png(np.concatenate([a, gap, b], 1), Path(out_path))


def contact_sheet(paths, out_path, cols, tile_w):
    tiles = []
    for p in paths:
        img = bpy.data.images.load(str(p), check_existing=False)
        w, h = img.size
        bpy.data.images.remove(img)
        tiles.append(load_rgb(p, (tile_w, int(h * tile_w / w))))
    th = max(t.shape[0] for t in tiles)
    rows = math.ceil(len(tiles) / cols)
    sheet = np.full((rows * th + (rows - 1) * 6, cols * tile_w + (cols - 1) * 6, 3), 0.04, np.float32)
    for i, t in enumerate(tiles):
        r, c = divmod(i, cols)
        y, x = r * (th + 6), c * (tile_w + 6)
        sheet[y:y + t.shape[0], x:x + tile_w] = t
    tg.save_png(sheet, Path(out_path))
