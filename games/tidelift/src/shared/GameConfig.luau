--!strict
-- GameConfig: every tuning value for TIDELIFT (Milestone 2), in one place.
-- All numbers are starting hypotheses. Record playtest-driven changes in docs/playtest.md.

local GameConfig = table.freeze({
	-- Round
	RoundSeconds = 360, -- hard server deadline for a run
	DebriefSeconds = 20, -- debrief returns to Dock after this if nobody presses Run Again
	DebriefDelayAfterDelivery = 1.5, -- let the hook retract before the debrief shows (third pod landed)
	MinPlayersToStart = 1,
	TimeWarningSeconds = 60, -- TimeWarning cue this long before the deadline

	-- Rescue (Milestone 2): three pods per run, two delivered wins
	PodsPerRun = 3, -- must equal #MapSpec.PodIds
	PodsToWin = 2, -- the ferry lever unlocks and a timeout counts as Rescued from this many delivered
	LeverCooldown = 1.0, -- per player, FerryLever prompt

	-- Crane motion (studs, studs/second, seconds)
	CarryHeightY = 25, -- world Y of the hook's bottom while carrying
	HorizontalSpeed = 24,
	HoistSpeed = 13,
	EasePadSeconds = 0.3, -- added to each horizontal move for eased start/stop
	LatchPauseSeconds = 0.25,
	DockPauseSeconds = 0.35,
	PodHeight = 4, -- pod is 5 x 5 x 4; hook bottom latches at pod top
	-- Hook working area. Covers every MapSpec target socket and stays inside the gantry frame
	-- (columns X -80 / 82, rails Z -20 / 120) with bridge and trolley clearance. Was X -20..72, Z 0..55.
	CraneFootprint = table.freeze({ MinX = -74, MaxX = 72, MinZ = -14, MaxZ = 114 }),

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

	-- Tide (Milestone 2). Water surface Y is a pure function of Snapshot.tide and server time: it stays
	-- at the previous level until a stage starts, then rises linearly over RiseSeconds. One floor floods
	-- per stage, each with 1 stud of margin either side: stage 1 pier and causeway (Y 4), stage 2
	-- training (Y 6), stage 3 warehouse floor and gate apron (Y 8). Dock and ferry (12) and the high loop
	-- (14) never flood. A Ground pod floods (cannot be hooked) once a stage starts whose waterY is at or
	-- above its latch point (socket Y + PodHeight).
	Tide = table.freeze({
		BaseWaterY = 2, -- Dock phase and the first 90 s of a run
		Stages = table.freeze({
			table.freeze({ atSeconds = 90, waterY = 5, floods = "Pier and causeway" }),
			table.freeze({ atSeconds = 180, waterY = 7, floods = "Training deck" }),
			table.freeze({ atSeconds = 270, waterY = 9, floods = "Warehouse floor" }),
		}),
		WarningSeconds = 15, -- TideWarning this long before each stage
		RiseSeconds = 8, -- linear rise from the previous level to the stage level
		DrainSeconds = 4, -- linear fall back to BaseWaterY when the crew returns to the Dock
		ResetDepth = 0.25, -- a player whose feet are more than this far below the surface is in the water
	}),

	-- Gates (Milestone 2)
	Gate = table.freeze({
		MoveSeconds = 1.0, -- Opening and Closing duration
		OpenSeconds = 12, -- after reaching Open, the server tries to close it this much later
		RetrySeconds = 1.0, -- auto-close retry interval while the doorway is occupied
		Cooldown = 0.5, -- per player, gate prompt
	}),

	-- Safety
	WaterSurfaceY = 2, -- Milestone 1 name for the base water level; equals Tide.BaseWaterY
	FallResetY = 1, -- static backstop: a root below this is in the water whatever the tide says
	FallResetSeconds = 3,
	FallCheckInterval = 0.25,

	-- Player
	WalkSpeed = 16,
})

return GameConfig
