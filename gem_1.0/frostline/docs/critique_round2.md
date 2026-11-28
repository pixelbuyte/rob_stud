# FROSTLINE critique, round 2 (draft pass, 24 spp, half res)

Frame: X east, Y north, Z up, studs. Hexes for the renders are eyeballed from the PNGs, not sampled.
Positions of offending props are estimated from the camera table, not read from the scene; confirm before moving.
Round 1 fixes that landed: plaid gone, A is stepped with a terrace, A-B deck exists, windows reduced, windrows
present, qc_top readable. Round 1 over-corrected the lighting: the set is now pale and flat instead of dark.

## Scores (would pass a side-by-side, 1-10)

| qc_iso | qc_top | qc_ext | qc_garage | qc_interior | qc_eye | qc_kit |
|---|---|---|---|---|---|---|
| 4 | 5 | 4 | 4 | 3 | 3 | 2 (content only) |

## Ranked gaps

1. **Value range collapsed: everything is pastel sky-blue, no cast shadows** (all exteriors).
   Walls render ~#9DB8D0 against the sheet's ~#4E6680; sheet has dark navy shadow sides and strong AO.
   - Sun strength 3.0 -> 4.5, angle 6 -> 4. World 1.8 -> 0.9. Exposure +0.2 -> -0.2. AgX Medium High Contrast.
   - Panel base #688395 -> #50687C, pilasters #55708A -> #3F566B, trim stays #2E3A4C. AO distance 4, factor 1.0.
   - Check: lit wall 38-45%, shaded wall 20-25%, lit snow 88-92%, shaded snow 60-66% (#9EB6CD).

2. **Cliff and mountain faces show a blue checker/dither pattern with a sawtooth top edge** (qc_iso, qc_top, qc_eye). BROKEN.
   - Replace the material: rock #5E728A, roughness 0.9, noise scale 0.05/stud, vertical stretch 1 x 6, value +-8%.
   - Snow mask by slope: normal.z > 0.45 -> #E2E7EA. Cliff lip: bevel radius 3, snow overhang 1.5, no zigzag.
   - Mountain in qc_ext is a flat pale pyramid: 3 overlapping ridges at 300/420/560 studs, Z 110/140/160,
     shadow side #7C93B0, mist max 0.35 (now reads ~0.8).

3. **Snow caps are flat lids with hard edges** (qc_ext, qc_eye, qc_garage, qc_iso).
   - Roofs: displace 0.5 at 10-stud wavelength plus 3-5 mounds per roof (dia 6-12, +0.8); lip bevel 1.0, 4 segments,
     overhang 0.8 with 0.3 sag. Parapet must be 70% hidden.
   - Props: cap 1.2 with subdivision 2 and 0.4 sag over edges (crate caps are razor-flat slabs now).
   - Roll-up hoods, window sills, railing tops: 0.4 rounded ridge, broken every 3-6 studs.
   - Drifts: shade smooth, no facets visible in qc_garage foreground; add wedges 4 high x 10 out on N and W walls.

4. **Walls read as horizontal clapboard siding; sheet is large flat panels in chunky frames** (qc_ext, qc_eye, qc_garage).
   - Delete horizontal lap lines. Vertical seams every 4 (0.15 wide), one horizontal seam at Z 6 only.
   - Corner posts 1.2 x 1.2 navy with 0.3 bevel; top band 1.5 (was 1.0); base band 2.0. Add 0.1 bevel on panel edges.
   - Weathering: value noise +-6% at 0.2/stud plus vertical streaks 0.3 x 4 under the top band, 15% coverage.

5. **Yellow is pastel, thick and dominant (~12% of qc_ext frame)** (qc_ext, qc_eye, qc_garage).
   - Colour #C9A93A, roughness 0.6. Tube dia 0.25 (now ~0.6), posts every 4, 2 rails, height 3.5.
   - Remove the door-size yellow wall panels ("03") and the yellow box on the lamp post; keep one 8 x 2 sign band per building.
   - Hazard stripe on the plinth lip 0.6 high (now ~1.2). Garage door mats (olive rectangles) -> painted hazard box
     outline 12 x 6, line width 0.5, 60% worn. Target yellow <= 5% of frame.

6. **Pines are sawtooth cartoon cones with white ball finials** (all exteriors). Balls look BROKEN (visible above D's roof).
   - Delete the top sphere; finish with a 1.5-high cone tip, 40% snow.
   - Replace zigzag shelf edges with 7-9 irregular lobes per tier, lobe droop 0.6-1.2, shelf coverage 70%, thickness 0.6.
   - Foliage #2B4248 so trees are the darkest large shapes. Add 6 L pines at X 100-118, Y 0-45 and 4 at X 40-62, Y -6..2
     so qc_garage is framed on both edges.

7. **Objects in the road and intersections** (qc_eye, qc_ext). BROKEN / gameplay.
   - Blue kiosk box with yellow panel sits in the ring's north leg at roughly (-40, 15): move to the island verge at Y 6.
   - Lamp post at roughly (-28, 17) stands in the carriageway with a dark diamond decal detached from its base and a
     tilted "FROSTLINE" sign floating off the pole top: move the post to Y 26.5 (plinth foot), delete the decal,
     mount the sign flat on A's parapet at (-59, 25, 23).
   - Crate stack on the A-B deck near (-36, 24) pokes through the railing: pull back to Y 27, keep 1.0 clear of rails.
   - Loose grey stair block on the island side near (-34, 8) has no railing and no door behind it: attach to G's north
     door or remove.

8. **Road reads as paving tiles in iso and as streaked plastic at eye level** (qc_iso, qc_top, qc_eye).
   - Remove the grid/tile pattern entirely. Base #7F8FA3, roughness 0.3; snow overlay #D5DDE5 at 35%, noise 0.06/stud.
   - Tyre tracks: 2 pairs per lane, width 1.5, gauge 6, #66768A, roughness 0.2. Delete the diagonal streak texture.
   - Centre dashes 0.4 wide x 3 long, gap 5, #B9A545, 70% worn (now solid and bright). In qc_top the road must be
     >= 15% darker than the snow; it is currently nearly the same value.

9. **Skyline and garage face still thin** (qc_garage, qc_ext, qc_iso).
   - Roll-up doors #2F5F9A -> #445871, metallic 0.5, slat 0.75 with 0.1 groove; doors still read small: 14 x 11.
   - D roof: dish dia 6 at (84, 8, 17), dish dia 4 at (96, 30, 17), 3 whips of 10, light bar. Railing dia 0.25.
   - C tower: member thickness 0.5 (now hairline), add platform at Z 22 and Z 44, 2 dishes dia 8 and 5, red beacon.
   - Snow vehicle is a box on round wheels: add track belts 2.5 wide wrapping 5 bogies, cab 6 x 7 x 4 with dark glass,
     body #55697E, 1.2 snow cap, buried 30% on the north side. Yellow slab behind it: remove or make a jersey barrier.

10. **Research room is bright, cool and oversized; sheet is dim amber** (qc_interior).
    - Exposure -1.2 for this camera. Ceiling panels: 3 only, 6 x 2, emission 4, #FFC98A, no blue frames. Beams #3A3230.
    - Floor #654B44 (renders blue-grey ~#6E7A88), joints 0.1. Ceiling #5A4A48.
    - Window: one 12 x 6 opening with 0.6 frame, corner radius 0.8 (now a full-wall strip of 3 panes).
    - Screens: 6 total at 2.2 x 1.4 (now 9+ in a straight row), emission 4, #B9E8EF; console run must turn the corner at 45 deg.
    - Clutter: delete yellow/white cubes; boxes 1-1.5 in #6B5A4A / #7A8590 / #3F5F8A. Shelf posts #4A5360 (now pale blue).
      Wood #694531 at saturation -30%. Add the open back door with a lit storeroom (emission 2, #FFB866).

11. **Yard density and crate colour** (qc_iso, qc_ext).
    - Crates are saturated orange #B5683A and ~6 studs: #7A5A45, 4 x 4 x 4, half of them 40% buried.
    - Iso still shows about 25 props against a target of 60: add tank farm M1 at (-30, 14) with 3 horizontal tanks
      dia 6 x 16, pipe rack Y 6 from X -30 to +10, 6 containers per round 1 item 5, 12 barrels in 3 groups.
    - Lit windows: flat peach stickers. Cut to 15% of windows, emission 1.2, add mullion + 30% dark blind band.

12. **Framing: iso crops the diorama block; kit is scattered specks** (qc_iso, qc_kit, qc_top).
    - Iso: ortho scale 240 -> 330 so the whole plateau and 30-stud cliff sides show; backdrop #B9C1CB (sheet is darker grey).
    - Kit: three assembled open-top shells (16 x 16, 24 x 16, octagon) at left, stairs centre, props in tight rows
      2 studs apart at right; no snow ground, no pines or rocks; fill 85% of frame.
    - Top: add 3 contour lines outside the fence as 0.4-wide #A9B6C4 curves so it matches the plan panel.

## Other broken-looking items

- Icicles on A's south eave in qc_eye are 2-3 long and opaque white: N/E eaves only, 0.6-1.5, alpha 0.6.
- West-edge snow blobs with blue rings in qc_top at roughly (-125, -55) and (115, 60): rocks with inverted snow mask.
- Fence is nearly invisible in iso (hairline): posts 0.4, mesh alpha 0.5, #7C8894.
