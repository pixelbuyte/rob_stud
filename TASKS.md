# TASKS.md

The plan and its reasons are in `DEVELOPMENT.md`. Each asset has its own 12-step tracker in
`blackline/assets/<category>/<id>/TRACKER.md`.

## Active

| Task | Owner | Notes |
|---|---|---|
| Two-client test of weapons and rig; gadget system (Recon Drone, Breaching Charge) | main | M1.5–M1.6 |
| Firearms: AR-47 Vandal → R-90 Striker → SG-12 Breaker → DMR-14 Hunter → Titan-12 | BLACKLINE · Guns | AR-47 first, then hand off |
| Gear: Shadow Tanto → Recon Drone → Breaching Charge → Phantom Karambit | BLACKLINE · Melee + gadgets | |
| Interactive test room kit (Blender), then Environment services (Luau) | BLACKLINE · Destruction kit | M2 |

## Assets (steps done / 12)

| Asset | Category | Lane | Steps |
|---|---|---|---|
| AR-47 Vandal | weapons | Guns | 10/12 (in game; held, fired, reloaded solo) |
| R-90 Striker | weapons | Guns | 0/12 |
| SG-12 Breaker | weapons | Guns | 0/12 |
| DMR-14 Hunter | weapons | Guns | 0/12 |
| Titan-12 | weapons | Guns | 0/12 |
| Shadow Tanto | melee | Gear | 10/12 (in game; held and swung solo) |
| Phantom Karambit | melee | Gear | 0/12 |
| Objective Breaching Charge | gadgets | Gear | 0/12 |
| Recon Drone | gadgets | Gear | 0/12 |
| Test room kit (wall, glass, door, chair, switch, lamp, crate, desk) | destruction | Destruction | 0/12 |

## Upcoming

* Third-person world model with IK; weapon switching; starter loadout (M1.3–M1.4).
* Studio import and rigging of each asset as it lands (M1.5).
* Two-client TDM test on Blacksite (M1.6).

## Blocked / needs the owner

* None yet. Publishing, developer products and Robux spending all wait for an explicit yes.

## Done

* 2026-11-28 (main): data-driven weapon framework. `src/shared/Weapons/` holds Registry (5 guns + 2 melee), ProxyRigs,
  RigBuilder, Spread and RigData; `WeaponSystem` (server); Weapon, Viewmodel and CharacterRig controllers (client).
  Verified in a solo Studio play test:
  * the AR-47 fires at its 600 rpm with server-acked ammo;
  * the reload animates the mag and the left hand;
  * slot switching keeps client, server and HUD in sync;
  * the knife swings;
  * bots and a dummy hold the real AR-47 two-handed through IK.
* 2026-11-28 (main): `tools/blackline/rig2luau.mjs` converts every lane's `rig.json` into `RigData` modules.

* 2026-11-28: git initialised. Brief, 34 reference sheets and 7 audit reports saved under `docs/blackline/`. Asset
  contract and tracker template written.
