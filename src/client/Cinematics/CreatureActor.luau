--!strict
-- A client-only companion for the unlock cinematics and the HQ partner/rival vignettes.
--
-- The model is Codex's EditableMesh companion (StoreArt.model) posed with the baked CompanionRig clips. A clip that
-- is not baked for this companion and look plays a procedural stand-in of the same configured length
-- (CinematicConfig.Clips), with its marked frames in the same places, so a director's timing never depends on what
-- has been baked yet. If the mesh cannot be built (EditableMesh budget, missing data) the blocky PortFauna model is
-- used instead and every clip is procedural.
--
-- Frames: every CFrame this module takes or returns for the actor is its ROOT: the ground point under the body,
-- facing LookVector (-Z), up +Y. Clips play on top of the root; a descent clip (Cairn_SkyDescend_Land,
-- Aerie_SkyDescend, Aerie_PerchLand) starts in the air above the root and lands on it, so put the actor where it
-- should land and play the clip. Sockets are world CFrames that follow the current pose.
--
-- Nothing here touches server state, fires a remote or counts toward kills, stats or rewards.
--
-- API (see CinematicConfig for clip and marker names):
--   CreatureActor.spawn(id, look, parent, at, height?) -> Actor   yields while the mesh is built (well under a second)
--   actor.model, actor.id, actor.look (the look actually shown), actor.height (studs)
--   actor:play(clip, { loop?, speed? }) -> seconds of one pass at that speed; never errors
--   actor:markerTime(clip, marker) -> seconds from clip start (at the clip's current speed while it plays), or nil
--   actor:clipLength(clip) -> seconds at speed 1 ; actor:isBaked(clip) -> boolean
--   actor:moveTo(rootCFrame, seconds, easing?) non-blocking (InOut; Quad by default; seconds <= 0 snaps)
--   actor:follow(getRoot?) the root follows getRoot() every frame until nil is passed or moveTo is called
--   actor:pivot() -> root CFrame ; actor:socket(name) -> world CFrame ; actor:destroy() (safe twice)

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local CinematicConfig = require(Shared.CinematicConfig)
local UI = script.Parent.Parent.UI
local StoreArt = require(UI.StoreArt)
local CompanionRig = require(UI.CompanionRig)

-- Tuning lives in CinematicConfig.Actor.
local TUNING = CinematicConfig.Actor -- tuning lives in src/shared/CinematicConfig.luau

export type PlayOptions = { loop: boolean?, speed: number? }

export type Actor = {
	id: string,
	look: string,
	height: number,
	model: Model,
	play: (self: Actor, clip: string, opts: PlayOptions?) -> number,
	markerTime: (self: Actor, clip: string, marker: string) -> number?,
	clipLength: (self: Actor, clip: string) -> number,
	isBaked: (self: Actor, clip: string) -> boolean,
	moveTo: (self: Actor, cf: CFrame, seconds: number, easing: Enum.EasingStyle?) -> (),
	follow: (self: Actor, getRoot: (() -> CFrame)?) -> (),
	pivot: (self: Actor) -> CFrame,
	socket: (self: Actor, name: string) -> CFrame,
	destroy: (self: Actor) -> (),
}

-- The art modules are being extended in parallel (look B, Rig.length, Rig.socket); reach them through these
-- shapes so an older copy without the newer functions still works.
type ArtApi = { model: (companion: string, look: string?) -> Model? }
type RigApi = {
	pose: (model: Model, name: string, t: number, once: boolean?) -> boolean,
	length: ((model: Model, name: string) -> number?)?,
	socket: ((model: Model, name: string) -> CFrame?)?,
}
local Art: ArtApi = StoreArt :: any
local Rig: RigApi = CompanionRig :: any

type Playing = {
	name: string,
	kind: string,
	baked: boolean,
	start: number,
	speed: number,
	loop: boolean,
	length: number, -- seconds at speed 1
	markers: { [string]: number }, -- seconds at speed 1
	baseBefore: string?,
	baseAfter: string?,
	switchAt: number,
	rise: number, -- descent / perch start height, in actor heights
}
type Move = { from: CFrame, to: CFrame, start: number, seconds: number, style: Enum.EasingStyle }
type Socket = { joint: number, point: Vector3 }

local CreatureActor = {}
CreatureActor.Tuning = TUNING

local TAU = 2 * math.pi
local Fps = CinematicConfig.Fps

local logged: { [string]: boolean } = {}
local function logOnce(key: string, message: string)
	if logged[key] then
		return
	end
	logged[key] = true
	warn("[CreatureActor] " .. message)
end

local function finite(x: number): boolean
	return x == x and x > -math.huge and x < math.huge
end

local function finiteCFrame(cf: CFrame): boolean
	local p = cf.Position
	local l = cf.LookVector
	return finite(p.X) and finite(p.Y) and finite(p.Z) and finite(l.X) and finite(l.Y) and finite(l.Z)
end

local function ss(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

-- 0 before (at - rise), up to 1 at `at`, back to 0 by (at + fall).
local function pulse(t: number, at: number, rise: number, fall: number): number
	if t < at - rise then
		return 0
	elseif t < at then
		return ss((t - (at - rise)) / math.max(rise, 1e-3))
	end
	return 1 - ss((t - at) / math.max(fall, 1e-3))
end

local function bell(t: number, at: number, width: number): number
	local x = (t - at) / math.max(width, 1e-3)
	return math.exp(-x * x)
end

----------------------------------------------------------------------------------------------------
-- Procedural fallbacks. Each returns (offset in heights, (pitch, yaw, roll) in radians) at clip time t.

type Proc = (p: Playing, t: number) -> (Vector3, Vector3)

local function markerAt(p: Playing, names: { string }, share: number): number
	for _, name in names do
		local value = p.markers[name]
		if value then
			return value
		end
	end
	return share * p.length
end

local function contactTimes(p: Playing): { number }
	local list = {}
	for name, value in p.markers do
		if string.sub(string.lower(name), 1, 7) == "contact" then
			table.insert(list, value)
		end
	end
	table.sort(list)
	if #list == 0 then
		table.insert(list, TUNING.Proc.bite.contact * p.length)
	end
	return list
end

local function bob(t: number, period: number, amount: number, pitch: number, phase: number): (Vector3, Vector3)
	local w = TAU * t / math.max(period, 1e-3)
	return Vector3.new(0, amount * math.sin(w), 0), Vector3.new(pitch * math.sin(w + phase), 0, 0)
end

local function flyBob(t: number): (Vector3, Vector3)
	local c = TUNING.Proc.fly
	return bob(t, c.period, c.bob, c.pitch, c.phase)
end

local PROC: { [string]: Proc } = {}

PROC.idle = function(_p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.idle
	return bob(t, c.period, c.bob, c.pitch, c.phase)
end

PROC.run = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.run
	local period = if p.loop then math.max(p.length, c.minPeriod) else c.period
	local pos, ang = bob(t, period, c.bob, c.pitch, c.phase)
	return pos, ang + Vector3.new(c.lean, 0, 0)
end

PROC.fly = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.fly
	local period = if p.loop then math.max(p.length, TUNING.Proc.run.minPeriod) else c.period
	return bob(t, period, c.bob, c.pitch, c.phase)
end

PROC.descend = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.descend
	local touch = math.max(markerAt(p, { "contact", "touch", "land" }, c.touchdown), 1e-3)
	if t < touch then
		local a = t / touch
		local fall = a * a -- accelerating drop
		local brace = ss((a - (1 - c.braceShare)) / c.braceShare)
		return Vector3.new(0, p.rise * (1 - fall), c.drift * (1 - fall)), Vector3.new(c.tilt * (1 - fall) - c.brace * brace, 0, 0)
	end
	local s = t - touch
	local squash = math.min(s / c.squashIn, 1) * math.exp(-math.max(s - c.squashIn, 0) * c.squashDecay)
	return Vector3.new(0, -c.squash * squash, 0), Vector3.new(-c.squashPitch * squash, 0, 0)
end

PROC.perch = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.perch
	local touch = math.max(markerAt(p, { "touch", "contact", "land" }, c.touchdown), 1e-3)
	if t < touch then
		local k = ss(t / touch)
		local flare = ss((t - (touch - c.flareLead)) / c.flareLead)
		return Vector3.new(0, p.rise * (1 - k), c.drift * (1 - k)), Vector3.new(c.flare * flare, 0, 0)
	end
	local s = t - touch
	local settle = pulse(s, c.settleTime * 0.3, c.settleTime * 0.3, c.settleTime)
	return Vector3.new(0, -c.settle * settle, 0), Vector3.new(c.flare * (1 - ss(s / c.settleTime)), 0, 0)
end

PROC.bite = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.bite
	local z, y, pitch = 0, 0, 0
	for _, at in contactTimes(p) do
		local back = bell(t, at - c.windup, c.windupWidth)
		local strike = pulse(t, at, c.rise, c.fall)
		z += back * c.windupZ - strike * c.lunge
		pitch += back * c.windupPitch - strike * c.strikePitch
		y -= strike * c.dip
	end
	return Vector3.new(0, y, z), Vector3.new(pitch, 0, 0)
end

PROC.toss = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.toss
	local launch = math.max(markerAt(p, { "launch", "release" }, c.launch), 1e-3)
	if t < launch then
		local k = ss(t / launch)
		return Vector3.new(0, -c.dipY * k, -c.pushZ * k), Vector3.new(-c.dipPitch * k, 0, 0)
	end
	local s = t - launch
	local up = ss(s / c.flickTime)
	local down = ss((s - c.flickTime) / math.max(p.length - launch - c.flickTime, c.flickTime * 2))
	local pitch = (-c.dipPitch + (c.flickPitch + c.dipPitch) * up) * (1 - down)
	local y = (-c.dipY + (c.flickY + c.dipY) * up) * (1 - down)
	return Vector3.new(0, y, -c.pushZ * (1 - down)), Vector3.new(pitch, 0, 0)
end

PROC.throw = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.throw
	local release = markerAt(p, { "release", "launch" }, c.release)
	local rear = ss(t / math.max(release, 1e-3)) * (1 - ss((t - release) / c.lurchTime))
	local lurch = pulse(t, release + c.lurchTime, c.lurchTime, math.max(p.length - release - c.lurchTime, c.lurchTime))
	local pos, ang = flyBob(t)
	return pos + Vector3.new(0, c.rise * rear, c.rearZ * rear - c.lurchZ * lurch),
		ang + Vector3.new(c.rearPitch * rear - c.lurchPitch * lurch, 0, 0)
end

PROC.dive = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.dive
	local grab = math.max(markerAt(p, { "grab" }, c.grab), 1e-3)
	local nose = ss(t / (c.settle * grab)) * (1 - ss((t - (grab - c.flareTime)) / c.flareTime))
	local flare = pulse(t, grab, c.flareTime, math.max(p.length - grab, c.flareTime))
	local y = if t < grab then c.drop * (1 - ss(t / grab)) else c.climb * ss((t - grab) / math.max(p.length - grab, c.flareTime))
	local pos, ang = flyBob(t)
	return pos + Vector3.new(0, y, 0), ang + Vector3.new(-c.pitch * nose + c.flare * flare, 0, 0)
end

PROC.ring = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.ring
	local detach = markerAt(p, { "detach" }, c.detach)
	local clamp = markerAt(p, { "clamp" }, c.clamp)
	local rear = ss(t / math.max(detach, 1e-3)) * (1 - ss((t - detach) / c.rearRelease))
	local thrust = pulse(t, detach + c.thrustRise, c.thrustRise, c.thrustFall)
	local recoil = pulse(t, clamp + c.recoilRise, c.recoilRise, c.recoilFall)
	local pos, ang = flyBob(t)
	return pos + Vector3.new(0, 0, -c.thrustZ * thrust + c.recoilZ * recoil),
		ang + Vector3.new(c.rearPitch * rear - c.thrustPitch * thrust, 0, 0)
end

PROC.slam = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.slam
	local impact = math.max(markerAt(p, { "impact" }, c.impact), 1e-3)
	if t < impact then
		local up = ss(t / (c.riseShare * impact))
		local drop = math.clamp((t - c.riseShare * impact) / ((1 - c.riseShare) * impact), 0, 1)
		drop *= drop
		local y = c.rise * up * (1 - drop) - c.depth * drop
		return Vector3.new(0, y, 0), Vector3.new(-c.pitch * drop, 0, 0)
	end
	local s = t - impact
	local recover = ss(s / math.max(p.length - impact, c.recover))
	local wobble = c.wobble * math.exp(-s * c.wobbleDecay) * math.sin(s * c.wobbleRate)
	return Vector3.new(0, -c.depth * (1 - recover), 0), Vector3.new(-c.pitch * (1 - recover), 0, wobble)
end

PROC.roar = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.roar
	local open = markerAt(p, { "roar", "roar_open", "open" }, c.open)
	local close = markerAt(p, { "roarClose", "roar_close", "close" }, c.close)
	local rear = ss((t - (open - c.lead)) / c.lead) * (1 - ss((t - close) / c.release))
	return Vector3.new(0, c.lift * rear, c.back * rear),
		Vector3.new(c.pitch * rear, 0, c.tremble * rear * math.sin(t * c.trembleRate))
end

PROC.snarl = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.snarl
	local w = TAU * t / math.max(p.length, TUNING.Proc.run.minPeriod)
	return Vector3.new(-c.step * (1 - math.cos(w)) / 2, -c.low, 0),
		Vector3.new(-c.pitch + c.pulse * math.sin(t * c.pulseRate), c.yaw * math.sin(w), 0)
end

PROC.look = function(p: Playing, t: number): (Vector3, Vector3)
	local c = TUNING.Proc.look
	local k = ss(t / math.max(c.turnShare * p.length, 1e-3))
	return Vector3.zero, Vector3.new(c.pitch * k, 0, c.roll * k)
end

local function kindOf(clip: string): string
	local lower = string.lower(clip)
	for _, pair in TUNING.Kinds do
		if string.find(lower, pair[1], 1, true) then
			return pair[2]
		end
	end
	return "idle"
end

-- When a procedural kind switches its base clip (flight before touchdown, standing after).
local function switchTime(p: Playing): number
	if p.kind == "descend" then
		return markerAt(p, { "contact", "touch", "land" }, TUNING.Proc.descend.touchdown)
	elseif p.kind == "perch" then
		return markerAt(p, { "touch", "contact", "land" }, TUNING.Proc.perch.touchdown)
	elseif p.kind == "slam" then
		return markerAt(p, { "impact" }, TUNING.Proc.slam.impact)
	end
	return p.length
end

----------------------------------------------------------------------------------------------------
-- Sockets derived from the bind-pose mesh (StoreGeometry) and its weights (CompanionClips): each point is bound to
-- the joint that moves it most, so it follows baked clips the same way CompanionRig.socket does.

local derivedCache: { [string]: { [string]: Socket } | false } = {}

local function decodeEntry(source: { [string]: string }, key: string): buffer?
	local resolved = key
	for _ = 1, 4 do
		local value = source[resolved]
		if value == nil then
			return nil
		elseif string.sub(value, 1, 1) ~= "@" then
			local enc = game:GetService("EncodingService")
			return enc:DecompressBuffer(enc:Base64Decode(buffer.fromstring(value)), Enum.CompressionAlgorithm.Zstd)
		end
		resolved = string.sub(value, 2)
	end
	return nil
end

local function deriveSockets(key: string, flyer: boolean): { [string]: Socket }
	local c = TUNING.Derive
	local geometrySource: { [string]: string } = require(UI.StoreGeometry) :: any
	local clipSource: { [string]: string } = require(UI.CompanionClips) :: any
	local geometry = decodeEntry(geometrySource, key)
	local weights = decodeEntry(clipSource, key)
	assert(geometry and weights, "no mesh data for " .. key)
	local n = buffer.readu16(geometry, 0)
	assert(n > 0, "empty mesh")
	local points: { Vector3 } = table.create(n)
	local loX, loY, loZ = math.huge, math.huge, math.huge
	local hiX, hiY, hiZ = -math.huge, -math.huge, -math.huge
	for i = 1, n do
		local at = 2 + (i - 1) * 6
		local x = buffer.readi16(geometry, at) / 2000
		local y = buffer.readi16(geometry, at + 2) / 2000
		local z = buffer.readi16(geometry, at + 4) / 2000
		points[i] = Vector3.new(x, y, z)
		loX, loY, loZ = math.min(loX, x), math.min(loY, y), math.min(loZ, z)
		hiX, hiY, hiZ = math.max(hiX, x), math.max(hiY, y), math.max(hiZ, z)
	end
	-- StoreArt centres the mesh on its bounding box.
	local centre = Vector3.new((loX + hiX) / 2, (loY + hiY) / 2, (loZ + hiZ) / 2)
	for i = 1, n do
		points[i] -= centre
	end
	local lo = Vector3.new(loX, loY, loZ) - centre
	local size = Vector3.new(hiX - loX, hiY - loY, hiZ - loZ)

	-- Dominant joint per vertex (CompanionRig names bones "Joint" .. (index + 1)).
	local joint: { number } = table.create(n, 1)
	local offset = 1
	for i = 1, n do
		local k = buffer.readu8(weights, offset)
		offset += 1
		local best, bestWeight = 0, -1
		for _ = 1, k do
			local bone, w = buffer.readu8(weights, offset), buffer.readu8(weights, offset + 1)
			offset += 2
			if w > bestWeight then
				best, bestWeight = bone, w
			end
		end
		joint[i] = best + 1
	end

	-- Teal faces (the look-B leg rings).
	local teal: { [number]: boolean } = {}
	local tealCount = 0
	for at = 2 + 6 * n, buffer.len(geometry) - 9, 9 do
		local r, g, b = buffer.readu8(geometry, at + 6), buffer.readu8(geometry, at + 7), buffer.readu8(geometry, at + 8)
		if r <= c.tealMaxRed and g >= c.tealMinGreenBlue and b >= c.tealMinGreenBlue then
			for v = 0, 2 do
				local index = buffer.readu16(geometry, at + v * 2) + 1
				if index <= n and not teal[index] then
					teal[index] = true
					tealCount += 1
				end
			end
		end
	end

	local function pick(keep: (Vector3, number) -> boolean): { number }
		local list = {}
		for i = 1, n do
			if keep(points[i], i) then
				table.insert(list, i)
			end
		end
		return list
	end
	local function mean(ids: { number }): Vector3
		local sum = Vector3.zero
		for _, i in ids do
			sum += points[i]
		end
		return sum / math.max(#ids, 1)
	end
	local function nearest(ids: { number }, p: Vector3): number
		local best, dist = ids[1] or 1, math.huge
		for _, i in ids do
			local d = (points[i] - p).Magnitude
			if d < dist then
				best, dist = i, d
			end
		end
		return best
	end
	local function extreme(ids: { number }, score: (Vector3) -> number): number?
		local best, value = nil :: number?, -math.huge
		for _, i in ids do
			local s = score(points[i])
			if s > value then
				best, value = i, s
			end
		end
		return best
	end

	local out: { [string]: Socket } = {}
	local function put(name: string, ids: { number }, p: Vector3)
		if #ids > 0 then
			out[name] = { joint = joint[nearest(ids, p)], point = p }
		end
	end
	local all = pick(function()
		return true
	end)
	put("Center", all, Vector3.zero)

	-- The body midline from the feet: the box centre is off it when the wings or a turned head are asymmetric.
	local feet = pick(function(p)
		return p.Y < lo.Y + c.talonBand * size.Y
	end)
	local midX = if #feet > 0 then mean(feet).X else 0
	put("Talons", feet, mean(feet))

	-- Head: front, upper and central (keeps wings and antler spread out of it).
	local halfWidth = c.headWidth * size.X / 2
	local head = pick(function(p)
		return p.Z < lo.Z + c.headDepth * size.Z and p.Y > lo.Y + c.headLow * size.Y and math.abs(p.X - midX) < halfWidth
	end)
	if #head == 0 then
		head = pick(function(p)
			return p.Z < lo.Z + c.headDepth * size.Z
		end)
	end
	local headMean = mean(head)
	put("Head", head, headMean)
	local mouth = extreme(head, function(p)
		return -p.Z
	end)
	if mouth then
		out.Mouth = { joint = joint[mouth], point = points[mouth] }
	end

	if flyer then
		local top = extreme(head, function(p)
			return p.Y
		end)
		if top then
			out.AntlerTip = { joint = joint[top], point = points[top] }
		end
	else
		local front = pick(function(p)
			return p.Z < lo.Z + c.antlerDepth * size.Z
		end)
		local left = extreme(front, function(p)
			return if p.X < headMean.X then p.Y else -math.huge
		end)
		local right = extreme(front, function(p)
			return if p.X >= headMean.X then p.Y else -math.huge
		end)
		if left and right then
			out.AntlerTip = { joint = joint[left], point = (points[left] + points[right]) / 2 }
		elseif left or right then
			local only = (left or right) :: number
			out.AntlerTip = { joint = joint[only], point = points[only] }
		end
	end

	local slab = pick(function(p)
		return math.abs(p.Z) < c.backSlab * size.Z
	end)
	local backTop = extreme(slab, function(p)
		return p.Y
	end)
	if backTop then
		local topY = points[backTop].Y
		local band = pick(function(p)
			return math.abs(p.Z) < c.backSlab * size.Z and p.Y >= topY - c.backBand * size.Y
		end)
		local m = mean(band)
		put("Back", band, Vector3.new(m.X, topY, m.Z))
	end

	for _, side in { "L", "R" } do
		-- The creature's left is -X.
		local onSide = if side == "L" then function(p: Vector3): boolean
			return p.X < midX
		end else function(p: Vector3): boolean
			return p.X >= midX
		end
		local ids: { number }
		-- Only the flyer has teal leg rings (Buoy's visor and other teal trim are not rings).
		if flyer and tealCount > 0 then
			ids = pick(function(p, i)
				return teal[i] == true and onSide(p)
			end)
		else
			ids = {}
		end
		if #ids == 0 then
			ids = pick(function(p)
				return p.Y < lo.Y + c.legBand * size.Y and onSide(p)
			end)
		end
		put("Ring" .. side, ids, mean(ids))
	end
	return out
end

local function socketsFor(key: string, flyer: boolean): { [string]: Socket }?
	local cached = derivedCache[key]
	if cached ~= nil then
		return if cached == false then nil else cached
	end
	local ok, result = pcall(deriveSockets, key, flyer)
	if ok then
		derivedCache[key] = result
		return result
	end
	derivedCache[key] = false
	logOnce("sockets:" .. key, "no mesh sockets for " .. key .. " (" .. tostring(result) .. "); using the bounding box")
	return nil
end

----------------------------------------------------------------------------------------------------
-- Model

local function blockModel(id: string): Model?
	local ok, result = pcall(function(): Model
		local module = Shared:FindFirstChild("PortFauna")
		assert(module and module:IsA("ModuleScript"), "PortFauna missing")
		local fauna: any = require(module) :: any
		local made = fauna.create(id, nil)
		assert(typeof(made) == "Instance" and made:IsA("Model") and made.PrimaryPart, "PortFauna gave no model")
		return made
	end)
	if ok then
		return result
	end
	logOnce("block:" .. id, "PortFauna fallback failed for " .. id .. ": " .. tostring(result))
	return nil
end

local function plainModel(id: string): Model
	local model = Instance.new("Model")
	model.Name = id
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = TUNING.BlockSize
	body.Color = TUNING.BlockColor
	body.Material = Enum.Material.SmoothPlastic
	body.Parent = model
	model.PrimaryPart = body
	return model
end

-- (model, look actually shown, whether it carries CompanionRig bones)
local function buildModel(id: string, look: string): (Model, string, boolean)
	local ok, made = pcall(Art.model, id, look)
	if ok and made then
		local served = made:GetAttribute("Look")
		local shown = if typeof(served) == "string" then served else "A"
		if shown ~= look then
			logOnce("look:" .. id .. ":" .. look, string.format("%s has no look %s art; showing look %s", id, look, shown))
		end
		return made, shown, true
	end
	logOnce("art:" .. id, "no EditableMesh art for " .. id .. "; using the block model (all clips procedural)")
	return blockModel(id) or plainModel(id), "A", false
end

----------------------------------------------------------------------------------------------------
-- Shared update loop

local live: { [Actor]: (now: number, dt: number) -> () } = {}
local following: { [Actor]: boolean } = {} -- actors whose root follows something (posed after the rest)
local loop: RBXScriptConnection? = nil

local function stopLoopIfIdle()
	if next(live) == nil and loop then
		loop:Disconnect()
		loop = nil
	end
end

local function ensureLoop()
	if loop then
		return
	end
	loop = RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		-- Snapshot first: a step can destroy its own actor (its model was removed by the stage). Actors that follow
		-- another (Aerie perched on Cairn's antlers) go last, so they read this frame's socket, not the last one.
		local actors: { Actor } = {}
		for actor in live do
			if not following[actor] then
				table.insert(actors, actor)
			end
		end
		for actor in live do
			if following[actor] then
				table.insert(actors, actor)
			end
		end
		for _, actor in actors do
			local step = live[actor]
			if step then
				local okStep, err = pcall(step, now, dt)
				if not okStep then
					logOnce("step:" .. actor.id, "update failed for " .. actor.id .. ": " .. tostring(err))
				end
			end
		end
	end)
end

----------------------------------------------------------------------------------------------------

function CreatureActor.spawn(id: string, look: string, parent: Instance, at: CFrame, height: number?): Actor
	local wanted = if typeof(look) == "string" and look ~= "" then look else "A"
	local root = if typeof(at) == "CFrame" and finiteCFrame(at) then at else CFrame.new(CinematicConfig.Stage.Origin)
	local target = TUNING.Height[id] or TUNING.DefaultHeight
	if typeof(height) == "number" and finite(height) and height > 0 then
		target = height
	end

	local model, served, rigged = buildModel(id, wanted)
	model.Name = "Cinematic" .. id
	model:SetAttribute("CinematicActor", true)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			item.CanQuery = false
			item.CanTouch = false
		elseif item:IsA("LuaSourceContainer") or item:IsA("ProximityPrompt") then
			item:Destroy()
		end
	end

	-- Scale to the cinematic height and measure the root (ground under the bounding box centre) at identity.
	model:PivotTo(CFrame.identity)
	local extents = model:GetExtentsSize()
	if extents.Y > 1e-3 then
		model:ScaleTo(model:GetScale() * target / extents.Y)
	end
	model:PivotTo(CFrame.identity)
	local box, size = model:GetBoundingBox()
	local rootInPivot = Vector3.new(box.Position.X, box.Position.Y - size.Y / 2, box.Position.Z)
	local rootToPivot = CFrame.new(-rootInPivot)
	local h = size.Y

	local part = model.PrimaryPart
	local bones: { [number]: Bone } = {}
	local derived: { [string]: Socket }? = nil
	if rigged and part then
		for _, child in part:GetChildren() do
			local index = tonumber(string.match(child.Name, "^Joint(%d+)$"))
			if index and child:IsA("Bone") then
				bones[index] = child
			end
		end
		derived = socketsFor(part.Name, TUNING.Flyers[id] == true)
	end

	local dead = false
	local inGame = false
	local move: Move? = nil
	local followRoot: (() -> CFrame)? = nil
	local playing: Playing? = nil
	local lastOffset = CFrame.identity
	local blendStart = -math.huge
	local blendFrom: { [Bone]: CFrame } = {}
	local offsetFrom = CFrame.identity
	local bakedCache: { [string]: number | false } = {}

	local function clipInfo(clip: string): CinematicConfig.ClipInfo?
		local byId = CinematicConfig.Clips[id]
		return if byId then byId[clip] else nil
	end

	local function bakedLength(clip: string): number?
		local cached = bakedCache[clip]
		if cached ~= nil then
			return if cached == false then nil else cached
		end
		local result: number? = nil
		if rigged then
			local lengthOf = Rig.length
			if lengthOf then
				local okLength, value = pcall(lengthOf, model, clip)
				if okLength and typeof(value) == "number" and finite(value) and value > 0 then
					result = value
				end
			else
				local okPose, posed = pcall(Rig.pose, model, clip, 0)
				if okPose and posed then
					local info = clipInfo(clip)
					result = if info then info.frames / Fps else TUNING.FallbackSeconds
				end
			end
		end
		bakedCache[clip] = result or false
		return result
	end

	local function firstBaked(category: string): string?
		for _, name in TUNING.Bases[category] or {} do
			if bakedLength(name) then
				return name
			end
		end
		return nil
	end

	local function baseFor(category: string): string?
		return firstBaked(category) or firstBaked("ground")
	end

	local function lengthOf(clip: string): number
		local baked = bakedLength(clip)
		if baked then
			return math.max(baked, TUNING.MinClipSeconds)
		end
		local info = clipInfo(clip)
		if info and info.frames > 0 then
			return math.max(info.frames / Fps, TUNING.MinClipSeconds)
		end
		return TUNING.FallbackSeconds
	end

	local function poseModel(offset: CFrame)
		lastOffset = offset
		model:PivotTo(root * offset * rootToPivot)
	end

	local actor: Actor

	local function step(now: number, _dt: number)
		if dead then
			return
		end
		-- The stage (or someone) destroyed or removed the model: clean up instead of posing an orphan forever.
		if model:IsDescendantOf(game) then
			inGame = true
		elseif inGame or model.Parent == nil then
			actor:destroy()
			return
		end
		local getRoot = followRoot
		if getRoot then
			local okRoot, cf = pcall(getRoot)
			if okRoot and typeof(cf) == "CFrame" and finiteCFrame(cf) then
				root = cf
			end
		else
			local m = move
			if m then
				local alpha = if m.seconds > 0 then (now - m.start) / m.seconds else 1
				if alpha >= 1 then
					root = m.to
					move = nil
				else
					local eased = TweenService:GetValue(math.max(alpha, 0), m.style, Enum.EasingDirection.InOut)
					root = m.from:Lerp(m.to, eased)
				end
			end
		end

		local offset = CFrame.identity
		local p = playing
		if p then
			local t = math.max(now - p.start, 0) * p.speed
			local clipT = if p.loop then t % p.length else math.min(t, p.length)
			if p.baked then
				if p.loop then
					Rig.pose(model, p.name, t)
				else
					Rig.pose(model, p.name, math.max(clipT - TUNING.OneShotEndGuard, 0), true)
				end
			else
				local base = if clipT < p.switchAt then p.baseBefore else p.baseAfter
				if base then
					Rig.pose(model, base, t)
				end
				local f = PROC[p.kind] or PROC.idle
				local pos, ang = f(p, clipT)
				local lift = CFrame.new(0, h / 2, 0)
				offset = CFrame.new(pos * h) * lift * CFrame.Angles(ang.X, ang.Y, ang.Z) * lift:Inverse()
			end
		end
		local blend = (now - blendStart) / TUNING.BlendSeconds
		if blend < 1 then
			local k = ss(blend)
			for bone, from in blendFrom do
				bone.Transform = from:Lerp(bone.Transform, k)
			end
			offset = offsetFrom:Lerp(offset, k)
		end
		poseModel(offset)
	end

	local function socketWorld(s: Socket): CFrame
		local bone = bones[s.joint]
		local delta = if bone then bone.Transform else CFrame.identity
		local base = if part then part.CFrame else root * lastOffset * rootToPivot
		return base * delta * CFrame.new(s.point * model:GetScale())
	end

	actor = {
		id = id,
		look = served,
		height = h,
		model = model,

		play = function(_: Actor, clip: string, opts: PlayOptions?): number
			if dead then
				return 0
			end
			local name = if typeof(clip) == "string" then clip else ""
			local info = clipInfo(name)
			local speed = 1
			local loopFlag = if info then info.loop else false
			if typeof(opts) == "table" then
				if typeof(opts.speed) == "number" and finite(opts.speed) then
					speed = math.clamp(opts.speed, TUNING.MinSpeed, TUNING.MaxSpeed)
				end
				if typeof(opts.loop) == "boolean" then
					loopFlag = opts.loop
				end
			end
			local baked = bakedLength(name) ~= nil
			local markers: { [string]: number } = {}
			if info then
				for key, frame in info.markers do
					markers[key] = frame / Fps
				end
			end
			local kind = kindOf(name)
			local bases = TUNING.KindBases[kind] or TUNING.KindBases.idle
			local entry: Playing = {
				name = name,
				kind = kind,
				baked = baked,
				start = os.clock(),
				speed = speed,
				loop = loopFlag,
				length = lengthOf(name),
				markers = markers,
				baseBefore = nil,
				baseAfter = nil,
				switchAt = 0,
				rise = if kind == "perch"
					then TUNING.Proc.perch.rise
					else TUNING.Proc.descend.riseById[id] or TUNING.Proc.descend.rise,
			}
			if not baked then
				if rigged then
					entry.baseBefore = baseFor(bases[1])
					entry.baseAfter = baseFor(bases[2])
				end
				entry.switchAt = switchTime(entry)
				logOnce("clip:" .. id .. ":" .. served .. ":" .. name, string.format("%s (look %s) has no baked %q; playing a procedural %s", id, served, name, kind))
			end
			-- Cross-fade from wherever the bones and the body are now.
			table.clear(blendFrom)
			for _, bone in bones do
				blendFrom[bone] = bone.Transform
			end
			offsetFrom = lastOffset
			blendStart = if playing then os.clock() else -math.huge
			playing = entry
			return entry.length / speed
		end,

		markerTime = function(_: Actor, clip: string, marker: string): number?
			local info = clipInfo(clip)
			if not info then
				return nil
			end
			local frame = info.markers[marker]
			if frame == nil and typeof(marker) == "string" and marker ~= "" then
				-- "contact" finds "contactA" (the earliest marker whose name starts with it).
				for key, value in info.markers do
					if string.sub(key, 1, #marker) == marker and (frame == nil or value < frame) then
						frame = value
					end
				end
			end
			if frame == nil then
				return nil
			end
			local seconds = frame / Fps
			local p = playing
			if p and p.name == clip then
				seconds /= p.speed
			end
			return seconds
		end,

		clipLength = function(_: Actor, clip: string): number
			return lengthOf(clip)
		end,

		isBaked = function(_: Actor, clip: string): boolean
			return bakedLength(clip) ~= nil
		end,

		moveTo = function(_: Actor, cf: CFrame, seconds: number, easing: Enum.EasingStyle?)
			if dead or typeof(cf) ~= "CFrame" or not finiteCFrame(cf) then
				return
			end
			followRoot = nil
			following[actor] = nil
			local duration = if typeof(seconds) == "number" and finite(seconds) then seconds else 0
			if duration <= 0 then
				move = nil
				root = cf
				poseModel(lastOffset)
				return
			end
			move = {
				from = root,
				to = cf,
				start = os.clock(),
				seconds = duration,
				style = if typeof(easing) == "EnumItem" then easing else Enum.EasingStyle.Quad,
			}
		end,

		follow = function(_: Actor, getRoot: (() -> CFrame)?)
			if dead then
				return
			end
			move = nil
			followRoot = if typeof(getRoot) == "function" then getRoot else nil
			following[actor] = if followRoot then true else nil
		end,

		pivot = function(_: Actor): CFrame
			return root
		end,

		socket = function(_: Actor, name: string): CFrame
			if dead then
				return root
			end
			local rigSocket = Rig.socket
			if rigged and rigSocket then
				local okSocket, cf = pcall(rigSocket, model, name)
				if okSocket and typeof(cf) == "CFrame" then
					return cf
				end
			end
			local sockets = derived
			if sockets then
				local s = sockets[name]
				if s then
					return socketWorld(s)
				end
			end
			local fraction = TUNING.BoundsSockets[name] or TUNING.BoundsSockets.Center
			return root * lastOffset * CFrame.new(fraction * size)
		end,

		destroy = function(_: Actor)
			if dead then
				return
			end
			dead = true
			move = nil
			followRoot = nil
			playing = nil
			live[actor] = nil
			following[actor] = nil
			stopLoopIfIdle()
			model:Destroy()
		end,
	}

	-- Place, parent and start breathing. A parent destroyed while the mesh was built gives a dead actor.
	poseModel(CFrame.identity)
	local parented = pcall(function()
		model.Parent = parent
	end)
	if not parented then
		dead = true
		model:Destroy()
		return actor
	end
	live[actor] = step
	ensureLoop()
	actor:play(firstBaked("ground") or "Idle")
	return actor
end

-- Standing height in studs the cinematic uses for a companion.
function CreatureActor.defaultHeight(id: string): number
	return TUNING.Height[id] or TUNING.DefaultHeight
end

return CreatureActor
