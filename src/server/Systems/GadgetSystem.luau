--!strict
-- BLACKLINE gadgets, server side. Owns cooldowns, placement, flight, scanning and breaching.
--   Recon Drone: rises from the player, cruises along their look direction (stopping before
--     walls), and every scanInterval marks enemies it can see within scanRadius. A marked character
--     gets attributes SpottedUntil (server time) and SpottedTeam, and clients outline it for that
--     team. Shots damage the drone through WeaponSystem's world-hit handlers.
--   Breaching Charge: raycast from the head to a wall within placeRange, mounted by its Mount
--     socket with its back to the wall. It arms for armSeconds, then breaches through the
--     Environment hook (destructible walls, glass, doors). It does no player damage.
-- Rigs come from RigBuilder (imported mesh or nothing): a gadget whose asset isn't imported yet
-- simply can't be used.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Validate = require(Shared.Util.Validate)
local Gadgets = require(Shared.Weapons.Gadgets)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local GadgetSystem = {}

GadgetSystem.DRONE_TAG = "BlacklineDrone"
GadgetSystem.CHARGE_TAG = "BlacklineCharge"

local folder: Folder
local active: { [Player]: { [string]: Model } } = {}
local eventCounts: { [Player]: { count: number, window: number } } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function aliveCharacter(player: Player): (Model?, BasePart?)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local head = if character then character:FindFirstChild("Head") else nil
	if character and humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
		return character, head
	end
	return nil, nil
end

local function ready(player: Player, def: Gadgets.Def): boolean
	local at = player:GetAttribute(Gadgets.readyAttribute(def.id))
	return typeof(at) ~= "number" or now() >= at
end

local function startCooldown(player: Player, def: Gadgets.Def)
	player:SetAttribute(Gadgets.readyAttribute(def.id), now() + def.cooldown)
end

local function clearActive(player: Player, id: string)
	local list = active[player]
	local model = if list then list[id] else nil
	if model then
		model:Destroy()
		list[id] = nil
	end
end

local function buildRig(def: Gadgets.Def): RigBuilder.Built?
	local _, template = RigBuilder.rigFor(def.asset)
	if template == nil then
		return nil -- the mesh hasn't been imported yet
	end
	local ok, built = pcall(RigBuilder.build, def.asset)
	if not ok then
		warn("[Blackline] gadget rig failed: " .. tostring(built))
		return nil
	end
	built.handle.Anchored = true
	return built
end

-- Everything an enemy of `team` is made of (players and bots), for scanning.
local function enemyCharacters(team: string): { Model }
	local out: { Model } = {}
	for _, other in Players:GetPlayers() do
		local character = other.Character
		if character and TeamUtil.teamOf(other) ~= team and TeamUtil.teamOf(other) ~= nil then
			table.insert(out, character)
		end
	end
	for _, npc in MapSystem.bots:GetChildren() do
		if npc:IsA("Model") and npc:GetAttribute("CrosswireTeam") ~= team then
			table.insert(out, npc)
		end
	end
	return out
end

local function scan(drone: Model, eye: Vector3, def: Gadgets.Def, team: string)
	local radius = def.scanRadius or 60
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local markUntil = now() + (def.markSeconds or 2)
	for _, character in enemyCharacters(team) do
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		local head = character:FindFirstChild("Head")
		if humanoid and humanoid.Health > 0 and head and head:IsA("BasePart") then
			local offset = head.Position - eye
			if offset.Magnitude <= radius and workspace:Raycast(eye, offset, params) == nil then
				character:SetAttribute("SpottedUntil", markUntil)
				character:SetAttribute("SpottedTeam", team)
			end
		end
	end
	drone:SetAttribute("LastScan", now())
end

local function deployDrone(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local built = buildRig(def)
	local team = TeamUtil.teamOf(player)
	if built == nil or team == nil then
		return false
	end
	local model = built.model
	model.Name = "ReconDrone"
	-- Shots should hit the drone: let its visible parts be queried.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and part ~= built.handle then
			part.CanQuery = true
		end
	end
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", team)
	model:SetAttribute("Health", def.health or 40)
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude > 0.05 then flat.Unit else Vector3.new(0, 0, -1)
	local start = CFrame.lookAt(head.Position + flat * 2.5 + Vector3.new(0, 0.5, 0), head.Position + flat * 10 + Vector3.new(0, 0.5, 0))
	model:PivotTo(start)
	model.Parent = folder
	CollectionService:AddTag(model, GadgetSystem.DRONE_TAG)
	active[player] = active[player] or {}
	clearActive(player, def.id)
	active[player][def.id] = model
	local endsAt = now() + (def.duration or 12)
	model:SetAttribute("EndsAt", endsAt)

	task.spawn(function()
		local params = MapSystem.geometryParams()
		params:AddToFilter(folder)
		local riseTo = start.Position.Y + (def.rise or 9)
		local position = start.Position
		local heading = flat
		local nextScan = now() + 0.6
		local dt = 1 / 20
		while model.Parent and now() < endsAt do
			local health = model:GetAttribute("Health")
			if typeof(health) == "number" and health <= 0 then
				break
			end
			local step: Vector3
			if position.Y < riseTo - 0.05 then
				step = Vector3.new(0, math.min(riseTo - position.Y, 7 * dt), 0)
			else
				local ahead = heading * (def.speed or 16) * dt
				-- Hover in place rather than fly into a wall.
				local blocked = workspace:Raycast(position, heading * 6, params)
				step = if blocked then Vector3.zero else ahead
			end
			position += step
			local bob = math.sin(os.clock() * 2.2) * 0.25
			model:PivotTo(CFrame.lookAt(position + Vector3.new(0, bob, 0), position + Vector3.new(0, bob, 0) + heading))
			if now() >= nextScan then
				nextScan = now() + (def.scanInterval or 1.5)
				local eye = built.sockets.CameraEye and built.sockets.CameraEye.WorldPosition or position
				scan(model, eye, def, team)
			end
			task.wait(dt)
		end
		if model.Parent then
			model:SetAttribute("Destroyed", now())
			task.wait(0.4)
			model:Destroy()
		end
	end)
	return true
end

local function placeCharge(player: Player, character: Model, head: BasePart, def: Gadgets.Def, look: Vector3): boolean
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local result = workspace:Raycast(head.Position, look * (def.placeRange or 8), params)
	if result == nil or math.abs(result.Normal.Y) > 0.55 then
		return false -- charges only mount on walls
	end
	local built = buildRig(def)
	if built == nil then
		return false
	end
	local model = built.model
	model.Name = "BreachingCharge"
	model:SetAttribute("OwnerId", player.UserId)
	model:SetAttribute("Team", TeamUtil.teamOf(player) or "")
	local mount = built.sockets.Mount
	local mountLocal = if mount then mount.Position else Vector3.zero
	-- The charge's back (+Z after import) faces into the wall, so its LookVector is the wall normal.
	local face = CFrame.lookAt(result.Position, result.Position + result.Normal, Vector3.yAxis)
	model:PivotTo(face * CFrame.new(-mountLocal))
	model.Parent = folder
	CollectionService:AddTag(model, GadgetSystem.CHARGE_TAG)
	local armedAt = now() + (def.armSeconds or 2.5)
	model:SetAttribute("ArmedAt", armedAt)
	active[player] = active[player] or {}
	clearActive(player, def.id)
	active[player][def.id] = model
	local target = result.Instance
	local hitPos = result.Position
	local normal = result.Normal
	task.delay(def.armSeconds or 2.5, function()
		if model.Parent == nil then
			return
		end
		model:SetAttribute("DetonatedAt", now())
		-- Breach everything destructible around the mount point.
		local hook = WeaponSystem.environmentHook()
		if hook then
			local overlap = OverlapParams.new()
			overlap.FilterType = Enum.RaycastFilterType.Exclude
			overlap.FilterDescendantsInstances = { folder }
			local hits = workspace:GetPartBoundsInRadius(hitPos, def.breachRadius or 5, overlap)
			local seen: { [BasePart]: boolean } = {}
			if target:IsA("BasePart") then
				seen[target] = true
				hook(target, def.breachDamage or 1000, hitPos, normal, player)
			end
			for _, part in hits do
				if not seen[part] then
					seen[part] = true
					hook(part, (def.breachDamage or 1000) * 0.5, hitPos, normal, player)
				end
			end
		end
		task.wait(0.6)
		model:Destroy()
	end)
	return true
end

local function onUse(player: Player, id: any, look: any)
	local counter = eventCounts[player]
	local t = os.clock()
	if counter == nil or t - counter.window > 1 then
		counter = { count = 0, window = t }
		eventCounts[player] = counter
	end
	counter.count += 1
	if counter.count > 6 or typeof(id) ~= "string" or not Validate.finiteVector3(look) then
		return
	end
	local def = Gadgets.get(id)
	if def == nil or table.find(Gadgets.Loadout, id) == nil then
		return
	end
	local direction = look :: Vector3
	if direction.Magnitude < 0.5 or direction.Magnitude > 1.5 then
		return
	end
	direction = direction.Unit
	local character, head = aliveCharacter(player)
	if not (character and head) then
		return
	end
	if not State.isCombatLive() and not RunService:IsStudio() then
		return -- outside live play only Studio tests may use gadgets
	end
	if not ready(player, def) then
		return
	end
	local ok = if id == "recon_drone"
		then deployDrone(player, character, head, def, direction)
		else placeCharge(player, character, head, def, direction)
	if ok then
		startCooldown(player, def)
	end
	Net.event("GadgetResult"):FireClient(player, id, ok)
end

-- Shots that hit a drone damage it instead of the environment.
local function droneHit(instance: Instance, amount: number): boolean
	local model = instance:FindFirstAncestorWhichIsA("Model")
	while model and not CollectionService:HasTag(model, GadgetSystem.DRONE_TAG) do
		model = model:FindFirstAncestorWhichIsA("Model")
	end
	if model == nil then
		return false
	end
	local health = model:GetAttribute("Health")
	if typeof(health) == "number" then
		model:SetAttribute("Health", health - amount)
	end
	return true
end

function GadgetSystem.init()
	folder = Instance.new("Folder")
	folder.Name = "BlacklineGadgets"
	folder.Parent = workspace
	Net.event("GadgetUse").OnServerEvent:Connect(onUse)
	WeaponSystem.addWorldHandler(function(instance: Instance, amount: number): boolean
		return droneHit(instance, amount)
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		clearActive(player, "breach_charge")
	end)
	Players.PlayerRemoving:Connect(function(player)
		local list = active[player]
		if list then
			for _, model in list do
				model:Destroy()
			end
		end
		active[player] = nil
		eventCounts[player] = nil
	end)
end

-- Match reset: remove every live gadget and clear cooldowns and marks.
function GadgetSystem.reset()
	for player, list in active do
		for _, model in list do
			model:Destroy()
		end
		active[player] = nil
	end
	for _, player in Players:GetPlayers() do
		for id in Gadgets.all() do
			player:SetAttribute(Gadgets.readyAttribute(id), nil)
		end
	end
end

return GadgetSystem
