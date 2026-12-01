# Studio results: S01 and S02 (run by the main BLACKLINE session, 2026-12-01)

Roblox Studio (updated 2026-12-01), place "BlackLine" 97244264754755, importer preset "GemMap" (Stud units,
Anchored, Insert Using Scene Position, Merge Meshes off).

## S01: TITAN_Wall_4x3p2_Door.glb import
- **Size: PASS.** The imported MeshPart is 14.280 x 11.424 x 0.714 studs (expected 14.28 x 11.42 x 0.71).
  The GLB already stores studs (positions -7.14..7.14 x 0..11.424 x -0.357..0.357), and the importer takes
  them 1:1 with no metre conversion. That settles KI-002: **3.57 studs per metre**, applied at export.
- **Pivot:** the bounding box centre is at Y = 5.712, so the origin is at the bottom centre as exported.
- **Orientation: NOT DETERMINED.** The door opening is centred (rays through the wall at height 3 hit
  `######...######` from x = -7 to +7), so the module is mirror-symmetric and can't show the 180-degree
  turn. The BLACKLINE assets (ASSET_CONTRACT, the gem_1.0 imports) show the GemMap importer maps Blender
  (x, y, z) to Roblox (-x, z, y). Please export an asymmetric probe, such as an "L" or a door offset to +X with
  a +Y nub, and I'll import it to confirm.
- **glTF extras: LOST.** `titan_module` and `titan_studs_per_m` didn't become attributes; the only
  attribute on the import is `RBX_ReimportId`. Plan on metadata coming from the JSON world data, or from a
  post-import script that names and tags parts, never from glTF extras.
- **Name:** the root imports as the glTF scene name ("Scene"). BLACKLINE's import tooling renames the scene in
  the GLB first (`glb_rename.js` in the main session's scratchpad); do the same in the Titan exporter by
  setting `scene.name` to the module id.

## S02: precision probes (play mode, R15 character, client-measured)
Pads placed at Roblox (x*3.57, z*3.57, -y*3.57). The character stood still for 90 rendered frames after
settling for 2 s.

| Probe | Distance from origin (studs) | Root drift | Camera drift | Max per-frame camera step | Look drift |
|---|---|---|---|---|---|
| PROBE_0 | 540 | 0.00000 | 0.00000 | 0.00000 | 0.0000 deg |
| PROBE_8K | 8,003 | 0.00000 | 0.00000 | 0.00000 | 0.0198 deg |
| PROBE_EDGE | 14,262 | 0.00000 | 0.00000 | 0.00000 | 0.0198 deg |
| PROBE_CORNER | 19,726 | 0.00000 | 0.00000 | 0.00000 | 0.0198 deg |

- **PASS** for standing and aiming at every probe, out to the map corner. The 0.0198 deg look value is the
  same constant at 8K, edge and corner (float rounding in the dot-product measurement), not jitter that
  grows with distance.
- **Not covered:** moving-camera smoothness while scoped (ADS sway, fast turns) and physics contact jitter on
  moving assemblies (vehicles, trains) far from origin. Test those when vehicles exist. D-009's fallback
  (origin shifting) isn't needed for standing combat at 8 x 8 km.

## S01b: axis probe (TITAN_AxisProbe.glb, GemMap preset, Insert Using Scene Position), 2026-12-01
**Result: matches the contract mapping (-x, z, y) exactly. The naive mapping is ruled out.**
- Root imported as a Model named `TITAN_AxisProbe`, so `scene.name` = asset id works.
- Each named part came in as its own child Model, with the names kept.

| Part | Measured centre (studs) | Contract prediction | Naive prediction |
|---|---|---|---|
| PROBE_POST_PLUS_X (red) | X -6.43, Y 6.07, Z 0.00 | X -6.43 | X +6.43 |
| PROBE_ARROW_MINUS_Y (blue) | centre Z -2.86, Z range -5.00..-0.71 (tip -5.00) | centre -2.86, tip -5.00 | tip +5.00 |
| PROBE_NUB_PLUS_Y (green) | X +4.28, Z +4.28 | (+4.28, +4.28) | (-4.28, -4.28) |
| PROBE_BASE | 14.28 x 0.71 x 7.14 at the origin | | |

So Blender +X (east) lands at Roblox -X, and Blender -Y (front) lands at Roblox -Z, which is Roblox's
forward (LookVector) direction. Model fronts therefore face Roblox forward with no extra turn. World data
in Roblox coordinates (x*3.57, z*3.57, -y*3.57) and module meshes (-x, z, y) differ by a mirror in X.
Account for this in the placement code: place module instances with a 180-degree yaw, or keep it in the
exporter.
