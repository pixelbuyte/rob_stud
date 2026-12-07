--!strict
-- SafetyService: puts players who stay in the (tide-following) water back on the safe dock; applies WalkSpeed.
-- Owns the per-player in-water timers; the only things it changes are WalkSpeed and LoadCharacterAsync.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))

local MapBuilder = require(script.Parent.MapBuilder)
local TideService = require(script.Parent.TideService)

type MapHandles = MapBuilder.MapHandles
type Tide = TideService.TideService

type SafetyDeps = {
	map: MapHandles,
	tide: Tide,
}

type SafetyFields = {
	_map: MapHandles,
	_tide: Tide,
	_groundParams: RaycastParams,
	_inWater: { [Player]: number }, -- seconds spent in the water since the player last stood on dry ground
	_reloading: { [Player]: boolean }, -- a LoadCharacterAsync call is in flight
	_connections: { RBXScriptConnection },
	_playerConnections: { [Player]: { RBXScriptConnection } },
	_alive: boolean,
}

-- How long to wait for a new character's Humanoid.
local HUMANOID_WAIT_SECONDS = 10
-- R6 rigs stand on 2-stud legs and report HipHeight 0; R15 HipHeight already measures root bottom to feet.
local R6_LEG_HEIGHT = 2
-- Server-side ground probe below the feet. Humanoid.FloorMaterial is computed by the character's owner
-- and may read Air on the server, so a short downward ray finds the floor (and its height) instead.
local GROUND_PROBE_DEPTH = 1
local GROUND_PROBE_LIFT = 0.5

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

-- The player's HumanoidRootPart and Humanoid if the character exists and is alive. Never yields.
local function aliveParts(player: Player): (BasePart?, Humanoid?)
	local character = player.Character
	if not character then
		return nil, nil
	end
	local humanoid = findHumanoid(character)
	if not humanoid or humanoid.Health <= 0 then
		return nil, nil
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root :: BasePart, humanoid
	end
	return nil, nil
end

-- World Y of the character's feet (GAME.md "In the water").
local function feetY(root: BasePart, humanoid: Humanoid): number
	local hip = humanoid.HipHeight
	if humanoid.RigType == Enum.HumanoidRigType.R6 then
		hip = R6_LEG_HEIGHT
	end
	return root.Position.Y - hip - root.Size.Y / 2
end

function SafetyService._track(self: SafetyService, connection: RBXScriptConnection)
	table.insert(self._connections, connection)
end

-- Respawns the player at the dock spawn. LoadCharacterAsync yields, so it runs on its own thread.
function SafetyService._reload(self: SafetyService, player: Player)
	self._reloading[player] = true
	task.spawn(function()
		local ok, err = pcall(function()
			player:LoadCharacterAsync()
		end)
		if not ok then
			warn("[SafetyService] LoadCharacterAsync failed: " .. tostring(err))
		end
		self._reloading[player] = nil
	end)
end

-- Standing on dry ground. The short ray below the feet decides whenever it hits: the floor it finds must be
-- out of the water. FloorMaterial (no height) is the fallback only when the ray misses, e.g. on a ledge.
function SafetyService._grounded(
	self: SafetyService,
	root: BasePart,
	humanoid: Humanoid,
	feet: number,
	waterY: number
): boolean
	local character = humanoid.Parent
	if character then
		self._groundParams.FilterDescendantsInstances = { character }
	end
	local origin = Vector3.new(root.Position.X, feet + GROUND_PROBE_LIFT, root.Position.Z)
	local hit =
		Workspace:Raycast(origin, Vector3.new(0, -(GROUND_PROBE_LIFT + GROUND_PROBE_DEPTH), 0), self._groundParams)
	if hit then
		-- A floor under the current water line is never dry ground, whatever FloorMaterial says.
		return hit.Position.Y >= waterY - GameConfig.Tide.ResetDepth
	end
	return humanoid.FloorMaterial ~= Enum.Material.Air
end

-- One pass of the water check. `dt` is the time since the previous pass.
-- In the water: feet more than Tide.ResetDepth below the current surface, or the root below FallResetY.
-- The timer starts in the water and then keeps running, airborne included (hopping on a flooded deck
-- never pauses it), until the player stands on a dry floor. Applies in every phase.
function SafetyService._step(self: SafetyService, dt: number)
	local waterY = self._tide:waterYAt(Workspace:GetServerTimeNow())
	for _, player in Players:GetPlayers() do
		local root, humanoid = aliveParts(player)
		if not root or not humanoid or self._reloading[player] then
			self._inWater[player] = nil
			continue
		end
		local feet = feetY(root, humanoid)
		local wet = feet < waterY - GameConfig.Tide.ResetDepth or root.Position.Y < GameConfig.FallResetY
		local seconds = self._inWater[player]
		-- Out of the water but not yet on a dry floor (mid-hop, or falling back in) still counts.
		local counting = wet or (seconds ~= nil and not self:_grounded(root, humanoid, feet, waterY))
		if counting then
			local total = (seconds or 0) + dt
			if total >= GameConfig.FallResetSeconds then
				self._inWater[player] = nil
				self:_reload(player)
			else
				self._inWater[player] = total
			end
		elseif seconds ~= nil then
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
	local groundParams = RaycastParams.new()
	groundParams.FilterType = Enum.RaycastFilterType.Exclude
	groundParams.IgnoreWater = true
	local self = setmetatable(
		{
			_map = deps.map,
			_tide = deps.tide,
			_groundParams = groundParams,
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

	-- Water loop. Lives as long as the service; exits when destroy() clears _alive.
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
				warn("[SafetyService] water check failed: " .. tostring(err))
			end
		end
	end)
	return self
end

return SafetyService
