--!strict
-- Canal Ward: one-time place setup after importing the GLBs (run once in Studio edit mode from the command bar or as
-- a Script you delete afterwards). Idempotent: re-running replaces what it made.
--
-- Needs in ServerStorage:
--   CWLayout   ModuleScript = exports/roblox/CWLayout.luau   (kit instances + weather anchors)
--   CWLights   ModuleScript = exports/roblox/CWLights.luau   (lamps, neon, shop light)
--   CWKit      Folder of imported kit Models named like the files (only for ROUTE = "kit")
-- and the imported map under Workspace.CanalWard (groups route) - see docs/ROBLOX_IMPORT.md.
--
-- It: (1) places the kit dressing (kit route), (2) adds the lights, (3) sets Neon / glass / wet materials by MeshPart
-- name, tags puddles + canal water for the weather ripples, (4) creates drip edges and steam vents for WeatherClient,
-- (5) optionally fills the canal with Terrain water (swimmable, reflective, with waves).

local CollectionService = game:GetService("CollectionService")
local ServerStorage = game:GetService("ServerStorage")
local Workspace = game:GetService("Workspace")

local ROUTE = "groups" -- "groups": street dressing comes from the merged group GLBs; "kit": clone it from CWKit
local FILL_TERRAIN_WATER = true
local TAG = { Puddle = "CW_Puddle", Water = "CW_Water", DripEdge = "CW_DripEdge", Steam = "CW_Steam" }
-- Blender constants (scripts/cw_layout.py)
local WATER_Z, BED_Z = -8.6, -13.0

local Layout = require(ServerStorage:WaitForChild("CWLayout")) :: any
local Lights = require(ServerStorage:WaitForChild("CWLights")) :: any

-- Blender (x, y, z) Z-up -> Roblox (x, z, -y) Y-up
local function toRbx(x: number, y: number, z: number): Vector3
	return Vector3.new(x, z, -y)
end

local root = Workspace:FindFirstChild("CanalWard") or Instance.new("Model")
root.Name = "CanalWard"
root.Parent = Workspace

local function fresh(name: string): Folder
	local old = root:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = name
	f.Parent = root
	return f
end

local function invisiblePart(name: string, size: Vector3, cf: CFrame, parent: Instance): Part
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
	p.Parent = parent
	return p
end

-- (1) kit dressing -------------------------------------------------------------------------------------------
if ROUTE == "kit" then
	local kit = ServerStorage:WaitForChild("CWKit")
	local out = fresh("Dressing")
	local placed, missing = 0, {}
	for _, r in Layout.instances do
		local name, x, y, z, rz, rx, group = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
		if string.sub(group, 1, 2) == "B_" then
			continue -- buildings use their merged GLBs (per-building facade materials)
		end
		local src = kit:FindFirstChild(name)
		local b = Layout.bounds[name]
		local hull = src and src:FindFirstChild(name .. "_Collision", true) :: BasePart?
		if not (src and b and hull) then
			missing[name] = true
			continue
		end
		local centre = toRbx((b[1] + b[4]) / 2, (b[2] + b[5]) / 2, (b[3] + b[6]) / 2)
		local m = (src :: Model):Clone()
		m.WorldPivot = CFrame.new(hull.Position - centre)
		m:PivotTo(CFrame.new(toRbx(x, y, z)) * CFrame.Angles(0, math.rad(rz), 0) * CFrame.Angles(math.rad(rx), 0, 0))
		for _, d in m:GetDescendants() do
			if d:IsA("BasePart") then
				d.Anchored = true
			end
		end
		m.Parent = out
		placed += 1
	end
	print(("[CW] placed %d kit instances"):format(placed))
	for n in missing do
		warn("[CW] missing kit model or bounds: " .. n)
	end
end

-- (2) lights -------------------------------------------------------------------------------------------------
do
	local out = fresh("Lights")
	for i, L in Lights do
		local tag, x, y, z = L[1], L[2], L[3], L[4]
		local col = Color3.fromRGB(L[5], L[6], L[7])
		local p = invisiblePart(("%s_%03d"):format(tag, i), Vector3.one * 0.2, CFrame.new(toRbx(x, y, z)), out)
		local light: Light
		if tag == "street" then
			local s = Instance.new("SpotLight")
			s.Face = Enum.NormalId.Bottom
			s.Angle = 120
			light = s
		else
			light = Instance.new("PointLight")
		end
		light.Color = col
		light.Brightness = L[8]
		;(light :: any).Range = L[9]
		light.Shadows = L[10]
		light.Parent = p
	end
	print(("[CW] %d lights"):format(#Lights))
end

-- (3) materials + tags by MeshPart name (works for both routes: names end in _<material>[_cN]) ----------------
do
	local n = 0
	for _, d in root:GetDescendants() do
		if not d:IsA("MeshPart") then
			continue
		end
		local name = string.gsub(d.Name, "_c%d+$", "")
		local function has(suffix: string): boolean
			return string.sub(name, -#suffix) == suffix
		end
		if string.find(name, "_neon_") or has("_lantern") or has("_paper_lantern") or has("_lamp_warm") or has("_lamp_cool")
			or has("_window_lit")
		then
			d.Material = Enum.Material.Neon
		elseif has("_puddle") then
			d.Material = Enum.Material.Glass
			d.Reflectance = 0.3
			d.Transparency = 0.05
			d.CanCollide = false
			CollectionService:AddTag(d, TAG.Puddle)
		elseif has("_water") then
			d.Material = Enum.Material.Glass
			d.Reflectance = 0.35
			d.Transparency = FILL_TERRAIN_WATER and 1 or 0.1
			d.CanCollide = false
			CollectionService:AddTag(d, TAG.Water)
		elseif has("_glass_clear") then
			d.Transparency = 0.8
		elseif has("_glass_shop") then
			d.Transparency = 0.5
		elseif has("_asphalt") or has("_cobble") or has("_paving") or has("_sidewalk") then
			d.Reflectance = 0.08 -- wet sheen (or give these a low-roughness MaterialVariant)
		end
		n += 1
	end
	print(("[CW] styled %d MeshParts"):format(n))
end

-- (4) weather anchors ----------------------------------------------------------------------------------------
do
	local out = fresh("WeatherAnchors")
	for i, e in Layout.dripEdges do
		local a, b = toRbx(e[1], e[2], e[3]), toRbx(e[4], e[5], e[6])
		local len = (b - a).Magnitude
		local cf = CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.rad(90), 0) -- X axis along the edge
		local p = invisiblePart(("Drip_%03d"):format(i), Vector3.new(len, 0.2, 0.2), cf, out)
		CollectionService:AddTag(p, TAG.DripEdge)
	end
	for i, s in Layout.steam do
		local p = invisiblePart(("Steam_%02d"):format(i), Vector3.new(2.4, 0.2, 2.4), CFrame.new(toRbx(s[1], s[2], s[3] + 0.2)), out)
		CollectionService:AddTag(p, TAG.Steam)
	end
	print(("[CW] %d drip edges, %d steam vents"):format(#Layout.dripEdges, #Layout.steam))
end

-- (5) canal water --------------------------------------------------------------------------------------------
if FILL_TERRAIN_WATER then
	local terrain = Workspace.Terrain
	-- channel: Blender x -400..400, y -12..8, z BED_Z..WATER_Z
	local centre = toRbx(0, -2, (WATER_Z + BED_Z) / 2)
	terrain:FillBlock(CFrame.new(centre), Vector3.new(800, WATER_Z - BED_Z, 20), Enum.Material.Water)
	print("[CW] canal filled with Terrain water")
end
