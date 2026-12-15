--!strict
-- Distances in studs. The dock road is clear from x=-110 to 110 at z=32.
local V = Vector3.new
local config = {
	Names = { "Aerie", "Buoy", "Brineback", "Cairn" },
	Lives = 3,
	BikeLength = 9.4,
	RecoveryHP = 25,
	RecoverySeconds = 20,
	TrialSeconds = 30,
	FollowerHeight = { Aerie = 3.4, Buoy = 3.5, Brineback = 3.2, Cairn = 4.2 },
	WildHeight = { Aerie = 3.4, Buoy = 3.5, Brineback = 3.2, Cairn = 4.2 },
	ShoulderOffset = 3.8,
	TrailOffset = 4.5,
	HoverHeight = 3.2,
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
	Health = { Aerie = 110, Buoy = 125, Brineback = 150, Cairn = 135 },
	StompRadius = 17.85,
	StompDamage = 28,
	StompCooldown = 7,
	DeathRadius = 3.25,
	DeathDamage = 38,
	HornDamage = 20,
	GazeDamage = 18,
	FrostHeal = 18,
	FrostRadius = 11,
	FrostDamage = 23,
	VoltArcRadius = 14,
	VoltArcDamage = 12,
	VoltDash = 1.5,
	VoltRadius = 8,
	VoltDamage = 28,
	WolfBurstLimit = 3,
	GazeRange = 72,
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
	WallCheck = 0.6,
	WallReach = 14,
	WallHeight = 24,
	RopeFoot = V(65, 0, 23),
	RopeTop = V(65, 18, 23),
	Bite = 45,
	BiteRange = 5,
	ChargeSpeed = 34,
	ChargeRadius = 68,
	WolfLeash = 82,
	WolfMemory = 0.65,
	WolfFollowThrough = 0.48,
	Cooldown = 4,
	Step = 1 / 15,
	Hold = 0.7,
	Reach = 10,
	ScanPeriod = 6,
	ScanDuration = 2,
	Radius = 55,
	Perch = V(-38, 2, 32),
	FlightSeconds = 20,
	Pilot = {
		Speed = 29, Climb = 17, Turn = 2.45, Radius = 1.35,
		LimitX = 145, LimitZ = 95, Ceiling = 52, Floor = 3,
		SendHz = 15, MaxHz = 30, Timeout = 0.4,
		Fov = 74, Zoom = {1, 2, 4}, Pitch = -16, LookRate = 65, Sensitivity = .22,
		Retry = .25, DiveSpeed = 82, DiveTime = 1.6, AimDot = .9, Contact = 4,
	},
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
