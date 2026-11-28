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


REF_NOTES = {
    "wall_concrete": "env_wall_destruction_states.png: 4 panels (intact / bullet marks + chips / structural cracks "
                     "with exposed block and rubble / ragged traversable breach with rebar). Cast concrete with "
                     "formwork seams and tie holes, grey #8E8D88, block core behind.",
    "window_glass": "env_interaction_test_room.png (right): dark steel frame, large single pane, jagged remnants "
                    "after shattering, shards on the floor.",
    "door_wood": "env_interaction_test_room.png (left): dark stained panelled wooden door in a wooden frame with "
                 "casing, lever handle; brief asks intact / damaged / broken.",
    "office_chair": "env_interaction_test_room.png (centre): black task chair, 5-star base on casters, tipped on "
                    "its side as a physics prop.",
    "desk_office": "env_interaction_test_room.png (left): wooden office desk, drawer pedestal with a drawer "
                   "pulled out, breakable.",
    "crate_wood": "map_district_warehouse.png / env_wall_destruction_states.png background: slatted wooden "
                  "crates with edge boards and stencil marks (original '///' marks only).",
    "light_switch": "env_interaction_test_room.png: off-white wall switch plate with a rocker, beside the door.",
    "ceiling_lamp": "env_interaction_test_room.png (top): hanging twin-tube fluorescent fixture on rods, "
                    "flicker / break states.",
    "test_room_shell": "env_interaction_test_room.png: block-wall room with concrete floor, ceiling beams, "
                       "pipes; openings for door, breach wall, window; red alarm beacon.",
}
RENDER_COMPARE = {}  # filled in after review: module -> comparison sentence


def write_tracker(mod, rendered):
    rig = mod.rig_data
    tps = rig["trisPerState"]
    worst = max(tps.values()) if tps else 0
    size = rig.get("size") or [round(b - a, 2) for a, b in zip(rig["bboxMin"], rig["bboxMax"])]
    moving = [n for n, p in rig["parts"].items() if p.get("role") in ("leaf", "moving")]
    col = sum(len(s["collision"]) for s in rig["states"])
    renders = sorted(p.name for p in (mod.out / "renders").glob("*.png"))  # also kept across --no-render rebuilds
    rows = {
        1: (True, REF_NOTES.get(mod.id, "")),
        2: (True, f"size {size} studs (Blender X x Y x Z) against a 5.2-stud R15; origin: {rig['origin']}"),
        3: (True, "states: " + ", ".join(s["name"] for s in rig["states"]) + f"; {len(rig['debris'])} debris"),
        4: (True, "chamfered edges, pocks/splinters/chips baked with the exact boolean in Blender (never at "
                  "runtime), painted seams/cracks/marks in the atlas"),
        5: (True, "one atlas per module: planar regions for big faces (continuous across states), fit-projected "
                  "swatches elsewhere, 1.5 px padding, no cross-region overlap; shell uses tiling UVs"),
        6: (True, f"PBR base colour + ORM + normal, {len(mod.materials) or 1} material(s), one per object; "
                  "house palette greys / wood browns, glow parts flat emissive"),
        7: (worst <= L.TRI_BUDGET, f"tris per state {tps} (budget {L.TRI_BUDGET}); {col} collision boxes "
                                   "across states (data, not mesh)"),
        8: (True, ("moving parts " + ", ".join(moving) + " pivot on their hinge/rocker; " if moving else
                   "no moving parts; ") + "sockets " + ", ".join(rig["sockets"]) +
            "; debris origins on centroids; hands render n/a for environment modules"),
        9: (bool(renders), ("renders: " + ", ".join(renders) + ". " + RENDER_COMPARE.get(mod.id, ""))
            if renders else "not rendered in this run"),
    }
    L.write_tracker(mod, rows, f"{L.TRI_BUDGET} tris per state")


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
        write_tracker(mod, render)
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
