--!strict
-- SafetyService: puts players who fall into the water back on the safe dock and applies WalkSpeed.
-- Owns the per-player in-water timers; the only things it changes are WalkSpeed and LoadCharacter.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local MapBuilder = require(script.Parent.MapBuilder)

type MapHandles = MapBuilder.MapHandles

type SafetyDeps = {
	map: MapHandles,
}

type SafetyFields = {
	_map: MapHandles,
	_inWater: { [Player]: number }, -- seconds spent continuously below GameConfig.FallResetY
	_reloading: { [Player]: boolean }, -- a LoadCharacter call is in flight
	_connections: { RBXScriptConnection },
	_playerConnections: { [Player]: { RBXScriptConnection } },
	_alive: boolean,
}

-- How long to wait for a new character's Humanoid.
local HUMANOID_WAIT_SECONDS = 10

local SafetyService = {}
SafetyService.__index = SafetyService

export type SafetyService = typeof(setmetatable({} :: SafetyFields, SafetyService))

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

function SafetyService._track(self: SafetyService, connection: RBXScriptConnection)
	table.insert(self._connections, connection)
end

-- Respawns the player at the dock spawn. LoadCharacter can yield, so it runs on its own thread.
function SafetyService._reload(self: SafetyService, player: Player)
	self._reloading[player] = true
	task.spawn(function()
		local ok, err = pcall(function()
			player:LoadCharacter()
		end)
		if not ok then
			warn("[SafetyService] LoadCharacter failed: " .. tostring(err))
		end
		self._reloading[player] = nil
	end)
end

-- One pass of the fall check. `dt` is the time since the previous pass.
function SafetyService._step(self: SafetyService, dt: number)
	for _, player in Players:GetPlayers() do
		local root = aliveRoot(player)
		if root and root.Position.Y < GameConfig.FallResetY and not self._reloading[player] then
			local seconds = (self._inWater[player] or 0) + dt
			if seconds >= GameConfig.FallResetSeconds then
				self._inWater[player] = nil
				self:_reload(player)
			else
				self._inWater[player] = seconds
			end
		else
			self._inWater[player] = nil
		end
	end
end

function SafetyService._onCharacterAdded(self: SafetyService, player: Player, character: Model)
	self._inWater[player] = nil
	local humanoid = findHumanoid(character)
	if not humanoid then
		local waited = character:WaitForChild("Humanoid", HUMANOID_WAIT_SECONDS)
		if waited and waited:IsA("Humanoid") then
			humanoid = waited :: Humanoid
		end
	end
	-- WaitForChild may have yielded: the player may have left or respawned meanwhile.
	if not humanoid or self._playerConnections[player] == nil or player.Character ~= character then
		return
	end
	humanoid.WalkSpeed = GameConfig.WalkSpeed
end

function SafetyService._watchPlayer(self: SafetyService, player: Player)
	if self._playerConnections[player] then
		return
	end
	local list: { RBXScriptConnection } = {}
	self._playerConnections[player] = list
	table.insert(
		list,
		player.CharacterAdded:Connect(function(character: Model)
			self:_onCharacterAdded(player, character)
		end)
	)
	local character = player.Character
	if character then
		-- _onCharacterAdded may wait for the Humanoid, so it never runs on the caller's thread.
		task.spawn(self._onCharacterAdded, self, player, character)
	end
end

function SafetyService._onPlayerRemoving(self: SafetyService, player: Player)
	local list = self._playerConnections[player]
	if list then
		for _, connection in list do
			connection:Disconnect()
		end
	end
	self._playerConnections[player] = nil
	self._inWater[player] = nil
	self._reloading[player] = nil
end

-- Server shutdown or tests only: stops the loop and drops every connection.
function SafetyService.destroy(self: SafetyService)
	self._alive = false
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
	table.clear(self._inWater)
	table.clear(self._reloading)
end

function SafetyService.new(deps: SafetyDeps): SafetyService
	local self = setmetatable(
		{
			_map = deps.map,
			_inWater = {},
			_reloading = {},
			_connections = {},
			_playerConnections = {},
			_alive = true,
		} :: SafetyFields,
		SafetyService
	)

	self:_track(Players.PlayerAdded:Connect(function(player: Player)
		self:_watchPlayer(player)
	end))
	self:_track(Players.PlayerRemoving:Connect(function(player: Player)
		self:_onPlayerRemoving(player)
	end))
	for _, player in Players:GetPlayers() do
		self:_watchPlayer(player)
	end

	-- Fall loop. Lives as long as the service; exits when destroy() clears _alive.
	task.spawn(function()
		while self._alive do
			local dt = task.wait(GameConfig.FallCheckInterval)
			if not self._alive then
				break
			end
			local ok, err = pcall(function()
				self:_step(dt)
			end)
			if not ok then
				warn("[SafetyService] fall check failed: " .. tostring(err))
			end
		end
	end)
	return self
end

return SafetyService
