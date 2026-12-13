--!strict
-- [Creator] Pure box split for building cuts (docs/blackline/CREATOR_MODE.md section 4.13, D9).
-- Uses only Vector3, Vector2, CFrame and math: no requires, no Instances, no services, so the
-- Lune smoke test can load it with the @lune/roblox datatypes alone.
--
-- A cut never makes a slanted face. The true (possibly tilted) cut plane is snapped to the box's
-- closest local axis, so both pieces stay exact boxes with the original rotation and together
-- fill exactly the original volume. Where the snapped plane sits: the point where the TRUE plane
-- crosses the box's centre line along that axis, so the cut lands where the blade really passes
-- through the part (not where the plane point happens to be, which can be far away).
--
--   PlaneSplit.snapAxis(cframe, worldNormal) -> (axis, signed local unit vector, its world direction)
--   PlaneSplit.split(cframe, size, planePoint, planeNormal, minThickness) -> Split?
--       nil when the plane misses the box or would leave a piece thinner than minThickness.
--       a = the piece on the +worldNormal side, b = the other one; a.size + b.size along the axis
--       equals size along it; both keep cframe's rotation; centres move only along the axis.
--   PlaneSplit.upperIndex(split) -> "a" | "b"     the piece with the higher centre (ties: "a")
--   PlaneSplit.tilt(planeNormal, snappedWorldAxis) -> radians in [0, pi/2] (sign-free)
--   PlaneSplit.slideDirection(planeNormal, snappedWorldAxis) -> unit vector down the true plane
--       (gravity projected onto it); Vector3 zero when the cut is axis-aligned
--   PlaneSplit.faceCFrame(split) -> (CFrame, Vector2)   the cut face: centre on the snapped plane,
--       LookVector = worldNormal, X/Y along the box's other two axes, size of the face
--   PlaneSplit.volume(size) -> number

local PlaneSplit = {}

export type Axis = "X" | "Y" | "Z"
export type Box = { cframe: CFrame, size: Vector3 }
export type Split = {
	a: Box,
	b: Box,
	axis: Axis,
	localNormal: Vector3, -- signed local unit vector of the snapped axis (points to piece a)
	worldNormal: Vector3, -- the same direction in world space
	offset: number, -- local coordinate of the cut on the (unsigned) snapped axis
}

-- Numeric guards (not tuning): below these a vector is treated as zero / a cut as axis-aligned.
local EPSILON = 1e-9
local TILT_EPSILON = 1e-4 -- radians

local X_AXIS = Vector3.new(1, 0, 0)
local Y_AXIS = Vector3.new(0, 1, 0)
local Z_AXIS = Vector3.new(0, 0, 1)
local ZERO = Vector3.new(0, 0, 0)
local DOWN = Vector3.new(0, -1, 0)

local function component(v: Vector3, axis: Axis): number
	if axis == "X" then
		return v.X
	elseif axis == "Y" then
		return v.Y
	end
	return v.Z
end

local function unitAxis(axis: Axis): Vector3
	if axis == "X" then
		return X_AXIS
	elseif axis == "Y" then
		return Y_AXIS
	end
	return Z_AXIS
end

local function withComponent(v: Vector3, axis: Axis, value: number): Vector3
	if axis == "X" then
		return Vector3.new(value, v.Y, v.Z)
	elseif axis == "Y" then
		return Vector3.new(v.X, value, v.Z)
	end
	return Vector3.new(v.X, v.Y, value)
end

local function finiteNumber(n: number): boolean
	return n == n and n > -math.huge and n < math.huge
end

local function finiteVector(v: Vector3): boolean
	return finiteNumber(v.X) and finiteNumber(v.Y) and finiteNumber(v.Z)
end

-- The box's local axis closest to `worldNormal` (largest absolute component; ties go X, then Y,
-- then Z). Returns the axis, the signed local unit vector (pointing the same way as the normal)
-- and that vector in world space.
function PlaneSplit.snapAxis(cframe: CFrame, worldNormal: Vector3): (Axis, Vector3, Vector3)
	local l = cframe:VectorToObjectSpace(worldNormal)
	local ax, ay, az = math.abs(l.X), math.abs(l.Y), math.abs(l.Z)
	local axis: Axis
	local c: number
	if ax >= ay and ax >= az then
		axis, c = "X", l.X
	elseif ay >= az then
		axis, c = "Y", l.Y
	else
		axis, c = "Z", l.Z
	end
	local localUnit = unitAxis(axis) * (if c < 0 then -1 else 1)
	return axis, localUnit, cframe:VectorToWorldSpace(localUnit)
end

function PlaneSplit.split(cframe: CFrame, size: Vector3, planePoint: Vector3, planeNormal: Vector3, minThickness: number): Split?
	if not finiteVector(planePoint) or not finiteVector(planeNormal) or not finiteVector(size) then
		return nil
	end
	local magnitude = planeNormal.Magnitude
	if not (magnitude > EPSILON) then
		return nil
	end
	local n = planeNormal / magnitude
	local axis, localUnit, worldAxis = PlaneSplit.snapAxis(cframe, n)
	-- n . worldAxis >= 1/sqrt(3) for the snapped axis, so this never divides by ~0.
	local denominator = n:Dot(worldAxis)
	if not (denominator > EPSILON) then
		return nil
	end
	-- Distance from the box centre, along worldAxis, to where the true plane crosses the centre line.
	local t = n:Dot(planePoint - cframe.Position) / denominator
	local sign = component(localUnit, axis) -- +1 or -1
	local u = t * sign -- the same point as a coordinate on the unsigned local axis
	local full = component(size, axis)
	local half = full / 2
	local thinnest = math.max(if finiteNumber(minThickness) then minThickness else 0, 0)
	if not finiteNumber(u) or half - thinnest <= 0 or math.abs(u) > half - thinnest then
		return nil
	end
	local axisVector = unitAxis(axis)
	-- The +axis piece spans [u, half]; the -axis piece spans [-half, u].
	local positive: Box = {
		cframe = cframe * CFrame.new(axisVector * ((u + half) / 2)),
		size = withComponent(size, axis, half - u),
	}
	local negative: Box = {
		cframe = cframe * CFrame.new(axisVector * ((u - half) / 2)),
		size = withComponent(size, axis, half + u),
	}
	local a, b = positive, negative
	if sign < 0 then
		a, b = negative, positive
	end
	return {
		a = a,
		b = b,
		axis = axis,
		localNormal = localUnit,
		worldNormal = worldAxis,
		offset = u,
	}
end

function PlaneSplit.upperIndex(split: Split): "a" | "b"
	if split.a.cframe.Position.Y >= split.b.cframe.Position.Y then
		return "a"
	end
	return "b"
end

function PlaneSplit.tilt(planeNormal: Vector3, snappedWorldAxis: Vector3): number
	local m1, m2 = planeNormal.Magnitude, snappedWorldAxis.Magnitude
	if not (m1 > EPSILON) or not (m2 > EPSILON) then
		return 0
	end
	local d = math.abs(planeNormal:Dot(snappedWorldAxis) / (m1 * m2))
	if d ~= d then
		return 0
	end
	return math.acos(math.clamp(d, 0, 1))
end

function PlaneSplit.slideDirection(planeNormal: Vector3, snappedWorldAxis: Vector3): Vector3
	if PlaneSplit.tilt(planeNormal, snappedWorldAxis) < TILT_EPSILON then
		return ZERO
	end
	local magnitude = planeNormal.Magnitude
	if not (magnitude > EPSILON) then
		return ZERO
	end
	local n = planeNormal / magnitude
	local along = DOWN - n * DOWN:Dot(n) -- gravity with its component across the plane removed
	if along.Magnitude < 1e-6 then
		return ZERO
	end
	return along.Unit
end

function PlaneSplit.faceCFrame(split: Split): (CFrame, Vector2)
	local a = split.a
	local axis = split.axis
	-- Piece a lies on the +worldNormal side, so its near face is the cut.
	local centre = a.cframe.Position - split.worldNormal * (component(a.size, axis) / 2)
	local rotation = a.cframe - a.cframe.Position
	-- The other two local axes, ordered so that vX:Cross(vY) == -localNormal (LookVector = normal).
	local e1: Vector3, e2: Vector3
	if axis == "X" then
		e1, e2 = Y_AXIS, Z_AXIS
	elseif axis == "Y" then
		e1, e2 = Z_AXIS, X_AXIS
	else
		e1, e2 = X_AXIS, Y_AXIS
	end
	local back = -split.localNormal
	local vX, vY = e1, e2
	if e1:Cross(e2):Dot(back) < 0 then
		vX, vY = e2, e1
	end
	local function along(v: Vector3): number
		return math.abs(v.X) * a.size.X + math.abs(v.Y) * a.size.Y + math.abs(v.Z) * a.size.Z
	end
	local localFrame = CFrame.fromMatrix(ZERO, vX, vY, back)
	return CFrame.new(centre) * rotation * localFrame, Vector2.new(along(vX), along(vY))
end

function PlaneSplit.volume(size: Vector3): number
	return size.X * size.Y * size.Z
end

return PlaneSplit
