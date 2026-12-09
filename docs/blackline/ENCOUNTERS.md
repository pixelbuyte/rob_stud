# Monastery encounters

Two encounters live in the Monastery arena: Bellvine in the greenhouse (trap and rescue) and the
Roof Gnawer in the rooftop courtyard (defeat, claim, ride). Each one reads its anchors from the
active arena's `Encounters` folder and stays dormant when the folder is missing. Both are cleared
when the round ends (Phase `PostMatch` / `Waiting`) and when the arena changes.

Visual references: the Monastery Plant Hazard storyboard (Bellvine row: warning, attack, recovery)
and the Monastery Monsters storyboard.

---

## Bellvine: trap and rescue

Code: `src/server/Systems/BellvineSystem.luau` (server, every timer and decision),
`src/client/Controllers/BellvineController.luau` (effects, trapped HUD, rescue ping). Numbers:
`Config.Bellvine` in `src/shared/Config.luau`. Remotes (`src/shared/Net.luau`, "Bellvine" block):
`BellvineHelp`, `BellvineRescuePing`, `BellvineInvite`.

### Anchors (map builder)

`<Monastery>.Encounters.Bellvine`:

| Part | Purpose |
|---|---|
| `BellvineRoot` | Plant base on the greenhouse floor. Its LookVector is the plant's facing. |
| `GreenhouseZone` | Invisible box over the greenhouse interior. The plant only acts while a living combatant is inside. |
| `RescueWaypoint` | Greenhouse door. The "Rescue at Greenhouse" waypoint points here (falls back to the plant). |

### Placeholder model

One Model named `Bellvine` with attribute `VisualKit = "bellvine"` (tag `BellvinePlant`), built in
`Workspace.CrosswireRuntime.BellvineEncounter` (excluded from every shot query). It has spreading
roots, a twisted trunk, pale leaves, a curved neck (`Stem` parts, the weak point) and a `Head`
Model with the bronze bell, rim and three glowing clappers, pivoting at `HeadPivot`. The only
gameplay part is `Collider` (a plain anchored cylinder around the trunk). To swap in the Tripo
mesh, replace the visual parts but keep `Collider`, `Stem` and a `Head` model with a `HeadPivot`
PrimaryPart and a `Bell` part (the client rings and leans the head around that pivot). The root
cage is a Model with `VisualKit = "bellvine_roots"`.

### Behaviour

The loop runs only while combat is live (Phase `Active` / `SuddenDeath`) and a living combatant
is inside `GreenhouseZone`. After someone walks in it waits `FirstAttackDelay` (2 s), then every
`IdleSeconds` (3 s, or 5 s while holding someone) it picks an attack. When a grab target exists and
nobody is held, it grabs with chance `GrabChance` (0.5). Otherwise it does the chime and sweep.

**Chime + sweep (storyboard).** The bell rings with sound rings and an outline of the sweep radius
for 1 s. Then a glowing blade sweeps one full circle around the plant in 0.6 s, 14 studs out and
low to the floor. Any combatant it passes takes 30 damage through `WeaponSystem.hazardDamage`
(source `bellvine`, kill feed "Bellvine"), unless their root is more than 4.2 studs above the base
at that moment (a jump clears it) or they dashed out of range. Spawn shields and the dash phase
still protect as usual. Afterwards the plant droops for 2 s. A held player is never hit by the sweep.

**Grab.** The flower leans back and rings twice (0.7 s). Then a root-shaped warning is painted on
the floor under the target: an orange disc with a 5-stud radius that fills in, with bent roots
radiating out. That gives players 1 s to move. When the roots close, the player standing inside
the footprint nearest its centre is caught. Only players are grabbed (not bots), and not anyone
who is downed, already held, shielded by a ForceField, or still immune. If the roots close on
nothing, the plant recovers for 1.5 s. Targets are players inside the greenhouse within 26 studs
of the plant. The one nearest the plant is chosen.

**Hold (20 s).**

- **Server enforcement.** The character gets the attribute `BellvineHeld`, and the
  HumanoidRootPart is anchored on the server, so nobody can move or jump. `WeaponSystem`'s
  alive check refuses fire, melee swings and reloads.
- **Client.** It also disables jumping and stops drawing shots. The camera still turns.
- **Damage.** The trap itself deals no damage. Other players can still shoot the held player,
  and the normal spawn-shield rules apply.
- **Cage.** A visible cage of roots grows up around the player.
- **Knots.** Two glowing root knots sit on opposite outside sides of the cage, each with a
  "Cut Roots" ProximityPrompt (hold 1.5 s, E / gamepad X). Only living teammates of the held
  player see an enabled prompt. The server re-checks the team, alive, not downed, not held and
  distance (12 studs). The first completed cut releases the player. The cage, including the
  other knot, is removed at once.
- **Ends.** The player is released automatically when the timer reaches zero. They are also
  released on death, when downed, on disconnect, on leaving the match, at round end and on an
  arena change.
- **After any release.** The player gets 3 s of immunity from another grab (Player attribute
  `BellvineImmuneUntil`). The plant shows its stem (state `Exposed`: head on the floor, stem lit)
  for 4 s and does nothing during that time.
- **One at a time.** Bellvine holds at most one player.

**Trapped HUD (held player).**

- The title reads "Trapped · 20s" and counts down live.
- A large **CALL FOR HELP** button. It works with a touch tap, a mouse click (hold Alt to free
  the first-person cursor), H, or gamepad Y.
- A status line below shows the result of calling for help.

**Call for Help.**

- **Who can call.** Only the held player, every 4 s (`HelpCooldown`).
- **Teammates.** Every current teammate gets a toast and a "RESCUE AT GREENHOUSE" waypoint (name,
  seconds left, distance) at `RescueWaypoint`. It shows until the trap ends.
- **Friend invite.** The held player's client opens Roblox's friend-invite prompt
  (`SocialService:PromptGameInvite`, with launch data `bellvine:<userId>`). The game had no
  earlier invite flow, so this is the first one.
- **Invited friend joins.** If the friend joins while the trap is active, their join is tracked.
  A Roblox friend, a referral by the trapped player, or that launch data counts. The friend goes
  through the normal flow (HQ, FIND MATCH, team picker), which assigns the team. They spawn at
  the normal team spawn.
- **Arrival in time.** When they deploy (FlowState `InMatch`), they get the waypoint if all of
  these hold: the same trap is still running, they are on the trapped player's team, and they
  are alive.
- **No special handling.** A full server, a locked round, or a trap that ends first changes
  nothing: the countdown resolves normally.
- **Logging.** Every decision is logged; read it with `/cwbellvine`.

### Numbers (`Config.Bellvine`)

| Key | Value | Meaning |
|---|---|---|
| ChimeSeconds | 1 | bell warning before the sweep |
| SweepSeconds / SweepRadius / SweepHitHeight / SweepDamage | 0.6 / 14 / 4.2 / 30 | sweep arc |
| SweepRecoverSeconds | 2 | droop after a sweep |
| GrabWindupSeconds / GrabWarnSeconds / GrabRadius | 0.7 / 1 / 5 | lean back + two rings, warning, footprint |
| GrabRange / GrabChance / GrabMissRecoverSeconds | 26 / 0.5 / 1.5 | targeting, miss recovery |
| HoldSeconds | 20 | maximum hold |
| CutHoldSeconds / CutMaxDistance | 1.5 / 12 | Cut Roots hold, server distance check |
| ImmunitySeconds | 3 | no new grab after release |
| ReleaseRecoverSeconds | 4 | exposed stem after any release |
| HelpCooldown | 4 | Call for Help rate limit |
| IdleSeconds / HoldingIdleSeconds / FirstAttackDelay | 3 / 5 / 2 | pacing |

### Test steps (one human plus bots, in Studio)

Chat commands only work in Studio (`Config.Dev.EnableStudioCommands`). Every `/cwbellvine` command
prints to the Output window. `/cwbellvine` alone prints the state and the decision log.

Setup:

- **With the Monastery map:** `/cwsolo`, then `/cwmap monastery` before the session starts (or
  `/cwend` and let it rotate). Walk into the greenhouse.
- **Without the Monastery map** (or to test anywhere): start any match with `/cwsolo`. Once you
  are deployed and the round is live, run `/cwbellvine here`. A test Bellvine appears 14 studs
  ahead, with a 70 x 30 x 70 greenhouse zone.
- Spawn shields block grabs. Wait about 3 s after spawning, or use `/cwbellvine grab now`, which
  ignores the shield.

1. **Solo player waits the full 20 s.** Run `/cwbellvine grab` and stand still in the orange
   warning.
   - Expect: lean back, two rings, the warning, then the roots close.
   - "Trapped · 20s" counts down. You can't move, jump, shoot, swing or reload. The camera still
     turns.
   - At 0 you are released and the toast says "The roots let go".
   - The plant shows its stem for 4 s.
   - `/cwbellvine` shows you immune for 3 s, and the log line `released <you>: timeout`.
   - Dodge variant: run `/cwbellvine grab` and step out of the disc within 1 s. The log says
     "roots closed on nothing".
2. **A teammate cuts the roots early.**
   - Run `/cwbellvine grab now`.
   - Run `/cwbellvine rescue`. A `RescueBuddy` dummy on your team walks from the
     `RescueWaypoint` to the nearest knot, holds Cut Roots for 1.5 s and frees you through the
     same server checks as a player.
   - Expect: the log line `released <you>: rescued by RescueBuddy`, the cut sound and splinters,
     your toast "RescueBuddy cut you free", 3 s immunity and the exposed stem.
   - With two Studio clients (`/cwduo`, same team), the second player holds E on a knot instead.
     Enemies and the held player see no prompt, and the server refuses them anyway.
3. **An invited friend arrives too late.**
   - Run `/cwbellvine grab now`, then press CALL FOR HELP (or H).
   - The status line shows that teammates were pinged. In Studio it adds "friend invites aren't
     available here", because Roblox's invite prompt only works in live games.
   - Run `/cwbellvine friend 25`. After 25 s (the trap ended at 20 s) the log and a toast read
     "SimFriend arrived too late: the trap already ended (countdown resolved normally)".
   - Controls for the other branches:
     - `/cwbellvine friend 5` (with a fresh trap): "arrived in time ... waypoint sent".
     - `/cwbellvine friend 5 enemy`: not eligible.
     - `/cwbellvine friend 5 locked` (or `full`): no waypoint, countdown resolves normally.
   - In both locked and full cases the countdown finishes at 20 s as usual.
4. **Round end during a hold.** Run `/cwbellvine grab now`, then `/cwend`. The cage disappears,
   you can move again, and `/cwbellvine` reports dormant.
5. **Teammate ping (two clients).** With the held player on the same team, press CALL FOR HELP.
   The other client gets the toast and the "RESCUE AT GREENHOUSE" waypoint, which disappears when
   the trap ends.

Other commands: `/cwbellvine release` (ends the hold as a timeout), `/cwbellvine clear` (removes
the encounter).

### Known gaps

- Melee powers are refused while held: `MeleeAbilitySystem` and `MeleeAbilityController` check
  `BellvineHeld`. Gadgets are not refused yet. `GadgetSystem.luau` has its own alive check (about
  line 291) and was locked by a concurrent workflow. Add
  `and not character:GetAttribute("BellvineHeld")` there and in `GadgetController`.
- The client still plays the reload animation if R is pressed while held. The server refuses
  the reload and corrects the state.
- The friend-invite prompt and the join-data detection only work in a live game (not in Studio),
  so test 3 uses the simulated arrival.

---

## Roof Gnawer: defeat, claim, ride

Code: `src/server/Systems/RoofGnawerSystem.luau` (server: fight, damage tally, claim, ride, flame,
landing), `src/server/Map/RoofGnawerModel.luau` (placeholder model),
`src/client/Controllers/RoofGnawerController.luau` (wingbeats, landing circle, flame effects, claim
prompt, rider HUD and controls). Numbers: `Config.RoofGnawer`. Remotes (`Net.luau`, "RoofGnawer"
block): `DragonAction` ("Claim" / "Flame" / "Dismount"), `DragonControl` (unreliable, rider pose
~20 Hz), `DragonFx` (server to clients: Impact, Screech, FlameWindup, FlameBurst). One shared edit in
`WeaponSystem.luau`: world handlers now get the validated shooter as a third argument.

### Anchors (map builder)

`<arena>.Encounters.RoofGnawer` with these Parts:

| Part | Use |
|---|---|
| `Perch` | Where it crouches (wall top). The collidable surface under the part is used. LookVector faces the courtyard. |
| `CourtyardZone` | Box over the courtyard floor. Only combatants inside it (plus up to 14 studs above) are targeted. |
| `AirspaceZone` | Box the ridden dragon's pivot is clamped into (2-stud margin). Keep it clear of spawns. |
| `LandingPad` | Visible, collidable pad. Rides end on it, and the rider is set down 5 studs beside it. |
| `RestSpot` | Where the defeated dragon lands to be claimed. |

If any of these is missing, the encounter logs a warning and stays dormant. The dragon model is
parented to `Encounters` and tagged `BlacklineRoofGnawer`.

### Placeholder model

`RoofGnawer` Model, attribute `VisualKit = "roof_gnawer"`. It is a stone-grey gargoyle-dragon with
bat wings, purple neon eyes, and a leather saddle (the `Seat`) on its back.

- `Root` is anchored and is the pivot (ground point under the belly).
- Visual parts are in `Visual`. They are unanchored, massless, and non-query, and hang off `Root`
  through Motor6Ds: `BodyJoint`, `NeckJoint`, `WingLJoint`, `WingRJoint`. Clients animate those
  joints locally through `Transform`.
- Shots can only hit two anchored, invisible parts: `Hitbox` and `HitboxHead`. Their CanQuery is
  turned off once the dragon is defeated, so shots then pass through to the rider.

**Swapping in the Tripo mesh:** put a Model named `roof_gnawer` in
`ServerStorage.CrosswireCreatures`, with its pivot at the ground under the belly and facing -Z. It
replaces the placeholder visuals and is welded to `Root`. Gameplay does not change, but the
procedural joint animation only runs on the placeholder. A rigged mesh needs the same four
Motor6D names.

### Behaviour

**Round.** The dragon spawns neutral on the perch at `PreMatch` or `Active`, once per
`MatchIndex`. `PostMatch`, `Waiting`, or an `ArenaId` change ends any ride, puts the rider down,
and removes the model.

**Fight.** The dragon only fights while combat is live: `Active` / `SuddenDeath`, or
`/cwdragon live on`. The loop is:

1. **Perched** for 1.6 s.
2. **Crouch** for 1.2 s. This is the warning: it crouches on the wall, screeches, and a purple
   circle (radius 9) appears on the floor under a random living combatant in the courtyard. The
   circle's fill grows until the impact.
3. **Pounce** for 0.65 s along an arc onto the circle. Everyone in it takes 40 hazard damage (kill
   feed "Roof Gnawer", no kill credit).
4. **Recovery** for 2.5 s on the ground: head down, eyes dim, health bar turns yellow, and damage
   taken is x1.5.
5. **Return** to the perch.

While perched or crouching it takes x0.35 damage.

**Damage.** Damage only arrives through WeaponSystem's own hit resolution, for gun and melee: the
server ray hits a hitbox, the hit goes to `hitWorld`, and from there to the Roof Gnawer world
handler, together with the shooter. The handler also checks that combat is live. Damage is
totalled per team, and the team of the last validated hit is kept. Bot bullets count for no team.

**Defeat and claim.**

1. At 0 HP the dragon glides to `RestSpot`, lands, and folds its wings.
2. The claim team is the one with more validated damage. On a tie, it is the team that landed
   the final validated hit. If no team did any damage, nobody can claim it and it flies off.
3. Everyone gets a toast. The claim team has 8 s.
4. Clients create a local "Claim Dragon" ProximityPrompt (hold 0.4 s) at the saddle, but only for
   eligible players: alive, on the claim team, not downed, not held by Bellvine, not seated. Other
   players see a "RED CAN CLAIM · 7" billboard.
5. The server re-checks every claim: claim window open, team, alive, not downed / held / seated /
   on a bike, and within 12 studs of the saddle. Remote events run one at a time, so the first
   accepted claim wins. Every later claim gets the red notice "Another rider claimed the dragon
   first."
6. If nobody claims it in 8 s, it flies off for the round. It can be claimed at most once per round.

**Ride.**

The 30 s timer starts when the rider mounts (`Seat:Sit`). The rider client switches to InputController
"Bike" mode: weapons are hidden and the joystick is kept. The camera becomes a chase camera.

| Action | Keyboard / mouse | Gamepad | Touch |
|---|---|---|---|
| Steer | WASD | Stick | Joystick |
| Ascend | Space | A | ASCEND button |
| Descend | Ctrl / C | L1 | DESCEND button |
| Flame Burst | F / LMB | R1 / R2 | FLAME BURST button |
| Dismount | X | B | DISMOUNT button |

Movement follows the bike / drone pattern:

- The client predicts its position and sends it about 20 times a second.
- The server spends a speed budget (34 studs/s horizontal, 16 studs/s vertical) and sweeps the body
  sphere against walls.
- The server clamps the pivot into `AirspaceZone`. When it has to correct the position, it writes
  `Correct` / `CorrectSeq`.

**Flame Burst.**

- Windup is 0.6 s: the head rears back and a glow grows at the mouth. Every client sees it.
- The burst is a cone with a 32-degree half angle and a range of 34, aimed 28 degrees below the
  nose. Walls block it (line of sight).
- Each target hit takes 55 damage through `WeaponSystem.damage(rider, ...)`, so the kill credit
  goes to the rider.
- The cooldown is 5 s, counted from the end of the windup.
- Only living combatants on the other team take damage. Bots count. The rider, teammates, neutral
  and spectating players (not combatants), downed players, and anyone with a ForceField (spawn
  shield, HQ shield, dash) are immune. WeaponSystem also enforces the team, shield, deployment, and
  live-combat rules.
- If the match has no opposing combatant, Flame Burst is disabled. The server publishes the reason
  in `FlameBlocked`, and the button turns grey and shows the reason. In Studio, a living enemy test
  dummy also counts as an opponent.

**Landing.**

- In the last 5 s the rider gets a "Landing soon" toast and the HUD shows a flashing LANDING SOON
  banner with a red timer. The server ignores rider input and flies the dragon to the pad, arriving
  by the 30 s mark.
- At 30 s, Flame Burst requests are refused and so is a windup still in progress: both compare
  against the server time `RideEndsAt`. The dragon is placed on the pad, the rider is set down
  beside it, and the dragon folds its wings and leaves 2 s later.
- If the rider dismounts early, dies, is downed, leaves the match, disconnects, or the round
  resets, the ride ends and the rider is placed safely: on the ground under the dragon if that
  point is inside the courtyard, otherwise beside the pad. The dragon then lands on the pad and
  leaves.
- The client restores the exact previous camera CameraType / CameraSubject / FieldOfView, the
  camera controller, jumping, InputController "Foot" mode and the mouse behaviour.

### Numbers (`Config.RoofGnawer`)

| Setting | Value |
|---|---|
| HP | 900 |
| Damage scale: perch / crouch | x0.35 |
| Damage scale: recovery | x1.5 |
| Idle / crouch / pounce / recovery / return | 1.6 / 1.2 / 0.65 / 2.5 / 0.9 s |
| Circle radius | 9 |
| Pounce damage | 40 |
| Claim window / claim distance / prompt hold | 8 s / 12 studs / 0.4 s |
| Ride / landing warning | 30 s / 5 s |
| Speed / vertical speed / turn rate | 34 / 16 studs/s / 120 deg/s |
| Flame windup / cooldown / range / cone / pitch / damage | 0.6 s / 5 s / 34 / 32 deg / 28 deg / 55 |
| Remote rate limits | DragonControl 45/s, DragonAction 8/s per player |

### Test steps (one human plus bots, in Studio)

Start with `/cwsolo`, then `/cwmap monastery` for the next session. Bots fill both teams. On a map
without the Monastery, use `/cwdragon spawn here` instead: it builds temporary anchors around you
(a perch pillar 30 studs ahead, a 90x90 courtyard, airspace, a purple pad behind you). `/cwdragon`
on its own prints the state at any time: phase, HP, damage per team, claim team, rider, ride time
left, flame cooldown and block reason.

1. **Fight loop.** Stand in the courtyard. You should see the crouch with the purple circle under
   you, then the pounce (40 damage if you stay in the circle), then recovery. Dodge the circle,
   then shoot the dragon during recovery: the health bar goes yellow and drops faster.
2. **Two teammates claim at the same time.** Run `/cwdragon race`. The dragon is defeated for your
   team, you and a friendly bot are moved next to the saddle, and both claims run in the same
   server frame. The output names the accepted claimant and the refused one ("Another rider
   claimed the dragon first."). There is exactly one rider. Use `/cwdragon race me` or
   `/cwdragon race bot` to choose who goes first. If no friendly bot is alive, a friendly dummy
   stands in. For two real players, both hold the prompt at once: one rides, the other gets the
   red notice.
3. **Friendly immunity and damage to an opponent.**
   1. Run `/cwdragon claim` (defeats for your team if needed, moves you to the saddle, claims).
   2. Run `/cwdragon targets` to place an enemy dummy and a friendly dummy 16 studs ahead, under
      the nose. `/cwdragon targets bots` moves one live enemy bot and one live friendly bot there
      instead.
   3. Run `/cwdragon flame`. The report should show `EnemyTarget: HIT (100 -> 45)` and
      `FriendlyTarget: immune / missed (teammate)`.
   4. Pressing F or FLAME BURST in flight does the same, with effects.
   5. Run `/cwbots off` and remove the dummies: FLAME BURST greys out with "No opposing team".
4. **Clean landing at expiry.**
   1. Run `/cwdragon ride 8` before claiming (or during a ride, to shorten the current one).
   2. Claim and fly away from the pad.
   3. At 5 s left: LANDING SOON banner, red timer, and the dragon flies itself to the pad.
   4. At 0 s you are set down beside the pad and the camera and controls are back to normal
      (weapon visible, jump works).
   5. Spam F in the last half second: no burst after 0.
   6. `/cwdragon ride default` restores 30 s.
5. **Early end.**
   1. Press X (or DISMOUNT) mid-flight: you land in the courtyard (or by the pad), and the dragon
      lands on the pad and leaves.
   2. Repeat with `/cwkill` while riding: the ride ends, and you respawn normally.
   3. Use `/cwend` during a ride for a round reset: the dragon is removed and the rider is put down.

Other commands:

- `/cwdragon hp <n>` sets the HP.
- `/cwdragon defeat [tie] <me|blue|red>` defeats the dragon crediting a team (`tie`: equal damage,
  and the final hit decides).
- `/cwdragon live on|off` lets it fight outside a live match.
- `/cwdragon end` ends the ride.
- `/cwdragon clear` removes the dragon.

### Known gaps

- The dragon's pivot motion is server-moved (anchored), so other clients see it at the replication
  rate. The rider's own client predicts it smoothly.
- The autopilot (last 5 s) flies a direct path to the pad without a wall sweep. Keep the pad in
  open courtyard space.
- A touch player tapping Roblox's own jump button (if it is visible while seated) unseats the
  rider, which counts as an early dismount. Space and pad A are sunk at high priority during the
  ride.
- Gadgets and melee powers are not blocked while riding. Weapons are hidden in Bike mode.
- Bots do not target or fight the dragon, and they do not fly it. A bot that wins the dev claim
  race just sits in the saddle until the landing.
