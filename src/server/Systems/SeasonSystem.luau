--!strict
-- BLACKLINE season pass (Part 2 step 4). Definitions: shared/Season.luau.
-- Season XP = profile XP gained while the season runs: every DataService change compares
-- profile.xp with the last value seen and adds the difference. Reaching a tier pays its free reward,
-- and its premium reward when the player owns the season's premium product (a receipt for
-- Season.premiumProductId; PurchaseSystem grants it). Buying premium later pays every premium tier
-- already reached. An item reward the player already owns pays its Credits instead.
-- Profile field `season` = { id, xp, lastXp, paidFree, paidPremium, lastWeek, catchup }; a new
-- season id starts fresh. Catch-up (step 5): lastWeek is the last season week the player earned
-- season XP in; earning again after a whole missed week (or joining after week 0) fills `catchup`,
-- a pool of bonus XP paid at Season.Catchup.rate on top of each gain until it is used up.
-- Mirrored to the player attribute "Season" (JSON) for the SEASON window.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Season = require(Shared.Season)
local DataService = require(script.Parent.DataService)
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] reward gate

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
	if extraXp == nil and Gate.rewardsBlocked(player) then
		return {} -- [Creator] defensive: every XP source is gated already
	end
	local def = Season.current(now())
	local lines: { string } = {}
	if def == nil or player.Parent == nil then
		return lines
	end
	DataService.update(player, function(profile: any)
		local s = state(profile, def)
		local gained = math.max(0, profile.xp - s.lastXp) + math.max(0, math.floor(extraXp or 0))
		s.lastXp = profile.xp
		if gained > 0 then
			local week = Season.weekOf(def, now())
			local missed = if s.lastWeek == nil then week else week - s.lastWeek - 1
			if missed >= 1 then
				local pool = math.min(Season.Catchup.perWeek * missed, Season.Catchup.max)
				if pool > (s.catchup or 0) then
					s.catchup = pool
					table.insert(lines, string.format("Welcome back: +%d%% season XP for the next %d bonus XP", math.floor(Season.Catchup.rate * 100 + 0.5), pool))
				end
			end
			s.lastWeek = week
			local bonus = math.min(s.catchup or 0, math.floor(gained * Season.Catchup.rate))
			if bonus > 0 then
				s.catchup = (s.catchup or 0) - bonus
				gained += bonus
			end
		end
		s.xp = math.min(s.xp + gained, def.tiers * def.xpPerTier)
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
		local data = DataService.get(player)
		local s = if data then data.season else nil
		local headline = if s and s.paidFree and s.paidFree > 0 then string.format("Tier %d reached", s.paidFree) else def.name
		if s and string.sub(lines[1], 1, 7) == "Welcome" and #lines == 1 then
			headline = "Catch-up bonus"
		end
		Net.event("FlowNotice"):FireClient(player, "Season", headline .. "\n" .. table.concat(shown, "\n"))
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
		catchup = if fresh then 0 else (s.catchup or 0),
		week = Season.weekOf(def, now()),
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

-- Dev / tests: pretend the player last earned season XP `weeksAgo` weeks before this week (so the
-- next gain counts weeksAgo - 1 missed weeks) and clear any catch-up pool.
function SeasonSystem.setLastActive(player: Player, weeksAgo: number): boolean
	local def = Season.current(now())
	if def == nil then
		return false
	end
	local week = Season.weekOf(def, now())
	DataService.update(player, function(profile: any)
		local s = state(profile, def)
		s.lastWeek = week - math.max(0, math.floor(weeksAgo))
		s.catchup = 0
	end)
	return true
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
