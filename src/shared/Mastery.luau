--!strict
-- BLACKLINE weapon mastery (Part 2 step 2, docs/blackline/PART2_PLAN.md).
-- Every pickable weapon (Registry.Options, 16 ids) levels 1-20 from eliminations made with it.
-- The profile stores total mastery XP per weapon id; the level is always derived from it here, so
-- the server (MasterySystem) and the client (ProgressPanel) agree. Rewards are cosmetic or Credits:
-- one charm per weapon family at level 10 (the Part 2 lane charms), Credits at 5 / 15 / 20.

local Registry = require(script.Parent.Weapons.Registry)

local Mastery = {}

Mastery.MaxLevel = 20
Mastery.XpPerKill = 100

-- XP from level L to L+1: 200, 250, 300 ... (12,350 total to reach 20, about 124 eliminations).
function Mastery.xpToNext(level: number): number
	if level >= Mastery.MaxLevel then
		return 0
	end
	return 200 + 50 * (level - 1)
end

-- Total XP needed to stand at `level`.
function Mastery.xpForLevel(level: number): number
	local n = math.clamp(math.floor(level), 1, Mastery.MaxLevel) - 1
	return 200 * n + 50 * n * (n - 1) // 2
end

function Mastery.levelFromXp(xp: number): number
	local level = 1
	while level < Mastery.MaxLevel and xp >= Mastery.xpForLevel(level + 1) do
		level += 1
	end
	return level
end

-- (level, xp into this level, xp this level needs; 0 at max)
function Mastery.progress(xp: number): (number, number, number)
	local level = Mastery.levelFromXp(xp)
	return level, xp - Mastery.xpForLevel(level), Mastery.xpToNext(level)
end

-- Weapon families: which mastery charm a weapon earns at level 10.
Mastery.FamilyCharm = {
	ar47_vandal = "charm_obsidian_tag",
	r90_striker = "charm_obsidian_tag",
	vx9_specter = "charm_obsidian_tag",
	sg12_breaker = "charm_desert_compass",
	dmr14_hunter = "charm_desert_compass",
	sr7_longshot = "charm_desert_compass",
	titan12 = "charm_arctic_fang",
	p9_sidekick = "charm_arctic_fang",
	m45_enforcer = "charm_arctic_fang",
	shadow_tanto = "charm_crimson_skull",
	phantom_karambit = "charm_crimson_skull",
	raven_blade = "charm_crimson_skull",
	frost_axe = "charm_crimson_skull",
	tactical_baton = "charm_crimson_skull",
	obsidian_blade = "charm_crimson_skull",
	crimson_fang = "charm_crimson_skull",
} :: { [string]: string }

export type Reward = { level: number, credits: number, charm: boolean, label: string }

-- Level rewards. `charm` = the weapon's family charm (Credits instead if it is already owned).
Mastery.Rewards = {
	{ level = 5, credits = 300, charm = false, label = "300 Credits" },
	{ level = 10, credits = 500, charm = true, label = "Family charm" },
	{ level = 15, credits = 750, charm = false, label = "750 Credits" },
	{ level = 20, credits = 1500, charm = false, label = "1,500 Credits + MASTERED" },
} :: { Reward }

function Mastery.rewardAt(level: number): Reward?
	for _, r in Mastery.Rewards do
		if r.level == level then
			return r
		end
	end
	return nil
end

function Mastery.nextReward(level: number): Reward?
	for _, r in Mastery.Rewards do
		if r.level > level then
			return r
		end
	end
	return nil
end

-- Every weapon that has mastery, in loadout order (Primary, Secondary, Melee).
function Mastery.weapons(): { string }
	local list = {}
	for _, slot in { "Primary", "Secondary", "Melee" } do
		for _, id in (Registry.Options :: any)[slot] do
			table.insert(list, id)
		end
	end
	return list
end

function Mastery.isWeapon(id: any): boolean
	return typeof(id) == "string" and Mastery.FamilyCharm[id] ~= nil
end

-- Which weapon a kill source belongs to: a weapon id itself, or a melee power id (kinetic_pulse ...)
-- mapped back to its melee. Powers shared by two melees (shadow_dash) go to `equippedMelee` when it
-- is one of them. Drones, vehicles and hazards return nil (no mastery).
function Mastery.weaponForSource(sourceId: any, equippedMelee: any): string?
	if Mastery.isWeapon(sourceId) then
		return sourceId
	end
	if typeof(sourceId) ~= "string" then
		return nil
	end
	local found: string? = nil
	for _, id in (Registry.Options :: any).Melee do
		local def = Registry.get(id)
		if def and def.power == sourceId then
			if id == equippedMelee then
				return id
			end
			found = found or id
		end
	end
	return found
end

function Mastery.isMelee(id: string): boolean
	local def = Registry.get(id)
	return def ~= nil and def.category == "Melee"
end

return Mastery
