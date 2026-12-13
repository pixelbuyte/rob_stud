--!strict
-- BLACKLINE progression data (docs/blackline/FLOW_SPEC.md, docs/blackline/EQUIPMENT_SPEC.md sections 5
-- and 6): the XP curve, the match reward formula, the match earnings table, the Armory catalog
-- (prices, roles, descriptions, usage steps, stat bars), the seven-day daily supplies and the player
-- settings schema. Shared so the client can draw level bars, prices and slider ranges with the same
-- numbers the server enforces. The server re-checks everything (RewardSystem, ShopSystem,
-- LoadoutSystem, DataService); editing a client copy changes nothing. Credits only: nothing here
-- is ever sold for Robux.

local Config = require(script.Parent.Config)
local Registry = require(script.Parent.Weapons.Registry)
local Gadgets = require(script.Parent.Weapons.Gadgets)
local Powers = require(script.Parent.Weapons.Powers)
local Skins = require(script.Parent.Skins)

local Progression = {}

-- XP curve (docs/blackline/HEALTH_PROGRESSION_SPEC.md section 2) --------------------------------
-- Everyone starts at Level 1. Going from level L to L + 1 costs PerLevel * L XP (L1 -> 2 = 250,
-- L4 -> 5 = 1,000); leftover XP carries forward. The profile stores TOTAL XP and the level is
-- derived from it, so carry-over is automatic. Level never changes max HP or regen.
--
-- Worked check (spec section 2): a win with 6 eliminations, 3 assists and 1 capture is
--   100 (completion) + 100 (win) + 6 * 50 + 3 * 25 + 1 * 75 = 650 XP.
-- Level 4 starts at xpForLevel(4) = 250 * (1 + 2 + 3) = 1,500 total XP, so "Level 4 at 420 / 1,000"
-- is 1,920 total. 1,920 + 650 = 2,570. Level 5 starts at 250 * (1 + 2 + 3 + 4) = 2,500, Level 6 at
-- 3,750, so the result is Level 5 with 2,570 - 2,500 = 70 / xpToNext(5) = 1,250. Matches the spec.
Progression.Curve = {
	PerLevel = 250,
	MaxLevel = 100,
}

-- XP needed to go from `level` to `level + 1` (0 at the max level).
function Progression.xpToNext(level: number): number
	local curve = Progression.Curve
	local l = math.clamp(math.floor(level), 1, curve.MaxLevel)
	if l >= curve.MaxLevel then
		return 0
	end
	return curve.PerLevel * l
end

-- Total XP needed to reach `level` from zero (level 1 needs 0): PerLevel * (1 + 2 + ... + (level - 1)).
function Progression.xpForLevel(level: number): number
	local curve = Progression.Curve
	local n = math.clamp(math.floor(level), 1, curve.MaxLevel) - 1
	return curve.PerLevel * n * (n + 1) // 2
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

-- Match XP (HEALTH_PROGRESSION_SPEC.md section 2) --------------------------------------------------
-- XP = Completion (finished the match) + Win (on a win) + PerKill * credited eliminations
--      + PerAssist * credited assists + PerCapture * completed objective captures.
-- XP only: Credits are the separate earnings table below (Progression.Payouts). The Max* caps
-- only stop a broken stat feed from minting a fortune; no real match gets near them.
Progression.Reward = {
	Completion = 100,
	Win = 100,
	PerKill = 50,
	PerAssist = 25,
	PerCapture = 75,
	MaxKills = 200,
	MaxAssists = 200,
	MaxCaptures = 50,
	MaxObjectiveSeconds = 1800, -- cap for the objective-time stat (no XP of its own)
	MaxHealed = 100000, -- cap for the medkit-healing stat (no XP of its own)
}

-- Match earnings in Credits (EQUIPMENT_SPEC.md section 6), paid once per player per match by
-- RewardSystem: Elimination and Assist per kill / assist, Capture per capture, Completion for
-- finishing, Victory for a win (Draw instead on a draw). Kills also pay live (+20 CR pop-up).
Progression.Payouts = {
	Elimination = 20,
	Assist = 8,
	Capture = 30,
	Completion = 50,
	Victory = 60,
	Draw = 30,
}

export type RewardInput = {
	kills: number,
	assists: number?, -- defaults to 0
	captures: number,
	objectiveSeconds: number?, -- accepted for older callers; earns no XP
	won: boolean,
	completed: boolean?, -- defaults to true
}

local function count(value: any, max: number): number
	if typeof(value) ~= "number" or value ~= value or value <= 0 then
		return 0
	end
	return math.min(math.floor(value), max)
end

-- Returns the XP for one player's match (see the Match XP table above).
function Progression.reward(input: RewardInput): number
	local r = Progression.Reward
	local xp = 0
	if input.completed ~= false then
		xp += r.Completion
	end
	if input.won == true then
		xp += r.Win
	end
	xp += r.PerKill * count(input.kills, r.MaxKills)
	xp += r.PerAssist * count(input.assists, r.MaxAssists)
	xp += r.PerCapture * count(input.captures, r.MaxCaptures)
	return xp
end

-- Level rewards (HEALTH_PROGRESSION_SPEC.md section 2) ---------------------------------------------
-- Cosmetic only. Each is an unlock id stored in the profile's `unlocks` set once the player reaches
-- the level (DataService grants every reward at or below the current level, so a profile can never
-- miss one). The art is a placeholder until it is modelled.
export type LevelReward = { level: number, id: string, name: string }

Progression.LevelRewards = {
	{ level = 2, id = "banner_district09", name = "District 09 player banner" },
	{ level = 5, id = "skin_field_medic_pouch", name = "Field Medic pouch skin" },
	{ level = 10, id = "loadout_preset_2", name = "Second saved loadout preset" },
	{ level = 15, id = "emblem_relay_animated", name = "Animated relay emblem" },
	{ level = 20, id = "outfit_veteran_operator", name = "Veteran operator outfit" },
} :: { LevelReward }

-- The reward for an unlock id, or nil.
function Progression.levelRewardById(id: string): LevelReward?
	for _, reward in Progression.LevelRewards do
		if reward.id == id then
			return reward
		end
	end
	return nil
end

-- Every reward a player at `level` has earned, lowest level first.
function Progression.rewardsUpTo(level: number): { LevelReward }
	local out: { LevelReward } = {}
	if typeof(level) ~= "number" or level ~= level then
		return out
	end
	for _, reward in Progression.LevelRewards do
		if reward.level <= level then
			table.insert(out, reward)
		end
	end
	return out
end

-- Rewards reached by going from `levelBefore` to `levelAfter` (levels in (before, after]).
function Progression.rewardsBetween(levelBefore: number, levelAfter: number): { LevelReward }
	local out: { LevelReward } = {}
	if typeof(levelBefore) ~= "number" or typeof(levelAfter) ~= "number" or levelBefore ~= levelBefore or levelAfter ~= levelAfter then
		return out
	end
	for _, reward in Progression.LevelRewards do
		if reward.level > levelBefore and reward.level <= levelAfter then
			table.insert(out, reward)
		end
	end
	return out
end

-- The next reward above `level`, or nil when every reward is unlocked.
function Progression.nextReward(level: number): LevelReward?
	if typeof(level) ~= "number" or level ~= level then
		return Progression.LevelRewards[1]
	end
	for _, reward in Progression.LevelRewards do
		if reward.level > level then
			return reward
		end
	end
	return nil
end

-- Armory catalog -------------------------------------------------------------------------------
-- One id per item (EQUIPMENT_SPEC.md section 1): the Registry / Gadgets def id, the saved loadout
-- value, the mesh and the icon all use it. Prices are Credits (section 5). `free` items are owned
-- by everyone from the start and can't be bought. `forSale = false` items come from elsewhere (the
-- day-7 daily charm). An item whose Registry / Gadgets def doesn't exist yet is hidden
-- (Progression.isAvailable), so the catalog can list weapons another session is still building.
--
-- `kind` is what the item is in game: "Weapon" (Primary / Secondary), "Melee", "Gadget", "Tracer"
-- or "Charm" (WeaponController reads kind == "Tracer" for tracer colours). `category` groups it:
-- "weapon" | "melee" | "gadget" | "cosmetic". `slot` is the loadout slot it equips into:
-- "Primary" | "Secondary" | "Melee" | "Gadget" (Gadget1 or Gadget2) | "Tracer" | "Charm".
-- `steps` (gadgets and powered melee) say in plain words what the item is for and how to use it.

export type ShopKind = "Weapon" | "Melee" | "Gadget" | "Tracer" | "Charm" | "Skin" | "Banner"
export type ShopCategory = "weapon" | "melee" | "gadget" | "cosmetic"

export type PowerInfo = {
	id: string, -- Powers.luau id
	name: string,
	color: Color3, -- power button / demo colour (Pulse amber, Slam cyan, Dash violet, Erupt orange)
	shape: string, -- "circle" | "dash" | "line" (the demo draws it)
	meters: number, -- radius (circle), dash length or line length, in metres
}

-- How a reward-only item is earned, as the Armory shows it: card subtitle, detail caption and state,
-- and the (disabled) button label.
export type EarnLabel = { card: string, caption: string, state: string, button: string }

export type ShopItem = {
	id: string,
	kind: ShopKind,
	category: ShopCategory,
	slot: string,
	displayName: string,
	role: string, -- short role label ("Shotgun", "Recon")
	description: string, -- one line
	price: number,
	free: boolean,
	forSale: boolean,
	icon: string, -- key into Config.Controls.Images.Icons (Kit.icon shows initials while it's empty)
	rarity: string, -- Standard | Common | Rare | Epic | Legendary (label only)
	steps: { string }?, -- usage steps (gadgets, powered melee)
	power: PowerInfo?,
	color: Color3?, -- tracers: the colour EffectsController draws your own shots with
	earn: EarnLabel?, -- reward-only items (forSale = false): how the Armory says the item is earned
	weapon: string?, -- skins: the weapon id the skin is for
	collection: string?, -- skins: collection name (Skins.Collections)
}

-- The Armory's view of a melee power, read from Powers.luau (the numbers the server hits with), so
-- the colour, the demo and the usage steps can never disagree with the game.
local function powerInfo(def: Powers.PowerDef): PowerInfo
	return {
		id = def.id,
		name = def.displayName,
		color = def.color,
		shape = string.lower(def.shape),
		meters = def.radius or def.length or 0,
	}
end

local POWERS: { [string]: PowerInfo } = {}
for id, def in Powers.all() do
	POWERS[id] = powerInfo(def)
end
Progression.Powers = POWERS

local function num(value: number): string
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	return string.format("%.1f", value)
end

-- Three plain usage steps for a powered melee, written from its Powers def. `noun` is what the
-- player holds ("blade", "baton", "axe").
local function powerSteps(noun: string, def: Powers.PowerDef): { string }
	local first = "Hold the " .. noun .. " (slot 3) and press POWER."
	local second: string
	local third: string
	if def.shape == "Dash" then
		second = "You dash up to " .. num(def.length or 0) .. " m ahead; solid cover stops you."
		third = num(def.damage) .. " damage to enemies along the path."
	elseif def.shape == "Line" then
		second = num(def.pulses or 1) .. " eruptions run " .. num(def.length or 0) .. " m ahead along a " .. num(def.width or 0) .. " m lane."
		third = num(def.damage) .. " damage per pulse; each pulse hits a target once."
	else
		second = "Strike the floor: a ring hits every enemy within " .. num(def.radius or 0) .. " m."
		third = num(def.damage) .. " damage to exposed enemies"
		local slow = def.slowFactor
		if slow and slow < 1 then
			third ..= " and a " .. num(math.floor((1 - slow) * 100 + 0.5)) .. "% slow for " .. num(def.slowSeconds or 0) .. " s"
		end
		third ..= "."
	end
	return { first, second, third .. " Cooldown " .. num(def.cooldown) .. " s." }
end

local NOUN_BY_ROLE: { [string]: string } = { Baton = "baton", Axe = "axe" }

type Entry = {
	kind: ShopKind,
	slot: string,
	name: string,
	role: string,
	description: string,
	price: number,
	rarity: string,
	icon: string,
	steps: { string }?,
	power: string?,
	forSale: boolean?,
	color: Color3?,
	earn: EarnLabel?,
	weapon: string?,
	collection: string?,
}

local CATEGORY: { [string]: ShopCategory } = {
	Weapon = "weapon",
	Melee = "melee",
	Gadget = "gadget",
	Tracer = "cosmetic",
	Charm = "cosmetic",
	Banner = "cosmetic",
	Skin = "cosmetic",
}

local entries: { [string]: Entry } = {
	-- Primary
	ar47_vandal = { kind = "Weapon", slot = "Primary", name = "AR-47 Vandal", role = "Assault Rifle", rarity = "Standard", icon = "rifle", price = 0, description = "Steady full-auto rifle that wins fights at every range." },
	r90_striker = { kind = "Weapon", slot = "Primary", name = "R-90 Striker", role = "SMG", rarity = "Common", icon = "rifle", price = 600, description = "Fastest fire and movement in the lineup; falls off early." },
	vx9_specter = { kind = "Weapon", slot = "Primary", name = "VX-9 Specter", role = "SMG", rarity = "Rare", icon = "rifle", price = 600, description = "A compact, high-mobility SMG built for fast, aggressive pushes." },
	sg12_breaker = { kind = "Weapon", slot = "Primary", name = "SG-12 Breaker", role = "Shotgun", rarity = "Rare", icon = "rifle", price = 1200, description = "One close blast ends a fight; useless past about 35 studs." },
	dmr14_hunter = { kind = "Weapon", slot = "Primary", name = "DMR-14 Hunter", role = "Marksman", rarity = "Rare", icon = "scope", price = 1200, description = "Two body hits, or one body and one head. Slow and punishing." },
	sr7_longshot = { kind = "Weapon", slot = "Primary", name = "SR-7 Longshot", role = "Sniper", rarity = "Epic", icon = "scope", price = 1500, description = "Bolt-action sniper that holds a long lane on its own." },
	-- Secondary
	titan12 = { kind = "Weapon", slot = "Secondary", name = "Titan-12", role = "Pistol", rarity = "Standard", icon = "pistol", price = 0, description = "Fast-handling sidearm. Four body hits." },
	p9_sidekick = { kind = "Weapon", slot = "Secondary", name = "P-9 Sidekick", role = "Pistol", rarity = "Common", icon = "pistol", price = 400, description = "Light, quick pistol for finishing a fight after a reload." },
	m45_enforcer = { kind = "Weapon", slot = "Secondary", name = "M45 Enforcer", role = "Heavy Pistol", rarity = "Rare", icon = "pistol", price = 700, description = "Heavy-hitting pistol with a slower, harder kick." },
	-- Melee
	shadow_tanto = { kind = "Melee", slot = "Melee", name = "Shadow Tanto", role = "Knife", rarity = "Standard", icon = "knife", price = 0, power = "shadow_dash", description = "Standard-issue blade with the Shadow Dash power." },
	tactical_baton = { kind = "Melee", slot = "Melee", name = "Tactical Baton", role = "Baton", rarity = "Common", icon = "knife", price = 450, power = "kinetic_pulse", description = "Extending baton that slams out a Kinetic Pulse." },
	phantom_karambit = { kind = "Melee", slot = "Melee", name = "Phantom Karambit", role = "Knife", rarity = "Rare", icon = "knife", price = 500, description = "Curved karambit. Quick swings, close reach." },
	raven_blade = { kind = "Melee", slot = "Melee", name = "Raven Blade", role = "Knife", rarity = "Rare", icon = "knife", price = 500, description = "Black-feather combat knife. Quick swings, close reach." },
	obsidian_blade = { kind = "Melee", slot = "Melee", name = "Obsidian Blade", role = "Blade", rarity = "Epic", icon = "knife", price = 650, power = "magma_eruption", description = "Volcanic blade that splits the floor with Magma Eruption." },
	crimson_fang = { kind = "Melee", slot = "Melee", name = "Crimson Fang", role = "Blade", rarity = "Epic", icon = "knife", price = 650, power = "shadow_dash", description = "Serrated blade with the Shadow Dash power." },
	frost_axe = { kind = "Melee", slot = "Melee", name = "Frost Axe", role = "Axe", rarity = "Legendary", icon = "knife", price = 900, power = "glacial_slam", description = "Ice axe whose Glacial Slam damages and slows everyone around the impact." },
	-- Gadgets
	recon_drone = { kind = "Gadget", slot = "Gadget", name = "Recon Drone", role = "Recon", rarity = "Standard", icon = "drone", price = 0, description = "Scout the next room from a live camera feed.", steps = {
		"Equip it in slot 4 and press FIRE to launch.",
		"Fly with the stick; enemies it sees are marked for your team.",
		"Press EXIT or let the battery run out to return.",
	} },
	breach_charge = { kind = "Gadget", slot = "Gadget", name = "Breaching Charge", role = "Breach", rarity = "Standard", icon = "charge", price = 0, description = "Clamps onto a wall and blows a path through breakable cover.", steps = {
		"Equip it in slot 4 and aim at a wall or door.",
		"Press FIRE to clamp the charge on.",
		"It arms and blows a hole through breakable cover.",
	} },
	field_medkit = { kind = "Gadget", slot = "Gadget", name = "Field Medkit", role = "Healing", rarity = "Common", icon = "medkit", price = 500, description = "Restore up to 25 HP over 2 seconds. Taking damage interrupts healing. One charge per life.", steps = {
		"Equip it in slot 4: every life starts with 1 charge.",
		"Hold slot 4 and press FIRE to heal up to 25 HP over 2 s.",
		"Taking damage stops the heal and uses up the charge.",
	} },
	decoy_projector = { kind = "Gadget", slot = "Gadget", name = "Decoy Projector", role = "Deception", rarity = "Rare", icon = "decoy", price = 1200, description = "Projects a hologram of you that draws enemy attention and fire.", steps = {
		"Equip it in slot 4 and aim where the decoy should stand.",
		"Press FIRE: a hologram of you forms there.",
		"Enemies that shoot it give away their position.",
	} },
	ghost_module = { kind = "Gadget", slot = "Gadget", name = "Ghost Module", role = "Stealth", rarity = "Epic", icon = "ghost", price = 1500, description = "Near-invisible to enemies for 8 s, rising to 24.6 s from level 10 to 20 or with Credits upgrades. Firing, damage or a power breaks it.", steps = {
		"Equip it in slot 4 and press FIRE.",
		"You fade almost invisible to enemies (8 s, longer with level and upgrades).",
		"Firing, taking damage or using equipment ends it.",
	} },
	-- Cosmetics
	banner_ember = { kind = "Banner", slot = "Banner", name = "Caldera Glow", role = "Player banner", rarity = "Rare", icon = "banner_ember", collection = "Ember Isle", price = 300, color = Color3.fromRGB(255, 127, 58), description = "The crater at sundown. Displays in Operators and match results." },
	banner_frost = { kind = "Banner", slot = "Banner", name = "Polar Signal", role = "Player banner", rarity = "Rare", icon = "banner_frost", collection = "Frostline", price = 300, color = Color3.fromRGB(94, 225, 250), description = "An arctic skyline for Operators and match results." },
	banner_bloom = { kind = "Banner", slot = "Banner", name = "Violet Hour", role = "Player banner", rarity = "Rare", icon = "banner_bloom", collection = "Monastery", price = 300, color = Color3.fromRGB(220, 159, 255), description = "The greenhouse at dusk. Displays in Operators and match results." },
	banner_district09 = { kind = "Banner", slot = "Banner", name = "District 09", role = "Player banner", rarity = "Common", icon = "banner_district09", price = 0, forSale = false, color = Color3.fromRGB(255, 212, 97), description = "Reach level 2 to display District 09 in Operators and match results.",
		earn = { card = "LEVEL REWARD", caption = "LEVEL 2", state = "LVL 2", button = "REACH LEVEL 2" } },
	charm_ember_core = { kind = "Charm", slot = "Charm", name = "Ember Core", role = "Charm", rarity = "Rare", icon = "charm_ember_core", price = 450, collection = "Landmarks", color = Color3.fromRGB(255, 102, 35), description = "A molten crystal from the rim of Ember Isle. Wear it in HQ." },
	charm_frost_star = { kind = "Charm", slot = "Charm", name = "Frost Star", role = "Charm", rarity = "Epic", icon = "charm_frost_star", price = 750, collection = "Landmarks", color = Color3.fromRGB(92, 218, 255), description = "A six-point ice star from Frostline. Wear it in HQ." },
	pet_Aerie = { kind = "Charm", slot = "Charm", name = "Aerie", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 6000, collection = "Companions", color = Color3.fromRGB(81, 212, 202), description = "Ride / Sky Sight / Slam." },
	pet_Buoy = { kind = "Charm", slot = "Charm", name = "Buoy", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 5000, collection = "Companions", color = Color3.fromRGB(81, 212, 202), description = "Radar / Wall Climb / Rope." },
	pet_Brineback = { kind = "Charm", slot = "Charm", name = "Brineback", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 6500, collection = "Companions", color = Color3.fromRGB(81, 212, 202), description = "Venom / Crystal Stomp / Death Cloud." },
	pet_Cairn = { kind = "Charm", slot = "Charm", name = "Cairn", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 8500, collection = "Companions", color = Color3.fromRGB(81, 212, 202), description = "Charge / Horn Strike / Violet Gaze." },
	pet_Frostfang = { kind = "Charm", slot = "Charm", name = "Frostfang", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 8500, collection = "Companions", color = Color3.fromRGB(150, 166, 255), description = "Moon Howl / Shadow Pounce / Frost Fang." },
	pet_Anubis = { kind = "Charm", slot = "Charm", name = "Anubis", role = "Companion", rarity = "Epic", icon = "charm_signal_tag", price = 8500, collection = "Companions", color = Color3.fromRGB(255, 205, 96), description = "Pulse Scan / EMP Bite / Judgment Beam." },
	charm_glass_bloom = { kind = "Charm", slot = "Charm", name = "Glass Bloom", role = "Charm", rarity = "Epic", icon = "charm_glass_bloom", price = 750, collection = "Landmarks", color = Color3.fromRGB(221, 132, 255), description = "A violet flower from the Monastery greenhouse. Wear it in HQ." },
	tracer_default = { kind = "Tracer", slot = "Tracer", name = "Standard Tracer", role = "Tracer", rarity = "Standard", icon = "bullet", price = 0, description = "The issue tracer. Warm white rounds.", color = Color3.fromRGB(255, 236, 200) },
	tracer_cyan = { kind = "Tracer", slot = "Tracer", name = "Cyan Tracer", role = "Tracer", rarity = "Common", icon = "bullet", price = 300, description = "Cold cyan rounds that read clearly against warm maps.", color = Color3.fromRGB(63, 208, 224) },
	tracer_crimson = { kind = "Tracer", slot = "Tracer", name = "Crimson Tracer", role = "Tracer", rarity = "Common", icon = "bullet", price = 300, description = "Deep red rounds. Cosmetic only.", color = Color3.fromRGB(226, 44, 52) },
	tracer_violet = { kind = "Tracer", slot = "Tracer", name = "Violet Tracer", role = "Tracer", rarity = "Rare", icon = "bullet", price = 450, description = "Electric violet rounds. Cosmetic only.", color = Color3.fromRGB(160, 86, 255) },
	tracer_gold = { kind = "Tracer", slot = "Tracer", name = "Gold Tracer", role = "Tracer", rarity = "Epic", icon = "bullet", price = 900, description = "Molten gold rounds for operators who want to be seen.", color = Color3.fromRGB(255, 196, 40) },
	charm_signal_tag = { kind = "Charm", slot = "Charm", name = "Signal Tag", role = "Charm", rarity = "Epic", icon = "charm_signal_tag", price = 0, forSale = false, description = "Day-7 daily supplies reward. Cosmetic only.",
		earn = { card = "DAILY REWARD", caption = "DAILY\nREWARD", state = "DAY 7", button = "CLAIM ON DAY 7" } },
	charm_starter_crest = { kind = "Charm", slot = "Charm", name = "Starter Crest", role = "Charm", rarity = "Epic", icon = "charm_signal_tag", price = 0, forSale = false, description = "Starter Pack exclusive. Cosmetic only.",
		earn = { card = "STARTER PACK", caption = "STARTER\nPACK", state = "PACK", button = "IN THE STARTER PACK" } },
	-- Weapon mastery charms (Part 2 step 2): level 10 with any weapon of the family (shared/Mastery.luau).
	charm_obsidian_tag = { kind = "Charm", slot = "Charm", name = "Obsidian Tag", role = "Charm", rarity = "Epic", icon = "charm_signal_tag", price = 0, forSale = false, description = "Mastery 10 with the AR-47, R-90 or VX-9. Cosmetic only.",
		earn = { card = "MASTERY REWARD", caption = "MASTERY\nREWARD", state = "LVL 10", button = "RIFLE / SMG MASTERY 10" } },
	charm_desert_compass = { kind = "Charm", slot = "Charm", name = "Desert Compass", role = "Charm", rarity = "Epic", icon = "charm_signal_tag", price = 0, forSale = false, description = "Mastery 10 with the SG-12, DMR-14 or SR-7. Cosmetic only.",
		earn = { card = "MASTERY REWARD", caption = "MASTERY\nREWARD", state = "LVL 10", button = "LONG GUN MASTERY 10" } },
	charm_arctic_fang = { kind = "Charm", slot = "Charm", name = "Arctic Fang", role = "Charm", rarity = "Epic", icon = "charm_signal_tag", price = 0, forSale = false, description = "Mastery 10 with the Titan-12, P-9 or M45. Cosmetic only.",
		earn = { card = "MASTERY REWARD", caption = "MASTERY\nREWARD", state = "LVL 10", button = "SIDEARM MASTERY 10" } },
	charm_crimson_skull = { kind = "Charm", slot = "Charm", name = "Crimson Skull", role = "Charm", rarity = "Legendary", icon = "charm_signal_tag", price = 0, forSale = false, description = "Mastery 10 with any melee weapon. Cosmetic only.",
		earn = { card = "MASTERY REWARD", caption = "MASTERY\nREWARD", state = "LVL 10", button = "MELEE MASTERY 10" } },
}

-- Free items: owned by everyone from the start (EQUIPMENT_SPEC.md section 5).
local FREE: { [string]: boolean } = {
	ar47_vandal = true,
	titan12 = true,
	shadow_tanto = true,
	recon_drone = true,
	breach_charge = true,
	tracer_default = true,
}

-- Weapon skins (shared/Skins.luau): one Armory entry each, listed under COSMETICS.
local SEASON_PASS_EARN: EarnLabel = { card = "SEASON 01 PASS", caption = "SEASON 01\nPASS", state = "PASS", button = "SEASON 01 PASS REWARD" }
for _, skin in Skins.List do
	local weaponEntry = entries[skin.weapon]
	entries[skin.id] = {
		kind = "Skin",
		slot = "Skin",
		name = skin.name,
		role = (if weaponEntry then weaponEntry.name else skin.weapon) .. " skin",
		rarity = skin.rarity,
		icon = if weaponEntry then weaponEntry.icon else "rifle",
		price = skin.price,
		forSale = skin.forSale,
		description = skin.description .. " " .. skin.collection .. " collection. Cosmetic only.",
		earn = if skin.forSale then nil else SEASON_PASS_EARN,
		weapon = skin.weapon,
		collection = skin.collection,
	}
end

local catalog: { [string]: ShopItem } = {}
for id, e in entries do
	local free = FREE[id] == true
	-- A melee's power: the Registry def's `power` (Powers.forWeapon), else the entry's.
	local powerDef: Powers.PowerDef? = nil
	if e.kind == "Melee" then
		powerDef = Powers.forWeapon(id) or Powers.get(e.power)
	end
	local steps = e.steps
	if steps == nil and powerDef then
		steps = powerSteps(NOUN_BY_ROLE[e.role] or "blade", powerDef)
	end
	catalog[id] = {
		id = id,
		kind = e.kind,
		category = CATEGORY[e.kind],
		slot = e.slot,
		displayName = e.name,
		role = e.role,
		description = e.description,
		price = if free then 0 else e.price,
		free = free,
		forSale = not free and e.forSale ~= false,
		icon = e.icon,
		rarity = e.rarity,
		steps = steps,
		power = if powerDef then POWERS[powerDef.id] else nil,
		color = e.color,
		earn = e.earn,
		weapon = e.weapon,
		collection = e.collection,
	}
end

Progression.ShopCatalog = catalog

-- Display order inside each Armory tab (free first, then by price).
Progression.ShopOrder = {
	"ar47_vandal", "r90_striker", "vx9_specter", "sg12_breaker", "dmr14_hunter", "sr7_longshot",
	"titan12", "p9_sidekick", "m45_enforcer",
	"shadow_tanto", "tactical_baton", "phantom_karambit", "raven_blade", "obsidian_blade", "crimson_fang", "frost_axe",
	"recon_drone", "breach_charge", "field_medkit", "decoy_projector", "ghost_module",
	"ar47_vandal_desert_line", "ar47_vandal_arctic_ghost", "ar47_vandal_crimson_authority", "ar47_vandal_obsidian",
	"p9_sidekick_desert_line", "p9_sidekick_arctic_ghost", "p9_sidekick_crimson_authority", "p9_sidekick_obsidian",
	"tracer_default", "tracer_cyan", "tracer_crimson", "tracer_violet", "tracer_gold", "charm_signal_tag", "charm_starter_crest",
	"charm_obsidian_tag", "charm_desert_compass", "charm_arctic_fang", "charm_crimson_skull",
	"pet_Aerie", "pet_Buoy", "pet_Brineback", "pet_Cairn", "pet_Frostfang", "pet_Anubis",
	"charm_ember_core", "charm_frost_star", "charm_glass_bloom",
	"banner_district09", "banner_ember", "banner_frost", "banner_bloom",
} :: { string }

-- Armory tabs: tab id -> the item slots it lists.
Progression.ShopTabs = {
	Primary = { "Primary" },
	Secondary = { "Secondary" },
	Melee = { "Melee" },
	Gadgets = { "Gadget" },
	Cosmetics = { "Skin", "Tracer", "Charm", "Banner" },
} :: { [string]: { string } }

Progression.MaxCartItems = 10

function Progression.shopItem(id: string): ShopItem?
	if typeof(id) ~= "string" then
		return nil
	end
	return catalog[id]
end

function Progression.isFree(id: string): boolean
	local item = Progression.shopItem(id)
	return item ~= nil and item.free
end

-- True when the game has the item: weapons and melee need a Registry def in that slot, gadgets a
-- Gadgets def; cosmetics are always available. Unavailable items are hidden and can't be bought.
function Progression.isAvailable(id: string): boolean
	local item = Progression.shopItem(id)
	if item == nil then
		return false
	end
	if item.kind == "Weapon" or item.kind == "Melee" then
		local def = Registry.get(id)
		return def ~= nil and def.slot == item.slot
	elseif item.kind == "Gadget" then
		return Gadgets.get(id) ~= nil
	end
	return true
end

-- True when the item can be bought: available, for sale, not free.
function Progression.isForSale(id: string): boolean
	local item = Progression.shopItem(id)
	return item ~= nil and item.forSale and not item.free and Progression.isAvailable(id)
end

-- True when the item is free or in the owned set.
function Progression.owns(owned: { [string]: boolean }?, id: string): boolean
	if Progression.isFree(id) then
		return true
	end
	return owned ~= nil and owned[id] == true
end

-- Available items for a loadout slot ("Primary" | "Secondary" | "Melee" | "Gadget" | "Tracer" |
-- "Charm"), in display order.
function Progression.itemsForSlot(slot: string): { ShopItem }
	local out: { ShopItem } = {}
	for _, id in Progression.ShopOrder do
		local item = catalog[id]
		if item and item.slot == slot and Progression.isAvailable(id) then
			table.insert(out, item)
		end
	end
	return out
end

-- Available items for an Armory tab (Progression.ShopTabs), in display order.
function Progression.itemsForTab(tab: string): { ShopItem }
	local slots = Progression.ShopTabs[tab]
	local out: { ShopItem } = {}
	if slots == nil then
		return out
	end
	for _, id in Progression.ShopOrder do
		local item = catalog[id]
		if item and table.find(slots, item.slot) ~= nil and Progression.isAvailable(id) then
			table.insert(out, item)
		end
	end
	return out
end

-- Stat bars ---------------------------------------------------------------------------------------
-- Four 0..1 bars for the Armory (damage, fire rate, accuracy, mobility), derived from the Registry
-- def so they can never disagree with the numbers the server uses. Melee shows swing speed and
-- reach instead of fire rate and accuracy. Gadgets and cosmetics have no bars (nil).
Progression.StatScale = {
	Damage = 60, -- damage per shot (all pellets) that fills the bar
	FireRate = 900, -- rpm that fills the bar
	SwingRate = 150, -- swings per minute that fill the bar
	Reach = 10, -- melee studs that fill the bar
	SpreadAds = 5, -- degrees of ADS spread that empty that part of the accuracy bar
	SpreadHip = 8,
	Range = 700, -- studs that fill the range part of the accuracy bar
	MoveLow = 0.85, -- moveSpeed at an empty mobility bar
	MoveSpan = 0.3, -- moveSpeed above MoveLow that fills it
}

export type StatBar = { label: string, value: number }

local function bar(value: number): number
	if value ~= value then
		return 0
	end
	return math.clamp(value, 0.04, 1)
end

function Progression.statBars(id: string): { StatBar }?
	local item = Progression.shopItem(id)
	if item == nil or (item.kind ~= "Weapon" and item.kind ~= "Melee") then
		return nil
	end
	local def = Registry.get(id)
	if def == nil then
		return nil
	end
	local k = Progression.StatScale
	local mobility = bar((def.moveSpeed - k.MoveLow) / k.MoveSpan)
	local melee = def.melee
	if def.fireMode == "Melee" and melee then
		local swings = if melee.swingSeconds > 0 then 60 / melee.swingSeconds else 0
		return {
			{ label = "DAMAGE", value = bar(def.damage / k.Damage) },
			{ label = "SWING SPEED", value = bar(swings / k.SwingRate) },
			{ label = "REACH", value = bar(melee.range / k.Reach) },
			{ label = "MOBILITY", value = mobility },
		}
	end
	local perShot = def.damage * math.max(def.pellets, 1)
	local accuracy = 0.5 * (1 - math.min(def.spreadAds / k.SpreadAds, 1))
		+ 0.2 * (1 - math.min(def.spreadHip / k.SpreadHip, 1))
		+ 0.3 * math.min(def.range / k.Range, 1)
	return {
		{ label = "DAMAGE", value = bar(perShot / k.Damage) },
		{ label = "FIRE RATE", value = bar(def.rpm / k.FireRate) },
		{ label = "ACCURACY", value = bar(accuracy) },
		{ label = "MOBILITY", value = mobility },
	}
end

-- Daily supplies -------------------------------------------------------------------------------
-- A seven-day streak (EQUIPMENT_SPEC.md section 6): 50 / 75 / 100 / 125 / 150 / 200 CR, and on day 7
-- the Signal Tag charm plus 250 CR. A claim opens CooldownSeconds after the last one; a streak whose
-- last claim is GraceSeconds old (a day missed) restarts at day 1. After day 7 the next claim is
-- day 1 again. The profile keeps dailyStreak (claims in the current streak, 0..7) and
-- dailyClaimedAt (server time); DataService mirrors DailyDay / DailyReadyAt / DailyResetAt.

export type DailyReward = { credits: number, item: string? }

Progression.Daily = {
	Rewards = {
		{ credits = 50 },
		{ credits = 75 },
		{ credits = 100 },
		{ credits = 125 },
		{ credits = 150 },
		{ credits = 200 },
		{ credits = 250, item = "charm_signal_tag" },
	} :: { DailyReward },
	CooldownSeconds = Config.Shop.DailyCooldownHours * 3600,
	GraceSeconds = 48 * 3600,
}

-- Kept for older callers: the first day's Credits and the claim cooldown.
Progression.DailySupplies = {
	credits = Progression.Daily.Rewards[1].credits,
	cooldownSeconds = Progression.Daily.CooldownSeconds,
}

local function finite(value: any): number
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value == -math.huge then
		return 0
	end
	return value
end

-- (day, readyAt, resetAt) for a profile at server time `now`:
--   day      1..7, the day the next claim pays;
--   readyAt  server time the next claim opens (0 = now);
--   resetAt  server time the streak restarts at day 1 if nothing is claimed (0 = no streak).
function Progression.dailyStatus(streak: number, claimedAt: number, now: number): (number, number, number)
	local s = math.floor(finite(streak))
	local at = finite(claimedAt)
	local daily = Progression.Daily
	local days = #daily.Rewards
	if s <= 0 or at <= 0 or finite(now) >= at + daily.GraceSeconds then
		return 1, 0, 0
	end
	return (s % days) + 1, at + daily.CooldownSeconds, at + daily.GraceSeconds
end

-- The reward for a streak day (1..7).
function Progression.dailyReward(day: number): DailyReward
	local rewards = Progression.Daily.Rewards
	local index = math.clamp(math.floor(finite(day)), 1, #rewards)
	return rewards[index]
end

-- Server time (workspace:GetServerTimeNow, Unix seconds) when the next claim opens; 0 = now.
function Progression.dailyReadyAt(claimedAt: number): number
	local at = finite(claimedAt)
	if at <= 0 then
		return 0
	end
	return at + Progression.Daily.CooldownSeconds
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
	charm = "",
	banner = "",
} :: { [string]: string }

-- Every free item id (DataService grants them to every profile).
function Progression.freeItems(): { string }
	local out: { string } = {}
	for id in FREE do
		table.insert(out, id)
	end
	table.sort(out)
	return out
end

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
	reduceMotion = { kind = "boolean", default = false, label = "Reduce motion" },
}
Progression.Settings = settingsSchema

Progression.SettingsOrder = { "touchSensitivity", "adsSensitivity", "fov", "masterVolume", "autoSprint", "leftFire", "reduceMotion" } :: { string }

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
