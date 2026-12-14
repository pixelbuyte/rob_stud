--!strict
-- Builds a weapon Model from its rig data (docs/blackline/ASSET_CONTRACT.md):
--   Handle (invisible root, sits exactly on the Grip socket)
--     Motor6D per part (Body, Mag, Glow, Bolt/Slide/Pump, ...), C0 = the part's real pivot, so
--       setting motor.Transform swings or slides the part about its hinge
--     Attachment per socket (Grip, Support, Muzzle, Sight, MagWell, Eject, Charm, Tip, ...)
-- Mesh path: ReplicatedStorage.BlacklineAssets.<...>.<asset> (imported Blender GLB) together with
-- Weapons.RigData.<asset> (generated from <asset>.rig.json by tools/blackline/rig2luau.mjs).
-- Proxy path: ProxyRigs boxes, same names, pivots and sockets. Used until the mesh exists.
-- Blender (x, y, z) -> Roblox (-x, z, y): front (-Y) becomes -Z (LookVector), right (-X) becomes +X.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local ProxyRigs = require(script.Parent.ProxyRigs)
local Registry = require(script.Parent.Registry)

type RigData = ProxyRigs.RigData
type Vec = ProxyRigs.Vec

export type Built = {
	model: Model,
	handle: BasePart,
	parts: { [string]: BasePart },
	motors: { [string]: Motor6D },
	sockets: { [string]: Attachment },
	rig: RigData,
	usingMesh: boolean,
}

local RigBuilder = {}

function RigBuilder.toRoblox(v: Vec): Vector3
	return Vector3.new(-v[1], v[3], v[2])
end

local toRoblox = RigBuilder.toRoblox

local function centerOf(lo: Vec, hi: Vec): Vector3
	return toRoblox({ (lo[1] + hi[1]) / 2, (lo[2] + hi[2]) / 2, (lo[3] + hi[3]) / 2 })
end

local function sizeOf(lo: Vec, hi: Vec): Vector3
	return Vector3.new(math.abs(hi[1] - lo[1]), math.abs(hi[3] - lo[3]), math.abs(hi[2] - lo[2]))
end

local function color(v: Vec?): Color3
	if v == nil then
		return Color3.fromRGB(43, 45, 49)
	end
	return Color3.fromRGB(v[1], v[2], v[3])
end

-- Rig data generated from the Blender rig.json, if the asset has been exported.
function RigBuilder.meshRig(asset: string): RigData?
	local folder = script.Parent:FindFirstChild("RigData")
	local module = if folder then folder:FindFirstChild(asset) else nil
	if module and module:IsA("ModuleScript") then
		local ok, data = pcall(require, module)
		if ok and typeof(data) == "table" then
			return data :: any
		end
	end
	return nil
end

function RigBuilder.template(asset: string): Model?
	local root = ReplicatedStorage:FindFirstChild("BlacklineAssets")
	if root == nil then
		return nil
	end
	local found = root:FindFirstChild(asset, true)
	if found and found:IsA("Model") and found:FindFirstChild("Body", true) then
		return found
	end
	return nil
end

-- The rig whose sockets the built model will carry (mesh rig when the mesh can be used).
function RigBuilder.rigFor(asset: string): (RigData?, Model?)
	local mesh = RigBuilder.meshRig(asset)
	local template = RigBuilder.template(asset)
	if mesh and template then
		return mesh, template
	end
	return ProxyRigs.get(asset), nil
end

local function prepare(part: BasePart)
	part.Anchored = false
	part.CanCollide = false
	part.CanQuery = false -- never blocks or receives shots
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = false
end

-- Where each template part sits relative to the Grip, handling both import orientations:
-- "raw" importer output (Blender x,y,z -> -x,z,y) and maps that were turned back 180 degrees.
local function templateFrames(template: Model, rig: RigData): { [string]: CFrame }?
	local body = template:FindFirstChild("Body", true)
	local bodyInfo = rig.parts.Body
	if not (body and body:IsA("BasePart") and bodyInfo) then
		return nil
	end
	local bodyCenter = centerOf(bodyInfo.bboxMin, bodyInfo.bboxMax)
	local flip = CFrame.Angles(0, math.pi, 0)
	local useFlip = template:GetAttribute("BlacklineAxes") == "fixed"
	-- Detect the orientation from a second part when there is one.
	for name, info in rig.parts do
		if name ~= "Body" then
			local other = template:FindFirstChild(name, true)
			if other and other:IsA("BasePart") then
				local expected = centerOf(info.bboxMin, info.bboxMax) - bodyCenter
				if expected.Magnitude > 0.05 then
					local actual = other.Position - body.Position
					local raw = (actual - expected).Magnitude
					local flipped = (actual - flip:VectorToWorldSpace(expected)).Magnitude
					useFlip = flipped < raw
					break
				end
			end
		end
	end
	local rotation = if useFlip then flip else CFrame.identity
	local gripPos = body.Position - rotation:VectorToWorldSpace(bodyCenter)
	local grip = CFrame.new(gripPos) * rotation
	local frames: { [string]: CFrame } = {}
	for name in rig.parts do
		local part = template:FindFirstChild(name, true)
		if part and part:IsA("BasePart") then
			frames[name] = grip:ToObjectSpace(part.CFrame)
		end
	end
	return frames
end

export type BuildOptions = {
	glowColor: Color3?,
}

function RigBuilder.build(asset: string, options: BuildOptions?): Built
	local rig, template = RigBuilder.rigFor(asset)
	assert(rig, "[Blackline] no rig for " .. asset)

	local model = Instance.new("Model")
	model.Name = asset
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	handle.CFrame = CFrame.identity
	prepare(handle)
	handle.Parent = model
	model.PrimaryPart = handle

	local parts: { [string]: BasePart } = {}
	local frames: { [string]: CFrame } = {}
	local usingMesh = false

	if template then
		local found = templateFrames(template, rig)
		if found then
			usingMesh = true
			for name, frame in found do
				local source = template:FindFirstChild(name, true) :: BasePart
				local clone = source:Clone()
				for _, child in clone:GetChildren() do
					if child:IsA("JointInstance") or child:IsA("WeldConstraint") or child:IsA("LuaSourceContainer") then
						child:Destroy()
					end
				end
				clone.Name = name
				clone.CFrame = frame
				prepare(clone)
				clone.Parent = model
				parts[name] = clone
				frames[name] = frame
			end
		end
	end

	if not usingMesh then
		-- Proxy boxes: the first box of each part is the part; the rest weld to it.
		for _, box in rig.proxyBoxes or {} do
			local p = Instance.new("Part")
			p.Size = sizeOf(box.min, box.max)
			p.CFrame = CFrame.new(centerOf(box.min, box.max))
			p.Color = color(box.color)
			p.Material = if box.neon then Enum.Material.Neon else Enum.Material.SmoothPlastic
			p.TopSurface = Enum.SurfaceType.Smooth
			p.BottomSurface = Enum.SurfaceType.Smooth
			prepare(p)
			local main = parts[box.part]
			if main == nil then
				p.Name = box.part
				parts[box.part] = p
				frames[box.part] = p.CFrame
			else
				p.Name = box.part .. "Piece"
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = main
				weld.Part1 = p
				weld.Parent = p
			end
			p.Parent = model
		end
	end

	local motors: { [string]: Motor6D } = {}
	for name, info in rig.parts do
		local part = parts[name]
		if part then
			local pivot = CFrame.new(toRoblox(info.pivot))
			local motor = Instance.new("Motor6D")
			motor.Name = name
			motor.Part0 = handle
			motor.Part1 = part
			motor.C0 = pivot
			motor.C1 = frames[name]:Inverse() * pivot
			motor.Parent = handle
			motors[name] = motor
			-- Any emissive part (Glow, Screen, the axe's Crystal, the baton's Coil, lenses, light bars)
			-- carries a glowColor in its rig data; the importer leaves those untextured and grey.
			if name == "Glow" or name == "Screen" or info.glowColor ~= nil then
				part.Material = Enum.Material.Neon
				local glow = (options and options.glowColor) or (if info.glowColor then color(info.glowColor) else nil)
				if glow then
					part.Color = glow
					for _, child in part:GetDescendants() do
						if child:IsA("BasePart") then
							child.Color = glow
						end
					end
				end
				local look = part:FindFirstChildOfClass("SurfaceAppearance")
				if look then
					look:Destroy() -- Neon reads the part colour; a texture would hide it
				end
			end
		end
	end

	local sockets: { [string]: Attachment } = {}
	for name, v in rig.sockets do
		local attachment = Instance.new("Attachment")
		attachment.Name = name
		attachment.Position = toRoblox(v)
		attachment.Parent = handle
		sockets[name] = attachment
	end

	return {
		model = model,
		handle = handle,
		parts = parts,
		motors = motors,
		sockets = sockets,
		rig = rig,
		usingMesh = usingMesh,
	}
end

-- Third-person aim convergence (gun hold): the barrel points at the spot HOLD_CONVERGE studs down
-- the aim line from the eyes, so a tracer from the muzzle to the hit leaves along the barrel.
local HOLD_CONVERGE = 40
local EYE_ABOVE_SHOULDER = 1 -- R15: eyes (head centre) above the hold's shoulder pivot, studs

-- Third-person hold, relative to the UpperTorso: a pivot on the shoulder line, the aim pitch,
-- then the weapon out in front. Shared so every client can re-pose other players' weapons.
-- Guns are turned (a degree or two) so the barrel meets the eye's aim line HOLD_CONVERGE out.
function RigBuilder.worldHoldC0(def: Registry.Def, pitch: number): CFrame
	local shoulder = CFrame.new(0, 0.5, 0)
	local aim = CFrame.Angles(math.clamp(pitch, -1.45, 1.45), 0, 0) -- never straight up/down (lookAt)
	if def.slot == "Melee" then
		return shoulder * aim * CFrame.new(0.85, -0.95, -0.75) * CFrame.Angles(math.rad(-25), 0, 0)
	end
	local out: Vector3
	if def.category == "Sidearm" then
		out = Vector3.new(0.15, -0.25, -1.45)
	else
		-- Close to the chest so a blocky R15 left arm (about 2.4 studs) reaches the Support socket
		-- 1.2-1.6 studs ahead of the Grip.
		out = Vector3.new(0.32, -0.32, -0.55)
	end
	local grip = aim:PointToWorldSpace(out)
	local target = Vector3.new(0, EYE_ABOVE_SHOULDER, 0) + aim.LookVector * HOLD_CONVERGE
	return shoulder * CFrame.lookAt(grip, target)
end

return RigBuilder
