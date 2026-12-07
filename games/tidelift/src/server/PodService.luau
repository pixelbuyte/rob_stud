--!strict
-- PodService: server-owned rescue pod records and the Ground -> Hooked -> Delivered lifecycle, per pod.
-- Places pods for each run's layout, floods Ground pods the tide covers and fires Delivered once per pod per run.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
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
	pickupTargetId: string, -- this run's start socket; a released or returned pod goes back here
	model: Model,
	flooded: boolean, -- Ground only: the tide covered its latch point; it cannot be hooked this run
	floodStage: number?, -- first tide stage whose water reaches this pod's latch point (nil = never)
}

-- Only the Broadcaster method this module calls.
type BroadcasterLike = {
	markDirty: (self: any) -> (),
}

type PodServiceFields = {
	Delivered: Signal.Signal<string, string, number>, -- (podId, dropTargetId, byUserId)
	Flooded: Signal.Signal<string, string>, -- (podId, pickupTargetId)
	_map: MapHandles,
	_broadcaster: BroadcasterLike,
	_records: { PodRecord }, -- MapSpec.PodIds order
	_byId: { [string]: PodRecord },
	_layout: MapSpec.LayoutSpec,
	_deliveredRound: { [string]: number }, -- podId -> roundId it was delivered in
	_deliveryOrder: { string }, -- pod ids in delivery order this run
	_waterY: number, -- last water level applied (BaseWaterY after reset)
	_roundId: number,
}

-- Float slack for "latch point at or below the water".
local LEVEL_EPSILON = 1e-4

local PodService = {}
PodService.__index = PodService

export type PodService = typeof(setmetatable({} :: PodServiceFields, PodService))

-- Hook latch height for a pod resting on `targetId` (socket Y + PodHeight), or nil for an unknown target.
function PodService._latchY(self: PodService, targetId: string): number?
	local target = self._map.targets[targetId]
	if not target then
		return nil
	end
	return target.socket.Y + GameConfig.PodHeight
end

-- First tide stage whose level reaches the latch point of a pod on `targetId`, or nil if none does.
function PodService._floodStageFor(self: PodService, targetId: string): number?
	local latchY = self:_latchY(targetId)
	if latchY == nil then
		return nil
	end
	for index, stage in GameConfig.Tide.Stages do
		if stage.waterY + LEVEL_EPSILON >= latchY then
			return index
		end
	end
	return nil
end

-- True if water at `waterY` covers the latch point of a pod resting on `targetId`.
function PodService._coveredAt(self: PodService, targetId: string, waterY: number): boolean
	local latchY = self:_latchY(targetId)
	return latchY ~= nil and latchY <= waterY + LEVEL_EPSILON
end

-- Moves the server model so its pivot (bottom centre) sits on the record's current socket.
function PodService._placeResting(self: PodService, record: PodRecord)
	local target = self._map.targets[record.targetId]
	if not target then
		warn(string.format("[PodService] pod %s rests on unknown target %s", record.id, record.targetId))
		return
	end
	record.model:PivotTo(RigPose.restingPodPivot(target.socket))
end

-- Puts every record Ground on `layout`'s sockets with no flood and no delivery. No markDirty.
function PodService._place(self: PodService, layout: MapSpec.LayoutSpec)
	self._layout = layout
	table.clear(self._deliveredRound)
	table.clear(self._deliveryOrder)
	self._waterY = GameConfig.Tide.BaseWaterY
	for _, record in self._records do
		local startTarget = layout.starts[record.id]
		if startTarget == nil then
			-- MapBuilder rejects layouts that miss a pod; keep the pod where it was rather than erroring.
			warn(string.format("[PodService] layout %s has no start for %s", layout.id, record.id))
			startTarget = record.pickupTargetId
		end
		record.state = "Ground"
		record.pickupTargetId = startTarget
		record.targetId = startTarget
		record.flooded = false
		record.floodStage = self:_floodStageFor(startTarget)
		self:_placeResting(record)
	end
end

-- Public API ----------------------------------------------------------------------------------------

-- Every pod Ground on `layout`'s start socket, unflooded; remembers the round so stale commits fail.
function PodService.reset(self: PodService, roundId: number, layout: MapSpec.LayoutSpec)
	self._roundId = roundId
	self:_place(layout)
	self._broadcaster:markDirty()
end

function PodService.getLayout(self: PodService): MapSpec.LayoutSpec
	return self._layout
end

function PodService.getPod(self: PodService, podId: string): PodRecord?
	return self._byId[podId]
end

-- The Ground pod resting on that pickup target (flooded or not), if any.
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

-- Ground and not flooded.
function PodService.isHookable(self: PodService, podId: string): boolean
	local record = self._byId[podId]
	return record ~= nil and record.state == "Ground" and not record.flooded
end

-- Ground -> Hooked: current round, Ground, not flooded, and no other pod on the hook. One block, no yield.
function PodService.tryHook(self: PodService, podId: string, roundId: number): boolean
	if roundId ~= self._roundId then
		return false
	end
	local record = self._byId[podId]
	if not record or record.state ~= "Ground" or record.flooded then
		return false
	end
	if self:getHookedPod() ~= nil then
		return false
	end
	record.state = "Hooked"
	self._broadcaster:markDirty()
	return true
end

-- Hooked -> Delivered, at most once per pod per round, one pod per drop pad. One block, no yield.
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
	record.flooded = false
	self._deliveredRound[podId] = roundId
	table.insert(self._deliveryOrder, podId)
	record.model:PivotTo(RigPose.restingPodPivot(target.socket))
	self._broadcaster:markDirty()
	self.Delivered:Fire(podId, dropTargetId, byUserId)
	return true
end

-- Hooked -> Ground back on its own pickup socket (cancelled carry, crane reset, round end). A socket the
-- stored water level already covers floods the pod.
function PodService.returnToSocket(self: PodService, podId: string)
	local record = self._byId[podId]
	if not record or record.state ~= "Hooked" then
		return
	end
	record.state = "Ground"
	record.targetId = record.pickupTargetId
	self:_placeResting(record)
	local flooded = not record.flooded and self:_coveredAt(record.targetId, self._waterY)
	if flooded then
		record.flooded = true
	end
	self._broadcaster:markDirty()
	if flooded then
		self.Flooded:Fire(record.id, record.targetId)
	end
end

-- Stores the level and floods every Ground pod whose latch point it covers. Returns the newly flooded ids.
function PodService.applyWater(self: PodService, waterY: number): { string }
	self._waterY = waterY
	local newlyFlooded: { string } = {}
	for _, record in self._records do
		if record.state == "Ground" and not record.flooded and self:_coveredAt(record.targetId, waterY) then
			record.flooded = true
			table.insert(newlyFlooded, record.id)
		end
	end
	if #newlyFlooded > 0 then
		self._broadcaster:markDirty()
		for _, podId in newlyFlooded do
			local record = self._byId[podId]
			self.Flooded:Fire(podId, record.targetId)
		end
	end
	return newlyFlooded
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
	return #self._deliveryOrder
end

function PodService.total(self: PodService): number
	return #self._records
end

-- Ground pods that are not flooded.
function PodService.hookableCount(self: PodService): number
	local count = 0
	for _, record in self._records do
		if record.state == "Ground" and not record.flooded then
			count += 1
		end
	end
	return count
end

-- Pod ids in delivery order this run.
function PodService.deliveredIds(self: PodService): { string }
	return table.clone(self._deliveryOrder)
end

function PodService.getSnapshot(self: PodService): { RoundTypes.PodSnapshot }
	local list: { RoundTypes.PodSnapshot } = {}
	for _, record in self._records do
		table.insert(list, {
			id = record.id,
			state = record.state,
			targetId = record.targetId,
			pickupTargetId = record.pickupTargetId,
			flooded = record.flooded,
			floodStage = record.floodStage,
		})
	end
	return list
end

-- Server shutdown or tests only: drops every listener.
function PodService.destroy(self: PodService)
	self.Delivered:DisconnectAll()
	self.Flooded:DisconnectAll()
end

function PodService.new(deps: { map: MapHandles, broadcaster: any }): PodService
	local map = deps.map
	local firstLayout = MapSpec.Layouts[1]
	local self = setmetatable(
		{
			Delivered = Signal.new(),
			Flooded = Signal.new(),
			_map = map,
			_broadcaster = deps.broadcaster,
			_records = {},
			_byId = {},
			_layout = firstLayout,
			_deliveredRound = {},
			_deliveryOrder = {},
			_waterY = GameConfig.Tide.BaseWaterY,
			_roundId = 0,
		} :: PodServiceFields,
		PodService
	)

	if GameConfig.PodsPerRun ~= #MapSpec.PodIds then
		warn(
			string.format(
				"[PodService] GameConfig.PodsPerRun is %d but MapSpec.PodIds has %d; using PodIds",
				GameConfig.PodsPerRun,
				#MapSpec.PodIds
			)
		)
	end

	for _, podId in MapSpec.PodIds do
		local model = map.pods[podId]
		if not model then
			error(string.format("[PodService] map has no model for %s", podId))
		end
		local startTarget = firstLayout.starts[podId]
		local record: PodRecord = {
			id = podId,
			state = "Ground",
			targetId = startTarget,
			pickupTargetId = startTarget,
			model = model,
			flooded = false,
			floodStage = nil,
		}
		table.insert(self._records, record)
		self._byId[podId] = record
	end
	self:_place(firstLayout)
	return self
end

return PodService
