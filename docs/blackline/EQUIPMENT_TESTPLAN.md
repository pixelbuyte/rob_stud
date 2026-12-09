# BLACKLINE equipment flow: Studio test plan

This plan proves `docs/blackline/EQUIPMENT_SPEC.md` section 9 and walks the whole equipment flow once:
join → HQ → FIND MATCH → vote → team pick → deploy → switch 1-2-3-4 → fire → power → buy in the Armory
mid-match → die and respawn with the purchase → match end → earnings → PLAY AGAIN.

Nothing here has been run yet. Tick a step only after watching it happen in Studio, and write down
anything that differs (with a screenshot when it is visual).

## 0. Setup

1. Sync the code: `node tools/studio/sync.mjs --studio <id>`.
2. Studio → Test → Clients and Servers → **2 players** → Start. You get a Server window and the windows
   Player1 (desktop) and Player2 (phone later, section 6). In a local test server Player1 has
   UserId `-1` and Player2 `-2`.
3. Keep the Server window's Output open. Dev commands (Studio only, `src/server/Systems/DevCommands.luau`):

   | Command | Use |
   |---|---|
   | `/cwduo` | queue size 2, so the two clients start a session together |
   | `/cwmap <blacksite\|district09\|frostline\|floodline>` | the next session plays that map and skips the vote |
   | `/cwbots off` / `/cwbots 4` | no bots (sections 1 to 4) / bots back (section 5) |
   | `/cwkit [melee id]` | owns and equips the test loadout `sg12_breaker`, `p9_sidekick`, `shadow_tanto`, `ghost_module`; with a melee id (`frost_axe`, `tactical_baton`) that melee replaces the Tanto. During live combat the weapons apply from the next spawn, so follow with `/cwkill` |
   | `/cwcr [n]` | adds n Credits (default 5000) for Armory purchases |
   | `/cwring [glacial_slam\|kinetic_pulse]` | enemy dummies just inside, on and just outside the power's ring from your current impact point, plus one well inside the ring behind a grey wall (`CrosswireDevWall`, removed after 180 s) |
   | `/cwrecharge` | clears every melee power cooldown |
   | `/cwcap <n\|off>` | team-picker capacity per team (1 makes two clients race for one spot) |
   | `/cwjoin` | joins the running session (picker over the live match), like FIND MATCH |
   | `/cwteam red\|blue`, `/cwkill`, `/cwdummy`, `/cwend`, `/cwtime <s>`, `/cwflow`, `/cwreward` | as before |

   The same commands run from the Server command bar without moving the camera:
   `game.ServerStorage.CrosswireDev:Invoke("/cwring glacial_slam", -1)` (the last argument is the UserId).
4. Client-side readout (client command bar):
   `game.Players.LocalPlayer.PlayerScripts.BlacklineClientDev:Invoke("state")` prints
   `equipped=<slot> weapon=<id> ammo=<mag>/<reserve> gadget=<id> crouch=… aim=…`.
   `:Invoke("slot", "Secondary")` requests a slot as if the key were pressed.
5. Attributes to watch (Server window Explorer):
   * `Players.Player1`: FlowState, Credits, Owned, Equipped_*, Queued_Gadget1/2, PowerId, PowerReadyAt,
     PowerWindupUntil, PowerActiveUntil, PickedTeam, PickEndsAt, M_*.
   * the character model: Crouching, SlowFactor, SlowedUntil.
   * `ReplicatedStorage.CrosswireState`: SessionPhase, TeamPickOpen, TeamCountTeal, TeamCountAmber,
     TeamCapacity, SpectatorCFrame.
6. In both clients' chat: `/cwduo`, `/cwbots off`, `/cwkit`, `/cwcr`. Check on the Server that both players
   now have `Equipped_Primary = sg12_breaker`, `Equipped_Secondary = p9_sidekick`, `Equipped_Melee =
   shadow_tanto`, `Equipped_Gadget1 = ghost_module`.

## 1. Join, HQ, queue, vote, team pick, deploy

| # | Do | Expect |
|---|---|---|
| 1.1 | Both: ENTER HQ. Press 1-4, E, C, Shift, click. | HQ screen; nothing fires, no viewmodel, no crouch (camera does not drop), no sprint, no power request (Output quiet). |
| 1.2 | Both: FIND MATCH. | Session starts; map vote (or straight to the picker after `/cwmap`). |
| 1.3 | Vote ends. | FlowState `Briefing`. The camera jumps to a spectator view over the live arena with a light blur; the UI is sharp. "Choose a Team" over two equal cards, **RED left, BLUE right**, each about 15% of the screen width, counts `0 / 4`. The slim strip under them shows the equipped primary and gadget, EDIT LOADOUT and the countdown. |
| 1.4 | Player1 taps RED. | Both clients: RED `1 / 4` within a moment (TeamCountAmber = 1). Player1's cards fade and the blur clears; the camera stays on the arena until deploy. |
| 1.5 | Player2 taps RED too. | Refused with a toast (TEAMS STAY EVEN - JOIN BLUE); RED stays `1 / 4`; the cards unlock. Tap BLUE: confirmed, BLUE `1 / 4`. |
| 1.6 | Countdown ends. | FlowState `InMatch`; both spawn at their team's spawn holding the SG-12 in first person; the picker camera and blur are gone; the HUD and controls show. |

## 2. Proof 1: per-weapon magazine and reserve (spec 9.1)

| # | Do | Expect |
|---|---|---|
| 2.1 | Player1 with the SG-12 out. | Ammo panel `6 / 24`. Quickbar: four cards (SG-12 active: orange border, underline, check), a smaller Q chip for Gadget2, health bar `+ 100 / 100` above. |
| 2.2 | Fire once. | `5 / 24`. ClientDev `state` reads `ammo=5/24`. |
| 2.3 | Press 2. | P-9 in hand, its own magazine and reserve; the active card moves to slot 2. Held fire or aim does **not** carry over: keep the mouse button down while pressing 2, nothing fires until you release and press again. Movement keeps going. |
| 2.4 | Press 1. | SG-12 back at `5 / 24` (not refilled). |
| 2.5 | Player2 watches Player1. | The third-person weapon in Player1's hands changes SG-12 → P-9 → SG-12 with each swap. |
| 2.6 | Press R with the SG-12. | Reload moves rounds from the reserve: `6 / 23`. With an empty reserve R does nothing. |
| 2.7 | `/cwkill`, wait for the respawn. | SG-12 `6 / 24` and P-9 full again. |

Screenshot: shotgun selected and pistol selected from the same spot and camera.

## 3. Proof 2: Tanto, Dash, cooldown while away (spec 9.2)

| # | Do | Expect |
|---|---|---|
| 3.1 | Press 3. | Tanto in hand. The violet DASH diamond shows beside FIRE (desktop: beside the ammo panel, with an `E` hint), state READY. The ammo panel reads MELEE. |
| 3.2 | Click once. | A normal slash (no power, no cooldown). |
| 3.3 | Press E. | Windup (ring fills, ~0.2 s), the dash forward up to 6 m (21 studs) with violet afterimages, a trail and a slash ribbon; it stops short of solid cover, including knee-high cover. PowerReadyAt = now + 8. The diamond dims and counts down. |
| 3.4 | Press 1 during the cooldown, wait 3 s, press 3. | While away the diamond is hidden and the melee card shows the cooldown; back on the Tanto the diamond shows the remaining time (about 5 s), not a restarted 8 s. |
| 3.5 | Press E while cooling down. | Nothing is sent that the server accepts; PowerReadyAt unchanged. |
| 3.6 | Player2 watches 3.3. | The same windup and dash effects at the same place. |
| 3.7 | Dash into a dummy (`/cwdummy`, then E facing it). | The dummy takes 45 once; kill feed and stats work if it dies. |

Screenshots: knife with Dash ready (same camera as section 2), knife with Dash cooling down.

## 4. Proof 3: Glacial Slam and Kinetic Pulse hit area (spec 9.3)

Run once with `/cwkit frost_axe` and once with `/cwkit tactical_baton` (each followed by `/cwkill` if the
match is live; press 3 after the respawn).

| # | Do | Expect |
|---|---|---|
| 4.1 | Stand on flat floor in open space, melee in hand, do not move or turn. From the Server command bar: `game.ServerStorage.CrosswireDev:Invoke("/cwring glacial_slam", -1)` (or `kinetic_pulse`). | Four enemy dummies: RingInside (left), RingOn (ahead, its body overlapping the ring line), RingOutside (right), and RingWalled to the right, well inside the ring but behind a grey wall. The Output line gives the distances. |
| 4.2 | Press E without turning. | Windup: a thin warning ring on the floor at the gameplay radius and a charge glow on the weapon (Slam 0.7 s, Pulse 0.35 s). Impact: the ring expands to exactly the same radius. |
| 4.3 | Look at the dummies' health. | RingInside and RingOn hit (Slam: 100 → 45 and a short frost outline, SlowFactor 0.8 for 1 s; Pulse: 100 → 60). RingOutside and RingWalled untouched. |
| 4.4 | Compare with the visible ring. | RingOn's body touches the ring line; RingOutside's body is clearly outside it. The ring the player sees is the area that hits. |
| 4.5 | Player2 watches. | Same windup and impact at the same floor point and the same radius. |
| 4.6 | Stand on a ledge more than 2.5 m above a dummy inside the radius and use the power. | The dummy below is not hit (another floor). |
| 4.7 | Jump and press E in mid-air over a gap. | Nothing happens and no cooldown (no floor, no power). |
| 4.8 | Player2 (enemy) stands in the ring of a Slam. | Player2 takes 55, the frost vignette shows at the screen edges for 1 s and walking is 20% slower but still possible. |
| 4.9 | A teammate inside the ring (`/cwteam` both to the same team). | Not hit. |

`/cwrecharge` clears the cooldown between tries. Screenshots: windup, peak and recovery for both ground-slam
powers, and one first-person shot per power (repeat with `/cwkit obsidian_blade` for Magma Eruption:
three pulses along a 6 m line, a target takes each pulse at most once).

## 5. Gadget slot, crouch, Armory, respawn, results

| # | Do | Expect |
|---|---|---|
| 5.1 | Press 4. | Ghost Module in hand (first and third person); FIRE uses it. The ammo panel shows its cooldown. After the use the previous weapon comes back. G still uses slot 4 at once; Q uses Gadget2. |
| 5.2 | Press C in the match. | Player1 crouches; Player2 sees Player1's body lower (character attribute Crouching = true). Shift stands up and sprints. |
| 5.3 | `/cwkit` again with the default loadout, then `/cwbots 4` for the next session if you want bots. Press the cart (top right) or B. | The Armory opens over the match, held fire and aim are cleared, mouse free. Wallet top right matches Credits. |
| 5.4 | Buy the M45 Enforcer (ADD TO CART → CONFIRM). | Credits drop by 700; `Owned` gains `m45_enforcer`; the button becomes EQUIP · NEXT SPAWN. |
| 5.5 | EQUIP, close the Armory. | Toast "(from your next spawn)". The current life keeps the P-9 (`Equipped_Secondary = m45_enforcer` already on the server). Controls return; first-person mouse lock back. |
| 5.6 | Buy and equip the Decoy Projector mid-match. | It goes to slot 4 (Gadget1); `Queued_Gadget1 = decoy_projector`, the button reads EQUIPPED · NEXT SPAWN, slot 4 still holds the Ghost Module this life. |
| 5.7 | `/cwkill`, wait 5 s. | Respawn with the M45 in slot 2 and the decoy in slot 4; `Queued_Gadget1` cleared. |
| 5.8 | Get an elimination (shoot Player2 or a bot). | `+20 CR` toast; Credits +20 at once. |
| 5.9 | Hold the podium (or Tab). | The live scoreboard pops up (both teams, K / D / A / CAP, your row marked) and hides the instant you release. Moving and firing keep working while it shows. |
| 5.10 | `/cwend`. | Results: outcome, score, player table and the earnings list (eliminations, assists, captures, completion, victory or draw) with the total and the wallet after; VIEW ARMORY, PLAY AGAIN, RETURN TO HQ. `/cwreward` changes nobody's Credits. |
| 5.11 | VIEW ARMORY, close it, PLAY AGAIN. | The Armory opens over the results and closes back to them. PLAY AGAIN queues (FlowState `Queued`). |

## 6. Phone layout (Player2)

In Player2's window turn on the Device Emulator (Test → Device), pick a landscape phone at **667x375**,
then repeat at **844x390** (narrow notch phone).

| # | Do | Expect |
|---|---|---|
| 6.1 | Team picker. | Cards ~15% of the width (at least 104 px), whole card tappable, strip below fits, nothing under the Roblox menu buttons. |
| 6.2 | In the match. | Joystick bottom left with a small SPRINT button to its right; pushing straight ahead sprints by itself. Quickbar and health bar bottom centre. FIRE (orange ring) bottom right with JUMP, AIM, RELOAD and CROUCH around it, the ammo panel beside it. Score plate top centre (BLUE left, RED right). Wallet, cart and podium top right in the safe area. Every touch target at least 44 px. |
| 6.3 | Tap each slot card, the Q chip, and the diamond with the Tanto out. | Same results as sections 2, 3 and 5. A finger held on FIRE turns the camera. |
| 6.4 | Hold the podium with one finger and move with the other. | Scoreboard shows only while held; movement keeps working. |
| 6.5 | Open the Armory from the cart. | It fits the screen; the cart is collapsible; closing restores the touch controls. |

Screenshots: team picker on a phone, and the view right after spawning.

## 7. Proof 4: team picker races and late join (spec 9.4)

| # | Do | Expect |
|---|---|---|
| 7.1 | Next session, before the picker opens: `/cwcap 1`. Both tap RED at the same moment. | Exactly one is confirmed (RED `1 / 1`); the other's picker refreshes with RED FULL and can pick BLUE. |
| 7.2 | Neither picks. | At the countdown end both join the smaller team (one each). |
| 7.3 | Player2, during a live match: leave it with `game.ReplicatedStorage.CrosswireNet.FlowReturnHQ:FireServer()` in Player2's command bar, then FIND MATCH (or `/cwjoin`). | Player2 sees the live match behind the picker with a running count (PickEndsAt countdown, 15 s), picks a team and deploys into the running match. If they don't pick, they join the smaller team when the time runs out. |
| 7.4 | `/cwend` while Player2's picker is open. | Camera and blur are released, no stuck spectator view. |
| 7.5 | `/cwcap off`. | Capacity back to 4. |

## 8. Recon drone after the slot change (spec 8)

`/cwkit` gives the Ghost Module; pick the Recon Drone into Gadget1 in the loadout editor before deploying.
Press 4 then FIRE (and G separately): launch, fly, the battery drains, exit with G (or the drone's EXIT button on touch), the
weapon comes back. Nothing in the Armory or the scoreboard opens over the drone feed.

## Known risks to watch for

* None of this has run in Studio or through a Luau type checker; a strict-mode error stops a whole module.
  Check the Output of both the Server and each client on start.
* The equipment sprites (`RoundButton`, `PowerDiamond`, `SlotCard`, `CreditChip`, `TeamCard`, item icons)
  are still empty in `Config.Controls.Images`, so the HUD runs on its shape fallbacks. Ids uploaded on
  2026-11-29 are in `assets/ui/blackline/uploaded_ids_2026-11-29.json`, but `credit_chip.png` and
  `icon_reset.png` were redrawn after that upload; re-upload those two before filling the ids.
* Power cooldowns reset on death and on a new life; gadget cooldowns do not.

## Polish pass (2026-11-30): feel, solo start, MELEE and power ring, barrel damage

Four changes were built and reviewed without Studio. After syncing and starting the test server, first
check the **Server Output**: `[Crosswire] missing system module HazardDamageSystem` must not appear, and
neither the server nor either client may show a red error. Tick a row only after watching it happen.

### P1. Feel: recoil, sensitivity, weapon switching

Setup: Clients and Servers with 1 player, `/cwsolo`, then `/cwbots off` once you are in the match. Use
`/cwgun ar47_vandal`, `/cwgun dmr14_hunter` and `/cwgun sg12_breaker` for the comparison rows.

| # | Do | Expect |
|---|---|---|
| P1.1 | AR-47: aim at a mark on a wall about 20 studs away and hold fire for a whole magazine without moving the mouse. | The view climbs about 2° at most, clearly less than before, with a small sideways drift. About 0.1 s after release it returns to the mark. |
| P1.2 | Spray again while pulling the mouse down steadily. | Your pull cancels the climb. After release the view does **not** drop below your aim point. Every shot still kicks a little; recoil must not disappear while you pull. |
| P1.3 | Look straight up (top limit) and fire a burst. | No sudden drop when you stop. The view stays put. |
| P1.4 | DMR and SG-12, single shots. | Each shot kicks less and comes back faster than before. |
| P1.5 | Mouse at hip, then ADS (right mouse). | Hip turning is a little slower than the Roblox default. ADS is slower again (AR-47 about 0.43, DMR about 0.29). The `adsSensitivity` setting still changes ADS. |
| P1.6 | Touch (Device Emulator): drag on open screen, then drag starting on FIRE, at hip and in ADS. | Both turn at about 0.72 of the old rate, and ADS is slower again. The `touchSensitivity` setting changes both. |
| P1.7 | Start a reload and press 2 halfway through. | The pistol comes out at once and the reload is cancelled. Press 1: the rifle has the magazine it had before. |
| P1.8 | Hold fire with the rifle, press 2 and then 3 mid-burst. | Each swap is immediate. The new item fires only after its equip delay (Rifle 0.3 s, Sidearm 0.25 s, Melee 0.25 s). |
| P1.9 | Spam 1 and 2 for 5 s with fire held, then stop. | Neither weapon's HUD ammo jumps when the next server update arrives. No shot came from the weapon that was not in hand. |
| P1.10 | Die mid-spray (`/cwkill`) and respawn. | The first view after respawn is level, with no leftover downward recovery. |

### P2. Solo start and bot names

| # | Do | Expect |
|---|---|---|
| P2.1 | Studio **Play** (one player). In HQ press FIND MATCH. | The session starts at once, because every human is queued: vote, briefing, match. The notice reads `MATCH FOUND - BOTS FILL THE TEAMS`. You have 3 bot teammates and 4 bot enemies. |
| P2.2 | Clients and Servers, **2 players**. Only Player1 presses FIND MATCH. | Under DEPLOY, Player1 sees `STARTING WITH BOTS IN 8s` in orange, counting down. The HQ world screen shows `SEARCHING 1/2  BOTS IN …S`, and `/cwflow` shows `soloIn=` counting down. At 0 the session starts. Player2 can join it later with FIND MATCH. |
| P2.3 | Both players press FIND MATCH within 8 s. | A normal 2-player start, with a plain `MATCH FOUND` notice. |
| P2.4 | `/cwbots off`, then only Player1 queues. | There is no countdown and it never starts alone. Run `/cwbots 4` afterwards. |
| P2.5 | Look at the bots in a match. | Names vary in shape (for example `NovaStrike`, `ShadowFox77`, `kilo_drift77`). None repeats or matches a player's name. The overhead tag is just the name, with no `(bot)`. |
| P2.6 | Hold Tab (or the podium), and kill a bot. | The scoreboard and the kill feed show a small grey **BOT** before the bot's name. Players never get it. |
| P2.7 | `/cwkill` a bot and let it respawn. | It keeps its name. |

### P3. MELEE quick strike and the power ring

Setup: `/cwsolo`, `/cwkit` (Tanto), `/cwdummy`.

| # | Do | Expect |
|---|---|---|
| P3.1 | Rifle in hand, the dummy in melee range, press **V** once. | The Tanto comes out and lands **exactly one** swing, which damages the dummy. The Tanto stays in hand. |
| P3.2 | Press V three times quickly. | At most one swing per press, and never a rifle shot. |
| P3.3 | Press **3**. | It only swaps, with no swing. |
| P3.4 | `/cwkit tactical_baton`, `/cwkill`, then press V with the rifle out. | One swap and one swing with the Baton. |
| P3.5 | Phone at 667x375, then 844x390: the touch cluster. | A round MELEE button sits left of CROUCH. It is at least 44 px and overlaps nothing (power diamond, quickbar, Core line). It shows only in a match, and tapping it does the same as V. |
| P3.6 | Use the melee power (E or the diamond) and wait for READY. | WINDUP: the border dims and fills in full colour. COOLDOWN: a dimmer fill with the seconds counting down. At READY the diamond pops (1 → 1.08 → 1 over 0.25 s) and the glow flashes once. `/cwrecharge` also ends in one pulse. |
| P3.7 | Ring sprite. | `Config.Controls.Images.PowerRing` is still empty, so P3.6 shows the **bottom-to-top fill**. After `assets/ui/blackline/power_ring.png` is uploaded and the id filled in, repeat P3.6: a ring sweeps clockwise from the top. |

### P4. Explosive barrels hurt players (HazardDamageSystem)

Setup: Clients and Servers with 2 players, `/cwduo`, both press FIND MATCH, then `/cwbots off`. Put
Player1 and Player2 on **opposite** teams (`/cwteam red` and `/cwteam blue`), and run `/cwdummy` near Player1.

| # | Do | Expect |
|---|---|---|
| P4.1 | Player1 faces the dummy from about 10 studs and runs `/cwboom 10`. | The barrel explodes and the dummy loses health. `/cwboom` 4 studs from the dummy hurts it more (linear falloff, never below 25%). |
| P4.2 | Player2 stands about 5 studs from where the barrel will go, and Player1 runs `/cwboom` facing them. | Player2 takes damage. On a kill, the feed names **Player1** as the killer and TDM counts it. Player2's damage indicator points at the barrel, not at Player1. |
| P4.3 | Player1 runs `/cwboom 4`. | Player1 takes half the damage. If it kills Player1, the feed shows Player1's own name, with no kill credit and no score. |
| P4.4 | Repeat P4.2 with Player2 fully behind a solid wall (`/cwenv room`, or the `/cwring` wall). | Player2 takes nothing. |
| P4.5 | Stand within 4 studs of the burning barrel for its 6 s fire. | 5 HP every 0.5 s while in range and in sight. Stepping out stops it. Through a wall it does nothing. |
| P4.6 | Both on the same team (`/cwteam red` for both), with friendly fire off. | The teammate takes no blast or fire damage, and Player1 still takes their own half. |
| P4.7 | Player1 sets off a barrel, dies (`/cwkill`) and respawns within the 6 s fire while Player2 stands in it. | Player1's fresh spawn shield stays up. |
| P4.8 | `/cwend` while a barrel burns. | The burn stops with the reset. There is no damage in the next match. |
| P4.9 | `/cwboom` in HQ or on the results screen (not deployed). | Nobody takes damage outside live play. |

### P5. Ghost Module cloak (2026-12-08)

Code: `GadgetSystem` (server state: character attributes `GhostStart` / `GhostUntil` / `GhostBroken`),
`CloakFx` (all cloak visuals), `GadgetController` (screen edge and CLOAKED timer), `BotSystem`
(`hiddenByCloak`, `cloakAimScale`). Tuning is the `ghost_module` entry in `src/shared/Weapons/Gadgets.luau`
(8 s after a 0.35 s ripple, 25 s cooldown from activation, 0.2 s fire grace).

Setup: Clients and Servers with 2 players, `/cwduo`, both FIND MATCH, `/cwbots off`, `/cwkit` on Player1
(Ghost Module in Gadget1), Player1 and Player2 on **opposite** teams. For the teammate rows put a third
client on Player1's team (or use `/cwteam` to swap Player2 over).

| # | Do | Expect |
|---|---|---|
| P5.1 | Player1 presses 4 then FIRE (or G). | Player1: a pale blue band sweeps up the screen, the arms and gun turn into a blue animated hologram (ForceField shimmer), cyan screen edge, `CLOAKED 8.0` counting down. Player2: a blue ripple climbs Player1's body, then the body is almost gone; the name tag hides. |
| P5.2 | Player2 looks at a still Player1 from 25+ studs, then walks up to 5 studs. | Far: practically invisible, only a faint flicker if you know where to look. Close: a faint shimmering outline (never solid, never fully gone). |
| P5.3 | Player1 sprints past Player2 at mid range. | The shimmer gets stronger while Player1 moves fast and fades when they stop. |
| P5.4 | Player1 walks near Player2. | Footsteps are clearly quieter for both players than uncloaked. |
| P5.5 | Teammate view. | Player1 is half see-through with a blue tint and outline, not invisible. |
| P5.6 | Let the timer run out. | A short blue glitch on the body (and glitch bars on Player1's screen), then Player1 is exactly as before: same colours, materials, skin textures, face, name tag. The worn module goes away shortly after. |
| P5.7 | `/cwrecharge`, cloak, fire one shot. | The shot goes out; about 0.2 s later the decloak glitch plays and Player1 is visible. |
| P5.8 | `/cwrecharge`, cloak, Player2 shoots Player1 once. | The cloak breaks at once (harder glitch). Healing (medkit) alone does not break it. |
| P5.9 | `/cwrecharge`, cloak, use the melee power (E), then repeat using the other gadget (Q). | Each ends the cloak at once. |
| P5.10 | Cloak, then `/cwkill` Player1 mid-cloak; also `/cwend` mid-cloak. | No glitch on the body; after respawn / reset nothing stays transparent, blue or quiet. |
| P5.11 | Solo with `/cwbots 4`: cloak about 30 studs in front of an enemy bot and stand still, then walk to 8 studs. | The bot does not turn and shoot at 30 studs. Within about 9 studs (15 when sprinting) it notices, but its shots spread much wider than normal. |
| P5.12 | Phone (667x375): cloak with the touch slot button. | Same visuals, no frame drops while cloaked near other players. |

Not covered by the cloak: the Core carrier highlight (carrying the Core shows you), and any ParticleEmitter
/ Light / Beam inside a player's own avatar accessories (CloakFx changes only parts, decals and footstep
sounds). Note them if they look wrong in play.
