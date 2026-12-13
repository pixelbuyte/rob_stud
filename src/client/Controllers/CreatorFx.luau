--!strict
-- [Creator] CreatorFx: every creator-mode visual (docs/blackline/CREATOR_MODE.md 2.6 and 4.7).
--
-- The server sends `CreatorFx(kind, ...)` (Net.event "CreatorFx"); this controller draws it. Nothing
-- here is trusted by the server and nothing here changes game state, except "Knock", where the
-- local player pushes their own root (players own their character physics).
--
--   CreatorFx.init()      the client folder workspace.CreatorFxClient and the frame loop
--   CreatorFx.start()     connects the remote
--   CreatorFx.quality()   1 on desktop, Fx.PhoneScale on touch; scales arc / shard / particle counts
--
-- Kinds (unknown kinds are ignored; every argument is type-checked before use):
--   DomainOpen(casterUserId, centre, radius, endsAt, team)   floating black-glass obelisk with crimson
--       cracks behind the caster, crimson rings sweeping out to the radius plus a steady edge ring,
--       crimson slash arcs flickering inside the field, and a cyan shimmer dome on the caster and
--       every ally of `team` inside it
--   DomainClose(casterUserId)                    the obelisk shatters; arcs and rings fade
--   Shake(intensity, seconds)                    camera shake ("CreatorShake" cinematic source)
--   Burst(centre, radius)                        white core, cyan / magenta energy shells, shock ring
--   Slash(origin, direction, length, normal?)    a crimson blade sheet sweeping along the lane
--   Cut(face, faceSize, color)                   a glowing cut face that cools over Cut.FaceGlowSeconds
--   FreezeShell(model, untilAt) / FreezeEnd(model)       ice shell, crystals, countdown; shatters
--   DetonateCharge(model, seconds) / DetonateBurst(position, radius)   ring-and-tick charge glyph
--   Track(model, untilAt)                        cyan Highlight and a distance tag (metres)
--   HandShot(origin, direction, speed, shotId) / HandHit(shotId, position)   tracer and spark
--   Punch(position, comboIndex)                  impact ring facing the camera (bigger finisher)
--   Dodge(model, from, to)                       afterimage ghosts and a streak
--   Knock(velocity)                              the local root is pushed (sanity-clamped)
--   Shield(model, on)                            faint cyan shimmer while Shielded
--
-- Every part is Anchored, CanCollide / CanQuery / CanTouch false, lives in workspace.CreatorFxClient
-- (client-made, the server never sees it) and comes from a pool (Fx.PoolSize). Caps: Fx.MaxParts
-- parts alive, Fx.MaxActiveEffects effects (the oldest short effect ends first; long ones such as a
-- domain or a freeze shell only when nothing else can go). Phones draw Fx.PhoneScale of the arcs,
-- shards, crystals and particles. Reduce Motion (Setting_reduceMotion or the Roblox setting) skips
-- the shake and halves the arcs. Styling is original: geometric energy shapes only, no symbols.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local CreatorConfig = require(Shared.CreatorConfig)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local Client = script.Parent.Parent
local Kit = require(Client.UI.Kit)
local CreatorClient = require(Client.UI.CreatorClient)
local CameraController = require(script.Parent.CameraController)

local CreatorFx = {}

local player = Players.LocalPlayer

local FX = CreatorConfig.Fx
local DOMAIN = CreatorConfig.Domain
local CUT = CreatorConfig.Cut
local SLASH = CreatorConfig.Slash
local HAND = CreatorConfig.HandCombat
local UI = CreatorConfig.Ui
local STUDS_PER_METER = Config.Scale.StudsPerMeter

-- Presentation constants (look only; gameplay tuning lives in CreatorConfig).
local FOLDER_NAME = "CreatorFxClient"
local CYAN = UI.Cyan
local MAGENTA = UI.Magenta
local CRIMSON = UI.Crimson
local ICE = UI.Ice
local WHITE = Color3.fromRGB(255, 255, 255)
local HOT_WHITE = Color3.fromRGB(255, 225, 225)
local CUT_HOT = Color3.fromRGB(255, 96, 64)
local OBSIDIAN = Color3.fromRGB(10, 10, 14)
local OBSIDIAN_EDGE = Color3.fromRGB(26, 22, 32)
local CHARGE_RED = Color3.fromRGB(255, 36, 52)
local BEZIER_CIRCLE = 0.5523 -- cubic Bezier handle for a quarter circle (radius units)
local DOMAIN_RING_PERIOD = 1.4 -- seconds for one sweep ring to reach the edge
local DOMAIN_CLOSE_FADE = 0.35
local DOMAIN_GRACE = 1 -- seconds past endsAt before a field whose close was missed ends itself
local DOMAIN_DOME_SIZE = 7.5
local DOMAIN_MAX_DOMES = 12
local DOMAIN_DOME_REFRESH = 0.25
local DOMAIN_CRACKS = 10
local OBELISK_BACK = 6 -- studs behind the caster
local OBELISK_WIDTH = 2.6
local SHARD_LIFE = 0.9
local SHARD_GRAVITY = Vector3.new(0, -70, 0)
local BURST_LIFE = 0.6
local BURST_SPARKS = 30
local SLASH_LIFE = 0.35
local SLASH_SWEEP = 0.1
local CUT_SPARKS = 18
local FREEZE_CRYSTALS = 8
local FREEZE_GRACE = 0.25
local CHARGE_TICKS = 12
local TRACER_WIDTH = 0.18
local TRACER_MAX_STREAK = 14
local HIT_LIFE = 0.18
local PUNCH_LIFE = 0.22
local DODGE_LIFE = 0.35
local DODGE_GHOSTS = 4
local DODGE_MAX_STUDS = 120
local KNOCK_MAX = 250 -- studs/s: a sanity clamp on a server push
local TRACK_REFRESH = 0.1
local MAX_RADIUS = 400
local GROUND_PROBE = 60
local FAR = CFrame.new(0, -5000, 0)
local DIAMOND = CFrame.Angles(math.rad(-35.2644), 0, 0) * CFrame.Angles(0, 0, math.rad(45)) -- a cube on its corner

type Effect = {
	kind: string,
	group: string?,
	keyValue: any,
	persistent: boolean,
	born: number,
	parts: { BasePart },
	extras: { Instance },
	update: (e: Effect, t: number, dt: number) -> boolean,
	onEnd: ((e: Effect, evicted: boolean) -> ())?,
	ended: boolean,
	data: any,
}

type Ring = { atts: { Attachment }, beams: { Beam } }
type Crystal = { part: Part, offset: CFrame }
type Tick = { part: Part, angle: number }
type Ghost = { part: Part, delay: number }

local folder: Folder? = nil
local pool: { Part } = {}
local liveParts = 0
local effects: { Effect } = {}
local keyed: { [string]: { [any]: Effect } } = {}
local rng = Random.new()
local handCombat: any = nil
local handCombatLooked = false

-- Shake state: one cinematic source, extended / strengthened by each Shake.
local shakeRemove: (() -> ())? = nil
local shakeAmp = 0
local shakeUntil = 0
local shakeLength = 1

----------------------------------------------------------------------------------------------------
-- Small helpers

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function finiteVector(v: any): boolean
	return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z)
end

local function liveModel(value: any): Model?
	if typeof(value) == "Instance" and value:IsA("Model") and value:IsDescendantOf(workspace) then
		return value
	end
	return nil
end

local function easeOut(u: number): number
	local x = 1 - math.clamp(u, 0, 1)
	return 1 - x * x * x
end

local function reducedMotion(): boolean
	if player:GetAttribute("Setting_reduceMotion") == true then
		return true
	end
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

function CreatorFx.quality(): number
	return if Kit.isTouch() then FX.PhoneScale else 1
end

local function scaled(n: number): number
	return math.max(1, math.floor(n * CreatorFx.quality() + 0.5))
end

local function getFolder(): Folder
	local existing = folder
	if existing and existing.Parent == workspace then
		return existing
	end
	local found = workspace:FindFirstChild(FOLDER_NAME)
	local f: Folder
	if found and found:IsA("Folder") then
		f = found
	else
		f = Instance.new("Folder")
		f.Name = FOLDER_NAME
		f.Parent = workspace
	end
	folder = f
	return f
end

-- Geometry the visuals stop on (no characters, bots, dummies or effects).
local function worldParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list: { Instance } = { getFolder() }
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	for _, name in { "CrosswireBots", "CrosswireDummies", "CrosswireRuntime" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(list, f)
		end
	end
	local camera = workspace.CurrentCamera
	if camera then
		table.insert(list, camera)
	end
	params.FilterDescendantsInstances = list
	params.IgnoreWater = true
	return params
end

local function groundBelow(position: Vector3): number
	local hit = workspace:Raycast(position + Vector3.new(0, 2, 0), Vector3.new(0, -GROUND_PROBE, 0), worldParams())
	return if hit then hit.Position.Y else position.Y - 3
end

local function rootOf(model: Model): BasePart?
	local root = model:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root
	end
	return model.PrimaryPart
end

local function alive(model: Model): boolean
	if not model:IsDescendantOf(workspace) then
		return false
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	return humanoid == nil or humanoid.Health > 0
end

local function perpendicular(v: Vector3): Vector3
	local other = if math.abs(v.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
	return v:Cross(other).Unit
end

----------------------------------------------------------------------------------------------------
-- Part pool and effect list

local function acquire(): Part?
	if liveParts >= FX.MaxParts then
		return nil
	end
	local part = table.remove(pool)
	if part == nil then
		local p = Instance.new("Part")
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
		part = p
	end
	liveParts += 1
	return part
end

local function release(part: BasePart)
	liveParts = math.max(0, liveParts - 1)
	-- A part destroyed from outside has a locked Parent: it cannot go back to the pool.
	local ok = pcall(function()
		part:ClearAllChildren()
		part.Parent = nil
	end)
	if ok and #pool < FX.PoolSize and part:IsA("Part") then
		part.CFrame = FAR
		table.insert(pool, part :: Part)
	else
		part:Destroy()
	end
end

local function newPart(e: Effect, shape: Enum.PartType, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, transparency: number): Part?
	local part = acquire()
	if part == nil then
		return nil
	end
	part.Shape = shape
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	part.Transparency = transparency
	part.Reflectance = 0
	part.Parent = getFolder()
	table.insert(e.parts, part)
	return part
end

-- Gives one part of an effect back to the pool early (a dome whose ally left the field).
local function releaseOne(e: Effect, part: BasePart)
	local index = table.find(e.parts, part)
	if index then
		table.remove(e.parts, index)
		release(part)
	end
end

local function lookup(group: string, keyValue: any): Effect?
	local map = keyed[group]
	return if map then map[keyValue] else nil
end

local function endEffect(e: Effect, evicted: boolean)
	if e.ended then
		return
	end
	e.ended = true
	local index = table.find(effects, e)
	if index then
		table.remove(effects, index)
	end
	local group = e.group
	if group then
		local map = keyed[group]
		if map and map[e.keyValue] == e then
			map[e.keyValue] = nil
		end
	end
	local onEnd = e.onEnd
	if onEnd then
		local ok, err = pcall(onEnd, e, evicted)
		if not ok then
			warn("[CreatorFx] " .. e.kind .. " end failed: " .. tostring(err))
		end
	end
	for _, part in e.parts do
		release(part)
	end
	table.clear(e.parts)
	for _, inst in e.extras do
		inst:Destroy()
	end
	table.clear(e.extras)
end

local function evictOne()
	for _, e in effects do
		if not e.persistent then
			endEffect(e, true)
			return
		end
	end
	local oldest = effects[1]
	if oldest then
		endEffect(oldest, true)
	end
end

local function keepAlive(_e: Effect, _t: number, _dt: number): boolean
	return true
end

local function newEffect(kind: string, persistent: boolean, group: string?, keyValue: any): Effect
	if group then
		local old = lookup(group, keyValue)
		if old then
			endEffect(old, true)
		end
	end
	while #effects >= FX.MaxActiveEffects do
		evictOne()
	end
	local e: Effect = {
		kind = kind,
		group = group,
		keyValue = keyValue,
		persistent = persistent,
		born = os.clock(),
		parts = {},
		extras = {},
		update = keepAlive,
		onEnd = nil,
		ended = false,
		data = {},
	}
	table.insert(effects, e)
	if group then
		local map = keyed[group]
		if map == nil then
			map = {}
			keyed[group] = map
		end
		map[keyValue] = e
	end
	return e
end

----------------------------------------------------------------------------------------------------
-- Beams: rings and arcs are camera-facing beams on attachments under one invisible anchor part.

local function anchorPart(e: Effect, position: Vector3): Part?
	return newPart(e, Enum.PartType.Block, Vector3.one * 0.2, CFrame.new(position), WHITE, Enum.Material.SmoothPlastic, 1)
end

local function newBeam(anchor: BasePart, a0: Attachment, a1: Attachment, color: Color3, width: number): Beam
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Brightness = 2
	beam.Segments = 12
	beam.Width0 = width
	beam.Width1 = width
	beam.Color = ColorSequence.new(color)
	beam.Transparency = NumberSequence.new(0)
	beam.Parent = anchor
	return beam
end

local function newAttachment(anchor: BasePart): Attachment
	local a = Instance.new("Attachment")
	a.Parent = anchor
	return a
end

local function newRing(anchor: BasePart, color: Color3, width: number): Ring
	local atts: { Attachment } = {}
	local beams: { Beam } = {}
	for i = 1, 4 do
		local a0 = newAttachment(anchor)
		local a1 = newAttachment(anchor)
		table.insert(atts, a0)
		table.insert(atts, a1)
		table.insert(beams, newBeam(anchor, a0, a1, color, width))
	end
	return { atts = atts, beams = beams }
end

-- Places a ring of `radius` around `centre` (anchor space), in the plane whose normal is `up`.
local function setRing(ring: Ring, centre: Vector3, up: Vector3, radius: number, transparency: number, width: number?)
	local u = perpendicular(up)
	local v = up:Cross(u).Unit
	local handle = BEZIER_CIRCLE * math.max(radius, 0.01)
	local fade = NumberSequence.new(math.clamp(transparency, 0, 1))
	for i = 0, 3 do
		local a = i * math.pi / 2
		local b = a + math.pi / 2
		local p0 = centre + (u * math.cos(a) + v * math.sin(a)) * radius
		local p1 = centre + (u * math.cos(b) + v * math.sin(b)) * radius
		local t0 = -u * math.sin(a) + v * math.cos(a)
		local t1 = -u * math.sin(b) + v * math.cos(b)
		ring.atts[i * 2 + 1].CFrame = CFrame.fromMatrix(p0, t0, up)
		ring.atts[i * 2 + 2].CFrame = CFrame.fromMatrix(p1, t1, up)
		local beam = ring.beams[i + 1]
		beam.CurveSize0 = handle
		beam.CurveSize1 = handle
		beam.Transparency = fade
		if width then
			beam.Width0 = width
			beam.Width1 = width
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Shared pieces: sparks, shards, energy bursts

local function emitSparks(part: BasePart, count: number, colorA: Color3, colorB: Color3, speedMin: number, speedMax: number, lifeMax: number, gravity: number)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Rate = 0
	emitter.Speed = NumberRange.new(speedMin, speedMax)
	emitter.Lifetime = NumberRange.new(lifeMax * 0.45, lifeMax)
	emitter.SpreadAngle = Vector2.new(180, 180)
	emitter.Drag = 3
	emitter.Acceleration = Vector3.new(0, -gravity, 0)
	emitter.LightEmission = 1
	emitter.LightInfluence = 0
	emitter.Color = ColorSequence.new(colorA, colorB)
	emitter.Size = NumberSequence.new(0.3, 0)
	emitter.Transparency = NumberSequence.new(0, 1)
	emitter.Parent = part
	emitter:Emit(count)
end

type Shard = { part: Part, velocity: Vector3, spin: Vector3 } -- spin: radians per second about X, Y, Z

-- Glass / crystal shards flying out of `cf` (a box of `extent`), falling and fading.
local function shatter(cf: CFrame, extent: Vector3, count: number, colors: { Color3 }, material: Enum.Material, speed: number)
	local e = newEffect("Shards", false, nil, nil)
	local shards: { Shard } = {}
	for i = 1, count do
		local offset = Vector3.new(rng:NextNumber(-0.5, 0.5) * extent.X, rng:NextNumber(-0.5, 0.5) * extent.Y, rng:NextNumber(-0.5, 0.5) * extent.Z)
		local position = cf:PointToWorldSpace(offset)
		local size = Vector3.new(rng:NextNumber(0.25, 0.9), rng:NextNumber(0.5, 1.6), rng:NextNumber(0.15, 0.5))
		local rotation = CFrame.Angles(rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi))
		local part = newPart(e, Enum.PartType.Block, size, CFrame.new(position) * rotation, colors[(i - 1) % #colors + 1], material, 0.1)
		if part == nil then
			break
		end
		local out = position - cf.Position
		out = if out.Magnitude > 0.05 then out.Unit else perpendicular(Vector3.yAxis)
		local velocity = out * speed * rng:NextNumber(0.5, 1) + Vector3.new(0, speed * rng:NextNumber(0.3, 0.8), 0)
		local spin = Vector3.new(rng:NextNumber(-6, 6), rng:NextNumber(-6, 6), rng:NextNumber(-6, 6))
		table.insert(shards, { part = part, velocity = velocity, spin = spin })
	end
	e.update = function(self: Effect, t: number, dt: number): boolean
		local u = (t - self.born) / SHARD_LIFE
		if u >= 1 then
			return false
		end
		for _, s in shards do
			s.velocity += SHARD_GRAVITY * dt
			local cfNow = s.part.CFrame
			local step = CFrame.Angles(s.spin.X * dt, s.spin.Y * dt, s.spin.Z * dt)
			s.part.CFrame = (cfNow + s.velocity * dt) * step
			s.part.Transparency = 0.1 + 0.9 * u * u
		end
		return true
	end
end

-- A stylized energy burst: bright core, two energy shells, a ground shock ring, sparks. No smoke.
local function energyBurst(centre: Vector3, radius: number, core: Color3, inner: Color3, outer: Color3)
	local e = newEffect("Burst", false, nil, nil)
	local corePart = newPart(e, Enum.PartType.Ball, Vector3.one, CFrame.new(centre), core, Enum.Material.Neon, 0)
	if corePart == nil then
		endEffect(e, true)
		return
	end
	local shellA = newPart(e, Enum.PartType.Ball, Vector3.one, CFrame.new(centre), inner, Enum.Material.ForceField, 0.4)
	local shellB = newPart(e, Enum.PartType.Ball, Vector3.one, CFrame.new(centre), outer, Enum.Material.ForceField, 0.55)
	local ground = groundBelow(centre)
	local ringCentre = Vector3.new(0, ground - centre.Y + 0.25, 0)
	local ring = newRing(corePart, outer, 0.6)
	local light = Instance.new("PointLight")
	light.Color = inner
	light.Range = math.min(radius * 1.5, 60)
	light.Brightness = 4
	light.Parent = corePart
	emitSparks(corePart, scaled(BURST_SPARKS), core, inner, radius * 1.2, radius * 2.6, 0.5, 20)
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local u = (t - self.born) / BURST_LIFE
		if u >= 1 then
			return false
		end
		local grow = easeOut(u)
		corePart.Size = Vector3.one * math.max(0.5, radius * 0.6 * easeOut(math.min(u * 3, 1)))
		corePart.Transparency = math.clamp(u * 1.4, 0, 1)
		if shellA then
			shellA.Size = Vector3.one * math.max(0.5, radius * 2 * grow)
			shellA.Transparency = 0.4 + 0.6 * u
		end
		if shellB then
			shellB.Size = Vector3.one * math.max(0.5, radius * 2.16 * easeOut(math.max(0, u - 0.1) / 0.9))
			shellB.Transparency = 0.55 + 0.45 * u
		end
		setRing(ring, ringCentre, Vector3.yAxis, math.max(0.2, radius * grow), u, 0.6 * (1 - u) + 0.1)
		light.Brightness = 4 * (1 - u)
		return true
	end
end

----------------------------------------------------------------------------------------------------
-- Domain (Severance Field)

type Arc = { a0: Attachment, a1: Attachment, beam: Beam, born: number }
type Crack = { part: Part, offset: CFrame }

local function spawnArc(arc: Arc, centre: Vector3, radius: number, ground: number, t: number)
	local r = radius * math.sqrt(rng:NextNumber())
	local theta = rng:NextNumber(0, 2 * math.pi)
	local height = rng:NextNumber(0.6, DOMAIN.ObeliskHeight * 0.7)
	local mid = Vector3.new(math.cos(theta) * r, ground - centre.Y + height, math.sin(theta) * r)
	local yaw = rng:NextNumber(0, 2 * math.pi)
	local pitch = math.rad(rng:NextNumber(-40, 40))
	local d = (CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)).LookVector
	local bend = perpendicular(d)
	bend = (CFrame.fromAxisAngle(d, rng:NextNumber(0, 2 * math.pi)) * bend).Unit
	local length = rng:NextNumber(6, 16)
	local alpha = math.rad(50)
	local axis0 = (d * math.cos(alpha) + bend * math.sin(alpha)).Unit
	local axis1 = (d * math.cos(alpha) - bend * math.sin(alpha)).Unit
	arc.a0.CFrame = CFrame.fromMatrix(mid - d * (length / 2), axis0, perpendicular(axis0))
	arc.a1.CFrame = CFrame.fromMatrix(mid + d * (length / 2), axis1, perpendicular(axis1))
	arc.beam.CurveSize0 = length * 0.4
	arc.beam.CurveSize1 = length * 0.4
	arc.born = t
end

local function domainShatter(e: Effect)
	local data = e.data
	if data.shattered then
		return
	end
	data.shattered = true
	local cf: CFrame? = data.obeliskCF
	if cf then
		local height = DOMAIN.ObeliskHeight
		shatter(
			cf * CFrame.new(0, height / 2, 0),
			Vector3.new(OBELISK_WIDTH * 1.4, height, OBELISK_WIDTH * 1.4),
			scaled(18),
			{ OBSIDIAN, OBSIDIAN_EDGE, CRIMSON },
			Enum.Material.Glass,
			34
		)
	end
	for _, part in data.obelisk do
		part.Transparency = 1
	end
	for _, crack in data.cracks do
		crack.part.Transparency = 1
	end
	local glow: PointLight? = data.glow
	if glow then
		glow.Enabled = false
	end
end

local function domainOpen(userId: any, centre: any, radius: any, endsAt: any, team: any)
	if not finite(userId) or not finiteVector(centre) or not finite(radius) or not finite(endsAt) then
		return
	end
	local c = centre :: Vector3
	local r = math.clamp(radius :: number, 1, MAX_RADIUS)
	local teamName = if typeof(team) == "string" then team else ""
	local e = newEffect("Domain", true, "Domain", userId)
	local data = e.data
	local ground = groundBelow(c)
	local anchor = anchorPart(e, c)
	if anchor == nil then
		endEffect(e, true)
		return
	end
	data.centre = c
	data.radius = r
	data.endsAt = endsAt
	data.ground = ground
	data.team = teamName
	data.userId = userId
	data.shattered = false
	data.closingAt = nil
	data.domes = {} :: { [Model]: Part }
	data.nextDomes = 0

	-- The obelisk floats behind the caster (stopped short of a wall).
	local back = Vector3.new(0, 0, 1)
	local caster = Players:GetPlayerByUserId(userId)
	local character = if caster then caster.Character else nil
	local casterRoot = if character then rootOf(character) else nil
	if casterRoot then
		local look = casterRoot.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude > 0.05 then
			back = -flat.Unit
		end
	end
	local distance = OBELISK_BACK
	local hit = workspace:Raycast(c, back * (OBELISK_BACK + 2), worldParams())
	if hit then
		distance = math.max(0, (hit.Position - c).Magnitude - 2)
	end
	data.obeliskBase = Vector3.new(c.X, ground, c.Z) + back * distance

	local height = DOMAIN.ObeliskHeight
	local capSide = OBELISK_WIDTH * 1.05
	local footSide = OBELISK_WIDTH * 0.8
	local capReach = capSide * math.sqrt(3) / 2
	local footReach = footSide * math.sqrt(3) / 2
	local shaftLength = math.max(2, height - capReach - footReach)
	data.shaftOffset = CFrame.new(0, footReach + shaftLength / 2, 0) * CFrame.Angles(0, math.pi / 4, 0)
	local offsets = {
		data.shaftOffset,
		CFrame.new(0, footReach + shaftLength, 0) * DIAMOND,
		CFrame.new(0, footReach, 0) * DIAMOND,
	}
	local sizes = {
		Vector3.new(OBELISK_WIDTH, shaftLength, OBELISK_WIDTH),
		Vector3.one * capSide,
		Vector3.one * footSide,
	}
	local hidden = CFrame.new(data.obeliskBase - Vector3.new(0, height + 2, 0))
	data.obelisk = {} :: { Part }
	data.obeliskOffsets = {} :: { CFrame }
	for i = 1, 3 do
		local part = newPart(e, Enum.PartType.Block, sizes[i], hidden, if i == 1 then OBSIDIAN else OBSIDIAN_EDGE, Enum.Material.Glass, 0.06)
		if part then
			part.Reflectance = 0.35
			table.insert(data.obelisk, part)
			table.insert(data.obeliskOffsets, offsets[i])
		end
	end
	local shaft: Part? = data.obelisk[1]
	if shaft then
		local glow = Instance.new("PointLight")
		glow.Color = CRIMSON
		glow.Range = 18
		glow.Brightness = 2
		glow.Parent = shaft
		data.glow = glow
	end
	-- Neon cracks on the four shaft faces.
	data.cracks = {} :: { Crack }
	local half = OBELISK_WIDTH / 2 + 0.03
	for i = 1, scaled(DOMAIN_CRACKS) do
		local face = (i - 1) % 4
		local y = rng:NextNumber(-shaftLength / 2 + 1, shaftLength / 2 - 1)
		local across = rng:NextNumber(-OBELISK_WIDTH / 2 + 0.4, OBELISK_WIDTH / 2 - 0.4)
		local angle = math.rad(rng:NextNumber(-40, 40))
		local length = rng:NextNumber(1.4, 3.2)
		local offset: CFrame
		local size: Vector3
		if face < 2 then
			local sign = if face == 0 then 1 else -1
			offset = CFrame.new(sign * half, y, across) * CFrame.Angles(angle, 0, 0)
			size = Vector3.new(0.08, length, 0.14)
		else
			local sign = if face == 2 then 1 else -1
			offset = CFrame.new(across, y, sign * half) * CFrame.Angles(0, 0, angle)
			size = Vector3.new(0.14, length, 0.08)
		end
		local part = newPart(e, Enum.PartType.Block, size, hidden, CRIMSON, Enum.Material.Neon, 0)
		if part == nil then
			break
		end
		table.insert(data.cracks, { part = part, offset = offset })
	end

	-- Rings: sweeping rings plus a steady edge ring, all at ground level.
	local ringCentre = Vector3.new(0, ground - c.Y + 0.3, 0)
	data.ringCentre = ringCentre
	data.sweeps = {} :: { Ring }
	for _ = 1, FX.DomainRings do
		table.insert(data.sweeps, newRing(anchor, CRIMSON, 0.7))
	end
	data.edge = newRing(anchor, CRIMSON, 1)
	setRing(data.edge, ringCentre, Vector3.yAxis, r, 0.2)

	-- Arcs.
	local arcCount = scaled(FX.DomainArcs)
	if reducedMotion() then
		arcCount = math.max(1, math.floor(arcCount / 2))
	end
	data.arcs = {} :: { Arc }
	local t = os.clock()
	for _ = 1, arcCount do
		local a0 = newAttachment(anchor)
		local a1 = newAttachment(anchor)
		local beam = newBeam(anchor, a0, a1, CRIMSON, 0.6)
		beam.Color = ColorSequence.new(HOT_WHITE, CRIMSON)
		local arc: Arc = { a0 = a0, a1 = a1, beam = beam, born = t }
		spawnArc(arc, c, r, ground, t - rng:NextNumber(0, FX.ArcLifeSeconds))
		table.insert(data.arcs, arc)
	end

	e.onEnd = function(self: Effect, evicted: boolean)
		if not evicted then
			domainShatter(self)
		end
	end

	e.update = function(self: Effect, now: number, _dt: number): boolean
		local d = self.data
		local closingAt: number? = d.closingAt
		if closingAt == nil and workspace:GetServerTimeNow() > d.endsAt + DOMAIN_GRACE then
			domainShatter(self)
			d.closingAt = now
			closingAt = now
		end
		local fade = 0
		if closingAt then
			fade = (now - closingAt) / DOMAIN_CLOSE_FADE
			if fade >= 1 then
				return false
			end
		end

		-- Obelisk: rises out of the ground, then floats, bobs and turns slowly.
		if not d.shattered then
			local rise = easeOut((now - self.born) / math.max(DOMAIN.ObeliskRiseSeconds, 0.05))
			local base: Vector3 = d.obeliskBase
			local y = base.Y - (height + 1) + (height + 1 + DOMAIN.ObeliskFloat) * rise
			if rise >= 1 then
				y += math.sin(now * 1.6) * 0.35
			end
			local frame = CFrame.new(base.X, y, base.Z) * CFrame.Angles(0, now * 0.35, 0)
			d.obeliskCF = frame
			for i, part in d.obelisk do
				part.CFrame = frame * d.obeliskOffsets[i]
			end
			local shaftCF = frame * d.shaftOffset
			for _, crack in d.cracks do
				crack.part.CFrame = shaftCF * crack.offset
				crack.part.Transparency = 0.15 + 0.25 * (0.5 + 0.5 * math.sin(now * 7 + crack.offset.Y))
			end
		end

		-- Rings.
		for i, ring in d.sweeps do
			local phase = ((now - self.born) / DOMAIN_RING_PERIOD + (i - 1) / #d.sweeps) % 1
			local transparency = math.max(phase * phase, fade)
			setRing(ring, d.ringCentre, Vector3.yAxis, math.max(0.3, d.radius * phase), transparency, 0.9 * (1 - phase) + 0.2)
		end
		if fade > 0 then
			setRing(d.edge, d.ringCentre, Vector3.yAxis, d.radius, 0.2 + 0.8 * fade)
		end

		-- Arcs: each lives ArcLifeSeconds, then jumps to a new random spot (until the close).
		for _, arc in d.arcs do
			local u = (now - arc.born) / FX.ArcLifeSeconds
			if u >= 1 then
				if closingAt then
					arc.beam.Transparency = NumberSequence.new(1)
					continue
				end
				spawnArc(arc, d.centre, d.radius, d.ground, now)
				u = 0
			end
			arc.beam.Width0 = 0.15 + 1.1 * (1 - u)
			arc.beam.Width1 = 0.05 + 0.3 * (1 - u)
			local alpha = math.max(u * u, fade)
			arc.beam.Transparency = NumberSequence.new(alpha, math.min(1, alpha + 0.45))
		end

		-- Ally domes (caster and allies of the caster's team inside the field).
		if closingAt == nil and now >= d.nextDomes then
			d.nextDomes = now + DOMAIN_DOME_REFRESH
			local wanted: { [Model]: boolean } = {}
			local count = 0
			local function consider(model: Model?)
				if model == nil or count >= DOMAIN_MAX_DOMES or wanted[model] then
					return
				end
				local root = rootOf(model)
				if root and alive(model) and (root.Position - d.centre).Magnitude <= d.radius then
					wanted[model] = true
					count += 1
				end
			end
			local casterPlayer = Players:GetPlayerByUserId(d.userId)
			consider(if casterPlayer then casterPlayer.Character else nil)
			if d.team ~= "" then
				for _, p in Players:GetPlayers() do
					if TeamUtil.teamOf(p) == d.team then
						consider(p.Character)
					end
				end
				local bots = workspace:FindFirstChild("CrosswireBots")
				if bots then
					for _, bot in bots:GetChildren() do
						if bot:IsA("Model") and bot:GetAttribute("CrosswireTeam") == d.team then
							consider(bot)
						end
					end
				end
			end
			for model, part in d.domes do
				if not wanted[model] then
					releaseOne(self, part)
					d.domes[model] = nil
				end
			end
			for model in wanted do
				if d.domes[model] == nil then
					local root = rootOf(model)
					if root then
						local dome = newPart(self, Enum.PartType.Ball, Vector3.one * DOMAIN_DOME_SIZE, root.CFrame, CYAN, Enum.Material.ForceField, 0.85)
						if dome then
							d.domes[model] = dome
						end
					end
				end
			end
		end
		for model, dome in d.domes do
			local root = rootOf(model)
			if root then
				dome.CFrame = CFrame.new(root.Position)
			end
			if fade > 0 then
				dome.Transparency = 0.85 + 0.15 * fade
			end
		end
		return true
	end
end

local function domainClose(userId: any)
	if not finite(userId) then
		return
	end
	local e = lookup("Domain", userId)
	if e == nil or e.data.closingAt ~= nil then
		return
	end
	domainShatter(e)
	e.data.closingAt = os.clock()
end

----------------------------------------------------------------------------------------------------
-- Camera shake (one cinematic source; reduce motion skips it)

local function stopShake()
	local remove = shakeRemove
	shakeRemove = nil
	shakeAmp = 0
	if remove then
		remove()
	end
end

local function shakeSource(_dt: number, _camera: Camera): (CFrame?, number)
	local t = os.clock()
	if t >= shakeUntil or shakeAmp <= 0 then
		return nil, 0
	end
	local left = math.clamp((shakeUntil - t) / math.max(shakeLength, 0.05), 0, 1)
	local amp = shakeAmp * math.min(1, left * 3)
	local f = t * 18
	local offset = Vector3.new(math.noise(f, 0.37) * amp * 0.6, math.noise(0.71, f) * amp * 0.6, 0)
	local roll = math.noise(f * 0.7, 2.3) * amp * 1.5
	return CFrame.new(offset) * CFrame.Angles(0, 0, math.rad(roll)), 0
end

local function shake(intensity: any, seconds: any)
	if not finite(intensity) or not finite(seconds) or reducedMotion() then
		return
	end
	local amount = math.clamp(intensity :: number, 0, 2)
	local length = math.clamp(seconds :: number, 0, 3)
	if amount <= 0 or length <= 0 then
		return
	end
	local t = os.clock()
	if t >= shakeUntil then
		shakeAmp = amount
	else
		shakeAmp = math.max(shakeAmp, amount)
	end
	shakeUntil = math.max(shakeUntil, t + length)
	shakeLength = math.max(length, shakeUntil - t)
	if shakeRemove == nil then
		local add = (CameraController :: any).addCinematicSource
		if typeof(add) == "function" then
			shakeRemove = add("CreatorShake", shakeSource)
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Building cuts and the slash blade

local function slash(origin: any, direction: any, length: any, normal: any)
	if not finiteVector(origin) or not finiteVector(direction) or not finite(length) then
		return
	end
	local dir = direction :: Vector3
	if dir.Magnitude < 1e-3 then
		return
	end
	dir = dir.Unit
	local total = math.clamp(length :: number, 1, SLASH.RangeStuds * 1.5)
	-- The blade plane: the server's normal when sent, else the level blade (contains dir and the
	-- horizontal axis across it).
	local n: Vector3
	if finiteVector(normal) and (normal :: Vector3).Magnitude > 1e-3 then
		n = normal :: Vector3
	else
		local right = dir:Cross(Vector3.yAxis)
		right = if right.Magnitude > 1e-3 then right.Unit else Vector3.xAxis
		n = right:Cross(dir)
	end
	n -= dir * n:Dot(dir)
	if n.Magnitude < 1e-3 then
		n = perpendicular(dir)
	end
	n = n.Unit
	local across = dir:Cross(n).Unit
	local width = SLASH.WidthStuds
	local o = origin :: Vector3
	local e = newEffect("Slash", false, nil, nil)
	local sheet = newPart(e, Enum.PartType.Block, Vector3.new(width, 0.06, 0.1), CFrame.fromMatrix(o, across, n), CRIMSON, Enum.Material.Neon, 0.35)
	local edge = newPart(e, Enum.PartType.Block, Vector3.new(width * 1.1, 0.14, 0.24), CFrame.fromMatrix(o, across, n), HOT_WHITE, Enum.Material.Neon, 0)
	local anchor = anchorPart(e, o)
	local crescent: Beam? = nil
	local c0: Attachment? = nil
	local c1: Attachment? = nil
	if anchor then
		local a0 = newAttachment(anchor)
		local a1 = newAttachment(anchor)
		local beam = newBeam(anchor, a0, a1, CRIMSON, 0.5)
		beam.Color = ColorSequence.new(HOT_WHITE, CRIMSON)
		c0, c1, crescent = a0, a1, beam
	end
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local age = t - self.born
		local u = age / SLASH_LIFE
		if u >= 1 then
			return false
		end
		local reach = total * easeOut(age / SLASH_SWEEP)
		local front = o + dir * reach
		if sheet then
			sheet.Size = Vector3.new(width, 0.06, math.max(0.1, reach))
			sheet.CFrame = CFrame.fromMatrix(o + dir * (reach / 2), across, n)
			sheet.Transparency = 0.35 + 0.65 * u
		end
		if edge then
			edge.CFrame = CFrame.fromMatrix(front, across, n)
			edge.Transparency = math.clamp(u * 1.6, 0, 1)
		end
		if crescent and c0 and c1 then
			local bulge = (dir * 0.7 + across * 0.7).Unit
			local bulge1 = (dir * 0.7 - across * 0.7).Unit
			c0.CFrame = CFrame.fromMatrix(dir * reach - across * (width * 0.6), bulge, n)
			c1.CFrame = CFrame.fromMatrix(dir * reach + across * (width * 0.6), -bulge1, n)
			crescent.CurveSize0 = width * 0.5
			crescent.CurveSize1 = width * 0.5
			local fade = math.clamp(u * 1.3, 0, 1)
			crescent.Transparency = NumberSequence.new(fade, math.min(1, fade + 0.3))
		end
		return true
	end
end

local function cut(face: any, faceSize: any, color: any)
	if typeof(face) ~= "CFrame" or typeof(faceSize) ~= "Vector2" then
		return
	end
	local size = faceSize :: Vector2
	if not finite(size.X) or not finite(size.Y) or not finiteVector((face :: CFrame).Position) then
		return
	end
	local sx = math.clamp(size.X, 0.05, CUT.MaxPartAxis * 2)
	local sy = math.clamp(size.Y, 0.05, CUT.MaxPartAxis * 2)
	local base = if typeof(color) == "Color3" then color :: Color3 else CRIMSON
	local glow = base:Lerp(CUT_HOT, 0.7)
	local e = newEffect("Cut", false, nil, nil)
	local plate = newPart(e, Enum.PartType.Block, Vector3.new(sx, sy, 0.06), face :: CFrame, glow, Enum.Material.Neon, 0)
	if plate == nil then
		endEffect(e, true)
		return
	end
	emitSparks(plate, scaled(CUT_SPARKS), HOT_WHITE, CUT_HOT, 8, 20, 0.7, 40)
	local life = math.max(CUT.FaceGlowSeconds, 0.1)
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local u = (t - self.born) / life
		if u >= 1 then
			return false
		end
		plate.Transparency = u ^ 0.7
		plate.Color = glow:Lerp(base, u)
		return true
	end
end

----------------------------------------------------------------------------------------------------
-- Freeze, detonate, track, shield

local function freezeShell(model: any, untilAt: any)
	local m = liveModel(model)
	if m == nil or not finite(untilAt) then
		return
	end
	local boxCF, boxSize = m:GetBoundingBox()
	local pivot = m:GetPivot()
	local e = newEffect("Freeze", true, "Freeze", m)
	local data = e.data
	data.quiet = false
	local shellSize = boxSize + Vector3.one * 0.8
	local shell = newPart(e, Enum.PartType.Block, shellSize, boxCF, ICE, Enum.Material.Glass, 0.5)
	if shell == nil then
		endEffect(e, true)
		return
	end
	shell.Reflectance = 0.25
	local offset = pivot:ToObjectSpace(boxCF)
	local crystals: { Crystal } = {}
	for _ = 1, scaled(FREEZE_CRYSTALS) do
		local axis = rng:NextInteger(1, 3)
		local sign = if rng:NextNumber() < 0.5 then -1 else 1
		local px = rng:NextNumber(-0.5, 0.5) * shellSize.X
		local py = rng:NextNumber(-0.5, 0.5) * shellSize.Y
		local pz = rng:NextNumber(-0.5, 0.5) * shellSize.Z
		if axis == 1 then
			px = sign * shellSize.X / 2
		elseif axis == 2 then
			py = sign * shellSize.Y / 2
		else
			pz = sign * shellSize.Z / 2
		end
		local local_ = CFrame.new(px, py, pz) * CFrame.Angles(rng:NextNumber(0, math.pi), rng:NextNumber(0, math.pi), 0)
		local size = Vector3.new(rng:NextNumber(0.35, 0.8), rng:NextNumber(1, 2.2), rng:NextNumber(0.35, 0.8))
		local part = newPart(e, Enum.PartType.Block, size, boxCF * local_, ICE, Enum.Material.Neon, 0.35)
		if part == nil then
			break
		end
		table.insert(crystals, { part = part, offset = local_ })
	end
	local gui = Instance.new("BillboardGui")
	gui.Name = "FreezeCountdown"
	gui.Size = UDim2.fromOffset(150, 34)
	gui.StudsOffsetWorldSpace = Vector3.new(0, shellSize.Y / 2 + 1.4, 0)
	gui.AlwaysOnTop = true
	gui.MaxDistance = 220
	gui.LightInfluence = 0
	gui.Adornee = shell
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(1, 1)
	label.Font = Enum.Font.GothamBold
	label.TextScaled = true
	label.TextColor3 = ICE
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.TextStrokeTransparency = 0.35
	label.Text = ""
	label.Parent = gui
	gui.Parent = shell
	local shown = -1
	e.update = function(self: Effect, _t: number, _dt: number): boolean
		if not m:IsDescendantOf(workspace) then
			self.data.quiet = true
			return false
		end
		local left = (untilAt :: number) - workspace:GetServerTimeNow()
		if left <= -FREEZE_GRACE then
			return false
		end
		local cf = m:GetPivot() * offset
		shell.CFrame = cf
		for _, crystal in crystals do
			crystal.part.CFrame = cf * crystal.offset
		end
		local tenths = math.max(0, math.ceil(left * 10))
		if tenths ~= shown then
			shown = tenths
			label.Text = string.format("FROZEN %.1f", tenths / 10)
		end
		return true
	end
	e.onEnd = function(self: Effect, evicted: boolean)
		if evicted or self.data.quiet then
			return
		end
		shatter(shell.CFrame, shellSize, scaled(16), { ICE, WHITE }, Enum.Material.Glass, 22)
	end
end

local function freezeEnd(model: any)
	if typeof(model) ~= "Instance" then
		return
	end
	local e = lookup("Freeze", model)
	if e then
		endEffect(e, false)
	end
end

local function detonateCharge(model: any, seconds: any)
	local m = liveModel(model)
	if m == nil or not finite(seconds) then
		return
	end
	local duration = math.clamp(seconds :: number, 0.05, 5)
	local function feet(): Vector3
		local cf, size = m:GetBoundingBox()
		return cf.Position - Vector3.new(0, size.Y / 2 - 0.15, 0)
	end
	local e = newEffect("Detonate", false, "Detonate", m)
	local anchor = anchorPart(e, feet())
	if anchor == nil then
		endEffect(e, true)
		return
	end
	local outer = newRing(anchor, CHARGE_RED, 0.35)
	local inner = newRing(anchor, WHITE, 0.25)
	local ticks: { Tick } = {}
	local tickCount = scaled(CHARGE_TICKS)
	for i = 1, tickCount do
		local part = newPart(e, Enum.PartType.Block, Vector3.new(0.18, 0.08, 0.9), anchor.CFrame, if i % 2 == 0 then WHITE else CHARGE_RED, Enum.Material.Neon, 0)
		if part == nil then
			break
		end
		table.insert(ticks, { part = part, angle = (i - 1) / tickCount * 2 * math.pi })
	end
	e.update = function(self: Effect, t: number, _dt: number): boolean
		if not m:IsDescendantOf(workspace) then
			return false
		end
		local age = t - self.born
		local u = age / duration
		if u >= 1 then
			return false
		end
		local base = feet()
		anchor.CFrame = CFrame.new(base)
		local pulse = 0.5 + 0.5 * math.sin(age * (10 + 30 * u))
		local outerRadius = 4.5 - 2.3 * u
		setRing(outer, Vector3.zero, Vector3.yAxis, outerRadius, 0.1 * pulse)
		setRing(inner, Vector3.zero, Vector3.yAxis, outerRadius * 0.62, 0.25 * (1 - pulse))
		local spin = age * (1.5 + 8 * u)
		for _, tick in ticks do
			local a = tick.angle + spin
			local radial = Vector3.new(math.cos(a), 0, math.sin(a))
			local position = base + radial * (outerRadius + 0.6)
			tick.part.CFrame = CFrame.lookAt(position, position + radial)
		end
		return true
	end
end

local function track(model: any, untilAt: any)
	local m = liveModel(model)
	if m == nil or not finite(untilAt) then
		return
	end
	local root = rootOf(m)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if root == nil then
		return
	end
	local e = newEffect("Track", true, "Track", m)
	local highlight = Instance.new("Highlight")
	highlight.Adornee = m
	highlight.FillColor = CYAN
	highlight.FillTransparency = 0.8
	highlight.OutlineColor = CYAN
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	highlight.Parent = getFolder()
	table.insert(e.extras, highlight)
	local label: TextLabel? = nil
	if playerGui then
		local gui = Instance.new("BillboardGui")
		gui.Name = "CreatorTrackTag"
		gui.Adornee = root
		gui.Size = UDim2.fromOffset(150, 28)
		gui.StudsOffset = Vector3.new(0, 3.8, 0)
		gui.AlwaysOnTop = true
		gui.LightInfluence = 0
		gui.ResetOnSpawn = false
		local text = Instance.new("TextLabel")
		text.BackgroundTransparency = 1
		text.Size = UDim2.fromScale(1, 1)
		text.Font = Enum.Font.GothamBold
		text.TextScaled = true
		text.TextColor3 = CYAN
		text.TextStrokeColor3 = Color3.new(0, 0, 0)
		text.TextStrokeTransparency = 0.35
		text.Text = "TRACK"
		text.Parent = gui
		gui.Parent = playerGui
		table.insert(e.extras, gui)
		label = text
	end
	local nextText = 0
	e.update = function(_self: Effect, t: number, _dt: number): boolean
		if not alive(m) or workspace:GetServerTimeNow() >= (untilAt :: number) then
			return false
		end
		if label and t >= nextText then
			nextText = t + TRACK_REFRESH
			local character = player.Character
			local mine = if character then rootOf(character) else nil
			local camera = workspace.CurrentCamera
			local from = if mine then mine.Position elseif camera then camera.CFrame.Position else root.Position
			local metres = (root.Position - from).Magnitude / STUDS_PER_METER
			label.Text = string.format("TRACK  %d m", math.floor(metres + 0.5))
		end
		return true
	end
end

local function shield(model: any, on: any)
	if typeof(model) ~= "Instance" then
		return
	end
	if on ~= true then
		local e = lookup("Shield", model)
		if e then
			endEffect(e, false)
		end
		return
	end
	local m = liveModel(model)
	if m == nil or lookup("Shield", m) ~= nil then
		return
	end
	local root = rootOf(m)
	if root == nil then
		return
	end
	local _, boxSize = m:GetBoundingBox()
	local diameter = math.clamp(math.max(boxSize.X, boxSize.Y, boxSize.Z) + 1, 4, 14)
	local e = newEffect("Shield", true, "Shield", m)
	local bubble = newPart(e, Enum.PartType.Ball, Vector3.one * diameter, CFrame.new(root.Position), CYAN, Enum.Material.ForceField, 0.8)
	if bubble == nil then
		endEffect(e, true)
		return
	end
	e.update = function(_self: Effect, _t: number, _dt: number): boolean
		if not alive(m) then
			return false
		end
		local r = rootOf(m)
		if r then
			bubble.CFrame = CFrame.new(r.Position)
		end
		return true
	end
end

----------------------------------------------------------------------------------------------------
-- Hand combat rounds, punches, dodges, knocks

local function handCombatController(): any
	if not handCombatLooked then
		handCombatLooked = true
		local module = script.Parent:FindFirstChild("HandCombatController")
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(require, module)
			if ok and typeof(result) == "table" then
				handCombat = result
			end
		end
	end
	return handCombat
end

local function spark(position: Vector3, color: Color3, size: number, count: number)
	local e = newEffect("Spark", false, nil, nil)
	local flash = newPart(e, Enum.PartType.Ball, Vector3.one * size * 0.4, CFrame.new(position), color, Enum.Material.Neon, 0)
	if flash == nil then
		endEffect(e, true)
		return
	end
	emitSparks(flash, count, WHITE, color, 6, 16, 0.3, 30)
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local u = (t - self.born) / HIT_LIFE
		if u >= 1 then
			-- keep the emitter alive a little longer so the sparks finish
			return u < 2
		end
		flash.Size = Vector3.one * size * (0.4 + 0.6 * easeOut(u))
		flash.Transparency = u
		return true
	end
end

local function handShot(origin: any, direction: any, speed: any, shotId: any)
	if not finiteVector(origin) or not finiteVector(direction) or not finite(speed) or not finite(shotId) then
		return
	end
	local dir = direction :: Vector3
	if dir.Magnitude < 1e-3 then
		return
	end
	dir = dir.Unit
	local o = origin :: Vector3
	local hc = handCombatController()
	if hc and typeof(hc.claimEcho) == "function" then
		local ok, echo = pcall(hc.claimEcho, o, dir)
		if ok and echo == true then
			return -- this client already drew its own round
		end
	end
	local velocity = math.clamp(speed :: number, 1, 5000)
	local range = HAND.Shot.MaxRangeStuds
	local hit = workspace:Raycast(o, dir * range, worldParams())
	local total = if hit then (hit.Position - o).Magnitude else range
	local streak = math.min(velocity * FX.TracerLifeSeconds, TRACER_MAX_STREAK)
	local e = newEffect("HandShot", false, "Shot", shotId)
	local tracer = newPart(e, Enum.PartType.Block, Vector3.new(TRACER_WIDTH, TRACER_WIDTH, 0.1), CFrame.lookAt(o, o + dir), HAND.KnuckleGlow, Enum.Material.Neon, 0)
	if tracer == nil then
		endEffect(e, true)
		return
	end
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local front = velocity * (t - self.born)
		local tail = math.max(0, front - streak)
		if tail >= total then
			return false
		end
		local head = math.min(front, total)
		local centre = o + dir * ((head + tail) / 2)
		tracer.Size = Vector3.new(TRACER_WIDTH, TRACER_WIDTH, math.max(0.1, head - tail))
		tracer.CFrame = CFrame.lookAt(centre, centre + dir)
		return true
	end
end

local function handHit(shotId: any, position: any)
	if finite(shotId) then
		local e = lookup("Shot", shotId)
		if e then
			endEffect(e, false)
		end
	end
	if finiteVector(position) then
		spark(position :: Vector3, HAND.KnuckleGlow, 1.4, scaled(8))
	end
end

local function punch(position: any, comboIndex: any)
	if not finiteVector(position) then
		return
	end
	local p = position :: Vector3
	local finisher = finite(comboIndex) and (comboIndex :: number) >= #HAND.Combo
	local color = if finisher then MAGENTA else HAND.KnuckleGlow
	local maxRadius = if finisher then 4.2 else 2.2
	local e = newEffect("Punch", false, nil, nil)
	local anchor = anchorPart(e, p)
	if anchor == nil then
		endEffect(e, true)
		return
	end
	local ring = newRing(anchor, color, if finisher then 0.45 else 0.25)
	local flash = newPart(e, Enum.PartType.Ball, Vector3.one * 0.6, CFrame.new(p), WHITE, Enum.Material.Neon, 0)
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local u = (t - self.born) / PUNCH_LIFE
		if u >= 1 then
			return false
		end
		local camera = workspace.CurrentCamera
		local facing = if camera then (camera.CFrame.Position - p) else Vector3.zAxis
		facing = if facing.Magnitude > 1e-3 then facing.Unit else Vector3.zAxis
		setRing(ring, Vector3.zero, facing, 0.5 + (maxRadius - 0.5) * easeOut(u), u)
		if flash then
			flash.Size = Vector3.one * (0.6 + (if finisher then 1.6 else 0.8) * u)
			flash.Transparency = math.clamp(u * 1.5, 0, 1)
		end
		return true
	end
end

local function dodge(model: any, from: any, to: any)
	if not finiteVector(from) or not finiteVector(to) then
		return
	end
	local a = from :: Vector3
	local b = to :: Vector3
	local delta = b - a
	if delta.Magnitude < 0.5 or delta.Magnitude > DODGE_MAX_STUDS then
		return
	end
	local m = liveModel(model)
	local size = Vector3.new(2, 5, 1)
	if m then
		local _, box = m:GetBoundingBox()
		size = Vector3.new(math.clamp(box.X, 1, 6), math.clamp(box.Y, 2, 8), math.clamp(box.Z, 0.6, 4))
	end
	local flat = Vector3.new(delta.X, 0, delta.Z)
	local facing = if flat.Magnitude > 0.05 then flat.Unit else Vector3.zAxis
	local e = newEffect("Dodge", false, nil, nil)
	local ghosts: { Ghost } = {}
	local count = math.max(2, scaled(DODGE_GHOSTS))
	for i = 1, count do
		local f = (i - 1) / count
		local position = a:Lerp(b, f)
		local part = newPart(e, Enum.PartType.Block, size, CFrame.lookAt(position, position + facing), CYAN, Enum.Material.Neon, 0.55)
		if part == nil then
			break
		end
		table.insert(ghosts, { part = part, delay = f * 0.12 })
	end
	local mid = a:Lerp(b, 0.5)
	local streak = newPart(e, Enum.PartType.Block, Vector3.new(0.25, 0.25, delta.Magnitude), CFrame.lookAt(mid, b), WHITE, Enum.Material.Neon, 0.2)
	e.update = function(self: Effect, t: number, _dt: number): boolean
		local age = t - self.born
		if age >= DODGE_LIFE + 0.12 then
			return false
		end
		for _, ghost in ghosts do
			local u = math.clamp((age - ghost.delay) / DODGE_LIFE, 0, 1)
			ghost.part.Transparency = 0.55 + 0.45 * u
		end
		if streak then
			streak.Transparency = math.clamp(0.2 + age / 0.2, 0, 1)
		end
		return true
	end
end

local function knock(velocity: any)
	if not finiteVector(velocity) then
		return
	end
	local push = velocity :: Vector3
	if push.Magnitude > KNOCK_MAX then
		push = push.Unit * KNOCK_MAX
	end
	local character = player.Character
	if character == nil then
		return
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = rootOf(character)
	if humanoid == nil or root == nil or humanoid.Health <= 0 or root.Anchored then
		return
	end
	-- Seated (bike, dragon saddle), downed or held: a push would throw the seat or break the hold.
	if humanoid.SeatPart ~= nil or character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") then
		return
	end
	if push.Y > 0 then
		humanoid:ChangeState(Enum.HumanoidStateType.Jumping) -- airborne, so walking does not eat the push
	end
	root.AssemblyLinearVelocity += push
end

----------------------------------------------------------------------------------------------------
-- Dispatch

local HANDLERS: { [string]: any } = {
	DomainOpen = domainOpen,
	DomainClose = domainClose,
	Shake = shake,
	Burst = function(centre: any, radius: any)
		if finiteVector(centre) and finite(radius) then
			energyBurst(centre, math.clamp(radius, 1, MAX_RADIUS), WHITE, CYAN, MAGENTA)
		end
	end,
	Slash = slash,
	Cut = cut,
	FreezeShell = freezeShell,
	FreezeEnd = freezeEnd,
	DetonateCharge = detonateCharge,
	DetonateBurst = function(position: any, radius: any)
		if finiteVector(position) and finite(radius) then
			energyBurst(position, math.clamp(radius, 1, MAX_RADIUS), HOT_WHITE, CHARGE_RED, WHITE)
		end
	end,
	Track = track,
	HandShot = handShot,
	HandHit = handHit,
	Punch = punch,
	Dodge = dodge,
	Knock = knock,
	Shield = shield,
}

local function dispatch(kind: any, ...: any)
	if typeof(kind) ~= "string" then
		return
	end
	local handler = HANDLERS[kind]
	if handler == nil then
		return -- unknown kinds are ignored (contract 2.6)
	end
	local ok, err = pcall(handler, ...)
	if not ok then
		warn("[CreatorFx] " .. kind .. " failed: " .. tostring(err))
	end
end

local function step(dt: number)
	local t = os.clock()
	if shakeRemove and t >= shakeUntil then
		stopShake()
	end
	if #effects == 0 then
		return
	end
	for _, e in table.clone(effects) do
		if not e.ended then
			local ok, keep = pcall(e.update, e, t, dt)
			if not ok then
				warn("[CreatorFx] " .. e.kind .. " update failed: " .. tostring(keep))
				endEffect(e, true)
			elseif keep ~= true then
				endEffect(e, false)
			end
		end
	end
end

function CreatorFx.init()
	CreatorClient.ensure()
	getFolder()
	RunService.RenderStepped:Connect(step)
end

function CreatorFx.start()
	Net.event("CreatorFx" :: any).OnClientEvent:Connect(dispatch)
end

return CreatorFx
