# Ashwater Caldera: Tripo ledger

Account: the shared personal Tripo Studio account (also used by `emberisle-map`). Credit figures are the
reference estimates from the skill's `credit-rules.md`, not live account charges.

* Approved by the owner on 2026-12-07: 10 props, Smart Mesh P1 (`Nexus-v1.0-20260214`, triangles) + 2K texture,
  45 credits each, **450 credits total**.
* Shared generic props (containers, harbor crane, patrol boat, barriers, sandbags, crates, fuel tank, generator,
  floodlight tower, street lamp, fence, palm) are built by `emberisle-map` under `assets/kit/shared/` and are not
  paid for here.
* One job at a time. Each job has a stable idempotency key; never resubmit while a result is uncertain.

| # | Asset id | Tool | Mode | Face limit | Est. credits | Idempotency key | Task id | Status | Model id | File |
|---|---|---|---|---|---|---|---|---|---|---|
| 1 | aw_boat_hull | text_to_model | P1 + 2K tex | 5000 | 45 | ashwater-aw_boat_hull-v1 | `01a24ffe-4236-75af-aec1-645542945de6` | success | `01a24ffe-cca0-76d5-b111-b98ea1f7b079` | tripo_raw/aw_boat_hull.glb |
| 2 | aw_winch | text_to_model | P1 + 2K tex | 3000 | 45 | ashwater-aw_winch-v1 | `01a25004-6428-7145-a227-c94accf2de4c` | success | `01a25004-f713-7b2d-8a5f-f0dd21b82740` | tripo_raw/aw_winch.glb |
| 3 | aw_relay_tower | text_to_model | P1 + 2K tex | 4000 | 45 | ashwater-aw_relay_tower-v1 | `01a25010-9e52-7560-99ba-082247c65b06` | success | `01a25010-fd07-7dea-b75a-fff79dddc37e` | tripo_raw/aw_relay_tower.glb |
| 4 | aw_reception_desk | text_to_model | P1 + 2K tex | 2500 | 45 | ashwater-aw_reception_desk-v1 | `01a25012-6a5c-711a-854e-2495a68e992f` | success | `01a25012-ec36-727a-b668-9231fbce978f` | tripo_raw/aw_reception_desk.glb |
| 5 | aw_lobby_sofa | text_to_model | P1 + 2K tex | 2000 | 45 | ashwater-aw_lobby_sofa-v1 | `01a25015-6301-7185-8eff-136a27d09e47` | success | `01a25016-251c-7ed5-844d-5106cfec3849` | tripo_raw/aw_lobby_sofa.glb |
| 6 | aw_market_stall | text_to_model | P1 + 2K tex | 3000 | 45 | ashwater-aw_market_stall-v1 | `01a2501e-9de6-735d-8283-f08beb60ff94` | success | `01a2501f-22e6-75b7-b5aa-adfbc8aceb04` | tripo_raw/aw_market_stall.glb |
| 7 | aw_rock_a | text_to_model | P1 + 2K tex | 2000 | 45 | ashwater-aw_rock_a-v1 | `01a25020-2ec1-73ad-a9e9-e780730f3d56` | success | `01a25020-b5f8-7733-ad7b-41ab26a4d1c8` | tripo_raw/aw_rock_a.glb |
| 8 | aw_rock_b | text_to_model | P1 + 2K tex | 2000 | 45 | ashwater-aw_rock_b-v1 | `01a25025-a18f-79d8-8c1a-98fe93e1dd38` | success | `01a25026-1d67-7d9d-9f5d-75228c7a86a0` | tripo_raw/aw_rock_b.glb |
| 9 | aw_tetrapod | text_to_model | P1 + 2K tex | 1500 | 45 | ashwater-aw_tetrapod-v1 | `01a25029-2fae-7c3e-9917-37cf545fb064` | success | `01a25029-baeb-787d-9e5a-aeb8272b2fdd` | tripo_raw/aw_tetrapod.glb |
| 10 | aw_buoy | text_to_model | P1 + 2K tex | 1500 | 45 | ashwater-aw_buoy-v1 | `01a25318-00ea-73ae-9aeb-fe756385f91d` | success | `01a25318-a41b-72ad-8313-7177c6cdbaa0` | tripo_raw/aw_buoy.glb |

Running total spent (estimate): 450 / 450.
