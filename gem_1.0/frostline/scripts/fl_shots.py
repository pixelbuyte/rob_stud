"""FROSTLINE - QC shots matched to the reference sheet panels + render-only distance fog."""
import math

import bpy
from mathutils import Vector

import fl_render
from fl_render import srgb

FOG_COLOR = "#C9D6E4"


def add_fog():
    """Wrap every material's output in a camera-distance fog mix (render only; fl_export strips it)."""
    for m in bpy.data.materials:
        if not m.use_nodes or m.node_tree.nodes.get("FOG_Mix"):
            continue
        nt = m.node_tree
        out = next((n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL'), None)
        if out is None or not out.inputs['Surface'].links:
            continue
        src = out.inputs['Surface'].links[0].from_socket
        cam = nt.nodes.new('ShaderNodeCameraData')
        cam.name = "FOG_Cam"
        mr = nt.nodes.new('ShaderNodeMapRange')
        mr.name = "FOG_Range"
        mr.clamp = True
        em = nt.nodes.new('ShaderNodeEmission')
        em.name = "FOG_Emit"
        em.inputs['Color'].default_value = srgb(FOG_COLOR)
        em.inputs['Strength'].default_value = 1.0
        mix = nt.nodes.new('ShaderNodeMixShader')
        mix.name = "FOG_Mix"
        nt.links.new(cam.outputs['View Distance'], mr.inputs['Value'])
        nt.links.new(mr.outputs['Result'], mix.inputs['Fac'])
        nt.links.new(src, mix.inputs[1])
        nt.links.new(em.outputs['Emission'], mix.inputs[2])
        nt.links.new(mix.outputs['Shader'], out.inputs['Surface'])
    set_fog(60, 510, 0.55)


def set_fog(start, end, maxf):
    for m in bpy.data.materials:
        if not m.use_nodes:
            continue
        mr = m.node_tree.nodes.get("FOG_Range")
        if mr:
            mr.inputs['From Min'].default_value = start
            mr.inputs['From Max'].default_value = end
            mr.inputs['To Min'].default_value = 0.0
            mr.inputs['To Max'].default_value = maxf


def strip_fog():
    for m in bpy.data.materials:
        if not m.use_nodes:
            continue
        nt = m.node_tree
        mix = nt.nodes.get("FOG_Mix")
        if not mix:
            continue
        src = mix.inputs[1].links[0].from_socket if mix.inputs[1].links else None
        out = next((n for n in nt.nodes if n.type == 'OUTPUT_MATERIAL'), None)
        for nm in ("FOG_Mix", "FOG_Emit", "FOG_Range", "FOG_Cam"):
            n = nt.nodes.get(nm)
            if n:
                nt.nodes.remove(n)
        if src and out:
            nt.links.new(src, out.inputs['Surface'])


def orbit(target, az, el, dist):
    a, e = math.radians(az), math.radians(el)
    t = Vector(target)
    return t + Vector((math.sin(a) * math.cos(e), math.cos(a) * math.cos(e), math.sin(e))) * dist


SHOTS = {
    # name: (kind, params, fog(start,end,max), exposure, res)
    "iso":      dict(loc=orbit((-5, 5, 0), 152, 36, 900), target=(-5, 5, 0), ortho=330, bg="#B9C1CB", fog=(9999, 10000, 0.0), exp=-0.2,
                     res=(1920, 1080)),
    "top":      dict(loc=(0, 7.5, 900), target=(0, 7.5, 0), ortho=290, sun=(205, 72), fog=(9999, 10000, 0.0), exp=-0.2, res=(1500, 1200),
                     up=True),
    "ext":      dict(loc=(-99, -4, 9), target=(-55, 30, 8), lens=28, fog=(60, 520, 0.55), exp=-0.2, res=(1920, 1080)),
    "garage":   dict(loc=(24, 0, 7), target=(84, 22, 12), lens=24, fog=(60, 520, 0.55), exp=-0.2, res=(1920, 1080)),
    "interior": dict(loc=(-55, 32.8, 9.5), target=(-60, 54, 7.5), lens=15, fog=(9999, 10000, 0.0), exp=-0.1,
                     res=(1920, 1080)),
    "eye":      dict(loc=(-24, 12, 4.5), target=(-62, 32, 9), lens=14.5, fog=(60, 520, 0.55), exp=-0.2, res=(1920, 1080)),
}


def do_renders(scene, names, scale=1.0):
    if not names:
        return
    add_fog()
    for n in names:
        if n == "kit" or n not in SHOTS:
            continue
        s = SHOTS[n]
        cam = fl_render.camera(scene, f"CAM_{n}", s["loc"], s["target"], lens=s.get("lens", 28), ortho=s.get("ortho"))
        if s.get("up"):
            cam.rotation_euler = (0, 0, 0)
        set_fog(*s["fog"])
        sun = bpy.data.objects.get("FL_Sun")
        if sun:
            fl_render.aim_sun(sun, *s.get("sun", (205, 32)))
        scene.view_settings.exposure = s["exp"]
        res = (int(s["res"][0] * scale), int(s["res"][1] * scale))
        fl_render.render(scene, cam, f"qc_{n}.png", res=res, bg=s.get("bg"))
    scene.view_settings.exposure = -0.2
