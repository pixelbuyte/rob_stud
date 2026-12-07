--!strict
-- RoundService: server authority for the run: phase, round ID, layout, deadline, participants, credits,
-- ferry lever, debrief (with bolt earnings) and RunReport. Owns Dock -> Running -> Debrief -> Dock and the Snapshot.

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
local GateService = require(script.Parent.GateService)
local MapBuilder = require(script.Parent.MapBuilder)
local PingService = require(script.Parent.PingService)
local PlayerData = require(script.Parent.PlayerData)
local PodService = require(script.Parent.PodService)
local Rewards = require(script.Parent.Rewards)
local TideService = require(script.Parent.TideService)

type Caster = Broadcaster.Broadcaster
type Crane = CraneService.CraneService
type Gates = GateService.GateService
type MapHandles = MapBuilder.MapHandles
type Pings = PingService.PingService
type PlayerDataService = PlayerData.PlayerData
type Pods = PodService.PodService
type RewardsService = Rewards.Rewards
type Tide = TideService.TideService
type CreditKey = RoundTypes.CreditKey
type RoundResult = RoundTypes.DebriefResult

export type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: CreditKey) -> (), -- counted per player per run (Running participants only)
}

type Services = {
	crane: Crane,
	pods: Pods,
	pings: Pings,
	tide: Tide,
	gates: Gates,
	playerData: PlayerDataService, -- Milestone 3: progress in the snapshot, the operator's paint
	rewards: RewardsService, -- Milestone 3: bolts at run end
}

type RoundDeps = {
	remotes: Net.Remotes,
	broadcaster: Caster,
	map: MapHandles,
}

-- One player's credit counts for the debrief. The name is kept so a player who left still shows.
type CreditEntry = {
	name: string,
	counts: { [CreditKey]: number },
}

type RoundFields = {
	RunStarted: Signal.Signal<number, { number }>, -- (roundId, participant userIds) at the end of startRun
	RunFinished: Signal.Signal<RoundTypes.RunReport>, -- after the debrief (with earnings) is built
	_remotes: Net.Remotes,
	_broadcaster: Caster,
	_map: MapHandles,
	_services: Services?, -- set once by attach()
	_access: RoundAccess?, -- created on the first getAccess()
	_phase: RoundTypes.Phase,
	_roundId: number,
	_runNumber: number, -- runs started on this server; picks the layout
	_layout: MapSpec.LayoutSpec, -- the current run's layout, or the next run's while in Dock
	_deadline: number?, -- server time the run ends (Running only)
	_startedAt: number?,
	_debriefEndsAt: number?,
	_participants: { [number]: boolean }, -- userId set for the current run
	_leftEarly: { [number]: boolean }, -- participants who left before the run finished
	_creditOrder: { number }, -- userIds in the order they first earned a credit
	_creditEntries: { [number]: CreditEntry },
	_creditSeen: { [string]: boolean }, -- "userId|key|tag" for credits that count once per pod (or once)
	_deliveredBy: { [string]: number }, -- podId -> operator userId at the delivery commit (0 = none)
	_debrief: RoundTypes.Debrief?,
	_lastReport: RoundTypes.RunReport?,
	_roundThreads: { thread }, -- pending timers for the current phase (timeout, warning, debrief end)
	_lastRequest: { [string]: { [Player]: number } }, -- bucket -> player -> os.clock() of last accepted try
	_leverPrompt: ProximityPrompt?,
	_connections: { RBXScriptConnection },
	_signalConnections: { Signal.Connection },
}

local RESULT_OBJECTIVE: { [string]: string } = {
	Rescued = "Rescue complete",
	OutOfTime = "Out of time",
	Cancelled = "Run cancelled",
}

-- Debrief line order and wording (GAME.md "Credits"). `many` is a format string for counts above 1.
local CREDIT_ORDER: { CreditKey } = { "Hooked", "Landed", "CalledPickup", "CalledLanding", "OpenedGate", "PulledLever" }
local CREDIT_TEXT: { [string]: { one: string, many: string } } = {
	Hooked = { one = "Hooked a pod", many = "Hooked %d pods" },
	Landed = { one = "Landed a pod", many = "Landed %d pods" },
	CalledPickup = { one = "Called a pickup", many = "Called %d pickups" },
	CalledLanding = { one = "Called a landing", many = "Called %d landings" },
	OpenedGate = { one = "Opened the gate", many = "Opened the gate %d times" },
	PulledLever = { one = "Pulled the ferry lever", many = "Pulled the ferry lever" },
}

local RoundService = {}
RoundService.__index = RoundService

export type RoundService = typeof(setmetatable({} :: RoundFields, RoundService))

-- Layout for run number `runNumber` (1-based): A, B, A, ... over MapSpec.Layouts.
local function layoutForRun(runNumber: number): MapSpec.LayoutSpec
	local count = #MapSpec.Layouts
	return MapSpec.Layouts[((math.max(runNumber, 1) - 1) % count) + 1]
end

local function stageFloods(stage: number): string
	local spec = GameConfig.Tide.Stages[stage]
	return if spec then spec.floods else ""
end

local function sortedIds(set: { [number]: boolean }): { number }
	local list: { number } = {}
	for userId in set do
		table.insert(list, userId)
	end
	table.sort(list)
	return list
end

-- The player's HumanoidRootPart if the character exists and is alive. Never yields.
local function aliveRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if not humanoid or not humanoid:IsA("Humanoid") or (humanoid :: Humanoid).Health <= 0 then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root :: BasePart
	end
	return nil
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

-- Ferry lever prompt: on only while Running with at least PodsToWin delivered.
function RoundService._refreshLever(self: RoundService)
	local prompt = self._leverPrompt
	if not prompt then
		return
	end
	local services = self._services
	prompt.Enabled = self._phase == "Running"
		and services ~= nil
		and services.pods:deliveredCount() >= GameConfig.PodsToWin
end

-- The only place the phase changes. The start board prompt is only offered at the Dock.
function RoundService._setPhase(self: RoundService, phase: RoundTypes.Phase)
	self._phase = phase
	local startPrompt = self._map.prompts["StartBoard"]
	if startPrompt then
		startPrompt.Enabled = phase == "Dock"
	end
	self:_refreshLever()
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

-- Counts one credit: Running only, participants only. With a `tag`, the same player, key and tag
-- count once (per pod for crane and ping credits; once per run for the lever).
function RoundService._credit(self: RoundService, player: Player, key: CreditKey, tag: string?)
	if self._phase ~= "Running" then
		return
	end
	local userId = player.UserId
	if not self._participants[userId] then
		return
	end
	local onceTag = if key == "PulledLever" then "run" else tag
	if onceTag ~= nil then
		local seenKey = string.format("%d|%s|%s", userId, key, onceTag)
		if self._creditSeen[seenKey] then
			return
		end
		self._creditSeen[seenKey] = true
	end
	local entry = self._creditEntries[userId]
	if not entry then
		entry = { name = player.DisplayName, counts = {} }
		self._creditEntries[userId] = entry
		table.insert(self._creditOrder, userId)
	end
	entry.counts[key] = (entry.counts[key] or 0) + 1
end

-- Debrief lines: players in first-credit order, one line per key in CREDIT_ORDER.
function RoundService._creditLines(self: RoundService): { RoundTypes.Credit }
	local lines: { RoundTypes.Credit } = {}
	for _, userId in self._creditOrder do
		local entry = self._creditEntries[userId]
		if not entry then
			continue
		end
		for index = 1, #CREDIT_ORDER do
			local key = CREDIT_ORDER[index]
			local count = entry.counts[key :: RoundTypes.CreditKey]
			if count and count > 0 then
				local text = CREDIT_TEXT[key]
				local line = if count == 1 then text.one else string.format(text.many, count)
				table.insert(lines, { name = entry.name, text = line })
			end
		end
	end
	return lines
end

function RoundService._clearCredits(self: RoundService)
	table.clear(self._creditOrder)
	table.clear(self._creditEntries)
	table.clear(self._creditSeen)
end

-- Credits the operator (operatorKey) and every other player who pinged `targetId` this run (pingerKey),
-- once per pod.
function RoundService._creditTarget(
	self: RoundService,
	operator: Player?,
	targetId: string,
	podId: string?,
	operatorKey: CreditKey,
	pingerKey: CreditKey
)
	local services = self._services
	if not services then
		return
	end
	if operator then
		self:_credit(operator, operatorKey, podId)
	end
	for _, pinger in services.pings:calledOn(targetId) do
		if pinger ~= operator then
			self:_credit(pinger, pingerKey, podId)
		end
	end
end

function RoundService._rescue(self: RoundService, services: Services): RoundTypes.RescueSnapshot
	local pods = services.pods
	local delivered = pods:deliveredCount()
	local needed = GameConfig.PodsToWin
	return {
		delivered = delivered,
		needed = needed,
		total = pods:total(),
		hookable = pods:hookableCount(),
		canFinish = self._phase == "Running" and delivered >= needed and not services.crane:isLoaded(),
	}
end

-- GAME.md objective table: the first matching row wins.
function RoundService._objective(
	self: RoundService,
	rescue: RoundTypes.RescueSnapshot,
	pods: { RoundTypes.PodSnapshot }
): string
	local phase = self._phase
	if phase == "Running" then
		for _, pod in pods do
			if pod.state == "Hooked" then
				return "Drop on the ferry"
			end
		end
		if rescue.delivered >= rescue.total then
			return "All three saved"
		end
		if rescue.delivered >= rescue.needed then
			return if rescue.hookable > 0
				then "Two saved: pull the ferry lever or go for the third"
				else "Two saved: pull the ferry lever"
		end
		if rescue.delivered + rescue.hookable >= rescue.needed then
			return "Hook a pod"
		end
		return "No pods left to reach"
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

-- Dock entry (server start and Debrief -> Dock): the next run's layout, fresh pods, crane, pings, gates
-- and a draining tide wait for the next Start.
function RoundService._enterDock(self: RoundService)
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
	table.clear(self._leftEarly)

	local layout = layoutForRun(self._runNumber + 1)
	self._layout = layout
	services.pods:reset(self._roundId, layout)
	services.crane:reset()
	services.pings:reset()
	services.pings:refreshPosts(layout)
	services.gates:reset()
	services.tide:reset(Workspace:GetServerTimeNow())
	self:_refreshLever()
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

	self:_cancelRoundThreads()
	self._roundId += 1
	local roundId = self._roundId
	self._runNumber += 1
	local layout = layoutForRun(self._runNumber)
	self._layout = layout
	table.clear(self._participants)
	table.clear(self._leftEarly)
	for _, player in crew do
		self._participants[player.UserId] = true
	end
	self:_clearCredits()
	table.clear(self._deliveredBy)
	self._debrief = nil
	self._debriefEndsAt = nil

	local now = Workspace:GetServerTimeNow()
	self._startedAt = now
	self._deadline = now + GameConfig.RoundSeconds

	services.pods:reset(roundId, layout)
	services.crane:reset()
	services.pings:reset()
	services.pings:refreshPosts(layout)
	services.gates:reset()
	services.tide:startRun(roundId, now)
	self:_setPhase("Running")
	self._broadcaster:cue("RoundStart", { roundId = roundId, layoutId = layout.id })
	self._broadcaster:markDirty()
	self.RunStarted:Fire(roundId, sortedIds(self._participants))

	if GameConfig.RoundSeconds > GameConfig.TimeWarningSeconds then
		self:_schedule(GameConfig.RoundSeconds - GameConfig.TimeWarningSeconds, function()
			local phase: RoundTypes.Phase = self._phase
			if self._roundId == roundId and phase == "Running" then
				self._broadcaster:cue("TimeWarning", { secondsLeft = GameConfig.TimeWarningSeconds })
			end
		end)
	end
	self:_schedule(GameConfig.RoundSeconds, function()
		local phase: RoundTypes.Phase = self._phase
		if self._roundId ~= roundId or phase ~= "Running" then
			return
		end
		-- Deliveries that committed before the deadline count: two or more is still a rescue.
		local result: RoundResult = "OutOfTime"
		if services.pods:deliveredCount() >= GameConfig.PodsToWin then
			result = "Rescued"
		end
		self:finish(result)
	end)
end

-- Running -> Debrief. Releases the crane (an undelivered hooked pod goes back to its own socket before
-- the debrief snapshot), stops the tide, turns the lever off, freezes the RunReport, grants bolts through
-- Rewards (in pcall: a reward error never blocks the run) and freezes the debrief. Nothing in here yields.
function RoundService.finish(self: RoundService, result: RoundResult)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return
	end
	self:_cancelRoundThreads()
	self:_setPhase("Debrief")
	services.crane:release("RoundEnd")
	services.pings:reset()
	services.tide:stopRun()

	local now = Workspace:GetServerTimeNow()
	local startedAt = self._startedAt or now
	local pods = services.pods
	local delivered = pods:deliveredCount()
	local total = pods:total()
	local layoutId = self._layout.id
	local report: RoundTypes.RunReport = {
		roundId = self._roundId,
		layoutId = layoutId,
		result = result,
		delivered = delivered,
		total = total,
		deliveredPodIds = pods:deliveredIds(),
		deliveredBy = table.clone(self._deliveredBy),
		participants = sortedIds(self._participants),
		leftEarly = sortedIds(self._leftEarly),
		startedAt = startedAt,
		endedAt = now,
	}
	self._lastReport = report

	local earnings: { RoundTypes.BoltEarning } = {}
	local okGrant, granted = pcall(services.rewards.grantRun, services.rewards, report)
	if okGrant then
		earnings = granted
	else
		warn("[RoundService] bolt grant failed: " .. tostring(granted))
	end
	self._debrief = {
		result = result,
		delivered = delivered,
		total = total,
		needed = GameConfig.PodsToWin,
		layoutId = layoutId,
		durationSeconds = math.max(0, now - startedAt),
		credits = self:_creditLines(),
		endedAt = now,
		earnings = earnings,
	}
	self._deadline = nil
	self._debriefEndsAt = now + GameConfig.DebriefSeconds

	local roundId = self._roundId
	self:_schedule(GameConfig.DebriefSeconds, function()
		local phase: RoundTypes.Phase = self._phase
		if self._roundId == roundId and phase == "Debrief" then
			self:_enterDock()
		end
	end)
	self._broadcaster:markDirty()
	self.RunFinished:Fire(report)
end

-- Events --------------------------------------------------------------------------------------------

-- pods.Delivered fires inside the crane's delivery commit, before the crane clears its loaded flag.
function RoundService._onDelivered(self: RoundService, podId: string, byUserId: number)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return
	end
	self._deliveredBy[podId] = byUserId
	local delivered = services.pods:deliveredCount()
	local total = services.pods:total()
	self:_refreshLever()
	if delivered == GameConfig.PodsToWin and delivered < total then
		self._broadcaster:cue("TwoSaved", { delivered = delivered })
	end
	if delivered >= total then
		local roundId = self._roundId
		-- Let the empty hook retract before the debrief shows.
		self:_schedule(GameConfig.DebriefDelayAfterDelivery, function()
			if self._roundId == roundId and self._phase == "Running" then
				self:finish("Rescued")
			end
		end)
	end
	self._broadcaster:markDirty()
end

function RoundService._onTideWarning(self: RoundService, stage: number, stageStartsAt: number)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return
	end
	-- Gates first, so a forced Opening is already under way when the warning toast shows.
	services.gates:onTideWarning(stage)
	self._broadcaster:cue("TideWarning", {
		stage = stage,
		atServerTime = stageStartsAt,
		waterY = services.tide:stageWaterY(stage),
		floods = stageFloods(stage),
	})
	self._broadcaster:markDirty()
end

function RoundService._onTideStage(self: RoundService, stage: number, waterY: number)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return
	end
	self._broadcaster:cue("TideRise", { stage = stage, waterY = waterY, floods = stageFloods(stage) })
	-- After the TideRise cue, so a PodFlooded toast is the one left on screen.
	services.pods:applyWater(waterY)
	self._broadcaster:markDirty()
end

-- Ferry lever prompt. Checks run in the GAME.md order; no yield between them and finish().
function RoundService._onLeverTriggered(self: RoundService, player: Player)
	local services = self._services
	if not services or self._phase ~= "Running" then
		return -- a second pull, or one after the finish, does nothing
	end
	if not self._participants[player.UserId] then
		self:_deny(player, "Wait for the next run")
		return
	end
	local root = aliveRoot(player)
	if not root then
		return
	end
	local anchor = self._map.promptAnchors["FerryLever"]
	local prompt = self._leverPrompt
	if not anchor or not prompt then
		return
	end
	if (root.Position - anchor.Position).Magnitude > prompt.MaxActivationDistance + GameConfig.RangeSlack then
		self:_deny(player, "Move closer to the lever")
		return
	end
	if not self:_passRate("Lever", player, GameConfig.LeverCooldown) then
		return
	end
	if services.pods:deliveredCount() < GameConfig.PodsToWin then
		self:_deny(player, "Save two pods first")
		return
	end
	if services.crane:isLoaded() then
		self:_deny(player, "Land the pod first")
		return
	end
	self:_credit(player, "PulledLever")
	self._broadcaster:cue("LeverPulled", { name = player.DisplayName })
	self:finish("Rescued")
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
	if self._phase == "Running" then
		self._leftEarly[userId] = true
		if next(self._participants) == nil then
			-- Deliveries that already committed count: two or more is still a rescue.
			local services = self._services
			local result: RoundResult = "Cancelled"
			if services and services.pods:deliveredCount() >= GameConfig.PodsToWin then
				result = "Rescued"
			end
			self:finish(result)
			return
		end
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
		credit = function(player: Player, key: CreditKey)
			self:_credit(player, key)
		end,
	}
	self._access = access
	return access
end

-- The current run's layout, or the next run's while in Dock.
function RoundService.getLayout(self: RoundService): MapSpec.LayoutSpec
	return self._layout
end

function RoundService.getLastReport(self: RoundService): RoundTypes.RunReport?
	return self._lastReport
end

function RoundService.attach(self: RoundService, services: Services)
	assert(self._services == nil, "[RoundService] attach called twice")
	self._services = services

	self:_trackSignal(services.pods.Delivered:Connect(function(podId: string, _dropTargetId: string, byUserId: number)
		self:_onDelivered(podId, byUserId)
	end))
	self:_trackSignal(services.pods.Flooded:Connect(function(podId: string, targetId: string)
		-- Only during a run: at round end a hooked pod returns to its socket, which may already be under
		-- water, and that toast would land on the debrief (playtest 6.20). The snapshot still shows it.
		local phase: RoundTypes.Phase = self._phase
		if phase == "Running" then
			self._broadcaster:cue("PodFlooded", { podId = podId, targetId = targetId })
		end
		self._broadcaster:markDirty()
	end))
	-- Hooked / Landed fire right after their commit, so the pod they moved is the hooked / landed one.
	self:_trackSignal(services.crane.Hooked:Connect(function(operator: Player?, targetId: string)
		local hooked = services.pods:getHookedPod()
		local podId = if hooked then hooked.id else nil
		self:_creditTarget(operator, targetId, podId, "Hooked", "CalledPickup")
	end))
	self:_trackSignal(services.crane.Landed:Connect(function(operator: Player?, targetId: string)
		local podId: string? = nil
		for _, id in MapSpec.PodIds do
			local pod = services.pods:getPod(id)
			if pod and pod.state == "Delivered" and pod.targetId == targetId then
				podId = id
				break
			end
		end
		self:_creditTarget(operator, targetId, podId, "Landed", "CalledLanding")
	end))
	self:_trackSignal(services.tide.Warning:Connect(function(stage: number, stageStartsAt: number)
		self:_onTideWarning(stage, stageStartsAt)
	end))
	self:_trackSignal(services.tide.StageStarted:Connect(function(stage: number, waterY: number)
		self:_onTideStage(stage, waterY)
	end))
	self:_trackSignal(
		services.gates.Changed:Connect(function(gateId: string, state: RoundTypes.GateState, player: Player?)
			self._broadcaster:cue("GateMoved", {
				gateId = gateId,
				state = state,
				name = if player then player.DisplayName else nil,
			})
			self._broadcaster:markDirty()
		end)
	)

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
	local leverPrompt = self._leverPrompt
	if leverPrompt then
		self:_track(leverPrompt.Triggered:Connect(function(player: Player)
			self:_onLeverTriggered(player)
		end))
	else
		warn("[RoundService] map has no FerryLever prompt; runs finish on the third pod or the deadline")
	end

	self:_track(Players.PlayerRemoving:Connect(function(player: Player)
		self:_onPlayerRemoving(player)
	end))

	-- Server start counts as Dock entry: the first run's layout, pods, gates and tide.
	self:_enterDock()
end

-- The full replicated state. Used as the broadcaster builder; never yields and never marks dirty.
function RoundService.buildSnapshot(self: RoundService): RoundTypes.Snapshot
	local services = self._services
	if not services then
		error("[RoundService] snapshot requested before attach")
	end
	local now = Workspace:GetServerTimeNow()
	local pods = services.pods:getSnapshot()
	local rescue = self:_rescue(services)
	local crane = services.crane:getSnapshot()
	local operator = services.crane:getOperator()
	crane.operatorPaint = if operator then services.playerData:getEquippedPaint(operator) else nil
	return {
		serverTime = now,
		roundId = self._roundId,
		phase = self._phase,
		deadline = self._deadline,
		startedAt = self._startedAt,
		debriefEndsAt = self._debriefEndsAt,
		participants = sortedIds(self._participants),
		objective = self:_objective(rescue, pods),
		layoutId = self._layout.id,
		layoutLabel = self._layout.label,
		rescue = rescue,
		tide = services.tide:getSnapshot(now),
		gates = services.gates:getSnapshot(now),
		crane = crane,
		pods = pods,
		pings = services.pings:getSnapshot(),
		debrief = self._debrief,
		progress = services.playerData:getProgressSnapshot(),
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
	self.RunStarted:DisconnectAll()
	self.RunFinished:DisconnectAll()
end

function RoundService.new(deps: RoundDeps): RoundService
	local self = setmetatable(
		{
			RunStarted = Signal.new(),
			RunFinished = Signal.new(),
			_remotes = deps.remotes,
			_broadcaster = deps.broadcaster,
			_map = deps.map,
			_services = nil,
			_access = nil,
			_phase = "Dock",
			_roundId = 0,
			_runNumber = 0,
			_layout = layoutForRun(1),
			_deadline = nil,
			_startedAt = nil,
			_debriefEndsAt = nil,
			_participants = {},
			_leftEarly = {},
			_creditOrder = {},
			_creditEntries = {},
			_creditSeen = {},
			_deliveredBy = {},
			_debrief = nil,
			_lastReport = nil,
			_roundThreads = {},
			_lastRequest = {},
			_leverPrompt = deps.map.prompts["FerryLever"],
			_connections = {},
			_signalConnections = {},
		} :: RoundFields,
		RoundService
	)
	self:_setPhase("Dock")
	return self
end

return RoundService
