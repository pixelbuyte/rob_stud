--!strict
-- Builds the NIGHTSHIFT bike as a Studio-part model (until a Blender mesh is imported to
-- ReplicatedStorage.BlacklineAssets.Vehicles.Nightshift, which is used instead when present).
-- Look from the reference sheets: graphite hull, brushed dark metal, restrained orange accents,
-- hubless wheels with an orange ring, smoked canopy, two side gun pods with orange lenses.
-- Model space: pivot on the ground under the centre, front toward -Z, 1 unit = 1 stud.
-- Children the systems rely on: Root (PrimaryPart, invisible), Seat (Seat), Pod_L / Pod_R with a
-- Muzzle attachment, Light_Tail (team colour). Every part is anchored; hull parts are CanQuery so
-- shots hit the bike, CanCollide off (the bike's own sweep keeps it out of walls).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local BikeModel = {}

local GRAPHITE = Color3.fromRGB(34, 36, 40)
local DARK_METAL = Color3.fromRGB(58, 61, 66)
local PADDING = Color3.fromRGB(20, 21, 24)
local ORANGE = Color3.fromRGB(255, 106, 26)
local GLASS = Color3.fromRGB(28, 32, 38)

local function part(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material?, shape: Enum.PartType?): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.SmoothPlastic
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true
	p.CastShadow = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

local function wedge(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3): BasePart
	local p = Instance.new("WedgePart")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true
	p.Parent = model
	return p
end

local function wheel(model: Model, tag: string, z: number)
	local axle = CFrame.new(0, 1.55, z)
	part(model, "Wheel_" .. tag .. "_Tyre", Vector3.new(0.95, 3.1, 3.1), axle, PADDING, Enum.Material.Fabric, Enum.PartType.Cylinder)
	part(model, "Wheel_" .. tag .. "_Ring", Vector3.new(0.99, 2.3, 2.3), axle, ORANGE, Enum.Material.Neon, Enum.PartType.Cylinder)
	part(model, "Wheel_" .. tag .. "_Hub", Vector3.new(1.03, 2.05, 2.05), axle, GRAPHITE, Enum.Material.Metal, Enum.PartType.Cylinder)
	-- The open centre of a hubless wheel reads as a dark hole from the side.
	part(model, "Wheel_" .. tag .. "_Void", Vector3.new(1.07, 1.45, 1.45), axle, Color3.fromRGB(8, 8, 10), Enum.Material.SmoothPlastic, Enum.PartType.Cylinder)
end

local function pod(model: Model, side: number)
	local tag = if side > 0 then "R" else "L"
	local base = CFrame.new(side * 1.28, 1.95, -0.6)
	local body = part(model, "Pod_" .. tag, Vector3.new(0.72, 0.62, 1.5), base, GRAPHITE, Enum.Material.Metal)
	part(model, "Pod_" .. tag .. "_Plate", Vector3.new(0.12, 0.5, 0.9), base * CFrame.new(-side * 0.38, 0, 0.1), DARK_METAL, Enum.Material.Metal)
	part(model, "Pod_" .. tag .. "_Lens", Vector3.new(0.4, 0.3, 0.06), base * CFrame.new(0, 0, -0.77), ORANGE, Enum.Material.Neon)
	part(model, "Pod_" .. tag .. "_Stripe", Vector3.new(0.06, 0.08, 1.1), base * CFrame.new(side * 0.37, 0.18, 0), ORANGE, Enum.Material.Neon)
	local muzzle = Instance.new("Attachment")
	muzzle.Name = "Muzzle"
	muzzle.Position = Vector3.new(0, 0, -0.85)
	muzzle.Parent = body
end

-- An imported mesh model wins; otherwise the part build. `team` colours the tail light.
function BikeModel.build(teamColor: Color3?): Model
	local assets = ReplicatedStorage:FindFirstChild("BlacklineAssets")
	local vehicles = assets and assets:FindFirstChild("Vehicles")
	local imported = vehicles and vehicles:FindFirstChild("Nightshift")
	if imported and imported:IsA("Model") and imported:FindFirstChild("Seat", true) and imported.PrimaryPart then
		local copy = imported:Clone()
		local light = copy:FindFirstChild("Light_Tail", true)
		if light and light:IsA("BasePart") and teamColor then
			light.Color = teamColor
		end
		return copy
	end

	local model = Instance.new("Model")
	model.Name = "Nightshift"
	local root = part(model, "Root", Vector3.new(2, 0.4, 8.5), CFrame.new(0, 0.2, 0), GRAPHITE)
	root.Transparency = 1
	root.CanQuery = false
	root.PivotOffset = CFrame.new(0, -0.2, 0)
	model.PrimaryPart = root

	wheel(model, "F", -3.25)
	wheel(model, "R", 3.25)

	-- Frame and hull: long low fairing toward the front wheel, tank, seat, raised tail.
	part(model, "Belly", Vector3.new(1.0, 0.5, 5.6), CFrame.new(0, 1.15, 0), PADDING, Enum.Material.Metal)
	part(model, "Hull_Mid", Vector3.new(1.55, 1.25, 3.2), CFrame.new(0, 2.45, -0.4), GRAPHITE, Enum.Material.SmoothPlastic)
	wedge(model, "Hull_Front", Vector3.new(1.5, 1.2, 2.6), CFrame.new(0, 2.4, -3.0) * CFrame.Angles(0, math.pi, 0), GRAPHITE)
	wedge(model, "Hull_FrontLow", Vector3.new(1.3, 0.7, 1.6), CFrame.new(0, 1.55, -2.65) * CFrame.Angles(0, math.pi, 0), DARK_METAL)
	part(model, "Tank", Vector3.new(1.3, 0.55, 2.0), CFrame.new(0, 3.3, -0.7), DARK_METAL, Enum.Material.Metal)
	part(model, "Canopy", Vector3.new(1.15, 0.12, 2.1), CFrame.new(0, 3.55, -2.1) * CFrame.Angles(math.rad(22), 0, 0), GLASS, Enum.Material.Glass).Transparency = 0.25
	for side = -1, 1, 2 do
		local s = side
		part(model, "SidePanel_" .. (if s > 0 then "R" else "L"), Vector3.new(0.14, 1.05, 3.0), CFrame.new(s * 0.84, 2.25, -0.6), DARK_METAL, Enum.Material.Metal)
		part(model, "Accent_" .. (if s > 0 then "R" else "L"), Vector3.new(0.05, 0.1, 3.4), CFrame.new(s * 0.92, 2.95, -0.8), ORANGE, Enum.Material.Neon)
		for i = 0, 3 do
			part(model, "Vent_" .. (if s > 0 then "R" else "L") .. i, Vector3.new(0.05, 0.07, 0.75), CFrame.new(s * 0.92, 1.75 + i * 0.16, 0.55), ORANGE, Enum.Material.Neon)
		end
		part(model, "Swingarm_" .. (if s > 0 then "R" else "L"), Vector3.new(0.22, 0.42, 3.2), CFrame.new(s * 0.62, 1.6, 1.75), PADDING, Enum.Material.Metal)
		part(model, "Fork_" .. (if s > 0 then "R" else "L"), Vector3.new(0.22, 0.4, 2.3), CFrame.new(s * 0.62, 2.15, -2.55) * CFrame.Angles(math.rad(-30), 0, 0), PADDING, Enum.Material.Metal)
		pod(model, s)
	end
	part(model, "Engine", Vector3.new(1.25, 1.1, 1.1), CFrame.new(0, 1.85, 1.0), DARK_METAL, Enum.Material.DiamondPlate)
	local seat = Instance.new("Seat")
	seat.Name = "Seat"
	seat.Size = Vector3.new(1.15, 0.35, 1.7)
	seat.CFrame = CFrame.new(0, 3.05, 1.05)
	seat.Color = PADDING
	seat.Material = Enum.Material.Fabric
	seat.Anchored = true
	seat.CanCollide = false
	seat.CanTouch = false -- only the server seats a rider (Seat:Sit); walking into it does nothing
	seat.CanQuery = true
	seat.Parent = model
	part(model, "Tail", Vector3.new(1.1, 0.55, 2.0), CFrame.new(0, 3.35, 2.75) * CFrame.Angles(math.rad(-6), 0, 0), GRAPHITE, Enum.Material.SmoothPlastic)
	part(model, "TailAccent", Vector3.new(1.12, 0.06, 1.2), CFrame.new(0, 3.66, 2.55), ORANGE, Enum.Material.Neon)
	local tail = part(model, "Light_Tail", Vector3.new(0.7, 0.12, 0.06), CFrame.new(0, 3.35, 3.78), teamColor or ORANGE, Enum.Material.Neon)
	tail.CanQuery = false
	local head = part(model, "Light_Head", Vector3.new(0.7, 0.12, 0.08), CFrame.new(0, 2.15, -4.25), Color3.fromRGB(255, 225, 190), Enum.Material.Neon)
	head.CanQuery = false
	local beam = Instance.new("SpotLight")
	beam.Brightness = 3
	beam.Range = 34
	beam.Angle = 50
	beam.Face = Enum.NormalId.Front
	beam.Color = Color3.fromRGB(255, 225, 190)
	beam.Parent = head
	part(model, "Handlebar", Vector3.new(2.1, 0.16, 0.16), CFrame.new(0, 3.7, -1.15), PADDING, Enum.Material.Metal, Enum.PartType.Cylinder).CFrame = CFrame.new(0, 3.7, -1.15)
	return model
end

return BikeModel
