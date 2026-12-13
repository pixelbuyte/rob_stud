# Crafting Workshop (craft_station)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_stations.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted the graphite panels, chevrons and orange trim from the command workstation. Cyan lighting matches the existing HQ set. |
| 2 | Blockout | lane | ☑ | 9.22 × 3.873 × 7.38 studs. Floor origin, −Y front. R15 clearance in view 05. |
| 3 | Geometry | lane | ☑ | Twin storage banks, stock, spool rack, central work mat, Dial and Screen_Craft. |
| 4 | Surface details | lane | ☑ | Orange edging, cyan task light, sample swatches and a replaceable recipe graphic. |
| 5 | UV mapping | lane | ☑ | Checked exported UVs in [0,1]. Panel swatches tile across shared surfaces. Dedicated labels read from the front. |
| 6 | Materials | lane | ☑ | Packed 1024² colour, ORM and normal maps. Glow uses a separate emissive material. The screen uses a 1024 × 512 embedded image. |
| 7 | Optimisation | lane | ☑ | 2,194 triangles and four parts. Five collision boxes. Re-import verified names, bounds, pivots and textures. |
| 8 | Animation preparation | lane | ☑ | Dial has a one-second preview action at 30 fps. View 06 shows the 95 degree selection on frame 9. CameraCraft and PreviewItem mark the working area. |
| 9 | Blender render | lane | ☑ | Inspected six CPU Cycles views at 1280 × 720 with 48 samples, adaptive sampling and denoising. |
| 10 | Roblox import | main | ☐ | Check size, origin, glow and collision after import. |
| 11 | Shop / loadout integration | main | ☐ | Connect PromptCraft, inventory, recipes and item previews. Screen artwork is static. |
| 12 | Gameplay testing | main | ☐ | Verify prompt range, movement and interaction in multiplayer and on mobile. |
