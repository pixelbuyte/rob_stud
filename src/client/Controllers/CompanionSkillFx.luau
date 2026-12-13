--!strict
-- [Cinematic] CompanionSkillFx: the client visuals of the companion skills on the battlefield
-- (PortWildlifeSystem). The server sends CompanionSkillFx(kind, a, b, c, d) (Net.event
-- "CompanionSkillFx", see Net.luau); this controller only draws it. The server has already moved, held
-- and hurt whoever the skill hit, so nothing here changes game state and nothing here is trusted.
--
--   CompanionSkillFx.init()     the client folder workspace.CompanionSkillFxClient
--   CompanionSkillFx.start()    connects the remote
--   CompanionSkillFx.parse(kind, a, b, c, d) -> Event?   the argument check (pure; wildlife-smoke tests it)
--
-- Kinds (unknown kinds and bad arguments are ignored; every number is finite-checked and clamped):
--   Rings(eagle, target, travel, hold)   two teal rings fly from the eagle's legs to the target, grow and
--       clamp around its chest; a blue beam links eagle and target while the target is held
--   Release(target)                      the hold visuals (rings, talons, sky column, pin) on that target
--       fade now; Frost / Emp auras keep their own seconds
--   Toss(target, height, seconds)        a dust ring at the feet and a short streak while it flies
--   Carry(eagle, target, seconds)        two warm talon beams from the eagle's legs to the target
--   Slam(centre, radius)                 an expanding shock ring, a flash disc and a dust burst
--   Drop(at, lava)                       lava: an orange splash (droplets, ring, embers); else a dust puff
--   Shake(intensity, seconds)            camera shake ("CompanionShake" cinematic source)
--   Sky(eagle, target, clamp, telegraph)  sky lightning: the leg rings leave at SkyDetachSeconds, clamp at
--       `clamp`, then a blue glow column stands on the target for `telegraph`
--   Bolt(at, height)                     a jagged neon-blue bolt from `height` up, a flash and a crack
--   Howl(wolf, radius) / Scan(wolf, radius)   an expanding ring (periwinkle howl, two cyan sonar rings)
--   Pin(target, seconds)                 a shadow ring at the pinned target's feet
--   Frost(target, seconds)               an icy ring and frost puff on the slowed target
--   Emp(target, seconds)                 a flickering cyan ring and sparks on the EMP'd target
--   Beam(from, to)                       Anubis's gold beam with a cyan core
-- Budget (phone first): at most Fx.MaxEffects at once (the oldest ends first), nothing past
-- Fx.MaxDistance from the camera, Fx.DustCount particles per burst (half on touch devices), one frame
-- loop that only runs while an effect is alive. Reduce Motion (Setting_reduceMotion or the Roblox
-- setting) skips the shake. Every instance is client-made, never queried or collided with, and destroyed
-- when its effect ends (a particle burst's holder when its last particle is gone, about a second later).
-- Textures are engine built-ins already used in this repo.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Client = script.Parent.Parent
local Kit = require(Client.UI.Kit)
local CameraController = require(script.Parent.CameraController)
local Sfx = require(Client.Util.Sfx)

local CompanionSkillFx = {}

local SK = Config.CompanionSkills
local FX = SK.Fx

-- Presentation constants (look only; gameplay tuning lives in Config.CompanionSkills).
local FOLDER_NAME = "CompanionSkillFxClient"
local FADE_SECONDS = 0.25
local MIN_SECONDS = 0.05
local MAX_TRAVEL = 3
local MAX_HOLD = 10
local MAX_SECONDS = 10
local MAX_HEIGHT = 80
local MAX_RADIUS = 60
local MAX_SHAKE = 2
local MAX_SHAKE_SECONDS = 3
local PHONE_SCALE = 0.5
local BEZIER_CIRCLE = 0.5523 -- cubic Bezier handle for a quarter circle (radius units)
local RING_WIDTH = 0.3
local RING_START_RADIUS = 0.6
local RING_SPIN = 2.5 -- radians per second while flying
local RING_PULSE = 0.06 -- radius wobble while clamped
local RING_HEIGHTS = { 0.9, -0.7 } -- studs above the target's root for the two rings
local LEG_SIDE = 0.8 -- studs either side of the eagle's centre
local LEG_DROP = 1.2 -- studs under the eagle's centre
local TALON_WIDTH = 0.22
local TALON_SIDE = 0.7
local TALON_RISE = 1.3
local TALON_COLOR = Color3.fromRGB(255, 226, 170)
local WHITE = Color3.fromRGB(255, 255, 255)
local FOOT_DROP = 2.8 -- the target's feet under its root
local TOSS_RING_RADIUS = 4
local TOSS_TRAIL_LIFE = 0.3
local SHOCK_SECONDS = 0.55
local SHOCK_WIDTH = 1.2
local DISC_HEIGHT = 0.2
local DROP_SECONDS = 0.8
local DROP_RING_RADIUS = 6
local DROPLETS = 6
local DROPLET_SIZE = 0.7
local DROPLET_SPEED = 26
local DROPLET_GRAVITY = 70
local DUST_LIFE = 1.1
local DUST_SPEED = 12
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"
local FIRE_TEXTURE = "rbxasset://textures/particles/fire_main.dds"
-- [Cinematic] sky lightning and the wolves
local MAX_BOLT = 200
local MAX_BEAM = 100
local COLUMN_HEIGHT = 30
local COLUMN_WIDTH = 1.6
local BOLT_SECONDS = 0.35
local BOLT_WIDTH = 1.1
local FLASH_SIZE = 9
local WAVE_SECONDS = 0.8
local WAVE_WIDTH = 0.9
local AURA_RADIUS = 2
local BEAM_SECONDS = 0.5
local BEAM_OUTER = 1.8
local BEAM_INNER = 0.6
local SHADOW_COLOR = Color3.fromRGB(40, 50, 120)

export type Event = {
	kind: string,
	eagle: Model?,
	target: Model?,
	at: Vector3?,
	a: number, -- Rings travel; Toss height; Carry seconds; Slam radius; Shake intensity; Sky clamp; Bolt height;
	-- Howl / Scan radius; Pin / Frost / Emp seconds
	b: number, -- Rings hold; Toss seconds; Shake seconds; Sky telegraph
	to: Vector3?, -- Beam end
	lava: boolean,
}

type Ring = { atts: { Attachment }, beams: { Beam } }
type Effect = {
	kind: string,
	key: Model?, -- the target: Release fades it
	born: number,
	ends: number, -- os.clock() when it starts fading
	instances: { Instance },
	step: (e: Effect, now: number, fade: number) -> boolean, -- fade 0..1 once past `ends`; false = done
}

local player = Players.LocalPlayer
local folder: Folder? = nil
local effects: { Effect } = {}
local loop: RBXScriptConnection? = nil
local shakeAmp, shakeUntil, shakeLength = 0, 0, 0
local shakeRemove: (() -> ())? = nil

----------------------------------------------------------------------------------------------------
-- Argument check (pure)

local function finite(n: any): boolean
	return typeof(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function finiteVector(v: any): boolean
	return typeof(v) == "Vector3" and finite(v.X) and finite(v.Y) and finite(v.Z)
end

local function liveModel(v: any): Model?
	if typeof(v) == "Instance" and v:IsA("Model") and v:IsDescendantOf(workspace) then
		return v
	end
	return nil
end

function CompanionSkillFx.parse(kind: any, a: any, b: any, c: any, d: any): Event?
	if kind == "Rings" then
		local eagle, target = liveModel(a), liveModel(b)
		if eagle and target and eagle ~= target and finite(c) and finite(d) then
			return { kind = kind, eagle = eagle, target = target, at = nil, a = math.clamp(c, MIN_SECONDS, MAX_TRAVEL), b = math.clamp(d, 0, MAX_HOLD), lava = false }
		end
	elseif kind == "Release" then
		-- A target that already left still ends its visuals.
		if typeof(a) == "Instance" and a:IsA("Model") then
			return { kind = kind, eagle = nil, target = a, at = nil, a = 0, b = 0, lava = false }
		end
	elseif kind == "Toss" then
		local target = liveModel(a)
		if target and finite(b) and finite(c) then
			return { kind = kind, eagle = nil, target = target, at = nil, a = math.clamp(b, 0, MAX_HEIGHT), b = math.clamp(c, MIN_SECONDS, MAX_SECONDS), lava = false }
		end
	elseif kind == "Carry" then
		local eagle, target = liveModel(a), liveModel(b)
		if eagle and target and eagle ~= target and finite(c) then
			return { kind = kind, eagle = eagle, target = target, at = nil, a = math.clamp(c, MIN_SECONDS, MAX_SECONDS), b = 0, lava = false }
		end
	elseif kind == "Slam" then
		if finiteVector(a) and finite(b) then
			return { kind = kind, eagle = nil, target = nil, at = a, a = math.clamp(b, 1, MAX_RADIUS), b = 0, lava = false }
		end
	elseif kind == "Drop" then
		if finiteVector(a) and typeof(b) == "boolean" then
			return { kind = kind, eagle = nil, target = nil, at = a, a = 0, b = 0, lava = b }
		end
	elseif kind == "Shake" then
		if finite(a) and finite(b) then
			return { kind = kind, eagle = nil, target = nil, at = nil, a = math.clamp(a, 0, MAX_SHAKE), b = math.clamp(b, 0, MAX_SHAKE_SECONDS), lava = false }
		end
	elseif kind == "Sky" then
		local eagle, target = liveModel(a), liveModel(b)
		if eagle and target and eagle ~= target and finite(c) and finite(d) then
			return { kind = kind, eagle = eagle, target = target, at = nil, a = math.clamp(c, MIN_SECONDS, MAX_TRAVEL), b = math.clamp(d, 0, MAX_HOLD), lava = false }
		end
	elseif kind == "Bolt" then
		if finiteVector(a) and finite(b) then
			return { kind = kind, eagle = nil, target = nil, at = a, a = math.clamp(b, 10, MAX_BOLT), b = 0, lava = false }
		end
	elseif kind == "Howl" or kind == "Scan" then
		local wolf = liveModel(a)
		if wolf and finite(b) then
			return { kind = kind, eagle = nil, target = wolf, at = nil, a = math.clamp(b, 1, MAX_RADIUS), b = 0, lava = false }
		end
	elseif kind == "Pin" or kind == "Frost" or kind == "Emp" then
		local target = liveModel(a)
		if target and finite(b) then
			return { kind = kind, eagle = nil, target = target, at = nil, a = math.clamp(b, MIN_SECONDS, MAX_SECONDS), b = 0, lava = false }
		end
	elseif kind == "Beam" then
		if finiteVector(a) and finiteVector(b) and (b - a).Magnitude <= MAX_BEAM then
			return { kind = kind, eagle = nil, target = nil, at = a, to = b, a = 0, b = 0, lava = false }
		end
	end
	return nil
end

----------------------------------------------------------------------------------------------------
-- Helpers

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

local function quality(): number
	return if Kit.isTouch() then PHONE_SCALE else 1
end

local function scaled(n: number): number
	return math.max(1, math.floor(n * quality() + 0.5))
end

local function getFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = FOLDER_NAME
	created.Parent = workspace
	folder = created
	return created
end

local function rootOf(m: Model): BasePart?
	local r = m:FindFirstChild("HumanoidRootPart")
	if r and r:IsA("BasePart") then
		return r
	end
	local p = m.PrimaryPart
	return p
end

local function near(at: Vector3): boolean
	local camera = workspace.CurrentCamera
	return camera == nil or (camera.CFrame.Position - at).Magnitude <= FX.MaxDistance
end

-- An invisible anchored part at the world origin: attachments on it take world CFrames.
local function newAnchor(e: Effect, at: Vector3?): Part
	local p = Instance.new("Part")
	p.Name = "CompanionSkillFx"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = Vector3.one
	p.CFrame = if at then CFrame.new(at) else CFrame.identity
	p.Parent = getFolder()
	table.insert(e.instances, p)
	return p
end

local function newBeam(anchor: BasePart, a0: Attachment, a1: Attachment, color: Color3, width: number): Beam
	local beam = Instance.new("Beam")
	beam.Attachment0 = a0
	beam.Attachment1 = a1
	beam.FaceCamera = true
	beam.LightEmission = 1
	beam.LightInfluence = 0
	beam.Brightness = 2
	beam.Segments = 10
	beam.Width0 = width
	beam.Width1 = width
	beam.Color = ColorSequence.new(color)
	beam.Transparency = NumberSequence.new(0)
	beam.Parent = anchor
	return beam
end

local function newAttachment(parent: Instance): Attachment
	local a = Instance.new("Attachment")
	a.Parent = parent
	return a
end

local function newRing(anchor: BasePart, color: Color3, width: number): Ring
	local atts: { Attachment } = {}
	local beams: { Beam } = {}
	for _ = 1, 4 do
		local a0 = newAttachment(anchor)
		local a1 = newAttachment(anchor)
		table.insert(atts, a0)
		table.insert(atts, a1)
		table.insert(beams, newBeam(anchor, a0, a1, color, width))
	end
	return { atts = atts, beams = beams }
end

local function perpendicular(v: Vector3): Vector3
	local other = if math.abs(v.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis
	return v:Cross(other).Unit
end

-- A circle of `radius` around `centre` (world space; the anchor sits at the origin) in the plane whose
-- normal is `up`, turned by `spin` radians.
local function setRing(ring: Ring, centre: Vector3, up: Vector3, radius: number, spin: number, transparency: number, width: number)
	local u0 = perpendicular(up)
	local v0 = up:Cross(u0).Unit
	local u = u0 * math.cos(spin) + v0 * math.sin(spin)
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
		beam.Width0 = width
		beam.Width1 = width
	end
end

-- A one-shot particle burst at `at`. Its holder outlives the effect until the last particle is gone
-- (destroying an emitter removes its particles), then destroys itself.
local function burst(e: Effect, at: Vector3, texture: string, color: Color3, count: number, speed: number, rise: number)
	local holder = newAnchor(e, at)
	local index = table.find(e.instances, holder)
	if index then
		table.remove(e.instances, index)
	end
	task.delay(DUST_LIFE + FADE_SECONDS, function()
		holder:Destroy()
	end)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Texture = texture
	emitter.Rate = 0
	emitter.Lifetime = NumberRange.new(DUST_LIFE * 0.5, DUST_LIFE)
	emitter.Speed = NumberRange.new(speed * 0.5, speed)
	emitter.SpreadAngle = Vector2.new(80, 80)
	emitter.EmissionDirection = Enum.NormalId.Top
	emitter.Acceleration = Vector3.new(0, rise, 0)
	emitter.Drag = 2
	emitter.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 3) })
	emitter.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
	emitter.Color = ColorSequence.new(color)
	emitter.LightInfluence = 0.6
	emitter.Parent = holder
	emitter:Emit(scaled(count))
end

-- A flat neon disc on the ground that grows and fades.
local function newDisc(e: Effect, at: Vector3, color: Color3): Part
	local disc = newAnchor(e, nil)
	disc.Shape = Enum.PartType.Cylinder
	disc.Material = Enum.Material.Neon
	disc.Color = color
	disc.CastShadow = false
	disc.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.pi / 2)
	return disc
end

----------------------------------------------------------------------------------------------------
-- Effect list and frame loop

local function finish(e: Effect)
	for _, inst in e.instances do
		inst:Destroy()
	end
	table.clear(e.instances)
end

local function onFrame()
	local now = os.clock()
	for i = #effects, 1, -1 do
		local e = effects[i]
		local fade = if now >= e.ends then (now - e.ends) / FADE_SECONDS else 0
		local ok, alive = pcall(e.step, e, now, math.clamp(fade, 0, 1))
		if not ok or not alive or fade >= 1 then
			finish(e)
			table.remove(effects, i)
		end
	end
	if #effects == 0 and loop then
		loop:Disconnect()
		loop = nil
	end
end

local function add(e: Effect)
	while #effects >= FX.MaxEffects do
		finish(table.remove(effects, 1) :: Effect) -- the oldest ends first
	end
	table.insert(effects, e)
	if loop == nil then
		loop = RunService.RenderStepped:Connect(onFrame)
	end
end

local function newEffect(kind: string, key: Model?, seconds: number, step: (e: Effect, now: number, fade: number) -> boolean): Effect
	local now = os.clock()
	return { kind = kind, key = key, born = now, ends = now + seconds, instances = {}, step = step }
end

-- Release: every hold effect (rings, talons, sky column, pin) on this target starts fading now. The
-- Frost and Emp auras are statuses, not holds: they run for their own seconds whatever hold ends.
local function release(target: Model)
	local now = os.clock()
	for _, e in effects do
		local held = e.kind == "Rings" or e.kind == "Carry" or e.kind == "Sky" or e.kind == "Pin"
		if e.key == target and held and e.ends > now then
			e.ends = now
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Kinds

local function legPoint(eagle: Model, side: number): Vector3
	local pivot = eagle:GetPivot()
	return pivot.Position + pivot.RightVector * (LEG_SIDE * side) - Vector3.yAxis * LEG_DROP
end

local function rings(ev: Event)
	local eagle, target = ev.eagle :: Model, ev.target :: Model
	local targetRoot = rootOf(target)
	if targetRoot == nil or not near(targetRoot.Position) then
		return
	end
	local travel, hold = ev.a, ev.b
	local e = newEffect("Rings", target, travel + hold, function() return true end)
	local anchor = newAnchor(e, nil)
	local pair = { newRing(anchor, FX.RingColor, RING_WIDTH), newRing(anchor, FX.RingColor, RING_WIDTH) }
	local link0, link1 = newAttachment(anchor), newAttachment(anchor)
	local link = newBeam(anchor, link0, link1, FX.BeamColor, FX.BeamWidth)
	link.Enabled = false
	e.step = function(self: Effect, now: number, fade: number): boolean
		local root = rootOf(target)
		if root == nil or not eagle:IsDescendantOf(workspace) or not target:IsDescendantOf(workspace) then
			return false
		end
		local u = math.clamp((now - self.born) / travel, 0, 1)
		local k = easeOut(u)
		for i, ring in pair do
			local side = if i == 1 then -1 else 1
			local start = legPoint(eagle, side)
			local goal = root.Position + Vector3.yAxis * RING_HEIGHTS[i]
			local centre = start:Lerp(goal, k)
			local dir = goal - start
			local up = Vector3.yAxis
			if u < 1 and dir.Magnitude > 0.01 then
				local blend = dir.Unit * (1 - k) + Vector3.yAxis * k
				up = if blend.Magnitude > 0.01 then blend.Unit else Vector3.yAxis
			end
			local radius = RING_START_RADIUS + (FX.RingRadius - RING_START_RADIUS) * k
			if u >= 1 then
				radius = FX.RingRadius * (1 + RING_PULSE * math.sin(now * 8 + i))
			end
			setRing(ring, centre, up, radius, (now - self.born) * RING_SPIN * side, fade, RING_WIDTH)
		end
		link.Enabled = u >= 1
		if u >= 1 then
			local from = (legPoint(eagle, -1) + legPoint(eagle, 1)) / 2
			link0.CFrame = CFrame.new(from)
			link1.CFrame = CFrame.new(root.Position)
			link.Transparency = NumberSequence.new(math.clamp(fade, 0, 1))
		end
		return true
	end
	add(e)
end

local function toss(ev: Event)
	local target = ev.target :: Model
	local root = rootOf(target)
	if root == nil or not near(root.Position) then
		return
	end
	local seconds = ev.b
	local feet = root.Position - Vector3.yAxis * FOOT_DROP
	local e = newEffect("Toss", target, math.max(seconds, SHOCK_SECONDS), function() return true end)
	local anchor = newAnchor(e, nil)
	local ring = newRing(anchor, FX.DustColor, SHOCK_WIDTH)
	burst(e, feet, SMOKE_TEXTURE, FX.DustColor, FX.DustCount, DUST_SPEED, 2)
	-- A short streak on the flying body (client-made attachments on the replicated root).
	local a0 = newAttachment(root)
	a0.Position = Vector3.new(0, 1, 0)
	local a1 = newAttachment(root)
	a1.Position = Vector3.new(0, -1, 0)
	local trail = Instance.new("Trail")
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.Lifetime = TOSS_TRAIL_LIFE
	trail.LightEmission = 1
	trail.Color = ColorSequence.new(FX.RingColor, WHITE)
	trail.Transparency = NumberSequence.new(0.3, 1)
	trail.Parent = root
	table.insert(e.instances, a0)
	table.insert(e.instances, a1)
	table.insert(e.instances, trail)
	e.step = function(self: Effect, now: number, fade: number): boolean
		local u = math.clamp((now - self.born) / SHOCK_SECONDS, 0, 1)
		setRing(ring, feet, Vector3.yAxis, 1 + (TOSS_RING_RADIUS - 1) * easeOut(u), 0, math.max(u, fade), SHOCK_WIDTH * (1 - u * 0.7))
		return true
	end
	add(e)
end

local function carry(ev: Event)
	local eagle, target = ev.eagle :: Model, ev.target :: Model
	local root = rootOf(target)
	if root == nil or not near(root.Position) then
		return
	end
	local e = newEffect("Carry", target, ev.a, function() return true end)
	local anchor = newAnchor(e, nil)
	local talons: { { a0: Attachment, a1: Attachment, beam: Beam } } = {}
	for _ = 1, 2 do
		local a0, a1 = newAttachment(anchor), newAttachment(anchor)
		table.insert(talons, { a0 = a0, a1 = a1, beam = newBeam(anchor, a0, a1, TALON_COLOR, TALON_WIDTH) })
	end
	e.step = function(_self: Effect, _now: number, fade: number): boolean
		local r = rootOf(target)
		if r == nil or not eagle:IsDescendantOf(workspace) or not target:IsDescendantOf(workspace) then
			return false
		end
		for i, talon in talons do
			local side = if i == 1 then -1 else 1
			talon.a0.CFrame = CFrame.new(legPoint(eagle, side))
			talon.a1.CFrame = CFrame.new(r.Position + r.CFrame.RightVector * (TALON_SIDE * side) + Vector3.yAxis * TALON_RISE)
			talon.beam.Transparency = NumberSequence.new(fade)
		end
		return true
	end
	add(e)
end

local function slam(ev: Event)
	local centre = ev.at :: Vector3
	if not near(centre) then
		return
	end
	local radius = ev.a
	local e = newEffect("Slam", nil, SHOCK_SECONDS, function() return true end)
	local anchor = newAnchor(e, nil)
	local ring = newRing(anchor, FX.ShockColor, SHOCK_WIDTH)
	local disc = newDisc(e, centre + Vector3.yAxis * 0.1, FX.ShockColor)
	burst(e, centre, SMOKE_TEXTURE, FX.DustColor, FX.DustCount, DUST_SPEED, 3)
	e.step = function(self: Effect, now: number, fade: number): boolean
		local u = math.clamp((now - self.born) / SHOCK_SECONDS, 0, 1)
		local k = easeOut(u)
		setRing(ring, centre + Vector3.yAxis * 0.3, Vector3.yAxis, 1 + (radius - 1) * k, 0, math.max(u * 0.8, fade), SHOCK_WIDTH * (1 - u * 0.6))
		local d = math.max(radius * 0.6 * k, 0.5)
		disc.Size = Vector3.new(DISC_HEIGHT, d, d)
		disc.Transparency = math.clamp(0.3 + u * 0.7, 0, 1)
		return u < 1 or fade < 1
	end
	add(e)
end

local function drop(ev: Event)
	local at = ev.at :: Vector3
	if not near(at) then
		return
	end
	local color = if ev.lava then FX.LavaColor else FX.DustColor
	local e = newEffect("Drop", nil, DROP_SECONDS, function() return true end)
	local anchor = newAnchor(e, nil)
	local ring = newRing(anchor, color, SHOCK_WIDTH)
	local droplets: { { part: Part, velocity: Vector3 } } = {}
	if ev.lava then
		for i = 1, scaled(DROPLETS) do
			local part = newAnchor(e, at)
			part.Shape = Enum.PartType.Ball
			part.Material = Enum.Material.Neon
			part.Color = FX.LavaColor
			part.Transparency = 0
			part.Size = Vector3.one * DROPLET_SIZE
			local angle = (i / DROPLETS) * math.pi * 2 + math.random() * 0.6
			local velocity = Vector3.new(math.cos(angle), 1.6 + math.random(), math.sin(angle)) * (DROPLET_SPEED * (0.6 + math.random() * 0.4))
			table.insert(droplets, { part = part, velocity = velocity })
		end
		burst(e, at, FIRE_TEXTURE, FX.LavaColor, FX.DustCount, DUST_SPEED, 6)
	else
		burst(e, at, SMOKE_TEXTURE, FX.DustColor, FX.DustCount, DUST_SPEED, 2)
	end
	e.step = function(self: Effect, now: number, fade: number): boolean
		local s = now - self.born
		local u = math.clamp(s / DROP_SECONDS, 0, 1)
		setRing(ring, at + Vector3.yAxis * 0.3, Vector3.yAxis, 1 + (DROP_RING_RADIUS - 1) * easeOut(u), 0, math.max(u, fade), SHOCK_WIDTH)
		for _, bit in droplets do
			local p = at + bit.velocity * s + Vector3.new(0, -0.5 * DROPLET_GRAVITY * s * s, 0)
			bit.part.CFrame = CFrame.new(p)
			bit.part.Transparency = math.max(u, fade)
		end
		return u < 1 or fade < 1
	end
	add(e)
end

local function shakeSource(_dt: number, _camera: Camera): (CFrame?, number)
	local t = os.clock()
	if t >= shakeUntil or shakeAmp <= 0 then
		return nil, 0
	end
	local left = math.clamp((shakeUntil - t) / math.max(shakeLength, MIN_SECONDS), 0, 1)
	local amp = shakeAmp * math.min(1, left * 3)
	local f = t * 18
	local offset = Vector3.new(math.noise(f, 0.37) * amp * 0.6, math.noise(0.71, f) * amp * 0.6, 0)
	local roll = math.noise(f * 0.7, 2.3) * amp * 1.5
	return CFrame.new(offset) * CFrame.Angles(0, 0, math.rad(roll)), 0
end

-- The camera source is removed once the last shake is over (each shake checks at its own end).
local function stopShakeIfDone()
	local remove = shakeRemove
	if remove and os.clock() >= shakeUntil then
		shakeRemove = nil
		shakeAmp = 0
		remove()
	end
end

local function shake(ev: Event)
	if reducedMotion() or ev.a <= 0 or ev.b <= 0 then
		return
	end
	local t = os.clock()
	shakeAmp = if t >= shakeUntil then ev.a else math.max(shakeAmp, ev.a)
	shakeUntil = math.max(shakeUntil, t + ev.b)
	shakeLength = math.max(ev.b, shakeUntil - t)
	if shakeRemove == nil then
		shakeRemove = CameraController.addCinematicSource("CompanionShake", shakeSource)
	end
	task.delay(shakeUntil - t + FADE_SECONDS, stopShakeIfDone)
end

----------------------------------------------------------------------------------------------------
-- [Cinematic] Sky lightning and the wolves

-- Sky: the leg rings wait for "detach", fly to the target and clamp at `clamp`; then a pulsing blue
-- column stands on it until the bolt (telegraph). 2 rings + 1 column beam.
local function sky(ev: Event)
	local eagle, target = ev.eagle :: Model, ev.target :: Model
	local targetRoot = rootOf(target)
	if targetRoot == nil or not near(targetRoot.Position) then
		return
	end
	local clamp, telegraph = ev.a, ev.b
	local detach = math.clamp(SK.SkyDetachSeconds, 0, clamp - MIN_SECONDS)
	local travel = clamp - detach
	local e = newEffect("Sky", target, clamp + telegraph, function() return true end)
	local anchor = newAnchor(e, nil)
	local pair = { newRing(anchor, FX.RingColor, RING_WIDTH), newRing(anchor, FX.RingColor, RING_WIDTH) }
	local c0, c1 = newAttachment(anchor), newAttachment(anchor)
	local column = newBeam(anchor, c0, c1, FX.GlowColor, COLUMN_WIDTH)
	column.Enabled = false
	e.step = function(self: Effect, now: number, fade: number): boolean
		local root = rootOf(target)
		if root == nil or not eagle:IsDescendantOf(workspace) or not target:IsDescendantOf(workspace) then
			return false
		end
		local s = now - self.born
		local u = math.clamp((s - detach) / travel, 0, 1)
		local k = easeOut(u)
		for i, ring in pair do
			local side = if i == 1 then -1 else 1
			local start = legPoint(eagle, side)
			local goal = root.Position + Vector3.yAxis * RING_HEIGHTS[i]
			local centre = start:Lerp(goal, k)
			local radius = if u >= 1
				then FX.RingRadius * (1 + RING_PULSE * math.sin(now * 12 + i))
				else RING_START_RADIUS + (FX.RingRadius - RING_START_RADIUS) * k
			setRing(ring, centre, Vector3.yAxis, radius, s * RING_SPIN * side, fade, RING_WIDTH)
		end
		column.Enabled = u >= 1
		if u >= 1 then
			local glow = 0.35 + 0.25 * math.sin(now * 20)
			c0.CFrame = CFrame.new(root.Position - Vector3.yAxis * FOOT_DROP)
			c1.CFrame = CFrame.new(root.Position + Vector3.yAxis * COLUMN_HEIGHT)
			column.Transparency = NumberSequence.new(math.clamp(math.max(glow, fade), 0, 1))
			local w = COLUMN_WIDTH * (1 + 0.3 * math.sin(now * 14))
			column.Width0, column.Width1 = w, w * 0.4
		end
		return true
	end
	add(e)
end

-- Bolt: BoltSegments jagged beams (half on phones) from the sky to `at`, a white-blue flash ball with a
-- light, a ring on the ground and a crack sound. Gone after BOLT_SECONDS.
local function bolt(ev: Event)
	local at = ev.at :: Vector3
	if not near(at) then
		return
	end
	local height = ev.a
	local e = newEffect("Bolt", nil, BOLT_SECONDS, function() return true end)
	local anchor = newAnchor(e, nil)
	local count = math.max(2, scaled(FX.BoltSegments))
	local points: { Attachment } = {}
	for i = 0, count do
		local u = i / count
		local jitter = if i == 0 or i == count
			then Vector3.zero
			else Vector3.new((math.random() - 0.5) * 2 * FX.BoltJitter, 0, (math.random() - 0.5) * 2 * FX.BoltJitter)
		local a = newAttachment(anchor)
		a.CFrame = CFrame.new(at + Vector3.yAxis * (height * (1 - u)) + jitter)
		table.insert(points, a)
	end
	local beams: { Beam } = {}
	for i = 1, count do
		local beam = newBeam(anchor, points[i], points[i + 1], FX.BoltColor, BOLT_WIDTH)
		beam.Segments = 1
		beam.Brightness = 6
		table.insert(beams, beam)
	end
	local flash = newAnchor(e, at)
	flash.Shape = Enum.PartType.Ball
	flash.Material = Enum.Material.Neon
	flash.Color = WHITE:Lerp(FX.BoltColor, 0.4)
	flash.Transparency = 0.1
	flash.CastShadow = false
	local light = Instance.new("PointLight")
	light.Color = FX.BoltColor
	light.Range = 40
	light.Brightness = 6
	light.Parent = flash
	local ring = newRing(anchor, FX.BoltColor, SHOCK_WIDTH)
	burst(e, at, SMOKE_TEXTURE, FX.GlowColor, FX.DustCount, DUST_SPEED, 3)
	pcall(Sfx.play, "Eliminate", at, 1.6)
	e.step = function(self: Effect, now: number, fade: number): boolean
		local u = math.clamp((now - self.born) / BOLT_SECONDS, 0, 1)
		local flicker = if math.floor(now * 30) % 2 == 0 then 0 else 0.35
		for _, beam in beams do
			beam.Transparency = NumberSequence.new(math.clamp(math.max(u * 0.8 + flicker * (1 - u), fade), 0, 1))
		end
		flash.Size = Vector3.one * (2 + FLASH_SIZE * easeOut(u))
		flash.Transparency = math.clamp(0.1 + u * 0.9, 0, 1)
		light.Brightness = 6 * (1 - u)
		setRing(ring, at + Vector3.yAxis * 0.3, Vector3.yAxis, 1 + 7 * easeOut(u), 0, math.max(u, fade), SHOCK_WIDTH)
		return u < 1 or fade < 1
	end
	add(e)
end

-- Howl / Scan: rings grow from the wolf to the radius (Scan: two, the second a beat later).
local function wave(ev: Event)
	local wolf = ev.target :: Model
	local centre = wolf:GetPivot().Position
	if not near(centre) then
		return
	end
	local scan = ev.kind == "Scan"
	local color = if scan then FX.ScanColor else FX.HowlColor
	local radius = ev.a
	local e = newEffect(ev.kind, nil, WAVE_SECONDS * (if scan then 1.4 else 1), function() return true end)
	local anchor = newAnchor(e, nil)
	local waves = { newRing(anchor, color, WAVE_WIDTH) }
	if scan then
		table.insert(waves, newRing(anchor, color, WAVE_WIDTH * 0.6))
	end
	e.step = function(self: Effect, now: number, fade: number): boolean
		local alive = false
		for i, ring in waves do
			local u = math.clamp((now - self.born - (i - 1) * WAVE_SECONDS * 0.4) / WAVE_SECONDS, 0, 1)
			setRing(ring, centre, Vector3.yAxis, 1 + (radius - 1) * easeOut(u), 0, math.max(u, fade), WAVE_WIDTH * (1 - u * 0.5))
			alive = alive or u < 1
		end
		return alive or fade < 1
	end
	add(e)
end

-- Pin / Frost / Emp: a ring that follows the target while the status lasts (Frost adds a frost puff,
-- Emp flickers). One ring each.
local function aura(ev: Event)
	local target = ev.target :: Model
	local root = rootOf(target)
	if root == nil or not near(root.Position) then
		return
	end
	local color = if ev.kind == "Pin" then SHADOW_COLOR elseif ev.kind == "Frost" then FX.FrostColor else FX.EmpColor
	local e = newEffect(ev.kind, target, ev.a, function() return true end)
	local anchor = newAnchor(e, nil)
	local ring = newRing(anchor, color, RING_WIDTH * 1.5)
	if ev.kind == "Frost" then
		burst(e, root.Position, SMOKE_TEXTURE, FX.FrostColor, FX.DustCount, DUST_SPEED * 0.5, 1)
	elseif ev.kind == "Emp" then
		burst(e, root.Position, FIRE_TEXTURE, FX.EmpColor, FX.DustCount, DUST_SPEED, 0)
	end
	e.step = function(self: Effect, now: number, fade: number): boolean
		local r = rootOf(target)
		if r == nil or not target:IsDescendantOf(workspace) then
			return false
		end
		local height = if ev.kind == "Pin" then -FOOT_DROP + 0.3 else 0.5
		local flicker = if ev.kind == "Emp" and math.floor(now * 12) % 3 == 0 then 0.6 else 0
		local pulse = AURA_RADIUS * (1 + RING_PULSE * 2 * math.sin(now * 6))
		setRing(ring, r.Position + Vector3.yAxis * height, Vector3.yAxis, pulse, (now - self.born) * RING_SPIN, math.max(flicker, fade), RING_WIDTH * 1.5)
		return true
	end
	add(e)
end

-- Beam: a wide gold beam with a cyan core along from -> to, fading over BEAM_SECONDS.
local function beam(ev: Event)
	local from, to = ev.at :: Vector3, ev.to :: Vector3
	if not near(from) then
		return
	end
	local e = newEffect("Beam", nil, BEAM_SECONDS, function() return true end)
	local anchor = newAnchor(e, nil)
	local a0, a1 = newAttachment(anchor), newAttachment(anchor)
	a0.CFrame, a1.CFrame = CFrame.new(from), CFrame.new(to)
	local outer = newBeam(anchor, a0, a1, FX.GoldColor, BEAM_OUTER)
	local inner = newBeam(anchor, a0, a1, FX.ScanColor, BEAM_INNER)
	inner.Brightness = 5
	burst(e, to, FIRE_TEXTURE, FX.GoldColor, FX.DustCount, DUST_SPEED, 0)
	e.step = function(self: Effect, now: number, fade: number): boolean
		local u = math.clamp((now - self.born) / BEAM_SECONDS, 0, 1)
		local t = NumberSequence.new(math.clamp(math.max(u * u, fade), 0, 1))
		outer.Transparency, inner.Transparency = t, t
		outer.Width0, outer.Width1 = BEAM_OUTER * (1 - u * 0.5), BEAM_OUTER * (1 - u * 0.5)
		return u < 1 or fade < 1
	end
	add(e)
end

local HANDLERS: { [string]: (Event) -> () } = {
	Rings = rings,
	Toss = toss,
	Carry = carry,
	Slam = slam,
	Drop = drop,
	Shake = shake,
	Sky = sky,
	Bolt = bolt,
	Howl = wave,
	Scan = wave,
	Pin = aura,
	Frost = aura,
	Emp = aura,
	Beam = beam,
}

local function onEvent(kind: any, a: any, b: any, c: any, d: any)
	local ev = CompanionSkillFx.parse(kind, a, b, c, d)
	if ev == nil then
		return
	end
	if ev.kind == "Release" then
		release(ev.target :: Model)
		return
	end
	local handler = HANDLERS[ev.kind]
	if handler then
		local ok, err = pcall(handler, ev)
		if not ok then
			warn("[Cinematic] companion skill fx failed: " .. tostring(err))
		end
	end
end

function CompanionSkillFx.init()
	getFolder()
end

function CompanionSkillFx.start()
	Net.event("CompanionSkillFx").OnClientEvent:Connect(onEvent)
end

return CompanionSkillFx
