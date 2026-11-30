--!strict
-- Replicated match state as attributes on ReplicatedStorage.CrosswireState.
-- The server writes, every client reads. Attributes replicate automatically and
-- late joiners get the current values, so the HUD never has to ask for a snapshot.
-- All timestamps use workspace:GetServerTimeNow(), which is synced on both sides.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

export type Key =
	-- match
	"Phase"
	| "PhaseEndsAt"
	| "ScoreTeal"
	| "ScoreAmber"
	| "Winner"
	| "MinPlayers"
	| "PlayerCount"
	| "MatchIndex"
	| "ArenaId"
	| "ArenaName"
	| "Mode"
	| "ScoreToWin"
	-- core
	| "CoreState"
	| "CoreCarrier"
	| "CoreTeam"
	| "CoreReturnAt"
	-- switches
	| "BridgePhase"
	| "BridgePhaseEndsAt"
	| "BridgeReadyAt"
	| "ShutterPhase"
	| "ShutterPhaseEndsAt"
	| "ShutterReadyAt"
	| "ShutterClosed"
	| "ShutterWarnSide"
	-- map vote (VoteSystem)
	| "VoteOpen"
	| "VoteRound"
	| "VoteEndsAt"
	| "VoteOptions"
	| "VoteCounts"
	| "VoteWinner"
	| "VoteEligible"
	-- player flow (docs/blackline/FLOW_SPEC.md)
	| "SessionPhase"
	| "SessionId"
	| "SessionArena"
	| "SessionEndsAt"
	| "ResultsEndsAt"
	| "QueueCount"
	| "QueueNeeded"
	| "QueueSoloAt" -- server time a short queue starts with bots (0 = none pending)
	-- team picker (EQUIPMENT_SPEC.md section 7)
	| "TeamPickOpen"
	| "TeamCountTeal"
	| "TeamCountAmber"
	| "TeamCapacity"
	| "SpectatorCFrame" -- CFrame: the picker camera over the live arena (ArenaSystem.spectatorCFrame)

local FOLDER_NAME = "CrosswireState"

local State = {}

local folder: Instance? = nil

local function getFolder(): Instance
	if folder then
		return folder
	end
	if RunService:IsServer() then
		local existing = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
		if existing then
			folder = existing
		else
			local created = Instance.new("Configuration")
			created.Name = FOLDER_NAME
			created.Parent = ReplicatedStorage
			folder = created
		end
	else
		folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	end
	return folder :: Instance
end

function State.set(key: Key, value: any)
	getFolder():SetAttribute(key, value)
end

function State.get(key: Key): any
	return getFolder():GetAttribute(key)
end

function State.changed(key: Key, callback: (value: any) -> ()): RBXScriptConnection
	local target = getFolder()
	return target:GetAttributeChangedSignal(key):Connect(function()
		callback(target:GetAttribute(key))
	end)
end

function State.now(): number
	return workspace:GetServerTimeNow()
end

function State.isCombatLive(): boolean
	local phase = State.get("Phase")
	return phase == "Active" or phase == "SuddenDeath"
end

return State
