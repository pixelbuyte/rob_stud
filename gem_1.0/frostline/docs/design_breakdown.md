# MAP 03 FROSTLINE — design breakdown (build spec)

Units: 1 BU = 1 stud, Z up, X east, Y north. Character 5 tall. Door 4 x 7.5. Storey 12 (10 clear + 2 slab/parapet).
Grid: 4-stud planning grid, 8-stud wall bay. Origins bottom-centre, front toward -Y.
Sources: sheet is AI-generated and low-res; panels disagree in detail. Rule: **ortho plan wins for layout, iso wins for massing,
ground-level panels win for surface detail and mood.** Hex values marked (s) were pixel-sampled from the refs; the rest are art-directed.

## 1. Read of the sheet

| Panel | Shows | Take from it |
|---|---|---|
| Top-left: iso overview + 5 swatches + avatar | Whole compound on a snow plateau cut as a diorama block; mountain wall rising behind (NW); pines on the rim | Massing, plinth/stair language, pipe runs, roof clutter, plateau/cliff |
| Mid-left: orthographic site plan | 8 main footprints around a rounded-rectangle ring road with an east spur; contour lines; tree circles; N arrow up | Positions, sizes, road shape (section 5) |
| Bottom-left: research complex exterior | Ground-level 3/4 view: blue-grey panel buildings on a concrete plinth, yellow railing + yellow stair, big duct, snow-buried crates, parked snow vehicle, lattice towers behind | Wall rhythm, plinth, railings, drift shapes, hero camera |
| Top-right: research room | Warm interior: big window to snow, cyan consoles, shelving, workbenches, 3 ceiling light panels | Section 8 |
| Mid-right: maintenance garages | Long low block with 2 roll-up doors, roof railing, dishes and antennas, lattice tower, tank cluster, heavy pines | Garage and comms buildings, skyline |
| Bottom-right: modular kit | Open-top wall shells, flat roofs, octagonal hut, metal stairs, lamp posts, crates, barrels, tanks, barriers, ducts | Section 3 |

Identity markers (what makes it "Frostline"):
1. Low, boxy, flat-roofed desaturated **blue-grey** panel buildings, 1–2 storeys, dark navy trim bands at base and parapet.
2. **Safety-yellow** thin elements only: railings, stair stringers, kerb/hazard edges, road paint, bollards. Under ~5% of frame.
3. Fat **snow caps** on every horizontal surface, rounded and overhanging; soft drifts climbing walls.
4. Buildings on **raised concrete plinths** (4 studs) reached by yellow-railed stairs.
5. Skyline of **lattice towers, dishes, whip antennas** against a pale sky.
6. Exposed **ducts, pipe racks and horizontal tanks** in the yard.
7. Snow-laden **pines** framing every view; blue mountain backdrop.
8. Cool everything outside, one **warm amber** interior glowing through windows.

## 2. Building types

All: flat roof, parapet 1.5 high x 1 thick, dark base band 1.5 high, dark top band 1.0 high, vertical panel seams every 4 studs
(0.15 wide, 0.1 deep grooves), structural pilaster every 8 studs (1 wide, 0.4 proud). Windows: horizontal 6w x 3.5h, sill at 3.5,
dark frame 0.4, one mullion. Wall thickness 1.

| ID | Type | Footprint (X x Y) | Storeys / height to parapet | Roof equipment | Accents / windows | Entrances |
|---|---|---|---|---|---|---|
| A | Main research block (hero) | 40 x 32 | 2 / 25.5 (upper storey set back 8 on south, giving a 40 x 8 terrace at Z 16) | 2 HVAC boxes, 3 vents, 1 whip antenna, skylight hatch | Yellow sign band over main door; windows every 2nd bay on both floors, warm lit | Plinth 4 high, 6 wide stair on south, double door 8 x 7.5; side door east onto walkway to B |
| B | Lab annex | 36 x 34 | 1 + roof pod / 13.5 (pod 12 x 12 x 8) | Pod, 2 HVAC, duct run to A | Window strip on south, one yellow accent panel beside door | Plinth 4, stair on south (4 wide), door 4 x 7.5; enclosed link corridor 16 x 8 x 10 east to C |
| C | Comms / radar building | 40 x 24 | 1 / 13.5 | Lattice tower 8 x 8 x 44 on NE corner, 2 dishes (dia 8, 5), 4 whip antennas, roof railing | Narrow slit windows 2 x 3.5; dark cable trays down the wall | Door south; roof ladder cage on west wall |
| D | Maintenance garage | 32 x 40 | 1 tall / 15.5 | Roof railing, 1 dish dia 6, 2 vents, light bar | 2 roll-ups 12 x 10 on west face (toward yard), yellow/black chevron jamb strips, bollards | Personnel door 4 x 7.5 between roll-ups; ground level, no plinth |
| E | Vehicle bay / workshop | 28 x 36 | 1 / 13.5 | 1 HVAC, exhaust stack 1.5 dia x 6 | 1 roll-up 12 x 10 on west face, 2 windows north | Side door south |
| F | Storage / generator hall | 34 x 36 | 1 / 13.5 | 2 exhaust stacks, 3 louvre boxes, cable bridge north | Louvred panels instead of windows; yellow hazard stripe at base on north face | Double door north onto the spur road |
| G | Central ops building (ring island) | 42 x 36 | 1 + clerestory / 13.5, raised centre 20 x 16 x 5 | Clerestory box, 2 HVAC, flagpole/antenna | Windows all four sides (the island must be see-through-ish for gameplay) | Doors north and south, plinth 2 high with 2-step stair |
| H | Dormitory / hab hut | 20 x 26 | 1 / 11.5 | 1 vent, snow cap only | 2 small windows per long side | Door west, facing G across an 8-stud alley |
| J | Octagonal hut (kit hero piece) | 16 across flats | 1 / 10 + 2 dome cap | Central round vent | Dark blue ribbed walls, 1 window per alternate face | 1 door; place east of H at (26,-24) |
| K | Guard booth | 10 x 8 | 1 / 9 | Flood light | Windows 3 sides, yellow barrier arm 14 long | West gate at (-94, 52) |
| L | Shipping container | 20 x 8 x 8.5 | — | Snow cap 1.2 | Corrugated, colours: blue-grey, dark navy, 1 rust-orange | Scatter 8 total, some stacked x2 |
| M | Fuel/tank farm | 24 x 16 pad | — / tanks dia 6 x 16 long on saddles | Pipe rack 4 high | Yellow valve wheels, bund wall 2 high | Courtyard north of G, and east of C |

Plinths: concrete 4 high, overhang 6–8 beyond the wall on the yard side as a walkway, yellow railing on the edge,
1-stud yellow/black hazard stripe on the top edge. Stairs: 4–6 wide, rise 0.5 / run 1.0 (8 treads per 4 studs), grated treads.

## 3. Kit module list (studs, W x D x H)

Walls (thickness 1, height 12 unless noted)
- `wall_straight_8` 8x1x12; `wall_straight_4` 4x1x12; `wall_window_8` (opening 6x3.5 @ sill 3.5); `wall_slit_4` (opening 2x3.5)
- `wall_door_8` (opening 4x7.5); `wall_doubledoor_8` (opening 8x7.5, uses lintel); `wall_louvre_8`; `wall_accent_4` (yellow insert 3x6)
- `wall_corner_out` 1x1x12 with 0.4 chamfer post; `wall_corner_in`; `pilaster` 1x0.4x12
- `wall_garage_16` 16x1x14 (opening 12x10); `rollup_door_12` 12x0.5x10 (slats 0.75 high) + `rollup_housing` 13x1.5x1.5
- `base_band_8` 8x1.2x1.5 dark; `top_band_8` 8x1.2x1.0 dark
- `door_leaf` 4x0.3x7.5 with 1.2x1.6 window; `door_frame` 5x1.2x8

Roof
- `roof_slab_8x8` 8x8x1; `parapet_8` 8x1x1.5; `parapet_corner`; `roof_hatch` 4x4x1.5; `clerestory_8` 8x8x5
- `snowcap_8x8` (see section 6), `snowcap_edge_8`, `snowcap_corner`

Plinth / circulation
- `plinth_8x8` 8x8x4; `plinth_edge_8` with hazard stripe; `stair_4` 4x8x4; `stair_6` 6x8x4; `stair_tall_4` 4x24x12 (to roofs, with mid landing)
- `ramp_8` 8x16x4; `ladder_cage` 2.5x2.5x14; `catwalk_8` 8x4x0.5 grated
- `railing_8` 8x0.3x3.5 (posts @4, 2 rails, tube dia 0.3); `railing_4`; `railing_end`; `railing_stair_8`

Services
- `pipe_straight_8` dia 1.0 and dia 2.0; `pipe_elbow_90` (bend radius 1.5x dia); `pipe_tee`; `pipe_flange`; `pipe_support` 1x1x4
- `duct_straight_8` 3x3; `duct_elbow`; `duct_big_round` dia 4 (ribbed, as in the exterior panel)
- `hvac_box` 6x4x3.5 with fan dia 2.5; `vent_mushroom` dia 2 x 2.5; `vent_louvre_box` 4x3x3; `exhaust_stack` dia 1.5 x 6
- `tank_horizontal` dia 6 x 16; `tank_vertical` dia 8 x 12; `gas_bottle_rack` 4x2x5; `generator` 10x5x6

Comms
- `lattice_tower_seg` 8x8x11 (stack x4 = 44) + `tower_top` platform 10x10x1 w/ railing; `mast_small` dia 0.6 x 20
- `dish_large` dia 8; `dish_medium` dia 5; `dish_small` dia 3; `whip_antenna` dia 0.2 x 10; `panel_antenna` 1x0.5x4

Lights / signage
- `lamp_post` 0.5 dia x 16, arm 3, head 2x1x0.4 (emissive); `wall_light` 1.5x0.6x0.6; `flood_light` 2x1x1.5; `beacon_red` dia 0.6
- `sign_band_8` 8x0.2x2 (yellow or dark, block lettering "FROSTLINE", "A-01"); `sign_plate` 2x0.1x2; `hazard_stripe_decal` 8x1

Props (exterior)
- `crate_wood_4` 4x4x4; `crate_wood_6x4` 6x4x4; `crate_metal_4`; `pallet` 4x4x0.6; `pallet_stack` 4x4x3
- `barrel` dia 2.2 x 3.2 (blue, grey; 1 in 6 yellow); `jerrycan` 1x0.5x1.5; `tarp_pile` 6x4x3
- `barrier_yellow` 8x0.4x3.5 (bent tube); `bollard` dia 0.8 x 3.5; `jersey_barrier` 8x2x3; `cable_reel` dia 4 x 2.5
- `fence_panel_8` 8x0.3x8 chain-link + posts; `fence_gate_16`; `fence_post` 0.4x0.4x8.5
- `snow_vehicle` (tracked, 16x8x9) — one hero prop in front of D

Props (interior)
- `console_straight` 6x3x4.5 (sloped top, 2 screens); `console_corner` 45°; `console_screen_wall` 8x0.4x4.5
- `desk` 8x3.5x3.2; `workbench` 10x4x3.4 with lower shelf; `shelf_unit` 6x2x9 (4 shelves); `locker` 2x2x7.5
- `chair` 2x2x4; `server_rack` 2.5x3x8; `ceiling_light_panel` 6x2x0.3; `wall_monitor` 5x0.2x3; clutter set (boxes 1–1.5, tools, binders)

Nature
- `pine_S` 9 dia x 16 h; `pine_M` 13 dia x 26 h; `pine_L` 18 dia x 38 h (5–7 stacked drooping tiers, each with a snow shelf covering ~55% of top)
- `snow_drift_S` 8x5x2; `snow_drift_M` 16x8x4; `snow_drift_L` 28x12x6; `snow_bank_road_16` 16x5x2.5 (ploughed windrow)
- `snow_mound_prop` (shrink-wrap cap for crates/barrels, +1.0 thick); `rock_M` 10x8x6; `rock_L` 20x14x12
- `icicle_row_4` 4 wide, 5–7 cones, length 0.6–2.5, base dia 0.25–0.4

## 4. Material palette

Sheet swatches (top-left, sampled): steel blue #608095, snow white #E2E7EA, neutral grey #868692, pale blue-grey #94A6B0, yellow #DECC46.

| Material | sRGB hex | Rough | Metal | Use |
|---|---|---|---|---|
| Panel blue-grey (primary, swatch 1) | #608095 | 0.55 | 0.10 | All wall panels; darker shade #57677E (s) reads in shadow |
| Panel pale (swatch 4) | #94A6B0 | 0.60 | 0.05 | Alternate wall bays, hut walls, roof pod; ratio 3:1 with primary |
| Trim navy | #2E3A4C | 0.50 | 0.20 | Base/top bands, pilasters, window frames, roll-up housings |
| Roll-up door | #445871 (s) | 0.45 | 0.50 | Garage doors, slatted |
| Safety yellow (swatch 5) | #DECC46 | 0.50 | 0.00 | Railings, stair stringers, barriers, bollards, sign bands, road paint (road paint at 80% saturation) |
| Hazard black | #1E2228 | 0.60 | 0.00 | Chevron stripes paired with yellow |
| Concrete (swatch 3) | #868692 | 0.85 | 0.00 | Plinths, stairs base, pads; shadow tone #64738B (s) |
| Road ice/asphalt | #8E9DB0 | 0.35 | 0.00 | Ploughed road; add clearcoat/spec streaks; tracks #6F7F93 |
| Snow (swatch 2) | #E2E7EA | 0.65 | 0.00 | Ground, caps, drifts; SSS radius (0.6, 0.8, 1.0) x 0.3, subsurface weight 0.3 |
| Snow shadow tint (lookup, not a material) | #9EB6CD (s) | — | — | What shaded snow should render as; check against it |
| Cliff rock | #6A7F96 | 0.90 | 0.00 | Plateau edge, mountain faces (50% snow-covered) |
| Bare metal / galvanised | #9AA4AE | 0.35 | 0.90 | Lattice towers, pipes, ducts, dishes (dish face #C9D0D6) |
| Metal grating | #4A5360 | 0.50 | 0.80 | Stair treads, catwalks (alpha or modelled bars) |
| Tank / barrel blue | #3F5F8A | 0.40 | 0.40 | Barrels, some tanks, 1 in 3 containers |
| Rust-orange accent | #9A5A38 | 0.75 | 0.10 | Wooden crates (#8A5A3A), one container; the only warm exterior colour besides yellow |
| Window glass exterior | #1F3346 | 0.08 | 0.00 | Transmission 0 (fake): dark with sky reflection; lit windows use Warm window emissive |
| Warm window emissive | #FFB866 | — | — | Emission strength 4.0, on 40% of windows |
| Interior wall | #7F6257 (s) | 0.70 | 0.00 | Research room walls (warm taupe panels) |
| Interior floor | #654B44 (s) | 0.45 | 0.00 | Large 8x8 tiles with dark 0.1 joints, slight gloss |
| Interior wood | #694531 (s) | 0.60 | 0.00 | Benches, shelves, desk tops, door frame |
| Interior ceiling | #5A4A48 | 0.80 | 0.00 | 4x4 tile grid |
| Console body | #3A4450 | 0.45 | 0.30 | Consoles, racks |
| Screen emissive | #B9E8EF (s) / #4FD6E8 for UI lines | 0.20 | 0.00 | Emission 6.0; exterior wall screens 3.0 |
| Ceiling light panel | #FFD9A0 | — | — | Emission 12.0 |
| Lamp head / flood | #DCEBFF | — | — | Emission 8.0 (cool exterior lights) |
| Beacon red | #FF3A2A | — | — | Emission 10.0, tower tops |
| Pine foliage | #2F4A47 | 0.80 | 0.00 | Under-tiers; reads blue-green #4F6B78 under haze |
| Pine trunk | #4A3A32 | 0.90 | 0.00 | |

Value plan: snow 85–90%, walls 35–45%, trim 15–20%. Keep saturation low everywhere except yellow.

## 5. Compound layout (origin = compound centre, playable X -110..+110, Y -80..+80, ground Z = 0)

Derived from the plan at ~0.79 stud/px. Positions are building centres; rotation 0 = long axis as listed, all axis-aligned
(the plan is orthogonal; rotate only props and containers by 5–15° for looseness).

| ID | Centre (X, Y) | Size (X x Y) | Front faces | Notes |
|---|---|---|---|---|
| A Main research | (-59, 41) | 40 x 32 | South | NW anchor; plinth extends to Y 19; stair at (-59, 19) |
| K Guard booth | (-94, 52) | 10 x 8 | East | West gate; barrier arm across the road at Y 44 |
| B Lab annex | (-6, 49) | 36 x 34 | South | Stair at (-6, 28) |
| B–C link | (20, 54) | 16 x 8 | — | Enclosed corridor at plinth level; walk-under gap not present (solid) |
| C Comms | (50, 58) | 40 x 24 | South | Tower at (66, 66); dish pad dia 12 at (83, 64) |
| M2 Tank pad | (104, 52) | 12 dia | — | Vertical tank + pines, NE corner |
| D Garage | (88, 20) | 32 x 40 | West | Roll-ups at X 72, Y 10 and Y 30; apron 16 deep |
| E Vehicle bay | (79, -35) | 28 x 36 | West | Roll-up at X 65, Y -35 |
| F Generator hall | (34, -50) | 34 x 36 | North | Door at (34, -32) |
| G Central ops | (-49, -17) | 42 x 36 | N + S doors | Ring island centre |
| H Hab hut | (-14, -31) | 20 x 26 | West | 8-stud alley between G and H |
| J Octagon hut | (26, -24) | 16 | West | East of H, beside the spur |
| M1 Tank farm | (-30, 14) | 24 x 16 | — | On the island's north edge, pipe rack running east to (10, 14) |

Roads (width 16, surface Z 0, 0.5 below surrounding snow; windrows 2.5 high on both sides):
- **Ring** (rounded rectangle, corner radius 12, centreline): west leg X -99 from Y +27 to -50; south leg Y -51 from X -99 to +16;
  north leg Y +17 from X -99 to +22; east leg X +22 from Y +17 to -10 joining the south leg via the H/J gap (narrows to 12).
- **North stub**: X +22 from Y +17 to +31 (ends at the B–C link, service door).
- **East spur**: Y +5 from X +22 to +60, then south leg X +57 from Y +5 to -68 (exits the map south, gated).
- **West gate**: ring west leg continues north to Y +60, exits at K.
- Courtyard = the island inside the ring (X -91..+14, Y -43..+9): G, H, M1, 6 containers, pipe rack, 2 lamp posts.
- Garage apron: paved 20 x 44 at (62, 20) connecting spur to D.

Footpaths (4 wide, trodden snow, 0.3 deep): A stair to G north door; B stair to M1; G south door to south road; H to J; F door to spur.

Fence: chain-link 8 high on a rounded rectangle X ±108, Y ±78, open at west gate (K), south spur exit, and missing for 40 studs
on the NW where the cliff rises. Lamp posts every ~40 studs along the ring's outer edge (10 total).

Trees (count ~70; outside or just inside the fence, never on roads):
- West cluster X -125..-100, Y -30..+40: 14 (mix L/M). South-west X -110..-60, Y -95..-70: 12. South X -20..+40, Y -100..-78: 8.
- East/south-east X +100..+125, Y -70..+10: 14 (L heavy, frames the garage view). North-east X +85..+120, Y +40..+90: 10.
- Inside compound: 2 M beside A's west wall, 3 S/M between D and E at (100, -8), 2 S at the island's SW corner, 5 on the N rim behind B.

Terrain:
- Plateau top roughly X ±130, Y ±100, gently domed ±1.5; edges drop as a near-vertical rock/snow cliff 30–40 studs on S, E and W
  (diorama cut). Add 3 contour steps of 2–3 studs outside the fence (the plan's contour lines).
- North-west: mountain wall starts at the line from (-130, 20) to (-20, 100), rises at ~55° to Z 90+, blue-shadowed, 50% rock showing.
  Distant peaks as a backdrop ring at 400–600 studs, Z up to 160, heavily hazed.

Gameplay read (4v4):
- Spawns: West team behind A/K at (-100, 30); East team behind D/E at (100, -5). Both ~110 studs from centre (0, 0) by path.
- **North lane**: plinth walkway A -> B -> link -> C (elevated Z 4, railing cover only, long sightline ~120 studs along Y ~26; break with
  2 crate stacks and the B stair). **Mid lane**: ring north leg + courtyard past M1 pipes and through G (interior cut-through).
  **South lane**: ring south leg -> F -> spur; covered by windrows, containers and J/H alleys.
- Power positions: A's terrace (Z 16), C's roof via ladder, tower mid-platform (Z 22, exposed). Counter with the G clerestory and D roof.
- Longest open sightline: west leg of the ring, 77 studs — put 2 containers and a jersey-barrier chicane at Y -10.
- Hard cover = containers, tanks, plinth faces (4 high = crouch/half cover), windrows (2.5 = feet only), snow vehicle.

## 6. Snow and terrain dressing

- Roof caps: 1.5 thick mid-roof, swelling to 2.0 at parapets, overhang 0.4–0.8 with a rounded lip (bevel radius 0.7); cap sits inside
  and over the parapet, leaving 30% of the parapet top showing on the south (sun) side. Roof equipment gets 0.6–1.0 caps.
- Small props (crates, barrels, containers): 1.0–1.4 cap, sagging 0.3 over edges. Vehicles/crates near walls partly buried to 40%.
- Railings and pipes: 0.3–0.5 ridge on top rail and pipe crowns, broken every 3–6 studs. Window sills and lintels: 0.3 wedge.
- Drifts: prevailing wind from NW. Drifts pile on **north and west** walls (lee eddy wedges 4–6 high, 8–12 out, concave profile) and
  streamline tails 10–20 long to the SE of every building and prop. South/east faces stay mostly clear to the base band.
- Plinth faces: drift to 2–3 high, leaving stairs fully cleared with 0.2 residue on tread edges.
- Road: scraped to blue-grey ice #8E9DB0, 2 tyre-track pairs per lane (track width 1.5, gauge 6, depth 0.15, darker and glossier),
  patchy 30% thin-snow overlay (noise mask), yellow dashed centre line 60% worn, yellow edge line at aprons, hazard box in front of roll-ups.
- Windrows: 2.5 high x 5 wide, lumpy, slightly dirtier (#C9D2DA) on the road side.
- Ground snow: gentle displacement amplitude 0.6 at 20–40 stud wavelength plus 0.1 fine noise; footprints along footpaths.
- Icicles: north and east eaves only (shade side), under roof-cap lips, pipe flanges, duct undersides, tower braces, container top rails.
  Density 1 row per 8-stud bay on 60% of bays; longest (2.5) at corners and downpipes. None on south faces.
- Pines: snow shelves on every tier; 4–6 dia tree wells (shallow dips) at trunks.

## 7. Lighting and mood (EEVEE)

Clear, cold late-morning with thin high haze. Soft but defined shadows, long and blue.
- Sun: from the **south-east**, azimuth 135° (light travels toward NW), elevation 28°. Rotation Euler approx (62°, 0°, 45°).
  Colour #FFF1DE (≈5200 K), strength 4.0, angle 3° (soft penumbra). Shadows fall toward the NW mountain, so yard-facing fronts are lit.
- World: gradient sky, horizon #D7E0EC (s), zenith #8FB4DA; strength 1.0. Shadow fill should land shaded snow near #9EB6CD.
  If using Nishita/Sky texture: sun elevation 28°, air 1.0, dust 2.0, ozone 3.0, strength 0.25, then keep the separate Sun at 4.0.
- Fog: mist pass start 60, depth 450, falloff quadratic, composite mix to #C9D6E4 at max 0.55. Or volume scatter density 0.0015,
  anisotropy 0.3, colour #DCE6F0. Mountains should lose ~50% contrast.
- Colour management: AgX (or Filmic) Medium High Contrast, exposure -0.3 (snow must not clip; brightest lit snow ≈ 92% display), gamma 1.0.
- EEVEE: soft shadows on, shadow rays 2–3 / steps 6, AO (raytracing or GTAO) distance 4, bloom/glare threshold 1.0 intensity 0.05,
  light threshold 0.01, volumetric tile 8 px if volumes used. Bevel shader or real 0.1 bevels on panel edges to catch the rim light.
- Exterior practicals: lamp heads 6500 K, point 150 W equivalent each (radius 0.5), visible but weak in daylight; tower beacons red.
- Interior (research room): ceiling panels 3200 K (#FFD9A0), 3 area lights 6 x 2, 250 W each; screens 7000 K cyan as area lights 15 W each;
  window is the cool key (sky bounce only, ~1 stop under the warm fill). Target warm:cool ≈ 70:30 by area.
- Emissive strengths (Principled emission): windows 4, screens 6, ceiling panels 12, lamp heads 8, beacons 10, wall lights 5.
- Hero camera (matches bottom-left panel): at (-20, -30, 7) looking NW toward A/B, focal 28 mm; iso beauty: ortho camera from SE,
  rotation (55°, 0°, 135°), ortho scale ~300.

## 8. Research room interior (inside A, ground floor, west end)

- Room: 36 (X) x 24 (Y) x 11 clear. Camera in the ref looks north from the south wall.
- **West wall**: window 12 wide x 6 high, sill at 3.5, deep dark frame 0.6 with rounded corners (radius 0.8), view to pines and mountain.
- **Console arc** (NW quadrant): L-shaped run — 2 `console_straight` under the window along the west wall (X -17, Y -2..+10),
  1 `console_corner`, then 3 `console_straight` angling east along the north-west (to X -6, Y +9). 6 cyan screens total, 2 chairs.
  Small wall monitor panel 3 x 4 beside the window on the north wall.
- **North wall**: door centred at X -2, opening 5 x 8 with a heavy wood/metal frame, leads to a lit back storeroom (visible shelves).
  East of the door: 2 `shelf_unit` side by side (X +5..+17), filled with boxes, radios, binders; 3 barrels/canisters at their west end.
- **Centre**: 1 `workbench` 10 x 4 at (4, -1), clutter on top, crate beneath.
- **East wall**: wall monitor 5 x 3 at Z 6.5; `shelf_unit` in the NE corner; L-shaped desk run along the east wall and returning along
  the south-east (2 `desk` + 1 `workbench`), 1 lit monitor, storage bins underneath.
- **Ceiling**: tile grid 4 x 4, exposed beam every 12 along X; 3 recessed `ceiling_light_panel` 6 x 2 in a row at Y +6, X -12 / 0 / +12;
  repeat a second row at Y -6 for coverage. Conduit run 0.3 dia along the top of the north wall.
- **Floor**: 8 x 8 tiles, darker 2-wide walkway mat from the door southward. Wall wainscot: darker lower 3.5, lighter panels above,
  vertical trim every 8.
- Mood: warm amber fill, cyan screen pools on the console faces, cold blue rectangle of the window as the focal contrast.

## 9. Top 10 priorities (ranked)

1. **Palette discipline**: blue-grey walls + navy trim + white-blue snow + sparing yellow. Wrong hue here breaks the match fastest.
2. **Snow caps and drifts**: thick, rounded, overhanging caps on every roof/prop, and drifts that bury wall bases. No bare flat roofs.
3. **Plinth + yellow railing + yellow stair** in front of A/B — the signature foreground element of two panels.
4. **Layout silhouette**: north row A–B–link–C, east column D–E, south F, island G/H inside a rounded ring road with the east spur.
5. **Skyline**: one 44-stud lattice tower with dishes plus 6–8 whips/dishes on C and D roofs.
6. **Lighting**: low SE sun, long blue shadows, pale hazy sky, exposure held so snow keeps form; AgX, mist on mountains.
7. **Wall panel rhythm**: 4-stud seams, 8-stud pilasters, dark base and parapet bands, horizontal dark-framed windows.
8. **Garage face**: two 12 x 10 slatted roll-ups, roof railing, bollards, hazard box on the apron, tank cluster beside it.
9. **Pines and plateau**: dense snow-shelved pines on the rim in 3 sizes; diorama cliff edge and NW mountain wall.
10. **Warm interior contrast**: amber-lit windows outside; inside, the window + cyan console arc + shelves composition.

Yard clutter (pipes, tanks, crates, barrels, containers, snow vehicle) comes next; it sells scale but is forgiving in placement.
