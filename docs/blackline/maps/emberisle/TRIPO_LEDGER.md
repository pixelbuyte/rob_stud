# Ember Isle: Tripo ledger

Account: the shared personal Tripo Studio account (also used by `ashwater-map`). Credit figures are reference
estimates from the skill's `credit-rules.md`, not live account charges.

Inputs: `docs/blackline/maps/emberisle/crops/<id>.png`, cut from `ref/asset_sheet.png` by
`py -3 tools/emberisle_crop_sheet.py --sheet`.

Mode for every job (same as the Ashwater batch the owner approved): `tripo_image_to_model`, Smart Mesh P1
(`Nexus-v1.0-20260214`, triangles, delivered as GLB), `texture: true`, `texture_quality: standard` (2K),
`delight: true`. Reference cost 35 + 10 = **45 credits per job**.

Rules: one job at a time, stable idempotency key `emberisle-<id>-v1`, never resubmit while a result is uncertain.

## Jobs (owner approved all 18 on 2026-12-07; all ran 10:18-10:51 UTC, one at a time, ~25-50 s each)

| # | Phase | Asset id | Lane | Face limit | Est. credits | Idempotency key | Task id | Status | Model id |
|---|---|---|---|---|---|---|---|---|---|
| 1 | A shared | container_stack | shared | 3000 | 45 | emberisle-container_stack-v1 | 01a25003-5e7e-7a06-b86e-fc8374a2a3f5 | success | 01a25003-e6b5-7aa6-be62-8031aceb969b |
| 2 | A shared | harbor_crane | shared | 6000 | 45 | emberisle-harbor_crane-v1 | 01a25005-ee41-70f3-a1aa-f4d891f3911d | success | 01a25006-5c16-7d45-8ada-67dfe89e8cf5 |
| 3 | A shared | patrol_boat | shared | 5000 | 45 | emberisle-patrol_boat-v1 | 01a25007-1a3e-7911-a7b6-8cfe20bc40ad | success | 01a25007-7f20-7701-b1af-d0dc25433be2 |
| 4 | A shared | jersey_barrier | shared | 800 | 45 | emberisle-jersey_barrier-v1 | 01a2500f-39d4-7ed2-aa9e-9a315ae06b37 | success | 01a2500f-aa64-7a24-8468-c18db7c9f70a |
| 5 | A shared | sandbags_crates | shared | 2500 | 45 | emberisle-sandbags_crates-v1 | 01a25010-2f69-74c7-a72d-c2c3c2e3416b | success | 01a25010-f89a-733c-b4db-bc9f402f7fe9 |
| 6 | A shared | fuel_tank | shared | 2500 | 45 | emberisle-fuel_tank-v1 | 01a25011-b32f-74bf-a426-1ef8ef5a2766 | success | 01a25012-4405-71f7-b3dd-c684e4f4d657 |
| 7 | A shared | generator | shared | 2000 | 45 | emberisle-generator-v1 | 01a25012-b38e-7af5-bd1b-3ceafa4e07b1 | success | 01a25013-56f8-7d7d-b312-9bc17f57c875 |
| 8 | A shared | floodlight_tower | shared | 2000 | 45 | emberisle-floodlight_tower-v1 | 01a25013-f504-7ea6-ae33-34d9047f0846 | success | 01a25014-6d0b-725f-bd81-554dff40bead |
| 9 | A shared | street_lamp | shared | 800 | 45 | emberisle-street_lamp-v1 | 01a25015-6b18-7e2b-b44e-8ff152d1188d | success | 01a25015-be88-78ee-a326-fd8dcefa4a74 |
| 10 | A shared | chain_fence | shared | 1000 | 45 | emberisle-chain_fence-v1 | 01a25016-a2c7-79b5-bf9a-17ca9e0b1fe4 | success | 01a25017-0fc7-7857-abdd-658f3ebacbc0 |
| 11 | A shared | palm | shared | 2500 | 45 | emberisle-palm-v1 | 01a25017-5eab-72c5-9b60-07c9f6b6a63e | success | 01a25018-179c-7753-9f4c-b0d333be2631 |
| 12 | A2 props | cable_winch | emberisle | 3000 | 45 | emberisle-cable_winch-v1 | 01a25019-a002-75c3-9876-d4b6bf25b9d0 | success | 01a2501a-1da9-7a56-ba6f-fcb153f797f6 |
| 13 | A2 props | armored_truck | emberisle | 5000 | 45 | emberisle-armored_truck-v1 | 01a2501a-c0d3-7596-a920-42583c2e6c16 | success | 01a2501b-3cac-789b-a7de-b9658b6f9506 |
| 14 | B buildings | red_base | emberisle | 12000 | 45 | emberisle-red_base-v1 | 01a2501b-8053-73cf-bd41-b5f96c5de7ef | success | 01a2501c-2b9a-7c53-9e92-d9a1a4d70a56 |
| 15 | B buildings | warehouse | emberisle | 8000 | 45 | emberisle-warehouse-v1 | 01a2501c-4bb6-76a1-b71e-b660d4421499 | success | 01a2501c-e1f2-794b-8930-96045fc9c642 |
| 16 | B buildings | resort_villa | emberisle | 10000 | 45 | emberisle-resort_villa-v1 | 01a2501d-07fa-7599-b298-fd4b3ffc9d63 | success | 01a2501d-a363-7b78-b61f-1d5db7149205 |
| 17 | B buildings | town_house | emberisle | 6000 | 45 | emberisle-town_house-v1 | 01a2501e-2c21-702e-a4a6-58b82bb72f2c | success | 01a2501e-ad40-7963-a5b4-5b73797cd872 |
| 18 | B buildings | tunnel_portal | emberisle | 5000 | 45 | emberisle-tunnel_portal-v1 | 01a25020-1fd7-7092-8039-5ea2056574f6 | success | 01a25020-96eb-707a-8f33-471a3c71e336 |

Total quoted: 18 jobs, **810 credits** (Phase A 495, A2 90, B 225).

Not sent to Tripo (built in Blender instead, free): BLUE base (the RED skin mirrored with its texture recoloured, as
the brief asks), arched bridge (long spans need a tiling module), volcano (Terrain), planter, hydrant + cone, road
barrier (simple shapes).

Running total spent (estimate): **810 / 810** (18 successful jobs, no retries, no failed or duplicate submissions).

Raw downloads (meshopt GLB, 2K colour texture) are in `assets/kit/<lane>/tripo_raw/<id>.glb`; `tools/blender/build_emberisle_kit.py` turns them into the stud-scaled modules.

## Volcano batch (owner approved "up to 1,500" in the emberisle-map session on 2026-12-09)

Inputs: `crops/volcano/<id>.png`, made by `py -3 tools/emberisle_crop_volcano.py --sheet` from
`ref/volcano_kit.jpg` (the owner's 5 x 4 prop sheet) and `ref/volcano_outside.jpg`. The sheet's stairs tile
becomes Studio parts, and the crate is already in the kit.

Tiers:
- **P2:** Smart Mesh P2 + 2K + PBR, 115 credits a job.
- **P1:** Smart Mesh P1 + 2K, 45 credits a job.

Rules:
- One job at a time.
- Idempotency key `emberisle-volcano-<id>-v1`.
- Never resubmit while a result is uncertain.
- Hard cap 1,500 credits.

Status: **18 of 18 done on 2026-12-09, 17:05-17:29 UTC.** About 1,230 credits by the tier rates above (an estimate; Tripo does not report a charge per task).
- Every task succeeded on its first submit. None were resubmitted or failed.
- Each model was exported as a GLB with 2048 textures and meshopt compression, then downloaded to `assets/kit/emberisle/tripo_raw/volcano/<id>.glb` (about 20 MB in all).
- All 18 are cleaned in Blender (`build_emberisle_kit.py`) and uploaded (ids in `tools/emberisle/kit_assets.json`).
  17 are placed; `tunnel_segment` is not, because its solid end disc would read as a wall you can walk through.
- Face limits: P2 jobs 4,000-8,000; P1 jobs 1,500-3,000.

| # | Asset id | Tier | Credits | Input | Status | Task id | Model id |
|---|---|---|---|---|---|---|---|
| 1 | mine_entrance | P2 | 115 | kit r2c1 | done, GLB downloaded | `01a25bc4-72a3-78cb-bcbc-34b4e67be4d0` | `01a25bc5-61d0-7767-9e2c-dde4c4cf0fa1` |
| 2 | watchtower | P2 | 115 | kit r3c1 | done, GLB downloaded | `01a25bc5-b880-77e0-ad29-f91a8498bee3` | `01a25bc6-998a-770b-93b4-b7d708388122` |
| 3 | freight_lift | P2 | 115 | kit r3c2 | done, GLB downloaded | `01a25bc6-fa2c-754d-bdcb-41696ebcfbbc` | `01a25bc7-ceda-771c-b669-026a6f4d4830` |
| 4 | cable_car | P2 | 115 | kit r3c3 | done, GLB downloaded | `01a25bc8-c2f1-7d9c-a0cb-9e0d7665e343` | `01a25bc9-ed70-7830-af9f-ea6d73556b03` |
| 5 | pipe_manifold | P2 | 115 | kit r4c1 | done, GLB downloaded | `01a25bca-ac79-71c8-90ed-8dd200aa9b35` | `01a25bcb-5ee1-7c97-a78f-edb3fcd122ed` |
| 6 | fan_generator | P2 | 115 | kit r4c2 | done, GLB downloaded | `01a25bcb-dcb4-7eed-8db0-f8ba36bd0cf1` | `01a25bcc-ec03-7209-be4c-47ed9c8d20e5` |
| 7 | boulder | P1 | 45 | kit r1c1 | done, GLB downloaded | `01a25bcd-1f23-7420-8b75-a688e0493b06` | `01a25bcd-b52f-78c1-b075-d4674ff0d8d4` |
| 8 | cliff_chunk | P1 | 45 | kit r1c2 | done, GLB downloaded | `01a25bce-3912-7a53-b3d2-1f295f41d03c` | `01a25bce-c713-765d-9aa7-b9ce67c26d4d` |
| 9 | lava_slab | P1 | 45 | kit r1c3 | done, GLB downloaded | `01a25bcf-48f0-78e3-92fa-8e0c362939df` | `01a25bcf-e978-7142-aa46-ec885b0cd8f4` |
| 10 | sulfur_rock | P1 | 45 | kit r1c4 | done, GLB downloaded | `01a25bd0-542d-7b87-9a44-7fd7c9dbad09` | `01a25bd0-ff5c-799f-b5fa-2ebd3e72281d` |
| 11 | lava_channel | P1 | 45 | kit r1c5 | done, GLB downloaded | `01a25bd1-526b-7714-a0bd-917a41c45345` | `01a25bd2-0d61-7f13-821b-92c21b38571c` |
| 12 | tunnel_segment | P1 | 45 | kit r2c2 | done, GLB downloaded | `01a25bd2-4e48-76e4-9211-24a4ff99f132` | `01a25bd2-e55b-79eb-a4d4-aebc7586fc73` |
| 13 | blast_door | P1 | 45 | kit r2c3 | done, GLB downloaded | `01a25bd3-5b84-7742-83b9-f860c5777ddc` | `01a25bd3-ea27-7d87-93b3-08ce8761a8c3` |
| 14 | vault_door | P1 | 45 | kit r2c4 | done, GLB downloaded | `01a25bd4-565c-7b79-9118-a6bb78126802` | `01a25bd4-dbf9-71d7-80fc-c43261905f41` |
| 15 | wellhead | P1 | 45 | kit r2c5 | done, GLB downloaded | `01a25bd5-64da-7ede-96f7-25283d6ee66d` | `01a25bd5-f022-7939-9b2c-dd692d25ecc6` |
| 16 | pylon_top | P1 | 45 | kit r3c4 | done, GLB downloaded | `01a25bd6-73be-7589-90c1-5f9a10079c0f` | `01a25bd7-3772-75b8-98a2-5c6f2d07551c` |
| 17 | console | P1 | 45 | kit r4c3 | done, GLB downloaded | `01a25bd7-82a4-7032-95a9-81395fa6ed9f` | `01a25bd8-1225-714d-8044-43512a8fb25b` |
| 18 | beacon | P1 | 45 | kit r4c5 | done, GLB downloaded | `01a25bd8-8fc4-7c39-810e-4d3b7d865ca7` | `01a25bd9-16ca-7c2a-85f0-e5d74a7e04ca` |
| 19 | geo_plant | P2 | 115 | outside view, 340 x 125 px aerial | **not generated:** built from parts and kit pieces (EmberIsleBuilder `GeoPlant`, 2026-12-10) | | |
| 20 | summit_station | P2 | 115 | outside view, 135 x 55 px aerial | **not generated:** the lift exit, summit deck, beacons and the pylon_top cable line stand in for it | | |

The 18 jobs total **1,230 credits**. Rows 19–20 (230) are held until there is a clean, isolated picture
of each. With them, the batch is 1,460, inside the 1,500 cap. If no clean picture turns up, the plant and summit
station get built from the kit pieces and Studio parts instead.
