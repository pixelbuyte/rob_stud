--!strict
-- District 09: rebuild the street dressing in Roblox from ONE imported MeshPart model per kit module
-- (true mesh reuse), using the layout exported from Blender.
--
-- Setup (see docs/ROBLOX_IMPORT.md):
--   ServerStorage.D09Kit        Folder; one imported Model per kit GLB, named exactly like the file (e.g. "Bench")
--   ServerStorage.D09Layout     ModuleScript with the contents of exports/roblox/D09Layout.luau
-- Run once in the command bar (Studio, edit mode) or as a Script, then delete the Script.
-- Buildings are NOT placed here: they use per-building facade material swaps, so import exports/groups/B_*.glb instead.

local ServerStorage = game:GetService("ServerStorage")
local Layout = require(ServerStorage:WaitForChild("D09Layout")) :: any
local kit = ServerStorage:WaitForChild("D09Kit")

local SKIP_PREFIX = { "B_", "Apartment" } -- groups already covered by the merged building GLBs

local function skip(group: string): boolean
	for _, p in SKIP_PREFIX do
		if string.sub(group, 1, #p) == p then
			return true
		end
	end
	return false
end

-- Blender (x, y, z) Z-up  ->  Roblox (x, z, -y) Y-up
local function toRbx(x: number, y: number, z: number): Vector3
	return Vector3.new(x, z, -y)
end

local out = workspace:FindFirstChild("District09_Dressing") or Instance.new("Model")
out.Name = "District09_Dressing"
out.Parent = workspace

local placed, missing = 0, {}
for _, r in Layout.instances do
	local name, x, y, z, rz, rx, group = r[1], r[2], r[3], r[4], r[5], r[6], r[7]
	if skip(group) then
		continue
	end
	local src = kit:FindFirstChild(name)
	local b = Layout.bounds[name]
	local hull = src and src:FindFirstChild(name .. "_Collision", true) :: BasePart?
	if not (src and b and hull) then
		missing[name] = true
		continue
	end
	-- the collision hull is the module's bounding box, so its centre tells us where the Blender origin landed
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
print(("[D09] placed %d kit instances"):format(placed))
for n in missing do
	warn("[D09] missing kit model or bounds: " .. n)
end
