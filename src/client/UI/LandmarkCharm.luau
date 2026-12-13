--!strict
-- The same non-interactive miniature is used in the Armory, the Operators viewport and HQ.
local Progression = require(game:GetService("ReplicatedStorage").CrosswireShared.Progression)
local Charm = {}
local steel = Color3.fromRGB(92, 103, 123)
local dark = Color3.fromRGB(31, 34, 46)
local gold = Color3.fromRGB(242, 191, 111)

function Charm.build(id: string): Model?
	local item = Progression.shopItem(id)
	if item and item.collection == "Companions" then
		local pet = require(game:GetService("ReplicatedStorage").CrosswireShared.PortFauna).create(id:sub(5), nil)
		pet:ScaleTo(if id == "pet_Aerie" then .14 else .23)
		return pet
	end
	if not item or item.kind ~= "Charm" or item.collection ~= "Landmarks" or not item.color then
		return nil
	end
	local accent = item.color
	local model = Instance.new("Model")
	model.Name = id
	local function piece(name: string, size: Vector3, at: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
		local part = Instance.new("Part")
		part.Name = name
		part.Size = size
		part.CFrame = at
		part.Color = color
		part.Material = material
		part.Shape = shape or Enum.PartType.Block
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.Parent = model
		return part
	end
	local metal, glow = Enum.Material.Metal, Enum.Material.Neon
	local axis = CFrame.Angles(0, math.pi / 2, 0)
	local function disc(name: string, diameter: number, depth: number, color: Color3, material: Enum.Material)
		return piece(name, Vector3.new(depth, diameter, diameter), axis, color, material, Enum.PartType.Cylinder)
	end
	local rim = disc("Rim", 1.2, .13, steel, metal)
	model.PrimaryPart = rim
	disc("Enamel", 1.10, .16, dark, Enum.Material.SmoothPlastic)
	piece("Bail", Vector3.new(.16, .21, .12), CFrame.new(0, .63, 0), gold, metal)
	piece("Eye", Vector3.new(.16, .29, .29), CFrame.new(0, .76, 0) * axis, steel, metal, Enum.PartType.Cylinder)
	piece("Inlay", Vector3.new(.17, .15, .15), CFrame.new(0, .76, 0) * axis, dark, metal, Enum.PartType.Cylinder)
	if id == "charm_ember_core" then
		local diamond = CFrame.Angles(0, 0, math.pi / 4)
		piece("Bezel", Vector3.new(.69, .69, .20), diamond, gold, metal)
		piece("Lava", Vector3.new(.55, .55, .22), diamond, accent, glow)
		piece("Obsidian", Vector3.new(.36, .36, .25), diamond, dark, metal)
		piece("Spark", Vector3.new(.20, .20, .27), diamond, accent, glow)
		for i = 0, 3 do
			local at = CFrame.Angles(0, 0, math.pi * (.25 + i * .5)) * CFrame.new(0, .42, 0)
			piece("Stud", Vector3.new(.09, .09, .19), at, gold, metal)
		end
	elseif id == "charm_frost_star" then
		for i = 0, 5 do
			local radial = CFrame.Angles(0, 0, math.pi * i / 3)
			piece("Spoke", Vector3.new(.065, .46, .21), radial * CFrame.new(0, .25, 0), accent, glow)
			piece("Ice", Vector3.new(.16, .16, .23), radial * CFrame.new(0, .38, 0) * CFrame.Angles(0, 0, math.pi / 4), accent, glow)
		end
		disc("Hub", .34, .25, steel, metal)
		disc("Crystal", .20, .29, Color3.fromRGB(212, 249, 255), glow)
	else
		for i = 0, 4 do
			local at = CFrame.Angles(0, 0, 2 * math.pi * i / 5) * CFrame.new(0, .31, 0)
			piece("Petal", Vector3.new(.225, .40, .24), at, accent, glow, Enum.PartType.Ball)
			piece("Vein", Vector3.new(.04, .21, .25), at, gold, metal)
		end
		disc("Corolla", .37, .28, gold, metal)
		disc("Seed", .21, .30, dark, metal)
	end
	rim.PivotOffset = axis:Inverse()
	return model
end

function Charm.position(model: Model, torso: BasePart)
	model:PivotTo(torso.CFrame * CFrame.new(-torso.Size.X * .25, torso.Size.Y * .1, -torso.Size.Z * .5 - .08))
end

return Charm
