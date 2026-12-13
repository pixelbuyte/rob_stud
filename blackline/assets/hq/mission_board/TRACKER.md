# Operations Board (mission_board)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_hq_displays.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted graphite cladding, orange trim, cyan edge lights and the chevron from the workstation reference. One upright display replaces the desk layout. |
| 2 | Blockout | lane | ☑ | 10.6 × 2.6 × 7.38 studs. Floor origin, front along −Y. See the R15 proxy at the prompt in render 06. |
| 3 | Geometry | lane | ☑ | Body, Glow and a separate 8 × 4 Screen_Ops quad. |
| 4 | Surface details | lane | ☑ | Orange corner collars, inset lights, fasteners, panel vents and a baked BLACKLINE plate. |
| 5 | UV mapping | lane | ☑ | Verified all exported UV coordinates fall in [0,1]. The HQ atlas reuses surface swatches across panels. Dedicated label regions read correctly in the front view. |
| 6 | Materials | lane | ☑ | 1024² colour, ORM and normal maps plus cyan Glow. The 1024 × 512 standby graphic is static. |
| 7 | Optimisation | lane | ☑ | 1,366 triangles. Blender re-import verified the part names, counts, bounds, origins and materials. Three collision boxes in the rig. |
| 8 | Animation preparation | lane | ☑ | Static fixture. PromptOps and CameraOps checked in views 05–06. Screen_Ops is front-facing with full UV coverage. |
| 9 | Blender render | lane | ☑ | Inspected six Cycles CPU views at 1280 × 720, 48 samples with adaptive sampling and denoising. Hero, front, side, top, screen and clearance. |
| 10 | Roblox import | main | ☐ | Pending Studio import, scale and collision checks. |
| 11 | Shop / loadout integration | main | ☐ | Connect the prompt and replace the standby screen with mission data. |
| 12 | Gameplay testing | main | ☐ | Check approach, interaction and visibility with two players and on mobile. |
