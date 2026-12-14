--!strict
-- BLACKLINE vehicles, server side: the NIGHTSHIFT combat bike (docs/blackline/NIGHTSHIFT_BIKE_SPEC.md).
--   * Spawning: MatchSystem.setupArena -> populate(arena) puts one bike per team on a clear spot near
--     the team spawn. A wrecked bike comes back on its pad after respawnSeconds (same arena only).
--   * Riding: the bike's ProximityPrompt ("Ride", own team, empty bike) seats the rider (Seat:Sit).
--     BikeExit, death, leaving the match, a wreck or a match reset put them back on foot beside it.
--   * Movement: like the Recon Drone, the rider's client predicts and sends BikeControl(position,
--     yaw) ~20 Hz. The server spends a speed budget, takes the height from its own ground ray (kerbs
--     up to stepHeight), sweeps the hull against walls, keeps it in the map box, applies it, and
--     writes Correct + CorrectSeq when it had to clamp.
--   * Side gun pods: BikeFire(direction) inside gunConeDegrees of the bike's forward, alternating
--     muzzles, heat instead of a magazine (Heat attribute). Damage goes through WeaponSystem.damage.
--   * Ramming: each accepted move sweeps the path; enemies within ramRadius take
--     Vehicles.ramDamage(speed) (kill credit "nightshift_ram"), once per ramCooldown each.
--   * Rider armor: while riding, the character carries Armor / ArmorMax (WeaponSystem soaks damage
--     from Armor first) and wears the RiderArmor plates (Intact / Used / Depleted). What is left
--     carries over to the next ride in the same life, so hopping off and on never refills it.
--   * Durability: shots hit the hull (WeaponSystem world handler). At 0 Health the bike explodes:
--     the rider is thrown off and takes explodeRiderDamage.
-- Bike model attributes: Team, Health, MaxHealth, Heat, HeatMax, RiderId, Radius, HullHeight,
-- BoundsMin, BoundsMax, Correct, CorrectSeq, Destroyed.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local Validate = require(Shared.Util.Validate)
local Vehicles = require(Shared.Vehicles)
local BikeModel = require(Shared.Vehicles.BikeModel)
local RiderArmor = require(Shared.Vehicles.RiderArmor)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MapSystem = require(script.Parent.MapSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)

local VehicleSystem = {}

local DEF = Vehicles.Nightshift
local BUDGET_SECONDS = 0.4
local BUDGET_SLACK = 1.15
local SURFACE_GAP = 0.05

type Bike = {
	model: Model,
	team: string,
	pad: CFrame,
	epoch: number,
	rider: Player?,
	position: Vector3, -- ground point under the centre
	yaw: number,
	updatedAt: number,
	budget: number,
	speed: number, -- smoothed studs/s, for ramming
	correctSeq: number,
	controlCount: number,
	controlWindow: number,
	fireCount: number,
	fireWindow: number,
	heat: number,
	lastShot: number,
	muzzleIndex: number,
	ramHits: { [Model]: number },
	boundsMin: Vector3,
	boundsMax: Vector3,
	prompt: ProximityPrompt,
	dead: boolean,
}

local folder: Folder
local bikes: { [Model]: Bike } = {}
local riding: { [Player]: Bike } = {}
local armorLeft: { [Player]: number } = {}
local arenaEpoch = 0

local function now(): number
	return workspace:GetServerTimeNow()
end

local function aliveHumanoid(player: Player): (Model?, Humanoid?)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if character and humanoid and humanoid.Health > 0 then
		return character, humanoid
	end
	return nil, nil
end

local function inMatch(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

local function geometryParams(): RaycastParams
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		params:AddToFilter(gadgets)
	end
	params.RespectCanCollide = true
	return params
end

local function groundAt(pos: Vector3, fromHeight: number, params: RaycastParams): RaycastResult?
	return workspace:Raycast(Vector3.new(pos.X, fromHeight, pos.Z), Vector3.new(0, -80, 0), params)
end

-- Same sweep rule as the drone: stop short of the first surface, never cross one.
local function sweep(from: Vector3, path: Vector3, params: RaycastParams): Vector3?
	local length = path.Magnitude
	if length < 0.001 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, DEF.radius, path, params)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + DEF.radius + SURFACE_GAP), params)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - DEF.radius - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, params) then
		return nil
	end
	return to
end

local boxCache: { [Model]: { Vector3 } } = {}

local function arenaBox(): (Vector3, Vector3)
	local arena = ArenaSystem.active()
	if arena == nil then
		return Vector3.one * -2048, Vector3.one * 2048
	end
	local cached = boxCache[arena.model]
	if cached then
		return cached[1], cached[2]
	end
	local cf, size = arena.model:GetBoundingBox()
	local half = size / 2
	local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local c = cf:PointToWorldSpace(half * Vector3.new(sx, sy, sz))
				lo, hi = lo:Min(c), hi:Max(c)
			end
		end
	end
	boxCache[arena.model] = { lo, hi }
	return lo, hi
end

local function setHeat(bike: Bike, value: number)
	bike.heat = math.clamp(value, 0, DEF.heatMax)
	local shown = math.floor(bike.heat + 0.5)
	if bike.model:GetAttribute("Heat") ~= shown then
		bike.model:SetAttribute("Heat", shown)
	end
end

-- Armor ---------------------------------------------------------------------------------------------

local armorConnections: { [Player]: RBXScriptConnection } = {}

local function equipArmor(player: Player, character: Model)
	local amount = armorLeft[player] or DEF.riderArmor
	character:SetAttribute(Vehicles.ARMOR_MAX_ATTR, DEF.riderArmor)
	character:SetAttribute(Vehicles.ARMOR_ATTR, amount)
	RiderArmor.attach(character)
	RiderArmor.paint(character, Vehicles.armorState(amount, DEF.riderArmor))
	if armorConnections[player] then
		armorConnections[player]:Disconnect()
	end
	armorConnections[player] = character:GetAttributeChangedSignal(Vehicles.ARMOR_ATTR):Connect(function()
		local value = character:GetAttribute(Vehicles.ARMOR_ATTR)
		if typeof(value) == "number" then
			armorLeft[player] = value
			RiderArmor.paint(character, Vehicles.armorState(value, DEF.riderArmor))
		end
	end)
end

local function removeArmor(player: Player, character: Model?)
	if armorConnections[player] then
		armorConnections[player]:Disconnect()
		armorConnections[player] = nil
	end
	if character then
		local value = character:GetAttribute(Vehicles.ARMOR_ATTR)
		if typeof(value) == "number" then
			armorLeft[player] = value
		end
		character:SetAttribute(Vehicles.ARMOR_ATTR, nil)
		character:SetAttribute(Vehicles.ARMOR_MAX_ATTR, nil)
		RiderArmor.detach(character)
	end
end

-- Mount / dismount ---------------------------------------------------------------------------------

local function dismount(player: Player, reason: string)
	local bike = riding[player]
	if bike == nil then
		return
	end
	riding[player] = nil
	bike.rider = nil
	bike.speed = 0
	bike.model:SetAttribute("RiderId", nil)
	bike.prompt.Enabled = not bike.dead
	local seat = bike.model:FindFirstChild("Seat")
	local weldInstance = if seat then seat:FindFirstChild("SeatWeld") else nil
	if weldInstance then
		weldInstance:Destroy()
	end
	local character = player.Character
	removeArmor(player, character)
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid then
		humanoid.Sit = false
	end
	if character and reason ~= "died" then
		-- Step off to the left side, on the ground, facing the bike's way.
		local side = CFrame.new(bike.position) * CFrame.Angles(0, bike.yaw, 0) * CFrame.new(-2.6, 3.2, 0)
		character:PivotTo(side)
	end
end

local function mount(player: Player, bike: Bike)
	if bike.dead or bike.rider ~= nil or riding[player] ~= nil then
		return
	end
	local character, humanoid = aliveHumanoid(player)
	if not (character and humanoid) or not inMatch(player) then
		return
	end
	if TeamUtil.teamOf(player) ~= bike.team then
		return
	end
	local seat = bike.model:FindFirstChild("Seat")
	if not (seat and seat:IsA("Seat")) then
		return
	end
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) or (root.Position - bike.position).Magnitude > 14 then
		return
	end
	bike.rider = player
	riding[player] = bike
	bike.prompt.Enabled = false
	bike.updatedAt = now()
	bike.budget = 0
	bike.speed = 0
	bike.model:SetAttribute("RiderId", player.UserId)
	seat:Sit(humanoid)
	equipArmor(player, character)
	-- Jumping off the seat (or anything else that unseats the rider) ends the ride cleanly.
	local connection: RBXScriptConnection? = nil
	connection = seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		if seat.Occupant ~= humanoid then
			if connection then
				connection:Disconnect()
			end
			if riding[player] == bike then
				dismount(player, "unseated")
			end
		end
	end)
end

-- Bikes --------------------------------------------------------------------------------------------

local spawnBike: (team: string, pad: CFrame, epoch: number) -> ()

local function wreck(bike: Bike)
	if bike.dead then
		return
	end
	bike.dead = true
	bike.prompt.Enabled = false
	local pos = bike.position + Vector3.new(0, 1.5, 0)
	local rider = bike.rider
	if rider then
		dismount(rider, "wreck")
		local character = rider.Character
		if character then
			WeaponSystem.hazardDamage(character, DEF.explodeRiderDamage, "bike_explosion", pos)
		end
	end
	bike.model:SetAttribute("Destroyed", now())
	local blast = Instance.new("Explosion")
	blast.BlastPressure = 0
	blast.DestroyJointRadiusPercent = 0
	blast.BlastRadius = DEF.explodeRadius
	blast.ExplosionType = Enum.ExplosionType.NoCraters
	blast.Position = pos
	blast.Parent = folder
	for _, part in bike.model:GetDescendants() do
		if part:IsA("BasePart") and part.Name ~= "Root" then
			part.Color = part.Color:Lerp(Color3.new(0.05, 0.05, 0.05), 0.75)
			if part.Material == Enum.Material.Neon then
				part.Material = Enum.Material.SmoothPlastic
			end
		end
	end
	local team, pad, epoch = bike.team, bike.pad, bike.epoch
	task.delay(2.5, function()
		bikes[bike.model] = nil
		bike.model:Destroy()
	end)
	task.delay(DEF.respawnSeconds, function()
		if epoch == arenaEpoch then
			spawnBike(team, pad, epoch)
		end
	end)
end

local function bikeOf(instance: Instance): Bike?
	local model = instance:FindFirstAncestorWhichIsA("Model")
	while model do
		local bike = bikes[model]
		if bike then
			return bike
		end
		model = model:FindFirstAncestorWhichIsA("Model")
	end
	return nil
end

local function damageBike(bike: Bike, amount: number)
	if bike.dead then
		return
	end
	local health = bike.model:GetAttribute("Health")
	local value = (if typeof(health) == "number" then health else DEF.health) - amount
	bike.model:SetAttribute("Health", math.max(0, value))
	if value <= 0 then
		wreck(bike)
	end
end

spawnBike = function(team: string, pad: CFrame, epoch: number)
	local model = BikeModel.build(TeamUtil.color(team))
	model.Name = "Nightshift_" .. team
	local position = pad.Position
	local look = pad.LookVector
	local yaw = math.atan2(-look.X, -look.Z)
	model:PivotTo(CFrame.new(position) * CFrame.Angles(0, yaw, 0))
	local lo, hi = arenaBox()
	model:SetAttribute("Team", team)
	model:SetAttribute("Health", DEF.health)
	model:SetAttribute("MaxHealth", DEF.health)
	model:SetAttribute("Heat", DEF.heatMax)
	model:SetAttribute("HeatMax", DEF.heatMax)
	model:SetAttribute("Radius", DEF.radius)
	model:SetAttribute("HullHeight", DEF.hullHeight)
	model:SetAttribute("BoundsMin", lo)
	model:SetAttribute("BoundsMax", hi)
	local root = model.PrimaryPart :: BasePart
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "RidePrompt"
	prompt.ActionText = "Ride"
	prompt.ObjectText = DEF.displayName
	prompt.HoldDuration = 0.25
	prompt.MaxActivationDistance = 9
	prompt.RequiresLineOfSight = false
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.Parent = root
	local bike: Bike = {
		model = model,
		team = team,
		pad = pad,
		epoch = epoch,
		rider = nil,
		position = position,
		yaw = yaw,
		updatedAt = now(),
		budget = 0,
		speed = 0,
		correctSeq = 0,
		controlCount = 0,
		controlWindow = os.clock(),
		fireCount = 0,
		fireWindow = os.clock(),
		heat = DEF.heatMax,
		lastShot = 0,
		muzzleIndex = 0,
		ramHits = {},
		boundsMin = lo,
		boundsMax = hi,
		prompt = prompt,
		dead = false,
	}
	prompt.Triggered:Connect(function(player: Player)
		mount(player, bike)
	end)
	bikes[model] = bike
	model.Parent = folder
	CollectionService:AddTag(model, Vehicles.BIKE_TAG)
end

-- A clear spot for a bike near a team spawn: ground under it and nothing solid in its box.
local function findPad(spawn: CFrame, params: RaycastParams): CFrame?
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Exclude
	overlap.FilterDescendantsInstances = params.FilterDescendantsInstances
	overlap.RespectCanCollide = true
	local offsets = { Vector3.new(0, 0, -12), Vector3.new(9, 0, -9), Vector3.new(-9, 0, -9), Vector3.new(11, 0, 0), Vector3.new(-11, 0, 0), Vector3.new(0, 0, 11), Vector3.new(0, 0, -20) }
	local fallback: CFrame? = nil
	for _, offset in offsets do
		local spot = spawn:PointToWorldSpace(offset)
		local hit = groundAt(spot, spot.Y + 6, params)
		if hit and math.abs(hit.Position.Y - (spawn.Position.Y - 3.5)) < 8 then
			local flatLook = Vector3.new(spawn.LookVector.X, 0, spawn.LookVector.Z)
			flatLook = if flatLook.Magnitude > 0.01 then flatLook.Unit else Vector3.new(0, 0, -1)
			local pad = CFrame.lookAt(hit.Position, hit.Position + flatLook)
			fallback = fallback or pad
			local box = workspace:GetPartBoundsInBox(pad * CFrame.new(0, 2.4, 0), Vector3.new(3.2, 3.6, 9.4), overlap)
			if #box == 0 then
				return pad
			end
		end
	end
	return fallback
end

-- Control, fire, ram --------------------------------------------------------------------------------

local function ramCheck(bike: Bike, from: Vector3, to: Vector3)
	local rider = bike.rider
	if rider == nil then
		return
	end
	local damage = Vehicles.ramDamage(DEF, bike.speed)
	if damage <= 0 then
		return
	end
	local victims: { Model } = {}
	for _, c in MapSystem.combatants() do
		if c.model ~= rider.Character and (Config.Blaster.FriendlyFire or c.team ~= bike.team) then
			table.insert(victims, c.model)
		end
	end
	for _, dummy in MapSystem.dummies:GetChildren() do
		if dummy:IsA("Model") and (Config.Blaster.FriendlyFire or dummy:GetAttribute("CrosswireTeam") ~= bike.team) then
			table.insert(victims, dummy)
		end
	end
	local segment = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local t = os.clock()
	for _, victim in victims do
		local root = victim:FindFirstChild("HumanoidRootPart")
		local humanoid = victim:FindFirstChildOfClass("Humanoid")
		if root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 then
			local p = Vector3.new(root.Position.X - from.X, 0, root.Position.Z - from.Z)
			local along = if segment.Magnitude > 1e-3 then math.clamp(p:Dot(segment.Unit), 0, segment.Magnitude) else 0
			local closest = (if segment.Magnitude > 1e-3 then segment.Unit * along else Vector3.zero)
			local distance = (p - closest).Magnitude
			local dy = math.abs(root.Position.Y - (to.Y + 2.5))
			if distance <= DEF.ramRadius and dy <= 4 and t - (bike.ramHits[victim] or 0) >= DEF.ramCooldown then
				bike.ramHits[victim] = t
				WeaponSystem.damage(rider, victim, damage, "nightshift_ram", to + Vector3.new(0, 2, 0))
			end
		end
	end
end

local function onControl(player: Player, position: any, yaw: any)
	local bike = riding[player]
	if bike == nil or bike.dead then
		return
	end
	local t = os.clock()
	if t - bike.controlWindow > 1 then
		bike.controlWindow = t
		bike.controlCount = 0
	end
	bike.controlCount += 1
	if bike.controlCount > 45 then
		return
	end
	if not (Validate.finiteVector3(position) and Validate.finiteNumber(yaw)) then
		return
	end
	local reported = position :: Vector3
	local nowT = now()
	local dt = math.clamp(nowT - bike.updatedAt, 1 / 120, 1)
	bike.updatedAt = nowT
	bike.budget = math.min(DEF.maxSpeed * BUDGET_SECONDS, bike.budget + DEF.maxSpeed * BUDGET_SLACK * dt)
	local corrected = false
	local flat = Vector3.new(reported.X - bike.position.X, 0, reported.Z - bike.position.Z)
	if flat.Magnitude > bike.budget then
		flat = if flat.Magnitude > 1e-4 then flat.Unit * bike.budget else Vector3.zero
		corrected = true
	end
	local params = geometryParams()
	if bike.rider and bike.rider.Character then
		params:AddToFilter(bike.rider.Character)
	end
	-- Walls: sweep the hull sphere along the move.
	local hull = Vector3.new(0, DEF.hullHeight, 0)
	local swept = sweep(bike.position + hull, flat, params)
	local target: Vector3
	if swept == nil then
		target = bike.position
		corrected = true
	else
		target = Vector3.new(swept.X, bike.position.Y, swept.Z)
		if (Vector3.new(target.X, 0, target.Z) - Vector3.new(bike.position.X + flat.X, 0, bike.position.Z + flat.Z)).Magnitude > 1e-3 then
			corrected = true
		end
	end
	-- Height from our own ground ray: climb kerbs up to stepHeight, drop off any ledge.
	local ground = groundAt(target, bike.position.Y + DEF.stepHeight + 0.5, params)
	if ground == nil or ground.Position.Y - bike.position.Y > DEF.stepHeight + 0.3 then
		target = bike.position
		corrected = true
	else
		target = Vector3.new(target.X, ground.Position.Y, target.Z)
	end
	local boxed = Vector3.new(
		math.clamp(target.X, bike.boundsMin.X, math.max(bike.boundsMin.X, bike.boundsMax.X)),
		target.Y,
		math.clamp(target.Z, bike.boundsMin.Z, math.max(bike.boundsMin.Z, bike.boundsMax.Z))
	)
	if boxed ~= target then
		target = boxed
		corrected = true
	end
	local moved = Vector3.new(target.X - bike.position.X, 0, target.Z - bike.position.Z).Magnitude
	bike.budget = math.max(0, bike.budget - moved)
	bike.speed = bike.speed + (moved / dt - bike.speed) * 0.6
	local from = bike.position
	bike.position = target
	bike.yaw = yaw :: number
	bike.model:PivotTo(CFrame.new(target) * CFrame.Angles(0, bike.yaw, 0))
	ramCheck(bike, from, target)
	if corrected and (target - reported).Magnitude > 2 then
		bike.correctSeq += 1
		bike.model:SetAttribute("Correct", target)
		bike.model:SetAttribute("CorrectSeq", bike.correctSeq)
	end
end

local function shotParams(bike: Bike, rider: Player): RaycastParams
	local exclude: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, bike.model }
	if rider.Character then
		table.insert(exclude, rider.Character)
	end
	if not Config.Blaster.FriendlyFire then
		for _, other in Players:GetPlayers() do
			if other.Character and TeamUtil.teamOf(other) == bike.team then
				table.insert(exclude, other.Character)
			end
		end
		for _, npcFolder in { MapSystem.dummies, MapSystem.bots } do
			for _, npc in npcFolder:GetChildren() do
				if npc:GetAttribute("CrosswireTeam") == bike.team then
					table.insert(exclude, npc)
				end
			end
		end
		for model, other in bikes do
			if other.team == bike.team then
				table.insert(exclude, model)
			end
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

local function onFire(player: Player, direction: any)
	local bike = riding[player]
	if bike == nil or bike.dead then
		return
	end
	local t = os.clock()
	if t - bike.fireWindow > 1 then
		bike.fireWindow = t
		bike.fireCount = 0
	end
	bike.fireCount += 1
	if bike.fireCount > 20 or not Validate.finiteVector3(direction) then
		return
	end
	local dir = direction :: Vector3
	if dir.Magnitude < 0.5 or dir.Magnitude > 1.5 then
		return
	end
	dir = dir.Unit
	if aliveHumanoid(player) == nil or not inMatch(player) then
		return
	end
	-- Inside the pods' cone around the bike's forward.
	local forward = CFrame.Angles(0, bike.yaw, 0).LookVector
	if dir:Dot(forward) < math.cos(math.rad(DEF.gunConeDegrees)) then
		return
	end
	if bike.heat < 1 or t - bike.lastShot < (1 / DEF.gunRate) * 0.6 then -- slack for network bunching; heat still caps the total
		return
	end
	bike.lastShot = t
	setHeat(bike, bike.heat - 1)
	bike.muzzleIndex = 1 - bike.muzzleIndex
	local podName = if bike.muzzleIndex == 0 then "Pod_L" else "Pod_R"
	local pod = bike.model:FindFirstChild(podName, true)
	local muzzle = if pod then pod:FindFirstChild("Muzzle") else nil
	local origin = if muzzle and muzzle:IsA("Attachment") then muzzle.WorldPosition else bike.position + Vector3.new(0, 2, 0)
	local params = shotParams(bike, player)
	local result: RaycastResult? = nil
	for _ = 1, 4 do
		result = workspace:Raycast(origin, dir * DEF.gunRange, params)
		local model = if result then TeamUtil.resolveCharacter(result.Instance) else nil
		local humanoid = if model then model:FindFirstChildOfClass("Humanoid") else nil
		if model and humanoid and humanoid.Health <= 0 then
			params:AddToFilter(model)
		else
			break
		end
	end
	local hitPos = if result then result.Position else origin + dir * DEF.gunRange
	if result then
		local character = TeamUtil.resolveCharacter(result.Instance)
		if character then
			local damage = DEF.gunDamage * (if result.Instance.Name == "Head" then DEF.gunHeadMultiplier else 1)
			WeaponSystem.damage(player, character, damage, "nightshift_gun", origin)
		else
			local other = bikeOf(result.Instance)
			if other then
				damageBike(other, DEF.gunDamage)
				Net.event("HitConfirm"):FireClient(player, "Hit")
			else
				local hook = WeaponSystem.environmentHook()
				if hook and result.Instance:IsA("BasePart") then
					hook(result.Instance, DEF.gunDamage, result.Position, result.Normal, player)
				end
			end
		end
	end
	local fx = Net.unreliable("ShotFx")
	for _, other in Players:GetPlayers() do
		if other ~= player then
			fx:FireClient(other, bike.model, origin, hitPos, bike.team, "nightshift_gun")
		end
	end
end

-- Public --------------------------------------------------------------------------------------------

function VehicleSystem.reset()
	arenaEpoch += 1
	for player in riding do
		dismount(player, "reset")
	end
	table.clear(riding)
	for model in bikes do
		model:Destroy()
	end
	table.clear(bikes)
	table.clear(armorLeft)
end

function VehicleSystem.populate(_arena: any)
	VehicleSystem.reset()
	if _arena.id ~= "Breakwater" and Config.Vehicles and Config.Vehicles.SpawnOnMaps == false then
		return -- bikes are off the current maps (Config.Vehicles)
	end
	local params = geometryParams()
	for _, team in { "Teal", "Amber" } do
		local spawns = ArenaSystem.spawnPoints(team :: any)
		local spawn = spawns[1]
		if spawn then
			local pad = findPad(spawn, params)
			if pad then
				spawnBike(team, pad, arenaEpoch)
			end
			task.wait() -- spread the work across frames
		end
	end
end

-- Dev: seat the player on their team's bike (spawning one in front of them if none is free).
-- `fresh` ("/cwbike here"): always spawn a new bike under the player, facing the most open direction.
function VehicleSystem.devRide(player: Player, fresh: boolean?): string
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if not (root and root:IsA("BasePart")) then
		return "no character"
	end
	if riding[player] then
		dismount(player, "exit")
		return "dismounted"
	end
	local team = TeamUtil.teamOf(player) or "Teal"
	local chosen: Bike? = nil
	if not fresh then
		for _, bike in bikes do
			if bike.team == team and bike.rider == nil and not bike.dead then
				chosen = bike
				break
			end
		end
	end
	if chosen == nil then
		local params = geometryParams()
		params:AddToFilter(character :: Model)
		local hit = groundAt(root.Position, root.Position.Y + 2, params)
		local base = if hit then hit.Position else root.Position - Vector3.new(0, 3, 0)
		local flat = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z).Unit
		if fresh then
			local best = -1
			for i = 0, 15 do
				local a = i * math.pi / 8
				local dir = Vector3.new(math.sin(a), 0, math.cos(a))
				local cast = workspace:Spherecast(base + Vector3.new(0, DEF.hullHeight, 0), DEF.radius, dir * 60, params)
				local clear = if cast then cast.Distance else 60
				if clear > best then
					best, flat = clear, dir
				end
			end
		end
		spawnBike(team, CFrame.lookAt(base, base + flat), arenaEpoch)
		for _, bike in bikes do
			if bike.team == team and bike.rider == nil and not bike.dead then
				chosen = bike
			end
		end
	end
	if chosen == nil then
		return "could not place a bike"
	end
	local bike = chosen :: Bike
	root.CFrame = CFrame.new(bike.position + Vector3.new(0, 3, 0))
	mount(player, bike)
	return if riding[player] then "riding " .. bike.model.Name else "mount refused (team / match / alive?)"
end

function VehicleSystem.isRiding(player: Player): boolean
	return riding[player] ~= nil
end

function VehicleSystem.init()
	folder = Instance.new("Folder")
	folder.Name = "BlacklineVehicles"
	folder.Parent = workspace
	Net.unreliable("BikeControl").OnServerEvent:Connect(onControl)
	Net.event("BikeFire").OnServerEvent:Connect(onFire)
	Net.event("BikeExit").OnServerEvent:Connect(function(player: Player)
		dismount(player, "exit")
	end)
	-- Player guns, melee and explosions that hit the hull damage the bike.
	WeaponSystem.addWorldHandler(function(instance: Instance, amount: number): boolean
		local bike = bikeOf(instance)
		if bike == nil then
			return false
		end
		damageBike(bike, amount)
		return true
	end)
	TeamSystem.CharacterDied:Connect(function(player: Player)
		dismount(player, "died")
	end)
	ReviveSystem.Downed:Connect(function(player: Player)
		dismount(player, "downed")
	end)
	local function watch(player: Player)
		player.CharacterAdded:Connect(function()
			armorLeft[player] = nil -- a new life gets fresh rider armor
		end)
		player:GetAttributeChangedSignal("FlowState"):Connect(function()
			if player:GetAttribute("FlowState") ~= "InMatch" then
				dismount(player, "left")
			end
		end)
	end
	Players.PlayerAdded:Connect(watch)
	for _, player in Players:GetPlayers() do
		watch(player)
	end
	Players.PlayerRemoving:Connect(function(player)
		dismount(player, "left")
		armorLeft[player] = nil
	end)
	-- Heat recovery.
	RunService.Heartbeat:Connect(function(dt: number)
		local t = os.clock()
		for _, bike in bikes do
			if bike.heat < DEF.heatMax and t - bike.lastShot >= DEF.heatDelay then
				setHeat(bike, bike.heat + DEF.heatRegen * dt)
			end
		end
	end)
end

return VehicleSystem
