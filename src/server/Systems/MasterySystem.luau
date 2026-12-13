--!strict
-- BLACKLINE weapon mastery (Part 2 step 2, docs/blackline/PART2_PLAN.md).
-- Every elimination StatsSystem counts (live, deduped, never a self-kill) carries the weapon or melee
-- power that made it. Mastery.weaponForSource maps that to one of the 16 loadout weapons and the weapon
-- gains Mastery.XpPerKill. Crossing a reward level pays it once, inside the same profile update:
-- Credits, or the weapon family's charm (Credits instead when the charm is already owned). The level is
-- never stored, only derived from the XP (shared/Mastery.luau), so a reward can only be paid when the
-- XP crosses its level, which happens once.
-- Profile field `mastery` = { [weaponId] = xp }. Mirrored to the player attribute "Mastery" (JSON).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Mastery = require(Shared.Mastery)
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Registry = require(Shared.Weapons.Registry)
local DataService = require(script.Parent.DataService)
local StatsSystem = require(script.Parent.StatsSystem)
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] reward gate

local MasterySystem = {}

local function mirror(player: Player, profile: any)
	player:SetAttribute("Mastery", HttpService:JSONEncode(profile.mastery or {}))
end

local function weaponName(id: string): string
	local def = Registry.get(id)
	return if def then def.displayName else id
end

local function charmName(id: string): string
	local item = Progression.shopItem(id)
	return if item then item.displayName else id
end

-- Adds mastery XP to one weapon and pays every reward level crossed. Returns the notice lines.
function MasterySystem.addXp(player: Player, weaponId: string, amount: number): { string }
	local lines: { string } = {}
	if not Mastery.isWeapon(weaponId) or amount <= 0 then
		return lines
	end
	DataService.update(player, function(profile: any)
		profile.mastery = profile.mastery or {}
		local before = profile.mastery[weaponId] or 0
		local after = math.min(before + math.floor(amount), Mastery.xpForLevel(Mastery.MaxLevel))
		profile.mastery[weaponId] = after
		local oldLevel, newLevel = Mastery.levelFromXp(before), Mastery.levelFromXp(after)
		for level = oldLevel + 1, newLevel do
			local reward = Mastery.rewardAt(level)
			local text = weaponName(weaponId) .. " mastery " .. level
			if reward then
				local charm = if reward.charm then Mastery.FamilyCharm[weaponId] else nil
				if charm and not profile.owned[charm] then
					profile.owned[charm] = true
					text ..= ": " .. charmName(charm) .. " unlocked"
				else
					profile.credits += reward.credits
					text ..= ": +" .. reward.credits .. " Credits"
				end
				if level == Mastery.MaxLevel then
					text ..= " (MASTERED)"
				end
			end
			-- One line per reward level, plus the level reached (plain levels in between are skipped).
			if reward or level == newLevel then
				table.insert(lines, text)
			end
		end
	end)
	if #lines > 0 then
		Net.event("FlowNotice"):FireClient(player, "Mastery", table.concat(lines, "\n"))
	end
	return lines
end

-- The weapon a kill counts for: the source weapon, or the melee whose power made the kill.
function MasterySystem.weaponFor(player: Player, sourceId: string?): string?
	return Mastery.weaponForSource(sourceId, player:GetAttribute("Equipped_Melee"))
end

function MasterySystem.init()
	DataService.Changed:Connect(mirror)
	for _, player in Players:GetPlayers() do
		local profile = DataService.get(player)
		if profile then
			mirror(player, profile)
		end
	end
end

function MasterySystem.start()
	StatsSystem.KillCounted:Connect(function(player: Player, _victim: Model, weaponId: string?)
		if Gate.rewardsBlocked(player) then
			return -- [Creator] test session or a public creator: no mastery XP
		end
		local weapon = MasterySystem.weaponFor(player, weaponId)
		if weapon then
			local ok, err = pcall(MasterySystem.addXp, player, weapon, Mastery.XpPerKill)
			if not ok then
				warn("[Blackline] mastery failed for " .. player.Name .. ": " .. tostring(err))
			end
		end
	end)
end

return MasterySystem
