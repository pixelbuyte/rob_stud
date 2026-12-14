--!strict
-- [DragonV2] Dragon visual effects (local only, all parts in Workspace.CrosswireLocalFx, never queried):
-- breath cone (orange-yellow flame around a blue-violet core, embers, smoke, heat beam, light, scorch
-- puffs where it lands), throat charge glow, the exposed glowing throat ("WEAK POINT"), ember and fire
-- bomb projectiles on arcs with trails, burning patches, impact shockwaves with debris and cracks, dive
-- streaks, the ash dash smear, the wing burst ring, the roar shock sphere and the claw snatch.
-- Camera shake goes through DragonKit.addShake (scaled by Reduce Motion there).

local Debris = game:GetService("Debris")
local TweenService = game:GetService("TweenService")

local DragonKit = require(script.Parent.DragonKit)

local DragonVfx = {}

local K = DragonKit
local make = K.make
local WHITE = K.WHITE

local function tween(
	inst: Instance,
	seconds: number,
	goal: { [string]: any },
	style: Enum.EasingStyle?,
	dir: Enum.EasingDirection?
)
	TweenService
		:Create(inst, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), goal)
		:Play()
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local defaults: { [string]: any } = {
		Rate = 0,
		LightInfluence = 0,
		LockedToPart = false,
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-90, 90),
	}
	for k, v in props do
		defaults[k] = v
	end
	return make("ParticleEmitter", defaults, parent)
end

local function mouthPoint(model: Model): Vector3
	local mouth = model:FindFirstChild("Mouth", true)
	if mouth and mouth:IsA("Attachment") then
		return mouth.WorldPosition
	end
	-- The variant's snout point (server attribute, fitted to the imported kit), else the placeholder's.
	local offset = model:GetAttribute("MouthOffset")
	if typeof(offset) == "Vector3" then
		return model:GetPivot():PointToWorldSpace(offset)
	end
	return model:GetPivot():PointToWorldSpace(K.flightOffset("MouthOffset", Vector3.new(0, 6.2, -8.6)))
end

local function throatPoint(model: Model): Vector3
	local hit = model:FindFirstChild("HitboxThroat", true)
	if hit and hit:IsA("BasePart") then
		return hit.Position
	end
	return model:GetPivot():PointToWorldSpace(K.flightOffset("ThroatOffset", Vector3.new(0, 5.3, -5.2)))
end

DragonVfx.mouthPoint = mouthPoint
DragonVfx.throatPoint = throatPoint

-- Debris chunks (anchored, animated here so nothing local can push a character) ---------------------------

type Chunk = { part: BasePart, p0: Vector3, v: Vector3, spin: Vector3, t0: number, life: number, floorY: number }
local chunks: { Chunk } = {}

local function spawnChunks(center: Vector3, count: number, color: Color3, power: number)
	for _ = 1, count do
		local s = 0.4 + math.random() * 0.9
		local part = K.fxPart("DragonDebris", Vector3.new(s, s * 0.7, s), CFrame.new(center), color, 0)
		part.Material = Enum.Material.Slate
		local a = math.random() * math.pi * 2
		local out = 6 + math.random() * 10 * power
		table.insert(chunks, {
			part = part,
			p0 = center + Vector3.new(0, 0.5, 0),
			v = Vector3.new(math.cos(a) * out, 14 + math.random() * 14 * power, math.sin(a) * out),
			spin = Vector3.new(math.random() * 10 - 5, math.random() * 10 - 5, math.random() * 10 - 5),
			t0 = os.clock(),
			life = 1.1 + math.random() * 0.5,
			floorY = center.Y + s * 0.35,
		})
	end
end

local function stepChunks()
	local now = os.clock()
	for i = #chunks, 1, -1 do
		local c = chunks[i]
		local t = now - c.t0
		if t >= c.life or c.part.Parent == nil then
			c.part:Destroy()
			table.remove(chunks, i)
			continue
		end
		local p = c.p0 + c.v * t + Vector3.new(0, -60, 0) * (t * t * 0.5)
		if p.Y < c.floorY then
			p = Vector3.new(p.X, c.floorY, p.Z)
		end
		c.part.CFrame = CFrame.new(p) * CFrame.Angles(c.spin.X * t, c.spin.Y * t, c.spin.Z * t)
		c.part.Transparency = math.clamp((t - c.life + 0.3) / 0.3, 0, 1)
	end
end

-- Impact ------------------------------------------------------------------------------------------------

function DragonVfx.impact(center: Vector3, radius: number, color: Color3?, power: number?)
	if not K.finiteVector(center) then
		return
	end
	radius = math.clamp(radius, 1, 40)
	local tint = color or K.FLAME
	local pow = power or 1
	local floor = K.ground(center, 10) or center
	local base = floor + Vector3.new(0, 0.15, 0)
	-- Two shock rings.
	for i, delay in { 0, 0.08 } do
		task.delay(delay, function()
			local ring = K.fxPart(
				"DragonShock",
				Vector3.new(0.25, 1.5, 1.5),
				CFrame.new(base + Vector3.new(0, i * 0.02, 0)) * K.FLAT,
				if i == 1 then tint else WHITE,
				0.1,
				Enum.PartType.Cylinder
			)
			local d = radius * (if i == 1 then 2.6 else 2.0)
			tween(ring, 0.45, { Size = Vector3.new(0.25, d, d), Transparency = 1 })
			Debris:AddItem(ring, 0.6)
		end)
	end
	-- Flash dome.
	local dome = K.fxPart("DragonFlash", Vector3.new(2, 2, 2), CFrame.new(base), K.FLAME_HOT, 0.15, Enum.PartType.Ball)
	tween(dome, 0.3, { Size = Vector3.one * radius * 1.4, Transparency = 1 })
	Debris:AddItem(dome, 0.4)
	local holder = K.holder("DragonImpact", CFrame.new(base + Vector3.new(0, 0.4, 0)))
	local light = make("PointLight", { Color = tint, Range = radius * 2.5, Brightness = 6 }, holder) :: PointLight
	tween(light, 0.6, { Brightness = 0 })
	emitter(holder, {
		Texture = K.TEX_SMOKE,
		Color = ColorSequence.new(Color3.fromRGB(150, 138, 132)),
		Size = K.seq({ { 0, 2 }, { 1, 7 } }),
		Transparency = K.seq({ { 0, 0.35 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.8, 1.5),
		Speed = NumberRange.new(10, 24),
		SpreadAngle = Vector2.new(180, 12),
		EmissionDirection = Enum.NormalId.Top,
		Drag = 4,
	}):Emit(math.floor(20 + radius * 2))
	emitter(holder, {
		Texture = K.TEX_SPARK,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
		Size = K.seq({ { 0, 0.5 }, { 1, 0 } }),
		Lifetime = NumberRange.new(0.5, 1),
		Speed = NumberRange.new(18, 40),
		SpreadAngle = Vector2.new(70, 70),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -40, 0),
		LightEmission = 1,
	}):Emit(30)
	Debris:AddItem(holder, 2)
	-- Cracks.
	for _ = 1, 5 do
		local a = math.random() * math.pi * 2
		local len = radius * (0.5 + math.random() * 0.6)
		local d = Vector3.new(math.cos(a), 0, math.sin(a))
		local crack = K.fxPart(
			"DragonCrack",
			Vector3.new(0.35, 0.06, len),
			CFrame.lookAt(base + d * len * 0.5, base + d * len),
			Color3.fromRGB(30, 22, 20),
			0.1
		)
		crack.Material = Enum.Material.SmoothPlastic
		task.delay(1.2, function()
			if crack.Parent then
				tween(crack, 0.6, { Transparency = 1 })
			end
		end)
		Debris:AddItem(crack, 2)
	end
	spawnChunks(base, math.floor(5 + radius * 0.6 * pow), Color3.fromRGB(110, 100, 96), pow)
	K.addShake(math.clamp(0.25 + radius / 30, 0.2, 0.7) * pow, base, 70 + radius * 3)
	K.playSound("Impact", base)
end

-- Breath ------------------------------------------------------------------------------------------------

type Breath = {
	model: Model,
	holder: BasePart,
	light: PointLight,
	localDir: Vector3,
	range: number,
	stopAt: number,
	scorchClock: number,
	beamEnd: Attachment,
	emitters: { ParticleEmitter },
}
local breaths: { [Model]: Breath } = {}

function DragonVfx.breathStop(model: Model)
	local b = breaths[model]
	if b == nil then
		return
	end
	breaths[model] = nil
	for _, e in b.emitters do
		e.Enabled = false
	end
	tween(b.light, 0.4, { Brightness = 0 })
	local beam = b.holder:FindFirstChildOfClass("Beam")
	if beam then
		beam:Destroy()
	end
	Debris:AddItem(b.holder, 1.6)
end

function DragonVfx.breathStart(model: Model, spec: any)
	DragonVfx.breathStop(model)
	local origin = if type(spec) == "table" and K.finiteVector(spec.origin) then spec.origin else mouthPoint(model)
	local dir = if type(spec) == "table"
			and K.finiteVector(spec.dir)
			and spec.dir.Magnitude > 1e-3
		then spec.dir.Unit
		else model:GetPivot().LookVector
	local skill = K.skill("breath")
	local range = if type(spec) == "table" and type(spec.range) == "number"
		then math.clamp(spec.range, 5, 120)
		else K.num(skill, "range", 34)
	local fullAngle = if type(spec) == "table" and type(spec.angle) == "number"
		then math.clamp(spec.angle, 4, 170)
		else K.num(skill, "angle", 44)
	local half = fullAngle / 2
	local active = K.num(skill, "active", 1.8)
	local holder = K.holder("DragonBreath", CFrame.lookAt(origin, origin + dir))
	local speed = range / 0.55
	local emitters: { ParticleEmitter } = {}
	table.insert(
		emitters,
		emitter(holder, { -- blue-violet core
			Texture = K.TEX_FIRE,
			Color = K.colors({
				{ 0, Color3.fromRGB(235, 230, 255) },
				{ 0.35, K.FLAME_CORE },
				{ 1, Color3.fromRGB(90, 60, 220) },
			}),
			Size = K.seq({ { 0, 0.6 }, { 0.5, 2.2 }, { 1, 0.4 } }),
			Transparency = K.seq({ { 0, 0.1 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.22, 0.3),
			Speed = NumberRange.new(speed * 0.7, speed * 0.8),
			SpreadAngle = Vector2.new(half * 0.25, half * 0.25),
			EmissionDirection = Enum.NormalId.Front,
			LightEmission = 1,
			Rate = 90,
			ZOffset = 1,
		})
	)
	table.insert(
		emitters,
		emitter(holder, { -- main flame
			Texture = K.TEX_FIRE,
			Color = K.colors({
				{ 0, K.FLAME_HOT },
				{ 0.3, K.FLAME },
				{ 0.75, Color3.fromRGB(210, 60, 20) },
				{ 1, Color3.fromRGB(80, 20, 10) },
			}),
			Size = K.seq({ { 0, 1.2 }, { 0.6, range * 0.18 }, { 1, range * 0.24 } }),
			Transparency = K.seq({ { 0, 0.05 }, { 0.7, 0.35 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.5, 0.62),
			Speed = NumberRange.new(speed * 0.85, speed),
			SpreadAngle = Vector2.new(half * 0.8, half * 0.8),
			EmissionDirection = Enum.NormalId.Front,
			LightEmission = 0.85,
			Drag = 1.2,
			Rate = 160,
		})
	)
	table.insert(
		emitters,
		emitter(holder, { -- embers
			Texture = K.TEX_SPARK,
			Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
			Size = K.seq({ { 0, 0.45 }, { 1, 0 } }),
			Lifetime = NumberRange.new(0.6, 1.1),
			Speed = NumberRange.new(speed * 0.4, speed * 0.75),
			SpreadAngle = Vector2.new(half, half),
			EmissionDirection = Enum.NormalId.Front,
			Acceleration = Vector3.new(0, -14, 0),
			LightEmission = 1,
			Rate = 70,
		})
	)
	table.insert(
		emitters,
		emitter(holder, { -- smoke
			Texture = K.TEX_SMOKE,
			Color = ColorSequence.new(K.SMOKE),
			Size = K.seq({ { 0, 2 }, { 1, range * 0.3 } }),
			Transparency = K.seq({ { 0, 1 }, { 0.3, 0.55 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.9, 1.3),
			Speed = NumberRange.new(speed * 0.45, speed * 0.6),
			SpreadAngle = Vector2.new(half, half),
			EmissionDirection = Enum.NormalId.Front,
			Acceleration = Vector3.new(0, 6, 0),
			Drag = 1.5,
			Rate = 26,
		})
	)
	-- Heat beam (a flat camera-facing cone of light).
	local a0 = make("Attachment", { Name = "BeamStart" }, holder) :: Attachment
	local a1 = make("Attachment", { Name = "BeamEnd", Position = Vector3.new(0, 0, -range) }, holder) :: Attachment
	make("Beam", {
		Attachment0 = a0,
		Attachment1 = a1,
		FaceCamera = true,
		Width0 = 1,
		Width1 = math.tan(math.rad(half)) * range * 2,
		Texture = K.TEX_FIRE,
		TextureMode = Enum.TextureMode.Stretch,
		TextureSpeed = 2.5,
		LightEmission = 1,
		LightInfluence = 0,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 0.5, K.FLAME }, { 1, Color3.fromRGB(200, 50, 20) } }),
		Transparency = K.seq({ { 0, 0.35 }, { 0.6, 0.6 }, { 1, 1 } }),
		Segments = 8,
	}, holder)
	local light =
		make("PointLight", { Color = K.FLAME, Range = 22, Brightness = 6, Shadows = false }, holder) :: PointLight
	local pivot = model:GetPivot()
	breaths[model] = {
		model = model,
		holder = holder,
		light = light,
		localDir = pivot:VectorToObjectSpace(dir),
		range = range,
		stopAt = os.clock() + math.clamp(active + 1, 0.5, 8),
		scorchClock = 0,
		beamEnd = a1,
		emitters = emitters,
	}
	K.playSound("Flame", origin, 1.2)
	K.addShake(0.15, origin, 60)
end

local function scorch(at: Vector3)
	local holder = K.holder("DragonScorch", CFrame.new(at + Vector3.new(0, 0.3, 0)))
	emitter(holder, {
		Texture = K.TEX_FIRE,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
		Size = K.seq({ { 0, 2.5 }, { 1, 0.5 } }),
		Transparency = K.seq({ { 0, 0.2 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.35, 0.6),
		Speed = NumberRange.new(4, 9),
		SpreadAngle = Vector2.new(50, 50),
		EmissionDirection = Enum.NormalId.Top,
		LightEmission = 0.9,
	}):Emit(6)
	Debris:AddItem(holder, 1)
end

local function stepBreaths(dt: number)
	local params = K.worldParams()
	for model, b in breaths do
		if model.Parent == nil or os.clock() > b.stopAt then
			DragonVfx.breathStop(model)
			continue
		end
		local origin = mouthPoint(model)
		local dir = model:GetPivot():VectorToWorldSpace(b.localDir)
		b.holder.CFrame = CFrame.lookAt(origin, origin + dir)
		b.light.Brightness = 5 + math.noise(os.clock() * 9) * 3
		b.scorchClock -= dt
		if b.scorchClock <= 0 then
			b.scorchClock = 0.12
			local hit = workspace:Raycast(origin, dir * b.range, params)
			b.beamEnd.Position = Vector3.new(0, 0, -(if hit then hit.Distance else b.range))
			if hit then
				scorch(hit.Position)
			end
		end
	end
end

-- Throat charge -----------------------------------------------------------------------------------------

type Glow = {
	model: Model,
	part: BasePart,
	light: PointLight,
	endsAt: number,
	start: number,
	size: number,
	at: string,
	billboard: BillboardGui?,
}
local charges: { [Model]: Glow } = {}
local exposes: { [Model]: Glow } = {}

local function endGlow(map: { [Model]: Glow }, model: Model)
	local g = map[model]
	if g == nil then
		return
	end
	map[model] = nil
	tween(g.part, 0.2, { Transparency = 1, Size = g.part.Size * 1.6 })
	tween(g.light, 0.2, { Brightness = 0 })
	Debris:AddItem(g.part, 0.3)
end

--- Bright glow building at the mouth (or throat) for `seconds` (windups).
function DragonVfx.charge(model: Model, seconds: number, color: Color3?, at: string?)
	endGlow(charges, model)
	seconds = math.clamp(seconds, 0.05, 4)
	local where = at or "mouth"
	local pos = if where == "throat" then throatPoint(model) else mouthPoint(model)
	local tint = color or K.FLAME
	local orb = K.fxPart("DragonCharge", Vector3.new(0.4, 0.4, 0.4), CFrame.new(pos), tint, 0.05, Enum.PartType.Ball)
	local light = make("PointLight", { Color = tint, Range = 4, Brightness = 2 }, orb) :: PointLight
	tween(light, seconds, { Range = 18, Brightness = 6 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	-- Sparks sucked in toward the orb.
	emitter(orb, {
		Texture = K.TEX_SPARKLE,
		Color = K.colors({ { 0, WHITE }, { 1, tint } }),
		Size = K.seq({ { 0, 0.2 }, { 0.5, 0.6 }, { 1, 0.1 } }),
		Lifetime = NumberRange.new(0.3, 0.45),
		Speed = NumberRange.new(10, 14),
		Shape = Enum.ParticleEmitterShape.Sphere,
		ShapeInOut = Enum.ParticleEmitterShapeInOut.Inward,
		LightEmission = 1,
		Rate = 70,
	})
	charges[model] = {
		model = model,
		part = orb,
		light = light,
		endsAt = os.clock() + seconds,
		start = os.clock(),
		size = 2.6,
		at = where,
		billboard = nil,
	}
end

--- The glowing exposed throat until `endsAt` (server time).
function DragonVfx.expose(model: Model, endsAt: number)
	endGlow(exposes, model)
	local tint = K.variantColor(model, "throatColor", Color3.fromRGB(255, 150, 40))
	local orb = K.fxPart(
		"DragonThroat",
		Vector3.new(2.2, 2.2, 2.2),
		CFrame.new(throatPoint(model)),
		tint,
		0.1,
		Enum.PartType.Ball
	)
	local light = make("PointLight", { Color = tint, Range = 14, Brightness = 5 }, orb) :: PointLight
	emitter(orb, {
		Texture = K.TEX_SPARK,
		Color = K.colors({ { 0, WHITE }, { 1, tint } }),
		Size = K.seq({ { 0, 0.35 }, { 1, 0 } }),
		Lifetime = NumberRange.new(0.4, 0.7),
		Speed = NumberRange.new(3, 7),
		SpreadAngle = Vector2.new(180, 180),
		LightEmission = 1,
		Rate = 30,
	})
	local board = make("BillboardGui", {
		Name = "DragonWeakPoint",
		Size = UDim2.fromOffset(150, 34),
		StudsOffset = Vector3.new(0, 2.6, 0),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 260,
	}, orb) :: BillboardGui
	make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(120, 20, 10),
		BackgroundTransparency = 0.15,
		Text = "WEAK POINT",
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		TextColor3 = WHITE,
	}, board)
	local serverLeft = math.clamp(endsAt - K.serverNow(), 0.1, 10)
	exposes[model] = {
		model = model,
		part = orb,
		light = light,
		endsAt = os.clock() + serverLeft,
		start = os.clock(),
		size = 2.2,
		at = "throat",
		billboard = board,
	}
end

local function stepGlows()
	local now = os.clock()
	for map, isCharge in { [charges] = true, [exposes] = false } :: any do
		for model, g in map :: { [Model]: Glow } do
			if model.Parent == nil or now >= g.endsAt then
				endGlow(map, model)
				continue
			end
			local pos = if g.at == "throat" then throatPoint(model) else mouthPoint(model)
			local s
			if isCharge then
				local a = math.clamp((now - g.start) / math.max(g.endsAt - g.start, 0.05), 0, 1)
				s = 0.4 + g.size * a * a + 0.15 * math.sin(now * 40)
			else
				s = g.size * (1 + 0.18 * math.sin(now * 12))
			end
			g.part.Size = Vector3.one * s
			g.part.CFrame = CFrame.new(pos)
		end
	end
end

-- Projectiles -------------------------------------------------------------------------------------------

type Shot = {
	id: string,
	part: BasePart,
	from: Vector3,
	to: Vector3,
	start: number,
	flight: number,
	arc: number,
	kind: string,
	radius: number,
}
local shots: { [string]: Shot } = {}
local shotCounter = 0

function DragonVfx.projectile(spec: any)
	if type(spec) ~= "table" or not K.finiteVector(spec.from) or not K.finiteVector(spec.to) then
		return
	end
	local kind = if spec.kind == "bomb" then "bomb" else "ember"
	shotCounter += 1
	local id = if type(spec.id) == "string" or type(spec.id) == "number"
		then tostring(spec.id)
		else ("shot" .. shotCounter)
	if shots[id] then
		shots[id].part:Destroy()
	end
	local flight = if type(spec.flightSeconds) == "number" then math.clamp(spec.flightSeconds, 0.1, 5) else 1
	local dist = (spec.to - spec.from).Magnitude
	local big = kind == "bomb"
	local size = if big then 2.6 else 1.5
	local part = K.fxPart(
		"DragonShot",
		Vector3.one * size,
		CFrame.new(spec.from),
		if big then Color3.fromRGB(255, 70, 20) else K.FLAME,
		0,
		Enum.PartType.Ball
	)
	make("PointLight", { Color = K.FLAME, Range = if big then 16 else 9, Brightness = 4 }, part)
	local a0 = make("Attachment", { Position = Vector3.new(0, size * 0.4, 0) }, part)
	local a1 = make("Attachment", { Position = Vector3.new(0, -size * 0.4, 0) }, part)
	make("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Lifetime = if big then 0.45 else 0.3,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
		Transparency = K.seq({ { 0, 0.1 }, { 1, 1 } }),
		LightEmission = 1,
		LightInfluence = 0,
		FaceCamera = true,
		WidthScale = K.seq({ { 0, 1 }, { 1, 0.2 } }),
	}, part)
	emitter(part, {
		Texture = K.TEX_FIRE,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
		Size = K.seq({ { 0, size * 1.1 }, { 1, 0.2 } }),
		Transparency = K.seq({ { 0, 0.15 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.25, 0.4),
		Speed = NumberRange.new(0.5, 2),
		SpreadAngle = Vector2.new(180, 180),
		LightEmission = 0.9,
		Rate = if big then 80 else 45,
	})
	if big then
		emitter(part, {
			Texture = K.TEX_SMOKE,
			Color = ColorSequence.new(K.SMOKE),
			Size = K.seq({ { 0, 1.5 }, { 1, 4 } }),
			Transparency = K.seq({ { 0, 0.4 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.6, 0.9),
			Speed = NumberRange.new(0, 1),
			Rate = 30,
		})
	end
	shots[id] = {
		id = id,
		part = part,
		from = spec.from,
		to = spec.to,
		start = os.clock(),
		flight = flight,
		arc = (if big then 8 else 5) + dist * (if big then 0.18 else 0.1),
		kind = kind,
		radius = if big then K.num(K.skill("bomb"), "radius", 9) else K.num(K.move("spit"), "radius", 5.5),
	}
end

local function landShot(s: Shot)
	s.part:Destroy()
	if s.kind == "bomb" then
		DragonVfx.impact(s.to, s.radius, Color3.fromRGB(255, 90, 20), 1.3)
		local holder = K.holder("DragonBombBlast", CFrame.new(s.to + Vector3.new(0, 0.5, 0)))
		emitter(holder, {
			Texture = K.TEX_FIRE,
			Color = K.colors({ { 0, K.FLAME_HOT }, { 0.4, K.FLAME }, { 1, Color3.fromRGB(90, 20, 10) } }),
			Size = K.seq({ { 0, 3 }, { 1, 9 } }),
			Transparency = K.seq({ { 0, 0.05 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.5, 0.8),
			Speed = NumberRange.new(14, 26),
			SpreadAngle = Vector2.new(180, 180),
			LightEmission = 0.9,
			Drag = 3,
		}):Emit(40)
		Debris:AddItem(holder, 1.5)
	else
		local holder = K.holder("DragonEmberSplash", CFrame.new(s.to + Vector3.new(0, 0.4, 0)))
		emitter(holder, {
			Texture = K.TEX_FIRE,
			Color = K.colors({ { 0, K.FLAME_HOT }, { 1, K.EMBER } }),
			Size = K.seq({ { 0, 2.5 }, { 1, 5 } }),
			Transparency = K.seq({ { 0, 0.1 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.4, 0.6),
			Speed = NumberRange.new(8, 16),
			SpreadAngle = Vector2.new(180, 20),
			EmissionDirection = Enum.NormalId.Top,
			LightEmission = 0.9,
		}):Emit(22)
		Debris:AddItem(holder, 1.2)
		local ring = K.fxPart(
			"DragonEmberRing",
			Vector3.new(0.2, 1, 1),
			CFrame.new(s.to + Vector3.new(0, 0.2, 0)) * K.FLAT,
			K.FLAME,
			0.1,
			Enum.PartType.Cylinder
		)
		tween(ring, 0.35, { Size = Vector3.new(0.2, s.radius * 2.2, s.radius * 2.2), Transparency = 1 })
		Debris:AddItem(ring, 0.5)
		K.addShake(0.12, s.to, 50)
		K.playSound("Impact", s.to, 0.6, 1.3)
	end
end

local function stepShots()
	local now = os.clock()
	for id, s in shots do
		local u = (now - s.start) / s.flight
		if u >= 1 then
			shots[id] = nil
			landShot(s)
			continue
		end
		local p = s.from:Lerp(s.to, u) + Vector3.new(0, s.arc * 4 * u * (1 - u), 0)
		s.part.CFrame = CFrame.new(p)
	end
end

-- Burning patches --------------------------------------------------------------------------------------

type Burn = { parts: { BasePart }, endsAt: number }
local burns: { [string]: Burn } = {}

local function endBurn(id: string)
	local b = burns[id]
	if b == nil then
		return
	end
	burns[id] = nil
	for _, p in b.parts do
		for _, e in p:GetChildren() do
			if e:IsA("ParticleEmitter") then
				e.Enabled = false
			end
		end
		tween(p, 0.5, { Transparency = 1 })
		Debris:AddItem(p, 1.4)
	end
end

function DragonVfx.burn(spec: any)
	if type(spec) ~= "table" or not K.finiteVector(spec.center) then
		return
	end
	local id = if type(spec.id) == "string" or type(spec.id) == "number"
		then tostring(spec.id)
		else tostring(spec.center)
	endBurn(id)
	local r = if type(spec.radius) == "number" then math.clamp(spec.radius, 1, 30) else 6
	local now = K.serverNow()
	local endsAt = if type(spec.endsAt) == "number" then math.clamp(spec.endsAt, now + 0.2, now + 20) else now + 3.5
	local floor = (K.ground(spec.center, 10) or spec.center) + Vector3.new(0, 0.07, 0)
	local glow = K.fxPart(
		"DragonBurnGlow",
		Vector3.new(0.1, r * 2, r * 2),
		CFrame.new(floor) * K.FLAT,
		Color3.fromRGB(255, 70, 15),
		0.45,
		Enum.PartType.Cylinder
	)
	local char = K.fxPart(
		"DragonBurnChar",
		Vector3.new(0.1, r * 1.6, r * 1.6),
		CFrame.new(floor + Vector3.new(0, 0.01, 0)) * K.FLAT,
		Color3.fromRGB(25, 15, 12),
		0.25,
		Enum.PartType.Cylinder
	)
	char.Material = Enum.Material.SmoothPlastic
	local box = K.holder("DragonBurnFire", CFrame.new(floor + Vector3.new(0, 0.3, 0)))
	box.Size = Vector3.new(r * 1.7, 0.2, r * 1.7)
	emitter(box, {
		Texture = K.TEX_FIRE,
		Color = K.colors({ { 0, K.FLAME_HOT }, { 0.5, K.FLAME }, { 1, Color3.fromRGB(110, 25, 10) } }),
		Size = K.seq({ { 0, 1.2 }, { 0.5, 2.6 }, { 1, 0.3 } }),
		Transparency = K.seq({ { 0, 0.2 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.5, 0.9),
		Speed = NumberRange.new(3, 7),
		SpreadAngle = Vector2.new(10, 10),
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		LightEmission = 0.85,
		Rate = math.floor(r * 7),
	})
	emitter(box, {
		Texture = K.TEX_SMOKE,
		Color = ColorSequence.new(K.SMOKE),
		Size = K.seq({ { 0, 2 }, { 1, 5 } }),
		Transparency = K.seq({ { 0, 0.6 }, { 1, 1 } }),
		Lifetime = NumberRange.new(1.2, 1.8),
		Speed = NumberRange.new(3, 6),
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Box,
		Rate = math.floor(r * 1.5),
	})
	make("PointLight", { Color = K.FLAME, Range = r * 2.2, Brightness = 3 }, box)
	burns[id] = { parts = { glow, char, box }, endsAt = endsAt }
end

--- The server ends a burning patch early (ride over, crash, round end) with TelegraphClear(burn id).
function DragonVfx.endBurn(id: any)
	if type(id) == "string" or type(id) == "number" then
		endBurn(tostring(id))
	end
end

local function stepBurns()
	local now = K.serverNow()
	local clock = os.clock()
	for id, b in burns do
		if now >= b.endsAt then
			endBurn(id)
			continue
		end
		local glow = b.parts[1]
		if glow then
			glow.Transparency = 0.4 + 0.15 * math.sin(clock * 6 + #id)
		end
	end
end

-- Movement fx -------------------------------------------------------------------------------------------

function DragonVfx.dash(model: Model?, from: any, to: any)
	if not (K.finiteVector(from) and K.finiteVector(to)) then
		return
	end
	local len = (to - from).Magnitude
	if len < 0.5 then
		return
	end
	local lift = Vector3.new(0, 4, 0)
	for i = 0, 2 do
		local w = 7 - i * 2
		local smear = K.fxPart(
			"DragonDashSmear",
			Vector3.new(w, w * 0.5, len),
			CFrame.lookAt((from + to) / 2 + lift, to + lift),
			Color3.fromRGB(120, 110, 108),
			0.45 + i * 0.15
		)
		smear.Material = Enum.Material.Glass
		tween(smear, 0.45 + i * 0.1, { Transparency = 1, Size = Vector3.new(w * 0.2, w * 0.1, len) })
		Debris:AddItem(smear, 0.7)
	end
	local steps = math.clamp(math.floor(len / 5), 2, 8)
	for i = 0, steps do
		local at = from:Lerp(to, i / steps) + lift
		local holder = K.holder("DragonAsh", CFrame.new(at))
		emitter(holder, {
			Texture = K.TEX_SMOKE,
			Color = K.colors({ { 0, Color3.fromRGB(90, 84, 82) }, { 1, Color3.fromRGB(40, 36, 36) } }),
			Size = K.seq({ { 0, 3 }, { 1, 6 } }),
			Transparency = K.seq({ { 0, 0.35 }, { 1, 1 } }),
			Lifetime = NumberRange.new(0.6, 1),
			Speed = NumberRange.new(1, 4),
			SpreadAngle = Vector2.new(180, 180),
		}):Emit(4)
		emitter(holder, {
			Texture = K.TEX_SPARK,
			Color = ColorSequence.new(K.EMBER),
			Size = K.seq({ { 0, 0.3 }, { 1, 0 } }),
			Lifetime = NumberRange.new(0.4, 0.7),
			Speed = NumberRange.new(2, 6),
			SpreadAngle = Vector2.new(180, 180),
			LightEmission = 1,
		}):Emit(3)
		Debris:AddItem(holder, 1.2)
	end
	K.playSound("Wingbeat", to, 1.2, 1.4)
	if model then
		K.addShake(0.12, to, 40)
	end
end

local diveTrails: { [Model]: { Instance } } = {}

local function clearDive(model: Model)
	local list = diveTrails[model]
	if list then
		diveTrails[model] = nil
		for _, inst in list do
			inst:Destroy()
		end
	end
end

--- Streaks off the wing tips for `seconds` (dive strike / fast flight).
function DragonVfx.dive(model: Model, seconds: number)
	clearDive(model)
	local root = model.PrimaryPart
	if root == nil then
		return
	end
	local list: { Instance } = {}
	for _, side in { -1, 1 } do
		local a0 = make("Attachment", { Name = "DragonDiveA", Position = Vector3.new(side * 7, 4.5, 0) }, root)
		local a1 = make("Attachment", { Name = "DragonDiveB", Position = Vector3.new(side * 7, 5.5, 0) }, root)
		local trail = make("Trail", {
			Attachment0 = a0,
			Attachment1 = a1,
			Lifetime = 0.4,
			Color = K.colors({ { 0, WHITE }, { 1, K.FLAME } }),
			Transparency = K.seq({ { 0, 0.2 }, { 1, 1 } }),
			LightEmission = 1,
			FaceCamera = true,
		}, root)
		table.insert(list, a0)
		table.insert(list, a1)
		table.insert(list, trail)
	end
	local streak = emitter(root, {
		Texture = K.TEX_SPARK,
		Color = K.colors({ { 0, WHITE }, { 1, K.FLAME } }),
		Size = K.seq({ { 0, 0.35 }, { 1, 0 } }),
		Squash = K.seq({ { 0, -2 }, { 1, -2 } }),
		Lifetime = NumberRange.new(0.25, 0.35),
		Speed = NumberRange.new(30, 40),
		SpreadAngle = Vector2.new(25, 25),
		EmissionDirection = Enum.NormalId.Back,
		LightEmission = 1,
		Rate = 80,
	})
	table.insert(list, streak)
	diveTrails[model] = list
	K.playSound("Screech", root.Position, 0.8, 1.15)
	task.delay(math.clamp(seconds, 0.1, 3) + 0.3, function()
		if diveTrails[model] == list then
			clearDive(model)
		end
	end)
end

function DragonVfx.burst(model: Model, radius: number?)
	local pivot = model:GetPivot()
	local floor = K.ground(pivot.Position + Vector3.new(0, 2, 0), 40) or pivot.Position
	local r = radius or K.num(K.skill("burst"), "radius", 20)
	local base = floor + Vector3.new(0, 0.2, 0)
	local ring = K.fxPart(
		"DragonBurstRing",
		Vector3.new(0.3, 2, 2),
		CFrame.new(base) * K.FLAT,
		Color3.fromRGB(255, 220, 170),
		0.15,
		Enum.PartType.Cylinder
	)
	tween(ring, 0.5, { Size = Vector3.new(0.3, r * 2.2, r * 2.2), Transparency = 1 })
	Debris:AddItem(ring, 0.6)
	local air = K.fxPart(
		"DragonBurstAir",
		Vector3.new(0.3, 4, 4),
		CFrame.new(pivot.Position + Vector3.new(0, 4, 0)) * K.FLAT,
		WHITE,
		0.5,
		Enum.PartType.Cylinder
	)
	air.Material = Enum.Material.Glass
	tween(air, 0.4, { Size = Vector3.new(0.3, r * 1.6, r * 1.6), Transparency = 1 })
	Debris:AddItem(air, 0.5)
	for i = 0, 11 do
		local a = i / 12 * math.pi * 2
		local d = Vector3.new(math.cos(a), 0, math.sin(a))
		local streak = K.fxPart(
			"DragonBurstStreak",
			Vector3.new(0.3, 0.2, 3),
			CFrame.lookAt(base + d * 3 + Vector3.new(0, 0.6, 0), base + d * 10 + Vector3.new(0, 0.6, 0)),
			WHITE,
			0.2
		)
		tween(
			streak,
			0.4,
			{
				CFrame = CFrame.lookAt(
					base + d * r + Vector3.new(0, 0.6, 0),
					base + d * (r + 5) + Vector3.new(0, 0.6, 0)
				),
				Transparency = 1,
			}
		)
		Debris:AddItem(streak, 0.5)
	end
	local holder = K.holder("DragonBurstDust", CFrame.new(base + Vector3.new(0, 0.5, 0)))
	holder.Size = Vector3.new(r, 0.2, r)
	emitter(holder, {
		Texture = K.TEX_SMOKE,
		Color = ColorSequence.new(Color3.fromRGB(170, 160, 150)),
		Size = K.seq({ { 0, 2 }, { 1, 6 } }),
		Transparency = K.seq({ { 0, 0.4 }, { 1, 1 } }),
		Lifetime = NumberRange.new(0.6, 1),
		Speed = NumberRange.new(14, 24),
		SpreadAngle = Vector2.new(180, 5),
		EmissionDirection = Enum.NormalId.Top,
		Shape = Enum.ParticleEmitterShape.Box,
		Drag = 3,
	}):Emit(40)
	Debris:AddItem(holder, 1.5)
	K.addShake(0.3, base, 70)
	K.playSound("Wingbeat", pivot.Position, 1.6, 0.8)
end

function DragonVfx.roar(model: Model)
	local head = model:FindFirstChild("Head", true)
	local at = if head and head:IsA("BasePart") then head.Position else mouthPoint(model)
	local tint = K.variantColor(model, "eyeColor", Color3.fromRGB(255, 200, 80))
	for i = 0, 1 do
		task.delay(i * 0.12, function()
			local sphere = K.fxPart("DragonRoar", Vector3.one * 3, CFrame.new(at), tint, 0.6, Enum.PartType.Ball)
			sphere.Material = Enum.Material.ForceField
			tween(sphere, 0.6, { Size = Vector3.one * (36 + i * 12), Transparency = 1 })
			Debris:AddItem(sphere, 0.7)
		end)
	end
	local floor = K.ground(model:GetPivot().Position + Vector3.new(0, 2, 0), 30)
	if floor then
		local ring = K.fxPart(
			"DragonRoarDust",
			Vector3.new(0.2, 4, 4),
			CFrame.new(floor + Vector3.new(0, 0.2, 0)) * K.FLAT,
			Color3.fromRGB(200, 190, 180),
			0.4,
			Enum.PartType.Cylinder
		)
		tween(ring, 0.7, { Size = Vector3.new(0.2, 50, 50), Transparency = 1 })
		Debris:AddItem(ring, 0.8)
	end
	if head then
		local glow = head:FindFirstChild("EyeGlow")
		if glow and glow:IsA("PointLight") then
			local before = glow.Brightness
			glow.Brightness = 8
			tween(glow, 1, { Brightness = before })
		end
	end
	K.addShake(0.55, at, 130)
	K.playSound("Screech", at, 1.3, 0.85)
end

-- Snatch ------------------------------------------------------------------------------------------------

local snatched: { [Model]: { Instance } } = {}

local function clearSnatch(victim: Model)
	local list = snatched[victim]
	if list then
		snatched[victim] = nil
		for _, inst in list do
			inst:Destroy()
		end
	end
end

function DragonVfx.snatch(model: Model?, phase: any, victim: any)
	if not (typeof(victim) == "Instance" and victim:IsA("Model")) then
		return
	end
	local root = victim:FindFirstChild("HumanoidRootPart")
	local pos = if root and root:IsA("BasePart") then root.Position else victim:GetPivot().Position
	if phase == "grab" then
		clearSnatch(victim)
		local list: { Instance } = {}
		table.insert(
			list,
			make("Highlight", {
				Name = "DragonSnatched",
				Adornee = victim,
				FillColor = Color3.fromRGB(255, 60, 30),
				FillTransparency = 0.6,
				OutlineColor = Color3.fromRGB(255, 220, 120),
				OutlineTransparency = 0,
				DepthMode = Enum.HighlightDepthMode.AlwaysOnTop,
			}, DragonKit.folder())
		)
		if root and root:IsA("BasePart") then
			local a0 = make("Attachment", { Name = "DragonSnatchA", Position = Vector3.new(0, 1.5, 0) }, root)
			local a1 = make("Attachment", { Name = "DragonSnatchB", Position = Vector3.new(0, -1.5, 0) }, root)
			table.insert(list, a0)
			table.insert(list, a1)
			table.insert(
				list,
				make("Trail", {
					Attachment0 = a0,
					Attachment1 = a1,
					Lifetime = 0.5,
					Color = ColorSequence.new(Color3.fromRGB(255, 120, 60)),
					Transparency = K.seq({ { 0, 0.3 }, { 1, 1 } }),
					LightEmission = 1,
					FaceCamera = true,
				}, root)
			)
		end
		snatched[victim] = list
		-- Claw slashes.
		for i = -1, 1 do
			local slash = K.fxPart(
				"DragonClaw",
				Vector3.new(0.3, 0.3, 6),
				CFrame.new(pos) * CFrame.Angles(math.rad(35), math.rad(i * 20), 0) * CFrame.new(i * 0.9, 0, 0),
				WHITE,
				0.05
			)
			tween(slash, 0.3, { Transparency = 1, Size = Vector3.new(0.05, 0.05, 8) })
			Debris:AddItem(slash, 0.4)
		end
		K.addShake(0.3, pos, 50)
		K.playSound("Screech", pos, 1, 1.2)
	elseif phase == "drop" then
		clearSnatch(victim)
		DragonVfx.impact(pos, 6, Color3.fromRGB(255, 120, 60), 0.7)
	end
	local _ = model
end

-- Lifecycle ---------------------------------------------------------------------------------------------

function DragonVfx.step(dt: number)
	stepBreaths(dt)
	stepGlows()
	stepShots()
	stepBurns()
	stepChunks()
end

function DragonVfx.clearFor(model: Model)
	DragonVfx.breathStop(model)
	endGlow(charges, model)
	endGlow(exposes, model)
	clearDive(model)
end

function DragonVfx.clearAll()
	for model in breaths do
		DragonVfx.breathStop(model)
	end
	for model in charges do
		endGlow(charges, model)
	end
	for model in exposes do
		endGlow(exposes, model)
	end
	for model in diveTrails do
		clearDive(model)
	end
	for victim in snatched do
		clearSnatch(victim)
	end
	for id in burns do
		endBurn(id)
	end
	for id, s in shots do
		shots[id] = nil
		s.part:Destroy()
	end
end

return DragonVfx
