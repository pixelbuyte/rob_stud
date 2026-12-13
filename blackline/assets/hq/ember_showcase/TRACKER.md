# Ember Island Showcase (ember_showcase)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_stations.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted the graphite panels, chevrons and orange trim from the command workstation. Amber light replaces cyan to echo volcanic rock. |
| 2 | Blockout | lane | ☑ | 10.14 × 4.18 × 7.71 studs. Floor origin, −Y front. R15 clearance in view 05. |
| 3 | Geometry | lane | ☑ | Three removable display meshes on basalt plinths and a separate panoramic light box. |
| 4 | Surface details | lane | ☑ | Faceted lava cone, crystal clusters, amber light strips and custom volcanic sunset. |
| 5 | UV mapping | lane | ☑ | Checked exported UVs in [0,1]. Panel swatches tile across shared surfaces. Dedicated labels read from the front. |
| 6 | Materials | lane | ☑ | Packed 1024² colour, ORM and normal maps. Glow uses a separate emissive material. The screen uses a 1024 × 512 embedded image. |
| 7 | Optimisation | lane | ☑ | 1,934 triangles and six parts. Four collision boxes. Re-import verified names, bounds, pivots and textures. |
| 8 | Animation preparation | lane | ☑ | Static display. Verified each piece against its socket, radius and height. View 06 shows all three plinths empty. |
| 9 | Blender render | lane | ☑ | Inspected six CPU Cycles views at 1280 × 720 with 48 samples, adaptive sampling and denoising. |
| 10 | Roblox import | main | ☐ | Check size, origin, glow and collision after import. |
| 11 | Shop / loadout integration | main | ☐ | Connect PromptFeatured to the shop and swap each Display mesh for inventory at its matching Item socket. |
| 12 | Gameplay testing | main | ☐ | Verify prompt range, movement and interaction in multiplayer and on mobile. |
