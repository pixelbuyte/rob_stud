--!strict
-- [Creator] Pure lava-bomb ballistics for the volcano eruption (docs/blackline/TRUE_SLASH.md 4).
-- No requires, no Instances, no services. The server and every client build the same bombs from the
-- same seed (a small integer LCG, not math.random or Random, so Lune tests and both sides agree), so
-- one remote event per wave carries the seed and the server's impact times instead of every arc.
--
--   LavaBallistics.bombs(seed, count, vent, spec) -> { Bomb }
--     spec = { speedMin, speedMax, elevationMin, elevationMax (degrees), spreadDegrees, bias: Vector3?,
--              radiusMin, radiusMax, stagger (seconds between launches) }
--     Bomb = { launch: Vector3, velocity: Vector3, delay: number, radius: number }
--     bias: a horizontal direction the bombs favour (the slasher's side); spreadDegrees around it
--     (180 = all round).
--   LavaBallistics.position(bomb, t, gravity) -> Vector3      t seconds after this bomb's launch
--   LavaBallistics.velocityAt(bomb, t, gravity) -> Vector3
--   LavaBallistics.timeToHeight(bomb, y, gravity) -> number?  descending crossing of height y
--   LavaBallistics.impact(bomb, gravity, groundAt, maxTime, step) -> (t, Vector3)?
--     marches the arc in `step` seconds, then bisects the first step that went under
--     groundAt(x, z) (nil = no ground there, keep falling)
--   LavaBallistics.rng(seed) -> () -> number   uniform [0, 1)

local LavaBallistics = {}

export type Spec = {
	speedMin: number,
	speedMax: number,
	elevationMin: number,
	elevationMax: number,
	spreadDegrees: number,
	bias: Vector3?,
	radiusMin: number,
	radiusMax: number,
	stagger: number,
}
export type Bomb = { launch: Vector3, velocity: Vector3, delay: number, radius: number }

local BISECT_STEPS = 18

-- Park-Miller minimal standard LCG (exact in 64-bit floats: 16807 * (2^31 - 2) < 2^53).
function LavaBallistics.rng(seed: number): () -> number
	local state = math.floor(math.abs(seed)) % 2147483646 + 1
	return function(): number
		state = (state * 16807) % 2147483647
		return (state - 1) / 2147483646
	end
end

function LavaBallistics.bombs(seed: number, count: number, vent: Vector3, spec: Spec): { Bomb }
	local nextNumber = LavaBallistics.rng(seed)
	local function between(lo: number, hi: number): number
		return lo + (hi - lo) * nextNumber()
	end
	local baseYaw = 0
	local bias = spec.bias
	if bias and Vector3.new(bias.X, 0, bias.Z).Magnitude > 1e-3 then
		baseYaw = math.atan2(bias.Z, bias.X)
	end
	local spread = math.rad(math.clamp(spec.spreadDegrees, 0, 180))
	local out: { Bomb } = {}
	for i = 1, math.max(0, math.floor(count)) do
		local yaw = if spread >= math.pi then between(-math.pi, math.pi) else baseYaw + between(-spread, spread)
		local elevation = math.rad(between(spec.elevationMin, spec.elevationMax))
		local speed = between(spec.speedMin, spec.speedMax)
		local horizontal = math.cos(elevation) * speed
		local velocity = Vector3.new(math.cos(yaw) * horizontal, math.sin(elevation) * speed, math.sin(yaw) * horizontal)
		local jitter = Vector3.new(between(-1, 1), 0, between(-1, 1))
		table.insert(out, {
			launch = vent + jitter,
			velocity = velocity,
			delay = (i - 1) * spec.stagger + between(0, spec.stagger),
			radius = between(spec.radiusMin, spec.radiusMax),
		})
	end
	return out
end

function LavaBallistics.position(bomb: Bomb, t: number, gravity: number): Vector3
	local v = bomb.velocity
	return bomb.launch + Vector3.new(v.X * t, v.Y * t - 0.5 * gravity * t * t, v.Z * t)
end

function LavaBallistics.velocityAt(bomb: Bomb, t: number, gravity: number): Vector3
	local v = bomb.velocity
	return Vector3.new(v.X, v.Y - gravity * t, v.Z)
end

function LavaBallistics.timeToHeight(bomb: Bomb, y: number, gravity: number): number?
	-- launch.Y + vy t - g t^2 / 2 = y  ->  the larger root
	local a = -0.5 * gravity
	local b = bomb.velocity.Y
	local c = bomb.launch.Y - y
	if math.abs(a) < 1e-9 then
		if math.abs(b) < 1e-9 then
			return nil
		end
		local t = -c / b
		return if t >= 0 then t else nil
	end
	local disc = b * b - 4 * a * c
	if disc < 0 then
		return nil
	end
	local root = math.sqrt(disc)
	local t = math.max((-b + root) / (2 * a), (-b - root) / (2 * a))
	return if t >= 0 then t else nil
end

function LavaBallistics.impact(bomb: Bomb, gravity: number, groundAt: (number, number) -> number?, maxTime: number, step: number): (number?, Vector3?)
	local function under(t: number): boolean
		local p = LavaBallistics.position(bomb, t, gravity)
		local g = groundAt(p.X, p.Z)
		return g ~= nil and p.Y <= g
	end
	local dt = math.max(step, 1e-3)
	local t0 = 0
	-- Leave the vent first: the bomb starts at (or just under) the crater floor.
	local rising = math.max(bomb.velocity.Y / math.max(gravity, 1e-6), 0)
	local t = math.min(dt, maxTime)
	while t <= maxTime do
		if t > rising and under(t) then
			local lo, hi = t0, t
			for _ = 1, BISECT_STEPS do
				local mid = (lo + hi) / 2
				if under(mid) then
					hi = mid
				else
					lo = mid
				end
			end
			return hi, LavaBallistics.position(bomb, hi, gravity)
		end
		t0 = t
		t += dt
	end
	return nil, nil
end

return LavaBallistics
