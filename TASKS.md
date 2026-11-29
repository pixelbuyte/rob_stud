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
| R-90 Striker | weapons | Guns | 10/12 (imported; equip with /cwgun r90_striker) |
| SG-12 Breaker | weapons | Guns | 11/12 (in game: fires 9 pellets, pump racks with the left hand on it) |
| DMR-14 Hunter | weapons | Guns | 11/12 (in game: scope overlay at full ADS, FOV 30) |
| Titan-12 | weapons | Guns | 11/12 (imported; held in first and third person) |
| Shadow Tanto | melee | Gear | 10/12 (in game; held and swung solo) |
| Phantom Karambit | melee | Gear | 10/12 (imported; renders finishing) |
| Objective Breaching Charge | gadgets | Gear | 11/12 (in game: B mounts it on a wall; clamps, arming blink, breach) |
| Recon Drone | gadgets | Gear | 11/12 (in game: G deploys; rotors spin, gimbal tilts, scans mark enemies) |
| Test room kit (9 modules) | destruction | Destruction (Blender) + Environment services (Luau) | 11/12 (wired in; `/cwenv room` builds the room with real meshes; a charge-strength hit breaches the wall; self-test 13/13 in the live game) |

## Upcoming

* Interaction prompts (doors, switch, lamp) and late-join sync need a two-client test.
* Import SG-12, DMR-14 and Titan-12 as the Guns lane finishes them (`node tools/blackline/rig2luau.mjs`, then File >
  Import with the GemMap preset into `ReplicatedStorage.BlacklineAssets.<Weapons|Melee|Gadgets>`).

* Third-person world model with IK; weapon switching; starter loadout (M1.3–M1.4).
* Studio import and rigging of each asset as it lands (M1.5).
* Two-client TDM test on Blacksite (M1.6).

## Blocked / needs the owner

* None yet. Publishing, developer products and Robux spending all wait for an explicit yes.

## Done

* 2026-11-29 (main): player controls rework (BLACKLINE Player Controls Build System).
  * Touch layout: thumbstick bottom left with SPRINT above it. Large orange FIRE pad that keeps turning the camera
    with the firing thumb. AIM (toggle), RELOAD and GADGET around FIRE, JUMP and CROUCH below; the default jump is
    hidden.
  * Hotbar on every platform: health, weapon slots with ammo, gadget cooldowns; key hints on desktop.
  * Crouch (C / B / touch): client camera drop and slower movement. Other players don't see the pose yet.
  * The Recon Drone is now piloted: Scriptable camera, stick or WASD moves, drag or mouse looks, UP/DOWN/EXIT, and a
    RECON FEED battery bar. The server validates speed, range, ceiling and walls.
  * Verified in Studio (desktop, and the iPhone 17 Pro emulator):
    * fire while dragging turns the view;
    * a drag across AIM no longer triggers it (fixed after the test);
    * drone launch, climb, look and exit;
    * drone shot down returns to on foot;
    * death while flying respawns cleanly (camera, jump and walk speed restored);
    * the mode change clears aim.
  * Not verified on a device: menu-while-firing (code path only) and real-phone performance.
  * Screenshots and asset contact sheets are in `docs/blackline/showcase/`.

* 2026-11-29 (main): two-player Studio test passed: weapons, weapon switching, and breached-wall state and collision synced between clients. Gun wobble fixed. Published to Roblox at the owner's request (place version 48).

* 2026-11-28 (main): data-driven weapon framework. `src/shared/Weapons/` holds Registry (5 guns + 2 melee), ProxyRigs,
  RigBuilder, Spread and RigData; `WeaponSystem` (server); Weapon, Viewmodel and CharacterRig controllers (client).
  Verified in a solo Studio play test:
  * the AR-47 fires at its 600 rpm with server-acked ammo;
  * the reload animates the mag and the left hand;
  * slot switching keeps client, server and HUD in sync;
  * the knife swings;
  * bots and a dummy hold the real AR-47 two-handed through IK.
* 2026-11-28 (main): gadgets.
  * `GadgetSystem` (server): Recon Drone (flight, LOS scan marks, can be shot down) and Breaching Charge (wall mount,
    arm, breach through the Environment hook).
  * `GadgetController` (client): rotor, gimbal and clamp animation, scan pulses, enemy outlines, cooldown HUD.
  * Verified in a solo play test. Place saved to Roblox as version 30.
* 2026-11-28 (main): `tools/blackline/rig2luau.mjs` converts every lane's `rig.json` into `RigData` modules.

* 2026-11-28: git initialised. Brief, 34 reference sheets and 7 audit reports saved under `docs/blackline/`. Asset
  contract and tracker template written.
