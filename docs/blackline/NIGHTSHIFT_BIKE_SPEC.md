# NIGHTSHIFT bike: implementation spec (owner request 2026-12-02)

Owner ask: a rideable bike (reference sheets "BLACKLINE / NIGHTSHIFT" and "COMBAT KIT": dark gunmetal, orange
accents, hubless wheels, canopy, two orange-lit side gun pods). While riding: side guns that shoot, rider
armor (extra health), and ramming / running over enemies deals damage. Nothing is implemented yet.

## Approach (reuse the Recon Drone pattern, GadgetSystem + DroneController)
Kinematic, server-validated: the rider's client predicts the pose and sends it on an unreliable remote
(~20 Hz); the server checks a movement budget (speed), map bounds (arenaBounds), wall sweep (the drone's
`sweep`, bigger radius) and recomputes Y from a ground raycast, then PivotTo + Correct/CorrectSeq on clamp.

## Files
- `src/shared/Vehicles.luau`: def `nightshift`: maxSpeed 55, accel 30, brake 45, turnRate (scaled by
  speed), radius 1.4, health 350, riderArmor 60, gun {damage 14, head 1.5, rate 8/s, range 260, heat 50
  shots, regen 6/s after 1 s idle, cone 35 deg from bike forward}, ram {minSpeed 22, damage = clamp(speed*1.6,
  30, 120), radius 3.2, perVictimCooldown 0.8}, respawnSeconds 20, explodeRiderDamage 30.
- `src/shared/Vehicles/BikeModel.luau`: builds a proxy part bike (until a mesh exists in
  ReplicatedStorage.BlacklineAssets.Vehicles.Nightshift): body, canopy, 2 hubless wheels with orange ring,
  2 side pods with `Muzzle` attachments, a `Seat` (Seat instance), CanQuery on hull parts.
- `src/server/Systems/VehicleSystem.luau` (add to ORDER after GadgetSystem): spawn 1 bike per team near the
  team spawn per arena; ProximityPrompt "Ride" (own team only); Seat:Sit(humanoid); remotes in Net:
  `BikeControl` (unreliable: position, yaw), `BikeFire` (direction), `BikeExit`. Ram check on every accepted
  move (enemy combatants + dummies via MapSystem.combatants, WeaponSystem.damage(player, victim, dmg,
  "bike_ram", bikePos)). Guns like droneGun (castLiving + droneShotParams pattern, ShotFx to others).
  Bike Health attribute; register a WeaponSystem world-hit handler (like droneHit) so shots damage it;
  destroyed -> Explosion visual, rider dismounted + hazardDamage, respawn timer. Dismount on death, exit,
  FlowState change, GadgetSystem.reset-style match reset.
- Rider armor: character attribute `Armor` (60 on mount, cleared on dismount, not refilled by re-mounting
  within respawn cycle). In `WeaponSystem.damageCharacter` (and `hazardDamage`) absorb from `Armor` before
  `humanoid:TakeDamage`. HUD shows an armor bar over health when `Armor` > 0.
- Client `src/client/Controllers/BikeController.luau`: on Seat occupant = local humanoid -> InputController
  mode "Bike" (generalise the Drone-only checks in InputController lines ~185/236/243/271/314/570,
  FlowController cameraModeFor, GadgetController line ~134, CameraController suspended), chase camera
  (behind + above, mouse / right-drag look offset), steer from InputController.stickVector() + default
  move vector, fire with droneFiring()-style hold (MB1 / R1 / touch FIRE), exit F / pad B / touch EXIT.
- ControlsController: bike cluster (FIRE, EXIT, BOOST optional) reusing the drone cluster code path.
- Blender: `blackline/blender/vehicles/build_nightshift.py` following .claude/skills vehicle-artist +
  hard-surface + qa-review (see blackline/blender/skills_test/build_hover_bike.py for the pattern);
  objects SM_Nightshift_Body / _Wheel_F / _Wheel_R / _Pod_L / _Pod_R / _Canopy, sockets Seat, Muzzle_L/R.
- Test: extend tools/studio/playtest-drone.mjs into playtest-bike.mjs (mount, drive, fire, ram a frozen
  bot, armor absorbs, dismount).
