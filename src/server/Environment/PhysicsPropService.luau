--!strict
-- Loose physics props (EnvProp: chairs, crates, bins ...). Server-owned, budgeted, clamped.
--
--   * A prop rests ANCHORED. Touching it (character), shooting it or an explosion wakes it: it is unanchored, the
--     server takes network ownership (clients can't fling it), and it joins the awake list.
--   * At most EnvConfig.Props.MaxAwake props simulate at once; waking one more re-anchors the oldest.
--   * Every awake prop has its linear / angular velocity clamped each step (no prop can launch a player), and is
--     re-anchored after resting SleepAnchorSeconds or after MaxAwakeSeconds.
--   * Props never wake inside an EnvProtected volume (spawns stay clean); reset() puts every prop back home.
-- All parts of a prop are welded to its Root; visuals are massless, collision boxes carry the mass.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)

local C = EnvConfig.Props
local T = EnvConfig.Tags

type Prop = {
	model: Model,
	root: BasePart,
	parts: { BasePart },
	home: CFrame,
	awake: boolean,
	wokeAt: number,
	restSince: number?,
	lastTouch: number,
}

local PhysicsPropService = {}

local props: { [Model]: Prop } = {}
local awake: { Prop } = {}

-- Protected volumes keep CanQuery off (they must not block shots), so test the point against each box directly.
local function inProtected(pos: Vector3): boolean
	for _, v in CollectionService:GetTagged(T.Protected) do
		if v:IsA("BasePart") then
			local lp = v.CFrame:PointToObjectSpace(pos)
			local h = v.Size / 2
			if math.abs(lp.X) <= h.X and math.abs(lp.Y) <= h.Y and math.abs(lp.Z) <= h.Z then
				return true
			end
		end
	end
	return false
end

local function setAnchored(p: Prop, anchored: boolean)
	for _, part in p.parts do
		part.Anchored = anchored
	end
	if not anchored then
		pcall(function()
			p.root:SetNetworkOwner(nil)
		end)
	end
end

local function sleep(p: Prop)
	if not p.awake then
		return
	end
	p.awake = false
	p.restSince = nil
	local i = table.find(awake, p)
	if i then
		table.remove(awake, i)
	end
	p.root.AssemblyLinearVelocity = Vector3.zero
	p.root.AssemblyAngularVelocity = Vector3.zero
	setAnchored(p, true)
end

local function wake(p: Prop): boolean
	if p.awake then
		p.wokeAt = os.clock()
		return true
	end
	if p.model:GetAttribute("Frozen") == true or inProtected(p.root.Position) then
		return false
	end
	if #awake >= C.MaxAwake then
		sleep(awake[1]) -- oldest first
	end
	p.awake = true
	p.wokeAt = os.clock()
	p.restSince = nil
	table.insert(awake, p)
	setAnchored(p, false)
	return true
end

local function isCharacterPart(hit: BasePart): boolean
	local m = hit:FindFirstAncestorOfClass("Model")
	return m ~= nil and m:FindFirstChildOfClass("Humanoid") ~= nil
end

function PhysicsPropService.register(model: Model)
	if props[model] then
		return
	end
	local root = model.PrimaryPart or model:FindFirstChild("Root")
	if not (root and root:IsA("BasePart")) then
		return
	end
	local parts: { BasePart } = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(parts, d)
			if d ~= root then
				local w = Instance.new("WeldConstraint")
				w.Part0 = root
				w.Part1 = d
				w.Parent = d
			end
			d.CollisionGroup = C.CollisionGroup
			local inCollision = d.Parent ~= nil and d.Parent.Name == "Collision"
			if not inCollision then
				d.Massless = true
			end
			d.Anchored = true
		end
	end
	root.Massless = false
	local p: Prop = { model = model, root = root, parts = parts, home = model:GetPivot(), awake = false, wokeAt = 0,
		restSince = nil, lastTouch = 0 }
	props[model] = p
	model:SetAttribute("Home", p.home)
	if C.WakeOnTouch then
		local col = model:FindFirstChild("Collision")
		for _, b in (if col then col:GetChildren() else {}) do
			if b:IsA("BasePart") then
				b.CanTouch = true
				b.Touched:Connect(function(hit)
					local t = os.clock()
					if t - p.lastTouch < 0.4 or not isCharacterPart(hit) then
						return
					end
					p.lastTouch = t
					wake(p)
				end)
			end
		end
	end
	model.Destroying:Connect(function()
		PhysicsPropService.unregister(model)
	end)
end

function PhysicsPropService.unregister(model: Model)
	local p = props[model]
	if not p then
		return
	end
	local i = table.find(awake, p)
	if i then
		table.remove(awake, i)
	end
	props[model] = nil
end

-- Wake a registered prop (HazardService: shelf boxes released by a collapse). Returns false when it may not wake.
function PhysicsPropService.wake(model: Model): boolean
	local p = props[model]
	return p ~= nil and wake(p)
end

function PhysicsPropService.isProp(model: Model): boolean
	return props[model] ~= nil
end

-- Bullet / explosion push. amount is post-validation damage; dir is the shot direction (or away from a blast).
function PhysicsPropService.hit(model: Model, amount: number, pos: Vector3, dir: Vector3)
	local p = props[model]
	if not p or not wake(p) then
		return
	end
	local mass = math.max(p.root.AssemblyMass, 0.5)
	local speed = math.min(C.MaxImpulseSpeed, amount * C.ImpulsePerDamage / mass)
	local d = if dir.Magnitude > 1e-3 then dir.Unit else Vector3.yAxis
	p.root:ApplyImpulseAtPosition(d * speed * mass, pos)
end

function PhysicsPropService.resetAll()
	for _, p in props do
		sleep(p)
		p.model:PivotTo(p.home)
		setAnchored(p, true)
	end
	table.clear(awake)
end

function PhysicsPropService.awakeCount(): number
	return #awake
end

local accum = 0
local function step(dt: number)
	accum += dt
	local t = os.clock()
	for i = #awake, 1, -1 do
		local p = awake[i]
		if not p.root.Parent then
			table.remove(awake, i)
			continue
		end
		local v = p.root.AssemblyLinearVelocity
		if v.Magnitude > C.MaxLinearSpeed then
			p.root.AssemblyLinearVelocity = v.Unit * C.MaxLinearSpeed
		end
		local w = p.root.AssemblyAngularVelocity
		if w.Magnitude > C.MaxAngularSpeed then
			p.root.AssemblyAngularVelocity = w.Unit * C.MaxAngularSpeed
		end
		if accum < 0.1 then
			continue
		end
		if v.Magnitude < C.RestSpeed and w.Magnitude < C.RestSpeed then
			p.restSince = p.restSince or t
		else
			p.restSince = nil
		end
		if (p.restSince and t - p.restSince > C.SleepAnchorSeconds) or t - p.wokeAt > C.MaxAwakeSeconds
			or p.root.Position.Y < Workspace.FallenPartsDestroyHeight + 20 then
			if p.root.Position.Y < Workspace.FallenPartsDestroyHeight + 20 then
				p.model:PivotTo(p.home)
			end
			sleep(p)
		end
	end
	if accum >= 0.1 then
		accum = 0
	end
end

function PhysicsPropService.init()
	for _, g in { C.CollisionGroup, C.DebrisCollisionGroup } do
		if not Workspace:IsCollisionGroupRegistered(g) then
			Workspace:RegisterCollisionGroup(g)
		end
	end
	Workspace:CollisionGroupSetCollidable(C.CollisionGroup, C.DebrisCollisionGroup, false)
end

function PhysicsPropService.start()
	for _, m in CollectionService:GetTagged(T.Prop) do
		if m:IsA("Model") then
			PhysicsPropService.register(m)
		end
	end
	CollectionService:GetInstanceAddedSignal(T.Prop):Connect(function(m)
		if m:IsA("Model") then
			PhysicsPropService.register(m)
		end
	end)
	CollectionService:GetInstanceRemovedSignal(T.Prop):Connect(function(m)
		if m:IsA("Model") then
			PhysicsPropService.unregister(m)
		end
	end)
	RunService.Heartbeat:Connect(step)
end

return PhysicsPropService
