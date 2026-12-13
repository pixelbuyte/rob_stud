--!strict
-- Showroom-only geometry. Reuse a single decoded copy of each GLB between the
-- item cards, spotlight and full Armory. No published id or network request.
local data = require(script.Parent.GadgetGeometry)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Display = {}
local v = Vector3.new
type Spec = { center: Vector3, size: Vector3, color: Color3 }
local specs: { [string]: Spec } = {
	recon_pulse = { center = v(0, 0, -0.13225), size = v(0.5, 0.3, 0.2645), color = Color3.fromRGB(255, 142, 40) },
	warp_grapple = {
		center = v(0, 0.149, -0.0675),
		size = v(0.394, 0.298, 0.555),
		color = Color3.fromRGB(54, 226, 255),
	},
	kinetic_barrier = {
		center = v(0, -0.3786, -0.48),
		size = v(2.024, 0.8828, 1.16),
		color = Color3.fromRGB(97, 201, 255),
	},
	emp_overcharge = {
		center = v(0, 0.05375, 0.00675),
		size = v(0.5996, 0.4875, 0.4419),
		color = Color3.fromRGB(175, 118, 255),
	},
}
local templates: { [string]: MeshPart } = {}
local pending: { [string]: { Model } } = {}
local unavailable: { [string]: boolean } = {}

local function decode(id: string): MeshPart
	local codec = game:GetService("EncodingService")
	local bytes =
		codec:DecompressBuffer(codec:Base64Decode(buffer.fromstring(data[id])), Enum.CompressionAlgorithm.Zstd)
	local service = game:GetService("AssetService")
	local mesh = assert(service:CreateEditableMesh())
	local verts: { [number]: number } = {}
	local count = buffer.readu16(bytes, 0)
	for i = 0, count - 1 do
		local p = 2 + i * 6
		verts[i] = mesh:AddVertex(
			v(buffer.readi16(bytes, p), buffer.readi16(bytes, p + 2), buffer.readi16(bytes, p + 4)) / 10000
				- specs[id].center
		)
	end
	local colors: { [number]: number } = {}
	for p = 2 + count * 6, buffer.len(bytes) - 9, 9 do
		local face = mesh:AddTriangle(
			verts[buffer.readu16(bytes, p)],
			verts[buffer.readu16(bytes, p + 2)],
			verts[buffer.readu16(bytes, p + 4)]
		)
		local r, g, b = buffer.readu8(bytes, p + 6), buffer.readu8(bytes, p + 7), buffer.readu8(bytes, p + 8)
		local key = r * 65536 + g * 256 + b
		local color = colors[key] or mesh:AddColor(Color3.fromRGB(r, g, b), 1)
		colors[key] = color
		mesh:SetFaceColors(face, { color, color, color })
		local normal = mesh:AddNormal()
		mesh:SetFaceNormals(face, { normal, normal, normal })
	end
	local compact = service:CreateEditableMeshAsync(Content.fromObject(mesh), { FixedSize = true })
	if compact then
		mesh:Destroy()
		mesh = compact
	end
	local part = service:CreateMeshPartAsync(Content.fromObject(mesh))
	part.Name = "Showpiece"
	part.Anchored = true
	part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
	part.Color = Color3.new(1, 1, 1)
	return part
end

local function finish(model: Model, id: string)
	local mesh = templates[id]:Clone()
	mesh.CFrame = model:GetPivot() * CFrame.new(specs[id].center)
	mesh.Parent = model
	local proxy = model:FindFirstChild("Shell")
	if proxy then
		proxy:Destroy()
	end
end

local building = false
local function load(id: string)
	while building do
		task.wait()
	end
	building = true
	local ok, result = pcall(decode, id)
	building = false
	local queue = pending[id]
	pending[id] = nil
	if not ok then
		unavailable[id] = true
		warn("[Showroom] Using compact preview for", id, result)
		return
	end
	templates[id] = result
	for _, model in queue do
		if model.Parent and model.PrimaryPart then
			finish(model, id)
		end
	end
end

-- A compact silhouette also works when the device has no EditableMesh budget.
local function placeholder(model: Model, spec: Spec)
	local shell = Instance.new("Folder")
	shell.Name = "Shell"
	shell.Parent = model
	local function piece(size: Vector3, offset: Vector3, color: Color3)
		local part = Instance.new("Part")
		part.Anchored = true
		part.CanCollide, part.CanTouch, part.CanQuery = false, false, false
		part.Color = color
		part.Size = spec.size * size
		part.CFrame = CFrame.new(spec.center + spec.size * offset)
		part.Parent = shell
	end
	piece(v(0.82, 0.86, 0.93), Vector3.zero, Color3.fromRGB(37, 49, 68))
	for _, side in { -1, 1 } do
		piece(v(0.12, 1, 0.78), v(side * 0.44, 0, 0), Color3.fromRGB(81, 100, 127))
		piece(v(0.08, 0.7, 0.08), v(side * 0.31, 0, -0.46), spec.color)
	end
	piece(v(0.36, 0.12, 0.08), v(0, 0.14, -0.46), spec.color)
end

function Display.model(id: string): Model?
	local spec = specs[id]
	if not spec then
		return nil
	end
	local model = Instance.new("Model")
	model.Name = id
	local handle = Instance.new("Part")
	handle.Name = "Grip"
	handle.Size = v(0.05, 0.05, 0.05)
	handle.Transparency = 1
	handle.Anchored = true
	handle.CanCollide, handle.CanTouch, handle.CanQuery = false, false, false
	handle.Parent = model
	model.PrimaryPart = handle
	if templates[id] then
		finish(model, id)
	else
		placeholder(model, spec)
		if not unavailable[id] then
			if not pending[id] then
				pending[id] = {}
				task.defer(load, id)
			end
			table.insert(pending[id], model)
		end
	end
	return model
end

function Display.icon(parent: Instance, id: string, size: number, position: UDim2, anchor: Vector2?): ViewportFrame?
	local model = Display.model(id)
	if not model then
		return nil
	end
	local spec = specs[id]
	local frame: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "ItemIcon",
		Size = UDim2.fromOffset(size, size),
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = 3,
		Ambient = Color3.fromRGB(185, 196, 223),
		LightColor = Color3.fromRGB(247, 248, 255),
		LightDirection = v(-0.5, -0.8, 0.7),
	}, parent)
	model.Parent = frame
	local eye = v(0.55, 0.45, -1).Unit * spec.size.Magnitude * 1.55
	frame.CurrentCamera =
		Kit.new("Camera", { CFrame = CFrame.lookAt(spec.center + eye, spec.center), FieldOfView = 34 }, frame)
	return frame
end
return Display
