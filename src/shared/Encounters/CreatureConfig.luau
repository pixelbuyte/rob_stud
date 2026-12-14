--!strict
-- [Creatures] Ashwater creature tuning: Cinder Orchid, Choir Moss, Cloister Husk.
-- Read by Systems/CinderOrchidSystem, Systems/ChoirMossSystem, Systems/CloisterHuskSystem (server) and
-- Controllers/CreatureFxController (client). Spec and test steps: docs/blackline/CREATURES.md.
-- Seconds, studs and hit points. The server owns every timer and every hit; clients only draw.

local CreatureConfig = {}

-- Remote "CreatureFx" kinds (server -> clients). Listed once so both sides agree.
CreatureConfig.Fx = {
	OrchidMark = "OrchidMark", -- (model, { Vector3 } centres, radius, warnSeconds)
	OrchidFire = "OrchidFire", -- (model, { Vector3 } centres, radius, travelSeconds)
	MossSwell = "MossSwell", -- (model, seconds)
	MossCloud = "MossCloud", -- (model, centre: Vector3, radius, spreadSeconds, holdSeconds)
	StalkBreak = "StalkBreak", -- (stalk: BasePart)
	HuskSlam = "HuskSlam", -- (model, from: Vector3, to: Vector3, width, travelSeconds)
	HuskCrumble = "HuskCrumble", -- (model)
}

CreatureConfig.Orchid = {
	Enabled = true,
	VisualKit = "cinder_orchid", -- ServerStorage.CrosswireCreatures.cinder_orchid replaces the placeholder
	DisplayName = "Cinder Orchid",
	DamageSourceId = "cinder_orchid", -- kill feed name (registered in Config.Hazards.KillerNames at init)
	-- Cycle: Charge (cups glow) -> Mark (three circles painted, MarkSeconds to step out) -> Fire (embers land).
	ChargeSeconds = 0.45,
	MarkSeconds = 1.1, -- about 1 s to read and leave a circle
	TravelSeconds = 0.35, -- ember flight (client art); damage lands at the end of it
	CycleCooldown = 4.5, -- seconds between volleys while someone is on the ledge
	FirstVolleyDelay = 1.2, -- after the ledge goes from empty to occupied
	Circles = 3,
	Radius = 5, -- impact circle radius
	SafeGap = 4, -- minimum clear floor between two circles' edges (the obvious safe gap)
	MaxCircleRange = 70, -- circles never land further than this from the orchid
	HitHeight = 8, -- a circle hits from floor-1 to floor+HitHeight
	Damage = 22, -- moderate, per ember circle
	BurnTicks = 3, -- short burn after an ember hit
	BurnTick = 0.5,
	BurnDamage = 4,
	TickSeconds = 0.25, -- occupancy poll
}

CreatureConfig.Moss = {
	Enabled = true,
	VisualKit = "choir_moss",
	DisplayName = "Choir Moss",
	DamageSourceId = "choir_moss",
	-- Cycle while someone is in the chamber: Swell (song rises, ground ring) -> Cloud spreads -> holds -> fades.
	CloudInterval = 9, -- seconds from one cloud's end to the next swell
	FirstCloudDelay = 2.5,
	SwellSeconds = 1.3,
	SpreadSeconds = 1.6,
	CloudSeconds = 5, -- the cloud holds at full size this long
	BaseRadius = 24,
	MinRadius = 8,
	ShrinkPerStalk = 0.25, -- each broken stalk shrinks the NEXT cloud's radius by this share of BaseRadius
	ExitClearance = 5, -- the cloud edge always stops this far short of Exit1 / Exit2
	CloudHeight = 12, -- slows from floor-3 to floor+CloudHeight
	SlowFactor = 0.6, -- walk speed x0.6 inside the cloud (40% slow)
	SlowRefresh = 0.6, -- slow is re-applied each tick for this many seconds, so it ends just after you leave
	SlowTick = 0.2,
	CloudDamage = 0, -- no damage (set > 0 for a tiny tick)
	StalkHealth = 60, -- one shot of most rifles breaks a stalk in 2-3 hits; a melee hit usually breaks it
	StalkRegrowSeconds = 25,
	StalkShotRate = 0.08, -- per shooter: hits closer together than this are ignored
}

CreatureConfig.Husk = {
	Enabled = true,
	VisualKit = "cloister_husk", -- ServerStorage.CrosswireCreatures.cloister_husk replaces the placeholder
	DisplayName = "Cloister Husk",
	DamageSourceId = "cloister_husk",
	-- Health: BaseHealth + PerExtraPlayer for each deployed human after the first, capped at MaxHealth.
	BaseHealth = 1800,
	PerExtraPlayer = 350,
	MaxHealth = 4200,
	BodyDamageScale = 0.5, -- stone body: half damage
	WeakPointScale = 2.5, -- chest crack while it recovers after a slam
	ArmoredChestScale = 0.5, -- chest outside the recovery window behaves like the body
	-- STONE SERMON: Rear (clear windup, line painted) -> Slam (shockwave runs along SlamLine) -> Recover (chest glows).
	FirstSlamDelay = 2,
	RearSeconds = 1.5,
	SlamTravelSeconds = 0.55, -- the shockwave front runs the length of SlamLine in this time
	SlamDamage = 65, -- big damage, on the line only
	SlamHitHeight = 6, -- jumping high enough over the wave clears it
	SlamWidthPad = 0.5, -- added to half the SlamLine width
	RecoverSeconds = 2.8, -- weak point open
	Cooldown = 1.8, -- idle after recovering before the next rear
	TickSeconds = 0.25, -- (no per-shooter hit limit: WeaponSystem already limits fire rate, and pellets land together)
	CrumbleSeconds = 3, -- crumble animation; the husk then stays down until next round
}

return CreatureConfig
