"""BLACKLINE weapon skin collections - colour maps, skin definitions and Cycles CPU QC renders (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/weapons/render_skins.py -- [--only ar47_vandal] [--draft]

A skin is cosmetic only: the same GLB, the same parts, the same silhouette. It swaps the colour map (the gun's 1024
atlas repainted with another palette, exactly as build_weapons paints the standard and rare skins) and the Glow
colour. Normal and ORM maps stay the gun's shared ones. How it works, per gun in COLLECTIONS:
  1. rebuild the gun's geometry and atlas from gun_<id>.py (the same deterministic pass as build_weapons)
  2. repaint the standard skin and compare it with the shipped skins/<id>_standard.png: the atlas must still match
     the GLB's UVs, otherwise the skins would be painted onto the wrong texels (the script stops)
  3. paint each collection's palette (plus its pattern) -> blackline/assets/weapons/<id>/skins/<id>_<skin>.png
  4. import the shipped GLB, swap the colour map and Glow colour, render a hero and a side view per skin
  5. write blackline/assets/weapons/skins/<id>_<skin>.json per skin and skins_index.json
Outputs that are not written: no GLB, rig.json or .blend is touched.
"""

import importlib
import json
import math
import sys
import time
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import wpn_lib as W  # noqa: E402
from gemkit import texgen as tg  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
DRAFT = "--draft" in ARGS
SKIN_DIR = W.ASSETS / "skins"

# Reference board palette (docs: "COLOR PALETTE" on the BLACKLINE visual reference board)
GRAPHITE, CHARCOAL, STEEL = (13, 15, 18), (27, 30, 35), (50, 55, 62)
OLIVE, DESERT_TAN, ORANGE, OFF_WHITE = (85, 97, 74), (194, 176, 138), (255, 122, 0), (230, 230, 230)

# The colour keys every gun spec paints with: frame (structure, grip, stock), panel (shells), the spec's
# PALETTE_SECONDARY (the accent cover), plate (marking plate), steel (barrel, bolt, trigger), dark (interiors).
# A collection palette names keys by role; "secondary" resolves to the spec's PALETTE_SECONDARY. Keys a gun does not
# have are ignored (the pistols have slide and accent, no plate).
COLLECTIONS = [
    dict(skin="obsidian", display="Obsidian", collection="Obsidian Protocol", rarity="Elite",
         palette=dict(frame=GRAPHITE, panel=CHARCOAL, secondary=(36, 38, 43), plate=STEEL, steel=(44, 46, 50),
                      slide=(36, 38, 43), accent=ORANGE),
         accent=ORANGE, glow=ORANGE, body_material="SmoothPlastic",
         pattern=None, look="near-black graphite and charcoal; orange only on the accent stripes and glow"),
    dict(skin="desert_line", display="Desert Line", collection="Desert Line", rarity="Tactical",
         palette=dict(frame=DESERT_TAN, panel=(170, 152, 116), secondary=OLIVE, plate=CHARCOAL, steel=STEEL,
                      slide=OLIVE, accent=CHARCOAL),
         accent=OLIVE, glow=(255, 176, 64), body_material="Plastic",
         pattern=None, look="matte desert tan with olive cover and charcoal hardware"),
    dict(skin="arctic_ghost", display="Arctic Ghost", collection="Arctic Ghost", rarity="Seasonal",
         palette=dict(frame=OFF_WHITE, panel=(200, 204, 208), secondary=STEEL, plate=(196, 200, 204),
                      steel=(72, 74, 78), slide=(112, 118, 124), accent=STEEL),
         accent=STEEL, glow=(150, 230, 255), body_material="Plastic",
         pattern=dict(kind="digital", block=16, keys=("frame", "panel"), tones=[OFF_WHITE, (158, 164, 170), (58, 62, 68)],
                      cuts=(0.15, 0.80), seed=31),
         look="white, grey and graphite winter digital camo with steel hardware (pistol slide plain grey so its lettering reads)"),
    dict(skin="crimson_authority", display="Crimson Authority", collection="Crimson Authority", rarity="Premium",
         palette=dict(frame=GRAPHITE, panel=CHARCOAL, secondary=(150, 18, 28), plate=(196, 160, 72),
                      steel=(44, 46, 50), slide=(150, 18, 28), accent=(196, 160, 72)),
         accent=(196, 24, 36), glow=(255, 48, 48), body_material="SmoothPlastic",
         pattern=None, look="graphite with a crimson cover, red accents and a gold marking plate"),
]
GUNS = ["ar47_vandal", "p9_sidekick"]
SHOTS = None   # set in main from --shots (default hero,side,icon)
ICON_SIZE = 512


def arg(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else default


def resolve_palette(spec, pal):
    out = {}
    for role, rgb in pal.items():
        key = getattr(spec, "PALETTE_SECONDARY", "red") if role == "secondary" else role
        if key in spec.COLORS:
            out[key] = dict(rgb=tuple(rgb))
    return out


def apply_pattern(P, pattern):
    """Camo over the named colour keys: low-frequency noise quantised into three tones, in atlas space."""
    if not pattern:
        return
    g = P.at.gun
    keys = [g.color_keys.index(k) for k in pattern["keys"] if k in g.color_keys]
    mask = P.valid & np.isin(P.ckey, keys)
    n = tg.fbm(P.N, pattern["seed"], beta=2.6, fmin=3)
    B = pattern.get("block", 0)
    if B:                                       # digital camo: hold the noise constant over B x B texel blocks
        n = np.repeat(np.repeat(n[::B, ::B], B, 0), B, 1)[:P.N, :P.N]
    n = (n - n.mean()) / (n.std() + 1e-6)
    lo, hi = np.quantile(n[mask], pattern["cuts"]) if mask.any() else (0, 0)
    tones = np.array(pattern["tones"], np.float32) / 255.0
    idx = np.where(n < lo, 2, np.where(n > hi, 1, 0))
    P.rgb[mask] = tones[idx[mask]]


def paint(spec, atlas, palette, accent, pattern, path):
    old = getattr(spec, "ORANGE", None)
    if accent is not None and old is not None:
        spec.ORANGE = tuple(accent)            # the spec's painted stripes follow the collection accent
    try:
        P = W.Painter(atlas, palette)
        apply_pattern(P, pattern)
        P.auto_details()
        spec.paint(P)
        P.save(path)
    finally:
        if old is not None:
            spec.ORANGE = old


def png_diff(a, b):
    ia = bpy.data.images.load(str(a), check_existing=False)
    ib = bpy.data.images.load(str(b), check_existing=False)
    try:
        if tuple(ia.size) != tuple(ib.size):
            return 1.0
        pa = np.array(ia.pixels[:], np.float32)
        pb = np.array(ib.pixels[:], np.float32)
        return float(np.abs(pa - pb).mean())
    finally:
        bpy.data.images.remove(ia)
        bpy.data.images.remove(ib)


def representative(spec, palette, key):
    return list((palette.get(key) or spec.COLORS[key])["rgb"])


def render_gun(gid, entries, tmp_dir):
    """Imports the shipped GLB once and renders every skin (hero + side) by swapping the colour map and Glow."""
    scene = W.reset_scene()
    W.setup_cycles(scene, 16 if DRAFT else 40)
    scene.render.resolution_x, scene.render.resolution_y = (960, 540) if DRAFT else (1280, 720)
    coll = W._collection(f"SKINQC_{gid}")
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(W.ASSETS / gid / f"{gid}.glb"))
    objs = [o for o in bpy.data.objects if o not in before]
    meshes = [o for o in objs if o.type == "MESH"]
    bpy.context.view_layer.update()
    pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    lo = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    hi = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    centre = (lo + hi) / 2
    size = hi - lo
    span = max(size.y, size.x, size.z * 16 / 9) * 1.2
    W.add_lights(coll)
    # the import may turn the gun (glTF Y-up -> Z-up); frame whatever axis is longest
    long_axis = "y" if size.y >= size.x else "x"
    side_loc = centre + (Vector((12, 0, 0)) if long_axis == "y" else Vector((0, -12, 0)))
    length = max(size.x, size.y)
    hero_off = Vector((4.6, -5.0, 2.3)) if long_axis == "y" else Vector((5.0, -4.6, 2.3))
    lens = 62.0 * 3.3 / max(length, size.z * 1.9) if length < 2.0 else 62.0     # a sidearm fills the frame too
    cams = {
        "side": W.camera(coll, "CAM_side", side_loc, centre, ortho=span),
        "hero": W.camera(coll, "CAM_hero", centre + hero_off, centre, lens=lens),
    }
    # shop icon: the same 3/4 angle, orthographic and fitted to the gun's projected bounds (square frame)
    icon = W.camera(coll, "CAM_icon", centre + hero_off.normalized() * 12, centre, ortho=1.0)
    bpy.context.view_layer.update()
    rot = icon.matrix_world.to_3x3()
    right, up = rot.col[0], rot.col[1]
    xs = [right.dot(p - centre) for p in pts]
    ys = [up.dot(p - centre) for p in pts]
    icon.location = centre + right * (max(xs) + min(xs)) / 2 + up * (max(ys) + min(ys)) / 2 + hero_off.normalized() * 12
    icon.data.ortho_scale = max(max(xs) - min(xs), max(ys) - min(ys)) * 1.08
    cams["icon"] = icon
    # floor for contact shadows
    bpy.ops.mesh.primitive_plane_add(size=40, location=(centre.x, centre.y, lo.z - 0.02))
    floor = bpy.context.active_object
    floor.data.materials.append(W.flat_material("M_SkinQC_Floor", (150, 152, 156), 0.8))
    qc_res = (scene.render.resolution_x, scene.render.resolution_y)
    body_imgs = []
    glow_mats = []
    for o in meshes:
        for slot in o.material_slots:
            m = slot.material
            if m is None or not m.use_nodes:
                continue
            if "Glow" in m.name or o.name.startswith("Glow"):
                glow_mats.append(m)
                continue
            for n in m.node_tree.nodes:
                if n.type == "TEX_IMAGE" and n.image is not None and n.image.colorspace_settings.name == "sRGB":
                    for link in n.outputs["Color"].links:
                        if link.to_socket.name == "Base Color":
                            body_imgs.append(n)
    if not body_imgs:
        raise RuntimeError(f"{gid}: no base-colour image found in the imported GLB")
    renders = {}
    for e in entries:
        img = bpy.data.images.load(str(e["color_path"]), check_existing=False)
        img.colorspace_settings.name = "sRGB"
        for n in body_imgs:
            n.image = img
        lin = (*[W.srgb_lin(c) for c in e["glow"]], 1.0)
        for m in glow_mats:
            b = m.node_tree.nodes.get("Principled BSDF")
            if b is None:
                continue
            b.inputs["Base Color"].default_value = lin
            if "Emission Color" in b.inputs:
                b.inputs["Emission Color"].default_value = lin
                b.inputs["Emission Strength"].default_value = 1.3   # brighter clips to yellow/white in Standard view
        shots = {}
        for shot, cam in cams.items():
            if shot == "icon":
                path = SKIN_DIR / f"{gid}_{e['skin']}_icon.png"
            else:
                path = SKIN_DIR / "renders" / f"{gid}_{e['skin']}_{shot}.png"
            if shot in SHOTS:
                icon_shot = shot == "icon"
                floor.hide_render = icon_shot
                scene.render.film_transparent = icon_shot
                scene.render.image_settings.color_mode = "RGBA" if icon_shot else "RGB"
                scene.render.resolution_x, scene.render.resolution_y = (ICON_SIZE, ICON_SIZE) if icon_shot else qc_res
                W.render(scene, cam, path)
            if path.exists():
                shots[shot] = path
        renders[e["skin"]] = shots
        W.log(f"{gid}: rendered {e['skin']}")
    return renders, len(meshes)


def build_gun(gid):
    t0 = time.time()
    spec = importlib.import_module(f"gun_{gid}")
    out_dir = W.ASSETS / gid
    W.reset_scene()
    g = W.Gun(gid, spec.DISPLAY, spec.KIND, spec.CODE, spec.COLORS, spec.GLOW, getattr(spec, "WIDTH", 1.0))
    spec.build(g)
    part_meshes = g.build_parts()
    atlas = W.Atlas(g, part_meshes)
    W.log(f"{gid}: atlas rebuilt at {time.time() - t0:.0f}s")

    # the atlas must still be the one the shipped GLB's UVs point into
    check = SKIN_DIR / "renders" / f"_{gid}_standard_repaint.png"
    check.parent.mkdir(parents=True, exist_ok=True)
    paint(spec, atlas, None, None, None, check)
    diff = png_diff(check, out_dir / "skins" / f"{gid}_standard.png")
    check.unlink()
    W.log(f"{gid}: standard repaint vs shipped skin, mean abs diff {diff:.5f}")
    if diff > 0.01:
        raise SystemExit(f"{gid}: the rebuilt atlas no longer matches the shipped standard skin (diff {diff:.4f}); "
                         "rebuild the gun with build_weapons.py before painting skins")

    rig = json.loads((out_dir / f"{gid}.rig.json").read_text(encoding="utf-8"))
    part_names = list(rig["parts"].keys())
    entries = []
    for c in COLLECTIONS:
        palette = resolve_palette(spec, c["palette"])
        color_path = out_dir / "skins" / f"{gid}_{c['skin']}.png"
        paint(spec, atlas, palette, c["accent"], c["pattern"], color_path)
        entries.append(dict(c, color_path=color_path, resolved=palette))
        W.log(f"{gid}: painted {c['skin']}")

    renders, n_meshes = render_gun(gid, entries, SKIN_DIR / "renders")
    if n_meshes != len(part_names):
        W.log(f"{gid}: WARNING the GLB has {n_meshes} meshes, the rig lists {len(part_names)} parts")

    rel = lambda p: p.relative_to(W.ASSETS).as_posix()  # noqa: E731
    written = []
    for e in entries:
        pat = e["pattern"]
        pattern_note = (f"{pat['kind']} camo painted into the colour map on the {', '.join(pat['keys'])} areas "
                        f"(tones {', '.join('#%02X%02X%02X' % tuple(t) for t in pat['tones'])})") if pat else None
        parts = {}
        for name in part_names:
            if name == "Glow":
                parts[name] = dict(color=list(e["glow"]), material="Neon",
                                   pattern="emissive strips; Neon, coloured from glowColor")
                continue
            key = {"Slide": "slide", "Bolt": "steel",
                   "Trigger": "accent" if "accent" in spec.COLORS else "steel"}.get(name, "frame")
            key = key if key in spec.COLORS else "frame"
            entry = dict(color=representative(spec, e["resolved"], key),
                         material="Metal" if key in ("steel", "accent") else e["body_material"])
            if pattern_note and key == "frame":
                entry["pattern"] = pattern_note
            parts[name] = entry
        doc = dict(
            id=f"{gid}_{e['skin']}", weapon=gid, skin=e["skin"], displayName=e["display"],
            collection=e["collection"], rarity=e["rarity"], cosmeticOnly=True,
            description=e["look"],
            colorMap=rel(e["color_path"]),
            normalMap=rel(out_dir / "textures" / f"{gid}_normal.png"),
            ormMap=rel(out_dir / "textures" / f"{gid}_orm.png"),
            glowColor=list(e["glow"]),
            parts=parts,
            palette={k: list(v["rgb"]) for k, v in e["resolved"].items()},
            icon=rel(renders[e["skin"]]["icon"]) if "icon" in renders[e["skin"]] else None,
            qcRenders=[rel(p) for k, p in renders[e["skin"]].items() if k != "icon"],
            notes=("Paths are relative to blackline/assets/weapons. Same GLB, parts and silhouette as the standard "
                   "skin: only the colour map (all non-Glow parts share one 1024 atlas, so it recolours them "
                   "together) and the Glow colour change. icon = the 512 px transparent shop icon (3/4 view). parts[].color is the dominant tint, for "
                   "a MeshPart.Color fallback when the colour map is not used; material is the Roblox Enum.Material "
                   "name. No stat changes."),
        )
        path = SKIN_DIR / f"{gid}_{e['skin']}.json"
        path.write_text(json.dumps(doc, indent=2) + "\n", encoding="utf-8")
        written.append(dict(id=doc["id"], weapon=gid, skin=e["skin"], displayName=e["display"],
                            collection=e["collection"], rarity=e["rarity"], file=path.name,
                            colorMap=doc["colorMap"], icon=doc["icon"],
                            hero=rel(renders[e["skin"]]["hero"])))
    W.log(f"{gid}: done at {time.time() - t0:.0f}s")
    return written


def main():
    global SHOTS
    SHOTS = (arg("--shots") or "hero,side,icon").split(",")
    only = arg("--only")
    guns = only.split(",") if only else GUNS
    SKIN_DIR.mkdir(parents=True, exist_ok=True)
    index_path = SKIN_DIR / "skins_index.json"
    index = json.loads(index_path.read_text(encoding="utf-8")) if index_path.exists() else dict(skins=[])
    for gid in guns:
        items = build_gun(gid)
        index["skins"] = [s for s in index["skins"] if s["weapon"] != gid] + items
    index["note"] = ("Cosmetic weapon skin collections. One JSON per skin next to this file; colour maps live in "
                     "<weapon>/skins/. Paths are relative to blackline/assets/weapons. Built by "
                     "blackline/blender/weapons/render_skins.py.")
    index["collections"] = [dict(collection=c["collection"], skin=c["skin"], rarity=c["rarity"]) for c in COLLECTIONS]
    index_path.write_text(json.dumps(index, indent=2) + "\n", encoding="utf-8")
    W.log(f"index: {len(index['skins'])} skins in {index_path}")


try:
    main()
except SystemExit:
    raise
except BaseException:
    traceback.print_exc()
    sys.exit(1)
