--!strict
-- BLACKLINE contracts (Part 2 step 1, docs/blackline/PART2_PLAN.md).
-- Each player has 3 daily and 7 weekly contracts picked by Contracts.dailyFor / weeklyFor (deterministic
-- per userId + day / week, so the client can list the same contracts). SessionSystem calls
-- ContractSystem.recordMatch at the results screen with the frozen StatsSystem snapshot; progress is
-- added once per match (dedupe key), and a contract that reaches its goal pays its XP and Credits
-- automatically, once (claimed set in the profile). A new day / week starts fresh lists; nothing is lost
-- or charged for missing a day.
-- Profile field `contracts` = { day, week, progress = { [id] = n }, claimed = { [periodKey] = true },
-- lastMatch = string }. Mirrored to the player attribute "Contracts" (JSON list for the UI).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Contracts = require(Shared.Contracts)
local DataService = require(script.Parent.DataService)
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] reward gate

local ContractSystem = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

-- The profile's contract state for the current day / week (fresh lists when the period changed).
local function current(profile: any): any
	local c = profile.contracts
	local day, week = Contracts.dayIndex(now()), Contracts.weekIndex(now())
	if typeof(c) ~= "table" then
		c = { day = day, week = week, progress = {}, claimed = {}, lastMatch = "" }
		profile.contracts = c
	end
	if c.day ~= day then
		for _, t in Contracts.Daily do
			c.progress[t.id] = nil
		end
		c.day = day
	end
	if c.week ~= week then
		for _, t in Contracts.Weekly do
			c.progress[t.id] = nil
		end
		c.week = week
	end
	return c
end

local function periodKey(id: string, c: any, weekly: boolean): string
	return id .. ":" .. tostring(if weekly then c.week else c.day)
end

local function mirror(player: Player, profile: any)
	local c = current(profile)
	local list = {}
	local function add(templates: { Contracts.Template }, weekly: boolean)
		for _, t in templates do
			table.insert(list, {
				id = t.id,
				title = t.title,
				text = Contracts.describe(t),
				progress = math.min(c.progress[t.id] or 0, t.goal),
				goal = t.goal,
				xp = t.xp,
				credits = t.credits,
				done = c.claimed[periodKey(t.id, c, weekly)] == true,
				weekly = weekly,
			})
		end
	end
	add(Contracts.dailyFor(player.UserId, c.day), false)
	add(Contracts.weeklyFor(player.UserId, c.week), true)
	player:SetAttribute("Contracts", HttpService:JSONEncode(list))
	player:SetAttribute("ContractsDayResetAt", (c.day + 1) * Contracts.DAY_SECONDS)
end

type MatchRow = { kills: number, assists: number, captures: number, objectiveSeconds: number, damage: number, healed: number }

-- Adds one finished match to a player's contracts. matchKey makes it count once.
function ContractSystem.recordPlayer(player: Player, row: MatchRow, won: boolean, matchKey: string)
	local paid: { string } = {}
	DataService.update(player, function(profile: any)
		local c = current(profile)
		if c.lastMatch == matchKey then
			return
		end
		c.lastMatch = matchKey
		local gains = {
			kills = row.kills,
			assists = row.assists,
			captures = row.captures,
			objectiveSeconds = row.objectiveSeconds,
			damage = row.damage,
			healed = row.healed,
			wins = if won then 1 else 0,
			matches = 1,
		}
		local function apply(templates: { Contracts.Template }, weekly: boolean)
			for _, t in templates do
				local key = periodKey(t.id, c, weekly)
				if not c.claimed[key] then
					local value = (c.progress[t.id] or 0) + math.max(0, math.floor((gains :: any)[t.stat] or 0))
					c.progress[t.id] = value
					if value >= t.goal then
						c.claimed[key] = true
						profile.xp += t.xp
						profile.credits += t.credits
						table.insert(paid, t.title)
					end
				end
			end
		end
		apply(Contracts.dailyFor(player.UserId, c.day), false)
		apply(Contracts.weeklyFor(player.UserId, c.week), true)
		-- Keep the claimed set small: only this day's and week's keys.
		for key in c.claimed do
			local period = tonumber(string.match(key, ":(%-?%d+)$"))
			if period ~= c.day and period ~= c.week then
				c.claimed[key] = nil
			end
		end
	end)
	local profile = DataService.get(player)
	if profile then
		mirror(player, profile)
	end
	if #paid > 0 then
		require(script.Parent.AchievementSystem).bump(player, "contracts", #paid)
		local Net = require(Shared.Net)
		Net.event("FlowNotice"):FireClient(player, "Contract", "Contract complete: " .. table.concat(paid, ", "))
	end
end

-- SessionSystem: the frozen match snapshot, the winning team and who is still here.
function ContractSystem.recordMatch(snapshot: any, winner: string, players: { Player }, matchKey: string)
	for _, player in players do
		if Gate.rewardsBlocked(player) then
			continue -- [Creator] test session or a public creator: no contract progress
		end
		local row = snapshot.byPlayer[player]
		if row then
			local ok, err = pcall(ContractSystem.recordPlayer, player, row, row.team ~= "" and row.team == winner, matchKey)
			if not ok then
				warn("[Blackline] contracts failed for " .. player.Name .. ": " .. tostring(err))
			end
		end
	end
end

function ContractSystem.init()
	DataService.Changed:Connect(function(player: Player, profile: any)
		mirror(player, profile)
	end)
	for _, player in Players:GetPlayers() do
		local profile = DataService.get(player)
		if profile then
			mirror(player, profile)
		end
	end
end

return ContractSystem
