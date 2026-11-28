# DEVELOPMENT.md: BLACKLINE roadmap

The brief is `docs/blackline/BRIEF.md`. Seven read-only audits of the starting point are in `docs/blackline/audit/`.
This file records the order of work and the decisions taken. `TASKS.md` tracks the day-to-day work.

## Starting point (2026-11-28)

What already works (the CROSSWIRE build):

* A server-authoritative 4v4 shooter with one automatic blaster: validated fire, ammo, reload and line of sight.
* Bots.
* A HUD.
* Map rotation over five maps: Floodline (Core mode), and Blacksite, Frostline, District 09 and Canal Ward (team
  deathmatch).
* About 6.7k lines of strict Luau with no require cycles.
* Blender generators for all four gem maps.

What's missing for BLACKLINE:

* Every system outside the match: menus, data, economy, shop, progression.
* A weapon framework that supports more than one weapon.
* Arms and viewmodel.
* Interaction and destruction.
* Tests.

## Decisions (made without asking, per the brief's "make sensible decisions"; change them in this file if needed)

| Topic | Decision | Why |
|---|---|---|
| Weapon art style | The chunky sci-fi blaster sheets (orange, white, black; "nonfunctional, exterior mesh only") | Every one has a full 8-stage sheet, the designs are clearly original, they read well on blocky R15, and they can be built by script |
| First weapons | AR-47 Vandal (rifle), R-90 Striker (close-range rifle), SG-12 Breaker (shotgun), DMR-14 Hunter (marksman), Titan-12 (sidearm) | One of each category. The owner said "pick a few, not all" |
| First melee | Shadow Tanto, then Phantom Karambit, each with the sheets' four skin tiers | The tanto is flat planes, so it proves the pipeline fastest |
| First gadgets | Objective Breaching Charge, Recon Drone | The charge pairs with destructible walls; the drone exercises a real moving rig |
| Titan-12, ACR-8 Sentinel | Treated as sidearms | Their sheets draw pistols, even though the brief lists a shotgun and a rifle |
| Viewmodel animation | Procedural, driven by code: arms solve to the weapon's Grip and Support sockets, and the mag, bolt and slide move on Motor6Ds | No animation uploads, works for every weapon from data, and you can tune it live |
| Third-person hold | `IKControl` drives both hands to the world model's sockets | Two-handed holds without authored animations |
| Destruction | Pre-fractured Blender states swapped by the server (see `docs/blackline/audit/07_docs_destruction.md`) | Brief requirement; runtime fracture is too slow for instant player input |
| Repo | git initialised 2026-11-28. Generated GLBs, renders and textures are ignored | 1.8 GB of rebuildable output lives inside OneDrive |

## Milestones (the brief's order: playable first, then expand)

### M1: playable multiplayer TDM with real weapons

1. Data-driven weapon framework: a registry in `src/shared/Weapons/`, per-weapon stats, fire modes, spread, recoil,
   ADS, server validation per weapon.
2. First-person viewmodel rig, procedural: equip, ADS, recoil, sway, bob, sprint, reload with the mag on a Motor6D,
   inspect.
3. Third-person world model plus IK.
4. Weapon switching with primary, secondary and melee slots, plus a fixed starter loadout.
5. Import the five firearms, one melee and the breaching charge into Studio; rig them from `rig.json`.
6. Two-client TDM test on Blacksite.

### M2: interactive test room

1. Blender kit:
   * a wall with 4 damage states and debris;
   * glass with 3 states;
   * a door with a hinge;
   * a chair;
   * a light switch and lamp;
   * a crate and desk.
2. Server services: interaction, destruction, physics props, reset, and late-join sync.
3. Multi-client test.
4. Only after that test passes, integrate into Blacksite, District 09 and Frostline.

### Later (in the brief's phases 1, 3–7)

* Player data (ProfileStore).
* Main menu and lobby.
* Map voting.
* Further modes: FFA, Domination, Hardpoint, Gun Game.
* Gunsmith and attachments.
* Progression and mastery.
* Economy, crafting, shop with cart, missions.
* Social, seasons, audio pass, settings and accessibility, analytics.
* Release prep.

Owner-only steps: developer products, publishing, the content questionnaire, animation and audio uploads.
