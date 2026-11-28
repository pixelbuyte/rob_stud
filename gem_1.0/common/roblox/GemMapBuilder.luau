--!strict
--[[
GemMapBuilder - assembles a gem 1.0 map in Roblox Studio from an imported kit and a generated layout module.

The Blender build exports
  * the kit as GLBs (one node per module -> one Model per module after File > Import 3D, Scale Unit = Stud), and
  * <Map>Layout.luau: module bounds, every placement, every light, the material table.
This script never moves or edits the kit itself except to set each module Model's WorldPivot to its module origin;
it clones modules into Workspace.<Map>, sets collision / material / light properties, and can apply a lighting preset.

Studio command bar (edit mode), after importing the kit into ServerStorage.<Map>Kit and adding the layout module:

    local B = require(game.ServerStorage.GemMapBuilder)
    B.build(game.ServerStorage.BlacksiteKit, require(game.ServerStorage.BlacksiteLayout))
    B.applyLighting("dusk")      -- optional: "dusk" | "night" | "overcast"

Conventions (see the map README): MeshPart names are "<Module>_<Material>"; "<Module>_Collision" is the simplified
collision mesh (invisible, collides, raycasts hit it); every visual MeshPart is non-colliding and not queryable, so
shots and characters only ever meet the simplified collision.
]]

local Lighting = game:GetService("Lighting")

local M = {}

type Spec = { [string]: any }

local function v3(t: { number }): Vector3
	return Vector3.new(t[1], t[2], t[3])
end

local function aabb(root: Instance): (Vector3, Vector3)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = Vector3.new(-math.huge, -math.huge, -math.huge)
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			local cf, s = d.CFrame, d.Size
			for _, sx in { -0.5, 0.5 } do
				for _, sy in { -0.5, 0.5 } do
					for _, sz in { -0.5, 0.5 } do
						local c = cf * Vector3.new(s.X * sx, s.Y * sy, s.Z * sz)
						lo = lo:Min(c)
						hi = hi:Max(c)
					end
				end
			end
		end
	end
	return lo, hi
end

--- Finds one Model per layout module anywhere under `kitRoot` (works for category GLBs or per-module GLBs).
function M.indexKit(kitRoot: Instance, layout: Spec): { [string]: Model }
	local found: { [string]: Model } = {}
	for _, d in kitRoot:GetDescendants() do
		if d:IsA("Model") and layout.modules[d.Name] ~= nil and found[d.Name] == nil then
			found[d.Name] = d
		end
	end
	if kitRoot:IsA("Model") and layout.modules[kitRoot.Name] ~= nil then
		found[kitRoot.Name] = kitRoot
	end
	return found
end

--- Material key of a kit MeshPart: the "<Material>" suffix of "<Module>_<Material>", read from the part itself or,
--- because the glTF importer nests each mesh as a Model holding its MeshPart(s), from the nearest ancestor (max 3).
function M.roleOf(part: Instance, materials: Spec): string?
	local node: Instance? = part
	for _ = 1, 4 do
		if node == nil then
			break
		end
		local m = string.match(node.Name, "_([^_]+)$")
		if m and (m == "Collision" or materials[m] ~= nil) then
			return m
		end
		node = node.Parent
	end
	return nil
end

--- Fallback when the importer did not create SurfaceAppearances: after uploading the textures/ PNGs (Asset Manager >
--- Bulk Import), pass ids[material] = { Color = "rbxassetid://...", Normal = ..., Roughness = ..., Metalness = ... }.
--- Applies to every MeshPart under `root` (the kit or a built map) whose material is in `ids`.
function M.applyTextures(root: Instance, layout: Spec, ids: { [string]: { [string]: string } }): number
	local n = 0
	for _, d in root:GetDescendants() do
		if d:IsA("MeshPart") then
			local mat = M.roleOf(d, layout.materials)
			local t = mat and ids[mat]
			if t then
				local sa = d:FindFirstChildOfClass("SurfaceAppearance") or Instance.new("SurfaceAppearance")
				local saw = sa :: any
				saw.ColorMap = t.Color or ""
				saw.NormalMap = t.Normal or ""
				saw.RoughnessMap = t.Roughness or ""
				saw.MetalnessMap = t.Metalness or ""
				if layout.materials[mat].alphaTex then
					saw.AlphaMode = Enum.AlphaMode.Transparency
				end
				sa.Parent = d
				n += 1
			end
		end
	end
	return n
end

--- Sets the module pivot to its origin (from the exported bounds) and the per-part properties. Returns a report line
--- when the imported size does not match the exported bounds (wrong Scale Unit, or a mesh failed to import).
function M.prepareModule(model: Model, spec: Spec, materials: Spec): string?
	local lo, hi = aabb(model)
	local bmin, bmax = v3(spec.boundsMin), v3(spec.boundsMax)
	local want, got = bmax - bmin, hi - lo
	local warn: string? = nil
	for _, axis in { "X", "Y", "Z" } do
		local w = (want :: any)[axis]
		local g = (got :: any)[axis]
		if w > 0.05 and math.abs(g - w) > math.max(0.05, 0.02 * w) then
			warn = string.format("%s: imported size %.2f x %.2f x %.2f, expected %.2f x %.2f x %.2f", model.Name,
				got.X, got.Y, got.Z, want.X, want.Y, want.Z)
			break
		end
	end
	model.WorldPivot = CFrame.new(lo - bmin)
	for _, d in model:GetDescendants() do
		if d:IsA("MeshPart") then
			local mat = M.roleOf(d, materials) or ""
			d.Anchored = true
			if mat == "Collision" then
				d.Transparency = 1
				d.CanCollide = true
				d.CanQuery = true
				d.CanTouch = false
				d.CastShadow = false
				pcall(function()
					d.CollisionFidelity = Enum.CollisionFidelity.PreciseConvexDecomposition
				end)
				local sa = d:FindFirstChildOfClass("SurfaceAppearance")
				if sa then
					sa:Destroy()
				end
			else
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				pcall(function()
					d.CollisionFidelity = Enum.CollisionFidelity.Box
				end)
				local info = materials[mat]
				if info then
					pcall(function()
						d.Material = (Enum.Material :: any)[info.roblox]
					end)
					if not info.textured then
						d.Color = Color3.fromRGB(info.rgb[1], info.rgb[2], info.rgb[3])
						local sa = d:FindFirstChildOfClass("SurfaceAppearance")
						if sa then
							sa:Destroy()
						end
					end
					if info.alphaTex then
						local sa = d:FindFirstChildOfClass("SurfaceAppearance")
						if sa then
							pcall(function()
								(sa :: any).AlphaMode = Enum.AlphaMode.Transparency
							end)
						end
					end
					if mat == "Glass" then
						d.Transparency = 0.35
						d.Reflectance = 0.15
						d.CastShadow = false
					elseif mat == "Water" then
						d.Transparency = 0.45
						d.Reflectance = 0.3
						d.CastShadow = false
					elseif info.emissive then
						d.CastShadow = false
					end
				end
			end
		end
	end
	return warn
end

local function folder(parent: Instance, name: string): Folder
	local f = parent:FindFirstChild(name)
	if f and f:IsA("Folder") then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = name
	nf.Parent = parent
	return nf
end

local function makeLight(L: Spec, opts: Spec): BasePart
	local p = Instance.new("Part")
	p.Name = "Light_" .. tostring(L.module)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	local rot = math.rad(L.rotY or 0)
	if L.kind == "surface" then
		p.Size = Vector3.new(5.8, 0.1, 0.5)
	else
		p.Size = Vector3.new(0.2, 0.2, 0.2)
	end
	p.CFrame = CFrame.new(v3(L.pos)) * CFrame.Angles(0, rot, 0)
	local light: Light
	if L.kind == "spot" then
		local s = Instance.new("SpotLight")
		s.Face = Enum.NormalId.Bottom
		s.Angle = math.min(L.angle or 90, 180)
		light = s
	elseif L.kind == "surface" then
		local s = Instance.new("SurfaceLight")
		s.Face = Enum.NormalId.Bottom
		s.Angle = math.min(L.angle or 120, 180)
		light = s
	else
		light = Instance.new("PointLight")
	end
	local c = L.color
	light.Color = Color3.fromRGB(c[1], c[2], c[3])
	light.Brightness = (L.brightness or 1) * (opts.lightScale or 1);
	(light :: any).Range = math.min(L.range or 16, 60)
	light.Shadows = opts.shadows ~= false and (L.range or 0) >= (opts.shadowMinRange or 25)
	light.Parent = p
	return p
end

--- Builds the map. opts: parent (Workspace), name (layout.map), replace (true), lights (true), shadows (true),
--- shadowMinRange (25), lightScale (1).
function M.build(kitRoot: Instance, layout: Spec, opts: Spec?): Model
	local o: Spec = opts or {}
	local parent: Instance = o.parent or workspace
	local name: string = o.name or layout.map
	if o.replace ~= false then
		local old = parent:FindFirstChild(name)
		if old then
			old:Destroy()
		end
	end
	local kit = M.indexKit(kitRoot, layout)
	local missing, warnings = {}, {}
	for modName, spec in layout.modules do
		local m = kit[modName]
		if m then
			local w = M.prepareModule(m, spec, layout.materials)
			if w then
				table.insert(warnings, w)
			end
		else
			table.insert(missing, modName)
		end
	end
	local map = Instance.new("Model")
	map.Name = name
	local zones: { [string]: Folder } = {}
	local placed, skipped = 0, 0
	for _, pl in layout.placements do
		local modName, pos, rotY, zone = pl[1], pl[2], pl[3], pl[4]
		local src = kit[modName]
		if src then
			local zf = zones[zone]
			if not zf then
				zf = folder(map, zone)
				zones[zone] = zf
			end
			local c = src:Clone()
			c:PivotTo(CFrame.new(v3(pos)) * CFrame.Angles(0, math.rad(rotY), 0))
			c.Parent = zf
			placed += 1
		else
			skipped += 1
		end
	end
	if o.lights ~= false then
		local lf = folder(map, "Lights")
		for _, L in layout.lights do
			makeLight(L, o).Parent = lf
		end
	end
	map.Parent = parent
	table.sort(missing)
	print(string.format("[GemMapBuilder] %s: %d placements built, %d skipped (%d kit modules missing), %d lights",
		name, placed, skipped, #missing, if o.lights ~= false then #layout.lights else 0))
	if #missing > 0 then
		warn("[GemMapBuilder] missing kit modules: " .. table.concat(missing, ", "))
	end
	for _, w in warnings do
		warn("[GemMapBuilder] size check: " .. w)
	end
	return map
end

--- Lighting presets matching the QC renders. Studio-side only (Technology is set in edit mode).
function M.applyLighting(preset: string?)
	local p = preset or "dusk"
	pcall(function()
		(Lighting :: any).Technology = Enum.Technology.Future
	end)
	local function child(className: string, name: string): Instance
		local inst = Lighting:FindFirstChild(name)
		if not inst then
			inst = Instance.new(className)
			inst.Name = name
			inst.Parent = Lighting
		end
		return inst
	end
	local atm = child("Atmosphere", "GemAtmosphere") :: Atmosphere
	local cc = child("ColorCorrectionEffect", "GemColor") :: ColorCorrectionEffect
	local bloom = child("BloomEffect", "GemBloom") :: BloomEffect
	Lighting.GlobalShadows = true
	Lighting.EnvironmentDiffuseScale = 0.6
	Lighting.EnvironmentSpecularScale = 0.7
	cc.Contrast = 0.12
	cc.Saturation = -0.12
	bloom.Intensity = 0.5
	bloom.Size = 24
	bloom.Threshold = 1.5
	if p == "night" then
		Lighting.ClockTime = 21.5
		Lighting.Brightness = 0.6
		Lighting.Ambient = Color3.fromRGB(28, 32, 42)
		Lighting.OutdoorAmbient = Color3.fromRGB(46, 52, 66)
		Lighting.ExposureCompensation = 0.4
		atm.Density, atm.Offset, atm.Haze, atm.Glare = 0.42, 0.05, 1.8, 0
		atm.Color, atm.Decay = Color3.fromRGB(90, 100, 120), Color3.fromRGB(40, 46, 60)
		cc.TintColor = Color3.fromRGB(225, 232, 255)
	elseif p == "overcast" then
		Lighting.ClockTime = 14
		Lighting.Brightness = 1.6
		Lighting.Ambient = Color3.fromRGB(70, 74, 80)
		Lighting.OutdoorAmbient = Color3.fromRGB(120, 126, 134)
		Lighting.ExposureCompensation = 0
		atm.Density, atm.Offset, atm.Haze, atm.Glare = 0.35, 0.1, 2.2, 0
		atm.Color, atm.Decay = Color3.fromRGB(170, 176, 184), Color3.fromRGB(120, 126, 136)
		cc.TintColor = Color3.fromRGB(240, 244, 250)
	else -- dusk
		Lighting.ClockTime = 18.6
		Lighting.Brightness = 1.4
		Lighting.Ambient = Color3.fromRGB(46, 50, 60)
		Lighting.OutdoorAmbient = Color3.fromRGB(86, 94, 110)
		Lighting.ExposureCompensation = 0.2
		atm.Density, atm.Offset, atm.Haze, atm.Glare = 0.38, 0.08, 1.6, 0
		atm.Color, atm.Decay = Color3.fromRGB(140, 150, 168), Color3.fromRGB(86, 92, 110)
		cc.TintColor = Color3.fromRGB(236, 240, 255)
	end
end

return M
