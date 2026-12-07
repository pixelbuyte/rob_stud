# TIDELIFT — game file

Active game. Current milestone: **1 — One rescue.** Brief: `docs/ideas/tidelift/brief.md` and
`docs/ideas/tidelift/project-notes.md` (scope, tuning, crane rules). Studio-wide rules in `/CLAUDE.md`.

| Decision | Value |
|---|---|
| Pipeline | **Rojo v7** (`default.project.json`). Code and map live in Git. |
| Map source of truth | `src/shared/MapSpec.luau` (data) + `src/server/MapBuilder.luau` (builder). Never hand-edit the generated `Workspace.TideliftRuntime` folder in Studio. |
| Tuning | `src/shared/GameConfig.luau` only |
| Palette | `src/shared/Theme.luau` (crane yellow = interactable, blue = high path / UI accent, red = danger) |
| Players | 1–4, one server per crew |
| Not in M1 | Tide/flooding, warehouse, pier, high loop, multiple pods, persistence, shop, invites, matchmaking |
| Shop (later) | Draft design and ProductCatalog table in `docs/shop.md`; nothing paid before the phase gates |

## Milestone 1 scope

Safe dock, training platform + ramp, crane gantry and console, high catwalk to the ferry, ferry
landing pad, one rescue pod. Start/reset, solo assist (auto target + one-button hook/drop),
partner ping, server-validated crane commands, one-time delivery, small HUD, debrief with Run
Again. 360 s server deadline. One delivery completes the run.

## Rojo mapping

| Folder | Becomes |
|---|---|
| `src/shared` | `ReplicatedStorage.TideliftShared` (ModuleScripts) |
| `src/server` | `ServerScriptService.TideliftServer` (`Bootstrap.server.luau` is the only Script) |
| `src/client` | `StarterPlayer.StarterPlayerScripts.TideliftClient` (`Bootstrap.client.luau` is the only LocalScript) |

## Invariants (every module must hold these)

1. The server owns phase, round ID, deadline, operator, crane plan, pod state, pings, credits.
   Clients send intent only (see `Net.luau`) and render the `Snapshot`.
2. Every delayed callback (`task.delay`, plan steps, timeouts) captures `roundId` (and `planId`
   for crane steps) and does nothing if either changed.
3. Pod lifecycle `Ground → Hooked → Delivered`. Each transition is checked and applied in one
   synchronous block (no yield between check and write). Delivery counts once per pod per round.
4. One operator at a time. Two players racing for the console: the first `Triggered` handled wins.
5. Release the console on: Exit, death, character removal, leaving range (10 studs), leaving the
   game, round end. Release **during a motion** cancels it: an undelivered hooked pod returns to
   its pickup socket and the hook recovers upward. Release **while idle** keeps a hooked pod on
   the hook so a teammate can take over (role handoff). **Round end** always returns an
   undelivered hooked pod to its pickup socket (project-notes rule 4).
6. Reset crane (prompt) only works with no operator: cancels, returns a hooked pod, hook to home.
   The prompt is shown only during a run while a reset would change something, and it uses its own key (R / Y)
   so it never hides the console prompt next to it.
7. Replay gives a fresh pod, clock, operator and cleared pings.
8. All runtime geometry lives under `Workspace.TideliftRuntime`; rebuilding replaces only that.
9. Every connection made for a round or a player is disconnected when it ends.

## Module contracts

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

## Cue payloads

`Cue` is cosmetic (sound, flash, toast). State always comes from the next `Snapshot`.

| Cue | Sent to | Payload |
|---|---|---|
| `RoundStart` | all | `{ roundId }` |
| `TimeWarning` | all | `{ secondsLeft }` (`GameConfig.TimeWarningSeconds`) |
| `Claimed` | the new operator | none |
| `Latch`, `Seated` | all | `{ targetId }` |
| `Ping` | all | `{ name, targetId }` |
| `Denied` | one player | `{ reason }` (InputController also fires it locally on `state.Cue` for a blocked Hook/Drop press; no request is sent) |
| `Released` | operator (or all for a crane reset) | `{ reason }` |

## Objective text (one next action)

| State | Objective |
|---|---|
| Dock | Start rescue |
| Running, pod Ground | Hook the pod |
| Running, pod Hooked | Drop on the ferry |
| Debrief, Rescued | Rescue complete |
| Debrief, OutOfTime | Out of time |
| Debrief, Cancelled | Run cancelled |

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
