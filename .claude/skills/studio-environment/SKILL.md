---
name: studio-environment
description: Use when planning, blocking out or dressing a map for any Roblox game in this repo - reading a reference into a block-out, zones and routes, props that tell a story, modular kits, data-driven placement, terrain, lighting, materials and the environment VFX budget.
---

# Environment and level design

Read the active game's `GAME.md` first: it names the pipeline, the map source of truth and the
palette. Game folders override this skill. Palette, fonts, UI and the banned list are in
`studio-art`; Rojo vs Studio MCP and placement rules are in `studio-build`. Check numbers with
`studio-map-qa` and looks with `studio-visual-review`.

## Order of work

1. Read the reference (below) into a top-down sketch with stud dimensions.
2. Graybox: floors, routes and landmarks only, Theme colours, one material. Run `studio-map-qa`.
3. Stop for a playtest. Fix sightlines and routes before adding any detail.
4. Then lighting, materials, props and VFX, in that order. Stop when the frame reads.

## Reference image to block-out

| Look for | Write down |
|---|---|
| Landmarks | The 1–3 tallest or brightest shapes. Each gets one silhouette and a name in the map data |
| Sightlines | What the camera sees from spawn: goal, route, danger. Draw them as lines on the sketch |
| Silhouettes | Shapes that read as solid black against the sky. One distinct silhouette per zone |
| Value structure | Squint: dark, mid, light masses. The lightest, highest-contrast area is the focal point |
| Scale | Count R15 characters (about 5 studs tall) to size doors, rails, ledges and props |
| Camera | Horizon height says ground-level or aerial. Re-frame for the default third-person camera |

Round every size to the kit grid. Store the image and its provenance in the game's docs (e.g.
`games/<name>/docs/reference/`). AI-generated references are mood only (`studio-visual-review`).

## Zones, routes and affordances

- One zone, one job: safe/spawn, task, hazard, goal. Name each zone in the map data.
- The main route is the widest, flattest and best-lit path. It leaves spawn pointing at the goal.
- Prefer loops to dead ends. A dead end pays off with a view or a reward.
- Teach by shape first: a ramp says walk up, a rail says edge, a gap in a rail says exit here, a
  block in the interactable colour says use me. Colour means only what Theme says (TIDELIFT:
  yellow machinery, blue high path, red danger).
- Telegraph danger with shape, text and sound, not colour alone (`DESIGN_RULES.md` section 2).

## Environmental storytelling

- Every prop answers "who works here and what just happened?" (TIDELIFT docks: bollards, mooring
  lines, life rings on rails, a tide gauge, hazard stripes at drop edges).
- Cluster props in 2–3 groups at landmarks and zone edges. Leave routes, prompt radii, spawn and
  sightlines clear. Open floor is part of the design.
- One story per zone. Wear goes where people walk and machines run; nothing is evenly dirty.
- Props never block the route or the camera. Decoration is non-colliding unless it is a real
  obstacle the route was designed around.
- Add a prop only if the graybox already reads without it.

## Modular kits

| Piece | Grid (studs) | Rule |
|---|---|---|
| Floor | 4 × 4 module, tops on whole studs | Same top Y for floors that connect (TIDELIFT dock, catwalk, ferry all Y 12) |
| Wall | 1 thick, heights in steps of 4 | Interiors at least 12 tall so the camera fits |
| Opening | At least 8 wide × 10 tall | Wider than the route that leads to it |
| Trim | 0.2–0.5 | Inset or sunk; never coplanar with the surface it covers |
| Rail | Posts every 4–8, bar 3–3.5 high | Openings match route width |

- 4-stud module (matches the terrain voxel), 1-stud sub-grid, 90-degree rotations.
- Pivot at bottom centre, PrimaryPart set, placed by pivot. Snap pieces, never eyeball them.
- Variety comes from layout, lighting and a few hero pieces, not from more kit pieces.

## Data-driven placement

- Generated geometry comes from a data module plus a builder (TIDELIFT: `MapSpec` read by
  `MapBuilder`). Never hand-place parts the builder owns.
- One typed record per piece kind (`SlabSpec`, `RampSpec`, `RailSpec`...). Add a new type rather
  than bending an old one.
- Scatter by rule (every N studs along a rail, at corners, inside a zone) with
  `Random.new(seed)`, the seed stored in the data module. Never `math.random` for layout.
- Exclusion zones: routes at full width, prompt radii, spawn, moving-part swept volumes.
- Record future zones in data (TIDELIFT `MapSpec.Future`) so later work keeps the layout.

## Terrain or parts

| | Parts | Terrain |
|---|---|---|
| Source of truth | Data module rebuilds it exactly | Not synced by Rojo; generate it from data in code (`Terrain:FillBlock`, `FillBall`) or keep it in the place file |
| Shapes | Hard surface, stud-exact | Organic (cliffs, shores, hills), 4-stud voxels |
| Water | Non-colliding part plane, no swimming (TIDELIFT) | Terrain water: swimming and waves change fall and reset rules |
| Use for | Every gameplay surface | Backdrop and edges players never need to cross |

## Lighting

- `Lighting.Technology`: Future gives local lights shadows and the best look; ShadowMap is cheaper
  with sun shadows. Scripts cannot set it: write it in the game's setup docs and playtest steps.
- Tell one light story per map: time of day, one key direction, one fill. TIDELIFT runs
  `ClockTime` 14.5 because 17.8 looked too dark in the first Studio pass. Low sun is moody but dark
  on phones; test before keeping it.
- `Ambient` and `OutdoorAmbient` come from Theme and are never (0, 0, 0). Shadows stay readable.
- `Atmosphere` adds depth and hides the map edge (start near Density 0.3). With an Atmosphere
  present, the legacy `FogStart`/`FogEnd` are ignored.
- Post effects stay subtle: small ColorCorrection contrast and desaturation, little or no Bloom,
  no DepthOfField or Blur on gameplay views.
- The goal is the brightest, highest-contrast thing in view. No neon-lit floors, no light used
  only for colour.
- Local lights point players at something. Keep shadow-casting local lights to a few per view.

## Materials

- Matte built-ins by role: Concrete floors, Slate walls and rims, Metal machinery, SmoothPlastic
  for zones, buttons and painted hulls. Same role, same material, everywhere.
- 3–4 materials per view. Reflectance 0. No Neon, Glass or ForceField on walkable surfaces.
- `MaterialVariant` and `MaterialService` overrides need uploaded textures: only with the owner's
  approval, asset IDs and licence recorded (CLAUDE.md rules 5 and 6). Otherwise built-ins only.

## Environment VFX budget (starting values, tune with MicroProfiler)

| Effect | Budget | Rule |
|---|---|---|
| ParticleEmitter | At most 6 ambient emitters per view; Rate × Lifetime under ~60 live particles each | Live particles ≈ Rate × average Lifetime. Spray at the waterline, steam at machines |
| Beam | At most 8 per view, lowest Segments that reads | Cables, light shafts, guide lines |
| Water | One non-colliding plane, Transparency ~0.35, CastShadow off | Motion from a few edge emitters, not a full-surface effect |
| Local lights | At most 4 with Shadows on per view | Point at goals and hazards |

- Every effect means something or places you somewhere. No ambient sparkles.
- Textures: built-in defaults or owner-approved uploads only. No screen shake or strobing; add a
  reduced-motion option before anything sways.

## Before you finish

The graybox reads without props, `studio-map-qa` passes, and `studio-visual-review` has run on
owner screenshots, or is listed as pending. Report with the done report from `CLAUDE.md`.
