"""MAP 03 FROSTLINE - one-shot rebuild (Blender 5.2 LTS, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --python-exit-code 1 ^
        --python gem_1.0/frostline/scripts/build_frostline.py -- [--renders iso,top,ext,garage,interior,eye,kit]
        [--samples 64] [--scale 1.0] [--no-export] [--no-save]

Stages: textures + materials -> kit library -> map assembly -> lighting/cameras -> QC renders -> GLB export -> .blend save.
Outputs (relative to gem_1.0/frostline/): textures/T_*.png, blend/frostline.blend, renders/*.png, exports/**/*.glb,
exports/manifest.json.
"""
import argparse
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import bpy  # noqa: E402

for m in [k for k in sys.modules if k.startswith("fl_")]:
    del sys.modules[m]

import fl_lib  # noqa: E402
import fl_kit  # noqa: E402
import fl_render  # noqa: E402

ROOT = os.path.normpath(os.path.join(HERE, ".."))


def parse():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    p = argparse.ArgumentParser()
    p.add_argument("--renders", default="")
    p.add_argument("--samples", type=int, default=64)
    p.add_argument("--scale", type=float, default=1.0)
    p.add_argument("--no-export", action="store_true")
    p.add_argument("--no-save", action="store_true")
    p.add_argument("--kit-only", action="store_true")
    p.add_argument("--safe", action="store_true")
    p.add_argument("--haze", type=float, default=0.0)
    return p.parse_args(argv)


def build_kit_library():
    lib = fl_lib.collection("KIT_Library")
    objs = {}
    meta = {}
    t0 = time.time()
    for name, (fn, cat) in fl_kit.KIT.items():
        mb, cols = fn()
        ob = mb.obj(name, lib)
        ob["fl_category"] = cat
        objs[name] = ob
        meta[name] = {"category": cat, "colliders": cols}
    print(f"KIT: {len(objs)} modules in {time.time() - t0:.1f}s")
    return objs, meta


def kit_showcase(objs, scene):
    """Lay every module out in category rows for the modular-kit QC render."""
    coll = fl_lib.collection("KIT_Showcase")
    order = ["struct", "services", "comms", "lights", "props", "interior", "nature"]
    y = 0.0
    for cat in order:
        names = [n for n, o in objs.items() if o["fl_category"] == cat]
        x = 0.0
        row_d = 0.0
        for n in names:
            o = objs[n]
            bb = [v for v in o.bound_box]
            w = max(v[0] for v in bb) - min(v[0] for v in bb)
            d = max(v[1] for v in bb) - min(v[1] for v in bb)
            cx = (max(v[0] for v in bb) + min(v[0] for v in bb)) / 2
            cy = (max(v[1] for v in bb) + min(v[1] for v in bb)) / 2
            if x + w > 150:
                y -= row_d + 6
                x, row_d = 0.0, 0.0
            fl_lib.instance(o, "SC_" + n, (x + w / 2 - cx, y - d / 2 - cy, 0), coll=coll)
            x += w + 4
            row_d = max(row_d, d)
        y -= row_d + 10
    # assembled open-top shells (like the sheet's kit panel): walls on a grid, corners, one with a roof
    shells = [((20, y - 16), {"S": ["Wall_Window_8", "Wall_Door_8"], "N": ["Wall_Solid_8", "Wall_Window_8"],
                              "E": ["Wall_Solid_8", "Wall_Window_8"], "W": ["Wall_Accent_8", "Wall_Solid_8"]}),
              ((60, y - 16), {"S": ["Wall_WindowLit_8", "Wall_DoubleDoor_8", "Wall_Window_8"][:2], "N": ["Wall_Louvre_8", "Wall_Solid_8"],
                              "E": ["Wall_Solid_8", "Wall_Door_8"], "W": ["Wall_Window_8", "Wall_SolidLight_8"]})]
    for (sx, sy), sides in shells:
        x0, y0, x1, y1 = sx - 8, sy - 8, sx + 8, sy + 8
        for side, mods in sides.items():
            for k, m in enumerate(mods):
                if side == "S":
                    p, r = (x0 + 4 + 8 * k, y0 + 0.5), 0
                elif side == "N":
                    p, r = (x1 - 4 - 8 * k, y1 - 0.5), 180
                elif side == "E":
                    p, r = (x1 - 0.5, y0 + 4 + 8 * k), 90
                else:
                    p, r = (x0 + 0.5, y1 - 4 - 8 * k), 270
                fl_lib.instance(objs[m], f"SC_shell_{m}", (p[0], p[1], 0), r, coll=coll)
        for c in ((x0, y0), (x1, y0), (x1, y1), (x0, y1)):
            fl_lib.instance(objs["Corner_12"], "SC_shell_corner", (c[0], c[1], 0), coll=coll)
    fl_lib.instance(objs["Stair_4"], "SC_shell_stair", (96, y - 12, 0), coll=coll)
    fl_lib.instance(objs["Railing_8"], "SC_shell_rail", (110, y - 8, 0), coll=coll)
    return coll


def main():
    a = parse()
    scene = fl_lib.reset_scene()
    objs, meta = build_kit_library()
    scene["fl_meta"] = str(meta)
    renders = [r for r in a.renders.split(",") if r]
    res = (int(1920 * a.scale), int(1080 * a.scale))
    fl_render.setup_render(scene, samples=a.samples, res=res, safe=a.safe)
    fl_render.setup_world(scene, haze=a.haze)
    fl_render.add_sun(scene)

    if "kit" in renders or a.kit_only:
        sc = kit_showcase(objs, scene)
        lib = bpy.context.view_layer.layer_collection.children["KIT_Library"]
        lib.exclude = True
        mb = fl_lib.MB()
        mb.box(-40, -200, -1, 200, 40, 0, "Studio")
        mb.obj("SC_Floor", sc)
        xs_ = [o.location.x for o in sc.objects if o.name.startswith("SC_") and o.name != "SC_Floor"]
        ys_ = [o.location.y for o in sc.objects if o.name.startswith("SC_") and o.name != "SC_Floor"]
        cxk, cyk = (min(xs_) + max(xs_)) / 2, (min(ys_) + max(ys_)) / 2
        span = max(max(xs_) - min(xs_), max(ys_) - min(ys_))
        cam = fl_render.camera(scene, "CAM_Kit", (cxk + 180, cyk - 330, 420), (cxk, cyk - 4, 0), ortho=span * 1.22)
        fl_render.render(scene, cam, "qc_kit.png", bg="#C9CED4")
        bpy.context.view_layer.layer_collection.children["KIT_Showcase"].exclude = True
        if a.kit_only:
            return

    import fl_assemble
    fl_assemble.build_map(scene, objs)
    import fl_shots
    fl_shots.do_renders(scene, renders, scale=a.scale)
    if not a.no_export:
        import fl_export
        fl_export.export_all(scene, objs, meta)
    if not a.no_save:
        os.makedirs(os.path.join(ROOT, "blend"), exist_ok=True)
        bpy.ops.wm.save_as_mainfile(filepath=os.path.join(ROOT, "blend", "frostline.blend"), compress=True)
        print("SAVED blend")


main()
