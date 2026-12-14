# Dragon v2 (Monastery Roof Gnawer + Ash Dragon on Ashwater and Ember Isle)

One server system serves both maps. Tuning lives in `src/shared/Encounters/DragonConfig.luau`.

| File | Role |
|---|---|
| `src/server/Systems/RoofGnawerSystem.luau` | Orchestrator: anchors, spawn, damage in, defeat, claim hold, remotes, `/cwdragon` |
| `src/server/Systems/Dragon/DragonCore.luau` | Shared state, geometry, safe floor (water, lava, ledges), telegraph and fx helpers, safe knockback |
| `src/server/Systems/Dragon/DragonWild.luau` | Wild AI: targeting, flight lane, the five moves, Claw Snatch carry and drop |
| `src/server/Systems/Dragon/DragonRide.luau` | Mount, flight control, mounted HP pool, the six rider skills, crash landing, every end path |
| `src/server/Systems/Dragon/DragonBench.luau` | `/cwdragon bench [mounted]` HP benchmark |
| `src/server/Map/RoofGnawerModel.luau` | Placeholder model per variant (stone / basalt with ember seams), Throat, HitboxThroat |

Shared edits (each labelled `[DragonV2]`):
- `WeaponSystem`: world handlers get a 4th argument, the bot model. Also adds `setShieldHook`, which sends hits on a `DragonRider` character to the mounted pool.
- `BotSystem.benchBody`.
- `Config.Hazards.KillerNames.ash_dragon`.
- Header comments in `Net` and `DevCommands`.

## Variants and anchors

| | Monastery | Ashwater |
|---|---|---|
| Folder | `Encounters.RoofGnawer` | `Encounters.RoofGnawer` with `Variant="basalt"`, `ClawSnatch=true` |
| Look | Stone Roof Gnawer (`roof_gnawer` kit) | Ash Dragon: dark basalt, ember seams, horns and spine spikes, red membranes, yellow eyes (`ash_dragon` kit) |
| Flight lane | Generated: 6 points on an ellipse inside AirspaceZone, each with room for the body | Authored `FlightPoints/FP1..n` |
| Arrival / leave | Spawns on the Perch, rises away | Flies in from `Entrance`, leaves through `Exit` |
| Aggression | Base values | Cooldowns x0.8, pauses x0.7, damage x1.15, plus Claw Snatch |

**Ember Isle** runs the same Ash Dragon (`Variant="basalt"`, `ClawSnatch=true`). `src/server/Map/EmberIsleEncounters.luau` adds its anchors at runtime, from the `[EmberIsleEncounters]` block in `ArenaSystem.init`, so they survive every Ember Isle rebuild. They sit on the **south island**, the neutral flank between both bases:

- a round ember-cracked rest dais at layout (0, 240), with the LandingPad on it
- a basalt perch spire on the south shore (top Y 22)
- an authored FP1..6 lane at Y 44..52
- Entrance and Exit over the south sea

The required parts are Perch, CourtyardZone, AirspaceZone, LandingPad and RestSpot. Without the folder the system stays dormant. The server re-checks every 2 s for an Encounters folder that loads late.

Where the model lives: `workspace.BlacklineGadgets`. Shots still hit its hitboxes. Every wall or LOS query in the game excludes that folder, so bots can see and shoot a rider through the body, and muzzles near it are not refused.

## HP (why it no longer dies in one shot)

The real rifle is the AR-47 Vandal (bot weapon and starter primary):
- 21 damage per bullet, with no falloff inside 90 studs
- 600 rpm
- 64-round magazine (the `Config.Ammo` override)
- 2.1 s reload

One rifle firing nonstop for 10 s gets off 64 shots, reloads, then fires 15 more: 79 x 21 = **1659**.

- **Wild 3900**: 2 rifles deal 3318 in 10 s, and 3318 / 0.85 = 3903 (15% left after the bench).
- **Mounted 4900**: 2.5 rifles deal 4148, and 4148 / 0.85 = 4880. Three players firing nonstop take 9.9 s; two take 14.8 s.
- The old ride turned the hitboxes off, so the rider's own 100 HP was all that stood between them and death. Now the rider takes **no** damage while mounted. Every enemy hit on the rider (WeaponSystem shield hook) or on the hitboxes comes off the mounted pool. Friendly fire is refused by WeaponSystem. Hazards are absorbed.

Wild damage scale:

| Situation | Scale |
|---|---|
| Perched or crouched | x0.5 |
| Flying | x0.75 |
| On the floor | x1 |
| **Exposed** (2.6 s after each major move, glowing throat) | x2 on every hitbox, x3 on `HitboxThroat` |

Every validated hit, including bot bullets, counts for its team.

## Wild fight

- **Targeting**: living combatants with a team inside CourtyardZone. The dragon never targets neutral, downed, spawn-shielded, held, snatched or riding characters.
  - 65% of the time it goes after the top damage dealer of the last 6 s, otherwise the nearest one.
  - It turns at 170 deg/s to track the target between moves.
- **Positions**: perch, ground and air (flight lane). It pounces down to the floor, makes up to 2 ground moves, then takes off to the lane point nearest the target.
- **Move sequence**: every move is telegraph, then active, then recover. A telegraph never moves once shown.

| Move | Where | Telegraph | Effect |
|---|---|---|---|
| Perch Pounce | perch / air / far target | locked circle r9 (1.3 s) | 35 dmg, short skid, major |
| Tail Sweep | ground, someone behind | 200 deg arc behind, r16 (1.0 s) | 28 dmg + safe push 8, major |
| Ember Spit | anywhere | 3 separate circles r5.5 (1.1 s), slow embers | 24 each, major |
| Wing Shove | ground, someone close in front | 110 deg fan r14 (0.8 s) | 10 dmg + safe push 14 |
| Claw Snatch | basalt only, air | swoop path + grab circle (1.3 s) | grabs one target and carries it 2-3 s. Drops it beside a living teammate on safe floor that teammate can see; otherwise the team's spawn side; otherwise where it was grabbed. Never lava, void or out of bounds. 15 drop damage, major |

Knockback and drops go through `Core.safePush` / `Core.safeFloor`, which stop before walls, ledges (more than 4 studs down), water, lava and the edge of the fight zone.

Wild damage uses `WeaponSystem.hazardDamage` with source `roof_gnawer` / `ash_dragon`. That applies the live-play, deployed and spawn-shield rules and gives no kill credit.

## Defeat and claim

1. On defeat the dragon glides to RestSpot.
2. The claim team is the one with the most validated damage. On a tie, the final hit's team wins.
3. That team has **8 s** to start a **3 s hold** at the saddle (`DragonAction("Claim")` starts it, `"ClaimCancel"` stops it).
4. The hold breaks on any health or armor loss, more than 16 studs from the saddle, death, being downed, being snatched or leaving.
5. A hold that started inside the window may finish after it.
6. Only one hold at a time, and one claim per round. If nobody claims, the dragon flies off.

## Ride (30 s)

- **Flight control**: the rider predicts with `DragonControl`. The server budgets speed, sweeps against walls, clamps to AirspaceZone, and sends `Correct` / `CorrectSeq` after any server-side move (dash, dive, bench).
- **Shared rules**:
  - one skill at a time
  - per-skill `Ready_<id>`
  - offensive skills set `RecoveryUntil` for 1.6 s
  - each skill validates its target before any cooldown is spent
  - `SkillsBlocked` is set when there is no opposing team; it blocks offensive skills and Sight
  - offensive skills only hurt living, non-downed, unshielded enemies with no cover in between, through `WeaponSystem.damage` (kill credit to the rider)

| Skill | Windup | Effect | Cooldown |
|---|---|---|---|
| breath | 0.7 | 1.8 s cone (44 deg, 34 studs), 9 per 0.2 s tick. Follows the rider's turning; pitch comes from the aim | 8 |
| bomb | 0.45 | Lobbed to the aim point (75 studs max): 48 at the centre to 22 at the edge (r9), then a 3.5 s burn (6 per 0.5 s) | 6 |
| dive | 0.9 | Path + circle shown, dives to the aim floor (60 studs max): 55 in r10. Refused if the path is blocked or the target is lava | 11 |
| burst | 0.4 | Fan under and ahead (120 deg, r20, 18 studs below): 16 + safe push 16 | 7 |
| dash | 0 | 26 studs, stops short of geometry and the airspace edge | 3.5 |
| sight | 0.3 | **Dragon Sight**, once per ride. For 4 s the rider sees every enemy within 130 studs: visible ones listed, ones behind cover as last-known pings (1.5 s). Each scanned enemy gets `ScannedUntil` plus a `Scanned` fx and a notice | 0 |

**Ride ends**:
- In the last 5 s: "Landing soon" and autopilot to the pad. At `RideEndsAt` the rider is set down beside the pad.
- At mounted HP 0: crash landing. Within 2.5 s it reaches the pad (if within 70 studs), otherwise the nearest safe floor below. The rider stays shielded, then is set down safely.
- Dismount, death, downed, leaving, unseated, round end or arena change all clean up the same way: burns, breath, telegraphs and scans are cleared, `DragonRider` comes off last, then the dragon lands and leaves.

## Contract (client)

**Remotes**:
- `DragonAction(action, skillId?, aim?)`: action is `Claim`, `ClaimCancel`, `Dismount`, `Skill` or `Flame`. `Flame` is the same as `Skill breath`.
- `DragonControl(pos, yaw)`, unreliable.
- `DragonFx(kind, model, a, b)`.

**Fx kinds**:

| Kind | `a` | `b` |
|---|---|---|
| `Telegraph` | `{id, shape circle\|arc\|fan\|path, center, radius?, angle? (full degrees), dir?, to?, width?, endsAt, color wild\|rider\|danger, moveId}` | |
| `TelegraphClear` | id (also ends a Burn) | |
| `Move` | moveId | `{phase windup\|active\|recover, endsAt}` |
| `Impact` | center | radius |
| `Breath` | `start` (re-sent every tick with the current direction) or `stop` | `{origin, dir, range, angle}` |
| `Projectile` | `{id, from, to, flightSeconds, kind ember\|bomb}` | |
| `Burn` | `{id, center, radius, endsAt}` | |
| `Dash` | `{from, to}` | |
| `Expose` | endsAt | |
| `Roar` | | |
| `SightScan` (rider only) | `{endsAt, visible={Model}, pings={{position, at}}}` | |
| `Scanned` (scanned player only) | endsAt | |
| `Snatch` | `grab`, `carry` or `drop` | victim |

Older clients still receive `Screech` and `FlameWindup`.

**Model attributes**:
- Phase, PhaseAt, Health, MaxHealth, Variant, ClawSnatch, Mounted
- RiderId, RiderName, RiderTeam, RideEndsAt, Autopilot, RecoveryUntil, `Ready_<id>`, SightUsed, SkillsBlocked
- ClaimTeam, ClaimEndsAt, ClaimHolderId, ClaimHoldEndsAt
- ExposedUntil, MoveId, MovePhase, RecoveryEndsAt
- CircleCenter / CircleRadius / CircleEndsAt (pounce, older clients)
- WingsFolded, AirCFrame, AirSize, AirMargin, PadPoint, Correct, CorrectSeq, DamageTeal, DamageAmber
- FlameReadyAt / FlameBlocked (older clients)

**Character attributes**: DragonRider, DragonSnatched, DragonShifted (being pushed), ScannedUntil.

**Phases**: Arriving, Perched, Crouch, Pounce, Grounded, Recovery, Flying, Snatching, Return, then Defeated, Claimable, Riding, Landing, Departing.

## Studio tests (run locally; not run by the agent)

1. Use `/cwsolo` and `/cwbots 2`, then start a match so combat is live.
2. In open ground, run `/cwdragon spawn here` and then `/cwdragon state`. Expect "Roof Gnawer (default)" with a generated lane.
3. Run `/cwdragon bench`. Expect "fired ~158, damage ~3300, damage/0.85 ~3900". Tune `Wild.MaxHealth` from this.
4. Run `/cwdragon claim`. Expect "hold started... MOUNTED". Then `/cwdragon bench mounted` and tune `Mounted.MaxHealth`.
5. While riding, run `/cwdragon targets`, then `/cwdragon skill breath|bomb|dive|burst|dash|sight`. Check that each hit report shows EnemyTarget HIT and FriendlyTarget "teammate".
6. Run `/cwbots 4` and let enemy bots shoot the rider for 10 s. The rider's health must stay at 100 while the dragon's Health falls. At 0 it crashes onto the pad or the floor and sets the rider down.
7. Run `/cwdragon spawn here basalt` and `/cwdragon live on`. Then `/cwdragon wild tail|shove|spit|pounce` and `/cwdragon snatch`. You are carried and dropped beside a teammate (a bot) or at your spawn side, never in lava or water.
8. Run `/cwdragon expose` and shoot under the jaw: about 3x damage on the throat, 2x elsewhere.
9. Run `/cwdragon race`: one HOLDING, one refused. Get shot during a claim hold: "Claim interrupted".
10. On Ashwater (anchors from the map agent), `/cwdragon spawn` flies in from Entrance and uses FP1..n.
11. Round end during a snatch, a ride or a claim hold: everything resets, the victim is released and the rider is on the ground.
