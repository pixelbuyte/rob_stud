--!strict
-- PingService: server-owned partner pings from the spotter-post prompts, one active ping per player.
-- Shows the posts the current layout uses, validates and expires pings, reports who called a target (credits).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))

local Broadcaster = require(script.Parent.Broadcaster)
local MapBuilder = require(script.Parent.MapBuilder)
local PodService = require(script.Parent.PodService)

type MapHandles = MapBuilder.MapHandles
type Caster = Broadcaster.Broadcaster
type Pods = PodService.PodService

-- Structural copy of RoundService.RoundAccess from GAME.md. RoundService is not required here because
-- it requires this module for its attach() type; requiring it back would create a require cycle.
type RoundAccess = {
	getPhase: () -> RoundTypes.Phase,
	getRoundId: () -> number,
	isParticipant: (player: Player) -> boolean,
	credit: (player: Player, key: RoundTypes.CreditKey) -> (),
}

type PingDeps = {
	map: MapHandles,
	broadcaster: Caster,
	round: RoundAccess,
	pods: Pods,
}

type PingRecord = {
	userId: number,
	name: string,
	targetId: string,
	expiresAt: number, -- server time
	token: number, -- unique per accepted ping; the expiry callback only clears its own ping
}

type PingFields = {
	_map: MapHandles,
	_broadcaster: Caster,
	_round: RoundAccess,
	_pods: Pods,
	_posts: { [string]: { string } }, -- ping prompt id -> candidate target ids (MapSpec.PingPromptTargets)
	_pings: { [Player]: PingRecord },
	_lastPingAt: { [Player]: number }, -- os.clock() of the player's last accepted ping
	_lastTriggerAt: { [Player]: number }, -- os.clock() of the player's last trigger (accepted or denied)
	_called: { [string]: { [Player]: boolean } }, -- targetId -> players who pinged it this run
	_nextToken: number,
	_connections: { RBXScriptConnection },
}

local PingService = {}
PingService.__index = PingService

export type PingService = typeof(setmetatable({} :: PingFields, PingService))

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

function PingService._track(self: PingService, connection: RBXScriptConnection)
	table.insert(self._connections, connection)
end

function PingService._deny(self: PingService, player: Player, reason: string)
	self._broadcaster:cueTo(player, "Denied", { reason = reason })
end

-- True if `targetId` can be marked right now: a pickup holding a hookable pod, or an empty drop pad.
function PingService._markable(self: PingService, targetId: string): boolean
	local target = self._map.targets[targetId]
	if not target then
		return false
	end
	if target.kind == "Pickup" then
		local pod = self._pods:getPodAt(targetId)
		return pod ~= nil and self._pods:isHookable(pod.id)
	end
	for _, podId in MapSpec.PodIds do
		local pod = self._pods:getPod(podId)
		if pod and pod.state == "Delivered" and pod.targetId == targetId then
			return false
		end
	end
	return true
end

function PingService._inRange(self: PingService, root: BasePart, promptId: string): boolean
	local anchor = self._map.promptAnchors[promptId]
	local prompt = self._map.prompts[promptId]
	if not anchor or not prompt then
		return false
	end
	return (root.Position - anchor.Position).Magnitude <= prompt.MaxActivationDistance + GameConfig.RangeSlack
end

-- Spotter-post prompt. No yield between the checks and writing the ping.
function PingService._onPingTriggered(self: PingService, player: Player, promptId: string)
	-- Per-player request throttle before any deny, like every other request handler.
	local now = os.clock()
	local lastTrigger = self._lastTriggerAt[player]
	if lastTrigger ~= nil and now - lastTrigger < GameConfig.RequestCooldown then
		return
	end
	self._lastTriggerAt[player] = now
	local prompt = self._map.prompts[promptId]
	local candidates = self._posts[promptId]
	if not prompt or not prompt.Enabled or not candidates then
		return -- a hidden post (not used by this layout)
	end
	if self._round.getPhase() ~= "Running" then
		self:_deny(player, "Start the rescue first")
		return
	end
	if not self._round.isParticipant(player) then
		self:_deny(player, "Wait for the next run")
		return
	end
	local root = aliveRoot(player)
	if not root then
		return
	end
	if not self:_inRange(root, promptId) then
		self:_deny(player, "Move closer to the post")
		return
	end
	local clock = os.clock()
	local last = self._lastPingAt[player]
	if last ~= nil and clock - last < GameConfig.PingCooldown then
		return
	end
	local targetId: string? = nil
	for _, candidate in candidates do
		if self:_markable(candidate) then
			targetId = candidate
			break
		end
	end
	if targetId == nil then
		self:_deny(player, "Nothing to mark here")
		return
	end
	self._lastPingAt[player] = clock
	local callers = self._called[targetId]
	if callers == nil then
		callers = {}
		self._called[targetId] = callers
	end
	callers[player] = true

	self._nextToken += 1
	local token = self._nextToken
	local roundId = self._round.getRoundId()
	local name = player.DisplayName
	-- Writing the key replaces this player's previous ping: one active ping per player.
	self._pings[player] = {
		userId = player.UserId,
		name = name,
		targetId = targetId,
		expiresAt = Workspace:GetServerTimeNow() + GameConfig.PingSeconds,
		token = token,
	}
	self._broadcaster:cue("Ping", { name = name, targetId = targetId })
	self._broadcaster:markDirty()

	task.delay(GameConfig.PingSeconds, function()
		if self._round.getRoundId() ~= roundId then
			return -- a new run already cleared every ping
		end
		local current = self._pings[player]
		if current == nil or current.token ~= token then
			return -- replaced, reset or the player left
		end
		self._pings[player] = nil
		self._broadcaster:markDirty()
	end)
end

function PingService._onPlayerRemoving(self: PingService, player: Player)
	local had = self._pings[player] ~= nil
	self._pings[player] = nil
	self._lastPingAt[player] = nil
	self._lastTriggerAt[player] = nil
	for _, callers in self._called do
		callers[player] = nil
	end
	if had then
		self._broadcaster:markDirty()
	end
end

-- Public API ----------------------------------------------------------------------------------------

-- Shows the posts this layout uses: a post with a candidate that is one of the layout's pickups or a drop
-- pad is shown (prompt on, block visible and solid); any other post is hidden (prompt off, block gone).
function PingService.refreshPosts(self: PingService, layout: MapSpec.LayoutSpec)
	local layoutPickups: { [string]: boolean } = {}
	for _, targetId in layout.starts do
		layoutPickups[targetId] = true
	end
	for promptId, candidates in self._posts do
		local shown = false
		for _, targetId in candidates do
			local target = self._map.targets[targetId]
			if layoutPickups[targetId] or (target ~= nil and target.kind == "Drop") then
				shown = true
				break
			end
		end
		local prompt = self._map.prompts[promptId]
		if prompt then
			prompt.Enabled = shown
		end
		local anchor = self._map.promptAnchors[promptId]
		if anchor then
			anchor.Transparency = if shown then 0 else 1
			anchor.CanCollide = shown
			anchor.CanQuery = shown
			anchor.CanTouch = shown
		end
	end
end

-- Clears every ping (new run, run end). Pending expiry callbacks find no matching token and do nothing.
function PingService.reset(self: PingService)
	table.clear(self._pings)
	table.clear(self._called)
	self._broadcaster:markDirty()
end

-- Unexpired pings, sorted by userId so the snapshot order is stable.
function PingService.getSnapshot(self: PingService): { RoundTypes.PingSnapshot }
	local now = Workspace:GetServerTimeNow()
	local list: { RoundTypes.PingSnapshot } = {}
	for _, record in self._pings do
		if record.expiresAt > now then
			table.insert(list, {
				userId = record.userId,
				name = record.name,
				targetId = record.targetId,
				expiresAt = record.expiresAt,
			})
		end
	end
	table.sort(list, function(a: RoundTypes.PingSnapshot, b: RoundTypes.PingSnapshot): boolean
		return a.userId < b.userId
	end)
	return list
end

-- Players (still in the game) with an unexpired ping on `targetId`.
function PingService.activeOn(self: PingService, targetId: string): { Player }
	local now = Workspace:GetServerTimeNow()
	local list: { Player } = {}
	for player, record in self._pings do
		if record.targetId == targetId and record.expiresAt > now and player.Parent == Players then
			table.insert(list, player)
		end
	end
	return list
end

-- Players (still in the game) who pinged `targetId` at any time since the last reset (this run).
-- Credits use this instead of activeOn: a 5 s ping usually expires before a 5 s drop commits.
function PingService.calledOn(self: PingService, targetId: string): { Player }
	local list: { Player } = {}
	local callers = self._called[targetId]
	if callers then
		for player in callers do
			if player.Parent == Players then
				table.insert(list, player)
			end
		end
	end
	return list
end

-- Server shutdown or tests only: drops every connection and ping.
function PingService.destroy(self: PingService)
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	table.clear(self._pings)
	table.clear(self._lastPingAt)
	table.clear(self._lastTriggerAt)
	table.clear(self._called)
end

function PingService.new(deps: PingDeps): PingService
	local map = deps.map
	local self = setmetatable(
		{
			_map = map,
			_broadcaster = deps.broadcaster,
			_round = deps.round,
			_pods = deps.pods,
			_posts = {},
			_pings = {},
			_lastPingAt = {},
			_lastTriggerAt = {},
			_called = {},
			_nextToken = 0,
			_connections = {},
		} :: PingFields,
		PingService
	)

	-- Ping prompts are the MapSpec.Prompts entries listed in MapSpec.PingPromptTargets.
	for _, spec in MapSpec.Prompts do
		local listed = MapSpec.PingPromptTargets[spec.id]
		if listed == nil then
			continue
		end
		local promptId = spec.id
		local prompt = map.prompts[promptId]
		if not prompt then
			warn(string.format("[PingService] map has no %s prompt", promptId))
			continue
		end
		local candidates: { string } = {}
		for _, targetId in listed do
			if map.targets[targetId] == nil then
				warn(string.format("[PingService] prompt %s marks unknown target %s", promptId, targetId))
			else
				table.insert(candidates, targetId)
			end
		end
		if #candidates == 0 then
			continue
		end
		self._posts[promptId] = candidates
		self:_track(prompt.Triggered:Connect(function(player: Player)
			self:_onPingTriggered(player, promptId)
		end))
	end

	self:_track(Players.PlayerRemoving:Connect(function(player: Player)
		self:_onPlayerRemoving(player)
	end))
	return self
end

return PingService
