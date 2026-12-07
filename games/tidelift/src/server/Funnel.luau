--!strict
-- Funnel: the only module that calls AnalyticsService. Logs the one-time onboarding funnel (steps recorded in
-- the profile through PlayerData) and the per-run RunFlow funnel. Every call is pcall'd; a failure stops nothing.

local AnalyticsService = game:GetService("AnalyticsService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local CraneService = require(script.Parent.CraneService)
local PlayerData = require(script.Parent.PlayerData)
local PodService = require(script.Parent.PodService)
local Rewards = require(script.Parent.Rewards)
local RoundService = require(script.Parent.RoundService)

type FunnelDeps = {
	round: RoundService.RoundService,
	crane: CraneService.CraneService,
	pods: PodService.PodService,
	playerData: PlayerData.PlayerData,
	analyticsService: any?, -- default game:GetService("AnalyticsService")
}

-- The last RunFlow step logged for one player in one run.
type RunProgress = { runKey: string, step: number }

type FunnelFields = {
	_access: RoundService.RoundAccess,
	_playerData: PlayerData.PlayerData,
	_analytics: any,
	_runProgress: { [Player]: RunProgress },
	_warned: { [string]: boolean }, -- step names whose failure was already warned
	_signalConnections: { Signal.Connection },
	_connections: { RBXScriptConnection },
}

local ONBOARDING = GameConfig.Analytics.OnboardingSteps
local RUN_FUNNEL = GameConfig.Analytics.RunFunnelName
local RUN_STEPS = GameConfig.Analytics.RunSteps

local Funnel = {}
Funnel.__index = Funnel

export type Funnel = typeof(setmetatable({} :: FunnelFields, Funnel))

-- One analytics call in pcall. The first failure per step name is warned; nothing is retried.
function Funnel._call(self: Funnel, stepName: string, fn: () -> ())
	local ok, err = pcall(fn :: () -> any)
	if not ok and not self._warned[stepName] then
		self._warned[stepName] = true
		warn(string.format("[Funnel] %s not logged: %s", stepName, tostring(err)))
	end
end

-- Onboarding step `step` for `player`: logged once ever, in order, only from a loaded profile.
function Funnel._onboard(self: Funnel, player: Player, step: number)
	if not self._playerData:advanceOnboarding(player, step) then
		return
	end
	local stepName = ONBOARDING[step]
	self:_call(stepName, function()
		self._analytics:LogOnboardingFunnelStepEvent(player, step, stepName)
	end)
end

-- RunFlow step `step` for `player` in run `runKey`: at most once per player per run, in order.
function Funnel._runStep(self: Funnel, player: Player, runKey: string, step: number)
	local progress = self._runProgress[player]
	if step == 1 then
		self._runProgress[player] = { runKey = runKey, step = 1 }
	elseif progress and progress.runKey == runKey and progress.step == step - 1 then
		progress.step = step
	else
		return
	end
	local stepName = RUN_STEPS[step]
	self:_call(RUN_FUNNEL .. "." .. stepName, function()
		self._analytics:LogFunnelStepEvent(player, RUN_FUNNEL, runKey, step, stepName)
	end)
end

function Funnel._runKey(self: Funnel, roundId: number): string
	return Rewards.runKey(self._playerData:getSessionId(), roundId)
end

-- Every player in the server who is a participant of the current run (during Running only).
function Funnel._participants(self: Funnel): { Player }
	local list: { Player } = {}
	if self._access.getPhase() ~= "Running" then
		return list
	end
	for _, player in Players:GetPlayers() do
		if self._access.isParticipant(player) then
			table.insert(list, player)
		end
	end
	return list
end

function Funnel._onRunStarted(self: Funnel, roundId: number, userIds: { number })
	local runKey = self:_runKey(roundId)
	for _, userId in userIds do
		local player = Players:GetPlayerByUserId(userId)
		if player and player.Parent == Players then
			self:_onboard(player, 2)
			self:_runStep(player, runKey, 1)
		end
	end
end

-- crane.Hooked (onboarding 3, RunFlow 2) and pods.Delivered (onboarding 4, RunFlow 3), for the whole crew.
function Funnel._onCrewStep(self: Funnel, onboardingStep: number, runStep: number)
	local runKey = self:_runKey(self._access.getRoundId())
	for _, player in self:_participants() do
		self:_onboard(player, onboardingStep)
		self:_runStep(player, runKey, runStep)
	end
end

function Funnel._onRunFinished(self: Funnel, report: RoundTypes.RunReport)
	local runKey = self:_runKey(report.roundId)
	for _, userId in report.participants do
		local player = Players:GetPlayerByUserId(userId)
		if player and player.Parent == Players then
			self:_onboard(player, 5)
			self:_runStep(player, runKey, 4)
		end
	end
end

-- Tests only: drops every connection and listener.
function Funnel.destroy(self: Funnel)
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	table.clear(self._runProgress)
end

function Funnel.new(deps: FunnelDeps): Funnel
	local self = setmetatable(
		{
			_access = deps.round:getAccess(),
			_playerData = deps.playerData,
			_analytics = if deps.analyticsService ~= nil then deps.analyticsService else AnalyticsService,
			_runProgress = {},
			_warned = {},
			_signalConnections = {},
			_connections = {},
		} :: FunnelFields,
		Funnel
	)
	local signals = self._signalConnections
	table.insert(
		signals,
		deps.playerData.Loaded:Connect(function(player: Player, state: RoundTypes.SaveState)
			if state == "Ready" or state == "Memory" then
				self:_onboard(player, 1)
			end
		end)
	)
	table.insert(
		signals,
		deps.round.RunStarted:Connect(function(roundId: number, userIds: { number })
			self:_onRunStarted(roundId, userIds)
		end)
	)
	table.insert(
		signals,
		deps.crane.Hooked:Connect(function(_operator: Player?, _targetId: string)
			self:_onCrewStep(3, 2)
		end)
	)
	table.insert(
		signals,
		deps.pods.Delivered:Connect(function(_podId: string, _dropTargetId: string, _byUserId: number)
			self:_onCrewStep(4, 3)
		end)
	)
	table.insert(
		signals,
		deps.round.RunFinished:Connect(function(report: RoundTypes.RunReport)
			self:_onRunFinished(report)
		end)
	)
	table.insert(
		self._connections,
		Players.PlayerRemoving:Connect(function(player: Player)
			self._runProgress[player] = nil
		end)
	)
	return self
end

return Funnel
