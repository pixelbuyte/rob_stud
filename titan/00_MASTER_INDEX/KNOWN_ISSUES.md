# KNOWN ISSUES / OPEN QUESTIONS

| Id | Issue | Impact | How to resolve | Owner |
|---|---|---|---|---|
| KI-001 | Importer axis: BLACKLINE contract says Blender (x,y,z) -> Roblox (-x,z,y) (a 180 degree turn); gem docs say (x,z,-y). PoC wall was symmetric (S01 inconclusive). | Every placed asset could face backwards | **S01b:** import `19_EXPORTS/poc/TITAN_AxisProbe.glb`; predictions in the script header (red post X = -6.43 under the contract, +6.43 naive) | main session (Studio) |
| KI-002 | **RESOLVED 2026-12-01 (S01):** studs-in-GLB import 1:1; 3.57 studs/m confirmed | — | D-016 | — |
| KI-003 | **Mostly resolved (S02):** zero drift standing/aiming to 19,726 studs. Open: scoped fast turns and moving vehicles far from origin | Vehicles / ADS feel at the edges | Re-test when vehicles exist | main session |
| KI-004 | Voxel terrain over 64 km2 may exceed the 100 MB place cap | Terrain approach | S03/S04 measurements (D-015) | main session |
| KI-005 | SLIM requires a published place with Team Create to test | Far-LOD plan | S11 | main session |
| KI-006 | Terrain field is a v0 blockout (IDW + noise); small terraces at district edges, escarpment softer than 170 m in places | Visual only at blockout | Refine in Blender phase 2 (cliff meshes on TF_ASHFALL_ESCARPMENT) | builder |
| KI-007 | AI image #1 (illustrated master map) has wrong labels; #3/#4/#7/#25 show towers resembling real landmarks | Misleading if used for names / shapes | Use TITAN_WORLD_MASTER_LABELLED_001 / CODE_001 for names; model original silhouettes | all |
| KI-008 | glTF extras: **RESOLVED (S01) - dropped on import.** Metadata comes from placement JSON / tagging (D-016). Draco support still unverified (kept off) | — | — | — |
| KI-011 | Blender: objects created via the data API are missing from `view_layer.objects` until `view_layer.update()`; selection-based glTF export then writes an empty file with no error | Silent empty exports | Call `view_layer.update()` and assert the selection count before export (done in `poc_axis_probe_export.py`) | builder |
| KI-009 | `03_GAME_ANALYSIS`: Fortnite, GTA V, Tarkov, Hell Let Loose, Wildlands map sizes not sourced; three official pages known only from search excerpts | Research completeness | Re-fetch before quoting | research |
| KI-010 | Roblox Terms of Use / licence over uploaded content not read directly (bot wall) | Asset licensing | Owner reads the Terms before launch | owner |
