--!strict
-- ClientState: the client's copy of the latest server Snapshot and the stream of one-shot Cues.
-- Owns the only path to the server (request), with a small per-remote cooldown, the shared tide maths
-- (water level and countdowns from Snapshot.tide) and this player's progress entry. Holds no authority.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

type Payload = { [string]: any }

-- Client-side spam guard only, so the client rarely sends a request the server would silently drop; the
-- server still enforces its own limits.
local REQUEST_COOLDOWN = GameConfig.RequestCooldown
-- Remotes whose server limit differs from RequestCooldown (Milestone 3, GAME.md "EquipPaint"). EquipPaint adds a
-- margin: the server measures its limit on arrival, and jitter can bring two sends closer than they left.
local REQUEST_COOLDOWNS: { [string]: number } = {
	EquipPaint = GameConfig.EquipCooldown + GameConfig.EquipClientMargin,
}

local LocalPlayer = Players.LocalPlayer

-- Remote names the client may fire (intent only).
local CLIENT_TO_SERVER: { [string]: boolean } = {}
for _, name in Net.ClientToServer do
	CLIENT_TO_SERVER[name] = true
end

local KNOWN_CUES: { [string]: boolean } = {
	Latch = true,
	Seated = true,
	Denied = true,
	Claimed = true,
	Released = true,
	Ping = true,
	RoundStart = true,
	TimeWarning = true,
	TideWarning = true,
	TideRise = true,
	PodFlooded = true,
	GateMoved = true,
	TwoSaved = true,
	LeverPulled = true,
	BoltsEarned = true, -- Milestone 3
	Unlocked = true,
	PaintEquipped = true,
}

type ClientStateFields = {
	snapshot: RoundTypes.Snapshot?,
	Changed: Signal.Signal<RoundTypes.Snapshot>,
	Cue: Signal.Signal<RoundTypes.CueName, Payload?>,
	_remotes: Net.Remotes,
	_lastSent: { [string]: number }, -- remote name -> os.clock() of the last request actually fired
	_connections: { RBXScriptConnection },
	_alive: boolean,
}

local ClientState = {}
ClientState.__index = ClientState

export type ClientState = typeof(setmetatable({} :: ClientStateFields, ClientState))

-- Shape check for an incoming snapshot. The server is trusted; this only guards against a half-built
-- table so the HUD and views never index nil. The tide fields are the ones the water formula reads;
-- `progress` (Milestone 3) is the per-player bolts list the HUD reads.
local function looksLikeSnapshot(value: any): boolean
	if typeof(value) ~= "table" then
		return false
	end
	local crane = value.crane
	local rescue = value.rescue
	local tide = value.tide
	return typeof(value.serverTime) == "number"
		and typeof(value.roundId) == "number"
		and typeof(value.phase) == "string"
		and typeof(value.objective) == "string"
		and typeof(value.layoutId) == "string"
		and typeof(value.participants) == "table"
		and typeof(value.pods) == "table"
		and typeof(value.pings) == "table"
		and typeof(value.gates) == "table"
		and typeof(value.progress) == "table"
		and typeof(crane) == "table"
		and typeof(crane.validTargets) == "table"
		and typeof(crane.plan) == "table"
		and typeof(rescue) == "table"
		and typeof(rescue.delivered) == "number"
		and typeof(rescue.needed) == "number"
		and typeof(rescue.total) == "number"
		and typeof(tide) == "table"
		and typeof(tide.stage) == "number"
		and typeof(tide.stageCount) == "number"
		and typeof(tide.fromY) == "number"
		and typeof(tide.toY) == "number"
		and typeof(tide.riseStartedAt) == "number"
		and typeof(tide.riseSeconds) == "number"
end

function ClientState.new(remotes: Net.Remotes): ClientState
	local changed: Signal.Signal<RoundTypes.Snapshot> = Signal.new()
	local cue: Signal.Signal<RoundTypes.CueName, Payload?> = Signal.new()
	local self = setmetatable(
		{
			snapshot = nil,
			Changed = changed,
			Cue = cue,
			_remotes = remotes,
			_lastSent = {},
			_connections = {},
			_alive = true,
		} :: ClientStateFields,
		ClientState
	)

	table.insert(
		self._connections,
		remotes.Snapshot.OnClientEvent:Connect(function(raw: unknown)
			self:_onSnapshot(raw)
		end)
	)
	table.insert(
		self._connections,
		remotes.Cue.OnClientEvent:Connect(function(rawName: unknown, rawPayload: unknown)
			self:_onCue(rawName, rawPayload)
		end)
	)
	return self
end

function ClientState._onSnapshot(self: ClientState, raw: unknown)
	if not self._alive or not looksLikeSnapshot(raw) then
		return
	end
	local snapshot = (raw :: any) :: RoundTypes.Snapshot
	local current = self.snapshot
	-- Remote events arrive in order, but never let an older build replace a newer one.
	if current and snapshot.serverTime < current.serverTime then
		return
	end
	self.snapshot = snapshot
	self.Changed:Fire(snapshot)
end

function ClientState._onCue(self: ClientState, rawName: unknown, rawPayload: unknown)
	if not self._alive or typeof(rawName) ~= "string" then
		return
	end
	local name = rawName :: string
	if not KNOWN_CUES[name] then
		return
	end
	local payload: Payload? = if typeof(rawPayload) == "table" then (rawPayload :: any) :: Payload else nil
	self.Cue:Fire((name :: any) :: RoundTypes.CueName, payload)
end

function ClientState.isOperator(self: ClientState): boolean
	local snapshot = self.snapshot
	if not snapshot then
		return false
	end
	local operatorUserId = snapshot.crane.operatorUserId
	return operatorUserId ~= nil and operatorUserId == LocalPlayer.UserId
end

function ClientState.isParticipant(self: ClientState): boolean
	local snapshot = self.snapshot
	if not snapshot then
		return false
	end
	return table.find(snapshot.participants, LocalPlayer.UserId) ~= nil
end

-- This player's bolts, paints and save state (Milestone 3), or nil until the server has a session for them.
function ClientState.myProgress(self: ClientState): RoundTypes.PlayerProgress?
	local snapshot = self.snapshot
	if not snapshot then
		return nil
	end
	for _, entry in snapshot.progress do
		if typeof(entry) == "table" and entry.userId == LocalPlayer.UserId then
			return entry
		end
	end
	return nil
end

function ClientState.serverNow(_self: ClientState): number
	return Workspace:GetServerTimeNow()
end

-- Seconds until the server deadline, or nil outside Running.
function ClientState.timeLeft(self: ClientState): number?
	local snapshot = self.snapshot
	if not snapshot or snapshot.phase ~= "Running" then
		return nil
	end
	local deadline = snapshot.deadline
	if deadline == nil then
		return nil
	end
	return math.max(0, deadline - self:serverNow())
end

-- Water surface Y at server time `t`: the RoundTypes.TideSnapshot formula, the same one the server's
-- safety check uses (GAME.md invariant 10).
function ClientState.tideWaterYAt(tide: RoundTypes.TideSnapshot, t: number): number
	local fromY, toY = tide.fromY, tide.toY
	local startedAt, seconds = tide.riseStartedAt, tide.riseSeconds
	if t <= startedAt or seconds <= 0 then
		return if t <= startedAt then fromY else toY
	elseif t >= startedAt + seconds then
		return toY
	end
	return fromY + (toY - fromY) * (t - startedAt) / seconds
end

-- Water surface Y now (BaseWaterY until the first snapshot arrives).
function ClientState.waterY(self: ClientState): number
	local snapshot = self.snapshot
	if not snapshot then
		return GameConfig.Tide.BaseWaterY
	end
	return ClientState.tideWaterYAt(snapshot.tide, self:serverNow())
end

-- Seconds until the next tide stage starts (clamped at 0), or nil when no stage is scheduled.
function ClientState.tideCountdown(self: ClientState): number?
	local snapshot = self.snapshot
	if not snapshot then
		return nil
	end
	local nextStageAt = snapshot.tide.nextStageAt
	if typeof(nextStageAt) ~= "number" then
		return nil
	end
	return math.max(0, nextStageAt - self:serverNow())
end

-- True while the next stage is inside its warning window. The snapshot flag is set when the server
-- builds it; the local countdown covers the gap until the warning snapshot arrives.
function ClientState.tideWarningActive(self: ClientState): boolean
	local snapshot = self.snapshot
	if not snapshot or snapshot.phase ~= "Running" then
		return false
	end
	local countdown = self:tideCountdown()
	if countdown == nil then
		return false
	end
	return snapshot.tide.warning == true or countdown <= GameConfig.Tide.WarningSeconds
end

-- Fires a client-to-server remote. Requests closer than the remote's cooldown (REQUEST_COOLDOWN unless
-- REQUEST_COOLDOWNS names it) to the last one of the same name are dropped here; the server still validates
-- everything that gets through. Returns true when the request was sent.
function ClientState.request(self: ClientState, name: string, ...: any): boolean
	if not self._alive then
		return false
	end
	if not CLIENT_TO_SERVER[name] then
		warn(string.format("[Tidelift] Unknown request %q", name))
		return false
	end
	local remote: RemoteEvent? = self._remotes[name]
	if remote == nil then
		return false
	end
	local now = os.clock()
	local last = self._lastSent[name]
	local cooldown = REQUEST_COOLDOWNS[name] or REQUEST_COOLDOWN
	if last ~= nil and now - last < cooldown then
		return false
	end
	self._lastSent[name] = now
	remote:FireServer(...)
	return true
end

-- Tests or teardown only: stops listening and drops every subscriber.
function ClientState.destroy(self: ClientState)
	if not self._alive then
		return
	end
	self._alive = false
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	self.Changed:DisconnectAll()
	self.Cue:DisconnectAll()
end

return ClientState
