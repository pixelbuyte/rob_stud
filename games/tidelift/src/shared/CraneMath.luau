--!strict
-- CraneMath: pure motion maths shared by server (timing, commits) and client (visual interpolation).
-- No Instances, no services: given the same inputs, server and every client compute the same pose.

local GameConfig = require(script.Parent.GameConfig)
local RoundTypes = require(script.Parent.RoundTypes)

type Segment = RoundTypes.Segment
type SegmentKind = RoundTypes.SegmentKind

local EPSILON = 0.01

local CraneMath = {}

-- Eased 0..1 (sine in-out): short eased start and stop.
function CraneMath.ease(alpha: number): number
	local a = math.clamp(alpha, 0, 1)
	return 0.5 - 0.5 * math.cos(math.pi * a)
end

function CraneMath.horizontalDuration(from: Vector3, to: Vector3): number
	local flat = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local distance = flat.Magnitude
	if distance < EPSILON then
		return 0
	end
	return distance / GameConfig.HorizontalSpeed + GameConfig.EasePadSeconds
end

function CraneMath.verticalDuration(from: Vector3, to: Vector3): number
	return math.abs(to.Y - from.Y) / GameConfig.HoistSpeed
end

-- Hook point (bottom of hook) that touches the top of a pod resting on `socket`.
function CraneMath.latchPoint(socket: Vector3): Vector3
	return Vector3.new(socket.X, socket.Y + GameConfig.PodHeight, socket.Z)
end

function CraneMath.carryPoint(x: number, z: number): Vector3
	return Vector3.new(x, GameConfig.CarryHeightY, z)
end

-- True if (x, z) lies inside the crane's working footprint.
function CraneMath.inFootprint(position: Vector3): boolean
	local f = GameConfig.CraneFootprint
	return position.X >= f.MinX and position.X <= f.MaxX and position.Z >= f.MinZ and position.Z <= f.MaxZ
end

-- Appends a segment starting where the previous one ended. Skips zero-length moves (but keeps pauses).
local function push(
	plan: { Segment },
	cursor: { position: Vector3, time: number },
	kind: SegmentKind,
	to: Vector3,
	duration: number,
	carrying: boolean
)
	local isPause = kind == "Latch" or kind == "Release"
	if not isPause and duration <= 0 then
		return
	end
	table.insert(plan, {
		kind = kind,
		from = cursor.position,
		to = to,
		t0 = cursor.time,
		duration = duration,
		carrying = carrying,
	})
	cursor.position = to
	cursor.time += duration
end

-- Plan to pick up a pod resting on `socket`, starting from hook point `start` at server time `now`.
-- Returns the plan and the index of the Latch segment (the pod becomes Hooked when it ends).
function CraneMath.buildHookPlan(start: Vector3, socket: Vector3, now: number): ({ Segment }, number)
	local plan: { Segment } = {}
	local cursor = { position = start, time = now }
	local carryY = GameConfig.CarryHeightY

	if start.Y < carryY - EPSILON then
		local up = Vector3.new(start.X, carryY, start.Z)
		push(plan, cursor, "Raise", up, CraneMath.verticalDuration(start, up), false)
	end
	local above = CraneMath.carryPoint(socket.X, socket.Z)
	push(plan, cursor, "Travel", above, CraneMath.horizontalDuration(cursor.position, above), false)
	local latch = CraneMath.latchPoint(socket)
	push(plan, cursor, "Lower", latch, CraneMath.verticalDuration(above, latch), false)
	push(plan, cursor, "Latch", latch, GameConfig.LatchPauseSeconds, false)
	local latchIndex = #plan
	push(plan, cursor, "Raise", above, CraneMath.verticalDuration(latch, above), true)
	return plan, latchIndex
end

-- Plan to land the carried pod on `socket`. Returns the plan and the index of the Release segment
-- (the pod becomes Delivered when it ends; the empty hook then retracts).
function CraneMath.buildDropPlan(start: Vector3, socket: Vector3, now: number): ({ Segment }, number)
	local plan: { Segment } = {}
	local cursor = { position = start, time = now }
	local carryY = GameConfig.CarryHeightY

	if start.Y < carryY - EPSILON then
		local up = Vector3.new(start.X, carryY, start.Z)
		push(plan, cursor, "Raise", up, CraneMath.verticalDuration(start, up), true)
	end
	local above = CraneMath.carryPoint(socket.X, socket.Z)
	push(plan, cursor, "Travel", above, CraneMath.horizontalDuration(cursor.position, above), true)
	local seat = CraneMath.latchPoint(socket)
	push(plan, cursor, "Lower", seat, CraneMath.verticalDuration(above, seat), true)
	push(plan, cursor, "Release", seat, GameConfig.DockPauseSeconds, true)
	local releaseIndex = #plan
	push(plan, cursor, "Raise", above, CraneMath.verticalDuration(seat, above), false)
	return plan, releaseIndex
end

-- Plan used after a cancel: lift the (now empty) hook straight up to carry height.
function CraneMath.buildRecoverPlan(current: Vector3, now: number): { Segment }
	local plan: { Segment } = {}
	local cursor = { position = current, time = now }
	local up = Vector3.new(current.X, GameConfig.CarryHeightY, current.Z)
	push(plan, cursor, "Recover", up, CraneMath.verticalDuration(current, up), false)
	return plan
end

-- Server time at which a plan finishes (or `now` for an empty plan).
function CraneMath.planEnd(plan: { Segment }, now: number): number
	local last = plan[#plan]
	if not last then
		return now
	end
	return last.t0 + last.duration
end

-- Server time at which segment `index` ends.
function CraneMath.segmentEnd(plan: { Segment }, index: number): number
	local segment = plan[index]
	assert(segment, "segment index out of range")
	return segment.t0 + segment.duration
end

-- Hook point and carrying flag at server time `t`. `rest` is used for an empty plan.
function CraneMath.poseAt(plan: { Segment }, rest: Vector3, t: number): (Vector3, boolean)
	local count = #plan
	if count == 0 then
		return rest, false
	end
	local first = plan[1]
	if t <= first.t0 then
		return first.from, first.carrying
	end
	for _, segment in plan do
		local finish = segment.t0 + segment.duration
		if t < finish then
			if segment.duration <= 0 then
				return segment.to, segment.carrying
			end
			local alpha = (t - segment.t0) / segment.duration
			local eased = if segment.kind == "Travel" then CraneMath.ease(alpha) else math.clamp(alpha, 0, 1)
			return segment.from:Lerp(segment.to, eased), segment.carrying
		end
	end
	local last = plan[count]
	return last.to, last.carrying
end

return CraneMath
