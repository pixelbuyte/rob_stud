"""BLACKLINE weapons generator - builds every firearm from its spec module (gun_<id>.py).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/weapons/build_weapons.py -- [flags]

Flags:
    --only <id>[,<id>]   build only these weapons (default: all in ORDER)
    --renders            also write the Cycles CPU QC renders (hero, side, top, both rig checks, socket map, ADS view)
    --no-export          check (and with --renders, render) only: the GLB, rig.json, skins and .blend are left alone
    --draft              960 x 540 at 16 samples, for iteration only
    --shots a,b          with --renders: only these of hero,side,top,rig_hands,rig_moved,sockets,ads

Per weapon, into blackline/assets/weapons/<id>/:
    <id>.blend            source pieces with live Bevel modifiers (SRC_*), final parts, S_* socket empties, proxies
    <id>.glb              Body, Mag, Glow, Bolt/Slide, Trigger ... (mesh objects only, +Y up, textures embedded)
    <id>.rig.json         contract-1 rig manifest (pivots, bounds, sockets, palette, skins)
    skins/<id>_<tier>.png base-colour skins on the shared atlas UVs
    textures/             normal + ORM maps (git-ignored, rebuilt here)
    renders/              QC renders (git-ignored)
The script exits non-zero if a contract check fails: triangle budget, length range, open or zero-area geometry,
a hand that floats or clips, a Support socket that is not on the surface the left hand holds, a moving part that
cuts the body, a sight line that anything crosses anywhere along the gun (or a Sight socket that is not where the
ADS rule puts it for the gun's kind of sight, see wpn_lib.check_sight), or a GLB that does not re-import as written.
Each spec names its sight with SIGHT_KIND = "iron" | "optic" | "scope"; the check confirms it from the geometry.
The files of one weapon are replaced together or not at all. Only a build that passes every check and exports
replaces <id>.glb (exported under a candidate name and moved into place after its re-import check), <id>.rig.json,
the skins and maps, and <id>.blend. A failed build, a crash, or a --no-export run puts the previous skins and maps
back and leaves the rest untouched; what it built is saved as <id>.attempt.blend with its textures packed, and any
renders asked for are still written, so the attempt can be looked at. The exit code is non-zero on a failed check,
an unknown or missing weapon, or a crash.
"""

import importlib
import math
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import wpn_lib as W  # noqa: E402

ORDER = ["ar47_vandal", "r90_striker", "sg12_breaker", "dmr14_hunter", "titan12", "p9_sidekick", "m45_enforcer",
         "vx9_specter", "sr7_longshot"]
ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
DRAFT = "--draft" in ARGS          # 960 x 540 at 16 samples for iteration; contract renders are 1280 x 720 at 48


def arg(name, default=None):
    return ARGS[ARGS.index(name) + 1] if name in ARGS and ARGS.index(name) + 1 < len(ARGS) else default


def rgb_list(c):
    return [int(v) for v in c]


def keep_outputs(gid):
    """The bytes of the skins and maps as they are before a build. The materials load them from disk, so a build has
    to write the new ones first; these are put back if the build does not end in a checked export."""
    out_dir = W.ASSETS / gid
    return {p: p.read_bytes() for sub in ("skins", "textures") for p in sorted((out_dir / sub).glob("*.png"))}


def restore_outputs(gid, kept):
    out_dir = W.ASSETS / gid
    for sub in ("skins", "textures"):
        for p in (out_dir / sub).glob("*.png"):
            if p not in kept:
                p.unlink()
    for p, data in kept.items():
        if not p.exists() or p.read_bytes() != data:
            p.write_bytes(data)
    candidate = out_dir / f"{gid}.candidate.glb"
    if candidate.exists():
        candidate.unlink()


def build_one(gid, do_export, do_renders):
    """Returns (problems, replaced): `replaced` is True when this build's files took the place of the old ones."""
    spec = importlib.import_module(f"gun_{gid}")
    t0 = time.time()
    scene = W.reset_scene()
    out_dir = W.ASSETS / gid
    for sub in ("skins", "textures", "renders"):
        (out_dir / sub).mkdir(parents=True, exist_ok=True)
    g = W.Gun(gid, spec.DISPLAY, spec.KIND, spec.CODE, spec.COLORS, spec.GLOW, getattr(spec, "WIDTH", 1.0))
    spec.build(g)
    part_meshes = g.build_parts()
    W.log(f"{gid}: parts unioned at {time.time() - t0:.0f}s")

    # ---- atlas, textures, skins -------------------------------------------------------------------------------------
    atlas = W.Atlas(g, part_meshes)
    normal_path = out_dir / "textures" / f"{gid}_normal.png"
    orm_path = out_dir / "textures" / f"{gid}_orm.png"
    skins = []
    for i, skin in enumerate(spec.SKINS):
        P = W.Painter(atlas, skin.get("palette"))
        P.auto_details()
        spec.paint(P)
        color_path = out_dir / "skins" / f"{gid}_{skin['tier']}.png"
        if i == 0:
            P.save(color_path, normal_path, orm_path)
        else:
            P.save(color_path)
        entry = dict(tier=skin["tier"], file=f"skins/{gid}_{skin['tier']}.png", glowColor=rgb_list(skin["glow"]))
        if skin.get("animated"):
            entry["animated"] = True
        skins.append(entry)
    hidden = int(atlas.hidden.sum())
    W.log(f"{gid}: textures painted at {time.time() - t0:.0f}s")
    W.log(f"{gid}: atlas {atlas.N}px at {atlas.scale:.0f} px/stud, {len(atlas.charts)} charts, "
          f"{hidden} hidden faces on swatches")

    # ---- final part objects --------------------------------------------------------------------------------------------
    final = W._collection(f"WPN_{gid}")
    body_mat = W.body_material(f"M_{spec.CODE}_Body", out_dir / "skins" / f"{gid}_standard.png", normal_path,
                               orm_path)
    glow_mat = W.glow_material(f"M_{spec.CODE}_Glow", spec.GLOW)
    parts = {}
    geo_issues = []
    for part, (mesh, _) in part_meshes.items():
        geo_issues += [f"{part}: {m}" for m in W.mesh_issues(mesh)]
        parts[part] = W.make_part_object(part, mesh, g.pivots.get(part, Vector((0, 0, 0))), body_mat, final)
    if g.glow:
        parts["Glow"] = W.make_part_object("Glow", g.build_glow_mesh(), Vector((0, 0, 0)), glow_mat, final)
    for name, pos in g.sockets.items():
        e = bpy.data.objects.new(f"S_{name}", None)
        e.empty_display_type = "SPHERE"
        e.empty_display_size = 0.06
        e.location = pos
        final.objects.link(e)
    bpy.context.view_layer.update()

    # ---- contract checks -----------------------------------------------------------------------------------------------
    problems = list(geo_issues)
    tris = {n: W.tri_count(o.data) for n, o in parts.items()}
    total = sum(tris.values())
    budget = W.TRI_BUDGET[spec.KIND]
    if total > budget:
        problems.append(f"{total} triangles > budget {budget}")
    boxes = {n: W.world_bbox(o) for n, o in parts.items()}
    lo = [min(b[0][i] for b in boxes.values()) for i in range(3)]
    hi = [max(b[1][i] for b in boxes.values()) for i in range(3)]
    length = hi[1] - lo[1]
    lmin, lmax = W.LENGTH_RANGE[spec.KIND]
    if not (lmin - 1e-6 <= length <= lmax + 1e-6):
        problems.append(f"length {length:.2f} outside {lmin}-{lmax}")
    if abs(g.sockets["Grip"].length) > 1e-9:
        problems.append("Grip socket is not the origin")
    proxies_coll = W._collection(f"PROXY_{gid}")
    rig_parts = {n: o for n, o in parts.items() if n != "Trigger"}
    proxies, forearms, sleeve_problems = W.build_proxy_hands(
        g, proxies_coll, rig_parts, getattr(spec, "FOREARM_R", (20.0, 45.0)), getattr(spec, "FOREARM_L", (35.0, 25.0)),
        cup=getattr(spec, "SUPPORT_CUPS", False))
    bpy.context.view_layer.update()
    problems += sleeve_problems
    problems += W.check_hands(g, rig_parts, proxies, getattr(spec, "SUPPORT_PART", None),
                              getattr(spec, "SUPPORT_CUPS", False))
    W.log(f"{gid}: proxy forearms (yaw out, pitch down) R {forearms['R']}, L {forearms['L']}")
    W.log(f"{gid}: rig checks done at {time.time() - t0:.0f}s")
    bolt_lift = getattr(spec, "BOLT_LIFT", 0.0)
    moved = W.moved_matrices(g, parts, getattr(spec, "MAG_SWING", 1.0), bolt_lift)
    problems += W.check_moved(g, parts, moved, bolt_lift)
    sight_kind = getattr(spec, "SIGHT_KIND", None)
    if sight_kind is None:
        sight = {}
        problems.append(f"spec has no SIGHT_KIND (one of {W.SIGHT_KINDS})")
    else:
        sight, sight_problems = W.check_sight(g, parts, sight_kind, moved, spec.KIND)
        problems += sight_problems
        W.log(f"{gid}: sight {sight}")
    gap, held, support_problems = W.check_support(g, parts, getattr(spec, "SUPPORT_PART", None),
                                                  getattr(spec, "SUPPORT_CUPS", False), getattr(spec, "SUPPORT_FACE", "under"))
    problems += support_problems
    W.log(f"{gid}: Support is {gap} from the surface of {held}")
    W.log(f"{gid}: {total}/{budget} tris {tris}, length {length:.2f}, bbox {lo}..{hi}")

    # ---- rig.json --------------------------------------------------------------------------------------------------------
    rig_parts_json = {}
    for n, o in parts.items():
        entry = dict(pivot=[round(v, 4) for v in o.location], bboxMin=boxes[n][0], bboxMax=boxes[n][1],
                     tris=tris[n])
        if n == "Glow":
            entry["glowColor"] = rgb_list(spec.GLOW)
        else:
            entry["material"] = f"M_{spec.CODE}_Body"
        rig_parts_json[n] = entry
    pal = spec.COLORS
    keys = list(pal)
    rig = dict(
        id=gid, displayName=spec.DISPLAY, category="weapons", kind=spec.KIND, contract=1, trisTotal=total,
        bboxMin=[round(v, 4) for v in lo], bboxMax=[round(v, 4) for v in hi], parts=rig_parts_json,
        sockets={n: [round(v, 4) for v in p] for n, p in g.sockets.items()},
        palette=dict(primary=rgb_list(pal[keys[0]]["rgb"]), secondary=rgb_list(pal[spec.PALETTE_SECONDARY]["rgb"])
                     if hasattr(spec, "PALETTE_SECONDARY") else rgb_list(pal[keys[1]]["rgb"]),
                     accent=rgb_list(spec.GLOW)),
        skins=skins,
        sight=sight,        # measured on the final meshes by W.check_sight (asset space, same units as the sockets)
        notes=getattr(spec, "NOTES", ""))
    # rig.json is written at the very end, and only if every check passed: a failed build must not leave a manifest
    # that disagrees with the GLB next to it.

    # ---- render rig, save the .blend -------------------------------------------------------------------------------------
    rcoll = W._collection(f"RENDER_{gid}")
    W.setup_cycles(scene, 16 if DRAFT else 48)
    if DRAFT:
        scene.render.resolution_x, scene.render.resolution_y = 960, 540
    W.add_lights(rcoll)
    cy = (lo[1] + hi[1]) / 2
    cz = (lo[2] + hi[2]) / 2
    height = hi[2] - lo[2]
    # ortho scale is the frame's width; a short, tall gun (the sidearm) is limited by the 16:9 frame's height instead
    span = max(length, height * 16.0 / 9.0) * 1.22
    short = length < 2.0
    hands_cam = ((5.6, 3.4, 2.2), (0.0, 0.1, -0.35), 50.0) if short else \
                ((5.2, cy + 5.6, 3.4), (0.3, cy + 0.4, -0.5), 38.0)
    cams = {
        "hero": W.camera(rcoll, "CAM_hero", (4.6, cy - 5.0, cz + 2.3), (0, cy, cz),
                         lens=62.0 * 3.3 / max(length, height * 1.9) if short else 62.0),
        "side": W.camera(rcoll, "CAM_side", (12, cy, cz), (0, cy, cz), ortho=span),
        "top": W.camera(rcoll, "CAM_top", (0, cy, 12), (0, cy, 0), ortho=span, rotation=(0, 0, math.radians(90))),
        "rig_hands": W.camera(rcoll, "CAM_rig_hands", hands_cam[0], hands_cam[1], lens=hands_cam[2]),
        "rig_moved": W.camera(rcoll, "CAM_rig_moved", (-12, cy, cz - 0.3), (0, cy, cz - 0.3),
                              ortho=span * (1.3 if short else 1.15)),
    }
    # ADS view, as the game frames it: the eye `distance` asset studs behind the Sight socket looking along -Y, at
    # the gun's ADS field of view (vertical, like Roblox's Camera.FieldOfView). Each spec's ADS_VIEW mirrors
    # adsDistance and adsFov in src/shared/Weapons/Registry.luau; it is used for this picture only.
    sk = g.sockets["Sight"]
    ads_view = getattr(spec, "ADS_VIEW", dict(distance=1.4, fov=60.0))
    ads_lens = (36.0 * 9.0 / 16.0 / 2.0) / math.tan(math.radians(ads_view["fov"]) / 2.0)
    cams["ads"] = W.camera(rcoll, "CAM_ads", (sk.x, sk.y + ads_view["distance"], sk.z), (sk.x, sk.y - 10.0, sk.z),
                           lens=ads_lens)
    proxies_coll.hide_render = True
    # saved as an attempt first; it takes <id>.blend's place only if this build ends in a checked export
    blend_path = out_dir / f"{gid}.blend"
    attempt_path = out_dir / f"{gid}.attempt.blend"
    bpy.ops.wm.save_as_mainfile(filepath=str(attempt_path), check_existing=False, compress=True)
    try:
        bpy.ops.file.make_paths_relative()
        bpy.ops.wm.save_mainfile(check_existing=False, compress=True)
    except RuntimeError:
        pass
    bak = attempt_path.with_suffix(".blend1")
    if bak.exists():
        bak.unlink()

    # ---- renders -------------------------------------------------------------------------------------------------------------
    if do_renders:
        rdir = out_dir / "renders"
        shots = (arg("--shots") or "hero,side,top,rig_hands,rig_moved,sockets,ads").split(",")
        for name in [s for s in ("hero", "side", "top") if s in shots]:
            W.render(scene, cams[name], rdir / f"{gid}_{name}.png")
        if "ads" in shots:
            # a magenta dot 40 studs down the sight line: it sits at the exact centre of the frame, and it is only
            # visible if nothing between the eye and the muzzle crosses the line
            import bmesh
            me = bpy.data.meshes.new("MK_aim")
            bm = bmesh.new()
            bmesh.ops.create_icosphere(bm, subdivisions=2, radius=0.3)
            bm.to_mesh(me)
            bm.free()
            me.materials.append(W.glow_material("MARK_AIM", (255, 40, 200), 8.0))
            dot = bpy.data.objects.new("MK_aim", me)
            dot.location = (sk.x, sk.y - 40.0, sk.z)
            rcoll.objects.link(dot)
            W.render(scene, cams["ads"], rdir / f"{gid}_ads.png")
            bpy.data.objects.remove(dot)
            bpy.data.meshes.remove(me)
        if "rig_hands" in shots:
            proxies_coll.hide_render = False
            W.render(scene, cams["rig_hands"], rdir / f"{gid}_rig_hands.png")
            proxies_coll.hide_render = True
        if "rig_moved" in shots:
            rest = {n: o.matrix_world.copy() for n, o in parts.items()}
            for n, m in moved.items():
                parts[n].matrix_world = m
            bpy.context.view_layer.update()
            W.render(scene, cams["rig_moved"], rdir / f"{gid}_rig_moved.png")
            for n, m in rest.items():
                parts[n].matrix_world = m
            bpy.context.view_layer.update()
        # socket map: left side with a marker per socket
        mk = W._collection(f"MARKERS_{gid}")
        mat = W.glow_material("MARK", (40, 255, 120), 8.0)
        for name, pos in (g.sockets.items() if "sockets" in shots else ()):
            me = bpy.data.meshes.new(f"MK_{name}")
            import bmesh
            bm = bmesh.new()
            bmesh.ops.create_icosphere(bm, subdivisions=1, radius=0.045)
            bm.to_mesh(me)
            bm.free()
            me.materials.append(mat)
            o = bpy.data.objects.new(f"MK_{name}", me)
            o.location = Vector(pos) + Vector((0.6, 0, 0))
            mk.objects.link(o)
            cu = bpy.data.curves.new(f"LB_{name}", "FONT")
            cu.body = name
            cu.size = 0.11
            cu.materials.append(mat)
            t = bpy.data.objects.new(f"LB_{name}", cu)
            t.location = Vector((0.6, pos[1] + 0.06, pos[2] + 0.05))
            t.rotation_euler = (math.radians(90), 0, math.radians(90))
            mk.objects.link(t)
        if "sockets" in shots:
            W.render(scene, cams["side"], rdir / f"{gid}_sockets.png")
        for o in list(mk.objects):
            bpy.data.objects.remove(o)
        bpy.data.collections.remove(mk)

    # ---- export + re-import check ------------------------------------------------------------------------------------------------
    # The GLB is exported under a candidate name, re-imported and checked, and only then moved over the real one.
    if do_export and not problems:
        glb = out_dir / f"{gid}.glb"
        candidate = out_dir / f"{gid}.candidate.glb"
        W.export_glb(candidate, list(parts.values()))
        errs = W.verify_glb(candidate, rig)
        problems += [f"GLB check: {e}" for e in errs]
        size = candidate.stat().st_size / 1e6
        if errs:
            candidate.unlink()
        else:
            candidate.replace(glb)
        W.log(f"{gid}: exported {glb.name} ({size:.2f} MB), re-import check {'OK' if not errs else 'FAILED'}")
    replaced = do_export and not problems
    if replaced:
        W.write_rig(out_dir / f"{gid}.rig.json", rig)
        attempt_path.replace(blend_path)
    else:
        # keep the attempt self-contained: main() puts the previous skins and maps back on disk after this
        try:
            bpy.ops.file.pack_all()
            bpy.ops.wm.save_mainfile(check_existing=False, compress=True)
        except RuntimeError:
            pass
        bak = attempt_path.with_suffix(".blend1")
        if bak.exists():
            bak.unlink()
        why = "the build failed" if problems else "--no-export"
        W.log(f"{gid}: GLB, rig.json, skins and .blend left as they were ({why}); this attempt is in "
              f"{attempt_path.name}")
    for p in problems:
        W.log(f"{gid}: PROBLEM {p}")
    W.log(f"{gid}: {'FAILED' if problems else 'ok'} in {time.time() - t0:.0f}s")
    return problems, replaced


def main():
    only = arg("--only")
    ids = only.split(",") if only else list(ORDER)
    do_export = "--no-export" not in ARGS
    do_renders = "--renders" in ARGS
    for gid in ids:
        if gid not in ORDER:
            raise SystemExit(f"unknown weapon id {gid!r}; known: {ORDER}")
        if not (HERE / f"gun_{gid}.py").exists():
            raise SystemExit(f"no spec file gun_{gid}.py for weapon {gid!r}")
    failed = {}
    for gid in ids:
        kept = keep_outputs(gid)
        try:
            problems, replaced = build_one(gid, do_export, do_renders)
        except BaseException:
            restore_outputs(gid, kept)
            raise
        if not replaced:
            restore_outputs(gid, kept)
        if problems:
            failed[gid] = problems
    if failed:
        raise SystemExit(f"contract checks failed for {sorted(failed)}")


try:
    main()
except SystemExit:
    raise
except BaseException:        # a crash must not look like success, with or without --python-exit-code
    import traceback
    traceback.print_exc()
    sys.exit(1)
