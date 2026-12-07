--!strict
-- GameConfig: every tuning value for TIDELIFT (Milestones 1-3), in one place.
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

	-- Bolts (Milestone 3). Paid at run end to every participant still in the server, on every result:
	-- BoltsPerPod per delivered pod, plus BoltsAllPodsBonus when every pod was delivered (3 * 20 + 10 = 70).
	-- Bolts buy nothing in Milestone 3; lifetime bolts unlock the free crane paints below.
	BoltsPerPod = 20,
	BoltsAllPodsBonus = 10,

	-- Crane paints (Milestone 3): free unlocks by lifetime bolts, in unlock order. The first entry is the
	-- default every player owns. `themeKey` names the Theme colour for the bridge and trolley while that
	-- player operates; the hook always stays CraneYellow. Ids follow docs/shop.md section 7.
	DefaultPaint = "paint_crane_yellow",
	Paints = table.freeze({
		table.freeze({ id = "paint_crane_yellow", label = "Crane Yellow", unlockAt = 0, themeKey = "CraneYellow" }),
		table.freeze({
			id = "paint_harbour_blue",
			label = "Harbour Blue",
			unlockAt = 40,
			themeKey = "PaintHarbourBlue",
		}),
		table.freeze({ id = "paint_rust_red", label = "Rust Red", unlockAt = 120, themeKey = "PaintRustRed" }),
		table.freeze({ id = "paint_storm_grey", label = "Storm Grey", unlockAt = 240, themeKey = "PaintStormGrey" }),
	}),
	EquipCooldown = 0.5, -- per player, EquipPaint remote
	-- The client waits this much longer than EquipCooldown between EquipPaint sends: the server measures the gap
	-- on arrival, and network jitter can bring two sends closer together than they left.
	EquipClientMargin = 0.15,
	MaxPaintIdLength = 40, -- EquipPaint drops longer strings without a reply

	-- Friend invites (Milestone 3). The Invite friends button shows in Dock and Debrief only, and not until
	-- this long after a failed run (OutOfTime / Cancelled) ends. Inviting never earns anything.
	InviteDelayAfterFailSeconds = 5,

	-- Saves (Milestone 3). One DataStore key per player, written only with UpdateAsync. State machine,
	-- schema and session lock rules are in GAME.md ("Milestone 3 contracts").
	Save = table.freeze({
		StoreName = "TideliftPlayerData_v1",
		StudioStoreName = "TideliftPlayerData_Studio_v1", -- used whenever RunService:IsStudio()
		KeyPrefix = "player_", -- key = KeyPrefix .. userId
		SchemaVersion = 1,
		LoadAttempts = 3, -- claims on join before the profile counts as not loaded (NotSaving)
		SaveAttempts = 3, -- UpdateAsync attempts per save
		RetryBaseSeconds = 1, -- wait before the next attempt: 1, 2, 4, ... (doubling)
		RetryMaxSeconds = 8, -- cap on that wait
		LateLoadAttempts = 5, -- after a failed load (lock held or call failed): one claim every LateLoadSeconds
		LateLoadSeconds = 30, -- 5 * 30 s outlasts LockStaleSeconds, so a dead server's lock is taken in time
		AutosaveSeconds = 60, -- a loaded profile writes at least this often (each write refreshes the lock)
		AutosaveCheckSeconds = 5, -- autosave loop tick
		RetrySaveSeconds = 15, -- a Retrying profile tries again this soon
		MinSaveGapSeconds = 6, -- never start two writes to one key closer than this (per-key write limit)
		MinAutosaveBudget = 10, -- skip an autosave tick while the UpdateAsync request budget is below this
		LockStaleSeconds = 150, -- a lock not refreshed for this long is a dead server's and may be taken
		GrantedRunsMax = 20, -- run keys kept for grant dedupe (oldest dropped); also the most grants per write
		CloseBudgetSeconds = 25, -- game:BindToClose waits at most this long for final saves (Roblox allows 30)
		StudioCloseBudgetSeconds = 5, -- the same wait in Studio, so stopping a playtest stays quick
	}),

	-- Analytics (Milestone 3). Names are part of the analytics contract in GAME.md; renaming one starts a new
	-- funnel in the Creator Dashboard, so change them only together with GAME.md.
	Analytics = table.freeze({
		OnboardingSteps = table.freeze({ "Joined", "RunStarted", "FirstHook", "FirstDelivery", "FirstDebrief" }),
		RunFunnelName = "RunFlow",
		RunSteps = table.freeze({ "Start", "Latch", "Delivery", "Debrief" }),
	}),
})

return GameConfig
