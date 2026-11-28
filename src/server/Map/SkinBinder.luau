--!strict
-- Attaches Blender kit meshes to graybox parts that carry a `Skin` attribute.
--
-- Gameplay parts stay authoritative for collision and shot queries. Skins are anchored,
-- non-colliding, CanQuery=false children of the part they dress, so a moving deck or
-- shutter carries its skin with it (Model:PivotTo moves every descendant part): the
-- visible mesh and the functional geometry always change together.
--
-- Kit location: ServerStorage.CrosswireKit (or ReplicatedStorage.CrosswireKit), one child
-- per module named exactly like the Blender module (WallPanel, BridgeDeckSkin, ...).
-- A module is a Model (as the 3D Importer creates it) or a single MeshPart. Sub-parts named
-- "<Module>_<Role>" get the Roblox look for that role from Config.Kit.Roles.
--
-- The binder tolerates import settings: meshes are scaled to the gameplay part, so unit
-- scale does not matter, and the module front is detected from where the detail roles
-- (Neon/Enamel/Sign/Glass) sit relative to the backing roles along the depth axis.
--
-- Part attributes read here:
--   Skin       module name (required)
--   SkinMode   "Tile" (repeat along the long horizontal axis), "Grid" (floor tiles repeated
--              across X and Z on the top face, unscaled vertically) or "Fit" (one stretched copy)
--   SkinTint   Color3 for the Neon role (team teal/amber, switch magenta, ...)
--   SkinFace   optional Vector3 world direction the module front should face (Tile mode)
--   GrayboxDetail (on child parts) hidden while the parent is skinned

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Config = require(ReplicatedStorage:WaitForChild("CrosswireShared"):WaitForChild("Config"))

type Entry = { part: BasePart, offset: CFrame, role: string? }
export type TemplateInfo = {
	entries: { Entry },
	size: Vector3,
	center: Vector3,
	flipped: boolean,
}

local SKIN_FOLDER = "Skin"
-- Measured from the kit (role bbox centers along the depth axis): detail roles sit on the
-- display face, backing roles on or behind the module's center plane.
local DETAIL_ROLES: { [string]: boolean } = { Neon = true, Enamel = true, Sign = true, Glass = true, Hazard = true }
local BACKING_ROLES: { [string]: boolean } = {
	Concrete = true,
	Metal = true,
	Dark = true,
	Paint = true,
	Grate = true,
	Rust = true,
	Stone = true,
	Blue = true,
	Terracotta = true,
}
local MAP_CENTER = Vector3.zero

local SkinBinder = {}
local cache: { [Instance]: TemplateInfo } = {}

function SkinBinder.getKit(): Instance?
	return ServerStorage:FindFirstChild(Config.Kit.FolderName) or ReplicatedStorage:FindFirstChild(Config.Kit.FolderName)
end

function SkinBinder.roleOf(name: string): string?
	local role = string.match(name, "_(%a+)[%.%d]*$")
	if role and Config.Kit.Roles[role] then
		return role
	end
	return nil
end

local function collectParts(template: Instance): { BasePart }
	local parts: { BasePart } = {}
	if template:IsA("BasePart") then
		table.insert(parts, template)
	end
	for _, descendant in template:GetDescendants() do
		if descendant:IsA("BasePart") then
			table.insert(parts, descendant)
		end
	end
	return parts
end

-- Measures an imported module: world AABB, detected front, and per-part offsets in module space.
function SkinBinder.analyze(template: Instance): TemplateInfo?
	local cached = cache[template]
	if cached then
		return cached
	end
	local parts = collectParts(template)
	if #parts == 0 then
		return nil
	end

	local minV = Vector3.new(math.huge, math.huge, math.huge)
	local maxV = -minV
	for _, p in parts do
		local half = p.Size / 2
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local corner = p.CFrame:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
					minV = minV:Min(corner)
					maxV = maxV:Max(corner)
				end
			end
		end
	end
	local center = (minV + maxV) / 2
	local size = maxV - minV

	-- Front detection: Roblox Parts face -Z. If the detail roles sit on +Z, turn the module 180°.
	local detailZ, detailCount, backZ, backCount = 0, 0, 0, 0
	for _, p in parts do
		local role = SkinBinder.roleOf(p.Name)
		if role and DETAIL_ROLES[role] then
			detailZ += p.Position.Z
			detailCount += 1
		elseif role and BACKING_ROLES[role] then
			backZ += p.Position.Z
			backCount += 1
		end
	end
	local flipped = false
	if detailCount > 0 and backCount > 0 then
		local delta = detailZ / detailCount - backZ / backCount
		flipped = delta > 0.02 * math.max(size.Z, 0.1)
	end

	local frame = CFrame.new(center) * (if flipped then CFrame.Angles(0, math.pi, 0) else CFrame.identity)
	local entries: { Entry } = {}
	for _, p in parts do
		table.insert(entries, { part = p, offset = frame:ToObjectSpace(p.CFrame), role = SkinBinder.roleOf(p.Name) })
	end
	local info: TemplateInfo = { entries = entries, size = size, center = center, flipped = flipped }
	cache[template] = info
	return info
end

local function axisScale(rotation: CFrame, s: Vector3): Vector3
	local function along(axis: Vector3): number
		return Vector3.new(axis.X * s.X, axis.Y * s.Y, axis.Z * s.Z).Magnitude
	end
	return Vector3.new(along(rotation.RightVector), along(rotation.UpVector), along(-rotation.LookVector))
end

local function faceFor(part: BasePart, axis: Vector3): Vector3
	local face = part:GetAttribute("SkinFace")
	if typeof(face) == "Vector3" and face.Magnitude > 0 then
		return face.Unit
	end
	local toCenter = MAP_CENTER - part.Position
	toCenter = Vector3.new(toCenter.X, 0, toCenter.Z)
	return if axis:Dot(toCenter) >= 0 then axis else -axis
end

-- Returns one module frame per tile plus the per-axis scale (module space).
local function tileFrames(part: BasePart, info: TemplateInfo, mode: string): ({ CFrame }, Vector3)
	local cf = part.CFrame
	local size = part.Size
	if mode == "Grid" then
		-- Floor tiles: repeat across local X and Z, sit on the top face, keep their own thickness.
		local nx = math.max(1, math.floor(size.X / info.size.X + 0.5))
		local nz = math.max(1, math.floor(size.Z / info.size.Z + 0.5))
		local tx, tz = size.X / nx, size.Z / nz
		local lift = size.Y / 2 - info.size.Y / 2 + 0.02 -- a hair above the slab top (no z-fighting)
		local grid: { CFrame } = {}
		for i = 0, nx - 1 do
			for j = 0, nz - 1 do
				table.insert(grid, cf * CFrame.new(-size.X / 2 + tx * (i + 0.5), lift, -size.Z / 2 + tz * (j + 0.5)))
			end
		end
		return grid, Vector3.new(tx / info.size.X, 1, tz / info.size.Z)
	end
	if mode ~= "Tile" then
		return { cf }, Vector3.new(size.X / info.size.X, size.Y / info.size.Y, size.Z / info.size.Z)
	end
	local alongX = size.X >= size.Z
	local length = if alongX then size.X else size.Z
	local depth = if alongX then size.Z else size.X
	local thinAxis = if alongX then cf.LookVector else cf.RightVector
	local front = faceFor(part, thinAxis)
	local up = cf.UpVector
	local back = -front
	local right = up:Cross(back)
	local base = CFrame.fromMatrix(cf.Position, right, up, back)
	local count = math.max(1, math.floor(length / info.size.X + 0.5))
	local tile = length / count
	local frames: { CFrame } = {}
	for i = 0, count - 1 do
		table.insert(frames, base * CFrame.new(-length / 2 + tile * (i + 0.5), 0, 0))
	end
	return frames, Vector3.new(tile / info.size.X, size.Y / info.size.Y, depth / info.size.Z)
end

local function applyRole(p: BasePart, role: string?, tint: Color3?)
	if role == nil then
		return
	end
	local look = Config.Kit.Roles[role]
	if look == nil then
		return
	end
	for _, child in p:GetChildren() do
		if child:IsA("SurfaceAppearance") then
			child:Destroy()
		end
	end
	if p:IsA("MeshPart") then
		pcall(function()
			p.TextureID = ""
		end)
	end
	p.Material = look.Material
	p.Color = if role == "Neon" and tint then tint else look.Color
	p.Transparency = look.Transparency or 0
end

local function hideGraybox(part: BasePart)
	if part:GetAttribute("GrayboxTransparency") == nil then
		part:SetAttribute("GrayboxTransparency", part.Transparency)
	end
	part.Transparency = 1
	for _, child in part:GetChildren() do
		if child:IsA("BasePart") and child:GetAttribute("GrayboxDetail") then
			if child:GetAttribute("GrayboxTransparency") == nil then
				child:SetAttribute("GrayboxTransparency", child.Transparency)
			end
			child.Transparency = 1
		end
	end
end

function SkinBinder.unbindPart(part: BasePart)
	local holder = part:FindFirstChild(SKIN_FOLDER)
	if holder then
		holder:Destroy()
	end
	local function restore(p: BasePart)
		local original = p:GetAttribute("GrayboxTransparency")
		if typeof(original) == "number" then
			p.Transparency = original
			p:SetAttribute("GrayboxTransparency", nil)
		end
	end
	restore(part)
	for _, child in part:GetChildren() do
		if child:IsA("BasePart") then
			restore(child)
		end
	end
end

function SkinBinder.bindPart(part: BasePart, template: Instance): number
	local info = SkinBinder.analyze(template)
	if info == nil then
		return 0
	end
	local moduleName = part:GetAttribute("Skin")
	local spec = if typeof(moduleName) == "string" then Config.Kit.Modules[moduleName] else nil
	local modeAttr = part:GetAttribute("SkinMode")
	local mode = if typeof(modeAttr) == "string" then modeAttr elseif spec then spec.Mode else "Fit"
	local tintAttr = part:GetAttribute("SkinTint")
	local tint: Color3? = if typeof(tintAttr) == "Color3" then tintAttr else nil

	SkinBinder.unbindPart(part)
	local holder = Instance.new("Folder")
	holder.Name = SKIN_FOLDER

	local frames, scale = tileFrames(part, info, mode)
	local created = 0
	for _, frame in frames do
		for _, entry in info.entries do
			local clone = entry.part:Clone()
			for _, child in clone:GetChildren() do
				if child:IsA("JointInstance") or child:IsA("Constraint") or child:IsA("BaseScript") or child:IsA("WeldConstraint") then
					child:Destroy()
				end
			end
			local offset = entry.offset
			local p = offset.Position
			clone.Size = entry.part.Size * axisScale(offset.Rotation, scale)
			clone.CFrame = frame * CFrame.new(p.X * scale.X, p.Y * scale.Y, p.Z * scale.Z) * offset.Rotation
			clone.Anchored = true
			clone.CanCollide = false
			clone.CanQuery = false
			clone.CanTouch = false
			clone.Massless = true
			applyRole(clone, entry.role, tint)
			clone.CastShadow = not (entry.role == "Neon" or entry.role == "Glass" or entry.role == "Water")
			clone.Name = "Skin_" .. (entry.role or entry.part.Name)
			clone.Parent = holder
			created += 1
		end
	end
	holder.Parent = part
	-- Grid skins only cover the top face, so the slab stays visible for its sides.
	if Config.Kit.HideGrayboxWhenSkinned and mode ~= "Grid" then
		hideGraybox(part)
	end
	return created
end

-- Binds every Skin-tagged part under `root`. Returns (parts skinned, missing module names).
function SkinBinder.bindAll(root: Instance): (number, { string })
	local kit = SkinBinder.getKit()
	if kit == nil then
		return 0, {}
	end
	table.clear(cache)
	local bound = 0
	local missing: { string } = {}
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("BasePart") then
			local moduleName = descendant:GetAttribute("Skin")
			local parent = descendant.Parent
			if typeof(moduleName) == "string" and parent and parent.Name ~= SKIN_FOLDER then
				local template = kit:FindFirstChild(moduleName)
				if template then
					if SkinBinder.bindPart(descendant, template) > 0 then
						bound += 1
					end
				elseif not table.find(missing, moduleName) then
					table.insert(missing, moduleName)
				end
			end
		end
	end
	return bound, missing
end

function SkinBinder.unbindAll(root: Instance): number
	local count = 0
	for _, descendant in root:GetDescendants() do
		if descendant:IsA("BasePart") and descendant:GetAttribute("Skin") ~= nil then
			SkinBinder.unbindPart(descendant)
			count += 1
		end
	end
	return count
end

return SkinBinder
