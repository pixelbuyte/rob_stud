--!strict
-- ClientState: the client's copy of the latest server Snapshot and the stream of one-shot Cues.
-- Owns the only path to the server (request), with a small per-remote cooldown. Holds no authority.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

type Payload = { [string]: any }

-- Client-side spam guard only. Matches the server's per-remote limit so the client never sends a request
-- the server would silently drop; the server still enforces its own limits.
local REQUEST_COOLDOWN = GameConfig.RequestCooldown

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
-- table so the HUD never indexes nil.
local function looksLikeSnapshot(value: any): boolean
	if typeof(value) ~= "table" then
		return false
	end
	local crane = value.crane
	return typeof(value.serverTime) == "number"
		and typeof(value.roundId) == "number"
		and typeof(value.phase) == "string"
		and typeof(value.objective) == "string"
		and typeof(value.participants) == "table"
		and typeof(value.pods) == "table"
		and typeof(value.pings) == "table"
		and typeof(crane) == "table"
		and typeof(crane.validTargets) == "table"
		and typeof(crane.plan) == "table"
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
	return math.max(0, deadline - Workspace:GetServerTimeNow())
end

-- Fires a client-to-server remote. Requests closer than REQUEST_COOLDOWN to the last one of the same
-- name are dropped here; the server still validates everything that gets through.
function ClientState.request(self: ClientState, name: string, ...: any)
	if not self._alive then
		return
	end
	if not CLIENT_TO_SERVER[name] then
		warn(string.format("[Tidelift] Unknown request %q", name))
		return
	end
	local remote = self._remotes[name]
	if remote == nil then
		return
	end
	local now = os.clock()
	local last = self._lastSent[name]
	if last ~= nil and now - last < REQUEST_COOLDOWN then
		return
	end
	self._lastSent[name] = now
	remote:FireServer(...)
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
