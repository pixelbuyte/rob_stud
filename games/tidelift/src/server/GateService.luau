--!strict
-- GateService: server authority for the sliding gates: state machine, collider, prompt, tide lock.
-- Owns each gate's state, motion timers and auto-close; the collider changes only at Closed / Open.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local MapBuilder = require(script.Parent.MapBuilder)

type MapHandles = MapBuilder.MapHandles
type GateParts = MapBuilder.GateParts
type GateState = RoundTypes.GateState
type Payload = { [string]: any }

-- Structural copy of RoundService.RoundAccess from GAME.md. RoundService requires this module for its
-- attach() type, so requiring it back would create a require cycle.
type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: RoundTypes.CreditKey) -> (),
}

-- Only the Broadcaster methods this module calls.
type BroadcasterLike = {
	markDirty: (self: any) -> (),
	cueTo: (self: any, player: Player, name: RoundTypes.CueName, payload: Payload?) -> (),
}

type GateDeps = {
	map: MapHandles,
	broadcaster: any,
	round: RoundAccess,
}

type GateRecord = {
	spec: MapSpec.GateSpec,
	parts: GateParts,
	prompt: ProximityPrompt?,
	anchor: BasePart?,
	state: GateState,
	t0: number, -- server time the current state began
	duration: number, -- MoveSeconds while Opening / Closing, 0 otherwise
	locked: boolean, -- held open by the tide for the rest of the run
	motionId: number, -- bumped by every state change; stale timers compare it
	mover: Player?, -- who started the current Opening (credited in the Open notice), nil for auto / tide
	thread: thread?, -- the pending motion end, auto-close or retry timer
}

type GateFields = {
	Changed: Signal.Signal<string, GateState, Player?>, -- (gateId, state, player who triggered or nil)
	_map: MapHandles,
	_broadcaster: BroadcasterLike,
	_round: RoundAccess,
	_records: { GateRecord }, -- MapSpec.Gates order
	_lastTrigger: { [Player]: number }, -- os.clock() of the player's last accepted gate trigger
	_overlap: OverlapParams,
	_connections: { RBXScriptConnection },
}

local GateService = {}
GateService.__index = GateService

export type GateService = typeof(setmetatable({} :: GateFields, GateService))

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

function GateService._deny(self: GateService, player: Player, reason: string)
	self._broadcaster:cueTo(player, "Denied", { reason = reason })
end

-- True when no player character part is inside the gate's clearance box.
function GateService._isClear(self: GateService, record: GateRecord): boolean
	local characters: { Instance } = {}
	for _, player in Players:GetPlayers() do
		local character = player.Character
		if character then
			table.insert(characters, character)
		end
	end
	if #characters == 0 then
		return true
	end
	local params = self._overlap
	params.FilterDescendantsInstances = characters
	local spec = record.spec
	local parts = Workspace:GetPartBoundsInBox(CFrame.new(spec.clearanceCenter), spec.clearanceSize, params)
	return #parts == 0
end

-- Prompt: "Close gate" while Open, "Open gate" otherwise; enabled only at rest (Closed / Open) and unlocked.
function GateService._refreshPrompt(_self: GateService, record: GateRecord)
	local prompt = record.prompt
	if not prompt then
		return
	end
	prompt.ActionText = if record.state == "Open" then "Close gate" else "Open gate"
	prompt.Enabled = (record.state == "Closed" or record.state == "Open") and not record.locked
end

-- Cancels the record's pending timer (never the running thread, whose motionId check stops it).
function GateService._cancelTimer(_self: GateService, record: GateRecord)
	local thread = record.thread
	record.thread = nil
	if thread and thread ~= coroutine.running() and coroutine.status(thread) == "suspended" then
		task.cancel(thread)
	end
end

-- Runs `fn` after `seconds` if the gate has not changed state (motionId) and the round is the same.
function GateService._after(self: GateService, record: GateRecord, seconds: number, fn: () -> ())
	self:_cancelTimer(record)
	local motionId = record.motionId
	local roundId = self._round.getRoundId()
	record.thread = task.delay(seconds, function()
		if record.motionId ~= motionId or self._round.getRoundId() ~= roundId then
			return
		end
		record.thread = nil
		fn()
	end)
end

-- One place for every state change: bumps motionId, updates the prompt, schedules a snapshot.
function GateService._setState(self: GateService, record: GateRecord, state: GateState, t0: number, duration: number)
	self:_cancelTimer(record)
	record.motionId += 1
	record.state = state
	record.t0 = t0
	record.duration = duration
	self:_refreshPrompt(record)
	self._broadcaster:markDirty()
end

-- Auto-close: OpenSeconds after reaching Open, then every RetrySeconds while the doorway is occupied.
function GateService._scheduleAutoClose(self: GateService, record: GateRecord, seconds: number)
	if record.locked then
		return
	end
	self:_after(record, seconds, function()
		if record.state ~= "Open" or record.locked then
			return
		end
		if self:_isClear(record) then
			self:_beginClosing(record, nil)
		else
			self:_scheduleAutoClose(record, GameConfig.Gate.RetrySeconds)
		end
	end)
end

function GateService._reachOpen(self: GateService, record: GateRecord)
	local mover = record.mover
	record.mover = nil
	self:_setState(record, "Open", Workspace:GetServerTimeNow(), 0)
	record.parts.collider.CanCollide = false
	record.parts.panel.CFrame = record.parts.openCFrame
	self:_scheduleAutoClose(record, GameConfig.Gate.OpenSeconds)
	self.Changed:Fire(record.spec.id, "Open", mover)
end

function GateService._reachClosed(self: GateService, record: GateRecord)
	self:_setState(record, "Closed", Workspace:GetServerTimeNow(), 0)
	record.parts.collider.CanCollide = true
	record.parts.panel.CFrame = record.parts.closedCFrame
	self.Changed:Fire(record.spec.id, "Closed", nil)
end

-- Starts Opening. From Closing it reverses from the panel's current height (no jump, no collider change).
function GateService._beginOpening(self: GateService, record: GateRecord, mover: Player?)
	local moveSeconds = GameConfig.Gate.MoveSeconds
	local now = Workspace:GetServerTimeNow()
	local t0 = now
	if record.state == "Closing" and record.duration > 0 then
		local progress = math.clamp((now - record.t0) / record.duration, 0, 1)
		t0 = now - (1 - progress) * moveSeconds
	end
	record.mover = mover
	self:_setState(record, "Opening", t0, moveSeconds)
	self:_after(record, math.max(0, t0 + moveSeconds - now), function()
		self:_reachOpen(record)
	end)
	self.Changed:Fire(record.spec.id, "Opening", mover)
end

-- Starts Closing (callers checked the doorway). The end re-checks it: clear -> Closed, blocked -> bounce.
function GateService._beginClosing(self: GateService, record: GateRecord, closer: Player?)
	local moveSeconds = GameConfig.Gate.MoveSeconds
	record.mover = nil
	self:_setState(record, "Closing", Workspace:GetServerTimeNow(), moveSeconds)
	self:_after(record, moveSeconds, function()
		if record.state ~= "Closing" then
			return
		end
		if self:_isClear(record) then
			self:_reachClosed(record)
		else
			self:_beginOpening(record, nil)
		end
	end)
	self.Changed:Fire(record.spec.id, "Closing", closer)
end

-- Gate prompt. No yield between the checks and the state change.
function GateService._onTriggered(self: GateService, record: GateRecord, player: Player)
	local now = os.clock()
	local last = self._lastTrigger[player]
	if last ~= nil and now - last < GameConfig.Gate.Cooldown then
		return
	end
	self._lastTrigger[player] = now
	if record.locked then
		return
	end
	local root = aliveRoot(player)
	if not root then
		return
	end
	local anchor = record.anchor
	local prompt = record.prompt
	local reach = (if prompt then prompt.MaxActivationDistance else 0) + GameConfig.RangeSlack
	if not anchor or (root.Position - anchor.Position).Magnitude > reach then
		self:_deny(player, "Move closer to the gate")
		return
	end
	if record.state == "Opening" or record.state == "Closing" then
		self:_deny(player, "The gate is moving")
		return
	end
	if record.state == "Closed" then
		self:_beginOpening(record, player)
		-- RoundAccess.credit only counts Running participants.
		self._round.credit(player, "OpenedGate")
		return
	end
	if not self:_isClear(record) then
		self:_deny(player, "Someone is in the doorway")
		return
	end
	self:_beginClosing(record, player)
end

-- Public API ----------------------------------------------------------------------------------------

-- Dock entry and run start: unlock every gate and drop its timers; close each one whose doorway is
-- clear (snapped, no notice), otherwise leave it Open and retry the auto-close every RetrySeconds.
-- A gate that is already Closed stays Closed: the doorway only matters for closing.
function GateService.reset(self: GateService)
	local now = Workspace:GetServerTimeNow()
	for _, record in self._records do
		record.locked = false
		record.mover = nil
		if record.state == "Closed" or self:_isClear(record) then
			self:_setState(record, "Closed", now, 0)
			record.parts.collider.CanCollide = true
			record.parts.panel.CFrame = record.parts.closedCFrame
		else
			self:_setState(record, "Open", now, 0)
			record.parts.collider.CanCollide = false
			record.parts.panel.CFrame = record.parts.openCFrame
			self:_scheduleAutoClose(record, GameConfig.Gate.RetrySeconds)
		end
	end
	self._broadcaster:markDirty()
end

-- The tide warning for a gate's floodOpenStage forces it open and locks it open for the rest of the run.
function GateService.onTideWarning(self: GateService, stage: number)
	for _, record in self._records do
		if record.spec.floodOpenStage ~= stage or record.locked then
			continue
		end
		record.locked = true
		if record.state == "Closed" or record.state == "Closing" then
			self:_beginOpening(record, nil)
		elseif record.state == "Open" then
			self:_cancelTimer(record) -- no auto-close while locked
		end
		-- Opening carries on to Open, where the lock skips the auto-close.
		self:_refreshPrompt(record)
	end
	self._broadcaster:markDirty()
end

function GateService.getSnapshot(self: GateService, _now: number): { RoundTypes.GateSnapshot }
	local list: { RoundTypes.GateSnapshot } = {}
	for _, record in self._records do
		table.insert(list, {
			id = record.spec.id,
			state = record.state,
			t0 = record.t0,
			duration = record.duration,
			locked = record.locked,
		})
	end
	return list
end

-- Server shutdown or tests only.
function GateService.destroy(self: GateService)
	for _, record in self._records do
		record.motionId += 1
		self:_cancelTimer(record)
	end
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	table.clear(self._lastTrigger)
	self.Changed:DisconnectAll()
end

function GateService.new(deps: GateDeps): GateService
	local map = deps.map
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	local self = setmetatable(
		{
			Changed = Signal.new(),
			_map = map,
			_broadcaster = deps.broadcaster,
			_round = deps.round,
			_records = {},
			_lastTrigger = {},
			_overlap = overlap,
			_connections = {},
		} :: GateFields,
		GateService
	)

	local now = Workspace:GetServerTimeNow()
	for _, spec in MapSpec.Gates do
		local parts = map.gates[spec.id]
		if not parts then
			warn(string.format("[GateService] map has no parts for gate %s", spec.id))
			continue
		end
		local record: GateRecord = {
			spec = spec,
			parts = parts,
			prompt = map.prompts[spec.promptId],
			anchor = map.promptAnchors[spec.promptId],
			state = "Closed", -- MapBuilder builds the collider solid and the panel closed
			t0 = now,
			duration = 0,
			locked = false,
			motionId = 0,
			mover = nil,
			thread = nil,
		}
		table.insert(self._records, record)
		self:_refreshPrompt(record)
		local prompt = record.prompt
		if prompt then
			table.insert(
				self._connections,
				prompt.Triggered:Connect(function(player: Player)
					self:_onTriggered(record, player)
				end)
			)
		else
			warn(string.format("[GateService] map has no %s prompt for gate %s", spec.promptId, spec.id))
		end
	end

	table.insert(
		self._connections,
		Players.PlayerRemoving:Connect(function(player: Player)
			self._lastTrigger[player] = nil
		end)
	)
	return self
end

return GateService
