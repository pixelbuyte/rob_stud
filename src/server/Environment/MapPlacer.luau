--!strict
-- Per-arena environment placements (data in src/shared/Environment/Maps/<ArenaId>.luau).
--
-- MapPlacer.place(arenaId, arenaModel, build) builds every destructible, rolling door, glazed partition and doorway of that
-- arena into a Folder "EnvMap" under the arena model and returns it. MapPlacer.clear() destroys everything placed
-- (the services unregister on Destroying). MapPlacer.validate(arenaId, arenaModel?) checks the data: kits exist,
-- nothing overlaps anything else, everything is inside the arena bounds, nothing is near a spawn pad.
-- Positions are layout space; the arena's "LayoutOrigin" attribute (CFrame, default identity) is applied on top.

local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local RollingDoorService = require(script.Parent.RollingDoorService)

type BuildFn = (kitId: string, cf: CFrame, options: any?) -> Model?

local MapPlacer = {}

local placed: { Instance } = {}

local function mapData(arenaId: string): any?
	local maps = Env:FindFirstChild("Maps")
	local m = maps and maps:FindFirstChild(arenaId)
	if m and m:IsA("ModuleScript") then
		return require(m) :: any
	end
	return nil
end

function MapPlacer.has(arenaId: string): boolean
	return mapData(arenaId) ~= nil
end

local function origin(model: Model?): CFrame
	local o = model and model:GetAttribute("LayoutOrigin")
	return if typeof(o) == "CFrame" then o else CFrame.identity
end

local function placeCF(pos: Vector3, rotY: number): CFrame
	return CFrame.new(pos) * CFrame.Angles(0, math.rad(rotY), 0)
end

-- Glazed partition: plaster wall pieces around N window openings (window_glass modules sit in the openings).
local function glazedPartition(parent: Instance, g: any, base: CFrame, build: BuildFn): Model
	local m = Instance.new("Model")
	m.Name = g.id
	m.Parent = parent
	local L, H, T, sill = g.length, g.height, g.thickness, g.sill
	local WW, WH = 6, 4 -- window_glass module size
	local color = Color3.fromRGB(205, 200, 188)
	local function piece(name: string, x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 0.02 or y1 - y0 < 0.02 then
			return
		end
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.Size = Vector3.new(x1 - x0, y1 - y0, T)
		p.CFrame = base * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, 0)
		p.Color = color
		p.Material = Enum.Material.Plaster
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = m
	end
	local cs = table.clone(g.windowCentres)
	table.sort(cs)
	local x = -L / 2
	for i, c in cs do
		piece("Pier_" .. i, x, c - WW / 2, 0, H)
		piece("Sill_" .. i, c - WW / 2, c + WW / 2, 0, sill)
		piece("Head_" .. i, c - WW / 2, c + WW / 2, sill + WH, H)
		build("window_glass", base * CFrame.new(c, sill, 0), { parent = m, name = ("%s_Window%d"):format(g.id, i) })
		x = c + WW / 2
	end
	piece("Pier_End", x, L / 2, 0, H)
	-- a dark skirting so the run reads against the floor
	local s = Instance.new("Part")
	s.Name = "Skirting"
	s.Anchored = true
	s.CanQuery = false
	s.Size = Vector3.new(L, 0.35, T + 0.06)
	s.CFrame = base * CFrame.new(0, 0.175, 0)
	s.Color = Color3.fromRGB(55, 57, 60)
	s.Material = Enum.Material.SmoothPlastic
	s.Parent = m
	return m
end

-- Size of a door kit's frame (width, height, depth) from its bounds; the wall around it is cut to this.
local function frameSize(kitId: string): Vector3
	local kit = EnvKit.get(kitId) :: any
	if kit and kit.boundsMin and kit.boundsMax then
		return Vector3.new(kit.boundsMax.X - kit.boundsMin.X, kit.boundsMax.Y, kit.boundsMax.Z - kit.boundsMin.Z)
	end
	return Vector3.new(4.6, 7.82, 1.12)
end

-- Doorway: a short wall run (brick by default) across a passage with a hinged door kit in a centred opening.
-- The wall pieces are plain anchored parts that block movement and shots; the door is a normal kit module, so it
-- opens from its prompt, breaks under fire and resets like any other.
local function doorway(parent: Instance, d: any, base: CFrame, build: BuildFn): Model
	local m = Instance.new("Model")
	m.Name = d.id
	m.Parent = parent
	local kitId = d.kit or "door_wood"
	local category = d.material or "brick"
	local W, H, T = d.width, d.height, d.thickness
	local frame = frameSize(kitId)
	local function piece(name: string, x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 0.02 or y1 - y0 < 0.02 then
			return
		end
		local p = Instance.new("Part")
		p.Name = name
		p.Anchored = true
		p.Size = Vector3.new(x1 - x0, y1 - y0, T)
		p.CFrame = base * CFrame.new((x0 + x1) / 2, (y0 + y1) / 2, 0)
		p.Color = EnvConfig.CategoryColor[category] or Color3.fromRGB(140, 74, 54)
		p.Material = EnvConfig.CategoryMaterial[category] or Enum.Material.Brick
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		p.Parent = m
	end
	piece("Pier_L", -W / 2, -frame.X / 2, 0, H)
	piece("Pier_R", frame.X / 2, W / 2, 0, H)
	piece("Lintel", -frame.X / 2, frame.X / 2, frame.Y, H)
	-- a coping course on top so the run reads as a built wall, not a slab
	local cap = Instance.new("Part")
	cap.Name = "Coping"
	cap.Anchored = true
	cap.Size = Vector3.new(W, 0.3, T + 0.3)
	cap.CFrame = base * CFrame.new(0, H + 0.15, 0)
	cap.Color = Color3.fromRGB(150, 146, 138)
	cap.Material = Enum.Material.Concrete
	cap.Parent = m
	m:SetAttribute("Material", category)
	build(kitId, base, { parent = m, name = d.id .. "_Door" })
	return m
end

function MapPlacer.place(arenaId: string, arena: Model, build: BuildFn): Folder?
	local data = mapData(arenaId)
	if not data then
		return nil
	end
	local old = arena:FindFirstChild("EnvMap")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "EnvMap"
	folder.Parent = arena
	local o = origin(arena)
	for _, p in data.destructibles or {} do
		if EnvKit.get(p.kit) then
			build(p.kit, o * placeCF(p.pos, p.rotY), { parent = folder, name = p.id, group = p.group or arenaId })
		else
			warn(("[EnvMap] %s: kit %s missing, %s skipped"):format(arenaId, p.kit, p.id))
		end
	end
	for _, d in data.rollingDoors or {} do
		RollingDoorService.build(folder, d.id, o * placeCF(d.pos, d.rotY), d.width, d.sill, d.top, d.curtainZ)
	end
	for _, g in data.glazing or {} do
		glazedPartition(folder, g, o * placeCF(g.pos, g.rotY), build)
	end
	for _, d in data.doorways or {} do
		if EnvKit.get(d.kit or "door_wood") then
			doorway(folder, d, o * placeCF(d.pos, d.rotY), build)
		else
			warn(("[EnvMap] %s: kit %s missing, %s skipped"):format(arenaId, d.kit or "door_wood", d.id))
		end
	end
	table.insert(placed, folder)
	return folder
end

-- What a full placement of this arena should register (EnvDev.mapTest compares the live counts with this).
function MapPlacer.expected(arenaId: string): { walls: number, windows: number, hingedDoors: number, rollingDoors: number,
	covers: number, cameras: number }
	local data = mapData(arenaId)
	local e = { walls = 0, windows = 0, hingedDoors = 0, rollingDoors = 0, covers = 0, cameras = 0 }
	if not data then
		return e
	end
	for _, p in data.destructibles or {} do
		local kit = EnvKit.get(p.kit)
		if kit and kit.cover then
			e.covers += 1
		elseif kit and kit.pan then
			e.cameras += 1
		elseif kit and kit.kind == "wall" then
			e.walls += 1
		end
	end
	e.rollingDoors = #(data.rollingDoors or {})
	e.hingedDoors = #(data.doorways or {})
	for _, g in data.glazing or {} do
		e.windows += #g.windowCentres
	end
	return e
end

function MapPlacer.clear()
	for _, f in placed do
		if f.Parent then
			f:Destroy()
		end
	end
	table.clear(placed)
end

-- ------------------------------------------------------------------------------------------------ validation
-- joins: id of a placement it may touch; clearance: spawn-pad clearance for this box (cover keeps bike pads clear)
type Box = { name: string, cf: CFrame, size: Vector3, joins: string?, clearance: number? }

local function corners(b: Box): (Vector3, Vector3)
	local h = b.size / 2
	local r, u, l = b.cf.RightVector, b.cf.UpVector, b.cf.LookVector
	local ext = Vector3.new(
		math.abs(r.X) * h.X + math.abs(u.X) * h.Y + math.abs(l.X) * h.Z,
		math.abs(r.Y) * h.X + math.abs(u.Y) * h.Y + math.abs(l.Y) * h.Z,
		math.abs(r.Z) * h.X + math.abs(u.Z) * h.Y + math.abs(l.Z) * h.Z
	)
	return b.cf.Position - ext, b.cf.Position + ext
end

local function overlap(a: Box, b: Box, pad: number): boolean
	local a0, a1 = corners(a)
	local b0, b1 = corners(b)
	return a0.X < b1.X + pad and a1.X > b0.X - pad and a0.Y < b1.Y + pad and a1.Y > b0.Y - pad
		and a0.Z < b1.Z + pad and a1.Z > b0.Z - pad
end

-- Footprints of everything the data would place (model space of the layout).
function MapPlacer.footprints(arenaId: string, o: CFrame?): { Box }
	local data = mapData(arenaId)
	local out: { Box } = {}
	if not data then
		return out
	end
	local base = o or CFrame.identity
	for _, p in data.destructibles or {} do
		local kit = EnvKit.get(p.kit)
		if kit then
			local lo = (kit :: any).boundsMin or Vector3.new(-4, 0, -0.5)
			local hi = (kit :: any).boundsMax or Vector3.new(4, 11, 0.5)
			-- footprint of the wall body (rubble / debris overhang excluded): its state-0 collision box
			local s0 = kit.states[1]
			if s0 and #s0.collision > 0 then
				local b = s0.collision[1]
				table.insert(out, { name = p.id, cf = base * placeCF(p.pos, p.rotY) * b.cf, size = b.size,
					clearance = if kit.cover then data.coverSpawnClearance else nil })
			else
				table.insert(out, { name = p.id, cf = base * placeCF(p.pos, p.rotY) * CFrame.new((lo + hi) / 2), size = hi - lo })
			end
		end
	end
	for _, d in data.rollingDoors or {} do
		local h = d.top - d.sill
		table.insert(out, { name = d.id, cf = base * placeCF(d.pos, d.rotY) * CFrame.new(0, d.sill + h / 2, d.curtainZ),
			size = Vector3.new(d.width, h, 0.6) })
	end
	for _, g in data.glazing or {} do
		table.insert(out, { name = g.id, cf = base * placeCF(g.pos, g.rotY) * CFrame.new(0, g.height / 2, 0),
			size = Vector3.new(g.length, g.height, math.max(g.thickness, 1)), joins = g.joins })
	end
	for _, d in data.doorways or {} do
		local depth = math.max(d.thickness, frameSize(d.kit or "door_wood").Z)
		table.insert(out, { name = d.id, cf = base * placeCF(d.pos, d.rotY) * CFrame.new(0, d.height / 2, 0),
			size = Vector3.new(d.width, d.height, depth) })
	end
	return out
end

-- Returns a list of { name, ok, detail }. With an arena model, spawn pads (<Arena>.Spawns) and the model's own
-- bounding box are checked too.
function MapPlacer.validate(arenaId: string, arena: Model?): { { name: string, ok: boolean, detail: string } }
	local results = {}
	local function check(name: string, ok: boolean, detail: string?)
		table.insert(results, { name = name, ok = ok, detail = detail or "" })
	end
	local data = mapData(arenaId)
	check(arenaId .. " placement data present", data ~= nil)
	if not data then
		return results
	end
	local missing = {}
	local wanted: { [string]: boolean } = {}
	for _, p in data.destructibles or {} do
		wanted[p.kit] = true
	end
	for _, d in data.doorways or {} do
		wanted[d.kit or "door_wood"] = true
	end
	if #(data.glazing or {}) > 0 then
		wanted.window_glass = true
	end
	for kitId in wanted do
		if not EnvKit.get(kitId) then
			table.insert(missing, kitId)
		end
	end
	table.sort(missing)
	check("every kit exists", #missing == 0, table.concat(missing, ", "))
	-- a doorway must be wide and tall enough to hold its door frame
	local tight = {}
	for _, d in data.doorways or {} do
		local frame = frameSize(d.kit or "door_wood")
		if d.width < frame.X + 0.4 or d.height < frame.Y then
			table.insert(tight, d.id)
		end
	end
	check("every doorway fits its door frame", #tight == 0, table.concat(tight, ", "))
	local o = origin(arena)
	local boxes = MapPlacer.footprints(arenaId, o)
	local clash = {}
	for i = 1, #boxes do
		for j = i + 1, #boxes do
			local a, b = boxes[i], boxes[j]
			local joined = a.joins == b.name or b.joins == a.name
			if not joined and overlap(a, b, 0.25) then
				table.insert(clash, boxes[i].name .. "/" .. boxes[j].name)
			end
		end
	end
	check("placements do not overlap each other", #clash == 0, table.concat(clash, ", "))
	local outside = {}
	local bmin, bmax = data.boundsMin :: Vector3, data.boundsMax :: Vector3
	for _, b in boxes do
		local lo, hi = corners(b)
		local lo0, hi0 = o:PointToObjectSpace(lo), o:PointToObjectSpace(hi)
		local l = lo0:Min(hi0)
		local h = lo0:Max(hi0)
		if l.X < bmin.X or l.Y < bmin.Y or l.Z < bmin.Z or h.X > bmax.X or h.Y > bmax.Y or h.Z > bmax.Z then
			table.insert(outside, b.name)
		end
	end
	check("everything inside the arena bounds", #outside == 0, table.concat(outside, ", "))
	if arena then
		local acf, asize = arena:GetBoundingBox()
		local outModel = {}
		for _, b in boxes do
			local lo, hi = corners(b)
			for _, p in { lo, hi } do
				local lp = acf:PointToObjectSpace(p)
				if math.abs(lp.X) > asize.X / 2 + 0.5 or math.abs(lp.Y) > asize.Y / 2 + 0.5 or math.abs(lp.Z) > asize.Z / 2 + 0.5 then
					table.insert(outModel, b.name)
					break
				end
			end
		end
		check("everything inside the arena model's bounding box", #outModel == 0, table.concat(outModel, ", "))
		local spawns = arena:FindFirstChild("Spawns", true)
		local pads = {}
		for _, d in (if spawns then spawns:GetDescendants() else {}) do
			if d:IsA("SpawnLocation") then
				table.insert(pads, d)
			end
		end
		check("arena has spawn pads to test against", #pads > 0, ("%d pads"):format(#pads))
		local near = {}
		for _, pad in pads do
			local pb: Box = { name = pad:GetFullName(), cf = pad.CFrame, size = pad.Size + Vector3.new(0, 8, 0) }
			for _, b in boxes do
				if overlap(b, pb, b.clearance or data.spawnClearance or 6) then
					table.insert(near, b.name .. "~" .. pad.Name)
				end
			end
		end
		check(("nothing within %d studs of a spawn pad (cover: %d, for the bike pads)"):format(data.spawnClearance or 6,
			data.coverSpawnClearance or data.spawnClearance or 6), #near == 0, table.concat(near, ", "))
	end
	local _ = Workspace
	return results
end

return MapPlacer
