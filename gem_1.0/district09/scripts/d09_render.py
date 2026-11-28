"""District 09 - lighting, world, cameras and QC renders (EEVEE)."""
import math
import os

import bpy
from mathutils import Euler, Vector

from d09_lib import ROOT, collection, log, srgb

REN = os.path.join(ROOT, 'renders')


def setup_world(scene, haze=0.0, strength=1.0):
    w = bpy.data.worlds.get('D09_Sky') or bpy.data.worlds.new('D09_Sky')
    scene.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    nt = w.node_tree
    nt.nodes.clear()
    L = nt.links
    out = nt.nodes.new('ShaderNodeOutputWorld')
    out.location = (900, 0)
    bg = nt.nodes.new('ShaderNodeBackground')
    bg.location = (650, 0)
    tc = nt.nodes.new('ShaderNodeTexCoord')
    tc.location = (-900, 0)
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    sep.location = (-700, 0)
    L.new(tc.outputs['Generated'], sep.inputs[0])
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    ramp.location = (-450, 150)
    cr = ramp.color_ramp
    cr.elements[0].position = 0.0
    cr.elements[0].color = srgb('#dfe3e0')       # horizon (and below)
    cr.elements[1].position = 0.12
    cr.elements[1].color = srgb('#c6d6e0')
    e = cr.elements.new(0.35)
    e.color = srgb('#a7c3d8')
    e = cr.elements.new(1.0)
    e.color = srgb('#7fa6c6')                    # zenith
    L.new(sep.outputs['Z'], ramp.inputs['Fac'])
    # clouds: noise on the view direction, masked above the horizon
    noise = nt.nodes.new('ShaderNodeTexNoise')
    noise.location = (-450, -200)
    noise.inputs['Scale'].default_value = 3.2
    noise.inputs['Detail'].default_value = 6.0
    try:
        noise.inputs['Roughness'].default_value = 0.6
    except KeyError:
        pass
    mp = nt.nodes.new('ShaderNodeMapping')
    mp.location = (-650, -200)
    mp.inputs['Scale'].default_value = (1.0, 1.0, 4.0)
    L.new(tc.outputs['Generated'], mp.inputs['Vector'])
    L.new(mp.outputs['Vector'], noise.inputs['Vector'])
    cramp = nt.nodes.new('ShaderNodeMapRange')
    cramp.location = (-250, -200)
    cramp.inputs['From Min'].default_value = 0.52
    cramp.inputs['From Max'].default_value = 0.72
    L.new(noise.outputs['Fac'], cramp.inputs['Value'])
    hz = nt.nodes.new('ShaderNodeMapRange')
    hz.location = (-250, -400)
    hz.inputs['From Min'].default_value = 0.02
    hz.inputs['From Max'].default_value = 0.18
    L.new(sep.outputs['Z'], hz.inputs['Value'])
    mul = nt.nodes.new('ShaderNodeMath')
    mul.operation = 'MULTIPLY'
    mul.location = (-50, -300)
    L.new(cramp.outputs['Result'], mul.inputs[0])
    L.new(hz.outputs['Result'], mul.inputs[1])
    mix = nt.nodes.new('ShaderNodeMix')
    mix.data_type = 'RGBA'
    mix.location = (200, 50)
    L.new(mul.outputs[0], mix.inputs['Factor'])
    L.new(ramp.outputs['Color'], mix.inputs['A'])
    mix.inputs['B'].default_value = srgb('#f4f1ea')
    L.new(mix.outputs['Result'], bg.inputs['Color'])
    bg.inputs['Strength'].default_value = strength
    L.new(bg.outputs['Background'], out.inputs['Surface'])
    if haze > 0:
        vol = nt.nodes.new('ShaderNodeVolumePrincipled')
        vol.location = (650, -250)
        vol.inputs['Density'].default_value = haze
        vol.inputs['Color'].default_value = srgb('#c9d2d6')
        L.new(vol.outputs['Volume'], out.inputs['Volume'])
    return w


def setup_sun(scene, az_deg=225.0, el_deg=35.0, strength=4.6, color='#FFE2B8'):
    sun = bpy.data.objects.get('D09_Sun')
    if sun is None:
        ld = bpy.data.lights.new('D09_Sun', 'SUN')
        sun = bpy.data.objects.new('D09_Sun', ld)
        collection('D09_Lighting').objects.link(sun)
    ld = sun.data
    ld.energy = strength
    ld.color = srgb(color)[:3]
    ld.angle = math.radians(2.0)
    # sun points along -Z of the object; az = compass direction the light comes FROM (0 = north, 90 = east)
    az = math.radians(az_deg)
    el = math.radians(el_deg)
    d = Vector((math.sin(az) * math.cos(el), math.cos(az) * math.cos(el), math.sin(el)))  # toward the sun
    sun.rotation_euler = (-d).to_track_quat('-Z', 'Y').to_euler()
    return sun


def setup_render(scene, res=(1920, 1080), samples=64):
    r = scene.render
    r.engine = 'BLENDER_EEVEE'
    r.resolution_x, r.resolution_y = res
    r.resolution_percentage = 100
    r.film_transparent = False
    r.image_settings.file_format = 'PNG'
    r.image_settings.color_mode = 'RGB'
    ee = scene.eevee
    ee.taa_render_samples = samples
    for attr, val in (('use_shadows', True), ('use_raytracing', True), ('use_gtao', True),
                      ('gtao_distance', 2.5), ('use_volumetric_shadows', False), ('volumetric_end', 600.0),
                      ('shadow_ray_count', 2), ('shadow_step_count', 8), ('fast_gi_distance', 20.0)):
        try:
            setattr(ee, attr, val)
        except Exception:
            pass
    try:
        ee.ray_tracing_options.resolution_scale = '2'
        ee.ray_tracing_method = 'SCREEN'
    except Exception:
        pass
    vs = scene.view_settings
    vs.view_transform = 'AgX'
    try:
        vs.look = 'AgX - Medium High Contrast'
    except Exception:
        pass
    vs.exposure = 0.0  # per-shot override in render_shot
    scene.display_settings.display_device = 'sRGB'


def camera(name, loc, target=None, rot=None, lens=24.0, ortho=None, clip=(0.1, 2000)):
    cam = bpy.data.objects.get(name)
    if cam is None:
        cd = bpy.data.cameras.new(name)
        cam = bpy.data.objects.new(name, cd)
        collection('D09_Cameras').objects.link(cam)
    cd = cam.data
    cd.clip_start, cd.clip_end = clip
    if ortho:
        cd.type = 'ORTHO'
        cd.ortho_scale = ortho
    else:
        cd.type = 'PERSP'
        cd.lens = lens
    cam.location = loc
    if target is not None:
        d = Vector(target) - Vector(loc)
        cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    elif rot is not None:
        cam.rotation_euler = Euler([math.radians(a) for a in rot])
    return cam


SHOTS = {
    'iso': dict(cam=dict(loc=(-150, -150, 140), target=(-5, 10, 8), ortho=175), sun=(215, 38, 4.8), res=(1920, 1080)),
    'top': dict(cam=dict(loc=(0, 0, 300), rot=(0, 0, 0), ortho=232), sun=(200, 72, 4.2), res=(1600, 1600)),
    'street': dict(cam=dict(loc=(50.0, -11.0, 6.0), target=(52.0, 30.0, 11.5), lens=22), sun=(235, 35, 4.8)),
    'interior': dict(cam=dict(loc=(-24.5, 40.6, 13.5 + 5.0), target=(-32.0, 23.5, 13.5 + 4.4), lens=18), exposure=1.3,
                     sun=(100, 22, 7.0, '#FFC58A'), world=0.35, interior=True),
    'alley': dict(cam=dict(loc=(66.0, 44.0, 5.0), target=(66.0, 112.0, 9.0), lens=24), sun=(250, 40, 4.6)),
    'eye': dict(cam=dict(loc=(-12.0, -17.5, 5.0), target=(26.0, 14.0, 7.0), lens=26), sun=(235, 35, 4.8)),
}


def add_interior_lights():
    coll = collection('D09_Lighting')
    out = []
    specs = [('Lamp_Bedside', 'POINT', (-31.4, 24.0, 13.5 + 3.8), 120.0, '#FFC98A', 0.4),
             ('Lamp_Pendant1', 'POINT', (-39.0, 31.2, 13.5 + 6.3), 160.0, '#FFC98A', 0.4),
             ('Lamp_Pendant2', 'POINT', (-39.0, 34.0, 13.5 + 6.3), 160.0, '#FFC98A', 0.4),
             ('Fill_Room', 'AREA', (-33.0, 34.0, 13.5 + 10.0), 60.0, '#FFD8A8', 10.0)]
    for name, kind, loc, e, col, size in specs:
        o = bpy.data.objects.get(name)
        if o is None:
            ld = bpy.data.lights.new(name, kind)
            o = bpy.data.objects.new(name, ld)
            coll.objects.link(o)
        o.location = loc
        o.data.energy = e
        o.data.color = srgb(col)[:3]
        if kind == 'POINT':
            o.data.shadow_soft_size = size
        else:
            o.data.size = size
            o.rotation_euler = (0, 0, 0)
        out.append(o)
    return out


def render_shot(scene, name, samples=64, suffix=''):
    s = SHOTS[name]
    cam = camera('CAM_' + name, **s['cam'])
    scene.camera = cam
    sun = s['sun']
    setup_sun(scene, sun[0], sun[1], sun[2], sun[3] if len(sun) > 3 else '#FFE2B8')
    setup_world(scene, haze=s.get('haze', 0.0), strength=s.get('world', 0.85))
    setup_render(scene, s.get('res', (1920, 1080)), samples)
    scene.view_settings.exposure = s.get('exposure', 0.0)
    inner = s.get('interior', False)
    for o in bpy.data.objects:
        if o.name.startswith(('Lamp_', 'Fill_')):
            o.hide_render = not inner
    bg = bpy.data.collections.get('Background')
    if bg:
        bg.hide_render = name in ('iso',)
    os.makedirs(REN, exist_ok=True)
    path = os.path.join(REN, f'{name}{suffix}.png')
    scene.render.filepath = path
    # the shared iGPU (other Blender sessions render too) sometimes returns an all-black frame when it runs out of
    # memory: detect it, retry EEVEE without ray tracing, then fall back to Cycles on the CPU.
    for attempt in ('eevee', 'eevee_lite', 'cycles'):
        if attempt == 'eevee_lite':
            scene.eevee.use_raytracing = False
        if attempt == 'cycles':
            scene.render.engine = 'CYCLES'
            scene.cycles.device = 'CPU'
            scene.cycles.samples = max(16, samples // 2)
            scene.cycles.use_denoising = True
            scene.cycles.max_bounces = 4
            scene.cycles.use_auto_tile = True
            scene.cycles.tile_size = 256
            try:
                scene.cycles.denoising_prefilter = 'NONE'
                scene.cycles.denoising_input_passes = 'RGB'
            except Exception:
                pass
        bpy.ops.render.render(write_still=True)
        if _mean(path) > 0.01:
            break
        log('black frame from', attempt, '- retrying')
    log('rendered', path, attempt)
    return path


def _mean(path):
    img = bpy.data.images.load(path, check_existing=False)
    px = img.pixels[:]
    bpy.data.images.remove(img)
    step = max(4, (len(px) // 4 // 20000) * 4)
    vals = [px[i] + px[i + 1] + px[i + 2] for i in range(0, len(px) - 3, step)]
    return sum(vals) / (3 * len(vals))
