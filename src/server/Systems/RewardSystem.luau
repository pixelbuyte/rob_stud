--!strict
-- BLACKLINE match rewards (docs/blackline/FLOW_SPEC.md "Stats, scoreboard and rewards", and
-- EQUIPMENT_SPEC.md section 6 "Match earnings").
--
-- Credits are match earnings, paid from Progression.Payouts (falls back to the spec's numbers):
--   Elimination 20 each, Assist 8 each, Capture 30 each, Completion 50, Victory 60 (Draw 30).
-- Eliminations pay live: every elimination StatsSystem counts for a player during the session pays
-- the Elimination amount at once (idempotent per victim body) with a FlowNotice("Reward", "+20 CR")
-- toast. At match end award() pays the remaining lines, once per player per session key, so the
-- results total = live kill credits + what award() adds.
-- XP follows Progression.reward (HEALTH_PROGRESSION_SPEC.md section 2): completion 100, win +100,
-- eliminations 50, assists 25, captures 75. It is granted in the same profile update and under the
-- same `rewarded` guard as the Credits, so a match id never pays XP twice. Level rewards reached by
-- the new XP are unlocked into the profile (DataService also grants anything at or below the
-- level), and the career totals grow: matches, wins, eliminations (stats.kills), deaths, assists,
-- captures and medkitHealed. Healing comes from the M_Healed match stat (the health system adds
-- it; read defensively, 0 when absent).
--
--   RewardSystem.sessionKey(sessionId: number): string
--     A key that is unique across servers ("<JobId>:<sessionId>"; Studio uses a per-run id).
--   RewardSystem.setSession(sessionKey: string?)
--     SessionSystem: the session whose kills pay live (nil between sessions).
--   RewardSystem.award(sessionKey: string | number, results: Results?): { [Player]: Award }
--     Grants XP and the remaining Credits once per player per session key, adds the match to the
--     lifetime stats and the leaderboards. The profile's `rewarded` set is the guard (the newest 50
--     keys are kept). Calling it again with the same key grants nothing and returns the same numbers
--     (cached for this server), so a reopened results screen always matches. Bots and players whose
--     profile hasn't loaded are skipped.
--   RewardSystem.get(sessionKey, player): Award?   the cached award for the results payload
--
-- Award = { xp, credits (the match total, live kills included), levelBefore, levelAfter,
--           xpBefore, xpAfter (total profile XP), rewards = { { level, id, name } } (unlocked by
--           this match), healed (medkit HP this match), career = { matches, wins } (after),
--           earnings = { lines = { { label, count, credits, text } }, total, walletAfter } }
--   label  "Eliminations" | "Assists" | "Captures" | "Completion" | "Victory" | "Draw"
--   text   ready to show: "6 eliminations", "1 capture", "Completion", "Victory"
--
-- Results (built by SessionSystem from StatsSystem's frozen M_* attributes):
--   { winner = "Teal" | "Amber" | "Draw", players = { { player, team?, kills?, deaths?, assists?,
--     captures?, objectiveSeconds?, healed?, completed? } } }
-- A nil stat falls back to the player's M_* attribute, and a nil team to the player's current Team.
-- [Cinematic] Kills by non-counting companion skills (Gate.isNonCountingKill) never pay: StatsSystem
-- does not count them (so the match lines never see them) and payKill refuses them as a second guard.
-- `completed = false` drops the completion line (default true). With `results` nil the winner comes
-- from State "Winner" and the players are everyone whose FlowState is InMatch or Results.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local DataService = require(script.Parent.DataService)
local LeaderboardService = require(script.Parent.LeaderboardService)
local StatsSystem = require(script.Parent.StatsSystem)
local Gate = require(script.Parent.Parent.Creator.Gate) -- [Creator] reward gate

export type ResultEntry = {
	player: Player,
	team: string?,
	kills: number?,
	deaths: number?,
	assists: number?,
	captures: number?,
	objectiveSeconds: number?,
	healed: number?,
	completed: boolean?,
}

export type Results = {
	winner: string,
	players: { ResultEntry },
}

export type Line = { label: string, count: number, credits: number, text: string }
export type Earnings = { lines: { Line }, total: number, walletAfter: number }
export type RewardUnlock = { level: number, id: string, name: string }
export type Career = { matches: number, wins: number }
export type Award = {
	xp: number,
	credits: number,
	levelBefore: number,
	levelAfter: number,
	xpBefore: number,
	xpAfter: number,
	rewards: { RewardUnlock },
	healed: number,
	career: Career,
	earnings: Earnings,
}

type Payouts = { Elimination: number, Assist: number, Capture: number, Completion: number, Victory: number, Draw: number }

local RewardSystem = {}

local REWARDED_KEEP = 50 -- FLOW_SPEC: keep the last 50 session keys in the profile

-- EQUIPMENT_SPEC.md section 6; used only for keys Progression.Payouts does not provide.
local SPEC_PAYOUTS: Payouts = { Elimination = 20, Assist = 8, Capture = 30, Completion = 50, Victory = 60, Draw = 30 }
-- Accepted key spellings in Progression.Payouts (compared lower-case).
local PAYOUT_ALIASES: { [string]: { string } } = {
	Elimination = { "elimination", "eliminations", "kill", "kills", "perkill", "perelimination" },
	Assist = { "assist", "assists", "perassist" },
	Capture = { "capture", "captures", "percapture" },
	Completion = { "completion", "complete", "completed" },
	Victory = { "victory", "win", "wins", "won" },
	Draw = { "draw", "tie" },
}

-- A server-unique prefix. JobId is empty in Studio, so a fresh GUID stands in for the run.
local serverTag: string = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))

-- sessionKey -> userId -> award (this server only; the profile guard covers everything else)
local cache: { [string]: { [number]: Award } } = {}
-- Live kill credits of the current session: userId -> { kills, credits }.
local liveKey: string? = nil
local livePaid: { [number]: { kills: number, credits: number } } = {}
-- Victim bodies already paid for (bodies are new every life, so this is per elimination).
local paidVictims: { [Model]: boolean } = setmetatable({} :: { [Model]: boolean }, { __mode = "k" })

----------------------------------------------------------------------------------------------------
-- Helpers

local function cleanAmount(value: any): number?
	if typeof(value) ~= "number" or value ~= value or value == math.huge or value < 0 then
		return nil
	end
	return math.floor(value)
end

-- Progression.Payouts (another builder adds it), key by key, with the spec's numbers as fallback.
local function payouts(): Payouts
	local source: any = (Progression :: any).Payouts
	local lowered: { [string]: any } = {}
	if typeof(source) == "table" then
		for key, value in source do
			if typeof(key) == "string" then
				lowered[string.lower(key)] = value
			end
		end
	end
	local out: { [string]: number } = {}
	for name, fallback in SPEC_PAYOUTS :: any do
		local found: number? = nil
		for _, alias in PAYOUT_ALIASES[name] do
			found = cleanAmount(lowered[alias])
			if found then
				break
			end
		end
		out[name] = found or fallback
	end
	return out :: any
end

function RewardSystem.sessionKey(sessionId: number): string
	return serverTag .. ":" .. tostring(math.floor(sessionId))
end

local function normalizeKey(sessionKey: string | number): string
	if typeof(sessionKey) == "number" then
		return RewardSystem.sessionKey(sessionKey)
	end
	return sessionKey :: string
end

local function stat(value: number?, player: Player, attribute: string, max: number): number
	local v: any = value
	if v == nil then
		v = player:GetAttribute(attribute)
	end
	if typeof(v) ~= "number" or v ~= v or v < 0 then
		return 0
	end
	return math.min(math.floor(v), max)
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

local function countText(count: number, singular: string, plural: string): string
	return string.format("%d %s", count, if count == 1 then singular else plural)
end

local function emptyEarnings(wallet: number): Earnings
	return { lines = {}, total = 0, walletAfter = wallet }
end

function RewardSystem.get(sessionKey: string | number, player: Player): Award?
	local byUser = cache[normalizeKey(sessionKey)]
	return if byUser then byUser[player.UserId] else nil
end

----------------------------------------------------------------------------------------------------
-- Live elimination credits

function RewardSystem.setSession(sessionKey: string?)
	if sessionKey ~= liveKey then
		livePaid = {}
	end
	liveKey = sessionKey
end

local function payKill(player: Player, victim: Model, weaponId: string?)
	if Gate.rewardsBlocked(player) then
		return -- [Creator] test session or a public creator: no live kill pay
	end
	if Gate.isNonCountingKill(victim, player, weaponId) then
		return -- [Cinematic] a non-counting companion skill (StatsSystem never counts it either)
	end
	local key = liveKey
	if key == nil or paidVictims[victim] then
		return
	end
	paidVictims[victim] = true
	if player.Parent ~= Players then
		return
	end
	local profile = DataService.get(player)
	if profile == nil or profile.rewarded[key] ~= nil then
		return -- not loaded (award() pays it at the end) or the match is already settled
	end
	local amount = payouts().Elimination
	if amount <= 0 then
		return
	end
	local paid = DataService.update(player, function(data)
		data.credits += amount
	end)
	if not paid then
		return
	end
	local entry = livePaid[player.UserId] or { kills = 0, credits = 0 }
	livePaid[player.UserId] = entry
	entry.kills += 1
	entry.credits += amount
	Net.event("FlowNotice"):FireClient(player, "Reward", string.format("+%d CR", amount))
end

----------------------------------------------------------------------------------------------------
-- Match end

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
	local pay = payouts()
	local caps = Progression.Reward
	local live = if key == liveKey then livePaid else {}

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
		-- [Creator] A test session or a public creator gets the same zero Award (no grant, no leaderboard).
		if profile.rewarded[key] ~= nil or Gate.rewardsBlocked(p) then
			-- Already granted (another call path or a rejoin to this server): report zero gain.
			local award: Award = {
				xp = 0,
				credits = 0,
				levelBefore = profile.level,
				levelAfter = profile.level,
				xpBefore = profile.xp,
				xpAfter = profile.xp,
				rewards = {},
				healed = 0,
				career = { matches = profile.stats.matches, wins = profile.stats.wins },
				earnings = emptyEarnings(profile.credits),
			}
			awarded[p.UserId] = award
			out[p] = award
			continue
		end

		local team = entry.team or TeamUtil.teamOf(p)
		local decided = winner == "Teal" or winner == "Amber"
		local won = decided and team ~= nil and team == winner
		local draw = not decided
		local kills = stat(entry.kills, p, "M_Kills", caps.MaxKills)
		local deaths = stat(entry.deaths, p, "M_Deaths", caps.MaxKills)
		local assists = stat(entry.assists, p, "M_Assists", caps.MaxKills)
		local captures = stat(entry.captures, p, "M_Captures", caps.MaxCaptures)
		local objectiveSeconds = stat(entry.objectiveSeconds, p, "M_ObjectiveSeconds", caps.MaxObjectiveSeconds)
		-- M_Healed is written by the health system; absent or junk reads as 0.
		local healed = stat(entry.healed, p, "M_Healed", caps.MaxHealed)
		local completed = entry.completed ~= false
		local xp = Progression.reward({
			kills = kills,
			assists = assists,
			captures = captures,
			objectiveSeconds = objectiveSeconds,
			won = won,
			completed = completed,
		})

		-- Earnings lines (the results screen lists them all; zero-count unit lines stay visible).
		local lines: { Line } = {}
		local function add(label: string, count: number, credits: number, text: string)
			table.insert(lines, { label = label, count = count, credits = credits, text = text })
		end
		add("Eliminations", kills, kills * pay.Elimination, countText(kills, "elimination", "eliminations"))
		add("Assists", assists, assists * pay.Assist, countText(assists, "assist", "assists"))
		if captures > 0 then
			add("Captures", captures, captures * pay.Capture, countText(captures, "capture", "captures"))
		end
		if completed then
			add("Completion", 1, pay.Completion, "Completion")
		end
		if won then
			add("Victory", 1, pay.Victory, "Victory")
		elseif draw then
			add("Draw", 1, pay.Draw, "Draw")
		end
		local total = 0
		for _, line in lines do
			total += line.credits
		end
		-- Kills already paid live are part of the total; only the rest is added now.
		local paidLive = live[p.UserId]
		local due = math.max(0, total - (if paidLive then paidLive.credits else 0))

		local levelBefore = profile.level
		local levelAfter = levelBefore
		local xpBefore = profile.xp
		local xpAfter = xpBefore
		local walletAfter = profile.credits
		local hadUnlocks = table.clone(profile.unlocks)
		local career: Career = { matches = profile.stats.matches, wins = profile.stats.wins }
		local lifetime = { wins = 0, eliminations = 0, captures = 0 }
		local now = workspace:GetServerTimeNow()
		DataService.update(p, function(data)
			data.xp += xp
			data.credits += due
			data.rewarded[key] = now
			prune(data.rewarded)
			local s = data.stats
			s.kills += kills
			s.deaths += deaths
			s.assists += assists
			s.captures += captures
			s.medkitHealed += healed
			s.matches += 1
			if won then
				s.wins += 1
			end
			levelAfter = Progression.levelFromXp(data.xp)
			xpAfter = data.xp
			for _, reward in Progression.rewardsUpTo(levelAfter) do
				data.unlocks[reward.id] = true
			end
			walletAfter = data.credits
			career = { matches = s.matches, wins = s.wins }
			lifetime = { wins = s.wins, eliminations = s.kills, captures = s.captures }
		end)
		-- Rewards this match unlocked (new in the profile's set; listed lowest level first).
		local unlocked: { RewardUnlock } = {}
		for _, reward in Progression.LevelRewards do
			if profile.unlocks[reward.id] == true and hadUnlocks[reward.id] ~= true then
				table.insert(unlocked, { level = reward.level, id = reward.id, name = reward.name })
			end
		end
		local award: Award = {
			xp = xp,
			credits = total,
			levelBefore = levelBefore,
			levelAfter = levelAfter,
			xpBefore = xpBefore,
			xpAfter = xpAfter,
			rewards = unlocked,
			healed = healed,
			career = career,
			earnings = { lines = lines, total = total, walletAfter = walletAfter },
		}
		awarded[p.UserId] = award
		out[p] = award

		local okBoard, boardErr = pcall(LeaderboardService.recordMatch, p, {
			wins = if won then 1 else 0,
			eliminations = kills,
			captures = captures,
		}, lifetime)
		if not okBoard then
			warn("[Blackline] leaderboard record failed: " .. tostring(boardErr))
		end
	end
	return out
end

function RewardSystem.init()
	StatsSystem.KillCounted:Connect(function(player: any, victim: any, weaponId: any)
		if typeof(player) == "Instance" and player:IsA("Player") and typeof(victim) == "Instance" and victim:IsA("Model") then
			payKill(player, victim, if typeof(weaponId) == "string" then weaponId else nil)
		end
	end)
end

return RewardSystem
