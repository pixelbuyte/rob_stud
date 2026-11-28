"""FROSTLINE - lighting, world, cameras and QC renders (EEVEE)."""
import math
import os

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
RENDER_DIR = os.path.normpath(os.path.join(HERE, "..", "renders"))


def srgb(h):
    h = h.lstrip('#')
    c = [int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]
    return tuple(((x + 0.055) / 1.055) ** 2.4 if x > 0.04045 else x / 12.92 for x in c) + (1.0,)


def _set(obj, attr, val):
    try:
        setattr(obj, attr, val)
    except Exception:
        pass


def setup_render(scene, samples=64, res=(1920, 1080), safe=False):
    scene.render.engine = 'BLENDER_EEVEE'
    scene.render.resolution_x, scene.render.resolution_y = res
    scene.render.resolution_percentage = 100
    scene.render.film_transparent = False
    ee = scene.eevee
    _set(ee, "taa_render_samples", samples)
    _set(ee, "use_shadows", True)
    _set(ee, "shadow_ray_count", 2)
    _set(ee, "shadow_step_count", 6)
    _set(ee, "use_raytracing", not safe)
    if safe:
        _set(ee, "shadow_pool_size", '256')
    _set(ee, "volumetric_tile_size", '8')
    _set(ee, "volumetric_end", 1500.0)
    _set(ee, "volumetric_samples", 48)
    _set(ee, "use_volumetric_shadows", False)
    _set(ee, "fast_gi_distance", 6.0)
    try:
        ee.ray_tracing_options.resolution_scale = '2'
        ee.ray_tracing_options.trace_max_roughness = 0.5
    except Exception:
        pass
    _set(ee, "use_fast_gi", True)
    _set(ee, "fast_gi_method", 'GLOBAL_ILLUMINATION')
    vs = scene.view_settings
    _set(vs, "view_transform", 'AgX')
    for look in ('AgX - Medium High Contrast', 'Medium High Contrast'):
        try:
            vs.look = look
            break
        except Exception:
            pass
    vs.exposure = -0.2
    scene.render.image_settings.file_format = 'PNG'
    scene.render.image_settings.color_mode = 'RGB'


def setup_world(scene, haze=0.0012):
    w = scene.world
    w.use_nodes = True
    nt = w.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new('ShaderNodeOutputWorld')
    tc = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    bg = nt.nodes.new('ShaderNodeBackground')
    nt.links.new(tc.outputs['Generated'], sep.inputs['Vector'])
    nt.links.new(sep.outputs['Z'], ramp.inputs['Fac'])
    cr = ramp.color_ramp
    cr.elements[0].position = 0.0
    cr.elements[0].color = srgb("#D7E0EC")
    cr.elements[1].position = 0.55
    cr.elements[1].color = srgb("#8FB4DA")
    e = cr.elements.new(0.08)
    e.color = srgb("#C9D8EA")
    nt.links.new(ramp.outputs['Color'], bg.inputs['Color'])
    bg.inputs['Strength'].default_value = 0.9
    nt.links.new(bg.outputs['Background'], out.inputs['Surface'])
    if haze > 0:
        vol = nt.nodes.new('ShaderNodeVolumePrincipled')
        vol.inputs['Color'].default_value = srgb("#DCE6F0")
        vol.inputs['Density'].default_value = haze
        vol.inputs['Anisotropy'].default_value = 0.3
        nt.links.new(vol.outputs['Volume'], out.inputs['Volume'])


def add_sun(scene, az_from=205.0, elev=32.0, strength=4.5, color="#FFF1DE", angle=4.0):
    ld = bpy.data.lights.new("FL_Sun", 'SUN')
    ld.energy = strength
    ld.color = srgb(color)[:3]
    ld.angle = math.radians(angle)
    _set(ld, "use_shadow", True)
    ob = bpy.data.objects.new("FL_Sun", ld)
    scene.collection.objects.link(ob)
    # light travels away from az_from (compass deg, 0 = north, 90 = east)
    a = math.radians(az_from)
    to = Vector((-math.sin(a), -math.cos(a), 0)) * math.cos(math.radians(elev)) + Vector((0, 0, -math.sin(math.radians(elev))))
    ob.rotation_euler = to.to_track_quat('-Z', 'Y').to_euler()
    return ob


def aim_sun(ob, az_from, elev):
    a = math.radians(az_from)
    to = Vector((-math.sin(a), -math.cos(a), 0)) * math.cos(math.radians(elev)) + Vector((0, 0, -math.sin(math.radians(elev))))
    ob.rotation_euler = to.to_track_quat('-Z', 'Y').to_euler()


def composite_bg(path, hexcol):
    import numpy as np
    img = bpy.data.images.load(path, check_existing=False)
    w, h = img.size
    a = np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4)
    bg = np.array([int(hexcol.lstrip('#')[i:i + 2], 16) / 255.0 for i in (0, 2, 4)], dtype=np.float32)
    al = a[..., 3:4]
    a[..., :3] = a[..., :3] * al + bg * (1 - al)
    a[..., 3] = 1.0
    img.pixels.foreach_set(np.ascontiguousarray(a).ravel())
    img.save()
    bpy.data.images.remove(img)


def camera(scene, name, loc, target, lens=28.0, ortho=None, clip_end=3000.0):
    cd = bpy.data.cameras.get(name) or bpy.data.cameras.new(name)
    cd.clip_end = clip_end
    cd.clip_start = 0.1
    if ortho:
        cd.type = 'ORTHO'
        cd.ortho_scale = ortho
    else:
        cd.type = 'PERSP'
        cd.lens = lens
    ob = bpy.data.objects.get(name)
    if ob is None:
        ob = bpy.data.objects.new(name, cd)
        scene.collection.objects.link(ob)
    ob.location = loc
    d = Vector(target) - Vector(loc)
    ob.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    return ob


def render(scene, cam, filename, res=None, bg=None):
    os.makedirs(RENDER_DIR, exist_ok=True)
    if res:
        scene.render.resolution_x, scene.render.resolution_y = res
    scene.camera = cam
    scene.render.filepath = os.path.join(RENDER_DIR, filename)
    scene.render.film_transparent = bool(bg)
    scene.render.image_settings.color_mode = 'RGBA' if bg else 'RGB'
    bpy.ops.render.render(write_still=True)
    if bg:
        composite_bg(scene.render.filepath, bg)
        scene.render.film_transparent = False
        scene.render.image_settings.color_mode = 'RGB'
    check_frame(scene.render.filepath)


def check_frame(path):
    """Fail loudly on blank/flat frames (seen when the AMD OpenGL driver loses its context)."""
    import numpy as np
    img = bpy.data.images.load(path, check_existing=False)
    a = np.array(img.pixels[:], dtype=np.float32).reshape(img.size[1], img.size[0], 4)[..., :3]
    bpy.data.images.remove(img)
    lum = a.mean(axis=2)
    mean, std = float(lum.mean()), float(lum.std())
    print(f"FRAMECHECK {os.path.basename(path)} mean={mean:.3f} std={std:.3f}")
    if mean < 0.03 or std < 0.03:
        raise RuntimeError(f"blank or flat frame: {path} (mean {mean:.3f}, std {std:.3f})")
    print("RENDERED", scene.render.filepath)
