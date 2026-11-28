# Audit 01: server combat and match flow (CROSSWIRE to BLACKLINE)

Scope: `src/server/Systems/{BlasterSystem,MatchSystem,TeamSystem,ArenaSystem,MapSystem,CoreSystem,SwitchSystem}.luau`, `src/shared/{Config,Net,State,Types}.luau`, `src/shared/Util/*.luau` (all read in full). I also spot-checked `BotSystem`, `BlasterController` and `init.server.luau` where they couple to these systems. Paths below are relative to `rob_stud/src`. Brief = `blackline_directive.md`.

**Headline:** the combat core is a small, well-built server-authoritative shooter. It already has validated fire, ammo, reload and LOS, and switches that reset cleanly. But it is written around one weapon, two named teams and two hard-coded modes. Every BLACKLINE feature in this scope runs into those three assumptions. Lag compensation is a client-claim heuristic, not rewind.

## 1. Requirement matrix

| Brief item | Status | Evidence |
|---|---|---|
| FULL 03.9 Intermission | PARTIAL | Waiting loop `MatchSystem.luau:233-246`, 6 s PreMatch `:157-161`. No lobby, no voting phase |
| 03.10 Vote map + mode | MISSING | not found (searched: vote, voting, intermission across `src`) |
| 03.11 Winning map loads | PARTIAL | Round-robin `ArenaSystem.luau:166-183`, reparent `:119-128` |
| 03.12 Loadout select | MISSING | not found (searched: loadout) |
| 03.13-16 Deploy, begin, live score, end | DONE | `MatchSystem.luau:149-186`. Scores go out as attributes `:49-52`, `State.luau:14-15` |
| 03.17 Results stats/rewards | MISSING | Only `Winner` attr + `MatchEnd` announce, `MatchSystem.luau:132-136` |
| 03.18 Progression update | MISSING | not found (searched: DataStore) |
| 03.19 Next match | DONE | `MatchSystem.luau:232-249` |
| 03 Disconnect / mid-join / low count | PARTIAL | Core drop on leave `CoreSystem.luau:385-390`. Mid-join spawn `TeamSystem.luau:189-205`. Abort `MatchSystem.luau:102-104` (silent, no announce) |
| 03 Shutdown / unexpected errors | MISSING | No BindToClose (searched). `runMatch()` not pcall-wrapped (`MatchSystem.luau:247`), so one error kills the match loop for good |
| 06 Three cards, live counts, one changeable vote, server count, random tie, 20 s, reveal | MISSING | not found (searched: vote) |
| 06 Avoid repeats | PARTIAL (incidental) | Round-robin never repeats when there are 2+ arenas, `ArenaSystem.luau:174-178` |
| 06 Load/unload without restart | PARTIAL | Same instance reparented between ServerStorage and Workspace (`ArenaSystem.luau:119-124`), lighting swapped `:83-103`. No template clone, no cleanup |
| 08 Extensible mode framework | CONFLICT | `Mode = "Core" or "TDM"` (`ArenaSystem.luau:26`). Branches inline at `MatchSystem.luau:76-78,216-229`, `BotSystem.luau:199,407,496` |
| 08 TDM | DONE | Kill scoring `MatchSystem.luau:222-229`, target `Config.luau:14` |
| 08 FFA | MISSING + CONFLICT | Two-team type `Types.luau:4`. A shooter needs a team: `BlasterSystem.luau:302-305` |
| 08 Domination / Hardpoint / Gun Game | MISSING | No zones (searched: CollectionService, GetTagged). Only one weapon exists |
| 08 Per-mode respawn/teams/timers/eligible maps | MISSING | Global `Config.Match` `Config.luau:8-22`. One `Mode` attribute per arena `ArenaSystem.luau:151` |
| 09 Data-driven registry, 24 weapons | MISSING / CONFLICT | Single `Config.Blaster` table `Config.luau:31-63` |
| 09 Damage, rate, mag, reload, range | DONE (one weapon) | `Config.luau:33-37`, enforced `BlasterSystem.luau:316-339` |
| 09 Recoil | PARTIAL | Camera kick only, client-side `Config.luau:60-61`, `BlasterController.luau:201` |
| 09 Spread | MISSING | Client fires the exact screen centre `BlasterController.luau:161`. Server takes the direction as sent `BlasterSystem.luau:300` |
| 09 ADS | PARTIAL | FOV/sensitivity only `Config.luau:57-59` |
| 09 Movement modifiers, anim/audio ids, attachments, unlock, mastery, cosmetics | MISSING | WalkSpeed global `Config.luau:20`. Sounds global `Config.luau:142-154` |
| 11 Validated firing, cooldown, ammo, reload | DONE | `BlasterSystem.luau:292-355`, token bucket `:323-337`, reload token `:80-95` |
| 11 Server hit validation | DONE | `BlasterSystem.luau:142-214` |
| 11 Health/damage service | PARTIAL | Raw `humanoid:TakeDamage(Config.Blaster.Damage)` `:240`. No headshot, no falloff, no damage log |
| 11 Elimination attribution | PARTIAL | Strings only: `KillFeed` `:248`, `Eliminated(team,name,victimTeam)` `:48,249`. No Player/UserId credit |
| 11 Assists, scoreboard, match statistics | MISSING | not found (searched: assist, creator, leaderstats, Kills, Deaths) |
| 11 Respawn, kill feed, hit markers, damage direction | DONE | `TeamSystem.luau:162-174`. `BlasterSystem.luau:218-222,243,248` |
| 11 Spawn protection | PARTIAL | ForceField via SpawnLocation.Duration on Floodline only (`FloodlineGraybox.luau:596`). Bots `BotSystem.luau:263-265`. Shield drops when firing `BlasterSystem.luau:341-345`. Arena spawns: Duration not verified |
| 11 Latency handling | PARTIAL | Claim heuristic `BlasterSystem.luau:170-207`. No rewind |
| 11 Remote validation / rate limits | DONE | `BlasterSystem.luau:357-371`, `Util/Validate.luau:9-18` |
| ENV 11 Sync + join-in-progress state | DONE (switches) | Attributes `State.luau:1-5,29-37`. Anchored geometry moved server-side `SwitchSystem.luau:99-119` |
| ENV 11 Validate requests (proximity, eligibility, phase, cooldown) | PARTIAL | Shot path + phase + cooldown `SwitchSystem.luau:341-361`. No interaction remote or proximity (searched: ProximityPrompt) |
| ENV 11 Cosmetic kept out of gameplay | PARTIAL | Floodline `Cosmetic` excluded `BlasterSystem.luau:112`, `MapSystem.luau:121`. Arenas have no equivalent exclusion |
| ENV 13 Reset at match end | PARTIAL | Switches `SwitchSystem.luau:364-382` called at `MatchSystem.luau:134,152,235`. Core `CoreSystem.luau:334-336`. No walls/glass/props/debris to reset |
| ENV 13 Clean template / no accumulation | CONFLICT | Arenas are reparented, not cloned (`ArenaSystem.luau:119-124`), so any runtime change carries into later matches |

## 2. Specific answers

### Q1. How hard-wired is "one blaster"?
It is hard-wired throughout. Places that assume it:
- **Config.** `Config.Blaster` holds weapon stats, server validation tolerances, `MaxHealth` and `FriendlyFire` all together (`Config.luau:31-63`). `MaxHealth` is read by `TeamSystem.luau:147`, `BotSystem.luau:248` and `DevCommands.luau:65`.
- **Server state.** The per-player `Weapon` record has no weapon id (`BlasterSystem.luau:34-44`). Each player gets one record (`:50`), recreated on spawn (`:383-387`).
- **Validation and damage.** These read `Config.Blaster.*` directly (`:81,86,143,240,307,323-334`). There is one ray (`:148`) and flat damage (`:240`).
- **Wire format.** `FireShot(seq, origin, direction, claimedPart, claimedPos)` (`Net.luau:6`) carries no weapon id, timestamp or pellets.
- **Bots** copy the cadence, magazine and reload from `Config.Blaster` (`BotSystem.luau:271,376-386,719`).
- **Client** reads it in 9 places (`BlasterController.luau:29,50,147,150,164,201,218,270,283`), plus `HudController.luau:223` and `CameraController.luau:46-61`.
- **Model.** The third-person gun is built from parts in code (`TeamSystem.luau:84-135`).

To get to a registry:
1. Add `shared/Weapons/<Id>.luau` configs and typed `WeaponDef`s.
2. Move `MaxHealth`, `FriendlyFire` and the tolerances into `Config.Combat`.
3. Track per-player inventory server-side: slots, equipped id, per-weapon ammo, and equip-ready time. Add `Equip` and `SetAim` remotes.
4. Have the server compute stats as `computeStats(def, ownedAttachments)` from server inventory. Never trust a client list.
5. Give each fire mode (auto/semi/burst) its own server token bucket at the weapon's rate.
6. Spread: the server seeds the RNG with its own shot counter and recomputes each pellet direction. It checks the aim direction, not each pellet.
7. Damage = falloff curve × hit-zone multiplier.
8. ADS and sprint feed both spread and a server-applied `WalkSpeed`.
9. Bots fire through the same `WeaponService.fire`.

### Q2. Hit validation today
Per shot the server checks:
- an event cap of 30/s (`:357-366`)
- finite vectors and a unit-ish direction (`:293-300`)
- alive and on a team (`:301-305`)
- origin within 6 studs of the server head, with clear geometry between head and origin (`:306-313`)
- reload and ammo (`:316-322`)
- a token bucket with burst 4 plus a 2 s window cap (`:323-337`)

It then casts one authoritative ray that excludes teammates, cosmetics and corpses (`:111-159`).

**Latency handling** is a fallback. If the ray misses but the client named an enemy part, the claim is accepted when all of these hold (`:170-207`):
- the claimed point is within 2.5 studs of the ray
- nothing solid is in front of it
- the part is within `speed × (ping + 0.1) + 2` studs (capped at 6), plus half the part's size
- there is a clear line to the target's *current* root

There is no rewind. The allowance comes from current velocity, so a target that strafed and then stopped is rejected unfairly. A fast target makes the tolerance generous.

**Minimum honest fix (L):**
- keep a 1 s ring buffer of each combatant's hitbox CFrames (head plus torso boxes) on Heartbeat
- have the client send `GetServerTimeNow()` as the shot time
- clamp it to `now - min(ping + interp, 0.3)`
- intersect the ray with the hitboxes as they were at that time, analytically (no parts moved)
- check geometry LOS against the current map
- drop the claimedPart path

This also gives headshots for free. Log rejection reasons as telemetry before tightening any limit.

### Q3. Mode seam
There is none. The "mode" is a string checked with `ArenaSystem.isCoreMode()` at 6 call sites. Assumptions of exactly two teams:
- `Types.TeamName` (`Types.luau:4`), `Config.TeamOrder` (`Config.luau:127`)
- the `scores` table and `ScoreTeal/ScoreAmber` (`MatchSystem.luau:28,49-52,122-129`, `State.luau:14-15`)
- both teams required to start (`MatchSystem.luau:65-67`)
- `assign/balance/counts` (`TeamSystem.luau:48-77`)
- `teamOf/other` (`TeamUtil.luau:11-22,53-55`)
- `combatants` (`MapSystem.luau:138,144`)
- friendly-fire filter (`BlasterSystem.luau:113-125`) and the team requirement (`:302-305`)
- the victimTeam check (`MatchSystem.luau:226`)
- spawns by TeamColor (`ArenaSystem.luau:199-212`)
- the deposits (`MapSystem.luau:90-93`)

**Sketch.** `server/GameModes/<Mode>.luau` modules each return:
`{ id, teams = 2|"none", scoreLimit, timeLimit, respawn = {delay, picker}, eligibleMapTags, onStart(ctx), onElimination(ctx, killer, victim, assisters), onTick(ctx, dt), onPlayerJoined, decideWinner(ctx), cleanup() }`.

A `MatchService` owns phases and calls these hooks. Scores are keyed by competitor id (team id or UserId). Every team-equality test becomes `Combat.isHostile(a, b)`.
- **TDM:** lift `MatchSystem.luau:222-229`.
- **Core:** wrap `CoreSystem`.
- **FFA:** `teams = "none"`, plus a spawn picker that avoids enemies.
- **Domination / Hardpoint:** a `ZoneService` over tagged map volumes. It can reuse the occupancy query in `SwitchSystem.luau:81-96`. Hardpoint adds a rotation schedule.
- **Gun Game:** listens to `onElimination` and calls `WeaponService.setLoadout`, so it needs Q1 first.

### Q4. Voting and load/unload
**Missing for voting:**
- a `Voting` phase in `Types.Phase` (`Types.luau:6`)
- a candidate picker: 3 eligible map+mode pairs, excluding the last 1-2 played
- a `CastVote(index)` remote validated on phase, range and rate
- a `[Player]=index` table that allows changes and is cleared on PlayerRemoving
- live counts and the cards published as `State` keys (the `Key` union needs extending, `State.luau:10-37`)
- a random tie-break among the top counts
- a 20 s config value
- arena metadata (preview, description, modes). Today the only attributes are `DisplayName` and `Mode` (`ArenaSystem.luau:8-14`)

**Missing for load/unload:**
- clone from a ServerStorage template and destroy on unload, instead of reparenting
- clear `CrosswireRuntime`
- a Janitor for per-map connections. None exists: `Signal.Connect` returns a bare function (`Util/Signal.luau:14-22`)
- rebinding `MapSystem.refs`, `SwitchSystem` and `CoreSystem`, which are bound once to Floodline at init (`MapSystem.luau:63-97`, `SwitchSystem.luau:388-398`). They would go stale after a clone
- a per-map cosmetic exclusion list for shot queries

### Q5. What SwitchSystem gives the environment services
**Generalises:**
- the generation-token cancellation (`SwitchSystem.luau:210-214,365-366`), which becomes EnvironmentResetService's per-object epoch
- the home/away pose taken from the saved place plus an attribute offset (`:55-68`), which fits doors, garage doors and elevators
- occupancy check with defer, then skip or force (`:81-96,239-259,296-309`), and the push-out pass (`:177-206`), for doors and for restoring breached walls with players inside
- the Ready/Warning/Active/Restoring/Cooldown machine with `readyAt` (`:135-162`)
- the entry point from the authoritative shot (`BlasterSystem.luau:256-262`), which is exactly where `DestructionService.applyDamage(instance, dmg, hit)` should hook
- reset driven by match flow (`MatchSystem.luau:134,152,235`)

**Does not generalise:**
- exactly two switches hard-coded: `Types.SwitchId` (`Types.luau:8`), the `bridge/shutter` locals (`:51-52`), per-switch State keys (`State.luau:30-37`), publish branching (`:137-145`), and refs by name (`MapSystem.luau:83-88`)
- no CollectionService tags or component registry (searched)
- no durability or damage model
- no debris or pooling
- no player-use (E key) remote with proximity checks
- reset snaps pose but cannot restore destroyed instances
- Heartbeat `PivotTo` tweening on the server (`:99-119`) is fine for 4 movers but expensive for dozens of doors

## 3. Keep / refactor / build

**Keep:**
- the Net registry (`Net.luau`) and the attribute State pattern
- `Validate` and `Signal`
- the two-phase bootstrap (`init.server.luau:11-32`)
- the origin, rate and ammo checks
- the 5 s respawn flow
- the Switch cancellation and occupancy patterns
- Core drop/return logic, as a mode

**Ordered plan:**
1. Make it robust: pcall around `runMatch`, BindToClose, announce on abort. **S**
2. Generalise teams to competitor ids, add `isHostile`, and build a scoreboard State (touches HUD and bots). **M**
3. Split `BlasterSystem` into WeaponService (inventory, fire validation, registry) and CombatService (resolve, damage, attribution, assists, stats). Port the pulse blaster as weapon #1. **L**
4. Lag compensation via hitbox history, with headshots. **L**
5. Player stats, assists, results payload. **M**
6. Mode framework, porting TDM and Core into modules. **L**
7. MapService clone/destroy lifecycle with per-map binding and a Janitor. **L**
8. VotingService and intermission (server side; UI is separate). **M**
9. FFA **M**, Gun Game **M**, Domination + Hardpoint with ZoneService **L**
10. EnvironmentResetService + InteractionService built from the Switch patterns **L**. DestructionService **XL**. 24 weapon configs and tuning **XL**

## 4. Top risks
- BotSystem (829 lines) copies weapon cadence and two-team logic, so every refactor above must also update the bots or they break silently.
- An uncaught error in `runMatch` stops all future matches on that server (`MatchSystem.luau:232-248`).
- Reparented arenas keep runtime changes, so destruction would accumulate across matches unless the map lifecycle moves to clones first.
- The current claim path is both permissive (2.5-stud ray slack plus up to 6 studs plus half the part size) and prone to false rejections. Tightening it without rewind will hurt feel.
- Arena decorative meshes are not excluded from shot queries the way Floodline's `Cosmetic` folder is (`MapSystem.luau:121`). Whether they block shots depends on Studio CanQuery settings, which I did not verify.
- Server-side tweening of many movers, plus per-shot rebuilds of RaycastParams that loop over all players (`BlasterSystem.luau:111-131`), will cost more at 16 players and 24 weapons.
