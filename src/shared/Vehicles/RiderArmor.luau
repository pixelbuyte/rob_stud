--!strict
-- NIGHTSHIFT rider armor plates (reference sheet "RIDER ARMOR"): graphite composite plates with brushed
-- dark-metal faces and a restrained orange accent on the chest, both thighs and both shins.
-- The server welds them on while a player rides and sets the Armor attribute; plates read the state:
--   Intact   (> 66%)  accent on
--   Used     (> 0)    accent dimmed (clients add the pulse)
--   Depleted (0)      plates come off
-- Plates are massless, non-colliding and not queryable, so shots still resolve against the body.

local RiderArmor = {}

RiderArmor.FOLDER = "RiderArmor"

local GRAPHITE = Color3.fromRGB(34, 36, 40)
local DARK_METAL = Color3.fromRGB(70, 73, 78)
local ORANGE = Color3.fromRGB(255, 106, 26)
local ORANGE_DIM = Color3.fromRGB(120, 52, 16)

type PlateSpec = { body: { string }, name: string, size: Vector3, offset: CFrame }

-- R15 part first, R6 fallback second. Offsets sit the plate on the front of the limb.
local PLATES: { PlateSpec } = {
	{ body = { "UpperTorso", "Torso" }, name = "Chest", size = Vector3.new(1.25, 0.75, 0.2), offset = CFrame.new(0, 0.15, -0.55) },
	{ body = { "LeftUpperLeg", "Left Leg" }, name = "Thigh_L", size = Vector3.new(0.72, 0.9, 0.22), offset = CFrame.new(0, 0.05, -0.48) },
	{ body = { "RightUpperLeg", "Right Leg" }, name = "Thigh_R", size = Vector3.new(0.72, 0.9, 0.22), offset = CFrame.new(0, 0.05, -0.48) },
	{ body = { "LeftLowerLeg" }, name = "Shin_L", size = Vector3.new(0.66, 0.8, 0.22), offset = CFrame.new(0, 0.05, -0.45) },
	{ body = { "RightLowerLeg" }, name = "Shin_R", size = Vector3.new(0.66, 0.8, 0.22), offset = CFrame.new(0, 0.05, -0.45) },
}

local function plainPart(name: string, size: Vector3, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

local function weld(a: BasePart, b: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0 = a
	w.Part1 = b
	w.Parent = b
end

-- Welds the plates onto a character (idempotent). Returns the folder.
function RiderArmor.attach(character: Model): Folder
	local existing = character:FindFirstChild(RiderArmor.FOLDER)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local folder = Instance.new("Folder")
	folder.Name = RiderArmor.FOLDER
	for _, spec in PLATES do
		local limb: BasePart? = nil
		for _, name in spec.body do
			local found = character:FindFirstChild(name)
			if found and found:IsA("BasePart") then
				limb = found
				break
			end
		end
		if limb then
			local cf = limb.CFrame * spec.offset
			local plate = plainPart("Plate_" .. spec.name, spec.size, GRAPHITE, Enum.Material.SmoothPlastic)
			plate.CFrame = cf
			local face = plainPart("Face_" .. spec.name, spec.size * Vector3.new(0.8, 0.72, 0.4), DARK_METAL, Enum.Material.Metal)
			face.CFrame = cf * CFrame.new(0, 0, -spec.size.Z * 0.45)
			local accent = plainPart("Accent_" .. spec.name, Vector3.new(spec.size.X * 0.5, 0.07, 0.05), ORANGE, Enum.Material.Neon)
			accent.CFrame = cf * CFrame.new(0, spec.size.Y * 0.28, -spec.size.Z * 0.62)
			for _, p in { plate, face, accent } do
				weld(limb, p)
				p.Parent = folder
			end
		end
	end
	folder.Parent = character
	return folder
end

function RiderArmor.detach(character: Model)
	local folder = character:FindFirstChild(RiderArmor.FOLDER)
	if folder then
		folder:Destroy()
	end
end

-- Paints the plates for a state ("Intact" | "Used" | "Depleted").
function RiderArmor.paint(character: Model, state: string)
	local folder = character:FindFirstChild(RiderArmor.FOLDER)
	if folder == nil then
		return
	end
	for _, p in folder:GetChildren() do
		if p:IsA("BasePart") then
			if state == "Depleted" then
				p.Transparency = 1
			else
				p.Transparency = 0
				if p.Name:sub(1, 7) == "Accent_" then
					p.Color = if state == "Intact" then ORANGE else ORANGE_DIM
					p.Material = if state == "Intact" then Enum.Material.Neon else Enum.Material.SmoothPlastic
				end
			end
		end
	end
end

return RiderArmor
