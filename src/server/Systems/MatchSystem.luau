--!strict
-- Match flow: Waiting -> PreMatch -> Active (4:00) -> [SuddenDeath 0:30 on a tie] -> PostMatch.
-- Each match runs on the next arena in the rotation (ArenaSystem). Floodline plays the Core mode
-- (first to 3 captures); the gem 1.0 arenas play team deathmatch (first to TdmKillsToWin kills).
-- First to the target wins; when time runs out the leader wins; a tie goes to sudden death, then a draw.
-- Every new match resets scores, switches, the Core and respawns everyone. Ending a match also
-- resets the switches immediately, which cancels any warning or move still in progress.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local ArenaSystem = require(script.Parent.ArenaSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local GadgetSystem = require(script.Parent.GadgetSystem)
local Environment = require(script.Parent.Parent.Environment.Environment)
local BotSystem = require(script.Parent.BotSystem)
local CoreSystem = require(script.Parent.CoreSystem)
local SwitchSystem = require(script.Parent.SwitchSystem)
local TeamSystem = require(script.Parent.TeamSystem)

local MatchSystem = {}

local phase: Types.Phase = "Waiting"
local scores: { [string]: number } = { Teal = 0, Amber = 0 }
local pendingWinner: Types.TeamName? = nil
local matchIndex = 0
local minPlayersOverride: number? = nil
local forceEnd = false
local timeOverride: number? = nil

local function minPlayers(): number
	return minPlayersOverride or Config.Match.MinPlayers
end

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

-- Participants are humans plus bots, but a match never runs without a human.
local function enoughPlayers(): boolean
	local humans = #Players:GetPlayers()
	local tealHumans, amberHumans = TeamSystem.counts()
	local tealBots, amberBots = BotSystem.counts()
	local teal, amber = tealHumans + tealBots, amberHumans + amberBots
	State.set("PlayerCount", teal + amber)
	State.set("MinPlayers", minPlayers())
	if humans < 1 or teal + amber < minPlayers() then
		return false
	end
	if minPlayers() >= 2 then
		return teal > 0 and amber > 0
	end
	return true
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

-- Waits until the phase ends. Returns "time", "abort" (not enough players), "end" (check passed)
-- or "forced" (dev command).
local function waitPhase(endsAt: number, check: (() -> boolean)?): string
	local deadline = endsAt
	while true do
		if check and check() then
			return "end"
		end
		if not enoughPlayers() then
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

local function endMatch(winner: string)
	State.set("Winner", winner)
	setPhase("PostMatch", State.now() + Config.Match.PostMatchSeconds)
	SwitchSystem.reset(defaultShutter()) -- cancels pending switch changes right away
	CoreSystem.reset()
	GadgetSystem.reset()
	Environment.reset()
	announce({ kind = "MatchEnd", team = winner })
	waitPhase(State.now() + Config.Match.PostMatchSeconds)
end

local function runMatch()
	matchIndex += 1
	State.set("MatchIndex", matchIndex)
	scores.Teal, scores.Amber = 0, 0
	publishScores()
	pendingWinner = nil
	forceEnd = false
	State.set("Winner", "")

	local arena = ArenaSystem.advance()
	CoreSystem.setEnabled(arena.mode == "Core")
	TeamSystem.balance()
	SwitchSystem.reset(defaultShutter())
	CoreSystem.reset()
	GadgetSystem.reset()
	Environment.reset()
	TeamSystem.respawnAll()
	BotSystem.respawnAll()

	local preEnds = State.now() + Config.Match.PreMatchSeconds
	setPhase("PreMatch", preEnds)
	if waitPhase(preEnds) == "abort" then
		return
	end

	local activeEnds = State.now() + Config.Match.MatchSeconds
	setPhase("Active", activeEnds)
	announce({ kind = "MatchStart", text = arena.displayName })
	local result = waitPhase(activeEnds, function()
		return pendingWinner ~= nil
	end)
	if result == "abort" then
		return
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
			return
		end
		winner = pendingWinner or "Draw"
	end
	endMatch(winner)
end

-- Dev hooks (Studio-only callers; see DevCommands)
function MatchSystem.devSetMinPlayers(count: number)
	minPlayersOverride = math.clamp(math.floor(count), 1, Config.Match.MaxPlayers)
	State.set("MinPlayers", minPlayers())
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

function MatchSystem.phase(): Types.Phase
	return phase
end

function MatchSystem.init()
	setPhase("Waiting", 0)
	publishScores()
	State.set("Winner", "")
	State.set("MatchIndex", 0)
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
	while true do
		setPhase("Waiting", 0)
		SwitchSystem.reset(defaultShutter())
		CoreSystem.reset()
	GadgetSystem.reset()
	Environment.reset()
		scores.Teal, scores.Amber = 0, 0 -- an aborted match leaves no stale score on the HUD
		publishScores()
		while true do
			-- Rebalance while waiting, so a team emptied by a leaver can be refilled.
			TeamSystem.balance()
			if enoughPlayers() then
				break
			end
			task.wait(0.5)
		end
		runMatch()
	end
end

return MatchSystem
