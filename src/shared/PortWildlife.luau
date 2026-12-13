--!strict
-- Distances in studs. The dock road is clear from x=-110 to 110 at z=32.
local V = Vector3.new
local config = {
	Names = { "Aerie", "Buoy", "Brineback", "Cairn", "Frostfang", "Anubis" },
	Lives = 3,
	TrialSeconds = 30,
	-- Standing heights in studs next to a 5.2-stud player: FollowerHeight for the equipped pet (its follow
	-- offset scales with it, CompanionController), WildHeight for the Breakwater companion.
	FollowerHeight = { Aerie = 4.5, Buoy = 4, Brineback = 4, Cairn = 6.5, Frostfang = 5.5, Anubis = 5.5 },
	WildHeight = { Aerie = 5.5, Buoy = 4.5, Brineback = 4.8, Cairn = 7.5, Frostfang = 6.2, Anubis = 6.2 },
	ShoulderOffset = 2.35,
	TrailOffset = 2.6,
	HoverHeight = 1.75,
	FloorInterval = 0.09,
	FloorDepth = 9,
	WarpDistance = 14,
	FollowSpeed = 13,
	RenderDistance = 150,
	PoseStep = 1 / 30,
	ActionTime = 1.1,
	Respawn = 6,
	XPInterval = 10,
	Level2 = 30,
	Level3 = 90,
	Health = { Aerie = 110, Buoy = 125, Brineback = 150, Cairn = 135, Frostfang = 130, Anubis = 140 },
	-- [Cinematic] The wolves' reveal-card numbers: copies of Config.CompanionSkills (wildlife-smoke checks they
	-- match). WolfPounce = PounceDamage / JudgmentDamage, WolfBite = FrostFangDamage / EmpBiteDamage,
	-- WolfCall = MoonHowlRadius / PulseScanRadius.
	WolfPounce = { Frostfang = 30, Anubis = 40 },
	WolfBite = { Frostfang = 24, Anubis = 20 },
	WolfCall = { Frostfang = 40, Anubis = 60 },
	StompRadius = 17.85,
	StompDamage = 28,
	StompCooldown = 7,
	DeathRadius = 3.25,
	DeathDamage = 38,
	HornDamage = 20,
	GazeDamage = 18,
	GazeRange = 40,
	GazeCooldown = 6,
	Upgrade = 0.15,
	EffectTime = 0.22,
	CommandRange = 14,
	PoisonRadius = 5.45,
	PoisonDamage = 12,
	PoisonInterval = 1,
	LiftHeight = 9,
	LiftTime = 1.1,
	SlamDamage = 36,
	CatchRadius = 8,
	Vision = 75,
	ClimbTime = 4,
	RopeTime = 15,
	RopeFoot = V(65, 0, 23),
	RopeTop = V(65, 18, 23),
	Bite = 45,
	BiteRange = 5,
	ChargeSpeed = 34,
	ChargeRadius = 26,
	Cooldown = 8,
	Step = 1 / 15,
	Hold = 0.7,
	Reach = 10,
	ScanPeriod = 6,
	ScanDuration = 2,
	Radius = 55,
	Perch = V(-38, 2, 32),
	FlightSeconds = 20,
	RestSeconds = 7,
	Height = 32,
	Span = 45,
	Orbit = 7,
	FlapRate = 8,
	FlapAngle = 0.65,
	Stride = 0.43,
	Patrol = {
		Buoy = { origin = V(-4, 1.75, 30), range = 42, seconds = 26 },
		Brineback = { origin = V(18, 1.6, 37), range = 20, seconds = 22 },
		Cairn = { origin = V(50, 2.1, 25), range = 40, seconds = 19 },
		-- [Cinematic] The wolves walk the road ends while wild; tamed, they heel at their owner (PortWildlifeSystem).
		Frostfang = { origin = V(-78, 2.1, 25), range = 24, seconds = 21 },
		Anubis = { origin = V(84, 2.1, 38), range = 20, seconds = 24 },
	},
	Hop = 2.5,
	Hops = 12,
}
function config.level(xp: number): number
	return if xp >= config.Level3 then 3 elseif xp >= config.Level2 then 2 else 1
end
function config.cleanXP(raw: any): { [string]: number }
	local values: { [string]: number } = {}
	if typeof(raw) == "table" then
		for _, id in config.Names do
			local value = raw[id]
			if typeof(value) == "number" and value == value and math.abs(value) < math.huge then
				values[id] = math.clamp(math.floor(value), 0, config.Level3)
			end
		end
	end
	return values
end
return config
