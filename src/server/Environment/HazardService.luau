--!strict
-- Industrial hazards: the rig.json blocks of the destruction lane's industrial kit (EnvHazard models).
--
--   explosion (barrel_explosive)  reaching triggerState (Ruptured) explodes once: EnvFx "Explosion" for the VFX, radial
--                                 environment damage (Environment.applyExplosion), HazardService.Exploded for the
--                                 combat code to damage players, a fire (attributes Burning / BurnUntil) and, with
--                                 chainReaction, other explosives close by go off a moment later.
--   valve (gas_cylinder)          hits on the valve box (collision boxes whose Attach is the valve's) go to the valve's
--                                 own small durability instead of the body. Breaking it detaches the valve (hidden in
--                                 every state, boxes off), throws its debris (EnvFx "Detach") and vents gas for
--                                 vent.seconds (attributes Venting / VentAt / VentSeconds; clients draw the jet).
--   electrical (fuse_box)         Damaged state: the lamps on its circuit flicker; Destroyed: they go dark
--                                 (ElectricalService.setPanel). The hinged panel door is an ordinary EnvDoor.
--   props (metal_shelving)        each shelf box has an always-on Prop_<name> box. Shooting one, or the shelf collapsing,
--                                 turns that box into a loose physics prop (PhysicsPropService) in Workspace.EnvLoose.
--   cover (jersey_barrier)        KitBuilder writes CoverHeight and the EnvCover tag; nothing to run here.
-- resetAll() puts everything back: explosions re-armed, valves re-attached, loose boxes removed, fires and vents out.

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local EnvNet = require(Env.EnvNet)
local Signal = require(Shared.Util.Signal)
local DestructionService = require(script.Parent.DestructionService)
local ElectricalService = require(script.Parent.ElectricalService)
local PhysicsPropService = require(script.Parent.PhysicsPropService)

local H = EnvConfig.Hazards

type Kit = EnvKit.Kit
type Hazard = {
	model: Model,
	kit: Kit,
	exploded: boolean,
	valveDamage: number,
	valveGone: boolean,
	loose: { Model },
	lastAttacker: Player?,
	generation: number,
}
export type ExplodeFn = (centre: Vector3, radius: number, damage: number, attacker: Player?) -> ()

local HazardService = {}
-- (position: Vector3, radius: number, damage: number, falloff: string, source: Model, attacker: Player?)
-- Fired once per explosion. The combat code damages players from this (the environment never touches Humanoids).
HazardService.Exploded = Signal.new()

local hazards: { [Model]: Hazard } = {}
local explodeFn: ExplodeFn? = nil

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function looseFolder(): Folder
	local f = Workspace:FindFirstChild(H.LooseFolder)
	if f and f:IsA("Folder") then
		return f
	end
	local n = Instance.new("Folder")
	n.Name = H.LooseFolder
	n.Parent = Workspace
	return n
end

local function entryOf(h: Hazard): DestructionService.Entry?
	return DestructionService.entries()[h.model]
end

-- ------------------------------------------------------------------------------------------------ props
local function release(h: Hazard, name: string, hitAmount: number?, pos: Vector3?, dir: Vector3?): Model?
	local m = h.model
	local col = m:FindFirstChild("Collision")
	local box = col and col:FindFirstChild("Prop_" .. name)
	if not (box and box:IsA("BasePart")) or box:GetAttribute("Detached") == true then
		return nil
	end
	local visual = m:FindFirstChild("Visual")
	local vf = visual and visual:FindFirstChild(name)
	box:SetAttribute("Detached", true)
	if vf then
		vf:SetAttribute("Detached", true)
	end
	local e = entryOf(h)
	if e then
		DestructionService.refresh(e)
	end

	local prop = Instance.new("Model")
	prop.Name = m.Name .. "_" .. name
	local cfolder = Instance.new("Folder")
	cfolder.Name = "Collision"
	cfolder.Parent = prop
	local root = box:Clone()
	root.Name = "Root"
	root:SetAttribute("Detached", nil)
	root:SetAttribute("StateIndex", nil)
	root:SetAttribute("PropName", nil)
	root.CanCollide = true
	root.CanQuery = true
	local spec
	for _, pr in h.kit.props or {} do
		if pr.name == name then
			spec = pr
		end
	end
	local volume = root.Size.X * root.Size.Y * root.Size.Z
	local density = math.max(H.MinPropDensity, (if spec then spec.mass else 0.3) / math.max(volume, 0.01))
	root.CustomPhysicalProperties = PhysicalProperties.new(density, 0.5, 0.15)
	root.Parent = cfolder
	prop.PrimaryPart = root
	if vf then
		local vis = Instance.new("Folder")
		vis.Name = "Visual"
		vis.Parent = prop
		for _, d in vf:GetDescendants() do
			if d:IsA("BasePart") then
				local c = d:Clone()
				c.Transparency = (d:GetAttribute("BaseTransparency") :: number?) or 0
				c.Parent = vis
			end
		end
	end
	prop:SetAttribute("Material", "wood") -- cardboard: soft chips
	prop:SetAttribute("LooseFrom", m:GetAttribute("EnvId"))
	prop.Parent = looseFolder()
	CollectionService:AddTag(prop, EnvConfig.Tags.Prop)
	PhysicsPropService.register(prop)
	table.insert(h.loose, prop)
	if hitAmount and pos and dir then
		PhysicsPropService.hit(prop, hitAmount, pos, dir)
	elseif PhysicsPropService.wake(prop) then
		local away = (root.Position - m:GetPivot().Position) * Vector3.new(1, 0, 1)
		local d = if away.Magnitude > 1e-3 then away.Unit else m:GetPivot().LookVector
		root.AssemblyLinearVelocity = d * H.ReleaseImpulse + Vector3.new(0, 2, 0)
	end
	return prop
end

local function releaseAll(h: Hazard)
	for _, pr in h.kit.props or {} do
		release(h, pr.name)
	end
end

-- ------------------------------------------------------------------------------------------------ valve
local function detachValve(h: Hazard, pos: Vector3?)
	local v = h.kit.valve
	if not v or h.valveGone then
		return
	end
	h.valveGone = true
	local m = h.model
	local visual = m:FindFirstChild("Visual")
	local vf = visual and visual:FindFirstChild(v.part)
	if vf then
		vf:SetAttribute("Detached", true)
	end
	local col = m:FindFirstChild("Collision")
	for _, b in (if col then col:GetChildren() else {}) do
		if b:IsA("BasePart") and b:GetAttribute("Attach") == v.attach then
			b:SetAttribute("Detached", true)
		end
	end
	local e = entryOf(h)
	if e then
		DestructionService.refresh(e)
	end
	m:SetAttribute("Venting", true)
	m:SetAttribute("VentAt", now())
	m:SetAttribute("VentSeconds", v.vent.seconds)
	EnvNet.fx():FireAllClients("Detach", { model = m, part = v.part, debris = v.debris, pos = pos, at = now() })
	local gen = h.generation
	task.delay(v.vent.seconds, function()
		if h.generation == gen then
			m:SetAttribute("Venting", false)
		end
	end)
end

-- ------------------------------------------------------------------------------------------------ explosion
local trigger: (h: Hazard) -> ()

local function explode(h: Hazard)
	local x = h.kit.explosion
	if not x or h.exploded then
		return
	end
	h.exploded = true
	local m = h.model
	local centre = m:GetPivot() * x.position
	local attacker = h.lastAttacker
	local t = now()
	if x.fireSeconds > 0 then
		m:SetAttribute("Burning", true)
		m:SetAttribute("BurnUntil", t + x.fireSeconds)
		local gen = h.generation
		task.delay(x.fireSeconds, function()
			if h.generation == gen then
				m:SetAttribute("Burning", false)
			end
		end)
	end
	EnvNet.fx():FireAllClients("Explosion", { model = m, pos = centre, radius = x.radius, at = t })
	HazardService.Exploded:Fire(centre, x.radius, x.damage, x.falloff, m, attacker)
	if explodeFn then
		explodeFn(centre, x.radius, x.damage, attacker)
	end
	if x.chainReaction then
		local reach = x.radius * H.ChainRadiusFraction
		for _, o in hazards do
			if o ~= h and o.kit.explosion and not o.exploded
				and (o.model:GetPivot() * o.kit.explosion.position - centre).Magnitude <= reach then
				o.lastAttacker = o.lastAttacker or attacker
				local gen = o.generation
				local lo, hi = H.ChainDelay[1], H.ChainDelay[2]
				task.delay(lo + math.random() * (hi - lo), function()
					if o.generation == gen and o.model.Parent then
						trigger(o)
					end
				end)
			end
		end
	end
end

-- Push an explosive straight to its trigger state (chain reactions, EnvDev); its StateChanged handler explodes it.
trigger = function(h: Hazard)
	local x = h.kit.explosion
	local e = entryOf(h)
	if not x or not e or h.exploded then
		return
	end
	if e.maxState < x.triggerState then
		return -- capped (protected volume / Indestructible): it can dent but never go off
	end
	e.damage = math.max(e.damage, EnvKit.damageForState(h.kit, x.triggerState))
	DestructionService.setState(e, x.triggerState)
end

-- ------------------------------------------------------------------------------------------------ registry
local function register(model: Instance)
	if not model:IsA("Model") or hazards[model] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	if not kit then
		return
	end
	hazards[model] = { model = model, kit = kit, exploded = false, valveDamage = 0, valveGone = false, loose = {},
		lastAttacker = nil, generation = 0 }
	model.Destroying:Connect(function()
		local h = hazards[model]
		hazards[model] = nil
		if h then
			for _, p in h.loose do
				p:Destroy()
			end
		end
	end)
end

-- Remember who last damaged a hazard, so its explosion is credited to them.
function HazardService.noteAttacker(model: Model, attacker: Player?)
	local h = hazards[model]
	if h and attacker then
		h.lastAttacker = attacker
	end
end

-- Hits that a hazard handles itself (valve box, shelf box). Returns true when consumed.
function HazardService.intercept(model: Model, part: BasePart, amount: number, pos: Vector3, normal: Vector3,
	attacker: Player?): boolean
	local h = hazards[model]
	if not h then
		return false
	end
	if attacker then
		h.lastAttacker = attacker
	end
	local propName = part:GetAttribute("PropName")
	if type(propName) == "string" then
		release(h, propName, amount, pos, -normal)
		return true
	end
	local v = h.kit.valve
	if v and not h.valveGone and part:GetAttribute("Attach") == v.attach then
		h.valveDamage += amount
		if h.valveDamage >= v.durability then
			detachValve(h, pos)
		end
		return true
	end
	return false
end

-- Environment passes its applyExplosion here (it requires this module, so it cannot be required back).
function HazardService.setExplodeHandler(fn: ExplodeFn?)
	explodeFn = fn
end

-- Dev / tests: set an explosive off, break a valve, collapse a shelf without weapons.
function HazardService.detonate(model: Model)
	local h = hazards[model]
	if h then
		trigger(h)
	end
end

function HazardService.breakValve(model: Model)
	local h = hazards[model]
	if h then
		detachValve(h, nil)
	end
end

function HazardService.looseCount(): number
	local n = 0
	for _, h in hazards do
		n += #h.loose
	end
	return n
end

function HazardService.count(): number
	local n = 0
	for _ in hazards do
		n += 1
	end
	return n
end

function HazardService.resetAll()
	for _, h in hazards do
		h.generation += 1
		h.exploded = false
		h.valveDamage = 0
		h.valveGone = false
		h.lastAttacker = nil
		for _, p in h.loose do
			p:Destroy()
		end
		table.clear(h.loose)
		local m = h.model
		for _, folderName in { "Visual", "Collision" } do
			local f = m:FindFirstChild(folderName)
			for _, c in (if f then f:GetChildren() else {}) do
				if c:GetAttribute("Detached") ~= nil then
					c:SetAttribute("Detached", nil)
				end
			end
		end
		m:SetAttribute("Burning", false)
		m:SetAttribute("Venting", false)
		if h.kit.electrical then
			ElectricalService.setPanel(m, 0)
		end
		local e = entryOf(h)
		if e then
			DestructionService.refresh(e)
		end
	end
end

function HazardService.start()
	local tag = EnvConfig.Tags.Hazard
	for _, m in CollectionService:GetTagged(tag) do
		register(m)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(register)
	DestructionService.StateChanged:Connect(function(m: Model, state: number, prev: number, _e: DestructionService.Entry)
		local h = hazards[m]
		if not h then
			-- built and damaged in the same frame (before the deferred tag signal): register now
			if CollectionService:HasTag(m, tag) then
				register(m)
				h = hazards[m]
			end
			if not h then
				return
			end
		end
		local kit = h.kit
		if kit.explosion and state >= kit.explosion.triggerState and prev < kit.explosion.triggerState then
			explode(h)
		end
		if kit.electrical then
			local el = kit.electrical
			local level = if state >= el.killState then 2 elseif el.flickerState > 0 and state >= el.flickerState then 1 else 0
			ElectricalService.setPanel(m, level)
			if level > 0 and state > prev then
				EnvNet.fx():FireAllClients("Spark", { pos = m:GetPivot() * el.position, at = now() })
			end
		end
		if kit.props and state == #kit.states and prev < state then
			releaseAll(h)
		end
	end)
end

-- Register synchronously (Environment.build), like DestructionService.register.
HazardService.register = register

return HazardService
