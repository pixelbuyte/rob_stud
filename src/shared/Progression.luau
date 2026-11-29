--!strict
-- BLACKLINE progression data (docs/blackline/FLOW_SPEC.md): the XP curve, the match reward
-- formula, the Credits shop catalog, daily supplies and the player settings schema. Shared so the
-- client can draw level bars, prices and slider ranges with the same numbers the server enforces.
-- The server re-checks everything (RewardSystem, ShopSystem, DataService); editing a client copy
-- changes nothing. Credits only: nothing here is ever sold for Robux.

local Config = require(script.Parent.Config)

local Progression = {}

-- XP curve -------------------------------------------------------------------------------------
-- Going from level L to L + 1 costs Base + Step * (L - 1) XP. With the reward formula below an
-- average match (a few kills, a win half the time) is worth ~450 XP, so level 2 takes about two
-- matches and later levels slow down gently.
Progression.Curve = {
	Base = 600,
	Step = 150,
	MaxLevel = 100,
}

-- XP needed to go from `level` to `level + 1` (0 at the max level).
function Progression.xpToNext(level: number): number
	local curve = Progression.Curve
	local l = math.clamp(math.floor(level), 1, curve.MaxLevel)
	if l >= curve.MaxLevel then
		return 0
	end
	return curve.Base + curve.Step * (l - 1)
end

-- Total XP needed to reach `level` from zero (level 1 needs 0).
function Progression.xpForLevel(level: number): number
	local curve = Progression.Curve
	local n = math.clamp(math.floor(level), 1, curve.MaxLevel) - 1
	return n * curve.Base + curve.Step * n * (n - 1) // 2
end

function Progression.levelFromXp(xp: number): number
	local curve = Progression.Curve
	if typeof(xp) ~= "number" or xp ~= xp or xp <= 0 then
		return 1
	end
	local level = 1
	while level < curve.MaxLevel and xp >= Progression.xpForLevel(level + 1) do
		level += 1
	end
	return level
end

-- For a level bar: (level, XP earned inside this level, XP this level needs; 0 at the max level).
function Progression.levelProgress(xp: number): (number, number, number)
	local level = Progression.levelFromXp(xp)
	local safeXp = if typeof(xp) == "number" and xp == xp and xp > 0 then xp else 0
	local into = safeXp - Progression.xpForLevel(level)
	return level, into, Progression.xpToNext(level)
end

-- Match rewards --------------------------------------------------------------------------------
-- XP = Completion + PerKill * kills + PerCapture * captures + PerObjectiveSecond * objective
-- seconds + Win (on a win). Credits = XP // CreditsDivisor. The Max* caps only stop a broken
-- stat feed from minting a fortune; no real match gets near them.
Progression.Reward = {
	Completion = 100,
	PerKill = 50,
	PerCapture = 150,
	PerObjectiveSecond = 2,
	Win = 200,
	CreditsDivisor = 10,
	MaxKills = 200,
	MaxCaptures = 50,
	MaxObjectiveSeconds = 1800,
}

export type RewardInput = {
	kills: number,
	captures: number,
	objectiveSeconds: number,
	won: boolean,
	completed: boolean?, -- defaults to true
}

local function count(value: any, max: number): number
	if typeof(value) ~= "number" or value ~= value or value <= 0 then
		return 0
	end
	return math.min(math.floor(value), max)
end

-- Returns (xp, credits) for one player's match.
function Progression.reward(input: RewardInput): (number, number)
	local r = Progression.Reward
	local xp = 0
	if input.completed ~= false then
		xp += r.Completion
	end
	xp += r.PerKill * count(input.kills, r.MaxKills)
	xp += r.PerCapture * count(input.captures, r.MaxCaptures)
	xp += r.PerObjectiveSecond * count(input.objectiveSeconds, r.MaxObjectiveSeconds)
	if input.won then
		xp += r.Win
	end
	return xp, xp // r.CreditsDivisor
end

-- Shop catalog -----------------------------------------------------------------------------------
-- Prices are Credits. `free` items are owned by everyone from the start and cannot be bought.
-- `icon` is a key into Config.Controls.Images.Icons (Kit.icon shows initials while it's empty).
-- Weapons are not sold: every built weapon is available from the start (owner's request).

export type ShopKind = "Tracer" | "Gadget"

export type ShopItem = {
	id: string,
	kind: ShopKind,
	displayName: string,
	description: string,
	price: number,
	free: boolean,
	icon: string,
	rarity: string, -- Standard | Common | Rare | Epic | Legendary (label only)
	color: Color3?, -- tracers: the colour EffectsController draws your own shots with
}

local catalog: { [string]: ShopItem } = {
	tracer_default = {
		id = "tracer_default",
		kind = "Tracer",
		displayName = "Standard Tracer",
		description = "The issue tracer. Warm white rounds.",
		price = 0,
		free = true,
		icon = "bullet",
		rarity = "Standard",
		color = Color3.fromRGB(255, 236, 200),
	},
	tracer_cyan = {
		id = "tracer_cyan",
		kind = "Tracer",
		displayName = "Cyan Tracer",
		description = "Cold cyan rounds that read clearly against warm maps.",
		price = 300,
		free = false,
		icon = "bullet",
		rarity = "Common",
		color = Color3.fromRGB(63, 208, 224),
	},
	tracer_crimson = {
		id = "tracer_crimson",
		kind = "Tracer",
		displayName = "Crimson Tracer",
		description = "Deep red rounds. Cosmetic only.",
		price = 300,
		free = false,
		icon = "bullet",
		rarity = "Common",
		color = Color3.fromRGB(226, 44, 52),
	},
	tracer_violet = {
		id = "tracer_violet",
		kind = "Tracer",
		displayName = "Violet Tracer",
		description = "Electric violet rounds. Cosmetic only.",
		price = 450,
		free = false,
		icon = "bullet",
		rarity = "Rare",
		color = Color3.fromRGB(160, 86, 255),
	},
	tracer_gold = {
		id = "tracer_gold",
		kind = "Tracer",
		displayName = "Gold Tracer",
		description = "Molten gold rounds for operators who want to be seen.",
		price = 900,
		free = false,
		icon = "bullet",
		rarity = "Epic",
		color = Color3.fromRGB(255, 196, 40),
	},
	recon_drone = {
		id = "recon_drone",
		kind = "Gadget",
		displayName = "Recon Drone",
		description = "A pilotable drone that marks enemies it sees for your team.",
		price = 0,
		free = true,
		icon = "drone",
		rarity = "Standard",
	},
	breach_charge = {
		id = "breach_charge",
		kind = "Gadget",
		displayName = "Breaching Charge",
		description = "Mounts on a wall and blows a path through breakable cover.",
		price = 0,
		free = true,
		icon = "charge",
		rarity = "Standard",
	},
	decoy_projector = {
		id = "decoy_projector",
		kind = "Gadget",
		displayName = "Decoy Projector",
		description = "Projects a holographic duplicate of you that draws enemy attention and fire.",
		price = 1200,
		free = false,
		icon = "decoy",
		rarity = "Rare",
	},
	ghost_module = {
		id = "ghost_module",
		kind = "Gadget",
		displayName = "Ghost Module",
		description = "Partial camouflage for a few seconds. Firing, taking damage or using equipment ends it.",
		price = 1500,
		free = false,
		icon = "ghost",
		rarity = "Epic",
	},
}

Progression.ShopCatalog = catalog

-- Display order for the shop grid.
Progression.ShopOrder = {
	"decoy_projector",
	"ghost_module",
	"tracer_gold",
	"tracer_violet",
	"tracer_cyan",
	"tracer_crimson",
	"recon_drone",
	"breach_charge",
	"tracer_default",
} :: { string }

Progression.MaxCartItems = 10

function Progression.shopItem(id: string): ShopItem?
	return catalog[id]
end

function Progression.isFree(id: string): boolean
	local item = catalog[id]
	return item ~= nil and item.free
end

-- True when the item is free or in the owned set.
function Progression.owns(owned: { [string]: boolean }?, id: string): boolean
	if Progression.isFree(id) then
		return true
	end
	return owned ~= nil and owned[id] == true
end

-- Daily supplies -------------------------------------------------------------------------------
Progression.DailySupplies = {
	credits = Config.Shop.DailyCredits,
	cooldownSeconds = Config.Shop.DailyCooldownHours * 3600,
}

-- Server time (workspace:GetServerTimeNow, Unix seconds) when the next claim opens; 0 = now.
function Progression.dailyReadyAt(claimedAt: number): number
	if typeof(claimedAt) ~= "number" or claimedAt ~= claimedAt or claimedAt <= 0 then
		return 0
	end
	return claimedAt + Progression.DailySupplies.cooldownSeconds
end

-- Profile defaults -----------------------------------------------------------------------------
Progression.StartingCredits = Config.Shop.StartingCredits

Progression.EquipSlots = { "Primary", "Secondary", "Melee", "Gadget1", "Gadget2" } :: { string }

Progression.DefaultEquipped = {
	Primary = "ar47_vandal",
	Secondary = "titan12",
	Melee = "shadow_tanto",
	Gadget1 = "recon_drone",
	Gadget2 = "breach_charge",
	tracer = "tracer_default",
} :: { [string]: string }

-- Settings schema: SettingsSave accepts only these keys, clamps numbers to [min, max] and
-- snaps them to `step`. The settings screen can build its sliders and toggles from it.
export type SettingSpec = {
	kind: "number" | "boolean",
	default: number | boolean,
	min: number?,
	max: number?,
	step: number?,
	label: string,
}

local settingsSchema: { [string]: SettingSpec } = {
	touchSensitivity = { kind = "number", default = 1, min = 0.2, max = 3, step = 0.05, label = "Touch sensitivity" },
	adsSensitivity = { kind = "number", default = 1, min = 0.2, max = 2, step = 0.05, label = "Aim sensitivity" },
	fov = { kind = "number", default = Config.Blaster.DefaultFov, min = 60, max = 90, step = 1, label = "Field of view" },
	masterVolume = { kind = "number", default = 1, min = 0, max = 1, step = 0.05, label = "Master volume" },
	autoSprint = { kind = "boolean", default = true, label = "Auto sprint" },
	leftFire = { kind = "boolean", default = false, label = "Left fire button" },
}
Progression.Settings = settingsSchema

Progression.SettingsOrder = { "touchSensitivity", "adsSensitivity", "fov", "masterVolume", "autoSprint", "leftFire" } :: { string }

-- Validates one setting. Returns (true, cleanValue) for a known key with a value of the right
-- type (numbers finite, clamped and snapped), otherwise (false, nil).
function Progression.cleanSetting(name: string, value: any): (boolean, (number | boolean)?)
	local spec = Progression.Settings[name]
	if spec == nil then
		return false, nil
	end
	if spec.kind == "boolean" then
		if typeof(value) ~= "boolean" then
			return false, nil
		end
		return true, value
	end
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return false, nil
	end
	local lo = spec.min or -1e6
	local hi = spec.max or 1e6
	local v = math.clamp(value, lo, hi)
	local step = spec.step
	if step and step > 0 then
		v = math.clamp(lo + math.floor((v - lo) / step + 0.5) * step, lo, hi)
		-- Trim float noise from the snap (0.30000000000000004 -> 0.3).
		v = math.floor(v * 1000 + 0.5) / 1000
	end
	return true, v
end

return Progression
