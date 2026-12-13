--!strict
-- [Creator] Mountain and terrain cuts (docs/blackline/TRUE_SLASH.md 3). A helper of BuildingCut (it
-- is not a CreatorSystem handler): BuildingCut.onSlash calls TerrainCut.slash after the building lane,
-- BuildingCut.restoreAll calls TerrainCut.restoreAll, BuildingCut.pushLoose calls TerrainCut.pushLoose.
-- It never requires BuildingCut or CreatorSystem.
--
--   TerrainCut.init(ctx)
--   TerrainCut.slash(player, origin, direction, normal, laneLen) -> Vector3?   the terrain point the
--       blade bit (nil: it reached no terrain), for the volcano check
--   TerrainCut.restoreAll() -> number   terrain cuts put back (newest first); rocks removed
--   TerrainCut.wouldTrap(roots) -> boolean   a restore would refill solid terrain around one of these
--       character roots (BuildingCut.tryRestore: Public servers wait instead of lifting a human out)
--   TerrainCut.pushLoose(centre, radius, speed) -> number
--   TerrainCut.stats() -> { [string]: number }
--
-- How a cut works:
--   1. A ray from the slasher's head along the look direction (map geometry, CreatorConfig.TerrainCut
--      .ReachStuds) must reach Terrain first; buildings in the way stop it.
--   2. The blade is a sheet in the slash plane: from just before that point, ReachStuds along the look,
--      HalfWidthStuds either side. TerrainSlice.region gives the voxel box around it (plus LiftStuds
--      above, so a sliced-off peak is inside the box); a box over MaxRegionVoxels is shortened.
--   3. Terrain:ReadVoxels, then TerrainSlice.plan: the kerf (a KerfStuds slot along the plane) and every
--      piece the kerf cut loose from the rest of the world become Air. A loose piece over
--      MaxDetachVoxels only gets the kerf (a gash). Voxels inside an EnvProtected volume never change.
--   4. Terrain:WriteVoxels. The changed voxels are remembered sparsely (index, material, occupancy) so
--      restoreAll can write them back. The loose piece falls as up to MaxChunks rock Parts (material and
--      colour of the terrain they came from), server-owned, capped and timed like building debris.
-- Limits: MaxCutsPerMinute, MaxSnapshots remembered cuts (further cuts are refused, never lost),
-- MaxRocks loose rocks.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local TerrainSlice = require(Shared.Util.TerrainSlice)
local ConvexSlice = require(Shared.Util.ConvexSlice)
local Validate = require(Shared.Util.Validate)
local EnvConfig = require(Shared.Environment.EnvConfig)

type Ctx = any

local TerrainCut = {}

local CFG = CreatorConfig.TerrainCut

-- Geometry bounds (not gameplay tuning).
local SOLID_OCCUPANCY = 0.05 -- a voxel at least this full is rock for the cut
local START_BEFORE_HIT = 2 -- the blade sheet starts this many kerfs before the terrain point
local SHRINK = 0.75 -- a too-large read box is shortened along the aim by this factor per try
local MIN_REACH = 16 -- never shorten the sheet below this (studs)
local ROCK_SIZE_JITTER = 0.25 -- rock chunks are 75..100 % of their cell on each axis
local ROCK_SPIN = 4 -- rad/s of random tumble on a falling rock
local EVICT_LIFT = 3 -- studs above the surface a character trapped by a restore is moved to
local BODY_HALF = Vector3.new(1.5, 3, 1.5) -- wouldTrap: half size of the box a character takes up around its root

local AIR = Enum.Material.Air
local WATER = Enum.Material.Water

type Snapshot = {
	lo: Vector3,
	hi: Vector3,
	xs: { number },
	ys: { number },
	zs: { number },
	materials: { Enum.Material },
	occupancies: { number },
}
type Rock = { part: BasePart, at: number }

local ctx: Ctx = nil
local snapshots: { Snapshot } = {}
local rocks: { Rock } = {}
local cutTimes: { number } = {}
local counters = { cuts = 0, voxels = 0, chunks = 0, refused = 0 }

local function terrain(): Terrain
	return workspace.Terrain
end

local function rockFolder(): Folder?
	if ctx == nil then
		return nil
	end
	local ok, folder = pcall(ctx.runFolder, CFG.DebrisFolder)
	if ok and typeof(folder) == "Instance" and folder:IsA("Folder") then
		return folder
	end
	return nil
end

local function budgetLeft(): boolean
	local now = os.clock()
	while #cutTimes > 0 and now - cutTimes[1] > 60 do
		table.remove(cutTimes, 1)
	end
	return #cutTimes < CFG.MaxCutsPerMinute
end

local function voxelCount(lo: Vector3, hi: Vector3, res: number): number
	local n = (hi - lo) / res
	return math.max(n.X, 0) * math.max(n.Y, 0) * math.max(n.Z, 0)
end

-- EnvProtected boxes that overlap [lo, hi] (spawns, objectives: their ground never changes).
local function protectedBoxes(lo: Vector3, hi: Vector3): { { lo: Vector3, hi: Vector3 } }
	local out = {}
	for _, v in CollectionService:GetTagged(EnvConfig.Tags.Protected) do
		if v:IsA("BasePart") and v:IsDescendantOf(workspace) then
			local cf, size = v.CFrame, v.Size
			local h = size / 2
			local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
			local ext = Vector3.new(
				math.abs(r.X) * h.X + math.abs(u.X) * h.Y + math.abs(l.X) * h.Z,
				math.abs(r.Y) * h.X + math.abs(u.Y) * h.Y + math.abs(l.Y) * h.Z,
				math.abs(r.Z) * h.X + math.abs(u.Z) * h.Y + math.abs(l.Z) * h.Z
			)
			local blo, bhi = cf.Position - ext, cf.Position + ext
			if blo.X < hi.X and bhi.X > lo.X and blo.Y < hi.Y and bhi.Y > lo.Y and blo.Z < hi.Z and bhi.Z > lo.Z then
				table.insert(out, { lo = blo, hi = bhi })
			end
		end
	end
	return out
end

local function insideAny(p: Vector3, boxes: { { lo: Vector3, hi: Vector3 } }): boolean
	for _, b in boxes do
		if p.X >= b.lo.X and p.X <= b.hi.X and p.Y >= b.lo.Y and p.Y <= b.hi.Y and p.Z >= b.lo.Z and p.Z <= b.hi.Z then
			return true
		end
	end
	return false
end

local function destroyRock(entry: Rock)
	local index = table.find(rocks, entry)
	if index then
		table.remove(rocks, index)
	end
	if entry.part.Parent ~= nil then
		entry.part:Destroy()
	end
end

local function partMaterial(material: any): Enum.Material
	if typeof(material) == "EnumItem" and material.EnumType == Enum.Material and material ~= AIR and material ~= WATER then
		return material :: Enum.Material
	end
	local fallback = (Enum.Material :: any)[CFG.RockMaterial]
	return if fallback then fallback else Enum.Material.Slate
end

local function spawnRocks(chunks: { TerrainSlice.Chunk }, push: Vector3)
	local folder = rockFolder()
	if folder == nil then
		return
	end
	local t = terrain()
	for _, chunk in chunks do
		local material = partMaterial(chunk.material)
		local rock = Instance.new("Part")
		rock.Name = "CreatorRock"
		rock.Shape = Enum.PartType.Block
		local jitter = function(): number
			return 1 - math.random() * ROCK_SIZE_JITTER
		end
		rock.Size = Vector3.new(chunk.size.X * jitter(), chunk.size.Y * jitter(), chunk.size.Z * jitter())
		rock.CFrame = CFrame.new(chunk.centre) * CFrame.Angles(math.random() * 0.6 - 0.3, math.random() * math.pi * 2, math.random() * 0.6 - 0.3)
		rock.Material = material
		local okColor, color = pcall(function(): Color3
			return t:GetMaterialColor(material)
		end)
		rock.Color = if okColor then color else Color3.fromRGB(110, 100, 92)
		rock.TopSurface = Enum.SurfaceType.Smooth
		rock.BottomSurface = Enum.SurfaceType.Smooth
		rock.CanTouch = false
		rock.CanQuery = false
		rock.CastShadow = true
		rock:SetAttribute("CreatorCutPiece", true)
		rock.Anchored = false
		rock.Parent = folder
		pcall(function()
			rock:SetNetworkOwner(nil)
		end)
		rock.AssemblyLinearVelocity = push + Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 6
		rock.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * ROCK_SPIN
		local entry: Rock = { part = rock, at = os.clock() }
		table.insert(rocks, entry)
		while #rocks > CFG.MaxRocks do
			destroyRock(rocks[1])
		end
		task.delay(CFG.RockLifetimeSeconds, function()
			if table.find(rocks, entry) then
				destroyRock(entry)
			end
		end)
		counters.chunks += 1
	end
end

-- The terrain point the blade reaches first, or nil (a building, nothing, or out of reach).
local function firstTerrain(origin: Vector3, direction: Vector3): Vector3?
	local params: RaycastParams = ctx.Map.geometryParams()
	local hit = workspace:Raycast(origin, direction * CFG.ReachStuds, params)
	if hit and hit.Instance == terrain() then
		return hit.Position
	end
	return nil
end

function TerrainCut.slash(_player: Player, origin: Vector3, direction: Vector3, normal: Vector3, _laneLen: number): Vector3?
	if ctx == nil or not CFG.Enabled then
		return nil
	end
	if not Validate.finiteVector3(origin) or not Validate.finiteVector3(direction) or not Validate.finiteVector3(normal) then
		return nil
	end
	local d = direction.Unit
	local hit = firstTerrain(origin, d)
	if hit == nil then
		return nil
	end
	if not budgetLeft() or #snapshots >= CFG.MaxSnapshots then
		counters.refused += 1
		return hit
	end
	local res = CFG.Resolution
	local reach = math.max(CFG.ReachStuds - (hit - origin).Magnitude, MIN_REACH)
	local blade: TerrainSlice.Blade = {
		point = hit,
		normal = normal.Unit,
		along = d,
		alongMin = -START_BEFORE_HIT * CFG.KerfStuds,
		alongMax = reach,
		halfWidth = CFG.HalfWidthStuds,
		kerf = CFG.KerfStuds,
	}
	local lo, hi = TerrainSlice.region(blade, CFG.LiftStuds, res)
	while voxelCount(lo, hi, res) > CFG.MaxRegionVoxels and blade.alongMax > MIN_REACH do
		blade.alongMax = math.max(blade.alongMax * SHRINK, MIN_REACH)
		lo, hi = TerrainSlice.region(blade, CFG.LiftStuds, res)
	end
	if voxelCount(lo, hi, res) > CFG.MaxRegionVoxels then
		counters.refused += 1
		return hit
	end
	local t = terrain()
	local region = Region3.new(lo, hi)
	local okRead, materials, occupancies = pcall(function()
		return t:ReadVoxels(region, res)
	end)
	if not okRead then
		warn("[Creator] terrain read failed: " .. tostring(materials))
		return hit
	end
	local size: Vector3 = (materials :: any).Size
	local nx, ny, nz = size.X, size.Y, size.Z
	local solid: { { { boolean } } } = table.create(nx)
	for x = 1, nx do
		local mx, ox = materials[x], occupancies[x]
		local plane = table.create(ny)
		for y = 1, ny do
			local my, oy = mx[y], ox[y]
			local row = table.create(nz, false)
			for z = 1, nz do
				local m = my[z]
				row[z] = oy[z] >= SOLID_OCCUPANCY and m ~= AIR and m ~= WATER
			end
			plane[y] = row
		end
		solid[x] = plane
	end
	local grid: TerrainSlice.Grid = { origin = lo, resolution = res, nx = nx, ny = ny, nz = nz, solid = solid, material = materials }
	local plan = TerrainSlice.plan(grid, blade, {
		maxChunks = CFG.MaxChunks,
		chunkVoxels = CFG.ChunkVoxels,
		maxDetach = CFG.MaxDetachVoxels,
		minChunkVoxels = CFG.MinChunkVoxels,
	})
	if plan.kerf + plan.detached == 0 then
		return hit
	end
	local guard = protectedBoxes(lo, hi)
	local snap: Snapshot = { lo = lo, hi = hi, xs = {}, ys = {}, zs = {}, materials = {}, occupancies = {} }
	local clear = plan.clear
	for x = 1, nx do
		local cx, mx, ox = clear[x], materials[x], occupancies[x]
		for y = 1, ny do
			local cy, my, oy = cx[y], mx[y], ox[y]
			for z = 1, nz do
				if cy[z] and (#guard == 0 or not insideAny(TerrainSlice.voxelCentre(grid, x, y, z), guard)) then
					table.insert(snap.xs, x)
					table.insert(snap.ys, y)
					table.insert(snap.zs, z)
					table.insert(snap.materials, my[z])
					table.insert(snap.occupancies, oy[z])
					my[z] = AIR
					oy[z] = 0
				end
			end
		end
	end
	if #snap.xs == 0 then
		return hit
	end
	local okWrite, err = pcall(function()
		t:WriteVoxels(region, res, materials, occupancies)
	end)
	if not okWrite then
		warn("[Creator] terrain write failed: " .. tostring(err))
		return hit
	end
	table.insert(snapshots, snap)
	table.insert(cutTimes, os.clock())
	counters.cuts += 1
	counters.voxels += #snap.xs
	local tilt = ConvexSlice.tiltFromLevel(blade.normal)
	local push = Vector3.zero
	if tilt > math.rad(CreatorConfig.Cut.SlideTiltDegrees) and tilt < math.rad(90 - CreatorConfig.Cut.StandingCutDegrees) then
		push = ConvexSlice.slideDirection(blade.normal) * CFG.SlideImpulse
	end
	spawnRocks(plan.chunks, push)
	local main = if #plan.chunks > 0 then partMaterial(plan.chunks[1].material) else partMaterial(materials[1][1][1])
	local okColor, color = pcall(function(): Color3
		return t:GetMaterialColor(main)
	end)
	ctx.fx("TerrainCut", hit, blade.normal, d, blade.alongMax, CFG.HalfWidthStuds,
		if okColor then color else Color3.fromRGB(110, 100, 92), #plan.chunks)
	return hit
end

function TerrainCut.pushLoose(centre: Vector3, radius: number, speed: number): number
	local pushed = 0
	for _, entry in rocks do
		local part = entry.part
		if part.Parent ~= nil and not part.Anchored then
			local offset = part.Position - centre
			local distance = offset.Magnitude
			if distance <= radius then
				local away = if distance > 0.05 then offset / distance else Vector3.yAxis
				part.AssemblyLinearVelocity += away * speed * (1 - distance / radius)
				pushed += 1
			end
		end
	end
	return pushed
end

-- Characters inside rock that a restore just put back are lifted onto its surface.
local function evict(areas: { { lo: Vector3, hi: Vector3 } })
	local t = terrain()
	local roots: { BasePart } = {}
	local function addModel(model: Instance)
		local root = model:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			table.insert(roots, root)
		end
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			addModel(p.Character)
		end
	end
	if ctx then
		for _, folder in { ctx.Map.bots, ctx.Map.dummies } do
			if typeof(folder) == "Instance" then
				for _, m in folder:GetChildren() do
					addModel(m)
				end
			end
		end
	end
	local res = CFG.Resolution
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { t }
	for _, root in roots do
		local p = root.Position
		if not insideAny(p, areas) then
			continue
		end
		local ok, mats, occs = pcall(function()
			return t:ReadVoxels(Region3.new(p - Vector3.one * 0.1, p + Vector3.one * 0.1):ExpandToGrid(res), res)
		end)
		if not ok or (mats :: any).Size.X < 1 then
			continue
		end
		if occs[1][1][1] < 0.5 or mats[1][1][1] == AIR then
			continue
		end
		local top = p + Vector3.new(0, CFG.LiftStuds + 200, 0)
		local hit = workspace:Raycast(top, Vector3.new(0, -(CFG.LiftStuds + 400), 0), params)
		local model = root.Parent
		if hit and model and model:IsA("Model") then
			model:PivotTo(CFrame.new(hit.Position + Vector3.new(0, EVICT_LIFT + root.Size.Y, 0)) * root.CFrame.Rotation)
		end
	end
end

-- True when restoring would refill solid terrain (not air or water) inside the box a character takes
-- up around any of these roots. Read only: nothing changes.
function TerrainCut.wouldTrap(roots: { BasePart }): boolean
	if #roots == 0 or #snapshots == 0 then
		return false
	end
	local res = CFG.Resolution
	for _, root in roots do
		local lo, hi = root.Position - BODY_HALF, root.Position + BODY_HALF
		for _, snap in snapshots do
			if hi.X < snap.lo.X or lo.X > snap.hi.X or hi.Y < snap.lo.Y or lo.Y > snap.hi.Y or hi.Z < snap.lo.Z or lo.Z > snap.hi.Z then
				continue
			end
			local x0, x1 = math.floor((lo.X - snap.lo.X) / res) + 1, math.floor((hi.X - snap.lo.X) / res) + 1
			local y0, y1 = math.floor((lo.Y - snap.lo.Y) / res) + 1, math.floor((hi.Y - snap.lo.Y) / res) + 1
			local z0, z1 = math.floor((lo.Z - snap.lo.Z) / res) + 1, math.floor((hi.Z - snap.lo.Z) / res) + 1
			for k = 1, #snap.xs do
				local x, y, z = snap.xs[k], snap.ys[k], snap.zs[k]
				if x >= x0 and x <= x1 and y >= y0 and y <= y1 and z >= z0 and z <= z1 then
					local material = snap.materials[k]
					if snap.occupancies[k] > 0 and material ~= AIR and material ~= WATER then
						return true
					end
				end
			end
		end
	end
	return false
end

function TerrainCut.restoreAll(): number
	for i = #rocks, 1, -1 do
		local part = rocks[i].part
		if part.Parent ~= nil then
			part:Destroy()
		end
	end
	table.clear(rocks)
	local folder = rockFolder()
	if folder then
		folder:ClearAllChildren()
	end
	local t = terrain()
	local res = CFG.Resolution
	local restored = 0
	local areas = {}
	for i = #snapshots, 1, -1 do
		local snap = snapshots[i]
		local region = Region3.new(snap.lo, snap.hi)
		local ok, err = pcall(function()
			local materials, occupancies = t:ReadVoxels(region, res)
			for k = 1, #snap.xs do
				local x, y, z = snap.xs[k], snap.ys[k], snap.zs[k]
				materials[x][y][z] = snap.materials[k]
				occupancies[x][y][z] = snap.occupancies[k]
			end
			t:WriteVoxels(region, res, materials, occupancies)
		end)
		if ok then
			restored += 1
			table.insert(areas, { lo = snap.lo, hi = snap.hi })
		else
			warn("[Creator] terrain restore failed: " .. tostring(err))
		end
	end
	table.clear(snapshots)
	table.clear(cutTimes)
	if #areas > 0 then
		evict(areas)
	end
	return restored
end

function TerrainCut.stats(): { [string]: number }
	return {
		cuts = counters.cuts,
		voxels = counters.voxels,
		chunks = counters.chunks,
		refused = counters.refused,
		remembered = #snapshots,
		rocks = #rocks,
	}
end

function TerrainCut.init(context: Ctx)
	ctx = context
end

return TerrainCut
