"""Canal Ward - blue-hour storm lighting, cameras and QC renders (EEVEE, black-frame fallback to Cycles)."""
import math
import os

import bpy
import numpy as np
from mathutils import Euler, Vector

import cw_layout as Ly
import cw_weather as W
from cw_common import ROOT, Lb, log

REN = os.path.join(ROOT, 'renders')
SKY = dict(horizon='#5a5f66', mid='#343c48', zenith='#151b25', glow='#6a5a4a', cloud='#2a3038')
FOG = '#4b525b'


def setup_world(scene, strength=1.0, flash=0.0):
    w = bpy.data.worlds.get('CW_Sky') or bpy.data.worlds.new('CW_Sky')
    scene.world = w
    try:
        w.use_nodes = True
    except Exception:
        pass
    nt = w.node_tree
    nt.nodes.clear()
    L = nt.links
    out = nt.nodes.new('ShaderNodeOutputWorld')
    bg = nt.nodes.new('ShaderNodeBackground')
    tc = nt.nodes.new('ShaderNodeTexCoord')
    sep = nt.nodes.new('ShaderNodeSeparateXYZ')
    L.new(tc.outputs['Generated'], sep.inputs[0])
    ramp = nt.nodes.new('ShaderNodeValToRGB')
    cr = ramp.color_ramp
    cr.elements[0].position = 0.0
    cr.elements[0].color = Lb.srgb(SKY['glow'])       # sodium glow of the city on the cloud base
    cr.elements[1].position = 0.05
    cr.elements[1].color = Lb.srgb(SKY['horizon'])
    e = cr.elements.new(0.3)
    e.color = Lb.srgb(SKY['mid'])
    e = cr.elements.new(1.0)
    e.color = Lb.srgb(SKY['zenith'])
    L.new(sep.outputs['Z'], ramp.inputs['Fac'])
    # heavy rolling cloud: two noise octaves, darker bands
    mp = nt.nodes.new('ShaderNodeMapping')
    mp.inputs['Scale'].default_value = (1.0, 1.0, 3.0)
    L.new(tc.outputs['Generated'], mp.inputs['Vector'])
    nz = nt.nodes.new('ShaderNodeTexNoise')
    nz.inputs['Scale'].default_value = 2.2
    nz.inputs['Detail'].default_value = 8.0
    nz.inputs['Roughness'].default_value = 0.62
    L.new(mp.outputs['Vector'], nz.inputs['Vector'])
    cm = nt.nodes.new('ShaderNodeMapRange')
    cm.inputs['From Min'].default_value = 0.4
    cm.inputs['From Max'].default_value = 0.7
    L.new(nz.outputs['Fac'], cm.inputs['Value'])
    hz = nt.nodes.new('ShaderNodeMapRange')
    hz.inputs['From Min'].default_value = 0.0
    hz.inputs['From Max'].default_value = 0.12
    L.new(sep.outputs['Z'], hz.inputs['Value'])
    mul = nt.nodes.new('ShaderNodeMath')
    mul.operation = 'MULTIPLY'
    L.new(cm.outputs['Result'], mul.inputs[0])
    L.new(hz.outputs['Result'], mul.inputs[1])
    mix = nt.nodes.new('ShaderNodeMix')
    mix.data_type = 'RGBA'
    L.new(mul.outputs[0], W._sock(mix, 'Factor_Float'))
    L.new(ramp.outputs['Color'], W._sock(mix, 'A_Color'))
    W._sock(mix, 'B_Color').default_value = Lb.srgb(SKY['cloud'])
    L.new(W._sock(mix, 'Result_Color', out=True), bg.inputs['Color'])
    bg.inputs['Strength'].default_value = strength * (1.0 + flash)
    L.new(bg.outputs['Background'], out.inputs['Surface'])
    return w


def setup_moon(scene, strength=0.18):
    o = bpy.data.objects.get('CW_SkyFill')
    if o is None:
        ld = bpy.data.lights.new('CW_SkyFill', 'SUN')
        o = bpy.data.objects.new('CW_SkyFill', ld)
        Lb.collection('CW_Lights').objects.link(o)
    o.data.energy = strength
    o.data.color = Lb.srgb('#9cb2cc')[:3]
    o.data.angle = math.radians(30)
    o.rotation_euler = Euler((math.radians(25), math.radians(-15), math.radians(30)))
    return o


def setup_render(scene, res=(1920, 1080), samples=48):
    r = scene.render
    r.engine = 'BLENDER_EEVEE'
    r.resolution_x, r.resolution_y = res
    r.resolution_percentage = 100
    r.film_transparent = False
    r.image_settings.file_format = 'PNG'
    r.image_settings.color_mode = 'RGB'
    ee = scene.eevee
    ee.taa_render_samples = samples
    for attr, val in (('use_shadows', True), ('use_raytracing', True), ('use_gtao', True), ('gtao_distance', 2.0),
                      ('shadow_ray_count', 1), ('shadow_step_count', 6), ('fast_gi_distance', 15.0),
                      ('use_bloom', True), ('bloom_intensity', 0.06)):
        try:
            setattr(ee, attr, val)
        except Exception:
            pass
    try:
        ee.ray_tracing_options.resolution_scale = '2'
        ee.ray_tracing_method = 'SCREEN'
        ee.ray_tracing_options.screen_trace_quality = 0.5
    except Exception:
        pass
    vs = scene.view_settings
    vs.view_transform = 'AgX'
    try:
        vs.look = 'AgX - Medium High Contrast'
    except Exception:
        pass
    scene.display_settings.display_device = 'sRGB'


def add_probes():
    """Planar reflection probes on the canal and at sidewalk level: puddles and water mirror what is off-screen."""
    coll = Lb.collection('CW_Lights')
    for name, z, sx, sy, y in (('Probe_Canal', Ly.WATER_Z + 0.01, 260, 12, -2.0),):
        if bpy.data.objects.get(name):
            continue
        try:
            pd = bpy.data.lightprobes.new(name, 'PLANE')
        except TypeError:
            pd = bpy.data.lightprobes.new(name, 'PLANAR')
        o = bpy.data.objects.new(name, pd)
        o.location = (0, y, z)
        o.scale = (sx, sy, 1)
        coll.objects.link(o)


def camera(name, loc, target=None, rot=None, lens=24.0, ortho=None, clip=(0.2, 2500)):
    cam = bpy.data.objects.get(name)
    if cam is None:
        cd = bpy.data.cameras.new(name)
        cam = bpy.data.objects.new(name, cd)
        Lb.collection('CW_Cameras').objects.link(cam)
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


# rain: (streak count, far distance, alpha); splash count
SHOTS = {
    'quay': dict(cam=dict(loc=(-92.0, 13.6, 7.6), target=(0.0, 1.0, -3.0), lens=28), rain=(80000, 150, 0.3),
                 splash=7000, exposure=1.4),
    'alley': dict(cam=dict(loc=(56.0, 49.0, 5.6), target=(57.0, 130.0, 13.0), lens=22), rain=(70000, 110, 0.3),
                  splash=6000, exposure=1.2),
    'bridge': dict(cam=dict(loc=(70.0, 1.0, 9.6), target=(-40.0, -1.0, 1.5), lens=26), rain=(80000, 160, 0.3),
                   splash=7000, exposure=1.4),
    'market': dict(cam=dict(loc=(-63.0, -28.5, 5.2), target=(-46.0, 30.0, 10.0), lens=22), rain=(70000, 130, 0.3),
                   splash=6000, exposure=1.3),
    'storm': dict(cam=dict(loc=(-4.0, -34.0, 5.4), target=(10.0, 60.0, 22.0), lens=22), rain=(70000, 150, 0.3),
                  splash=5000, exposure=1.1, lightning=True),
    'iso': dict(cam=dict(loc=(-160.0, -170.0, 150.0), target=(0.0, 18.0, 4.0), ortho=215), rain=(26000, 0, 0.35),
                splash=0, exposure=1.5, ortho_box=((-110, 120), (-80, 150), (0, 90)), res=(1920, 1080), fog=0.0022),
    'top': dict(cam=dict(loc=(0.0, 18.0, 320.0), rot=(0, 0, 0), ortho=270), rain=(0, 0, 0), splash=0, exposure=1.6,
                res=(1600, 1600), fog=0.0010),
}


def render_shot(scene, name, samples=48, suffix='', fx=True, res=None, parts=None):
    parts = set(parts or ('splash', 'drips', 'rain', 'steam', 'cones', 'lightning'))
    s = SHOTS[name]
    cam = camera('CAM_' + name, **s['cam'])
    scene.camera = cam
    setup_render(scene, res or s.get('res', (1920, 1080)), samples)
    import time as _t
    t0 = _t.time()
    flash = 1.6 if s.get('lightning') else 0.0
    setup_world(scene, 0.55, flash)
    setup_moon(scene, 0.08 + (2.5 if flash else 0.0))
    scene.view_settings.exposure = s.get('exposure', 1.2)
    bg = bpy.data.collections.get('Background')
    if bg:
        bg.hide_render = name == 'iso'
    # shadows only from the lamps near the camera (the shadow pool overflows with all of them)
    cpos = cam.location
    ortho = s['cam'].get('ortho') is not None
    for o in bpy.data.objects:
        if o.type == 'LIGHT' and o.name.startswith('L_'):
            near = (o.location - cpos).length < 45 and not ortho
            o.data.use_shadow = near and ('_lamp_' in o.name or '_street_' in o.name)
    try:
        scene.eevee.shadow_pool_size = '512'
    except Exception:
        pass
    W.clear_fx()
    if fx:
        vl = bpy.context.view_layer
        lights = Ly.LIGHTS
        if s.get('splash') and 'splash' in parts:
            vl.update()
            W.build_splashes(scene, cam, lights, count=s['splash'])
        if s['cam'].get('ortho') is None and 'drips' in parts:
            vl.update()
            W.build_drips(scene, cam, lights, Ly.FX_ANCHORS)
        n, far, alpha = s['rain']
        if n and 'rain' in parts:
            vl.update()
            W.build_rain(scene, cam, lights, count=n, far=far or 400, alpha=alpha, ortho_box=s.get('ortho_box'))
        if s['cam'].get('ortho') is None:
            if 'steam' in parts:
                W.build_steam(scene, cam, lights, Ly.FX_ANCHORS)
            if 'cones' in parts:
                W.build_cones(cam, lights)
        if s.get('lightning'):
            W.build_lightning()
    log('fx built %.1fs' % (_t.time() - t0))
    os.makedirs(REN, exist_ok=True)
    path = os.path.join(REN, f'{name}{suffix}.png')
    scene.render.filepath = path
    # the shared iGPU sometimes returns an (almost) black frame when it runs out of memory: retry without ray
    # tracing, then fall back to Cycles on the CPU.
    attempt = 'eevee'
    for attempt in ('eevee', 'eevee_lite', 'cycles'):
        if attempt == 'eevee_lite':
            scene.eevee.use_raytracing = False
        if attempt == 'cycles':
            scene.render.engine = 'CYCLES'
            scene.cycles.device = 'CPU'
            scene.cycles.samples = max(24, samples // 2)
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
        dark = _dark_fraction(path)
        if dark < 0.8:
            break
        log('black frame from', attempt, f'({dark:.2f} near-black) - retrying')
    log('rendered', path, attempt)
    return path


def _dark_fraction(path):
    img = bpy.data.images.load(path, check_existing=False)
    px = np.empty(len(img.pixels), np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    rgb = px.reshape(-1, 4)[::7, :3]
    return float((rgb.max(1) < 0.004).mean())
