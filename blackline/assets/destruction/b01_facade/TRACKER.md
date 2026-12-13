# B-01 Assembly Hall asset tracker

Source sheets were the user's third and fourth photos, Building Slash System and Building Slash in Action. Lane is destruction art. Regenerate with Blender 5.2 using the command in `blackline/blender/destruction/build_b01.py`.

| # | Step | Owner | Status | Evidence |
|---|---|---|---|---|
| 1 | Reference | art | Done | Industrial grey cladding, dark frame, orange roof rails, clerestory glazing, B-01 sign, removable panel bay |
| 2 | Blockout | art | Done | 32 × 18 × 22 studs before trim, 24 × 16 bay, 4 × 4 tile pitch |
| 3 | Geometry | art | Done | Fixed Body, 24 separate Debris pieces and four optional state meshes |
| 4 | Details | art | Done | Inset louvers, mullions, rail joints, stencil geometry, stripes and side braces |
| 5 | UVs | art | Partial | Intentional overlapping UVs for repeated trim swatches. No unique lightmap unwrap. |
| 6 | Materials | art | Done | 1024 frame and 512 panel trim atlases, each with embedded base color, metallic/roughness and normal maps |
| 7 | Optimization | art | Partial | Body 2,400 triangles, state meshes individually 1,320 / 1,672 / 1,452 / 616. Fixed trim has boxed surfaces. Combined frame and state can exceed 3,000. |
| 8 | Pivots and state tests | art | Pending | Fresh GLB import verified all 33 names, pivots, triangle counts and material textures. Building uses S_Center at bay center and S_Grip at base datum, no handheld checks. |
| 9 | Cycles renders | art | Partial | Inspected renders/hero_wide.png. Complete rail outline and bay visible. CPU, 48 sample cap, 1280 × 720. Additional renders queued for review. |
| 10 | Roblox import | integration | Pending | Confirm scales and part pivots in Studio. |
| 11 | Gameplay placement | integration | Pending | Use assembled export for removable tiles. |
| 12 | Multiplayer verification | integration | Pending | Check reset, visibility and collision separately. |

## How to use

- `b01_facade_assembled.glb` is the display version. It contains Body and 24 independent tiles. Leave the fixed shell in place.
- `b01_facade.glb` is the full library. Its meshes intentionally occupy the same space. Show Body plus one state, or Body plus the tile group. Keep Col_ proxies invisible. Keep alternate groups off together with their collisions.
- The tile pivots and bounds in `b01_facade.rig.json` use Blender coordinates in studs. Column 0 starts at X = −10 and advances by 4. Row 0 starts at Z = 3 and advances by 4. All centers lie at Y = 0. Convert each (x, y, z) to (−x, z, y) for Roblox. The front faces −Y and the origin is the midpoint of the facade at floor level.
- This is a stylized closed shell for an interactive facade, with no furnished interior. The glazing is opaque. Unlike the sheet, all removable tiles are concentrated in a single central bay. Dust, effects, animation, and live logic are outside this art export.
- The tracker uses the existing destruction generator's twelve stages because the source template was unavailable offline.

