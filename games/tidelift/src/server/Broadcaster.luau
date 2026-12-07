--!strict
-- Broadcaster: the server's only outbound path: coalesced Snapshot broadcasts and one-shot Cue events.
-- Snapshots come from one builder function; a builder error is warned and never stops the server.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local Net = require(Shared:WaitForChild("Net"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))

type Payload = { [string]: any }
type Builder = () -> RoundTypes.Snapshot

type BroadcasterFields = {
	_snapshotRemote: RemoteEvent,
	_cueRemote: RemoteEvent,
	_builder: Builder?,
	_dirty: boolean, -- state changed since the last broadcast
	_flushQueued: boolean, -- a deferred flush is already waiting
	_building: boolean, -- inside the builder (the builder must not yield or mark dirty)
}

local Broadcaster = {}
Broadcaster.__index = Broadcaster

export type Broadcaster = typeof(setmetatable({} :: BroadcasterFields, Broadcaster))

-- Runs the builder in pcall. Returns nil (after a warning) when there is no builder or it errors.
function Broadcaster._build(self: Broadcaster): RoundTypes.Snapshot?
	local builder = self._builder
	if not builder then
		return nil
	end
	self._building = true
	local ok, result = pcall(builder)
	self._building = false
	if not ok then
		warn("[Broadcaster] snapshot builder failed: " .. tostring(result))
		return nil
	end
	return result
end

-- Deferred flush: one FireAllClients for every markDirty since the previous flush.
function Broadcaster._flush(self: Broadcaster)
	self._flushQueued = false
	if not self._dirty then
		return
	end
	self._dirty = false
	local snapshot = self:_build()
	if snapshot then
		self._snapshotRemote:FireAllClients(snapshot)
	end
end

function Broadcaster.setBuilder(self: Broadcaster, fn: Builder)
	self._builder = fn
end

-- Coalesced: any number of calls in one resumption cycle produce a single deferred broadcast.
function Broadcaster.markDirty(self: Broadcaster)
	if self._building then
		return -- the snapshot being built already reads the current state
	end
	self._dirty = true
	if self._flushQueued then
		return
	end
	self._flushQueued = true
	task.defer(function()
		self:_flush()
	end)
end

-- Immediate full snapshot to one player (late join, respawn, RequestSnapshot).
function Broadcaster.sendTo(self: Broadcaster, player: Player)
	if player.Parent ~= Players then
		return
	end
	local snapshot = self:_build()
	if snapshot then
		self._snapshotRemote:FireClient(player, snapshot)
	end
end

function Broadcaster.cue(self: Broadcaster, name: RoundTypes.CueName, payload: Payload?)
	self._cueRemote:FireAllClients(name, payload)
end

function Broadcaster.cueTo(self: Broadcaster, player: Player, name: RoundTypes.CueName, payload: Payload?)
	if player.Parent ~= Players then
		return
	end
	self._cueRemote:FireClient(player, name, payload)
end

function Broadcaster.new(remotes: Net.Remotes): Broadcaster
	local snapshotRemote = remotes["Snapshot"]
	local cueRemote = remotes["Cue"]
	assert(snapshotRemote and cueRemote, "[Broadcaster] Snapshot / Cue remotes missing")
	return setmetatable(
		{
			_snapshotRemote = snapshotRemote,
			_cueRemote = cueRemote,
			_builder = nil,
			_dirty = false,
			_flushQueued = false,
			_building = false,
		} :: BroadcasterFields,
		Broadcaster
	)
end

return Broadcaster
