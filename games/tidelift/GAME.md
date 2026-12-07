# TIDELIFT — game file

Active game. Current milestone: **2 — Complete run.** Brief: `docs/ideas/tidelift/brief.md` and
`docs/ideas/tidelift/project-notes.md` (scope, tuning, crane rules). Studio-wide rules in `/CLAUDE.md`.

Owner decision: "Owner asked to build M2 and M3 before the full M1 playtest (2026-12-07). M1 solo Studio pass done (docs/playtest.md); two-client and device rows still pending."

| Decision | Value |
|---|---|
| Pipeline | **Rojo v7** (`default.project.json`). Code and map live in Git. |
| Map source of truth | `src/shared/MapSpec.luau` (data) + `src/server/MapBuilder.luau` (builder). Never hand-edit the generated `Workspace.TideliftRuntime` folder in Studio. |
| Tuning | `src/shared/GameConfig.luau` only |
| Palette | `src/shared/Theme.luau` (crane yellow = interactable, blue = high path / UI accent, red = danger) |
| Players | 1–4, one server per crew |
| Not in M2 | Bolts, saves, cosmetics, invites, shop, analytics, matchmaking. RoundService keeps a per-run `RunReport` (delivered pods, participants) so Milestone 3 rewards can read it. |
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
  respawn on the dock. Jumping does not clear the timer. It clears only when the player is out of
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
| `PodFlooded` | all | `{ podId, targetId }` |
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
