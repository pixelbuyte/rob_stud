# BUILD LOG (append-only; exact commands and real results)

## 2026-12-01 Project Titan session
- `py 05_WORLD_DATA/tools/bootstrap_world_data.py` -> 9 canonical files; A-tier quota total 318.
- `py 05_WORLD_DATA/tools/bootstrap_registries.py` -> 8 registries; 356 assets, 77 interactions, 82 materials, 0 unresolved material references.
- `py 05_WORLD_DATA/tools/derive_world.py` run 1 -> 12/15 PASS (6 landmarks outside their districts, causeway in sea, dam east abutment 284.8 m). Data fixed: D11/D29 rects, Sunreach pier position, causeway + canal lock as connector landmarks, mine adit position, abutment anchors.
- derive run 2 -> 15/15 PASS (126 s). Terrain v0.2 (smooth district blending + ridged highland noise) -> 15/15 PASS (115 s); heightmap -40..1256 m.
- `py draw_maps.py` -> 9 SVG + PNG (Edge headless). `py label_satellite.py` -> labelled master map. `py gen_docs.py` -> district breakdown, design registry, visual index, source register (272 rows), file manifest.
- Blender (research subagent): headless run of `08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py` -> run 1 failed (bug in its validation code, exit code 1); run 2 OK: 44 tris, 3,620-byte GLB, 14.28 x 11.424 x 0.714 studs, 0 non-manifold edges, 0 n-gons.
- Main session ran Studio S01/S02 (`16_TESTING/STUDIO_RESULTS_S01_S02.md`): scale 1:1 PASS, extras lost, root = scene name, orientation undetermined; precision PASS to 19,726 studs. Committed titan/ as `0c708d7`.
- `blender --background --factory-startup --python-exit-code 1 --python 08_BLENDER_SCRIPTS/poc/poc_axis_probe_export.py`: run 1 exit 1 (`KeyError: 'nodes'`: empty GLB because data-API objects were not in view_layer.objects); run 2 exit 1 (added selection guard, confirmed 0 selected); run 3 exit 0 after `view_layer.update()`: `19_EXPORTS/poc/TITAN_AxisProbe.glb`, 5,596 B, scenes ["TITAN_AxisProbe"], nodes PROBE_ARROW_MINUS_Y / PROBE_BASE / PROBE_NUB_PLUS_Y / PROBE_POST_PLUS_X, 44 tris total. (Blender also printed harmless "Failed to remove ... charset_normalizer" lines from the user extensions folder.)
- Main session S01b: probe matches contract (-x, z, y) exactly (red post X -6.43, arrow tip Z -5.00, nub +4.28/+4.28). Committed `a26c4a0`.
- Added `titan_world.roblox_yaw/roblox_pivot/self_test_orientation`; `py -c "import titan_world as tw; tw.self_test_orientation()"` -> 5.55e-16; probe check: red post at facing 180 -> (6.426, 6.069, 0) east; north-facing front tip -> Z -4.998 (north). Decision D-017.
- Higgsfield: 35 generations (10 x nano_banana_pro 2k, 25 x seedream_5_0_flash 2k), balance 225.22 -> 192.72 (32.50 credits).
