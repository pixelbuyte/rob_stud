--!strict
-- Builds one live environment module (wall, window, door, prop, lamp, ...) from kit data.
--
--   Model <kitId>                 tags by role, attributes KitId / EnvId / State / Durability / MaxDurability / ...
--     Root     (Part)             invisible anchor at the module origin (PrimaryPart)
--     Hinge    (Part)             doors only: the hinge line; leaf parts are posed relative to it
--     Visual   (Folder)           one Folder per kit part; each holds the imported MeshPart (or box proxies)
--                                 CanCollide/CanQuery/CanTouch off: visuals never block shots or players
--     Collision(Folder)           invisible Parts from rig.json boxes, named S<state>_<n> / Static_<n>; only the
--                                 active state's boxes collide and are queryable (shots resolve to these)
--     Sockets  (Attachments under Root / Hinge)
--
-- Imported meshes are looked up in ReplicatedStorage.EnvKitMeshes.<kitId>.<PartName>. Until the GLBs are imported,
-- every visual is a box proxy: state parts use that state's collision boxes (so a breach visibly opens), others
-- use their bounding box. Either way the collision is identical, so gameplay can be tested before any import.

local CollectionService = game:GetService("CollectionService")
local HttpService = game:GetService("HttpService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Shared.EnvConfig)
local EnvKit = require(Shared.EnvKit)

type Kit = EnvKit.Kit

export type BuildOptions = {
	parent: Instance?,
	name: string?,
	envId: string?,
	group: string?, -- electrical group (switch <-> lamps <-> alarm)
	dynamic: boolean?, -- unanchored physics prop (chair, crate)
	indestructible: boolean?, -- caps destruction at the last blocking state
}

local KitBuilder = {}

local DENSITY = { concrete = 2.4, brick = 1.9, plaster = 1.2, wood = 0.55, glass = 2.4, metal = 3.0, plastic = 0.7 }

local function plainPart(name: string, size: Vector3, cf: CFrame, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = size
	p.CFrame = cf
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function visualFlags(p: BasePart)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
end

local function partBase(kit: Kit, partName: string, rootCF: CFrame, hingeCF: CFrame?): (CFrame, CFrame?)
	-- returns (world CFrame of the part's bbox centre, offset from the hinge for leaf parts)
	local kp = kit.parts[partName]
	if kp.attach == "Leaf" and hingeCF and kit.hinge then
		local offset = CFrame.new(kp.centre - kit.hinge.pivot)
		return hingeCF * offset, offset
	end
	return rootCF * CFrame.new(kp.centre), nil
end

local function proxyBoxesFor(kit: Kit, partName: string): { EnvKit.Box }?
	-- a state part's proxy is the union of that state's collision boxes
	for _, s in kit.states do
		if table.find(s.parts, partName) and #s.collision > 0 then
			return s.collision
		end
	end
	return nil
end

local function buildVisual(kit: Kit, partName: string, folder: Folder, rootCF: CFrame, hingeCF: CFrame?)
	local kp = kit.parts[partName]
	local cf, leafOffset = partBase(kit, partName, rootCF, hingeCF)
	local cat = kit.materialCategory
	local template = EnvKit.meshTemplate(kit.id, partName)
	local made: { BasePart } = {}
	if template then
		local m = template:Clone()
		m.Name = partName
		-- the template is posed in module space (origin at 0,0,0): keep its exact orientation and offset
		if leafOffset and kit.hinge and hingeCF then
			local off = CFrame.new(-kit.hinge.pivot) * template.CFrame
			m.CFrame = hingeCF * off
			m:SetAttribute("LeafOffset", off)
		else
			m.CFrame = rootCF * template.CFrame
		end
		if kp.transparency then
			m.Transparency = kp.transparency
		end
		visualFlags(m)
		m.Parent = folder
		table.insert(made, m)
	else
		local boxes = if kp.role == "state" then proxyBoxesFor(kit, partName) else nil
		local glass = cat == "glass" and kp.role ~= "static"
		if boxes then
			for i, b in boxes do
				local p = Instance.new("Part")
				p.Name = partName .. "_" .. i
				p.Size = b.size
				local att = b.attach
				if att == "Leaf" and hingeCF and kit.hinge then
					local off = CFrame.new(-kit.hinge.pivot) * b.cf
					p.CFrame = hingeCF * off
					p:SetAttribute("LeafOffset", off)
				else
					p.CFrame = rootCF * b.cf
				end
				p.Material = EnvConfig.CategoryMaterial[cat] or Enum.Material.Concrete
				p.Color = EnvConfig.CategoryColor[cat] or Color3.new(0.5, 0.5, 0.5)
				p.Transparency = kp.transparency or (if glass then 0.55 else 0)
				visualFlags(p)
				p.Parent = folder
				table.insert(made, p)
			end
		else
			local p = Instance.new("Part")
			p.Name = partName
			p.Size = kp.size
			p.CFrame = cf
			local isGlow = kp.glowColor ~= nil
			p.Material = if isGlow then Enum.Material.Neon else (EnvConfig.CategoryMaterial[cat] or Enum.Material.Concrete)
			p.Color = kp.glowColor or EnvConfig.CategoryColor[cat] or Color3.new(0.5, 0.5, 0.5)
			p.Transparency = kp.transparency or (if glass then 0.55 else 0)
			visualFlags(p)
			p.Parent = folder
			table.insert(made, p)
		end
	end
	for _, p in made do
		p:SetAttribute("BaseTransparency", p.Transparency)
		if leafOffset and p:GetAttribute("LeafOffset") == nil then
			p:SetAttribute("LeafOffset", leafOffset)
		end
		if kp.glowColor then
			p.Material = Enum.Material.Neon
			p.Color = kp.glowColor
			p:SetAttribute("Glow", true)
		end
	end
end

local function buildBox(b: EnvKit.Box, name: string, stateIndex: number, folder: Folder, kit: Kit, rootCF: CFrame,
	hingeCF: CFrame?): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = b.size
	if b.attach == "Leaf" and hingeCF and kit.hinge then
		local off = CFrame.new(-kit.hinge.pivot) * b.cf
		p.CFrame = hingeCF * off
		p:SetAttribute("LeafOffset", off)
	else
		p.CFrame = rootCF * b.cf
	end
	p.Anchored = true
	p.Transparency = 1
	p.CastShadow = false
	p.CanTouch = false
	p.CanCollide = false -- DestructionService enables the active state
	p.CanQuery = false
	p.Material = EnvConfig.CategoryMaterial[kit.materialCategory] or Enum.Material.Concrete
	p:SetAttribute("StateIndex", stateIndex) -- 0 = static (always on)
	p:SetAttribute("Collide", b.collide ~= false)
	p:SetAttribute("Query", b.query ~= false)
	p:SetAttribute("Attach", b.attach) -- HazardService detaches a valve's boxes by this
	p.Parent = folder
	return p
end

function KitBuilder.build(kitId: string, cf: CFrame, opts: BuildOptions?): Model?
	local o: BuildOptions = opts or {}
	local kit = EnvKit.get(kitId)
	if not kit then
		warn("[Env] unknown kit " .. kitId .. " (run rig_to_luau.mjs after the Blender export)")
		return nil
	end
	local model = Instance.new("Model")
	model.Name = o.name or kitId
	local root = plainPart("Root", Vector3.new(0.5, 0.5, 0.5), cf, model)
	model.PrimaryPart = root
	local hingeCF: CFrame? = nil
	if kit.hinge then
		hingeCF = cf * CFrame.new(kit.hinge.pivot)
		plainPart("Hinge", Vector3.new(0.3, 0.3, 0.3), hingeCF :: CFrame, model)
	end

	local visual = Instance.new("Folder")
	visual.Name = "Visual"
	visual.Parent = model
	for name, kp in kit.parts do
		if kp.role == "debris" then
			continue
		end
		local f = Instance.new("Folder")
		f.Name = name
		f:SetAttribute("Role", kp.role)
		f:SetAttribute("ShowIn", table.concat(kp.showIn, ","))
		f:SetAttribute("Attach", kp.attach or "Root")
		f.Parent = visual
		buildVisual(kit, name, f, cf, hingeCF)
	end

	local col = Instance.new("Folder")
	col.Name = "Collision"
	col.Parent = model
	for si, s in kit.states do
		for bi, b in s.collision do
			buildBox(b, ("S%d_%d"):format(si, bi), si, col, kit, cf, hingeCF)
		end
	end
	for bi, b in kit.staticCollision do
		buildBox(b, ("Static_%d"):format(bi), 0, col, kit, cf, hingeCF)
	end
	-- loose shelf props: one always-on box each, so they block and take hits while they sit on the shelf; HazardService
	-- turns a box into a physics prop (and marks this one Detached) when it is hit or the shelf collapses
	for _, pr in kit.props or {} do
		local b: EnvKit.Box = { cf = CFrame.new(pr.centre) * CFrame.Angles(0, math.rad(pr.yaw), 0), size = pr.size, attach = "Root" }
		local p = buildBox(b, "Prop_" .. pr.name, 0, col, kit, cf, hingeCF)
		p:SetAttribute("PropName", pr.name)
		p.Material = Enum.Material.Cardboard
	end

	for name, pos in kit.sockets do
		local a = Instance.new("Attachment")
		a.Name = "S_" .. name
		a.Position = pos
		a.Parent = root
	end

	model:SetAttribute("KitId", kitId)
	model:SetAttribute("EnvId", o.envId or HttpService:GenerateGUID(false))
	model:SetAttribute("Material", kit.materialCategory)
	if kit.exposed then
		model:SetAttribute("Exposed", kit.exposed)
	end
	model:SetAttribute("MaxDurability", kit.maxDurability)
	model:SetAttribute("Durability", kit.maxDurability)
	model:SetAttribute("State", kit.resetState)
	model:SetAttribute("StateAt", 0)
	if o.group then
		model:SetAttribute("Group", o.group)
	end
	if o.indestructible then
		model:SetAttribute("Indestructible", true)
	end
	model:SetAttribute("Home", cf)
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic

	local T = EnvConfig.Tags
	if #kit.states > 1 then
		CollectionService:AddTag(model, T.Destructible) -- DestructionService enables the active state's boxes
	else
		-- single-state kits (room shell, chair): collision is fixed, enable it now
		for _, b in col:GetChildren() do
			if b:IsA("BasePart") then
				local si = b:GetAttribute("StateIndex")
				local on = si == 0 or si == 1
				b.CanCollide = on and b:GetAttribute("Collide") ~= false
				b.CanQuery = on and b:GetAttribute("Query") ~= false
			end
		end
	end
	if kit.hinge then
		CollectionService:AddTag(model, T.Door)
	end
	if kit.toggle then
		CollectionService:AddTag(model, T.Switch)
	end
	if kit.light or kit.kind == "lamp" then
		CollectionService:AddTag(model, T.Lamp)
	end
	if kit.explosion or kit.valve or kit.electrical or kit.props then
		CollectionService:AddTag(model, T.Hazard)
	end
	if kit.cover then
		model:SetAttribute("CoverHeight", kit.cover.height)
		CollectionService:AddTag(model, T.Cover)
	end
	if kit.parts.Drawer then
		CollectionService:AddTag(model, T.Drawer)
	end
	if o.dynamic then
		model:SetAttribute("Dynamic", true)
		CollectionService:AddTag(model, T.Prop)
		local ph = kit.physics
		local density = if ph then ph.density else (DENSITY[kit.materialCategory] or 1)
		for _, d in col:GetChildren() do
			if d:IsA("BasePart") then
				d.CustomPhysicalProperties = PhysicalProperties.new(density, if ph then ph.friction else 0.5,
					if ph then ph.elasticity else 0.2)
			end
		end
	end
	if kit.pan then
		-- a panning head (security camera): every part / box attached to the pan joint stores its offset from the
		-- PanPivot frame; CameraService (hit boxes) and the client CameraFx (visuals) pose them from EnvKit.panAngle
		local pivotCF = cf * CFrame.new(kit.pan.pivot)
		plainPart("PanPivot", Vector3.new(0.2, 0.2, 0.2), pivotCF, model)
		local function mark(folder: Instance)
			for _, d in folder:GetDescendants() do
				if d:IsA("BasePart") then
					d:SetAttribute("PanOffset", pivotCF:ToObjectSpace(d.CFrame))
				end
			end
		end
		for _, f in visual:GetChildren() do
			if f:GetAttribute("Attach") == kit.pan.attach then
				mark(f)
			end
		end
		for _, b in col:GetChildren() do
			if b:IsA("BasePart") and b:GetAttribute("Attach") == kit.pan.attach then
				b:SetAttribute("PanOffset", pivotCF:ToObjectSpace(b.CFrame))
			end
		end
		model:SetAttribute("PanPhase", math.random() * 20)
		CollectionService:AddTag(model, T.Camera)
	end
	model.Parent = o.parent
	return model
end

-- Debris template for clients: the imported chunk mesh, or a box of the chunk's size.
function KitBuilder.debrisTemplate(kitId: string, name: string, size: Vector3): BasePart
	local m = EnvKit.meshTemplate(kitId, name)
	if m then
		return m:Clone()
	end
	local p = Instance.new("Part")
	p.Size = size
	return p
end

return KitBuilder
