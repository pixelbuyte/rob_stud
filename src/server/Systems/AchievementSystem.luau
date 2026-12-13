--!strict
-- BLACKLINE achievements (Part 2 step 2, docs/blackline/PART2_PLAN.md). Definitions: shared/Achievements.luau.
-- Each achievement reads one number from the profile (career stats, counters kept here, or derived
-- values: level, daily streak, mastery). Every DataService change is checked; anything that reached
-- its goal is unlocked and paid once (XP + Credits) in a deferred profile update, which can chain
-- (an XP payout that raises the level unlocks "Reach level 10" on the next check).
-- Counters this system keeps (profile.achievements.n):
--   meleeKills, closeCalls     per counted kill (melee weapon or power; killer at <= 15 health)
--   bestStreak                 most kills in one life (TeamSystem.CharacterDied resets the life)
--   multi2, multi3             kills chained within MULTI_WINDOW seconds of the previous one
--   revives                    ReviveSystem.Revived with a player reviver
--   bestMatchKills, bestMatchDamage, flawless   recordMatch at the results screen (once per match)
--   contracts                  ContractSystem.recordPlayer calls bump() for each completed contract
-- Profile field `achievements` = { unlocked = { [id] = true }, n = { [counter] = number }, lastMatch }.
-- Mirrored to the player attribute "Achievements" (JSON list; hidden ones read "???" until earned).
-- [Cinematic] Kills of non-counting companion skills (Gate.isNonCountingKill) never count toward any
-- achievement (StatsSystem never fires KillCounted for them; onKill refuses them as a second guard).

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Achievements = require(Shared.Achievements)
local Mastery = require(Shared.Mastery)
local Net = require(Shared.Net)
local DataService = require(script.Parent.DataService)
local StatsSystem = require(script.Parent.StatsSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] reward gate

local AchievementSystem = {}

local MULTI_WINDOW = 4
local CLOSE_CALL_HEALTH = 15

type Life = { streak: number, chain: number, lastKillAt: number }
local lives: { [Player]: Life } = {}
local pending: { [Player]: boolean } = {}

local function state(profile: any): any
	local a = profile.achievements
	if typeof(a) ~= "table" then
		a = { unlocked = {}, n = {}, lastMatch = "" }
		profile.achievements = a
	end
	a.unlocked = a.unlocked or {}
	a.n = a.n or {}
	return a
end

-- The number an achievement's `stat` names, read from the profile.
function AchievementSystem.statValue(profile: any, stat: string): number
	local a = profile.achievements
	local group, key = string.match(stat, "^(%a+)%.(%w+)$")
	if group == "career" then
		return (profile.stats or {})[key] or 0
	elseif group == "n" then
		return if typeof(a) == "table" and a.n then a.n[key] or 0 else 0
	elseif group == "mastery" then
		local best, at5 = 0, 0
		for _, xp in profile.mastery or {} do
			local level = Mastery.levelFromXp(xp)
			best = math.max(best, level)
			if level >= 5 then
				at5 += 1
			end
		end
		return if key == "best" then best else at5
	elseif stat == "level" then
		return profile.level or 1
	elseif stat == "dailyStreak" then
		return profile.dailyStreak or 0
	end
	return 0
end

local function due(profile: any): { Achievements.Def }
	local unlocked = if typeof(profile.achievements) == "table" then profile.achievements.unlocked or {} else {}
	local list = {}
	for _, def in Achievements.List do
		if not unlocked[def.id] and AchievementSystem.statValue(profile, def.stat) >= def.goal then
			table.insert(list, def)
		end
	end
	return list
end

local function mirror(player: Player, profile: any)
	local unlocked = if typeof(profile.achievements) == "table" then profile.achievements.unlocked or {} else {}
	local list = {}
	for _, def in Achievements.List do
		local done = unlocked[def.id] == true
		local secret = def.hidden == true and not done
		table.insert(list, {
			id = def.id,
			title = if secret then "???" else def.title,
			text = if secret then "Hidden achievement. Keep playing to find it." else def.description,
			progress = if secret then 0 else math.min(math.floor(AchievementSystem.statValue(profile, def.stat)), def.goal),
			goal = if secret then 1 else def.goal,
			xp = def.xp,
			credits = def.credits,
			done = done,
			hidden = def.hidden == true,
		})
	end
	player:SetAttribute("Achievements", HttpService:JSONEncode(list))
end

-- Unlocks and pays everything that is due. Runs deferred so it never nests inside another update.
local function settle(player: Player)
	pending[player] = nil
	if player.Parent == nil then
		return
	end
	local paid: { string } = {}
	DataService.update(player, function(profile: any)
		local a = state(profile)
		for _, def in due(profile) do
			a.unlocked[def.id] = true
			profile.xp += def.xp
			profile.credits += def.credits
			local reward = {}
			if def.xp > 0 then
				table.insert(reward, "+" .. def.xp .. " XP")
			end
			if def.credits > 0 then
				table.insert(reward, "+" .. def.credits .. " Credits")
			end
			table.insert(paid, def.title .. " (" .. table.concat(reward, ", ") .. ")")
		end
	end)
	if #paid > 0 then
		Net.event("FlowNotice"):FireClient(player, "Achievement", "Achievement unlocked: " .. table.concat(paid, "\n"))
	end
end

local function onChanged(player: Player, profile: any)
	mirror(player, profile)
	if not pending[player] and #due(profile) > 0 then
		pending[player] = true
		task.defer(settle, player)
	end
end

-- Adds to a counter (or raises it, for the best* counters). Used here and by ContractSystem.
function AchievementSystem.bump(player: Player, counter: string, amount: number)
	if not table.find(Achievements.Counters, counter) or amount <= 0 then
		return
	end
	if Gate.rewardsBlocked(player) then
		return -- [Creator] test session or a public creator: no achievement progress
	end
	DataService.update(player, function(profile: any)
		local n = state(profile).n
		if string.sub(counter, 1, 4) == "best" then
			n[counter] = math.max(n[counter] or 0, math.floor(amount))
		else
			n[counter] = (n[counter] or 0) + math.floor(amount)
		end
	end)
end

local function onKill(player: Player, victim: Model, weaponId: string?)
	if Gate.rewardsBlocked(player) then
		return -- [Creator] test session or a public creator: no achievement progress
	end
	if Gate.isNonCountingKill(victim, player, weaponId) then
		return -- [Cinematic] a non-counting companion skill never counts toward achievements
	end
	local t = os.clock()
	local life = lives[player]
	if life == nil then
		life = { streak = 0, chain = 0, lastKillAt = -math.huge }
		lives[player] = life
	end
	life.streak += 1
	life.chain = if t - life.lastKillAt <= MULTI_WINDOW then life.chain + 1 else 1
	life.lastKillAt = t

	local weapon = Mastery.weaponForSource(weaponId, player:GetAttribute("Equipped_Melee"))
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local closeCall = humanoid ~= nil and humanoid.Health > 0 and humanoid.Health <= CLOSE_CALL_HEALTH
	local streak, chain = life.streak, life.chain
	DataService.update(player, function(profile: any)
		local n = state(profile).n
		n.bestStreak = math.max(n.bestStreak or 0, streak)
		if weapon and Mastery.isMelee(weapon) then
			n.meleeKills = (n.meleeKills or 0) + 1
		end
		if closeCall then
			n.closeCalls = (n.closeCalls or 0) + 1
		end
		if chain == 2 then
			n.multi2 = (n.multi2 or 0) + 1
		elseif chain == 3 then
			n.multi3 = (n.multi3 or 0) + 1
		end
	end)
end

type MatchRow = { kills: number, deaths: number, damage: number, team: string }

-- SessionSystem, after RewardSystem.award: per-match bests and Flawless. matchKey makes it count once.
function AchievementSystem.recordMatch(snapshot: any, winner: string, players: { Player }, matchKey: string)
	for _, player in players do
		if Gate.rewardsBlocked(player) then
			continue -- [Creator] test session or a public creator
		end
		local row: MatchRow? = snapshot.byPlayer[player]
		if row then
			local won = row.team ~= "" and row.team == winner
			local ok, err = pcall(DataService.update, player, function(profile: any)
				local a = state(profile)
				if a.lastMatch == matchKey then
					return
				end
				a.lastMatch = string.sub(matchKey, 1, 64)
				local n = a.n
				n.bestMatchKills = math.max(n.bestMatchKills or 0, math.floor(row.kills or 0))
				n.bestMatchDamage = math.max(n.bestMatchDamage or 0, math.floor(row.damage or 0))
				if won and (row.kills or 0) >= 5 and (row.deaths or 0) == 0 then
					n.flawless = (n.flawless or 0) + 1
				end
			end)
			if not ok then
				warn("[Blackline] achievements failed for " .. player.Name .. ": " .. tostring(err))
			end
		end
	end
end

function AchievementSystem.init()
	DataService.Changed:Connect(onChanged)
	for _, player in Players:GetPlayers() do
		local profile = DataService.get(player)
		if profile then
			onChanged(player, profile)
		end
	end
	Players.PlayerRemoving:Connect(function(player)
		lives[player] = nil
		pending[player] = nil
	end)
end

function AchievementSystem.start()
	StatsSystem.KillCounted:Connect(function(player: Player, victim: Model, weaponId: string?)
		local ok, err = pcall(onKill, player, victim, weaponId)
		if not ok then
			warn("[Blackline] achievement kill hook failed: " .. tostring(err))
		end
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		lives[player] = nil
	end)
	ReviveSystem.Revived:Connect(function(_downed: Player, reviver: any)
		if typeof(reviver) == "Instance" and reviver:IsA("Player") then
			AchievementSystem.bump(reviver, "revives", 1)
		end
	end)
end

return AchievementSystem
