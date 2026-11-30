"""BLACKLINE melee-power VFX kits (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/vfx/build_vfx.py -- [--only kit,kit] [--no-render]

docs/blackline/EQUIPMENT_SPEC.md section 3. One kit per power:
  glacial_slam    Wedge_S / Wedge_M / Wedge_L (+ _Core), RingStrip, IceChip, CrackCard (+ CrackCard.png)
  kinetic_pulse   RingStrip (segmented), LightningRibbon, SparkCard, ContactDisk
  shadow_dash     SlashRibbon, TrailStrip
  magma_eruption  Rocks_S / Rocks_M / Rocks_L (+ _Glow), CrackCard (+ CrackCard.png), Ring
Output per kit, in blackline/assets/vfx/<kit>/:
  <kit>.blend            one collection named after the power; pieces laid out in a row for editing
  <Piece>.glb            one file per reusable piece, exported at the origin = its pivot (where the effect begins)
  vfx.json               size, pivot, meshes, colours, emissive / transparency, how to scale
  <kit>_contact.png      contact-sheet render (three-quarter + top)
Rules: 1 Blender unit = 1 stud, 1 m = 3.57 studs, Z up, forward = -Y, origin = floor impact point. Ring strips, cards
and disks are modelled at radius 1 stud so the game scales them to the gameplay radius. A piece that needs two
looks (translucent ice + emissive core, dark rock + lava) is two meshes in one GLB: <Piece> and <Piece>_Core/_Glow.
"""
import json
import math
import random
import sys
import traceback
from pathlib import Path

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
OUT = REPO / "blackline" / "assets" / "vfx"
M = 3.57  # studs per metre (Config.Scale.StudsPerMeter)


def log(msg):
    print(f"[vfx] {msg}", flush=True)


def hexc(h):
    h = h.lstrip("#")
    return [int(h[i:i + 2], 16) / 255.0 for i in (0, 2, 4)]


def lin(c):
    return [x / 12.92 if x <= 0.04045 else ((x + 0.055) / 1.055) ** 2.4 for x in c]


def rgb255(h):
    return [int(round(x * 255)) for x in hexc(h)]


def r4(v):
    return [round(float(x), 4) for x in v]


# ======================================================================================================================
# Scene, materials, mesh helpers
# ======================================================================================================================
def reset_scene():
    if not bpy.app.background:
        raise RuntimeError("run headless")
    scene = bpy.context.scene
    for attr in ("objects", "collections", "meshes", "materials", "images", "cameras", "lights", "worlds"):
        blocks = getattr(bpy.data, attr)
        for b in list(blocks):
            try:
                blocks.remove(b)
            except (RuntimeError, ReferenceError):
                pass
    scene.unit_settings.system = "NONE"
    return scene


def material(name, color, emissive=0.0, alpha=1.0, rough=0.4, image=None):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    p = nt.nodes["Principled BSDF"]
    p.inputs["Base Color"].default_value = (*lin(hexc(color)), 1)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Alpha"].default_value = alpha
    if emissive:
        p.inputs["Emission Color"].default_value = (*lin(hexc(color)), 1)
        p.inputs["Emission Strength"].default_value = emissive
    if image is not None:
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = image
        nt.links.new(t.outputs["Color"], p.inputs["Base Color"])
        nt.links.new(t.outputs["Alpha"], p.inputs["Alpha"])
        if emissive:
            nt.links.new(t.outputs["Color"], p.inputs["Emission Color"])
    if alpha < 1.0 or image is not None:
        try:
            m.surface_render_method = "BLENDED"
        except Exception:
            pass
    m["vfx"] = json.dumps(dict(color=rgb255(color), emissive=bool(emissive), transparency=round(1 - alpha, 2)))
    return m


def hull(bm, pts):
    """Convex hull of points appended to bm (closed, outward normals)."""
    tmp = bmesh.new()
    for p in pts:
        tmp.verts.new(Vector(p))
    res = bmesh.ops.convex_hull(tmp, input=list(tmp.verts), use_existing_faces=False)
    kill = list({g for g in res["geom_interior"] + res["geom_unused"]
                 if isinstance(g, bmesh.types.BMVert) and g.is_valid})
    if kill:
        bmesh.ops.delete(tmp, geom=kill, context="VERTS")
    bmesh.ops.recalc_face_normals(tmp, faces=list(tmp.faces))
    vmap = {v: bm.verts.new(v.co) for v in tmp.verts}
    faces = [bm.faces.new([vmap[v] for v in f.verts]) for f in tmp.faces]
    tmp.free()
    return faces


def to_object(name, bm, mat, coll, uv=None):
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=1e-5)
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    bm.normal_update()
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = False
    if uv:
        layer = me.uv_layers.new(name="UVMap")
        for loop in me.loops:
            co = me.vertices[loop.vertex_index].co
            layer.data[loop.index].uv = uv(co)
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def tri_count(ob):
    ob.data.calc_loop_triangles()
    return len(ob.data.loop_triangles)


def bounds(obs):
    pts = [o.matrix_world @ v.co for o in obs for v in o.data.vertices]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    return lo, hi


# ======================================================================================================================
# Piece builders (all at the origin = pivot)
# ======================================================================================================================
def crystal(bm, rng, height, base_r, lean=0.3, scale=1.0, shift=(0, 0, 0)):
    """A leaning crystal shard: irregular 5-sided base, wider waist, offset apex. Leans towards -Y (outwards)."""
    s = Vector(shift)
    pts = []
    n = 5
    for k in range(n):
        a = 2 * math.pi * k / n + rng.uniform(-0.25, 0.25)
        r = base_r * rng.uniform(0.8, 1.05) * scale
        pts.append(s + Vector((math.cos(a) * r, math.sin(a) * r * 0.8, 0.0)))
        rw = r * 1.18
        pts.append(s + Vector((math.cos(a) * rw, math.sin(a) * rw * 0.8 - lean * height * 0.3 * scale,
                               height * 0.36 * scale)))
    pts.append(s + Vector((rng.uniform(-0.08, 0.08) * base_r, -lean * height * scale, height * scale)))
    return hull(bm, pts)


def band_ring(bm, r_in=0.93, r_out=1.0, height=0.05, sides=48, segments=None, gap=0.0):
    """Ground-hugging bevelled band at radius 1. segments=n splits it into n separate bevelled blocks."""
    def block(a0, a1, steps):
        rings = []
        for i in range(steps + 1):
            a = a0 + (a1 - a0) * i / steps
            c, s = math.cos(a), math.sin(a)
            bev = (r_out - r_in) * 0.22
            prof = [(r_in, 0.0), (r_in + bev, height), (r_out - bev, height), (r_out, 0.0)]
            rings.append([bm.verts.new((c * r, s * r, z)) for r, z in prof])
        for q0, q1 in zip(rings, rings[1:]):
            for k in range(3):
                bm.faces.new((q0[k], q0[k + 1], q1[k + 1], q1[k]))
            bm.faces.new((q0[3], q0[0], q1[0], q1[3]))
        if segments:
            bm.faces.new(list(reversed(rings[0])))
            bm.faces.new(rings[-1])
    if segments:
        for k in range(segments):
            a0 = 2 * math.pi * (k + gap / 2) / segments
            a1 = 2 * math.pi * (k + 1 - gap / 2) / segments
            block(a0, a1, max(1, sides // segments))
    else:
        block(0.0, 2 * math.pi, sides)
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=1e-5)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))


def flat_card(bm, half=1.0, z=0.02):
    vs = [bm.verts.new((x, y, z)) for x, y in ((-half, -half), (half, -half), (half, half), (-half, half))]
    bm.faces.new(vs)


def crack_texture(path, seed, color, core, size=512, branches=9):
    """Radial branching cracks with a soft glow, RGBA with a transparent background."""
    rng = random.Random(seed)
    acc = np.zeros((size, size), np.float32)

    def stamp(x, y, w):
        x0, x1 = int(max(0, x - w - 1)), int(min(size, x + w + 2))
        y0, y1 = int(max(0, y - w - 1)), int(min(size, y + w + 2))
        if x0 >= x1 or y0 >= y1:
            return
        yy, xx = np.mgrid[y0:y1, x0:x1]
        d = np.sqrt((xx - x) ** 2 + (yy - y) ** 2)
        acc[y0:y1, x0:x1] = np.maximum(acc[y0:y1, x0:x1], np.clip(1.2 - d / max(w, 0.6), 0, 1))

    def branch(x, y, ang, length, width, depth):
        steps = int(length / 3)
        for i in range(steps):
            ang += rng.uniform(-0.28, 0.28)
            x += math.cos(ang) * 3
            y += math.sin(ang) * 3
            if not (4 < x < size - 4 and 4 < y < size - 4):
                return
            edge = math.hypot(x - size / 2, y - size / 2) / (size / 2)
            if edge > 0.96:
                return
            stamp(x, y, width * (1 - 0.6 * i / max(steps, 1)))
            if depth < 3 and rng.random() < 0.07:
                branch(x, y, ang + rng.choice((-1, 1)) * rng.uniform(0.5, 1.1), length * 0.55, width * 0.65,
                       depth + 1)

    for k in range(branches):
        a = 2 * math.pi * k / branches + rng.uniform(-0.2, 0.2)
        branch(size / 2, size / 2, a, size * rng.uniform(0.3, 0.46), 4.5, 0)
    glow = acc.copy()
    for _ in range(10):
        glow = (glow + np.roll(glow, 1, 0) + np.roll(glow, -1, 0) + np.roll(glow, 1, 1) + np.roll(glow, -1, 1)) / 5
    yy, xx = np.mgrid[0:size, 0:size]
    fade = np.clip(1.15 - np.sqrt((xx - size / 2) ** 2 + (yy - size / 2) ** 2) / (size / 2), 0, 1)
    line = np.clip(acc, 0, 1)
    alpha = np.clip(line + glow * 1.6, 0, 1) * np.clip(fade * 2.2, 0, 1)
    c0, c1 = np.array(hexc(color), np.float32), np.array(hexc(core), np.float32)
    rgb = c0[None, None, :] * (1 - line[..., None]) + c1[None, None, :] * line[..., None]
    img = np.concatenate([rgb, alpha[..., None]], -1)
    im = bpy.data.images.new(path.stem, size, size, alpha=True)
    im.pixels.foreach_set(np.ascontiguousarray(img[::-1], dtype=np.float32).ravel())
    im.filepath_raw = str(path)
    im.file_format = "PNG"
    im.save()
    return im


def zigzag(bm, rng, length=3.0, w=0.07, t=0.05):
    """Lightning ribbon: a zigzag bolt along -Y from the origin, hugging the floor, diamond cross-section."""
    n = 9
    pts = []
    for i in range(n + 1):
        f = i / n
        side = (1 if i % 2 else -1) * rng.uniform(0.18, 0.4) * math.sin(math.pi * f) ** 0.6
        pts.append(Vector((side, -length * f + rng.uniform(-0.06, 0.06) * (0 < i < n),
                           0.08 + 0.3 * math.sin(math.pi * f) * rng.uniform(0.4, 1.0))))
    pts[0] = Vector((0, 0, 0.05))
    rings = []
    for i, p in enumerate(pts):
        d = (pts[min(i + 1, n)] - pts[max(i - 1, 0)]).normalized()
        side = d.cross(Vector((0, 0, 1))).normalized()
        k = 0.25 + 0.75 * math.sin(math.pi * i / n)
        rings.append([bm.verts.new(p + side * w * k), bm.verts.new(p + Vector((0, 0, t * k))),
                      bm.verts.new(p - side * w * k), bm.verts.new(p - Vector((0, 0, t * k)))])
    for q0, q1 in zip(rings, rings[1:]):
        for k in range(4):
            bm.faces.new((q0[k], q0[(k + 1) % 4], q1[(k + 1) % 4], q1[k]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    # one short fork
    a, b = pts[4], pts[4] + Vector((0.45, -0.35, 0.12))
    side = Vector((0.6, 0.8, 0)).normalized()
    f0 = [bm.verts.new(a + side * w * 0.6), bm.verts.new(a + Vector((0, 0, t * 0.6))),
          bm.verts.new(a - side * w * 0.6), bm.verts.new(a - Vector((0, 0, t * 0.6)))]
    tip = bm.verts.new(b)
    for k in range(4):
        bm.faces.new((f0[k], f0[(k + 1) % 4], tip))
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    return length


def spark_star(bm, rng, spikes=18):
    """Radiant floor spark burst: a flat star of thin spikes, radius 1, slightly raised at the centre."""
    c_top = bm.verts.new((0, 0, 0.12))
    c_bot = bm.verts.new((0, 0, 0.0))
    ring, low = [], []
    for k in range(spikes):
        a = 2 * math.pi * k / spikes
        ring.append(bm.verts.new((math.cos(a) * 0.16, math.sin(a) * 0.16, 0.06)))
        low.append(bm.verts.new((math.cos(a) * 0.16, math.sin(a) * 0.16, 0.0)))
    for k in range(spikes):
        j = (k + 1) % spikes
        a = 2 * math.pi * (k + 0.5) / spikes + rng.uniform(-0.05, 0.05)
        r = rng.uniform(0.55, 1.0) if k % 2 else rng.uniform(0.3, 0.6)
        tip = bm.verts.new((math.cos(a) * r, math.sin(a) * r, 0.02))
        bm.faces.new((ring[k], ring[j], tip))       # top of the spike
        bm.faces.new((low[j], low[k], tip))         # underside
        bm.faces.new((ring[k], tip, low[k]))        # closed sides
        bm.faces.new((ring[j], low[j], tip))
        bm.faces.new((ring[k], ring[j], c_top))
        bm.faces.new((low[j], low[k], c_bot))
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))


def disk(bm, r=1.0, sides=24, dome=0.06):
    c = bm.verts.new((0, 0, dome))
    b = bm.verts.new((0, 0, 0))
    ring = [bm.verts.new((math.cos(2 * math.pi * k / sides) * r, math.sin(2 * math.pi * k / sides) * r, 0.01))
            for k in range(sides)]
    for k in range(sides):
        j = (k + 1) % sides
        bm.faces.new((ring[k], ring[j], c))
        bm.faces.new((ring[j], ring[k], b))


SLASH_R, SLASH_SWEEP = 2.2, 150.0


def slash(bm):
    """Crescent slash in the horizontal plane. Its START tip is the origin; it sweeps right (-X) to left around
    arcCenter. Lens cross-section, widest mid-swing."""
    half = math.radians(SLASH_SWEEP / 2)
    C = Vector((SLASH_R * math.sin(half), SLASH_R * math.cos(half), 0))
    n = 20
    rings = []
    for i in range(n + 1):
        f = i / n
        phi = -half + 2 * half * f
        w = 0.02 + 0.62 * math.sin(math.pi * f) ** 0.9
        d = Vector((math.sin(phi), -math.cos(phi), 0))
        outer = C + d * SLASH_R
        inner = C + d * (SLASH_R - w)
        mid = C + d * (SLASH_R - w * 0.35)
        th = 0.015 + 0.05 * math.sin(math.pi * f)
        rings.append([bm.verts.new(outer), bm.verts.new(mid + Vector((0, 0, th))), bm.verts.new(inner),
                      bm.verts.new(mid - Vector((0, 0, th)))])
    for q0, q1 in zip(rings, rings[1:]):
        for k in range(4):
            bm.faces.new((q0[k], q0[(k + 1) % 4], q1[(k + 1) % 4], q1[k]))
    bm.faces.new(list(reversed(rings[0])))
    bm.faces.new(rings[-1])
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    return C


def trail(bm):
    """Unit-length trail from the origin (thin start) to y = -1 (wide, three-pronged). A horizontal and a vertical
    blade crossed, so it reads from any angle; the game scales its length to the dash distance."""
    prof = [(0.0, 0.0), (0.03, -0.25), (0.1, -0.6), (0.22, -0.82), (0.26, -1.0), (0.15, -0.9), (0.09, -1.0),
            (0.0, -0.86)]
    half = prof + [(-x, y) for x, y in reversed(prof[1:-1])]
    for plane in ("h", "v"):
        top, bot = [], []
        for x, y in half:
            if plane == "h":
                top.append(bm.verts.new((x, y, 0.012)))
                bot.append(bm.verts.new((x, y, -0.012)))
            else:
                top.append(bm.verts.new((0.012, y, x)))
                bot.append(bm.verts.new((-0.012, y, x)))
        bm.faces.new(top)
        bm.faces.new(list(reversed(bot)))
        n = len(half)
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((top[j], top[i], bot[i], bot[j]))
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))


def rock_cluster(rng, height, width, spikes):
    """Jagged spike cluster (rock bmesh) + lava seams (glow bmesh). Base centre at the origin."""
    rock, glow = bmesh.new(), bmesh.new()
    specs = [(0.0, 0.0, 1.0)]
    for k in range(spikes - 1):
        a = 2 * math.pi * k / (spikes - 1) + rng.uniform(-0.3, 0.3)
        d = rng.uniform(0.28, 0.5) * width
        specs.append((math.cos(a) * d, math.sin(a) * d * 0.7, rng.uniform(0.38, 0.75)))
    for (cx, cy, hs) in specs:
        h = height * hs
        br = max(0.22, h * rng.uniform(0.2, 0.3))
        base = []
        n = rng.choice((4, 5))
        for k in range(n):
            a = 2 * math.pi * k / n + rng.uniform(-0.3, 0.3)
            base.append(Vector((cx + math.cos(a) * br, cy + math.sin(a) * br, 0.0)))
        out = Vector((cx, cy, 0))
        lean = out.normalized() * h * 0.28 if out.length > 1e-3 else Vector((rng.uniform(-0.1, 0.1) * h, 0, 0))
        apex = Vector((cx, cy, h)) + lean
        waist = [b.lerp(apex, 0.3) + (b - Vector((cx, cy, 0))) * 0.25 for b in base]
        hull(rock, base + waist + [apex])
        # lava seams: thin slivers up two faces, sitting just proud of the rock
        for k in rng.sample(range(n), 2):
            b0, b1 = base[k], base[(k + 1) % n]
            mid = (b0 + b1) / 2
            nrm = (mid - Vector((cx, cy, 0))).normalized()
            top = mid.lerp(apex, rng.uniform(0.45, 0.7)) + nrm * 0.06
            w = (b1 - b0).normalized() * br * 0.14
            p0, p1 = mid + nrm * 0.07 - w, mid + nrm * 0.07 + w
            kink = (mid.lerp(top, 0.5) + nrm * 0.05 + w * rng.uniform(-1.5, 1.5))
            vs = [glow.verts.new(p) for p in (p0, p1, kink + w * 0.6, kink - w * 0.6, top)]
            for f in (glow.faces.new((vs[0], vs[1], vs[2], vs[3])), glow.faces.new((vs[3], vs[2], vs[4]))):
                f.normal_update()
                if f.normal.dot(nrm) < 0:   # seams sit proud of the rock and face outwards
                    f.normal_flip()
    for k in range(spikes):                                                   # rubble at the base
        a = rng.uniform(0, 2 * math.pi)
        d = rng.uniform(0.45, 0.62) * width
        c = Vector((math.cos(a) * d, math.sin(a) * d * 0.75, 0))
        s = rng.uniform(0.12, 0.24) * height * 0.5
        hull(rock, [c + Vector((rng.uniform(-s, s), rng.uniform(-s, s), rng.uniform(0, s * 1.2))) for _ in range(7)])
    # lava pool under the cluster
    pool_c = glow.verts.new((0, 0, 0.05))
    ring = []
    for k in range(12):
        a = 2 * math.pi * k / 12
        r = width * rng.uniform(0.42, 0.6)
        ring.append(glow.verts.new((math.cos(a) * r, math.sin(a) * r * 0.75, 0.02)))
    for k in range(12):
        glow.faces.new((ring[k], ring[(k + 1) % 12], pool_c))
    return rock, glow


# ======================================================================================================================
# Kits
# ======================================================================================================================
class Kit:
    def __init__(self, name, display, weapon, colours):
        self.name = name
        self.display = display
        self.weapon = weapon
        self.out = OUT / name
        self.out.mkdir(parents=True, exist_ok=True)
        self.scene = reset_scene()
        self.coll = bpy.data.collections.new(name)
        self.scene.collection.children.link(self.coll)
        self.pieces = {}
        self.order = []
        self.colours = colours

    def piece(self, name, objects, pivot, notes, scale, extra=None):
        self.pieces[name] = dict(objects=objects, pivot=pivot, notes=notes, scale=scale, extra=extra or {})
        self.order.append(name)

    def export(self):
        data = {}
        for name in self.order:
            p = self.pieces[name]
            obs = p["objects"]
            for o in self.scene.objects:
                o.select_set(False)
            for o in obs:
                o.select_set(True)
            bpy.context.view_layer.objects.active = obs[0]
            glb = self.out / f"{name}.glb"
            res = bpy.ops.export_scene.gltf(filepath=str(glb), export_format="GLB", use_selection=True,
                                            export_yup=True, export_apply=True, export_materials="EXPORT",
                                            export_cameras=False, export_lights=False, export_extras=False,
                                            export_animations=False, export_image_format="AUTO")
            if "FINISHED" not in res:
                raise RuntimeError(f"export failed: {glb}")
            self.verify(glb, obs)
            bpy.context.view_layer.update()
            lo, hi = bounds(obs)
            meshes = []
            for o in obs:
                info = json.loads(o.data.materials[0]["vfx"])
                meshes.append(dict(name=o.name, tris=tri_count(o), material=o.data.materials[0].name,
                                   robloxMaterial="Neon" if info["emissive"] else
                                   ("Glass" if info["transparency"] > 0 else "Slate"), **info))
            data[name] = dict(file=f"{name}.glb", pivot=p["pivot"], size=r4(hi - lo), bboxMin=r4(lo),
                              bboxMax=r4(hi), sizeMeters=r4((hi - lo) / M), meshes=meshes, scale=p["scale"],
                              notes=p["notes"], **p["extra"])
        return data

    def verify(self, glb, obs):
        names = {o.name: o for o in obs}
        for o in obs:
            o.name = "__src_" + o.name
        before = set(bpy.data.objects)
        bpy.ops.import_scene.gltf(filepath=str(glb))
        new = [o for o in bpy.data.objects if o not in before]
        got = {o.name: o for o in new if o.type == "MESH"}
        errors = []
        if set(got) != set(names):
            errors.append(f"names {sorted(got)} != {sorted(names)}")
        for n, o in got.items():
            if o.matrix_world.translation.length > 1e-4:
                errors.append(f"{n}: origin {r4(o.matrix_world.translation)} is not the pivot")
            if n in names and tri_count(o) != tri_count(names[n]):
                errors.append(f"{n}: {tri_count(o)} tris != {tri_count(names[n])}")
        for o in new:
            bpy.data.objects.remove(o, do_unlink=True)
        for n, o in names.items():
            o.name = n
        if errors:
            raise RuntimeError(f"{glb.name} verify failed: " + "; ".join(errors))

    def layout(self, gap=0.8):
        """Spread the pieces along X for the editable .blend and the contact sheet."""
        x = 0.0
        offsets = {}
        bpy.context.view_layer.update()
        for name in self.order:
            obs = self.pieces[name]["objects"]
            lo, hi = bounds(obs)
            dx = x - lo.x
            for o in obs:
                o.location.x += dx
            offsets[name] = round(dx, 4)
            x += (hi.x - lo.x) + gap
        bpy.context.view_layer.update()
        return offsets, x - gap

    def finish(self, data, render):
        offsets, width = self.layout()
        for n in data:
            data[n]["blendLayoutOffsetX"] = offsets[n]
        doc = dict(kit=self.name, power=self.name, displayName=self.display, weapon=self.weapon,
                   studsPerMeter=M, axes="Blender Z up, forward -Y; Roblox = (-x, z, y)",
                   origin="floor impact point; every piece's GLB origin is its own pivot (see each piece)",
                   collection=self.name, colours=self.colours, pieces=data,
                   contactSheet=f"{self.name}_contact.png",
                   usage="every piece is cosmetic: CanCollide, CanQuery and CanTouch off, cleaned up after the effect")
        (self.out / "vfx.json").write_text(json.dumps(doc, indent=1), encoding="utf-8")
        bpy.ops.wm.save_as_mainfile(filepath=str(self.out / f"{self.name}.blend"), compress=True, copy=True)
        if render:
            contact_sheet(self, width)
        tris = sum(m["tris"] for p in data.values() for m in p["meshes"])
        log(f"done {self.name}: {len(data)} pieces, {tris} tris")


def contact_sheet(kit, width):
    sc = kit.scene
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = 64
    sc.cycles.use_denoising = False   # the denoiser ran this laptop out of memory; the scenes are simple
    sc.cycles.use_adaptive_sampling = True
    sc.render.threads_mode = "FIXED"
    sc.render.threads = 4
    sc.render.resolution_x, sc.render.resolution_y = 960, 540
    sc.view_settings.view_transform = "Standard"
    w = bpy.data.worlds.new("VfxWorld")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs["Color"].default_value = (0.012, 0.014, 0.02, 1)
    w.node_tree.nodes["Background"].inputs["Strength"].default_value = 1.0
    sc.world = w
    me = bpy.data.meshes.new("QC_Floor")
    s = 200
    me.from_pydata([(-s, -s, -0.01), (s, -s, -0.01), (s, s, -0.01), (-s, s, -0.01)], [], [(0, 1, 2, 3)])
    fm = bpy.data.materials.new("QC_Floor")
    fm.use_nodes = True
    fm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.05, 0.055, 0.065, 1)
    fm.node_tree.nodes["Principled BSDF"].inputs["Roughness"].default_value = 0.6
    me.materials.append(fm)
    floor = bpy.data.objects.new("QC_Floor", me)
    sc.collection.objects.link(floor)
    cx = width / 2
    for nm, loc, energy in (("Key", (cx + width * 0.3, -width * 0.9, width * 0.9), 60 * width * width),
                            ("Fill", (cx - width * 0.6, -width * 0.5, width * 0.4), 20 * width * width)):
        ld = bpy.data.lights.new(nm, "AREA")
        ld.energy = energy
        ld.size = width * 0.5
        ob = bpy.data.objects.new(nm, ld)
        ob.location = loc
        ob.rotation_euler = (Vector((cx, 0, 0.5)) - Vector(loc)).to_track_quat("-Z", "Y").to_euler()
        sc.collection.objects.link(ob)

    def cam(name, loc, target, ortho=None, lens=35):
        cd = bpy.data.cameras.new(name)
        cd.clip_end = 1000
        if ortho:
            cd.type = "ORTHO"
            cd.ortho_scale = ortho
        else:
            cd.lens = lens
        ob = bpy.data.objects.new(name, cd)
        sc.collection.objects.link(ob)
        d = (Vector(target) - Vector(loc)).normalized()
        up = Vector((0, 0, 1)) if abs(d.z) < 0.99 else Vector((0, 1, 0))
        right = d.cross(up).normalized()
        upc = right.cross(d).normalized()
        m = Matrix((right, upc, -d)).transposed().to_4x4()
        m.translation = Vector(loc)
        ob.matrix_world = m
        return ob

    shots = [("a", cam("Cam_34", (cx - width * 0.15, -width * 0.95, width * 0.5), (cx, -0.3, 0.8), lens=30)),
             ("b", cam("Cam_Top", (cx, -0.5, 60), (cx, -0.5, 0), ortho=width * 1.12))]
    tiles = []
    for tag, c in shots:
        sc.camera = c
        path = kit.out / f"_{tag}.png"
        sc.render.filepath = str(path)
        bpy.ops.render.render(write_still=True)
        im = bpy.data.images.load(str(path))
        a = np.empty(im.size[0] * im.size[1] * 4, np.float32)
        im.pixels.foreach_get(a)
        tiles.append(a.reshape(im.size[1], im.size[0], 4))
        bpy.data.images.remove(im)
        path.unlink()
    sheet = np.concatenate([tiles[1], tiles[0]], 0)  # rows are bottom-up: three-quarter on top, plan below
    out = bpy.data.images.new("contact", sheet.shape[1], sheet.shape[0], alpha=True)
    out.pixels.foreach_set(np.ascontiguousarray(sheet, dtype=np.float32).ravel())
    out.filepath_raw = str(kit.out / f"{kit.name}_contact.png")
    out.file_format = "PNG"
    out.save()
    log(f"render {kit.name}/{kit.name}_contact.png")


RING_SCALE = ("modelled at radius 1 stud: scale X and Z (Roblox) to the gameplay radius in studs "
              "(5 m = 17.85) and set the height separately")


def build_glacial_slam(render):
    rng = random.Random(21001)
    kit = Kit("glacial_slam", "Glacial Slam", "frost_axe",
              dict(ice=rgb255("#8FD8FF"), core=rgb255("#35E6FF"), crack=rgb255("#6FE9FF")))
    ice = material("M_glacial_Ice", "#8FD8FF", alpha=0.5, rough=0.08)
    core = material("M_glacial_Core", "#35E6FF", emissive=6.0)
    for tag, hm, br in (("S", 0.5, 0.42), ("M", 0.9, 0.62), ("L", 1.3, 0.82)):
        h = hm * M
        seed = rng.random()
        bm = bmesh.new()
        crystal(bm, random.Random(seed), h, br)
        outer = to_object(f"Wedge_{tag}", bm, ice, kit.coll)
        bm = bmesh.new()
        crystal(bm, random.Random(seed), h, br, scale=0.52, shift=(0, -0.03 * h, 0.02))
        inner = to_object(f"Wedge_{tag}_Core", bm, core, kit.coll)
        kit.piece(f"Wedge_{tag}", [outer, inner], "base centre on the floor",
                  f"ice shard {hm} m tall, leans towards -Y (place it facing outwards from the impact point); "
                  "Wedge (translucent) + Wedge_Core (emissive)", "use as modelled; tall shards stay near the centre",
                  dict(heightMeters=hm, leanAxis=[0, -1, 0]))
    bm = bmesh.new()
    band_ring(bm, 0.955, 1.0, 0.035, 64)
    kit.piece("RingStrip", [to_object("RingStrip", bm, core, kit.coll)], "centred flat on the floor",
              "thin ground-hugging cyan ring (warning + expanding impact ring)", RING_SCALE, dict(radius=1.0))
    bm = bmesh.new()
    r = random.Random(7)
    hull(bm, [(0.16 * math.cos(2 * math.pi * k / 5 + r.uniform(-0.2, 0.2)),
               0.16 * math.sin(2 * math.pi * k / 5 + r.uniform(-0.2, 0.2)), 0) for k in range(5)]
         + [(0.03, 0.0, 0.3), (-0.02, 0.02, -0.25)])
    kit.piece("IceChip", [to_object("IceChip", bm, ice, kit.coll)], "centre of the chip",
              "small ice chip (~0.15 m) for the burst; spawn several with random rotation", "use as modelled or 0.7-1.4x")
    tex = crack_texture(kit.out / "CrackCard.png", 311, "#3FD0FF", "#E6FBFF")
    card_mat = material("M_glacial_Crack", "#6FE9FF", emissive=3.0, image=tex)
    bm = bmesh.new()
    flat_card(bm)
    card = to_object("CrackCard", bm, card_mat, kit.coll, uv=lambda co: ((co.x + 1) / 2, (co.y + 1) / 2))
    kit.piece("CrackCard", [card], "centred flat on the floor",
              "flat 2 x 2 card, UV 0..1, CrackCard.png (512 px, transparent background) as a decal / SurfaceGui / "
              "Texture on its top face", "modelled at half-size 1 stud: scale X and Z to the gameplay radius",
              dict(texture="CrackCard.png", radius=1.0))
    kit.finish(kit.export(), render)


def build_kinetic_pulse(render):
    rng = random.Random(22002)
    kit = Kit("kinetic_pulse", "Kinetic Pulse", "tactical_baton",
              dict(amber=rgb255("#FFA21A"), arc=rgb255("#BFD9FF"), flash=rgb255("#FFE9B0")))
    amber = material("M_pulse_Amber", "#FFA21A", emissive=6.0)
    arc = material("M_pulse_Arc", "#BFD9FF", emissive=8.0)
    flash = material("M_pulse_Flash", "#FFE9B0", emissive=8.0, alpha=0.85)
    bm = bmesh.new()
    band_ring(bm, 0.9, 1.0, 0.045, 64, segments=16, gap=0.12)
    kit.piece("RingStrip", [to_object("RingStrip", bm, amber, kit.coll)], "centred flat on the floor",
              "bevelled ring in 16 segments (expanding pressure ring)", RING_SCALE, dict(radius=1.0, segments=16))
    bm = bmesh.new()
    length = zigzag(bm, rng)
    kit.piece("LightningRibbon", [to_object("LightningRibbon", bm, arc, kit.coll)], "start of the bolt, on the floor",
              "zigzag arc that runs along -Y from its start and stays under 0.5 studs high; place several along the "
              "ring, tangent to it", "use as modelled (3 studs long) or scale its length", dict(length=length))
    bm = bmesh.new()
    spark_star(bm, rng)
    kit.piece("SparkCard", [to_object("SparkCard", bm, amber, kit.coll)], "centred flat on the floor",
              "radiant floor spark burst (flat star mesh, no texture needed)",
              "modelled at radius 1 stud: scale to 2-4 studs at the impact point", dict(radius=1.0))
    bm = bmesh.new()
    disk(bm)
    kit.piece("ContactDisk", [to_object("ContactDisk", bm, flash, kit.coll)], "centred flat on the floor",
              "contact flash disk under the baton tip; show for a few frames only (the strongest flash is brief)",
              "modelled at radius 1 stud: scale to 1.5-3 studs", dict(radius=1.0))
    kit.finish(kit.export(), render)


def build_shadow_dash(render):
    kit = Kit("shadow_dash", "Shadow Dash", "shadow_tanto / crimson_fang", dict(violet=rgb255("#7B2CFF")))
    violet = material("M_dash_Violet", "#7B2CFF", emissive=1.6, alpha=0.8)
    trail_m = material("M_dash_Trail", "#7B2CFF", emissive=1.2, alpha=0.55)
    bm = bmesh.new()
    C = slash(bm)
    kit.piece("SlashRibbon", [to_object("SlashRibbon", bm, violet, kit.coll)],
              "start tip of the slash (the right-hand end, where the blade begins its swing)",
              "horizontal crescent, sweeps right to left across the front (-Y) around arcCenter; put arcCenter on "
              "the player at blade height at the end of the dash",
              "use as modelled (radius 2.2 studs) or scale uniformly",
              dict(arcCenter=r4(C), arcRadius=SLASH_R, sweepDegrees=SLASH_SWEEP))
    bm = bmesh.new()
    trail(bm)
    kit.piece("TrailStrip", [to_object("TrailStrip", bm, trail_m, kit.coll)],
              "start of the dash (thin end)",
              "runs from the origin to y = -1 (the dasher's end, wide and three-pronged); a horizontal and a "
              "vertical blade crossed",
              "modelled 1 stud long: scale its length (Roblox Z) to the dash distance in studs (6 m = 21.4), "
              "width and height 2-4x", dict(length=1.0))
    kit.finish(kit.export(), render)


def build_magma_eruption(render):
    rng = random.Random(24004)
    kit = Kit("magma_eruption", "Magma Eruption", "obsidian_blade",
              dict(rock=rgb255("#1E1B1C"), lava=rgb255("#FF6A14"), crack=rgb255("#FF8A2A")))
    rock_m = material("M_magma_Rock", "#1E1B1C", rough=0.75)
    lava = material("M_magma_Lava", "#FF6A14", emissive=7.0)
    for tag, hm, wm, n in (("S", 0.45, 0.9, 5), ("M", 0.7, 1.25, 7), ("L", 1.0, 1.6, 9)):
        rock, glow = rock_cluster(rng, hm * M, wm * M / 2, n)
        ro = to_object(f"Rocks_{tag}", rock, rock_m, kit.coll)
        go = to_object(f"Rocks_{tag}_Glow", glow, lava, kit.coll)
        kit.piece(f"Rocks_{tag}", [ro, go], "base centre on the floor",
                  f"spike cluster {hm} m tall, {wm} m wide (fits the 2 m wide line); Rocks (dark rock) + Rocks_Glow "
                  "(lava seams and pool, emissive). One per pulse: S at 0-2 m, M at 2-4 m, L at 4-6 m, or mix",
                  "use as modelled; rise from below the floor over ~0.15 s", dict(heightMeters=hm, widthMeters=wm))
    tex = crack_texture(kit.out / "CrackCard.png", 977, "#FF6A14", "#FFE08A", branches=7)
    card_mat = material("M_magma_Crack", "#FF8A2A", emissive=3.0, image=tex)
    bm = bmesh.new()
    flat_card(bm)
    card = to_object("CrackCard", bm, card_mat, kit.coll, uv=lambda co: ((co.x + 1) / 2, (co.y + 1) / 2))
    kit.piece("CrackCard", [card], "centred flat on the floor",
              "flat 2 x 2 card, UV 0..1, CrackCard.png (512 px, transparent background) under each rock cluster",
              "modelled at half-size 1 stud: scale X and Z to ~1 m (3.57 studs) per pulse",
              dict(texture="CrackCard.png", radius=1.0))
    bm = bmesh.new()
    band_ring(bm, 0.93, 1.0, 0.03, 48)
    kit.piece("Ring", [to_object("Ring", bm, lava, kit.coll)], "centred flat on the floor",
              "warning ring per pulse (three along the line during the windup)",
              "modelled at radius 1 stud: scale X and Z to ~1 m (3.57 studs)", dict(radius=1.0))
    kit.finish(kit.export(), render)


KITS = {"glacial_slam": build_glacial_slam, "kinetic_pulse": build_kinetic_pulse, "shadow_dash": build_shadow_dash,
        "magma_eruption": build_magma_eruption}


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = argv[argv.index("--only") + 1].split(",") if "--only" in argv else list(KITS)
    render = "--no-render" not in argv
    for name in KITS:
        if name in only:
            KITS[name](render)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
