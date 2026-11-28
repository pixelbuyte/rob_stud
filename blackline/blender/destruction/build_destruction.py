"""BLACKLINE destruction kit: build every module (Blender 5.2, headless).

    "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" --background --factory-startup ^
        --python-exit-code 1 --python blackline/blender/destruction/build_destruction.py -- [--only id,id] [--no-render]

For each module: geometry + atlas textures -> <id>.blend, <id>.glb, <id>.rig.json -> GLB re-import check ->
QC renders (Cycles CPU, 960 x 540, 32 samples) -> TRACKER.md. Afterwards run rig_to_luau.py to refresh the Luau kit
data in src/shared/Environment/Kit/.
"""
import sys
import time
import traceback
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import dst_lib as L  # noqa: E402

MODULES = ["wall_concrete", "window_glass", "door_wood", "office_chair", "desk_office", "crate_wood",
           "light_switch", "ceiling_lamp", "test_room_shell"]


def load(mid):
    import importlib
    name = {
        "wall_concrete": "dst_wall",
        "window_glass": "dst_window",
        "door_wood": "dst_door",
        "office_chair": "dst_props",
        "desk_office": "dst_props",
        "crate_wood": "dst_props",
        "light_switch": "dst_electrical",
        "ceiling_lamp": "dst_electrical",
        "test_room_shell": "dst_room",
    }[mid]
    m = importlib.import_module(name)
    return m


def parse_args():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    only = None
    render = True
    i = 0
    while i < len(argv):
        if argv[i] == "--only":
            only = argv[i + 1].split(",")
            i += 2
        elif argv[i] == "--no-render":
            render = False
            i += 1
        else:
            raise SystemExit(f"unknown argument {argv[i]}")
    return only, render


def main():
    only, render = parse_args()
    ids = [m for m in MODULES if not only or m in only]
    results = {}
    t0 = time.time()
    for mid in ids:
        t = time.time()
        m = load(mid)
        builder = getattr(m, "build_" + mid, None) or m.build
        mod = builder()
        glb = mod.export()
        mod.verify(glb)
        if render:
            rend = getattr(m, "render_" + mid, None) or m.render
            rend(mod)
        tracker = getattr(m, "tracker_" + mid, None) or getattr(m, "tracker", None)
        if tracker:
            tracker(mod, rendered=render)
        rig = mod.rig_data
        results[mid] = (rig["trisPerState"], round(time.time() - t, 1))
        L.log(f"done {mid} in {time.time() - t:.1f}s: tris per state {rig['trisPerState']}")
    L.log(f"all done in {time.time() - t0:.1f}s")
    for mid, (tris, secs) in results.items():
        L.log(f"  {mid:16s} {secs:6.1f}s  {tris}")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        traceback.print_exc()
        sys.exit(1)
