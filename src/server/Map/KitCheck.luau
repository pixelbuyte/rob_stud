--!strict
-- Blender kit import check. Run from the Studio command bar in edit mode:
--   print(require(game.ServerScriptService.CrosswireServer.Map.KitCheck).run())
-- Reports, for each module: whether it was found, its imported size against the kit
-- contract, the implied unit scale, axis order, detected front, pivot offset from
-- bottom-center, and the material roles it carries.
--
--   require(game.ServerScriptService.CrosswireServer.Map.KitCheck).preview()  -- dress the map
--   require(game.ServerScriptService.CrosswireServer.Map.KitCheck).clear()    -- back to graybox
--
-- The map's KitReference folder (outside the west wall) has an 8x12x1 ReferenceWall and an
-- ImportSlot that preview() fills with the WallPanel skin for a side-by-side comparison.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("CrosswireShared"):WaitForChild("Config"))
local Layout = require(script.Parent.Layout)
local SkinBinder = require(script.Parent.SkinBinder)

local KitCheck = {}

local function fmt(v: Vector3): string
	return string.format("(%.2f, %.2f, %.2f)", v.X, v.Y, v.Z)
end

local function near(a: number, b: number, tolerance: number): boolean
	return math.abs(a - b) <= tolerance * math.max(math.abs(b), 1e-3)
end

local function scaleHint(s: number): string
	if near(s, 1, 0.03) then
		return "1 unit = 1 stud OK"
	elseif near(s, 1 / 0.28, 0.05) then
		return "looks like meters converted to studs (x3.57): import with Scale Unit = Stud"
	elseif near(s, 0.28, 0.05) then
		return "looks like studs converted to meters (x0.28): import with Scale Unit = Stud"
	elseif near(s, 100, 0.05) or near(s, 0.01, 0.05) then
		return "centimeter/meter mix-up: re-export or change Scale Unit"
	end
	return string.format("scale x%.3f (SkinBinder fits meshes to parts, but check the import unit)", s)
end

function KitCheck.run(): string
	local kit = SkinBinder.getKit()
	if kit == nil then
		return "No kit folder. Import assets/kit/*.glb with the 3D Importer and move the models into ServerStorage."
			.. Config.Kit.FolderName
			.. " (one child per module, named like the file)."
	end
	local lines: { string } = { "Crosswire kit check (" .. kit:GetFullName() .. ")" }
	local names: { string } = {}
	for name in Config.Kit.Modules do
		table.insert(names, name)
	end
	table.sort(names)
	for _, name in names do
		local spec = Config.Kit.Modules[name]
		local template = kit:FindFirstChild(name)
		if template == nil then
			table.insert(lines, string.format("  MISSING %s", name))
			continue
		end
		local info = SkinBinder.analyze(template)
		if info == nil then
			table.insert(lines, string.format("  EMPTY   %s (no parts inside)", name))
			continue
		end
		local expected = spec.Size
		local ratio = Vector3.new(info.size.X / expected.X, info.size.Y / expected.Y, info.size.Z / expected.Z)
		local proportional = near(ratio.Y, ratio.X, 0.08) and near(ratio.Z, ratio.X, 0.25)
		local axisNote = "axes OK"
		if not proportional then
			if near(info.size.Y / info.size.X, expected.Z / expected.X, 0.1) and near(info.size.Z / info.size.X, expected.Y / expected.X, 0.1) then
				axisNote = "Y/Z swapped: set World Up = Top (Y) in the importer, or check export_yup"
			else
				axisNote = "proportions differ from the contract " .. fmt(expected)
			end
		end
		local pivot = if template:IsA("Model") then template:GetPivot().Position elseif template:IsA("BasePart") then template.Position else info.center
		local bottomCenter = info.center - Vector3.new(0, info.size.Y / 2, 0)
		local roles: { string } = {}
		local unknown: { string } = {}
		for _, entry in info.entries do
			if entry.role then
				if not table.find(roles, entry.role) then
					table.insert(roles, entry.role)
				end
			else
				table.insert(unknown, entry.part.Name)
			end
		end
		table.insert(lines, string.format("  %s %s", if proportional then "OK     " else "CHECK  ", name))
		table.insert(lines, string.format("      size %s vs contract %s -> %s", fmt(info.size), fmt(expected), scaleHint(ratio.X)))
		table.insert(lines, string.format("      %s; front %s", axisNote, if info.flipped then "faces +Z (binder turns it 180°)" else "faces -Z (Roblox front)"))
		table.insert(lines, string.format("      pivot offset from bottom-center %s", fmt(pivot - bottomCenter)))
		table.insert(lines, string.format("      roles: %s%s", table.concat(roles, ", "), if #unknown > 0 then "  | unnamed parts keep their imported look: " .. table.concat(unknown, ", ") else ""))
	end
	local report = table.concat(lines, "\n")
	print(report)
	return report
end

function KitCheck.preview(): string
	local map = workspace:FindFirstChild(Layout.MapName)
	if map == nil then
		return "Build the graybox first (FloodlineGraybox.build)."
	end
	local bound, missing = SkinBinder.bindAll(map)
	local msg = string.format("Skinned %d parts.%s", bound, if #missing > 0 then " Missing modules: " .. table.concat(missing, ", ") else "")
	print(msg)
	return msg
end

function KitCheck.clear(): string
	local map = workspace:FindFirstChild(Layout.MapName)
	if map == nil then
		return "No map."
	end
	local count = SkinBinder.unbindAll(map)
	return string.format("Restored %d graybox parts.", count)
end

return KitCheck
