--!strict
-- TideService: server authority for the water level: tide stage, rise timing and the stage warnings.
-- Owns only the level; RoundService wires Warning / StageStarted to pods, gates, cues and snapshots.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))

local Tide = GameConfig.Tide

type TideFields = {
	Warning: Signal.Signal<number, number>, -- (stage, stageStartsAt) WarningSeconds before a stage
	StageStarted: Signal.Signal<number, number>, -- (stage, waterY) after the new level is recorded
	_stage: number, -- 0 = base water; 1..#Tide.Stages = flood stages started this run
	_fromY: number,
	_toY: number,
	_riseStartedAt: number, -- server time
	_riseSeconds: number,
	_running: boolean, -- a run's stages are scheduled
	_startedAt: number?, -- server time the current run started (nil outside a run)
	_roundId: number, -- the run the scheduled callbacks belong to
	_token: number, -- bumped by every startRun / stopRun / reset; stale callbacks compare it
	_warnedStage: number, -- highest stage whose warning has fired this run
	_threads: { thread },
}

local TideService = {}
TideService.__index = TideService

export type TideService = typeof(setmetatable({} :: TideFields, TideService))

-- Cancels pending warnings and stages. Skips the running thread (a callback that led here).
function TideService._cancelThreads(self: TideService)
	local running = coroutine.running()
	for _, thread in self._threads do
		if thread ~= running and coroutine.status(thread) == "suspended" then
			task.cancel(thread)
		end
	end
	table.clear(self._threads)
end

-- Starts a linear change from the level at `now` to `toY` over `seconds` (0 if already there).
function TideService._moveTo(self: TideService, now: number, toY: number, seconds: number)
	local fromY = self:waterYAt(now)
	self._fromY = fromY
	self._toY = toY
	self._riseStartedAt = now
	self._riseSeconds = if math.abs(fromY - toY) < 1e-6 then 0 else seconds
end

function TideService._schedule(self: TideService, at: number, fn: () -> ())
	local delay = math.max(0, at - Workspace:GetServerTimeNow())
	table.insert(self._threads, task.delay(delay, fn))
end

-- Public API ----------------------------------------------------------------------------------------

-- The RoundTypes.TideSnapshot formula: the surface Y at server time `t`.
function TideService.waterYAt(self: TideService, t: number): number
	local riseStartedAt = self._riseStartedAt
	local riseSeconds = self._riseSeconds
	if t <= riseStartedAt or riseSeconds <= 0 then
		return if t <= riseStartedAt then self._fromY else self._toY
	elseif t >= riseStartedAt + riseSeconds then
		return self._toY
	end
	return self._fromY + (self._toY - self._fromY) * (t - riseStartedAt) / riseSeconds
end

-- Stage 0 is the base level; stages past the last one clamp to the highest.
function TideService.stageWaterY(_self: TideService, stage: number): number
	if stage <= 0 or #Tide.Stages == 0 then
		return Tide.BaseWaterY
	end
	return Tide.Stages[math.min(stage, #Tide.Stages)].waterY
end

function TideService.getStage(self: TideService): number
	return self._stage
end

-- Stage 0, drain from the current level to BaseWaterY, then schedule each stage and its warning.
-- Every callback checks it still belongs to `roundId` and to this startRun (token).
function TideService.startRun(self: TideService, roundId: number, startedAt: number)
	self:_cancelThreads()
	self._token += 1
	local token = self._token
	self._roundId = roundId
	self._stage = 0
	self._warnedStage = 0
	self._running = true
	self._startedAt = startedAt
	self:_moveTo(startedAt, Tide.BaseWaterY, Tide.DrainSeconds)

	local function current(): boolean
		return self._token == token and self._roundId == roundId and self._running
	end

	for index, stage in Tide.Stages do
		local stageAt = startedAt + stage.atSeconds
		local warnAt = stageAt - Tide.WarningSeconds
		if Tide.WarningSeconds > 0 then
			self:_schedule(warnAt, function()
				if not current() or self._stage >= index then
					return
				end
				self._warnedStage = math.max(self._warnedStage, index)
				self.Warning:Fire(index, stageAt)
			end)
		end
		self:_schedule(stageAt, function()
			if not current() or self._stage >= index then
				return
			end
			self._stage = index
			self._warnedStage = math.max(self._warnedStage, index)
			self:_moveTo(Workspace:GetServerTimeNow(), stage.waterY, Tide.RiseSeconds)
			self.StageStarted:Fire(index, stage.waterY)
		end)
	end
end

-- Run over: cancels pending warnings and stages. The level (and any rise in progress) stays.
function TideService.stopRun(self: TideService)
	self:_cancelThreads()
	self._token += 1
	self._running = false
	self._startedAt = nil
end

-- Dock: stage 0, drain to BaseWaterY, nothing scheduled.
function TideService.reset(self: TideService, now: number)
	self:_cancelThreads()
	self._token += 1
	self._running = false
	self._startedAt = nil
	self._stage = 0
	self._warnedStage = 0
	self:_moveTo(now, Tide.BaseWaterY, Tide.DrainSeconds)
end

function TideService.getSnapshot(self: TideService, now: number): RoundTypes.TideSnapshot
	local stageCount = #Tide.Stages
	local nextStageAt: number? = nil
	local nextWaterY: number? = nil
	local nextFloods: string? = nil
	local warning = false
	local startedAt = self._startedAt
	if self._running and startedAt ~= nil and self._stage < stageCount then
		local nextStage = Tide.Stages[self._stage + 1]
		local at = startedAt + nextStage.atSeconds
		nextStageAt = at
		nextWaterY = nextStage.waterY
		nextFloods = nextStage.floods
		-- The fired warning also counts, so a snapshot built a hair before warnAt still says so.
		warning = self._warnedStage > self._stage or now >= at - Tide.WarningSeconds
	end
	return {
		stage = self._stage,
		stageCount = stageCount,
		fromY = self._fromY,
		toY = self._toY,
		riseStartedAt = self._riseStartedAt,
		riseSeconds = self._riseSeconds,
		nextStageAt = nextStageAt,
		nextWaterY = nextWaterY,
		nextFloods = nextFloods,
		warning = warning,
	}
end

-- Server shutdown or tests only.
function TideService.destroy(self: TideService)
	self:stopRun()
	self.Warning:DisconnectAll()
	self.StageStarted:DisconnectAll()
end

function TideService.new(): TideService
	local now = Workspace:GetServerTimeNow()
	return setmetatable(
		{
			Warning = Signal.new(),
			StageStarted = Signal.new(),
			_stage = 0,
			_fromY = Tide.BaseWaterY,
			_toY = Tide.BaseWaterY,
			_riseStartedAt = now,
			_riseSeconds = 0,
			_running = false,
			_startedAt = nil,
			_roundId = 0,
			_token = 0,
			_warnedStage = 0,
			_threads = {},
		} :: TideFields,
		TideService
	)
end

return TideService
