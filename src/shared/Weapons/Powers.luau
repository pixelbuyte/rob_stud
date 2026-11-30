--!strict
-- BLACKLINE melee powers (docs/blackline/EQUIPMENT_SPEC.md section 3). Data only: the server
-- (MeleeAbilitySystem) resolves hits with these numbers and the client (MeleeAbilityController)
-- draws the effect with the same ones, so the ring a player sees is the area that hits.
--
-- Distances are in METRES and converted with Powers.studs() (Config.Scale.StudsPerMeter) at use.
--
--   kinetic_pulse   tactical_baton                 circle r 5 m at the floor impact point   40   10 s
--   glacial_slam    frost_axe                      circle r 5 m at the floor impact point   55   16 s   20% slow, 1 s
--   shadow_dash     shadow_tanto, crimson_fang     dash up to 6 m, stops at cover           45    8 s   once per target
--   magma_eruption  obsidian_blade                 line 6 m x 2 m, 3 pulses 0.15 s apart    30   12 s   per pulse, once each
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
	windup: number, -- seconds from the press to the impact
	cooldown: number, -- seconds, counted from the accepted press
	damage: number, -- per target (per pulse for magma_eruption)
	radius: number?, -- metres (Circle)
	length: number?, -- metres (Dash: the furthest dash; Line: the line length)
	width: number?, -- metres (Dash: the hit lane; Line: the line width)
	pulses: number?, -- Line: how many pulses split the length evenly
	pulseGap: number?, -- Line: seconds between pulses
	slowFactor: number?, -- multiplier on walk speed while slowed (0.8 = 20% slow)
	slowSeconds: number?,
	impactAhead: number, -- metres in front of the player where the weapon meets the floor
	activeSeconds: number, -- after the impact, how long the HUD shows ACTIVE
	color: Color3, -- HUD diamond and the main effect colour
	accent: Color3, -- secondary effect colour (arcs, cores, embers)
	kit: string, -- ReplicatedStorage.BlacklineAssets.VFX.<kit>
	impactSound: string, -- Config.Sounds key
}

local Powers = {}

-- Hit-check constants shared by the server and the effect code.
Powers.FloorToleranceMeters = 2.5 -- targets whose feet are further above / below the impact point are on another floor
Powers.BodyRadiusStuds = 1 -- a target is inside when the shape reaches its body, not only its centre
Powers.FloorProbeStuds = 12 -- the floor ray: from root height down this far (covers a jump)
Powers.LosLiftStuds = 1.5 -- line-of-sight rays start this far above the impact point
Powers.DashSweepRadiusStuds = 1 -- the dasher's body for the sweep (torso height)
Powers.DashGapStuds = 0.35 -- a blocked dash stops this far short of the cover
Powers.DashKneeStuds = 1.2 -- low-cover ray height above the feet (steps lower than this pass)
Powers.DashMaxDropStuds = 40 -- a dash never ends over a drop deeper than this (it is shortened instead)
Powers.RequestMinInterval = 0.2 -- seconds between MeleeAbility requests that are looked at
Powers.MaxRequestsPerSecond = 6

local defs: { [string]: PowerDef } = {
	kinetic_pulse = {
		id = "kinetic_pulse",
		name = "PULSE",
		displayName = "Kinetic Pulse",
		shape = "Circle",
		windup = 0.35,
		cooldown = 10,
		damage = 40,
		radius = 5,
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
		windup = 0.7,
		cooldown = 16,
		damage = 55,
		radius = 5,
		slowFactor = 0.8,
		slowSeconds = 1,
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
		displayName = "Shadow Dash",
		shape = "Dash",
		windup = 0.2,
		cooldown = 8,
		damage = 45,
		length = 6,
		width = 1.2,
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
		damage = 30,
		length = 6,
		width = 2,
		pulses = 3,
		pulseGap = 0.15,
		impactAhead = 0.6,
		activeSeconds = 0.45,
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
