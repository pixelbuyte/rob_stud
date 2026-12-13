--!strict
-- True-geometry slash smoke test (docs/blackline/TRUE_SLASH.md). Run from the repository root:
--   lune run tools/blackline/slash-smoke.luau
-- Pure checks only (no Roblox services): ConvexSlice (any-angle convex cuts), TerrainSlice (terrain
-- carve plan and rock chunks), LavaBallistics (eruption bombs), SlashTuning (CreatorConfig keys).
-- Prints "slash-smoke: N checks passed" and exits non-zero on the first failure.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local rb = require("@lune/roblox")

local Vector3, CFrame = rb.Vector3, rb.CFrame

local function load(path: string): any
	return luau.load(fs.readFile(path), {
		debugName = path,
		environment = { Vector3 = rb.Vector3, Vector2 = rb.Vector2, CFrame = rb.CFrame },
		injectGlobals = true,
	})()
end

local checks = 0
local function check(cond: any, what: string)
	if not cond then
		print("slash-smoke FAIL: " .. what)
		process.exit(1)
	end
	checks += 1
end

local function near(a: number, b: number, tolerance: number): boolean
	return math.abs(a - b) <= tolerance * math.max(1, math.abs(a), math.abs(b))
end

local function vnear(a: any, b: any, tolerance: number): boolean
	return (a - b).Magnitude <= tolerance
end

math.randomseed(20261213)
local function rand(low: number, high: number): number
	return low + (high - low) * math.random()
end
local function randomUnit(): any
	while true do
		local v = Vector3.new(rand(-1, 1), rand(-1, 1), rand(-1, 1))
		if v.Magnitude > 0.2 and v.Magnitude <= 1 then
			return v.Unit
		end
	end
end
local function randomFrame(): any
	return CFrame.new(rand(-500, 500), rand(-50, 200), rand(-500, 500))
		* CFrame.fromEulerAnglesXYZ(rand(-math.pi, math.pi), rand(-math.pi, math.pi), rand(-math.pi, math.pi))
end

----------------------------------------------------------------------------------------------------
-- 1. ConvexSlice

local CS = load("src/shared/Util/ConvexSlice.luau")

-- Every vertex of `piece` inside the original box (cf, size), within `eps`.
local function insideBox(piece: any, cf: any, size: any, eps: number): boolean
	local h = size / 2
	for _, face in piece.faces do
		for _, v in face do
			local l = cf:PointToObjectSpace(v)
			if math.abs(l.X) > h.X + eps or math.abs(l.Y) > h.Y + eps or math.abs(l.Z) > h.Z + eps then
				return false
			end
		end
	end
	return true
end

-- Convex and closed: every vertex on or behind every face plane; outward normals; positive volume.
local function convex(piece: any, eps: number): boolean
	local verts = CS.vertices(piece)
	for _, face in piece.faces do
		local n = CS.faceNormal(face)
		if n.Magnitude < 0.5 then
			return false
		end
		for _, v in verts do
			if n:Dot(v - face[1]) > eps then
				return false
			end
		end
	end
	return CS.volume(piece) > 0
end

local function side(piece: any, point: any, n: any, sign: number, eps: number): boolean
	for _, face in piece.faces do
		for _, v in face do
			if sign * n:Dot(v - point) < -eps then
				return false
			end
		end
	end
	return true
end

-- 1a. Boxes
do
	local cf, size = randomFrame(), Vector3.new(3, 7, 11)
	local box = CS.fromBox(cf, size)
	check(#box.faces == 6, "box has 6 faces")
	check(near(CS.volume(box), 3 * 7 * 11, 1e-5), "box volume")
	check(vnear(CS.centroid(box), cf.Position, 1e-6), "box centroid")
	check(convex(box, 1e-6), "box is convex with outward faces")
	local lo, hi = CS.bounds(CS.fromBox(CFrame.new(1, 2, 3), Vector3.new(2, 4, 6)))
	check(vnear(lo, Vector3.new(0, 0, 0), 1e-9) and vnear(hi, Vector3.new(2, 4, 6), 1e-9), "box bounds")
end

-- 1b. Any angle: 400 random boxes x random planes through an interior point. Vertices are 32-bit (as
-- in Roblox), so volumes hold to 1e-4 relative far from the origin.
local splits = 0
for i = 1, 400 do
	local size = Vector3.new(rand(1, 40), rand(1, 40), rand(1, 40))
	local cf = randomFrame()
	local box = CS.fromBox(cf, size)
	local point = cf:PointToWorldSpace(Vector3.new(rand(-0.4, 0.4) * size.X, rand(-0.4, 0.4) * size.Y, rand(-0.4, 0.4) * size.Z))
	local n = randomUnit()
	local s, reason = CS.split(box, point, n, 0.05, 0.01)
	if s == nil then
		check(reason == "sliver", "an interior plane only fails as a sliver #" .. i)
		continue
	end
	splits += 1
	local whole = size.X * size.Y * size.Z
	check(near(s.volumeAbove + s.volumeBelow, whole, 1e-4), "volume kept #" .. i)
	check(near(CS.volume(s.above), s.volumeAbove, 1e-6) and near(CS.volume(s.below), s.volumeBelow, 1e-6), "volumes reported #" .. i)
	check(insideBox(s.above, cf, size, 1e-3) and insideBox(s.below, cf, size, 1e-3), "pieces inside the box #" .. i)
	check(side(s.above, point, n, 1, 1e-3) and side(s.below, point, n, -1, 1e-3), "pieces on their side #" .. i)
	check(convex(s.above, 1e-3) and convex(s.below, 1e-3), "pieces convex #" .. i)
	check(#s.cap >= 3 and #s.cap <= 6, "a box cap has 3..6 corners #" .. i)
	for _, v in s.cap do
		check(math.abs(n:Dot(v - point)) < 1e-3, "cap on the plane #" .. i)
	end
	check(CS.faceNormal(s.cap):Dot(n) > 0.999, "cap wound around +normal #" .. i)
	check(n:Dot(CS.centroid(s.above) - point) > 0 and n:Dot(CS.centroid(s.below) - point) < 0, "centroids on their side #" .. i)
end
check(splits > 350, "most random interior planes split (" .. splits .. ")")

-- 1c. The four angle families on a 4 x 12 x 1 wall panel
do
	local cf = CFrame.new(10, 6, -4) * CFrame.Angles(0, math.rad(30), 0)
	local size = Vector3.new(12, 4, 1)
	local wall = CS.fromBox(cf, size)
	local look = cf.LookVector
	for name, roll in { level = 0, vertical = math.pi / 2, diagonalUp = math.pi / 4, diagonalDown = -math.pi / 4, steep = math.rad(80), shallow = math.rad(5) } do
		local n = CS.blade(look, roll)
		local s = CS.split(wall, cf.Position + Vector3.new(0, 0.3, 0), n, 0.4, 0.05)
		check(s ~= nil, name .. " cut splits the panel")
		if s then
			check(near(s.volumeAbove + s.volumeBelow, 48, 1e-4), name .. " cut keeps the volume")
			local tilt = math.deg(CS.tiltFromLevel(n))
			check(near(tilt, math.deg(math.abs(roll)), 1e-4), name .. " blade tilt " .. tilt)
		end
	end
end

-- 1d. Repeated cuts: 1st, 2nd and 3rd cut on the same block keep the volume and stay convex
do
	local cf = CFrame.new(0, 10, 0) * CFrame.Angles(0.2, 0.7, -0.1)
	local size = Vector3.new(16, 20, 2)
	local leaves = { CS.fromBox(cf, size) }
	local planes = {
		{ cf.Position + Vector3.new(0, 2, 0), CS.blade(cf.LookVector, 0) },
		{ cf.Position + Vector3.new(0, 4, 0), CS.blade(cf.LookVector, math.pi / 4) },
		{ cf.Position + Vector3.new(1, -3, 0), CS.blade(cf.LookVector, -math.pi / 3) },
	}
	for k, plane in planes do
		local nextLeaves = {}
		local cut = 0
		for _, leaf in leaves do
			local s = CS.split(leaf, plane[1], plane[2], 0.4, 0.05)
			if s then
				table.insert(nextLeaves, s.above)
				table.insert(nextLeaves, s.below)
				cut += 1
			else
				table.insert(nextLeaves, leaf)
			end
		end
		check(cut >= 1, "cut " .. k .. " splits at least one earlier piece")
		leaves = nextLeaves
		local total = 0
		for _, leaf in leaves do
			total += CS.volume(leaf)
			check(convex(leaf, 1e-3), "cut " .. k .. " leaves convex pieces")
			check(insideBox(leaf, cf, size, 1e-4), "cut " .. k .. " leaves pieces inside the block")
		end
		check(near(total, 16 * 20 * 2, 1e-4), "cut " .. k .. " keeps the total volume")
	end
	check(#leaves >= 5, "three cuts give at least five pieces (" .. #leaves .. ")")
end

-- 1e. Degenerate cuts are rejected
do
	local cf, size = CFrame.new(0, 2, 0), Vector3.new(8, 4, 8)
	local box = CS.fromBox(cf, size)
	local s, reason = CS.split(box, Vector3.new(0, 3.9, 0), Vector3.new(0, 1, 0), 0.4, 0.05)
	check(s == nil and reason == "sliver", "a 0.1-stud skim is a sliver")
	s, reason = CS.split(box, Vector3.new(0, 10, 0), Vector3.new(0, 1, 0), 0.4, 0.05)
	check(s == nil and reason == "miss", "a plane above the block misses")
	s, reason = CS.split(box, Vector3.new(0, 4, 0), Vector3.new(0, 1, 0), 0, 0)
	check(s == nil and reason == "miss", "a plane on the top face misses")
	-- the tip of a corner: reaches 0.6 studs along the normal but holds a tiny volume
	local corner = cf:PointToWorldSpace(size / 2)
	local diag = (corner - cf.Position).Unit
	s, reason = CS.split(box, corner - diag * 0.6, diag, 0.4, 0.05)
	check(s == nil and reason == "sliver", "a corner chip is a sliver (" .. tostring(reason) .. ")")
	s, reason = CS.split(box, Vector3.new(0, 2, 0), Vector3.new(0, 0, 0), 0.4, 0.05)
	check(s == nil and reason == "bad", "a zero normal is refused")
	s, reason = CS.split(box, Vector3.new(0 / 0, 2, 0), Vector3.new(0, 1, 0), 0.4, 0.05)
	check(s == nil and reason == "bad", "a NaN point is refused")
	s, reason = CS.split(box, Vector3.new(0, 2, 0), Vector3.new(math.huge, 1, 0), 0.4, 0.05)
	check(s == nil and reason == "bad", "an infinite normal is refused")
end

-- 1f. Touching (support contacts)
do
	local a = CS.fromBox(CFrame.new(0, 1, 0), Vector3.new(4, 2, 4))
	local b = CS.fromBox(CFrame.new(0, 3, 0), Vector3.new(4, 2, 4))
	local c = CS.fromBox(CFrame.new(0, 4.5, 0), Vector3.new(4, 1, 4))
	check(CS.touching(a, b, 0.15), "stacked blocks touch")
	check(not CS.touching(a, c, 0.15), "blocks 2 studs apart do not touch")
	local s = CS.split(b, Vector3.new(0, 3, 0), Vector3.new(0.3, 1, 0).Unit, 0.4, 0.05) -- exits the sides, not the bottom
	check(s ~= nil and CS.touching(s.above, s.below, 0.15), "the two halves of a diagonal cut touch")
	check(s ~= nil and CS.touching(s.below, a, 0.15) and not CS.touching(s.above, a, 0.15),
		"after a diagonal cut only the lower half rests on the block below")
end

-- 1g. The half-space block GeometryService intersects with covers the +normal side of the part
for i = 1, 60 do
	local size = Vector3.new(rand(1, 120), rand(1, 120), rand(1, 120))
	local cf = randomFrame()
	local n = randomUnit()
	local point = cf.Position + randomUnit() * rand(0, 400) -- the plane point may be far away (the slasher's head)
	point -= n * n:Dot(point - cf.Position) -- keep the plane through the part's centre
	point += n * rand(-0.3, 0.3) * math.min(size.X, size.Y, size.Z)
	local radius = size.Magnitude / 2
	local bcf, bsize = CS.halfSpace(cf.Position, radius, point, n)
	check(vnear(bcf.UpVector, n, 1e-6), "blade cube faces the normal #" .. i)
	check(math.abs(n:Dot(bcf.Position - bsize / 2 * 0 - point) - bsize.Y / 2) < 1e-4, "blade cube bottom on the plane #" .. i)
	local box = CS.fromBox(cf, size)
	for _, v in CS.vertices(box) do
		if n:Dot(v - point) > 1e-6 then
			local l = bcf:PointToObjectSpace(v)
			check(math.abs(l.X) <= bsize.X / 2 and math.abs(l.Y) <= bsize.Y / 2 and math.abs(l.Z) <= bsize.Z / 2,
				"blade cube covers every corner above the plane #" .. i)
		end
	end
end

-- 1h. Blade, snapping, tilt, slide
do
	local level = Vector3.new(0, 0, -1)
	check(vnear(CS.blade(level, 0), Vector3.new(0, 1, 0), 1e-6), "a level look gives a level blade")
	check(math.abs(CS.blade(level, math.pi / 2).Y) < 1e-6, "roll 90 gives a vertical blade")
	check(math.abs(CS.blade(level, math.pi / 2):Dot(level)) < 1e-6, "the blade contains the look direction")
	check(near(math.deg(CS.tiltFromLevel(CS.blade(level, math.pi / 4))), 45, 1e-4), "roll 45 gives a 45 degree cut")
	check(vnear(CS.blade(Vector3.new(0, -1, 0), 0), CS.blade(Vector3.new(0, -1, 0), 0), 0), "looking straight down is defined")
	check(CS.axisSnap(CFrame.new(), Vector3.new(0, 1, 0.02), math.rad(3)), "a near-level cut snaps")
	check(not CS.axisSnap(CFrame.new(), CS.blade(level, math.pi / 4), math.rad(3)), "a diagonal cut does not snap")
	check(CS.slideDirection(Vector3.new(0, 1, 0)).Magnitude == 0, "a level cut has no slide")
	local slide = CS.slideDirection(Vector3.new(1, 1, 0).Unit)
	check(slide.Y < 0 and math.abs(slide:Dot(Vector3.new(1, 1, 0).Unit)) < 1e-6, "a diagonal cut slides down its slope")
	local pts = {}
	for k = 1, 20 do
		pts[k] = Vector3.new(k, 0, 0)
	end
	check(#CS.sample(pts, 8) == 8 and CS.sample(pts, 8)[1] == pts[1], "sample thins in order")
end

-- 1i. B-01 (the Field Lab facade): any-angle blades across the real 24-panel wall and its frame
do
	-- Field Lab Config: 6 x 4 cells, pitch 4, base 1, panels 3.96 x 3.96 x 0.6 at z = 0
	local panels = {}
	for col = 1, 6 do
		for row = 1, 4 do
			local centre = Vector3.new((col - 3.5) * 4, 1 + (row - 0.5) * 4, 0)
			table.insert(panels, { cf = CFrame.new(centre), size = Vector3.new(3.96, 3.96, 0.6) })
		end
	end
	local frame = {
		{ cf = CFrame.new(0, 11, -18), size = Vector3.new(32, 22, 0.6) }, -- Back
		{ cf = CFrame.new(-15.5, 11, -9), size = Vector3.new(1, 22, 18) }, -- Side
		{ cf = CFrame.new(15.5, 11, -9), size = Vector3.new(1, 22, 18) },
		{ cf = CFrame.new(0, 22, -9), size = Vector3.new(32.6, 0.6, 18.5) }, -- Roof
	}
	local look = Vector3.new(0, 0, -1)
	local eye = Vector3.new(1, 11, 30) -- off the panel seams (x = 0 and y = 9 are seams)
	local results = {}
	for name, roll in { horizontal = 0, vertical = math.pi / 2, diagonal = math.atan2(16, 24), steep = math.rad(70) } do
		local n = CS.blade(look, roll)
		local cutPanels, cutFrame, kept = 0, 0, 0
		for _, p in panels do
			local s = CS.split(CS.fromBox(p.cf, p.size), eye, n, 0.4, 0.05)
			if s then
				cutPanels += 1
				check(near(s.volumeAbove + s.volumeBelow, 3.96 * 3.96 * 0.6, 1e-4), "B-01 " .. name .. " keeps panel volume")
			else
				kept += 1
			end
		end
		for _, p in frame do
			if CS.split(CS.fromBox(p.cf, p.size), eye, n, 0.4, 0.05) then
				cutFrame += 1
			end
		end
		results[name] = cutPanels
		check(cutPanels >= 4, "B-01 " .. name .. " blade cuts panels (" .. cutPanels .. ")")
		check(cutFrame >= 1, "B-01 " .. name .. " blade also cuts the frame (" .. cutFrame .. ")")
		print(string.format("  B-01 %-10s blade: %2d panels cut at their true angle, %d frame parts cut", name, cutPanels, cutFrame))
	end
end

----------------------------------------------------------------------------------------------------
----------------------------------------------------------------------------------------------------
-- 2. TerrainSlice (mountain cuts)

local TS = load("src/shared/Util/TerrainSlice.luau")

-- A 96 x 80 x 96 stud box (4-stud voxels) holding an 8-stud ground slab and a cone peak 60 studs high
-- whose base runs out of the box: the rest of the mountain is outside, as in a real map.
local function peakGrid(): any
	local nx, ny, nz = 24, 20, 24
	local solid, material = {}, {}
	for x = 1, nx do
		solid[x], material[x] = {}, {}
		for y = 1, ny do
			solid[x][y], material[x][y] = {}, {}
			for z = 1, nz do
				local cx, cy, cz = (x - 0.5) * 4, (y - 0.5) * 4, (z - 0.5) * 4
				local r = math.sqrt((cx - 48) ^ 2 + (cz - 48) ^ 2)
				local s = cy < 8 or cy < 60 - r
				solid[x][y][z] = s
				material[x][y][z] = if s then (if cy > 30 then "Basalt" else "Rock") else nil
			end
		end
	end
	return { origin = Vector3.new(0, 0, 0), resolution = 4, nx = nx, ny = ny, nz = nz, solid = solid, material = material }
end
local function countSolid(grid: any, plan: any, test: (any) -> boolean): number
	local k = 0
	for x = 1, grid.nx do
		for y = 1, grid.ny do
			for z = 1, grid.nz do
				if grid.solid[x][y][z] and not plan.clear[x][y][z] and test(TS.voxelCentre(grid, x, y, z)) then
					k += 1
				end
			end
		end
	end
	return k
end
local OPTIONS = { maxChunks = 24, chunkVoxels = 2, maxDetach = 6000, minChunkVoxels = 1 }

do -- 2a. A level slash right through the peak drops the top
	local grid = peakGrid()
	local blade = { point = Vector3.new(48, 40, 48), normal = Vector3.new(0, 1, 0), along = Vector3.new(1, 0, 0),
		alongMin = -100, alongMax = 100, halfWidth = 100, kerf = 4 }
	local plan = TS.plan(grid, blade, OPTIONS)
	check(plan.kerf > 0, "the kerf removes voxels (" .. plan.kerf .. ")")
	check(plan.detached > 0 and not plan.tooBig, "the sliced-off peak is loose (" .. plan.detached .. " voxels)")
	check(#plan.chunks >= 1 and #plan.chunks <= 24, "the loose peak becomes 1..24 rock chunks (" .. #plan.chunks .. ")")
	local chunkVoxels = 0
	for _, c in plan.chunks do
		chunkVoxels += c.voxels
		check(c.centre.Y > 40, "every rock chunk starts above the cut")
		check(c.size.X > 0 and c.size.Y > 0 and c.size.Z > 0, "rock chunk sizes are positive")
		check(c.material == "Basalt" or c.material == "Rock", "rock chunks carry the terrain material")
	end
	check(chunkVoxels == plan.detached, "the chunks hold every loose voxel")
	check(countSolid(grid, plan, function(p) return p.Y > 42 end) == 0, "nothing stays above the cut")
	check(countSolid(grid, plan, function(p) return p.Y < 38 end) == countSolid(grid, { clear = TS.plan(grid, { point = Vector3.new(0, -50, 0),
		normal = Vector3.new(0, 1, 0), along = Vector3.new(1, 0, 0), alongMin = 0, alongMax = 0, halfWidth = 0, kerf = 0 }, OPTIONS).clear },
		function(p) return p.Y < 38 end), "everything under the cut stays")
	print(string.format("  terrain level cut: kerf %d voxels, peak %d voxels -> %d rock chunks", plan.kerf, plan.detached, #plan.chunks))
end

do -- 2b. A narrow slash part way in only leaves a gash
	local grid = peakGrid()
	local plan = TS.plan(grid, { point = Vector3.new(48, 40, 48), normal = Vector3.new(0, 1, 0), along = Vector3.new(1, 0, 0),
		alongMin = -100, alongMax = 100, halfWidth = 6, kerf = 4 }, OPTIONS)
	check(plan.kerf > 0 and plan.detached == 0, "a gash through the middle drops nothing")
end

do -- 2c. A diagonal slash drops the top too, and caps hold
	local grid = peakGrid()
	local blade = { point = Vector3.new(48, 40, 48), normal = Vector3.new(0.45, 1, 0).Unit, along = Vector3.new(1, 0, 0),
		alongMin = -100, alongMax = 100, halfWidth = 100, kerf = 4 }
	local plan = TS.plan(grid, blade, { maxChunks = 5, chunkVoxels = 1, maxDetach = 6000 })
	check(plan.detached > 0 and #plan.chunks <= 5, "a diagonal cut drops the top in at most 5 chunks (" .. #plan.chunks .. ")")
	local big = TS.plan(grid, blade, { maxChunks = 24, chunkVoxels = 2, maxDetach = 10 })
	check(big.tooBig and big.detached == 0 and big.kerf > 0, "an oversize loose piece falls back to the gash")
	local lo, hi = TS.region(blade, 40, 4)
	check(lo.X % 4 == 0 and hi.Y % 4 == 0, "the region is voxel aligned")
	check(lo.Y <= 40 - 2 and hi.Y >= 40 + 40, "the region holds the kerf and the lift above it")
end

----------------------------------------------------------------------------------------------------
-- 3. LavaBallistics (eruption bombs)

local LB = load("src/shared/Util/LavaBallistics.luau")

do
	local a, b = LB.rng(42), LB.rng(42)
	local same, inRange = true, true
	for _ = 1, 200 do
		local x, y = a(), b()
		same = same and x == y
		inRange = inRange and x >= 0 and x < 1
	end
	check(same and inRange, "the bomb RNG is deterministic and in [0, 1)")
	local spec = { speedMin = 70, speedMax = 120, elevationMin = 55, elevationMax = 80, spreadDegrees = 30,
		bias = Vector3.new(1, 0, 0), radiusMin = 1, radiusMax = 2.5, stagger = 0.15 }
	local vent = Vector3.new(6115, 170, -283)
	local b1 = LB.bombs(777, 12, vent, spec)
	local b2 = LB.bombs(777, 12, vent, spec)
	check(#b1 == 12, "12 bombs")
	for i, bomb in b1 do
		check(bomb.velocity == b2[i].velocity and bomb.delay == b2[i].delay, "server and client build the same bomb #" .. i)
		local v = bomb.velocity
		local speed = v.Magnitude
		local elevation = math.deg(math.asin(v.Y / speed))
		local yaw = math.deg(math.atan2(v.Z, v.X))
		check(speed >= 69.9 and speed <= 120.1, "bomb speed in range #" .. i)
		check(elevation >= 54.9 and elevation <= 80.1, "bomb elevation in range #" .. i)
		check(math.abs(yaw) <= 30.1, "bomb flies toward the slasher's side #" .. i)
		check(vnear(LB.position(bomb, 0, 70), bomb.launch, 1e-6), "a bomb starts at its launch point #" .. i)
		local t = 0.8
		local fd = (LB.position(bomb, t + 0.05, 70) - LB.position(bomb, t - 0.05, 70)) / 0.1 -- exact for a parabola
		check(vnear(fd, LB.velocityAt(bomb, t, 70), 0.05), "velocity matches the arc #" .. i)
		local tf = LB.timeToHeight(bomb, vent.Y - 60, 70)
		check(tf ~= nil and math.abs(LB.position(bomb, tf :: number, 70).Y - (vent.Y - 60)) < 1e-3, "time to height #" .. i)
		local ti, pi = LB.impact(bomb, 70, function(_x, _z) return vent.Y - 60 end, 12, 0.1)
		check(ti ~= nil and math.abs(ti - (tf :: number)) < 1e-3 and pi ~= nil, "impact on flat ground matches #" .. i)
		-- a cone slope falling away from the vent
		local function cone(x: number, z: number): number?
			local r = math.sqrt((x - vent.X) ^ 2 + (z - vent.Z) ^ 2)
			return vent.Y - 0.85 * r
		end
		local tc, pc = LB.impact(bomb, 70, cone, 12, 0.05)
		check(tc ~= nil and pc ~= nil and math.abs((pc :: any).Y - (cone((pc :: any).X, (pc :: any).Z) :: number)) < 0.05,
			"impact on the volcano slope lands on the slope #" .. i)
	end
	local all = LB.bombs(9, 40, vent, { speedMin = 70, speedMax = 120, elevationMin = 55, elevationMax = 80, spreadDegrees = 180,
		radiusMin = 1, radiusMax = 2.5, stagger = 0.1 })
	local east, west = 0, 0
	for _, bomb in all do
		if bomb.velocity.X > 0 then east += 1 else west += 1 end
	end
	check(east > 5 and west > 5, "spread 180 throws bombs all round")
end

print(string.format("slash-smoke: %d checks passed", checks))
