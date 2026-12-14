--!strict
-- [GadgetsV2] The Decoy Projector's movement plan, evaluated the same way on the server (hitbox and
-- bot aim anchor) and on every client (the body's animation), so the decoy can run and strafe
-- without the server streaming its pose. docs/blackline/GADGETS_V2.md "Owner feedback pass".
--
-- The server writes the plan once as attributes on the decoy Model:
--   PathStart   server time the first leg starts (after the formation)
--   PathCount   number of points (2..8)
--   P1..Pn      root-centre positions (Vector3); leg i goes from Pi to Pi+1
--   PathModes   one letter per leg: "R" run (faces the way it moves) or "S" strafe (faces PathFace)
--   PathFace    flat facing for strafes and the idle at the end (Vector3)
--   PathRun / PathStrafe   speeds (studs/s); PathPause   seconds of stop between legs
-- After the last leg it stands at Pn (mode "I").

local DecoyMotion = {}

export type Plan = {
	start: number,
	points: { Vector3 },
	modes: string,
	face: Vector3,
	run: number,
	strafe: number,
	pause: number,
}

export type Sample = {
	position: Vector3,
	facing: Vector3, -- flat unit vector
	velocity: Vector3,
	mode: string, -- "R" | "S" | "P" (pausing between legs) | "I" (idle, path done) | "F" (forming)
	legT: number, -- seconds into the current leg (drives the stride cycle)
}

local MAX_POINTS = 8

local function flatUnit(v: Vector3, fallback: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	if f.Magnitude > 0.01 then
		return f.Unit
	end
	return fallback
end

function DecoyMotion.write(model: Model, plan: Plan)
	local n = math.min(#plan.points, MAX_POINTS)
	model:SetAttribute("PathStart", plan.start)
	model:SetAttribute("PathModes", string.sub(plan.modes, 1, math.max(0, n - 1)))
	model:SetAttribute("PathFace", plan.face)
	model:SetAttribute("PathRun", plan.run)
	model:SetAttribute("PathStrafe", plan.strafe)
	model:SetAttribute("PathPause", plan.pause)
	for i = 1, n do
		model:SetAttribute("P" .. i, plan.points[i])
	end
	model:SetAttribute("PathCount", n) -- last: clients decode once the count arrives
end

function DecoyMotion.decode(model: Model): Plan?
	local start = model:GetAttribute("PathStart")
	local count = model:GetAttribute("PathCount")
	local modes = model:GetAttribute("PathModes")
	local face = model:GetAttribute("PathFace")
	if typeof(start) ~= "number" or typeof(count) ~= "number" or typeof(modes) ~= "string" or typeof(face) ~= "Vector3" then
		return nil
	end
	local points: { Vector3 } = {}
	for i = 1, math.clamp(math.floor(count), 1, MAX_POINTS) do
		local p = model:GetAttribute("P" .. i)
		if typeof(p) ~= "Vector3" then
			return nil
		end
		table.insert(points, p)
	end
	local run = model:GetAttribute("PathRun")
	local strafe = model:GetAttribute("PathStrafe")
	local pause = model:GetAttribute("PathPause")
	return {
		start = start,
		points = points,
		modes = modes,
		face = flatUnit(face, Vector3.new(0, 0, -1)),
		run = if typeof(run) == "number" and run > 0 then run else 12,
		strafe = if typeof(strafe) == "number" and strafe > 0 then strafe else 7,
		pause = if typeof(pause) == "number" and pause >= 0 then pause else 0.25,
	}
end

function DecoyMotion.sample(plan: Plan, t: number): Sample
	local points = plan.points
	local face = plan.face
	if t < plan.start then
		return { position = points[1], facing = face, velocity = Vector3.zero, mode = "F", legT = 0 }
	end
	local clock = plan.start
	local lastFacing = face
	for i = 1, #points - 1 do
		local from, to = points[i], points[i + 1]
		local mode = string.sub(plan.modes, i, i)
		if mode ~= "R" then
			mode = "S"
		end
		local offset = to - from
		local distance = offset.Magnitude
		local speed = if mode == "R" then plan.run else plan.strafe
		local seconds = distance / speed
		if i > 1 then
			if t < clock + plan.pause then
				return { position = from, facing = lastFacing, velocity = Vector3.zero, mode = "P", legT = t - clock }
			end
			clock += plan.pause
		end
		local facing = if mode == "R" then flatUnit(offset, lastFacing) else face
		if seconds > 0.001 and t < clock + seconds then
			local k = (t - clock) / seconds
			return { position = from + offset * k, facing = facing, velocity = offset.Unit * speed, mode = mode, legT = t - clock }
		end
		clock += seconds
		lastFacing = facing
	end
	return { position = points[#points], facing = face, velocity = Vector3.zero, mode = "I", legT = t - clock }
end

return DecoyMotion
