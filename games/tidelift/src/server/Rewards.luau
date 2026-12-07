--!strict
-- Rewards: turns a finished run's RunReport into bolt grants for the participants still in the server.
-- Owns the bolt formula, the run key and the per-run earnings cache. Never touches DataStores.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))

local PlayerData = require(script.Parent.PlayerData)

type Payload = { [string]: any }

-- Only the Broadcaster method this module calls.
type BroadcasterLike = {
	cueTo: (self: any, player: Player, name: RoundTypes.CueName, payload: Payload?) -> (),
}

type RewardsDeps = {
	playerData: PlayerData.PlayerData,
	broadcaster: any,
}

type RewardsFields = {
	_playerData: PlayerData.PlayerData,
	_broadcaster: BroadcasterLike,
	_earnings: { [string]: { RoundTypes.BoltEarning } }, -- runKey -> earnings of a run already granted
	_order: { string }, -- cached run keys, oldest first
}

-- Earnings kept for repeat calls. Older run keys stay deduped by each profile's grantedRuns (same bound).
local CACHE_RUNS = GameConfig.Save.GrantedRunsMax

local LABELS: { [string]: string } = {}
for _, paint in GameConfig.Paints do
	LABELS[paint.id] = paint.label
end

local Rewards = {}
Rewards.__index = Rewards

export type Rewards = typeof(setmetatable({} :: RewardsFields, Rewards))

local function cloneEarnings(list: { RoundTypes.BoltEarning }): { RoundTypes.BoltEarning }
	local out: { RoundTypes.BoltEarning } = {}
	for _, earning in list do
		table.insert(out, table.clone(earning))
	end
	return out
end

-- Pure. delivered * BoltsPerPod, plus BoltsAllPodsBonus when every pod was delivered.
function Rewards.boltsFor(delivered: number, total: number): number
	local podTotal = if total == total and total > 0 then math.floor(total) else 0
	local count = if delivered == delivered then math.clamp(math.floor(delivered), 0, podTotal) else 0
	local bolts = count * GameConfig.BoltsPerPod
	if podTotal > 0 and count >= podTotal then
		bolts += GameConfig.BoltsAllPodsBonus
	end
	return bolts
end

-- Pure. Unique across servers (sessionId is game.JobId or a per-server GUID) and runs.
function Rewards.runKey(sessionId: string, roundId: number): string
	return sessionId .. ":" .. tostring(roundId)
end

-- Synchronous, never yields (RoundService.finish calls it inside pcall). A repeat call for the same run key
-- returns the cached earnings and changes nothing.
function Rewards.grantRun(self: Rewards, report: RoundTypes.RunReport): { RoundTypes.BoltEarning }
	local runKey = Rewards.runKey(self._playerData:getSessionId(), report.roundId)
	local cached = self._earnings[runKey]
	if cached then
		return cloneEarnings(cached)
	end

	local total = math.max(0, report.total)
	local delivered = math.clamp(report.delivered, 0, total)
	local bolts = Rewards.boltsFor(delivered, total)
	local rescued = report.result == "Rescued"
	local earnings: { RoundTypes.BoltEarning } = {}
	for _, userId in report.participants do
		local player = Players:GetPlayerByUserId(userId)
		if not player or player.Parent ~= Players then
			continue -- left before the run ended: not paid
		end
		local result = self._playerData:grantRun(player, {
			runKey = runKey,
			roundId = report.roundId,
			bolts = bolts,
			pods = delivered,
			rescued = rescued,
		})
		if not result then
			continue -- no session, or the session is releasing
		end
		table.insert(earnings, {
			userId = userId,
			name = player.DisplayName,
			bolts = bolts,
			total = result.bolts,
			saveState = result.saveState,
		})
		if result.applied then
			if bolts > 0 then
				self._broadcaster:cueTo(player, "BoltsEarned", {
					roundId = report.roundId,
					bolts = bolts,
					total = result.bolts,
				})
			end
			for _, paintId in result.unlocked do
				self._broadcaster:cueTo(player, "Unlocked", { paintId = paintId, label = LABELS[paintId] or paintId })
			end
		end
	end
	table.sort(earnings, function(a: RoundTypes.BoltEarning, b: RoundTypes.BoltEarning): boolean
		return a.userId < b.userId
	end)

	self._earnings[runKey] = earnings
	table.insert(self._order, runKey)
	while #self._order > CACHE_RUNS do
		local oldest = table.remove(self._order, 1)
		if oldest then
			self._earnings[oldest] = nil
		end
	end
	return cloneEarnings(earnings)
end

function Rewards.getEarnings(self: Rewards, runKey: string): { RoundTypes.BoltEarning }?
	local cached = self._earnings[runKey]
	return if cached then cloneEarnings(cached) else nil
end

function Rewards.new(deps: RewardsDeps): Rewards
	return setmetatable(
		{
			_playerData = deps.playerData,
			_broadcaster = deps.broadcaster,
			_earnings = {},
			_order = {},
		} :: RewardsFields,
		Rewards
	)
end

return Rewards
