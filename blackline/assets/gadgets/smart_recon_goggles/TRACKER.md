# Smart Recon Goggles (`smart_recon_goggles`): asset tracker

Reference: user-supplied Photo 1, BLACKLINE Smart Recon Goggles · Lane: gear · Budget: 5,000 tris (self-selected upper limit based on the Recon Drone; no separate wearable budget is defined)

| # | Step | Owner | Status | Notes / evidence |
|---|---|---|---|---|
| 1 | Reference analysed | lane | ☑ | Continuous navy visor, raised graphite bridge, cyan traces, red triple slash, red temple dials, segmented dark band. |
| 2 | Blockout | lane | ☑ | 2.374 × 1.624 × 0.679 studs. Static wearable with Head socket and two side carry sockets. |
| 3 | Geometry | lane | ☑ | Layered silhouette, separate hard shell and perimeter light geometry. Body + Glow. |
| 4 | Surface details | lane | ☑ | Applied bevels on export, engraved-style vent panels, stepped temple caps and screw details. |
| 5 | UV mapping | lane | ☐ | Automatic atlas, 344 charts at 196 px/stud. Full overlap audit pending. |
| 6 | Materials | lane | ☑ | Standard skin and 1,024 px base colour, metal/rough and normal maps. Cyan Neon as one part, red accents painted. |
| 7 | Optimisation | lane | ☐ | 3,064 evaluated triangles across two parts. Intersections between decorative shells and partially hidden faces remain. |
| 8 | Animation preparation | lane | ☐ | Grip at origin, Support at (1.82, 0, 0). Head at (0.91, 0.12, 0). FaceFront at (0.91, −0.38, 0). No moving parts. Static head-fit shot substitutes for movement check. |
| 9 | Blender render | lane | ☐ | Inspected hero and side. CPU Cycles, 1280 × 720, adaptive sampling up to 48 with denoising. Top and proxy shots awaiting review. |
| 10 | Roblox import | main | ☐ | Test fit on avatar head variants and verify alignment against the FaceFront socket. |
| 11 | Shop / loadout integration | main | ☐ | Pending main session. |
| 12 | Gameplay testing | main | ☐ | Verify remote visibility, removal and first-person clearance. |

The GLB was exported from the saved Blender source and re-imported into an empty scene. Verified Body + Glow at 3,064 triangles, three packed images, matching part pivots and bounds. The visor is a tinted opaque surface. Compared to Photo 1, the side modules are squarer, the lens is flatter and the red accents are painted rather than independently lit.

The build entry is `blackline/blender/gear/gear_smart_recon.py`. It reuses the existing project gear library and gemkit. Set `BLACKLINE_GEAR_ROOT` to a full checkout if building from a sparse checkout.

