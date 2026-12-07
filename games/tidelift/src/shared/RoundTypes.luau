--!strict
-- RoundTypes: shared type contracts for replicated state. The server builds a Snapshot and sends it
-- whole on every change; clients only render it. Nothing here grants anything.
-- Milestone 2: three pods, two layouts, tide stages, gates, ferry lever. Milestone 3: bolts, saves, crane
-- paints. Field rules in GAME.md ("Milestone 2 contracts", "Milestone 3 contracts").

export type Phase = "Dock" | "Running" | "Debrief"

export type PodState = "Ground" | "Hooked" | "Delivered"

export type DebriefResult = "Rescued" | "OutOfTime" | "Cancelled"

export type GateState = "Closed" | "Opening" | "Open" | "Closing"

export type SegmentKind = "Raise" | "Travel" | "Lower" | "Latch" | "Release" | "Recover"

-- One leg of hook motion. Positions are the logical hook point (bottom centre of the hook).
-- t0 is in server time (workspace:GetServerTimeNow()).
export type Segment = {
	kind: SegmentKind,
	from: Vector3,
	to: Vector3,
	t0: number,
	duration: number,
	carrying: boolean, -- true while a pod hangs from the hook during this leg
}

export type CraneSnapshot = {
	operatorUserId: number?, -- nil when nobody holds the console
	operatorName: string?,
	loaded: boolean, -- a pod is latched to the hook
	hookedPodId: string?, -- pod the running hook plan will latch (set when the plan starts) or the pod on the hook
	busy: boolean, -- a motion plan is running; new commands are rejected
	plan: { Segment }, -- the current plan; empty when idle
	restPosition: Vector3, -- hook point when the plan is finished (or now, if idle)
	planId: number, -- increments on every new plan or cancel
	validTargets: { string }, -- target ids the primary action accepts right now, in MapSpec.Targets order
	operatorPaint: string?, -- Milestone 3: the operator's equipped GameConfig.Paints id; nil when nobody operates
}

export type PodSnapshot = {
	id: string, -- "Pod1" | "Pod2" | "Pod3"
	state: PodState,
	targetId: string, -- socket it rests on (pickup socket while Ground/Hooked, drop socket once Delivered)
	pickupTargetId: string, -- this run's start socket; a released or returned pod goes back here
	flooded: boolean, -- Ground only: the tide covered its latch point; it cannot be hooked this run
	floodStage: number?, -- tide stage that floods this pod's pickup socket (nil = never this run)
}

export type PingSnapshot = {
	userId: number,
	name: string,
	targetId: string,
	expiresAt: number, -- server time
}

-- Water surface Y at server time t (the same formula on server and client):
--   if t <= riseStartedAt or riseSeconds <= 0 then (t <= riseStartedAt ? fromY : toY)
--   elseif t >= riseStartedAt + riseSeconds then toY
--   else fromY + (toY - fromY) * (t - riseStartedAt) / riseSeconds
export type TideSnapshot = {
	stage: number, -- 0 = base water; 1..stageCount = flood stages started this run
	stageCount: number, -- #GameConfig.Tide.Stages (3)
	fromY: number, -- surface Y before the current (or last) level change
	toY: number, -- surface Y after it
	riseStartedAt: number, -- server time the change began
	riseSeconds: number, -- duration of the change (RiseSeconds, DrainSeconds, or 0)
	nextStageAt: number?, -- server time the next stage starts (Running with a stage left, else nil)
	nextWaterY: number?, -- that stage's level
	nextFloods: string?, -- that stage's GameConfig.Tide.Stages[i].floods text, e.g. "Pier and causeway"
	warning: boolean, -- true from nextStageAt - WarningSeconds until nextStageAt
}

-- Gate panel pose at server time t: Closed -> closed; Open -> open; Opening / Closing -> linear from the
-- start pose to the end pose over [t0, t0 + duration]. Collision is server-side and only changes on
-- reaching Closed (on) or Open (off).
export type GateSnapshot = {
	id: string, -- MapSpec.Gates[i].id
	state: GateState,
	t0: number, -- server time the current state began
	duration: number, -- seconds for Opening / Closing; 0 for Closed / Open
	locked: boolean, -- held open by the tide for the rest of the run (prompt hidden)
}

export type RescueSnapshot = {
	delivered: number, -- pods Delivered this run
	needed: number, -- GameConfig.PodsToWin (2)
	total: number, -- GameConfig.PodsPerRun (3)
	hookable: number, -- Ground pods that are not flooded
	canFinish: boolean, -- Running, delivered >= needed and the crane is not loaded: the ferry lever works
}

export type Credit = {
	name: string,
	text: string, -- e.g. "Landed 2 pods", "Opened the gate"
}

-- What a credit counts. RoundService turns counts into Credit.text (table in GAME.md).
export type CreditKey = "Hooked" | "Landed" | "CalledPickup" | "CalledLanding" | "OpenedGate" | "PulledLever"

-- Milestone 3: bolts, saves and crane paints -----------------------------------------------------------

-- Save status of one player's profile (GAME.md "Load, save and lock state machine").
--   Loading:   the profile is being claimed and read on join; nothing has been written for this player.
--   Ready:     loaded, and this server holds the session lock; grants and changes are saved.
--   Retrying:  loaded, but the last save failed on every attempt; unsaved grants are kept and retried.
--   NotSaving: the load failed, the stored profile is newer than this server, or another server took the
--              lock. This server never writes the profile; bolts earned now are kept in memory only.
--   Memory:    Studio without DataStore access: everything works in memory and nothing is saved.
export type SaveState = "Loading" | "Ready" | "Retrying" | "NotSaving" | "Memory"

-- One player's bolts, paints and save status. The Snapshot carries one per player in the server; each
-- client reads the entry with its own userId.
export type PlayerProgress = {
	userId: number,
	saveState: SaveState,
	bolts: number, -- balance shown in the HUD; includes unsavedBolts
	lifetimeBolts: number, -- never decreases; drives the paint unlocks; includes unsavedBolts
	unsavedBolts: number, -- earned but not yet confirmed by a save (every bolt this session while Loading / NotSaving)
	-- false while Loading, or NotSaving after a failed or refused load: bolts and unlocks then count this session
	-- only, and the saved record may hold more
	baseLoaded: boolean,
	equippedPaint: string, -- a GameConfig.Paints id the player has unlocked
	unlockedPaints: { string }, -- unlocked ids in GameConfig.Paints order; the default paint is always first
	nextPaintId: string?, -- the next paint to unlock; nil once every paint is unlocked
	nextUnlockAt: number?, -- its lifetimeBolts threshold
}

-- What one participant earned for the run that just finished (Debrief.earnings).
export type BoltEarning = {
	userId: number,
	name: string, -- DisplayName at the grant
	bolts: number, -- earned this run (0 when no pod was delivered)
	total: number, -- the player's bolts right after the grant (PlayerProgress.bolts)
	saveState: SaveState, -- at the grant; Loading / NotSaving means `total` counts this session only
}

-- Server-only, not replicated. One run's grant for one player; applied to a profile at most once per runKey.
export type RunGrant = {
	runKey: string, -- "<sessionId>:<roundId>" (Rewards.runKey)
	roundId: number,
	bolts: number,
	pods: number, -- pods delivered in the run (crew total)
	rescued: boolean, -- the run ended Rescued
}

-- Server-only, not replicated. The session lock written into a saved profile.
export type SessionLock = {
	jobId: string, -- PlayerData session id of the holding server (game.JobId; a GUID in Studio)
	at: number, -- os.time() of the holder's last claim or save
}

-- Server-only, not replicated. The saved DataStore record, schema version 1 (GAME.md "Saved data").
export type ProfileData = {
	version: number, -- GameConfig.Save.SchemaVersion when written
	bolts: number, -- integer >= 0
	lifetimeBolts: number, -- integer >= bolts: every bolt ever earned; never decreases
	equippedPaint: string, -- GameConfig.Paints id; read as DefaultPaint when unknown or not unlocked
	grantedRuns: { string }, -- run keys already granted, oldest first, at most GameConfig.Save.GrantedRunsMax
	funnel: { onboardingStep: number }, -- highest onboarding funnel step logged for this player (0..5)
	stats: { runs: number, rescues: number, pods: number },
	lock: SessionLock?, -- nil when no server holds the profile
	updatedAt: number, -- os.time() of the last write
}

export type Debrief = {
	result: DebriefResult,
	delivered: number,
	total: number,
	needed: number,
	layoutId: string,
	durationSeconds: number,
	credits: { Credit },
	endedAt: number, -- Milestone 3: server time the run finished (the invite delay after a failed run counts from here)
	earnings: { BoltEarning }, -- Milestone 3: one per paid participant, sorted by userId; empty when nobody was paid
}

-- Server-only record of one finished run, kept for Milestone 3 rewards. Not replicated.
export type RunReport = {
	roundId: number,
	layoutId: string,
	result: DebriefResult,
	delivered: number,
	total: number,
	deliveredPodIds: { string },
	deliveredBy: { [string]: number }, -- pod id -> operator userId at the delivery commit (0 = none)
	participants: { number }, -- userIds still in the run when it finished
	leftEarly: { number }, -- userIds who were in the run but left before it finished
	startedAt: number, -- server time
	endedAt: number,
}

export type Snapshot = {
	serverTime: number, -- when the snapshot was built
	roundId: number,
	phase: Phase,
	deadline: number?, -- server time the run ends (Running only)
	startedAt: number?,
	debriefEndsAt: number?, -- server time the debrief returns to Dock
	participants: { number }, -- userIds in the current run
	objective: string, -- the one next action, e.g. "Hook a pod"
	layoutId: string, -- next run's layout in Dock, the current one in Running and Debrief
	layoutLabel: string, -- e.g. "Pier run"
	rescue: RescueSnapshot,
	tide: TideSnapshot,
	gates: { GateSnapshot },
	crane: CraneSnapshot,
	pods: { PodSnapshot }, -- every pod, in MapSpec.PodIds order
	pings: { PingSnapshot },
	debrief: Debrief?,
	progress: { PlayerProgress }, -- Milestone 3: one per player in the server with a session, sorted by userId
}

-- Server-to-client one-shot cues for sound, light and toasts. Purely cosmetic.
export type CueName =
	"Latch"
	| "Seated"
	| "Denied"
	| "Claimed"
	| "Released"
	| "Ping"
	| "RoundStart"
	| "TimeWarning"
	| "TideWarning"
	| "TideRise"
	| "PodFlooded"
	| "GateMoved"
	| "TwoSaved"
	| "LeverPulled"
	| "BoltsEarned" -- Milestone 3
	| "Unlocked" -- Milestone 3
	| "PaintEquipped" -- Milestone 3

return {}
