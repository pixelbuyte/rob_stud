# Honours Gallery (trophy_gallery)

Reference: `docs/blackline/reference/command_workstation.png` · Lane: HQ · Budget: 3,000 triangles

Generator: `blackline/blender/hq/build_hq_displays.py` · Blender 5.2.5 LTS

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Adapted graphite cladding, orange trim, cyan edge lights and the chevron from the workstation reference. Raised centre bays frame the two tallest prizes. |
| 2 | Blockout | lane | ☑ | 10.6 × 2.6 × 7.38 studs. Floor origin, front along −Y. See the R15 proxy at the prompt in render 06. |
| 3 | Geometry | lane | ☑ | Body and Glow. Four stepped bays. Award meshes are external. |
| 4 | Surface details | lane | ☑ | Chamfered ledges, chevrons, individual tier plates and recessed lighting. |
| 5 | UV mapping | lane | ☑ | Verified all exported UV coordinates fall in [0,1]. The HQ atlas reuses surface swatches across panels. Dedicated label regions read correctly in the front view. |
| 6 | Materials | lane | ☑ | 1024² colour, ORM and normal maps plus cyan Glow. The display uses the original trophy materials in previews only. |
| 7 | Optimisation | lane | ☑ | 1,804 triangles. Blender re-import verified the part names, counts, bounds, origins and materials. Three collision boxes in the rig. |
| 8 | Animation preparation | lane | ☑ | Static fixture. Loaded the original four trophy projects for views 01–06. All four sets of vertices fit their assigned slots. PromptHonours checked in view 06. |
| 9 | Blender render | lane | ☑ | Inspected six Cycles CPU views at 1280 × 720, 48 samples with adaptive sampling and denoising. Hero, front, side, top, slot fit and clearance. |
| 10 | Roblox import | main | ☐ | Pending Studio import, scale and collision checks. |
| 11 | Shop / loadout integration | main | ☐ | Place earned awards at Slot_bronze, Slot_gold, Slot_season01 and Slot_silver. |
| 12 | Gameplay testing | main | ☐ | Check approach, interaction and visibility with two players and on mobile. |
