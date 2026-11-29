# BLACKLINE player flow: build contract

This file is the contract between the modules that make up the player flow:

OPENING → HQ → (FIND MATCH) QUEUE → MAP VOTE → BRIEFING + LOADOUT → LIVE MATCH → RESULTS → PLAY AGAIN or RETURN TO HQ.

Every builder reads it before writing code. Names here are exact. Anything not listed is your module's
private business. The owner's reference images are in `docs/blackline/reference/` (HUD and controls, shop,
command workstation, decoy projector, ghost module, phone feedback).

## Ground rules

* Luau `--!strict`, two-phase `init()` / `start()` modules. `init()` never yields.
* The server owns every result: queue membership, sessions, votes, loadouts, stats, rewards, currency and
  purchases. Validate every remote argument (type, finite, range, rate).
* All tuning numbers go in `src/shared/Config.luau` (see "Config" below) or a shared data module.
* Never spend Robux, sell anything for Robux, or create developer products. The shop uses **Credits** only.
* Only offer maps the server can load (`ArenaSystem.list()`).
* UI: graphite panels, warm-white text (`#F2EEE6`), orange `#FF7A1A` only for the primary action or the current
  selection, cyan `#3FD0E0` for teammate markers. Use `src/client/UI/Kit.luau` for every new screen. Keep text and
  states editable: build Instances with clear names, no baked-in text images.
* Mobile first. Every screen must fit a 667x375 landscape phone (touch targets at least 44 px) and scale up on
  larger screens.

## Session model (one session per server)

There is one HQ and at most one running session per server. Players outside the session stay in HQ.

Each player's `FlowState` attribute holds one of these values (server-set; clients read it):

| FlowState | Meaning |
|---|---|
| `Opening` | Just joined. The client shows the opening screen. The server moves the player to `HQ` on `FlowEnterHQ`. |
| `HQ` | In the lobby, walking around HQ. No weapons, no combat HUD. |
| `Queued` | Pressed FIND MATCH. The `QueuedAt` attribute holds the server time. |
| `Voting` | In a session, map vote open. |
| `Briefing` | In a session; the winner is revealed; loadout check. |
| `InMatch` | Deployed on the arena with a team. |
| `Results` | Session finished; the results screen is showing. |

Session state lives as attributes on `ReplicatedStorage.CrosswireState` (use `State.set` / `State.get`):

| Attribute | Type | Meaning |
|---|---|---|
| `SessionPhase` | string | `Idle`, `Voting`, `Briefing`, `Match` or `Results` |
| `SessionId` | number | Increments per session (used for reward idempotency) |
| `SessionArena` | string | Chosen arena id (after the vote) |
| `SessionEndsAt` | number | Server time the current session phase ends (vote, briefing, results countdowns) |
| `QueueCount` | number | Players currently `Queued` |
| `QueueNeeded` | number | Players needed to start (`Config.Match.MinPlayers`) |
| Vote attributes | | Published by `VoteSystem`. Keep its existing names; document them at the top of VoteSystem.luau |

The flow:

1. A player joins with `FlowState = Opening`. The client shows OPENING. Pressing ENTER HQ fires `FlowEnterHQ`. The
   server spawns the character at an HQ spawn and sets `HQ`.
2. FIND MATCH fires `QueueJoin` and the player becomes `Queued`; CANCEL fires `QueueLeave` and they return to `HQ`.
   The equipped loadout is untouched either way.
3. When `QueueCount >= QueueNeeded` and no session is running, `SessionSystem` starts one with the queued players.
   Up to `Config.Match.MaxPlayers` (8) take part. Bots fill the teams to 4v4 as today.
4. Voting runs `VoteSystem.run(Config.Vote.Seconds)` over `Config.Vote.Pool` (Blacksite, District09, Frostline),
   filtered to the arenas that exist. If only one is eligible, skip the vote and go straight to briefing.
5. Briefing lasts `Config.Flow.BriefingSeconds`. READY fires `BriefingReady` (cosmetic only, shown to others).
   EDIT LOADOUT opens the loadout screen, which returns to the briefing. When the timer ends (even if the editor is
   still open), everyone deploys with their last valid saved loadout.
6. The match runs `MatchSystem.runSession(arenaId, players)` (see below). Only session players and bots are on teams.
7. Results: `StatsSystem` freezes the match stats. `RewardSystem.award(sessionId)` grants XP and Credits **once per
   player per session**, recorded in the profile. `ResultsEndsAt = now + Config.Flow.ResultsSeconds`.
   PLAY AGAIN fires `QueueJoin`; RETURN TO HQ fires `FlowReturnHQ`. When the results time runs out, anyone left
   returns to HQ.
8. A player who leaves mid-session is removed from the vote, teams and rewards; the session continues if anyone is
   left, otherwise it ends and returns to `Idle`.

## Remotes (all declared in `src/shared/Net.luau` by main; just use them)

Client → server, reliable:

* `FlowEnterHQ()`
* `FlowReturnHQ()`
* `QueueJoin()`
* `QueueLeave()`
* `BriefingReady()`
* `VoteCast(arenaId)`
* `LoadoutSelect(slot, id)`: slot is `Primary`, `Secondary`, `Melee`, `Gadget1` or `Gadget2`
* `ShopBuy(itemIds: {string})`: a cart; all or nothing
* `ShopEquip(itemId)`
* `DailyClaim()`
* `SettingsSave(settings: {[string]: number | boolean})`

Server → client, reliable:

* `FlowNotice(kind: string, text: string)`: errors and toasts
* `Results(payload)`: sent when results open, and again if the client asks
* `ResultsRequest()`: client → server, asks for a resend after a reconnect or a screen reopen

## Player data (`DataService`, server)

There is one profile per player in DataStore `BlacklineProfile_v1`, key `u_<userId>`:

```lua
{
  version = 1,
  xp = 0, level = 1, credits = 250,
  owned = { [itemId] = true },
  equipped = {
    Primary = "ar47_vandal", Secondary = "titan12", Melee = "shadow_tanto",
    Gadget1 = "recon_drone", Gadget2 = "breach_charge",
    tracer = "tracer_default",
  },
  settings = { touchSensitivity = 1, adsSensitivity = 1, fov = 72, masterVolume = 1, autoSprint = true, leftFire = false },
  dailyClaimedAt = 0,
  rewarded = { [sessionKey] = true }, -- keep the last 50
  stats = { kills = 0, deaths = 0, captures = 0, matches = 0, wins = 0 },
}
```

* API:
  * `DataService.get(player)` returns the profile table (read-only for callers).
  * `DataService.update(player, fn)` mutates the profile and saves it debounced.
  * `DataService.ready(player)` yields until the profile has loaded.
  * Signal `DataService.Changed(player)`.
* Use pcall and retries. Never overwrite the stored profile with defaults after a failed load: keep the session
  in memory, flag the profile `Volatile`, and never save it.
* If DataStores are unavailable (Studio without API access), run in memory and warn once.
* Mirror the profile to the client as player attributes: `Credits`, `XP`, `Level`, `Equipped_<slot>`, `Tracer`,
  `Owned` (a comma list), `DailyReadyAt`, and `Setting_<name>`.

## Stats, scoreboard and rewards

* `StatsSystem` tracks every match participant, players and bots, as attributes on the Player (or on the bot model):
  * `M_Kills`, `M_Deaths`, `M_Assists`;
  * `M_Captures` (Core deposits; "flag" in the owner's words);
  * `M_ObjectiveSeconds` (seconds carrying the Core, or holding the relay on a relay map);
  * `M_Damage`.
  Reset them at session start.
* Kills and assists come from `WeaponSystem.Eliminated` (killer, victim) plus damage records. Captures come from
  `CoreSystem.Scored`.
* `RewardSystem.award(sessionKey)`:
  * XP = 100 for completing the match + 50 per kill + 150 per capture + 2 per objective second + 200 for a win;
  * Credits = XP // 10.
  Both formulas live in `src/shared/Progression.luau`. Award once per player per session key; the profile's
  `rewarded` set is the guard.
* Results payload:
  `{ sessionKey, arena, mode, outcome = "Victory" | "Defeat" | "Draw", score = {Teal=, Amber=}, team, players = { {name, team, kills, deaths, captures, objectiveSeconds, isBot} }, you = {kills, deaths, captures, objectiveSeconds, xp, credits, levelBefore, levelAfter} }`

## Match integration (`MatchSystem`)

* Remove the automatic forever-loop. Add `MatchSystem.runSession(arenaId: string, players: {Player}): string`. It
  yields through PreMatch, Active and SuddenDeath, then returns the winner (`Teal`, `Amber` or `Draw`).
* Keep the existing phases, scores and announcements. Keep the dev hooks working: `/cwend` and `/cwsolo` still run.
* `TeamSystem`:
  * session players get teams and arena spawns;
  * players in `Opening`, `HQ`, `Queued` or `Results` have no team, spawn at HQ, carry no weapons and take no
    damage;
  * respawning during a match keeps working as today.
* `WeaponSystem`: unarmed outside `InMatch`. Its loadout comes from `DataService` (`equipped`), set by
  `LoadoutSystem`.

## HQ (`src/server/Map/HQBuilder.luau`)

* `Workspace.BlacklineHQ` is a Studio-parts room far from the arenas (centre at about (0, 600, 0)). The server
  builds it when it is missing.
* Contents:
  * spawn pads (`HQSpawn` parts);
  * an `OpeningCamera` part, whose CFrame is the establishing shot;
  * the command table (see below);
  * a landmark wall with the BLACKLINE wordmark;
  * warm industrial lighting.
* **Command table**:
  * Use `ReplicatedStorage.BlacklineAssets.HQ.command_table` when it has been imported. Otherwise build it from
    parts: a desk, a centre display and two angled tablets.
  * Each screen part has a SurfaceGui:
    * `Screen_Center`: a live readout of `SessionPhase`, vote leader and counts, the countdown, and the winner;
    * `Screen_Deploy`: the title DEPLOY, an icon and a short status (`QueueCount`/`QueueNeeded`, "SEARCHING…" or
      "MATCH IN PROGRESS");
    * `Screen_Loadout`: the title LOADOUT, an icon and the equipped primary.
  * Keep them readable at walking distance: big title, one icon, one status line.
  * One ProximityPrompt per tablet: ActionText "Deploy" / "Loadout", ObjectText "Command Table", MaxActivationDistance
    7, RequiresLineOfSight false. KeyboardKeyCode E and GamepadKeyCode ButtonX are the Roblox defaults, and touch
    taps the prompt.
  * Use a facing check so only the tablet you face shows its prompt: put the two prompts on attachments 6+ studs
    apart, or set `Enabled` per player from the client (prompts are client-visible, so the client may hide the one
    it is not facing).
* Triggering a prompt opens the client menu: Deploy opens the HQ matchmaking panel (the same FIND MATCH queue),
  Loadout opens the loadout screen. Prompt `Triggered` fires on the server; the server relays `FlowNotice("OpenMenu",
  "Deploy" | "Loadout")` to that player.

## Client screens (`src/client/Screens/`, routed by `FlowController`)

* `FlowController` decides what shows from the player's `FlowState` and `SessionPhase`, and owns the camera mode.
  It calls `CameraController.setMode("Opening" | "HQ" | "Match" | "Drone")`:
  * Opening: Scriptable at `OpeningCamera`;
  * HQ: the default third-person camera, mouse free;
  * Match: locked first person, as today.
* The combat UI (`ControlsController`, crosshair, combat HUD) shows only `InMatch`. HQ shows the HQ screen and the
  player walks with the normal Roblox controls.
* On any state change, `InputController.clear()` runs and held inputs are dropped.
* The six screens, each a module returning `{ show(), hide(), isOpen() }` built with Kit:
  1. **Opening** (`OpeningScreen`): the BLACKLINE wordmark, a loading status line until the profile and HQ are
     ready, then ENTER HQ (primary) and Settings.
  2. **HQ** (`HQScreen`):
     * FIND MATCH (primary) and the selected mode label;
     * LOADOUT, OPERATORS and SETTINGS buttons;
     * SHOP and DAILY SUPPLIES as side buttons;
     * Credits and Level in the top bar.
     Queued replaces FIND MATCH with SEARCHING mm:ss and CANCEL, plus "x/y players".
  3. **Vote** (`VoteScreen`):
     * large cards (thumbnail ImageLabel from `Config.Maps[id].Thumbnail`, name, short description, live vote
       count);
     * the mode, a countdown and the number who have voted;
     * the local choice gets an orange outline and a "YOUR VOTE" check.
  4. **Briefing** (`BriefingScreen`):
     * the winning map's landmark image (the same thumbnail), the mode and a one-line objective;
     * the equipped primary and gadget (icon + name);
     * READY (primary), EDIT LOADOUT, and the countdown always visible.
  5. **Live match**: the existing HUD plus the existing ControlsController. The gadget button shows the equipped
     gadget's real icon and cooldown.
  6. **Results** (`ResultsScreen`):
     * the outcome, map, final score and a player table;
     * your objective contribution (captures and objective time), XP and Credits earned, and a level bar;
     * PLAY AGAIN (primary) and RETURN TO HQ.
     Reopening it shows the same numbers and never awards twice.
  Also: `LoadoutScreen` (reuse/extend `LoadoutController`, now with two gadget slots), `ShopScreen` (grid + item
  details + cart side panel + purchase confirmation/success, Credits only), `OperatorsScreen` (the player's own R15
  avatar in a ViewportFrame, rotate by drag, "more operators coming"), `SettingsScreen` (sliders and toggles saved
  with `SettingsSave`), and `Scoreboard` (Tab / a touch button during a match: kills, deaths, captures, objective
  time per team, your row highlighted).

## Config additions (main adds these)

```lua
Config.Flow = { BriefingSeconds = 15, ResultsSeconds = 25, OpeningMinSeconds = 1.5 }
Config.Vote.Pool = { "Blacksite", "District09", "Frostline" }
Config.Maps = { [arenaId] = { Description = "...", Objective = "...", Thumbnail = "rbxassetid://..." } }
Config.Shop = { DailyCredits = 150, DailyCooldownHours = 20 }
```

## Shop catalog (`src/shared/Progression.luau`, `ShopCatalog`)

All items cost Credits, never Robux:

* Tracer colours: `tracer_default` (free, owned), `tracer_cyan` 300, `tracer_crimson` 300, `tracer_violet` 450,
  `tracer_gold` 900. Applied by EffectsController to your own shots.
* Gadgets: `decoy_projector` 1200, `ghost_module` 1500. Once owned they can go in `Gadget1` or `Gadget2`.
* Weapon unlocks are free: all built weapons are available from the start (owner's request).
