--!strict
-- BLACKLINE player flow, server side (docs/blackline/FLOW_SPEC.md, "Session model").
--   OPENING -> HQ -> (FIND MATCH) QUEUE -> MAP VOTE -> BRIEFING -> LIVE MATCH -> RESULTS -> HQ / QUEUE
-- One HQ and at most one running session per server. This module owns every player's FlowState,
-- the queue, the session lifecycle and the results; VoteSystem, MatchSystem, StatsSystem and
-- RewardSystem do the work of each step.
--
-- Player attributes (server-set; clients read them)
--   FlowState      "Opening" | "HQ" | "Queued" | "Voting" | "Briefing" | "InMatch" | "Results"
--   QueuedAt       server time the player queued (only while Queued)
--   BriefingReady  true once the player pressed READY in the briefing (cosmetic, shown to others)
--
-- Session state (attributes on ReplicatedStorage.CrosswireState)
--   SessionPhase "Idle" | "Voting" | "Briefing" | "Match" | "Results"
--   SessionId    increments per session        SessionArena   chosen arena id ("" when idle)
--   SessionEndsAt server time the vote / briefing / results countdown ends (0 during the match)
--   QueueCount   players Queued                 QueueNeeded    MatchSystem.minPlayers()
--   ResultsEndsAt the results countdown end (same as SessionEndsAt while SessionPhase = Results)
--
-- Remotes (validated: rate limit first, then the player's FlowState; the remotes take no arguments)
--   FlowEnterHQ    Opening -> HQ (respawned on an HQ pad)
--   QueueJoin      HQ or Results (PLAY AGAIN) -> Queued
--   QueueLeave     Queued -> HQ
--   FlowReturnHQ   Results or Queued -> HQ; from Voting / Briefing / InMatch it leaves the session
--                  (removed from the vote, teams, stats and rewards) and respawns in HQ
--   BriefingReady  Briefing: sets BriefingReady
--   ResultsRequest resends the player's last Results payload (after a reconnect or reopen)
--   FlowNotice(kind, text) to clients: "OpenMenu" ("Deploy" | "Loadout", from the command table
--   prompts), "Info" (toasts) and "Error".
--
-- Results payload (Net "Results"; the same table is resent on ResultsRequest):
--   { sessionKey, sessionId, arena, arenaName, mode, outcome = "Victory" | "Defeat" | "Draw",
--     winner, score = { Teal, Amber }, team, endsAt,
--     players = { { name, team, kills, deaths, assists, captures, objectiveSeconds, isBot, userId? } },
--     you = { kills, deaths, assists, captures, objectiveSeconds, xp, credits, levelBefore, levelAfter } }
--
-- Dev hooks (DevCommands): devQueue, devSkip, devSetTimeLeft, devForceArena, describe.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local HQBuilder = require(script.Parent.Parent.Map.HQBuilder)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MatchSystem = require(script.Parent.MatchSystem)
local RewardSystem = require(script.Parent.RewardSystem)
local StatsSystem = require(script.Parent.StatsSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local VoteSystem = require(script.Parent.VoteSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

export type FlowState = "Opening" | "HQ" | "Queued" | "Voting" | "Briefing" | "InMatch" | "Results"
export type SessionPhase = "Idle" | "Voting" | "Briefing" | "Match" | "Results"

type Session = {
	id: number,
	key: string,
	players: { Player },
	phase: SessionPhase,
	arena: string,
}

local SessionSystem = {}
SessionSystem.FlowChanged = Signal.new() -- (player: Player, newState: FlowState, oldState: string?)

local FLOW_ATTR = "FlowState"
local IN_SESSION: { [string]: boolean } = { Voting = true, Briefing = true, InMatch = true }

-- Anti-spam, not tuning: a person pressing buttons never gets near this.
local RATE_WINDOW = 1 -- seconds
local RATE_MAX = 6 -- flow events per window
local RESULTS_REQUEST_COOLDOWN = 1 -- seconds between resends
local PROMPT_SLACK = 4 -- studs beyond the prompt's MaxActivationDistance (lag)
local LOOP_SECONDS = 0.25

-- Optional Config.Flow.ResultsDelaySeconds (main owns Config): a short beat on the arena with the
-- winner banner before the results screen takes over.
local FlowConfig: any = Config.Flow
local RESULTS_DELAY: number = if typeof(FlowConfig.ResultsDelaySeconds) == "number" then FlowConfig.ResultsDelaySeconds else 3

-- ResultsEndsAt is in State.Key now; the widened setter is kept so this file does not depend on it.
local setStateLoose: (string, any) -> () = State.set :: any

local queue: { Player } = {}
local session: Session? = nil
local sessionCount = 0
local results: { [Player]: any } = {}
local windows: { [Player]: { count: number, startedAt: number } } = {}
local lastResultsRequest: { [Player]: number } = {}
local skipPhase = false
local timeOverride: number? = nil
local forcedArena: string? = nil
-- The last award call (DevCommands /cwreward replays it to prove nothing is granted twice).
local lastAward: { key: string, results: RewardSystem.Results }? = nil

----------------------------------------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------------------------------------

local function flowOf(player: Player): string?
	local value = player:GetAttribute(FLOW_ATTR)
	return if typeof(value) == "string" then value else nil
end

local function allow(player: Player): boolean
	local now = os.clock()
	local window = windows[player]
	if window == nil or now - window.startedAt >= RATE_WINDOW then
		window = { count = 0, startedAt = now }
		windows[player] = window
	end
	local current = window :: { count: number, startedAt: number }
	current.count += 1
	return current.count <= RATE_MAX
end

local function notice(player: Player, kind: string, text: string)
	if player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

local function publishQueue()
	State.set("QueueCount", #queue)
	State.set("QueueNeeded", MatchSystem.minPlayers())
end

local function setFlow(player: Player, state: FlowState)
	local old = flowOf(player)
	if old == state then
		return
	end
	player:SetAttribute(FLOW_ATTR, state)
	if state ~= "Queued" then
		player:SetAttribute("QueuedAt", nil)
	end
	if state ~= "Briefing" then
		player:SetAttribute("BriefingReady", nil)
	end
	-- Leaving the arena empties the hands at once (the respawn in HQ would do it a moment later).
	-- Also covers a first life that spawned before FlowState existed (Studio counts nil as armed).
	if state ~= "InMatch" and player.Parent == Players and (old == "InMatch" or WeaponSystem.isArmed(player)) then
		WeaponSystem.setArmed(player, false)
	end
	SessionSystem.FlowChanged:Fire(player, state, old)
end

local function removeFromQueue(player: Player): boolean
	local index = table.find(queue, player)
	if index then
		table.remove(queue, index)
		publishQueue()
		return true
	end
	return false
end

local function inSession(player: Player): boolean
	local s = session
	return s ~= nil and table.find(s.players, player) ~= nil
end

-- Session players still in the server.
local function present(s: Session): { Player }
	local list: { Player } = {}
	for _, player in s.players do
		if player.Parent == Players then
			table.insert(list, player)
		end
	end
	return list
end

local function setPhase(s: Session, phase: SessionPhase, endsAt: number)
	s.phase = phase
	State.set("SessionPhase", phase)
	State.set("SessionEndsAt", endsAt)
	setStateLoose("ResultsEndsAt", if phase == "Results" then endsAt else 0)
end

-- Yields until `endsAt`, `done()` or a dev skip. /cwtime moves the deadline.
local function waitUntil(endsAt: number, done: () -> boolean)
	local deadline = endsAt
	while true do
		if skipPhase then
			skipPhase = false
			return
		end
		local override = timeOverride
		if override then
			timeOverride = nil
			deadline = State.now() + override
			State.set("SessionEndsAt", deadline)
			if State.get("SessionPhase") == "Results" then
				setStateLoose("ResultsEndsAt", deadline)
			end
		end
		if done() or State.now() >= deadline then
			return
		end
		task.wait(0.1)
	end
end

local function mapName(arenaId: string): string
	local info = Config.Maps[arenaId]
	if info and info.DisplayName ~= "" then
		return info.DisplayName
	end
	for _, arena in ArenaSystem.list() do
		if arena.id == arenaId then
			return arena.displayName
		end
	end
	return string.upper(arenaId)
end

local function arenaMode(arenaId: string): string
	for _, arena in ArenaSystem.list() do
		if arena.id == arenaId then
			return arena.mode
		end
	end
	return ArenaSystem.mode()
end

----------------------------------------------------------------------------------------------------
-- Leaving
----------------------------------------------------------------------------------------------------

-- Takes a player out of the running session (left the server or walked out): no vote, team,
-- stats or rewards from here on. The session itself carries on while anyone is left.
local function leaveSession(player: Player)
	local s = session
	if s == nil then
		return
	end
	local index = table.find(s.players, player)
	if index == nil then
		return
	end
	table.remove(s.players, index)
	VoteSystem.removeVoter(player)
	if s.phase ~= "Results" then
		StatsSystem.remove(player)
	end
	if player.Parent == Players then
		player:SetAttribute("BriefingReady", nil)
	end
end

----------------------------------------------------------------------------------------------------
-- Remotes
----------------------------------------------------------------------------------------------------

local function onEnterHQ(player: Player)
	if not allow(player) then
		return
	end
	local state = flowOf(player)
	if state ~= nil and state ~= "Opening" then
		return
	end
	setFlow(player, "HQ")
	TeamSystem.sendToHQ(player)
end

local function onQueueJoin(player: Player)
	if not allow(player) then
		return
	end
	local state = flowOf(player)
	if state == "Queued" then
		return
	end
	if state ~= "HQ" and state ~= "Results" then
		notice(player, "Error", "You can't search for a match right now.")
		return
	end
	if state == "Results" then
		leaveSession(player) -- PLAY AGAIN: done with this session's results
	end
	setFlow(player, "Queued")
	player:SetAttribute("QueuedAt", State.now())
	if table.find(queue, player) == nil then
		table.insert(queue, player)
	end
	publishQueue()
end

local function onQueueLeave(player: Player)
	if not allow(player) then
		return
	end
	if flowOf(player) ~= "Queued" then
		return
	end
	removeFromQueue(player)
	setFlow(player, "HQ")
end

local function onReturnHQ(player: Player)
	if not allow(player) then
		return
	end
	local state = flowOf(player)
	if state == "Results" then
		leaveSession(player)
		setFlow(player, "HQ") -- already respawned in HQ when the results opened
	elseif state == "Queued" then
		removeFromQueue(player)
		setFlow(player, "HQ")
	elseif state ~= nil and IN_SESSION[state] then
		leaveSession(player)
		setFlow(player, "HQ")
		TeamSystem.sendToHQ(player)
	end
end

local function onBriefingReady(player: Player)
	if not allow(player) then
		return
	end
	local s = session
	if s and s.phase == "Briefing" and flowOf(player) == "Briefing" and inSession(player) then
		player:SetAttribute("BriefingReady", true)
	end
end

local function onResultsRequest(player: Player)
	local now = os.clock()
	local last = lastResultsRequest[player]
	if last and now - last < RESULTS_REQUEST_COOLDOWN then
		return
	end
	lastResultsRequest[player] = now
	local payload = results[player]
	if payload then
		Net.event("Results"):FireClient(player, payload)
	end
end

local function onPromptTriggered(prompt: ProximityPrompt, player: Player)
	if not allow(player) then
		return
	end
	local action = prompt:GetAttribute(HQBuilder.ACTION_ATTRIBUTE)
	if action ~= "Deploy" and action ~= "Loadout" then
		return
	end
	local state = flowOf(player)
	if state ~= "HQ" and state ~= "Queued" then
		return
	end
	-- Roblox already checks the distance; this guards against a stale or forged trigger.
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local anchor = prompt.Parent
	local at: Vector3? = if anchor and anchor:IsA("Attachment") then anchor.WorldPosition elseif anchor and anchor:IsA("BasePart") then anchor.Position else nil
	if not (root and root:IsA("BasePart") and at) then
		return
	end
	if (root.Position - (at :: Vector3)).Magnitude > prompt.MaxActivationDistance + PROMPT_SLACK then
		return
	end
	notice(player, "OpenMenu", action)
end

----------------------------------------------------------------------------------------------------
-- Session lifecycle
----------------------------------------------------------------------------------------------------

local function outcomeFor(team: string, winner: string): string
	if winner ~= "Teal" and winner ~= "Amber" then
		return "Draw"
	end
	if team == "" then
		return "Draw"
	end
	return if team == winner then "Victory" else "Defeat"
end

local function numberOr(value: any, fallback: number): number
	if typeof(value) == "number" and value == value then
		return value
	end
	return fallback
end

local function pickArena(s: Session): string
	local forced = forcedArena
	if forced then
		forcedArena = nil
		return forced
	end
	local eligible = VoteSystem.eligible()
	if #eligible == 0 then
		return ArenaSystem.active().id
	end
	if #eligible == 1 then
		return eligible[1].id -- nothing to choose: straight to the briefing
	end
	local voters = present(s)
	for _, player in voters do
		setFlow(player, "Voting")
	end
	setPhase(s, "Voting", State.now() + Config.Vote.Seconds)
	local winner = VoteSystem.run(Config.Vote.Seconds, voters)
	return winner or eligible[1].id
end

local function showResults(s: Session, winner: string)
	local endsAt = State.now() + Config.Flow.ResultsSeconds
	local snapshot = StatsSystem.snapshot()
	local remaining = present(s)
	local score = MatchSystem.scores()
	local mode = arenaMode(s.arena)

	-- Rewards: once per player per session key (RewardSystem keeps the guard in the profile).
	local entries: { RewardSystem.ResultEntry } = {}
	for _, player in remaining do
		local row = snapshot.byPlayer[player]
		if row then
			table.insert(entries, {
				player = player,
				team = row.team,
				kills = row.kills,
				deaths = row.deaths,
				captures = row.captures,
				objectiveSeconds = row.objectiveSeconds,
				completed = true,
			})
		end
	end
	local rewardInput: RewardSystem.Results = { winner = winner, players = entries }
	lastAward = { key = s.key, results = rewardInput }
	local okAward, awarded = pcall(RewardSystem.award, s.key, rewardInput)
	local awards: { [Player]: RewardSystem.Award } = if okAward and typeof(awarded) == "table" then awarded else {}
	if not okAward then
		warn("[Crosswire] rewards failed:", awarded)
	end

	local rows: { any } = {}
	for _, row in snapshot.rows do
		table.insert(rows, {
			name = row.name,
			team = row.team,
			kills = row.kills,
			deaths = row.deaths,
			assists = row.assists,
			captures = row.captures,
			objectiveSeconds = row.objectiveSeconds,
			isBot = row.isBot,
			userId = row.userId,
		})
	end

	setPhase(s, "Results", endsAt)
	for _, player in remaining do
		local row = snapshot.byPlayer[player]
		local team = if row then row.team else ""
		local award = awards[player]
		local level = numberOr(player:GetAttribute("Level"), 1)
		local payload = {
			sessionKey = s.key,
			sessionId = s.id,
			arena = s.arena,
			arenaName = mapName(s.arena),
			mode = mode,
			outcome = outcomeFor(team, winner),
			winner = winner,
			score = { Teal = score.Teal, Amber = score.Amber },
			team = team,
			endsAt = endsAt,
			players = rows,
			you = {
				kills = if row then row.kills else 0,
				deaths = if row then row.deaths else 0,
				assists = if row then row.assists else 0,
				captures = if row then row.captures else 0,
				objectiveSeconds = if row then row.objectiveSeconds else 0,
				xp = if award then numberOr(award.xp, 0) else 0,
				credits = if award then numberOr(award.credits, 0) else 0,
				levelBefore = if award then numberOr(award.levelBefore, level) else level,
				levelAfter = if award then numberOr(award.levelAfter, level) else level,
			},
		}
		results[player] = payload
		-- The payload goes out first, so the results screen has its numbers when FlowState opens it.
		Net.event("Results"):FireClient(player, payload)
		setFlow(player, "Results")
		TeamSystem.sendToHQ(player)
	end
	MatchSystem.idle()

	-- Everyone either pressed PLAY AGAIN / RETURN TO HQ, or the countdown ran out.
	waitUntil(endsAt, function()
		for _, player in present(s) do
			if flowOf(player) == "Results" then
				return false
			end
		end
		return true
	end)
	for _, player in present(s) do
		if flowOf(player) == "Results" then
			setFlow(player, "HQ")
		end
	end
end

local function finishSession(s: Session)
	-- Anyone still mid-session (an aborted session) goes back to HQ. A results screen left open by
	-- a failed session closes too (those characters are already in HQ).
	for _, player in present(s) do
		local state = flowOf(player)
		if state ~= nil and IN_SESSION[state] then
			setFlow(player, "HQ")
			TeamSystem.sendToHQ(player)
		elseif state == "Results" then
			setFlow(player, "HQ")
		end
	end
	MatchSystem.idle()
	if session == s then
		session = nil
	end
	skipPhase = false
	timeOverride = nil
	State.set("SessionPhase", "Idle")
	State.set("SessionArena", "")
	State.set("SessionEndsAt", 0)
	setStateLoose("ResultsEndsAt", 0)
end

local function runSession()
	local picked: { Player } = {}
	while #queue > 0 and #picked < Config.Match.MaxPlayers do
		local player = table.remove(queue, 1) :: Player
		if player.Parent == Players and flowOf(player) == "Queued" then
			table.insert(picked, player)
		end
	end
	publishQueue()
	if #picked == 0 then
		return
	end

	sessionCount += 1
	local s: Session = {
		id = sessionCount,
		key = RewardSystem.sessionKey(sessionCount),
		players = picked,
		phase = "Voting",
		arena = "",
	}
	session = s
	skipPhase = false
	timeOverride = nil
	State.set("SessionId", s.id)
	State.set("SessionArena", "")
	for _, player in picked do
		results[player] = nil
		notice(player, "Info", "MATCH FOUND")
	end

	-- 1. Map vote (skipped with a single eligible arena or a dev-forced one).
	local arena = pickArena(s)
	if #present(s) == 0 then
		finishSession(s)
		return
	end

	-- 2. Briefing: the winner is revealed; loadout check; READY is cosmetic.
	s.arena = arena
	State.set("SessionArena", arena)
	local briefingEnds = State.now() + Config.Flow.BriefingSeconds
	setPhase(s, "Briefing", briefingEnds)
	for _, player in present(s) do
		setFlow(player, "Briefing")
	end
	waitUntil(briefingEnds, function()
		return #present(s) == 0
	end)
	local roster = present(s)
	if #roster == 0 then
		finishSession(s)
		return
	end

	-- 3. Live match. FlowState first: the respawn reads it to pick arena spawns and weapons.
	setPhase(s, "Match", 0)
	for _, player in roster do
		setFlow(player, "InMatch")
	end
	StatsSystem.begin(roster)
	local winner = MatchSystem.runSession(arena, roster)
	if #present(s) == 0 then
		StatsSystem.freeze()
		finishSession(s)
		return
	end
	-- A short beat with the winner banner on the arena (combat is no longer live).
	task.wait(RESULTS_DELAY)
	StatsSystem.freeze()

	-- 4. Results, then back to idle.
	showResults(s, winner)
	finishSession(s)
end

----------------------------------------------------------------------------------------------------
-- HQ command table screens
----------------------------------------------------------------------------------------------------

local function clock(endsAt: any): string
	if typeof(endsAt) ~= "number" or endsAt <= 0 then
		return "--:--"
	end
	local left = math.max(0, math.ceil(endsAt - State.now()))
	return string.format("%02d:%02d", left // 60, left % 60)
end

local function updateScreens()
	local phase = State.get("SessionPhase")
	local count, needed = #queue, MatchSystem.minPlayers()
	local s = session
	local arenaId = State.get("SessionArena")
	local arenaLabel = if typeof(arenaId) == "string" and arenaId ~= "" then mapName(arenaId) else ""
	local colors = HQBuilder.Colors
	local teal = numberOr(State.get("ScoreTeal"), 0)
	local amber = numberOr(State.get("ScoreAmber"), 0)

	local title, detail, footer, clockText = "STANDBY", "NO ACTIVE OPERATION", string.format("QUEUE %d/%d", count, needed), "--:--"
	local titleColor = colors.Text
	if phase == "Voting" then
		title = "MAP VOTE"
		local tally = VoteSystem.tally()
		table.sort(tally, function(a, b)
			return a.votes > b.votes
		end)
		local parts: { string } = {}
		local voted = 0
		for _, entry in tally do
			table.insert(parts, string.format("%s %d", string.upper(entry.name), entry.votes))
			voted += entry.votes
		end
		detail = if #parts > 0 then table.concat(parts, "  ·  ") else "COUNTING VOTES"
		footer = string.format("%d/%d VOTED", voted, if s then #present(s) else 0)
		clockText = clock(State.get("SessionEndsAt"))
	elseif phase == "Briefing" then
		title = "BRIEFING"
		detail = "DEPLOYING TO " .. arenaLabel
		local ready, total = 0, 0
		if s then
			for _, player in present(s) do
				total += 1
				if player:GetAttribute("BriefingReady") == true then
					ready += 1
				end
			end
		end
		footer = string.format("%d/%d READY", ready, total)
		clockText = clock(State.get("SessionEndsAt"))
	elseif phase == "Match" then
		local matchPhase = State.get("Phase")
		title = if matchPhase == "SuddenDeath" then "SUDDEN DEATH" elseif matchPhase == "PreMatch" then "DEPLOYING" else "MATCH LIVE"
		titleColor = if matchPhase == "SuddenDeath" then colors.Orange else colors.Text
		detail = arenaLabel .. "  ·  " .. (if State.get("Mode") == "Core" then "CORE" else "TEAM DEATHMATCH")
		footer = string.format("TEAL %d  -  %d AMBER", teal, amber)
		clockText = clock(State.get("PhaseEndsAt"))
	elseif phase == "Results" then
		title = "RESULTS"
		local winner = State.get("Winner")
		detail = if winner == "Teal" or winner == "Amber" then string.upper(winner) .. " WINS  ·  " .. arenaLabel else "DRAW  ·  " .. arenaLabel
		footer = string.format("TEAL %d  -  %d AMBER", teal, amber)
		clockText = clock(State.get("SessionEndsAt"))
	end
	HQBuilder.setText("Center", "Title", title, titleColor)
	HQBuilder.setText("Center", "Detail", detail)
	HQBuilder.setText("Center", "Footer", footer)
	HQBuilder.setText("Center", "Clock", clockText)

	-- FLOW_SPEC: QueueCount/QueueNeeded, "SEARCHING…" or "MATCH IN PROGRESS".
	local deployStatus = if phase == "Idle" or phase == nil
		then string.format(if count > 0 then "SEARCHING %d/%d" else "QUEUE %d/%d", count, needed)
		else "MATCH IN PROGRESS"
	HQBuilder.setText("Deploy", "Status", deployStatus)
end

----------------------------------------------------------------------------------------------------
-- Lifecycle
----------------------------------------------------------------------------------------------------

local function onPlayerAdded(player: Player)
	if flowOf(player) == nil then
		setFlow(player, "Opening")
	end
end

local function onPlayerRemoving(player: Player)
	removeFromQueue(player)
	leaveSession(player)
	StatsSystem.remove(player)
	results[player] = nil
	windows[player] = nil
	lastResultsRequest[player] = nil
end

function SessionSystem.init()
	local refs = HQBuilder.ensure()
	for _, prompt in refs.prompts do
		prompt.Triggered:Connect(function(player: Player)
			onPromptTriggered(prompt, player)
		end)
	end
	State.set("SessionPhase", "Idle")
	State.set("SessionId", 0)
	State.set("SessionArena", "")
	State.set("SessionEndsAt", 0)
	setStateLoose("ResultsEndsAt", 0)
	publishQueue()

	Net.event("FlowEnterHQ").OnServerEvent:Connect(onEnterHQ)
	Net.event("FlowReturnHQ").OnServerEvent:Connect(onReturnHQ)
	Net.event("QueueJoin").OnServerEvent:Connect(onQueueJoin)
	Net.event("QueueLeave").OnServerEvent:Connect(onQueueLeave)
	Net.event("BriefingReady").OnServerEvent:Connect(onBriefingReady)
	Net.event("ResultsRequest").OnServerEvent:Connect(onResultsRequest)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(onPlayerRemoving)
	-- Players already in (Studio play solo can beat the server script).
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

function SessionSystem.start()
	task.spawn(function()
		while true do
			local ok, err = pcall(updateScreens)
			if not ok then
				warn("[Crosswire] HQ screens:", err)
			end
			task.wait(LOOP_SECONDS)
		end
	end)
	while true do
		publishQueue()
		if session == nil and #queue >= MatchSystem.minPlayers() then
			local ok, err = pcall(runSession)
			if not ok then
				warn("[Crosswire] session failed:", err)
				local s = session
				if s then
					pcall(finishSession, s)
				end
				session = nil
			end
		end
		task.wait(LOOP_SECONDS)
	end
end

----------------------------------------------------------------------------------------------------
-- Queries and dev hooks
----------------------------------------------------------------------------------------------------

function SessionSystem.flowState(player: Player): string?
	return flowOf(player)
end

function SessionSystem.isRunning(): boolean
	return session ~= nil
end

-- Studio: put a player in the queue now (from Opening, HQ or Results).
function SessionSystem.devQueue(player: Player): string
	local state = flowOf(player)
	if state == "Queued" then
		return "already queued"
	end
	if state ~= nil and IN_SESSION[state] then
		return "already in the session"
	end
	if state == "Results" then
		leaveSession(player)
	end
	if state == nil or state == "Opening" then
		setFlow(player, "HQ")
		TeamSystem.sendToHQ(player)
	end
	setFlow(player, "Queued")
	player:SetAttribute("QueuedAt", State.now())
	if table.find(queue, player) == nil then
		table.insert(queue, player)
	end
	publishQueue()
	return if session then "queued (a session is running; it starts after this one)" else "queued"
end

-- Studio: end the current session phase now (the vote closes, the match ends, the countdown stops).
function SessionSystem.devSkip(): string
	local s = session
	if s == nil then
		return "no session running"
	end
	if s.phase == "Voting" then
		VoteSystem.devClose()
	elseif s.phase == "Match" then
		MatchSystem.devEndMatch()
	else
		skipPhase = true
	end
	return "skipping " .. s.phase
end

function SessionSystem.devSetTimeLeft(seconds: number): string
	local s = session
	if s == nil then
		return "no session running"
	end
	if s.phase == "Match" then
		MatchSystem.devSetTimeLeft(seconds)
	elseif s.phase == "Voting" then
		return "the vote can't be retimed; use /cwend to close it"
	else
		timeOverride = math.max(0, seconds)
	end
	return string.format("%s time left = %d", s.phase, math.floor(seconds))
end

-- Studio: calls RewardSystem.award again with the last session's key and results. The profile
-- guard must make it a no-op: the reported numbers are the cached first award, and every
-- player's Credits / XP attributes stay where they were.
function SessionSystem.devReaward(): string
	local last = lastAward
	if last == nil then
		return "no session has finished yet"
	end
	local before: { [Player]: string } = {}
	for _, entry in last.results.players do
		local p = entry.player
		before[p] = string.format("%s/%s", tostring(p:GetAttribute("Credits")), tostring(p:GetAttribute("XP")))
	end
	local ok, awarded = pcall(RewardSystem.award, last.key, last.results)
	if not ok then
		return "award failed: " .. tostring(awarded)
	end
	local map: { [Player]: RewardSystem.Award } = if typeof(awarded) == "table" then awarded else {}
	local parts: { string } = {}
	for _, entry in last.results.players do
		local p = entry.player
		local award = map[p]
		local after = string.format("%s/%s", tostring(p:GetAttribute("Credits")), tostring(p:GetAttribute("XP")))
		local same = before[p] == after
		table.insert(parts, string.format(
			"%s: cached +%d xp +%d cr, Credits/XP %s -> %s %s",
			p.Name,
			if award then award.xp else 0,
			if award then award.credits else 0,
			before[p] or "?",
			after,
			if same then "(unchanged, OK)" else "(CHANGED: double reward!)"
		))
	end
	return "re-award " .. last.key .. ": " .. (if #parts > 0 then table.concat(parts, "; ") else "no players")
end

-- Studio: the next session plays this arena and skips the vote.
function SessionSystem.devForceArena(id: string): boolean
	for _, arena in ArenaSystem.list() do
		if string.lower(arena.id) == string.lower(id) then
			forcedArena = arena.id
			return true
		end
	end
	return false
end

function SessionSystem.describe(): string
	local s = session
	local parts: { string } = {
		string.format(
			"phase=%s id=%s arena=%s endsAt=%.1f now=%.1f queue=%d/%d bots=%d",
			tostring(State.get("SessionPhase")),
			tostring(State.get("SessionId")),
			tostring(State.get("SessionArena")),
			numberOr(State.get("SessionEndsAt"), 0),
			State.now(),
			#queue,
			MatchSystem.minPlayers(),
			MatchSystem.botFill()
		),
	}
	if s then
		local names: { string } = {}
		for _, player in s.players do
			table.insert(names, player.Name)
		end
		table.insert(parts, "session=[" .. table.concat(names, ",") .. "]")
	end
	for _, player in Players:GetPlayers() do
		local team = player.Team
		table.insert(parts, string.format("%s:%s%s", player.Name, tostring(flowOf(player)), if team then "(" .. team.Name .. ")" else ""))
	end
	return table.concat(parts, " ")
end

return SessionSystem
