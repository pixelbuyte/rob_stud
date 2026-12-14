--!strict
-- TrapPlantSystem: the three deployable trap plants (Claw Cage, Cinder Pod, Bell Snare).
-- Tuning: src/shared/TrapPlants.luau. Design + test steps: docs/blackline/TRAP_PLANTS.md.
--
-- The server owns everything: Credits purchases (validated price, op id, stack cap), the inventory
-- (DataService `trapPlants`, mirrored as Player attributes TrapCount_<id>), placement checks, every
-- trigger, hold, burst, slow, reveal, plant HP and cleanup. Clients only draw.
--
-- Remotes (Net):
--   TrapPlantBuy(opId, itemId, shownPrice, priceVersion)   client -> server, Credits only
--   TrapPlantDeploy(itemId, look: Vector3?)                 client -> server, plant in front of you
--   TrapPlantHelp()                                         client -> server, held player calls for help
--   TrapPlantFx(kind, model?, a?, b?)                       server -> clients: Mark / Burst / Ring / Snap / Break / Help / Free
--   FlowNotice kinds: TrapPlantBought, TrapPlantBuyError, TrapPlantPriceChanged, TrapPlantPlanted,
--   TrapPlantDeployError, TrapPlantCaught, TrapPlantHelp
--
-- Who is affected: living opponents of the plant's team only. Never the owner, teammates,
-- ForceField (spawn shield) players, Downed / already held players, riders or spectators.
-- Held victims get the character attribute BellvineHeld (WeaponSystem, MeleeAbilitySystem and
-- GadgetSystem already refuse fire / swings / powers / gadgets for it) plus PlantHeld, and the
-- Player attributes PlantHeldUntil / PlantHeldBy (the HELD banner). BellvineHeldUntil is never set,
-- so BellvineController's own HUD stays out of it.

local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Validate = require(Shared.Util.Validate)
local TrapPlants = require(Shared.TrapPlants)
local ArenaSystem = require(script.Parent.ArenaSystem)
local DataService = require(script.Parent.DataService)
local MapSystem = require(script.Parent.MapSystem)
local ReviveSystem = require(script.Parent.ReviveSystem)
local SessionSystem = require(script.Parent.SessionSystem)
local StatusSystem = require(script.Parent.StatusSystem)
local TeamSystem = require(script.Parent.TeamSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local A = TrapPlants.Attr
local CL = TrapPlants.Claw
local CI = TrapPlants.Cinder
local BE = TrapPlants.Bell
local GA = TrapPlants.Gardener

local TrapPlantSystem = {}

type Boost = { radius: number, cinderDamage: number, bellSlowSeconds: number }

type Hold = {
	victim: Model,
	player: Player?,
	root: BasePart,
	humanoid: Humanoid,
	wasAnchored: boolean,
	pin: CFrame,
	endsAt: number,
	team: string,
	name: string,
	conns: { RBXScriptConnection },
}

type Plant = {
	id: number,
	kind: TrapPlants.Kind,
	item: TrapPlants.Item,
	team: string,
	owner: Player?,
	ownerId: number,
	model: Model,
	root: BasePart,
	hp: number,
	maxHp: number,
	state: string,
	endsAt: number,
	dev: boolean,
	nextGround: number,
	boost: Boost,
	hold: Hold?,
	charges: number,
	rearmAt: number,
	removed: boolean,
}

type Patch = { centres: { Vector3 }, untilAt: number, nextTick: number, owner: Player?, team: string, boost: Boost }

local NO_BOOST: Boost = { radius = 1, cinderDamage = 1, bellSlowSeconds = BE.SlowSeconds }
local UP = Vector3.new(0, 1, 0)

local folder: Folder = nil :: any
local plants: { [number]: Plant } = {}
local holds: { [Model]: Plant } = {} -- held victim -> the cage holding them
local immuneUntil: { [Model]: number } = {}
local patches: { Patch } = {}
local idSeq = 0
local devLive = false
local firingTeam: string? = nil -- set while the gardener makes a bot shoot a plant

local lastBuy: { [Player]: number } = {}
local lastDeploy: { [Player]: number } = {}
local lastHelp: { [Player]: number } = {}
local holdBegan: { [Player]: { prompt: ProximityPrompt, at: number } } = {}
local botLastShot: { [Model]: number } = {}

local function now(): number
	return workspace:GetServerTimeNow()
end

local function notice(player: Player, kind: string, text: string)
	Net.event("FlowNotice"):FireClient(player, kind, text)
end

local function fx(kind: string, model: Instance?, a: any?, b: any?)
	Net.event("TrapPlantFx"):FireAllClients(kind, model, a, b)
end

local function arenaBoost(): Boost
	local id = State.get("ArenaId")
	if typeof(id) == "string" then
		local b = TrapPlants.ArenaBoost[id]
		if b then
			return b
		end
	end
	return NO_BOOST
end

local function isLive(plant: Plant?): boolean
	if devLive or (plant ~= nil and plant.dev) then
		return true
	end
	return State.isCombatLive()
end

-- Raycast params for placement and line of sight: map geometry only (no characters, bots, plants).
local function geoParams(ignoreWater: boolean): RaycastParams
	local params = MapSystem.geometryParams()
	params:AddToFilter(folder)
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets then
		params:AddToFilter(gadgets)
	end
	params.IgnoreWater = ignoreWater
	return params
end

local function clearLine(from: Vector3, to: Vector3, params: RaycastParams): boolean
	local delta = to - from
	if delta.Magnitude < 0.05 then
		return true
	end
	return workspace:Raycast(from, delta, params) == nil
end

local function aliveParts(model: Model): (Humanoid?, BasePart?)
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return humanoid, root
	end
	return nil, nil
end

-- A living opponent of `team` that a plant may affect.
local function validTarget(c: MapSystem.Combatant, team: string, dev: boolean): (Humanoid?, BasePart?)
	if c.team == team then
		return nil, nil
	end
	local model = c.model
	local humanoid, root = aliveParts(model)
	if humanoid == nil or root == nil then
		return nil, nil
	end
	if model:GetAttribute("Downed") or model:GetAttribute("BellvineHeld") or model:GetAttribute("DragonRider") then
		return nil, nil
	end
	if humanoid.SeatPart ~= nil or model:FindFirstChildOfClass("ForceField") then
		return nil, nil
	end
	if c.player and not dev then
		local flow = SessionSystem.flowState(c.player)
		if flow ~= nil and flow ~= "InMatch" then
			return nil, nil
		end
	end
	return humanoid, root
end

local function teamName(team: string): string
	local t = (Config.Teams :: any)[team]
	return if t and t.DisplayName then t.DisplayName else team
end

-- Inventory ---------------------------------------------------------------------------------------

local function countOf(player: Player, itemId: string): number
	local profile = DataService.get(player)
	if profile == nil then
		return 0
	end
	local inv = (profile :: any).trapPlants
	if typeof(inv) ~= "table" then
		return 0
	end
	local n = inv[itemId]
	return if typeof(n) == "number" then n else 0
end

local function mirror(player: Player)
	for _, id in TrapPlants.Order do
		player:SetAttribute(A.CountPrefix .. id, countOf(player, id))
	end
end

-- Plant models ------------------------------------------------------------------------------------

local function importedVisual(kit: string): Model?
	local creatures = ServerStorage:FindFirstChild("CrosswireCreatures")
	local source = creatures and creatures:FindFirstChild(kit)
	if source == nil or not source:IsA("Model") then
		return nil
	end
	local clone = source:Clone()
	clone.Name = "Visual"
	for _, d in clone:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		elseif d:IsA("Humanoid") or d:IsA("Script") or d:IsA("LocalScript") then
			d:Destroy() -- a Humanoid would make TeamUtil treat the plant as a character
		end
	end
	return clone
end

local function setVisual(plant: Plant, stage: string?)
	local old = plant.model:FindFirstChild("Visual")
	if old then
		old:Destroy()
	end
	local visual = importedVisual(plant.item.visualKit)
	if visual then
		-- Scale the imported model to match the stage (the big cage surrounds a player).
		if plant.kind == "claw" and stage == "Holding" then
			pcall(function()
				(visual :: Model):ScaleTo((visual :: Model):GetScale() * 1.75)
			end)
		end
		-- Sit the model's bounding box on the root (bottom centre), keeping its own orientation offset.
		local boxCf, size = visual:GetBoundingBox()
		local pivotInBox = boxCf:ToObjectSpace(visual:GetPivot())
		visual:PivotTo(plant.root.CFrame * CFrame.new(0, size.Y / 2, 0) * pivotInBox)
	else
		visual = TrapPlants.buildVisual(plant.kind, stage)
		visual:PivotTo(plant.root.CFrame)
	end
	(visual :: Model).Parent = plant.model
end

local function hitbox(plant: Plant, name: string, size: Vector3, cf: CFrame): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true -- shots hit it (WeaponSystem world handler below)
	p.Transparency = 1
	p.CastShadow = false
	p:SetAttribute(A.Id, plant.id)
	p.Parent = plant.model
	return p
end

local function setState(plant: Plant, s: string)
	plant.state = s
	plant.model:SetAttribute(A.State, s)
end

local HITBOX_SIZE: { [string]: Vector3 } = {
	claw = Vector3.new(2.4, 2.6, 2.4),
	cinder = Vector3.new(2.2, 2.6, 2.2),
	bell = Vector3.new(2.0, 3.2, 2.0),
}

local function spawnPlant(item: TrapPlants.Item, cf: CFrame, team: string, owner: Player?, dev: boolean): Plant
	idSeq += 1
	local model = Instance.new("Model")
	model.Name = "TrapPlant_" .. item.kind
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 0.2, 1)
	root.CFrame = cf
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Transparency = 1
	root.Parent = model
	model.PrimaryPart = root
	local plant: Plant = {
		id = idSeq,
		kind = item.kind,
		item = item,
		team = team,
		owner = owner,
		ownerId = if owner then owner.UserId else 0,
		model = model,
		root = root,
		hp = item.maxHp,
		maxHp = item.maxHp,
		state = "Armed",
		endsAt = now() + (TrapPlants.Lifetime[item.kind] or 60),
		dev = dev,
		nextGround = 0,
		boost = arenaBoost(),
		hold = nil,
		charges = if item.kind == "bell" then BE.Charges else 1,
		rearmAt = 0,
		removed = false,
	}
	model:SetAttribute(A.Id, plant.id)
	model:SetAttribute(A.Kind, item.kind)
	model:SetAttribute(A.Item, item.id)
	model:SetAttribute(A.Team, team)
	model:SetAttribute(A.Owner, plant.ownerId)
	model:SetAttribute(A.State, "Armed")
	model:SetAttribute(A.Hp, plant.hp)
	model:SetAttribute(A.MaxHp, plant.maxHp)
	model:SetAttribute(A.EndsAt, plant.endsAt)
	model:SetAttribute(A.VisualKit, item.visualKit)
	model:SetAttribute(A.Charges, plant.charges)
	setVisual(plant, "Armed")
	local size = HITBOX_SIZE[item.kind]
	hitbox(plant, "Hitbox", size, cf * CFrame.new(0, size.Y / 2, 0))
	model.Parent = folder
	plants[plant.id] = plant
	return plant
end

-- Holds -------------------------------------------------------------------------------------------

local releaseHold: (plant: Plant, reason: string) -> ()

local function removePlant(plant: Plant, reason: string, fade: boolean?)
	if plant.removed then
		return
	end
	plant.removed = true
	if plant.hold then
		releaseHold(plant, reason)
	end
	plants[plant.id] = nil
	if fade then
		plant.model:SetAttribute(A.State, if reason == "broken" then "Broken" else "Withered")
		for _, d in plant.model:GetDescendants() do
			if d:IsA("BasePart") then
				d.CanQuery = false
			elseif d:IsA("ProximityPrompt") then
				d.Enabled = false
			end
		end
		task.delay(TrapPlants.WitherFade, function()
			plant.model:Destroy()
		end)
	else
		plant.model:Destroy()
	end
end

releaseHold = function(plant: Plant, reason: string)
	local h = plant.hold
	if h == nil then
		return
	end
	plant.hold = nil
	holds[h.victim] = nil
	for _, conn in h.conns do
		conn:Disconnect()
	end
	immuneUntil[h.victim] = now() + CL.ReleaseImmunity
	if h.victim.Parent ~= nil then
		h.victim:SetAttribute("BellvineHeld", nil)
		h.victim:SetAttribute(A.PlantHeld, nil)
		if h.root.Parent ~= nil then
			h.root.Anchored = h.wasAnchored
			if not h.wasAnchored then
				pcall(function()
					h.root:SetNetworkOwner(h.player)
				end)
			end
		end
		if h.player == nil then
			pcall(function()
				h.humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
			end)
		end
	end
	if h.player then
		h.player:SetAttribute(A.HeldUntil, nil)
		h.player:SetAttribute(A.HeldBy, nil)
	end
	plant.model:SetAttribute(A.HeldUserId, nil)
	plant.model:SetAttribute(A.HeldTeam, nil)
	plant.model:SetAttribute(A.HeldName, nil)
	fx("Free", plant.model, h.victim, reason)
	if not plant.removed then
		removePlant(plant, reason, true)
	end
end

local function groundBelow(at: Vector3, params: RaycastParams): Vector3?
	local hit = workspace:Raycast(at + Vector3.new(0, 1, 0), Vector3.new(0, -TrapPlants.GroundProbe, 0), params)
	return if hit then hit.Position else nil
end

local function onCutTriggered(plant: Plant, knot: BasePart, rescuer: Player)
	local h = plant.hold
	if h == nil or plant.removed then
		return
	end
	local began = holdBegan[rescuer]
	holdBegan[rescuer] = nil
	local prompt = knot:FindFirstChildOfClass("ProximityPrompt")
	if began == nil or began.prompt ~= prompt or os.clock() - began.at < CL.CutHoldSeconds - 0.25 then
		return
	end
	local character = rescuer.Character
	if character == nil or character == h.victim then
		return
	end
	if TeamUtil.teamOf(rescuer) ~= h.team then
		return
	end
	local humanoid, root = aliveParts(character)
	if humanoid == nil or root == nil or character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") then
		return
	end
	if (root.Position - knot.Position).Magnitude > CL.CutRange then
		return
	end
	fx("Break", plant.model, knot.Position)
	if h.player then
		notice(h.player, "TrapPlantHelp", rescuer.DisplayName .. " cut you free.")
	end
	releaseHold(plant, "cut")
end

local function addKnots(plant: Plant, centre: CFrame)
	local yawBase = math.random() * math.pi * 2
	for i = 1, 2 do
		local yaw = yawBase + (i - 1) * math.pi
		local cf = centre * CFrame.Angles(0, yaw, 0) * CFrame.new(0, 0.7, -CL.KnotRadius)
		local knot = hitbox(plant, "Knot", Vector3.new(1.6, 1.4, 1.6), cf)
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "CutRootsPrompt"
		prompt.ActionText = "Cut Roots"
		prompt.ObjectText = plant.model:GetAttribute(A.HeldName) or "Teammate"
		prompt.HoldDuration = CL.CutHoldSeconds
		prompt.MaxActivationDistance = CL.PromptDistance
		prompt.RequiresLineOfSight = false
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.GamepadKeyCode = Enum.KeyCode.ButtonX
		prompt.Style = Enum.ProximityPromptStyle.Default
		prompt.Enabled = true -- clients hide it unless they are a teammate of the held player
		prompt.Parent = knot
		prompt.Triggered:Connect(function(rescuer: Player)
			onCutTriggered(plant, knot, rescuer)
		end)
	end
end

local function startHold(plant: Plant, c: MapSystem.Combatant, humanoid: Humanoid, root: BasePart)
	local victim = c.model
	local params = geoParams(true)
	local feet = groundBelow(root.Position, params) or (root.Position - Vector3.new(0, humanoid.HipHeight + root.Size.Y / 2, 0))
	local from = plant.root.Position
	-- Re-root the cage around the victim's feet, facing the way the plant faced.
	local look = plant.root.CFrame.LookVector
	plant.root.CFrame = CFrame.lookAt(feet, feet + Vector3.new(look.X, 0, look.Z).Unit)
	for _, child in plant.model:GetChildren() do
		if child:IsA("BasePart") and child.Name == "Hitbox" then
			child:Destroy() -- the closed cage is shot through its root knots, not a box around the victim
		end
	end
	plant.model:SetAttribute("SnapFrom", from)
	plant.model:SetAttribute(A.HeldUserId, if c.player then c.player.UserId else 0)
	plant.model:SetAttribute(A.HeldTeam, c.team)
	plant.model:SetAttribute(A.HeldName, c.name)
	local holdSeconds = plant.item.holdSeconds or 12
	local h: Hold = {
		victim = victim,
		player = c.player,
		root = root,
		humanoid = humanoid,
		wasAnchored = root.Anchored,
		pin = CFrame.new(root.Position) * root.CFrame.Rotation,
		endsAt = now() + holdSeconds,
		team = c.team,
		name = c.name,
		conns = {},
	}
	plant.hold = h
	holds[victim] = plant
	plant.endsAt = h.endsAt
	plant.model:SetAttribute(A.EndsAt, h.endsAt)
	setVisual(plant, "Holding")
	addKnots(plant, plant.root.CFrame)
	setState(plant, "Holding")

	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	root.Anchored = true
	victim:SetAttribute("BellvineHeld", true)
	victim:SetAttribute(A.PlantHeld, plant.id)
	if c.player then
		c.player:SetAttribute(A.HeldUntil, h.endsAt)
		c.player:SetAttribute(A.HeldBy, plant.item.name)
	else
		pcall(function()
			humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
		end)
	end
	table.insert(h.conns, humanoid.Died:Connect(function()
		releaseHold(plant, "died")
	end))
	table.insert(h.conns, victim.AncestryChanged:Connect(function()
		if victim.Parent == nil then
			releaseHold(plant, "removed")
		end
	end))
	table.insert(h.conns, victim:GetAttributeChangedSignal("Downed"):Connect(function()
		if victim:GetAttribute("Downed") then
			releaseHold(plant, "downed")
		end
	end))
	if c.player then
		local player = c.player :: Player
		table.insert(h.conns, player.CharacterRemoving:Connect(function()
			releaseHold(plant, "removed")
		end))
		notice(player, "TrapPlantCaught", string.format("Caught in a %s! %ds. Call your team to cut you free.", plant.item.name, holdSeconds))
	end
	if plant.owner and plant.owner.Parent == Players then
		notice(plant.owner, "TrapPlantCaught", string.format("Your %s caught %s.", plant.item.name, c.name))
	end
	fx("Snap", plant.model, victim, from)
end

local function pinHolds()
	for victim, plant in holds do
		local h = plant.hold
		if h == nil then
			holds[victim] = nil
			continue
		end
		if now() >= h.endsAt then
			releaseHold(plant, "timeout")
			continue
		end
		-- Released on a team change (or the victim leaving the match).
		local team: string? = if h.player then TeamUtil.teamOf(h.player) else victim:GetAttribute("CrosswireTeam") :: string?
		if team ~= h.team then
			releaseHold(plant, "team")
			continue
		end
		if h.root.Parent == nil then
			releaseHold(plant, "removed")
			continue
		end
		if not h.root.Anchored then
			h.root.Anchored = true
		end
		if (h.root.Position - h.pin.Position).Magnitude > CL.PinTolerance then
			h.root.CFrame = CFrame.new(h.pin.Position) * h.root.CFrame.Rotation
		end
	end
end

-- Effects -----------------------------------------------------------------------------------------

local function dealDamage(owner: Player?, victim: Model, amount: number, at: Vector3)
	if owner and owner.Parent == Players then
		WeaponSystem.damage(owner, victim, amount, CI.DamageSourceId, at)
	else
		WeaponSystem.hazardDamage(victim, amount, CI.DamageSourceId, at, nil)
	end
end

local function reveal(model: Model, team: string, seconds: number)
	local untilAt = now() + seconds
	local existing = model:GetAttribute("SpottedUntil")
	if typeof(existing) == "number" and existing > untilAt and model:GetAttribute("SpottedTeam") == team then
		return -- never shorten a longer mark
	end
	model:SetAttribute("SpottedUntil", untilAt)
	model:SetAttribute("SpottedTeam", team)
end

local function ringBell(plant: Plant, targets: { { c: MapSystem.Combatant, root: BasePart } })
	plant.charges -= 1
	plant.rearmAt = now() + BE.RearmSeconds
	plant.model:SetAttribute(A.Charges, plant.charges)
	local slowSeconds = plant.boost.bellSlowSeconds
	local names = {}
	for _, t in targets do
		StatusSystem.apply(t.c.model, "Slowed", slowSeconds, BE.SlowFactor)
		reveal(t.c.model, plant.team, BE.RevealSeconds)
		table.insert(names, t.c.name)
		if t.c.player then
			notice(t.c.player, "TrapPlantCaught", string.format("Bell Snare! Slowed for %ds and revealed to %s.", math.floor(slowSeconds + 0.5), teamName(plant.team)))
		end
	end
	if plant.owner and plant.owner.Parent == Players then
		notice(plant.owner, "TrapPlantCaught", "Your Bell Snare rang: " .. table.concat(names, ", "))
	end
	fx("Ring", plant.model, plant.root.Position, BE.Radius * plant.boost.radius)
	if plant.charges <= 0 then
		setState(plant, "Spent")
		task.delay(1, function()
			removePlant(plant, "spent", true)
		end)
	end
end

local function cinderCircles(plant: Plant, root: BasePart): { Vector3 }
	local params = geoParams(true)
	local pos = root.Position
	local vel = root.AssemblyLinearVelocity
	local flatVel = Vector3.new(vel.X, 0, vel.Z)
	local lead = flatVel * CI.LeadSeconds
	if lead.Magnitude > CI.MaxLead then
		lead = lead.Unit * CI.MaxLead
	end
	local centre = pos + lead
	local forward: Vector3
	if flatVel.Magnitude > 2 then
		forward = flatVel.Unit
	else
		local d = pos - plant.root.Position
		d = Vector3.new(d.X, 0, d.Z)
		forward = if d.Magnitude > 0.1 then d.Unit else Vector3.new(0, 0, -1)
	end
	local side = forward:Cross(UP).Unit
	local list: { Vector3 } = {}
	local half = (CI.Circles - 1) / 2
	for i = 0, CI.Circles - 1 do
		local p = centre + side * ((i - half) * CI.CircleSpacing)
		local hit = workspace:Raycast(p + Vector3.new(0, 5, 0), Vector3.new(0, -14, 0), params)
		if hit then
			table.insert(list, hit.Position)
		end
	end
	return list
end

local function burstCinder(plant: Plant, centres: { Vector3 }, owner: Player?, team: string, boost: Boost)
	local radius = CI.CircleRadius * boost.radius + CI.HitMargin
	local damage = math.floor(CI.Damage * boost.cinderDamage + 0.5)
	for _, c in MapSystem.combatants() do
		local humanoid, root = validTarget(c, team, plant.dev)
		if humanoid and root then
			for _, centre in centres do
				local d = root.Position - centre
				if Vector3.new(d.X, 0, d.Z).Magnitude <= radius and math.abs(d.Y) <= CI.VerticalTolerance then
					dealDamage(owner, c.model, damage, centre)
					break
				end
			end
		end
	end
	fx("Burst", nil, centres, CI.PatchSeconds)
	table.insert(patches, {
		centres = centres,
		untilAt = now() + CI.PatchSeconds,
		nextTick = now() + CI.PatchTick,
		owner = owner,
		team = team,
		boost = boost,
	})
end

local function triggerCinder(plant: Plant, root: BasePart)
	local centres = cinderCircles(plant, root)
	if #centres == 0 then
		return
	end
	setState(plant, "Spent")
	local warn = CI.WarnSeconds
	fx("Mark", plant.model, centres, { warn = warn, radius = CI.CircleRadius * plant.boost.radius })
	local owner, team, boost = plant.owner, plant.team, plant.boost
	task.delay(warn, function()
		if not isLive(plant) then
			removePlant(plant, "cancelled", true)
			return
		end
		burstCinder(plant, centres, owner, team, boost)
		removePlant(plant, "spent", false)
	end)
end

local function tickPatches()
	local t = now()
	for i = #patches, 1, -1 do
		local p = patches[i]
		if t >= p.untilAt or not isLive(nil) then
			table.remove(patches, i)
			continue
		end
		if t < p.nextTick then
			continue
		end
		p.nextTick = t + CI.PatchTick
		local r = CI.PatchRadius * p.boost.radius
		for _, c in MapSystem.combatants() do
			local humanoid, root = validTarget(c, p.team, devLive)
			if humanoid and root then
				for _, centre in p.centres do
					local d = root.Position - centre
					if Vector3.new(d.X, 0, d.Z).Magnitude <= r and math.abs(d.Y) <= 4 then
						dealDamage(p.owner, c.model, CI.PatchDamage, centre)
						break
					end
				end
			end
		end
	end
end

-- Main loop ---------------------------------------------------------------------------------------

local function nearestTarget(plant: Plant, radius: number, vertical: number, params: RaycastParams): (MapSystem.Combatant?, Humanoid?, BasePart?)
	local best, bestH, bestR, bestD = nil, nil, nil, math.huge
	local origin = plant.root.Position + Vector3.new(0, 1.2, 0)
	for _, c in MapSystem.combatants() do
		local humanoid, root = validTarget(c, plant.team, plant.dev)
		if humanoid and root then
			local d = root.Position - plant.root.Position
			local flat = Vector3.new(d.X, 0, d.Z).Magnitude
			if flat <= radius and math.abs(d.Y) <= vertical and flat < bestD and clearLine(origin, root.Position, params) then
				if plant.kind ~= "claw" or (immuneUntil[c.model] or 0) <= now() then
					best, bestH, bestR, bestD = c, humanoid, root, flat
				end
			end
		end
	end
	return best, bestH, bestR
end

local function bellTargets(plant: Plant, params: RaycastParams): { { c: MapSystem.Combatant, root: BasePart } }
	local list = {}
	local radius = BE.Radius * plant.boost.radius
	local origin = plant.root.Position + Vector3.new(0, 2, 0)
	for _, c in MapSystem.combatants() do
		local humanoid, root = validTarget(c, plant.team, plant.dev)
		if humanoid and root then
			local d = root.Position - plant.root.Position
			if Vector3.new(d.X, 0, d.Z).Magnitude <= radius and math.abs(d.Y) <= 6 and clearLine(origin, root.Position, params) then
				table.insert(list, { c = c, root = root })
			end
		end
	end
	return list
end

local function step()
	local t = now()
	pinHolds()
	tickPatches()
	local params: RaycastParams? = nil
	for _, plant in plants do
		if plant.removed then
			continue
		end
		if plant.model.Parent == nil then
			removePlant(plant, "removed")
			continue
		end
		-- Owner left or changed team: their plants go.
		if plant.owner and (plant.owner.Parent ~= Players or (not plant.dev and TeamUtil.teamOf(plant.owner) ~= plant.team)) then
			removePlant(plant, "owner", true)
			continue
		end
		if plant.state == "Armed" and t >= plant.endsAt then
			removePlant(plant, "withered", true)
			continue
		end
		params = params or geoParams(true)
		local p = params :: RaycastParams
		if t >= plant.nextGround and plant.state ~= "Holding" then
			plant.nextGround = t + 0.5
			if groundBelow(plant.root.Position, p) == nil then
				removePlant(plant, "ground", true)
				continue
			end
		end
		if plant.state ~= "Armed" or not isLive(plant) then
			continue
		end
		local boost = plant.boost.radius
		if plant.kind == "claw" then
			local c, humanoid, root = nearestTarget(plant, CL.TriggerRadius * boost, CL.VerticalTolerance, p)
			if c and humanoid and root then
				startHold(plant, c, humanoid, root)
			end
		elseif plant.kind == "cinder" then
			local c, _, root = nearestTarget(plant, CI.TriggerRadius * boost, CI.VerticalTolerance, p)
			if c and root then
				triggerCinder(plant, root)
			end
		elseif plant.kind == "bell" and t >= plant.rearmAt and plant.charges > 0 then
			local targets = bellTargets(plant, p)
			if #targets > 0 then
				ringBell(plant, targets)
			end
		end
	end
end

-- Bots shoot enemy plants they can see ------------------------------------------------------------

local function gardener()
	if not State.isCombatLive() or next(plants) == nil then
		return
	end
	local t = os.clock()
	local params = geoParams(true)
	local combatants = MapSystem.combatants()
	for _, bot in MapSystem.bots:GetChildren() do
		if not bot:IsA("Model") then
			continue
		end
		local team = bot:GetAttribute("CrosswireTeam")
		if team ~= "Teal" and team ~= "Amber" then
			continue
		end
		if bot:GetAttribute("BellvineHeld") or bot:GetAttribute("Downed") then
			continue
		end
		local humanoid, root = aliveParts(bot)
		local head = bot:FindFirstChild("Head")
		if humanoid == nil or root == nil or head == nil or not head:IsA("BasePart") then
			continue
		end
		if t - (botLastShot[bot] or 0) < GA.ShotInterval then
			continue
		end
		local nearestEnemy = math.huge
		for _, c in combatants do
			if c.team ~= team and c.model ~= bot then
				local _, r = aliveParts(c.model)
				if r then
					nearestEnemy = math.min(nearestEnemy, (r.Position - root.Position).Magnitude)
				end
			end
		end
		local best: Plant? = nil
		local bestAim: Vector3 = Vector3.zero
		local bestD = GA.Range
		for _, plant in plants do
			if plant.removed or plant.team == team or (plant.state ~= "Armed" and plant.state ~= "Holding") then
				continue
			end
			local skip = if plant.state == "Holding" then GA.EnemyNearSkipCage else GA.EnemyNearSkip
			if nearestEnemy < skip then
				continue
			end
			local aimPart = plant.model:FindFirstChild("Hitbox") or plant.model:FindFirstChild("Knot")
			if aimPart == nil or not aimPart:IsA("BasePart") then
				continue
			end
			local aim = aimPart.Position
			local delta = aim - head.Position
			local d = delta.Magnitude
			if d > bestD or d < 0.5 then
				continue
			end
			if root.CFrame.LookVector:Dot(delta.Unit) < GA.FacingDot then
				continue
			end
			if not clearLine(head.Position, aim, params) then
				continue
			end
			best, bestAim, bestD = plant, aim, d
		end
		if best then
			botLastShot[bot] = t
			local dir = (bestAim - head.Position).Unit
			local spread = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 2 * GA.Spread
			firingTeam = team :: string
			local ok, err = pcall(WeaponSystem.npcFire, bot, team :: any, head.Position, (dir + spread).Unit)
			firingTeam = nil
			if not ok then
				warn("[TrapPlants] gardener shot failed: " .. tostring(err))
			end
		end
	end
end

-- Shots on plants ---------------------------------------------------------------------------------

local function plantOf(instance: Instance): Plant?
	local id = instance:GetAttribute(A.Id)
	if typeof(id) ~= "number" then
		return nil
	end
	return plants[id]
end

local function onWorldHit(instance: Instance, amount: number, shooter: Player?, shooterModel: Model?): boolean
	local id = instance:GetAttribute(A.Id)
	if typeof(id) ~= "number" or not instance:IsDescendantOf(folder) then
		return false
	end
	local plant = plants[id]
	if plant == nil or plant.removed or (plant.state ~= "Armed" and plant.state ~= "Holding") then
		return true -- a dying plant still soaks the shot
	end
	-- [Review] A bot's bullet carries its model (WeaponSystem world handlers, 4th argument), so a stray
	-- shot from the plant's own team's bot never damages it.
	local botTeam = if shooterModel then shooterModel:GetAttribute("CrosswireTeam") else nil
	local team: string? = if shooter then TeamUtil.teamOf(shooter) elseif typeof(botTeam) == "string" then botTeam else firingTeam
	if team == plant.team and not Config.Blaster.FriendlyFire then
		return true
	end
	if typeof(amount) ~= "number" or not Validate.finiteNumber(amount) or amount <= 0 then
		return true
	end
	plant.hp = math.max(0, plant.hp - amount)
	plant.model:SetAttribute(A.Hp, plant.hp)
	if plant.hp <= 0 then
		fx("Break", plant.model, (instance :: BasePart).Position)
		if shooter and plant.hold and plant.hold.player then
			notice(plant.hold.player, "TrapPlantHelp", shooter.DisplayName .. " shot you free.")
		end
		removePlant(plant, "broken", true)
	end
	return true
end

-- Remotes -----------------------------------------------------------------------------------------

local function isOpId(value: any): boolean
	return typeof(value) == "string" and #value >= 8 and #value <= 64 and string.match(value, "^[%w%-_{}]+$") ~= nil
end

local function trimOps(ops: { [string]: number })
	local keys: { string } = {}
	for key in ops do
		table.insert(keys, key)
	end
	if #keys <= TrapPlants.MaxOpIds then
		return
	end
	table.sort(keys, function(a: string, b: string)
		return ops[a] < ops[b]
	end)
	for i = 1, #keys - TrapPlants.MaxOpIds do
		ops[keys[i]] = nil
	end
end

local function onBuy(player: Player, opId: any, itemId: any, shownPrice: any, priceVersion: any)
	local clock = os.clock()
	if lastBuy[player] and clock - lastBuy[player] < TrapPlants.BuyCooldown then
		return
	end
	lastBuy[player] = clock
	if not isOpId(opId) then
		return
	end
	local item = TrapPlants.item(itemId)
	if item == nil then
		notice(player, "TrapPlantBuyError", "That trap isn't sold here.")
		return
	end
	local price = item.price
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "TrapPlantBuyError", "Your profile is still loading.")
		return
	end
	if DataService.isVolatile(player) then
		notice(player, "TrapPlantBuyError", "The shop is unavailable because your progress didn't load.")
		return
	end
	local p0 = profile :: any
	if typeof(p0.trapOps) == "table" and p0.trapOps[opId] ~= nil then
		notice(player, "TrapPlantBought", "Purchase already completed.")
		return
	end
	if priceVersion ~= TrapPlants.PriceVersion or shownPrice ~= price then
		notice(player, "TrapPlantPriceChanged", string.format("%s now costs %d CR. Review it and confirm again.", item.name, price))
		return
	end
	if countOf(player, item.id) + item.pack > TrapPlants.MaxStack then
		notice(player, "TrapPlantBuyError", string.format("You already carry the most %s allowed (%d).", item.name, TrapPlants.MaxStack))
		return
	end
	if p0.credits < price then
		notice(player, "TrapPlantBuyError", string.format("Not enough Credits: %d CR needed, %d CR available.", price, p0.credits))
		return
	end
	local bought = false
	DataService.update(player, function(p: any)
		if typeof(p.trapPlants) ~= "table" then
			p.trapPlants = {}
		end
		if typeof(p.trapOps) ~= "table" then
			p.trapOps = {}
		end
		local have = p.trapPlants[item.id] or 0
		if p.trapOps[opId] ~= nil or p.credits < price or have + item.pack > TrapPlants.MaxStack then
			return
		end
		p.credits -= price
		p.trapPlants[item.id] = have + item.pack
		p.trapOps[opId] = math.floor(workspace:GetServerTimeNow())
		trimOps(p.trapOps)
		bought = true
	end)
	if bought then
		notice(player, "TrapPlantBought", string.format("+1 %s for %d CR (%d carried)", item.name, price, countOf(player, item.id)))
	else
		notice(player, "TrapPlantBuyError", "The purchase didn't go through. Nothing was charged.")
	end
end

-- Returns the plant CFrame or an error message.
local function placement(player: Player, item: TrapPlants.Item, look: any): (CFrame?, string?)
	local character = player.Character
	if character == nil then
		return nil, "You need to be alive to plant."
	end
	local humanoid, root = aliveParts(character)
	if humanoid == nil or root == nil then
		return nil, "You need to be alive to plant."
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") or character:GetAttribute("DragonRider") or humanoid.SeatPart ~= nil then
		return nil, "You can't plant right now."
	end
	local flat = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
	if typeof(look) == "Vector3" and Validate.finiteVector3(look) then
		local l = Vector3.new(look.X, 0, look.Z)
		if l.Magnitude > 0.1 then
			flat = l
		end
	end
	if flat.Magnitude < 0.05 then
		flat = Vector3.new(0, 0, -1)
	end
	flat = flat.Unit
	local dist = TrapPlants.PlaceDistance[item.kind] or 2.5
	local params = geoParams(true)
	local waistY = root.Position.Y - 0.5
	local from = Vector3.new(root.Position.X, waistY, root.Position.Z)
	if not clearLine(from, from + flat * (dist + 0.6), params) then
		return nil, "Too close to a wall."
	end
	local target = from + flat * dist
	local wet = geoParams(false)
	local hit = workspace:Raycast(target + Vector3.new(0, 2, 0), Vector3.new(0, -TrapPlants.GroundProbe, 0), wet)
	if hit == nil then
		return nil, "No ground there."
	end
	if hit.Material == Enum.Material.Water then
		return nil, "Plants can't grow in water."
	end
	if hit.Normal.Y < TrapPlants.MinGroundNormalY then
		return nil, "The ground is too steep."
	end
	local spot = hit.Position
	for _, other in plants do
		if (other.root.Position - spot).Magnitude < TrapPlants.MinSpacing then
			return nil, "Too close to another plant."
		end
	end
	local team = TeamUtil.teamOf(player)
	if team then
		for _, spawnCf in ArenaSystem.spawnPoints(TeamUtil.other(team)) do
			if (spawnCf.Position - spot).Magnitude < TrapPlants.SpawnBlockRadius then
				return nil, "Too close to the enemy spawn."
			end
		end
	end
	return CFrame.lookAt(spot, spot + flat), nil
end

local function activeCount(player: Player, kind: string): number
	local n = 0
	for _, plant in plants do
		if plant.owner == player and plant.kind == kind and not plant.removed then
			n += 1
		end
	end
	return n
end

local function onDeploy(player: Player, itemId: any, look: any)
	local clock = os.clock()
	if lastDeploy[player] and clock - lastDeploy[player] < TrapPlants.DeployCooldown then
		return
	end
	lastDeploy[player] = clock
	local item = TrapPlants.item(itemId)
	if item == nil then
		return
	end
	if look ~= nil and typeof(look) ~= "Vector3" then
		return
	end
	if not (State.isCombatLive() or devLive) then
		notice(player, "TrapPlantDeployError", "Traps can only be planted during a live match.")
		return
	end
	local team = TeamUtil.teamOf(player)
	if team == nil or (SessionSystem.flowState(player) ~= nil and SessionSystem.flowState(player) ~= "InMatch") then
		notice(player, "TrapPlantDeployError", "Join a match to plant traps.")
		return
	end
	if countOf(player, item.id) < 1 then
		notice(player, "TrapPlantDeployError", string.format("You have no %s. Buy them in the Shop (Gadgets tab).", item.name))
		return
	end
	local cap = TrapPlants.MaxActive[item.kind] or 1
	if activeCount(player, item.kind) >= cap then
		notice(player, "TrapPlantDeployError", string.format("You already have %d %s planted.", cap, if item.kind == "claw" then "cage" else "of those"))
		return
	end
	local cf, err = placement(player, item, look)
	if cf == nil then
		notice(player, "TrapPlantDeployError", err or "Can't plant there.")
		return
	end
	local spent = false
	DataService.update(player, function(p: any)
		if typeof(p.trapPlants) == "table" and (p.trapPlants[item.id] or 0) >= 1 then
			p.trapPlants[item.id] -= 1
			spent = true
		end
	end)
	if not spent then
		notice(player, "TrapPlantDeployError", "Couldn't use the trap. Nothing was spent.")
		return
	end
	-- [Review] A plant that fails to build (bad imported visual, etc.) gives the trap back: a bought
	-- item is never lost to an error.
	local built, result = pcall(spawnPlant, item, cf, team, player, false)
	if not built then
		warn("[TrapPlants] spawn failed, trap refunded: " .. tostring(result))
		DataService.update(player, function(p: any)
			if typeof(p.trapPlants) == "table" then
				p.trapPlants[item.id] = math.min((p.trapPlants[item.id] or 0) + 1, TrapPlants.MaxStack)
			end
		end)
		notice(player, "TrapPlantDeployError", "Couldn't plant the trap. It was given back.")
		return
	end
	local plant = result :: Plant
	fx("Plant", plant.model, cf.Position)
	notice(player, "TrapPlantPlanted", string.format("%s planted (%d left)", item.name, countOf(player, item.id)))
end

local function onHelp(player: Player)
	local clock = os.clock()
	if lastHelp[player] and clock - lastHelp[player] < TrapPlants.HelpCooldown then
		return
	end
	lastHelp[player] = clock
	local character = player.Character
	local plant = if character then holds[character] else nil
	if plant == nil or plant.hold == nil then
		return
	end
	local team = plant.hold.team
	local pos = plant.root.Position
	for _, other in Players:GetPlayers() do
		if other ~= player and TeamUtil.teamOf(other) == team then
			notice(other, "TrapPlantHelp", string.format("%s is caught in a %s. Cut the roots or shoot them!", player.DisplayName, plant.item.name))
			Net.event("TrapPlantFx"):FireClient(other, "Help", plant.model, pos, player.DisplayName)
		end
	end
	notice(player, "TrapPlantHelp", "Your team has been called.")
end

-- Cleanup -----------------------------------------------------------------------------------------

local function clearAll(reason: string)
	for _, plant in plants do
		removePlant(plant, reason, false)
	end
	table.clear(patches)
	table.clear(immuneUntil)
end

local function removeOwned(player: Player, reason: string)
	for _, plant in plants do
		if plant.owner == player then
			removePlant(plant, reason, true)
		end
	end
end

-- Lifecycle ---------------------------------------------------------------------------------------

function TrapPlantSystem.init()
	local gadgets = workspace:FindFirstChild("BlacklineGadgets")
	if gadgets == nil then
		local created = Instance.new("Folder")
		created.Name = "BlacklineGadgets"
		created.Parent = workspace
		gadgets = created
	end
	local existing = (gadgets :: Instance):FindFirstChild(TrapPlants.FolderName)
	if existing then
		existing:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = TrapPlants.FolderName
	folder.Parent = gadgets
	WeaponSystem.addWorldHandler(onWorldHit)
end

function TrapPlantSystem.start()
	Net.event("TrapPlantBuy").OnServerEvent:Connect(onBuy)
	Net.event("TrapPlantDeploy").OnServerEvent:Connect(onDeploy)
	Net.event("TrapPlantHelp").OnServerEvent:Connect(onHelp)

	DataService.Changed:Connect(function(player: Player)
		mirror(player)
	end)
	for _, player in Players:GetPlayers() do
		mirror(player)
	end

	ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt: ProximityPrompt, player: Player)
		if prompt.Name == "CutRootsPrompt" and prompt:IsDescendantOf(folder) then
			holdBegan[player] = { prompt = prompt, at = os.clock() }
		end
	end)
	ProximityPromptService.PromptButtonHoldEnded:Connect(function(prompt: ProximityPrompt, player: Player)
		local began = holdBegan[player]
		if began and began.prompt == prompt then
			-- Kept until Triggered reads it (Triggered fires right after HoldEnded on success).
			task.defer(function()
				if holdBegan[player] == began then
					holdBegan[player] = nil
				end
			end)
		end
	end)

	Players.PlayerRemoving:Connect(function(player: Player)
		removeOwned(player, "owner")
		lastBuy[player] = nil
		lastDeploy[player] = nil
		lastHelp[player] = nil
		holdBegan[player] = nil
	end)
	ReviveSystem.Downed:Connect(function(_player: Player, character: Model)
		local plant = holds[character]
		if plant then
			releaseHold(plant, "downed")
		end
	end)
	TeamSystem.CharacterDied:Connect(function(_player: Player, character: Model)
		local plant = holds[character]
		if plant then
			releaseHold(plant, "died")
		end
	end)
	SessionSystem.FlowChanged:Connect(function(player: Player, newState: string)
		if newState ~= "InMatch" then
			removeOwned(player, "owner")
			local character = player.Character
			local plant = if character then holds[character] else nil
			if plant then
				releaseHold(plant, "flow")
			end
		end
	end)
	State.changed("Phase", function()
		if not State.isCombatLive() and not devLive then
			clearAll("phase")
		end
	end)
	State.changed("ArenaId", function()
		clearAll("arena")
	end)
	State.changed("MatchIndex", function()
		clearAll("match")
	end)

	local acc, gardenAcc = 0, 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		gardenAcc += dt
		if acc >= 0.1 then
			acc = 0
			local ok, err = pcall(step)
			if not ok then
				warn("[TrapPlants] step failed: " .. tostring(err))
			end
		end
		if gardenAcc >= GA.Tick then
			gardenAcc = 0
			local ok, err = pcall(gardener)
			if not ok then
				warn("[TrapPlants] gardener failed: " .. tostring(err))
			end
		end
	end)
	-- Bots that leave stop being tracked.
	MapSystem.bots.ChildRemoved:Connect(function(child: Instance)
		if child:IsA("Model") then
			botLastShot[child] = nil
			immuneUntil[child] = nil
		end
	end)
end

-- Dev (Studio only, through DevCommands /cwtrap) --------------------------------------------------

local KIND_ITEM: { [string]: string } = { claw = "claw_cage", claw2 = "claw_cage_mk2", cinder = "cinder_pod", bell = "bell_snare" }

local function describe(player: Player?): string
	local lines = { string.format("live=%s devLive=%s plants=%d", tostring(State.isCombatLive()), tostring(devLive), (function()
		local n = 0
		for _ in plants do
			n += 1
		end
		return n
	end)()) }
	for _, plant in plants do
		table.insert(lines, string.format("#%d %s team=%s owner=%s state=%s hp=%d/%d %s%s", plant.id, plant.item.id, plant.team, if plant.owner then plant.owner.Name else "none", plant.state, plant.hp, plant.maxHp, if plant.hold then "holding " .. plant.hold.name .. string.format(" %.1fs", plant.hold.endsAt - now()) else string.format("ends %.0fs", plant.endsAt - now()), if plant.kind == "bell" then " charges=" .. plant.charges else ""))
	end
	if player then
		local counts = {}
		for _, id in TrapPlants.Order do
			table.insert(counts, id .. "=" .. countOf(player, id))
		end
		table.insert(lines, "inventory: " .. table.concat(counts, " "))
	end
	return table.concat(lines, "\n")
end

function TrapPlantSystem.dev(player: Player?, args: { string }): string
	local sub = string.lower(args[2] or "state")
	if sub == "state" then
		return describe(player)
	elseif sub == "give" then
		if player == nil then
			return "give needs a player"
		end
		local item = TrapPlants.item(KIND_ITEM[string.lower(args[3] or "")] or args[3])
		local n = math.clamp(math.floor(tonumber(args[4] or "") or TrapPlants.MaxStack), 0, TrapPlants.MaxStack)
		if item == nil then
			local ids = {}
			for _, id in TrapPlants.Order do
				table.insert(ids, id)
			end
			-- `give all`: a full stack of every trap.
			if string.lower(args[3] or "") == "all" then
				DataService.update(player, function(p: any)
					p.trapPlants = if typeof(p.trapPlants) == "table" then p.trapPlants else {}
					for _, id in TrapPlants.Order do
						p.trapPlants[id] = TrapPlants.MaxStack
					end
				end)
				return "gave a full stack of every trap"
			end
			return "usage: /cwtrap give <" .. table.concat(ids, "|") .. "|claw|claw2|cinder|bell|all> [n]"
		end
		local ok = DataService.update(player, function(p: any)
			p.trapPlants = if typeof(p.trapPlants) == "table" then p.trapPlants else {}
			p.trapPlants[item.id] = n
		end)
		return string.format("%s = %d (%s)", item.id, n, if ok then "saved" else "update refused")
	elseif sub == "spawn" then
		if player == nil or player.Character == nil then
			return "spawn needs your character"
		end
		local item = TrapPlants.item(KIND_ITEM[string.lower(args[3] or "")] or args[3])
		if item == nil then
			return "usage: /cwtrap spawn <claw|claw2|cinder|bell> [enemy]"
		end
		local root = player.Character:FindFirstChild("HumanoidRootPart")
		if root == nil or not root:IsA("BasePart") then
			return "no HumanoidRootPart"
		end
		local enemy = string.lower(args[4] or "") == "enemy"
		local myTeam = TeamUtil.teamOf(player) or "Teal"
		local look = Vector3.new(root.CFrame.LookVector.X, 0, root.CFrame.LookVector.Z)
		look = if look.Magnitude > 0.05 then look.Unit else Vector3.new(0, 0, -1)
		local at = root.Position + look * (if enemy then 9 else 4)
		local ground = groundBelow(at + Vector3.new(0, 3, 0), geoParams(true))
		if ground == nil then
			return "no ground 9 studs ahead"
		end
		local cf = CFrame.lookAt(ground, ground - look)
		local plant = spawnPlant(item, cf, if enemy then TeamUtil.other(myTeam :: any) else myTeam, if enemy then nil else player, true)
		return string.format("spawned #%d %s for team %s%s (dev plant: triggers outside live play; damage still needs a live match)", plant.id, item.id, plant.team, if enemy then " (enemy, walk into it)" else "")
	elseif sub == "clear" then
		clearAll("dev")
		return "cleared every trap plant"
	elseif sub == "free" then
		local n = 0
		for _, plant in plants do
			if plant.hold then
				releaseHold(plant, "dev")
				n += 1
			end
		end
		return "released " .. n .. " hold(s)"
	elseif sub == "live" then
		devLive = string.lower(args[3] or "on") ~= "off"
		return "devLive=" .. tostring(devLive)
	elseif sub == "hp" then
		local n = tonumber(args[3] or "")
		if n == nil then
			return "usage: /cwtrap hp <n>  (sets every plant's HP)"
		end
		for _, plant in plants do
			plant.hp = math.max(1, n)
			plant.model:SetAttribute(A.Hp, plant.hp)
		end
		return "hp set"
	end
	return "usage: /cwtrap [state] | give <item|all> [n] | spawn <claw|claw2|cinder|bell> [enemy] | free | clear | live on|off | hp <n>"
end

-- For tests and other systems.
function TrapPlantSystem.isHeld(model: Model): boolean
	return holds[model] ~= nil
end

function TrapPlantSystem.plantOf(instance: Instance): number?
	local plant = plantOf(instance)
	return if plant then plant.id else nil
end

return TrapPlantSystem
