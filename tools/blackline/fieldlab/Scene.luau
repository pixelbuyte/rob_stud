--!strict
local Scene = {}
function Scene.build(world: Instance, C: any)
	local function group(name: string, parent: Instance): Model
		local g = Instance.new("Model")
		g.Name = name
		g.Parent = parent
		return g
	end
	local lab = group("FieldLab", world)
	local frame = group("Structure", lab)
	local panels = group("Panels", lab)
	local bots = group("Simulations", lab)
	local V = Vector3.new
	local function block(parent: Instance, name: string, size: Vector3, p: Vector3, color: Color3): Part
		local o = Instance.new("Part")
		o.Name = name
		o.Anchored = true
		o.Size = size
		o.CFrame = CFrame.new(p)
		o.Color = color
		o.Material = Enum.Material.SmoothPlastic
		o.TopSurface = Enum.SurfaceType.Smooth
		o.BottomSurface = Enum.SurfaceType.Smooth
		o.Parent = parent
		return o
	end
	local gray = Color3.fromRGB(127, 145, 158)
	local steel = Color3.fromRGB(48, 62, 78)
	local glass = Color3.fromRGB(37, 72, 99)
	local ground = block(lab, "Yard", V(160, 1, 140), V(0, -0.5, 12), Color3.fromRGB(68, 79, 90))
	ground.Material = Enum.Material.Concrete
	for _, k in { -1, 1 } do
		for i = 1, 8 do
			block(lab, "Lane", V(0.16, 0.025, 4), V(k * 13, 0.02, i * 6), C.Orange)
		end
		for i = 0, 5 do
			local crate =
				block(lab, "Freight", V(9, 8, 11), V(k * 36, 4, i * 12 - 17), if i % 2 == 0 then steel else gray)
			for j = -2, 2 do
				block(lab, "Rib", V(0.22, 8, 0.28), crate.CFrame.Position + V(-k * 4.52, 0, j * 2), C.Dark)
			end
		end
		block(frame, "Side", V(1, 22, 18), V(15.5 * k, 11, -9), gray)
		block(frame, "Post", V(4, 22, 1), V(14 * k, 11, 0), steel)
		block(frame, "Trim", V(0.26, 22, 0.3), V(12.22 * k, 11, 0.61), C.Dark)
		block(frame, "Lamp", V(2, 0.25, 0.22), V(14 * k, 16, 0.64), C.Orange).Material = Enum.Material.Neon
	end
	block(frame, "Back", V(32, 22, 0.6), V(0, 11, -18), steel)
	block(frame, "Roof", V(32.6, 0.6, 18.5), V(0, 22, -9), steel)
	block(frame, "Sill", V(24, 1, 0.55), V(0, 0.5, 0), steel)
	block(frame, "Glazing", V(24, 4.6, 0.6), V(0, 19.3, 0), glass)
	for x = -12, 12, 2 do
		block(frame, "Mullion", V(0.16, 4.6, 0.26), V(x, 19.3, 0.39), steel)
	end
	for x = -16, 16, 4 do
		block(frame, "Guard", V(0.13, 2, 0.12), V(x, 23.2, -0.2), C.Orange)
	end
	for _, y in { 22.85, 24.1 } do
		block(frame, "Rail", V(32, 0.13, 0.12), V(0, y, -0.2), C.Orange)
	end
	for _, p in frame:GetChildren() do
		p:SetAttribute("Support", true)
	end
	for col = 1, C.Columns do
		for row = 1, C.Rows do
			local o = block(
				panels,
				"Panel_" .. col .. "_" .. row,
				V(3.96, 3.96, 0.6),
				C.center(col, row),
				if (col + row) % 2 == 0 then gray else Color3.fromRGB(139, 156, 170)
			)
			o:SetAttribute("Breakable", true)
			o:SetAttribute("Column", col)
			o:SetAttribute("Row", row)
		end
	end
	for i, p in { V(-9, 3, 8), V(3, 3, 12), V(10, 3, 7) } do
		local ally = i == 3
		local m = group(if ally then "ALLY" else "SIM-0" .. i, bots)
		m:SetAttribute("TeamSafe", ally)
		local c = if ally then C.Ice else C.Red
		local body = block(m, "Core", V(2.2, 2.6, 1.4), p, steel)
		m.PrimaryPart = body
		block(m, "Head", V(1.55, 1.25, 1.55), p + V(0, 2, 0), C.Dark)
		block(m, "Display", V(1.25, 0.35, 0.12), p + V(0, 2, 0.8), c).Material = Enum.Material.Neon
		block(m, "Signal", V(1.6, 0.24, 0.12), p + V(0, 0.55, 0.76), c).Material = Enum.Material.Neon
		for _, k in { -1, 1 } do
			block(m, "Arm", V(0.63, 2.1, 1), p + V(1.48 * k, 0.18, 0), gray)
			block(m, "Foot", V(0.83, 1.7, 1.1), p + V(0.61 * k, -2.13, 0), C.Dark)
		end
	end
	return lab
end
return Scene
