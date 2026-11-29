--!strict
-- One match inside a session (docs/blackline/FLOW_SPEC.md, "Match integration").
-- SessionSystem owns the flow (queue, vote, briefing, results); it calls
-- MatchSystem.runSession(arenaId, players), which activates the arena, gives the session's players
-- teams (bots fill each team to Config.Bots.FillToTeamSize), and yields through
--   PreMatch -> Active (4:00) -> [SuddenDeath 0:30 on a tie] -> PostMatch
-- before it returns the winner ("Teal", "Amber" or "Draw").
-- Floodline plays the Core mode (first to 3 captures); the gem 1.0 arenas play team deathmatch
-- (first to TdmKillsToWin kills). First to the target wins; when time runs out the leader wins; a
-- tie goes to sudden death, then a draw. Every match resets scores, switches, the Core, gadgets,
-- the environment and props, and spawns everyone fresh. Ending a match resets the switches at
-- once, which cancels any warning or move still in progress.
--
-- The match stops early (returning a draw) when none of its players is still deployed: they all
-- left the server or the session. Between matches the server sits in "Waiting" with no bots
-- (MatchSystem.idle), so HQ stays empty of AI.
--
-- Dev hooks (DevCommands, Studio only): devSetMinPlayers (the queue size that starts a session),
-- devEndMatch, devSetTimeLeft, devScore, devSetBotFill.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local Types = require(Shared.Types)
local ArenaSystem = require(script.Parent.ArenaSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local GadgetSystem = require(script.Parent.GadgetSystem)
local Environment = require(script.Parent.Parent.Environment.Environment)
local BotSystem = require(script.Parent.BotSystem)
local CoreSystem = require(script.Parent.CoreSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local PropSystem = require(script.Parent.PropSystem)

local MatchSystem = {}

local phase: Types.Phase = "Waiting"
local scores: { [string]: number } = { Teal = 0, Amber = 0 }
local pendingWinner: Types.TeamName? = nil
local matchIndex = 0
local minPlayersOverride: number? = nil
local forceEnd = false
local timeOverride: number? = nil
local running = false
local roster: { Player } = {}
local botFill = Config.Bots.FillToTeamSize

local function announce(message: Types.Announcement)
	Net.event("Announce"):FireAllClients(message)
end

local function setPhase(newPhase: Types.Phase, endsAt: number)
	phase = newPhase
	State.set("Phase", newPhase)
	State.set("PhaseEndsAt", endsAt)
end

local function publishScores()
	State.set("ScoreTeal", scores.Teal)
	State.set("ScoreAmber", scores.Amber)
end

-- Players needed in the queue to start a session (Config.Match.MinPlayers, or a dev override).
function MatchSystem.minPlayers(): number
	return minPlayersOverride or Config.Match.MinPlayers
end

-- A match goes on while at least one of its players is still deployed.
local function anyoneDeployed(): boolean
	local deployed = 0
	for _, player in roster do
		if player.Parent == Players and TeamSystem.inMatch(player) then
			deployed += 1
		end
	end
	local tealBots, amberBots = BotSystem.counts()
	State.set("PlayerCount", deployed + tealBots + amberBots)
	return deployed > 0
end

local function defaultShutter(): Types.Side
	-- Alternate the starting shutter each match so neither side always starts covered.
	return if matchIndex % 2 == 1 then "West" else "East"
end

local function scoreToWin(): number
	return if ArenaSystem.isCoreMode() then Config.Match.ScoreToWin else Config.Match.TdmKillsToWin
end

local function onScored(team: Types.TeamName, scorerName: string, quiet: boolean?)
	if phase ~= "Active" and phase ~= "SuddenDeath" then
		return
	end
	scores[team] += 1
	publishScores()
	if not quiet then
		announce({ kind = "Score", team = team, player = scorerName })
	end
	if phase == "SuddenDeath" or scores[team] >= scoreToWin() then
		pendingWinner = team
	end
end

-- Waits until the phase ends. Returns "time", "abort" (nobody deployed any more), "end" (check
-- passed) or "forced" (dev command).
local function waitPhase(endsAt: number, check: (() -> boolean)?): string
	local deadline = endsAt
	while true do
		if check and check() then
			return "end"
		end
		if not anyoneDeployed() then
			return "abort"
		end
		if forceEnd then
			forceEnd = false
			return "forced"
		end
		local override = timeOverride
		if override then
			timeOverride = nil
			deadline = State.now() + override
			State.set("PhaseEndsAt", deadline)
		end
		if State.now() >= deadline then
			return "time"
		end
		task.wait(0.1)
	end
end

local function winnerByScore(): string
	if scores.Teal > scores.Amber then
		return "Teal"
	elseif scores.Amber > scores.Teal then
		return "Amber"
	end
	return "Draw"
end

local function resetWorld()
	SwitchSystem.reset(defaultShutter()) -- cancels pending switch changes right away
	CoreSystem.reset()
	GadgetSystem.reset()
	Environment.reset()
end

local function endMatch(winner: string)
	State.set("Winner", winner)
	setPhase("PostMatch", State.now())
	resetWorld()
	announce({ kind = "MatchEnd", team = winner })
end

local function runMatch(arenaId: string): string
	matchIndex += 1
	State.set("MatchIndex", matchIndex)
	scores.Teal, scores.Amber = 0, 0
	publishScores()
	pendingWinner = nil
	forceEnd = false
	timeOverride = nil
	State.set("Winner", "")
	State.set("MinPlayers", MatchSystem.minPlayers())

	if not ArenaSystem.queue(arenaId) then
		warn("[Crosswire] unknown arena " .. arenaId .. "; using the rotation")
	end
	local arena = ArenaSystem.advance()
	CoreSystem.setEnabled(arena.mode == "Core")
	TeamSystem.assignSession(roster)
	resetWorld()
	PropSystem.populate(arena)
	BotSystem.setFill(botFill)
	TeamSystem.respawnAll(roster)
	BotSystem.respawnAll()

	local preEnds = State.now() + Config.Match.PreMatchSeconds
	setPhase("PreMatch", preEnds)
	if waitPhase(preEnds) == "abort" then
		return "Draw"
	end

	local activeEnds = State.now() + Config.Match.MatchSeconds
	setPhase("Active", activeEnds)
	announce({ kind = "MatchStart", text = arena.displayName })
	local result = waitPhase(activeEnds, function()
		return pendingWinner ~= nil
	end)
	if result == "abort" then
		return "Draw"
	end

	local winner = pendingWinner or winnerByScore()
	if winner == "Draw" and result ~= "forced" then
		local sdEnds = State.now() + Config.Match.SuddenDeathSeconds
		setPhase("SuddenDeath", sdEnds)
		announce({ kind = "SuddenDeath" })
		local sd = waitPhase(sdEnds, function()
			return pendingWinner ~= nil
		end)
		if sd == "abort" then
			return "Draw"
		end
		winner = pendingWinner or "Draw"
	end
	return winner
end

-- Plays one match on `arenaId` with the session's `players` (their FlowState must already be
-- "InMatch"). Yields until it is over and returns "Teal", "Amber" or "Draw". The players keep
-- their teams afterwards (SessionSystem reads them for the results, then sends everyone to HQ and
-- calls MatchSystem.idle()).
function MatchSystem.runSession(arenaId: string, players: { Player }): string
	if running then
		warn("[Crosswire] MatchSystem.runSession called while a match is running")
		return "Draw"
	end
	running = true
	roster = table.clone(players)
	local ok, result = pcall(runMatch, arenaId)
	local winner: string = if ok and (result == "Teal" or result == "Amber") then result else "Draw"
	if not ok then
		warn("[Crosswire] match failed:", result)
	end
	-- A failing reset must never leave `running` stuck: every later session would skip its match.
	local okEnd, endErr = pcall(endMatch, winner)
	if not okEnd then
		warn("[Crosswire] match end failed:", endErr)
	end
	running = false
	return winner
end

-- Between sessions: no bots, nothing live, the arena stays loaded for the next match.
function MatchSystem.idle()
	if running then
		return
	end
	roster = {}
	BotSystem.setFill(0)
	setPhase("Waiting", 0)
	State.set("PlayerCount", 0)
end

function MatchSystem.isRunning(): boolean
	return running
end

function MatchSystem.scores(): { Teal: number, Amber: number }
	return { Teal = scores.Teal, Amber = scores.Amber }
end

-- Dev hooks (Studio-only callers; see DevCommands)
function MatchSystem.devSetMinPlayers(count: number)
	minPlayersOverride = math.clamp(math.floor(count), 1, Config.Match.MaxPlayers)
	State.set("MinPlayers", MatchSystem.minPlayers())
	State.set("QueueNeeded", MatchSystem.minPlayers())
end

function MatchSystem.devEndMatch()
	forceEnd = true
end

function MatchSystem.devSetTimeLeft(seconds: number)
	timeOverride = math.max(0, seconds)
end

function MatchSystem.devScore(team: Types.TeamName, scorerName: string)
	onScored(team, scorerName)
end

-- Bots per team during sessions (0 turns them off). Applies at once when a match is running.
function MatchSystem.devSetBotFill(size: number)
	botFill = math.clamp(math.floor(size), 0, Config.Match.MaxPlayers // 2)
	if running then
		BotSystem.setFill(botFill)
	end
end

function MatchSystem.botFill(): number
	return botFill
end

function MatchSystem.phase(): Types.Phase
	return phase
end

function MatchSystem.init()
	setPhase("Waiting", 0)
	publishScores()
	State.set("Winner", "")
	State.set("MatchIndex", 0)
	State.set("MinPlayers", MatchSystem.minPlayers())
	-- No bots outside sessions (BotSystem's own loop keeps whatever fill it was last given).
	BotSystem.setFill(0)
	CoreSystem.Scored:Connect(function(team: Types.TeamName, scorerName: string)
		if ArenaSystem.isCoreMode() then
			onScored(team, scorerName)
		end
	end)
	-- Team deathmatch: every enemy elimination scores for the shooter's team (the kill feed shows it).
	WeaponSystem.Eliminated:Connect(function(shooterTeam: Types.TeamName, shooterName: string, victimTeam: string)
		if ArenaSystem.isCoreMode() then
			return
		end
		if (victimTeam == "Teal" or victimTeam == "Amber") and victimTeam ~= shooterTeam then
			onScored(shooterTeam, shooterName, true)
		end
	end)
end

function MatchSystem.start()
	-- A clean, idle world until the first session deploys.
	resetWorld()
	CoreSystem.setEnabled(ArenaSystem.isCoreMode())
end

return MatchSystem
