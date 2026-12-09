# BLACKLINE melee skills v2

Date: 2026-12-08. The owner's feedback was that the weapon skills did too little damage, were too
small and too quick (so they missed), and had bad animations. v2 makes the four melee powers
strong, hard to miss and cinematic, and the server still decides every hit.

References: the ability compendium sheet, the Phase Blade sheet (ready / activating 0.3 s / active
/ cooldown, 16-stud dash, 1.5-stud wall pierce), the Aegis + Phase Blade "Dimensional Dash"
timeline (Windup 0-0.3, Dash 0.3-0.5, Slash ~0.5-0.6, Recovery 0.6-1.2), and the weapon skill list
(Titan Gravity Hammer "Gravity Collapse": jump, overhead swing, ground slam).

## Files

| Area | File |
|---|---|
| Numbers (server and client) | `src/shared/Weapons/Powers.luau` (`defs`, `Powers.Feel`, `Powers.Anim`, `Powers.WeaponMotion`, `Powers.Bot`) |
| Server hits, aim assist, phase dash, bots | `src/server/Systems/MeleeAbilitySystem.luau` |
| Telegraphs and impact effects | `src/client/Controllers/MeleeAbilityController.luau` |
| Animation player | `src/client/Controllers/PowerAnimPlayer.luau` |
| Camera, FOV, hit-stop, shake, stagger, flash | `src/client/Controllers/PowerCinematics.luau` (+ `CameraController.setCinematicSource`) |
| Third-person swing, weapon hold, crouch hand-off | `src/client/Controllers/CharacterRigController.luau` |
| First-person clip pose | `src/client/Controllers/ViewmodelController.luau` (`setPowerPose`, `weaponModel`) |
| Clip converter | `tools/blackline/anim2luau.mjs` -> `src/shared/Weapons/AnimData/<id>.luau` |
| Swing stamp | `src/server/Systems/WeaponSystem.luau` (`MeleeSwingAt` attribute on every accepted swing) |
| Bot casting | `src/server/Systems/BotSystem.luau` (`MeleeAbilitySystem.botTryCast` / `botBusy`) |

## Numbers

Distances in a power def are in **metres** (the Armory shows metres) and are converted with
`Powers.studs()` (Config.Scale.StudsPerMeter = 3.57). Constants named `*Studs` are already in studs.

| Power | Weapon | Shape | Old | v2 |
|---|---|---|---|---|
| Kinetic Pulse | tactical_baton | ground slam circle | r 5 m (17.9 studs), 40 dmg, 10 s | r 6 m (21.4 studs) on the aim point (aim range 4 m), **70** dmg, knockback 42 + knock-up 26 studs/s, windup 0.35 s, 10 s |
| Glacial Slam | frost_axe | jump + overhead slam circle | r 5 m, 55 dmg, 20% slow 1 s, 16 s | r 7 m (25 studs), aim range 4.5 m, **95 at the centre falling to 65 at the edge**, **40% slow for 2 s**, knock-up 30, windup 0.7 s, **18 s** |
| Phase Dash (was Shadow Dash) | shadow_tanto, crimson_fang | phase dash | 6 m dash, stops at cover, 45 dmg, 8 s | **24-stud** dash (6.72 m), 5-stud lane, passes through enemies and through cover up to **2 studs** thick, **85** to every enemy passed (once each), **0.25 s invulnerable**, windup 0.3 s, **20 s** |
| Magma Eruption | obsidian_blade | 3 eruptions in a line | 6 m x 2 m line, 3 x 30 | **3 eruptions of r 2.8 m (10 studs)** marching 8 m ahead, 0.18 s apart, **35 each** (a target can take several), knock-up 18, windup 0.4 s, 12 s |

A note on the circle radii: the brief asked for "radius 12" and "radius 14". Read as studs they
would make the rings smaller than before (the old 5 m ring is 17.9 studs), which goes against "too
small". So v2 keeps the brief's 12 : 14 ratio but makes both rings bigger than before: 6 m and 7 m
(21.4 and 25 studs). If the owner wanted exactly 12 and 14 studs, set `radius = 3.36` and
`radius = 3.92` in Powers.luau.

The windups match the clips' Impact cues (kinetic_pulse 0.35, glacial_slam 0.7, magma_eruption 0.4).
The shadow_dash clip has its DashStart at 0.2 s and the server windup is 0.3 s (the Phase Blade
sheet); the player stretches the clip so DashStart lands on the server's dash.

### Hit rules (server, MeleeAbilitySystem)

* The request is `MeleeAbility(aim)` with `aim` = the camera look vector. It is rate-limited
  (`RequestMinInterval` 0.2 s, `MaxRequestsPerSecond` 6) and validated: finite, roughly a unit
  vector (otherwise the body's facing is used), in match, combat live, alive on a team, the melee
  that carries the power in hand, not EMP'd, off cooldown, no windup or active window running.
* **Aim assist (Circle).** The centre is the nearest enemy inside `Powers.LockConeDegrees` (14 deg)
  of the aim ray and in sight (clamped to `aimRange`), else the floor under the crosshair within
  `aimRange`, else `impactAhead` in front. A centre is never placed on the far side of a wall.
  Once the power is accepted the centre is fixed, and every client draws the telegraph ring there
  for the whole windup (a faint fill, a bright edge, and an inner ring that closes as the impact
  nears), so enemies can step out of it. That is the counterplay.
* **Circle hit.** An enemy is hit when its body is inside the radius (`BodyRadiusStuds` 1.2), its
  feet are on the same floor (`FloorToleranceMeters` 3), and it can be seen from 2 studs above the
  centre (root or head). Damage falls off linearly (`Powers.circleDamage`).
* **Line.** Each eruption stops short of a wall and hits every exposed enemy in its circle once.
* **Phase Dash.** A body box sweeps ahead in 0.5-stud steps. A blocked stretch up to
  `PhaseWallStuds` (2) plus the body depth is phased through. Thicker cover, or a terrain wall,
  ends the dash before it. A landing spot must have a floor (no drop deeper than 40 studs),
  standing clearance (a 1.6 x 5 stud box), and be inside the active arena's bounds. After passing
  a wall, the landing must also be walkable back to the start within 160 studs (PathfindingService),
  so a dash can never end in the void or in a sealed room. Otherwise the dash stops at the last
  valid point before the wall. Every enemy in the lane between the start and the landing takes the
  damage once (no line of sight needed). The root is moved to the landing, and an invisible
  ForceField named `BlacklinePhase` makes the dasher invulnerable for `dashSeconds`. Firing does
  not end this ForceField (WeaponSystem skips it for players and bots). The dash is refused while
  carrying the Core.
* Damage goes through `WeaponSystem.damage` (players) or `WeaponSystem.npcDamage` (bots), so team
  rules (`Config.Blaster.FriendlyFire`), shields, downs, kills, credits and stats all apply.
  Knockback: the server pushes bots and dummies. A hit player pushes their own body from the
  PowerFx hit list, because they own its physics.
* Bots: `botTryCast` checks reach per shape (circle: aim range + 70% of the radius; line: 3 studs
  to the line length; dash: 4 studs to 95% of its length, at most 6 studs of height difference)
  and line of sight. They roll `TryChance` 0.45 each `ThinkSeconds` 0.5 and wait `FirstUseDelay`
  3 s after spawning. Their cooldowns are x1.25. A circle locks on the bot's target. During the
  windup the bot draws the melee that carries its power, stands still and holds fire. It then
  gets its gun back.

## Animation player

### Converter

`node tools/blackline/anim2luau.mjs` converts every `blackline/assets/anim/<id>/<id>.anim.json`
that is present into `src/shared/Weapons/AnimData/<id>.luau`. Pass ids to convert only those. The
integration step just reruns it after new clips land. Tracks are flat number arrays, one entry per
sample in `times`:

* `joints.<R15 joint>`: Motor6D.Transform (7 numbers: position + quaternion).
* `weapon`: the Grip relative to the UpperTorso.
* `parts.<name>`: a weapon sub-part's offset from rest (3 numbers).
* `fp.grip` / `fp.hand_l`: first person, camera space before `Config.Viewmodel.Scale`.
* `cues`: `Impact` is the moment the server windup ends. The fallbacks are `contactSeconds`, then
  `DashStart`, then `Hit`.

After converting, the tool checks each clip against `Powers.luau`. Cue `Impact` must equal the
power's `windup`. For Line powers, cue `Pulse<k>` must equal `windup + (k - 1) * pulseGap`. It also
warns about a power with no clip, a clip with no power, and any module over 200 KB. A mismatch exits
with code 1 and is only reported. The server timing is never changed: fix the clip (re-time it in
Blender) or update the windup on purpose.

Quaternions are normalised and kept on one hemisphere. A sample that is missing a track repeats the
previous value. Current output: all four clips (kinetic_pulse 38 samples, glacial_slam 40,
shadow_dash 37, magma_eruption 37; every clip has 15 joints, a weapon track and fp).

### Playback (`PowerAnimPlayer`)

* It starts on PowerFx "windup" for every caster, including bots and other players. The local
  caster starts it on the press (prediction) and it is re-timed when the server answers. If the
  server never answers, it fades out 0.5 s after the predicted impact.
* **Impact lands exactly on the server's windup.** PowerFx carries the server impact time. The
  clip is time-warped so its Impact cue arrives then, and it plays at authored speed after that.
  A re-time continues from the current clip time and never jumps.
* Blend in and out over `Powers.Anim.BlendSeconds` (0.08 s), and also on a cancel.
* **Body.** The player writes Motor6D.Transform for the 15 R15 joints in PreSimulation. To stay out
  of the crouch pose's way, CharacterRigController calls `undo()` before its crouch pass and
  `apply()` after it. A crouched player's clip gets its LowerTorso lifted by the crouch drop so the
  feet stay on the floor. Characters further than 300 studs are skipped.
* **Weapon.** `holdC0()` blends the world weapon hold (BlacklineHold.C0) toward the clip's weapon
  track. The IK hands follow it.
* **First person.** The `fp.grip` track drives the local viewmodel through
  `ViewmodelController.setPowerPose`, on top of every other pose layer.
* **Cleanup.** A clip ends on death, when the character leaves the tree, when the melee is put away
  mid-clip (fade), and at the clip's end. A cancelled server windup (attribute PowerWindupUntil
  cleared) also cancels the local clip and camera move.

### Weapon motion (`Powers.WeaponMotion`, from the melee TRACKER.md files)

* tactical_baton: `Shaft_Inner` and `Coil` slide out 0.62 studs (Blender -Y = Roblox -Z) over
  0.16 s on equip, on both the world weapon and the viewmodel, and follow the clip's part track
  after that. The `Coil` lights up during the Kinetic Pulse windup and fades after the impact.
* frost_axe: the `Glow` strip flares during Glacial Slam.
* obsidian_blade: the `Glow` part flares during Magma Eruption.

### Third-person melee swing

The server stamps `MeleeSwingAt` (server time) on the character for every accepted normal melee
swing. CharacterRigController plays a procedural 0.42 s swing on other players' weapon hold (wind up
and to the side, slash across, recover), alternating sides, and the IK arm follows.

## Cinematic feel (client only, cosmetic: `PowerCinematics`, tuning in `Powers.Feel`)

* **Caster windup.** The camera moves over the shoulder or pulls back (`camOffset`, camera space)
  with a Dutch tilt (`camRoll`) and a small FOV change (`fovWindup`). Glacial Slam also rises with
  the jump (`rise`). After the impact the camera eases back over `camSeconds` (0.3-0.5 s). The move
  is clamped out of walls.
* **FOV punch** at the impact (`fovImpact`, decays over 0.35 s).
* **Hit-stop.** When the impact hits someone, the caster's camera move and clip freeze for
  `hitStop` (60-80 ms).
* **Camera shake** for everyone near an impact, scaled by distance (`shake` at the centre, falling
  to 0 at `shakeRadius`). It is 1.6x for the victim.
* **Victims.** A white flash (Highlight, 0.14 s) and a stagger (lean away + knock-up pop, 0.38 s)
  that everyone sees. The victim's own body is pushed (knockback / knock-up).
* **Reduce Motion.** The Roblox setting (GuiService.ReducedMotionEnabled) or the player attribute
  `Setting_reduceMotion = true` scales every camera move, FOV change and shake to 20%
  (`ReducedMotionScale`).

## Phone performance

Effects are anchored parts with CanQuery and CanTouch off. Particles are short bursts, with no
lights added. The animation player parses each clip once and keeps one table per animated
character. Its per-frame work is sampling and lerping, with no new tables. The camera wall ray
reuses one RaycastParams.

## Test steps (Studio, one client is enough; two clients to check that everyone sees the same thing)

1. `/cwsolo` (or start a match), then `/cwkit tactical_baton`. In live combat, `/cwkill` to respawn
   with the kit. Draw the melee (3).
   * The baton's inner shaft and coil slide out on equip, in first person and when seen by a
     second client.
2. `/cwring kinetic_pulse`. Look level, stand still and press E.
   * The telegraph ring appears on the floor for 0.35 s (on both clients).
   * RingInside takes about 70, RingOn takes 70 (no falloff for Pulse), RingOutside takes nothing,
     and RingWalled (behind CrosswireDevWall) takes nothing.
   * The coil glows during the windup. The camera pushes in and tilts, the FOV punches, and
     hit-stop plays because someone was hit. Dummies flash white, stagger and are knocked back.
   * The body clip plays on your character as seen by a second client. The impact frame lands as
     the ring fires.
3. `/cwrecharge`, then `/cwkit frost_axe` (`/cwkill` in live combat). Run `/cwring glacial_slam`,
   then press E.
   * The jump and overhead slam take 0.7 s and the camera rises.
   * RingInside takes about 67 (falloff from 95 to 65), RingOn about 65, the others nothing.
   * Hit dummies are slowed (40% for 2 s) and the axe's Glow strip flares.
4. Aim assist: `/cwdummy` puts an enemy 16 studs ahead. Aim roughly at it (within 14 degrees) and
   use Pulse or Slam.
   * The ring centres on the dummy (up to the aim range).
   * Aimed at the floor, the ring lands under the crosshair.
5. Phase Dash: `/cwkit` (shadow_tanto, `/cwkill` in live combat), then `/cwdummy`.
   * Dash through the dummy: it takes 85, you land behind it, and purple afterimages follow the
     path.
   * Dash at a thin wall (2 studs or less) with open floor behind it: you come out on the far side.
   * Dash at a thick wall, a wall with a sealed room behind it, or toward a ledge over the void:
     the dash stops before the wall or ledge.
   * Have a second client shoot you right after the dash: no damage during the first 0.25 s
     ("Shielded").
   * The dash is refused while carrying the Core.
6. Magma Eruption: `/cwkit obsidian_blade`. Three eruptions of 10-stud radius march ahead and stop
   at a wall. A dummy standing where two eruptions overlap takes 35 + 35.
7. Bots: `/cwbots 4`. Bots draw a melee and use their power when you are in reach; you can see the
   telegraph ring and step out of it. Their cooldowns are 1.25x a player's.
8. Cancels: start a windup and swap weapon (1).
   * The clip fades out, the camera eases back, and the telegraph disappears.
   * The power stays spent.
   * Dying mid-windup leaves no stuck pose.
9. Crouch (C) and use a power while crouched: the clip plays and the feet stay on the floor. After
   the clip the crouch pose returns.
10. Reduce Motion: turn on Roblox's Reduce Motion setting (or set the attribute
    `Setting_reduceMotion` = true on your Player). The camera moves and shake are much smaller.
11. Third-person swing: from a second client, watch a player attack with a melee. The arm and
    weapon swing, alternating sides.

## Checks run here (not in Studio)

* `node tools/blackline/anim2luau.mjs` writes four modules with no warnings.
* selene (Roblox std) reports no findings in Powers, MeleeAbilitySystem, MeleeAbilityController,
  PowerAnimPlayer, PowerCinematics, CharacterRigController, CameraController, BotSystem or
  WeaponSystem. Two older findings are outside this work: `DevCommands` has a duplicate `env` key,
  and `ViewmodelController` gets a false positive on `CFrame.identity:Lerp`.
* Not run here: Luau type checking (no luau-lsp in this environment) and everything in Studio
  above.
