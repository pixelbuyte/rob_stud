--!strict
-- BLACKLINE melee powers (docs/blackline/EQUIPMENT_SPEC.md section 3, docs/blackline/SKILLS_V2.md).
-- Data only: the server (MeleeAbilitySystem) resolves hits with these numbers and the client
-- (MeleeAbilityController, PowerAnimPlayer, PowerCinematics) draws the effect with the same ones,
-- so the ring a player sees is the area that hits.
--
-- Distances in a PowerDef are in METRES (the Armory shows metres) and converted with Powers.studs()
-- (Config.Scale.StudsPerMeter = 3.57) at use. Constants named *Studs are already in studs.
--
-- Skills v2 (2026-12-08, owner: "too little damage, too small, too quick, they miss"):
--   kinetic_pulse   tactical_baton  ground slam, circle r 6 m (21 studs) on the aim point   70        10 s   knockback
--   glacial_slam    frost_axe       jump + overhead slam, circle r 7 m (25 studs)           95 -> 65  18 s   40% slow, 2 s
--   shadow_dash     shadow_tanto,   PHASE DASH 24 studs through enemies and walls up to     85 each   20 s   0.25 s invulnerable
--                   crimson_fang    2 studs thick (Phase Blade sheet)
--   magma_eruption  obsidian_blade  3 eruptions r 2.8 m (10 studs) marching 8 m ahead        35 each   12 s   each pulse hits once
--
-- Aim assist (Circle): the centre lands on the floor point under the crosshair within `aimRange`,
-- or on the nearest enemy inside a LockConeDegrees cone (clamped to `aimRange`), else `impactAhead`
-- in front. The centre is locked when the power is accepted and every client draws a telegraph
-- ring there for the whole windup, so enemies can see it coming and step out (fair counterplay).
--
-- A melee def names its power with `power = "<power id>"` (Registry). Until every def carries
-- the field, Powers.forWeapon falls back to the table below.

local Config = require(script.Parent.Parent.Config)

export type Shape = "Circle" | "Dash" | "Line"

export type PowerDef = {
	id: string,
	name: string, -- short HUD label: PULSE / SLAM / DASH / ERUPT
	displayName: string, -- full name: "Glacial Slam"
	shape: Shape,
	windup: number, -- seconds from the press to the impact (the animation's Impact cue lands here)
	cooldown: number, -- seconds, counted from the accepted press
	damage: number, -- per target (centre damage for a Circle with damageEdge; per pulse for a Line)
	damageEdge: number?, -- Circle: damage at the ring's edge (linear falloff from `damage` at the centre)
	radius: number?, -- metres (Circle)
	aimRange: number?, -- metres: Circle centre at most this far (horizontally) from the caster
	length: number?, -- metres (Dash: the furthest dash; Line: how far the eruptions march)
	width: number?, -- metres (Dash: the hit lane)
	pulses: number?, -- Line: how many eruptions
	pulseGap: number?, -- Line: seconds between eruptions
	pulseRadius: number?, -- metres (Line: each eruption is a circle this big)
	dashSeconds: number?, -- Dash: how long the dash itself lasts (the caster is invulnerable then)
	slowFactor: number?, -- multiplier on walk speed while slowed (0.6 = 40% slow)
	slowSeconds: number?,
	knockback: number?, -- studs/s pushed away from the centre on hit
	knockUp: number?, -- studs/s thrown upward on hit
	impactAhead: number, -- metres in front of the player where the weapon meets the floor (no aim)
	activeSeconds: number, -- after the impact, how long the HUD shows ACTIVE
	color: Color3, -- HUD diamond and the main effect colour
	accent: Color3, -- secondary effect colour (arcs, cores, embers)
	kit: string, -- ReplicatedStorage.BlacklineAssets.VFX.<kit>
	impactSound: string, -- Config.Sounds key
}

local Powers = {}

-- Hit-check constants shared by the server and the effect code.
Powers.FloorToleranceMeters = 3 -- targets whose feet are further above / below the impact point are on another floor
Powers.BodyRadiusStuds = 1.2 -- a target is inside when the shape reaches its body, not only its centre
Powers.FloorProbeStuds = 14 -- the floor ray: from root height down this far (covers a jump)
Powers.LosLiftStuds = 2 -- line-of-sight rays start this far above the impact point
Powers.LockConeDegrees = 14 -- aim assist: an enemy this close to the crosshair ray is locked onto
Powers.DashSweepRadiusStuds = 1 -- the dasher's body for the sweep (torso height)
Powers.DashKneeStuds = 1.2 -- the body box starts this far above the feet (lower steps are walked over)
Powers.DashBodyWidthStuds = 1.6 -- the dasher's body box (X and Z) while phasing
Powers.DashBodyHeightStuds = 5 -- feet to the top of the head
Powers.DashStepStuds = 0.5 -- sweep resolution along the dash
Powers.DashMaxDropStuds = 40 -- a dash never ends over a drop deeper than this (it is shortened instead)
Powers.PhaseWallStuds = 2 -- solid cover up to this thick is phased through; thicker stops the dash
Powers.PhasePathMaxStuds = 160 -- after a wall, the landing must be walkable back to the start within this
Powers.PhaseShieldName = "BlacklinePhase" -- the invisible ForceField that makes the dasher invulnerable
Powers.RequestMinInterval = 0.2 -- seconds between MeleeAbility requests that are looked at
Powers.MaxRequestsPerSecond = 6

local defs: { [string]: PowerDef } = {
	kinetic_pulse = {
		id = "kinetic_pulse",
		name = "PULSE",
		displayName = "Kinetic Pulse",
		shape = "Circle",
		windup = 0.35, -- = kinetic_pulse.anim.json cues.Impact
		cooldown = 10,
		damage = 70,
		radius = 6,
		aimRange = 4,
		knockback = 42,
		knockUp = 26,
		impactAhead = 0.8,
		activeSeconds = 0.35,
		color = Color3.fromRGB(255, 162, 26), -- amber
		accent = Color3.fromRGB(191, 217, 255), -- blue-white arcs
		kit = "kinetic_pulse",
		impactSound = "Eliminate",
	},
	glacial_slam = {
		id = "glacial_slam",
		name = "SLAM",
		displayName = "Glacial Slam",
		shape = "Circle",
		windup = 0.7, -- the jump and the overhead swing; the slam lands here
		cooldown = 18,
		damage = 95,
		damageEdge = 65,
		radius = 7,
		aimRange = 4.5,
		slowFactor = 0.6,
		slowSeconds = 2,
		knockUp = 30,
		impactAhead = 0.9,
		activeSeconds = 0.5,
		color = Color3.fromRGB(53, 230, 255), -- cyan
		accent = Color3.fromRGB(143, 216, 255), -- ice
		kit = "glacial_slam",
		impactSound = "DeckMove",
	},
	shadow_dash = {
		id = "shadow_dash",
		name = "DASH",
		displayName = "Phase Dash",
		shape = "Dash",
		windup = 0.3, -- Phase Blade timeline: Windup 0-0.3, Dash 0.3-0.55, Slash ~0.5
		cooldown = 20,
		damage = 85,
		length = 6.72, -- 24 studs
		width = 1.4, -- 5 studs lane
		dashSeconds = 0.25,
		impactAhead = 0.5,
		activeSeconds = 0.25,
		color = Color3.fromRGB(150, 80, 255), -- violet
		accent = Color3.fromRGB(123, 44, 255),
		kit = "shadow_dash",
		impactSound = "Swing",
	},
	magma_eruption = {
		id = "magma_eruption",
		name = "ERUPT",
		displayName = "Magma Eruption",
		shape = "Line",
		windup = 0.4,
		cooldown = 12,
		damage = 35,
		length = 8,
		pulses = 3,
		pulseGap = 0.18,
		pulseRadius = 2.8, -- 10 studs
		knockUp = 18,
		impactAhead = 0.6,
		activeSeconds = 0.6,
		color = Color3.fromRGB(255, 106, 20), -- orange
		accent = Color3.fromRGB(255, 138, 42),
		kit = "magma_eruption",
		impactSound = "ShutterMove",
	},
}

-- Used only while a Registry melee def does not carry its `power` field yet.
local FALLBACK_BY_WEAPON: { [string]: string } = {
	tactical_baton = "kinetic_pulse",
	frost_axe = "glacial_slam",
	shadow_tanto = "shadow_dash",
	crimson_fang = "shadow_dash",
	obsidian_blade = "magma_eruption",
}

Powers.ORDER = { "kinetic_pulse", "glacial_slam", "shadow_dash", "magma_eruption" }

-- Animation player (client, PowerAnimPlayer): blend in / out and the authored clips.
Powers.Anim = {
	BlendSeconds = 0.08, -- weight 0 -> 1 at the start, 1 -> 0 at the end (and on a cancel)
	MaxDistance = 300, -- third-person poses are skipped for characters further than this (studs)
	SwingSeconds = 0.42, -- third-person normal melee swing (other players' attacks)
}

-- Cinematic feel, client only and purely cosmetic (PowerCinematics). Camera offsets are in camera
-- space (studs: +X right, +Y up, +Z back), rolls in degrees. A player with Reduce Motion (Roblox
-- setting, or Setting_reduceMotion = true) gets ReducedMotionScale of every camera move and shake.
export type FeelDef = {
	camOffset: Vector3, -- windup camera move (over-shoulder push / pull back)
	camRoll: number, -- windup Dutch tilt
	camSeconds: number, -- the move eases in over the windup and back out over this after the impact
	fovWindup: number, -- degrees added during the windup (negative = punch in)
	fovImpact: number, -- degrees added at the impact, decaying over FovDecaySeconds
	hitStop: number, -- seconds the caster's view freezes when the impact hits someone
	shake: number, -- camera shake strength at the centre (studs of jitter)
	shakeRadius: number, -- studs: nearby players feel the shake, fading to 0 here
	rise: number, -- studs the camera lifts during the windup (glacial jump)
}
Powers.Feel = {
	ReducedMotionScale = 0.2,
	FovDecaySeconds = 0.35,
	ShakeSeconds = 0.4,
	ShakeFrequency = 26, -- Hz
	StaggerSeconds = 0.38, -- victims' visual stagger (everyone sees it)
	StaggerDegrees = 22,
	KnockUpVisualStuds = 0.9, -- extra visual pop on a knocked-up victim
	FlashSeconds = 0.14, -- victims flash white
	Defs = {
		kinetic_pulse = {
			camOffset = Vector3.new(0.35, 0.15, 0.6),
			camRoll = -4,
			camSeconds = 0.35,
			fovWindup = -4,
			fovImpact = 12,
			hitStop = 0.07,
			shake = 0.35,
			shakeRadius = 60,
			rise = 0,
		},
		glacial_slam = {
			camOffset = Vector3.new(0.5, 0.2, 1.1),
			camRoll = 6,
			camSeconds = 0.5,
			fovWindup = 6,
			fovImpact = 16,
			hitStop = 0.08,
			shake = 0.55,
			shakeRadius = 80,
			rise = 1.4,
		},
		shadow_dash = {
			camOffset = Vector3.new(-0.2, -0.1, 0.5),
			camRoll = -7,
			camSeconds = 0.3,
			fovWindup = -5,
			fovImpact = 20,
			hitStop = 0.07,
			shake = 0.18,
			shakeRadius = 30,
			rise = 0,
		},
		magma_eruption = {
			camOffset = Vector3.new(0.45, 0.25, 0.9),
			camRoll = 5,
			camSeconds = 0.45,
			fovWindup = 4,
			fovImpact = 10,
			hitStop = 0.06,
			shake = 0.4,
			shakeRadius = 70,
			rise = 0,
		},
	} :: { [string]: FeelDef },
}

-- Weapon motion from the asset trackers (blackline/assets/melee/*/TRACKER.md): offsets are in the
-- weapon's own space (Roblox axes, studs at displayScale 1); they are scaled by displayScale on the
-- world weapon and by Config.Viewmodel.Scale * displayScale on the viewmodel.
export type WeaponMotion = {
	slideParts: { string }?, -- parts that slide out together on equip
	slide: Vector3?, -- how far they slide (tactical_baton: Shaft_Inner + Coil 0.62 along -Y Blender = -Z)
	slideSeconds: number?,
	glowPart: string?, -- the part that lights up during the power's windup
	glowPower: string?, -- the power that lights it
	glowColor: Color3?, -- the flare colour (the part returns to its own colour afterwards)
}
Powers.WeaponMotion = {
	tactical_baton = {
		slideParts = { "Shaft_Inner", "Coil" },
		slide = Vector3.new(0, 0, -0.62),
		slideSeconds = 0.16,
		glowPart = "Coil",
		glowPower = "kinetic_pulse",
		glowColor = Color3.fromRGB(255, 236, 190),
	},
	frost_axe = {
		glowPart = "Glow",
		glowPower = "glacial_slam",
		glowColor = Color3.fromRGB(225, 252, 255),
	},
	obsidian_blade = {
		glowPart = "Glow",
		glowPower = "magma_eruption",
		glowColor = Color3.fromRGB(255, 214, 150),
	},
} :: { [string]: WeaponMotion }

-- Bots (BotSystem -> MeleeAbilitySystem.botTryCast). A bot draws the melee that carries its power
-- for the windup and puts its gun back afterwards.
Powers.Bot = {
	Enabled = true,
	ThinkSeconds = 0.5, -- how often a bot considers its power
	TryChance = 0.45, -- chance per think, when the target is in reach
	FirstUseDelay = 3, -- seconds after spawning before the first power
	CooldownScale = 1.25, -- bots wait a little longer than players between powers
	MeleeByPower = {
		kinetic_pulse = "tactical_baton",
		glacial_slam = "frost_axe",
		shadow_dash = "crimson_fang",
		magma_eruption = "obsidian_blade",
	} :: { [string]: string },
}

function Powers.get(id: any): PowerDef?
	if typeof(id) ~= "string" then
		return nil
	end
	return defs[id]
end

function Powers.all(): { [string]: PowerDef }
	return defs
end

-- Metres -> studs (Config.Scale.StudsPerMeter).
function Powers.studs(meters: number): number
	return meters * Config.Scale.StudsPerMeter
end

-- Circle damage at `distance` studs from the centre (falloff to damageEdge at the radius).
function Powers.circleDamage(def: PowerDef, distance: number): number
	local edge = def.damageEdge
	local radius = Powers.studs(def.radius or 0)
	if edge == nil or radius <= 0 then
		return def.damage
	end
	local t = math.clamp(distance / radius, 0, 1)
	return def.damage + (edge - def.damage) * t
end

-- Line: the distance (studs) of eruption `index` (1-based) along the line.
function Powers.pulseAlong(def: PowerDef, index: number): number
	local pulses = math.max(1, def.pulses or 1)
	return Powers.studs(def.length or 0) * (index - 0.5) / pulses
end

-- The power a melee weapon carries, or nil. Reads Registry def.power; falls back to the local map.
-- Registry is required lazily so Registry may require this module without a cycle.
local registry: any = nil
function Powers.forWeapon(weaponId: any): PowerDef?
	if typeof(weaponId) ~= "string" then
		return nil
	end
	if registry == nil then
		local module = script.Parent:FindFirstChild("Registry")
		if module and module:IsA("ModuleScript") then
			local ok, loaded = pcall(require, module)
			if ok and typeof(loaded) == "table" then
				registry = loaded
			end
		end
	end
	local Registry = registry
	if Registry and typeof(Registry.get) == "function" then
		local okDef, def = pcall(Registry.get, weaponId)
		if okDef and typeof(def) == "table" then
			local named = (def :: any).power
			if typeof(named) == "string" then
				return defs[named]
			end
			if (def :: any).power == false then
				return nil -- explicitly no power
			end
		end
	end
	local fallback = FALLBACK_BY_WEAPON[weaponId]
	return if fallback then defs[fallback] else nil
end

return Powers
