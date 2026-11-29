--!strict
-- BLACKLINE match rewards (docs/blackline/FLOW_SPEC.md, "Stats, scoreboard and rewards").
--
--   RewardSystem.sessionKey(sessionId: number): string
--     A key that is unique across servers ("<JobId>:<sessionId>"; Studio uses a per-run id), so a
--     SessionId of 1 on one server never blocks rewards for SessionId 1 on another.
--   RewardSystem.award(sessionKey: string | number, results: Results): { [Player]: Award }
--     Grants XP and Credits once per player per session key and adds the match to the lifetime
--     stats. A number is passed through sessionKey() first. The profile's `rewarded` set is the
--     guard (the newest 50 keys are kept). Calling it again with the same key grants
--     nothing and returns the same numbers (cached for this server), so a reopened results screen
--     always matches. Bots and players whose profile hasn't loaded are skipped.
--   RewardSystem.get(sessionKey, player): Award?   the cached award for the results payload
--
-- Results (built by SessionSystem from StatsSystem's frozen M_* attributes):
--   { winner = "Teal" | "Amber" | "Draw", players = { { player, team?, kills?, deaths?, captures?,
--     objectiveSeconds?, completed? } } }
-- A nil stat falls back to the player's M_Kills / M_Deaths / M_Captures / M_ObjectiveSeconds
-- attribute, and a nil team to the player's current Team. `completed = false` drops the
-- completion bonus (default true).
-- FLOW_SPEC writes the call as `award(sessionKey)`: when `results` is nil, the winner comes from
-- State "Winner" and the players are everyone whose FlowState is InMatch or Results (their
-- frozen M_* attributes give the stats). Passing `results` is still preferred.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Progression = require(Shared.Progression)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local DataService = require(script.Parent.DataService)

export type ResultEntry = {
	player: Player,
	team: string?,
	kills: number?,
	deaths: number?,
	captures: number?,
	objectiveSeconds: number?,
	completed: boolean?,
}

export type Results = {
	winner: string,
	players: { ResultEntry },
}

export type Award = { xp: number, credits: number, levelBefore: number, levelAfter: number }

local RewardSystem = {}

local REWARDED_KEEP = 50 -- FLOW_SPEC: keep the last 50 session keys in the profile

-- A server-unique prefix. JobId is empty in Studio, so a fresh GUID stands in for the run.
local serverTag: string = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))

-- sessionKey -> userId -> award (this server only; the profile guard covers everything else)
local cache: { [string]: { [number]: Award } } = {}

function RewardSystem.sessionKey(sessionId: number): string
	return serverTag .. ":" .. tostring(math.floor(sessionId))
end

local function normalizeKey(sessionKey: string | number): string
	if typeof(sessionKey) == "number" then
		return RewardSystem.sessionKey(sessionKey)
	end
	return sessionKey :: string
end

local function stat(value: number?, player: Player, attribute: string): number
	local v: any = value
	if v == nil then
		v = player:GetAttribute(attribute)
	end
	if typeof(v) ~= "number" or v ~= v or v < 0 then
		return 0
	end
	return math.floor(v)
end

-- Drops the oldest keys until at most REWARDED_KEEP remain.
local function prune(rewarded: { [string]: number })
	local keys: { string } = {}
	for key in rewarded do
		table.insert(keys, key)
	end
	if #keys <= REWARDED_KEEP then
		return
	end
	table.sort(keys, function(a: string, b: string): boolean
		return rewarded[a] < rewarded[b]
	end)
	for i = 1, #keys - REWARDED_KEEP do
		rewarded[keys[i]] = nil
	end
end

function RewardSystem.get(sessionKey: string | number, player: Player): Award?
	local byUser = cache[normalizeKey(sessionKey)]
	return if byUser then byUser[player.UserId] else nil
end

-- Used when award() gets no results table (see the header).
local function resultsFromState(): Results
	local stateWinner = State.get("Winner")
	local winner = if stateWinner == "Teal" or stateWinner == "Amber" then stateWinner else "Draw"
	local entries: { ResultEntry } = {}
	for _, player in Players:GetPlayers() do
		local flow = player:GetAttribute("FlowState")
		if flow == "InMatch" or flow == "Results" then
			table.insert(entries, { player = player })
		end
	end
	return { winner = winner, players = entries }
end

function RewardSystem.award(sessionKey: string | number, results: Results?): { [Player]: Award }
	local key = normalizeKey(sessionKey)
	local out: { [Player]: Award } = {}
	local byUser = cache[key]
	if byUser == nil then
		byUser = {}
		cache[key] = byUser
	end
	local awarded = byUser :: { [number]: Award }
	local source: Results = if typeof(results) == "table" then results :: Results else resultsFromState()
	local winner: string = if typeof(source.winner) == "string" then source.winner else "Draw"
	local entries: { ResultEntry } = if typeof(source.players) == "table" then source.players else {}

	for _, entry in entries do
		if typeof(entry) ~= "table" then
			continue
		end
		local player: any = entry.player
		if typeof(player) ~= "Instance" or not player:IsA("Player") then
			continue -- bots and junk
		end
		local p: Player = player
		local previous = awarded[p.UserId]
		if previous then
			out[p] = previous
			continue
		end
		local profile = DataService.get(p)
		if profile == nil then
			continue -- not loaded: nothing to grant into
		end
		if profile.rewarded[key] ~= nil then
			-- Already granted (another call path or a rejoin to this server): report zero gain.
			local award: Award = { xp = 0, credits = 0, levelBefore = profile.level, levelAfter = profile.level }
			awarded[p.UserId] = award
			out[p] = award
			continue
		end

		local team = entry.team or TeamUtil.teamOf(p)
		local won = winner ~= "Draw" and team ~= nil and team == winner
		local kills = stat(entry.kills, p, "M_Kills")
		local deaths = stat(entry.deaths, p, "M_Deaths")
		local captures = stat(entry.captures, p, "M_Captures")
		local objectiveSeconds = stat(entry.objectiveSeconds, p, "M_ObjectiveSeconds")
		local xp, credits = Progression.reward({
			kills = kills,
			captures = captures,
			objectiveSeconds = objectiveSeconds,
			won = won,
			completed = entry.completed,
		})

		local levelBefore = profile.level
		local levelAfter = levelBefore
		local now = workspace:GetServerTimeNow()
		DataService.update(p, function(data)
			data.xp += xp
			data.credits += credits
			data.rewarded[key] = now
			prune(data.rewarded)
			local s = data.stats
			s.kills += kills
			s.deaths += deaths
			s.captures += captures
			s.matches += 1
			if won then
				s.wins += 1
			end
			levelAfter = Progression.levelFromXp(data.xp)
		end)
		local award: Award = { xp = xp, credits = credits, levelBefore = levelBefore, levelAfter = levelAfter }
		awarded[p.UserId] = award
		out[p] = award
	end
	return out
end

return RewardSystem
