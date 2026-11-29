"""BLACKLINE key art: game icon + widescreen thumbnails rendered from the real game GLBs.

Run (repo root):
    blender --background --python-exit-code 1 --python tools/blender/render_key_art.py
Options (after a literal "--"):
    --only icon,thumb_1,thumb_2,thumb_3   render a subset
    --preview                             half resolution, low samples, writes *.preview.png
    --samples N                           override Cycles samples
    --save-blend                          also save each scene as .blend next to the PNG

Outputs land in docs/blackline/marketing/. The script only READS blackline/assets/**.
Art direction (docs/blackline/BRIEF.md): dark graphite set, restrained orange #FF7A1A accents,
white BLACKLINE wordmark with orange // slashes, cool rim light, light haze.

Conventions of the source GLBs (as imported into Blender, Z up):
  guns     length along Y, muzzle at -Y, top +Z; the +X side carries the name plate (hero side)
  walls    State0_Intact .. State3_Breached overlap in place; Debris_* sit inside the hole
"""

import math
import os
import random
import sys
import time

import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))
ASSETS = os.path.join(REPO, "blackline", "assets")
OUT = os.path.join(REPO, "docs", "blackline", "marketing")

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []


def _arg(name, default=None):
    if name in ARGV:
        i = ARGV.index(name)
        if i + 1 < len(ARGV):
            return ARGV[i + 1]
    return default


PREVIEW = "--preview" in ARGV
ONLY = [s.strip() for s in (_arg("--only", "") or "").split(",") if s.strip()]
SAMPLES = int(_arg("--samples", "0") or 0)
SAVE_BLEND = "--save-blend" in ARGV


# ----------------------------------------------------------------------------- colour

def srgb(h, a=1.0):
    h = h.lstrip("#")
    out = []
    for i in (0, 2, 4):
        c = int(h[i:i + 2], 16) / 255.0
        out.append(c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4)
    return (out[0], out[1], out[2], a)


ORANGE = srgb("FF7A1A")
WHITE = srgb("F4F4F2")
COOL = srgb("9FC3FF")
WARM = srgb("FFF1E2")

# Wordmark face: Impact reads well at thumbnail size; fall back to other bold system faces,
# then Blender's built-in font.
FONT_CANDIDATES = [
    "C:/Windows/Fonts/impact.ttf",
    "/System/Library/Fonts/Supplemental/Impact.ttf",
    "/usr/share/fonts/truetype/msttcorefonts/Impact.ttf",
    "C:/Windows/Fonts/segoeuib.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
]
SUB_FONT_CANDIDATES = [
    "C:/Windows/Fonts/segoeuib.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
]


def load_font(cands):
    for p in cands:
        if os.path.exists(p):
            try:
                return bpy.data.fonts.load(p, check_existing=True)
            except Exception:
                pass
    return bpy.data.fonts.load("<builtin>", check_existing=True)


# ----------------------------------------------------------------------------- scene setup

def reset(res_x, res_y, samples):
    # Purge instead of read_factory_settings: that call tears down every user add-on (slow, noisy).
    for coll in (bpy.data.objects, bpy.data.meshes, bpy.data.materials, bpy.data.lights,
                 bpy.data.cameras, bpy.data.curves, bpy.data.images, bpy.data.worlds,
                 bpy.data.node_groups, bpy.data.textures, bpy.data.actions):
        for d in list(coll):
            try:
                coll.remove(d)
            except Exception:
                pass
    random.seed(7)
    sc = bpy.context.scene
    sc.render.engine = "CYCLES"
    cy = sc.cycles
    cy.device = "CPU"
    cy.samples = SAMPLES or (16 if PREVIEW else samples)
    cy.use_adaptive_sampling = True
    cy.adaptive_threshold = 0.04
    cy.use_denoising = True
    try:
        cy.denoiser = "OPENIMAGEDENOISE"
    except Exception:
        pass
    cy.max_bounces = 4
    cy.diffuse_bounces = 2
    cy.glossy_bounces = 2
    cy.transmission_bounces = 4
    cy.volume_bounces = 0
    cy.transparent_max_bounces = 12
    cy.caustics_reflective = False
    cy.caustics_refractive = False
    cy.blur_glossy = 1.0
    sc.render.resolution_x = res_x
    sc.render.resolution_y = res_y
    sc.render.resolution_percentage = 50 if PREVIEW else 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = "PNG"
    sc.render.image_settings.color_mode = "RGB"
    sc.render.image_settings.color_depth = "8"
    vs = sc.view_settings
    # Khronos PBR Neutral keeps brand colours (white text, #FF7A1A) close to their sRGB values.
    for vt in ("Khronos PBR Neutral", "AgX", "Filmic"):
        try:
            vs.view_transform = vt
            break
        except Exception:
            continue
    try:
        vs.look = "None"
    except Exception:
        pass
    vs.exposure = 0.0
    vs.gamma = 1.0
    world = bpy.data.worlds.new("World")
    sc.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs[0].default_value = srgb("0B0C0E")
    bg.inputs[1].default_value = 1.0
    return sc


def node_mat(name):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    return m, nt, out


def mat_emit(name, color, strength=1.0):
    m, nt, out = node_mat(name)
    e = nt.nodes.new("ShaderNodeEmission")
    e.inputs["Color"].default_value = color
    e.inputs["Strength"].default_value = strength
    nt.links.new(e.outputs[0], out.inputs["Surface"])
    return m


def mat_surface(name, color, rough=0.5, metal=0.0, noise=0.0, noise_scale=6.0):
    """Principled surface; noise>0 adds subtle grime variation in roughness and colour."""
    m, nt, out = node_mat(name)
    p = nt.nodes.new("ShaderNodeBsdfPrincipled")
    p.inputs["Base Color"].default_value = color
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    if noise > 0:
        tc = nt.nodes.new("ShaderNodeTexCoord")
        nz = nt.nodes.new("ShaderNodeTexNoise")
        nz.inputs["Scale"].default_value = noise_scale
        nz.inputs["Detail"].default_value = 8.0
        nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.inputs["To Min"].default_value = max(0.0, rough - noise)
        mr.inputs["To Max"].default_value = min(1.0, rough + noise)
        nt.links.new(nz.outputs["Fac"], mr.inputs["Value"])
        nt.links.new(mr.outputs["Result"], p.inputs["Roughness"])
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        nt.links.new(nz.outputs["Fac"], mix.inputs["Factor"])
        mix.inputs["A"].default_value = color
        mix.inputs["B"].default_value = tuple(c * 0.55 for c in color[:3]) + (1.0,)
        nt.links.new(mix.outputs["Result"], p.inputs["Base Color"])
    nt.links.new(p.outputs[0], out.inputs["Surface"])
    return m


def _radial(nt, power):
    """Object-space radial falloff: 1 at the centre, 0 at radius 1, raised to `power`."""
    tc = nt.nodes.new("ShaderNodeTexCoord")
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    nt.links.new(tc.outputs["Object"], grad.inputs["Vector"])
    pw = nt.nodes.new("ShaderNodeMath")
    pw.operation = "POWER"
    pw.inputs[1].default_value = power
    nt.links.new(grad.outputs["Fac"], pw.inputs[0])
    return pw.outputs[0]


def mat_glow_card(name, color, strength, falloff=1.0):
    """Radial emission gradient, transparent at the edge: fakes haze glow behind subjects."""
    m, nt, out = node_mat(name)
    fac = _radial(nt, 1.0 + falloff)
    em = nt.nodes.new("ShaderNodeEmission")
    em.inputs["Color"].default_value = color
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.inputs[1].default_value = strength
    nt.links.new(fac, mul.inputs[0])
    nt.links.new(mul.outputs[0], em.inputs["Strength"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    add = nt.nodes.new("ShaderNodeAddShader")
    nt.links.new(tr.outputs[0], add.inputs[0])
    nt.links.new(em.outputs[0], add.inputs[1])
    nt.links.new(add.outputs[0], out.inputs["Surface"])
    return m


def mat_vignette(name, strength=0.7, inner=0.55):
    """Darkens toward the frame edge: mix of transparent and black by inverted radial mask."""
    m, nt, out = node_mat(name)
    tc = nt.nodes.new("ShaderNodeTexCoord")
    grad = nt.nodes.new("ShaderNodeTexGradient")
    grad.gradient_type = "SPHERICAL"
    nt.links.new(tc.outputs["Object"], grad.inputs["Vector"])
    mr = nt.nodes.new("ShaderNodeMapRange")
    mr.inputs["From Min"].default_value = inner
    mr.inputs["From Max"].default_value = 0.0
    mr.inputs["To Min"].default_value = 0.0
    mr.inputs["To Max"].default_value = strength
    mr.clamp = True
    nt.links.new(grad.outputs["Fac"], mr.inputs["Value"])
    tr = nt.nodes.new("ShaderNodeBsdfTransparent")
    blk = nt.nodes.new("ShaderNodeEmission")
    blk.inputs["Color"].default_value = (0, 0, 0, 1)
    mix = nt.nodes.new("ShaderNodeMixShader")
    nt.links.new(mr.outputs["Result"], mix.inputs[0])
    nt.links.new(tr.outputs[0], mix.inputs[1])
    nt.links.new(blk.outputs[0], mix.inputs[2])
    nt.links.new(mix.outputs[0], out.inputs["Surface"])
    return m


def mat_volume(name, density, color=(1, 1, 1, 1), anis=0.25):
    m, nt, out = node_mat(name)
    v = nt.nodes.new("ShaderNodeVolumePrincipled")
    v.inputs["Density"].default_value = density
    v.inputs["Color"].default_value = color
    v.inputs["Anisotropy"].default_value = anis
    nt.links.new(v.outputs[0], out.inputs["Volume"])
    return m


def assign(obj, mat):
    obj.data.materials.clear()
    obj.data.materials.append(mat)


def link(obj):
    bpy.context.scene.collection.objects.link(obj)
    return obj


def camera_only(obj):
    """Graphic overlays: seen by the camera, invisible to every other ray type."""
    obj.visible_shadow = False
    obj.visible_diffuse = False
    obj.visible_glossy = False
    obj.visible_transmission = False
    obj.visible_volume_scatter = False


def mesh_obj(name, verts, faces):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    me.update()
    return link(bpy.data.objects.new(name, me))


def box(name, size, loc, mat=None, bevel=0.0):
    sx, sy, sz = (s / 2 for s in size)
    v = [(-sx, -sy, -sz), (sx, -sy, -sz), (sx, sy, -sz), (-sx, sy, -sz),
         (-sx, -sy, sz), (sx, -sy, sz), (sx, sy, sz), (-sx, sy, sz)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    o = mesh_obj(name, v, f)
    o.location = loc
    if bevel > 0:
        md = o.modifiers.new("bevel", "BEVEL")
        md.width = bevel
        md.segments = 3
        md.limit_method = "ANGLE"
    if mat:
        assign(o, mat)
    return o


def plane(name, w, h, mat=None):
    o = mesh_obj(name, [(-w / 2, -h / 2, 0), (w / 2, -h / 2, 0), (w / 2, h / 2, 0), (-w / 2, h / 2, 0)],
                 [(0, 1, 2, 3)])
    if mat:
        assign(o, mat)
    return o


def slash(name, w, h, skew, mat):
    """One parallelogram stroke of the // mark, in the XY plane, bottom-left at origin."""
    o = mesh_obj(name, [(0, 0, 0), (w, 0, 0), (w + skew, h, 0), (skew, h, 0)], [(0, 1, 2, 3)])
    assign(o, mat)
    return o


def look_at(obj, target):
    d = Vector(target) - Vector(obj.location)
    obj.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def area_light(name, loc, target, energy, size, color=(1, 1, 1, 1), size_y=None, spread=None):
    ld = bpy.data.lights.new(name, "AREA")
    ld.energy = energy
    ld.color = color[:3]
    ld.size = size
    if size_y is not None:
        ld.shape = "RECTANGLE"
        ld.size_y = size_y
    if spread is not None:
        ld.spread = math.radians(spread)
    o = link(bpy.data.objects.new(name, ld))
    o.location = loc
    look_at(o, target)
    return o


def point_light(name, loc, energy, color=(1, 1, 1, 1), radius=0.1):
    ld = bpy.data.lights.new(name, "POINT")
    ld.energy = energy
    ld.color = color[:3]
    ld.shadow_soft_size = radius
    o = link(bpy.data.objects.new(name, ld))
    o.location = loc
    return o


def spot_light(name, loc, target, energy, color=(1, 1, 1, 1), angle=40, blend=0.5, radius=0.2):
    ld = bpy.data.lights.new(name, "SPOT")
    ld.energy = energy
    ld.color = color[:3]
    ld.spot_size = math.radians(angle)
    ld.spot_blend = blend
    ld.shadow_soft_size = radius
    o = link(bpy.data.objects.new(name, ld))
    o.location = loc
    look_at(o, target)
    return o


def camera(loc, target, lens=50.0):
    cd = bpy.data.cameras.new("Cam")
    cd.lens = lens
    cd.sensor_width = 36.0
    cd.sensor_fit = "AUTO"
    cd.clip_start = 0.05
    cd.clip_end = 500
    o = link(bpy.data.objects.new("Cam", cd))
    o.location = loc
    look_at(o, target)
    bpy.context.scene.camera = o
    return o


def cam_matrix(cam):
    """World matrix from loc/rot directly (matrix_world is stale until a depsgraph update)."""
    return Matrix.Translation(cam.location) @ cam.rotation_euler.to_matrix().to_4x4()


def frame_size(cam, dist):
    sc = bpy.context.scene
    rx, ry = sc.render.resolution_x, sc.render.resolution_y
    w = dist * cam.data.sensor_width / cam.data.lens
    if ry > rx:  # AUTO fit spans the larger dimension
        h = w
        w = h * rx / ry
    else:
        h = w * ry / rx
    return w, h


def attach_to_cam(obj, cam, local_loc):
    obj.parent = cam
    obj.matrix_parent_inverse = Matrix.Identity(4)
    obj.location = local_loc


def vignette(cam, strength=0.7, inner=0.55, dist=0.9):
    w, h = frame_size(cam, dist)
    v = plane("Vignette", 2, 2, mat_vignette("Vignette", strength, inner))
    v.scale = (w * 0.5 * 1.08, h * 0.5 * 1.08, 1)
    attach_to_cam(v, cam, (0, 0, -dist))
    camera_only(v)
    return v


# ----------------------------------------------------------------------------- asset import

def asset_path(kind, name):
    return os.path.join(ASSETS, kind, name, name + ".glb")


def bounds(objs):
    mn = Vector((1e9, 1e9, 1e9))
    mx = Vector((-1e9, -1e9, -1e9))
    bpy.context.view_layer.update()
    for o in objs:
        if o.type != "MESH":
            continue
        for c in o.bound_box:
            w = o.matrix_world @ Vector(c)
            mn = Vector((min(mn.x, w.x), min(mn.y, w.y), min(mn.z, w.z)))
            mx = Vector((max(mx.x, w.x), max(mx.y, w.y), max(mx.z, w.z)))
    return mn, mx


def import_glb(kind, name, keep=None, drop=None, center=True):
    """Import a GLB; keep only meshes whose names start with a `keep` prefix (minus `drop`
    prefixes) and parent the roots to an empty. center=True puts the empty at the bbox centre.
    The empty carries custom props lo/hi (local bounds) and size."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=asset_path(kind, name))
    new = [o for o in bpy.data.objects if o not in before]

    def wanted(o):
        if keep is not None and not any(o.name.startswith(k) for k in keep):
            return False
        if drop is not None and any(o.name.startswith(d) for d in drop):
            return False
        return True

    for o in list(new):
        if o.type == "MESH" and not wanted(o):
            bpy.data.objects.remove(o, do_unlink=True)
            new.remove(o)
    meshes = [o for o in new if o.type == "MESH"]
    mn, mx = bounds(meshes)
    c = (mn + mx) / 2 if center else Vector((0, 0, 0))
    emp = link(bpy.data.objects.new("GRP_" + name, None))
    for o in new:
        if o.parent is None:
            mw = o.matrix_world.copy()
            o.parent = emp
            o.matrix_world = Matrix.Translation(-c) @ mw
    emp["size"] = list(mx - mn)
    emp["lo"] = list(mn - c)
    emp["hi"] = list(mx - c)
    return emp


def place(emp, loc, rot=Matrix.Identity(3), scale=1.0):
    emp.matrix_world = Matrix.Translation(Vector(loc)) @ rot.to_4x4() @ Matrix.Scale(scale, 4)


def Rx(d):
    return Matrix.Rotation(math.radians(d), 3, "X")


def Ry(d):
    return Matrix.Rotation(math.radians(d), 3, "Y")


def Rz(d):
    return Matrix.Rotation(math.radians(d), 3, "Z")


# Gun lying in profile for a camera on -Y, hero (+X) side toward the camera, muzzle left.
GUN_PROFILE = Rz(-90)


def boost_glow(emp, factor):
    """Scale emission of the imported accent materials so the orange strips read in the dark."""
    seen = set()
    for o in emp.children_recursive:
        if o.type != "MESH":
            continue
        for slot in o.material_slots:
            m = slot.material
            if not m or m.name in seen or not m.use_nodes:
                continue
            seen.add(m.name)
            for n in m.node_tree.nodes:
                if n.type == "BSDF_PRINCIPLED":
                    s = n.inputs.get("Emission Strength")
                    col = n.inputs.get("Emission Color")
                    # only strengthen what already glows: glTF bodies have white colour, strength 0
                    if s is not None and col is not None and s.default_value > 0:
                        s.default_value *= factor
                elif n.type == "EMISSION":
                    n.inputs["Strength"].default_value *= factor


# ----------------------------------------------------------------------------- text / wordmark

def text(body, font, size, mat, extrude=0.012, shear=0.0, spacing=1.0):
    cu = bpy.data.curves.new("txt_" + body, "FONT")
    cu.body = body
    cu.font = font
    cu.size = size
    cu.extrude = extrude * size
    cu.shear = shear
    cu.space_character = spacing
    cu.align_x = "LEFT"
    cu.align_y = "BOTTOM_BASELINE"
    o = link(bpy.data.objects.new("txt_" + body, cu))
    o.data.materials.append(mat)
    camera_only(o)
    return o


def wordmark(cam, nx, ny, width_frac, tagline="TACTICAL  FPS", dist=0.6, anchor="left"):
    """'// BLACKLINE' wordmark glued to the camera.
    nx, ny: anchor in normalised frame coords (-0.5..0.5, +y up) for the cap-height middle of the
    wordmark; anchor = which edge of the wordmark sits on nx (left / center / right)."""
    font = load_font(FONT_CANDIDATES)
    sub_font = load_font(SUB_FONT_CANDIDATES)
    m_white = mat_emit("WM_White", WHITE, 1.0)
    m_orange = mat_emit("WM_Orange", ORANGE, 1.0)
    m_grey = mat_emit("WM_Grey", srgb("B9BDC3"), 1.0)
    root = link(bpy.data.objects.new("WORDMARK", None))
    sl = text("//", font, 1.0, m_orange)
    bl = text("BLACKLINE", font, 1.0, m_white, spacing=1.04)
    bpy.context.view_layer.update()
    sw = sl.dimensions.x
    gap = 0.08
    bl.location = (sw + gap, 0, 0)
    bpy.context.view_layer.update()
    total_w = sw + gap + bl.dimensions.x
    cap_h = bl.dimensions.y
    parts = [sl, bl]
    if tagline:
        tg = text(tagline, sub_font, 0.24, m_grey, extrude=0.005, spacing=1.55)
        bpy.context.view_layer.update()
        tw = tg.dimensions.x
        y_tag = -0.40
        if anchor == "center":
            tg.location = ((total_w - tw) / 2, y_tag, 0)
            bw = max(0.1, (total_w - tw) / 2 - 0.22)
            for i, bx in enumerate((bw / 2, total_w - bw / 2)):
                b = box("WM_Bar%d" % i, (bw, 0.06, 0.01), (bx, y_tag + 0.09, 0), m_orange)
                parts.append(b)
        else:
            tg.location = (total_w - tw, y_tag, 0)
            bw = max(0.1, total_w - tw - 0.22)
            parts.append(box("WM_Bar", (bw, 0.06, 0.01), (bw / 2, y_tag + 0.09, 0), m_orange))
        parts.append(tg)
    for p in parts:
        p.parent = root
        camera_only(p)
    w, h = frame_size(cam, dist)
    s = (width_frac * w) / total_w
    if anchor == "left":
        x0 = nx * w
    elif anchor == "right":
        x0 = nx * w - total_w * s
    else:
        x0 = nx * w - total_w * s / 2
    attach_to_cam(root, cam, (x0, ny * h - cap_h * s / 2, -dist))
    root.scale = (s, s, s)
    return root


# ----------------------------------------------------------------------------- set pieces

def graphite_floor(size=90, z=0.0, color="1C1E21"):
    f = plane("Floor", size, size, mat_surface("Floor_Graphite", srgb(color), rough=0.42, noise=0.16,
                                                 noise_scale=0.9))
    f.location = (0, 0, z)
    return f


def backdrop(y, w=140, h=70, color="101114"):
    b = plane("Backdrop", w, h, mat_surface("Backdrop", srgb(color), rough=0.85, noise=0.08,
                                              noise_scale=0.4))
    b.rotation_euler = (math.radians(90), 0, 0)
    b.location = (0, y, h / 2 - 2)
    return b


def glow_card(name, loc, size, color, strength, falloff=1.0, face=(0, -1, 0)):
    c = plane(name, 2, 2, mat_glow_card(name, color, strength, falloff))
    c.location = loc
    c.scale = (size[0] / 2, size[1] / 2, 1)
    c.rotation_euler = Vector(face).to_track_quat("Z", "Y").to_euler()
    camera_only(c)
    return c


def render(name):
    os.makedirs(OUT, exist_ok=True)
    sc = bpy.context.scene
    path = os.path.join(OUT, name + (".preview.png" if PREVIEW else ".png"))
    sc.render.filepath = path
    t = time.time()
    bpy.ops.render.render(write_still=True)
    print("[key-art] wrote %s in %.1fs" % (path, time.time() - t))
    if SAVE_BLEND:
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, name + ".blend"), compress=True)


# ----------------------------------------------------------------------------- scenes

def scene_icon():
    """512x512: AR-47 Vandal at a low dramatic 3/4 angle over a big orange // mark."""
    reset(512, 512, 128)
    cam = camera((0, -6.4, 0.15), (0, 0, 0.1), lens=42)
    bg = plane("IconBG", 40, 40, mat_surface("IconBG", srgb("14161A"), rough=0.75, noise=0.12,
                                               noise_scale=1.5))
    bg.rotation_euler = (math.radians(90), 0, 0)
    bg.location = (0, 7.0, 0)
    glow_card("IconGlow", (0.4, 6.9, 0.4), (16, 16), ORANGE, 0.7, falloff=1.6)
    glow_card("IconGlowCool", (-2.5, 6.8, 2.5), (12, 12), COOL, 0.25, falloff=1.2)
    m_or = mat_emit("IconSlash", ORANGE, 1.0)
    for i, x in enumerate((-0.55, 0.75)):
        s = slash("Slash%d" % i, 0.85, 7.5, 2.5, m_or)
        s.rotation_euler = (math.radians(90), 0, 0)
        s.location = (x - 1.25, 3.2, -3.75)
        camera_only(s)
    g = import_glb("weapons", "ar47_vandal")
    boost_glow(g, 2.5)
    rot = Ry(24) @ Rz(34) @ GUN_PROFILE
    place(g, (0.12, 0.0, -0.05), rot, 1.12)
    area_light("Key", (-3.0, -4.5, 3.5), (0, 0, 0), 700, 2.5, WARM)
    area_light("Top", (0.5, -1.0, 4.5), (0, 0, 0), 300, 3.0, WARM)
    area_light("RimL", (-2.8, 2.2, 1.6), (0, 0, 0), 600, 1.2, COOL, spread=50)
    area_light("RimR", (2.8, 2.0, 2.4), (0, 0, 0), 500, 1.2, COOL, spread=50)
    area_light("Under", (2.5, -3.5, -2.5), (0, 0, 0), 160, 3.0, ORANGE)
    vignette(cam, 0.55, 0.6)
    render("icon_512")


def scene_lineup():
    """1920x1080: the five guns floating in profile over low display plinths, wordmark on top."""
    reset(1920, 1080, 20)
    guns = [  # left -> right, (name, x, scale)
        ("r90_striker", -6.0, 1.0),
        ("sg12_breaker", -3.0, 1.0),
        ("ar47_vandal", 0.0, 1.08),
        ("dmr14_hunter", 3.05, 1.0),
        ("titan12", 6.0, 1.35),
    ]
    graphite_floor()
    backdrop(7.0, color="0F1012")
    m_ped = mat_surface("Plinth", srgb("24272B"), rough=0.32, noise=0.1, noise_scale=3.0)
    m_strip = mat_emit("PlinthStrip", ORANGE, 2.5)
    for name, x, sc in guns:
        g = import_glb("weapons", name)
        boost_glow(g, 2.5)
        box("Plinth_" + name, (2.0, 1.6, 0.9), (x, 0.2, 0.45), m_ped, bevel=0.04)
        box("PlinthStrip_" + name, (1.6, 0.02, 0.05), (x, -0.61, 0.72), m_strip)
        rot = Rz(-14) @ Ry(48) @ GUN_PROFILE
        place(g, (x, 0.0, 3.15), rot, sc)
        area_light("Rim_" + name, (x + 1.2, 2.6, 4.6), (x, 0, 3.0), 280, 0.8, COOL, spread=60)
        point_light("PlinthGlow_" + name, (x, -0.9, 0.95), 6, ORANGE, 0.3)
    glow_card("BackGlow", (0, 6.9, 3.2), (30, 10), ORANGE, 0.22, falloff=1.3)
    glow_card("BackGlowCool", (0, 6.85, 7.0), (36, 14), COOL, 0.10, falloff=1.0)
    area_light("Key", (-6.0, -10.0, 8.0), (0, 0, 3.0), 2600, 6.0, WARM)
    area_light("Fill", (8.0, -9.0, 2.5), (0, 0, 3.0), 650, 6.0, srgb("FFB37A"))
    area_light("Top", (0, -1.0, 11.0), (0, 0, 0), 900, 16.0, srgb("D8E4FF"), size_y=3.0)
    cam = camera((0, -20.5, 4.4), (0, 0, 3.5), lens=48)
    wordmark(cam, 0.0, 0.36, 0.40, anchor="center")
    vignette(cam, 0.6, 0.55)
    render("thumb_1_lineup")


def scene_drone():
    """1920x1080: recon drone hovering at a concrete wall with a planted breaching charge,
    a tanto lying on a crate in the foreground."""
    reset(1920, 1080, 20)
    graphite_floor(color="1A1B1D")
    for i, x in enumerate((-6.0, 2.0, 10.0)):
        w = import_glb("destruction", "wall_concrete", keep=["State0_Intact"], center=False)
        place(w, (x, 2.0, 0))
    bc = import_glb("gadgets", "breach_charge")
    boost_glow(bc, 4.0)
    place(bc, (-0.6, 1.25, 3.4), Matrix.Identity(3), 1.5)
    point_light("ChargeGlow", (-0.6, 0.3, 3.3), 160, ORANGE, 0.5)
    dr = import_glb("gadgets", "recon_drone")
    boost_glow(dr, 4.0)
    place(dr, (2.4, -2.6, 3.9), Rz(205) @ Rx(-14) @ Ry(10), 1.35)
    cr = import_glb("destruction", "crate_wood", keep=["State0_Intact"], center=False)
    place(cr, (-2.7, -3.4, 0), Rz(-20), 0.5)
    crate_top = cr["hi"][2] * 0.5
    kn = import_glb("melee", "shadow_tanto")
    boost_glow(kn, 4.0)
    # stuck blade-down into the crate lid (tanto blade runs along -Y)
    place(kn, (-2.75, -3.45, crate_top + 0.78), Rz(-35) @ Ry(14) @ Rx(90), 2.1)
    # moody light: no flat key on the wall; spots on the hero props, cool rims, orange glow
    spot_light("DroneKey", (-2.0, -9.0, 7.5), (2.4, -2.6, 3.9), 2600, WARM, angle=22, blend=0.6)
    spot_light("KnifeKey", (-6.5, -8.0, 5.5), (-2.7, -3.5, crate_top + 0.8), 1700, WARM, angle=18, blend=0.6)
    spot_light("ChargeKey", (-3.0, -6.0, 6.0), (-0.6, 1.2, 3.4), 900, WARM, angle=14, blend=0.7)
    area_light("RimDrone", (6.5, 0.0, 6.0), (2.4, -2.6, 3.9), 900, 1.5, COOL, spread=60)
    area_light("RimDrone2", (1.0, 0.5, 7.5), (2.4, -2.6, 3.9), 400, 1.5, COOL, spread=60)
    spot_light("WallGraze", (9.0, 0.6, 10.0), (3.0, 1.5, 0.0), 2500, srgb("BFD3FF"), angle=35, blend=0.9)
    area_light("KnifeRim", (-1.2, -1.2, 3.4), (-2.75, -3.45, crate_top + 0.8), 320, 0.8, COOL, spread=60)
    area_light("Ambient", (0, -6.0, 10.0), (0, 0, 0), 420, 14.0, srgb("C9D6EE"))
    glow_card("HazeCool", (4.0, 1.0, 5.5), (16, 10), COOL, 0.06, falloff=0.8)
    cam = camera((0.2, -12.5, 3.4), (0.6, 0, 2.75), lens=36)
    wordmark(cam, -0.455, 0.375, 0.37, anchor="left")
    vignette(cam, 0.75, 0.5)
    render("thumb_2_drone")


def scene_breach():
    """1920x1080: test room, a breached concrete wall back-lit through the hole with light shafts,
    the SG-12 Breaker in the foreground."""
    reset(1920, 1080, 16)
    room = import_glb("destruction", "test_room_shell", center=False)
    place(room, (0, 0, 0))
    wall = import_glb("destruction", "wall_concrete", keep=["State3_Breached"], center=False)
    place(wall, (0, 4.0, 0))
    # rubble: the hole's Debris_* pieces, toppled and scattered in front of the wall
    deb = import_glb("destruction", "wall_concrete", keep=["Debris"], center=False)
    pieces = sorted([o for o in deb.children if o.type == "MESH"], key=lambda o: o.name)
    spots = [(-1.6, 1.8), (1.4, 2.2), (0.2, 0.9), (-2.8, 0.4), (2.6, 0.6), (-0.6, -0.8),
             (1.0, -1.6), (3.6, 2.6), (-3.8, 2.4), (0.0, 2.9), (2.0, -0.4), (-2.0, -1.8)]
    for i, o in enumerate(pieces):
        mn, mx = bounds([o])
        c = (mn + mx) / 2
        px, py = spots[i % len(spots)]
        s = 0.55 if i % 3 else 0.8
        rot = (Rz(random.uniform(0, 360)) @ Rx(90 + random.uniform(-15, 15))).to_4x4()
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = (Matrix.Translation((px, py, 0.35 * s)) @ rot @ Matrix.Scale(s, 4)
                          @ Matrix.Translation(-c) @ mw)
    # light through the breach + haze for shafts
    bl = area_light("Breach", (0.0, 10.0, 4.5), (0.0, 0.0, 2.5), 6000, 3.0, srgb("FFB070"))
    bl.visible_camera = False  # keep the glow, hide the hard-edged emitter seen through the hole
    point_light("BreachHot", (0.4, 7.0, 3.0), 400, ORANGE, 0.8)
    haze = box("Haze", (30, 26, 12.5), (0, 0, 6.0), mat_volume("Haze", 0.0028, anis=0.45))
    haze.visible_shadow = False
    area_light("RoomFill", (-6.0, -8.0, 11.0), (0, 2, 0), 1300, 8.0, srgb("BFD0F0"))
    area_light("SideCool", (12.0, -2.0, 6.0), (0, 4, 3), 2200, 4.0, COOL)
    cam = camera((0.6, -11.0, 3.4), (0.0, 4.0, 4.4), lens=30)
    # foreground gun in camera space: lower right, muzzle into the scene, hero side to the centre
    cm = cam_matrix(cam)
    g = import_glb("weapons", "sg12_breaker")
    boost_glow(g, 3.0)
    m0 = Matrix(((-1, 0, 0), (0, 0, 1), (0, 1, 0)))  # gun -Y -> cam -Z, gun +Z -> cam +Y
    local = Matrix.Translation((0.70, -0.44, -2.7)) @ (Ry(38) @ Rx(6) @ Rz(-6) @ m0).to_4x4()
    g.matrix_world = cm @ local @ Matrix.Scale(0.37, 4)
    gp = cm @ Vector((0.70, -0.44, -2.7))
    area_light("GunKey", tuple(cm @ Vector((-1.6, 0.9, -1.2))), tuple(gp), 90, 1.0, WARM)
    area_light("GunRim", tuple(cm @ Vector((2.2, 0.8, -4.0))), tuple(gp), 160, 0.8, ORANGE, spread=70)
    wordmark(cam, -0.455, 0.375, 0.36, anchor="left")
    vignette(cam, 0.65, 0.5)
    render("thumb_3_breach")


SCENES = [
    ("icon", scene_icon),
    ("thumb_1", scene_lineup),
    ("thumb_2", scene_drone),
    ("thumb_3", scene_breach),
]


def main():
    t0 = time.time()
    for key, fn in SCENES:
        if ONLY and key not in ONLY:
            continue
        print("[key-art] building", key)
        fn()
    print("[key-art] done in %.1fs" % (time.time() - t0))


main()
