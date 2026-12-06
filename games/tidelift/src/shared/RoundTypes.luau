--!strict
-- RoundTypes: shared type contracts for replicated state. The server builds a Snapshot and sends it
-- whole on every change; clients only render it. Nothing here grants anything.

export type Phase = "Dock" | "Running" | "Debrief"

export type PodState = "Ground" | "Hooked" | "Delivered"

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
	busy: boolean, -- a motion plan is running; new commands are rejected
	plan: { Segment }, -- the current plan; empty when idle
	restPosition: Vector3, -- hook point when the plan is finished (or now, if idle)
	planId: number, -- increments on every new plan or cancel
	validTargets: { string }, -- target ids the primary action accepts right now
}

export type PodSnapshot = {
	id: string,
	state: PodState,
	targetId: string, -- socket it rests on (pickup socket while Ground/Hooked, drop socket once Delivered)
}

export type PingSnapshot = {
	userId: number,
	name: string,
	targetId: string,
	expiresAt: number, -- server time
}

export type Credit = {
	name: string,
	text: string, -- e.g. "Hooked the pod", "Called the landing"
}

export type Debrief = {
	result: "Rescued" | "OutOfTime" | "Cancelled",
	delivered: number,
	total: number,
	durationSeconds: number,
	credits: { Credit },
}

export type Snapshot = {
	serverTime: number, -- when the snapshot was built
	roundId: number,
	phase: Phase,
	deadline: number?, -- server time the run ends (Running only)
	startedAt: number?,
	debriefEndsAt: number?, -- server time the debrief returns to Dock
	participants: { number }, -- userIds in the current run
	objective: string, -- the one next action, e.g. "Hook the pod"
	crane: CraneSnapshot,
	pods: { PodSnapshot },
	pings: { PingSnapshot },
	debrief: Debrief?,
}

-- Server-to-client one-shot cues for sound and light. Purely cosmetic.
export type CueName = "Latch" | "Seated" | "Denied" | "Claimed" | "Released" | "Ping" | "RoundStart" | "TimeWarning"

return {}
