--!strict
-- Shot spread shared by client and server.
-- Single bullets: the client adds a random cone (aim is client-side, so there is nothing for the
-- server to enforce). Shotgun pellets: a fixed pattern rotated by a seed the client sends, so the
-- server rebuilds exactly the same pellet rays. Picking a seed gains nothing, because every
-- rotation of the pattern covers the same cone.

local Spread = {}

-- Unit-circle pattern: centre, an inner ring of 4, then an outer ring.
local PATTERN: { { number } } = {
	{ 0, 0 },
	{ 0.45, 0 },
	{ -0.45, 0 },
	{ 0, 0.45 },
	{ 0, -0.45 },
	{ 0.72, 0.72 },
	{ -0.72, 0.72 },
	{ 0.72, -0.72 },
	{ -0.72, -0.72 },
	{ 1, 0 },
	{ -1, 0 },
	{ 0, 1 },
	{ 0, -1 },
}

local function basis(direction: Vector3): CFrame
	local up = if math.abs(direction.Y) > 0.999 then Vector3.zAxis else Vector3.yAxis
	return CFrame.lookAt(Vector3.zero, direction, up)
end

function Spread.pellets(direction: Vector3, count: number, spreadDegrees: number, seed: number): { Vector3 }
	local frame = basis(direction)
	local turn = math.rad((math.floor(seed) % 360))
	local c, s = math.cos(turn), math.sin(turn)
	local spread = math.rad(spreadDegrees)
	local out: { Vector3 } = {}
	for i = 1, math.max(1, count) do
		local p = PATTERN[(i - 1) % #PATTERN + 1]
		local x = p[1] * c - p[2] * s
		local y = p[1] * s + p[2] * c
		out[i] = (frame * CFrame.Angles(y * spread, -x * spread, 0)).LookVector
	end
	return out
end

function Spread.cone(direction: Vector3, spreadDegrees: number, rng: Random): Vector3
	if spreadDegrees <= 0 then
		return direction
	end
	local radius = math.sqrt(rng:NextNumber()) * math.rad(spreadDegrees)
	local angle = rng:NextNumber() * math.pi * 2
	return (basis(direction) * CFrame.Angles(radius * math.sin(angle), radius * math.cos(angle), 0)).LookVector
end

return Spread
