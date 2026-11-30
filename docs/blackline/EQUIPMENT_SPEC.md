# BLACKLINE equipment flow: build guide and contract

This is the guide every builder (agents and the Blender sessions) follows for the equipment flow: the
four-slot quickbar, weapon switching, melee powers, the Armory, earnings, team selection and the HUD.
`docs/blackline/FLOW_SPEC.md` still describes the player flow around it. Where the two disagree, this
file wins. Names here are exact.

The owner's reference images are in `docs/blackline/reference/`. Look at them before building:

| File | Shows |
|---|---|
| `ui_gameplay_hud.png` | HUD placement in a match (the layout target) |
| `ui_button_icons.png` | Button looks: round action buttons, diamond power buttons and their four states, slot icons |
| `ui_hold_scoreboard.png` | Hold the podium button: live scoreboard pop-up; release: back to play |
| `ui_armory_weapon.png`, `ui_armory_gadgets.png`, `ui_armory_shop_cart.png` | Armory screens |
| `ui_match_earnings.png` | Results: match earnings breakdown |
| `ui_daily_supplies.png` | Seven-day daily supplies |
| `ui_leaderboards.png` | Weekly / all-time leaderboards |
| `ui_choose_team.png` | Team picker over the live map |
| `power_baton_kinetic_pulse.png`, `power_frost_axe_glacial_slam.png`, `power_shadow_tanto_dash.png`, `power_obsidian_magma_eruption.png` | The four melee powers: windup, impact, hit check, VFX kit |
| `credit_chip.png` | The CR currency chip |

Copy layouts and behaviour, not artwork. Keep BLACKLINE's visual system: graphite panels, warm-white text,
orange `#FF7A1A` for the primary action and the current selection, cyan for teammates.

## Ground rules

* Luau `--!strict`, two-phase `init()` / `start()`; `init()` never yields.
* The server owns every result. Validate every remote argument (type, finite, range, rate).
* Credits only. Never Robux, never developer products.
* Numbers live in data modules (`Config`, `Registry`, `Powers`, `Progression`), never inline.
* Phone first: everything fits a 667x375 landscape phone, touch targets at least 44 px.
* Several builders edit the tree at once. Edit only the files your task lists. In shared files
  (`Config.luau`, `Net.luau`) use small targeted edits that add your own block; never rewrite the file.
* Every sprite id is read from `Config.Controls.Images`. An empty id must fall back to plain shapes or text,
  so the game works before the sprites are uploaded.

## 1. One id per item

Each item has one stable id, used everywhere:

* `Registry` / `Gadgets` def id (gameplay configuration);
* `Progression.ShopCatalog[id]` (price, description, role);
* the saved loadout (`equipped.<slot>`) and the `Equipped_<slot>` player attributes;
* the mesh `ReplicatedStorage.BlacklineAssets.<Weapons|Melee|Gadgets>.<id>` and `RigData/<id>`;
* the inventory icon `Config.Controls.Images.ItemIcons[id]` (rendered from the same model).

Test loadout for this work: `sg12_breaker`, `p9_sidekick`, `shadow_tanto`, `ghost_module`.

Items and where they stand:

| Id | Slot | Model | Power |
|---|---|---|---|
| `ar47_vandal`, `r90_striker`, `sg12_breaker`, `dmr14_hunter` | Primary | in game | |
| `vx9_specter`, `sr7_longshot` | Primary | Guns session | |
| `titan12` | Secondary | in game | |
| `p9_sidekick`, `m45_enforcer` | Secondary | exported, import pending | |
| `shadow_tanto` | Melee | in game | `shadow_dash` |
| `phantom_karambit` | Melee | in game | |
| `raven_blade` | Melee | exported, import pending | |
| `frost_axe` | Melee | exported, import pending | `glacial_slam` |
| `tactical_baton` | Melee | exported, import pending | `kinetic_pulse` |
| `obsidian_blade` | Melee | Gear session | `magma_eruption` |
| `crimson_fang` | Melee | Gear session | `shadow_dash` |
| `recon_drone`, `breach_charge`, `decoy_projector`, `ghost_module` | Gadget | in game | |
| `smoke_grenade`, `flashbang` | Gadget | exported, gameplay later | |

A def whose mesh is not imported yet still works: `RigBuilder` builds its proxy rig.

## 2. The quickbar and switching

Four slots, keys 1–4, direct taps on touch:

| Slot | Key | Holds |
|---|---|---|
| 1 | `1` | Primary (`Equipped_Primary`) |
| 2 | `2` | Secondary (`Equipped_Secondary`) |
| 3 | `3` | Melee (`Equipped_Melee`) |
| 4 | `4` | Gadget (`Equipped_Gadget1`) |

`Equipped_Gadget2`, when set, shows as a smaller fifth chip and stays a quick-use item (key `Q`).

Rules:

* A tap or key **requests** an equip (`WeaponEquip(slot)`, slot now also `"Gadget"`). The server checks the item
  is in the player's current loadout, then answers with `WeaponState`. On accept, the quickbar, held model,
  ammo or cooldown readout and action buttons all change together.
* Equipping never fires or activates anything. A swap clears held fire and aim (`InputController.clear()` for
  fire/aim only; movement keeps going).
* Each weapon keeps its own magazine and reserve while it is put away. Each power and gadget keeps its own
  cooldown clock (server time), so a cooldown keeps running while another slot is out.
* Slot 4 **prepares** the gadget: the gadget model is in hand and FIRE uses it (the same server check as today's
  `GadgetUse`). After a use, the previous weapon comes back. `G` remains a quick-use for slot 4.
* Ammo reads `magazine / reserve` (for example `6 / 24`). Add `reserve` to weapon defs (default four magazines;
  `sg12_breaker` 6 / 24). The server owns the reserve; a reload moves rounds from reserve to magazine; a respawn
  refills both. Firing once from `6 / 24` reads `5 / 24`.
* Slot card: the item's icon and a short name. The active slot gets an orange border and a check mark.
* The first-person weapon sits low enough that the crosshair, the target and the objective marker stay visible.

Contract between the HUD and the combat core:

```lua
-- WeaponController (client)
WeaponController.quickbar(): { { slot: string, id: string?, name: string, ammo: number?, reserve: number?,
    active: boolean, cooldownLeft: number?, cooldownTotal: number? } }   -- four entries, in slot order
WeaponController.activeSlot(): string                                  -- "Primary" | "Secondary" | "Melee" | "Gadget"
-- InputController (client) signals
InputController.SlotRequested   -- ("Primary" | "Secondary" | "Melee" | "Gadget" | "Next" | "Previous" | "Last")
InputController.PowerRequested  -- ()   key E, pad DPadDown, the touch power button
```

## 3. Melee powers

Every melee keeps its normal close-range attack (FIRE) and gets a separate **Power** button. The power belongs
to whichever melee is in slot 3 and works while that melee is in hand.

Scale: `Config.Scale.StudsPerMeter = 3.57` (a Roblox stud is 0.28 m). Use it for both the hit check and the
effect, so the ring the player sees is the area that hits.

| Power id | Weapon | Windup | Shape | Damage | Cooldown | Extra |
|---|---|---|---|---|---|---|
| `kinetic_pulse` | `tactical_baton` | 0.35 s | circle, radius 5 m, at the floor impact point | 40 | 10 s | |
| `glacial_slam` | `frost_axe` | 0.7 s | circle, radius 5 m, at the floor impact point | 55 | 16 s | 20% slow for 1 s; players can still move |
| `shadow_dash` | `shadow_tanto`, `crimson_fang` | 0.2 s | dash up to 6 m forward, stopping at solid map cover | 45 to enemies along the path | 8 s | |
| `magma_eruption` | `obsidian_blade` | 0.4 s | line 6 m long, 2 m wide, three pulses (0–2 m, 2–4 m, 4–6 m), 0.15 s apart | 30 per pulse | 12 s | a target takes each pulse at most once |

Data lives in `src/shared/Weapons/Powers.luau`; a melee def names its power with `power = "<power id>"`.

Server rules (`MeleeAbilitySystem`):

* Request remote `MeleeAbility()`. Accept only when: the player is `InMatch`, alive, has that melee in hand, the
  power is off cooldown, and the rate limit allows it.
* The server confirms the **floor impact point**: a ray from in front of the player down to the map. No floor,
  no power (and no cooldown).
* The hit resolves once, at impact (after the windup). One hit per target. The expanding ring and particles are
  visual only.
* It hits exposed enemies (players and bots) and breakable props (`Environment.applyExplosion(centre, radius,
  damage, attacker)`).
* It never hits teammates, targets behind solid cover (line-of-sight ray from just above the impact point to the
  target), or players on another floor (more than 2.5 m above or below the impact point).
* Damage goes through the weapon damage path so kills, credits and stats work:
  `WeaponSystem.damage(attacker: Player, victim: Model, amount: number, sourceId: string): boolean`.
* Cooldown is published as player attributes `PowerReadyAt` (server time) and `PowerId`; the windup as
  `PowerWindupUntil`.
* Effects are broadcast to every client as `PowerFx(powerId, stage, userId, origin, direction, hitModels)` with
  stage `"windup"` or `"impact"`, so both players see the same impact.
* Slow: `StatusSystem.apply(character, "Slowed", seconds, factor)`; the walk speed code multiplies by
  `character:GetAttribute("SlowFactor")`. Statuses clear on death, respawn and session end.

Client (`MeleeAbilityController`):

```lua
MeleeAbilityController.state(): { id: string?, name: string?, stage: "none" | "ready" | "windup" | "active" | "cooldown",
    cooldownLeft: number, cooldownTotal: number, windupLeft: number }
```

* Windup: a thin warning ring on the floor at the gameplay radius and a charge glow on the weapon.
* Impact: the sound, a brighter ring that expands to exactly the gameplay radius, then the power's effect:
  * Glacial Slam: the ice crown rises in a short outward wave, floor cracks flash, a small burst of ice chips;
    hit enemies get a brief frost outline; everything fades. Tall shards stay close to the impact point.
  * Kinetic Pulse: a flash at the baton tip, sparks kicked outward, blue-white arcs running along the expanding
    amber ring. Arcs stay near the floor so the player can still see and aim.
  * Shadow Dash: violet ghost afterimages along the path, a trail strip, a slash ribbon at the end.
  * Magma Eruption: three rock clusters erupt along the line with floor cracks, embers and a warning ring each.
* Effect pieces come from `ReplicatedStorage.BlacklineAssets.VFX.<kit>.<piece>` when imported (pivot at the
  point where the effect begins); until then build them from parts. Every piece is non-colliding, non-query and
  cleaned up. The strongest flash is brief.

VFX kits (Blender, one collection per power, origin at the floor impact point, exported per piece):

| Kit | Pieces |
|---|---|
| `glacial_slam` | `Wedge_S` (0.5 m), `Wedge_M` (0.9 m), `Wedge_L` (1.3 m), `RingStrip`, `IceChip`, `CrackCard` (flat card, transparent crack texture) |
| `kinetic_pulse` | `RingStrip` (segmented), `LightningRibbon` (zigzag), `SparkCard`, `ContactDisk` |
| `shadow_dash` | `SlashRibbon`, `TrailStrip` |
| `magma_eruption` | `Rocks_S`, `Rocks_M`, `Rocks_L`, `CrackCard`, `Ring` |

## 4. HUD (target: `ui_gameplay_hud.png`)

* **Buttons are round** (see `ui_button_icons.png`): dark translucent discs with a white icon and a small label.
  FIRE is the large one with an orange ring. States: normal, pressed, active (orange), unavailable (dimmed).
* **Power button is a diamond** next to FIRE, shown only while a melee with a power is in hand. Colour by power:
  Pulse amber, Slam cyan, Dash violet, Erupt orange. States: READY, WINDUP (a ring fills), ACTIVE (glows),
  COOLDOWN (dim, seconds left).
* Bottom left: the joystick, with a small SPRINT button to its right. Pushing the stick straight ahead still
  starts a sprint by itself.
* Bottom centre: the health bar (`+ 100 / 100`) and under it the four-slot quickbar.
* Bottom right: FIRE; above it AIM, RELOAD, JUMP and CROUCH; the ammo panel (`6 / 24`) beside FIRE.
* Top centre: the score plate, blue left and red right.
* Top right, in the safe area: the wallet (`CR 2,850` with the credit chip), the cart (opens the Armory) and the
  podium.
* **Podium = hold to peek.** While the finger (or `Tab`) is down the live scoreboard shows: both teams, K / D /
  A / CAP per player, your row marked. Releasing hides it at once. It never navigates to another page and never
  blocks firing or moving.
* Leave the centre and upper right clear for camera swipes; stay out of the Roblox menu area.
* Crouch and sprint inputs do nothing outside a match. In a match a crouch lowers the character for everyone
  (see section 8).

## 5. Armory and shop (targets: the three `ui_armory_*.png`)

* Left: category tabs (Primary, Secondary, Melee, Gadgets, Cosmetics) and a compact list of small item cards.
* Centre: a large preview of **the real model**, built with `RigBuilder` in a ViewportFrame. Controls: Rotate
  (drag), Zoom, Reset. A `Model` / `Equipped` toggle switches between the item alone and the player's own avatar
  holding it.
* Right or bottom: name, slot and role, a one-line description, stat bars (damage, fire rate, accuracy,
  mobility), `PERMANENT UNLOCK / price`, and the primary button: ADD TO CART, or EQUIP, or EQUIPPED.
* Cart panel: items, total, balance after purchase, CONFIRM. Purchases are all-or-nothing and server-checked.
* Gadgets (and melee powers) show a short description of what the item is for and a small looping demo in the
  preview (the model acting it out, or three numbered steps when there is nothing to animate).
* Buying adds the item to the owned inventory. EQUIP assigns it to its compatible slot. The choice carries through
  voting, briefing and spawn. A purchase during live play becomes usable at the next permitted loadout change
  (the next spawn). Opening or closing the Armory clears held fire and restores the right controls.
* The loadout picker is compact: small cards, one row per slot, never taller than about 60% of the screen.

Prices (Credits), free items marked:

| Item | Price |
|---|---|
| `ar47_vandal`, `titan12`, `shadow_tanto`, `recon_drone`, `breach_charge` | free |
| `p9_sidekick` | 400 |
| `tactical_baton` | 450 |
| `phantom_karambit`, `raven_blade` | 500 |
| `r90_striker`, `vx9_specter` | 600 |
| `obsidian_blade`, `crimson_fang` | 650 |
| `m45_enforcer` | 700 |
| `frost_axe` | 900 |
| `sg12_breaker`, `dmr14_hunter`, `decoy_projector` | 1,200 |
| `sr7_longshot`, `ghost_module` | 1,500 |

## 6. Earnings, daily supplies, leaderboards

Match earnings (target `ui_match_earnings.png`), paid once per player per match:

| Line | Credits |
|---|---|
| Elimination | 20 each |
| Assist | 8 each |
| Capture | 30 each |
| Completion | 50 |
| Victory | 60 (draw 30) |

Kills also pay live with a `+20 CR` pop-up; the results screen lists every line and the total, and offers
VIEW ARMORY beside PLAY AGAIN and RETURN TO HQ. Starting wallet: 250 CR.

Daily supplies (target `ui_daily_supplies.png`): a seven-day streak, 50 / 75 / 100 / 125 / 150 / 200 CR, and on
day 7 the Signal Tag charm (cosmetic id `charm_signal_tag`) plus 250 CR. Missing a day restarts at day 1.

Leaderboards (target `ui_leaderboards.png`), opened from HQ: Weekly and All-time, by Wins, Eliminations and
Captures; the top 10 and your own rank. `LeaderboardService` uses OrderedDataStores and an in-memory fallback
in Studio.

## 7. Team selection (target `ui_choose_team.png`)

* After the map vote the winning arena goes live at once and the local camera moves to a spectator viewpoint
  over it (`ArenaSystem.spectatorCFrame(arena)`: an authored `SpectatorView` part in the arena if present, else
  computed from the bounding box). A light local blur covers the 3D scene; the UI stays sharp.
* "Choose a Team" is centred above two equal cards: **RED** on the left, **BLUE** on the right. Each shows the
  team name and its live count (`3 / 6`). The whole card is tappable. Builder Sans Bold, white lettering, clipped
  corners, a subtle shadow, each about 15% of the screen width in landscape. No backing panel, portraits or
  separate Join buttons.
* Internal team ids stay `Amber` and `Teal` (spawn pads match on their BrickColor). Display names and colours
  change: Amber shows as RED, Teal as BLUE. Capacity per team is `Config.Match.MaxPlayers / 2`.
* The client requests a team (`TeamPick("Red" | "Blue")`). The server checks capacity and keeps the size
  difference within one whenever it can. A full team shows FULL. When two players tap the last spot together,
  one is confirmed and the other's picker refreshes.
* On confirmation the cards fade, the blur clears, and the gameplay camera and controls return. The player
  spawns at their team's spawn when the match state allows. When the pre-match countdown ends, anyone who has
  not picked joins the smaller team.
* A player who joins while a match is running sees the live match behind the picker and deploys into it.
* The camera and blur are cleaned up if the round resets while the picker is open.
* The loadout check from the briefing stays available as a slim strip under the cards (equipped primary and
  gadget, EDIT LOADOUT, the countdown).

## 8. Fixes that ship with this work

* **Recoil climbs too far during sustained fire.** The camera kick is re-applied every frame, and the default
  camera keeps each frame's rotation, so the view keeps rising. Apply only the change in kick each frame (add on
  a shot, subtract as it recovers), so the view returns to where it started.
* **Crouch.** In HQ the crouch lowered only the camera. Crouch and sprint are match-only. In a match the crouch
  is real for everyone: the server sets the character attribute `Crouching`, and every client lowers that
  character's pose (hip height / waist bend), not just the local camera.
* **Recon drone.** Re-verify launch, flight, exit and battery after the gadget-slot change.
* **HQ lighting and screen sizes.** The HQ is brighter (local lights only); the vote and results panels fill
  most of the screen on desktop and about 92% of a phone.

## 9. Proof

Two-client Studio test on the current map, then the same on a narrow landscape phone layout:

1. SG-12 at `6 / 24`: fire once, switch to the P-9, switch back. The SG-12 reads `5 / 24`. The second player saw
   both swaps.
2. Draw the Tanto, slash once, use Dash, switch away and back. The cooldown kept running.
3. Glacial Slam and Kinetic Pulse: targets just inside, exactly on, and just outside the radius, and one behind
   a wall. Both clients see the same impact.
4. Team picker: counts update live; two simultaneous picks cannot overfill a team; joining a running match shows
   it behind the picker.

Screenshots: shotgun selected, pistol selected, knife with Dash ready (same camera for those three), knife with
Dash cooling down, gadget prepared; windup, peak and recovery for both ground-slam powers; one first-person shot
per power; the team picker on a phone and the view right after spawning.
