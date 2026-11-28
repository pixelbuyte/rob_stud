# FROSTLINE critique, round 1 (draft pass, 16 spp, half res)

Frame: X east, Y north, Z up, studs. Render hexes below are eyeballed from the PNGs, not sampled.
Excluded as already known: interior drifts, opaque research window, orange floor tiles, mountain checkerboard,
garage-front drifts, tank panel seams, eye/ext camera placement.

## Ranked list

1. **Walls read as glass curtain wall, not painted panel** (qc_ext, qc_eye, qc_iso, qc_garage).
   Saturated cyan-blue panels (~#4F8FB5) inside a heavy navy grid; the sheet is matte, pale, low-contrast panel with thin bands.
   - Panel base #608095 at saturation <= 0.30; alternate bays #94A6B0 at 3:1. Roughness 0.6, no clearcoat, no transmission.
   - Pilasters: recolour from navy to #55708A (panel minus 10% value), 0.6 wide x 0.25 proud. Navy #2E3A4C only on the
     1.5 base band, 1.0 top band and window frames (0.3, not ~0.8).
   - Remove the fine plaid/grid texture on panels (reads as fabric). Replace with 4-stud seams 0.15 wide, plus
     noise scale 0.15/stud driving value +-4% and roughness +-0.08.

2. **Lighting is too contrasty and too dark; snow in shade goes navy** (qc_garage, qc_eye, qc_top, qc_iso).
   Shaded snow renders ~#3E5F8C against a target of #9EB6CD; the garage hero face is entirely in shadow.
   - Sun strength 4.0 -> 3.0, angle 3 -> 6 deg. World strength 1.0 -> 1.8 (horizon #D7E0EC, zenith #9DBBDD).
   - Spec change: sun azimuth 135 -> 205 (from SSW), elevation 32. This lights A's south face and grazes D's west face.
   - Exposure -0.3 -> +0.2. Check: lit snow 88-92%, shaded snow 62-68% display value.

3. **Plinth is per-building stubs; the sheet has one continuous terrace** (qc_iso, qc_top).
   - One concrete deck at Z 4 from X -83 to +70, Y 19..33 (north edge meets the walls), stepping to follow B and C.
   - Yellow railing on the whole south edge, broken only at stairs: x=-59 (6 wide), x=-6 (4 wide), x=50 (4 wide),
     plus a side stair on the west end at (-83, 26).
   - Hazard stripe 1 stud on the lip; drifts 2-3 high against the south face except 4 studs either side of stairs.

4. **Snow is thin, flat and faceted** (qc_iso, qc_garage, qc_eye, qc_kit).
   - Roof caps: 1.5 -> 2.2 mid, 2.8 at the parapet, overhang 0.8, bevel radius 0.9, 3 segments; add 2-4 lumps
     (dia 6-10, +0.6) per roof.
   - Drifts and ground: shade smooth, subdivision level 2, displace 0.6 at 30-stud wavelength. No visible triangles.
   - Every yard prop gets a 1.0-1.4 cap; 40% of crates/barrels buried to half height.
   - Icicles: delete on south faces, length 0.6-1.5 (now ~3), glass-like #DCE9F2 alpha 0.6, 60% of N/E bays only.

5. **Yard and roofs are too empty; the sheet is cluttered** (qc_iso, qc_top).
   - Roofs: double equipment. A: 4 HVAC, 5 vents, hatch, 2 whips. B/C/G: 3 HVAC + 3 vents each. All capped.
   - Courtyard north of G (X -40..+10, Y -4..+8): pipe rack 4 high along Y 6 from X -30 to +10, 3 pipes dia 1.0,
     plus 2 crate stacks and 6 barrels.
   - Ring: 6 containers (2 stacked) at (-80,-30), (-84,-8), (-20,-44), (0,-44), (10,-12), (-66,4); rotate 5-15 deg.
   - Plinth walkway: crate stacks at (-36, 24) and (22, 24). Target about 60 snow-capped props visible in iso.

6. **A is a tall glass cube; the sheet's blocks are low, stepped and mostly solid** (qc_iso, qc_ext).
   - Upper storey: 40 x 24 footprint, set back 8 on the south (terrace at Z 16 with yellow railing), parapet at 25.5.
   - Windows: 6 x 3.5 on every 2nd bay only (now nearly every bay); window area <= 20% of any facade.
   - Add the dia-4 ribbed duct from A's west wall at (-79, 30, 9) running south then down to grade at (-84, 16).

7. **Lit windows are blown to cream white** (qc_ext, qc_eye, qc_iso).
   - Emission 4.0 -> 1.6, colour #F2A04C, on 25% of windows (not 40%). Add a mullion and a dark blind band over the
     top 30% so they read as rooms, not light boxes. Unlit glass #1F3346 with roughness 0.08.

8. **Garage face proportions and skyline** (qc_garage).
   - Doors are small under heavy hoods with 12+ studs of wall between. Make them 14 x 11, centres y=10 and y=30
     (gap 6), housing 15 x 1.0 x 1.0, slats 0.75, colour #445871.
   - Chevron jambs 0.8 wide (now ~1.5). Personnel door moves to the south end, y=3.
   - Roof: dish dia 6 at (84, 8), dia 4 at (96, 30), 3 whips, light bar. Second lattice mast 6 x 6 x 33 at (100, 44).
   - Railing tube dia 0.3 (now ~0.5).

9. **Yellow is too lemon and too dominant; weathering looks like leopard spots** (qc_garage, qc_ext, qc_kit).
   - #DECC46 at value 0.8 -> effective #CDB93C in shade. Chip mask: noise scale 6/stud, threshold so <= 8% coverage,
     edge-biased, chip colour #5A5F66 (not black). Yellow should stay under 5% of frame.

10. **Pines are bare dark-green cones** (all exteriors).
    - Snow shelf coverage 15% -> 60% per tier, shelf thickness 0.5, drooping tips. Foliage #2F4A47 -> #35505A.
    - Remove the spike tips. Size mix L:M:S = 3:4:3 with +-15% scale and +-4 deg lean. Rim clusters 2x denser on
      the E and W edges.

11. **Plateau and cliff: rectangular slab with a uniform blue noise wall** (qc_iso, qc_top).
    - Outline: rounded blob, corner radius 40, edge noise +-10 studs.
    - Cliff: 60% snow #E2E7EA on faces under 65 deg slope, rock #6A7F96 streaks above that; vertical streak noise 1 x 8.
    - Contour steps are ruler-straight stripes: warp with noise (amplitude 8, wavelength 60) and round the lips.
    - Mountain: extend the NW wall along the full north edge to X +60, Z 90, so it backs the north row.

12. **Road is a saturated toy-blue track** (qc_iso, qc_top).
    - Base #8E9DB0, roughness 0.35. 30% thin-snow overlay #D5DDE5 (noise scale 0.08/stud).
    - Centre dashes 60% worn, 0.5 wide, #C9B84A. Windrows 2.5 high and lumpy on both sides (currently absent).

13. **Research room mood is bright and toy-coloured; the sheet is low-key and warm** (qc_interior).
    - Ceiling panels: 3 of 6 x 2 at y=47, x=-71/-59/-47; emission 12 -> 5, colour #FFC98A. Delete the rest.
    - Walls: drop the orange plank texture; #7F6257 above, #5E4840 wainscot to 3.5. Beams #3A3230 (now blue).
    - Floor mat #4A3E3C (now blue). Lockers #4A5560. Shelf boxes limited to #6B5A4A, #7A8590, #3F5F8A at sat <= 0.35,
      sizes 1-1.5 (now 2-3).
    - Consoles: L-arc, 2 under the window at x=-76, y 41..53, corner at (-75, 52), 3 along y=52 to x=-64.
      Body 4.5 high with sloped top; screens 2.2 x 1.4 at emission 6. Film exposure -1.0 for this camera.

14. **qc_top is unreadable as a plan** (qc_top). Tree shadows cover half the frame.
    - Render it with the sun at elevation 70 and strength 2, or a shadowless override. Ortho scale to frame
      X +-135, Y +-105, north up, matching the plan panel.

15. **qc_kit and qc_iso framing** (qc_kit, qc_iso).
    - Kit: neutral backdrop #C9CED4 with no snow ground, 2 m grid spacing replaced by tight groups; assemble three
      open-top wall shells (16 x 16, 24 x 16, octagon) as in the panel; ortho from SE, elevation 35, fill 85% of frame.
    - Iso: ortho scale ~300 -> 240, rotation (58, 0, 135) -> (60, 0, 140), centre on (-5, 5). Backdrop #C5CDD6.

## Cameras (sensor 36 mm wide, 16:9)

| Camera | Position | Target | Lens | Notes |
|---|---|---|---|---|
| qc_ext | (-88, -4, 9) | (-55, 30, 8) | 28 mm | NW corner of the island looking NE. Road and yellow line in the foreground, plinth face and railing across the middle, stair right of centre, A behind left, B/C and tower receding right. |
| qc_eye | (-24, 12, 4.5) | (-62, 32, 9) | 14.5 mm (70 deg vertical FOV, Roblox default) | On the ring's north leg, looking WNW at A's stair and plinth. If G's corner intrudes, shift to (-24, 14, 4.5). |
| qc_interior | (-55, 32.8, 9.5) | (-60, 54, 7.5) | 14 mm | From the south wall looking north. Window left, console arc left-centre, door centre, shelves right. Crop to ~2.9:1 to compare with the panel. Clip start 0.2. |
| qc_garage (optional) | (34, 2, 6) | (80, 24, 10) | 28 mm | Lower and further back than now, sky ~40% of frame, pines framing both edges. |

Check the three positions for collisions with props before rendering; they are derived from the layout numbers, not tested in the scene.
