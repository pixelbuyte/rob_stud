# TITAN image plan — Higgsfield, hard cap under 50 credits

Written 2026-12-01 before any generation. Every generation is logged in `IMAGE_MANIFEST.json` (model, prompt,
cost, job id, file). Balance at start: **225.22 credits** (ultra plan). Budget for this set: **< 50**, planned **33**.

## 1. Model comparison (quotes from `estimate_image_cost`, 2026-12-01)

| Model | Setting | Credits / image | Refs | Use here |
|---|---|---|---|---|
| Z Image | default | 0.15 | no | rejected: no reference images, stylized/fast, weak on maps |
| **Seedream 5.0 Flash** | 2k | **0.50** | up to 10 | **concept + street-level images** (cheap, 2k, accepts refs) |
| GPT Image 2.6 | low 2k | 1.25 | up to 16 | backup |
| GPT Image 2.6 | medium 2k | 1.75 | up to 16 | backup for text-heavy sheets |
| FLUX.2 pro | 2k | 1.50 | yes | not needed |
| Nano Banana 2 | 1k / 2k | 1.50 / 2.00 | yes | not needed |
| **Nano Banana Pro** | 1k / 2k | **2.00** / 2.00 | up to 14 | **geography-locked maps and sheets** (best text + diagrams, follows a reference map) |
| Nano Banana Pro | 4k | 4.00 | up to 14 | rejected: 2x cost; code maps already carry the exact detail |
| Seedream 5.0 Pro | 2k | 2.50 | yes | rejected: dearer than Nano Banana Pro for the same job |

Decision: **Nano Banana Pro 2k (2 cr)** for the 10 images that must match the master geography or contain
labels/diagrams; **Seedream 5.0 Flash 2k (0.5 cr)** for 25 look-and-feel images. No 4k.

## 2. Geography lock

The precise maps are drawn by code from `05_WORLD_DATA` (zero credits): master map, district boundaries, elevation,
transport, underground, chunk grid, accessibility, gameplay areas (`*_CODE_001`). For the AI map images, the
**code-drawn reference** `00_MASTER_WORLD/TITAN_WORLD_REFERENCE_FOR_AI_001_crop.png` (relief + water + roads + rail,
no text) is uploaded and passed as an image reference, so the AI can only restyle, not relocate, the geography.
Aerial/district images also receive the reference and a prompt built from the district data (positions, landmarks,
palettes). Rejected images are logged as rejected, not deleted.

## 3. Planned images (priority order)

| # | File | Model | Cr | Content | Data source |
|---|---|---|---|---|---|
| 001 | 00_MASTER_WORLD/TITAN_WORLD_MASTER_AI_001 | NB Pro 2k | 2 | Illustrated master map, labels, legend, grid A-H/1-8 | ref crop + district list |
| 002 | 01_SATELLITE_MAPS/TITAN_WORLD_SATELLITE_001 | NB Pro 2k | 2 | Satellite-style top-down, same geography, no labels | ref crop |
| 003 | 00_MASTER_WORLD/TITAN_WORLD_AERIAL_001 | NB Pro 2k | 2 | Cinematic oblique aerial from the south over Aster Bay | ref crop + landmarks |
| 004 | 03_DISTRICT_MAPS/TITAN_D01_DOWNTOWN_AERIAL_001 | NB Pro 2k | 2 | Downtown core D01/D02/D04/D34/D11 with Titan Spire | district data |
| 005 | 03_DISTRICT_MAPS/TITAN_D07_D09_D10_INDUSTRIAL_COAST_001 | NB Pro 2k | 2 | Ironworks, harbor, container terminal, bay bridge | district data |
| 006 | 09_UNDERGROUND/TITAN_UNDERGROUND_CUTAWAY_001 | NB Pro 2k | 2 | Isometric cutaway: Union Plaza, mall B1/B2, metro B3/B4 | underground_network |
| 007 | 00_MASTER_WORLD/TITAN_WORLD_ISOMETRIC_001 | NB Pro 2k | 2 | Isometric 3D master map | ref crop |
| 008 | 04_ARCHITECTURE/TITAN_STYLE_GUIDE_001 | NB Pro 2k | 2 | Regional architecture + palette sheet (8 regions) | district palettes |
| 009 | 12_MODULAR_ASSETS/TITAN_ASSET_OLDTOWN_KIT_PRODUCTION_001 | NB Pro 2k | 2 | Old-town masonry kit, 8 production stages | asset_registry |
| 010 | 03_DISTRICT_MAPS/TITAN_D03_VD01_OLDTOWN_AERIAL_001 | NB Pro 2k | 2 | Validation district VD-01 aerial | VD-01 spec |
| 011-035 | 18_GAMEPLAY_PERSPECTIVES/, 06_BUILDING_INTERIORS/, 15_DESTRUCTION_STATES/, 17_WEATHER/ | Seedream 5.0 Flash 2k | 0.5 each = 12.5 | First-person street views, interiors, district moods, weather sheet, damage states | district data |

**Planned total: 20 + 12.5 = 32.5 credits.** Retry reserve: 8 credits (only for images that contradict the data).
**Hard stop: 45 credits spent**, leaving margin under 50.

## 4. Style block appended to every prompt
"Original fictional location, premium stylized realism for a Roblox game: medium-poly architecture with beveled
edges, clean PBR materials, believable weathering, strong silhouettes, atmospheric light; human scale for a
5-stud (1.45 m) avatar; no logos, no brand names, no real-world landmarks, no text unless requested."

## 5. Acceptance check per image (owner directive 3 s.22)
Matches master geography? Right district? Believable proportions? Reconstructable? Doors/stairs accessible?
Materials match the palette? Avoids generic grey boxes and neon overload? Useful for development? Result recorded
per image in `IMAGE_MANIFEST.json` (`review`).
