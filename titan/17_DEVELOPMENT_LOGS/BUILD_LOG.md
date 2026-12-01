# BUILD LOG (append-only; exact commands and real results)

## 2026-12-01 Project Titan session
- `py 05_WORLD_DATA/tools/bootstrap_world_data.py` -> 9 canonical files; A-tier quota total 318.
- `py 05_WORLD_DATA/tools/bootstrap_registries.py` -> 8 registries; 356 assets, 77 interactions, 82 materials, 0 unresolved material references.
- `py 05_WORLD_DATA/tools/derive_world.py` run 1 -> 12/15 PASS (6 landmarks outside their districts, causeway in sea, dam east abutment 284.8 m). Data fixed: D11/D29 rects, Sunreach pier position, causeway + canal lock as connector landmarks, mine adit position, abutment anchors.
- derive run 2 -> 15/15 PASS (126 s). Terrain v0.2 (smooth district blending + ridged highland noise) -> 15/15 PASS (115 s); heightmap -40..1256 m.
- `py draw_maps.py` -> 9 SVG + PNG (Edge headless). `py label_satellite.py` -> labelled master map. `py gen_docs.py` -> district breakdown, design registry, visual index, source register (272 rows), file manifest.
- Blender (research subagent): headless run of `08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py` -> run 1 failed (bug in its validation code, exit code 1); run 2 OK: 44 tris, 3,620-byte GLB, 14.28 x 11.424 x 0.714 studs, 0 non-manifold edges, 0 n-gons.
- Higgsfield: 35 generations (10 x nano_banana_pro 2k, 25 x seedream_5_0_flash 2k), balance 225.22 -> 192.72 (32.50 credits).
