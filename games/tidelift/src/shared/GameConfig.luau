--!strict
-- GameConfig: every tuning value for TIDELIFT Milestone 1, in one place.
-- All numbers are starting hypotheses. Record playtest-driven changes in docs/playtest.md.

local GameConfig = table.freeze({
	-- Round
	RoundSeconds = 360, -- hard server deadline for a run
	DebriefSeconds = 20, -- debrief returns to Dock after this if nobody presses Run Again
	DebriefDelayAfterDelivery = 1.5, -- let the hook retract before the debrief shows
	MinPlayersToStart = 1,
	TimeWarningSeconds = 60, -- TimeWarning cue this long before the deadline

	-- Crane motion (studs, studs/second, seconds)
	CarryHeightY = 25, -- world Y of the hook's bottom while carrying
	HorizontalSpeed = 24,
	HoistSpeed = 13,
	EasePadSeconds = 0.3, -- added to each horizontal move for eased start/stop
	LatchPauseSeconds = 0.25,
	DockPauseSeconds = 0.35,
	PodHeight = 4, -- pod is 5 x 5 x 4; hook bottom latches at pod top
	CraneFootprint = table.freeze({ MinX = -20, MaxX = 72, MinZ = 0, MaxZ = 55 }),

	-- Console and requests
	ConsoleRange = 10, -- studs from the console anchor
	OperatorCheckInterval = 0.5,
	RequestCooldown = 0.3, -- per player, per remote
	ClaimCooldown = 1.0,
	RangeSlack = 2, -- extra studs over a prompt or console range, for server-side position lag
	SnapshotRequestCooldown = 1, -- per player, RequestSnapshot remote

	-- Pings
	PingSeconds = 5, -- marker and label stay this long (brief: 5 s)
	PingCooldown = 1.5,

	-- Safety
	WaterSurfaceY = 2, -- top of the visible water plane
	FallResetY = 1, -- below this a player counts as in the water
	FallResetSeconds = 3,
	FallCheckInterval = 0.25,

	-- Player
	WalkSpeed = 16,
})

return GameConfig
