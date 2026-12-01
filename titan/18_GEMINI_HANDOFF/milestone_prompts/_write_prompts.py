"""Writes the milestone task prompts M_A..M_I (kept for provenance; edit the .md files directly afterwards)."""
import os

HERE = os.path.dirname(os.path.abspath(__file__))
M = [
    ("M_A_RESEARCH_FOUNDATION", "Milestone A - Research foundation", "DONE 2026-12-01. Re-open only to extend research.",
     "Keep the research library current: Roblox large-world constraints, BLACKLINE reuse audit, game lessons, Blender pipeline, legal assets.",
     ["01_RESEARCH/*.md", "03_GAME_ANALYSIS/GAME_WORLD_DESIGN_LESSONS.md", "02_SOURCE_LIBRARY/SOURCE_REGISTER.csv", "01_RESEARCH/RESEARCH_COVERAGE_MATRIX.md"],
     "Each new finding: claim, source id, reliability class, date, software version, relevance. Add rows to sources_*.csv, then run gen_docs.py.",
     "Web research; no Blender.", "Updated research docs and register rows.",
     "Every claim has a source id; contradictions listed; coverage matrix updated.",
     "Open questions in the matrix answered or moved to KNOWN_ISSUES / Studio tests.",
     "Sites that block automated fetches: record as Unverified, never guess."),
    ("M_B_WORLD_BLUEPRINT", "Milestone B - World blueprint", "DONE 2026-12-01 (data v1.0, code maps, 35 images).",
     "Maintain the locked geography; extend datasets (generated building placements per chunk) without moving anything.",
     ["05_WORLD_DATA/*.json", "05_WORLD_DATA/tools/*.py", "06_VISUAL_REFERENCES/**"],
     "Edit JSON only with a DECISIONS entry; run derive_world.py, draw_maps.py, gen_docs.py; validation_report must be all PASS.",
     "Host Python 3.14 (py launcher) or Blender's Python; titan_lib is stdlib only.", "Regenerated derived files and maps.",
     "derived/validation_report.json all PASS; maps regenerated.", "Data and maps consistent; no unresolved references.",
     "derive_world.py takes about 2 minutes (pure Python): run it in the background."),
    ("M_C_VALIDATION_DISTRICT", "Milestone C - Technical prototype: VD-01 Clock Hall Quarter", "NEXT",
     "Build VD-01 (400 x 400 m of Old Town, chunks CH_C06_R08 + CH_C06_R09) end to end in Blender, export it, and hand it to the main session for Studio tests S01-S13.",
     ["16_TESTING/VALIDATION_DISTRICT_SPEC.md", "05_WORLD_DATA/districts/VD01_clock_hall_quarter.json",
      "05_WORLD_DATA/world_config.json, terrain_config.json, water_config.json, transportation_network.json, underground_network.json",
      "05_WORLD_DATA/building_catalog.json, interior_catalog.json, asset_registry.json, material_registry.json, interaction_registry.json",
      "05_WORLD_DATA/collision_config.json, lod_config.json, export_config.json",
      "08_BLENDER_SCRIPTS/poc/poc_modular_wall_export.py (conventions that already worked)",
      "06_VISUAL_REFERENCES/03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001.png, 12_MODULAR_ASSETS/TITAN_ASSET_OLDTOWN_KIT_PRODUCTION_001.png, 07_FLOOR_PLANS/TITAN_ROWHOUSE_SECTION_001.png"],
     "Terrain: 125 m tiles at 4 m spacing sampled from titan_world.terrain(); river ribbon and 3 m quay walls; streets per street_grids "
     "D03 (55 x 40 m blocks, rotated 12 deg, LANE 4.5 m) plus A3 (COL); KIT_MASONRY_OLD modules (WALL 1/2/4 m, WINDOW 2/4 m, DOOR 2 m, "
     "corners, shopfront, floors, roofs) with one trim-sheet material and 0.02 m bevels; buildings VD_B01-B22 by the assembler; heroes "
     "Clock Hall (34 x 24 m, 45 m tower), Old Stone Bridge (3 arches, 70 m), Quay Market (90 x 18 m); interiors for tier A from "
     "interior_catalog; MS_OLD_TOWN station at -16 m with 2 exits; UG_OLDTOWN_DRAIN 3 x 3 m; interaction pivots and sockets for the "
     "VD-01 list; collision proxy dimensions; LOD1 ratio 0.45 and LOD2 0.12; budgets T4_urban.",
     "Write and run scripts 00, 01, 02 (VD-01 tiles only), 03, 05, 07, 08, 09 (station + drain), 14, 16, 17, 19, 20, 21 for these two "
     "chunks. Every script: argparse --chunks, seed from sub_seed, owned collections only, raise on validation failure.",
     "09_BLENDER_PROJECTS/kits/KIT_MASONRY_OLD.blend; 09_BLENDER_PROJECTS/chunks/CH_C06_R08.blend and CH_C06_R09.blend; 19_EXPORTS/VD01/*.glb "
     "(studs); 05_WORLD_DATA/generated/placements_CH_C06_R08.json and _R09.json; 16_TESTING/reports/validate_*.json; renders "
     "06_VISUAL_REFERENCES/20_BLENDER_BLUEPRINTS/TITAN_D03_VD01_*_RENDER_*.png from fixed cameras (aerial SE, square eye level, lane eye "
     "level, river from the bridge, station platform, section through VD_B01); BUILD_LOG entries.",
     "19_validate_world.py PASS on both chunks; every tier-A room reachable (voxel flood fill); tris per 125 m cell <= 110k; every GLB "
     "<= 20k tris with 1 material and re-import bounds equal to x3.57; placements reference only exported asset ids; renders exist "
     "for the camera list.",
     "All outputs exist and validate; submission written per REVIEW_PROTOCOL.md; main session messaged with the paths to run S01-S13.",
     "Booleans create n-gons: build openings by construction. Terrain seams: sample exact world coordinates. River z-fighting: carve "
     "terrain 0.3 m below the bank. Oversized GLB: split per module. Exporter TypeError on 5.3 option names: filter the kwargs."),
    ("M_D_PROTOTYPE_DISTRICT", "Milestone D - Complete prototype district", "After C passes S01-S10.",
     "Extend VD-01 to all of D03 Old Town plus the D01 Union Plaza slice (plaza, Titan Spire lobby, Concourse Below entrance, Union "
     "Plaza metro interchange) at shippable quality: 30 tier-A buildings.",
     ["Everything C used", "district_manifest D01/D03/D22", "underground_network UG_CONCOURSE_BELOW", "Studio test results from C (16_TESTING/results/)"],
     "Apply C's measured fixes (axis, scale, budgets). Lighting presets for day/night/rain renders. Destruction states for glass and doors.",
     "Generalise C's scripts to any chunk list; add 06 (bridges), 10 (street trees), 11 (props), 13 (materials), 15 (flags), 18 (render lighting).",
     "Chunks covering D03 and the D01 slice, GLBs, placements, renders (day/night/rain from fixed cameras).",
     "As C, plus visual review against the style guide and district palettes.",
     "Main session confirms the district plays: traversal, interactions, metro, mobile performance within budget.",
     "Scope creep: stay inside the listed districts."),
    ("M_E_MODULAR_LIBRARY", "Milestone E - Modular production library", "Parallel with D, after C.",
     "Build the remaining kit families, furniture, street furniture, road/rail/tunnel kits, vegetation species, static vehicles, "
     "materials and trim sheets from asset_registry priority 1-2.",
     ["05_WORLD_DATA/asset_registry.json", "material_registry.json", "interaction_registry.json",
      "01_RESEARCH/LEGAL_ASSET_RESOURCES.md (CC0 sources only unless approved)"],
     "Per asset row: dims, origin, materials, LOD, collision, interactive parts. CC0 textures (Poly Haven via its API, ambientCG) "
     "allowed; record each in 10_MATERIALS/TEXTURE_SOURCES.csv with its licence.",
     "Asset factories per category, batch export, asset validation.",
     "19_EXPORTS/kits/<family>/*.glb, kit .blends, 07_ASSET_DATABASE/asset_status.json (built / validated / exported / uploaded).",
     "Every asset passes validation; registry status updated.", "Library covers priority 1-2 rows.",
     "Licences: never NC, ND, SA or Editorial."),
    ("M_F_WORLD_BLOCKOUT", "Milestone F - Full-world blockout", "After D's pipeline is stable.",
     "All 256 chunks at blockout detail: terrain tiles, water, roads, bridges, building masses coloured by tier, landmark masses, metro tunnels as boxes.",
     ["All world data"], "Blockout masses only; budgets far below limits; one top-down orthographic render per chunk.",
     "Batch runner over chunk ids with resume; one Blender process per chunk.",
     "256 chunk .blends, blockout GLBs, an orthographic world render to compare with TITAN_WORLD_MASTER_CODE_001.",
     "Overlay check: Blender ortho render vs code master map, max positional error 5 m.",
     "Whole world walkable in blockout in Studio (main session).", "Memory: one chunk per process; purge orphans."),
    ("M_G_DISTRICT_COMPLETION", "Milestone G - Progressive district completion", "Waves by build_priority.",
     "Replace blockout with finished districts in priority order, reaching 120 then 220 tier-A buildings.",
     ["district_manifest.json (priorities, quotas)", "04_TECHNICAL_DOCUMENTATION/DISTRICT_BREAKDOWN.md"],
     "Same as D, per district.", "Same pipeline.", "Per-district outputs, renders and submissions.",
     "Per district: validation PASS and review ACCEPTED.", "Wave targets met.",
     "Variety: enforce the five-axis no-identical-neighbour rule."),
    ("M_H_ROBLOX_INTEGRATION", "Milestone H - Roblox integration (main session leads)", "Runs alongside D-G.",
     "Runtime systems: streaming bootstrap, chunk placer, ElevatorService, Train/CableCar services, swim/dive/wade, traversal, world HUD, weather/time, audio zones, vehicles.",
     ["04_TECHNICAL_DOCUMENTATION/ROBLOX_INTEGRATION_GUIDE.md", "15_GAME_ENGINE/ENGINE_DECISION_AND_RUNTIME_SPLIT.md", "12_INTERACTIONS/INTERACTION_SPEC.md"],
     "The main session owns src/ and Studio; TITAN specifies the data converters and reviews behaviour against the specs.",
     "Luau in the BLACKLINE repo (not in titan/).", "Systems and tests in the main repo.", "Studio tests per system.",
     "Systems pass on VD-01 / Milestone D content.", "Fix the small-arena couplings listed in the audit first."),
    ("M_I_OPTIMIZATION_POLISH", "Milestone I - Optimization and polish", "Continuous; final pass before release.",
     "Hit budgets on all device tiers; visual consistency; usability.",
     ["14_OPTIMIZATION/OPTIMIZATION_AND_STREAMING_BUDGETS.md", "05_WORLD_DATA/lod_config.json", "05_WORLD_DATA/collision_config.json"],
     "Profile per cell; reduce draw items, tris and lights; SLIM coverage; texture sizes.",
     "Budget audit scripts in Blender + Studio profiling (main session).", "Budget reports per chunk.",
     "All cells within tier budgets; P50 frame targets met on test devices.", "Release checklist signed off.",
     "Do not optimise before content is final: only after the G waves."),
]
for mid, title, status, obj, inputs, spec, instr, outs, val, done, trouble in M:
    L = [f"# {title}", "", f"**Status:** {status}", "",
         "Prepend `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md`. Phase dependencies: `05_WORLD_DATA/development_dependencies.json`.", "",
         "## 1. Exact objective", obj, "", "## 2. Required research references and input files"] + [f"- `{i}`" for i in inputs] + [
         "", "## 3. Technical specifications", spec, "", "## 4. Construction instructions / scripts", instr, "",
         "## 5. Relevant API references",
         "Blender 5.2 API https://docs.blender.org/api/5.2/ (bpy.types.Object, bmesh.ops, bpy.ops.export_scene.gltf); quick reference in "
         "`01_RESEARCH/BLENDER_PIPELINE_RESEARCH.md` s.19. Roblox (StreamingEnabled, MeshPart, Model.LevelOfDetail) via "
         "`01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md`.", "",
         "## 6. Expected output files", outs, "", "## 7. Dependencies", "Previous milestone accepted; data validation all PASS.", "",
         "## 8. Quality requirements",
         "Style guide and district palettes; budgets in lod_config.json; naming per BLENDER_CONSTRUCTION_GUIDE s.1; no real-world landmark copies.", "",
         "## 9. Validation tests", val, "", "## 10. Completion criteria", done, "", "## 11. Troubleshooting", trouble, "",
         "## 12. Reporting",
         "BUILD_LOG.md entry with exact commands and outputs; submission per REVIEW_PROTOCOL.md; update PROJECT_STATE, TASK_QUEUE, "
         "COMPLETED_TASKS, KNOWN_ISSUES, NEXT_ACTIONS, CHANGELOG; run gen_docs.py."]
    with open(os.path.join(HERE, mid + ".md"), "w", encoding="utf-8") as f:
        f.write("\n".join(L) + "\n")
print("wrote", len(M))
