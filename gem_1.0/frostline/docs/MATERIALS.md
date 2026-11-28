# FROSTLINE material library

One Principled material per role, named `M_<Role>`, each with one 512 px tileable albedo `textures/T_<Role>.png`
(procedurally generated with numpy in `scripts/fl_materials.py`; regenerated every build). Kit meshes use box-projected
UVs at **1 UV unit = 8 studs (64 px per stud)**, so seams, planks and tiles stay the same physical size on every module.
Roads use their own strip UVs (U = distance/8 along the road, V = 0..1 across the 16-stud width) so the tyre tracks follow
the road. Palette sampled from the sheet's swatches by the Fable art pass (`docs/design_breakdown.md`).

| Role | sRGB | Rough | Metal | Texture | Used on |
|---|---|---|---|---|---|
| PanelBlue | #608095 | 0.55 | 0.10 | insulated panel: vertical seams every 4 studs, ribs, streak grime | main walls |
| PanelLight | #94A6B0 | 0.60 | 0.05 | panel | parapets, HVAC, tanks, pods, link corridor |
| PanelNavy | #445871 | 0.50 | 0.15 | panel | doors, octagon hut, generators, metal crates |
| Trim | #2E3A4C | 0.50 | 0.20 | grain | bands, pilasters, corners, frames, housings |
| Accent | #DECC46 | 0.50 | 0.10 | chipped paint | railings, stair stringers, signs, bollards, road paint |
| Hazard | #DECC46 + #24272B | 0.50 | 0.10 | 45° chevron stripes | plinth edges, jambs, apron boxes, treads |
| HazardDark | #1E2228 | 0.60 | 0 | grain | sign lettering, bollard bands |
| Concrete | #868692 | 0.85 | 0 | blotches, pores, 4-stud joints | plinths, roof slabs, saddles, barriers |
| Snow | #E6EBEF | 0.65 | 0 | soft cool variation + sparkle; SSS 0.08 | ground, caps, drifts, pine shelves |
| SnowDirty | #C9D2DA | 0.70 | 0 | snow | vehicle tracks |
| Road | #8E9DB0 | 0.35 | 0 | packed ice with 2 tyre-track pairs, snowy edges | roads |
| Metal | #9AA4AE | 0.35 | 0.90 | brushed | pipes, ducts, towers, posts |
| Grate | #4A5360 | 0.50 | 0.80 | 16 px grid | stair treads, platforms, fan grilles |
| Glass | #1F3346 | 0.08 | 0.20 | vertical gradient | dark windows |
| GlassLit | #FFB866, emission 4 | 0.10 | 0 | gradient | warm lit windows (~40%) |
| RollUp | #445871 | 0.45 | 0.50 | slats every 0.75 stud | roll-up doors |
| Wood | #8A5A3A | 0.75 | 0 | planks | crates, pallets, reels |
| Rubber | #24282D | 0.80 | 0 | grain | tracks, door seals |
| Pine | #2F4A47 | 0.80 | 0 | needles | pine tiers |
| Bark | #4A3A32 | 0.90 | 0 | bark | trunks |
| Rock | #6A7F96 | 0.90 | 0 | rock | cliffs, boulders, mountains |
| BarrelBlue / BarrelRed | #3F5F8A / #9A5A38 | 0.40 / 0.75 | 0.4 / 0.1 | chipped | barrels, rust container |
| Console | #3A4450 | 0.45 | 0.30 | grain | consoles, racks, interior beams |
| FloorInt / WallInt / CeilInt / WoodInt | #654B44 / #7F6257 / #5A4A48 / #694531 | 0.45–0.8 | 0 | tiles / panel / tiles / planks | research-room interior |
| Screen / ScreenGreen | #4FD6E8 e6 / #7BE08A e4 | 0.2 | 0 | UI lines and bars | console and wall screens |
| Lamp / LampCool / Beacon | #FFD9A0 e12 / #DCEBFF e8 / #FF3A2A e10 | 0.3 | 0 | flat | ceiling panels / exterior lamps / tower beacons |
| Fence | #7E8790 | 0.45 | 0.80 | chain-link alpha (dithered) | fence panels |
| Sign / Cloth | #F2F4F6 / #3D556E | | | flat / grain | dish faces, labels / chairs, walkway mat |

## Roblox notes

- Every MeshPart gets exactly one of these materials (export splits meshes per role). The GLB embeds the PNG, so Studio's
  importer creates the texture automatically. For crisper results, replace the imported texture with a
  `SurfaceAppearance` (ColorMap = `T_<Role>.png`, Roughness/Metalness as above via a flat Metalness/Roughness map, or leave
  them out and set `MeshPart.Material` = SmoothPlastic for painted roles, Metal for Metal/Grate, Glass for Glass).
- Emissive roles (GlassLit, Screen*, Lamp*, Beacon): set `MeshPart.Material = Neon` with the role colour, or keep the
  texture and add a SurfaceLight/PointLight; Roblox does not read glTF emission.
- Fence uses alpha: SurfaceAppearance AlphaMode = Transparency, or swap for a Roblox texture with transparency.
- Render-only: the renders add camera-distance fog to every material (nodes named `FOG_*`); the exporter strips them.
