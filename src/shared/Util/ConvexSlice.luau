--!strict
-- [Creator] Pure convex-solid slicing for true-geometry cuts (docs/blackline/TRUE_SLASH.md).
-- Uses only Vector3, CFrame and math: no requires, no Instances, no services, so Lune tests load it
-- with the @lune/roblox datatypes alone (tools/blackline/slash-smoke.luau).
--
-- A Poly is a convex solid in world space: a list of faces, each a list of vertices wound
-- counter-clockwise seen from outside (right-hand rule gives the outward normal). A Roblox block
-- part is the 6-face Poly fromBox(part.CFrame, part.Size). Cutting a Poly by a plane at ANY angle
-- gives two convex Polys and the cut face ("cap") between them, exactly: no axis snapping. The game
-- uses this to judge a cut before it asks Roblox's geometry engine (GeometryService) to make the real
-- pieces, to keep the exact shape of every cut piece so a 2nd / 3rd cut is judged on the true shape,
-- and to draw the glowing cut face on clients.
--
--   ConvexSlice.fromBox(cframe, size) -> Poly
--   ConvexSlice.split(poly, point, normal, minThickness?, minVolume?) -> (Split?, reason?)
--       nil + reason ("miss" | "sliver" | "bad") when the plane misses the solid or a piece would be
--       thinner than minThickness / smaller than minVolume. above = the +normal side.
--   ConvexSlice.clip(poly, point, normal) -> (Poly?, cap)     the part on the -normal side
--   ConvexSlice.volume(poly) / centroid(poly) / bounds(poly) / extent(poly, dir) / vertices(poly)
--   ConvexSlice.faceNormal(face) / area(face) / triangulate(face)
--   ConvexSlice.touching(a, b, gap) -> boolean   separating-axis test on face normals (conservative)
--   ConvexSlice.halfSpace(centre, radius, point, normal) -> (CFrame, Vector3)
--       a cube whose bottom face lies on the plane and that covers a sphere (centre, radius) on the
--       +normal side: the "blade" GeometryService intersects / subtracts.
--   ConvexSlice.blade(direction, roll) -> Vector3     the slash plane normal for a look direction and
--       a blade roll (0 = level sweep, pi/2 = vertical chop, +-pi/4 = diagonals)
--   ConvexSlice.axisSnap(cframe, normal, maxRadians) -> boolean   within maxRadians of a box axis
--   ConvexSlice.tiltFromLevel(normal) -> radians (0 = level cut, pi/2 = vertical cut)
--   ConvexSlice.slideDirection(normal) -> unit vector down the plane (zero for a level plane)
--   ConvexSlice.sample(points, maxCount) -> points (evenly thinned, order kept)

local ConvexSlice = {}

export type Face = { Vector3 }
export type Poly = { faces: { Face } }
export type Split = {
	above: Poly, -- the +normal side
	below: Poly,
	cap: Face, -- the cut face, wound counter-clockwise around +normal
	normal: Vector3, -- unit plane normal
	point: Vector3, -- a point on the plane
	volumeAbove: number,
	volumeBelow: number,
	thicknessAbove: number, -- how far each piece reaches from the plane
	thicknessBelow: number,
	capArea: number,
}

-- Numeric guards (not tuning).
local ON_PLANE = 2e-4 -- studs: a vertex this close to the plane is on it (32-bit vertices)
local MERGE = 1e-3 -- studs: cap points closer than this are one point
local TINY = 1e-9

local ZERO = Vector3.new(0, 0, 0)
local DOWN = Vector3.new(0, -1, 0)

local function finiteNumber(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

local function finiteVector(v: Vector3): boolean
	return finiteNumber(v.X) and finiteNumber(v.Y) and finiteNumber(v.Z)
end

local function perpendicular(n: Vector3): Vector3
	local hint = if math.abs(n.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
	return n:Cross(hint).Unit
end

----------------------------------------------------------------------------------------------------
-- Faces

-- Newell's method: robust for any planar polygon. Unit outward normal (zero for a degenerate face).
function ConvexSlice.faceNormal(face: Face): Vector3
	local nx, ny, nz = 0, 0, 0
	local count = #face
	for i = 1, count do
		local a = face[i]
		local b = face[i % count + 1]
		nx += (a.Y - b.Y) * (a.Z + b.Z)
		ny += (a.Z - b.Z) * (a.X + b.X)
		nz += (a.X - b.X) * (a.Y + b.Y)
	end
	local n = Vector3.new(nx, ny, nz)
	if n.Magnitude < TINY then
		return ZERO
	end
	return n.Unit
end

-- Vector3 math runs in 32-bit floats (in Roblox and in Lune), so the volume, centroid and area sums
-- below work on plain Luau numbers (64-bit), relative to a reference vertex.
function ConvexSlice.area(face: Face): number
	local count = #face
	if count < 3 then
		return 0
	end
	local o = face[1]
	local ox, oy, oz = o.X, o.Y, o.Z
	local sx, sy, sz = 0, 0, 0
	for i = 2, count - 1 do
		local b, c = face[i], face[i + 1]
		local bx, by, bz = b.X - ox, b.Y - oy, b.Z - oz
		local cx, cy, cz = c.X - ox, c.Y - oy, c.Z - oz
		sx += by * cz - bz * cy
		sy += bz * cx - bx * cz
		sz += bx * cy - by * cx
	end
	return math.sqrt(sx * sx + sy * sy + sz * sz) / 2
end

function ConvexSlice.triangulate(face: Face): { { Vector3 } }
	local out = {}
	for i = 2, #face - 1 do
		table.insert(out, { face[1], face[i], face[i + 1] })
	end
	return out
end

local function faceCentre(face: Face): Vector3
	local sum = ZERO
	for _, v in face do
		sum += v
	end
	return sum / math.max(#face, 1)
end

----------------------------------------------------------------------------------------------------
-- Polys

function ConvexSlice.fromBox(cframe: CFrame, size: Vector3): Poly
	local h = size / 2
	local function c(x: number, y: number, z: number): Vector3
		return cframe:PointToWorldSpace(Vector3.new(x * h.X, y * h.Y, z * h.Z))
	end
	-- Corners named by sign: p = +, n = -, in X Y Z order.
	local ppp, ppn, pnp, pnn = c(1, 1, 1), c(1, 1, -1), c(1, -1, 1), c(1, -1, -1)
	local npp, npn, nnp, nnn = c(-1, 1, 1), c(-1, 1, -1), c(-1, -1, 1), c(-1, -1, -1)
	return {
		faces = {
			{ pnn, ppn, ppp, pnp }, -- +X
			{ nnn, nnp, npp, npn }, -- -X
			{ npn, npp, ppp, ppn }, -- +Y
			{ nnn, pnn, pnp, nnp }, -- -Y
			{ nnp, pnp, ppp, npp }, -- +Z
			{ nnn, npn, ppn, pnn }, -- -Z
		},
	}
end

function ConvexSlice.vertices(poly: Poly): { Vector3 }
	local out: { Vector3 } = {}
	for _, face in poly.faces do
		for _, v in face do
			local dup = false
			for _, w in out do
				if (v - w).Magnitude < MERGE then
					dup = true
					break
				end
			end
			if not dup then
				table.insert(out, v)
			end
		end
	end
	return out
end

-- Signed volume by the divergence theorem (positive for outward winding), measured from the first
-- vertex so far-away solids keep their precision.
-- Sums the signed tetrahedra (reference vertex, triangle) of every face: returns 6 x volume and the
-- volume-weighted sum of tetrahedron corner sums (for the centroid), all in 64-bit numbers.
local function tetraSums(poly: Poly): (number, number, number, number, Vector3?)
	local first = poly.faces[1]
	if first == nil or first[1] == nil then
		return 0, 0, 0, 0, nil
	end
	local r = first[1]
	local rx, ry, rz = r.X, r.Y, r.Z
	local total, wx, wy, wz = 0, 0, 0, 0
	for _, face in poly.faces do
		local a = face[1]
		local ax, ay, az = a.X - rx, a.Y - ry, a.Z - rz
		for i = 2, #face - 1 do
			local b, c = face[i], face[i + 1]
			local bx, by, bz = b.X - rx, b.Y - ry, b.Z - rz
			local cx, cy, cz = c.X - rx, c.Y - ry, c.Z - rz
			local v = ax * (by * cz - bz * cy) + ay * (bz * cx - bx * cz) + az * (bx * cy - by * cx)
			total += v
			wx += (ax + bx + cx) * v
			wy += (ay + by + cy) * v
			wz += (az + bz + cz) * v
		end
	end
	return total, wx, wy, wz, r
end

-- Signed volume by the divergence theorem (positive for outward winding).
function ConvexSlice.volume(poly: Poly): number
	local total = tetraSums(poly)
	return total / 6
end

function ConvexSlice.centroid(poly: Poly): Vector3
	local total, wx, wy, wz, r = tetraSums(poly)
	if r == nil then
		return ZERO
	end
	if math.abs(total) < TINY then
		return r
	end
	local k = 4 * total
	return Vector3.new(r.X + wx / k, r.Y + wy / k, r.Z + wz / k)
end

function ConvexSlice.bounds(poly: Poly): (Vector3, Vector3)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = -lo
	for _, face in poly.faces do
		for _, v in face do
			lo = lo:Min(v)
			hi = hi:Max(v)
		end
	end
	return lo, hi
end

function ConvexSlice.extent(poly: Poly, direction: Vector3): (number, number)
	local lo, hi = math.huge, -math.huge
	for _, face in poly.faces do
		for _, v in face do
			local d = v.X * direction.X + v.Y * direction.Y + v.Z * direction.Z
			lo = math.min(lo, d)
			hi = math.max(hi, d)
		end
	end
	return lo, hi
end

-- Orders points lying on the plane counter-clockwise around `normal`, merging near-duplicates.
local function orderCap(points: { Vector3 }, normal: Vector3): Face
	local unique: { Vector3 } = {}
	for _, p in points do
		local dup = false
		for _, q in unique do
			if (p - q).Magnitude < MERGE then
				dup = true
				break
			end
		end
		if not dup then
			table.insert(unique, p)
		end
	end
	if #unique < 3 then
		return unique
	end
	local centre = faceCentre(unique)
	local u = perpendicular(normal)
	local v = normal:Cross(u)
	local keyed = {}
	for _, p in unique do
		local d = p - centre
		table.insert(keyed, { p = p, a = math.atan2(d:Dot(v), d:Dot(u)) })
	end
	table.sort(keyed, function(x, y)
		return x.a < y.a
	end)
	local out: Face = {}
	for _, k in keyed do
		table.insert(out, k.p)
	end
	return out
end

-- Keeps the part of `poly` on the -normal side of the plane (Sutherland-Hodgman per face, then a cap
-- built from the points on the plane). `n` must be unit. Returns nil when nothing is left.
local function clipUnit(poly: Poly, point: Vector3, n: Vector3): (Poly?, Face)
	local faces: { Face } = {}
	local onPlane: { Vector3 } = {}
	local anyInside = false
	for _, face in poly.faces do
		local count = #face
		local dist = table.create(count, 0)
		for i, v in face do
			local d = n.X * (v.X - point.X) + n.Y * (v.Y - point.Y) + n.Z * (v.Z - point.Z)
			dist[i] = if math.abs(d) <= ON_PLANE then 0 else d
		end
		local out: Face = {}
		for i = 1, count do
			local a, b = face[i], face[i % count + 1]
			local da, db = dist[i], dist[i % count + 1]
			if da <= 0 then
				table.insert(out, a)
				if da == 0 then
					table.insert(onPlane, a)
				else
					anyInside = true
				end
			end
			if (da < 0 and db > 0) or (da > 0 and db < 0) then
				local x = a + (b - a) * (da / (da - db))
				table.insert(out, x)
				table.insert(onPlane, x)
			end
		end
		if #out >= 3 and ConvexSlice.area(out) > TINY then
			table.insert(faces, out)
		end
	end
	if not anyInside then
		return nil, {}
	end
	local cap = orderCap(onPlane, n)
	if #cap >= 3 and ConvexSlice.area(cap) > TINY then
		table.insert(faces, cap)
	end
	return { faces = faces }, cap
end

function ConvexSlice.clip(poly: Poly, point: Vector3, normal: Vector3): (Poly?, Face)
	if not finiteVector(point) or not finiteVector(normal) or normal.Magnitude < TINY then
		return nil, {}
	end
	return clipUnit(poly, point, normal.Unit)
end

function ConvexSlice.split(poly: Poly, point: Vector3, normal: Vector3, minThickness: number?, minVolume: number?): (Split?, string?)
	if not finiteVector(point) or not finiteVector(normal) or not (normal.Magnitude > TINY) then
		return nil, "bad"
	end
	local n = normal.Unit
	local lo, hi = ConvexSlice.extent(poly, n)
	local d0 = n:Dot(point)
	if not (lo < d0 - ON_PLANE and hi > d0 + ON_PLANE) then
		return nil, "miss"
	end
	local thin = math.max(if minThickness and finiteNumber(minThickness) then minThickness else 0, 0)
	local thicknessAbove, thicknessBelow = hi - d0, d0 - lo
	if thicknessAbove < thin or thicknessBelow < thin then
		return nil, "sliver"
	end
	local below, capBelow = clipUnit(poly, point, n)
	local above = clipUnit(poly, point, -n)
	if below == nil or above == nil or #capBelow < 3 then
		return nil, "miss"
	end
	local va, vb = ConvexSlice.volume(above), ConvexSlice.volume(below)
	local capArea = ConvexSlice.area(capBelow)
	local smallest = math.max(if minVolume and finiteNumber(minVolume) then minVolume else 0, 0)
	if va < smallest or vb < smallest or va <= TINY or vb <= TINY then
		return nil, "sliver"
	end
	-- A corner clipped off a block can reach past minThickness at one tip and still be a needle:
	-- its mean thickness (volume over cap area) must be at least 0.6 of the minimum too (a slab of
	-- exactly minThickness has a mean thickness of minThickness; a corner tetrahedron has a third of
	-- its height).
	if capArea > TINY and (va / capArea < thin * 0.6 or vb / capArea < thin * 0.6) then
		return nil, "sliver"
	end
	return {
		above = above,
		below = below,
		cap = capBelow,
		normal = n,
		point = point,
		volumeAbove = va,
		volumeBelow = vb,
		thicknessAbove = thicknessAbove,
		thicknessBelow = thicknessBelow,
		capArea = capArea,
	},
		nil
end

-- Separating-axis test over both solids' face normals. Edge-edge axes are skipped, so two solids
-- that only nearly meet edge to edge count as touching: support checks err on "held up".
function ConvexSlice.touching(a: Poly, b: Poly, gap: number): boolean
	local function separated(by: Poly, other: Poly): boolean
		for _, face in by.faces do
			local n = ConvexSlice.faceNormal(face)
			if n.Magnitude > 0.5 then
				local _, hiA = ConvexSlice.extent(by, n)
				local loB = ConvexSlice.extent(other, n)
				if loB > hiA + gap then
					return true
				end
			end
		end
		return false
	end
	return not separated(a, b) and not separated(b, a)
end

----------------------------------------------------------------------------------------------------
-- Planes

function ConvexSlice.halfSpace(centre: Vector3, radius: number, point: Vector3, normal: Vector3): (CFrame, Vector3)
	local n = if normal.Magnitude > TINY then normal.Unit else Vector3.yAxis
	-- The foot of the solid's centre on the plane keeps the cube small however far away `point` is.
	local foot = centre - n * n:Dot(centre - point)
	local reach = math.max(radius, 0.5) * 1.5 + 2
	local right = perpendicular(n)
	-- fromMatrix completes the frame right-handed (Z = right x up), so UpVector is exactly n.
	return CFrame.fromMatrix(foot + n * reach, right, n), Vector3.new(2 * reach, 2 * reach, 2 * reach)
end

function ConvexSlice.blade(direction: Vector3, roll: number): Vector3
	if not finiteVector(direction) or direction.Magnitude < TINY then
		return Vector3.yAxis
	end
	local d = direction.Unit
	local right = d:Cross(Vector3.yAxis)
	if right.Magnitude < 1e-3 then
		right = Vector3.xAxis -- looking straight up or down
	end
	local level = right.Unit:Cross(d)
	if level.Magnitude < 1e-6 then
		level = Vector3.yAxis
	end
	level = level.Unit
	local r = if finiteNumber(roll) then roll else 0
	local n = level * math.cos(r) + d:Cross(level) * math.sin(r)
	return if n.Magnitude > TINY then n.Unit else level
end

function ConvexSlice.axisSnap(cframe: CFrame, normal: Vector3, maxRadians: number): boolean
	if normal.Magnitude < TINY then
		return false
	end
	local l = cframe:VectorToObjectSpace(normal.Unit)
	local best = math.max(math.abs(l.X), math.abs(l.Y), math.abs(l.Z))
	return math.acos(math.clamp(best, 0, 1)) <= maxRadians
end

function ConvexSlice.tiltFromLevel(normal: Vector3): number
	if normal.Magnitude < TINY then
		return 0
	end
	return math.acos(math.clamp(math.abs(normal.Unit.Y), 0, 1))
end

function ConvexSlice.slideDirection(normal: Vector3): Vector3
	if normal.Magnitude < TINY then
		return ZERO
	end
	local n = normal.Unit
	local along = DOWN - n * DOWN:Dot(n)
	if along.Magnitude < 1e-4 then
		return ZERO
	end
	return along.Unit
end

function ConvexSlice.sample(points: { Vector3 }, maxCount: number): { Vector3 }
	local count = #points
	if count <= maxCount or maxCount < 3 then
		return points
	end
	local out = {}
	for i = 1, maxCount do
		table.insert(out, points[math.floor((i - 1) * count / maxCount) + 1])
	end
	return out
end

return ConvexSlice
