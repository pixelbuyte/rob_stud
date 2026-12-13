# Training Entrance (training_gate)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_stations.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted the graphite panels, chevrons and orange trim from the command workstation. Cyan lighting matches the existing HQ set. |
| 2 | Blockout | lane | ☑ | 11.96 × 2.94 × 9.705 studs. Floor origin, −Y front. R15 clearance in view 05. |
| 3 | Geometry | lane | ☑ | Armoured portal with two piers, overhead brace and open floor. |
| 4 | Surface details | lane | ☑ | Widened 01 plates, vent slats, cyan strips and raised orange chevrons. |
| 5 | UV mapping | lane | ☑ | Checked exported UVs in [0,1]. Panel swatches tile across shared surfaces. Dedicated labels read from the front. |
| 6 | Materials | lane | ☑ | Packed 1024² colour, ORM and normal maps. Glow uses a separate emissive material. |
| 7 | Optimisation | lane | ☑ | 1,240 triangles and two parts. Three collision boxes leave a 7.64 × 7.02 stud passage. Re-import verified names, bounds, pivots and textures. |
| 8 | Animation preparation | lane | ☑ | Static fixture. Entry, Exit and PromptTraining. View 05 shows two staggered avatars under the lintel and one at the prompt. |
| 9 | Blender render | lane | ☑ | Inspected five CPU Cycles views at 1280 × 720 with 48 samples, adaptive sampling and denoising. |
| 10 | Roblox import | main | ☐ | Check size, origin, glow and collision after import. |
| 11 | Shop / loadout integration | main | ☐ | Connect the training destination and menu. |
| 12 | Gameplay testing | main | ☐ | Verify prompt range, movement and interaction in multiplayer and on mobile. |
