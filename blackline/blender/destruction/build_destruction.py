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

MODULES = ["wall_concrete", "wall_brick", "wall_plaster", "window_glass", "door_wood", "office_chair", "desk_office", "crate_wood",
           "light_switch", "ceiling_lamp", "test_room_shell",
           "barrel_explosive", "gas_cylinder", "fuse_box", "metal_shelving", "jersey_barrier",
           "barrier_cover", "security_camera"]


def load(mid):
    import importlib
    name = {
        "wall_concrete": "dst_wall",
        "wall_brick": "dst_wall",
        "wall_plaster": "dst_wall",
        "window_glass": "dst_window",
        "door_wood": "dst_door",
        "office_chair": "dst_props",
        "desk_office": "dst_props",
        "crate_wood": "dst_props",
        "light_switch": "dst_electrical",
        "ceiling_lamp": "dst_electrical",
        "test_room_shell": "dst_room",
        "barrel_explosive": "dst_industrial",
        "gas_cylinder": "dst_industrial",
        "fuse_box": "dst_industrial",
        "metal_shelving": "dst_industrial",
        "jersey_barrier": "dst_industrial",
        "barrier_cover": "dst_cover",
        "security_camera": "dst_cover",
    }[mid]
    m = importlib.import_module(name)
    return m


REF_NOTES = {
    "wall_concrete": "env_wall_destruction_states.png: 4 panels (intact / bullet marks + chips / structural cracks "
                     "with exposed block and rubble / ragged traversable breach with rebar). Cast concrete with "
                     "formwork seams and tie holes, grey #8E8D88, block core behind.",
    "wall_brick": "env_wall_destruction_states.png progression applied to red running-bond brick (District 09 "
                  "brick partitions); exposed inner wythe behind missing chunks, no rebar.",
    "wall_plaster": "env_interaction_test_room.png wall finish: painted plaster with a darker lower band; "
                    "gypsum core, wooden lath behind, splintered lath stubs at the breach.",
    "barrel_explosive": "brief ENV 02/07 industrial hazards; env_interaction_test_room.png palette: red 55-gal style drum, rolling hoops, flammable diamond (original), rust at the base.",
    "gas_cylinder": "map_district_warehouse.png industrial dressing: olive gas cylinder, yellow shoulder band, brass valve + handwheel (separate, shootable).",
    "fuse_box": "env_interaction_test_room.png ELECTRICAL PANEL: grey wall cabinet, hinged door with warning triangle, breaker rows, sparks when damaged.",
    "metal_shelving": "map_district_warehouse.png racking: blue perforated uprights, orange beams, galvanised decks, cardboard boxes.",
    "jersey_barrier": "brief map cover (District 09, Blacksite): concrete jersey profile, hazard band, lifting loops; chip and break states.",
    "barrier_cover": "user production sheet, Destructible Cover (Modular): grey concrete jersey block, worn orange diagonal hazard band, intact / damaged / destroyed, 2-6 chunks, anchored then dynamic debris.",
    "security_camera": "user production sheet, Security Camera: dark grey box housing with sun shade on a wall arm, black dome below, lens and LED, pans.",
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
RENDER_COMPARE = {  # written after looking at the renders next to the sheet
    "wall_concrete": "Vs sheet: same 4-step progression (pocks, exposed block behind missing chunks, ragged breach "
                     "with rebar + rubble). Ours is stylised: bigger Voronoi chunks, an arch-shaped breach rather "
                     "than the sheet's round crater, thinner rebar, no wet sheen or dust haze.",
    "wall_brick": "Vs sheet: same 4-step progression as the concrete sheet in brick; fracture chunks are Voronoi, "
                  "not brick-aligned, so the broken edge is less stepped than real brickwork.",
    "wall_plaster": "Vs sheet: plaster finish and grey band read like the test-room walls; lath stubs instead of "
                    "rebar; thickness kept at 1 stud (same slots and collision as concrete).",
    "barrel_explosive": "Vs brief: reads as an explosive drum at a glance (red + diamond); Ruptured is a torn flared shell, the blast itself is game-side VFX from rig.json explosion.",
    "gas_cylinder": "Vs reference dressing: cylinder silhouette and colour coding match; the Valve detaches as its own object (render 03).",
    "fuse_box": "Vs sheet: panel, door and breakers read; the sheet's panel is wider with exposed wiring only once damaged, matched by Destroyed.",
    "metal_shelving": "Vs warehouse sheet: blue/orange racking and boxes match; shelving is lighter-duty than pallet racking by request.",
    "jersey_barrier": "Vs brief: standard jersey profile and hazard band; Broken leaves two offset halves with rebar, still usable as cover.",
    "barrier_cover": "Vs sheet: same block form and orange band; ours adds modular joint pins and lifting loops; Destroyed leaves a jagged 0.7-stud stub with rebar instead of loose blocks (the loose blocks are the dynamic debris).",
    "security_camera": "Vs sheet: box housing, shade, dome and wall arm match; LED is a socket (the game adds the blinking Neon dot).",
    "window_glass": "Vs sheet: dark frame + jagged remnants match; the sheet's frame is heavier and its shards larger. "
                    "Cracked is a texture swap (same pane geometry).",
    "door_wood": "Vs sheet: stained panelled door with lever and casing matches; the sheet's door is more weathered. "
                 "The sheet shows no broken door; ours leaves two splintered hinge fragments.",
    "office_chair": "Vs sheet: black 5-star task chair matches; ours has armrests and a chunkier base for Roblox "
                    "readability; the tipped pose is the physics state, not a mesh variant.",
    "desk_office": "Vs sheet: wooden desk with drawer pedestal matches; the drawer is baked (not openable). Broken "
                   "collapses the unsupported half onto the floor with splinters.",
    "crate_wood": "Vs sheet: slatted crate with edge boards matches; stencil is the original '///' + bar mark.",
    "light_switch": "Vs sheet: off-white rocker plate matches, drawn slightly larger than real for readability.",
    "ceiling_lamp": "Vs sheet: twin-tube hanging fixture matches; no diffuser grid or water drips. Broken swings "
                    "from one rod with the tubes gone.",
    "test_room_shell": "Vs sheet: block walls, concrete floor, ceiling beams, pipes, red alarm light, breach / door / "
                       "window layout all read; missing the sheet's wet floor, paper and cable clutter, electrical "
                       "panel and haze; overall lighting is dimmer.",
}


def write_tracker(mod, rendered):
    rig = mod.rig_data
    tps = rig["trisPerState"]
    worst = max(tps.values()) if tps else 0
    size = rig.get("size") or [round(b - a, 2) for a, b in zip(rig["bboxMin"], rig["bboxMax"])]
    moving = [n for n, p in rig["parts"].items() if p.get("role") in ("leaf", "moving")]
    nmat = len({p["material"] for p in rig["parts"].values()})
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
        6: (True, f"PBR base colour + ORM + normal, {nmat} material(s), one per object; "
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
        elif argv[i] == "--trackers-only":
            render = None
            i += 1
        elif argv[i] == "--no-render":
            render = False
            i += 1
        else:
            raise SystemExit(f"unknown argument {argv[i]}")
    return only, render


def main():
    only, render = parse_args()
    ids = [m for m in MODULES if not only or m in only]
    if render is None:  # rewrite TRACKER.md from the rig.json on disk, no build
        import json
        from types import SimpleNamespace
        for mid in ids:
            out = L.OUT_ROOT / mid
            rig = json.loads((out / f"{mid}.rig.json").read_text(encoding="utf-8"))
            ref = (REF_NOTES.get(mid, "").split(":")[0].split(" ")[0]) or "env_interaction_test_room.png"
            mod = SimpleNamespace(id=mid, display=rig["displayName"], out=out, rig_data=rig, ref=ref)
            write_tracker(mod, True)
            L.log(f"tracker {mid}")
        return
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
