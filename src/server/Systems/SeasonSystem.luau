--!strict
-- BLACKLINE season pass (Part 2 step 4). Definitions: shared/Season.luau.
-- Season XP = profile XP gained while the season runs: every DataService change compares
-- profile.xp with the last value seen and adds the difference. Reaching a tier pays its free reward,
-- and its premium reward when the player owns the season's premium product (a receipt for
-- Season.premiumProductId; PurchaseSystem grants it). Buying premium later pays every premium tier
-- already reached. An item reward the player already owns pays its Credits instead.
-- Profile field `season` = { id, xp, lastXp, paidFree, paidPremium }; a new season id starts fresh.
-- Mirrored to the player attribute "Season" (JSON) for the SEASON window.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Season = require(Shared.Season)
local DataService = require(script.Parent.DataService)

local SeasonSystem = {}

local pending: { [Player]: boolean } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

function SeasonSystem.isPremium(profile: any, def: Season.Def): boolean
	if def.premiumProductId == 0 then
		return false
	end
	for _, productId in profile.receipts or {} do
		if productId == def.premiumProductId then
			return true
		end
	end
	return false
end

-- The profile's state for `def` (fresh when the stored one belongs to another season).
local function state(profile: any, def: Season.Def): any
	local s = profile.season
	if typeof(s) ~= "table" or s.id ~= def.id then
		s = { id = def.id, xp = 0, lastXp = profile.xp, paidFree = 0, paidPremium = 0 }
		profile.season = s
	end
	return s
end

local function needsWork(profile: any, def: Season.Def): boolean
	local s = profile.season
	if typeof(s) ~= "table" or s.id ~= def.id then
		return true
	end
	if profile.xp > s.lastXp then
		return true
	end
	local tier = Season.tierFor(def, s.xp)
	return s.paidFree < tier or (s.paidPremium < tier and SeasonSystem.isPremium(profile, def))
end

local function pay(profile: any, reward: Season.Reward): string
	if reward.item and not Progression.owns(profile.owned, reward.item) then
		profile.owned[reward.item] = true
		return reward.label
	end
	profile.credits += reward.credits
	return string.format("%d CR", reward.credits)
end

-- Adds season XP (on top of tracked profile XP) and pays tiers reached. Returns the notice lines.
local function settle(player: Player, extraXp: number?): { string }
	pending[player] = nil
	local def = Season.current(now())
	local lines: { string } = {}
	if def == nil or player.Parent == nil then
		return lines
	end
	DataService.update(player, function(profile: any)
		local s = state(profile, def)
		local gained = math.max(0, profile.xp - s.lastXp)
		s.lastXp = profile.xp
		s.xp = math.min(s.xp + gained + math.max(0, math.floor(extraXp or 0)), def.tiers * def.xpPerTier)
		local tier = Season.tierFor(def, s.xp)
		for t = s.paidFree + 1, tier do
			table.insert(lines, string.format("Tier %d: %s", t, pay(profile, def.free[t])))
		end
		s.paidFree = math.max(s.paidFree, tier)
		if SeasonSystem.isPremium(profile, def) then
			for t = s.paidPremium + 1, tier do
				table.insert(lines, string.format("Tier %d premium: %s", t, pay(profile, def.premium[t])))
			end
			s.paidPremium = math.max(s.paidPremium, tier)
		end
	end)
	if #lines > 0 then
		local shown = if #lines > 4 then { lines[1], lines[2], "...", lines[#lines] } else lines
		Net.event("FlowNotice"):FireClient(player, "Season", def.name .. "\n" .. table.concat(shown, "\n"))
	end
	return lines
end

local function mirror(player: Player, profile: any)
	local def = Season.current(now())
	if def == nil then
		player:SetAttribute("Season", "")
		return
	end
	local s = profile.season
	local fresh = typeof(s) ~= "table" or s.id ~= def.id
	local xp = if fresh then 0 else s.xp
	player:SetAttribute("Season", HttpService:JSONEncode({
		id = def.id,
		xp = xp,
		tier = Season.tierFor(def, xp),
		paidFree = if fresh then 0 else s.paidFree,
		paidPremium = if fresh then 0 else s.paidPremium,
		premium = SeasonSystem.isPremium(profile, def),
	}))
end

local function onChanged(player: Player, profile: any)
	mirror(player, profile)
	local def = Season.current(now())
	if def and not pending[player] and needsWork(profile, def) then
		pending[player] = true
		task.defer(settle, player)
	end
end

-- Dev / tests: season XP without profile XP.
function SeasonSystem.addXp(player: Player, amount: number): { string }
	return settle(player, amount)
end

function SeasonSystem.init()
	DataService.Changed:Connect(onChanged)
	for _, player in Players:GetPlayers() do
		local profile = DataService.get(player)
		if profile then
			onChanged(player, profile)
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		pending[player] = nil
	end)
end

return SeasonSystem
