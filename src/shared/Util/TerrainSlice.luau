--!strict
-- [Creator] Pure terrain cut planner for mountain slashes (docs/blackline/TRUE_SLASH.md 3).
-- No requires, no Instances, no services: Lune tests load it with the @lune/roblox datatypes alone.
--
-- The server reads a box of terrain voxels around the blade (Terrain:ReadVoxels), asks plan() what to
-- remove, writes Air there (Terrain:WriteVoxels) and spawns the returned rock chunks. Restore writes
-- the saved voxels back.
--
-- What a cut removes:
--   1. the kerf: every solid voxel whose centre is within kerf / 2 of the blade plane and inside the
--      blade sheet (along the sheet from alongMin to alongMax, across it within halfWidth);
--   2. everything the kerf cut loose: a flood fill from the solid voxels on the faces of the box
--      (the rest of the world, which holds them up) through solid voxels; whatever it never reaches
--      is a detached piece (a mountain top sliced clean off, an overhang cut from below) and falls as
--      rock chunks. A piece that still reaches the box faces stays: a slash part way into a mountain
--      leaves a gash, a slash through a peak drops the peak.
-- Detached voxels are grouped into cubic cells; each cell becomes one rock chunk (centre, size, the
-- most common material, voxel count). The cell grows until there are at most maxChunks chunks.
--
--   TerrainSlice.plan(grid, blade, options) -> Plan
--     grid    = { origin: Vector3 (min corner), resolution: number, nx, ny, nz: number,
--                 solid: { { { boolean } } } ([x][y][z], 1-based), material: { { { any } } }? }
--     blade   = { point: Vector3, normal: Vector3, along: Vector3, alongMin: number, alongMax: number,
--                 halfWidth: number, kerf: number }
--     options = { maxChunks: number, chunkVoxels: number, maxDetach: number, minChunkVoxels: number? }
--   Plan = { clear: { { { boolean } } }, kerf: number, detached: number, chunks: { Chunk },
--            tooBig: boolean }   (tooBig: the loose piece was over maxDetach voxels: kerf only)
--   TerrainSlice.voxelCentre(grid, x, y, z) -> Vector3
--   TerrainSlice.region(blade, lift, resolution) -> (Vector3 min, Vector3 max) voxel-aligned box that
--       holds the blade sheet and `lift` studs above it

local TerrainSlice = {}

export type Grid = {
	origin: Vector3,
	resolution: number,
	nx: number,
	ny: number,
	nz: number,
	solid: { { { boolean } } },
	material: { { { any } } }?,
}
export type Blade = {
	point: Vector3,
	normal: Vector3,
	along: Vector3,
	alongMin: number,
	alongMax: number,
	halfWidth: number,
	kerf: number,
}
export type Options = { maxChunks: number, chunkVoxels: number, maxDetach: number, minChunkVoxels: number? }
export type Chunk = { centre: Vector3, size: Vector3, voxels: number, material: any }
export type Plan = {
	clear: { { { boolean } } },
	kerf: number,
	detached: number,
	chunks: { Chunk },
	tooBig: boolean,
}

local CHUNK_FILL = 0.92 -- a chunk is drawn a little smaller than its cell so neighbours never start overlapping

function TerrainSlice.voxelCentre(grid: Grid, x: number, y: number, z: number): Vector3
	local r = grid.resolution
	return grid.origin + Vector3.new((x - 0.5) * r, (y - 0.5) * r, (z - 0.5) * r)
end

local function grid3(nx: number, ny: number, nz: number): { { { boolean } } }
	local g = table.create(nx)
	for x = 1, nx do
		local plane = table.create(ny)
		for y = 1, ny do
			plane[y] = table.create(nz, false)
		end
		g[x] = plane
	end
	return g
end

-- The blade frame: unit normal n, unit along d (in the plane), unit across a = d x n.
local function frame(blade: Blade): (Vector3, Vector3, Vector3)
	local n = blade.normal.Unit
	local d = blade.along - n * blade.along:Dot(n)
	if d.Magnitude < 1e-6 then
		d = n:Cross(if math.abs(n.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis)
	end
	d = d.Unit
	return n, d, d:Cross(n)
end

function TerrainSlice.region(blade: Blade, lift: number, resolution: number): (Vector3, Vector3)
	local n, d, a = frame(blade)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = -lo
	local half = blade.kerf / 2 + resolution
	for _, u in { blade.alongMin, blade.alongMax } do
		for _, w in { -blade.halfWidth, blade.halfWidth } do
			for _, h in { -half, half + math.max(lift, 0) } do
				-- `lift` goes straight up (the loose piece sits above the cut), the kerf across the plane
				local p = blade.point + d * u + a * w + (if h > half then n * half + Vector3.yAxis * (h - half) else n * h)
				lo = lo:Min(p)
				hi = hi:Max(p)
			end
		end
	end
	local function snapDown(v: number): number
		return math.floor(v / resolution) * resolution
	end
	local function snapUp(v: number): number
		return math.ceil(v / resolution) * resolution
	end
	return Vector3.new(snapDown(lo.X), snapDown(lo.Y), snapDown(lo.Z)), Vector3.new(snapUp(hi.X), snapUp(hi.Y), snapUp(hi.Z))
end

local function chunksFor(grid: Grid, loose: { { number } }, cell: number, minVoxels: number): { Chunk }
	local cells: { [number]: { count: number, sum: Vector3, lo: Vector3, hi: Vector3, mats: { [any]: number } } } = {}
	local cx, cy = math.ceil(grid.nx / cell), math.ceil(grid.ny / cell)
	for _, v in loose do
		local x, y, z = v[1], v[2], v[3]
		local key = math.floor((x - 1) / cell) + cx * (math.floor((y - 1) / cell) + cy * math.floor((z - 1) / cell))
		local c = cells[key]
		local p = Vector3.new(x, y, z)
		if c == nil then
			c = { count = 0, sum = Vector3.zero, lo = p, hi = p, mats = {} }
			cells[key] = c
		end
		c.count += 1
		c.sum += p
		c.lo = c.lo:Min(p)
		c.hi = c.hi:Max(p)
		local materials = grid.material
		if materials then
			local m = materials[x][y][z]
			if m ~= nil then
				c.mats[m] = (c.mats[m] or 0) + 1
			end
		end
	end
	local out: { Chunk } = {}
	local r = grid.resolution
	for _, c in cells do
		if c.count < minVoxels then
			continue
		end
		local best, bestCount = nil, 0
		for m, k in c.mats do
			if k > bestCount then
				best, bestCount = m, k
			end
		end
		local mean = c.sum / c.count
		table.insert(out, {
			centre = grid.origin + (mean - Vector3.new(0.5, 0.5, 0.5)) * r,
			size = (c.hi - c.lo + Vector3.one) * r * CHUNK_FILL,
			voxels = c.count,
			material = best,
		})
	end
	-- Biggest first, so a caller that runs out of part budget drops the crumbs.
	table.sort(out, function(p, q)
		return p.voxels > q.voxels
	end)
	return out
end

function TerrainSlice.plan(grid: Grid, blade: Blade, options: Options): Plan
	local nx, ny, nz = grid.nx, grid.ny, grid.nz
	local solid = grid.solid
	local clear = grid3(nx, ny, nz)
	local n, d, a = frame(blade)
	local halfKerf = math.max(blade.kerf, grid.resolution) / 2
	local p0 = blade.point
	local kerf = 0
	-- 1. The kerf.
	for x = 1, nx do
		for y = 1, ny do
			for z = 1, nz do
				if solid[x][y][z] then
					local rel = TerrainSlice.voxelCentre(grid, x, y, z) - p0
					if math.abs(rel:Dot(n)) <= halfKerf then
						local u = rel:Dot(d)
						if u >= blade.alongMin and u <= blade.alongMax and math.abs(rel:Dot(a)) <= blade.halfWidth then
							clear[x][y][z] = true
							kerf += 1
						end
					end
				end
			end
		end
	end
	-- 2. Flood fill from the box faces through solid voxels that stay.
	local reached = grid3(nx, ny, nz)
	local queue: { number } = {}
	local function push(x: number, y: number, z: number)
		if solid[x][y][z] and not clear[x][y][z] and not reached[x][y][z] then
			reached[x][y][z] = true
			table.insert(queue, x)
			table.insert(queue, y)
			table.insert(queue, z)
		end
	end
	for x = 1, nx do
		for y = 1, ny do
			for z = 1, nz do
				if x == 1 or x == nx or y == 1 or y == ny or z == 1 or z == nz then
					push(x, y, z)
				end
			end
		end
	end
	local head = 1
	while head <= #queue do
		local x, y, z = queue[head], queue[head + 1], queue[head + 2]
		head += 3
		if x > 1 then push(x - 1, y, z) end
		if x < nx then push(x + 1, y, z) end
		if y > 1 then push(x, y - 1, z) end
		if y < ny then push(x, y + 1, z) end
		if z > 1 then push(x, y, z - 1) end
		if z < nz then push(x, y, z + 1) end
	end
	-- 3. What was never reached is loose.
	local loose: { { number } } = {}
	for x = 1, nx do
		for y = 1, ny do
			for z = 1, nz do
				if solid[x][y][z] and not clear[x][y][z] and not reached[x][y][z] then
					table.insert(loose, { x, y, z })
				end
			end
		end
	end
	if #loose > options.maxDetach then
		return { clear = clear, kerf = kerf, detached = 0, chunks = {}, tooBig = true }
	end
	for _, v in loose do
		clear[v[1]][v[2]][v[3]] = true
	end
	local chunks: { Chunk } = {}
	if #loose > 0 then
		local cell = math.max(1, math.floor(options.chunkVoxels))
		local minVoxels = math.max(1, options.minChunkVoxels or 1)
		chunks = chunksFor(grid, loose, cell, minVoxels)
		while #chunks > options.maxChunks and cell < math.max(nx, ny, nz) do
			cell += 1
			chunks = chunksFor(grid, loose, cell, minVoxels)
		end
	end
	return { clear = clear, kerf = kerf, detached = #loose, chunks = chunks, tooBig = false }
end

return TerrainSlice
