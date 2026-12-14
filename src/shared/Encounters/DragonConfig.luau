--!strict
-- [DragonV2] Dragon encounter tuning: the wild fight, the claim, the ride and its six skills, and the two
-- looks (Monastery "default" stone Roof Gnawer, Ashwater "basalt" Ash Dragon). Written by the server lane
-- (RoofGnawerSystem + src/server/Systems/Dragon/*), read by RoofGnawerController. Spec, numbers and Studio
-- test steps: docs/blackline/DRAGON_V2.md. Units: seconds, studs, studs/s, hit points, degrees.
--
-- Contract notes for the client (never rename these keys or ids):
--   * Wild move ids: "pounce" | "tail" | "spit" | "shove" | "snatch".
--     Rider skill ids: "breath" | "bomb" | "dive" | "burst" | "dash" | "sight".
--   * Every move / skill has displayName, windup (seconds of warning before it hits), cooldown (seconds,
--     counted from the END of the move: windup + active / flight), and damage where it hurts.
--   * Telegraph `angle` is the FULL angle in degrees: a fan with angle 110 spans 55 degrees either side of
--     `dir`. Telegraph `radius` is horizontal (studs). "path" / "line" telegraphs run from `center` to `to`
--     with `width`.
--   * DragonAction("Skill", skillId, aim): aim is optional. A world point (where the crosshair hits) or a
--     unit direction (magnitude 0.5 .. 1.5). The server validates and clamps both. "Flame" is accepted as
--     an alias of Skill "breath" (old clients).
--   * Model attributes Ready_<skillId>, RecoveryUntil, ExposedUntil, ClaimEndsAt, ClaimHoldEndsAt,
--     RideEndsAt and character ScannedUntil are server times (workspace:GetServerTimeNow()). A Ready_ time at
--     or before now means ready.
--   * Health / MaxHealth on the model are the wild pool while it fights and the mounted pool while it is
--     ridden (attribute Mounted = true). The rider takes no damage while mounted: every hit on the rider
--     lands on the dragon's mounted pool instead.

local Config = require(script.Parent.Parent.Config)

local RG = Config.RoofGnawer

export type Variant = {
	displayName: string,
	visualKit: string, -- ServerStorage.CrosswireCreatures.<visualKit> replaces the placeholder visuals
	-- Length (studs, along Z) the imported kit is scaled to (Model:ScaleTo). nil = keep the imported size.
	kitLength: number?,
	damageSourceId: string, -- wild damage (Config.Hazards.KillerNames key, kill feed name)
	clawSnatch: boolean, -- default for "spawn here" tests; arenas set the folder attribute ClawSnatch
	-- Body inset share (0..1) of the variant's home arena, used when its AirspaceZone / CourtyardZone carry
	-- no BodyInset attribute (a baked Monastery copy): see DragonConfig.zoneInset.
	bodyInset: number,
	bodyColor: Color3,
	bellyColor: Color3,
	accentColor: Color3, -- spine ridge, jaw, claws, tail barb
	wingColor: Color3, -- wing bones
	membraneColor: Color3,
	eyeColor: Color3,
	seamColor: Color3?, -- glowing ember seams (basalt)
	hornColor: Color3?,
	throatColor: Color3, -- the glowing throat while it is exposed
	telegraphColor: Color3, -- wild telegraphs on the floor
	material: Enum.Material,
	-- Aggression (wild fight only): multipliers on move cooldowns, the pause between moves and move damage.
	cooldownScale: number,
	idleScale: number,
	damageScale: number,
}

local DragonConfig = {}

-- HP arithmetic, from the real rifle (AR-47 Vandal = Registry.BotWeapon and the starter primary):
--   21 damage per bullet (no falloff inside 90 studs), 600 rpm = 10 shots/s, 64-round magazine
--   (Config.Ammo.MagazineSize overrides every firearm), 2.1 s reload.
--   One rifle firing nonstop for 10 s: 64 shots (t = 0.0 .. 6.3), reload (6.4 .. 8.5), 15 shots
--   (8.5 .. 9.9) = 79 shots x 21 = 1659 damage.
--   Wild:    two rifles (the /cwdragon bench) deal 2 x 1659 = 3318 in 10 s.
--            HP that leaves 15% after that = 3318 / 0.85 = 3903 -> 3900.
--   Mounted: "survives about 10 s of 2-3 players firing nonstop": 2.5 rifles = 4148 in 10 s;
--            4148 / 0.85 = 4880 -> 4900 (3 rifles nonstop empty it in 9.9 s, 2 rifles in 14.8 s).
-- /cwdragon bench [mounted] measures the real numbers in Studio; tune these two values from its output.
DragonConfig.Wild = {
	MaxHealth = 3900,
	ExposedDamageMultiplier = 2, -- every hit while the glowing throat is open (after each major attack)
	ExposedSeconds = 2.6,
	ThroatMultiplier = 1.5, -- extra on the HitboxThroat part while exposed (2 x 1.5 = x3 on the throat)
	PerchDamageScale = 0.5, -- on the perch / crouched on the wall (hard to hit)
	AirDamageScale = 0.75, -- flying or hovering
	FirstMoveDelay = 1.5, -- after combat goes live / it arrives
	IdleSeconds = 1.3, -- tracking the target between moves
	TurnRate = 170, -- degrees per second while it tracks a target
	FacingSeconds = 0.25, -- quick turn toward the target before a frontal move locks its telegraph
	TargetRecentSeconds = 6, -- "highest recent damage" window used to pick targets
	RecentDamageBias = 0.65, -- chance to go after the top recent damager instead of the nearest target
	MaxGroundMoves = 2, -- ground moves in a row before it takes off again
	FlySpeed = 40, -- repositioning between perch, flight points and the floor
	ArriveSeconds = 2.5, -- Entrance -> Perch at round start (when the arena has an Entrance)
	DepartSeconds = 2.5,
	DefeatFlightSeconds = 1.8, -- to RestSpot after defeat (longer when it has to route around walls)
	FightBelow = 4, -- targets: inside CourtyardZone, plus this far below it
	FightAbove = 16, -- and this far above it
	HitHeight = 6, -- a root more than this above / below an impact centre (+3) is not hit
	Moves = {
		pounce = {
			displayName = "Perch Pounce",
			windup = 1.3, -- crouch: the landing circle is marked (and locked) for this long
			flight = 0.65,
			arcHeight = 10,
			radius = 9,
			damage = 35,
			skidDistance = 5,
			skidSeconds = 0.35,
			recover = 2.2,
			cooldown = 4.5,
			major = true,
			weight = 3,
		},
		tail = {
			displayName = "Tail Sweep",
			windup = 1.0, -- twist to one side; the arc behind it is marked
			active = 0.45,
			radius = 16,
			angle = 200, -- full arc behind the dragon
			damage = 28,
			push = 8,
			recover = 1.6,
			cooldown = 5.5,
			major = true,
			weight = 4,
		},
		spit = {
			displayName = "Ember Spit",
			windup = 1.1, -- puff cheeks; three separate circles are marked
			flight = 1.25, -- each ember (slow)
			count = 3,
			radius = 5.5,
			gap = 4, -- at least this much clear floor between two circles
			stagger = 0.18, -- between the three embers
			damage = 24,
			range = 85,
			recover = 1.5,
			cooldown = 6.5,
			major = true,
			weight = 3,
		},
		shove = {
			displayName = "Wing Shove",
			windup = 0.8, -- both wings lift; a short fan in front is marked
			active = 0.2,
			radius = 14,
			angle = 110, -- full fan angle
			damage = 10,
			push = 14, -- studs; capped short of edges, lava, water and walls
			pushSeconds = 0.3,
			recover = 0.9,
			cooldown = 4,
			major = false,
			weight = 3,
		},
		snatch = {
			displayName = "Claw Snatch",
			windup = 1.3, -- swoop path + grab circle marked, locked once shown
			swoop = 0.75,
			grabRadius = 4.5,
			carry = 2.6, -- seconds in the claws (2 .. 3)
			carryHeight = 14, -- above the grab floor
			dropDamage = 15,
			dropRing = 6, -- dropped this far from a living teammate (on safe floor they can see)
			range = 90,
			recover = 2.0,
			cooldown = 13,
			major = true,
			weight = 2.5,
		},
	},
}

DragonConfig.Mounted = {
	MaxHealth = 4900, -- see the HP arithmetic above
	RideSeconds = 30, -- from the mount
	LandingWarnSeconds = 5, -- last seconds: "Landing soon", autopilot to the LandingPad
	SharedRecovery = 1.6, -- after any offensive skill ends, no other offensive skill for this long
	CrashLandSeconds = 2.5, -- mounted HP 0: autopilot to the pad (or nearest safe floor) within this
	Skills = {
		breath = {
			displayName = "Dragon Breath",
			offensive = true,
			windup = 0.7, -- roar + bright throat charge
			active = 1.8, -- sustained cone; the rider sweeps it across the lane by turning
			tick = 0.2,
			damage = 9, -- per tick per enemy in the cone with no cover between
			range = 34,
			angle = 44, -- full cone angle
			pitch = 24, -- degrees below the nose when no aim is given
			maxPitchDown = 70,
			maxPitchUp = 10,
			cooldown = 8,
			sourceId = "dragon_breath",
		},
		bomb = {
			displayName = "Fire Bomb",
			offensive = true,
			windup = 0.45, -- the landing point is marked from the start of the windup
			flight = 1.1,
			range = 75,
			radius = 9,
			damage = 48, -- centre
			damageEdge = 22, -- edge of the radius
			burnRadius = 6.5,
			burnSeconds = 3.5,
			burnTick = 0.5,
			burnDamage = 6,
			cooldown = 6,
			sourceId = "dragon_bomb",
			burnSourceId = "dragon_burn",
		},
		dive = {
			displayName = "Dive Strike",
			offensive = true,
			windup = 0.9, -- landing circle + flight path shown
			active = 0.7,
			range = 60,
			radius = 10,
			damage = 55,
			pathWidth = 7,
			cooldown = 11,
			sourceId = "dragon_dive",
		},
		burst = {
			displayName = "Wing Burst",
			offensive = true,
			windup = 0.4, -- fan marked under and ahead of the dragon
			active = 0.3,
			radius = 20,
			angle = 120, -- full fan angle
			reachBelow = 18, -- enemies this far below the dragon's pivot still count
			reachAbove = 6,
			damage = 16,
			push = 16, -- studs; capped short of edges, lava, water and walls
			pushSeconds = 0.32,
			cooldown = 7,
			sourceId = "dragon_burst",
		},
		dash = {
			displayName = "Dash",
			offensive = false,
			windup = 0,
			active = 0.35,
			distance = 26, -- stops short of solid geometry and the airspace edge; no collision damage
			cooldown = 3.5,
		},
		sight = {
			displayName = "Dragon Sight",
			offensive = false,
			windup = 0.3,
			active = 4, -- scan
			tick = 0.25,
			range = 130,
			pingSeconds = 1.5, -- how long a last-known ping stays on the rider's screen
			scannedLinger = 2, -- ScannedUntil = scan end + this
			cooldown = 0,
			oncePerRide = true,
		},
	},
}

DragonConfig.Claim = {
	WindowSeconds = 8, -- after defeat, for the team with the most validated damage (tie: final hit)
	HoldSeconds = 3, -- "Claim Dragon" hold at the saddle; any damage to the holder interrupts it
	Distance = 12, -- claimant root to the saddle when the hold starts
	BreakDistance = 16, -- the hold breaks past this
	-- Client: send DragonAction("Claim") when the hold begins and ("ClaimCancel") when it is released early.
	-- The server times the hold (ClaimHolderId / ClaimHoldEndsAt) and mounts the holder when it completes.
}

-- Flight numbers the client predicts with (mirrors Config.RoofGnawer, the single source).
DragonConfig.Flight = {
	Speed = RG.Speed,
	VerticalSpeed = RG.VerticalSpeed,
	Accel = RG.Accel,
	TurnRate = RG.TurnRate,
	BodyRadius = RG.BodyRadius,
	BodyHeight = RG.BodyHeight,
	AirspaceMargin = RG.AirspaceMargin,
	ControlRate = RG.ControlRate,
	ActionRate = RG.ActionRate,
	AutopilotHover = RG.AutopilotHover,
	-- Offsets from the model pivot (ground point under the belly, facing -Z).
	MouthOffset = Vector3.new(0, 6.2, -8.6),
	ThroatOffset = Vector3.new(0, 5.3, -5.2),
	ClawOffset = Vector3.new(0, -1.4, -2.4), -- where a snatched character's root hangs
}

-- Body size. RoofGnawerModel.build writes model attributes:
--   BodyLength  Z extent of the visual (the imported kit after kitLength scaling, else PlaceholderLength)
--   SizeFactor  clamp(BodyLength / PlaceholderLength, MinFactor, MaxFactor): multiplies the claim distances.
--               Reach-based wild radii (pounce, tail, shove and their pick ranges)
--               grow additively instead (DragonConfig.reach). Damage is never scaled.
--   MouthOffset pivot-local snout point (breath / spit / roar origin on server and client)
--   BodyRadius, BodyCenterY  imported kit only: the flight wall-check sphere (DragonConfig.bodySphere)
DragonConfig.Size = {
	PlaceholderLength = 20, -- placeholder snout tip (z -8.75) to tail barb (z +11.6)
	MinFactor = 1, -- never below the tuned numbers (an 18-stud Roof Gnawer keeps them)
	MaxFactor = 1.8,
	SeatAboveSpine = 2, -- imported kit: seat centre this far above the tripo::Spine_1 bone on a body of...
	SeatReferenceLength = 18, -- ...this length; scaled with the body length (34-stud Ash Dragon: 3.8)
	MaxBodyRadius = 8, -- imported kit: cap on the flight wall-check sphere radius
	-- Body inset (opt-in per arena): an AirspaceZone / CourtyardZone with a numeric BodyInset attribute
	-- (0..1) keeps the ridden pivot / pounce landing that share of half the body length further inside
	-- on X / Z (Monastery: the arcade roof and back wall). Missing = the home variant's bodyInset
	-- (default 1, basalt 0: Ashwater keeps its tested box). See DragonConfig.zoneInset.
	MinAirHalf = 12, -- ...but the airspace keeps at least this horizontal half extent
}

function DragonConfig.factorFor(bodyLength: number): number
	local S = DragonConfig.Size
	if bodyLength ~= bodyLength or bodyLength <= 0 then
		return 1
	end
	return math.clamp(bodyLength / S.PlaceholderLength, S.MinFactor, S.MaxFactor)
end

-- The dragon model's SizeFactor attribute (1 when missing or invalid).
function DragonConfig.sizeFactor(model: Instance?): number
	local v = if model then model:GetAttribute("SizeFactor") else nil
	if typeof(v) == "number" and v == v and v > 0 then
		return math.clamp(v, DragonConfig.Size.MinFactor, DragonConfig.Size.MaxFactor)
	end
	return 1
end

-- Half the model's BodyLength attribute (half the placeholder length when missing).
function DragonConfig.halfLength(model: Instance?): number
	local v = if model then model:GetAttribute("BodyLength") else nil
	if typeof(v) == "number" and v == v and v > 0 then
		return v / 2
	end
	return DragonConfig.Size.PlaceholderLength / 2
end

-- Reach-based radius on a long kit: `base` plus the extra half body length past the placeholder's (so the
-- margin past the snout / tail tip stays the same). Never below `base`.
function DragonConfig.reach(model: Instance?, base: number): number
	return base + math.max(0, DragonConfig.halfLength(model) - DragonConfig.Size.PlaceholderLength / 2)
end

-- Flight wall-check sphere: (radius, centre height above the pivot). The model's BodyRadius / BodyCenterY
-- attributes (fitted to the imported kit by RoofGnawerModel), else Flight.BodyRadius / BodyHeight.
function DragonConfig.bodySphere(model: Instance?): (number, number)
	local F = DragonConfig.Flight
	local r = if model then model:GetAttribute("BodyRadius") else nil
	local y = if model then model:GetAttribute("BodyCenterY") else nil
	if typeof(r) == "number" and r == r and r > 0 and typeof(y) == "number" and y == y then
		return r, y
	end
	return F.BodyRadius, F.BodyHeight
end

-- A numeric share attribute (0..1) of `inst`, or nil when missing or invalid.
local function shareAttr(inst: Instance?, attribute: string): number?
	local v = if inst then inst:GetAttribute(attribute) else nil
	if typeof(v) == "number" and v == v then
		return math.clamp(v, 0, 1)
	end
	return nil
end

-- Body inset share of an arena zone (AirspaceZone / CourtyardZone): its BodyInset attribute, else the
-- bodyInset of the arena's own variant (`homeVariant` = the Encounters folder's Variant, not a dev override).
function DragonConfig.zoneInset(zone: Instance?, homeVariant: string): number
	return shareAttr(zone, "BodyInset") or DragonConfig.variant(homeVariant).bodyInset
end

-- The dragon model's AirBodyShare / CourtBodyShare attribute (written at spawn from zoneInset). 0 when missing.
function DragonConfig.insetShare(model: Instance?, attribute: string): number
	return shareAttr(model, attribute) or 0
end

-- Zone-local half extents the ridden pivot may use inside an AirspaceZone of `size`: `margin` on every
-- side, plus `share` x `bodyHalf` horizontally (share = the zone's BodyInset: the Monastery keeps the body,
-- not just the pivot, out of its arcade roof and back wall), never shrinking a horizontal half extent below
-- MinAirHalf. `share` missing = 0.
function DragonConfig.airHalf(size: Vector3, margin: number, bodyHalf: number, share: number?): Vector3
	local S = DragonConfig.Size
	local h = size / 2
	local s = math.clamp(share or 0, 0, 1)
	local function flat(half: number): number
		local inner = half - margin
		local body = math.min(bodyHalf * s, math.max(0, inner - S.MinAirHalf))
		return math.max(0, inner - body)
	end
	return Vector3.new(flat(h.X), math.max(0, h.Y - margin), flat(h.Z))
end

-- Monastery has no authored FlightPoints: the server places this many on an ellipse inside AirspaceZone.
DragonConfig.Lane = {
	GeneratedPoints = 6,
	RadiusShare = 0.6, -- of the zone's half extents
	HeightShare = 0.35, -- of the zone height, above its bottom
	Clearance = 3.5, -- a point needs this much free space around the body
}

DragonConfig.Colors = {
	wild = Color3.fromRGB(170, 80, 255), -- default variant (the basalt one uses its telegraphColor)
	rider = Color3.fromRGB(255, 196, 64),
	danger = Color3.fromRGB(255, 64, 48),
}

DragonConfig.Variants = {
	default = {
		displayName = "Roof Gnawer",
		visualKit = RG.VisualKit, -- "roof_gnawer"
		kitLength = 18, -- imported at 28 studs; 18 fits the Monastery courtyard and arcade
		damageSourceId = RG.DamageSourceId, -- "roof_gnawer"
		clawSnatch = false,
		bodyInset = 1, -- Monastery: keep the whole body out of the arcade roof and back wall
		bodyColor = RG.StoneColor,
		bellyColor = Color3.fromRGB(126, 120, 128),
		accentColor = RG.WingColor,
		wingColor = RG.StoneColor,
		membraneColor = RG.WingColor,
		eyeColor = RG.EyeColor,
		seamColor = nil,
		hornColor = nil,
		throatColor = Color3.fromRGB(200, 120, 255),
		telegraphColor = RG.CircleColor,
		material = Enum.Material.Slate,
		cooldownScale = 1,
		idleScale = 1,
		damageScale = 1,
	} :: Variant,
	basalt = {
		displayName = "Ash Dragon",
		visualKit = "ash_dragon", -- the rigged Tripo dragon replaces the placeholder under this id
		kitLength = nil, -- keep the imported size (about 34 studs; play-tested at that size)
		damageSourceId = "ash_dragon",
		clawSnatch = true,
		bodyInset = 0, -- Ashwater: the play-tested airspace and pounce reach (open water at the edges)
		bodyColor = Color3.fromRGB(38, 34, 37), -- dark basalt scales
		bellyColor = Color3.fromRGB(62, 50, 46),
		accentColor = Color3.fromRGB(24, 21, 23),
		wingColor = Color3.fromRGB(30, 27, 30),
		membraneColor = Color3.fromRGB(150, 26, 20), -- red membranes
		eyeColor = Color3.fromRGB(255, 214, 40), -- yellow eyes
		seamColor = Color3.fromRGB(255, 112, 28), -- glowing ember seams
		hornColor = Color3.fromRGB(24, 21, 23),
		throatColor = Color3.fromRGB(255, 150, 40),
		telegraphColor = Color3.fromRGB(255, 118, 30),
		material = Enum.Material.Basalt,
		-- The volcano chamber dragon is the angrier one: shorter cooldowns and pauses, harder hits.
		cooldownScale = 0.8,
		idleScale = 0.7,
		damageScale = 1.15,
	} :: Variant,
}

-- Dev benchmark (/cwdragon bench [mounted]).
DragonConfig.Bench = {
	Seconds = 10,
	Bots = 2,
	Distance = 30, -- studs from the dragon (inside the rifle's 90-stud no-falloff range)
	LeaveShare = 0.15, -- printed HP = damage / (1 - LeaveShare)
	HoverHeight = 12, -- mounted bench: the dragon hovers this far above the floor
}

function DragonConfig.variant(id: string?): Variant
	local found = if id then (DragonConfig.Variants :: any)[id] else nil
	return (found or DragonConfig.Variants.default) :: Variant
end

DragonConfig.SkillIds = { "breath", "bomb", "dive", "burst", "dash", "sight" }
DragonConfig.MoveIds = { "pounce", "tail", "spit", "shove", "snatch" }

-- Model attribute Phase values. Wild fight: Arriving (Entrance -> Perch), Perched, Crouch (pounce windup on
-- the perch), Pounce, Grounded (on the floor between ground moves), Recovery (after a ground attack),
-- Flying (in the flight lane), Snatching (claw snatch swoop / carry), Return (back to the perch).
-- Then Defeated -> Claimable -> Riding -> Landing -> Departing. The health bar shows in FightPhases
-- (wild pool) and while Mounted (mounted pool).
DragonConfig.FightPhases = {
	Arriving = true,
	Perched = true,
	Crouch = true,
	Pounce = true,
	Grounded = true,
	Recovery = true,
	Flying = true,
	Snatching = true,
	Return = true,
}
DragonConfig.FlyingPhases = {
	Arriving = true,
	Pounce = true,
	Flying = true,
	Snatching = true,
	Return = true,
	Riding = true,
	Landing = true,
	Defeated = true,
	Departing = true,
}

return DragonConfig
