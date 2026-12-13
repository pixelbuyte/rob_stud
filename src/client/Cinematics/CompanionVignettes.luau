--!strict
-- CompanionVignettes: small looping companion scenes for the HQ (client only, purely cosmetic).
--
--   CompanionVignettes.partner(parent, at, looks?) -> Handle   (looks: { Cairn = "A" | "B", Aerie = "A" | "B" })
--       Cairn stands at `at`; Aerie swoops in with Aerie_PerchLand and perches on Cairn's AntlerTip, then
--       idles there (it rides the antler as Cairn breathes). Every ~15 s there is a small beat: Aerie
--       plays Aerie_LookAt, or Cairn flicks its ears (Cairn_EarFlick when it is baked, otherwise the
--       actor's procedural fallback, a short head tilt).
--   CompanionVignettes.rivals(id, parent, at) -> Handle
--       Look A against look B (CinematicConfig.Variants[id]; a companion with one look faces itself).
--       Cairn: the two face each other nose to nose on a Cairn_FaceOff loop (the second one out of
--       step). Aerie: side by side facing forward; every few seconds they turn toward each other and
--       play Aerie_LookAt, then turn back. Buoy and Brineback: face to face, idling, taking turns at
--       their signature clip.
--   handle:destroy()   removes every actor, connection and thread (safe to call twice).
--   handle:isAlive()   false once destroyed (also after the parent is destroyed).
--
-- Frames: `at` is a ground point. partner: Cairn's root (it faces at.LookVector). rivals: the middle
-- of the scene; eagles face at.LookVector, face-offs stand along at.RightVector facing each other.
-- Both calls return at once: the actors are built in a background thread (CreatureActor.spawn yields
-- while the mesh is made). Bad arguments warn and return a handle that does nothing.
--
-- Nothing here talks to the server or touches server state. Two actors per vignette, no particles.
-- Tuning lives in CinematicConfig.Vignettes.

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local CinematicConfig = require(ReplicatedStorage.CrosswireShared.CinematicConfig)

local V = Vector3.new

local TUNING = CinematicConfig.Vignettes -- tuning lives in src/shared/CinematicConfig.luau

-- CreatureActor, as this module uses it (required lazily so a missing teammate module only disables vignettes).
type PlayOpts = { loop: boolean?, speed: number? }
type Actor = {
	model: Model,
	height: number?,
	play: (self: Actor, clip: string, opts: PlayOpts?) -> number,
	moveTo: (self: Actor, cf: CFrame, seconds: number, easing: Enum.EasingStyle?) -> (),
	follow: ((self: Actor, getRoot: (() -> CFrame)?) -> ())?,
	isBaked: ((self: Actor, clip: string) -> boolean)?,
	pivot: (self: Actor) -> CFrame,
	socket: (self: Actor, name: string) -> CFrame,
	destroy: (self: Actor) -> (),
}
type ActorModule = { spawn: (id: string, look: string, parent: Instance, at: CFrame, height: number?) -> Actor }

export type Handle = {
	destroy: (self: Handle) -> (),
	isAlive: (self: Handle) -> boolean,
}

type State = {
	dead: boolean,
	spawning: boolean,
	actors: { Actor },
	connections: { RBXScriptConnection },
	thread: thread?,
}

local VARIANTS = (CinematicConfig.Variants :: any) :: { [string]: { string } }
local KNOWN = { "Cairn", "Aerie", "Buoy", "Brineback", "Frostfang", "Anubis" }

local actorModule: ActorModule? = nil
local function loadActor(): ActorModule?
	if actorModule then
		return actorModule
	end
	local ok, result = pcall(function(): ActorModule
		return (require(script.Parent.CreatureActor) :: any) :: ActorModule
	end)
	if not ok then
		warn("[CompanionVignettes] CreatureActor unavailable: " .. tostring(result))
		return nil
	end
	actorModule = result
	return result
end

----------------------------------------------------------------------------------------------------
-- Helpers

local function finiteNumber(value: number): boolean
	return value == value and math.abs(value) < math.huge
end

local function finiteCFrame(value: any): boolean
	if typeof(value) ~= "CFrame" then
		return false
	end
	local p = value.Position
	local l = value.LookVector
	return finiteNumber(p.X) and finiteNumber(p.Y) and finiteNumber(p.Z) and finiteNumber(l.X) and finiteNumber(l.Y) and finiteNumber(l.Z)
end

local function companionId(id: any): string?
	if typeof(id) ~= "string" or #id > 64 then
		return nil
	end
	local wanted = string.lower((string.gsub(id, "^pet_", "")))
	for _, known in KNOWN do
		if string.lower(known) == wanted then
			return known
		end
	end
	return nil
end

-- A ground frame at `pos` facing `dir` (flattened), level.
local function standing(pos: Vector3, dir: Vector3): CFrame
	local flat = V(dir.X, 0, dir.Z)
	if flat.Magnitude < 1e-3 then
		flat = V(0, 0, -1)
	end
	return CFrame.lookAt(pos, pos + flat.Unit)
end

local function heightOf(actor: Actor): number
	local h = actor.height
	if h and finiteNumber(h) and h > 0 then
		return h
	end
	local ok, size = pcall(function()
		return actor.model:GetExtentsSize()
	end)
	return if ok and typeof(size) == "Vector3" then size.Y else 4
end

-- Body length along the facing direction, measured from the model at rest.
local function lengthOf(actor: Actor): number
	local ok, size = pcall(function()
		local pivot = actor:pivot()
		local box, extents = actor.model:GetBoundingBox()
		-- Project the box onto the facing direction (the box may be rotated with the model).
		local look = pivot.LookVector
		return math.abs(box.RightVector:Dot(look)) * extents.X
			+ math.abs(box.UpVector:Dot(look)) * extents.Y
			+ math.abs(box.LookVector:Dot(look)) * extents.Z
	end)
	return if ok and typeof(size) == "number" and finiteNumber(size) then size else heightOf(actor)
end

local function play(actor: Actor, clip: string, opts: PlayOpts?): number
	local ok, seconds = pcall(actor.play, actor, clip, opts)
	return if ok and typeof(seconds) == "number" and finiteNumber(seconds) and seconds > 0 then seconds else 1
end

local function idle(actor: Actor, id: string)
	play(actor, TUNING.IdleClip[id] or "Idle", { loop = true })
end

local function isBaked(actor: Actor, clip: string): boolean
	local check = actor.isBaked
	if not check then
		return false
	end
	local ok, baked = pcall(check, actor, clip)
	return ok and baked == true
end

local function socketPos(actor: Actor, name: string): Vector3
	local ok, cf = pcall(actor.socket, actor, name)
	if ok and typeof(cf) == "CFrame" then
		return cf.Position
	end
	return actor:pivot().Position
end

local function easeOut(k: number): number
	return 1 - (1 - k) * (1 - k)
end

----------------------------------------------------------------------------------------------------
-- State and handles

local function stop(st: State)
	if st.dead then
		return
	end
	st.dead = true
	for _, connection in st.connections do
		connection:Disconnect()
	end
	table.clear(st.connections)
	local thread = st.thread
	st.thread = nil
	-- A thread inside CreatureActor.spawn is left to finish: it sees `dead` and destroys what it built.
	if thread and not st.spawning and thread ~= coroutine.running() and coroutine.status(thread) == "suspended" then
		pcall(task.cancel, thread)
	end
	for _, actor in st.actors do
		pcall(actor.destroy, actor)
	end
	table.clear(st.actors)
end

local function makeHandle(st: State): Handle
	local handle: Handle = {
		destroy = function(_self: Handle)
			stop(st)
		end,
		isAlive = function(_self: Handle): boolean
			return not st.dead
		end,
	}
	return handle
end

local function deadHandle(): Handle
	local st: State = { dead = true, spawning = false, actors = {}, connections = {}, thread = nil }
	return makeHandle(st)
end

-- False once the vignette was destroyed or one of its actors lost its model (its parent went away).
local function alive(st: State): boolean
	if st.dead then
		return false
	end
	for _, actor in st.actors do
		if actor.model.Parent == nil then
			stop(st)
			return false
		end
	end
	return true
end

-- Waits `seconds`, checking every Tick; false (and the vignette stops) once it is no longer alive.
local function sleep(st: State, seconds: number): boolean
	local finish = os.clock() + math.max(seconds, 0)
	repeat
		task.wait(math.clamp(finish - os.clock(), 0, TUNING.Tick))
		if not alive(st) then
			return false
		end
	until os.clock() >= finish
	return true
end

local function spawnActor(st: State, id: string, look: string, parent: Instance, at: CFrame, height: number?): Actor?
	local module = loadActor()
	if not module or st.dead then
		return nil
	end
	st.spawning = true
	local ok, actor = pcall(module.spawn, id, look, parent, at * CFrame.new(TUNING.SpawnPark), height)
	st.spawning = false
	if not ok or typeof(actor) ~= "table" then
		warn("[CompanionVignettes] could not spawn " .. id .. ": " .. tostring(actor))
		return nil
	end
	if st.dead then
		pcall(actor.destroy, actor)
		return nil
	end
	table.insert(st.actors, actor)
	pcall(actor.moveTo, actor, at, 0)
	return actor
end

-- Runs body in a background thread; an error stops the vignette cleanly.
local function start(st: State, parent: Instance, label: string, body: () -> ())
	table.insert(
		st.connections,
		parent.Destroying:Connect(function()
			stop(st)
		end)
	)
	st.thread = task.spawn(function()
		local ok, err = pcall(body)
		if not ok and not st.dead then
			warn("[CompanionVignettes] " .. label .. ": " .. tostring(err))
			stop(st)
		end
	end)
end

local function validPlace(parent: any, at: any, label: string): boolean
	if typeof(parent) ~= "Instance" then
		warn("[CompanionVignettes] " .. label .. ": parent must be an Instance")
		return false
	end
	if not finiteCFrame(at) then
		warn("[CompanionVignettes] " .. label .. ": at must be a finite CFrame")
		return false
	end
	return true
end

----------------------------------------------------------------------------------------------------
-- Public API

local CompanionVignettes = {}

--- Aerie perched on Cairn's antlers, with a small beat every ~15 s. Returns at once.
--- `looks` (optional) picks each companion's look, e.g. the player's own choice in the HQ; a missing or
--- unknown look uses TUNING.Partner.CairnLook / AerieLook.
function CompanionVignettes.partner(parent: Instance, at: CFrame, looks: { [string]: string }?): Handle
	if not validPlace(parent, at, "partner") then
		return deadHandle()
	end
	local P = TUNING.Partner
	local function lookOf(id: string, fallback: string): string
		local wanted = if typeof(looks) == "table" then (looks :: any)[id] else nil
		for _, known in VARIANTS[id] or {} do
			if known == wanted then
				return known
			end
		end
		return fallback
	end
	local cairnLook, aerieLook = lookOf("Cairn", P.CairnLook), lookOf("Aerie", P.AerieLook)
	local st: State = { dead = false, spawning = false, actors = {}, connections = {}, thread = nil }
	local root = standing(at.Position, at.LookVector)
	start(st, parent, "partner", function()
		local cairn = spawnActor(st, "Cairn", cairnLook, parent, root, nil)
		if not cairn then
			return
		end
		idle(cairn, "Cairn")
		local function perchRoot(): CFrame
			local tip = socketPos(cairn, "AntlerTip")
			return standing(tip, cairn:pivot().LookVector)
		end
		-- The eagle waits out of sight until its entrance.
		local parked = root * CFrame.new(TUNING.SpawnPark)
		local eagle = spawnActor(st, "Aerie", aerieLook, parent, parked, heightOf(cairn) * P.PerchShare)
		if not eagle then
			return
		end
		if not sleep(st, P.StartDelay) then
			return
		end
		pcall(eagle.moveTo, eagle, perchRoot() * CFrame.new(P.PerchFrom), 0)

		-- The landing: the root rides the antler tip while the swoop offset fades out by "touch".
		local perchLen = play(eagle, "Aerie_PerchLand")
		local touchAt = perchLen * P.TouchShare
		local markerTime = (eagle :: any).markerTime
		if typeof(markerTime) == "function" then
			local ok, value = pcall(markerTime, eagle, "Aerie_PerchLand", "touch")
			if ok and typeof(value) == "number" and finiteNumber(value) and value > 0 then
				touchAt = value
			end
		end
		local landStart = os.clock()
		local function ride(): CFrame
			local k = math.clamp((os.clock() - landStart) / touchAt, 0, 1)
			return perchRoot() * CFrame.new(P.PerchFrom * (1 - easeOut(k)))
		end
		local followFn = eagle.follow
		if followFn then
			followFn(eagle, ride)
		else
			-- No follow on this actor: settle on the perch once (it will not ride Cairn's breathing).
			eagle:moveTo(perchRoot(), touchAt, Enum.EasingStyle.Quad)
		end
		if not sleep(st, perchLen) then
			return
		end
		idle(eagle, "Aerie")

		-- Beats: Aerie looks around, then Cairn flicks its ears, alternating.
		local random = Random.new()
		local eaglesTurn = true
		while sleep(st, P.BeatEvery + random:NextNumber(-P.BeatJitter, P.BeatJitter)) do
			if eaglesTurn then
				local seconds = math.min(play(eagle, P.LookClip), P.BeatMax)
				if not sleep(st, seconds) then
					return
				end
				idle(eagle, "Aerie")
			else
				local clip = if isBaked(cairn, P.EarFlickClip) then P.EarFlickClip else P.EarFlickFallback
				local seconds = math.min(play(cairn, clip), P.BeatMax)
				if not sleep(st, seconds) then
					return
				end
				idle(cairn, "Cairn")
			end
			eaglesTurn = not eaglesTurn
		end
	end)
	return makeHandle(st)
end

--- Look A against look B of one companion. Returns at once.
function CompanionVignettes.rivals(id: string, parent: Instance, at: CFrame): Handle
	local known = companionId(id)
	if not known then
		warn("[CompanionVignettes] rivals: unknown companion " .. tostring(id))
		return deadHandle()
	end
	if not validPlace(parent, at, "rivals") then
		return deadHandle()
	end
	local R = TUNING.Rivals
	local looks = VARIANTS[known] or { "A" }
	local lookA = looks[1] or "A"
	local lookB = looks[2] or lookA
	local st: State = { dead = false, spawning = false, actors = {}, connections = {}, thread = nil }
	local center = at.Position
	local forward = standing(center, at.LookVector)
	local right = forward.RightVector

	start(st, parent, "rivals", function()
		local random = Random.new()
		if known == "Aerie" then
			-- Side by side, facing forward; A on the left. Both are built out of sight, then placed together.
			local parked = forward * CFrame.new(TUNING.SpawnPark)
			local a = spawnActor(st, known, lookA, parent, parked, nil)
			local b = a and spawnActor(st, known, lookB, parent, parked, nil)
			if not a or not b then
				return
			end
			local half = heightOf(a) * R.EagleSpacing / 2
			local homeA = forward - right * half
			local homeB = forward + right * half
			a:moveTo(homeA, 0)
			b:moveTo(homeB, 0)
			idle(a, known)
			idle(b, known)
			local turn = math.rad(R.TurnDegrees)
			while sleep(st, R.LookEvery + random:NextNumber(-R.LookJitter, R.LookJitter)) do
				-- Turn toward each other (A turns right, B turns left), look, turn back.
				a:moveTo(homeA * CFrame.Angles(0, -turn, 0), R.TurnSeconds)
				b:moveTo(homeB * CFrame.Angles(0, turn, 0), R.TurnSeconds)
				if not sleep(st, R.TurnSeconds) then
					return
				end
				local seconds = math.max(play(a, R.LookClip), play(b, R.LookClip))
				if not sleep(st, seconds + R.LookHold) then
					return
				end
				idle(a, known)
				idle(b, known)
				a:moveTo(homeA, R.TurnSeconds)
				b:moveTo(homeB, R.TurnSeconds)
			end
			return
		end

		-- Face to face along at.RightVector; A on the left looking right, B on the right looking left.
		local parked = standing(center, right) * CFrame.new(TUNING.SpawnPark)
		local a = spawnActor(st, known, lookA, parent, parked, nil)
		local b = a and spawnActor(st, known, lookB, parent, parked, nil)
		if not a or not b then
			return
		end
		local half = math.max(lengthOf(a) / 2 + R.NoseGap / 2, R.MinHalfGap)
		a:moveTo(standing(center - right * half, right), 0)
		b:moveTo(standing(center + right * half, -right), 0)
		if known == "Cairn" then
			play(a, R.FaceOffClip, { loop = true })
			idle(b, known)
			if not sleep(st, R.FaceOffPhase) then
				return
			end
			play(b, R.FaceOffClip, { loop = true })
			-- The loops run on their own; this thread only watches for the vignette going away.
			while sleep(st, math.huge) do
			end
			return
		end
		idle(a, known)
		idle(b, known)
		local action = R.Actions[known]
		if not action then
			while sleep(st, math.huge) do
			end
			return
		end
		local turnA = true
		while sleep(st, R.ActionEvery + random:NextNumber(-R.ActionJitter, R.ActionJitter)) do
			local actor = if turnA then a else b
			local seconds = math.min(play(actor, action), R.ActionMax)
			if not sleep(st, seconds) then
				return
			end
			idle(actor, known)
			turnA = not turnA
		end
	end)
	return makeHandle(st)
end

return CompanionVignettes
