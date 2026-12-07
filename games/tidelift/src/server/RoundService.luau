--!strict
-- RoundService: server authority for the run: phase, round ID, deadline, participants, credits, debrief.
-- Owns Dock -> Running -> Debrief -> Dock, the StartRound / RunAgain / RequestSnapshot remotes and snapshots.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local Broadcaster = require(script.Parent.Broadcaster)
local CraneService = require(script.Parent.CraneService)
local MapBuilder = require(script.Parent.MapBuilder)
local PingService = require(script.Parent.PingService)
local PodService = require(script.Parent.PodService)

type Caster = Broadcaster.Broadcaster
type Crane = CraneService.CraneService
type MapHandles = MapBuilder.MapHandles
type Pings = PingService.PingService
type Pods = PodService.PodService

export type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, text: string) -> (), -- record a contribution for the debrief (deduped)
}

type RoundResult = "Rescued" | "OutOfTime" | "Cancelled"

type Services = {
	crane: Crane,
	pods: Pods,
	pings: Pings,
}

type RoundDeps = {
	remotes: Net.Remotes,
	broadcaster: Caster,
	map: MapHandles,
}

type RoundFields = {
	_remotes: Net.Remotes,
	_broadcaster: Caster,
	_map: MapHandles,
	_services: Services?, -- set once by attach()
	_access: RoundAccess?, -- created on the first getAccess()
	_phase: RoundTypes.Phase,
	_roundId: number,
	_deadline: number?, -- server time the run ends (Running only)
	_startedAt: number?,
	_debriefEndsAt: number?,
	_participants: { [number]: boolean }, -- userId set for the current run
	_credits: { RoundTypes.Credit }, -- in the order they were earned
	_creditKeys: { [string]: boolean }, -- "userId|text", for dedupe
	_debrief: RoundTypes.Debrief?,
	_roundThreads: { thread }, -- pending timers for the current phase (timeout, warning, debrief end)
	_lastRequest: { [string]: { [Player]: number } }, -- bucket -> player -> os.clock() of last accepted try
	_connections: { RBXScriptConnection },
	_signalConnections: { Signal.Connection },
}

local RESULT_OBJECTIVE: { [string]: string } = {
	Rescued = "Rescue complete",
	OutOfTime = "Out of time",
	Cancelled = "Run cancelled",
}

local RoundService = {}
RoundService.__index = RoundService

export type RoundService = typeof(setmetatable({} :: RoundFields, RoundService))

local function allDelivered(pods: Pods): boolean
	local total = pods:total()
	return total > 0 and pods:deliveredCount() >= total
end

-- Helpers ------------------------------------------------------------------------------------------

function RoundService._track(self: RoundService, connection: RBXScriptConnection)
	table.insert(self._connections, connection)
end

function RoundService._trackSignal(self: RoundService, connection: Signal.Connection)
	table.insert(self._signalConnections, connection)
end

-- Per-player, per-bucket rate limit. Records the time only when the request passes.
function RoundService._passRate(self: RoundService, bucket: string, player: Player, interval: number): boolean
	local times = self._lastRequest[bucket]
	if not times then
		times = {}
		self._lastRequest[bucket] = times
	end
	local now = os.clock()
	local last = times[player]
	if last ~= nil and now - last < interval then
		return false
	end
	times[player] = now
	return true
end

function RoundService._deny(self: RoundService, player: Player, reason: string)
	self._broadcaster:cueTo(player, "Denied", { reason = reason })
end

-- The only place the phase changes. The start board prompt is only offered at the Dock.
function RoundService._setPhase(self: RoundService, phase: RoundTypes.Phase)
	self._phase = phase
	local startPrompt = self._map.prompts["StartBoard"]
	if startPrompt then
		startPrompt.Enabled = phase == "Dock"
	end
end

-- Schedules a timer that belongs to the current phase. Callers still re-check roundId and phase.
function RoundService._schedule(self: RoundService, seconds: number, fn: () -> ())
	table.insert(self._roundThreads, task.delay(seconds, fn))
end

-- Cancels pending phase timers. Skips the running thread (a timer that led here); its guard stops it.
function RoundService._cancelRoundThreads(self: RoundService)
	local running = coroutine.running()
	for _, thread in self._roundThreads do
		if thread ~= running and coroutine.status(thread) == "suspended" then
			task.cancel(thread)
		end
	end
	table.clear(self._roundThreads)
end

-- Records one debrief credit: Running only, participants only, once per userId + text.
function RoundService._credit(self: RoundService, player: Player, text: string)
	if self._phase ~= "Running" then
		return
	end
	local userId = player.UserId
	if not self._participants[userId] then
		return
	end
	local key = tostring(userId) .. "|" .. text
	if self._creditKeys[key] then
		return
	end
	self._creditKeys[key] = true
	table.insert(self._credits, { name = player.DisplayName, text = text })
end

-- Credits the operator and every other player who pinged `targetId` during this run.
function RoundService._creditTarget(
	self: RoundService,
	operator: Player?,
	targetId: string,
	operatorText: string,
	pingerText: string
)
	local services = self._services
	if not services then
		return
	end
	if operator then
		self:_credit(operator, operatorText)
	end
	for _, pinger in services.pings:calledOn(targetId) do
		if pinger ~= operator then
			self:_credit(pinger, pingerText)
		end
	end
end

function RoundService._objective(self: RoundService, pods: { RoundTypes.PodSnapshot }): string
	local phase = self._phase
	if phase == "Running" then
		local first = pods[1]
		if first and first.state == "Hooked" then
			return "Drop on the ferry"
		elseif first and first.state == "Delivered" then
			return "Rescue complete"
		end
		return "Hook the pod"
	elseif phase == "Debrief" then
		local debrief = self._debrief
		if debrief then
			return RESULT_OBJECTIVE[debrief.result] or "Rescue complete"
		end
		return "Rescue complete"
	end
	return "Start rescue"
end

-- Phase transitions ---------------------------------------------------------------------------------

-- Debrief -> Dock: a fresh pod and crane wait for the next Start.
function RoundService._returnToDock(self: RoundService)
	local services = self._services
	if not services then
		return
	end
	self:_cancelRoundThreads()
	self:_setPhase("Dock")
	self._deadline = nil
	self._startedAt = nil
	self._debriefEndsAt = nil
	self._debrief = nil
	table.clear(self._participants)
	services.pods:reset(self._roundId)
	services.crane:reset()
	services.pings:reset()
	self._broadcaster:markDirty()
end

-- Dock or Debrief -> Running with every player who has a character. No yield anywhere in here.
function RoundService.startRun(self: RoundService, requester: Player)
	local services = self._services
	if not services or self._phase == "Running" then
		return
	end
	local crew: { Player } = {}
	for _, player in Players:GetPlayers() do
		if player.Character ~= nil then
			table.insert(crew, player)
		end
	end
	-- Checked before roundId changes so a denied Run Again keeps the debrief timer valid.
	if #crew < GameConfig.MinPlayersToStart then
		self:_deny(requester, string.format("Need %d crew to start", GameConfig.MinPlayersToStart))
		return
	end

	local pods = services.pods
	self:_cancelRoundThreads()
	self._roundId += 1
	local roundId = self._roundId
	table.clear(self._participants)
	for _, player in crew do
		self._participants[player.UserId] = true
	end
	table.clear(self._credits)
	table.clear(self._creditKeys)
	self._debrief = nil
	self._debriefEndsAt = nil

	pods:reset(roundId)
	services.crane:reset()
	services.pings:reset()

	local now = Workspace:GetServerTimeNow()
	self._startedAt = now
	self._deadline = now + GameConfig.RoundSeconds
	self:_setPhase("Running")
	self._broadcaster:cue("RoundStart", { roundId = roundId })
	self._broadcaster:markDirty()

	if GameConfig.RoundSeconds > GameConfig.TimeWarningSeconds then
		self:_schedule(GameConfig.RoundSeconds - GameConfig.TimeWarningSeconds, function()
			if self._roundId == roundId and self._phase == "Running" then
				self._broadcaster:cue("TimeWarning", { secondsLeft = GameConfig.TimeWarningSeconds })
			end
		end)
	end
	self:_schedule(GameConfig.RoundSeconds, function()
		if self._roundId ~= roundId or self._phase ~= "Running" then
			return
		end
		-- A delivery that committed just before the deadline still counts as a rescue.
		local result: RoundResult = "OutOfTime"
		if allDelivered(pods) then
			result = "Rescued"
		end
		self:finish(result)
	end)
end

-- Running -> Debrief. Releases the crane (cancelling any motion), clears pings, freezes the debrief.
function RoundService.finish(self: RoundService, result: RoundResult)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return
	end
	self:_cancelRoundThreads()
	self:_setPhase("Debrief")
	services.crane:release("RoundEnd")
	services.pings:reset()

	local now = Workspace:GetServerTimeNow()
	local startedAt = self._startedAt or now
	self._debrief = {
		result = result,
		delivered = services.pods:deliveredCount(),
		total = services.pods:total(),
		durationSeconds = math.max(0, now - startedAt),
		credits = table.clone(self._credits),
	}
	self._deadline = nil
	self._debriefEndsAt = now + GameConfig.DebriefSeconds

	local roundId = self._roundId
	self:_schedule(GameConfig.DebriefSeconds, function()
		if self._roundId == roundId and self._phase == "Debrief" then
			self:_returnToDock()
		end
	end)
	self._broadcaster:markDirty()
end

-- Events --------------------------------------------------------------------------------------------

function RoundService._onDelivered(self: RoundService)
	local services = self._services
	if not services or self._phase ~= "Running" or not allDelivered(services.pods) then
		return
	end
	local roundId = self._roundId
	-- Let the empty hook retract before the debrief shows.
	self:_schedule(GameConfig.DebriefDelayAfterDelivery, function()
		if self._roundId == roundId and self._phase == "Running" then
			self:finish("Rescued")
		end
	end)
end

-- StartRound remote and the StartBoard prompt.
function RoundService._onStartRequest(self: RoundService, player: Player)
	if not self:_passRate("Start", player, GameConfig.RequestCooldown) then
		return
	end
	if self._phase ~= "Dock" then
		return
	end
	if player.Character == nil then
		self:_deny(player, "Wait until you spawn")
		return
	end
	self:startRun(player)
end

function RoundService._onRunAgain(self: RoundService, player: Player)
	if not self:_passRate("RunAgain", player, GameConfig.RequestCooldown) then
		return
	end
	if self._phase ~= "Debrief" then
		return
	end
	self:startRun(player)
end

function RoundService._onSnapshotRequest(self: RoundService, player: Player)
	if not self:_passRate("RequestSnapshot", player, GameConfig.SnapshotRequestCooldown) then
		return
	end
	self._broadcaster:sendTo(player)
end

function RoundService._onPlayerRemoving(self: RoundService, player: Player)
	for _, times in self._lastRequest do
		times[player] = nil
	end
	local userId = player.UserId
	if not self._participants[userId] then
		return
	end
	self._participants[userId] = nil
	if self._phase == "Running" and next(self._participants) == nil then
		-- A delivery that already committed stays a rescue (same rule as the deadline).
		local services = self._services
		local result: RoundResult = "Cancelled"
		if services and allDelivered(services.pods) then
			result = "Rescued"
		end
		self:finish(result)
		return
	end
	self._broadcaster:markDirty()
end

-- Public API ----------------------------------------------------------------------------------------

function RoundService.getAccess(self: RoundService): RoundAccess
	local existing = self._access
	if existing then
		return existing
	end
	local access: RoundAccess = {
		getPhase = function(): RoundTypes.Phase
			return self._phase
		end,
		getRoundId = function(): number
			return self._roundId
		end,
		isParticipant = function(player: Player): boolean
			return self._participants[player.UserId] == true
		end,
		credit = function(player: Player, text: string)
			self:_credit(player, text)
		end,
	}
	self._access = access
	return access
end

function RoundService.attach(self: RoundService, services: Services)
	assert(self._services == nil, "[RoundService] attach called twice")
	self._services = services

	self:_trackSignal(services.pods.Delivered:Connect(function(_podId: string, _dropTargetId: string, _byUserId: number)
		self:_onDelivered()
	end))
	self:_trackSignal(services.crane.Hooked:Connect(function(operator: Player?, targetId: string)
		self:_creditTarget(operator, targetId, "Hooked the pod", "Called the pickup")
	end))
	self:_trackSignal(services.crane.Landed:Connect(function(operator: Player?, targetId: string)
		self:_creditTarget(operator, targetId, "Landed the pod", "Called the landing")
	end))

	local startRemote = self._remotes["StartRound"]
	local runAgainRemote = self._remotes["RunAgain"]
	local snapshotRemote = self._remotes["RequestSnapshot"]
	assert(startRemote and runAgainRemote and snapshotRemote, "[RoundService] round remotes missing")
	self:_track(startRemote.OnServerEvent:Connect(function(player: Player)
		self:_onStartRequest(player)
	end))
	self:_track(runAgainRemote.OnServerEvent:Connect(function(player: Player)
		self:_onRunAgain(player)
	end))
	self:_track(snapshotRemote.OnServerEvent:Connect(function(player: Player)
		self:_onSnapshotRequest(player)
	end))

	local startPrompt = self._map.prompts["StartBoard"]
	if startPrompt then
		self:_track(startPrompt.Triggered:Connect(function(player: Player)
			self:_onStartRequest(player)
		end))
	else
		warn("[RoundService] map has no StartBoard prompt; use the HUD Start button")
	end

	self:_track(Players.PlayerRemoving:Connect(function(player: Player)
		self:_onPlayerRemoving(player)
	end))

	self:_setPhase(self._phase)
	self._broadcaster:markDirty()
end

-- The full replicated state. Used as the broadcaster builder; never yields and never marks dirty.
function RoundService.buildSnapshot(self: RoundService): RoundTypes.Snapshot
	local services = self._services
	local pods: { RoundTypes.PodSnapshot } = if services then services.pods:getSnapshot() else {}
	local pings: { RoundTypes.PingSnapshot } = if services then services.pings:getSnapshot() else {}
	local crane: RoundTypes.CraneSnapshot
	if services then
		crane = services.crane:getSnapshot()
	else
		crane = {
			operatorUserId = nil,
			operatorName = nil,
			loaded = false,
			busy = false,
			plan = {},
			restPosition = MapSpec.CraneRig.hookHome,
			planId = 0,
			validTargets = {},
		}
	end

	local participants: { number } = {}
	for userId in self._participants do
		table.insert(participants, userId)
	end
	table.sort(participants)

	return {
		serverTime = Workspace:GetServerTimeNow(),
		roundId = self._roundId,
		phase = self._phase,
		deadline = self._deadline,
		startedAt = self._startedAt,
		debriefEndsAt = self._debriefEndsAt,
		participants = participants,
		objective = self:_objective(pods),
		crane = crane,
		pods = pods,
		pings = pings,
		debrief = self._debrief,
	}
end

-- Server shutdown or tests only: cancels timers and drops every connection.
function RoundService.destroy(self: RoundService)
	self:_cancelRoundThreads()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)
end

function RoundService.new(deps: RoundDeps): RoundService
	local self = setmetatable(
		{
			_remotes = deps.remotes,
			_broadcaster = deps.broadcaster,
			_map = deps.map,
			_services = nil,
			_access = nil,
			_phase = "Dock",
			_roundId = 0,
			_deadline = nil,
			_startedAt = nil,
			_debriefEndsAt = nil,
			_participants = {},
			_credits = {},
			_creditKeys = {},
			_debrief = nil,
			_roundThreads = {},
			_lastRequest = {},
			_connections = {},
			_signalConnections = {},
		} :: RoundFields,
		RoundService
	)
	self:_setPhase("Dock")
	return self
end

return RoundService
