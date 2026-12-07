# TIDELIFT — game file

Active game. Current milestone: **3 — Make it come back.** Brief: `docs/ideas/tidelift/brief.md` and
`docs/ideas/tidelift/project-notes.md` (scope, tuning, crane rules). Studio-wide rules in `/CLAUDE.md`.

Owner decision: "Owner asked to build M2 and M3 before the full M1 playtest (2026-12-07). M1 solo Studio pass done (docs/playtest.md); two-client and device rows still pending."

| Decision | Value |
|---|---|
| Pipeline | **Rojo v7** (`default.project.json`). Code and map live in Git. |
| Map source of truth | `src/shared/MapSpec.luau` (data) + `src/server/MapBuilder.luau` (builder). Never hand-edit the generated `Workspace.TideliftRuntime` folder in Studio. |
| Tuning | `src/shared/GameConfig.luau` only |
| Palette | `src/shared/Theme.luau` (crane yellow = interactable, blue = high path / UI accent, red = danger) |
| Players | 1–4, one server per crew |
| Saves (M3) | DataStore `TideliftPlayerData_v1` (Studio: `TideliftPlayerData_Studio_v1`), one key per player, schema v1, `UpdateAsync` only (`GameConfig.Save`) |
| Not in M3 | Any Robux purchase, `MarketplaceService`, a `ProductCatalog` module, shop UI or kiosk, helper tools, bolt packs, invite rewards, matchmaking or reserved servers |
| Shop (later) | Draft design and ProductCatalog table in `docs/shop.md`; nothing paid before the phase gates |

## Milestone 1 scope (built; solo Studio pass in `docs/playtest.md`)

Safe dock, training platform + ramp, crane gantry and console, high catwalk to the ferry, ferry
landing pad, one rescue pod. Start/reset, solo assist (auto target + one-button hook/drop),
partner ping, server-validated crane commands, one-time delivery, small HUD, debrief with Run
Again. 360 s server deadline. One delivery completes the run.

## Milestone 2 scope

Full map (warehouse shortcut with a sliding gate, outer pier with an escape ramp, low causeway,
high loop), three tide stages, two authored layouts with three pods per run, three ferry pads, a
ferry lever to finish after two deliveries, and the HUD and debrief for all of it. Every handoff,
disconnect, late join, fall and timeout must resolve. Contracts: "Milestone 2 contracts" below.

## Milestone 3 scope ("Make it come back")

Bolts paid at run end and kept on failed runs, saved progress (DataStore with a session lock,
retries, autosave and `BindToClose`), three free crane paints unlocked by lifetime bolts and worn
from a Locker panel (the crew sees the operator's paint), a deliberate **Invite friends** button, a
one-time onboarding funnel, and polish: delivery burst, water splash, crane hum, latch clunk,
debrief count-up. Contracts: "Milestone 3 contracts" below. Nothing is bought in M3.

## Rojo mapping

| Folder | Becomes |
|---|---|
| `src/shared` | `ReplicatedStorage.TideliftShared` (ModuleScripts) |
| `src/server` | `ServerScriptService.TideliftServer` (`Bootstrap.server.luau` is the only Script) |
| `src/client` | `StarterPlayer.StarterPlayerScripts.TideliftClient` (`Bootstrap.client.luau` is the only LocalScript) |

## Invariants (every module must hold these)

1. The server owns phase, round ID, layout, deadline, operator, crane plan, pod state, tide stage,
   gate state, pings and credits. Clients send intent only (see `Net.luau`) and render the `Snapshot`.
2. Every delayed callback (`task.delay`, plan steps, timeouts, tide stages, gate motions) captures
   `roundId` (and `planId` for crane steps, a per-gate `motionId` for gates) and does nothing if any
   of them changed.
3. Pod lifecycle `Ground → Hooked → Delivered`, per pod. Each transition is checked and applied in
   one synchronous block (no yield between check and write). Delivery counts once per pod per
   round. At most one pod is `Hooked` at any time. A drop pad holds at most one pod.
4. One operator at a time. Two players racing for the console: the first `Triggered` handled wins.
5. Release the console on: Exit, death, character removal, leaving range (10 studs), leaving the
   game, round end. Release **during a motion** cancels it: an undelivered hooked pod returns to
   **its own** pickup socket (`pickupTargetId`, never another socket) and the hook recovers upward.
   Release **while idle** keeps a hooked pod on the hook so a teammate can take over (role
   handoff). **Round end** (lever, timeout, everyone left) always returns an undelivered hooked pod
   to its own pickup socket. A pod returned to a socket the tide has covered is flooded.
6. Reset crane (prompt) only works with no operator: cancels, returns a hooked pod, hook to home.
   The prompt is shown only during a run while a reset would change something, and it uses its own key (R / Y)
   so it never hides the console prompt next to it.
7. Replay gives fresh pods on the next layout, clock, operator, tide, gates and cleared pings.
8. All runtime geometry lives under `Workspace.TideliftRuntime`; rebuilding replaces only that.
9. Every connection made for a round or a player is disconnected when it ends.
10. The water level is a pure function of `Snapshot.tide` and server time (formula in
    `RoundTypes.TideSnapshot`). The server's safety check and every client's water use the same
    formula. The server never moves the `Water` part.
11. `flooded` only goes from false to true within a run. A flooded pod cannot be hooked. A pod that
    is already `Hooked` or `Delivered` never floods.
12. A gate's collider changes `CanCollide` only on reaching `Closed` (on) or `Open` (off). A gate
    may start and finish closing only while its clearance box is empty of characters.
13. Two delivered pods win. The run ends as `Rescued` on the ferry lever, on the third delivery, or
    at the deadline with two or more delivered; otherwise `OutOfTime` at the deadline, or
    `Cancelled` when every participant has left with fewer than two delivered.
14. Each layout keeps at least two pods recoverable at every tide stage (checked numerically by the
    geometry script described under "Map and layouts").
15. Bolts, paints, saves, invites and analytics hold "Milestone 3 contracts → Invariants for rewards
    and saves". The server alone grants bolts and writes saves; no purchase code exists.

## Module contracts (Milestone 1 baseline)

These are the Milestone 1 APIs. "Milestone 2 contracts" below replaces them wherever the two differ;
anything not mentioned there stays exactly as written here.

Shared (written first; everything else builds on these):

| Module | Provides |
|---|---|
| `GameConfig` | Tuning constants |
| `Theme` | Colours (`Theme[ColorKey]`), fonts, UI constants |
| `MapSpec` | Map data + types (`SlabSpec`, `RampSpec`, `RailSpec`, `DiscSpec`, `BlockSpec`, `SignSpec`, `PromptSpec`, `TargetSpec`, `GaugeSpec`) |
| `RoundTypes` | `Phase`, `PodState`, `Segment`, `CraneSnapshot`, `PodSnapshot`, `PingSnapshot`, `Debrief`, `Snapshot`, `CueName` |
| `Net` | `Net.createServer(): Remotes`, `Net.waitClient(): Remotes`; remote names |
| `Signal` | `Signal.new()` with `:Connect(fn)`, `:Fire(...)`, `:DisconnectAll()` |
| `CraneMath` | `buildHookPlan(start, socket, now) -> (plan, latchIndex)`, `buildDropPlan(start, socket, now) -> (plan, releaseIndex)`, `buildRecoverPlan(current, now)`, `poseAt(plan, rest, t) -> (Vector3, carrying)`, `planEnd`, `segmentEnd`, `latchPoint`, `inFootprint` |
| `RigPose` | `compute(hookPoint) -> {bridge, trolley, hook, cable, cableLength}`, `carriedPodPivot(hookPoint)`, `restingPodPivot(socket)` |

Server (`src/server`):

```lua
-- MapBuilder.luau
export type CraneRigParts = { root: Model, bridge: BasePart, trolley: BasePart, cable: BasePart, hook: BasePart }
export type MapHandles = {
	root: Folder,                                -- Workspace.TideliftRuntime
	spawn: SpawnLocation,
	prompts: { [string]: ProximityPrompt },      -- keyed by PromptSpec.id
	promptAnchors: { [string]: BasePart },       -- keyed by PromptSpec.id
	targets: { [string]: MapSpec.TargetSpec },   -- keyed by TargetSpec.id
	pod: Model,                                  -- "Pod1", PrimaryPart "Base", WorldPivot = bottom centre
	craneRig: CraneRigParts,
}
MapBuilder.build(): MapHandles                   -- destroys old runtime folder, builds all, returns handles
MapBuilder.placeRig(rig: CraneRigParts, hookPoint: Vector3)  -- snaps rig parts via RigPose

-- Broadcaster.luau
Broadcaster.new(remotes): Broadcaster
broadcaster:setBuilder(fn: () -> RoundTypes.Snapshot)
broadcaster:markDirty()          -- coalesced: at most one FireAllClients per resumption cycle (task.defer)
broadcaster:sendTo(player)       -- immediate snapshot to one player
broadcaster:cue(name, payload?)  -- Cue to all
broadcaster:cueTo(player, name, payload?)

-- RoundService.luau  (created first; others get its RoundAccess)
export type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, text: string) -> (),  -- record a contribution for the debrief (deduped)
}
RoundService.new(deps: { remotes, broadcaster, map }): RoundService
round:getAccess(): RoundAccess
round:attach(services: { crane: CraneService, pods: PodService, pings: PingService })
  -- subscribes pods.Delivered (finish run) and crane.Hooked / crane.Landed (credits: operator + players
  -- who pinged that target this run); wires StartRound / RunAgain / RequestSnapshot remotes and the StartBoard prompt
round:buildSnapshot(): RoundTypes.Snapshot       -- used as the broadcaster builder

-- PodService.luau
export type PodRecord = { id: string, state: RoundTypes.PodState, targetId: string, pickupTargetId: string, model: Model }
PodService.new(deps: { map, broadcaster }): PodService
pods:reset(roundId: number)                        -- every pod Ground on its start socket; remembers roundId
pods:getPodAt(targetId: string): PodRecord?        -- the Ground pod resting on that pickup target
pods:getHookedPod(): PodRecord?
pods:tryHook(podId: string, roundId: number): boolean          -- Ground -> Hooked, atomic; false if roundId is stale
pods:tryDeliver(podId: string, dropTargetId: string, roundId: number, byUserId: number): boolean -- Hooked -> Delivered once
pods:returnToSocket(podId: string)                -- Hooked -> Ground at pickupTargetId socket
pods:setCarriedPose(podId: string, hookPoint: Vector3)         -- server model follows hook at boundaries
pods.Delivered: Signal<(string, string, number)>  -- (podId, dropTargetId, byUserId)
pods:deliveredCount(): number ; pods:total(): number
pods:getSnapshot(): { RoundTypes.PodSnapshot }

-- CraneService.luau
CraneService.new(deps: { map, remotes, broadcaster, pods, round: RoundAccess }): CraneService
  -- wires Console + ResetCrane prompts, ReleaseConsole + PrimaryAction remotes, PlayerRemoving, operator range loop
crane:reset()                       -- cancel, clear operator, unloaded, hook at MapSpec.CraneRig.hookHome
crane:release(reason: string)       -- release operator (cancels if busy, per invariant 5)
crane:getSnapshot(): RoundTypes.CraneSnapshot
crane:getOperator(): Player?
crane.Hooked: Signal<(Player?, string)>   -- (operator, pickupTargetId) after the latch commits
crane.Landed: Signal<(Player?, string)>   -- (operator, dropTargetId) after the delivery commits

-- PingService.luau
PingService.new(deps: { map, broadcaster, round: RoundAccess }): PingService  -- wires Ping* prompts
pings:reset()
pings:getSnapshot(): { RoundTypes.PingSnapshot }
pings:activeOn(targetId: string): { Player }   -- unexpired pings on that target
pings:calledOn(targetId: string): { Player }   -- anyone who pinged that target this run (credits)

-- SafetyService.luau
SafetyService.new(deps: { map }): SafetyService   -- fall-into-water reset after FallResetSeconds

-- Bootstrap.server.luau: remotes = Net.createServer(); map = MapBuilder.build(); broadcaster;
--   round = RoundService.new(...); pods; crane; pings; safety; round:attach{...};
--   broadcaster:setBuilder(function() return round:buildSnapshot() end); broadcaster:markDirty()
```

Client (`src/client`):

```lua
-- ClientState.luau
ClientState.new(remotes): ClientState
state.snapshot: RoundTypes.Snapshot?
state.Changed: Signal<(RoundTypes.Snapshot)>
state.Cue: Signal<(RoundTypes.CueName, { [string]: any }?)>
state:isOperator(): boolean ; state:isParticipant(): boolean
state:timeLeft(): number?           -- seconds until deadline (Running only)
state:request(name: string, ...)    -- FireServer with a small client-side cooldown

-- InputController.luau  (the one action handler)
InputController.new(state): InputController
input:perform(action: "Start" | "RunAgain" | "CycleNext" | "CyclePrev" | "Primary" | "Exit")
input:getSelectedTarget(): string?  -- from snapshot.crane.validTargets
input.SelectionChanged: Signal<(string?)>
  -- binds Q/E/F/Backspace and L1/R1/X/B via ContextActionService only while operating

-- HUD.luau
HUD.new(state, input): HUD          -- one ScreenGui: objective, timer, crane buttons, spectator note, debrief

-- CraneView.luau
CraneView.new(state, input): CraneView  -- hides the server rig and server pod all the time and draws
                                        -- local copies every frame from the plan (one rendering path),
                                        -- target preview, pings, cues

-- Bootstrap.client.luau: remotes = Net.waitClient(); state; input; HUD; CraneView; request snapshot
```

## Milestone 2 contracts

Written 2026-12-07 so a server agent and a client agent can build in parallel without talking.
The shared modules are already written: `MapSpec`, `GameConfig`, `RoundTypes`, `Theme`
(`WarehouseWall`). `Net`, `Signal`, `CraneMath` and `RigPose` do not change: the extended gantry is
data (`GameConfig.CraneFootprint`, `MapSpec.CraneFrame`, `MapSpec.CraneRig`), and the gate and
lever are server-side ProximityPrompts, so there is no new remote. Until both agents finish, the
server and client code will not match these types.

| Agent | Owns (may edit) | Must not edit |
|---|---|---|
| Server | `src/server/*` (new: `TideService.luau`, `GateService.luau`) | `src/shared/*`, `src/client/*` |
| Client | `src/client/*` (new: `WorldView.luau`) | `src/shared/*`, `src/server/*` |

If either agent needs a shared change, it stops and writes the request in its report instead.

### Map and layouts

All geometry is in `MapSpec`; the numbers below are a summary. Floors are top-surface Y.

| Zone | Floor | Footprint (X, Z) | Connects to | Floods at stage |
|---|---|---|---|---|
| Safe dock | 12 | -32..32, -16..16 | dock ramp, catwalk, west loop ramp | never |
| Ferry | 12 | 44..84, -14..14 | catwalk (widened to 12), east loop ramp | never |
| High loop, west arm | 14 | -52..-40, 0..53 | dock (ramp), warehouse loft | never |
| High loop, east arm + pier head | 14 | 72..84, 22..69 and 46..72, 57..69 | ferry (ramp), pier escape ramp | never |
| Warehouse loft | 14 | -64..-31.5, 54.5..66.5 | west arm, loft ramp down to the warehouse floor | never |
| Warehouse floor | 8 | -84.5..-31.5, 54.5..97.5 | loft ramp, gate | 3 |
| Gate apron | 8 | -30..-8, 73..85 | gate (west), shortcut ramp to training (south) | 3 |
| Training platform | 6 | -20..20, 33..63 | dock ramp, shortcut ramp, causeway ramp | 2 |
| Causeway | 4 | 28..46, 51..81 | training (ramp), pier deck | 1 |
| Pier deck | 4 | 46..74, 69..123 | causeway, escape ramp up to the pier head | 1 |
| Sunken bay (off route) | 2.5 | -50..-38, 85.5..97.5 | step out to the warehouse floor | 1 |

- The high loop is a U through the dock: west arm to the warehouse loft, catwalk + ferry + east arm
  to the pier head. It is 12 wide, at Y 12–14, and reaches every pickup area with the gate shut at
  every stage.
- Warehouse shortcut: training → shortcut ramp → apron → gate → warehouse floor. Training to the
  warehouse floor takes about 5.5 s with the gate open, against 10.9 s round the high loop.
- Outer pier: the low causeway reaches it from training (about 4.9 s). When stage 1 floods the deck,
  the escape ramp (12 wide, 21.8 degrees, blue rails) leads up to the pier head in about 2.8 s.
- The crane frame now stands at X -80 / 82 and Z -20 / 120. Footprint X -74..72, Z -14..114.
  Bridge span Z -20..120 (length 142). Rails 165 long. Everything except the frame tops out at Y 20
  or lower, so the carried pod (bottom Y 21) clears it by at least 1 stud.

| Target | Kind | Socket | Latch Y | Flooded from stage |
|---|---|---|---|---|
| `TrainingPad` | Pickup | (0, 6, 48) | 10 | never |
| `WarehouseFloor` | Pickup | (-72, 8, 76) | 12 | never |
| `WarehouseBay` | Pickup | (-44, 2.5, 91.5) | 6.5 | 2 |
| `PierHead` | Pickup | (52, 14, 63) | 18 | never |
| `PierEnd` | Pickup | (60, 4, 112) | 8 | 3 |
| `FerryPad` | Drop | (64, 12, 0) | | |
| `FerryPadLeft` | Drop | (64, 12, 9) | | |
| `FerryPadRight` | Drop | (64, 12, -9) | | |

| Layout | Label | Pod1 | Pod2 | Pod3 (the at-risk pod) | Recoverable at stages 0 / 1 / 2 / 3 |
|---|---|---|---|---|---|
| A | Pier run | TrainingPad | WarehouseFloor | PierEnd (floods at stage 3) | 3 / 3 / 3 / 2 |
| B | Warehouse run | TrainingPad | PierHead | WarehouseBay (floods at stage 2) | 3 / 3 / 2 / 2 |

- RoundService alternates layouts by run number on this server: run 1 A, run 2 B, run 3 A, and
  so on (`layout = MapSpec.Layouts[((runNumber - 1) % #MapSpec.Layouts) + 1]`). During Dock the
  pods already sit on the next run's sockets, and `Snapshot.layoutId` names that layout.
- Geometry check: `m2geom.py` in the session scratchpad (not in the repo). It loads MapSpec and
  GameConfig and checks ramps, connections, escapes, floods, recoverable pods, the footprint, clearance and the gate.
  It reported 185 pass and 0 fail on 2026-12-07. If the owner wants it kept, propose
  `games/tidelift/tools/` plus a CI step first.

### Tide

| Stage | Starts at | Warning at | Water Y | `floods` text | Floors that go under | Pods flooded |
|---|---|---|---|---|---|---|
| 0 | run start | | 2 | | none | none |
| 1 | 90 s | 75 s | 5 | Pier and causeway | pier deck, causeway, sunken bay (4 / 4 / 2.5) | none |
| 2 | 180 s | 165 s | 7 | Training deck | training platform (6) | B: `WarehouseBay` |
| 3 | 270 s | 255 s | 9 | Warehouse floor | warehouse floor, apron, gate sill (8) | A: `PierEnd` |

- Every route floor sits at least 1 stud from every stage level. Water rises linearly over
  `RiseSeconds` (8). It drains over `DrainSeconds` (4) when a new run starts or the crew returns
  to the Dock.
- **Flooding a pod.** When a stage starts, every Ground pod whose latch point (socket Y +
  `PodHeight`) is at or below that stage's `waterY` becomes `flooded`. The water then covers it over
  the next few seconds; the 15 s warning comes first.
- **In the water.** A player is in the water while
  `feetY < waterY(now) - Tide.ResetDepth` or `root.Position.Y < FallResetY`, where
  `feetY = root.Position.Y - humanoid.HipHeight - root.Size.Y / 2` (an R6 rig reports HipHeight 0,
  so SafetyService uses its 2-stud leg height instead). After `FallResetSeconds` in the water they
  respawn on the dock. Jumping neither clears nor pauses the timer: time in the air counts too
  (playtest 6.15). It clears only when the player is out of
  the water and standing on a dry floor: a short downward ray from the feet (character excluded,
  water ignored) hits a queryable part whose hit point is at or above `waterY(now) - Tide.ResetDepth`.
  Only when that ray hits nothing (for example on a ledge) does `humanoid.FloorMaterial ~=
  Enum.Material.Air` count instead; the server's FloorMaterial can read Air for a client-owned
  character and carries no height. A floor under the current water line never clears the timer, so
  hopping on a flooded deck keeps it running. This applies in every phase.
- **Exits.** Every floor that floods has a dry exit reachable within the warning (worst case 4.6 s
  at WalkSpeed 16). The apron's only exit at stage 3 is through the gate, so the stage 3 warning
  forces the warehouse gate open and holds it open (`floodOpenStage = 3`).

### Rules: win, lever, timeout, gates

- **Win.** `PodsToWin` (2) of `PodsPerRun` (3). Reaching 2 delivered does not end the run. It sends
  the `TwoSaved` cue and enables the `FerryLever` prompt. The third delivery ends the run as
  `Rescued` after `DebriefDelayAfterDelivery`.
- **Ferry lever** (prompt `FerryLever`, hold 1 s, on the ferry by the catwalk, next to the "FINISH"
  sign). The prompt is enabled only while Running with `deliveredCount >= PodsToWin`. On
  `Triggered(player)` the server checks, in order:
  1. Phase is Running and the player is a participant.
  2. The player is alive and within `MaxActivationDistance + RangeSlack` of the anchor.
  3. The per-player `LeverCooldown` has passed.
  4. Delivered is at least 2, else Denied "Save two pods first".
  5. The crane is not loaded, else Denied "Land the pod first".
  If all pass: credit `PulledLever`, cue `LeverPulled { name }`, then `finish("Rescued")`.
  A second pull, or one that arrives after the finish, fails the phase check and does nothing.
- **Timeout.** At the deadline: `Rescued` if delivered ≥ 2, else `OutOfTime`. Round end returns any
  hooked pod to its own socket.
- **Everyone left.** `Rescued` if delivered ≥ 2, else `Cancelled`.
- **Gate** (`WarehouseGate`, one prompt anchored in the doorway, reachable from both sides,
  usable in every phase). States run `Closed → Opening → Open → Closing → Closed`, and each
  motion takes `Gate.MoveSeconds` (1 s).
  1. While Closed, a valid trigger starts Opening. On reaching Open: the collider turns
     CanCollide false, the server snaps the panel to the open CFrame, and the auto-close is set
     for `Gate.OpenSeconds` (12 s) later.
  2. While Open, a trigger or the auto-close starts Closing, but only if the clearance box is
     empty. If it is not, a trigger gets Denied "Someone is in the doorway" and the auto-close
     tries again every `Gate.RetrySeconds`.
  3. On reaching the end of Closing, the server checks the box again. Clear: Closed, collider
     CanCollide true, panel snapped closed. Blocked: Opening again from now (the gate bounces
     back), then Open with a fresh auto-close.
  4. A trigger during Opening or Closing gets Denied "The gate is moving". A trigger while
     locked does nothing (the prompt is disabled).
  5. Validation: alive, within `MaxActivationDistance + RangeSlack` of the anchor, and the
     per-player `Gate.Cooldown`.
  6. The prompt's ActionText is "Close gate" while Open and "Open gate" otherwise. It is enabled
     only when Closed or Open and not locked.
  7. Starting an Opening as a Running participant earns the `OpenedGate` credit.
  8. The tide warning for `floodOpenStage` forces Opening (from Closing it reverses, with no
     collider change) and locks the gate open for the rest of the run. `reset()` unlocks it.
  9. Clearance test: `Workspace:GetPartBoundsInBox(CFrame.new(clearanceCenter), clearanceSize, params)`,
     with `OverlapParams` set to include only player characters.

### Server API (new and changed)

```lua
-- MapBuilder.luau (changed)
export type GateParts = {
	panel: BasePart,        -- "<id>Panel": visible, CanCollide/CanTouch/CanQuery false, server snaps it at Closed/Open only
	collider: BasePart,     -- "<id>Collider": Transparency 1, CanCollide true at build (gates start Closed), never moves
	closedCFrame: CFrame,   -- CFrame.new(spec.closedCenter)
	openCFrame: CFrame,     -- closedCFrame - Vector3.new(0, spec.travel, 0)
}
export type MapHandles = {
	root: Folder, spawn: SpawnLocation,
	prompts: { [string]: ProximityPrompt }, promptAnchors: { [string]: BasePart },
	targets: { [string]: MapSpec.TargetSpec },
	pods: { [string]: Model },        -- one per MapSpec.PodIds, named by id, built on MapSpec.Layouts[1] sockets;
	                                  -- same shape and Persistent streaming as the M1 "Pod1"
	gates: { [string]: GateParts },   -- keyed by GateSpec.id, under folder "Gates"
	water: BasePart,                  -- Structure/Water (the server never moves it)
	craneRig: CraneRigParts,
}
MapBuilder.build(): MapHandles
  -- also builds MapSpec.Blocks (folder "Blocks"), MapSpec.Gates, the new discs/signs/prompts.
  -- Errors if a layout start target is missing or not a Pickup, a layout misses a PodIds entry,
  -- or a gate's promptId has no PromptSpec. MapSpec.Pod is shape only (no id / startTarget).

-- TideService.luau (new). Owns the water level only; RoundService wires its signals to pods and gates.
TideService.new(): TideService
tide:startRun(roundId: number, startedAt: number)
  -- stage 0; drains from the current level to BaseWaterY over DrainSeconds (0 if already there);
  -- schedules each stage i at startedAt + atSeconds and its warning WarningSeconds earlier.
  -- Every callback checks it still belongs to roundId.
tide:stopRun()                         -- cancels pending warnings and stages; the level (and any rise) stays
tide:reset(now: number)                -- stage 0, drain to BaseWaterY, nothing scheduled (Dock)
tide:getStage(): number
tide:waterYAt(t: number): number       -- the RoundTypes.TideSnapshot formula
tide:stageWaterY(stage: number): number  -- 0 -> BaseWaterY
tide:getSnapshot(now: number): RoundTypes.TideSnapshot
tide.Warning: Signal<(number, number)>       -- (stage, stageStartsAt)
tide.StageStarted: Signal<(number, number)>  -- (stage, waterY), fired after the new level is recorded

-- GateService.luau (new)
GateService.new(deps: { map: MapHandles, broadcaster, round: RoundAccess }): GateService  -- wires gate prompts
gates:reset()                                -- unlock all; close each gate whose box is clear, else stay Open and retry
gates:onTideWarning(stage: number)           -- force open + lock every gate with floodOpenStage == stage
gates:getSnapshot(now: number): { RoundTypes.GateSnapshot }   -- MapSpec.Gates order
gates.Changed: Signal<(string, RoundTypes.GateState, Player?)> -- (gateId, state, player who triggered or nil)

-- PodService.luau (changed)
export type PodRecord = {
	id: string, state: RoundTypes.PodState, targetId: string, pickupTargetId: string, model: Model,
	flooded: boolean, floodStage: number?,
}
PodService.new(deps: { map, broadcaster }): PodService       -- one record per MapSpec.PodIds
pods:reset(roundId: number, layout: MapSpec.LayoutSpec)
  -- every pod Ground on layout.starts[id], flooded false, floodStage = first stage whose waterY >= socket.Y + PodHeight;
  -- stored water level back to BaseWaterY
pods:getLayout(): MapSpec.LayoutSpec
pods:getPod(podId: string): PodRecord?
pods:getPodAt(targetId: string): PodRecord?      -- the Ground pod on that pickup target (flooded or not)
pods:getHookedPod(): PodRecord?
pods:isHookable(podId: string): boolean          -- Ground and not flooded
pods:tryHook(podId: string, roundId: number): boolean   -- needs Ground, not flooded, no other pod Hooked, current roundId
pods:tryDeliver(podId: string, dropTargetId: string, roundId: number, byUserId: number): boolean
  -- Hooked -> Delivered once per pod per round; false if that drop target already holds a pod
pods:returnToSocket(podId: string)               -- Hooked -> Ground on pickupTargetId; flooded if latch <= stored water level
pods:applyWater(waterY: number): { string }      -- stores the level; floods Ground pods with latch <= waterY; returns new ids
pods:setCarriedPose(podId: string, hookPoint: Vector3)
pods:deliveredCount(): number ; pods:total(): number ; pods:hookableCount(): number
pods:deliveredIds(): { string }                  -- in delivery order
pods.Delivered: Signal<(string, string, number)> -- (podId, dropTargetId, byUserId)
pods.Flooded: Signal<(string, string)>           -- (podId, pickupTargetId)
pods:getSnapshot(): { RoundTypes.PodSnapshot }   -- MapSpec.PodIds order

-- CraneService.luau (changed)
crane:getSnapshot(): RoundTypes.CraneSnapshot
  -- validTargets (Running only, inside CraneFootprint, MapSpec.Targets order):
  --   loaded: Drop targets with no pod on them; empty: Pickup targets holding a hookable pod.
  -- hookedPodId: the pod the running hook plan will latch (set when the plan starts) or the pod on the hook.
crane:isLoaded(): boolean
-- PrimaryAction on a pickup: the pod must be hookable now, else Denied "That pod is under water".
-- At the latch commit, if pods:tryHook fails (the pod flooded mid-plan): cancel, Denied "That pod is under water"
-- to the operator, recover upward, hookedPodId = nil.
-- Latch and Seated cues carry podId. Hooked / Landed signals keep their M1 shape.

-- RoundService.luau (changed)
export type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: RoundTypes.CreditKey) -> (),  -- counted per player per run (Running participants only)
}
round:attach(services: { crane, pods, pings, tide: TideService, gates: GateService })
  -- adds: FerryLever prompt; tide.Warning -> cue TideWarning + gates:onTideWarning + markDirty;
  -- tide.StageStarted -> pods:applyWater + cue TideRise + markDirty; pods.Flooded -> cue PodFlooded;
  -- gates.Changed -> cue GateMoved + markDirty; pods.Delivered -> credits, TwoSaved at 2, finish at 3
round:getLayout(): MapSpec.LayoutSpec            -- current run's layout, or the next run's while in Dock
round:finish(result: RoundTypes.DebriefResult)   -- also tide:stopRun(), lever off, RunReport, RunFinished
round:getLastReport(): RoundTypes.RunReport?
round.RunFinished: Signal<(RoundTypes.RunReport)>  -- for Milestone 3 rewards; nothing listens in M2
round:buildSnapshot(): RoundTypes.Snapshot
-- Dock entry (and server start): next layout -> pods:reset, crane:reset, pings:reset + refreshPosts,
--   gates:reset, tide:reset(now), lever off.
-- startRun: runNumber += 1, layout for that run -> pods:reset, crane:reset, pings:reset + refreshPosts,
--   gates:reset, tide:startRun(roundId, startedAt), cue RoundStart { roundId, layoutId }.

-- PingService.luau (changed)
PingService.new(deps: { map, broadcaster, round: RoundAccess, pods: PodService }): PingService
pings:refreshPosts(layout: MapSpec.LayoutSpec)
  -- a post is shown (prompt enabled, block Transparency 0, CanCollide true) when one of its
  -- PingPromptTargets candidates is a pickup in layout.starts or is a Drop target; otherwise hidden
  -- (prompt disabled, Transparency 1, CanCollide false)
-- Triggered: M1 checks, then the first candidate valid now (pickup with a hookable pod, or empty drop pad);
-- none -> Denied "Nothing to mark here". One ping per player as in M1. reset / getSnapshot / activeOn / calledOn unchanged.

-- SafetyService.luau (changed)
SafetyService.new(deps: { map, tide: TideService }): SafetyService  -- tide-following reset ("Tide" above)

-- Bootstrap.server.luau: remotes; map; broadcaster; round; tide; pods; crane; gates; pings; safety;
--   round:attach{ crane, pods, pings, tide, gates }; broadcaster:setBuilder(...); broadcaster:markDirty()
```

### Snapshot fields (Milestone 2)

Types are in `RoundTypes.luau`. The server sends the whole Snapshot on every change, and also
marks it dirty at each tide warning, stage start, gate state change and pod flood.

| Field | Meaning |
|---|---|
| `layoutId`, `layoutLabel` | Next run's layout in Dock; the current one in Running and Debrief |
| `objective` | Exact text from the objective table below |
| `rescue` | `{ delivered, needed = 2, total = 3, hookable, canFinish }`; `canFinish` = Running, delivered ≥ needed, crane not loaded |
| `tide` | `TideSnapshot`: `stage`, `stageCount`, `fromY`, `toY`, `riseStartedAt`, `riseSeconds`, `nextStageAt?`, `nextWaterY?`, `nextFloods?`, `warning` |
| `gates` | `{ GateSnapshot }`: `id`, `state`, `t0`, `duration`, `locked` |
| `crane.hookedPodId` | Pod the running hook plan will latch, or the pod on the hook; nil otherwise |
| `pods` | All three pods, in `PodIds` order: `id`, `state`, `targetId`, `pickupTargetId`, `flooded`, `floodStage?` |
| `debrief` | Adds `needed` and `layoutId`; `delivered` of `total` |

### Client expectations

```lua
-- ClientState.luau
-- KNOWN_CUES adds TideWarning, TideRise, PodFlooded, GateMoved, TwoSaved, LeverPulled.
-- looksLikeSnapshot also requires layoutId (string) and rescue, tide, gates (tables).
state:serverNow(): number      -- workspace:GetServerTimeNow()
state:waterY(): number         -- TideSnapshot formula at serverNow (BaseWaterY before the first snapshot)
state:tideCountdown(): number? -- seconds to tide.nextStageAt, nil if none

-- InputController.luau: unchanged logic over crane.validTargets (now up to 8 targets; flooded and
-- occupied targets never appear there). faceSelected must work for every MapSpec target.

-- WorldView.luau (new): WorldView.new(state): WorldView
--   Water: every RenderStepped, set Structure/Water's CFrame Y so its top equals state:waterY().
--     Re-find the part if it streams out or back in. Never tween it with TweenService.
--   Gates: for each GateSnapshot, pose the "<id>Panel" locally: Closed -> closedCenter; Open ->
--     closedCenter - (0, travel, 0); Opening / Closing -> linear between them over [t0, t0 + duration].
--     Never touch the collider.
```

**HUD** (exact strings; no emoji; the middle dot is U+00B7):

| Where | Text |
|---|---|
| Dock, under the objective | `Next run: <layoutLabel>` |
| Running, rescue row | `Pods saved <delivered> of <total> · <needed> needed` |
| Running, tide row, stage 0 | `Tide calm · rises in m:ss` |
| Running, tide row, stages 1–2 | `Tide <stage> of <stageCount> · next rise in m:ss` |
| Running, tide row, stage 3 | `Tide 3 of 3 · highest` |
| Running, tide row, warning | Hazard badge (a square frame holding "!") + `Tide rising in <n> s: <nextFloods>` |
| Debrief stats | `Pods delivered <delivered> of <total> · Time m:ss` |

- The warning must read without colour or sound. Use the badge shape, the text, and a 2 px border on
  the tide panel; `SignalWarn` is extra. No flashing and no screen shake. Use Quad Out tweens of
  0.2–0.35 s.
- Countdowns use `tide.nextStageAt - serverNow` and are clamped at 0.
- The timer keeps its M1 colours (`SignalWarn` under 60 s, `SignalBad` under 10 s).

**CraneView:**

- Bind every `Pods/<id>` in `MapSpec.PodIds`, hide the server pods, and draw one local copy per pod
  every frame:
  - Ground: resting on `targetId`.
  - Delivered: resting on its drop target, keeping the M1 bridge so there is no gap before the
    Delivered snapshot.
  - The pod named by `crane.hookedPodId`: carried while `CraneMath.poseAt` reports
    `carrying = true`, otherwise resting on its pickup socket. A `flooded` pod always rests on its
    socket, even while the plan reports `carrying` (the server will refuse the latch).
- The target ring, highlight pulse and preview work for any target id (`TARGET_DISCS` matches discs
  within 0.5 studs of each socket; the default drop pad is `FerryLandingPad`).
- One Highlight per pod.
- Billboard over each Ground pod with a `floodStage`:
  - `Floods at tide <n>` normally.
  - `Floods in <s> s` during that stage's warning.
  - `Flooded` once flooded.
  - Delivered pods have no billboard.

**Toasts** (from cues; Denied and Released show their `reason` text as in M1):

| Cue | Toast |
|---|---|
| `TideWarning` | `Tide in 15 s: <floods>` |
| `TideRise` | `Tide <stage>: <floods> flooding` |
| `PodFlooded` | `A pod went under at <target label>` |
| `GateMoved` | Open: `<name> opened the gate` (or `Gate open`); Closed: `Gate closed`; Opening and Closing: no toast |
| `TwoSaved` | `Two saved. Pull the ferry lever or go for the third` |
| `LeverPulled` | `<name> pulled the ferry lever` |

Sounds use built-in `rbxasset://sounds/...` only (no new asset IDs).

### Cue payloads (Milestone 2, complete)

`Cue` is cosmetic (sound, flash, toast). State always comes from the next `Snapshot`.

| Cue | Sent to | Payload |
|---|---|---|
| `RoundStart` | all | `{ roundId, layoutId }` |
| `TimeWarning` | all | `{ secondsLeft }` (`GameConfig.TimeWarningSeconds`) |
| `Claimed` | the new operator | none |
| `Latch`, `Seated` | all | `{ targetId, podId }` |
| `Ping` | all | `{ name, targetId }` |
| `Denied` | one player | `{ reason }`: display text (M1 texts plus "That pod is under water", "Someone is in the doorway", "The gate is moving", "Save two pods first", "Land the pod first", "Nothing to mark here", "Move closer to the gate", "Move closer to the lever"). InputController still fires it locally for a blocked Hook/Drop press. |
| `Released` | operator (or all for a crane reset) | `{ reason }` |
| `TideWarning` | all | `{ stage, atServerTime, waterY, floods }` |
| `TideRise` | all | `{ stage, waterY, floods }` |
| `PodFlooded` | all, Running only | `{ podId, targetId }` |
| `GateMoved` | all | `{ gateId, state, name? }` (`name` = DisplayName of the player who triggered it; nil for auto-close and tide) |
| `TwoSaved` | all | `{ delivered }` |
| `LeverPulled` | all | `{ name }` |

### Objective text (Milestone 2; one next action)

First matching row wins. `delivered`, `needed`, `total` and `hookable` are the `rescue` values.

| State | Objective |
|---|---|
| Dock | Start rescue |
| Running, a pod is Hooked | Drop on the ferry |
| Running, delivered = total | All three saved |
| Running, delivered ≥ needed, hookable > 0 | Two saved: pull the ferry lever or go for the third |
| Running, delivered ≥ needed, hookable = 0 | Two saved: pull the ferry lever |
| Running, delivered + hookable ≥ needed | Hook a pod |
| Running, otherwise (cannot happen with the authored layouts) | No pods left to reach |
| Debrief, Rescued | Rescue complete |
| Debrief, OutOfTime | Out of time |
| Debrief, Cancelled | Run cancelled |

Milestone 1's "Hook the pod" became "Hook a pod". The M1 playtest rows that quote it are flagged
in `docs/playtest.md`.

### Credits

RoundService counts each `CreditKey` per player per run (Running participants only) and writes
one line per key, in this order:

| Key | Count 1 | Count n > 1 | Given to |
|---|---|---|---|
| `Hooked` | Hooked a pod | Hooked n pods | operator at the latch commit |
| `Landed` | Landed a pod | Landed n pods | operator at the delivery commit |
| `CalledPickup` | Called a pickup | Called n pickups | players who pinged that pickup this run |
| `CalledLanding` | Called a landing | Called n landings | players who pinged that drop pad this run |
| `OpenedGate` | Opened the gate | Opened the gate n times | player who started an Opening |
| `PulledLever` | Pulled the ferry lever | (once) | player whose pull finished the run |

### Invariants extended to three pods (test targets)

1. Release mid-motion returns **that** pod to its own `pickupTargetId` socket (not the nearest, not
   Pod1's).
2. Round end (lever, timeout, last participant leaving) returns any hooked pod to its own socket
   before the debrief snapshot.
3. Delivery counts once per pod per round. A repeat `tryDeliver` for a delivered pod, or onto an
   occupied pad, returns false and changes nothing.
4. Only one pod is ever Hooked. `validTargets` lists no pickup while loaded, and no occupied or
   flooded target ever.
5. A pod that floods while the hook is on its way fails at the latch commit and stays Ground and
   flooded. The crane recovers and the operator keeps the console.
6. Stage callbacks, warnings and gate motions from an old round do nothing in the next round.

## Milestone 3 contracts

Written 2026-12-07 so a server agent and a client agent can build in parallel without talking.
The shared modules are already written: `GameConfig` (bolts, paints, invite delay, `Save`,
`Analytics`), `Theme` (paint colours), `Net` (`EquipPaint`) and `RoundTypes` (`SaveState`,
`PlayerProgress`, `BoltEarning`, `RunGrant`, `SessionLock`, `ProfileData`, the new `CraneSnapshot`,
`Debrief` and `Snapshot` fields, three new cues). `MapSpec`, `Signal`, `CraneMath` and `RigPose` do
not change: the Locker is a HUD panel and every effect is drawn on the client. Until both agents
finish, `RoundService` does not match the new `Debrief` and `Snapshot` types (those are the only
type errors after the shared step).

| Agent | Owns (may edit) | Must not edit |
|---|---|---|
| Server | `src/server/*` (new: `PlayerData.luau`, `Rewards.luau`, `Funnel.luau`), `tests/sim/*` | `src/shared/*`, `src/client/*` |
| Client | `src/client/*` (may add modules; still one ScreenGui) | `src/shared/*`, `src/server/*`, `tests/*` |

If either agent needs a shared change, it stops and writes the request in its report instead.
`RoundService` may require `PlayerData` and `Rewards` for their types, so neither of them requires
`RoundService`; `PlayerData` uses a structural `RoundAccess` type, as `CraneService` does. `Funnel` may
require `RoundService`, because nothing requires `Funnel`.

### Bolts: formula and grant key

`bolts = delivered * BoltsPerPod + (if total > 0 and delivered >= total then BoltsAllPodsBonus else 0)`,
with `delivered` (clamped to `0..total`) and `total` taken from the `RunReport`.

| Pods delivered (of 3) | 0 | 1 | 2 | 3 |
|---|---|---|---|---|
| Bolts for each paid participant | 0 | 20 | 40 | 70 |

- **Who is paid.** Once, at run end, every userId in `RunReport.participants` whose player is still in
  the server and whose session is not releasing. The result does not matter: `OutOfTime` pays for the
  pods delivered. `Cancelled` only happens when every participant has left, so in practice it pays
  nobody. Players in `leftEarly` and late joiners (spectators) get nothing.
- **Run key.** `runKey = sessionId .. ":" .. roundId`. `sessionId` is `game.JobId`, or a GUID made
  once per server when `JobId` is empty (Studio). It is unique across servers and runs.
- **Grant.** `RunGrant { runKey, roundId, bolts, pods = delivered, rescued = (result == "Rescued") }`.
  Applying one to a profile (`PlayerData.applyGrant`): if `runKey` is already in `grantedRuns`, change
  nothing and return false. Otherwise `bolts += g.bolts`, `lifetimeBolts += g.bolts`, `stats.runs += 1`,
  `stats.pods += g.pods`, `stats.rescues += 1` when `rescued`, append `runKey`, drop the oldest keys
  beyond `GrantedRunsMax`, and return true. A 0-bolt run is still a grant, because its stats change.
- **No double grant, at three levels.** `Rewards` caches every `runKey` it has granted.
  `PlayerData:grantRun` ignores a key already in the session's profile or pending list. The save
  transform skips a key already in the stored `grantedRuns`. So a retried `UpdateAsync`, even one
  whose first try committed but reported an error, never grants twice.
- **Unlocks.** A paint is unlocked while `lifetimeBolts >= unlockAt`: Crane Yellow 0 (default),
  Harbour Blue 40, Rust Red 120, Storm Grey 240 (`GameConfig.Paints`). Nothing is bought. `bolts` is a
  balance with nothing to spend it on in M3.

### Saved data (schema v1)

One key per player, `KeyPrefix .. userId` (`player_<userId>`), in the store `GameConfig.Save.StoreName`
(`TideliftPlayerData_v1`), or `StudioStoreName` (`TideliftPlayerData_Studio_v1`) whenever
`RunService:IsStudio()`. The value is the JSON-safe `RoundTypes.ProfileData`:

```lua
{
	version = 1,                        -- GameConfig.Save.SchemaVersion
	bolts = 0,                          -- integer >= 0
	lifetimeBolts = 0,                  -- integer >= bolts; never decreases
	equippedPaint = "paint_crane_yellow",
	grantedRuns = {},                   -- run keys, oldest first, at most GrantedRunsMax (20)
	funnel = { onboardingStep = 0 },    -- highest onboarding funnel step logged, 0..5
	stats = { runs = 0, rescues = 0, pods = 0 },
	lock = nil,                         -- { jobId = <sessionId>, at = os.time() } while a server holds it
	updatedAt = 0,                      -- os.time() of the last write
}
```

**Normalize** (`PlayerData.normalize(raw)`, pure) runs on every value read from the store, inside
each transform:

1. `nil` (new player): a fresh `PlayerData.defaultProfile()`.
2. Not a table: `nil, "Unreadable"`. The session goes `NotSaving` and never writes, so a damaged
   record is never replaced by defaults.
3. `version` greater than `SchemaVersion` (written by a newer server during an update): `nil, "TooNew"`.
   This server never writes it.
4. `version` missing counts as 0. Run `MIGRATIONS[v]` (v to v + 1) until `version == SchemaVersion`.
   Schema 1 has one step, `MIGRATIONS[0]`: fill every missing field from the default.
5. Coerce every field: a count that is not a finite integer of at least 0 becomes 0, and
   `lifetimeBolts` is raised to at least `bolts`. An `equippedPaint` that is not a `GameConfig.Paints`
   id becomes `DefaultPaint`. `grantedRuns` keeps only strings, the newest `GrantedRunsMax`.
   `funnel.onboardingStep` is clamped to `0..#Analytics.OnboardingSteps`. A `lock` without a string
   `jobId` and a number `at` becomes nil. Unknown extra fields are kept.

**Later schemas.** Bump `SchemaVersion` and add `MIGRATIONS[old]`. Never delete or rename a field in
the same release that stops reading it. A server never writes a record newer than its own schema.

### Load, save and lock state machine

`PlayerData` keeps one session per player in the server (server-only): `base` (the last copy the
store confirmed; nil until a claim succeeds), `pending` (`RunGrant`s not yet confirmed, in grant order),
`view` (what the player sees: `base` or the default, plus `pending`, plus this session's equip and
onboarding step), `state` (`SaveState`), and write bookkeeping (at most one write in flight per key,
a queued flag, when the last write started).

| State | Entered when | Writes? | HUD banner |
|---|---|---|---|
| `Loading` | PlayerAdded | No | none; bolts panel reads `Loading bolts` |
| `Ready` | a claim or a save succeeded | Yes | none |
| `Retrying` | a save failed on every attempt | Yes (retries) | `Saving failed. Trying again` |
| `NotSaving` | the load gave up; the record is unreadable or too new; the lock was lost | Never | `Progress is not saving right now` |
| `Memory` | Studio, and the DataStore is unavailable | Never | `Studio test: progress is not saved` |

**Store.** `PlayerData.new` takes the name from `PlayerData.storeName(isStudio)` and calls
`pcall(DataStoreService.GetDataStore, DataStoreService, name)`. In Studio only, it then probes once
with `pcall(store.GetAsync, store, "studio_probe")` on its own thread; loads wait for the probe. If
either call fails in Studio, the whole server runs in `Memory` mode and warns exactly once:
`[PlayerData] DataStore unavailable in Studio (turn on Studio access to API services to test saving); progress stays in memory`.
Nothing errors. Outside Studio, a failed `GetDataStore` makes every session `NotSaving`, with one
warning.

**Load.** On PlayerAdded. Players already in the game are started with `task.defer`, so listeners
connected later in Bootstrap's same resumption still see every `Loaded`.

1. Create the session in `Loading` and `markDirty`. If this userId's previous session on this server
   is still releasing, wait for that release to finish first. Then take this userId's carried grants, if
   any (see **Release**): they go ahead of the session's own `pending`, merged by run key, and `view` is
   rebuilt.
2. `Memory` mode: `base` = default plus any `pending` grants (then `pending` is emptied), state
   `Memory`, fire `Loaded(player, "Memory")`, and cue `Unlocked` for each paint those grants unlocked.
   Done.
3. Make up to `LoadAttempts` claims, waiting `min(RetryBaseSeconds * 2^(n - 1), RetryMaxSeconds)`
   between them and stopping if the player has left. A claim is
   `pcall(store.UpdateAsync, store, key, claim)`, where `claim(stored)`:
   - normalizes. `Unreadable` or `TooNew`: return nil (no write), outcome `Unreadable` / `TooNew`.
   - `stored.lock` is held by another `jobId` and `os.time() - lock.at < LockStaleSeconds`: return
     nil, outcome `Locked`.
   - Otherwise (no lock, our own lock, or a stale lock): set `lock = { jobId = sessionId, at = os.time() }`
     and `updatedAt = os.time()`, return the record, outcome `Claimed`.

   Transforms never yield and never touch the session (Roblox may run them more than once). The
   outcome is read after `UpdateAsync` returns.
4. `Claimed`: if the player has left, run one release save and drop the session. Otherwise
   `base` = the result, rebuild `view` (merge `pending` grants earned while Loading, by run key, then
   this session's equip if it is unlocked), state `Ready`, fire `Loaded(player, "Ready")`,
   `markDirty`. If `pending` is not empty: cue `Unlocked` for each paint with
   `result.lifetimeBolts < unlockAt <= view.lifetimeBolts` (what the merge unlocked; a grant the record
   already holds is skipped by the merge and cues nothing), and save at once.
5. `Unreadable` or `TooNew`: stop at once, state `NotSaving`, fire `Loaded(player, "NotSaving")`. No
   late loads.
6. `Locked` or a pcall error on every attempt: state `NotSaving`, fire `Loaded(player, "NotSaving")`,
   then make up to `LateLoadAttempts` single claims, one every `LateLoadSeconds`, while the player
   stays and the server is not closing. A late claim that succeeds goes to step 4, so the grants
   earned while not saving are merged once, by run key.

**Grant** (`grantRun`; synchronous, never yields):

- No session, or the session is releasing: return nil.
- The key is already in `view.grantedRuns` or `pending`: no change, `applied = false`.
- `Ready` or `Retrying`: append to `pending`, apply to `view`, request a save.
- `Loading` or `NotSaving`: append to `pending` and apply to `view` (which started from the default, so
  the HUD shows this session's bolts). Nothing is written.
- `Memory`: apply to `view` and `base`. `pending` stays empty.
- `unlocked` lists the paints the grant crossed only when the session has a `base` (`Ready`, `Retrying`,
  `Memory`, or `NotSaving` after a lost lock). Without one (`Loading`, or `NotSaving` after a failed or
  refused load) the view counts this session only, so `unlocked` is empty; a load that later merges the
  grant cues what it unlocks (Load steps 2 and 4).

**Save.** At most one write per key at a time. A request during a write sets a queued flag, and one
more save runs after it.

- When: after a grant, at `max(now, lastWriteStart + MinSaveGapSeconds)`. Autosave: a loop every
  `AutosaveCheckSeconds` saves each `Ready` session `AutosaveSeconds` after its last write started,
  and each `Retrying` session `RetrySaveSeconds` after its last attempt ended. The loop skips a tick
  while `GetRequestBudgetForRequestType(Enum.DataStoreRequestType.UpdateAsync) < MinAutosaveBudget`
  (an error reading the budget counts as enough). Release: on leave and on close. Only `Ready` and
  `Retrying` sessions ever write.
- `pcall(store.UpdateAsync, store, key, save)`, up to `SaveAttempts` times with the same backoff.
  `save(stored)` works on `stored`, never on the session:
  1. Normalize. `Unreadable` or `TooNew`: return nil, outcome `TooNew`.
  2. `stored.lock` is present with another `jobId` (fresh or stale): return nil, outcome `LockLost`.
     Another server owns the profile now.
  3. Apply the first `GrantedRunsMax` grants of the `pending` copy taken when this save started. Each
     is skipped if its key is already stored.
  4. `funnel.onboardingStep = max(stored, view)`. Set `equippedPaint = view.equippedPaint` if this
     session equipped a paint and the new `lifetimeBolts` unlocks it.
  5. `lock = nil` for a release, else `{ jobId = sessionId, at = os.time() }`. Set `updatedAt = os.time()`
     and `version = SchemaVersion`, and return the record.
- Success: `base` = the result. Drop from `pending` every grant whose key is in `result.grantedRuns`.
  Rebuild `view` from `base`, the remaining `pending` and this session's edits. State `Ready`,
  `markDirty`.
- Every attempt failed: state `Retrying`, `pending` kept. Outcome `TooNew` or `LockLost`: state
  `NotSaving`, and no more writes for the rest of the session.
- Overflow (more than `GrantedRunsMax` grants pending, e.g. after a long outage): after a successful
  save that leaves grants pending, the session requests one more save (the `MinSaveGapSeconds` gap
  still applies). A release first writes the overflow with the lock kept, while each write makes
  progress, then runs its release write.

**Release** (PlayerRemoving, and from close; one per session, and a second request waits for the
first):

- `Loading`: stop the load loop. A claim that lands after the leave runs one release save to clear the
  lock.
- `Ready` or `Retrying`: wait for any write in flight, run one release save (`SaveAttempts`), then drop
  the session. If the release fails, the lock goes stale after `LockStaleSeconds`, and the next
  server's late loads take it.
- `NotSaving` or `Memory`: drop the session without writing.
- Carry: a release that ends with grants still in `pending` (its writes failed, the lock was lost, or
  the load never succeeded) keeps them on this server for the same userId. That userId's next session
  on this server takes them once (Load step 1), so a rejoin to the same server after a DataStore outage
  saves them. No double grant: the view rebuild, the save transform and the post-save filter all skip a
  key the stored record already holds, so a release write that committed but lost its reply grants
  nothing twice. A rejoin to another server does not get them: they are lost with this server.

**Close** (`game:BindToClose`, bound once in `PlayerData.new` unless `deps.bindToClose == false`):

1. Set `closing`. No new loads or late loads start, and the autosave loop exits.
2. Start a release for every `Ready`, `Retrying` or `Loading` session, and every `NotSaving` session
   whose late claim is in flight, in parallel (`task.spawn`). A `Loading` or claiming release writes
   only if its in-flight claim lands (to clear the lock it just took, with its `pending` grants);
   otherwise it drops the session without writing. Sessions already releasing are waited for, not
   restarted.
3. Wait (polling with `task.wait`) until every release finishes or `CloseBudgetSeconds` pass
   (`StudioCloseBudgetSeconds` in Studio). In `Memory` mode, return at once. Never error.

**Never:** `SetAsync` or `RemoveAsync` on player data, a `GetAsync` followed by a write, a DataStore
call on the round loop's thread or in a frame callback, or any write from a session that did not load.

### Server API (new and changed)

```lua
-- PlayerData.luau (new). The only module that touches DataStoreService. Owns sessions, the session lock,
-- autosave, BindToClose and the EquipPaint remote.
export type GrantResult = {
	applied: boolean,                  -- false: this runKey was already granted; nothing changed
	bolts: number,                     -- view.bolts after the grant
	lifetimeBolts: number,
	unlocked: { string },              -- paint ids this grant unlocked, in unlock order; empty without a base
	saveState: RoundTypes.SaveState,
}
PlayerData.new(deps: {
	broadcaster: BroadcasterLike,      -- markDirty, cueTo
	round: RoundAccess,                -- getPhase, for EquipPaint
	remotes: Net.Remotes?,             -- nil: EquipPaint is not wired (tests)
	dataStoreService: any?,            -- default game:GetService("DataStoreService")
	isStudio: boolean?,                -- default RunService:IsStudio()
	bindToClose: boolean?,             -- default true
}): PlayerData
PlayerData.storeName(isStudio: boolean): string                       -- pure
PlayerData.keyFor(userId: number): string                             -- pure: "player_<userId>"
PlayerData.defaultProfile(): RoundTypes.ProfileData                   -- pure; a fresh table each call
PlayerData.normalize(raw: unknown): (RoundTypes.ProfileData?, string?) -- pure; nil plus "Unreadable" or "TooNew"
PlayerData.applyGrant(data: RoundTypes.ProfileData, grant: RoundTypes.RunGrant): boolean  -- mutates data; false if the key is present
PlayerData.unlockedPaints(lifetimeBolts: number): { string }          -- pure, GameConfig.Paints order
PlayerData.isUnlocked(paintId: string, lifetimeBolts: number): boolean -- pure
playerData:getSessionId(): string
playerData:getState(player: Player): RoundTypes.SaveState?            -- nil: no session
playerData:getEquippedPaint(player: Player): string                   -- DefaultPaint with no session or if not unlocked
playerData:grantRun(player: Player, grant: RoundTypes.RunGrant): GrantResult?  -- never yields; nil: no session or releasing
playerData:advanceOnboarding(player: Player, step: number): boolean
  -- true (and records the step in view) only when the profile is loaded (Ready, Retrying or Memory) and
  -- view.funnel.onboardingStep == step - 1. Never yields.
playerData:getProgressSnapshot(): { RoundTypes.PlayerProgress }        -- sorted by userId
playerData.Loaded: Signal<(Player, RoundTypes.SaveState)>              -- when a session leaves Loading, and on a late load
playerData:destroy()                                                  -- tests only: stops loops, disconnects; does not save
-- PlayerData calls broadcaster:markDirty() on every progress change: session created or dropped, state
-- change, grant, equip, and a save that changes the view.

-- Rewards.luau (new). Turns a RunReport into grants. No DataStore calls.
Rewards.new(deps: { playerData: PlayerData, broadcaster: BroadcasterLike }): Rewards
Rewards.boltsFor(delivered: number, total: number): number            -- pure; the formula above
Rewards.runKey(sessionId: string, roundId: number): string            -- pure: sessionId .. ":" .. roundId
rewards:grantRun(report: RoundTypes.RunReport): { RoundTypes.BoltEarning }
  -- Synchronous, never yields; RoundService.finish calls it. A repeat call for the same runKey returns the
  -- cached list and changes nothing. For each paid participant, in report.participants order:
  -- playerData:grantRun -> a BoltEarning { userId, name = DisplayName, bolts, total = result.bolts,
  -- saveState = result.saveState }; when applied: cueTo BoltsEarned (bolts > 0 only), then one cueTo
  -- Unlocked per id in result.unlocked.
rewards:getEarnings(runKey: string): { RoundTypes.BoltEarning }?

-- Funnel.luau (new). The only module that calls AnalyticsService. Every call is pcall'd; a failure is
-- warned once per step name and never stops anything.
Funnel.new(deps: { round: RoundService, crane: CraneService, pods: PodService, playerData: PlayerData }): Funnel
  -- playerData.Loaded -> step 1; round.RunStarted -> step 2 for each participant; crane.Hooked -> step 3
  -- and pods.Delivered -> step 4 for every participant in the server (round:getAccess().isParticipant);
  -- round.RunFinished -> step 5 for report.participants still in the server. Per-run steps alongside.
funnel:destroy()

-- RoundService.luau (changed)
round.RunStarted: Signal<(number, { number })>   -- (roundId, participant userIds), fired at the end of startRun
round:attach(services: { crane, pods, pings, tide, gates, playerData: PlayerData, rewards: Rewards })
round:finish(result)
  -- Builds the RunReport first. Then earnings = pcall(rewards.grantRun, rewards, report) ({} plus one warning
  -- on error). Then the Debrief with endedAt = now and earnings. Then markDirty and RunFinished:Fire(report).
  -- Nothing in finish yields.
round:buildSnapshot()
  -- Adds progress = playerData:getProgressSnapshot(), and crane.operatorPaint =
  -- playerData:getEquippedPaint(operator) while crane:getOperator() returns a player (else nil).

-- CraneService, Broadcaster, PodService, PingService, TideService, GateService, SafetyService and
-- MapBuilder keep their Milestone 2 APIs. Funnel reads the existing crane.Hooked and pods.Delivered signals.

-- Bootstrap.server.luau order: remotes; map; broadcaster; round; access = round:getAccess();
--   playerData = PlayerData.new{ broadcaster, round = access, remotes };
--   rewards = Rewards.new{ playerData, broadcaster };
--   tide; pods; crane; gates; pings; safety;
--   round:attach{ crane, pods, pings, tide, gates, playerData, rewards };
--   funnel = Funnel.new{ round, crane, pods, playerData };
--   broadcaster:setBuilder(...); broadcaster:markDirty()
```

### EquipPaint (remote)

The client sends `EquipPaint(paintId)`. `PlayerData` checks, in this order, and stops at the first
failure:

1. **Rate.** One accepted request per player per `EquipCooldown` (0.5 s). Earlier ones are dropped
   silently.
2. **Type.** `paintId` is a string of at most `MaxPaintIdLength` characters. Otherwise dropped silently.
3. **Known.** `paintId` is a `GameConfig.Paints` id. Otherwise dropped silently.
4. **Session.** The player has a session that is not `Loading`. Otherwise Denied
   `Your progress is still loading`.
5. **Phase.** The phase is `Dock` or `Debrief`. Otherwise Denied `Change paint at the dock`.
6. **Unlocked.** `view.lifetimeBolts >= unlockAt`. Otherwise Denied `Locked: <unlockAt> lifetime bolts`,
   or Denied `Your progress did not load` when the session has no `base` (`NotSaving` after a failed or
   refused load: the saved record may own the paint, so it is never called locked).
7. **Already equipped.** Nothing happens: no cue, no write.
8. **Apply.** `view.equippedPaint = paintId`; remember that this session equipped a paint;
   `markDirty`; cueTo `PaintEquipped { paintId, label }`. The next autosave, release or close saves
   it; equipping never starts a write on its own.

Equipping also works in `NotSaving` and `Memory`, for this session only (without a `base`, only the
default paint and paints this session's own bolts unlocked). No other new remote exists:
invites are client-only, and the Locker opens locally.

### Snapshot fields (Milestone 3)

| Field | Meaning |
|---|---|
| `progress` | One `PlayerProgress` per player with a session, sorted by userId: `userId`, `saveState`, `bolts`, `lifetimeBolts`, `unsavedBolts` (the sum of `pending`), `baseLoaded`, `equippedPaint`, `unlockedPaints`, `nextPaintId?`, `nextUnlockAt?`. `baseLoaded` is false while `Loading`, or `NotSaving` after a failed or refused load: the view then starts from the default, so `bolts`, `lifetimeBolts` and `unlockedPaints` count this session only. |
| `crane.operatorPaint` | The operator's equipped paint id; nil when nobody operates |
| `debrief.endedAt` | Server time the run finished |
| `debrief.earnings` | One `BoltEarning` per paid participant, sorted by userId: `userId`, `name`, `bolts`, `total`, `saveState`; empty when nobody was paid |

### Cue payloads (Milestone 3 additions)

| Cue | Sent to | Payload |
|---|---|---|
| `BoltsEarned` | the paid player | `{ roundId, bolts, total }`; only when `bolts > 0` and the grant applied |
| `Unlocked` | that player | `{ paintId, label }`; one per paint the grant unlocked, in unlock order, right after `BoltsEarned`. Also one per paint a load unlocked by merging grants earned before it (Load steps 2 and 4) |
| `PaintEquipped` | that player | `{ paintId, label }` |
| `Denied` | one player | adds `Your progress is still loading`, `Change paint at the dock`, `Locked: <n> lifetime bolts`, `Your progress did not load` |

### Funnel events (AnalyticsService)

Onboarding funnel: `AnalyticsService:LogOnboardingFunnelStepEvent(player, step, stepName)`, once per
player ever (names in `GameConfig.Analytics.OnboardingSteps`):

| Step | stepName | Logged when |
|---|---|---|
| 1 | `Joined` | the profile loads (`Loaded` with `Ready` or `Memory`; a late load counts) |
| 2 | `RunStarted` | a run starts with the player as a participant |
| 3 | `FirstHook` | a pod latches during a run the player is in (whoever operates) |
| 4 | `FirstDelivery` | a pod is delivered during such a run |
| 5 | `FirstDebrief` | a run finishes with the player still a participant |

- Funnel calls `playerData:advanceOnboarding(player, step)` and logs only when it returns true. So
  each step logs once ever and in order: a step whose previous step has not been logged is skipped,
  and is logged the next time it happens in order. The step is saved in `funnel.onboardingStep` with
  the next write; a server crash before that write can repeat one step once. The step is recorded
  before the `AnalyticsService` call, so a call that fails is warned (once per step name) and is not
  retried: that step counts as logged.
- A profile that is `Loading` or `NotSaving` logs nothing, because its flags are unknown.

Per-run funnel (optional in M3; if built, exactly this):
`AnalyticsService:LogFunnelStepEvent(player, "RunFlow", runKey, step, stepName)` with steps 1
`Start`, 2 `Latch`, 3 `Delivery`, 4 `Debrief` (`GameConfig.Analytics.RunSteps`). The triggers are the
same as onboarding steps 2–5, for participants, at most once per player per run and in order, and
they log whatever the save state. Studio calls do not reach the Creator Dashboard.

### Client expectations (Milestone 3)

```lua
-- ClientState.luau
-- KNOWN_CUES adds BoltsEarned, Unlocked, PaintEquipped. looksLikeSnapshot also requires progress (table).
state:myProgress(): RoundTypes.PlayerProgress?   -- the progress entry with LocalPlayer.UserId
-- state:request("EquipPaint", paintId) goes through the per-remote client cooldown, which for EquipPaint is
-- EquipCooldown + EquipClientMargin (the server measures its limit on arrival; jitter can bunch two sends).

-- InputController.luau: new action perform("Invite") (the SocialService flow below) and
-- input:equipPaint(paintId: string) for the Locker rows. No new key bindings.
```

**HUD** (exact strings; no emoji; the middle dot is U+00B7). The progress cluster sits top left, below
the Roblox top bar inset, and shows only in Dock and Debrief (it is hidden while Running):

| Element | Text or rule |
|---|---|
| Bolts panel | `<bolts> bolts`; `Loading bolts` while `Loading` or while the snapshot has no entry for this player yet |
| Locker button | `Locker`; opens and closes the Locker panel |
| Invite button | `Invite friends`; rules below |
| Save banner | `Retrying`: `Saving failed. Trying again`. `NotSaving`: `Progress is not saving right now`. `Memory`: `Studio test: progress is not saved`. None while `Loading` or `Ready`. |

Locker panel: centred, in the debrief's slot. The debrief hides while the Locker is open. It closes on
its **Close** button, on the Locker button, and by itself when the phase becomes Running.

| Element | Text |
|---|---|
| Title | `Crane paint` |
| Note | `Shows on the crane while you operate` |
| Row, equipped | swatch, `<label>`, `Equipped` |
| Row, unlocked | swatch, `<label>`, button `Equip` (calls `input:equipPaint(id)`) |
| Row, not equipped, own progress still `Loading` | swatch, `<label>`, `Loading` (no button: the server refuses an equip until the profile loads, and the saved record may own a paint the entry shows as locked) |
| Row, locked, own entry has `baseLoaded == false` (`NotSaving`) | swatch, `<label>`, `Progress did not load` (no button) |
| Row, locked | swatch, `<label>`, `Locked · <unlockAt> lifetime bolts` (no button) |
| Footer | `Next: <label> at <unlockAt> lifetime bolts (<lifetimeBolts> of <unlockAt>)`, or `All paints unlocked` |

- Every row states Equipped, Equip, Loading, Locked or Progress did not load in text; the swatch is
  extra. A plain progress bar (one flat fill) under the footer is allowed.
- Buttons are at least 44 px tall, Selectable for gamepad UI navigation, and clear of the thumbstick,
  the jump button, the objective pill and the debrief.

Debrief earnings line, between the stats and the credits, from the local player's `debrief.earnings`
entry:

- `+<bolts> bolts · Total <total>` when `bolts > 0`;
- `No bolts this run · Total <total>` when `bolts == 0`;
- `+<bolts> bolts · <total> this session, not saved` when its `saveState` is `Loading` or `NotSaving`
  (`No bolts this run · <total> this session, not saved` when `bolts == 0`);
- no line when the local player has no entry (a spectator).

Count-up: when the debrief first shows with an entry, `<bolts>` counts from 0 and `<total>` from
`total - bolts` up to their values over 0.8 s (Quad Out on the number, text only: no flashing, no
scale pop). A debrief that is already more than 1 s old when it arrives (`serverNow - debrief.endedAt > 1`:
late join, respawn) shows the final values at once.

Invite friends:

- Visible only in Dock, or in Debrief when the result is `Rescued` or
  `serverNow >= debrief.endedAt + InviteDelayAfterFailSeconds`. Never during Running. Never opens a
  prompt by itself.
- Eligibility: once, after the first snapshot,
  `pcall(SocialService.CanSendGameInviteAsync, SocialService, LocalPlayer)`. A call that succeeds and
  returns false hides the button for the session. An error keeps the button (Studio), and the press
  decides.
- Press: ignored while a check is in flight. `pcall` `CanSendGameInviteAsync` again: true →
  `pcall(SocialService.PromptGameInvite, SocialService, LocalPlayer)`; false or any error → toast
  `Invites are not available here`.
- No reward, no server remote, no counter, no reminder (MONETIZATION hard no).

Toasts (new):

| Cue | Toast |
|---|---|
| `Unlocked` | `Unlocked: <label> paint` |
| `PaintEquipped` | `Crane paint: <label>` |
| `BoltsEarned` | none (the debrief line shows it) |

**CraneView:**

- Paint: the local Bridge and Trolley copies take `Theme[paint.themeKey]` for `crane.operatorPaint`
  (`CraneYellow` when it is nil or unknown). The hook and the static gantry frame stay `CraneYellow`.
  A change is one 0.25 s Quad Out colour tween.
- Delivery burst: on `Seated`, one `ParticleEmitter:Emit` burst at the drop target socket plus
  (0, `PodHeight`, 0). Built-in texture `rbxasset://textures/particles/sparkles_main.dds`, colours
  `Theme.PodShell` and `Theme.SignalGood`, `LightEmission` 0, about 24 particles living 0.5–0.9 s.
  At most one burst per target per second. The existing pad flash stays: it is the cue without sound.
- Latch clunk: the `Latch` sound gets heavier (`rbxasset://sounds/clickfast.wav` at PlaybackSpeed
  about 0.6). The existing light pulse stays.
- Motor hum: one looped positional sound on the local trolley. It plays while the plan segment at the
  current server time is Raise, Travel, Lower or Recover, and fades out over 0.2 s otherwise.
  Candidate: `rbxasset://sounds/action_falling.mp3` at PlaybackSpeed about 0.4, volume about 0.25.
  Check it by ear in Studio. If no built-in sound reads as a motor, leave the hum out and say so in
  `docs/playtest.md`.

**WorldView:**

- Water entry splash: when any character's feet (the M2 `feetY` formula) go from above to below
  `state:waterY()`, emit a splash there (built-in `rbxasset://textures/particles/smoke_main.dds`, tinted
  `Theme.Text` and `Theme.Water`, about 16 particles over 0.5 s) and play a positional
  `rbxasset://sounds/impact_water.mp3` at low volume. At most one splash per character per 1.5 s; skip
  characters more than 200 studs from the camera.

Every effect: no screen shake, no flashing, no Neon, built-in `rbxasset://` sounds and textures only,
and a visual that reads with the sound off. The texture paths are built-in Studio content; if one
does not load, use another built-in particle texture and record it in `docs/playtest.md`.

### Invariants for rewards and saves (test targets)

1. Bolts change only through `Rewards.grantRun`, from a `RunReport`, on the server. No remote carries
   a bolt count, an unlock or a save request.
2. One grant per run key per player, end to end: the Rewards cache, the session check, and the stored
   `grantedRuns` check in the save transform. A retried save, even one whose first try committed,
   never grants twice.
3. A profile that did not load (`Loading`, or `NotSaving` after a failed or refused load) is never
   written. A session that meets a foreign lock or a newer schema stops writing.
4. A save failure never blocks the round loop. Every DataStore call is `pcall`'d on its own thread;
   `grantRun` and `advanceOnboarding` never yield; RoundService wraps `rewards:grantRun` in `pcall`.
5. Player data is written only with `UpdateAsync`, and transforms never yield. The only `GetAsync` is
   the Studio probe key.
6. `lifetimeBolts` never decreases and `bolts >= 0`. `equippedPaint` is always unlocked (otherwise it
   reads as the default). `grantedRuns` holds at most `GrantedRunsMax` keys, and one write applies at
   most `GrantedRunsMax` grants.
7. The Studio store is used whenever `RunService:IsStudio()`. Studio without API access runs in
   `Memory` mode with exactly one warning and no errors.
8. Onboarding steps log once per player ever, in order, and only from loaded profiles.
9. Paint changes only in Dock and Debrief. The crane shows the operator's paint, and nobody else's.
10. No purchase code: no `MarketplaceService`, no `ProductCatalog`, no purchase prompt, no reward for
    inviting, no bolts for Robux.
11. The Invite button is never visible during Running, or in the first `InviteDelayAfterFailSeconds`
    of a failed run's debrief.

### Simulation tests (`tests/sim`, server agent)

Mocks to add to `mocks.luau` (globals the tests drive):

- `DataStoreService`. `GetDataStore(name)` records the name, and throws while `DATASTORE_DISABLED` is
  true (Studio without API access; the error text contains "Studio access to APIs is not allowed").
  A store keeps deep-copied values in `DATASTORES[name][key]`. `UpdateAsync(key, fn)` waits
  `DS_LATENCY` (0.1 s) with `task.wait`, runs `fn` in a coroutine and errors if it yields, then writes
  unless `fn` returned nil. Failure injection is a queue, `DS_FAIL`: `"before"` throws without writing;
  `"after"` writes, then throws (a lost reply). `GetAsync` and `SetAsync` record into `DS_CALLS`.
  `GetRequestBudgetForRequestType` returns `DS_BUDGET` (default 100).
- `AnalyticsService`. `LogOnboardingFunnelStepEvent` and `LogFunnelStepEvent` append their arguments
  (with `userId`) to `ANALYTICS`, and throw while `ANALYTICS_FAIL` is true.
- `RunService:IsStudio()` returns `IS_STUDIO` (set before Bootstrap loads). `game.JobId` is `"sim-job"`.
  `game:BindToClose(fn)` appends to `CLOSE_HANDLERS`. `HttpService:GenerateGUID()`,
  `Players:GetPlayerByUserId`. `addPlayer(name, position, userId?)` can reuse a userId for a rejoin.

Scenarios, each a named check:

- Per-pod payout: 1 delivered pays 20, 3 delivered pay 70; `debrief.earnings`, `BoltsEarned`, and the
  stored record after the save.
- A failed run keeps bolts: `OutOfTime` with 1 delivered pays 20. A 0-delivery run pays 0 and still
  counts `stats.runs`.
- Idempotent grant on a retried save: an `"after"` failure gives one grant and one stored key.
- A failed load never writes: every claim `"before"` → `NotSaving`, the stored value is unchanged,
  `unsavedBolts` shows the earnings, and a later late load merges that grant exactly once.
- Locks: a fresh foreign lock → `NotSaving` and no write; a stale one is taken; a foreign lock met at
  save → `NotSaving`; a too-new version is never written.
- Studio store name (`PlayerData.storeName` and the name the mock saw with `IS_STUDIO`); Studio
  memory mode (`DATASTORE_DISABLED`: one warning, `Memory`, grants and equip work, no error).
- Unlock thresholds at 39, 40, 120 and 240 lifetime bolts, with one `Unlocked` cue per crossing.
- Unlocks without a base: a veteran who is `NotSaving` (fresh foreign lock) gets no `Unlocked` cue for
  session-only crossings, and EquipPaint of an owned paint is Denied `Your progress did not load`; a
  late load that merges a crossing (stored 30 + 20) cues it exactly once, and one that crosses nothing
  new (stored 300 + 40) cues nothing; grants earned while `Loading` cue their unlocks when the claim lands.
- Carry: a grant whose save and release both failed is saved by a rejoin to the same server, once; a
  release whose writes committed but lost every reply does not grant twice after the rejoin.
- Close with a `NotSaving` late claim in flight: close waits for it, and the record ends with the lock
  cleared and the session's grant written.
- EquipPaint validation: unowned, wrong phase, still loading, spam inside the cooldown, a non-string,
  a too-long string, an unknown id.
- Paint in the snapshot for the operator only: equip in Dock, claim in a run → `crane.operatorPaint`;
  release → nil.
- Funnel steps log once and in order across two runs; none for a `NotSaving` profile;
  `ANALYTICS_FAIL` breaks nothing.
- Rejoin keeps bolts (the release clears the lock). BindToClose writes every loaded profile with the
  lock cleared, waits for a write in flight, and finishes within the budget.
- Every DataStore call failing never stops runs from finishing and returning to Dock. `SetAsync` is
  never called.

Studio and device checks for Milestone 3 are sections 10–13 of `docs/playtest.md`.

## Controls

| Action | Keyboard | Gamepad | Touch |
|---|---|---|---|
| Claim crane | Prompt (E) | Prompt | Prompt tap |
| Cycle target | Q / E | L1 / R1 | **Target** button |
| Hook / Drop | F | X | **Hook/Drop** button |
| Exit crane | Backspace | B | **Exit** button |
| Reset crane (stalled, nobody operating) | Hold R | Hold Y | Hold the prompt |
| Start / Run Again | Prompt or HUD button | HUD button (UI nav) | HUD button |
| Ping | Prompt at spotter post | Prompt | Prompt tap |
| Open / close the warehouse gate | Prompt (E) in the doorway | Prompt | Prompt tap |
| Finish the run (two pods saved) | Hold E at the ferry lever (1 s) | Hold the prompt button | Hold the prompt |
| Locker: pick a crane paint (Dock, Debrief) | HUD **Locker**, then **Equip** | UI navigation | Tap |
| Invite friends (Dock, Debrief) | HUD **Invite friends** | UI navigation | Tap |
