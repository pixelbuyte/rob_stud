--!strict
-- CraneService: server authority for the dock crane: console claim/release, motion plans and commits.
-- Owns operator, loaded flag, hooked pod id, plan, planId and rest pose; validates every crane request.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local CraneMath = require(Shared:WaitForChild("CraneMath"))
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local MapBuilder = require(script.Parent.MapBuilder)
local PodService = require(script.Parent.PodService)

type MapHandles = MapBuilder.MapHandles
type Pods = PodService.PodService
type Segment = RoundTypes.Segment
type Payload = { [string]: any }

-- Structural copy of RoundService.RoundAccess from GAME.md. RoundService is not required here because
-- it depends on this module; requiring it back would create a require cycle.
type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: RoundTypes.CreditKey) -> (),
}

-- Only the Broadcaster methods this module calls (the Broadcaster module is written separately).
type BroadcasterLike = {
	markDirty: (self: any) -> (),
	cue: (self: any, name: RoundTypes.CueName, payload: Payload?) -> (),
	cueTo: (self: any, player: Player, name: RoundTypes.CueName, payload: Payload?) -> (),
}

type CraneDeps = {
	map: MapHandles,
	remotes: Net.Remotes,
	broadcaster: any,
	pods: Pods,
	round: RoundAccess,
}

type CraneFields = {
	Hooked: Signal.Signal<Player?, string>, -- (operator, pickupTargetId) after the latch commits
	Landed: Signal.Signal<Player?, string>, -- (operator, dropTargetId) after the delivery commits
	_map: MapHandles,
	_broadcaster: BroadcasterLike,
	_pods: Pods,
	_round: RoundAccess,
	_operator: Player?,
	_loaded: boolean,
	_planPodId: string?, -- pod the running hook plan will latch; cleared at plan end or cancel
	_plan: { Segment },
	_planId: number,
	_restPosition: Vector3, -- hook point once the current plan ends (the hook point now, when idle)
	_busy: boolean,
	_planThreads: { thread },
	_consolePrompt: ProximityPrompt?,
	_resetPrompt: ProximityPrompt?,
	_connections: { RBXScriptConnection },
	_playerConnections: { [Player]: { RBXScriptConnection } },
	_diedConnections: { [Player]: RBXScriptConnection },
	_lastRequest: { [string]: { [Player]: number } }, -- bucket -> player -> os.clock() of last accepted try
	_claimReadyAt: { [Player]: number }, -- os.clock() before which a player may not claim again
	_operatorToken: number, -- bumped on every claim; ends the previous operator's watch loop
	_alive: boolean,
}

local MAX_TARGET_ID_LENGTH = 32
local UNDER_WATER_TEXT = "That pod is under water"

-- Text shown to the released operator, keyed by release reason. No cue for "Left" (nobody to tell) or
-- "RoundEnd" (the debrief already says the run is over, and a toast would cover it on short screens).
local RELEASE_TEXT: { [string]: string } = {
	Exit = "You left the crane",
	OutOfRange = "Too far from the console",
	Died = "Crane released",
	CharacterRemoving = "Crane released",
	NotParticipant = "Crane released",
}

local CraneService = {}
CraneService.__index = CraneService

export type CraneService = typeof(setmetatable({} :: CraneFields, CraneService))

local function findHumanoid(character: Model): Humanoid?
	local found = character:FindFirstChildOfClass("Humanoid")
	if found and found:IsA("Humanoid") then
		return found :: Humanoid
	end
	return nil
end

-- The player's HumanoidRootPart if the character exists and is alive. Never yields.
local function aliveRoot(player: Player): BasePart?
	local character = player.Character
	if not character then
		return nil
	end
	local humanoid = findHumanoid(character)
	if not humanoid or humanoid.Health <= 0 then
		return nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root :: BasePart
	end
	return nil
end

local function waitUntilServerTime(serverTime: number)
	local remaining = serverTime - Workspace:GetServerTimeNow()
	if remaining > 0 then
		task.wait(remaining)
	end
end

-- Helpers ------------------------------------------------------------------------------------------

function CraneService._track(self: CraneService, connection: RBXScriptConnection)
	table.insert(self._connections, connection)
end

-- Per-player, per-bucket rate limit. Records the time only when the request passes.
function CraneService._passRate(self: CraneService, bucket: string, player: Player, interval: number): boolean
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

function CraneService._deny(self: CraneService, player: Player, reason: string)
	self._broadcaster:cueTo(player, "Denied", { reason = reason })
end

-- Console: open whenever nobody operates. Reset crane: open only during a run, with nobody operating and
-- the crane stalled (_needsReset), so it never offers a reset that _onResetTriggered would deny. Phase
-- changes reach here too: RoundService sets Debrief before crane:release("RoundEnd"), and Running only
-- after crane:reset(), when nothing is stalled.
function CraneService._refreshPrompts(self: CraneService)
	local free = self._operator == nil
	local consolePrompt = self._consolePrompt
	if consolePrompt then
		consolePrompt.Enabled = free
	end
	local resetPrompt = self._resetPrompt
	if resetPrompt then
		resetPrompt.Enabled = free and self._round.getPhase() == "Running" and self:_needsReset()
	end
end

-- Every crane state change ends here: prompt availability follows the state, then clients get a snapshot.
function CraneService._markDirty(self: CraneService)
	self:_refreshPrompts()
	self._broadcaster:markDirty()
end

function CraneService._anchorPosition(self: CraneService, promptId: string): Vector3?
	local anchor = self._map.promptAnchors[promptId]
	if anchor then
		return anchor.Position
	end
	for _, spec in MapSpec.Prompts do
		if spec.id == promptId then
			return spec.position
		end
	end
	return nil
end

-- Alive, with a HumanoidRootPart within `range` (+ RangeSlack for position lag) of the prompt's anchor.
-- The console uses GameConfig.ConsoleRange; the reset block uses its own prompt's activation distance.
function CraneService._inRangeOf(self: CraneService, player: Player, promptId: string, range: number?): boolean
	local root = aliveRoot(player)
	if not root then
		return false
	end
	local anchor = self:_anchorPosition(promptId)
	if not anchor then
		return false
	end
	return (root.Position - anchor).Magnitude <= (range or GameConfig.ConsoleRange) + GameConfig.RangeSlack
end

-- Target ids the primary action accepts right now, in MapSpec order (stable for client cycling).
-- Loaded: drop pads with no pod on them. Empty: pickups holding a hookable (Ground, unflooded) pod.
function CraneService._validTargets(self: CraneService): { string }
	local list: { string } = {}
	if self._round.getPhase() ~= "Running" then
		return list
	end
	local loaded = self._loaded
	local wantKind = if loaded then "Drop" else "Pickup"
	local occupied: { [string]: boolean } = {}
	if loaded then
		for _, podId in MapSpec.PodIds do
			local pod = self._pods:getPod(podId)
			if pod and pod.state == "Delivered" then
				occupied[pod.targetId] = true
			end
		end
	end
	for _, spec in MapSpec.Targets do
		local target = self._map.targets[spec.id]
		if target and target.kind == wantKind and CraneMath.inFootprint(target.socket) then
			if loaded then
				if not occupied[target.id] then
					table.insert(list, target.id)
				end
			else
				local pod = self._pods:getPodAt(target.id)
				if pod and self._pods:isHookable(pod.id) then
					table.insert(list, target.id)
				end
			end
		end
	end
	return list
end

-- Plans ---------------------------------------------------------------------------------------------

-- Removes finished plan threads so the list does not grow across plans.
function CraneService._pruneThreads(self: CraneService)
	local kept: { thread } = {}
	for _, thread in self._planThreads do
		if coroutine.status(thread) ~= "dead" then
			table.insert(kept, thread)
		end
	end
	self._planThreads = kept
end

-- Kills the current plan: bumps planId (so every pending step is stale) and cancels waiting threads.
-- A thread that is running right now (a commit that led here) is skipped; the planId check stops it.
function CraneService._cancelPlan(self: CraneService)
	self._planId += 1
	self._planPodId = nil
	local running = coroutine.running()
	for _, thread in self._planThreads do
		if thread ~= running and coroutine.status(thread) == "suspended" then
			task.cancel(thread)
		end
	end
	table.clear(self._planThreads)
end

-- Plan end: the hook rests where the plan finished and the server rig and carried pod snap there.
function CraneService._settle(self: CraneService)
	local last = self._plan[#self._plan]
	if last then
		self._restPosition = last.to
	end
	self._plan = {}
	self._busy = false
	self._planPodId = nil
	MapBuilder.placeRig(self._map.craneRig, self._restPosition)
	if self._loaded then
		local hooked = self._pods:getHookedPod()
		if hooked then
			self._pods:setCarriedPose(hooked.id, self._restPosition)
		end
	end
	self:_markDirty()
end

-- Starts `plan` (which begins at hook point `start` at server time `now`) as the busy plan.
-- `commit` runs once at server time `commitAt` if planId, roundId and the Running phase are unchanged.
-- The plan end settles the rig if planId is unchanged. It does not check roundId: planId is bumped by
-- every cancel, reset and new plan, and settling only moves the hook to where this plan already ends,
-- so a round change can never leave the crane stuck busy.
function CraneService._startPlan(
	self: CraneService,
	plan: { Segment },
	start: Vector3,
	now: number,
	commitAt: number?,
	commit: (() -> ())?
)
	self:_pruneThreads()
	self._planId += 1
	if #plan == 0 then
		self._plan = {}
		self._restPosition = start
		self:_settle()
		return
	end

	local planId = self._planId
	local roundId = self._round.getRoundId()
	local finishAt = CraneMath.planEnd(plan, now)
	self._plan = plan
	self._busy = true
	self._restPosition = plan[#plan].to
	self:_markDirty()

	local thread = task.spawn(function()
		if commitAt ~= nil and commit ~= nil then
			waitUntilServerTime(commitAt)
			if self._planId ~= planId then
				return
			end
			if self._round.getRoundId() == roundId and self._round.getPhase() == "Running" then
				-- pcall so a failing commit can never skip the settle below and leave the crane busy.
				local ok, err = pcall(commit :: () -> any)
				if not ok then
					warn("[CraneService] plan commit failed: " .. tostring(err))
				end
			end
		end
		waitUntilServerTime(finishAt)
		if self._planId ~= planId then
			return
		end
		self:_settle()
	end)
	table.insert(self._planThreads, thread)
end

-- Latch commit failed (the pod flooded or vanished on the way down): cancel, tell the operator, lift the
-- empty hook. The operator keeps the console (GAME.md three-pod invariant 5).
function CraneService._abortLatch(self: CraneService, player: Player, reason: string)
	local now = Workspace:GetServerTimeNow()
	local current = CraneMath.poseAt(self._plan, self._restPosition, now)
	self:_cancelPlan()
	self:_startPlan(CraneMath.buildRecoverPlan(current, now), current, now)
	self:_deny(player, reason)
end

function CraneService._startHook(self: CraneService, player: Player, targetId: string)
	local pod = self._pods:getPodAt(targetId)
	local target = self._map.targets[targetId]
	if not pod or pod.state ~= "Ground" or not target or target.kind ~= "Pickup" then
		self:_deny(player, "No pod there")
		return
	end
	if not self._pods:isHookable(pod.id) then
		self:_deny(player, UNDER_WATER_TEXT)
		return
	end
	local podId = pod.id
	local roundId = self._round.getRoundId()
	local now = Workspace:GetServerTimeNow()
	local plan, latchIndex = CraneMath.buildHookPlan(self._restPosition, target.socket, now)
	local latchPoint = plan[latchIndex].to

	self:_startPlan(plan, self._restPosition, now, CraneMath.segmentEnd(plan, latchIndex), function()
		local resting = self._pods:getPodAt(targetId)
		if not resting or resting.id ~= podId then
			self:_abortLatch(player, "No pod there")
			return
		end
		if not self._pods:tryHook(podId, roundId) then
			self:_abortLatch(player, if resting.flooded then UNDER_WATER_TEXT else "No pod there")
			return
		end
		self._loaded = true
		self._pods:setCarriedPose(podId, latchPoint)
		self._broadcaster:cue("Latch", { targetId = targetId, podId = podId })
		self:_markDirty()
		-- The planId check guarantees `player` still holds the console.
		self.Hooked:Fire(player, targetId)
	end)
	-- After _startPlan: it bumps planId but only _cancelPlan / _settle clear this.
	self._planPodId = podId
end

function CraneService._startDrop(self: CraneService, player: Player, targetId: string)
	local hooked = self._pods:getHookedPod()
	if not hooked then
		-- Loaded flag without a hooked pod: heal the flag instead of moving.
		self._loaded = false
		self:_markDirty()
		self:_deny(player, "Hook is empty")
		return
	end
	local target = self._map.targets[targetId]
	if not target or target.kind ~= "Drop" then
		self:_deny(player, "Not a valid target")
		return
	end
	local podId = hooked.id
	local byUserId = player.UserId
	local roundId = self._round.getRoundId()
	local now = Workspace:GetServerTimeNow()
	local plan, releaseIndex = CraneMath.buildDropPlan(self._restPosition, target.socket, now)

	self:_startPlan(plan, self._restPosition, now, CraneMath.segmentEnd(plan, releaseIndex), function()
		-- tryDeliver fires pods.Delivered synchronously; its listeners may release the crane before this
		-- returns, so everything below uses values captured when the command was accepted.
		if not self._pods:tryDeliver(podId, targetId, roundId, byUserId) then
			return
		end
		self._loaded = false
		self._broadcaster:cue("Seated", { targetId = targetId, podId = podId })
		self:_markDirty()
		self.Landed:Fire(player, targetId)
	end)
end

-- Requests ------------------------------------------------------------------------------------------

function CraneService._claimProblem(self: CraneService, player: Player): string?
	if self._round.getPhase() ~= "Running" then
		return "Start the rescue first"
	end
	if not self._round.isParticipant(player) then
		return "Wait for the next run"
	end
	if not self:_inRangeOf(player, "Console") then
		return "Move closer to the console"
	end
	if self._operator ~= nil then
		return "Crane in use"
	end
	local readyAt = self._claimReadyAt[player]
	if readyAt ~= nil and os.clock() < readyAt then
		return "Wait a moment"
	end
	return nil
end

-- Console prompt. No yield between the checks and taking the console: the first trigger handled wins.
function CraneService._onConsoleTriggered(self: CraneService, player: Player)
	if self._operator == player then
		return
	end
	if not self:_passRate("Console", player, GameConfig.RequestCooldown) then
		return
	end
	local problem = self:_claimProblem(player)
	if problem then
		self:_deny(player, problem)
		return
	end
	self._operator = player
	self:_startOperatorWatch(player)
	self._broadcaster:cueTo(player, "Claimed")
	self:_markDirty()
end

function CraneService._onReleaseRequest(self: CraneService, player: Player)
	if not self:_passRate("ReleaseConsole", player, GameConfig.RequestCooldown) then
		return
	end
	if self._operator ~= player then
		return
	end
	self:release("Exit")
end

function CraneService._onPrimaryAction(self: CraneService, player: Player, rawTargetId: unknown)
	if typeof(rawTargetId) ~= "string" then
		return
	end
	local targetId = rawTargetId :: string
	if #targetId == 0 or #targetId > MAX_TARGET_ID_LENGTH then
		return
	end
	if self._operator ~= player then
		return
	end
	if not self:_passRate("PrimaryAction", player, GameConfig.RequestCooldown) then
		return
	end
	if self._round.getPhase() ~= "Running" or not self._round.isParticipant(player) then
		return
	end
	if not self:_inRangeOf(player, "Console") then
		self:_deny(player, "Move closer to the console")
		return
	end
	if self._busy then
		self:_deny(player, "Crane is moving")
		return
	end
	if not self._loaded then
		local resting = self._pods:getPodAt(targetId)
		if resting and resting.flooded then
			self:_deny(player, UNDER_WATER_TEXT)
			return
		end
	end
	if table.find(self:_validTargets(), targetId) == nil then
		self:_deny(player, "Not a valid target")
		return
	end
	if self._loaded then
		self:_startDrop(player, targetId)
	else
		self:_startHook(player, targetId)
	end
end

-- The ResetCrane prompt's own activation distance (falls back to ConsoleRange if the prompt is missing).
function CraneService._resetRange(self: CraneService): number
	local prompt = self._resetPrompt
	return if prompt then prompt.MaxActivationDistance else GameConfig.ConsoleRange
end

-- True if a reset would change anything. A no-op reset must not toast "Crane reset" to every client.
function CraneService._needsReset(self: CraneService): boolean
	return self._busy
		or self._loaded
		or self._pods:getHookedPod() ~= nil
		or self._restPosition ~= MapSpec.CraneRig.hookHome
end

-- Reset prompt (invariant 6): only with no operator. Cancels, returns a hooked pod, hook to home.
function CraneService._onResetTriggered(self: CraneService, player: Player)
	if not self:_passRate("ResetCrane", player, GameConfig.RequestCooldown) then
		return
	end
	local problem: string? = nil
	if self._operator ~= nil then
		problem = "Crane in use"
	elseif self._round.getPhase() ~= "Running" then
		problem = "Start the rescue first"
	elseif not self._round.isParticipant(player) then
		problem = "Wait for the next run"
	elseif not self:_inRangeOf(player, "ResetCrane", self:_resetRange()) then
		problem = "Move closer to reset"
	elseif not self:_needsReset() then
		problem = "Crane is already clear"
	end
	if problem then
		self:_deny(player, problem)
		return
	end

	self:_cancelPlan()
	local hooked = self._pods:getHookedPod()
	if hooked then
		self._pods:returnToSocket(hooked.id)
	end
	self._loaded = false
	self._restPosition = MapSpec.CraneRig.hookHome
	self._plan = {}
	self._busy = false
	MapBuilder.placeRig(self._map.craneRig, self._restPosition)
	self._broadcaster:cue("Released", { reason = "Crane reset" })
	self:_markDirty()
end

-- Operator watch ------------------------------------------------------------------------------------

-- Why the current operator must give up the console, or nil if they may keep it.
function CraneService._operatorProblem(self: CraneService, player: Player): string?
	if player.Parent ~= Players then
		return "Left"
	end
	if self._round.getPhase() ~= "Running" then
		return "RoundEnd"
	end
	if not self._round.isParticipant(player) then
		return "NotParticipant"
	end
	if aliveRoot(player) == nil then
		return "Died"
	end
	if not self:_inRangeOf(player, "Console") then
		return "OutOfRange"
	end
	return nil
end

-- Operator check loop for one console session. Exits as soon as `player` no longer holds the console
-- (release, reset, a newer claim) or the service is destroyed.
function CraneService._startOperatorWatch(self: CraneService, player: Player)
	self._operatorToken += 1
	local token = self._operatorToken
	local function holds(): boolean
		return self._alive and self._operatorToken == token and self._operator == player
	end
	task.spawn(function()
		while holds() do
			task.wait(GameConfig.OperatorCheckInterval)
			if not holds() then
				break
			end
			local ok, err = pcall(function()
				local problem = self:_operatorProblem(player)
				if problem then
					self:release(problem)
				end
			end)
			if not ok then
				warn("[CraneService] operator check failed: " .. tostring(err))
			end
		end
	end)
end

function CraneService._watchCharacter(self: CraneService, player: Player, character: Model)
	local old = self._diedConnections[player]
	if old then
		old:Disconnect()
		self._diedConnections[player] = nil
	end

	local humanoid = findHumanoid(character)
	if not humanoid then
		local waited = character:WaitForChild("Humanoid", 10)
		if waited and waited:IsA("Humanoid") then
			humanoid = waited :: Humanoid
		end
	end
	-- WaitForChild may have yielded: the player may have left or respawned meanwhile.
	if not humanoid or self._playerConnections[player] == nil or player.Character ~= character then
		return
	end

	local stale = self._diedConnections[player]
	if stale then
		stale:Disconnect()
	end
	self._diedConnections[player] = humanoid.Died:Connect(function()
		if self._operator == player then
			self:release("Died")
		end
	end)
end

function CraneService._watchPlayer(self: CraneService, player: Player)
	if self._playerConnections[player] then
		return
	end
	local list: { RBXScriptConnection } = {}
	self._playerConnections[player] = list
	table.insert(
		list,
		player.CharacterAdded:Connect(function(character: Model)
			self:_watchCharacter(player, character)
		end)
	)
	table.insert(
		list,
		player.CharacterRemoving:Connect(function()
			if self._operator == player then
				self:release("CharacterRemoving")
			end
		end)
	)
	local character = player.Character
	if character then
		task.spawn(function()
			self:_watchCharacter(player, character)
		end)
	end
end

function CraneService._onPlayerRemoving(self: CraneService, player: Player)
	if self._operator == player then
		self:release("Left")
	end
	local list = self._playerConnections[player]
	if list then
		for _, connection in list do
			connection:Disconnect()
		end
	end
	self._playerConnections[player] = nil
	local died = self._diedConnections[player]
	if died then
		died:Disconnect()
	end
	self._diedConnections[player] = nil
	for _, times in self._lastRequest do
		times[player] = nil
	end
	self._claimReadyAt[player] = nil
end

-- Public API ----------------------------------------------------------------------------------------

-- Gives up the console. Busy: cancel, return an undelivered hooked pod, recover the hook upward.
-- Idle: a hooked pod stays on the hook so a teammate can take over (invariant 5), except at RoundEnd,
-- where an undelivered pod goes back to its pickup socket (project-notes rule 4, Recover).
function CraneService.release(self: CraneService, reason: string)
	local operator = self._operator
	self._operator = nil
	if operator then
		self._claimReadyAt[operator] = os.clock() + GameConfig.ClaimCooldown
	end

	if self._busy then
		local now = Workspace:GetServerTimeNow()
		local current = CraneMath.poseAt(self._plan, self._restPosition, now)
		self:_cancelPlan()
		local hooked = self._pods:getHookedPod()
		if hooked then
			self._pods:returnToSocket(hooked.id)
		end
		self._loaded = false
		self:_startPlan(CraneMath.buildRecoverPlan(current, now), current, now)
	elseif reason == "RoundEnd" and self._loaded then
		local hooked = self._pods:getHookedPod()
		if hooked then
			self._pods:returnToSocket(hooked.id)
		end
		self._loaded = false
	end

	if operator and reason ~= "Left" and reason ~= "RoundEnd" and operator.Parent == Players then
		self._broadcaster:cueTo(operator, "Released", { reason = RELEASE_TEXT[reason] or "Crane released" })
	end
	self:_markDirty()
end

-- Fresh crane for a new run: no plan, no operator, unloaded, hook at home.
function CraneService.reset(self: CraneService)
	self:_cancelPlan()
	self._operator = nil
	self._loaded = false
	self._planPodId = nil
	self._plan = {}
	self._busy = false
	self._restPosition = MapSpec.CraneRig.hookHome
	MapBuilder.placeRig(self._map.craneRig, self._restPosition)
	self:_markDirty()
end

function CraneService.getSnapshot(self: CraneService): RoundTypes.CraneSnapshot
	local operator = self._operator
	local hookedPodId = self._planPodId
	if hookedPodId == nil then
		local hooked = self._pods:getHookedPod()
		hookedPodId = if hooked then hooked.id else nil
	end
	return {
		operatorUserId = if operator then operator.UserId else nil,
		operatorName = if operator then operator.DisplayName else nil,
		loaded = self._loaded,
		hookedPodId = hookedPodId,
		busy = self._busy,
		plan = table.clone(self._plan),
		restPosition = self._restPosition,
		planId = self._planId,
		validTargets = self:_validTargets(),
	}
end

function CraneService.getOperator(self: CraneService): Player?
	return self._operator
end

-- A pod hangs from the hook (the ferry lever refuses while this is true).
function CraneService.isLoaded(self: CraneService): boolean
	return self._loaded
end

-- Server shutdown or tests only: stops the operator loop and drops every connection and listener.
function CraneService.destroy(self: CraneService)
	self._alive = false
	self:_cancelPlan()
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, list in self._playerConnections do
		for _, connection in list do
			connection:Disconnect()
		end
	end
	table.clear(self._playerConnections)
	for _, connection in self._diedConnections do
		connection:Disconnect()
	end
	table.clear(self._diedConnections)
	self.Hooked:DisconnectAll()
	self.Landed:DisconnectAll()
end

function CraneService.new(deps: CraneDeps): CraneService
	local map = deps.map
	local remotes = deps.remotes
	local self = setmetatable(
		{
			Hooked = Signal.new(),
			Landed = Signal.new(),
			_map = map,
			_broadcaster = deps.broadcaster,
			_pods = deps.pods,
			_round = deps.round,
			_operator = nil,
			_loaded = false,
			_planPodId = nil,
			_plan = {},
			_planId = 0,
			_restPosition = MapSpec.CraneRig.hookHome,
			_busy = false,
			_planThreads = {},
			_consolePrompt = map.prompts["Console"],
			_resetPrompt = map.prompts["ResetCrane"],
			_connections = {},
			_playerConnections = {},
			_diedConnections = {},
			_lastRequest = {
				Console = {},
				ResetCrane = {},
				ReleaseConsole = {},
				PrimaryAction = {},
			},
			_claimReadyAt = {},
			_operatorToken = 0,
			_alive = true,
		} :: CraneFields,
		CraneService
	)

	local consolePrompt = self._consolePrompt
	if consolePrompt then
		self:_track(consolePrompt.Triggered:Connect(function(player: Player)
			self:_onConsoleTriggered(player)
		end))
	else
		warn("[CraneService] map has no Console prompt; the crane cannot be claimed")
	end
	local resetPrompt = self._resetPrompt
	if resetPrompt then
		self:_track(resetPrompt.Triggered:Connect(function(player: Player)
			self:_onResetTriggered(player)
		end))
	else
		warn("[CraneService] map has no ResetCrane prompt")
	end

	local primaryRemote = remotes["PrimaryAction"]
	local releaseRemote = remotes["ReleaseConsole"]
	assert(primaryRemote and releaseRemote, "[CraneService] PrimaryAction / ReleaseConsole remotes missing")
	self:_track(primaryRemote.OnServerEvent:Connect(function(player: Player, targetId: unknown)
		self:_onPrimaryAction(player, targetId)
	end))
	self:_track(releaseRemote.OnServerEvent:Connect(function(player: Player)
		self:_onReleaseRequest(player)
	end))

	self:_track(Players.PlayerAdded:Connect(function(player: Player)
		self:_watchPlayer(player)
	end))
	self:_track(Players.PlayerRemoving:Connect(function(player: Player)
		self:_onPlayerRemoving(player)
	end))
	for _, player in Players:GetPlayers() do
		self:_watchPlayer(player)
	end

	self:_refreshPrompts()
	MapBuilder.placeRig(map.craneRig, self._restPosition)
	return self
end

return CraneService
