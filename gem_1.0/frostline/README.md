# MAP 03 FROSTLINE: procedural Blender rebuild for Roblox

A snowy research compound rebuilt from the "MAP 03 FROSTLINE: Production Reference Sheet" as a reusable modular kit
plus an assembled map. Every mesh, texture, light and camera comes from the Python scripts in `scripts/`. Rerunning
them rebuilds everything from scratch.

## Run

```powershell
& "C:\Program Files\Blender Foundation\Blender 5.2\blender.exe" --background --python-exit-code 1 --python gem_1.0\frostline\scripts\build_frostline.py -- --renders kit,iso,top,ext,garage,interior,eye --samples 64
```

| Flag | Effect |
|---|---|
| `--renders a,b,...` | QC shots to render: `kit iso top ext garage interior eye` (none = no renders) |
| `--samples N` | EEVEE samples (24 for drafts, 64 for finals) |
| `--scale F` | Resolution scale (0.5 for drafts) |
| `--no-export` | Skip the GLB export (~2 min) |
| `--no-save` | Don't write `blend/frostline.blend` |
| `--kit-only` | Build the kit and render `qc_kit.png` only |

**Final renders: use `bash scripts/render_all.sh 48 1.0`.** It renders each QC shot in its own Blender process,
checks every frame (a blank or flat frame fails), retries up to 3 times (the 3rd attempt in `--safe` mode, which turns
off EEVEE ray tracing), then exports and saves in a render-free run and rebuilds the comparison sheets. Why: this
machine's integrated AMD Radeon (512 MB VRAM) OpenGL driver (`atio6axx.dll`) lost its context partway through a long
7-shot run. That produced black or flat grey frames and then an EXCEPTION_ACCESS_VIOLATION. Per-shot logs are in `renders/logs/`.

A single all-in-one run takes about 10 minutes on this machine: 10 s for the kit, about 40 s for the map, about 30 s per draft render
and about 2 min for the export. Side-by-side sheets: `blender --background --factory-startup --python scripts/make_compare.py`
writes `renders/compare_<shot>.png`, with the reference panel on the left and the render on the right.

Note: the script never calls `read_factory_settings`, because that wipes user add-ons. It empties the startup scene in-process.
On quit, the user's blender_mcp add-on prints harmless unregister tracebacks.

## Layout

| Path | What |
|---|---|
| `scripts/build_frostline.py` | Entry point. Stages: textures → kit → map → lighting/cameras → renders → export → save |
| `scripts/fl_lib.py` | bmesh builder (`MB`): boxes with bevels, cylinders, spheres, sweeps, heightfields, snow "pillows", text; box UVs |
| `scripts/fl_materials.py` | Palette and numpy texture synthesis → `textures/T_<Role>.png`; one Principled material per role |
| `scripts/fl_kit.py` | 94 kit modules (walls, windows, doors, roll-ups, parapets, stairs, railings, pipes, ducts, tanks, towers, dishes, lights, signs, props, containers, snowcat, fences, interior furniture, pines, rocks, drifts, icicles) with collision boxes |
| `scripts/fl_assemble.py` | Map: terrain (12 chunks), roads, 8 buildings + link corridor + terrace deck, research-room interior, props, fence, trees, drifts, backdrop mountains. Records every kit placement |
| `scripts/fl_render.py`, `fl_shots.py` | EEVEE settings, sky, sun, render-only distance fog, the QC cameras |
| `scripts/fl_export.py` | GLB export (see `docs/ROBLOX_IMPORT.md`) |
| `scripts/make_compare.py` | Reference-vs-render sheets |
| `blend/frostline.blend` | Editable scene (kit library collection + assembled map using linked duplicates) |
| `exports/` | `kit/*.glb`, `unique/*.glb`, `groups/*.glb`, `manifest.json`, `roblox/FrostlinePlacements.luau` |
| `roblox/FrostlinePlacer.server.luau` | Studio script that assembles the map from the imported kit |
| `textures/` | Baked 512 px tileable albedo PNGs (shared by the renders and the GLBs) |
| `docs/design_breakdown.md` | Art-direction spec (Fable): building types, module sizes, palette, layout, snow, lighting |
| `docs/critique_round*.md` | Fable critique rounds; what was fixed is logged below |
| `docs/MATERIALS.md`, `docs/ROBLOX_IMPORT.md` | Material documentation and Roblox import steps |
| `reference/` | The sheet plus zoomed captures of each panel from the full-res original |

## Conventions

- 1 Blender unit = 1 stud, Z up, X east, Y north. The compound centre is at the origin, roads are at Z 0 and ground snow is at about Z 0.5.
- Kit modules have their origin at the bottom centre and their front toward −Y. A wall is 8 × 12 × 1, a garage wall is 16 × 14,
  doors are 4 × 7.5, a storey is 12 and plinths are 4 high.
- One material per mesh in exports, named `<Module>_<Role>`. Collision meshes are named `<Module>_Collision`.
- Buildings are built only from linked duplicates of kit modules; mesh data is shared. The unique meshes are the terrain,
  roads, roofs and snow caps, plinths, the terrace deck, the interior shell and the backdrop.

## QC rounds

Renders are in `renders/` (`qc_*.png`, `compare_*.png`). The Fable art-director critiques are in `docs/critique_round*.md`.

**Round 1 → fixes applied**
- Walls read as glass curtain wall. Panels are now matte and desaturated, with lighter pilasters, and the fine rib/plaid texture is gone.
- Lighting was too dark and contrasty. The sun moved to az 205 / el 32 with a softer angle, and the world and exposure were raised.
- Separate plinths made a broken frontage. A and B are now joined by a deck into one north terrace, with railing, crates and a hazard edge.
- A was a tall glass cube. Its upper storey is set back 8 studs with a railed terrace, and both storeys have fewer windows.
- Snow was thin and faceted. Roof caps went from 1.7 to 2.3, snow normals are smoothed, and icicles are 0.6–1.5 and made of ice.
- Pine snow shelves cover 86% instead of 62%, and the E/W tree rims are denser.
- Lit windows were blown out. Emission dropped from 4 to 1.6, the colour is #F2A04C, and only about 25% of windows are lit.
- Yellow chips were reduced to under 10%, and road paint uses a worn `Paint` role.
- The road is desaturated with thin-snow overlay patches, and the windrows are stronger.
- Rock/snow on the cliff and mountain used a smoothed slope mask (no checkerboard), and a north ridge was added.
- Interior: 3 warm ceiling panels, a dark wainscot, dark beams, an L-shaped console arc, a clear big window, and a less orange floor.
- New cameras per the critique table. Transparent backdrops for the iso and kit renders, and the top view uses a high sun so it reads as a plan.
- Fixed drifts poking into the interior, drifts blocking the garage roll-ups, and the kit showcase leaking into map renders.

**Round 2 → fixes applied**
- Walls looked like clapboard. The anisotropic noise axes in the texture generator were swapped; fixed for panels, wood grain, bark and brushed metal.
- The value range had collapsed. Sun 4.5 with angle 4, world 0.9, exposure −0.2, panels #5A7488, pilasters #44596D.
- Roof snow gained 3–5 soft mounds per roof.
- Yellow changed to #C9A93A. The accent insert is smaller, and the yellow box on the lamp posts was removed.
- The solid olive boxes in front of the roll-ups became painted outlines.
- Pines: the white ball tips are replaced with a cone tip, foliage is #2B4248, and more L pines frame the garage.
- Crates, barrels and a metal crate were moved out of the ring road's north leg. The FROSTLINE sign is now mounted on A's upper façade.
- Road #7F8FA3 with no tread lines. The lattice tower has thicker members. Crates are #7A5A45.
- Interior: exposure −0.6, warm floor #654B44, no yellow/white clutter, and beam-coloured light frames.
- Iso ortho scale 330 on a #B9C1CB backdrop. The kit view adds two assembled open-top shells plus a stair and a railing.
