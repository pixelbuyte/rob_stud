--!strict
-- PodService: server-owned rescue pod records and the Ground -> Hooked -> Delivered lifecycle.
-- Moves the server pod model to its socket or under the hook and fires Delivered once per pod per round.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RigPose = require(Shared:WaitForChild("RigPose"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local MapBuilder = require(script.Parent.MapBuilder)

type MapHandles = MapBuilder.MapHandles

export type PodRecord = {
	id: string,
	state: RoundTypes.PodState,
	targetId: string, -- socket it rests on: pickup while Ground/Hooked, drop once Delivered
	pickupTargetId: string, -- last valid pickup socket (where a cancelled carry returns it)
	model: Model,
}

-- Only the Broadcaster method this module calls (the Broadcaster module is written separately).
type BroadcasterLike = {
	markDirty: (self: any) -> (),
}

type PodServiceFields = {
	Delivered: Signal.Signal<string, string, number>, -- (podId, dropTargetId, byUserId)
	_map: MapHandles,
	_broadcaster: BroadcasterLike,
	_records: { PodRecord },
	_byId: { [string]: PodRecord },
	_startTargets: { [string]: string }, -- podId -> socket the pod starts each round on
	_deliveredRound: { [string]: number }, -- podId -> roundId it was delivered in
	_roundId: number,
}

local PodService = {}
PodService.__index = PodService

export type PodService = typeof(setmetatable({} :: PodServiceFields, PodService))

-- Moves the server model so its pivot (bottom centre) sits on the record's current socket.
function PodService._placeResting(self: PodService, record: PodRecord)
	local target = self._map.targets[record.targetId]
	if not target then
		warn(string.format("[PodService] pod %s rests on unknown target %s", record.id, record.targetId))
		return
	end
	record.model:PivotTo(RigPose.restingPodPivot(target.socket))
end

-- Every pod back to Ground on its start socket; remembers the round so stale commits fail.
function PodService.reset(self: PodService, roundId: number)
	self._roundId = roundId
	table.clear(self._deliveredRound)
	for _, record in self._records do
		local startTarget = self._startTargets[record.id]
		record.state = "Ground"
		record.pickupTargetId = startTarget
		record.targetId = startTarget
		self:_placeResting(record)
	end
	self._broadcaster:markDirty()
end

-- The Ground pod resting on that pickup target, if any.
function PodService.getPodAt(self: PodService, targetId: string): PodRecord?
	for _, record in self._records do
		if record.state == "Ground" and record.targetId == targetId then
			return record
		end
	end
	return nil
end

function PodService.getHookedPod(self: PodService): PodRecord?
	for _, record in self._records do
		if record.state == "Hooked" then
			return record
		end
	end
	return nil
end

-- Ground -> Hooked. Check and write happen in one block with no yield.
function PodService.tryHook(self: PodService, podId: string, roundId: number): boolean
	if roundId ~= self._roundId then
		return false
	end
	local record = self._byId[podId]
	if not record or record.state ~= "Ground" then
		return false
	end
	record.state = "Hooked"
	record.pickupTargetId = record.targetId
	self._broadcaster:markDirty()
	return true
end

-- Hooked -> Delivered, at most once per pod per round. Check and write happen in one block with no yield.
function PodService.tryDeliver(
	self: PodService,
	podId: string,
	dropTargetId: string,
	roundId: number,
	byUserId: number
): boolean
	if roundId ~= self._roundId then
		return false
	end
	local record = self._byId[podId]
	if not record or record.state ~= "Hooked" then
		return false
	end
	if self._deliveredRound[podId] == roundId then
		return false
	end
	local target = self._map.targets[dropTargetId]
	if not target or target.kind ~= "Drop" then
		return false
	end
	for _, other in self._records do
		if other.state == "Delivered" and other.targetId == dropTargetId then
			return false -- one pod per drop socket
		end
	end

	record.state = "Delivered"
	record.targetId = dropTargetId
	self._deliveredRound[podId] = roundId
	record.model:PivotTo(RigPose.restingPodPivot(target.socket))
	self._broadcaster:markDirty()
	self.Delivered:Fire(podId, dropTargetId, byUserId)
	return true
end

-- Hooked -> Ground back on the pickup socket it was lifted from (cancelled carry, crane reset).
function PodService.returnToSocket(self: PodService, podId: string)
	local record = self._byId[podId]
	if not record or record.state ~= "Hooked" then
		return
	end
	record.state = "Ground"
	record.targetId = record.pickupTargetId
	self:_placeResting(record)
	self._broadcaster:markDirty()
end

-- Snaps the server model under the hook. Only a Hooked pod follows the hook.
function PodService.setCarriedPose(self: PodService, podId: string, hookPoint: Vector3)
	local record = self._byId[podId]
	if not record or record.state ~= "Hooked" then
		return
	end
	record.model:PivotTo(RigPose.carriedPodPivot(hookPoint))
	self._broadcaster:markDirty()
end

function PodService.deliveredCount(self: PodService): number
	local count = 0
	for _, record in self._records do
		if record.state == "Delivered" then
			count += 1
		end
	end
	return count
end

function PodService.total(self: PodService): number
	return #self._records
end

function PodService.getSnapshot(self: PodService): { RoundTypes.PodSnapshot }
	local list: { RoundTypes.PodSnapshot } = {}
	for _, record in self._records do
		table.insert(list, {
			id = record.id,
			state = record.state,
			targetId = record.targetId,
		})
	end
	return list
end

-- Server shutdown or tests only: drops every Delivered listener.
function PodService.destroy(self: PodService)
	self.Delivered:DisconnectAll()
end

function PodService.new(deps: { map: MapHandles, broadcaster: any }): PodService
	local map = deps.map
	local self = setmetatable(
		{
			Delivered = Signal.new(),
			_map = map,
			_broadcaster = deps.broadcaster,
			_records = {},
			_byId = {},
			_startTargets = {},
			_deliveredRound = {},
			_roundId = 0,
		} :: PodServiceFields,
		PodService
	)

	-- Milestone 1 has one pod (MapSpec.Pod) and one model (map.pod).
	local spec = MapSpec.Pod
	local record: PodRecord = {
		id = spec.id,
		state = "Ground",
		targetId = spec.startTarget,
		pickupTargetId = spec.startTarget,
		model = map.pod,
	}
	table.insert(self._records, record)
	self._byId[record.id] = record
	self._startTargets[record.id] = spec.startTarget
	self:_placeResting(record)
	return self
end

return PodService
