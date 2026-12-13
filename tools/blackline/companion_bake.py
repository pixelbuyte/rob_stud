"""BLACKLINE companion baker: Blender clips -> the EditableMesh shop/HQ pipeline, with no Roblox upload.

Runs inside headless Blender 5.2 (one Blender process; it opens the blends one after another):

  blender -b --factory-startup --python-exit-code 1 --python tools/blackline/companion_bake.py -- <command> [options]

Commands
  verify  [--entry NAME ...]
      Re-bakes each entry from its source blend exactly the way Codex did (Studio-Art mesh.py + rig.py, and the
      Cairn-QC pack.py variant for the Fang Cairn) and compares the result with the entry that is in
      src/client/UI/StoreGeometry.luau and CompanionClips.luau: byte-exact, or every decoded bone transform within
      one quantization step. Clips added by 'append' follow the base clips and are listed. Exit code 1 on a
      mismatch. Default: every entry of the modules (an alias is checked against the bytes it points to).
  append  --entry NAME --from SRC.blend [--actions A,B | --clip-list clip_list.json] [--write]
      Bakes named actions from another blend onto an existing entry. The actions are appended into the entry's own
      source blend and evaluated on its armature, so bones are mapped by name. Where a bone's rest rotation differs
      from the source rig, its channels are turned into the target bone's frame (--retarget armature, default) so the
      armature-space motion matches; --retarget local copies the local channels as they are. Bones missing on
      either side, rest-pose differences and rotation-mode mismatches are reported; channels of bones the entry
      lacks (Ring.L, Toes.L, ...) are dropped with a warning, and bone scale (not in the format) is reported.
      With --clip-list only clips whose status is "new" are taken (--include-existing for all), clips the entry
      already has are skipped (--replace re-bakes them), and the list's markers are reported in frames and seconds
      from the clip start, with a CinematicConfig.Clips snippet. The entry's current bytes are kept verbatim and
      the new clip blocks are added after them. The base is re-baked and checked against the current entry first;
      if the bind does not match, nothing is written.
  build   --entry NAME [--base SRC.blend] [--actions A,B] [--write]
      Builds a whole entry (mesh + weights + every action of the base blend) from the rest pose. Used for the look-B
      entries Cairn_B and Aerie_B and the wolves Frostfang and Anubis. If the result is byte-identical to another entry, the entry is written as an alias
      ("@Target") so the phone does not download the same art twice.
  sockets [--entry NAME ...] [--write]
      Writes "<entry>#sockets" into CompanionClips: attach points (Mouth, AntlerTipL/R, TalonsL/R, RingL/R, Back,
      Head, Center) bound to a joint, for CompanionRig.socket. Checks first that the base gives the shipped mesh.
  sizes
      Prints the size of every entry.

Options
  --write            write src/client/UI/StoreGeometry.luau / CompanionClips.luau (otherwise a dry run)
  --report PATH      also write the JSON report to PATH
  --rate N           clip samples per second for new clips. Default: base clips 15 (Codex's rate); appended clips
                     "auto" = the lowest of TUNING["rates"] whose playback (Rig.pose lerps between samples) stays
                     within TUNING["max_lerp_error"] studs of the source at every source frame
  --retarget M       armature | local (append only, see above)
  --root-motion M    auto | keep | strip  (new clips only; auto strips the root translation only when it would
                     overflow the int16 range of the format, ~10.9 studs at scale 1)

Formats (see src/client/UI/StoreArt.luau and CompanionRig.luau, which decode them):
  StoreGeometry[id]  = base64(zstd( u16 vertexCount, vertexCount * i16 xyz (Blender (-x, z, y) * 2000),
                                    then per triangle u16 a, b, c, u8 r, g, b ))
  CompanionClips[id] = base64(zstd( u8 boneCount, per vertex u8 n + n * (u8 bone, u8 weight),
                                    then per clip name \\0, u8 frames, u16 ms, (frames + 1) * boneCount * 7 i16:
                                    mesh-space delta translation * 3000, quaternion x y z w * 32000 ))
  A value that starts with "@" is an alias for another entry of the same module.
"""

import argparse
import base64
import json
import math
import os
import re
import struct
import sys

import bpy
from mathutils import Matrix, Vector

try:
    import zstandard
except ImportError:  # Blender 5.2 bundles zstandard 0.25; keep a clear message for other builds.
    zstandard = None

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", ".."))
UI = os.path.join(REPO, "src", "client", "UI")
MODULES = {
    "geometry": os.path.join(UI, "StoreGeometry.luau"),
    "clips": os.path.join(UI, "CompanionClips.luau"),
}
HEADERS = {
    "geometry": "--!strict\n-- Blender static LOD for the showroom only. Written by tools/blackline/companion_bake.py.\n"
    "-- Look B entries are named <id>_B; a value starting with @ names another entry with the same art.\n",
    "clips": "--!strict\n-- Baked Blender weights and motion. See CompanionRig for layout. Written by tools/blackline/companion_bake.py.\n"
    "-- Look B entries are named <id>_B; a value starting with @ names another entry with the same art.\n",
}
HOME = os.path.expanduser("~")
STUDIO = os.environ.get("BLACKLINE_STUDIO_ART", os.path.join(HOME, "Downloads", "BLACKLINE-Studio-Art"))
CAIRN_QC = os.environ.get("BLACKLINE_CAIRN_QC", os.path.join(HOME, "Downloads", "BLACKLINE-Cairn-QC"))
CREATURES = os.environ.get(
    "BLACKLINE_CREATURES", os.path.normpath(os.path.join(REPO, "..", "..", "blackline", "assets", "creatures"))
)

# Tuning and the recipe of every entry. "codex" entries are re-baked exactly as they were made (bind pose = the
# pose the blend opens in); new entries bind at the rest pose.
TUNING = {
    "rate": 15,  # clip samples per second (Codex's rate; the shipped clips and every re-bake check use it)
    "rates": (15, 30),  # "auto" rate for new clips: the lowest of these whose playback error is under the limit
    "max_lerp_error": 0.03,  # studs at scale 1: how far a bone end may drift from the source between two samples
    "vertex_scale": 2000,
    "translation_scale": 3000,
    "quaternion_scale": 32000,
    "weight_floor": 0.002,
    "max_influences": 4,
    "glow_cairn": (0.53, 0.19, 1.0),
    "glow_teal": (0.035, 0.88, 0.78),
    "recess": (0.045, 0.025, 0.063),
    "max_vertices": 4000,  # phone budget per entry (EditableMesh, shop + HQ + cinematic)
    "min_translation_unit": 1000,  # coarsest translation unit a clip may use (1 mm steps, +-32 studs)
    "retarget_angle_deg": 0.5,  # rest rotations closer than this are treated as equal (plain local channels)
    "scale_warning": 0.01,  # Roblox bones cannot scale; warn when a source bone scales more than this
}
CINEMATIC = os.path.join(CREATURES, "cinematic_clips")
AERIE_CINEMATIC = os.path.join(CINEMATIC, "aerie", "aerie_cinematic_v1.blend")


def aerie_b_base():
    """Look B of Aerie: the cinematic blend (separate Ring.L / Ring.R and Toes bones) once its clip list exists,
    otherwise the movement blend, which is the same art as look A."""
    if os.path.isfile(os.path.join(os.path.dirname(AERIE_CINEMATIC), "clip_list.json")):
        return AERIE_CINEMATIC
    return os.path.join(CREATURES, "aerie", "aerie_movement.blend")


ENTRIES = {
    "Aerie": dict(base=os.path.join(STUDIO, "aerie", "aerie_refined.blend"), colors="principled",
                  glow=TUNING["glow_teal"], bind="loaded", codex=True),
    "Buoy": dict(base=os.path.join(STUDIO, "buoy", "buoy_refined.blend"), colors="principled",
                 glow=TUNING["glow_teal"], bind="loaded", codex=True),
    "Brineback": dict(base=os.path.join(STUDIO, "brineback", "brineback_refined.blend"), colors="principled",
                      glow=TUNING["glow_teal"], bind="loaded", codex=True),
    # Codex's Fang Cairn (Cairn-QC fang2.py): diffuse colours, violet eye slots and the dark eye recess.
    "Cairn": dict(base=os.path.join(CAIRN_QC, "Fang.blend"), colors="diffuse", glow=TUNING["glow_cairn"],
                  material_index={1: TUNING["glow_cairn"], 2: TUNING["recess"]}, bind="loaded", codex=True,
                  antlers=True),
    # Look B (the Claude-made art). "actions" = the base clips, in entry order; cinematic clips come by 'append'.
    "Cairn_B": dict(base=os.path.join(CREATURES, "cairn_jaw", "cairn_refined_jaw_v1.blend"), colors="principled",
                    glow=TUNING["glow_cairn"], bind="rest", codex=False, antlers=True,
                    actions=("cairn_lunge", "cairn_run_loop", "Idle", "LungeBite", "LungeBite_Jaw")),
    "Aerie_B": dict(base=aerie_b_base(), colors="principled", glow=TUNING["glow_teal"],
                    glow_objects=("Ring_L", "Ring_R"), bind="rest", codex=False,
                    actions=("aerie_flight_loop", "aerie_glide_loop", "idle", "screech")),
    # The two wolves (new_wolves/<art id>: Cairn bones minus Jaw, five clips at 30 fps). Colours come from the
    # albedo texture. "decimate" = collapse ratio applied in memory (a Decimate modifier on the opened blend,
    # never saved): Frostfang 9.2k -> ~6k triangles, Anubis 5.6k -> ~4.8k, so both fit TUNING["max_vertices"] and the
    # generated modules stay under the 400 KB check; the source blends are untouched.
    "Frostfang": dict(base=os.path.join(CREATURES, "new_wolves", "blue_wolf", "blue_wolf.blend"), colors="principled",
                      glow=TUNING["glow_teal"], bind="rest", codex=False, decimate=0.65,
                      actions=("Idle", "Run", "Bite", "Howl", "Ability")),
    "Anubis": dict(base=os.path.join(CREATURES, "new_wolves", "tech_wolf", "tech_wolf.blend"), colors="principled",
                   glow=TUNING["glow_teal"], bind="rest", codex=False, decimate=0.85,
                   actions=("Idle", "Run", "Bite", "Howl", "Ability")),
}
AXES = Matrix(((-1, 0, 0, 0), (0, 0, 1, 0), (0, 1, 0, 0), (0, 0, 0, 1)))
I16 = 32767

# --------------------------------------------------------------------------------------------- module files


def read_module(kind):
    """Returns (order, {name: value}) from a generated Luau module."""
    text = open(MODULES[kind], encoding="utf-8").read()
    order, values = [], {}
    for m in re.finditer(r'^(?:\["([^"]+)"\]|([A-Za-z_][A-Za-z0-9_]*))="([^"]*)",?\s*$', text, re.M):
        name = m.group(1) or m.group(2)
        order.append(name)
        values[name] = m.group(3)
    if not order:
        raise SystemExit(f"no entries found in {MODULES[kind]}")
    return order, values


def write_module(kind, order, values):
    lines = [HEADERS[kind] + "return {"]
    for name in order:
        key = name if re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) else f'["{name}"]'
        lines.append(f'{key}="{values[name]}",')
    lines.append("}\n")
    text = "\n".join(lines)
    tmp = MODULES[kind] + ".tmp"
    # CRLF like the rest of this Windows working copy (core.autocrlf), so git shows only the changed entries.
    with open(tmp, "w", encoding="utf-8", newline="\r\n") as f:
        f.write(text)
    os.replace(tmp, MODULES[kind])
    return len(text)


def units_key(values, name):
    """Key of the translation-unit sidecar of an entry (follows aliases like CompanionRig does)."""
    seen = set()
    while values.get(name, "").startswith("@") and name not in seen:
        seen.add(name)
        name = values[name][1:]
    return f"{name}#units"


def read_units(values, name):
    text = values.get(units_key(values, name), "")
    out = {}
    for item in filter(None, text.split(";")):
        clip, _, unit = item.partition("=")
        out[clip] = int(unit)
    return out


def put_units(order, values, name, units):
    """Writes "<entry>#units" = "Clip=2500;..." for clips whose unit is not the default (or removes it)."""
    key = f"{name}#units"
    units = {k: v for k, v in units.items() if v != TUNING["translation_scale"]}
    if units:
        if key not in values:
            order.append(key)
        values[key] = ";".join(f"{k}={v}" for k, v in units.items())
    elif key in values:
        order.remove(key)
        del values[key]


def decode_value(values, name):
    seen = set()
    while values[name].startswith("@"):
        if name in seen:
            raise SystemExit(f"alias loop at {name}")
        seen.add(name)
        name = values[name][1:]
    raw = base64.b64decode(values[name])
    return zstandard.ZstdDecompressor().decompressobj().decompress(raw)


def encode_value(data):
    frame = zstandard.ZstdCompressor(level=19, write_content_size=True).compress(bytes(data))
    assert zstandard.ZstdDecompressor().decompressobj().decompress(frame) == bytes(data)
    return base64.b64encode(frame).decode("ascii")


# --------------------------------------------------------------------------------------------- binary layout


def parse_rig(data, vertex_count=None):
    """Decodes a CompanionClips entry exactly like CompanionRig.bind. Returns a dict."""
    count = data[0]
    off = 1
    vertices = 0
    if vertex_count is None:
        raise ValueError("vertex count needed")
    for _ in range(vertex_count):
        n = data[off]
        off += 1 + 2 * n
        vertices += 1
    weights_end = off
    clips = []
    while off < len(data):
        end = data.index(0, off)
        name = data[off:end].decode()
        frames, ms = struct.unpack_from("<BH", data, end + 1)
        start = end + 4
        size = (frames + 1) * count * 14
        clips.append(dict(name=name, frames=frames, ms=ms, header=off, offset=start, size=size))
        off = start + size
    if off != len(data):
        raise ValueError(f"clip layout overruns the entry ({off} != {len(data)})")
    return dict(count=count, weights_end=weights_end, clips=clips)


def clip_values(data, clip, count):
    n = (clip["frames"] + 1) * count * 7
    return struct.unpack_from(f"<{n}h", data, clip["offset"])


def compare_rig(old, new, vertex_count, allow_extra=False):
    """Byte-exact, else every decoded bone transform within one quantization step.
    allow_extra: the old entry may carry more clips after the ones the base gives (clips added by 'append')."""
    result = dict(byte_exact=old == new, old_bytes=len(old), new_bytes=len(new), appended=[])
    if old == new:
        result.update(ok=True, max_translation_step=0, max_quaternion_step=0)
        return result
    a, b = parse_rig(old, vertex_count), parse_rig(new, vertex_count)
    problems = []
    if a["count"] != b["count"]:
        problems.append(f"bone count {a['count']} != {b['count']}")
    if old[: a["weights_end"]] != new[: b["weights_end"]]:
        problems.append("vertex weights differ")
    names_a = [c["name"] for c in a["clips"]]
    names_b = [c["name"] for c in b["clips"]]
    if allow_extra and names_a[: len(names_b)] == names_b:
        result["appended"] = names_a[len(names_b):]
        result["byte_exact"] = old[: len(new)] == new
    elif names_a != names_b:
        problems.append(f"clip list {names_a} != {names_b}")
    max_t = max_q = 0
    for ca in a["clips"]:
        cb = next((c for c in b["clips"] if c["name"] == ca["name"]), None)
        if not cb:
            continue
        if (ca["frames"], ca["ms"]) != (cb["frames"], cb["ms"]):
            problems.append(f"{ca['name']}: frames/ms {ca['frames']}/{ca['ms']} != {cb['frames']}/{cb['ms']}")
            continue
        va, vb = clip_values(old, ca, a["count"]), clip_values(new, cb, b["count"])
        for i in range(0, len(va), 7):
            max_t = max(max_t, *(abs(va[i + k] - vb[i + k]) for k in range(3)))
            same = max(abs(va[i + k] - vb[i + k]) for k in range(3, 7))
            flipped = max(abs(va[i + k] + vb[i + k]) for k in range(3, 7))
            max_q = max(max_q, min(same, flipped))
    if max_t > 1 or max_q > 1:
        problems.append(f"bone transforms differ by more than one step (translation {max_t}, quaternion {max_q})")
    result.update(ok=not problems, problems=problems, max_translation_step=max_t, max_quaternion_step=max_q)
    return result


def compare_mesh(old, new):
    result = dict(byte_exact=old == new, old_bytes=len(old), new_bytes=len(new))
    if old == new:
        result["ok"] = True
        return result
    problems = []
    na, nb = struct.unpack_from("<H", old)[0], struct.unpack_from("<H", new)[0]
    if na != nb or len(old) != len(new):
        problems.append(f"vertex count / size {na}/{len(old)} != {nb}/{len(new)}")
    else:
        va = struct.unpack_from(f"<{3 * na}h", old, 2)
        vb = struct.unpack_from(f"<{3 * nb}h", new, 2)
        dv = max(abs(x - y) for x, y in zip(va, vb))
        tail_a, tail_b = old[2 + 6 * na:], new[2 + 6 * nb:]
        dc = 0
        for p in range(0, len(tail_a), 9):
            if tail_a[p:p + 6] != tail_b[p:p + 6]:
                problems.append("triangle indices differ")
                break
            dc = max(dc, *(abs(tail_a[p + k] - tail_b[p + k]) for k in range(6, 9)))
        result.update(max_vertex_step=dv, max_color_step=dc)
        if dv > 1 or dc > 1:
            problems.append(f"vertices differ by {dv} steps, colours by {dc}")
    result.update(ok=not problems, problems=problems)
    return result


# --------------------------------------------------------------------------------------------- Blender helpers


def armature(sc):
    arms = [o for o in sc.objects if o.type == "ARMATURE"]
    if len(arms) != 1:
        raise SystemExit(f"expected one armature, found {[o.name for o in arms]}")
    return arms[0]


def open_blend(path):
    if not os.path.isfile(path):
        raise SystemExit(f"missing blend: {path}")
    bpy.ops.wm.open_mainfile(filepath=path, load_ui=False)
    return bpy.context.scene


def fcurves(action):
    """Every F-curve of an action (Blender 4.4+ layered actions, with the legacy list as a fallback)."""
    curves = []
    for layer in getattr(action, "layers", []):
        for strip in layer.strips:
            for bag in getattr(strip, "channelbags", []):
                curves.extend(bag.fcurves)
    if not curves and hasattr(action, "fcurves"):
        curves = list(action.fcurves)
    return curves


def animated_channels(action):
    """{bone: set of channel names} from the action's data paths."""
    out = {}
    for fc in fcurves(action):
        m = re.match(r'pose\.bones\["(.+?)"\]\.(\w+)', fc.data_path)
        if m:
            out.setdefault(m.group(1), set()).add(m.group(2))
    return out


def reset_pose(arm):
    for pb in arm.pose.bones:
        pb.location = (0, 0, 0)
        pb.rotation_quaternion = (1, 0, 0, 0)
        pb.rotation_euler = (0, 0, 0)
        pb.rotation_axis_angle = (0, 0, 1, 0)
        pb.scale = (1, 1, 1)


def to_rest(arm):
    ad = arm.animation_data
    if ad:
        ad.action = None
        ad.use_nla = False
    reset_pose(arm)
    bpy.context.view_layer.update()


def encode_color(x):
    return round(255 * max(0, min(1, x)) ** (1 / 2.2))


def collect(sc, arm, recipe, skip=("Perch",)):
    """Mesh bytes, float vertices and vertex weights, in Codex's order (mesh.py + rig.py)."""
    import numpy as np

    ratio = recipe.get("decimate")
    if ratio:
        # In memory only (the blend is never saved): collapse after the armature, which sits at rest here.
        for ob in sc.objects:
            if ob.type == "MESH" and ob.name not in skip and not any(md.type == "DECIMATE" for md in ob.modifiers):
                md = ob.modifiers.new("BakeDecimate", "DECIMATE")
                md.decimate_type = "COLLAPSE"
                md.ratio = ratio
        bpy.context.view_layer.update()
    bones = list(arm.pose.bones)
    names = [bone.name for bone in bones]
    dg = bpy.context.evaluated_depsgraph_get()
    verts, faces, floats, weights = [], [], [], bytearray()
    dominant, owner = [], []
    overrides = recipe.get("material_index", {})
    scale = TUNING["vertex_scale"]
    for ob in sc.objects:
        if ob.type != "MESH" or ob.name in skip:
            continue
        o = ob.evaluated_get(dg)
        m = o.data
        start = len(verts)
        for v in m.vertices:
            x, y, z = o.matrix_world @ v.co
            verts.append(struct.pack("<hhh", round(-x * scale), round(z * scale), round(y * scale)))
            floats.append(Vector((-x, z, y)))
            w = sorted(
                [(g.weight, names.index(ob.vertex_groups[g.group].name)) for g in v.groups
                 if g.weight > TUNING["weight_floor"] and ob.vertex_groups[g.group].name in names],
                reverse=True,
            )[: TUNING["max_influences"]] or [(1, 0)]
            weights.append(len(w))
            dominant.append(w[0][1])
            owner.append(ob.name)
            for weight, index in w:
                weights.extend([index, max(1, round(weight * 255))])
        mat = m.materials[0] if len(m.materials) else None
        tree = mat.node_tree if mat else None
        image = next((n.image for n in tree.nodes if n.type == "TEX_IMAGE"), None) if tree else None
        if image:
            w, h = image.size
            pixels = np.empty(w * h * 4, dtype=np.float32)
            image.pixels.foreach_get(pixels)
            assert w > 0
        principled = tree.nodes.get("Principled BSDF") if tree else None
        for tri in m.loop_triangles:
            if recipe["colors"] == "diffuse" or not principled:
                color = mat.diffuse_color[:3] if mat else (0.8, 0.8, 0.8)
            else:
                color = principled.inputs["Base Color"].default_value[:3]
            if image:
                uv = sum((m.uv_layers.active.data[i].uv for i in tri.loops), Vector((0, 0))) / 3
                index = ((int(uv.y * h) % h) * w + int(uv.x * w) % w) * 4
                color = pixels[index:index + 3]
            elif ob.name == "Glow" or ob.name in recipe.get("glow_objects", ()):
                color = recipe["glow"]
            for slot, value in overrides.items():
                if tri.material_index == slot:
                    color = value
            faces.append(struct.pack("<HHHBBB", *[v + start for v in tri.vertices], *map(encode_color, color)))
    if len(verts) > 65535:
        raise SystemExit("too many vertices for the u16 format")
    mesh = struct.pack("<H", len(verts)) + b"".join(verts + faces)
    return dict(mesh=mesh, floats=floats, weights=weights, bones=bones, names=names,
                vertices=len(verts), triangles=len(faces), dominant=dominant, owner=owner)


def socket_points(col, antlers=False):
    """Attach points in centred mesh space (the same centre StoreArt uses: the box of the quantized vertices).
    Each is bound to the joint whose delta moves it. Heuristics from the bind-pose geometry and the weights."""
    mesh, names = col["mesh"], col["names"]
    idx = {n: i for i, n in enumerate(names)}
    n = vertex_count(mesh)
    pts = [Vector(struct.unpack_from("<hhh", mesh, 2 + 6 * i)) / TUNING["vertex_scale"] for i in range(n)]
    lo = Vector([min(p[j] for p in pts) for j in range(3)])
    hi = Vector([max(p[j] for p in pts) for j in range(3)])
    centre = (lo + hi) / 2
    pts = [p - centre for p in pts]
    dom, owner = col["dominant"], col["owner"]
    out = {}

    def of(*bones):
        ids = {idx[b] for b in bones if b in idx}
        return [i for i in range(n) if dom[i] in ids]

    def mean(ids):
        return sum((pts[i] for i in ids), Vector()) / len(ids)

    def put(name, bone, p):
        if bone in idx:
            out[name] = (idx[bone] + 1, p)

    def first(*bones):
        return next((b for b in bones if b in idx), names[0])

    def front(ids):
        """Frontmost point (front is -Z) near the middle of the set, so a claw or fang off to the side loses."""
        lo_x, hi_x = min(pts[i].x for i in ids), max(pts[i].x for i in ids)
        mid, half = (lo_x + hi_x) / 2, (hi_x - lo_x) / 2
        band = [i for i in ids if abs(pts[i].x - mid) <= 0.25 * half] or ids
        return pts[min(band, key=lambda i: pts[i].z)]

    put("Center", first("Hips", "Body"), Vector())
    head = of("Head")
    if head:
        put("Head", "Head", mean(head))
    jaw = of("Jaw")
    if jaw:  # the chin tip, which closes on the target
        put("Mouth", "Jaw", front(jaw))
    elif head:  # the snout or beak tip
        put("Mouth", "Head", front(head))
    bird = "Wing1.L" in idx
    if head and antlers and not bird:  # antlers: the highest head point on each side (creature's left is -X)
        hx = mean(head).x
        for side, keep in (("L", lambda i: pts[i].x < hx), ("R", lambda i: pts[i].x >= hx)):
            ids = [i for i in head if keep(i) and owner[i] == "Body"] or [i for i in head if keep(i)]
            if ids:
                put("AntlerTip" + side, "Head", pts[max(ids, key=lambda i: pts[i].y)])
    spine = first("Chest", "Hips", "Body")
    back = of(spine)
    if back:
        top = max(pts[i].y for i in back)
        ids = [i for i in back if pts[i].y >= top - 0.15]
        c = mean(ids)
        put("Back", spine, Vector((c.x, top, c.z)))
    for side in ("L", "R"):
        bones = [b for b in (f"Toes.{side}", f"Leg.{side}") if b in idx]
        legs = of(*bones)
        if bird and legs:
            low = min(legs, key=lambda i: pts[i].y)
            put("Talons" + side, names[dom[low]], pts[low])
        rings = [i for i in range(n) if (owner[i].startswith("Ring") or (bird and owner[i] == "Glow"))
                 and names[dom[i]] in (f"Ring.{side}", f"Leg.{side}")]
        if rings:
            put("Ring" + side, names[dom[rings[0]]], mean(rings))
    return out


def socket_string(points):
    return ";".join(f"{k}={j}:{p.x:.3f},{p.y:.3f},{p.z:.3f}" for k, (j, p) in sorted(points.items()))


def bind(sc, arm, col):
    floats = col["floats"]
    center = Vector([(min(v[j] for v in floats) + max(v[j] for v in floats)) / 2 for j in range(3)])
    conv = Matrix.Translation(-center) @ AXES @ arm.matrix_world
    inv = [(conv @ bone.matrix).inverted() for bone in col["bones"]]
    return dict(center=center, conv=conv, inv=inv)


def delta_rotation(m):
    """Rotation of a mesh-space delta as a quaternion, and how far its scale is from 1. Roblox bones cannot scale,
    so scale is dropped; a delta without scale goes through Codex's exact path (re-bakes stay byte-exact)."""
    _, rot, scale = m.decompose()
    dev = max(abs(s - 1) for s in scale)
    return (m.to_quaternion() if dev < 1e-4 else rot), dev


def check_pose(arm, names):
    """After channels were edited by hand, the evaluated pose must follow them (Blender must not have re-applied
    the action on top). Checks Blender's pose matrix against parent pose @ rest offset @ basis."""
    for name in names:
        pb = arm.pose.bones[name]
        bone = pb.bone
        local = bone.matrix_local @ pb.matrix_basis
        if bone.parent:
            local = pb.parent.matrix @ bone.parent.matrix_local.inverted() @ local
        err = max(abs(a - b) for ra, rb in zip(local, pb.matrix) for a, b in zip(ra, rb))
        if err > 1e-4:
            raise SystemExit(f"retarget: the pose of {name} does not follow its edited channels ({err:.5f}); "
                             "rerun with --retarget local")


def playback_error(samples, full, points, frames, span):
    """Largest distance (studs, scale 1) between the source pose at every source frame and what Rig.pose shows
    there by lerping the samples (CFrame:Lerp = linear position, slerp rotation). points = per bone (head, tail)."""
    worst = 0.0
    for i, truth in enumerate(full):
        f = i * frames / span
        index = min(int(math.floor(f)), frames - 1)
        a = f - index
        for b, (m0, m1, mt) in enumerate(zip(samples[index], samples[index + 1], truth)):
            q = delta_rotation(m0)[0].slerp(delta_rotation(m1)[0], a)
            t = m0.translation.lerp(m1.translation, a)
            qt, tt = delta_rotation(mt)[0], mt.translation
            for p in points[b]:
                worst = max(worst, ((q @ p + t) - (qt @ p + tt)).length)
    return worst


def sample_clip(sc, arm, action, binding, col, rate, root_motion, reset, adapt_modes=None, retarget=None):
    """One clip block. Returns (bytes, info).
    rate: samples per second, or "auto" (the lowest of TUNING["rates"] that plays back within max_lerp_error).
    retarget: {bone: Quaternion K} turns the action's local channels into the target bone's frame
    (basis' = T(K loc) * (K rot K^-1) * S) so the armature-space motion matches the source rig."""
    ad = arm.animation_data
    if reset:
        reset_pose(arm)
    restore = {}
    for bone_name, mode in (adapt_modes or {}).items():
        pb = arm.pose.bones.get(bone_name)
        if pb and pb.rotation_mode != mode:
            restore[bone_name] = pb.rotation_mode
            pb.rotation_mode = mode
    ad.action = action
    ad.action_slot = action.slots[0]
    start, end = action.frame_range
    seconds = (end - start) / sc.render.fps
    if round(seconds * 1000) > 65535:
        raise SystemExit(f"{action.name}: longer than the u16 millisecond limit")
    bones, conv, inv = col["bones"], binding["conv"], binding["inv"]
    turn = {name: k for name, k in (retarget or {}).items() if name in arm.pose.bones}

    def run(frames):
        # travel = where the root bone's head is, in centred mesh space, at every sample.
        samples, travel = [], []
        for frame in range(frames + 1):
            f = start + frame * (end - start) / frames
            sc.frame_set(int(f), subframe=f - int(f))
            if turn:
                for name, k in turn.items():
                    pb = arm.pose.bones[name]
                    loc, rot, size = pb.matrix_basis.decompose()
                    pb.matrix_basis = Matrix.LocRotScale(k @ loc, k @ rot @ k.conjugated(), size)
                bpy.context.view_layer.update()
                check_pose(arm, turn)
            samples.append([conv @ bone.matrix @ inv[i] for i, bone in enumerate(bones)])
            travel.append((conv @ bones[0].matrix).translation.copy())
        return samples, travel

    errors = {}
    if rate == "auto":
        span = max(2, int(round((end - start))))
        full, full_travel = run(span)
        points = []
        for i, bone in enumerate(bones):
            rest = inv[i].inverted()
            points.append((rest.translation.copy(), rest @ Vector((0, bone.length, 0))))
        chosen = None
        for r in TUNING["rates"]:
            frames = max(2, round(seconds * r))
            if frames >= span:
                frames, samples, travel = span, full, full_travel
            else:
                samples, travel = run(frames)
            errors[r] = round(playback_error(samples, full, points, frames, span), 4)
            if errors[r] <= TUNING["max_lerp_error"] or frames == span:
                chosen = r
                break
        if chosen is None:
            frames, samples, travel = span, full, full_travel
        rate_used = chosen or round(span / seconds)
    else:
        frames = max(2, round(seconds * rate))
        samples, travel = run(frames)
        rate_used = rate
    if frames > 255:
        raise SystemExit(f"{action.name}: {frames} samples is over the u8 limit; lower --rate")
    # Translation unit: 3000 per stud (+-10.9 studs). A clip whose bones travel further (root motion) keeps its
    # motion with a coarser unit, listed in "<entry>#units"; below min_translation_unit "auto" strips root motion.
    peak_studs = max(abs(x) for poses in samples for p in poses for x in p.translation)
    unit = TUNING["translation_scale"]
    strip = root_motion == "strip"
    if not strip and peak_studs * unit > I16:
        fit = int(I16 / (peak_studs * 1.001) // 100 * 100)
        if fit >= TUNING["min_translation_unit"]:
            unit = fit
        elif root_motion == "auto":
            strip = True
        else:
            raise SystemExit(f"{action.name}: bones travel {peak_studs:.2f} studs, too far for --root-motion keep")
    scale = unit
    peak = peak_studs * TUNING["translation_scale"]
    out = bytearray(action.name.encode() + b"\0" + struct.pack("<BH", frames, round(seconds * 1000)))
    first_head = travel[0]
    scaled = {}
    pivots = {}

    def pivot(b):
        """Centroid of the vertices bone b mostly drives (centred mesh space), else its rest head."""
        if b not in pivots:
            ids = [i for i, d in enumerate(col["dominant"]) if d == b]
            pivots[b] = (sum((col["floats"][i] for i in ids), Vector()) / len(ids) - binding["center"]
                         if ids else inv[b].inverted().translation.copy())
        return pivots[b]

    for poses, head in zip(samples, travel):
        shift = Matrix.Translation(-(head - first_head)) if strip else Matrix.Identity(4)
        for b, pose in enumerate(poses):
            pose = shift @ pose
            q, dev = delta_rotation(pose)
            move = pose.translation
            if dev > TUNING["scale_warning"]:
                scaled[col["names"][b]] = max(scaled.get(col["names"][b], 0), round(dev, 3))
            if dev >= 1e-4:
                # Scale is dropped: keep the bone's own part where the scaled pose puts it (pivot fixed), instead
                # of letting it slide by (scale - 1) x its distance from the mesh centre.
                c = pivot(b)
                move = pose @ c - q @ c
            values = [round(x * scale) for x in move] + [round(x * TUNING["quaternion_scale"]) for x in (q.x, q.y, q.z, q.w)]
            if max(abs(v) for v in values) > I16:
                raise SystemExit(f"{action.name}: a bone moves {max(abs(v) for v in values[:3]) / scale:.2f} studs from its bind position, "
                                 "over the int16 range even after stripping root motion")
            out.extend(struct.pack("<7h", *values))
    for bone_name, mode in restore.items():
        arm.pose.bones[bone_name].rotation_mode = mode
    path = [h - first_head for h in travel]
    info = dict(
        name=action.name, frame_range=[start, end], frames_source=int(round(end - start)) + 1,
        seconds=round(seconds, 4), samples=frames, rate=rate_used, playback_error_studs=errors,
        bytes=len(out), root_travel_end=[round(c, 3) for c in path[-1]],
        root_travel_max=round(max(p.length for p in path), 3), root_motion_stripped=strip,
        peak_translation_studs=round(peak_studs, 3), unit=unit,
        markers={m.name: m.frame for m in action.pose_markers} if hasattr(action, "pose_markers") else {},
        retargeted_bones=sorted(turn),
    )
    if scaled:
        info["scale_dropped"] = scaled
    if strip:
        info["root_path"] = [[round(c, 3) for c in p] for p in path[:: max(1, len(path) // 8)]] + [[round(c, 3) for c in path[-1]]]
    return out, info


def retarget_turns(arm, src_info, mode):
    """{bone: K} for bones whose rest rotation differs from the source rig's (armature space), K = Rt^-1 Rs."""
    turns = {}
    if mode != "armature":
        return turns
    for b in arm.data.bones:
        src = src_info["rest_local"].get(b.name)
        if src is None:
            continue
        rs = Matrix(src).to_3x3().normalized()
        rt = b.matrix_local.to_3x3().normalized()
        k = (rt.inverted() @ rs).to_quaternion()
        angle = min(k.angle, 2 * math.pi - k.angle)
        if math.degrees(angle) > TUNING["retarget_angle_deg"]:
            turns[b.name] = k
    return turns


def bake_entry(name, recipe, base=None, rate=None, actions=None, extra=None, root_motion="auto", retarget="armature"):
    """Opens the base blend and bakes the mesh, the weights and the clips. extra = (src_path, [names], info).
    The base clips (recipe["actions"], or every action of the base) use the fixed rate; appended clips use rate
    (default "auto")."""
    base = base or recipe["base"]
    sc = open_blend(base)
    arm = armature(sc)
    if recipe["bind"] == "rest":
        to_rest(arm)
    col = collect(sc, arm, recipe)
    binding = bind(sc, arm, col)
    arm.animation_data_create()
    arm.animation_data.use_nla = False
    rig = bytearray([len(col["bones"])]) + col["weights"]
    clips = []
    codex = recipe["bind"] == "loaded"
    actions = actions if actions is not None else recipe.get("actions")
    if actions is not None:
        missing = [a for a in actions if a not in bpy.data.actions]
        if missing:
            raise SystemExit(f"{name}: actions not in {base}: {missing}")
    own = [a for a in bpy.data.actions] if actions is None else [bpy.data.actions[a] for a in actions]
    if extra is None:
        for action in own:
            block, info = sample_clip(sc, arm, action, binding, col, rate or TUNING["rate"],
                                      "keep" if codex else root_motion, reset=not codex)
            rig.extend(block)
            clips.append(info)
        return dict(sc=sc, arm=arm, col=col, binding=binding, rig=bytes(rig), clips=clips, base=base)
    # Append mode: bake the base clips exactly (for the check), then the imported actions with a reset pose.
    for action in own:
        block, info = sample_clip(sc, arm, action, binding, col, TUNING["rate"], "keep" if codex else "auto",
                                  reset=not codex)
        rig.extend(block)
        clips.append(info)
    src, wanted, src_info = extra
    turns = retarget_turns(arm, src_info, retarget)
    imported = {}
    if os.path.normcase(os.path.abspath(src)) == os.path.normcase(os.path.abspath(base)):
        # The entry's own base already holds the actions (Aerie_B is built from the cinematic blend).
        missing = [a for a in wanted if a not in bpy.data.actions]
        if missing:
            raise SystemExit(f"actions not in {src}: {missing}")
        imported = {w: bpy.data.actions[w] for w in wanted}
    else:
        with bpy.data.libraries.load(src, link=False) as (data_from, data_to):
            missing = [a for a in wanted if a not in data_from.actions]
            if missing:
                raise SystemExit(f"actions not in {src}: {missing}")
            data_to.actions = list(wanted)
        for action in data_to.actions:
            new_name = action.name
            imported[[w for w in wanted if new_name == w or new_name.startswith(w + ".")][0]] = action
    target_bones = set(col["names"])
    new_blocks, new_infos, mapping = [], [], {}
    for wanted_name in wanted:
        action = imported[wanted_name]
        channels = animated_channels(action)
        animated = set(channels)
        modes = {}
        notes = []
        for bone_name, chans in channels.items():
            pb = arm.pose.bones.get(bone_name)
            if not pb:
                continue
            src_mode = src_info["rotation_modes"].get(bone_name)
            uses_q = "rotation_quaternion" in chans
            uses_e = "rotation_euler" in chans
            if uses_e and pb.rotation_mode in ("QUATERNION", "AXIS_ANGLE"):
                modes[bone_name] = src_mode if src_mode and src_mode not in ("QUATERNION", "AXIS_ANGLE") else "XYZ"
                notes.append(f"{bone_name}: euler curves on a {pb.rotation_mode} bone, rotation mode switched to {modes[bone_name]} for this clip")
            elif uses_q and pb.rotation_mode != "QUATERNION":
                modes[bone_name] = "QUATERNION"
                notes.append(f"{bone_name}: quaternion curves on a {pb.rotation_mode} bone, switched to QUATERNION for this clip")
        block, info = sample_clip(sc, arm, action, binding, col, rate or "auto", root_motion, reset=True,
                                  adapt_modes=modes, retarget=turns)
        block = bytearray(wanted_name.encode()) + block[len(action.name.encode()):]
        info["name"] = wanted_name
        info["dropped_bones"] = sorted(animated - target_bones)
        info["unanimated_bones"] = sorted(target_bones - animated)
        info["rotation_mode_notes"] = notes
        new_blocks.append(bytes(block))
        new_infos.append(info)
    return dict(sc=sc, arm=arm, col=col, binding=binding, rig=bytes(rig), clips=clips, base=base,
                new_blocks=new_blocks, new_infos=new_infos,
                turns={b: round(math.degrees(min(k.angle, 2 * math.pi - k.angle)), 2) for b, k in turns.items()})


def source_info(src):
    """Bones, rest matrices, rotation modes, actions and markers of a source blend."""
    sc = open_blend(src)
    arm = armature(sc)
    info = dict(path=src, fps=sc.render.fps, bones=[b.name for b in arm.data.bones],
                rest={b.name: [list(r) for r in (arm.matrix_world @ b.matrix_local)] for b in arm.data.bones},
                rest_local={b.name: [list(r) for r in b.matrix_local] for b in arm.data.bones},
                rotation_modes={pb.name: pb.rotation_mode for pb in arm.pose.bones}, actions={})
    for action in bpy.data.actions:
        info["actions"][action.name] = dict(frame_range=list(action.frame_range),
                                            markers={m.name: m.frame for m in action.pose_markers},
                                            bones=sorted(animated_channels(action)))
    return info


def rest_report(src_info, arm):
    out = {}
    for b in arm.data.bones:
        if b.name not in src_info["rest"]:
            continue
        a = Matrix(src_info["rest"][b.name])
        m = arm.matrix_world @ b.matrix_local
        d = (a.translation - m.translation).length
        ang = a.to_quaternion().rotation_difference(m.to_quaternion()).angle
        if d > 1e-4 or ang > 1e-3:
            out[b.name] = dict(head_offset=round(d, 4), angle_deg=round(math.degrees(ang), 2))
    return out


def read_clip_list(path):
    """Both clip-list schemas: Cairn's {"clips": [{name, status, frame_start, frame_end, frame_count, markers}]}
    and Aerie's {"actions": [{name, kind, frame_range, marked_frames, note}]}. Returns (raw, normalized rows)."""
    data = json.load(open(path, encoding="utf-8"))
    rows = data if isinstance(data, list) else (data.get("clips") or data.get("actions") or [])
    out = []
    for c in rows:
        if isinstance(c, str):
            out.append(dict(name=c))
            continue
        if not (isinstance(c, dict) and c.get("name")):
            continue
        c = dict(c)
        c.setdefault("status", c.get("kind", "new"))
        if "markers" not in c and isinstance(c.get("marked_frames"), dict):
            c["markers"] = c["marked_frames"]
        span = c.get("frame_range")
        if "frame_count" not in c and isinstance(span, list) and len(span) == 2:
            c["frame_count"] = int(round(span[1] - span[0])) + 1
        if "description" not in c and c.get("note"):
            c["description"] = c["note"]
        out.append(c)
    return data, out


# --------------------------------------------------------------------------------------------- commands


def vertex_count(mesh):
    return struct.unpack_from("<H", mesh)[0]


def cmd_verify(args, report):
    """Re-bakes the mesh, the weights and the base clips of each entry and compares them with the shipped bytes.
    Clips added later by 'append' sit after the base clips; they are listed, not re-baked (re-run append with
    --replace to re-bake them)."""
    _, geo = read_module("geometry")
    _, clips = read_module("clips")
    names = args.entry or [n for n in ENTRIES if n in geo or n in clips]
    failed = False
    for name in names:
        recipe = ENTRIES[name]
        if name not in geo or name not in clips:
            report["verify"][name] = dict(ok=False, problems=["entry not in the modules"])
            failed = True
            continue
        old_mesh, old_rig = decode_value(geo, name), decode_value(clips, name)
        baked = bake_entry(name, recipe)
        mesh_cmp = compare_mesh(old_mesh, baked["col"]["mesh"])
        rig_cmp = compare_rig(old_rig, baked["rig"], vertex_count(old_mesh), allow_extra=True)
        shipped_units = read_units(clips, name)
        for c in baked["clips"]:
            if shipped_units.get(c["name"], TUNING["translation_scale"]) != c["unit"]:
                rig_cmp["ok"] = False
                rig_cmp.setdefault("problems", []).append(f"{c['name']}: unit {c['unit']} != shipped "
                                                          f"{shipped_units.get(c['name'], TUNING['translation_scale'])}")
        ok = mesh_cmp["ok"] and rig_cmp["ok"]
        failed = failed or not ok
        alias = clips[name][1:] if clips[name].startswith("@") else None
        report["verify"][name] = dict(ok=ok, base=baked["base"], alias_of=alias, mesh=mesh_cmp, rig=rig_cmp,
                                      bones=baked["col"]["names"], vertices=baked["col"]["vertices"],
                                      triangles=baked["col"]["triangles"],
                                      clips=[(c["name"], c["samples"], c["seconds"]) for c in baked["clips"]])
        extra = f" (+{len(rig_cmp['appended'])} appended clips: {', '.join(rig_cmp['appended'])})" if rig_cmp.get("appended") else ""
        print(f"[verify] {name}{' = @' + alias if alias else ''}: {'OK' if ok else 'MISMATCH'}"
              f" mesh {'byte-exact' if mesh_cmp['byte_exact'] else mesh_cmp}"
              f" rig {'byte-exact' if rig_cmp['byte_exact'] else rig_cmp}{extra}")
    return 1 if failed else 0


def listed_markers(info, listed, fps):
    """Markers of a new clip: the action's pose markers, overridden by the clip list (frame numbers, or
    {"frame": n} objects). Returns ({name: frames from the clip start}, {name: seconds from the clip start})."""
    start = info["frame_range"][0]
    marks = dict(info["markers"])
    for key, value in ((listed or {}).get("markers") or {}).items():
        if isinstance(value, dict) and isinstance(value.get("frame"), (int, float)):
            marks[key] = value["frame"]
        elif isinstance(value, (int, float)):
            marks[key] = value
    frames = {k: int(round(v - start)) for k, v in marks.items()}
    return frames, {k: round(v / fps, 4) for k, v in frames.items()}


def luau_snippet(name, infos):
    """CinematicConfig.Clips rows for the exported clips (frames = source frame count at 30 fps)."""
    rows = []
    for info in infos:
        loop = bool((info.get("clip_list") or {}).get("loop", False))
        marks = ", ".join(f"{k} = {v}" for k, v in sorted(info["marker_frames"].items(), key=lambda kv: kv[1]))
        rows.append(f"\t\t{info['name']} = {{ frames = {info['frames_source']}, loop = {str(loop).lower()}, "
                    f"markers = {{{' ' + marks + ' ' if marks else ''}}} }},")
    return f"\t{name.split('_')[0]} = {{\n" + "\n".join(rows) + "\n\t},"


def cmd_append(args, report):
    name = args.entry[0] if args.entry else None
    if not name or name not in ENTRIES:
        raise SystemExit(f"--entry must be one of {list(ENTRIES)}")
    if not args.source:
        raise SystemExit("--from SRC.blend is required")
    recipe = ENTRIES[name]
    order_g, geo = read_module("geometry")
    order_c, clips = read_module("clips")
    if name not in clips or clips[name].startswith("@"):
        raise SystemExit(f"{name} is not a baked entry (alias or missing); rebuild it with 'build' first")
    src_info = source_info(args.source)
    clip_list = None
    if args.actions:
        wanted = [a.strip() for a in args.actions.split(",") if a.strip()]
    elif args.clip_list:
        raw, clip_list = read_clip_list(args.clip_list)
        # By default only the clips the list marks as new; --include-existing takes every listed clip.
        wanted = [c["name"] for c in clip_list
                  if args.include_existing or str(c.get("status", "new")).lower().startswith("new")]
        report["append_skipped_not_new"] = [c["name"] for c in clip_list if c["name"] not in wanted]
    else:
        raise SystemExit("give --actions or --clip-list")
    old_mesh, old_rig = decode_value(geo, name), decode_value(clips, name)
    old_layout = parse_rig(old_rig, vertex_count(old_mesh))
    existing = {c["name"] for c in old_layout["clips"]}
    if args.clip_list and not args.actions:
        skipped = [w for w in wanted if w in existing and not args.replace]
        wanted = [w for w in wanted if w not in skipped]
        report["append_skipped_existing"] = skipped
    missing_actions = [w for w in wanted if w not in src_info["actions"]]
    if missing_actions:
        report["problems"].append(f"actions listed but not in the source blend: {missing_actions}")
        wanted = [w for w in wanted if w in src_info["actions"]]
    if not wanted:
        print("[append] nothing to add")
        return 0
    baked = bake_entry(name, recipe, extra=(args.source, wanted, src_info), rate=args.rate,
                       root_motion=args.root_motion, retarget=args.retarget)
    # The base must still reproduce the current entry, or the new clips would not fit its bind pose.
    base_rig = bytes(bytearray([len(baked["col"]["bones"])]) + baked["col"]["weights"])
    mesh_cmp = compare_mesh(old_mesh, baked["col"]["mesh"])
    rig_cmp = compare_rig(old_rig, baked["rig"], vertex_count(old_mesh), allow_extra=True)
    report["base_check"] = dict(mesh=mesh_cmp, rig=rig_cmp)
    if not (mesh_cmp["ok"] and rig_cmp["ok"]):
        report["problems"].append("the base blend no longer reproduces the current entry; nothing written")
        print("[append] base check FAILED", mesh_cmp, rig_cmp)
        return 1
    print(f"[append] base check OK for {name}: mesh {'byte-exact' if mesh_cmp['byte_exact'] else 'within one step'},"
          f" base clips {'byte-exact' if rig_cmp['byte_exact'] else 'within one step'}")
    assert old_rig[: old_layout["weights_end"]] == base_rig[: old_layout["weights_end"]] or rig_cmp["ok"]
    arm = baked["arm"]
    target = set(baked["col"]["names"])
    source = set(src_info["bones"])
    report["bones"] = dict(target=baked["col"]["names"], source=src_info["bones"],
                           missing_on_target=sorted(source - target), missing_on_source=sorted(target - source),
                           rest_differences=rest_report(src_info, arm), retarget=args.retarget,
                           retargeted_bones_deg=baked["turns"])
    for b in sorted(source - target):
        report["warnings"].append(f"{name}: bone {b} is not in this look; its channels are dropped")
    for b in sorted(target - source):
        report["warnings"].append(f"{name}: bone {b} is not in the source rig; it holds its rest pose in the new clips")
    # Keep every existing block verbatim, replace blocks with the same name, add the rest at the end.
    blocks = {c["name"]: old_rig[c["header"]: c["offset"] + c["size"]] for c in old_layout["clips"]}
    order = [c["name"] for c in old_layout["clips"]]
    for block, info in zip(baked["new_blocks"], baked["new_infos"]):
        if info["name"] in blocks:
            report["warnings"].append(f"{name}: clip {info['name']} replaced")
        else:
            order.append(info["name"])
        blocks[info["name"]] = block
        listed = next((c for c in (clip_list or []) if c.get("name") == info["name"]), None)
        if listed:
            info["clip_list"] = {k: v for k, v in listed.items() if k in ("loop", "root_motion", "status", "description",
                                                                         "ground_speed_studs_per_s", "start_pose", "end_pose")}
            if listed.get("frame_count") and listed["frame_count"] != info["frames_source"]:
                report["warnings"].append(f"{name}/{info['name']}: clip list says {listed['frame_count']} frames, "
                                          f"the action has {info['frames_source']}")
        info["marker_frames"], info["marker_seconds"] = listed_markers(info, listed, src_info["fps"])
        if info["dropped_bones"]:
            report["warnings"].append(f"{name}/{info['name']}: dropped channels of {info['dropped_bones']}")
        if info.get("scale_dropped"):
            report["warnings"].append(f"{name}/{info['name']}: bone scale is not in the format (Roblox bones do not "
                                      f"scale); dropped on {info['scale_dropped']}")
    new_rig = old_rig[: old_layout["weights_end"]] + b"".join(blocks[n] for n in order)
    parse_rig(new_rig, vertex_count(old_mesh))
    report["clips"] = baked["new_infos"]
    report["summary"] = [dict(clip=i["name"], frames=i["frames_source"], seconds=i["seconds"], samples=i["samples"],
                              rate=i["rate"], markers=i["marker_frames"], marker_seconds=i["marker_seconds"],
                              root_travel_max=i["root_travel_max"], root_motion_stripped=i["root_motion_stripped"],
                              bytes=i["bytes"]) for i in baked["new_infos"]]
    report["cinematic_config"] = luau_snippet(name, baked["new_infos"])
    for row in report["summary"]:
        print(f"[append] {name}/{row['clip']}: {row['frames']} frames, {row['seconds']} s, {row['samples']} samples "
              f"@{row['rate']}/s, markers {row['markers']}, root travel {row['root_travel_max']}")
    report["entry_bytes"] = dict(before=len(old_rig), after=len(new_rig))
    units = {k: v for k, v in read_units(clips, name).items() if k in order}
    for info in baked["new_infos"]:
        units[info["name"]] = info["unit"]
    report["units"] = {k: v for k, v in units.items() if v != TUNING["translation_scale"]}
    if args.write:
        clips[name] = encode_value(new_rig)
        put_units(order_c, clips, name, units)
        size = write_module("clips", order_c, clips)
        report["written"] = dict(module=MODULES["clips"], chars=size, entry_base64=len(clips[name]))
        print(f"[append] wrote {name}: {len(old_rig)} -> {len(new_rig)} bytes")
    else:
        print(f"[append] dry run {name}: {len(old_rig)} -> {len(new_rig)} bytes (use --write)")
    return 0


def cmd_build(args, report):
    name = args.entry[0] if args.entry else None
    if not name or name not in ENTRIES:
        raise SystemExit(f"--entry must be one of {list(ENTRIES)}")
    recipe = dict(ENTRIES[name])
    if args.base:
        recipe["base"] = args.base
    actions = [a.strip() for a in args.actions.split(",")] if args.actions else None
    baked = bake_entry(name, recipe, base=recipe["base"], rate=args.rate, actions=actions, root_motion=args.root_motion)
    mesh, rig = baked["col"]["mesh"], baked["rig"]
    parse_rig(rig, vertex_count(mesh))
    order_g, geo = read_module("geometry")
    order_c, clips = read_module("clips")
    alias = mesh_alias = None
    for other in order_g:
        if other == name or geo[other].startswith("@") or other not in clips or clips[other].startswith("@"):
            continue
        if decode_value(geo, other) == mesh:
            mesh_alias = mesh_alias or other
            if decode_value(clips, other) == rig:
                alias = other
    if baked["col"]["vertices"] > TUNING["max_vertices"]:
        report["warnings"].append(f"{name}: {baked['col']['vertices']} vertices is over the phone budget {TUNING['max_vertices']}")
    report["build"] = dict(entry=name, base=recipe["base"], bones=baked["col"]["names"],
                           vertices=baked["col"]["vertices"], triangles=baked["col"]["triangles"],
                           mesh_bytes=len(mesh), rig_bytes=len(rig), clips=baked["clips"], alias_of=alias,
                           geometry_alias_of=mesh_alias)
    if alias:
        report["warnings"].append(f"{name} is byte-identical to {alias}: written as the alias @{alias}")
        values_g, values_c = f"@{alias}", f"@{alias}"
    elif mesh_alias:
        # Same art, different rig (e.g. extra bones): share the geometry, keep the own clips. StoreArt builds a
        # separate template for such a look, because the template is bound to its rig.
        report["warnings"].append(f"{name} has the same mesh as {mesh_alias}: geometry written as @{mesh_alias}")
        values_g, values_c = f"@{mesh_alias}", encode_value(rig)
    else:
        values_g, values_c = encode_value(mesh), encode_value(rig)
    report["build"]["base64"] = dict(geometry=len(values_g), clips=len(values_c))
    points = None if alias else socket_string(socket_points(baked["col"], recipe.get("antlers", False)))
    report["build"]["sockets"] = points
    if args.write:
        for order, values, value in ((order_g, geo, values_g), (order_c, clips, values_c)):
            if name not in values:
                order.append(name)
            values[name] = value
        put_units(order_c, clips, name, {} if alias else {c["name"]: c["unit"] for c in baked["clips"]})
        key = f"{name}#sockets"
        if points:
            if key not in clips:
                order_c.append(key)
            clips[key] = points
        elif key in clips:
            order_c.remove(key)
            del clips[key]
        report["written"] = dict(geometry=write_module("geometry", order_g, geo), clips=write_module("clips", order_c, clips))
        print(f"[build] wrote {name}" + (f" as alias of {alias}" if alias else f": mesh {len(mesh)} B, rig {len(rig)} B"))
    else:
        print(f"[build] dry run {name}" + (f" (identical to {alias})" if alias else f": mesh {len(mesh)} B, rig {len(rig)} B"))
    return 0


def cmd_sockets(args, report):
    """Writes "<entry>#sockets" for baked entries, after checking that the base still gives the shipped mesh."""
    order_g, geo = read_module("geometry")
    order_c, clips = read_module("clips")
    # Every entry with its own clips (a geometry-only alias still has its own joints, so its own sockets).
    names = args.entry or [n for n in ENTRIES if n in clips and not clips[n].startswith("@")]
    failed = False
    report["sockets"] = {}
    for name in names:
        recipe = dict(ENTRIES[name])
        if args.base and len(names) == 1:
            recipe["base"] = args.base
        sc = open_blend(recipe["base"])
        arm = armature(sc)
        if recipe["bind"] == "rest":
            to_rest(arm)
        col = collect(sc, arm, recipe)
        if col["mesh"] != decode_value(geo, name):
            report["problems"].append(f"{name}: the base blend does not give the shipped mesh; sockets not written")
            failed = True
            continue
        text = socket_string(socket_points(col, recipe.get("antlers", False)))
        report["sockets"][name] = text
        print(f"[sockets] {name}: {text}")
        key = f"{name}#sockets"
        if key not in clips:
            order_c.append(key)
        clips[key] = text
    if args.write and not failed:
        report["written"] = write_module("clips", order_c, clips)
    return 1 if failed else 0


def cmd_sizes(args, report):
    order_g, geo = read_module("geometry")
    order_c, clips = read_module("clips")
    rows = {}
    for name in order_g:
        row = dict(geometry_base64=len(geo[name]), alias=geo[name][1:] if geo[name].startswith("@") else None)
        mesh = decode_value(geo, name)
        n = vertex_count(mesh)
        row.update(vertices=n, triangles=(len(mesh) - 2 - 6 * n) // 9, mesh_bytes=len(mesh))
        if name in clips:
            rig = decode_value(clips, name)
            layout = parse_rig(rig, n)
            row.update(clips_base64=len(clips[name]), rig_bytes=len(rig), bones=layout["count"],
                       clips=[(c["name"], c["frames"], c["ms"]) for c in layout["clips"]])
        rows[name] = row
        print(name, json.dumps(row))
    report["sizes"] = rows
    report["module_bytes"] = {k: os.path.getsize(v) for k, v in MODULES.items()}
    print("module bytes", report["module_bytes"])
    return 0


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(prog="companion_bake.py")
    parser.add_argument("command", choices=["verify", "append", "build", "sockets", "sizes"])
    parser.add_argument("--entry", action="append")
    parser.add_argument("--from", dest="source")
    parser.add_argument("--base")
    parser.add_argument("--actions")
    parser.add_argument("--clip-list")
    parser.add_argument("--replace", action="store_true", help="with --clip-list, also re-bake clips the entry has")
    parser.add_argument("--include-existing", action="store_true",
                        help="with --clip-list, also take clips whose status is not 'new'")
    parser.add_argument("--rate", type=int, default=None)
    parser.add_argument("--retarget", choices=["armature", "local"], default="armature")
    parser.add_argument("--root-motion", choices=["auto", "keep", "strip"], default="auto")
    parser.add_argument("--write", action="store_true")
    parser.add_argument("--report")
    args = parser.parse_args(argv)
    if zstandard is None:
        raise SystemExit("this Blender has no zstandard module")
    report = dict(command=args.command, verify={}, warnings=[], problems=[])
    commands = dict(verify=cmd_verify, append=cmd_append, build=cmd_build, sockets=cmd_sockets, sizes=cmd_sizes)
    code = commands[args.command](args, report)
    for w in report["warnings"]:
        print("WARNING", w)
    for p in report["problems"]:
        print("PROBLEM", p)
    text = json.dumps(report, indent=1, default=str)
    if args.report:
        with open(args.report, "w", encoding="utf-8") as f:
            f.write(text)
    print("REPORT", text if len(text) < 20000 else text[:20000] + " ...")
    sys.stdout.flush()
    if code:
        sys.exit(code)


if __name__ == "__main__":
    main()
