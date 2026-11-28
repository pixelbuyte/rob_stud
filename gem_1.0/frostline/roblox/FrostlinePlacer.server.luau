--!strict
-- FROSTLINE placer: assembles Workspace.Frostline from imported kit templates + the generated placement table.
--
-- Setup (see docs/ROBLOX_IMPORT.md):
--   ServerStorage.FrostlineKit.<Module>   one Model per exports/kit/<Module>.glb, imported at the world origin
--                                          (File > Import 3D, Scale Unit = Stud, "Insert Using Scene Position" on)
--   this Script + a child ModuleScript "FrostlinePlacements" (exports/roblox/FrostlinePlacements.luau)
-- Run once in edit mode (put it in ServerScriptService and press Run, or paste the body into the command bar),
-- then save the place. Set REBUILD = true to wipe and rebuild Workspace.Frostline.

local ServerStorage = game:GetService("ServerStorage")

local REBUILD = true

type Placement = { any }

local kit = ServerStorage:WaitForChild("FrostlineKit")
local placements = require(script:WaitForChild("FrostlinePlacements")) :: { Placement }

local function prepTemplate(model: Model)
	if model:GetAttribute("FrostlinePrepared") then
		return
	end
	model.WorldPivot = CFrame.new() -- kit modules are authored with their origin at bottom-centre (0,0,0)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			if string.match(d.Name, "_Collision$") then
				d.Transparency = 1
				d.CanCollide = true
				d.CanQuery = true -- shots and raycasts hit collision boxes
				d.CanTouch = true
				d.CastShadow = false
				if d:IsA("MeshPart") then
					d.CollisionFidelity = Enum.CollisionFidelity.Box
				end
			else
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				if d:IsA("MeshPart") then
					d.CollisionFidelity = Enum.CollisionFidelity.Box
					d.RenderFidelity = Enum.RenderFidelity.Automatic
				end
			end
		end
	end
	model:SetAttribute("FrostlinePrepared", true)
end

local root = workspace:FindFirstChild("Frostline") :: Model?
if root and REBUILD then
	root:Destroy()
	root = nil
end
if not root then
	local m = Instance.new("Model")
	m.Name = "Frostline"
	m.Parent = workspace
	root = m
end
assert(root)

local folders: { [string]: Folder } = {}
local missing: { [string]: boolean } = {}
local placed = 0

for _, p in placements do
	local moduleName, group, x, y, z, rotY, scale = p[1], p[2], p[3], p[4], p[5], p[6], p[7]
	local template = kit:FindFirstChild(moduleName) :: Model?
	if not template then
		missing[moduleName] = true
		continue
	end
	prepTemplate(template)
	local folder = folders[group]
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = group
		folder.Parent = root
		folders[group] = folder
	end
	local clone = template:Clone()
	if scale and math.abs(scale - 1) > 1e-3 then
		clone:ScaleTo(scale)
	end
	clone:PivotTo(CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(rotY), 0))
	clone.Parent = folder
	placed += 1
end

local miss = {}
for k in missing do
	table.insert(miss, k)
end
print(("[Frostline] placed %d kit instances; missing templates: %s"):format(placed, #miss > 0 and table.concat(miss, ", ") or "none"))
