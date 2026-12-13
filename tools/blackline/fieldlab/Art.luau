--!strict
local geometry = require(script.Parent.Geometry)
local encoder = game:GetService("EncodingService")
local assets = game:GetService("AssetService")
local Players = game:GetService("Players")
local Art = {}
local function read(name: string)
	local data = encoder:DecompressBuffer(
		encoder:Base64Decode(buffer.fromstring(geometry[name])),
		Enum.CompressionAlgorithm.Zstd
	)
	local mesh = assert(assets:CreateEditableMesh())
	local verts = {}
	local n = buffer.readu16(data, 0)
	for i = 0, n - 1 do
		local o = 14 + 6 * i
		verts[i] = mesh:AddVertex(
			Vector3.new(buffer.readi16(data, o), buffer.readi16(data, o + 2), buffer.readi16(data, o + 4)) / 1000
		)
	end
	for i = 14 + 6 * n, buffer.len(data) - 9, 9 do
		local face = mesh:AddTriangle(
			verts[buffer.readu16(data, i)],
			verts[buffer.readu16(data, i + 2)],
			verts[buffer.readu16(data, i + 4)]
		)
		local color = mesh:AddColor(
			Color3.fromRGB(buffer.readu8(data, i + 6), buffer.readu8(data, i + 7), buffer.readu8(data, i + 8)),
			1
		)
		mesh:SetFaceColors(face, { color, color, color })
		local normal = mesh:AddNormal()
		mesh:SetFaceNormals(face, { normal, normal, normal })
	end
	local part = assets:CreateMeshPartAsync(Content.fromObject(mesh))
	part.Name = name
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.Color = Color3.new(1, 1, 1)
	part.CFrame = CFrame.new(buffer.readf32(data, 2), buffer.readf32(data, 6), buffer.readf32(data, 10))
	return part
end
function Art.start(lab: Instance)
	local structure = read("destructionBody")
	structure.CFrame = CFrame.Angles(0, math.pi, 0) * structure.CFrame
	structure.Anchored = true
	structure.Parent = lab
	for _, p in lab.Structure:GetChildren() do
		if p:IsA("BasePart") then
			p.LocalTransparencyModifier = 1
		end
	end
	local body = read("gadgetsBody")
	local glow = read("gadgetsGlow")
	glow.Material = Enum.Material.Neon
	local function watch(p: Player)
		local function update()
			local char = p.Character
			local head = char and char:FindFirstChild("Head")
			if not char or not head or not head:IsA("BasePart") then
				return
			end
			local old = char:FindFirstChild("ReconGoggles")
			if old then
				old:Destroy()
			end
			if not p:GetAttribute("Visor") then
				return
			end
			local m = Instance.new("Model")
			m.Name = "ReconGoggles"
			for _, src in { body, glow } do
				local part = src:Clone()
				part.Massless = true
				part.CastShadow = false
				part.CFrame = head.CFrame * CFrame.new(0.91, 0.055, -0.12) * src.CFrame
				local joint = Instance.new("WeldConstraint")
				joint.Part0 = head
				joint.Part1 = part
				joint.Parent = part
				part.Parent = m
			end
			m.Parent = char
		end
		p:GetAttributeChangedSignal("Visor"):Connect(update)
		p.CharacterAdded:Connect(function(char)
			char:WaitForChild("Head", 6)
			update()
		end)
		update()
	end
	Players.PlayerAdded:Connect(watch)
	for _, p in Players:GetPlayers() do
		watch(p)
	end
end
return Art
