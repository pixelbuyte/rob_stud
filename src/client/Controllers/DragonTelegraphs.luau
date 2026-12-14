--!strict
-- [DragonV2] Floor telegraphs for dragon moves (DragonFx "Telegraph" / "TelegraphClear"). Shapes:
--   circle  - disc at `center` with `radius`
--   arc/fan - sector at `center`, facing `dir`, FULL `angle` in degrees (DragonConfig contract), `radius`
--   cone    - like a fan, projected onto the floor under `center` (breath), plus edge lines from the mouth
--   path    - strip from `center` to `to`, `width` wide, with chevrons and an end disc (`radius`, optional)
--   line    - thin strip from `center` to `to`
-- The fill grows from the moment it appears until `endsAt` (server time) and pulses faster near the end;
-- at `endsAt` it flashes and fades. Colours: "wild" = the variant's telegraph colour (hot orange
-- fallback), "rider" = the rider's team colour, "danger" = red; a Color3 is used as-is (local previews).
-- `dangerAt(position, myTeam)` tells the status HUD when the local player stands inside one.

local TweenService = game:GetService("TweenService")

local DragonKit = require(script.Parent.DragonKit)

local DragonTelegraphs = {}

type Telegraph = {
	id: string,
	shape: string,
	model: Model?,
	center: Vector3,
	floor: Vector3, -- center projected onto the floor
	radius: number,
	angle: number, -- full angle, degrees
	dir: Vector3, -- flat unit
	to: Vector3?,
	width: number,
	color: Color3,
	colorKey: string,
	team: string?, -- rider team for "rider" telegraphs
	moveId: string?,
	startAt: number,
	endsAt: number,
	parts: { BasePart },
	fills: { BasePart },
	fillTriangles: { { Vector3 } }, -- sector fill triangles at full size (relative to floor)
	fillStrip: BasePart?,
	pulseParts: { BasePart },
	closing: boolean,
	localOnly: boolean,
}

local active: { [string]: Telegraph } = {}
local SLICE = math.rad(12)
local THICK = 0.12

local function darker(c: Color3, k: number): Color3
	return c:Lerp(Color3.new(0, 0, 0), k)
end

local function resolveColor(key: any, model: Model?): (Color3, string)
	if typeof(key) == "Color3" then
		return key, "custom"
	end
	if key == "danger" then
		return DragonKit.DANGER, "danger"
	elseif key == "rider" then
		local team = if model then model:GetAttribute("RiderTeam") else nil
		return if team then DragonKit.teamColor(team) else DragonKit.RIDER, "rider"
	end
	return DragonKit.variantColor(model, "telegraphColor", DragonKit.WILD), "wild"
end

-- Triangles out of two WedgeParts (EgoMoose's method). Returns or reuses the two wedges.
local function triangle(a: Vector3, b: Vector3, c: Vector3, w1: BasePart, w2: BasePart)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local cross = ac:Cross(ab)
	if cross.Magnitude < 1e-5 or bc.Magnitude < 1e-5 then
		w1.Transparency, w2.Transparency = 1, 1
		return
	end
	local right = cross.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	w1.Size = Vector3.new(THICK, math.max(height, 0.05), math.max(math.abs(ab:Dot(back)), 0.05))
	w1.CFrame = CFrame.fromMatrix((a + b) / 2, right, up, back)
	w2.Size = Vector3.new(THICK, math.max(height, 0.05), math.max(math.abs(ac:Dot(back)), 0.05))
	w2.CFrame = CFrame.fromMatrix((a + c) / 2, -right, up, -back)
end

local function wedge(name: string, color: Color3, transparency: number, material: Enum.Material?): BasePart
	local w = DragonKit.fxPart(name, Vector3.new(THICK, 1, 1), CFrame.new(), color, transparency, nil, "WedgePart")
	if material then
		w.Material = material
	end
	return w
end

local function bar(
	name: string,
	from: Vector3,
	to: Vector3,
	width: number,
	color: Color3,
	transparency: number
): BasePart
	local length = (to - from).Magnitude
	local cf = if length > 1e-3 then CFrame.lookAt((from + to) / 2, to) else CFrame.new(from)
	return DragonKit.fxPart(name, Vector3.new(width, 0.14, math.max(length, 0.05)), cf, color, transparency)
end

local function disc(name: string, center: Vector3, radius: number, color: Color3, transparency: number): BasePart
	return DragonKit.fxPart(
		name,
		Vector3.new(THICK, radius * 2, radius * 2),
		CFrame.new(center) * DragonKit.FLAT,
		color,
		transparency,
		Enum.PartType.Cylinder
	)
end

local function sectorPoints(t: Telegraph, scale: number): { { Vector3 } }
	local tris = {}
	local half = math.rad(math.clamp(t.angle, 1, 359.9)) / 2
	local slices = math.max(1, math.ceil((half * 2) / SLICE))
	local baseAngle = math.atan2(t.dir.X, t.dir.Z)
	local r = t.radius * scale
	local o = t.floor
	for i = 0, slices - 1 do
		local a1 = baseAngle - half + (half * 2) * (i / slices)
		local a2 = baseAngle - half + (half * 2) * ((i + 1) / slices)
		table.insert(tris, {
			o,
			o + Vector3.new(math.sin(a1), 0, math.cos(a1)) * r,
			o + Vector3.new(math.sin(a2), 0, math.cos(a2)) * r,
		})
	end
	return tris
end

local function buildCircle(t: Telegraph)
	local c = t.floor
	table.insert(t.parts, disc("TeleRing", c, t.radius, t.color, 0.2))
	local hole =
		disc("TeleHole", c + Vector3.new(0, 0.01, 0), math.max(t.radius - 0.55, 0.2), darker(t.color, 0.55), 0.45)
	hole.Material = Enum.Material.SmoothPlastic
	table.insert(t.parts, hole)
	local fill = disc("TeleFill", c + Vector3.new(0, 0.02, 0), 0.3, t.color, 0.4)
	table.insert(t.parts, fill)
	table.insert(t.fills, fill)
	table.insert(t.pulseParts, fill)
	-- Crosshair ticks so it reads from far away.
	for i = 0, 3 do
		local a = math.rad(45 + i * 90)
		local d = Vector3.new(math.sin(a), 0, math.cos(a))
		table.insert(
			t.parts,
			bar(
				"TeleTick",
				c + d * (t.radius * 0.72) + Vector3.new(0, 0.03, 0),
				c + d * (t.radius - 0.2) + Vector3.new(0, 0.03, 0),
				0.4,
				t.color,
				0.1
			)
		)
	end
end

local function buildSector(t: Telegraph)
	local o = t.floor
	local tris = sectorPoints(t, 1)
	for _, tri in tris do
		local w1 = wedge("TeleSector", darker(t.color, 0.55), 0.5, Enum.Material.SmoothPlastic)
		local w2 = wedge("TeleSector", darker(t.color, 0.55), 0.5, Enum.Material.SmoothPlastic)
		triangle(tri[1], tri[2], tri[3], w1, w2)
		table.insert(t.parts, w1)
		table.insert(t.parts, w2)
		-- Outer edge (chord) per slice.
		table.insert(
			t.parts,
			bar("TeleEdge", tri[2] + Vector3.new(0, 0.04, 0), tri[3] + Vector3.new(0, 0.04, 0), 0.45, t.color, 0.1)
		)
	end
	-- Fill wedges (reshaped every frame).
	local lifted = {}
	for _, tri in tris do
		local lift = Vector3.new(0, 0.02, 0)
		table.insert(lifted, { tri[1] + lift, tri[2] + lift, tri[3] + lift })
		local w1 = wedge("TeleFill", t.color, 0.4)
		local w2 = wedge("TeleFill", t.color, 0.4)
		table.insert(t.parts, w1)
		table.insert(t.parts, w2)
		table.insert(t.fills, w1)
		table.insert(t.fills, w2)
		table.insert(t.pulseParts, w1)
		table.insert(t.pulseParts, w2)
	end
	t.fillTriangles = lifted
	if t.angle < 359 then
		local first, last = tris[1], tris[#tris]
		table.insert(
			t.parts,
			bar("TeleSide", o + Vector3.new(0, 0.04, 0), first[2] + Vector3.new(0, 0.04, 0), 0.45, t.color, 0.1)
		)
		table.insert(
			t.parts,
			bar("TeleSide", o + Vector3.new(0, 0.04, 0), last[3] + Vector3.new(0, 0.04, 0), 0.45, t.color, 0.1)
		)
	end
	if t.shape == "fan" then
		-- Spokes so a fan reads differently from the tail arc.
		local spokes = 3
		for i = 1, spokes do
			local a = math.atan2(t.dir.X, t.dir.Z) + math.rad(t.angle) * (i / (spokes + 1) - 0.5)
			local d = Vector3.new(math.sin(a), 0, math.cos(a))
			table.insert(
				t.parts,
				bar(
					"TeleSpoke",
					o + d * (t.radius * 0.25) + Vector3.new(0, 0.04, 0),
					o + d * t.radius + Vector3.new(0, 0.04, 0),
					0.25,
					t.color,
					0.35
				)
			)
		end
	elseif t.shape == "cone" and (t.center - o).Magnitude > 1 then
		-- 3D edges from the mouth down to the far corners.
		local first, last = tris[1], tris[#tris]
		table.insert(t.parts, bar("TeleConeEdge", t.center, first[2], 0.2, t.color, 0.5))
		table.insert(t.parts, bar("TeleConeEdge", t.center, last[3], 0.2, t.color, 0.5))
	end
end

local function buildPath(t: Telegraph)
	local to = t.to :: Vector3
	local from = t.floor
	local lift = Vector3.new(0, 0.02, 0)
	local length = (to - from).Magnitude
	local bg = bar("TelePath", from, to, t.width, darker(t.color, 0.55), 0.5)
	bg.Material = Enum.Material.SmoothPlastic
	table.insert(t.parts, bg)
	local side = if length > 1e-3 then (to - from).Unit:Cross(Vector3.yAxis) else Vector3.xAxis
	if side.Magnitude > 1e-3 then
		side = side.Unit * (t.width / 2)
		table.insert(t.parts, bar("TeleEdge", from + side + lift, to + side + lift, 0.35, t.color, 0.1))
		table.insert(t.parts, bar("TeleEdge", from - side + lift, to - side + lift, 0.35, t.color, 0.1))
	end
	local fill = bar("TeleFill", from + lift, from + lift, t.width * 0.9, t.color, 0.4)
	table.insert(t.parts, fill)
	table.insert(t.fills, fill)
	table.insert(t.pulseParts, fill)
	t.fillStrip = fill
	if t.shape == "path" and length > 4 then
		-- Chevrons pointing along the swoop.
		local dirv = (to - from).Unit
		local count = math.clamp(math.floor(length / 7), 1, 10)
		local s = if side.Magnitude > 1e-3 then side.Unit else Vector3.xAxis
		for i = 1, count do
			local at = from + dirv * (length * i / (count + 1)) + Vector3.new(0, 0.05, 0)
			local tip = at + dirv * 1.2
			table.insert(t.parts, bar("TeleChevron", at - s * (t.width * 0.3), tip, 0.35, t.color, 0.15))
			table.insert(t.parts, bar("TeleChevron", at + s * (t.width * 0.3), tip, 0.35, t.color, 0.15))
		end
		if t.radius > 0.5 then
			table.insert(t.parts, disc("TeleEnd", to + Vector3.new(0, 0.03, 0), t.radius, t.color, 0.35))
		end
	end
end

local function destroyParts(t: Telegraph)
	for _, p in t.parts do
		p:Destroy()
	end
	table.clear(t.parts)
	table.clear(t.fills)
	table.clear(t.pulseParts)
end

local function close(t: Telegraph, flash: boolean)
	if t.closing then
		return
	end
	t.closing = true
	active[t.id] = nil
	local seconds = if flash then 0.35 else 0.15
	for _, p in t.parts do
		if flash then
			p.Transparency = math.min(p.Transparency, 0.05)
		end
		TweenService
			:Create(p, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Transparency = 1 })
			:Play()
	end
	local parts = table.clone(t.parts)
	task.delay(seconds + 0.05, function()
		for _, p in parts do
			p:Destroy()
		end
	end)
end

local function vec(v: any, fallback: Vector3): Vector3
	return if DragonKit.finiteVector(v) then v else fallback
end

--- DragonFx "Telegraph": a = spec table (see header). Validates everything; bad specs are ignored.
function DragonTelegraphs.show(model: Model?, spec: any, localOnly: boolean?)
	if type(spec) ~= "table" then
		return
	end
	local id = spec.id
	if type(id) ~= "string" and type(id) ~= "number" then
		return
	end
	id = tostring(id)
	local center = spec.center
	if not DragonKit.finiteVector(center) then
		return
	end
	local shape = if type(spec.shape) == "string" then spec.shape else "circle"
	local radius = if type(spec.radius) == "number" and spec.radius == spec.radius
		then math.clamp(spec.radius, 0, 300)
		else 6
	local angle = if type(spec.angle) == "number" and spec.angle == spec.angle
		then math.clamp(spec.angle, 1, 360)
		else 90
	local now = DragonKit.serverNow()
	local endsAt = if type(spec.endsAt) == "number" and spec.endsAt == spec.endsAt then spec.endsAt else now + 1.5
	endsAt = math.clamp(endsAt, now + 0.05, now + 15)
	local existing = active[id]
	if existing then
		destroyParts(existing)
		active[id] = nil
	end
	local color, key = resolveColor(spec.color, model)
	local floor = center
	if shape == "cone" or shape == "circle" or shape == "path" or shape == "line" then
		local hit = DragonKit.ground(center, if shape == "cone" then 60 else 12)
		if hit then
			floor = hit
		end
	end
	floor += Vector3.new(0, 0.08, 0)
	local dir = DragonKit.flat(vec(spec.dir, if model then model:GetPivot().LookVector else Vector3.new(0, 0, -1)))
	local t: Telegraph = {
		id = id,
		shape = shape,
		model = model,
		center = center,
		floor = floor,
		radius = radius,
		angle = angle,
		dir = dir,
		to = nil,
		width = if type(spec.width) == "number" and spec.width == spec.width
			then math.clamp(spec.width, 0.5, 60)
			else 6,
		color = color,
		colorKey = key,
		team = if model and key == "rider" then model:GetAttribute("RiderTeam") :: any else nil,
		moveId = if type(spec.moveId) == "string" then spec.moveId else nil,
		startAt = now,
		endsAt = endsAt,
		parts = {},
		fills = {},
		fillTriangles = {},
		fillStrip = nil,
		pulseParts = {},
		closing = false,
		localOnly = localOnly == true,
	}
	if shape == "path" or shape == "line" then
		local to = spec.to
		if not DragonKit.finiteVector(to) then
			to = center + dir * math.max(radius, 10)
		end
		local hit = DragonKit.ground(to, 12)
		t.to = (if hit then hit else to) + Vector3.new(0, 0.08, 0)
		if shape == "line" then
			t.width = if type(spec.width) == "number" then t.width else 1.2
			t.radius = 0
		end
		buildPath(t)
	elseif shape == "arc" or shape == "fan" or shape == "cone" then
		if angle >= 359 then
			buildCircle(t)
		else
			buildSector(t)
		end
	else
		t.shape = "circle"
		buildCircle(t)
	end
	active[id] = t
end

--- DragonFx "TelegraphClear": a = id.
function DragonTelegraphs.clear(id: any)
	if type(id) ~= "string" and type(id) ~= "number" then
		return
	end
	local t = active[tostring(id)]
	if t then
		close(t, false)
	end
end

function DragonTelegraphs.clearFor(model: Model)
	for _, t in active do
		if t.model == model then
			close(t, false)
		end
	end
end

function DragonTelegraphs.clearAll()
	for _, t in active do
		destroyParts(t)
	end
	table.clear(active)
end

--- A short local-only preview (rider aim), never sent anywhere.
function DragonTelegraphs.preview(model: Model, spec: { [string]: any }, seconds: number, color: Color3)
	spec.id = "preview"
	spec.color = color
	spec.endsAt = DragonKit.serverNow() + seconds
	DragonTelegraphs.show(model, spec, true)
end

local function insideOf(t: Telegraph, p: Vector3): boolean
	if math.abs(p.Y - t.floor.Y) > 14 then
		return false
	end
	local flatD = Vector3.new(p.X - t.floor.X, 0, p.Z - t.floor.Z)
	if t.shape == "circle" or ((t.shape == "arc" or t.shape == "fan" or t.shape == "cone") and t.angle >= 359) then
		return flatD.Magnitude <= t.radius + 1
	elseif t.shape == "arc" or t.shape == "fan" or t.shape == "cone" then
		if flatD.Magnitude > t.radius + 1 then
			return false
		end
		if flatD.Magnitude < 1.5 then
			return true
		end
		local cos = math.clamp(flatD.Unit:Dot(t.dir), -1, 1)
		return math.deg(math.acos(cos)) <= t.angle / 2 + 4
	elseif t.to then
		local a, b = t.floor, t.to :: Vector3
		local ab = Vector3.new(b.X - a.X, 0, b.Z - a.Z)
		local lenSq = ab:Dot(ab)
		local u = if lenSq > 1e-4 then math.clamp(flatD:Dot(ab) / lenSq, 0, 1) else 0
		local closest = ab * u
		if (flatD - closest).Magnitude <= t.width / 2 + 1 then
			return true
		end
		return t.radius > 0.5 and Vector3.new(p.X - b.X, 0, p.Z - b.Z).Magnitude <= t.radius + 1
	end
	return false
end

--- The most urgent telegraph (not a local preview) containing `position` that can hurt `myTeam`:
--- (true, seconds left, move display name) or false.
function DragonTelegraphs.dangerAt(position: Vector3, myTeam: string?): (boolean, number, string?)
	local best: Telegraph? = nil
	for _, t in active do
		if t.localOnly or t.closing then
			continue
		end
		if t.colorKey == "rider" and myTeam ~= nil and t.team == myTeam then
			continue -- our own rider's skill
		end
		if insideOf(t, position) and (best == nil or t.endsAt < (best :: Telegraph).endsAt) then
			best = t
		end
	end
	if best then
		local b = best :: Telegraph
		local name = if b.moveId then DragonKit.displayName(b.moveId) else nil
		return true, math.max(0, b.endsAt - DragonKit.serverNow()), name
	end
	return false, 0, nil
end

--- Per frame: fills, pulses, expiry.
function DragonTelegraphs.step(_dt: number)
	local now = DragonKit.serverNow()
	local clock = os.clock()
	for _, t in active do
		if t.model and t.model.Parent == nil and not t.localOnly then
			close(t, false)
			continue
		end
		if now >= t.endsAt then
			close(t, not t.localOnly)
			continue
		end
		local span = math.max(t.endsAt - t.startAt, 0.05)
		local alpha = math.clamp((now - t.startAt) / span, 0.04, 1)
		local left = t.endsAt - now
		local freq = if left < 0.5 then 26 elseif left < 1 then 16 else 7
		local pulse = 0.5 + 0.5 * math.sin(clock * freq)
		local base = if t.localOnly then 0.7 else 0.55 - 0.3 * alpha
		for _, p in t.pulseParts do
			p.Transparency = math.clamp(base + 0.12 * pulse, 0, 0.95)
		end
		if t.shape == "circle" or (t.angle >= 359 and t.shape ~= "path" and t.shape ~= "line") then
			local fill = t.fills[1]
			if fill then
				local d = math.max(t.radius * 2 * alpha, 0.2)
				fill.Size = Vector3.new(THICK + 0.01, d, d)
			end
		elseif t.fillStrip and t.to then
			local from = t.floor + Vector3.new(0, 0.02, 0)
			local to = from:Lerp((t.to :: Vector3) + Vector3.new(0, 0.02, 0), alpha)
			local length = (to - from).Magnitude
			local strip = t.fillStrip :: BasePart
			strip.Size = Vector3.new(t.width * 0.9, 0.16, math.max(length, 0.05))
			strip.CFrame = if length > 1e-3 then CFrame.lookAt((from + to) / 2, to) else CFrame.new(from)
		elseif #t.fillTriangles > 0 then
			local o = t.floor + Vector3.new(0, 0.02, 0)
			for i, tri in t.fillTriangles do
				local w1, w2 = t.fills[i * 2 - 1], t.fills[i * 2]
				if w1 and w2 then
					triangle(tri[1], o + (tri[2] - o) * alpha, o + (tri[3] - o) * alpha, w1, w2)
				end
			end
		end
	end
end

return DragonTelegraphs
