--!nocheck
-- Smoke test for the companion unlock cinematics (src/client/Cinematics, src/client/UI/RarityReveal.luau).
-- Run from the repo root: lune run tools/blackline/cinematic-smoke.luau
--
-- 1. Static: CinematicConfig clips and markers are sane; the client cinematic modules never reference a
--    damage / score / kill remote (no FireServer / InvokeServer at all, no Net except the CinematicCue
--    listener); no look or tier name says male / female.
-- 2. Director dry run: the real UnlockCinematic (and CompanionVignettes) on a virtual clock, with recording
--    stand-ins for CreatureActor, StandIns, CinematicStage and RarityReveal. Every clip the timelines play and
--    every marker they ask for must exist in CinematicConfig.Clips; each timeline (fade included) must end
--    within CinematicConfig.Stage.MaxSeconds without the watchdog, and leave nothing behind.
-- 3. The real CinematicStage: open(), a few calls, close() twice (idempotent), everything restored.
-- Exits 1 on any failure.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local rb = require("@lune/roblox")
local process = require("@lune/process")

local V3, CF, Color3, Enum, Instance = rb.Vector3, rb.CFrame, rb.Color3, rb.Enum, rb.Instance

local failures, checks = 0, 0
local function check(cond: any, label: string)
	checks += 1
	if not cond then
		failures += 1
		print("FAIL " .. label)
	end
end
local function read(path: string): string
	return (fs.readFile(path):gsub("\r\n", "\n"))
end

----------------------------------------------------------------------------------------------------
-- Virtual clock and task scheduler (deterministic; a 25 s cinematic runs in well under a second)

local now = 0
local seq = 0
local queue: { { t: number, n: number, thread: thread, args: { any }, token: number? } } = {}
local waitToken: { [thread]: number } = setmetatable({}, { __mode = "k" })
local cancelled: { [thread]: boolean } = setmetatable({}, { __mode = "k" })
local schedulerErrors: { string } = {}

local function push(t: number, thread: thread, args: { any }, token: number?)
	seq += 1
	table.insert(queue, { t = t, n = seq, thread = thread, args = args, token = token })
end
local function resume(thread: thread, ...)
	if cancelled[thread] or coroutine.status(thread) ~= "suspended" then
		return
	end
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		table.insert(schedulerErrors, tostring(err))
		print("  thread error: " .. tostring(err))
	end
end
local T = {}
function T.spawn(f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	waitToken[thread] = nil
	resume(thread, ...)
	return thread
end
function T.defer(f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	push(now, thread, table.pack(...))
	return thread
end
function T.delay(d, f, ...)
	local thread = if type(f) == "thread" then f else coroutine.create(f)
	push(now + math.max(tonumber(d) or 0, 0), thread, table.pack(...))
	return thread
end
function T.wait(d)
	local thread = coroutine.running()
	local start = now
	seq += 1
	waitToken[thread] = seq
	push(now + math.max(tonumber(d) or 0, 1 / 60), thread, {}, seq)
	coroutine.yield()
	return now - start
end
function T.cancel(thread)
	cancelled[thread] = true
	pcall(coroutine.close, thread)
end
-- Runs every due thread until `untilT` (or until stop() returns true).
local function advance(untilT: number, stop: (() -> boolean)?)
	while true do
		if stop and stop() then
			return
		end
		local best, bestI = nil, nil
		for i, e in queue do
			if not best or e.t < best.t or (e.t == best.t and e.n < best.n) then
				best, bestI = e, i
			end
		end
		if not best or best.t > untilT then
			now = math.max(now, untilT)
			return
		end
		table.remove(queue, bestI)
		now = math.max(now, best.t)
		if best.token == nil or waitToken[best.thread] == best.token then
			if best.token then
				waitToken[best.thread] = nil
			end
			resume(best.thread, table.unpack(best.args, 1, best.args.n))
		end
	end
end
local clockOs = setmetatable({ clock = function()
	return now
end }, { __index = os })

-- Signals on the virtual scheduler
local function signal()
	local s = { cbs = {} }
	function s:Connect(fn)
		local c = { Connected = true }
		function c:Disconnect()
			c.Connected = false
			s.cbs[c] = nil
		end
		s.cbs[c] = fn
		return c
	end
	function s:Once(fn)
		local c
		c = s:Connect(function(...)
			c:Disconnect()
			fn(...)
		end)
		return c
	end
	function s:Fire(...)
		local list = {}
		for _, fn in s.cbs do
			table.insert(list, fn)
		end
		for _, fn in list do
			T.spawn(fn, ...)
		end
	end
	function s:Wait()
		local thread = coroutine.running()
		local c
		c = s:Connect(function(...)
			c:Disconnect()
			T.spawn(thread, ...)
		end)
		return coroutine.yield()
	end
	return s
end
local function count(s): number
	local n = 0
	for _ in s.cbs do
		n += 1
	end
	return n
end

----------------------------------------------------------------------------------------------------
-- 1. Static checks

local config = luau.load(read("src/shared/CinematicConfig.luau"), { debugName = "CinematicConfig", environment = table.clone(rb), injectGlobals = true })()
local CLIPS, FPS = config.Clips, config.Fps
check(FPS == 30, "CinematicConfig.Fps is 30")
for id, clips in CLIPS do
	for name, info in clips do
		check(type(info.frames) == "number" and info.frames >= 2 and info.frames <= 256, id .. "/" .. name .. " frame count")
		check(type(info.loop) == "boolean", id .. "/" .. name .. " loop flag")
		for marker, frame in info.markers do
			check(type(frame) == "number" and frame >= 0 and frame < info.frames, id .. "/" .. name .. " marker " .. marker .. " inside the clip")
		end
	end
end
for id, looks in config.Variants do
	check(#looks >= 1 and looks[1] == "A", id .. ": look A first")
	check(CLIPS[id] ~= nil, id .. ": has a clip table")
end
for _, tbl in { config.LookNames, config.RevealTier } do
	for _, text in tbl do
		check(not string.find(string.lower(text), "male", 1, true), "no male / female in '" .. text .. "'")
	end
end
check(config.Stage.MaxSeconds > 0 and config.Stage.SkipAfterSeconds < config.Stage.MaxSeconds, "stage timings")

-- DataService keeps a saved look only for an owned companion with that look (the real block, run alone).
do
	local data = read("src/server/Systems/DataService.luau")
	local block = assert(string.match(data, "\t%-%- %[Cinematic%] Companion looks:.-\n(.-)\t%-%- Wishlist:"), "DataService look block")
	local sanitize = luau.load("local raw, profile, CinematicConfig, Progression = ...\n" .. block, { debugName = "looks" })
	local owns = { owns = function(owned, id) return owned[id] == true end }
	local raw = { equipped = { ["look:Cairn"] = "B", ["look:Aerie"] = "B", ["look:Buoy"] = "B", ["look:Bogus"] = "B", ["look:Brineback"] = "A", tracer = "x" } }
	local profile = { owned = { pet_Cairn = true, pet_Buoy = true, pet_Brineback = true }, equipped = {} }
	sanitize(raw, profile, config, owns)
	check(profile.equipped["look:Cairn"] == "B", "DataService: owned Cairn keeps look B")
	check(profile.equipped["look:Aerie"] == nil, "DataService: unowned Aerie look dropped")
	check(profile.equipped["look:Buoy"] == nil and profile.equipped["look:Bogus"] == nil, "DataService: unknown looks / ids dropped")
	check(profile.equipped["look:Brineback"] == nil, "DataService: the default look is not stored")
end

-- The client cinematic modules never reach a gameplay remote.
local CLIENT_FILES = {
	"src/client/Cinematics/CinematicStage.luau",
	"src/client/Cinematics/CompanionVignettes.luau",
	"src/client/Cinematics/CreatureActor.luau",
	"src/client/Cinematics/StandIns.luau",
	"src/client/Cinematics/UnlockCinematic.luau",
	"src/client/UI/RarityReveal.luau",
	"src/client/Controllers/CinematicController.luau",
}
local FORBIDDEN = {
	"FireServer", "InvokeServer", "FireAllClients", "WeaponFire", "WeaponMelee", "MeleeAbility", "GadgetUse",
	"DroneFire", "BikeFire", "HitConfirm", "Damaged", "KillFeed", "Eliminated", "KillCounted", "hazardDamage",
	"TakeDamage", "ShopBuy", "RewardSystem", "StatsSystem", "CrosswireState", "leaderstats",
}
for _, path in CLIENT_FILES do
	local source = read(path)
	local code = string.gsub(source, "%-%-[^\n]*", "") -- comments may name them
	for _, word in FORBIDDEN do
		check(not string.find(code, word, 1, true), path .. " never references " .. word)
	end
	for event in string.gmatch(code, "Net%.event%(%s*\"(%w+)\"") do
		check(event == "CinematicCue", path .. " listens only to CinematicCue (found " .. event .. ")")
	end
	check(not string.find(code, "Humanoid:TakeDamage", 1, true) and not string.find(code, "%.Health%s*="), path .. " never sets Health")
end
print(string.format("static: %d checks", checks))

----------------------------------------------------------------------------------------------------
-- 2. Director dry run with recording stand-ins

local warnings: { string } = {}
local function hwarn(...)
	local parts = {}
	for i = 1, select("#", ...) do
		table.insert(parts, tostring((select(i, ...))))
	end
	table.insert(warnings, table.concat(parts, " "))
	print("  warn: " .. table.concat(parts, " "))
end

local heartbeat = signal()
local function pumpHeartbeat()
	local thread
	thread = coroutine.create(function()
		while true do
			local dt = T.wait(1 / 30)
			heartbeat:Fire(dt)
		end
	end)
	T.spawn(thread)
end
pumpHeartbeat()

local pivots = setmetatable({}, { __mode = "k" })
local extents = setmetatable({}, { __mode = "k" })
rb.implementMethod("Model", "GetExtentsSize", function(self)
	return extents[self] or V3.new(3, 5, 6)
end)
rb.implementMethod("Model", "GetBoundingBox", function(self)
	local size = extents[self] or V3.new(3, 5, 6)
	return (pivots[self] or CF.new()) * CF.new(0, size.Y / 2, 0), size
end)
rb.implementMethod("Model", "GetPivot", function(self)
	return pivots[self] or CF.new()
end)
rb.implementMethod("Model", "GetScale", function()
	return 1
end)
rb.implementMethod("ParticleEmitter", "Emit", function() end)
local destroying = setmetatable({}, { __mode = "k" })
rb.implementProperty("Folder", "Destroying", function(self)
	local s = destroying[self]
	if not s then
		s = signal()
		destroying[self] = s
	end
	return s
end)
local InstanceShim = {
	new = function(class)
		if class == "BindableEvent" then
			local b = { Event = signal() }
			function b:Fire(...)
				b.Event:Fire(...)
			end
			function b:Destroy() end
			return b
		end
		return Instance.new(class)
	end,
}

local playerGui = Instance.new("Folder")
local player = { GetAttribute = function() return nil end, FindFirstChildOfClass = function() return playerGui end }
local services = {
	Debris = { AddItem = function(_, inst, t)
		T.delay(t, function()
			pcall(function()
				inst:Destroy()
			end)
		end)
	end },
	GuiService = {},
	Players = { LocalPlayer = player },
	RunService = { Heartbeat = heartbeat },
	TweenService = { Create = function(_, inst, _info, props)
		local t = { Completed = signal() }
		function t:Play()
			for k, v in props do
				inst[k] = v
			end
			T.delay(0, function()
				t.Completed:Fire()
			end)
		end
		function t:Cancel() end
		return t
	end },
}
local function token(name)
	return { __token = name }
end
services.ReplicatedStorage = { CrosswireShared = { CinematicConfig = token("CinematicConfig") } }
local folder = { CreatureActor = token("CreatureActor"), StandIns = token("StandIns"), CinematicStage = token("CinematicStage") }
folder.Parent = { UI = { RarityReveal = token("RarityReveal") }, Util = { Sfx = token("Sfx") } }
local mocks: { [string]: any } = { CinematicConfig = config }
local workspaceMock = { BulkMoveTo = function(_, parts, cfs)
	for i, p in parts do
		p.CFrame = cfs[i]
	end
end }
local function load(path: string, name: string)
	local env = table.clone(rb)
	env.game = { GetService = function(_, n)
		return assert(services[n], "no stand-in service " .. tostring(n))
	end }
	env.workspace = workspaceMock
	env.script = { Parent = folder }
	env.require = function(tk)
		return assert(mocks[tk.__token], "require of unknown module " .. tostring(tk.__token))
	end
	env.task = T
	env.os = clockOs
	env.warn = hwarn
	env.Instance = InstanceShim
	env.TweenInfo = { new = function(...)
		return { ... }
	end }
	env.Random = { new = function()
		return { NextNumber = function(_, a, b)
			return (a or 0) + math.random() * ((b or 1) - (a or 0))
		end, NextInteger = function(_, a, b)
			return math.random(a, b)
		end }
	end }
	return luau.load(read(path), { debugName = name, environment = env, injectGlobals = true })()
end

-- Call log
type Use = { id: string, clip: string, marker: string? }
local played: { Use } = {}
local markers: { Use } = {}
local log: { string } = {}
local function note(what: string)
	table.insert(log, what)
end
local function seen(pattern: string): boolean
	for _, line in log do
		if string.find(line, pattern) then
			return true
		end
	end
	return false
end
local function countOf(pattern: string): number
	local n = 0
	for _, line in log do
		if string.find(line, pattern) then
			n += 1
		end
	end
	return n
end

mocks.Sfx = { play = function(name)
	note("sfx " .. tostring(name))
end }

local HEIGHT = { Cairn = 6.5, Aerie = 4.5, Buoy = 4.4, Brineback = 4.0, Frostfang = 5.5, Anubis = 5.5 }
local live = { actors = 0, standIns = 0, reveals = 0, stages = 0 }
local function markerFrame(id: string, clip: string, marker: string): number?
	local info = CLIPS[id] and CLIPS[id][clip]
	if not info then
		return nil
	end
	if info.markers[marker] then
		return info.markers[marker]
	end
	local best = nil
	for name, frame in info.markers do
		if string.sub(name, 1, #marker) == marker and (best == nil or frame < best) then
			best = frame
		end
	end
	return best
end
mocks.CreatureActor = { spawn = function(id, look, parent, at, height)
	assert(typeof(at) == "CFrame" and typeof(parent) == "Instance", "actor spawn arguments")
	T.wait(0.05)
	local model = Instance.new("Model")
	model.Name = id .. look
	model.Parent = parent
	local h = height or HEIGHT[id]
	extents[model] = V3.new(h * 0.6, h, h * 1.3)
	live.actors += 1
	note("actor.spawn " .. id .. " " .. look)
	local a = { id = id, look = look, height = h, model = model, root = at, dead = false, speed = 1 }
	local function root()
		if a.followFn then
			local ok, cf = pcall(a.followFn)
			if ok then
				return cf
			end
		end
		return a.root
	end
	function a:play(clip, opts)
		assert(not a.dead, "play on a destroyed actor")
		local speed = (opts and opts.speed) or 1
		assert(speed > 0 and speed == speed, "bad clip speed")
		a.speed = speed
		table.insert(played, { id = id, clip = clip })
		note("actor.play " .. id .. " " .. clip)
		local info = CLIPS[id] and CLIPS[id][clip]
		return (if info then (info.frames - 1) / FPS else 1.5) / speed
	end
	function a:markerTime(clip, marker)
		table.insert(markers, { id = id, clip = clip, marker = marker })
		local frame = markerFrame(id, clip, marker)
		return if frame then frame / FPS / a.speed else nil
	end
	function a:clipLength(clip)
		local info = CLIPS[id] and CLIPS[id][clip]
		return if info then (info.frames - 1) / FPS else 1.5
	end
	function a:isBaked(clip)
		return CLIPS[id] ~= nil and CLIPS[id][clip] ~= nil
	end
	function a:moveTo(cf, s)
		assert(typeof(cf) == "CFrame" and s == s, "moveTo arguments")
		local p = cf.Position
		assert(p.X == p.X and p.Y == p.Y and p.Z == p.Z, "moveTo NaN")
		a.followFn = nil
		a.root = cf
		pivots[model] = cf
	end
	function a:follow(fn)
		a.followFn = fn
	end
	function a:pivot()
		return root()
	end
	function a:socket(name)
		local r = root()
		if name == "AntlerTip" then
			return r * CF.new(0, h * 1.05, -h * 0.35)
		elseif name == "Talons" then
			return r * CF.new(0, h * 0.1, 0)
		elseif name == "Mouth" then
			return r * CF.new(0, h * 0.6, -h * 0.6)
		end
		return r * CF.new(0, h * 0.8, -h * 0.4)
	end
	function a:destroy()
		if not a.dead then
			a.dead = true
			live.actors -= 1
			model:Destroy()
		end
	end
	return a
end }

mocks.StandIns = {
	Gravity = 80,
	preload = function() end,
	spawn = function(parent, at, look)
		assert(typeof(at) == "CFrame", "stand-in at")
		local model = Instance.new("Model")
		model.Parent = parent
		pivots[model] = at
		extents[model] = V3.new(2, 5.5, 1)
		live.standIns += 1
		note("standin.spawn " .. look)
		local s = { model = model, height = 5.5, dead = false, body = at.Position + V3.new(0, 2.75, 0) }
		function s:hit(dir, strength)
			assert(typeof(dir) == "Vector3" and strength >= 0 and strength <= 20, "hit arguments")
			note("standin.hit")
		end
		function s:launch(v, spin, floorY)
			assert(typeof(v) == "Vector3" and typeof(spin) == "Vector3", "launch arguments")
			note("standin.launch" .. (if floorY then " floor" else ""))
			if floorY and s.landed then
				local cb = s.landed
				T.delay(0.6, function()
					if not s.dead then
						cb(V3.new(s.body.X, floorY, s.body.Z))
					end
				end)
			end
		end
		function s:stop() end
		function s:attach(fn)
			assert(typeof(fn()) == "CFrame", "attach getter")
			note("standin.attach")
		end
		function s:detach()
			note("standin.detach")
		end
		function s:knockOut()
			note("standin.knockOut")
		end
		function s:center()
			return s.body
		end
		function s:onLanded(cb)
			s.landed = cb
		end
		function s:destroy()
			if not s.dead then
				s.dead = true
				live.standIns -= 1
				model:Destroy()
			end
		end
		return s
	end,
}

local stageRef
mocks.CinematicStage = { open = function()
	live.stages += 1
	local root = Instance.new("Model")
	local st = { root = root, origin = CF.new(config.Stage.Origin), skips = {}, closed = false }
	local function rec(name)
		return function(_, ...)
			local args = { ... }
			if name == "shot" then
				local to, secs = args[2], args[3]
				assert(typeof(to) == "CFrame" and secs == secs and secs >= 0, "shot arguments")
			elseif name == "beam" then
				assert(typeof(args[1]()) == "Vector3" and typeof(args[2]()) == "Vector3", "beam getters")
			elseif name == "follow" then
				assert(typeof(args[1]()) == "Vector3", "follow getter")
			end
			note("stage." .. name .. (if name == "sky" then " " .. tostring(args[1]) else "") .. (if st.closed then " AFTER-CLOSE" else ""))
		end
	end
	for _, m in { "shot", "follow", "shake", "flash", "sky", "lavaSplash", "shockRing", "beam", "crack" } do
		st[m] = rec(m)
	end
	function st:volcano()
		note("stage.volcano")
		return config.Stage.Origin + V3.new(85, -29, -85)
	end
	function st:prop(kind, at)
		note("stage.prop " .. kind)
		local m = Instance.new("Model")
		m.Parent = root
		pivots[m] = at
		extents[m] = V3.new(18, 11, 2.2)
		return m
	end
	function st:onSkip(cb)
		table.insert(st.skips, cb)
	end
	function st:close()
		if not st.closed then
			st.closed = true
			live.stages -= 1
			note("stage.close")
			root:Destroy()
		end
	end
	function st:isOpen()
		return not st.closed
	end
	stageRef = st
	return st
end }

mocks.RarityReveal = {
	infoFor = function(id, look)
		return { id = id, displayName = id, tier = config.RevealTier[id], look = look or "A", stats = {}, skills = {}, accent = Color3.new(1, 1, 1) }
	end,
	show = function(info)
		live.reveals += 1
		note("reveal.show " .. info.id)
		local r = { dead = false }
		function r:badge()
			note("reveal.badge")
			return 0.7
		end
		function r:banner()
			note("reveal.banner")
			return 0.42
		end
		function r:stats()
			note("reveal.stats")
			return 1
		end
		function r:hide() end
		function r:destroy()
			if not r.dead then
				r.dead = true
				live.reveals -= 1
			end
		end
		return r
	end,
}

local UnlockCinematic = load("src/client/Cinematics/UnlockCinematic.luau", "UnlockCinematic")
local CompanionVignettes = load("src/client/Cinematics/CompanionVignettes.luau", "CompanionVignettes")

local function leaks(label: string)
	check(live.actors == 0, label .. ": no actors left (" .. live.actors .. ")")
	check(live.standIns == 0, label .. ": no stand-ins left (" .. live.standIns .. ")")
	check(live.reveals == 0, label .. ": reveal destroyed")
	check(live.stages == 0, label .. ": stage closed")
	check(count(heartbeat) <= 1, label .. ": heartbeat connections released (" .. count(heartbeat) .. ")")
	check(countOf("AFTER%-CLOSE") == 0, label .. ": no stage calls after close")
end

-- Plays one cinematic on the virtual clock; returns its length in seconds.
local function runOne(id: string, look: string?): number
	table.clear(log)
	table.clear(warnings)
	local started = now
	local finished: number? = nil
	T.spawn(function()
		UnlockCinematic.play(id, look)
		finished = now
	end)
	advance(now + 120, function()
		return finished ~= nil
	end)
	advance(now + 3) -- the fade back and Debris timers
	check(finished ~= nil, id .. " " .. tostring(look) .. ": finished")
	return (finished or now) - started
end

local EXPECT = {
	Cairn = { "stage.sky reveal", "reveal.badge", "reveal.banner", "Cairn_SkyDescend_Land", "Cairn_UnlockRoar", "Cairn_SprintLoop", "Cairn_DoubleBite", "standin.knockOut", "Cairn_HornToss", "standin.launch", "Aerie_DiveGrab", "standin.attach", "stage.sky blueCutaway", "stage.sky volcano", "stage.volcano", "Aerie_Throw", "standin.launch floor", "stage.lavaSplash", "Aerie_PerchLand", "reveal.stats", "stage.close" },
	Aerie = { "Aerie_SkyDescend", "screech", "Aerie_RingLaunch", "stage.beam", "stage.prop wall", "Aerie_GroundSlam", "stage.crack", "stage.shockRing", "Aerie_LookAt", "reveal.stats", "stage.close" },
	Buoy = { "HeadScan", "reveal.stats", "stage.close" },
	Brineback = { "brineback_stomp", "stage.shockRing", "reveal.stats", "stage.close" },
	Frostfang = { "Howl", "Run", "Bite", "Ability", "stage.shockRing", "reveal.stats", "stage.close" },
	Anubis = { "Howl", "Run", "Bite", "Ability", "stage.shockRing", "reveal.stats", "stage.close" },
}
local lengths: { string } = {}
for _, id in { "Cairn", "Aerie", "Buoy", "Brineback", "Frostfang", "Anubis" } do
	for _, look in config.Variants[id] do
		local took = runOne(id, look)
		table.insert(lengths, string.format("%s %s %.1f s", id, look, took))
		check(took > 5 and took <= config.Stage.MaxSeconds, string.format("%s %s: length %.2f s within MaxSeconds %d", id, look, took, config.Stage.MaxSeconds))
		check(#warnings == 0, id .. " " .. look .. ": no warnings")
		check(seen("actor.spawn " .. id .. " " .. look), id .. " " .. look .. ": hero spawned in that look")
		for _, pattern in EXPECT[id] do
			check(seen(pattern), id .. " " .. look .. ": saw " .. pattern)
		end
		if id == "Cairn" then
			check(countOf("standin.spawn") == 3 and countOf("stage.lavaSplash") == 1, "Cairn: three stand-ins, one lava splash")
		end
		leaks(id .. " " .. look)
	end
end
print("timelines: " .. table.concat(lengths, ", "))

-- Every clip and marker a timeline used exists in CinematicConfig.
local unknownClips, unknownMarkers = {}, {}
for _, use in played do
	if not (CLIPS[use.id] and CLIPS[use.id][use.clip]) then
		unknownClips[use.id .. "/" .. use.clip] = true
	end
end
for _, use in markers do
	if not markerFrame(use.id, use.clip, use.marker :: string) then
		unknownMarkers[use.id .. "/" .. use.clip .. "@" .. tostring(use.marker)] = true
	end
end
-- Asked for, but not exported: the director has a documented share fallback (CinematicConfig note).
local UNMARKED_OK = { ["Aerie/Aerie_SkyDescend@touch"] = true, ["Aerie/Aerie_SkyDescend@contact"] = true }
for key in unknownClips do
	check(false, "timeline clip missing from CinematicConfig.Clips: " .. key)
end
for key in unknownMarkers do
	if UNMARKED_OK[key] then
		print("  note: " .. key .. " has no exported marker (share fallback)")
	else
		check(false, "timeline marker missing from CinematicConfig.Clips: " .. key)
	end
end
print(string.format("clips used: %d plays, %d marker lookups", #played, #markers))

-- A skip ends promptly and cleans up.
do
	table.clear(log)
	local done = nil
	local started = now
	T.spawn(function()
		UnlockCinematic.play("Cairn", "B")
		done = now
	end)
	advance(now + 6)
	for _, cb in stageRef.skips do
		T.spawn(cb)
	end
	advance(now + 10, function()
		return done ~= nil
	end)
	advance(now + 3)
	check(done ~= nil and done - started < 7.5, "skip at 6 s ends the cinematic promptly")
	leaks("skip")
end

-- The vignettes: clips they play (reported), and destroy leaves nothing.
do
	table.clear(played)
	table.clear(warnings)
	local parent = Instance.new("Folder")
	local handles = {
		CompanionVignettes.partner(parent, CF.new(10, 0, 5), { Cairn = "B", Aerie = "B" }),
		CompanionVignettes.rivals("Cairn", parent, CF.new(-10, 0, 5)),
		CompanionVignettes.rivals("Aerie", parent, CF.new(0, 0, 20)),
	}
	advance(now + 20)
	check(seen("actor.spawn Cairn B") and seen("actor.spawn Aerie B"), "partner uses the looks it was given")
	check(live.actors == 6, "vignettes: six actors live (" .. live.actors .. ")")
	local procedural = {}
	for _, use in played do
		if not (CLIPS[use.id] and CLIPS[use.id][use.clip]) then
			procedural[use.id .. "/" .. use.clip] = true
		end
	end
	for key in procedural do
		print("  note: vignette clip " .. key .. " is not in CinematicConfig.Clips (CreatureActor plays a procedural fallback)")
	end
	for _, h in handles do
		h:destroy()
		h:destroy()
	end
	advance(now + 1)
	check(live.actors == 0, "vignettes: destroy (twice) removed every actor")
	check(#warnings == 0, "vignettes: no warnings")
end

----------------------------------------------------------------------------------------------------
-- The trigger: CinematicController waits for the HQ, replays a cut cinematic, plays dev replays at once.
do
	local attrs, attrSignals = {}, {}
	local function attrSignal(name)
		attrSignals[name] = attrSignals[name] or signal()
		return attrSignals[name]
	end
	local cuePlayer = {
		GetAttribute = function(_, k) return attrs[k] end,
		GetAttributeChangedSignal = function(_, k) return attrSignal(k) end,
	}
	local function setAttr(k, v)
		attrs[k] = v
		attrSignal(k):Fire()
	end
	local cue = signal()
	local plays, cancels, partners = {}, 0, 0
	local playing = nil
	local fakeUnlock = {
		play = function(id, look)
			table.insert(plays, { id = id, look = look, at = now })
			local me = {}
			playing = me
			local finish = now + 5
			while now < finish and playing == me do
				T.wait(0.1)
			end
			playing = nil
		end,
		cancelAll = function()
			cancels += 1
			playing = nil
		end,
		isPlaying = function() return playing ~= nil end,
	}
	local fakeVignettes = {
		partner = function()
			partners += 1
			return { destroy = function() end, isAlive = function() return true end }
		end,
		rivals = function()
			return { destroy = function() end, isAlive = function() return true end }
		end,
	}
	local place = Instance.new("DataModel")
	local ws = place:GetService("Workspace")
	local function holder(children)
		return { WaitForChild = function(_, n) return assert(children[n], n) end }
	end
	local sharedHolder = holder({ Net = "NET", CinematicConfig = "CFG" })
	sharedHolder.Net, sharedHolder.CinematicConfig = "NET", "CFG"
	local cinematics = holder({ UnlockCinematic = "UNLOCK", CompanionVignettes = "VIG" })
	local env = table.clone(rb)
	env.game = { GetService = function(_, n)
		if n == "Players" then
			return { LocalPlayer = cuePlayer }
		elseif n == "ReplicatedStorage" then
			return holder({ CrosswireShared = sharedHolder })
		end
		error("service " .. n)
	end }
	env.workspace = ws
	env.task = T
	env.os = clockOs
	env.warn = hwarn
	env.script = { Parent = { Parent = holder({ Cinematics = cinematics }) } }
	env.require = function(m)
		if m == "NET" then
			return { event = function(name)
				assert(name == "CinematicCue", "controller uses only CinematicCue")
				return { OnClientEvent = cue }
			end }
		elseif m == "CFG" then
			return config
		elseif m == "UNLOCK" then
			return fakeUnlock
		elseif m == "VIG" then
			return fakeVignettes
		end
		error("unexpected require " .. tostring(m))
	end
	local controller = luau.load(read("src/client/Controllers/CinematicController.luau"), { debugName = "CinematicController", environment = env, injectGlobals = true })()
	setAttr("FlowState", "InMatch")
	controller.init()
	T.spawn(controller.start)
	cue:Fire("unlock", "Cairn", "B")
	cue:Fire("unlock", "Dragon", "A")
	cue:Fire(42, "Cairn")
	cue:Fire("unlock", "Aerie", "female")
	advance(now + 3)
	check(#plays == 0, "trigger: a purchase during a match waits")
	setAttr("FlowState", "HQ")
	advance(now + 1)
	check(#plays == 1 and plays[1].id == "Cairn" and plays[1].look == "B", "trigger: plays Cairn B back in the HQ")
	setAttr("FlowState", "Briefing")
	advance(now + 0.5)
	check(cancels == 1, "trigger: a match start cuts the cinematic")
	advance(now + 3)
	check(#plays == 1, "trigger: nothing plays outside the HQ")
	setAttr("FlowState", "HQ")
	advance(now + 7)
	check(#plays >= 2 and plays[2].id == "Cairn", "trigger: the cut cinematic plays again in the HQ")
	advance(now + 8)
	check(#plays == 3 and plays[3].id == "Aerie" and plays[3].look == nil, "trigger: queued Aerie (bad look dropped) plays next; unknown ids ignored")
	setAttr("FlowState", "InMatch")
	cue:Fire("replay", "Buoy", "A")
	advance(now + 1)
	check(#plays == 4 and plays[4].id == "Buoy", "trigger: /cwunlock replays at once anywhere")
	advance(now + 6)
	cue:Fire("unlock", "Brineback", "A")
	cue:Fire("replay", "Cairn", "A")
	advance(now + 1)
	check(#plays == 5 and plays[5].id == "Cairn", "trigger: a replay does not wait behind a purchase that waits for the HQ")
	advance(now + 6)
	check(#plays == 5, "trigger: the waiting purchase still waits outside the HQ")
	setAttr("FlowState", "HQ")
	advance(now + 7)
	check(#plays == 6 and plays[6].id == "Brineback", "trigger: and plays back in the HQ")
	setAttr("FlowState", "InMatch")
	setAttr("Owned", "pet_Cairn,pet_Aerie")
	advance(now + 2)
	check(partners == 0, "HQ vignette: hidden outside the HQ / without the HQ model")
	check(#warnings == 0, "trigger: no warnings")
end

----------------------------------------------------------------------------------------------------
-- 3. The real CinematicStage: open, use, close twice

do
	local place = Instance.new("DataModel")
	local Lighting = place:GetService("Lighting")
	local Workspace = place:GetService("Workspace")
	local UIS = place:GetService("UserInputService")
	local camera = Instance.new("Camera")
	camera.Parent = Workspace
	Workspace.CurrentCamera = camera
	camera.CameraType = Enum.CameraType.Custom
	camera.FieldOfView = 70
	Lighting.ClockTime = 12.2
	UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
	UIS.MouseIconEnabled = false
	local gui = Instance.new("PlayerGui")
	local hud = Instance.new("ScreenGui")
	hud.Name = "HUD"
	hud.Enabled = true
	hud.Parent = gui
	local touch = Instance.new("ScreenGui")
	touch.Name = "TouchGui"
	touch.Enabled = true
	touch.Parent = gui
	local stagePlayer = {
		Name = "Tester",
		GetAttribute = function() return nil end,
		FindFirstChildOfClass = function(_, class) return if class == "PlayerGui" then gui else nil end,
		WaitForChild = function() return gui end,
	}
	local renderSteps, actions = {}, {}
	local core = { Chat = true, EmotesMenu = true }
	local stageServices = {
		ContextActionService = {
			BindActionAtPriority = function(_, name, fn) actions[name] = fn end,
			UnbindAction = function(_, name) actions[name] = nil end,
		},
		Debris = { AddItem = function() end },
		GuiService = { ReducedMotionEnabled = false },
		Lighting = Lighting,
		Players = { LocalPlayer = stagePlayer },
		ReplicatedStorage = { CrosswireShared = { CinematicConfig = "CFG" } },
		RunService = {
			BindToRenderStep = function(_, name, _priority, fn) renderSteps[name] = fn end,
			UnbindFromRenderStep = function(_, name) renderSteps[name] = nil end,
		},
		StarterGui = {
			GetCoreGuiEnabled = function(_, kind) return core[kind.Name] end,
			SetCoreGuiEnabled = function(_, kind, value) core[kind.Name] = value end,
		},
		TweenService = {
			Create = function(_, inst, _info, goals)
				local t = { PlaybackState = Enum.PlaybackState.Begin }
				function t:Play()
					for k, v in goals do
						inst[k] = v
					end
				end
				function t:Cancel() end
				return t
			end,
			GetValue = function(_, alpha) return alpha end,
		},
		UserInputService = UIS,
	}
	local Kit = {
		Colors = { Cyan = Color3.fromRGB(63, 208, 224) },
		scale = function(g)
			local s = Instance.new("UIScale")
			s.Parent = g
			return s
		end,
		button = function(parent, label, opts)
			local root = Instance.new("ImageButton")
			root.Name = opts.name or label
			root.Parent = parent
			return { root = root }
		end,
	}
	local env = table.clone(rb)
	env.game = { GetService = function(_, n) return assert(stageServices[n], n) end }
	env.workspace = Workspace
	env.os = clockOs
	env.task = T
	env.TweenInfo = { new = function(...) return { ... } end }
	env.Random = (function()
		return { new = function(seed)
			local state = (seed or 12345) % 2147483647
			local r = {}
			function r:NextNumber(a, b)
				state = (state * 48271) % 2147483647
				local x = state / 2147483647
				return if a == nil then x else a + (b - a) * x
			end
			function r:NextInteger(a, b)
				return math.floor(self:NextNumber(a, b + 1))
			end
			return r
		end }
	end)()
	local stageWarnings = 0
	env.warn = function(...)
		stageWarnings += 1
		print("  stage warn: " .. table.concat({ ... }, " "))
	end
	env.script = { Parent = { Parent = { UI = { Kit = "KIT" } } } }
	env.require = function(m)
		if m == "KIT" then
			return Kit
		elseif m == "CFG" then
			return config
		end
		error("unexpected require " .. tostring(m))
	end
	local CinematicStage = luau.load(read("src/client/Cinematics/CinematicStage.luau"), { debugName = "CinematicStage", environment = env, injectGlobals = true })()
	local stage = CinematicStage.open()
	check(stage:isOpen() and camera.CameraType == Enum.CameraType.Scriptable, "stage: open, camera scriptable")
	check(not hud.Enabled and not touch.Enabled, "stage: HUD and touch controls hidden")
	local origin = stage.origin
	stage:shot(nil, CF.lookAt(origin.Position + V3.new(0, 5, 20), origin.Position), 1, 50)
	stage:sky("blueCutaway")
	stage:shockRing(origin.Position, 18, Color3.new(1, 1, 1))
	local lava = stage:volcano()
	check(typeof(lava) == "Vector3", "stage: volcano returns the lava point")
	local wall = stage:prop("wall", origin * CF.new(9, 0, -24))
	stage:crack(wall, origin.Position + V3.new(9, 3, -24))
	for _ = 1, 30 do
		now += 1 / 60
		local step = renderSteps["CinematicStageCamera"]
		if step then
			step(1 / 60)
		end
	end
	local root = stage.root
	local ok1, err1 = pcall(stage.close, stage)
	local ok2, err2 = pcall(stage.close, stage)
	check(ok1, "stage: first close() ok " .. tostring(err1))
	check(ok2, "stage: second close() is a no-op " .. tostring(err2))
	check(not stage:isOpen() and not CinematicStage.isOpen(), "stage: closed")
	check(camera.CameraType == Enum.CameraType.Custom and math.abs(camera.FieldOfView - 70) < 1e-3, "stage: camera restored")
	check(hud.Enabled and touch.Enabled, "stage: HUD and touch controls restored")
	check(core.Chat == true and core.EmotesMenu == true, "stage: chat and emotes restored")
	check(math.abs(Lighting.ClockTime - 12.2) < 1e-3, "stage: lighting restored")
	check(UIS.MouseBehavior == Enum.MouseBehavior.LockCenter and UIS.MouseIconEnabled == false, "stage: mouse restored")
	check(root.Parent == nil, "stage: root destroyed")
	check(next(renderSteps) == nil and next(actions) == nil, "stage: render step and actions unbound")
	local ok3 = pcall(function()
		stage:shot(nil, CF.new(), 1)
		stage:shake(1, 1)
		stage:sky("day")
	end)
	check(ok3, "stage: methods after close do nothing")
	check(stageWarnings == 0, "stage: no warnings")
end

if #schedulerErrors > 0 then
	check(false, #schedulerErrors .. " thread error(s)")
end
print(string.format("cinematic-smoke: %d checks, %d failed", checks, failures))
process.exit(if failures == 0 then 0 else 1)
