# Operator Inspection Bay (inspection_bay)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_stations.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted the graphite panels, chevrons and orange trim from the command workstation. Cyan lighting matches the existing HQ set. |
| 2 | Blockout | lane | ☑ | 7.53 × 7.18 × 8.06 studs. Floor origin, −Y front. R15 clearance in view 05. |
| 3 | Geometry | lane | ☑ | Rear light frame with an independent circular Turntable. |
| 4 | Surface details | lane | ☑ | Radial deck marks, segmented ring, height ticks and a BLACKLINE decal. |
| 5 | UV mapping | lane | ☑ | Checked exported UVs in [0,1]. Panel swatches tile across shared surfaces. Dedicated labels read from the front. |
| 6 | Materials | lane | ☑ | Packed 1024² colour, ORM and normal maps. Glow uses a separate emissive material. |
| 7 | Optimisation | lane | ☑ | 2,134 triangles and three parts. Five collision boxes. Re-import verified names, bounds, pivots and textures. |
| 8 | Animation preparation | lane | ☑ | Eight-second loop at 30 fps about local Z. Verified frames 1–241. View 06 shows an R15 proxy at AvatarFeet with the disk turned 51 degrees. |
| 9 | Blender render | lane | ☑ | Inspected six CPU Cycles views at 1280 × 720 with 48 samples, adaptive sampling and denoising. |
| 10 | Roblox import | main | ☐ | Check size, origin, glow and collision after import. |
| 11 | Shop / loadout integration | main | ☐ | Place the preview avatar on AvatarFeet, rotate it with the deck and connect PromptInspect and CameraInspect. |
| 12 | Gameplay testing | main | ☐ | Verify prompt range, movement and interaction in multiplayer and on mobile. |
