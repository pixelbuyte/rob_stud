# TITAN — Optimization and streaming budgets v1.0 (2026-12-01)

Machine-readable values: `05_WORLD_DATA/lod_config.json` and `collision_config.json`. Evidence:
`01_RESEARCH/ROBLOX_LARGE_WORLD_CONSTRAINTS.md` s.0 and s.10 (official figures marked OD there; derived budgets are
technically inferred [TI] and must be confirmed by the VD-01 tests).

## 1. Hard limits (officially documented)

| Limit | Value |
|---|---|
| Triangles per mesh | 20,000 (importer auto-simplifies above) |
| Part size per axis | 2,048 studs |
| Place file | 100 MB (target <= 70 MB) |
| Local light range | 120 studs |
| Texture max | up to 4096 documented; 4K disabled on low-end Android -> TITAN max 1024 |
| Server memory | 6.25 GiB + 100 MiB x players, keep < 50 % |
| Example baseline render budget | < 1,000 draw calls, < 1,000,000 triangles on screen |
| RenderFidelity bands | Highest < 250 studs, Medium 250-500, Lowest > 500 |
| Terrain extent | +/-128,000 studs; WriteVoxels <= 4,194,304 voxels per call |

## 2. Device tiers (radii are world-wide; tiers are handled by content density)

| Tier | Devices | Draw distance | Design rule |
|---|---|---|---|
| Low | mobile < 3.5 GB | 200-500 studs | no gameplay-critical sightline beyond 200 studs; landmarks via SLIM + Atmosphere |
| Mid | mobile >= 3.5 GB, low PCs | ~1,024 | engagements up to 800 studs (~225 m) |
| High | PC / console | 1,024 + SLIM horizon (~10x target) | vistas across the map |

## 3. Budgets per 125 m cell (446 studs; 16 cells per 500 m chunk), full-detail authoring

| Tier | Tris | Draw items | BaseParts | Shadowed lights | Lights | Unanchored props |
|---|---|---|---|---|---|---|
| T5_core (15 chunks) | 140k | 120 | 1,500 | 4 | 60 | 20 |
| T4_urban (33) | 110k | 100 | 1,200 | 4 | 45 | 20 |
| T3_industrial (47) | 90k | 80 | 1,000 | 3 | 30 | 15 |
| T2_suburban (45) | 70k | 70 | 800 | 2 | 25 | 15 |
| T1_rural (31) | 40k | 40 | 400 | 2 | 10 | 8 |
| T0_wild (85) | 25k | 25 | 250 | 1 | 4 | 4 |

Chunk counts come from `world_chunks.json` (derived). Per asset: hero building <= 60k tris / 8 meshes / 4 texture sets;
standard building <= 25k / 2 texture sets; prop <= 2k; kit piece target <= 10k.

## 4. Client and server targets

Client in the densest area: <= 40k BaseParts, <= 90k instances, P50 frame <= 33 ms on low-end mobile, <= 16.7 ms on PC.
Server: <= 600k Workspace instances at launch; memory < 50 % of the formula. Batching: each kit mesh uploaded once and
cloned (same MeshId + material) — never whole-district imports.

## 5. Streaming and LOD strategy

Instance streaming (Improved, Opportunistic, PauseOutsideLoadedArea, Min 128 / Target 1024). Chunks are Folders;
buildings are Atomic or Nonatomic Models; static shells use `LevelOfDetail = SLIM` (verify on a published place with
Team Create). Interiors stream with their building; sealed floors are a single LOD-less plate. Vehicles call
`RequestStreamAroundAsync` before spawns; air vehicles add one forward replication focus.

## 6. Terrain decision (D-015)

Voxel terrain over 64 km2 risks the place-size cap. Until test S03 measures it: MeshPart ground in cities (road and
pavement kits), terrain water for sea/lake/river, Expanded Terrain or MeshPart terrain tiles (<= 8k tris per 125 m tile)
for natural land — whichever S03/S04 prove smaller and faster.

## 7. Trade-offs (fidelity vs density vs accessibility)

- Every tier-A interior costs ~10-25k tris and 50-200 parts while streamed. Hence tiers B/C/D and the progressive
  quota; the densest core chunks get A-tier buildings only where gameplay routes pass.
- Shadows are the most expensive light feature: 4 shadowed lights per 256-stud area, everything else unshadowed.
- Transparency only 0/1 except glass/VFX (overdraw).
- Unanchored physics props: <= 50 awake per district; everything else anchored.
