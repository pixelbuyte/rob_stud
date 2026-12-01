# NEXT ACTIONS (in order)

1. **Main session (Studio), S01b:** import `titan/19_EXPORTS/poc/TITAN_AxisProbe.glb` with the GemMap preset and report
   where the red post (+X), blue arrow tip (-Y, front) and green nub (+Y, -X side) land. Predictions are in the header of
   `08_BLENDER_SCRIPTS/poc/poc_axis_probe_export.py` (contract `(-x, z, y)`: red post at X = -6.43, arrow tip at
   Z = -5.00; naive `(x, z, -y)`: X = +6.43, Z = +5.00). Closes KI-001 and fixes `IMPORT_TURN` for the placer.
   (S01 scale/pivot/extras/name and S02 precision are done: `16_TESTING/STUDIO_RESULTS_S01_S02.md`, D-016.)
2. **Builder:** start Milestone C with `18_GEMINI_HANDOFF/GEMINI_MASTER_PROMPT.md` +
   `milestone_prompts/M_C_VALIDATION_DISTRICT.md`: `00_initialize_project.py`, `01_validate_environment.py`, then
   KIT_MASONRY_OLD. Exports set `scene.name = <ASSET_ID>`, no glTF extras (metadata via placement JSON).
3. **Main session:** decide the TITAN place + Rojo container for TITAN data modules (D-013); plan session locking.
4. **Images (budget left 17.5 of 50):** hold until Blender blockout renders exist.
5. **Git:** for any new large PNG, also write a 2048 px JPG copy to a `_git/` subfolder next to it; add `!path` lines
   to `.gitignore` only for small PNGs that must be tracked; tell the main session when a batch is ready to commit.
6. **Research follow-ups:** KI-009 re-fetches; Expanded Terrain client status.
