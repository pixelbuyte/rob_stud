--!strict
-- [RoofGnawer] Placeholder model for the Monastery rooftop dragon (a winged stone gargoyle-dragon:
-- grey body, bat wings, purple eyes, a leather saddle). RoofGnawerSystem builds one per round.
--
-- Layout (pivot = Root = the ground point under the belly, facing -Z / LookVector):
--   Root        anchored, invisible, PrimaryPart. Every visual part hangs off it through Motor6Ds, so
--               the client can animate them (Motor6D.Transform is local): "BodyJoint" (Root -> Torso,
--               crouch), "NeckJoint" (Torso -> Head, flame windup), "WingLJoint" / "WingRJoint" (wings).
--   Visual      Model holding every visual part: CanQuery / CanCollide / CanTouch off, Massless.
--               The root model carries VisualKit = Config.RoofGnawer.VisualKit. If
--               ServerStorage.CrosswireCreatures has a Model with that name, it replaces the placeholder
--               visuals (welded to Root at its pivot) and gameplay is unchanged.
--   Hitbox, HitboxHead   anchored, invisible, CanQuery on: the only parts shots can hit.
--   Seat        anchored Seat on the back (the visible saddle). Only the server seats a rider (CanTouch off).
--               Has an Attachment "Saddle" for the claim prompt and the billboard.
-- Nothing in the model collides with players.

local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage.CrosswireShared.Config)
local EyeRestore = require(ReplicatedStorage.CrosswireShared.Util.EyeRestore) -- [Creator] D21a

local RoofGnawerModel = {}

local CFG = Config.RoofGnawer

local function basePart(
	name: string,
	size: Vector3,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	className: string?
): BasePart
	local p = Instance.new((className or "Part") :: any) :: BasePart
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function weld(part0: BasePart, part1: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = part0
	w.Part1 = part1
	w.Parent = part1
end

local function motor(name: string, part0: BasePart, part1: BasePart, c0: CFrame): Motor6D
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0 = part0
	m.Part1 = part1
	m.C0 = c0
	m.C1 = CFrame.identity
	m.Parent = part0
	return m
end

-- A part placed at `offset` from `anchor` (in the anchor's space) and welded to it.
local function attach(
	anchor: BasePart,
	name: string,
	size: Vector3,
	offset: CFrame,
	color: Color3,
	material: Enum.Material,
	parent: Instance,
	className: string?
): BasePart
	local p = basePart(name, size, color, material, parent, className)
	p.CFrame = anchor.CFrame * offset
	weld(anchor, p)
	return p
end

local function wing(torso: BasePart, side: number, visual: Instance)
	local stone = CFG.StoneColor
	local skin = CFG.WingColor
	local name = if side < 0 then "WingL" else "WingR"
	local rootPart = basePart(name, Vector3.new(0.8, 0.8, 0.8), stone, Enum.Material.Slate, visual)
	rootPart.CFrame = torso.CFrame * CFrame.new(1.7 * side, 1.3, -1.2)
	motor(name .. "Joint", torso, rootPart, CFrame.new(1.7 * side, 1.3, -1.2))
	-- Arm bone out to the side, membrane behind it, three finger spars.
	attach(
		rootPart,
		name .. "_Arm",
		Vector3.new(7, 0.45, 0.55),
		CFrame.new(3.4 * side, 0.6, 0) * CFrame.Angles(0, 0, math.rad(12) * side),
		stone,
		Enum.Material.Slate,
		visual
	)
	attach(
		rootPart,
		name .. "_Membrane",
		Vector3.new(6.6, 0.12, 4.2),
		CFrame.new(3.6 * side, 0.45, 2.1) * CFrame.Angles(0, 0, math.rad(12) * side),
		skin,
		Enum.Material.Fabric,
		visual
	)
	attach(
		rootPart,
		name .. "_Tip",
		Vector3.new(0.4, 0.4, 5),
		CFrame.new(6.9 * side, 1.3, 2.2) * CFrame.Angles(math.rad(-8), 0, 0),
		stone,
		Enum.Material.Slate,
		visual
	)
	for i = 1, 3 do
		local x = (1.6 + i * 1.6) * side
		attach(
			rootPart,
			name .. "_Spar" .. i,
			Vector3.new(0.22, 0.22, 4.3),
			CFrame.new(x, 0.35 + i * 0.25, 2.2),
			stone,
			Enum.Material.Slate,
			visual
		)
	end
end

local function placeholder(root: BasePart, visual: Model)
	local stone = CFG.StoneColor
	local torso = basePart("Torso", Vector3.new(4, 3.2, 6.6), stone, Enum.Material.Slate, visual)
	torso.CFrame = root.CFrame * CFrame.new(0, 4.4, 0)
	motor("BodyJoint", root, torso, CFrame.new(0, 4.4, 0))
	attach(torso, "Chest", Vector3.new(3.6, 3.2, 2.6), CFrame.new(0, 0.35, -3.1), stone, Enum.Material.Slate, visual)
	attach(torso, "Hip", Vector3.new(3.4, 2.6, 2.4), CFrame.new(0, -0.1, 3), stone, Enum.Material.Slate, visual)
	attach(
		torso,
		"Spine",
		Vector3.new(0.7, 0.6, 6.4),
		CFrame.new(0, 1.75, 0.2),
		CFG.WingColor,
		Enum.Material.Slate,
		visual
	)
	attach(
		torso,
		"NeckBase",
		Vector3.new(1.7, 1.7, 2.4),
		CFrame.new(0, 1.3, -4.6) * CFrame.Angles(math.rad(28), 0, 0),
		stone,
		Enum.Material.Slate,
		visual
	)
	-- Head on its own joint (the flame windup rears it back).
	local head = basePart("Head", Vector3.new(2.4, 2, 2.6), stone, Enum.Material.Slate, visual)
	head.CFrame = torso.CFrame * CFrame.new(0, 2.3, -5.8)
	motor("NeckJoint", torso, head, CFrame.new(0, 2.3, -5.8))
	attach(head, "Snout", Vector3.new(1.6, 1.1, 1.9), CFrame.new(0, -0.35, -2), stone, Enum.Material.Slate, visual)
	attach(head, "Jaw", Vector3.new(1.4, 0.4, 1.7), CFrame.new(0, -1, -1.6), CFG.WingColor, Enum.Material.Slate, visual)
	for _, s in { -1, 1 } do
		attach(
			head,
			(if s < 0 then "EarL" else "EarR"),
			Vector3.new(0.35, 1.9, 1.1),
			CFrame.new(0.85 * s, 1.5, 0.4) * CFrame.Angles(math.rad(-15), 0, math.rad(-18) * s),
			stone,
			Enum.Material.Slate,
			visual,
			"WedgePart"
		)
		local eye = attach(
			head,
			(if s < 0 then "EyeL" else "EyeR"),
			Vector3.new(0.5, 0.32, 0.2),
			CFrame.new(0.62 * s, 0.25, -1.31),
			CFG.EyeColor,
			Enum.Material.Neon,
			visual
		)
		eye.CastShadow = false
		attach(
			head,
			(if s < 0 then "FangL" else "FangR"),
			Vector3.new(0.18, 0.5, 0.18),
			CFrame.new(0.45 * s, -0.95, -2.7),
			Color3.fromRGB(220, 214, 200),
			Enum.Material.SmoothPlastic,
			visual
		)
	end
	local mouth = Instance.new("Attachment")
	mouth.Name = "Mouth"
	mouth.Position = Vector3.new(0, -0.5, -3)
	mouth.Parent = head
	local glow = Instance.new("PointLight")
	glow.Name = "EyeGlow"
	glow.Color = CFG.EyeColor
	glow.Range = 8
	glow.Brightness = 1.4
	glow.Parent = head
	-- Legs (crouched gargoyle stance) and claws.
	for _, leg in { { -1, -2.7 }, { 1, -2.7 }, { -1, 2.5 }, { 1, 2.5 } } do
		local x, z = leg[1] * 1.6, leg[2]
		attach(
			torso,
			"Leg",
			Vector3.new(1.1, 3.4, 1.3),
			CFrame.new(x, -2.4, z) * CFrame.Angles(math.rad(if z < 0 then -10 else 12), 0, 0),
			stone,
			Enum.Material.Slate,
			visual
		)
		attach(
			torso,
			"Claw",
			Vector3.new(1.3, 0.5, 1.8),
			CFrame.new(x, -4.15, z - 0.4),
			CFG.WingColor,
			Enum.Material.Slate,
			visual
		)
	end
	-- Tail: three tapering segments and a barb.
	attach(
		torso,
		"Tail1",
		Vector3.new(1.2, 1, 2.6),
		CFrame.new(0, -0.2, 4.9) * CFrame.Angles(math.rad(-10), 0, 0),
		stone,
		Enum.Material.Slate,
		visual
	)
	attach(
		torso,
		"Tail2",
		Vector3.new(0.9, 0.8, 2.6),
		CFrame.new(0, -0.8, 7.2) * CFrame.Angles(math.rad(-16), 0, 0),
		stone,
		Enum.Material.Slate,
		visual
	)
	attach(
		torso,
		"Tail3",
		Vector3.new(0.6, 0.6, 2.4),
		CFrame.new(0, -1.5, 9.4) * CFrame.Angles(math.rad(-20), 0, 0),
		stone,
		Enum.Material.Slate,
		visual
	)
	attach(
		torso,
		"TailBarb",
		Vector3.new(0.3, 1.2, 1.4),
		CFrame.new(0, -1.9, 10.9),
		CFG.WingColor,
		Enum.Material.Slate,
		visual,
		"WedgePart"
	)
	wing(torso, -1, visual)
	wing(torso, 1, visual)
end

-- A real mesh (ServerStorage.CrosswireCreatures.<VisualKit>), welded to Root at its pivot. Returns
-- true when it was used.
local function importedVisual(root: BasePart, visual: Model): boolean
	local library = ServerStorage:FindFirstChild("CrosswireCreatures")
	local source = if library then library:FindFirstChild(CFG.VisualKit) else nil
	if not (source and source:IsA("Model")) then
		return false
	end
	local copy = source:Clone()
	copy:PivotTo(root.CFrame)
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			weld(root, d)
		end
	end
	copy.Parent = visual
	-- [Creator] D21a (CREATOR_MODE.md 5.13): an imported kit keeps the placeholder's glowing eyes and
	-- the "EyeGlow" light RoofGnawerController dims during Recovery (it looks under the "Head" part).
	local restored = EyeRestore.apply(copy, CFG.EyeColor, "RoofGnawer")
	local head: BasePart? = nil
	for _, d in copy:GetDescendants() do
		if d.Name == EyeRestore.LightName and d:IsA("PointLight") then
			d:Destroy() -- one eye light only: the EyeGlow below, which Recovery dims
		elseif head == nil and d.Name == "Head" and d:IsA("BasePart") then
			head = d :: BasePart
		end
	end
	if restored == 0 and head then
		for _, s in { -1, 1 } do
			local eye = basePart(if s < 0 then "EyeL" else "EyeR", Vector3.new(0.5, 0.32, 0.2), CFG.EyeColor, Enum.Material.Neon, copy)
			eye.CastShadow = false
			eye.CFrame = head.CFrame * CFrame.new(0.62 * s, 0.25, -1.31)
			weld(head, eye)
		end
	end
	local glow = Instance.new("PointLight")
	glow.Name = "EyeGlow"
	glow.Color = CFG.EyeColor
	glow.Range = 8
	glow.Brightness = 1.4
	-- Where the controller looks: the first descendant named "Head" (a Bone or Attachment counts).
	local found = copy:FindFirstChild("Head", true)
	glow.Parent = if found and (found:IsA("BasePart") or found:IsA("Attachment")) then found else head or root
	return true
end

-- Builds the model at `pivot` (not parented).
function RoofGnawerModel.build(pivot: CFrame): Model
	local model = Instance.new("Model")
	model.Name = "RoofGnawer"
	model:SetAttribute("VisualKit", CFG.VisualKit)

	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(1, 1, 1)
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CFrame = pivot
	root.Parent = model
	model.PrimaryPart = root

	local visual = Instance.new("Model")
	visual.Name = "Visual"
	visual.Parent = model
	if not importedVisual(root, visual) then
		placeholder(root, visual)
	end

	local function hitbox(name: string, size: Vector3, offset: CFrame)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Transparency = 1
		p.Anchored = true
		p.CanCollide = false
		p.CanTouch = false
		p.CanQuery = true
		p.CFrame = pivot * offset
		p.Parent = model
	end
	hitbox("Hitbox", Vector3.new(4.6, 4.4, 9.4), CFrame.new(0, 4.2, 0.4))
	hitbox("HitboxHead", Vector3.new(3, 3, 4.2), CFrame.new(0, 6.4, -6.4))

	local seat = Instance.new("Seat")
	seat.Name = "Seat"
	seat.Size = Vector3.new(2.2, 0.5, 2.6)
	seat.Color = CFG.SaddleColor
	seat.Material = Enum.Material.Leather
	seat.Anchored = true
	seat.CanCollide = false
	seat.CanTouch = false -- only the server seats a rider (Seat:Sit)
	seat.CanQuery = false
	seat.CFrame = pivot * CFrame.new(0, 6.25, -0.8)
	seat.Parent = model
	local saddle = Instance.new("Attachment")
	saddle.Name = "Saddle"
	saddle.Position = Vector3.new(0, 1, 0)
	saddle.Parent = seat
	local horn = Instance.new("Part")
	horn.Name = "SaddleHorn"
	horn.Size = Vector3.new(0.5, 0.7, 0.5)
	horn.Color = CFG.SaddleColor
	horn.Material = Enum.Material.Leather
	horn.Anchored = true
	horn.CanCollide = false
	horn.CanTouch = false
	horn.CanQuery = false
	horn.CFrame = seat.CFrame * CFrame.new(0, 0.55, -1.1)
	horn.Parent = model
	for _, s in { -1, 1 } do
		local strap = Instance.new("Part")
		strap.Name = "Strap"
		strap.Size = Vector3.new(0.2, 3.2, 0.6)
		strap.Color = Color3.fromRGB(60, 40, 26)
		strap.Material = Enum.Material.Leather
		strap.Anchored = true
		strap.CanCollide = false
		strap.CanTouch = false
		strap.CanQuery = false
		strap.CFrame = seat.CFrame * CFrame.new(2.05 * s, -1.6, 0)
		strap.Parent = model
	end

	return model
end

return RoofGnawerModel
