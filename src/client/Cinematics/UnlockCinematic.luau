--!strict
-- UnlockCinematic: the director of the companion unlock cinematics (a Fortnite / FIFA pack style reveal).
-- When the shop sells a companion the client calls UnlockCinematic.play(id, look): a badge drops out of the
-- sky, the "SUPER RARE" banner sweeps in, the creature arrives from the sky and shows off, and a stats card
-- ends it. Hits land on the clips' marked frames (CinematicConfig.Clips through actor:markerTime).
--   Cairn (~24 s): lands from the sky (shock ring, dust, shake at "contact"), roars with a slow push-in,
--     three stand-ins appear 25 studs ahead, it sprints, bites two (contactA / contactB, each knocked out)
--     and horn-tosses the third ("launch"). Aerie (look A) dives in and grabs it ("grab"), a blue-sky
--     carry cutaway, the volcano: Aerie_Throw drops it into the lava ("release", splash, orange flash).
--     Back on the stage Aerie lands perched on Cairn's antlers, hero orbit, stats card.
--   Aerie (~18 s): spiral descent and a screech, then the ring trap at a stand-in (two teal rings leave the
--     RingL / RingR sockets at "detach" and clamp around it at "clamp", a blue beam from the eagle), a ground
--     slam next to a wall ("impact": crack, 5 m shock ring, shake), a look at the camera, stats card.
--   Buoy, Brineback (~12 s): drop in from the sky, their signature clip (Buoy HeadScan, Brineback
--     brineback_stomp with a shock ring), stats card.
--   Frostfang, Anubis (~14 s): drop in, Howl (ring at howl_start), a short Run, Bite (ring at contact),
--     Ability (big ring and shake at release), stats card.
-- Client only and purely cosmetic: everything lives on the client-only stage (CinematicStage, far above
-- every map). Nothing here fires a remote or touches server state, so the stand-ins' cinematic "defeats"
-- never count toward kills, deaths, assists, stats or rewards.
--
-- API
--   UnlockCinematic.play(id, look?)   yields until the cinematic finished or was skipped. One plays at a
--       time; later calls wait their turn (at most TUNING.MaxQueue waiting; an id + look already playing
--       or waiting is dropped). id: "Cairn" | "Aerie" | "Buoy" | "Brineback" | "Frostfang" | "Anubis" (any case, "pet_" allowed);
--       look: one of CinematicConfig.Variants[id], else the first look.
--   UnlockCinematic.isPlaying()       true while a cinematic is on screen or waiting its turn.
--   UnlockCinematic.cancelAll()       skips the one on screen and drops the queue (e.g. a match starts).
-- Skip: the stage's skip button (after CinematicConfig.Stage.SkipAfterSeconds) ends it at any moment, and
-- a watchdog ends it after CinematicConfig.Stage.MaxSeconds. Either way the screen fades to black, every
-- actor, stand-in, effect part, connection and thread is removed, the stage restores the camera, lighting,
-- HUD and touch controls, and the screen fades back.
--
-- Frames: the stage origin (stage.origin) is the ground point where the hero lands; stage-local -Z is
-- "forward" (toward the stand-ins). CreatureActor CFrames are roots (the ground point under the body).
-- Tuning lives in CinematicConfig.Director; the shared ring and beam colours and the 5 m slam radius come
-- from Config.CompanionSkills through CinematicConfig.

local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local CinematicConfig = require(Shared.CinematicConfig)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local V = Vector3.new
local UP = Vector3.yAxis
local TAU = 2 * math.pi
local FORWARD = V(0, 0, -1) -- stage-local: the hero faces -Z, toward its targets
local RIGHT = V(1, 0, 0)
local WHITE = Color3.new(1, 1, 1)
local BLACK = Color3.new(0, 0, 0)
local CANCELLED = "UnlockCinematic.cancelled" -- error value that unwinds a skipped timeline quietly

----------------------------------------------------------------------------------------------------
-- Tuning. Seconds, studs (stage-local offsets: +X right, +Y up, -Z forward), degrees where named.
-- Camera framing is set for CreatureActor's cinematic heights (Cairn 6.5, Aerie 4.5, Buoy 4.4,
-- Brineback 4.0, Frostfang and Anubis 5.5 studs) and stand-ins about 5.5 studs tall.

local TUNING = CinematicConfig.Director -- tuning lives in src/shared/CinematicConfig.luau

----------------------------------------------------------------------------------------------------
-- The contract of the teammates' modules (required lazily, see loadDeps).

type PlayOpts = { loop: boolean?, speed: number? }
type Actor = {
	model: Model,
	height: number?,
	play: (self: Actor, clip: string, opts: PlayOpts?) -> number,
	markerTime: (self: Actor, clip: string, marker: string) -> number?,
	clipLength: ((self: Actor, clip: string) -> number)?,
	moveTo: (self: Actor, cf: CFrame, seconds: number, easing: Enum.EasingStyle?) -> (),
	follow: ((self: Actor, getRoot: (() -> CFrame)?) -> ())?,
	pivot: (self: Actor) -> CFrame,
	socket: (self: Actor, name: string) -> CFrame,
	destroy: (self: Actor) -> (),
}
type StandIn = {
	model: Model,
	height: number?,
	hit: (self: StandIn, dir: Vector3, strength: number) -> (), -- strength: studs of slide (0 = flinch)
	launch: (self: StandIn, velocity: Vector3, spin: Vector3, floorY: number?) -> (),
	stop: (self: StandIn) -> (),
	attach: (self: StandIn, getCFrame: () -> CFrame) -> (), -- the shoulders hang under getCFrame()
	detach: (self: StandIn) -> (),
	knockOut: (self: StandIn) -> (),
	destroy: (self: StandIn) -> (),
	center: ((self: StandIn) -> Vector3)?,
	onLanded: ((self: StandIn, callback: ((at: Vector3) -> ())?) -> ())?,
}
type Stage = {
	root: Model,
	origin: CFrame,
	shot: (self: Stage, from: CFrame, to: CFrame, seconds: number, fov: number?, easing: Enum.EasingStyle?) -> (),
	follow: (self: Stage, getFocus: () -> Vector3, offset: Vector3, seconds: number) -> (),
	shake: (self: Stage, intensity: number, seconds: number) -> (),
	flash: (self: Stage, color: Color3, seconds: number) -> (),
	sky: (self: Stage, mode: string) -> (),
	volcano: (self: Stage) -> Vector3,
	lavaSplash: (self: Stage, at: Vector3) -> (),
	shockRing: (self: Stage, at: Vector3, radius: number, color: Color3) -> (),
	beam: (self: Stage, from: () -> Vector3, to: () -> Vector3, color: Color3, seconds: number) -> (),
	prop: (self: Stage, kind: string, at: CFrame) -> Model,
	crack: (self: Stage, prop: Model, at: Vector3) -> (),
	onSkip: (self: Stage, callback: () -> ()) -> (),
	close: (self: Stage) -> (),
}
type RevealInfo = {
	id: string,
	displayName: string,
	tier: string,
	look: string,
	stats: { { label: string, value: number, max: number } },
	skills: { string },
	accent: Color3,
}
type Reveal = {
	badge: (self: Reveal) -> any,
	banner: (self: Reveal) -> any,
	stats: (self: Reveal) -> any,
	hide: (self: Reveal, seconds: number?) -> (),
	destroy: (self: Reveal) -> (),
}
type ActorModule = { spawn: (id: string, look: string, parent: Instance, at: CFrame, height: number?) -> Actor }
type StandInModule = {
	spawn: (parent: Instance, at: CFrame, look: string) -> StandIn,
	preload: (() -> ())?, -- starts fetching the player look early
	Gravity: number?, -- studs/s^2 of the stand-ins' scripted flights
}
type StageModule = { open: () -> Stage }
type RevealModule = { show: (info: RevealInfo) -> Reveal, infoFor: ((id: string, look: string?) -> RevealInfo)? }
type Deps = { Actor: ActorModule, StandIns: StandInModule, Stage: StageModule, Reveal: RevealModule? }

type Ctx = {
	id: string,
	look: string,
	deps: Deps,
	stage: Stage,
	reveal: Reveal?,
	origin: CFrame,
	accent: Color3,
	reduced: boolean,
	actors: { Actor },
	standIns: { StandIn },
	instances: { Instance },
	connections: { RBXScriptConnection },
	threads: { thread },
	main: thread?,
	watchdog: thread?,
	finished: boolean,
	reason: string,
	done: BindableEvent,
}

local loaded: Deps? = nil
local function loadDeps(): Deps?
	if loaded then
		return loaded
	end
	local ok, result = pcall(function(): Deps
		local folder = script.Parent
		return {
			Actor = (require(folder.CreatureActor) :: any) :: ActorModule,
			StandIns = (require(folder.StandIns) :: any) :: StandInModule,
			Stage = (require(folder.CinematicStage) :: any) :: StageModule,
			Reveal = nil,
		}
	end)
	if not ok then
		warn("[UnlockCinematic] cinematic modules unavailable: " .. tostring(result))
		return nil
	end
	-- The reveal overlay is optional: without it the cinematic still plays.
	local okReveal, reveal = pcall(function(): RevealModule
		return (require(script.Parent.Parent.UI.RarityReveal) :: any) :: RevealModule
	end)
	if okReveal then
		result.Reveal = reveal
	else
		warn("[UnlockCinematic] RarityReveal unavailable: " .. tostring(reveal))
	end
	loaded = result
	return result
end

----------------------------------------------------------------------------------------------------
-- Small helpers

local VARIANTS = (CinematicConfig.Variants :: any) :: { [string]: { string } }
type ClipInfo = { frames: number, loop: boolean, markers: { [string]: number } }
local CLIPS = (CinematicConfig.Clips :: any) :: { [string]: { [string]: ClipInfo } }

local function finite(value: any): boolean
	return typeof(value) == "number" and value == value and math.abs(value) < math.huge
end

local function try(label: string, fn: any, ...: any): any
	if typeof(fn) ~= "function" then
		warn("[UnlockCinematic] missing " .. label)
		return nil
	end
	local ok, result = pcall(fn, ...)
	if not ok then
		warn("[UnlockCinematic] " .. label .. ": " .. tostring(result))
		return nil
	end
	return result
end

local function flat(v: Vector3, fallback: Vector3): Vector3
	local f = V(v.X, 0, v.Z)
	return if f.Magnitude > 1e-3 then f.Unit else fallback
end

local function unitOr(v: Vector3, fallback: Vector3): Vector3
	return if v.Magnitude > 1e-4 then v.Unit else fallback
end

local function aim(from: Vector3, at: Vector3): CFrame
	return CFrame.lookAt(from, at)
end

local function easeOut(k: number): number
	return 1 - (1 - k) * (1 - k)
end

-- Seconds to fall `height` studs starting at `speed` studs/s downward.
local function fallTime(height: number, speed: number, gravity: number): number
	return (-speed + math.sqrt(speed * speed + 2 * gravity * math.max(height, 0))) / gravity
end

local function L(ctx: Ctx, v: Vector3): Vector3
	return ctx.origin:PointToWorldSpace(v)
end

local function D(ctx: Ctx, v: Vector3): Vector3
	return ctx.origin:VectorToWorldSpace(v)
end

local function reducedMotion(): boolean
	local player = Players.LocalPlayer
	if player and player:GetAttribute("Setting_reduceMotion") == true then
		return true
	end
	local ok, value = pcall(function()
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

local function sound(key: string)
	local name = TUNING.Sounds[key]
	if name then
		try("sound " .. key, Sfx.play, name)
	end
end

-- Waits until `seconds` after `start`; a skipped cinematic unwinds here.
local function waitFrom(ctx: Ctx, start: number, seconds: number)
	local left = start + seconds - os.clock()
	if left > 0 then
		task.wait(left)
	end
	if ctx.finished then
		error(CANCELLED, 0)
	end
end

-- Runs fn `seconds` from now unless the cinematic has ended; tracked so a skip cancels it.
local function after(ctx: Ctx, seconds: number, fn: () -> ())
	if ctx.finished then
		return
	end
	local thread = task.delay(math.max(seconds, 0), function()
		if ctx.finished then
			return
		end
		local ok, err = pcall(fn)
		if not ok and not ctx.finished then
			warn("[UnlockCinematic] " .. tostring(err))
		end
	end)
	table.insert(ctx.threads, thread)
end

-- Stage calls go through here so one effect that fails never stops the timeline.
local function fx(ctx: Ctx, method: string, ...: any): any
	local stage: any = ctx.stage
	return try("stage." .. method, stage[method], stage, ...)
end

local function shot(ctx: Ctx, from: CFrame, to: CFrame, seconds: number, fov: number?, easing: Enum.EasingStyle?)
	fx(ctx, "shot", from, to, seconds, fov or TUNING.Fov, easing or Enum.EasingStyle.Sine)
end

-- A tracking shot (world offset from the focus). The stage's follow eases in from wherever the camera
-- is, so the camera first cuts to the follow position: a hard cut, not a swoop across the set.
local function follow(ctx: Ctx, getFocus: () -> Vector3, offset: Vector3, seconds: number)
	local ok, focus = pcall(getFocus)
	if ok and typeof(focus) == "Vector3" then
		local cf = CFrame.lookAt(focus + offset, focus)
		fx(ctx, "shot", cf, cf, 0)
	end
	fx(ctx, "follow", getFocus, offset, seconds)
end

local function shake(ctx: Ctx, intensity: number, seconds: number)
	fx(ctx, "shake", intensity, seconds) -- the stage scales it down under Reduce Motion
end

local function revealCall(ctx: Ctx, method: string, ...: any): any
	local reveal: any = ctx.reveal
	if reveal == nil then
		return nil
	end
	return try("reveal." .. method, reveal[method], reveal, ...)
end

local function dust(ctx: Ctx, at: Vector3)
	local D_ = TUNING.Dust
	local holder = Instance.new("Part")
	holder.Name = "CinematicDust"
	holder.Transparency = 1
	holder.Anchored = true
	holder.CanCollide = false
	holder.CanQuery = false
	holder.CanTouch = false
	holder.CastShadow = false
	holder.Size = Vector3.one
	holder.CFrame = CFrame.new(at)
	local emitter = Instance.new("ParticleEmitter")
	emitter.Enabled = false
	emitter.Texture = D_.Texture
	emitter.Color = ColorSequence.new(D_.Color)
	emitter.Lifetime = NumberRange.new(D_.LifeMin, D_.LifeMax)
	emitter.Speed = NumberRange.new(D_.SpeedMin, D_.SpeedMax)
	emitter.SpreadAngle = Vector2.new(D_.Spread, D_.Spread)
	emitter.Drag = D_.Drag
	emitter.Size = NumberSequence.new(D_.SizeStart, D_.SizeEnd)
	emitter.Transparency = NumberSequence.new(D_.AlphaStart, 1)
	emitter.Rotation = NumberRange.new(0, 360)
	emitter.RotSpeed = NumberRange.new(-D_.Spin, D_.Spin)
	emitter.Parent = holder
	holder.Parent = ctx.stage.root
	table.insert(ctx.instances, holder)
	emitter:Emit(math.max(1, math.round(D_.Count * (if ctx.reduced then TUNING.ReducedDust else 1))))
	Debris:AddItem(holder, D_.Linger)
end

-- A landing or a slam: shock ring, dust and camera shake.
local function impact(ctx: Ctx, at: Vector3, radius: number, color: Color3, intensity: number, seconds: number)
	fx(ctx, "shockRing", at, radius, color)
	dust(ctx, at)
	shake(ctx, intensity, seconds)
end

-- Actors ------------------------------------------------------------------------------------------

local function spawnActor(ctx: Ctx, id: string, look: string, height: number?): Actor
	local park = ctx.origin * CFrame.new(TUNING.ParkOffset)
	local actor = ctx.deps.Actor.spawn(id, look, ctx.stage.root, park, height)
	table.insert(ctx.actors, actor)
	return actor
end

local function place(actor: Actor, root: CFrame)
	actor:moveTo(root, 0) -- seconds <= 0 snaps
end

local function heightOf(actor: Actor): number
	local h = actor.height
	if finite(h) and (h :: number) > 0 then
		return h :: number
	end
	local ok, size = pcall(function()
		return actor.model:GetExtentsSize()
	end)
	return if ok and typeof(size) == "Vector3" then size.Y else 1
end

local function scaleOf(model: Model): number
	local ok, s = pcall(function()
		return model:GetScale()
	end)
	return if ok and finite(s) and s > 0 then s else 1
end

local function socketPos(actor: Actor, name: string): Vector3
	local ok, cf = pcall(actor.socket, actor, name)
	if ok and typeof(cf) == "CFrame" then
		return cf.Position
	end
	return actor:pivot().Position
end

local function configLength(id: string, clip: string): number
	local clips = CLIPS[id]
	local info = clips and clips[clip]
	return if info and info.frames > 0 then info.frames / CinematicConfig.Fps else TUNING.DefaultClipSeconds
end

local function lengthOf(actor: Actor, id: string, clip: string): number
	local get = actor.clipLength
	if get then
		local ok, value = pcall(get, actor, clip)
		if ok and finite(value) and value > 0 then
			return value
		end
	end
	return configLength(id, clip)
end

-- Seconds from the clip start to a marked frame (call right after play so the clip's speed applies).
local function markOf(actor: Actor, id: string, clip: string, marker: string, fallback: number): number
	local ok, value = pcall(actor.markerTime, actor, clip, marker)
	if ok and typeof(value) == "number" and finite(value) and value >= 0 then
		return value
	end
	local clips = CLIPS[id]
	local info = clips and clips[clip]
	local frame = info and info.markers[marker]
	return if frame then frame / CinematicConfig.Fps else fallback
end

-- The actor's root follows getRoot() every frame (CreatureActor.follow, or a per-frame snap).
local function pin(ctx: Ctx, actor: Actor, getRoot: () -> CFrame)
	local followFn = actor.follow
	if followFn then
		followFn(actor, getRoot)
		return
	end
	table.insert(
		ctx.connections,
		RunService.Heartbeat:Connect(function()
			local ok, cf = pcall(getRoot)
			if ok and typeof(cf) == "CFrame" then
				actor:moveTo(cf, 0)
			end
		end)
	)
end

-- Where a perched eagle's root sits: the antler tip, facing the way Cairn faces.
local function perchRoot(cairn: Actor, fallback: Vector3): CFrame
	local tip = socketPos(cairn, "AntlerTip")
	return CFrame.lookAt(tip, tip + flat(cairn:pivot().LookVector, fallback))
end

-- Stand-ins ---------------------------------------------------------------------------------------

local function spawnStandIn(ctx: Ctx, ground: Vector3, toward: Vector3, look: string): StandIn
	local at = CFrame.lookAt(ground, ground + flat(toward - ground, D(ctx, FORWARD)))
	local standIn = ctx.deps.StandIns.spawn(ctx.stage.root, at, look)
	table.insert(ctx.standIns, standIn)
	return standIn
end

local function centerOf(model: Model): Vector3
	local ok, box = pcall(function()
		return (model:GetBoundingBox())
	end)
	if ok and typeof(box) == "CFrame" then
		return box.Position
	end
	return model:GetPivot().Position
end

-- The stand-in's body centre (StandIn:center when it has one, else its bounding box).
local function bodyOf(standIn: StandIn): Vector3
	local get = standIn.center
	if get then
		local ok, value = pcall(get, standIn)
		if ok and typeof(value) == "Vector3" then
			return value
		end
	end
	return centerOf(standIn.model)
end

-- Gravity of the stand-ins' scripted flights (they do not use workspace.Gravity).
local function standInGravity(ctx: Ctx): number
	local g = ctx.deps.StandIns.Gravity
	local value = if finite(g) then g :: number else workspace.Gravity
	return math.max(value, TUNING.MinGravity)
end

local function hit(standIn: StandIn, dir: Vector3, strength: number)
	try("standIn.hit", standIn.hit, standIn, dir, strength)
end

local function knockOut(standIn: StandIn)
	try("standIn.knockOut", standIn.knockOut, standIn)
end

local function launch(standIn: StandIn, velocity: Vector3, spin: Vector3, floorY: number?)
	try("standIn.launch", standIn.launch, standIn, velocity, spin, floorY)
end

local function stopFlight(standIn: StandIn)
	try("standIn.stop", standIn.stop, standIn)
end

-- Camera ------------------------------------------------------------------------------------------

-- The closing hero shot: a slow arc across the front of the subject, in TUNING.Orbit.Segments shots.
local function orbit(ctx: Ctx, center: Vector3, size: number, seconds: number)
	local O = TUNING.Orbit
	local radius = math.clamp(size * O.RadiusPerSize, O.MinRadius, O.MaxRadius)
	local look = center + UP * size * O.LookShare
	local function at(degrees: number): CFrame
		local a = math.rad(degrees)
		local pos = look + D(ctx, V(math.sin(a) * radius, O.Rise, -math.cos(a) * radius))
		return CFrame.lookAt(pos, look)
	end
	local step = seconds / O.Segments
	for i = 0, O.Segments - 1 do
		local start = os.clock()
		local a0 = O.StartAngle + O.Sweep * i / O.Segments
		local a1 = O.StartAngle + O.Sweep * (i + 1) / O.Segments
		shot(ctx, at(a0), at(a1), step, O.Fov, Enum.EasingStyle.Linear)
		waitFrom(ctx, start, step)
	end
end

-- The opening beat every cinematic shares: reveal sky, the badge, then the banner, camera looking up.
local function intro(ctx: Ctx, T: any)
	fx(ctx, "sky", "reveal")
	revealCall(ctx, "badge")
	shot(
		ctx,
		aim(L(ctx, T.IntroCamFrom), L(ctx, T.IntroLookFrom)),
		aim(L(ctx, T.IntroCamTo), L(ctx, T.IntroLookTo)),
		T.IntroSeconds
	)
	after(ctx, T.BannerAt, function()
		revealCall(ctx, "banner")
	end)
end

-- The closing beat: hero orbit with the stats card.
local function outro(ctx: Ctx, center: Vector3, size: number)
	after(ctx, TUNING.Orbit.StatsAt, function()
		revealCall(ctx, "stats")
	end)
	orbit(ctx, center, size, TUNING.Orbit.Seconds)
	-- hold the last frame so a phone player can read the stats card before the fade
	waitFrom(ctx, os.clock(), TUNING.Orbit.HoldAfter)
end

----------------------------------------------------------------------------------------------------
-- Ring trap (Aerie): two segmented neon rings fly from the leg sockets to the target, clamp around it,
-- and burst when the slam lands. Low part count (2 x RingSegments), one Heartbeat connection.

type RingTrap = { clamp: () -> (), burst: () -> () }
type Ring = { parts: { BasePart }, from: Vector3, rise: number, phase: number }

local function ringTrap(ctx: Ctx, eagle: Actor, target: StandIn, travel: number): RingTrap
	local T = TUNING.Aerie
	local holder = Instance.new("Model")
	holder.Name = "CinematicRingTrap"
	local rings: { Ring } = {}
	local all: { BasePart } = {}
	local arc = TAU * T.RingRadius / T.RingSegments * T.RingOverlap
	for index, socketName in { "RingL", "RingR" } do
		local parts: { BasePart } = {}
		for k = 1, T.RingSegments do
			local part = Instance.new("Part")
			part.Name = socketName .. k
			part.Anchored = true
			part.CanCollide = false
			part.CanQuery = false
			part.CanTouch = false
			part.CastShadow = false
			part.Material = Enum.Material.Neon
			part.Color = T.RingColor
			part.Size = V(T.RingThickness, T.RingThickness, arc)
			part.CFrame = CFrame.new(socketPos(eagle, socketName))
			part.Parent = holder
			table.insert(parts, part)
			table.insert(all, part)
		end
		table.insert(rings, {
			parts = parts,
			from = socketPos(eagle, socketName),
			rise = if index == 1 then T.RingTorsoRise else T.RingLegDrop,
			phase = index * math.pi / 2,
		})
	end
	holder.Parent = ctx.stage.root
	table.insert(ctx.instances, holder)

	local started = os.clock()
	local clampedAt: number? = nil
	local burstAt: number? = nil
	local connection: RBXScriptConnection? = nil
	local cframes: { CFrame } = {}
	connection = RunService.Heartbeat:Connect(function()
		local now = os.clock()
		local t = now - started
		local center = bodyOf(target)
		local alpha = 0
		table.clear(cframes)
		for _, ring in rings do
			local goal = center + UP * ring.rise
			local pos: Vector3
			local rot: CFrame
			local scale: number
			if burstAt then
				local k = math.clamp((now - burstAt) / T.RingBurstSeconds, 0, 1)
				pos = goal
				rot = CFrame.Angles(0, t * T.RingIdleSpin + ring.phase, 0)
				scale = T.RingClampScale + k * T.RingBurstGrow
				alpha = k
			elseif clampedAt then
				local k = math.clamp((now - clampedAt) / T.RingClampSeconds, 0, 1)
				pos = goal
				rot = CFrame.Angles(0, t * T.RingIdleSpin + ring.phase, 0)
				scale = 1 + (T.RingClampScale - 1) * k
			else
				local p = math.clamp(t / travel, 0, 1)
				local eased = easeOut(p)
				pos = ring.from:Lerp(goal, eased) + UP * math.sin(math.pi * p) * T.RingArc
				rot = CFrame.Angles(t * T.RingSpin + ring.phase, t * T.RingSpin * T.RingWobble, 0)
				scale = T.RingStartScale + (1 - T.RingStartScale) * eased
			end
			local base = CFrame.new(pos) * rot
			for k, _ in ring.parts do
				local a = TAU * k / #ring.parts
				table.insert(cframes, base * CFrame.Angles(0, a, 0) * CFrame.new(T.RingRadius * scale, 0, 0))
			end
		end
		workspace:BulkMoveTo(all, cframes, Enum.BulkMoveMode.FireCFrameChanged)
		if burstAt then
			for _, part in all do
				part.Transparency = alpha
			end
			if alpha >= 1 then
				if connection then
					connection:Disconnect()
				end
				holder:Destroy()
			end
		end
	end)
	table.insert(ctx.connections, connection :: RBXScriptConnection)
	return {
		clamp = function()
			if clampedAt == nil then
				clampedAt = os.clock()
			end
		end,
		burst = function()
			if burstAt == nil then
				burstAt = os.clock()
			end
		end,
	}
end

----------------------------------------------------------------------------------------------------
-- Timelines

local IDLE = TUNING.IdleClip

local function cairnScript(ctx: Ctx)
	local T = TUNING.Cairn
	local fwd = D(ctx, FORWARD)
	local right = D(ctx, RIGHT)
	local home = L(ctx, Vector3.zero)
	local gravity = standInGravity(ctx)
	local start = os.clock()

	-- 1. Reveal: badge, banner, the camera looks up. The cast is built behind the camera meanwhile.
	intro(ctx, T)
	local cairn = spawnActor(ctx, "Cairn", ctx.look, nil)
	local eagle = spawnActor(ctx, "Aerie", T.EagleLook, T.CarryEagleHeight)
	local percher = spawnActor(ctx, "Aerie", T.EagleLook, heightOf(cairn) * T.PerchShare)
	local marks = {
		home + fwd * T.StandInDistance - right * T.StandInSpread,
		home + fwd * T.StandInDistance + right * T.StandInSpread,
		home + fwd * (T.StandInDistance + T.TossTargetBack),
	}
	local victims: { StandIn } = {}
	for i, mark in marks do
		victims[i] = spawnStandIn(ctx, mark, home, if i == T.PlayerLookIndex then "player" else "dummy")
	end
	waitFrom(ctx, start, T.IntroSeconds)

	-- 2. Cairn drops out of the sky; the hit lands on "contact".
	local beat = os.clock()
	revealCall(ctx, "hide", T.HideSeconds)
	fx(ctx, "sky", "day")
	local landCF = CFrame.lookAt(home, home + fwd)
	place(cairn, landCF + UP * T.SkyHeight)
	local landLen = cairn:play("Cairn_SkyDescend_Land")
	local contact = markOf(cairn, "Cairn", "Cairn_SkyDescend_Land", "contact", landLen * TUNING.MarkerShare)
	cairn:moveTo(landCF, contact, Enum.EasingStyle.Linear)
	local landCam = L(ctx, T.LandCam)
	shot(
		ctx,
		aim(landCam, home + UP * (T.SkyHeight + T.SkyLookExtra)),
		aim(landCam, home + UP * heightOf(cairn) * T.LandLookShare),
		contact,
		nil,
		Enum.EasingStyle.Quad
	)
	after(ctx, contact, function()
		impact(ctx, home, T.LandRing, ctx.accent, T.LandShake, T.LandShakeSeconds)
		fx(ctx, "flash", WHITE, T.LandFlash)
		sound("Land")
	end)
	waitFrom(ctx, beat, landLen)

	-- 3. The roar, with a slow push-in.
	beat = os.clock()
	local roarLen = cairn:play("Cairn_UnlockRoar")
	local head = socketPos(cairn, "Head") + UP * T.RoarLookRise
	shot(ctx, aim(L(ctx, T.RoarCamFrom), head), aim(L(ctx, T.RoarCamTo), head), roarLen, T.RoarFov, Enum.EasingStyle.Sine)
	after(ctx, markOf(cairn, "Cairn", "Cairn_UnlockRoar", "roar", roarLen * TUNING.MarkerShare), function()
		shake(ctx, T.RoarShake, T.RoarShakeSeconds)
		sound("Roar")
	end)
	waitFrom(ctx, beat, roarLen)

	-- 4. Three stand-ins appear ahead (over Cairn's shoulder).
	beat = os.clock()
	cairn:play(IDLE.Cairn, { loop = true })
	for _, mark in marks do
		fx(ctx, "shockRing", mark, T.AppearRing, ctx.accent)
	end
	sound("Appear")
	local crowd = (marks[1] + marks[2] + marks[3]) / 3 + UP * T.CrowdLookHeight
	shot(ctx, aim(L(ctx, T.AppearCamFrom), crowd), aim(L(ctx, T.AppearCamTo), crowd), T.AppearHold)
	waitFrom(ctx, beat, T.AppearHold)

	-- 5. Sprint to them; the paws keep their planted speed (clip speed follows the ground speed).
	beat = os.clock()
	local reach = math.max((socketPos(cairn, "Mouth") - cairn:pivot().Position):Dot(fwd), 0)
	local run = math.max(T.StandInDistance - reach - T.BiteGap, T.MinRun)
	local stopPos = home + fwd * run
	local stopCF = CFrame.lookAt(stopPos, stopPos + fwd)
	local footSpeed = T.SprintFootSpeed * scaleOf(cairn.model)
	local runSeconds = math.clamp(run / footSpeed, T.SprintMin, T.SprintMax)
	cairn:play("Cairn_SprintLoop", { loop = true, speed = (run / runSeconds) / footSpeed })
	cairn:moveTo(stopCF, runSeconds, Enum.EasingStyle.Linear)
	local cairnHeight = heightOf(cairn)
	follow(ctx, function(): Vector3
		return cairn:pivot().Position + UP * cairnHeight * T.FollowLookShare
	end, D(ctx, T.SprintCam), runSeconds)
	sound("Whoosh")
	waitFrom(ctx, beat, runSeconds)

	-- 6. Double bite: stand-in 1 at "contactA", stand-in 2 at "contactB".
	beat = os.clock()
	local biteLen = cairn:play("Cairn_DoubleBite")
	local biteFocus = (marks[1] + marks[2]) * 0.5 + UP * T.BiteLookHeight
	shot(ctx, aim(stopPos + D(ctx, T.BiteCamFrom), biteFocus), aim(stopPos + D(ctx, T.BiteCamTo), biteFocus), biteLen)
	local function bite(victim: StandIn, side: Vector3)
		local away = flat(victim.model:GetPivot().Position - stopPos, fwd)
		hit(victim, unitOr(away + side * T.BiteSideways, away), T.BiteStrength)
		shake(ctx, T.BiteShake, T.BiteShakeSeconds)
		sound("Bite")
		after(ctx, T.KnockDelay, function()
			knockOut(victim)
		end)
	end
	after(ctx, markOf(cairn, "Cairn", "Cairn_DoubleBite", "contactA", biteLen * T.ContactAShare), function()
		bite(victims[1], -right)
	end)
	after(ctx, markOf(cairn, "Cairn", "Cairn_DoubleBite", "contactB", biteLen * T.ContactBShare), function()
		bite(victims[2], right)
	end)
	waitFrom(ctx, beat, biteLen)

	-- 7. Horn toss at "launch"; Aerie dives so its "grab" frame meets the stand-in at the top of the arc.
	beat = os.clock()
	local tossLen = cairn:play("Cairn_HornToss")
	local launchAt = markOf(cairn, "Cairn", "Cairn_HornToss", "launch", tossLen * TUNING.MarkerShare)
	local tossCF = stopCF + fwd * T.TossPush
	cairn:moveTo(tossCF, launchAt, Enum.EasingStyle.Quad)
	local flyer = victims[3]
	local liftOff = bodyOf(flyer) -- StandIns flights move the body centre
	local rise = math.sqrt(2 * gravity * T.TossHeight)
	local apexT = rise / gravity
	local apex = liftOff + fwd * T.TossForward * apexT + UP * T.TossHeight
	local flyerHeight = if finite(flyer.height) and (flyer.height :: number) > 0
		then flyer.height :: number
		else T.StandInHeight
	local shoulders = apex + UP * flyerHeight * T.ShoulderShare -- where the talons take hold
	local tossCam = stopPos + D(ctx, T.TossCam)
	shot(
		ctx,
		aim(tossCam, liftOff + UP * T.TossLookHeight),
		aim(tossCam, apex),
		launchAt + apexT,
		T.TossFov,
		Enum.EasingStyle.Sine
	)
	after(ctx, launchAt, function()
		launch(flyer, fwd * T.TossForward + UP * rise, T.TossSpin)
		shake(ctx, T.TossShake, T.TossShakeSeconds)
		sound("Toss")
	end)
	after(ctx, tossLen, function()
		cairn:play(IDLE.Cairn, { loop = true })
	end)
	local grabAt = markOf(eagle, "Aerie", "Aerie_DiveGrab", "grab", lengthOf(eagle, "Aerie", "Aerie_DiveGrab") * TUNING.MarkerShare)
	local diveDelay = math.max(launchAt + apexT - grabAt, 0)
	local diveFrom = apex + D(ctx, T.DiveFrom)
	local heading = flat(apex - diveFrom, fwd)
	local grabPos = shoulders -- refined once the eagle is posed: its talons, not its root, meet the shoulders
	after(ctx, diveDelay, function()
		local startCF = CFrame.lookAt(diveFrom, diveFrom + heading)
		place(eagle, startCF)
		eagle:play("Aerie_DiveGrab")
		grabPos = shoulders + (startCF.Position - socketPos(eagle, "Talons"))
		eagle:moveTo(CFrame.lookAt(grabPos, grabPos + heading), grabAt, Enum.EasingStyle.Sine)
		sound("Whoosh")
	end)
	local grabTime = diveDelay + grabAt
	after(ctx, grabTime, function()
		stopFlight(flyer)
		try("standIn.attach", flyer.attach, flyer, function(): CFrame
			return eagle:socket("Talons")
		end)
		fx(ctx, "flash", WHITE, T.GrabFlash)
		sound("Bite")
		eagle:play("Aerie_CarryLoop", { loop = true })
		local out = grabPos + D(ctx, T.CarryRise)
		eagle:moveTo(CFrame.lookAt(out, out + flat(out - grabPos, heading)), T.CarryOutSeconds, Enum.EasingStyle.Sine)
	end)
	waitFrom(ctx, beat, math.max(grabTime + T.CarryOutSeconds * T.CarryCutShare, tossLen))

	-- 8. Blue-sky cutaway: the carry, high above everything, with a tracking shot.
	beat = os.clock()
	fx(ctx, "sky", "blueCutaway")
	local from = L(ctx, V(0, T.CutHeight, 0))
	local to = from + fwd * T.CarrySpeed * T.CarrySeconds
	place(eagle, CFrame.lookAt(from, to))
	eagle:play("Aerie_CarryLoop", { loop = true })
	eagle:moveTo(CFrame.lookAt(to, to + fwd), T.CarrySeconds, Enum.EasingStyle.Linear)
	follow(ctx, function(): Vector3
		return eagle:pivot().Position
	end, D(ctx, T.CutCamOffset), T.CarrySeconds)
	sound("Whoosh")
	waitFrom(ctx, beat, T.CarrySeconds)

	-- 9. The volcano: Aerie_Throw, the stand-in is let go at "release" and falls into the lava.
	beat = os.clock()
	fx(ctx, "sky", "volcano")
	local lavaAt = fx(ctx, "volcano")
	local lava: Vector3 = if typeof(lavaAt) == "Vector3" then lavaAt else L(ctx, T.VolcanoFallback)
	local over = lava + UP * T.DropHeight
	local throwFrom = over + D(ctx, T.ThrowFrom)
	local dir = flat(over - throwFrom, fwd)
	place(eagle, CFrame.lookAt(throwFrom, throwFrom + dir))
	local throwLen = eagle:play("Aerie_Throw")
	local releaseAt = markOf(eagle, "Aerie", "Aerie_Throw", "release", throwLen * TUNING.MarkerShare)
	eagle:moveTo(CFrame.lookAt(over, over + dir), releaseAt, Enum.EasingStyle.Sine)
	local fallGuess = fallTime(T.DropHeight, T.DropSpeed, gravity)
	local splashed = false
	local function splash(at: Vector3)
		if splashed then
			return
		end
		splashed = true
		fx(ctx, "lavaSplash", V(at.X, lava.Y, at.Z))
		fx(ctx, "flash", T.LavaFlashColor, T.LavaFlash)
		shake(ctx, T.LavaShake, T.LavaShakeSeconds)
		sound("Splash")
	end
	shot(
		ctx,
		aim(lava + D(ctx, T.VolcanoCamFrom), over),
		aim(lava + D(ctx, T.VolcanoCamTo), lava + UP * T.LavaLookHeight),
		releaseAt + fallGuess + T.LavaHold,
		T.VolcanoFov,
		Enum.EasingStyle.Sine
	)
	after(ctx, releaseAt, function()
		-- Let go: a ballistic drop that lands exactly on the lava surface (floorY), then lies flat and fades.
		local onLanded = flyer.onLanded
		if onLanded then
			try("standIn.onLanded", onLanded, flyer, function(at: Vector3)
				if not ctx.finished then
					splash(at)
				end
			end)
		end
		launch(flyer, dir * T.DropDrift - UP * T.DropSpeed, T.DropSpin, lava.Y)
		knockOut(flyer) -- while airborne this only marks it: it goes down once it lands
		sound("Whoosh")
		eagle:play("aerie_flight_loop", { loop = true })
		local away = over + D(ctx, T.FlyAway)
		eagle:moveTo(CFrame.lookAt(away, away + flat(away - over, dir)), T.FlyAwaySeconds, Enum.EasingStyle.Sine)
		-- Failsafe for a stand-in without onLanded: splash when the fall should be over.
		local height = bodyOf(flyer).Y - lava.Y
		after(ctx, fallTime(height, T.DropSpeed, gravity) + T.SplashFailsafe, function()
			splash(bodyOf(flyer))
		end)
	end)
	waitFrom(ctx, beat, releaseAt + fallGuess + T.LavaHold)

	-- 10. Back on the stage: the eagle lands perched on Cairn's antlers (Aerie_PerchLand, "touch").
	beat = os.clock()
	fx(ctx, "sky", "day")
	place(eagle, ctx.origin * CFrame.new(TUNING.ParkOffset))
	place(cairn, tossCF)
	cairn:play(IDLE.Cairn, { loop = true })
	local perchLen = percher:play("Aerie_PerchLand")
	local touchAt = math.max(markOf(percher, "Aerie", "Aerie_PerchLand", "touch", perchLen * TUNING.MarkerShare), 1e-3)
	local landStart = os.clock()
	pin(ctx, percher, function(): CFrame
		local k = math.clamp((os.clock() - landStart) / touchAt, 0, 1)
		return perchRoot(cairn, fwd) * CFrame.new(T.PerchFrom * (1 - easeOut(k)))
	end)
	local tip = socketPos(cairn, "AntlerTip") + UP * T.PerchLookRise
	shot(
		ctx,
		aim(tossCF.Position + D(ctx, T.PerchCamFrom), tip),
		aim(tossCF.Position + D(ctx, T.PerchCamTo), tip),
		perchLen + T.PerchHold,
		T.PerchFov
	)
	after(ctx, touchAt, function()
		sound("Appear")
	end)
	after(ctx, perchLen, function()
		percher:play(IDLE.Aerie, { loop = true })
	end)
	waitFrom(ctx, beat, perchLen + T.PerchHold)

	-- 11. Hero orbit and the stats card.
	outro(ctx, tossCF.Position, cairnHeight + heightOf(percher))
end

local function aerieScript(ctx: Ctx)
	local T = TUNING.Aerie
	local fwd = D(ctx, FORWARD)
	local home = L(ctx, Vector3.zero)
	local start = os.clock()

	-- 1. Reveal; the eagle, its target and the wall are built behind the camera meanwhile.
	intro(ctx, T)
	local eagle = spawnActor(ctx, "Aerie", ctx.look, nil)
	local mark = home + fwd * T.TargetDistance
	local target = spawnStandIn(ctx, mark, home, T.TargetLook)
	local slamPos = L(ctx, T.SlamPoint)
	local wallPos = L(ctx, T.WallPos)
	local wallAt = fx(ctx, "prop", "wall", CFrame.lookAt(wallPos, V(slamPos.X, wallPos.Y, slamPos.Z)))
	local wall: Model? = if typeof(wallAt) == "Instance" and wallAt:IsA("Model") then wallAt else nil
	if wall then
		table.insert(ctx.instances, wall)
	end
	waitFrom(ctx, start, T.IntroSeconds)

	-- 2. Spiral descent onto the stage (Aerie_SkyDescend), then a screech.
	local beat = os.clock()
	revealCall(ctx, "hide", T.HideSeconds)
	fx(ctx, "sky", "day")
	local eagleHeight = heightOf(eagle)
	local landCF = CFrame.lookAt(home, home + fwd)
	local descLen = eagle:play("Aerie_SkyDescend")
	local touchAt = markOf(eagle, "Aerie", "Aerie_SkyDescend", "contact", descLen * T.TouchShare)
	local function spiral(k: number): Vector3
		local angle = k * T.SpiralTurns * TAU
		local radius = T.SpiralRadius * (1 - k)
		return home + D(ctx, V(math.sin(angle) * radius, T.SkyHeight * (1 - k), math.cos(angle) * radius))
	end
	local first = spiral(0)
	place(eagle, CFrame.lookAt(first, first + flat(spiral(1 / T.SpiralSegments) - first, fwd)))
	local spiralCam = L(ctx, T.SpiralCam)
	shot(
		ctx,
		aim(spiralCam, first + UP * T.SpiralLookRise),
		aim(spiralCam, home + UP * eagleHeight * T.LandLookShare),
		touchAt,
		T.SpiralFov,
		Enum.EasingStyle.Sine
	)
	local segment = touchAt / T.SpiralSegments
	for i = 1, T.SpiralSegments do
		local s = os.clock()
		local p = spiral(i / T.SpiralSegments)
		local cf = if i < T.SpiralSegments
			then CFrame.lookAt(p, p + flat(spiral((i + 1) / T.SpiralSegments) - p, fwd))
			else landCF
		eagle:moveTo(cf, segment, Enum.EasingStyle.Linear)
		waitFrom(ctx, s, segment)
	end
	impact(ctx, home, T.LandRing, ctx.accent, T.LandShake, T.LandShakeSeconds)
	sound("Land")
	waitFrom(ctx, beat, descLen)

	beat = os.clock()
	local screechLen = eagle:play(T.ScreechClip)
	local head = socketPos(eagle, "Head")
	shot(ctx, aim(L(ctx, T.ScreechCamFrom), head), aim(L(ctx, T.ScreechCamTo), head), screechLen, T.ScreechFov, Enum.EasingStyle.Sine)
	shake(ctx, T.ScreechShake, T.ScreechShakeSeconds)
	sound("Screech")
	waitFrom(ctx, beat, screechLen)

	-- 3. Ring trap: the rings leave the leg sockets at "detach" and clamp at "clamp"; a blue beam holds.
	beat = os.clock()
	eagle:play(IDLE.Aerie, { loop = true })
	fx(ctx, "shockRing", mark, T.AppearRing, ctx.accent)
	sound("Appear")
	local targetLook = mark + UP * T.RingLookHeight
	local ringGuess = lengthOf(eagle, "Aerie", "Aerie_RingLaunch")
	shot(
		ctx,
		aim(L(ctx, T.RingCamFrom), targetLook),
		aim(L(ctx, T.RingCamTo), targetLook),
		T.AppearHold + ringGuess + T.TrapHold
	)
	waitFrom(ctx, beat, T.AppearHold)

	beat = os.clock()
	local ringLen = eagle:play("Aerie_RingLaunch")
	local detachAt = markOf(eagle, "Aerie", "Aerie_RingLaunch", "detach", ringLen * T.DetachShare)
	local clampAt = math.max(markOf(eagle, "Aerie", "Aerie_RingLaunch", "clamp", ringLen * T.ClampShare), detachAt + T.MinRingTravel)
	local slamGuess = lengthOf(eagle, "Aerie", "Aerie_GroundSlam")
	local impactGuess = markOf(eagle, "Aerie", "Aerie_GroundSlam", "impact", slamGuess * TUNING.MarkerShare)
	local trap: RingTrap? = nil
	local function targetCenter(): Vector3
		return bodyOf(target)
	end
	after(ctx, detachAt, function()
		trap = ringTrap(ctx, eagle, target, clampAt - detachAt)
		sound("Ring")
	end)
	after(ctx, clampAt, function()
		if trap then
			trap.clamp()
		end
		local hold = (ringLen - clampAt) + T.TrapHold + impactGuess
		fx(ctx, "beam", function(): Vector3
			return socketPos(eagle, "Talons")
		end, targetCenter, T.BeamColor, hold)
		hit(target, flat(targetCenter() - eagle:pivot().Position, fwd), T.ClampHit)
		fx(ctx, "flash", T.BeamColor, T.ClampFlash)
		shake(ctx, T.ClampShake, T.ClampShakeSeconds)
		sound("Ring")
	end)
	after(ctx, ringLen, function()
		eagle:play(IDLE.Aerie, { loop = true })
	end)
	waitFrom(ctx, beat, ringLen + T.TrapHold)

	-- 4. Ground slam next to the wall: up, then down; at "impact" the wall cracks and a 5 m ring goes out.
	beat = os.clock()
	local slamCF = CFrame.lookAt(slamPos, slamPos + fwd)
	local slamLen = eagle:play("Aerie_GroundSlam")
	local impactAt = math.max(markOf(eagle, "Aerie", "Aerie_GroundSlam", "impact", slamLen * TUNING.MarkerShare), 1e-3)
	local riseFor = impactAt * T.RiseShare
	eagle:moveTo(slamCF + UP * T.SlamRise, riseFor, Enum.EasingStyle.Quad)
	after(ctx, riseFor, function()
		eagle:moveTo(slamCF, impactAt - riseFor, Enum.EasingStyle.Linear)
	end)
	local slamLook = L(ctx, T.SlamLook)
	shot(ctx, aim(L(ctx, T.SlamCamFrom), slamLook), aim(L(ctx, T.SlamCamTo), slamLook), slamLen + T.AfterSlamHold, T.SlamFov)
	after(ctx, impactAt, function()
		if wall then
			local center = centerOf(wall)
			local size = wall:GetExtentsSize()
			local face = center + flat(slamPos - center, -fwd) * math.min(size.X, size.Z) * 0.5
			fx(ctx, "crack", wall, face)
		end
		impact(ctx, slamPos, T.SlamRadius, T.SlamColor, T.SlamShake, T.SlamShakeSeconds)
		fx(ctx, "flash", WHITE, T.SlamFlash)
		sound("Slam")
		if trap then
			trap.burst()
		end
		hit(target, flat(targetCenter() - slamPos, fwd), T.SlamKnock)
		after(ctx, T.KnockDelay, function()
			knockOut(target)
		end)
	end)
	after(ctx, slamLen, function()
		eagle:play(IDLE.Aerie, { loop = true })
	end)
	waitFrom(ctx, beat, slamLen + T.AfterSlamHold)

	-- 5. A look at the camera, then the hero orbit and the stats card.
	beat = os.clock()
	local lookLen = eagle:play("Aerie_LookAt")
	local face = socketPos(eagle, "Head")
	shot(ctx, aim(slamPos + D(ctx, T.LookCamFrom), face), aim(slamPos + D(ctx, T.LookCamTo), face), lookLen, T.LookFov)
	after(ctx, lookLen, function()
		eagle:play(IDLE.Aerie, { loop = true })
	end)
	waitFrom(ctx, beat, lookLen)
	outro(ctx, slamPos, eagleHeight)
end

-- Buoy and Brineback: drop in, signature clip, stats.
local function dropScript(ctx: Ctx)
	local T = TUNING.Drop
	local id = ctx.id
	local fwd = D(ctx, FORWARD)
	local home = L(ctx, Vector3.zero)
	local start = os.clock()
	local idle = IDLE[id] or "Idle"

	intro(ctx, T)
	local hero = spawnActor(ctx, id, ctx.look, nil)
	waitFrom(ctx, start, T.IntroSeconds)

	local beat = os.clock()
	revealCall(ctx, "hide", T.HideSeconds)
	fx(ctx, "sky", "day")
	local landCF = CFrame.lookAt(home, home + fwd)
	place(hero, landCF + UP * T.SkyHeight)
	hero:play(idle, { loop = true })
	hero:moveTo(landCF, T.DropSeconds, Enum.EasingStyle.Linear)
	local heroHeight = heightOf(hero)
	local landCam = L(ctx, T.LandCam)
	shot(
		ctx,
		aim(landCam, home + UP * T.SkyHeight),
		aim(landCam, home + UP * heroHeight * T.LandLookShare),
		T.DropSeconds,
		nil,
		Enum.EasingStyle.Quad
	)
	after(ctx, T.DropSeconds, function()
		impact(ctx, home, T.LandRing, ctx.accent, T.LandShake, T.LandShakeSeconds)
		sound("Land")
	end)
	waitFrom(ctx, beat, T.DropSeconds + T.Settle)

	beat = os.clock()
	local action = T.Action[id]
	if action then
		local actionLen = math.min(hero:play(action), T.ActionMax)
		local head = socketPos(hero, "Head")
		shot(ctx, aim(L(ctx, T.ActionCamFrom), head), aim(L(ctx, T.ActionCamTo), head), actionLen, T.ActionFov, Enum.EasingStyle.Sine)
		if T.Stomps[id] then
			after(ctx, actionLen * T.StompAt, function()
				impact(ctx, home, T.StompRing, ctx.accent, T.StompShake, T.StompShakeSeconds)
				sound("Slam")
			end)
		end
		after(ctx, actionLen, function()
			hero:play(idle, { loop = true })
		end)
		waitFrom(ctx, beat, actionLen)
	end
	outro(ctx, home, heroHeight)
end

-- [Cinematic] Frostfang / Anubis: drop in, Howl (ring at howl_start), a short Run toward the camera side,
-- Bite (hit ring at contact), Ability (big accent ring and shake at release), stats card.
local function wolfScript(ctx: Ctx)
	local T = TUNING.Wolf
	local id = ctx.id
	local fwd = D(ctx, FORWARD)
	local home = L(ctx, Vector3.zero)
	local start = os.clock()
	local idle = IDLE[id] or "Idle"

	intro(ctx, T)
	local hero = spawnActor(ctx, id, ctx.look, nil)
	waitFrom(ctx, start, T.IntroSeconds)

	local beat = os.clock()
	revealCall(ctx, "hide", T.HideSeconds)
	fx(ctx, "sky", "day")
	local landCF = CFrame.lookAt(home, home + fwd)
	place(hero, landCF + UP * T.SkyHeight)
	hero:play(idle, { loop = true })
	hero:moveTo(landCF, T.DropSeconds, Enum.EasingStyle.Linear)
	local heroHeight = heightOf(hero)
	local landCam = L(ctx, T.LandCam)
	shot(
		ctx,
		aim(landCam, home + UP * T.SkyHeight),
		aim(landCam, home + UP * heroHeight * T.LandLookShare),
		T.DropSeconds,
		nil,
		Enum.EasingStyle.Quad
	)
	after(ctx, T.DropSeconds, function()
		impact(ctx, home, T.LandRing, ctx.accent, T.LandShake, T.LandShakeSeconds)
		sound("Land")
	end)
	waitFrom(ctx, beat, T.DropSeconds + T.Settle)

	-- Howl: push in on the head; the ring goes out on the first howl frame.
	beat = os.clock()
	local howlLen = math.min(hero:play("Howl"), T.ActionMax)
	local head = socketPos(hero, "Head")
	shot(ctx, aim(L(ctx, T.HowlCamFrom), head), aim(L(ctx, T.HowlCamTo), head), howlLen, T.HowlFov, Enum.EasingStyle.Sine)
	after(ctx, math.min(markOf(hero, id, "Howl", "howl_start", howlLen * 0.3), howlLen), function()
		fx(ctx, "shockRing", home, T.HowlRing, ctx.accent)
		sound("Roar")
	end)
	waitFrom(ctx, beat, howlLen)

	-- Run a few strides forward, the camera tracking from the side.
	beat = os.clock()
	local runLen = lengthOf(hero, id, "Run") * T.RunLoops
	local runTo = CFrame.lookAt(home + fwd * T.RunDistance, home + fwd * (T.RunDistance + 1))
	hero:play("Run", { loop = true })
	hero:moveTo(runTo, runLen, Enum.EasingStyle.Linear)
	shot(ctx, aim(L(ctx, T.RunCam), home), aim(L(ctx, T.RunCam), runTo.Position), runLen, nil, Enum.EasingStyle.Linear)
	waitFrom(ctx, beat, runLen)

	-- Bite: a hit ring in front of the jaws on the contact frame.
	beat = os.clock()
	local biteLen = math.min(hero:play("Bite"), T.ActionMax)
	local mouth = socketPos(hero, "Mouth")
	shot(ctx, aim(L(ctx, T.BiteCamFrom), mouth), aim(L(ctx, T.BiteCamTo), mouth), biteLen, nil, Enum.EasingStyle.Sine)
	after(ctx, math.min(markOf(hero, id, "Bite", "contact", biteLen * 0.5), biteLen), function()
		impact(ctx, runTo.Position + fwd * 2, T.BiteRing, ctx.accent, T.BiteShake, T.BiteShakeSeconds)
		sound("Bite")
	end)
	waitFrom(ctx, beat, biteLen)

	-- Ability: the signature skill (Frostfang's frost pounce, Anubis's judgment beam) on the release frame.
	beat = os.clock()
	local abilityLen = math.min(hero:play("Ability"), T.ActionMax)
	shot(ctx, aim(L(ctx, T.AbilityCamFrom), runTo.Position), aim(L(ctx, T.AbilityCamTo), runTo.Position), abilityLen, T.AbilityFov, Enum.EasingStyle.Sine)
	after(ctx, math.min(markOf(hero, id, "Ability", "release", abilityLen * 0.5), abilityLen), function()
		impact(ctx, runTo.Position, T.AbilityRing, ctx.accent, T.AbilityShake, T.AbilityShakeSeconds)
		sound("Slam")
	end)
	after(ctx, abilityLen, function()
		hero:play(idle, { loop = true })
	end)
	waitFrom(ctx, beat, abilityLen)
	outro(ctx, runTo.Position, heroHeight)
end

local SCRIPTS: { [string]: (Ctx) -> () } = {
	Cairn = cairnScript,
	Aerie = aerieScript,
	Buoy = dropScript,
	Brineback = dropScript,
	Frostfang = wolfScript,
	Anubis = wolfScript,
}

----------------------------------------------------------------------------------------------------
-- Running one cinematic

local function companionId(id: any): string?
	if typeof(id) ~= "string" or #id > 64 then
		return nil
	end
	local wanted = string.lower((string.gsub(id, "^pet_", "")))
	for known in SCRIPTS do
		if string.lower(known) == wanted then
			return known
		end
	end
	return nil
end

local function lookFor(id: string, look: any): string
	local looks = VARIANTS[id] or { "A" }
	if typeof(look) == "string" then
		local wanted = string.upper(look)
		for _, candidate in looks do
			if candidate == wanted then
				return candidate
			end
		end
	end
	return looks[1] or "A"
end

-- The stats card: the shop's own numbers (RarityReveal.infoFor) plus the skills this cinematic shows.
local function revealInfo(module: RevealModule, id: string, look: string): RevealInfo
	local info: RevealInfo
	local infoFor = module.infoFor
	local made = if infoFor then try("RarityReveal.infoFor", infoFor, id, look) else nil
	if typeof(made) == "table" then
		info = made
	else
		info = {
			id = id,
			displayName = id,
			tier = ((CinematicConfig.RevealTier :: any) :: { [string]: string })[id] or "SUPER RARE",
			look = look,
			stats = {},
			skills = {},
			accent = WHITE,
		}
	end
	local skills: { string } = {}
	local seen: { [string]: boolean } = {}
	local function add(name: string)
		local key = string.upper(name)
		if not seen[key] then
			seen[key] = true
			table.insert(skills, name)
		end
	end
	for _, name in TUNING.ShowcaseSkills[id] or {} do
		add(name)
	end
	for _, name in info.skills or {} do
		if typeof(name) == "string" then
			add(name)
		end
	end
	info.skills = skills
	return info
end

local current: Ctx? = nil -- the cinematic on screen

local function finish(ctx: Ctx, reason: string)
	if ctx.finished then
		return
	end
	ctx.finished = true
	ctx.reason = reason
	local running = coroutine.running()
	local function stop(thread: thread?)
		if thread and thread ~= running and coroutine.status(thread) == "suspended" then
			pcall(task.cancel, thread)
		end
	end
	stop(ctx.main)
	stop(ctx.watchdog)
	for _, thread in ctx.threads do
		stop(thread)
	end
	table.clear(ctx.threads)
	ctx.done:Fire()
end

local function makeCover(): (ScreenGui?, Frame?)
	local player = Players.LocalPlayer
	local playerGui = player and player:FindFirstChildOfClass("PlayerGui")
	if not playerGui then
		return nil, nil
	end
	local screen = Instance.new("ScreenGui")
	screen.Name = "UnlockCinematicFade"
	screen.ResetOnSpawn = false
	screen.IgnoreGuiInset = true
	screen.ScreenInsets = Enum.ScreenInsets.None
	screen.DisplayOrder = TUNING.CoverDisplayOrder
	screen:SetAttribute("CinematicOverlay", true)
	local frame = Instance.new("Frame")
	frame.Name = "Black"
	frame.Size = UDim2.fromScale(1, 1)
	frame.BackgroundColor3 = BLACK
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Active = false
	frame.Parent = screen
	screen.Parent = playerGui
	return screen, frame
end

-- Fade to black, remove everything, close the stage, fade back.
local function cleanup(ctx: Ctx)
	local screen, frame = makeCover()
	if frame then
		local seconds = if ctx.reason == "done" then TUNING.FadeSeconds else TUNING.SkipFadeSeconds
		TweenService:Create(frame, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0,
		}):Play()
		task.wait(seconds)
	end
	for _, connection in ctx.connections do
		connection:Disconnect()
	end
	table.clear(ctx.connections)
	local reveal: any = ctx.reveal
	ctx.reveal = nil
	if reveal then
		try("reveal.destroy", reveal.destroy, reveal)
	end
	for _, standIn in ctx.standIns do
		try("standIn.destroy", standIn.destroy, standIn)
	end
	table.clear(ctx.standIns)
	for _, actor in ctx.actors do
		try("actor.destroy", actor.destroy, actor)
	end
	table.clear(ctx.actors)
	for _, instance in ctx.instances do
		instance:Destroy()
	end
	table.clear(ctx.instances)
	try("stage.close", ctx.stage.close, ctx.stage)
	ctx.done:Destroy()
	if screen and frame then
		local back = TweenService:Create(frame, TweenInfo.new(TUNING.UnfadeSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
			BackgroundTransparency = 1,
		})
		back.Completed:Once(function()
			screen:Destroy()
		end)
		back:Play()
		Debris:AddItem(screen, TUNING.UnfadeSeconds + TUNING.CoverLinger)
	end
end

local function run(id: string, look: string)
	local deps = loadDeps()
	if not deps then
		return
	end
	local preload = deps.StandIns.preload
	if preload then
		try("StandIns.preload", preload) -- the player look is fetched while the stage opens
	end
	local okStage, opened = pcall(deps.Stage.open)
	if not okStage or typeof(opened) ~= "table" then
		warn("[UnlockCinematic] stage did not open: " .. tostring(opened))
		return
	end
	local stage: Stage = opened
	local origin: any = stage.origin
	local ctx: Ctx = {
		id = id,
		look = look,
		deps = deps,
		stage = stage,
		reveal = nil,
		origin = if typeof(origin) == "CFrame" then origin else CFrame.new(CinematicConfig.Stage.Origin),
		accent = WHITE,
		reduced = reducedMotion(),
		actors = {},
		standIns = {},
		instances = {},
		connections = {},
		threads = {},
		main = nil,
		watchdog = nil,
		finished = false,
		reason = "done",
		done = Instance.new("BindableEvent"),
	}
	current = ctx
	-- Once the stage is open it is always closed again: a failure here still ends in cleanup().
	local okSetup, setupErr = pcall(function()
		local revealModule = deps.Reveal
		if revealModule then
			local info = revealInfo(revealModule, id, look)
			ctx.accent = if typeof(info.accent) == "Color3" then info.accent else WHITE
			local reveal = try("RarityReveal.show", revealModule.show, info)
			if typeof(reveal) == "table" then
				ctx.reveal = reveal
			end
		end
		fx(ctx, "onSkip", function()
			finish(ctx, "skip")
		end)
		ctx.watchdog = task.delay(CinematicConfig.Stage.MaxSeconds, function()
			finish(ctx, "timeout")
		end)
		ctx.main = task.spawn(function()
			local ok, err = xpcall(SCRIPTS[id], debug.traceback, ctx)
			if not ok and not ctx.finished then
				warn("[UnlockCinematic] " .. id .. ": " .. tostring(err))
			end
			finish(ctx, if ok then "done" else "error")
		end)
	end)
	if not okSetup then
		warn("[UnlockCinematic] setup failed: " .. tostring(setupErr))
		finish(ctx, "error")
	end
	if not ctx.finished then
		ctx.done.Event:Wait()
	end
	cleanup(ctx)
	if current == ctx then
		current = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Public API

local UnlockCinematic = {}

type Waiting = { thread: thread, key: string }
local busy = false
local queue: { Waiting } = {}
local pending: { [string]: boolean } = {}

--- Plays the unlock cinematic for a companion; yields until it finished or was skipped.
function UnlockCinematic.play(id: string, look: string?)
	local known = companionId(id)
	if not known then
		warn("[UnlockCinematic] unknown companion " .. tostring(id))
		return
	end
	local shown = lookFor(known, look)
	local key = known .. ":" .. shown
	if pending[key] then
		return
	end
	pending[key] = true
	if busy then
		if #queue >= TUNING.MaxQueue then
			pending[key] = nil
			warn("[UnlockCinematic] queue full, dropped " .. key)
			return
		end
		table.insert(queue, { thread = coroutine.running(), key = key })
		local go = coroutine.yield()
		if go ~= true then
			pending[key] = nil
			return
		end
	else
		busy = true
	end
	local ok, err = pcall(run, known, shown)
	if not ok then
		warn("[UnlockCinematic] " .. tostring(err))
	end
	pending[key] = nil
	local nextUp = table.remove(queue, 1)
	if nextUp then
		task.spawn(nextUp.thread, true) -- busy stays true: the turn passes straight on
	else
		busy = false
	end
end

--- True while a cinematic is on screen or waiting its turn.
function UnlockCinematic.isPlaying(): boolean
	return busy
end

--- Skips the cinematic on screen and drops every waiting one (each waiting play() call returns).
function UnlockCinematic.cancelAll()
	local waiting = queue
	queue = {}
	for _, entry in waiting do
		task.spawn(entry.thread, false)
	end
	local ctx = current
	if ctx then
		finish(ctx, "skip")
	end
end

return UnlockCinematic
