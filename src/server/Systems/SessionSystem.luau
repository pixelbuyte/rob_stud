--!strict
-- BLACKLINE player flow, server side (docs/blackline/FLOW_SPEC.md, "Session model", and
-- EQUIPMENT_SPEC.md sections 6 and 7).
--   OPENING -> HQ -> (FIND MATCH) QUEUE -> MAP VOTE -> TEAM PICK (briefing) -> LIVE MATCH -> RESULTS
-- One HQ and at most one running session per server. This module owns every player's FlowState,
-- the queue, the session lifecycle and the results; VoteSystem, TeamSystem, MatchSystem,
-- StatsSystem and RewardSystem do the work of each step.
--
-- Player attributes (server-set; clients read them)
--   FlowState      "Opening" | "HQ" | "Queued" | "Voting" | "Briefing" | "InMatch" | "Results"
--   QueuedAt       server time the player queued (only while Queued)
--   BriefingReady  true once the player pressed READY in the briefing (cosmetic, shown to others)
--   PickEndsAt     server time a player joining a running match must pick a team by (then the
--                  smaller team is picked for them); nil during the briefing (SessionEndsAt counts)
--
-- Session state (attributes on ReplicatedStorage.CrosswireState)
--   SessionPhase "Idle" | "Voting" | "Briefing" | "Match" | "Results"
--   SessionId    increments per session        SessionArena   chosen arena id ("" when idle)
--   SessionEndsAt server time the vote / briefing / results countdown ends (0 during the match)
--   QueueCount   players Queued                 QueueNeeded    MatchSystem.minPlayers()
--   QueueSoloAt  server time a short queue starts with bots (0 = no solo start pending; see below)
--   ResultsEndsAt the results countdown end (same as SessionEndsAt while SessionPhase = Results)
--   Team picker: TeamPickOpen, TeamCountTeal, TeamCountAmber, TeamCapacity (TeamSystem)
--
-- Briefing = team selection (EQUIPMENT_SPEC.md section 7): as soon as the vote is decided the arena
-- goes live (MatchSystem.prepare) and every session player is in the team picker (FlowState
-- "Briefing"; clients show the picker over the live map). TeamPick is validated by TeamSystem.
-- When the countdown ends everyone still undecided joins the smaller team, the picks become teams,
-- and the match deploys. Bots fill the teams afterwards (BotSystem tops each team up to its fill).
-- Joining a running match: FIND MATCH (QueueJoin) while the session is in its briefing, or its
-- match is still joinable (MatchSystem.joinable), with fewer than Config.Match.MaxPlayers players,
-- puts the player straight into the session with FlowState "Briefing" and the picker. In the match
-- phase their pick deploys them at once at their team spawn (stats and live rewards included);
-- without a pick within Config.SessionFlow.JoinPickSeconds they join the smaller team. A joiner still
-- picking when the match ends goes back to HQ (no results). Otherwise QueueJoin queues as before.
--
-- Solo start (Config.Session): a queue of Config.Match.MinPlayers starts a session at once. A
-- shorter queue starts anyway, with bots filling both teams (MatchSystem's bot fill), once
-- SoloStartSeconds have passed since the first queued player queued (or since the server went idle,
-- whichever is later), and at once when every human in the server is already queued (a server with
-- one player). Humans who queue later join the running match (canJoinRunning) or the next session.
--
-- Remotes (validated: rate limit first, then the player's FlowState; the remotes take no arguments)
--   FlowEnterHQ    Opening -> HQ (respawned on an HQ pad)
--   QueueJoin      HQ or Results (PLAY AGAIN) -> Queued, or into the running session (see above)
--   QueueLeave     Queued -> HQ
--   FlowReturnHQ   Results or Queued -> HQ; from Voting / Briefing / InMatch it leaves the session
--                  (removed from the vote, picker, teams, stats and rewards) and respawns in HQ
--   BriefingReady  Briefing: sets BriefingReady
--   ResultsRequest resends the player's last Results payload (after a reconnect or reopen)
--   FlowNotice(kind, text) to clients: "OpenMenu" (HQ prompts: "Deploy" | "Loadout" from the command
--   table; "Armory" | "Shop" | "Daily" | "Locker" from the HQ props), "Info" (toasts), "Error".
--
-- Results payload (Net "Results"; the same table is resent on ResultsRequest):
--   { sessionKey, sessionId, arena, arenaName, mode, outcome = "Victory" | "Defeat" | "Draw",
--     winner, score = { Teal, Amber }, team, endsAt,
--     players = { { name, team, kills, deaths, assists, captures, objectiveSeconds, isBot, userId? } },
--     you = { kills, deaths, assists, captures, objectiveSeconds, healed, xp, credits (CR earned),
--             levelBefore, levelAfter, xpBefore, xpAfter (total XP), intoBefore, needBefore,
--             intoAfter, needAfter (XP inside the level / XP that level needs; need 0 = max level),
--             progressBefore, progressAfter (0..1), rewards = { { level, id, name } } },
--     career = { matches, wins },
--     earnings = { lines = { { label, count, credits, text } }, total, walletAfter } }
--
-- Dev hooks (DevCommands): devQueue, devJoin, devTeam, devSkip, devSetTimeLeft, devForceArena,
-- devReaward, describe.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Signal = require(Shared.Util.Signal)
local State = require(Shared.State)
local Types = require(Shared.Types)
local HQBuilder = require(script.Parent.Parent.Map.HQBuilder)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MatchSystem = require(script.Parent.MatchSystem)
local RewardSystem = require(script.Parent.RewardSystem)
local StatsSystem = require(script.Parent.StatsSystem)
local ContractSystem = require(script.Parent.ContractSystem)
local AchievementSystem = require(script.Parent.AchievementSystem)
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
local PICK_ENDS_ATTR = "PickEndsAt"
local IN_SESSION: { [string]: boolean } = { Voting = true, Briefing = true, InMatch = true }
-- HQ ProximityPrompt actions relayed as FlowNotice("OpenMenu", action).
local PROMPT_ACTIONS: { [string]: boolean } = {
	Deploy = true,
	Loadout = true,
	Armory = true,
	Shop = true,
	Daily = true,
	Locker = true,
}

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
local JOIN_PICK_SECONDS: number = Config.SessionFlow.JoinPickSeconds
local SOLO_START: boolean = Config.Session.SoloStart == true
local SOLO_START_SECONDS: number = math.max(0, Config.Session.SoloStartSeconds)

-- ResultsEndsAt is in State.Key now; the widened setter is kept so this file does not depend on it.
local setStateLoose: (string, any) -> () = State.set :: any

local queue: { Player } = {}
local session: Session? = nil
local sessionCount = 0
local idleSince = 0 -- server time the last session finished (the solo countdown starts no earlier)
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

-- Solo start: the server time a queue shorter than MatchSystem.minPlayers() starts with bots (a
-- time already past means now), or nil when it does not apply (a session is running, the queue is
-- empty or already long enough, solo start or bots are off).
local function soloStartAt(): number?
	if not SOLO_START or session ~= nil or #queue == 0 or #queue >= MatchSystem.minPlayers() then
		return nil
	end
	if not Config.Bots.Enabled or MatchSystem.botFill() <= 0 then
		return nil
	end
	local earliest = math.huge
	for _, player in queue do
		local at = player:GetAttribute("QueuedAt")
		if typeof(at) == "number" and at == at and at < earliest then
			earliest = at
		end
	end
	if earliest == math.huge then
		earliest = State.now()
	end
	local from = math.max(earliest, idleSince)
	-- Nobody else can queue: every human in the server is in the queue already.
	if #Players:GetPlayers() <= #queue then
		return from
	end
	return from + SOLO_START_SECONDS
end

local function publishQueue()
	State.set("QueueCount", #queue)
	State.set("QueueNeeded", MatchSystem.minPlayers())
	setStateLoose("QueueSoloAt", soloStartAt() or 0)
end

local function setFlow(player: Player, state: FlowState)
	local old = flowOf(player)
	if old == state then
		return
	end
	player:SetAttribute(FLOW_ATTR, state)
	if state ~= "Results" then
		player:SetAttribute("ResultPose", nil)
		player:SetAttribute("ResultPoseAt", nil)
	end
	if state ~= "Queued" then
		player:SetAttribute("QueuedAt", nil)
	end
	if state ~= "Briefing" then
		player:SetAttribute("BriefingReady", nil)
		player:SetAttribute(PICK_ENDS_ATTR, nil)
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

local function numberOr(value: any, fallback: number): number
	if typeof(value) == "number" and value == value then
		return value
	end
	return fallback
end

----------------------------------------------------------------------------------------------------
-- Leaving and joining
----------------------------------------------------------------------------------------------------

-- With streaming on, the client only has what is near its character (in HQ, far from the arena).
-- The team picker looks at the arena from its spectator view, so ask for that area to stream in.
local STREAM_AHEAD = 60 -- studs along the spectator view; the arena floor is about this far away
local function streamArena(player: Player)
	if not workspace.StreamingEnabled then
		return
	end
	task.spawn(function()
		local ok, view = pcall(ArenaSystem.spectatorCFrame, ArenaSystem.active())
		if not ok or typeof(view) ~= "CFrame" then
			return
		end
		for _, at in { view.Position + view.LookVector * STREAM_AHEAD, view.Position } do
			if player.Parent ~= Players then
				return
			end
			pcall(function()
				player:RequestStreamAroundAsync(at)
			end)
		end
	end)
end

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
	TeamSystem.removePicker(player)
	if s.phase ~= "Results" then
		StatsSystem.remove(player)
	end
	if player.Parent == Players then
		player:SetAttribute("BriefingReady", nil)
		player:SetAttribute(PICK_ENDS_ATTR, nil)
	end
end

-- True when a player pressing FIND MATCH goes straight into the running session.
local function canJoinRunning(s: Session): boolean
	if #present(s) >= Config.Match.MaxPlayers then
		return false
	end
	return s.phase == "Briefing" or (s.phase == "Match" and MatchSystem.joinable())
end

-- Puts an HQ player into the running session's team picker.
local function joinRunning(s: Session, player: Player)
	removeFromQueue(player)
	if table.find(s.players, player) == nil then
		table.insert(s.players, player)
	end
	results[player] = nil
	setFlow(player, "Briefing")
	TeamSystem.addPicker(player)
	streamArena(player)
	if s.phase == "Match" then
		player:SetAttribute(PICK_ENDS_ATTR, State.now() + JOIN_PICK_SECONDS)
		notice(player, "Info", "JOINING THE MATCH IN PROGRESS")
	else
		notice(player, "Info", "MATCH FOUND")
	end
end

-- A joiner's pick during the match: deploy now at the team spawn.
local function deployJoiner(s: Session, player: Player)
	if session ~= s or s.phase ~= "Match" or not MatchSystem.joinable() then
		return
	end
	if player.Parent ~= Players or not inSession(player) or flowOf(player) ~= "Briefing" then
		return
	end
	TeamSystem.applyPicks({ player })
	setFlow(player, "InMatch")
	StatsSystem.add(player)
	MatchSystem.addPlayer(player)
end

-- Joiners still picking when the match is over go back to HQ (they were never deployed).
local function dropPickers(s: Session)
	for _, player in present(s) do
		if flowOf(player) == "Briefing" then
			leaveSession(player)
			setFlow(player, "HQ")
			notice(player, "Info", "THE MATCH ENDED BEFORE YOU DEPLOYED")
		end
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
		-- Already searching: a session that became joinable takes them now.
		local s = session
		if s and canJoinRunning(s) then
			joinRunning(s, player)
		end
		return
	end
	if state ~= "HQ" and state ~= "Results" then
		notice(player, "Error", "You can't search for a match right now.")
		return
	end
	if state == "Results" then
		leaveSession(player) -- PLAY AGAIN: done with this session's results
	end
	local s = session
	if state == "HQ" and s and canJoinRunning(s) then
		joinRunning(s, player)
		return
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
	if typeof(action) ~= "string" or not PROMPT_ACTIONS[action] then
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
	if action == "Daily" then
		HQBuilder.openCrateLid() -- cosmetic; everyone in HQ sees the lid lift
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
	-- Contracts (Part 2): this match's stats count toward daily / weekly contracts once.
	ContractSystem.recordMatch(snapshot, winner, remaining, tostring(State.get("SessionId")) .. ":" .. tostring(State.get("MatchIndex")))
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
				assists = row.assists,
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
	-- Achievements (Part 2): per-match bests and Flawless, after the career stats above are in.
	local okAch, achErr = pcall(AchievementSystem.recordMatch, snapshot, winner, remaining, tostring(State.get("SessionId")) .. ":" .. tostring(State.get("MatchIndex")))
	if not okAch then
		warn("[Blackline] achievements failed:", achErr)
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
		local earnings: any = if award and typeof(award.earnings) == "table"
			then award.earnings
			else { lines = {}, total = 0, walletAfter = numberOr(player:GetAttribute("Credits"), 0) }
		-- Level bar numbers (HEALTH_PROGRESSION_SPEC.md section 3): total XP before / after, and the
		-- XP inside each level against what that level needs, so the client draws "420 / 1,000 XP".
		local xpNow = numberOr(player:GetAttribute("XP"), 0)
		local xpBefore = if award then numberOr(award.xpBefore, xpNow) else xpNow
		local xpAfter = if award then numberOr(award.xpAfter, xpNow) else xpNow
		local levelBefore = if award then numberOr(award.levelBefore, level) else level
		local levelAfter = if award then numberOr(award.levelAfter, level) else level
		local intoBefore = math.max(0, xpBefore - Progression.xpForLevel(levelBefore))
		local needBefore = Progression.xpToNext(levelBefore)
		local intoAfter = math.max(0, xpAfter - Progression.xpForLevel(levelAfter))
		local needAfter = Progression.xpToNext(levelAfter)
		local rewards: { any } = {}
		if award and typeof(award.rewards) == "table" then
			for _, reward in award.rewards do
				table.insert(rewards, { level = reward.level, id = reward.id, name = reward.name })
			end
		end
		local career = {
			matches = if award then numberOr(award.career.matches, 0) else numberOr(player:GetAttribute("Career_Matches"), 0),
			wins = if award then numberOr(award.career.wins, 0) else numberOr(player:GetAttribute("Career_Wins"), 0),
		}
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
				healed = if award then numberOr(award.healed, 0) else 0,
				xp = if award then numberOr(award.xp, 0) else 0,
				credits = if award then numberOr(award.credits, 0) else 0,
				levelBefore = levelBefore,
				levelAfter = levelAfter,
				xpBefore = xpBefore,
				xpAfter = xpAfter,
				intoBefore = intoBefore,
				needBefore = needBefore,
				intoAfter = intoAfter,
				needAfter = needAfter,
				progressBefore = if needBefore > 0 then math.clamp(intoBefore / needBefore, 0, 1) else 1,
				progressAfter = if needAfter > 0 then math.clamp(intoAfter / needAfter, 0, 1) else 1,
				rewards = rewards,
			},
			career = career,
			earnings = earnings,
		}
		results[player] = payload
		-- The payload goes out first, so the results screen has its numbers when FlowState opens it.
		Net.event("Results"):FireClient(player, payload)
		setFlow(player, "Results")
		-- LoadCharacter runs asynchronously. Start the pose on the new avatar, even on a slow load.
		player.CharacterAdded:Once(function()
			if results[player] == payload and flowOf(player) == "Results" then
				player:SetAttribute("ResultPose", payload.outcome)
				player:SetAttribute("ResultPoseAt", workspace:GetServerTimeNow())
			end
		end)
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
	TeamSystem.resetPicker()
	RewardSystem.setSession(nil)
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
	idleSince = State.now()
	publishQueue()
end

local function runSession(solo: boolean)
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
	publishQueue() -- a session is running: no solo countdown for anyone left in the queue
	skipPhase = false
	timeOverride = nil
	State.set("SessionId", s.id)
	State.set("SessionArena", "")
	RewardSystem.setSession(s.key)
	for _, player in picked do
		results[player] = nil
		notice(player, "Info", if solo then "MATCH FOUND - BOTS FILL THE TEAMS" else "MATCH FOUND")
	end

	-- 1. Map vote (skipped with a single eligible arena or a dev-forced one).
	local arena = pickArena(s)
	if #present(s) == 0 then
		finishSession(s)
		return
	end

	-- 2. Team selection over the live map (the briefing): the arena goes live now, the picker opens,
	--    the loadout stays editable; READY is cosmetic.
	s.arena = arena
	State.set("SessionArena", arena)
	MatchSystem.prepare(arena)
	local briefingEnds = State.now() + Config.Flow.BriefingSeconds
	setPhase(s, "Briefing", briefingEnds)
	TeamSystem.openPicker(present(s))
	for _, player in present(s) do
		setFlow(player, "Briefing")
		streamArena(player)
	end
	waitUntil(briefingEnds, function()
		return #present(s) == 0
	end)
	local roster: { Player } = {}
	for _, player in present(s) do
		if flowOf(player) == "Briefing" then
			table.insert(roster, player)
		end
	end
	if #roster == 0 then
		finishSession(s)
		return
	end

	-- 3. Live match. Undecided players join the smaller team; picks become teams. FlowState next:
	--    the respawn reads it to pick arena spawns and weapons.
	TeamSystem.closePicker()
	TeamSystem.applyPicks(roster)
	setPhase(s, "Match", 0)
	for _, player in roster do
		setFlow(player, "InMatch")
	end
	StatsSystem.begin(roster)
	local winner = MatchSystem.runSession(arena, roster)
	dropPickers(s)
	TeamSystem.resetPicker()
	if #present(s) == 0 then
		StatsSystem.freeze()
		finishSession(s)
		return
	end
	-- A short beat with the winner banner on the arena (combat is no longer live).
	task.wait(RESULTS_DELAY)
	dropPickers(s)
	StatsSystem.freeze()

	-- 4. Results, then back to idle.
	showResults(s, winner)
	finishSession(s)
end

-- Queued players move into the running session as soon as it can take them (they queued during the
-- vote, or before a slot opened). This runs on the screens loop: runSession holds the main loop for
-- the whole session, so a check there would never run while a session is live.
local function admitQueued()
	local s = session
	if s == nil or #queue == 0 or not canJoinRunning(s) then
		return
	end
	for _, player in table.clone(queue) do
		if session ~= s or not canJoinRunning(s) then
			return
		end
		if player.Parent == Players and flowOf(player) == "Queued" then
			joinRunning(s, player)
		end
	end
end

-- Joiners who have not picked by their deadline join the smaller team (the pick deploys them).
local function checkJoiners()
	local s = session
	if s == nil or s.phase ~= "Match" then
		return
	end
	local now = State.now()
	for _, player in present(s) do
		if flowOf(player) == "Briefing" then
			local endsAt = player:GetAttribute(PICK_ENDS_ATTR)
			if typeof(endsAt) == "number" and now >= endsAt then
				if TeamSystem.pickOf(player) == nil then
					TeamSystem.autoPick(player) -- fires Picked -> deployJoiner
				else
					deployJoiner(s, player) -- picked earlier, but the deploy did not happen
				end
			end
		end
	end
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
	local blue, red = Config.Teams.Teal.DisplayName, Config.Teams.Amber.DisplayName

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
		title = "TEAM SELECT"
		detail = "DEPLOYING TO " .. arenaLabel
		footer = string.format(
			"%s %d/%d  -  %d/%d %s",
			blue,
			numberOr(State.get("TeamCountTeal"), 0),
			TeamSystem.capacity(),
			numberOr(State.get("TeamCountAmber"), 0),
			TeamSystem.capacity(),
			red
		)
		clockText = clock(State.get("SessionEndsAt"))
	elseif phase == "Match" then
		local matchPhase = State.get("Phase")
		title = if matchPhase == "SuddenDeath" then "SUDDEN DEATH" elseif matchPhase == "PreMatch" then "DEPLOYING" else "MATCH LIVE"
		titleColor = if matchPhase == "SuddenDeath" then colors.Orange else colors.Text
		detail = arenaLabel .. "  ·  " .. (if State.get("Mode") == "Core" then "CORE" else "TEAM DEATHMATCH")
		footer = string.format("%s %d  -  %d %s", blue, teal, amber, red)
		clockText = clock(State.get("PhaseEndsAt"))
	elseif phase == "Results" then
		title = "RESULTS"
		local winner = State.get("Winner")
		local winnerName = if winner == "Teal" then blue elseif winner == "Amber" then red else nil
		detail = if winnerName then winnerName .. " WINS  ·  " .. arenaLabel else "DRAW  ·  " .. arenaLabel
		footer = string.format("%s %d  -  %d %s", blue, teal, amber, red)
		clockText = clock(State.get("SessionEndsAt"))
	end
	HQBuilder.setText("Center", "Title", title, titleColor)
	HQBuilder.setText("Center", "Detail", detail)
	HQBuilder.setText("Center", "Footer", footer)
	HQBuilder.setText("Center", "Clock", clockText)

	-- FLOW_SPEC: QueueCount/QueueNeeded, "SEARCHING…" or "MATCH IN PROGRESS".
	local deployStatus: string
	local soloAt = soloStartAt()
	if (phase == "Idle" or phase == nil) and count > 0 and soloAt then
		deployStatus = string.format("SEARCHING %d/%d  BOTS IN %dS", count, needed, math.max(0, math.ceil(soloAt - State.now())))
	elseif phase == "Idle" or phase == nil then
		deployStatus = string.format(if count > 0 then "SEARCHING %d/%d" else "QUEUE %d/%d", count, needed)
	elseif s and canJoinRunning(s) then
		deployStatus = "MATCH LIVE - JOIN NOW"
	else
		deployStatus = "MATCH IN PROGRESS"
	end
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

local nextEmote: { [Player]: number } = {}
local function onEmote(player: Player, name: any)
	local poses = Config.OperatorPoses
	local now = workspace:GetServerTimeNow()
	if now < (nextEmote[player] or 0) then
		return
	end
	nextEmote[player] = now + poses.Cooldown
	local flow = flowOf(player)
	if (flow ~= "HQ" and flow ~= "Queued") or typeof(name) ~= "string"
		or #name > 16 or not table.find(poses.Emotes, name) then
		return
	end
	local character = player.Character
	local human = character and character:FindFirstChildOfClass("Humanoid")
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not character or not human or human.Health <= 0 or human.Sit or not root or not root:IsA("BasePart")
		or root.AssemblyLinearVelocity.Magnitude > poses.MovingSpeed then
		return
	end
	Net.event("HQEmote"):FireAllClients(character, name, now)
end

local function onPlayerRemoving(player: Player)
	nextEmote[player] = nil
	removeFromQueue(player)
	leaveSession(player)
	StatsSystem.remove(player)
	results[player] = nil
	windows[player] = nil
	lastResultsRequest[player] = nil
end

function SessionSystem.init()
	local refs = HQBuilder.ensure()
	for _, prompt in refs.allPrompts do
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
	Net.event("HQEmote").OnServerEvent:Connect(onEmote)
	Net.event("FlowReturnHQ").OnServerEvent:Connect(onReturnHQ)
	Net.event("QueueJoin").OnServerEvent:Connect(onQueueJoin)
	Net.event("QueueLeave").OnServerEvent:Connect(onQueueLeave)
	Net.event("BriefingReady").OnServerEvent:Connect(onBriefingReady)
	Net.event("ResultsRequest").OnServerEvent:Connect(onResultsRequest)
	-- A pick during the match deploys a joiner at once (briefing picks wait for the countdown).
	TeamSystem.Picked:Connect(function(player: any, _team: any)
		local s = session
		if s and s.phase == "Match" and typeof(player) == "Instance" and player:IsA("Player") then
			deployJoiner(s, player)
		end
	end)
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
			local okAdmit, admitErr = pcall(admitQueued)
			if not okAdmit then
				warn("[Crosswire] queue into session:", admitErr)
			end
			local okJoin, joinErr = pcall(checkJoiners)
			if not okJoin then
				warn("[Crosswire] joiners:", joinErr)
			end
			-- Counts follow teams that change outside the picker (leavers, deaths do not matter).
			pcall(TeamSystem.publishPicker)
			task.wait(LOOP_SECONDS)
		end
	end)
	while true do
		publishQueue()
		-- (Queued players joining a running session: admitQueued, on the screens loop.)
		-- A full queue starts at once; a shorter one when its solo start time comes (with bots).
		local full = #queue >= MatchSystem.minPlayers()
		local soloAt = if session == nil and not full then soloStartAt() else nil
		if session == nil and #queue > 0 and (full or (soloAt ~= nil and State.now() >= soloAt)) then
			local ok, err = pcall(runSession, not full)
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

-- Studio (/cwjoin): join the running session's team picker now, as FIND MATCH would.
function SessionSystem.devJoin(player: Player): string
	local s = session
	if s == nil then
		return "no session running (/cwsolo starts one)"
	end
	local state = flowOf(player)
	if state ~= nil and IN_SESSION[state] then
		return "already in the session"
	end
	if not canJoinRunning(s) then
		return "the session is not joinable right now (" .. s.phase .. ")"
	end
	if state == "Results" then
		leaveSession(player)
	end
	if state == nil or state == "Opening" then
		setFlow(player, "HQ")
		TeamSystem.sendToHQ(player)
	end
	joinRunning(s, player)
	return "joined the " .. s.phase .. " phase; pick a team"
end

-- Studio (/cwteam red|blue): pick for a player in the picker (balance ignored), or switch a
-- deployed player's team.
function SessionSystem.devTeam(player: Player, choice: string): string
	local lowered = string.lower(choice)
	local team: Types.TeamName? = nil
	for _, name in Config.TeamOrder do
		local info = Config.Teams[name]
		if info and (string.lower(info.PickName) == lowered or string.lower(info.DisplayName) == lowered or string.lower(name) == lowered) then
			team = if name == "Amber" then "Amber" elseif name == "Teal" then "Teal" else nil
		end
	end
	if team == nil then
		return "Usage: /cwteam red|blue"
	end
	return TeamSystem.devPick(player, team)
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
	local soloAt = soloStartAt()
	local soloIn = if soloAt then string.format("%.1f", math.max(0, soloAt - State.now())) else "-"
	local parts: { string } = {
		string.format(
			"phase=%s id=%s arena=%s endsAt=%.1f now=%.1f queue=%d/%d soloIn=%s bots=%d picker=%s teal=%s amber=%s cap=%s",
			tostring(State.get("SessionPhase")),
			tostring(State.get("SessionId")),
			tostring(State.get("SessionArena")),
			numberOr(State.get("SessionEndsAt"), 0),
			State.now(),
			#queue,
			MatchSystem.minPlayers(),
			soloIn,
			MatchSystem.botFill(),
			tostring(State.get("TeamPickOpen")),
			tostring(State.get("TeamCountTeal")),
			tostring(State.get("TeamCountAmber")),
			tostring(State.get("TeamCapacity"))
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
		local pick = TeamSystem.pickOf(player)
		table.insert(parts, string.format(
			"%s:%s%s%s",
			player.Name,
			tostring(flowOf(player)),
			if team then "(" .. team.Name .. ")" else "",
			if pick then "[picked " .. pick .. "]" else ""
		))
	end
	return table.concat(parts, " ")
end

return SessionSystem
