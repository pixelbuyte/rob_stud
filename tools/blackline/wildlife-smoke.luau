local fs, luau, rb = require("@lune/fs"), require("@lune/luau"), require("@lune/roblox")
local function load(name)
	local e = table.clone(rb)
	e.require = function(m)
		return m
	end
	e.script = { Parent = { PortWildlife = _G.port } }
	return luau.load(fs.readFile("src/shared/" .. name .. ".luau"), { environment = e, injectGlobals = true })()
end
_G.port = load("PortWildlife")
local motion = load("PortMotion")
local models = load("PortFauna")
for _, id in { "Buoy", "Aerie", "Brineback", "Cairn", "Frostfang", "Anubis" } do
	local m = models.create(id, nil)
	assert(m.PrimaryPart)
	local hi, lo = -100, 100
	for i = 0, 540 do
		local cf = motion.sample(id, i / 20)
		hi = math.max(hi, cf.Y)
		lo = math.min(lo, cf.Y)
		assert(cf.X == cf.X)
	end
	print(id, #m:GetChildren(), lo, hi)
end
for _, path in fs.readDir("src/server/Systems") do
	if path == "PortWildlifeSystem.luau" then
		print(#luau.compile(fs.readFile("src/server/Systems/" .. path)))
	end
end
local pos = rb.Vector3.new(0, 1.75, 30)
local start, ready = motion.climb(pos, 0)
assert(not ready and start.Position == pos)
local top, done = motion.climb(pos, _G.port.ClimbTime)
assert(done and top.Y >= _G.port.RopeTop.Y)
local _, _, landed = motion.sample("Aerie", 27)
assert(landed)
local source = (fs.readFile("src/server/Systems/PortWildlifeSystem.luau"):gsub("\r\n", "\n")) -- CRLF checkouts (core.autocrlf)
local header = assert(source:match("local caught:.-local began%s*=%s*0"))
local ability = assert(source:match("local function eagle.-\nend\nlocal function buoy")):gsub("local function buoy", "")
local body = { Position = rb.Vector3.new(0, 3, 0), Parent = true, Anchored = false, CFrame = rb.CFrame.new(0, 3, 0) }
local model = {
	FindFirstChildOfClass = function()
		return nil
	end,
}
local hits = 0
local e = table.clone(rb)
e.cfg = _G.port
e.Damage = {
	damage = function(_, m, amount)
		assert(m == model and amount == 36)
		hits += 1
	end,
}
e.workspace = {
	Raycast = function()
		return nil
	end,
}
e.mark = function() end
e.nearby = function(_, _, _, visit)
	visit(model, body)
end
local eagle, drop =
	luau.load(header .. "\n" .. ability .. "\nreturn eagle,drop", { environment = e, injectGlobals = true })()
local cf = rb.CFrame.new()
local player = {
	GetAttribute = function()
		return 0
	end,
}
eagle(player, cf, 0)
assert(body.Anchored)
eagle(player, cf, 0.55)
assert(body.CFrame.Y > 11)
eagle(player, cf, 1.2)
assert(not body.Anchored and body.CFrame.Y == 3 and hits == 1)
eagle(player, cf, 2)
assert(not body.Anchored and hits == 1)
local test, cleanup =
	luau.load(header .. "\n" .. ability .. "\nreturn eagle,drop", { environment = e, injectGlobals = true })()
test(player, cf, 0)
cleanup()
assert(not body.Anchored and hits == 1)
print("Climb, landing, lift, single slam and cancellation passed")

local cfg = _G.port
local state =
	luau.load(header .. "\nreturn record,lose,level,scale,tally,ledgers", { environment = e, injectGlobals = true })
local track, lose, level, scale, tally, ledgers = state()
local a = track(10, "Cairn")
assert(not lose(a, 0, 0) and not lose(a, 0 / 0, 0) and not lose(a, math.huge, 0))
for death = 1, 3 do
	local now = death * 10
	assert(lose(a, a.hp, now))
	assert(a.lives == 3 - death and not lose(a, 50, now + 1))
	if death < 3 then
		a.hp = cfg.Health.Cairn
	end
end
assert(not lose(a, 1, 100) and track(10, "Cairn").lives == 0)
assert(track(10, "Buoy").lives == 3 and track(11, "Cairn").lives == 3)
table.clear(ledgers)
assert(track(10, "Cairn").lives == 3)
local clean = cfg.cleanXP({ Aerie = 1000, Buoy = 30.9, Cairn = -1, Brineback = 0 / 0, Bogus = 20 })
assert(clean.Aerie == 90 and clean.Buoy == 30 and clean.Cairn == 0 and not clean.Brineback and not clean.Bogus)
assert(not next(cfg.cleanXP(nil)))
assert(cfg.level(29) == 1 and cfg.level(30) == 2 and cfg.level(89) == 2 and cfg.level(90) == 3)
print("Three lives, cooldown, isolation, XP migration and progression passed")

----------------------------------------------------------------------------------------------------
-- [Cinematic] Companion skills (the PortWildlifeSystem skills block, loaded on its own with stand-ins)
-- and the non-counting kill gate (Gate + the StatsSystem / RewardSystem / AchievementSystem paths).
local V3, CF = rb.Vector3, rb.CFrame
local checks = 0
local function check(cond, what)
	if not cond then
		error("wildlife-smoke FAIL: " .. what, 2)
	end
	checks += 1
end
local function near(a, b, eps)
	return math.abs(a - b) <= (eps or 1e-6)
end
local function count(list, pred)
	local n = 0
	for _, item in list do
		if pred(item) then
			n += 1
		end
	end
	return n
end
local function first(list, pred)
	for _, item in list do
		if pred(item) then
			return item
		end
	end
	return nil
end
local function normal(path)
	return (fs.readFile(path):gsub("\r\n", "\n"))
end

local Config = load("Config")
local SK = Config.CompanionSkills
local CinematicConfig = load("CinematicConfig")
local gateSource = fs.readFile("src/server/Creator/Gate.luau")
local function freshGate()
	local g = luau.load(gateSource, { debugName = "Gate", environment = {}, injectGlobals = true })()
	g.setNonCountingSkills(CinematicConfig.NonCountingSkills)
	return g
end

-- Config, CinematicConfig and Net agree
for _, key in {
	"DoubleBiteRadius", "DoubleBiteShare", "HornTossRange", "HornTossDamage", "HornTossHeight", "HornTossSeconds",
	"HornTossCooldown", "RingRange", "RingTravelSeconds", "RingBreakRange", "RingHoldSeconds", "RingDamage",
	"RingCooldown", "SlamRadius", "SlamSearchRange", "SlamDiveSeconds", "SlamDamage", "SlamMaxCuts", "SlamDebrisPush",
	"SlamShake", "SlamShakeSeconds", "SlamCooldown", "GrabRange", "GrabSeconds", "CarrySpeed", "CarryMinSeconds",
	"CarryMaxSeconds", "DropHeight", "LavaSearchRadius", "LavaDropHeight", "DropDamage", "LavaDropDamage",
	"FallMaxSeconds", "TalonOffset", "ReturnSeconds", "VolcanoCooldown", "NonCountingTagSeconds", "FloorProbe",
	"RootLift", "RootLiftMin", "RootLiftMax",
} do
	local v = SK[key]
	check(type(v) == "number" and v == v and v > 0 and v < math.huge, "Config.CompanionSkills." .. key .. " is a positive number")
end
check(near(SK.SlamRadius / Config.Scale.StudsPerMeter, 5, 0.1), "the ground slam radius is 5 m")
check(
	SK.RingBreakRange >= SK.RingRange
		and SK.CarryMinSeconds <= SK.CarryMaxSeconds
		and SK.RootLiftMin <= SK.RootLift
		and SK.RootLift <= SK.RootLiftMax,
	"ranges and clamps are ordered"
)
local nonCounting = 0
for id, on in CinematicConfig.NonCountingSkills do
	check(on == true and type(Config.Hazards.KillerNames[id]) == "string", "non-counting skill " .. id .. " has a kill-feed name")
	nonCounting += 1
end
check(
	nonCounting == 3
		and CinematicConfig.NonCountingSkills.VolcanoDrop
		and CinematicConfig.NonCountingSkills.HornToss
		and CinematicConfig.NonCountingSkills.SkyLightning,
	"VolcanoDrop, HornToss and SkyLightning are the non-counting skills"
)
local netSource = normal("src/shared/Net.luau")
check(
	netSource:find('| "CompanionSkillFx"', 1, true) ~= nil and netSource:find('\t"CompanionSkillFx",', 1, true) ~= nil,
	"Net declares the CompanionSkillFx remote"
)

-- The skills block, alone
local skillsBlock = assert(
	source:match("(%-%- %[Cinematic%] Companion skills BEGIN.-)%-%- %[Cinematic%] Companion skills END"),
	"skills block markers"
)
local function newRoot(pos)
	local state = { _cf = CF.new(pos), Anchored = false, Parent = true }
	return setmetatable(state, {
		__index = function(self, k)
			if k == "Position" then
				return rawget(self, "_cf").Position
			elseif k == "CFrame" then
				return rawget(self, "_cf")
			elseif k == "IsA" then
				return function(_, class)
					return class == "BasePart"
				end
			end
			return nil
		end,
		__newindex = function(self, k, v)
			if k == "CFrame" then
				rawset(self, "_cf", v)
			else
				rawset(self, k, v)
			end
		end,
	})
end
local function newModel(name, pos, team, world)
	local m = {
		Name = name,
		Parent = true,
		root = newRoot(pos),
		humanoid = { Health = 100 },
		attrs = { CrosswireTeam = team },
		shield = false,
	}
	function m.FindFirstChild(self, n)
		return if n == "HumanoidRootPart" then self.root else nil
	end
	function m.FindFirstChildOfClass(self, class)
		if class == "Humanoid" then
			return self.humanoid
		elseif class == "ForceField" and self.shield then
			return {}
		end
		return nil
	end
	function m.GetAttribute(self, k)
		return self.attrs[k]
	end
	function m.SetAttribute(self, k, v)
		self.attrs[k] = v
	end
	if world then
		table.insert(world, m)
	end
	return m
end
local KNOWN_NIL = { ride = true, caught = true }
local function skillHarness(ridden)
	local h = { world = {}, log = {}, fx = {}, shakes = {}, cuts = {}, pushes = {}, players = {}, floorY = 0, arena = nil, statuses = {}, now = 1000, near = {} }
	local gate = freshGate()
	h.gate = gate
	local env = {
		SK = SK,
		cfg = _G.port,
		Gate = gate,
		Damage = {
			damage = function(p, m, amount, sourceId)
				if m.immune then
					return false
				end
				table.insert(h.log, { kind = "damage", by = p, model = m, amount = amount, source = sourceId })
				m.humanoid.Health = math.max(0, m.humanoid.Health - math.floor(amount + 0.5))
				return true
			end,
			hazardDamage = function(m, amount, sourceId)
				table.insert(h.log, { kind = "hazard", model = m, amount = amount, source = sourceId, tagged = gate.nonCountingTag(m) })
				m.humanoid.Health = math.max(0, m.humanoid.Health - math.floor(amount + 0.5))
				return true
			end,
		},
		BuildingCut = {
			cutInSphere = function(p, centre, radius, maxCuts)
				table.insert(h.cuts, { by = p, centre = centre, radius = radius, maxCuts = maxCuts })
				return 1
			end,
			pushLoose = function(centre, radius, speed)
				table.insert(h.pushes, { centre = centre, radius = radius, speed = speed })
				return 0
			end,
		},
		Players = {
			GetPlayerFromCharacter = function(_, m)
				return m.player
			end,
			GetPlayers = function()
				return h.players
			end,
		},
		Team = {
			teamOf = function(p)
				return p.team
			end,
		},
		Arena = {
			active = function()
				return { id = "Breakwater", model = h.arena }
			end,
		},
		workspace = {
			Gravity = 196.2,
			GetServerTimeNow = function()
				return h.now
			end,
			-- vertical rays (floor probes): the floor at floorY; level rays (sight lines): h.wall, when set,
			-- blocks every one of them halfway
			Raycast = function(_, origin, dir)
				if dir and math.abs(dir.Y) < V3.new(dir.X, 0, dir.Z).Magnitude then
					return if h.wall then { Instance = h.wall, Position = origin + dir * 0.5 } else nil
				end
				return if h.floorY then { Position = V3.new(origin.X, h.floorY, origin.Z) } else nil
			end,
		},
		RaycastParams = {
			new = function()
				return {}
			end,
		},
		-- as the real nearby(): living enemies of p within radius, not anchored, not shielded
		nearby = function(p, origin, radius, visit, throughWalls)
			table.insert(h.near, { radius = radius, walls = throughWalls == true })
			for _, m in h.world do
				local r = m.root
				if
					m.Parent
					and m.humanoid.Health > 0
					and not r.Anchored
					and not m.shield
					and m.attrs.CrosswireTeam ~= p.team
					and (r.Position - origin).Magnitude <= radius
				then
					visit(m, r)
				end
			end
		end,
		pets = { Aerie = {}, Cairn = {} },
		Status = {
			apply = function(m, status, seconds, factor)
				table.insert(h.statuses, { model = m, status = status, seconds = seconds, factor = factor })
				return true
			end,
		},
		fxAll = function(kind, ...)
			table.insert(h.fx, { kind = kind, args = { ... } })
		end,
		fxTo = function(player, kind, ...)
			table.insert(h.shakes, { player = player, kind = kind, args = { ... } })
		end,
		Vector3 = rb.Vector3,
		CFrame = rb.CFrame,
		math = math,
		table = table,
		type = type,
		tostring = tostring,
		pcall = pcall,
		next = next,
		warn = print,
	}
	setmetatable(env, {
		__index = function(_, k)
			if KNOWN_NIL[k] then
				return nil
			end
			error("the skills block reads a name it was not given: " .. tostring(k), 2)
		end,
	})
	if ridden then
		rawset(env, "ride", {}) -- globals resolve when the chunk loads, so this is set before
	end
	h.env = env
	h.api = luau.load(
		-- resetSkills is declared above the block in the system; here it becomes a local we can return
		assert(skillsBlock:find("\nresetSkills = function()", 1, true), "the block sets resetSkills")
			and skillsBlock:gsub("\nresetSkills = function%(%)", "\nlocal resetSkills\nresetSkills = function()")
			.. "\nreturn { cairnLunge = cairnLunge, aerieStep = aerieStep, stepHolds = stepHolds, cancelAerie = cancelAerie,"
			.. " holds = holds, ready = ready, lavaTarget = lavaTarget, resetSkills = resetSkills,"
			.. " wolfStep = wolfStep, cancelWolf = cancelWolf, jammed = jammed, wolves = wolves,"
			.. " state = function() return eagleAct, ringShot, ringHold, aerieBusy, skyShot end }",
		{ debugName = "skills", environment = env, injectGlobals = false }
	)()
	h.api.ready.sky = math.huge -- sky lightning has its own section (it would win over the slam and the rings)
	return h
end
local function fxKinds(h, kind)
	return count(h.fx, function(e)
		return e.kind == kind
	end)
end
local function ofKind(kind)
	return function(e)
		return e.kind == kind
	end
end
local function ofSource(id)
	return function(e)
		return e.source == id
	end
end
local FLY = _G.port.RestSeconds + 1 -- a skill-clock time early in a flight (not resting)

-- 1. Cairn: double bite and horn toss
do
	local h = skillHarness()
	local api = h.api
	local owner = { Name = "Owner", team = "Teal" }
	local wolfAt = V3.new(0, 3, 0)
	local bitten = newModel("Bitten", V3.new(3, 3, 0), "Amber", h.world)
	local second = newModel("Second", V3.new(0, 3, 6), "Amber", h.world)
	local third = newModel("Third", V3.new(-9, 3, 0), "Amber", h.world)
	local mate = newModel("Mate", V3.new(0, 3, -4), "Teal", h.world)
	local far = newModel("Far", V3.new(0, 3, 14), "Amber", h.world)
	api.cairnLunge(owner, wolfAt, bitten, 45, FLY)
	local bites = {}
	for _, e in h.log do
		if e.kind == "damage" then
			table.insert(bites, e)
		end
	end
	check(
		#bites == 1 and bites[1].model == second and near(bites[1].amount, 45 * SK.DoubleBiteShare) and bites[1].source == "Cairn" and bites[1].by == owner,
		"one lunge bites a second enemy within DoubleBiteRadius (credited, counts)"
	)
	local toss = first(h.log, ofKind("hazard"))
	check(toss and toss.model == third and toss.amount == SK.HornTossDamage and toss.source == "HornToss", "the third enemy is horn-tossed for small hazard damage (nobody credited)")
	check(toss.tagged == "HornToss", "the toss victim is tagged non-counting before the hit lands")
	check(bitten.humanoid.Health == 100 and mate.humanoid.Health == 100 and far.humanoid.Health == 100, "the first bite's target, teammates and enemies out of range are left alone")
	check(api.holds[third] and api.holds[third].kind == "Toss" and third.root.Anchored, "the tossed body is held: root anchored server-side")
	local tossFx = first(h.fx, ofKind("Toss"))
	check(fxKinds(h, "Toss") == 1 and tossFx.args[1] == third and tossFx.args[2] == SK.HornTossHeight, "Toss fx (target, height, seconds)")
	check(api.ready.toss == FLY + SK.HornTossCooldown, "horn toss cooldown")
	api.stepHolds(FLY + SK.HornTossSeconds / 2)
	check(near(third.root.Position.Y, 3 + SK.HornTossHeight, 1e-3), "the toss peaks HornTossHeight up")
	api.stepHolds(FLY + SK.HornTossSeconds + 0.01)
	check(api.holds[third] == nil and not third.root.Anchored and near(third.root.Position.Y, 3, 1e-3), "it lands where it stood, unanchored")
	check(h.gate.nonCountingTag(third) == "HornToss", "the tag outlives the flight (NonCountingTagSeconds)")
	h.log = {}
	api.cairnLunge(owner, wolfAt, bitten, 45, FLY + SK.HornTossCooldown - 0.5)
	check(count(h.log, ofKind("hazard")) == 0, "no horn toss during its cooldown")
	check(count(h.log, ofKind("damage")) == 1, "the second bite has no cooldown of its own")
	third.attrs.Downed = true
	h.log = {}
	api.cairnLunge(owner, wolfAt, bitten, 45, FLY + SK.HornTossCooldown)
	check(count(h.log, ofKind("hazard")) == 0, "a downed enemy is never horn-tossed (its death belongs to whoever downed it)")
	third.attrs.Downed = nil
	third.humanoid.Health = 5
	api.cairnLunge(owner, wolfAt, bitten, 45, FLY + SK.HornTossCooldown)
	check(third.humanoid.Health == 0 and api.holds[third] == nil and not third.root.Anchored, "a toss that kills holds nothing")
	check(h.gate.isNonCountingKill(third, nil, nil), "a horn-toss death never counts (the tag is live at the death)")
end

-- 2. Aerie: ring trap
do
	local h = skillHarness()
	local api = h.api
	api.ready.drop, api.ready.slam = math.huge, math.huge
	local owner = { Name = "Owner", team = "Teal" }
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 10, 0)
	local target = newModel("Target", V3.new(35, 3, 0), "Amber", h.world)
	newModel("Mate", V3.new(5, 3, 0), "Teal", h.world)
	newModel("TooFar", V3.new(60, 3, 0), "Amber", h.world)
	api.aerieStep(owner, eagleModel, sky, FLY, false)
	local _, shot = api.state()
	check(shot and shot.model == target, "the rings fly at the nearest enemy within RingRange")
	local rings = first(h.fx, ofKind("Rings"))
	check(
		rings and rings.args[1] == eagleModel and rings.args[2] == target and rings.args[3] == SK.RingTravelSeconds and rings.args[4] == SK.RingHoldSeconds,
		"Rings fx (eagle, target, travel, hold)"
	)
	check(api.ready.ring == FLY + SK.RingCooldown and not target.root.Anchored, "the cooldown starts; nobody is held while the rings fly")
	api.aerieStep(owner, eagleModel, sky, FLY + SK.RingTravelSeconds, false)
	local hit = first(h.log, ofSource("RingTrap"))
	check(hit and hit.kind == "damage" and hit.by == owner and hit.amount == SK.RingDamage and hit.model == target, "the clamp deals RingDamage (credited, counts)")
	check(target.root.Anchored and api.holds[target].kind == "Ring" and select(4, api.state()), "the target is held (movement locked server-side); the eagle is busy")
	api.stepHolds(FLY + SK.RingTravelSeconds + 1)
	check(target.root.Anchored, "still held inside RingHoldSeconds")
	local done = FLY + SK.RingTravelSeconds + SK.RingHoldSeconds + 0.01
	api.aerieStep(owner, eagleModel, sky, done, false)
	api.stepHolds(done)
	check(not target.root.Anchored and api.holds[target] == nil and near(target.root.Position.X, 35), "released after RingHoldSeconds where it stood")
	h.fx = {}
	api.aerieStep(owner, eagleModel, sky, done + 0.1, false)
	check(fxKinds(h, "Rings") == 0, "no new ring trap during RingCooldown")
	-- a miss: the target runs out of RingBreakRange before the clamp (the cooldown still counts)
	api.ready.ring = 0
	api.aerieStep(owner, eagleModel, sky, FLY + 30, false)
	target.root.CFrame = CF.new(SK.RingBreakRange + 5, 3, 0)
	h.log = {}
	api.aerieStep(owner, eagleModel, sky, FLY + 30 + SK.RingTravelSeconds, false)
	check(
		#h.log == 0 and not target.root.Anchored and fxKinds(h, "Release") == 1 and api.ready.ring == FLY + 30 + SK.RingCooldown,
		"out of range at the clamp: a miss (Release fx, no damage, cooldown kept)"
	)
	-- a target that turned teammate before the clamp is not trapped
	target.root.CFrame = CF.new(35, 3, 0)
	api.ready.ring = 0
	api.aerieStep(owner, eagleModel, sky, FLY + 40, false)
	target.attrs.CrosswireTeam = "Teal"
	h.log = {}
	api.aerieStep(owner, eagleModel, sky, FLY + 40 + SK.RingTravelSeconds, false)
	check(#h.log == 0 and not target.root.Anchored, "the clamp re-checks the target is still an enemy")
	target.attrs.CrosswireTeam = "Amber"
	-- a shielded (ForceField) target is not trapped either
	api.ready.ring = 0
	api.aerieStep(owner, eagleModel, sky, FLY + 45, false)
	target.shield = true
	api.aerieStep(owner, eagleModel, sky, FLY + 45 + SK.RingTravelSeconds, false)
	check(#h.log == 0 and not target.root.Anchored, "a ForceField at the clamp: a miss")
	target.shield = false
	-- the eagle flies off: the hold breaks early
	api.ready.ring = 0
	api.aerieStep(owner, eagleModel, sky, FLY + 50, false)
	api.aerieStep(owner, eagleModel, sky, FLY + 50 + SK.RingTravelSeconds, false)
	check(target.root.Anchored, "held again")
	h.fx = {}
	api.aerieStep(owner, eagleModel, CF.new(35 + SK.RingBreakRange + 5, 10, 0), FLY + 51, false)
	api.stepHolds(FLY + 51)
	check(not target.root.Anchored and api.holds[target] == nil and fxKinds(h, "Release") == 1, "the eagle beyond RingBreakRange lets the target go")
	-- cancellation (owner lost)
	api.ready.ring = 0
	api.aerieStep(owner, eagleModel, sky, FLY + 60, false)
	api.aerieStep(owner, eagleModel, sky, FLY + 60 + SK.RingTravelSeconds, false)
	check(target.root.Anchored, "held once more")
	api.cancelAerie()
	check(not target.root.Anchored and api.holds[target] == nil and not select(4, api.state()), "cancelAerie lets the ring-trapped target go")
end

-- 3. Aerie: ground slam
do
	local function slamWorld(session)
		local h = skillHarness()
		h.gate.setSessionKind(session)
		h.api.ready.drop, h.api.ready.ring = math.huge, math.huge
		local owner = { Name = "Owner", team = "Teal" }
		owner.Character = newModel("OwnerBody", V3.new(14, 3, 4), "Teal")
		local target = newModel("Target", V3.new(10, 3, 0), "Amber", h.world)
		local close = newModel("Close", V3.new(10, 3, 15), "Amber", h.world)
		local outside = newModel("Outside", V3.new(10, 3, 22), "Amber", h.world)
		local mate = newModel("Mate", V3.new(12, 3, 0), "Teal", h.world)
		local enemyPlayer = { team = "Amber", Character = target }
		local matePlayer = { team = "Teal", Character = mate }
		local farPlayer = { team = "Teal", Character = outside }
		target.player, mate.player = enemyPlayer, matePlayer
		h.players = { owner, enemyPlayer, matePlayer, farPlayer }
		return h, owner, target, close, outside, mate, enemyPlayer, matePlayer
	end
	local h, owner, target, close, outside, mate, enemyPlayer, matePlayer = slamWorld("Public")
	local api = h.api
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 20, 0)
	api.aerieStep(owner, eagleModel, sky, FLY, false)
	local act = api.state()
	check(act and act.kind == "Dive" and act.to == V3.new(10, 0, 0), "the eagle dives at the floor under the nearest enemy")
	check(api.ready.slam == FLY + SK.SlamCooldown, "slam cooldown")
	local mid = api.aerieStep(owner, eagleModel, sky, FLY + SK.SlamDiveSeconds / 2, false)
	check(mid.Position.Y < 20 and mid.Position.Y > SK.TalonOffset and #h.log == 0, "mid-dive: on the way down, nothing hit yet")
	api.aerieStep(owner, eagleModel, sky, FLY + SK.SlamDiveSeconds, false)
	local hits = {}
	for _, e in h.log do
		hits[e.model] = e
	end
	check(
		hits[target] and hits[close] and hits[target].source == "AerieSlam" and hits[target].amount == SK.SlamDamage and hits[target].by == owner,
		"every enemy within SlamRadius takes SlamDamage (credited, counts)"
	)
	check(not hits[outside] and not hits[mate], "enemies outside the radius and teammates are not hit")
	check(
		#h.cuts == 1 and h.cuts[1].by == owner and h.cuts[1].centre == V3.new(10, 0, 0) and h.cuts[1].radius == SK.SlamRadius and h.cuts[1].maxCuts == SK.SlamMaxCuts,
		"BuildingCut.cutInSphere cracks building pieces in the 5 m radius"
	)
	check(#h.pushes == 1 and h.pushes[1].speed == SK.SlamDebrisPush, "loose debris is shoved")
	local slamFx = first(h.fx, ofKind("Slam"))
	check(slamFx and slamFx.args[1] == V3.new(10, 0, 0) and slamFx.args[2] == SK.SlamRadius, "Slam fx (centre, radius)")
	local shaken = {}
	for _, s in h.shakes do
		check(s.kind == "Shake" and s.args[1] == SK.SlamShake and s.args[2] == SK.SlamShakeSeconds, "Shake fx values")
		shaken[s.player] = true
	end
	check(shaken[owner] and shaken[matePlayer] and not shaken[enemyPlayer] and #h.shakes == 2, "Public: only the owner and their team inside the radius shake")
	local back = api.aerieStep(owner, eagleModel, sky, FLY + SK.SlamDiveSeconds + SK.ReturnSeconds + 0.01, false)
	check(back == sky and api.state() == nil, "the eagle is back on its flight path after ReturnSeconds")
	h.log = {}
	api.aerieStep(owner, eagleModel, sky, FLY + SK.SlamDiveSeconds + SK.ReturnSeconds + 1, false)
	check(api.state() == nil and #h.log == 0, "no second slam during SlamCooldown")
	local h2, owner2, _, _, _, _, enemy2 = slamWorld("Private")
	h2.api.aerieStep(owner2, eagleModel, sky, FLY, false)
	h2.api.aerieStep(owner2, eagleModel, sky, FLY + SK.SlamDiveSeconds, false)
	check(first(h2.shakes, function(s)
		return s.player == enemy2
	end) ~= nil, "Private / Studio: everyone inside feels it")
	local h3 = skillHarness()
	h3.api.ready.drop, h3.api.ready.ring = math.huge, math.huge
	newModel("Wide", V3.new(SK.SlamSearchRange + 1, 3, 0), "Amber", h3.world)
	h3.api.aerieStep(owner, eagleModel, sky, FLY, false)
	check(h3.api.state() == nil, "no slam at an enemy farther than SlamSearchRange (flat)")
	h3.api.ready.slam = 0
	newModel("Near", V3.new(5, 3, 0), "Amber", h3.world)
	h3.api.aerieStep(owner, eagleModel, sky, _G.port.RestSeconds - 1, true)
	check(h3.api.state() == nil, "no Aerie skill while it rests")
	h3.api.aerieStep(owner, eagleModel, sky, _G.port.FlightSeconds + _G.port.RestSeconds - 0.5, false)
	check(h3.api.state() == nil, "no slam the end of the flight would cut short")
end

-- 4. Aerie: volcano drop (after Cairn's horn toss)
local function lavaPart(cf, size, dps)
	return {
		CFrame = cf,
		Size = size,
		Parent = true,
		IsA = function(_, class)
			return class == "BasePart"
		end,
		GetAttribute = function(_, k)
			return if k == "LavaDps" then dps else nil
		end,
	}
end
local function tossAndGrab(h, at)
	local cairnOwner = { team = "Teal" }
	local victim = newModel("Victim", at, "Amber", h.world)
	h.api.cairnLunge(cairnOwner, at - V3.new(8, 0, 0), newModel("Bait", at, "Amber"), 45, FLY)
	assert(h.api.holds[victim] and h.api.holds[victim].kind == "Toss", "tossed")
	h.api.stepHolds(FLY + 0.3)
	return victim
end
local function runUntilFree(h, owner, eagleModel, sky, victim, t)
	local carried, sawCarry = true, false
	for _ = 1, 600 do
		t += 1 / 15
		local out = h.api.aerieStep(owner, eagleModel, sky, t, false)
		local act = h.api.state()
		if act and act.kind == "Carry" and h.api.holds[victim] then
			sawCarry = true
			local d = out.Position - victim.root.Position
			carried = carried and near(d.Y, SK.TalonOffset, 1e-3) and near(d.X, 0, 1e-3) and near(d.Z, 0, 1e-3)
		end
		h.api.stepHolds(t)
		if h.api.holds[victim] == nil then
			break
		end
	end
	return t, carried and sawCarry
end
do
	local h = skillHarness()
	local api = h.api
	api.ready.slam, api.ready.ring = math.huge, math.huge
	local pool = lavaPart(CF.new(60, -1, 0) * CF.Angles(0, 0, math.rad(90)), V3.new(2, 20, 20), 250) -- Ember Isle's flat cylinder
	local flow = lavaPart(CF.new(30, 0, 0), V3.new(4, 0.4, 20), 60)
	local plain = lavaPart(CF.new(20, 0, 0), V3.new(4, 4, 4), nil)
	h.arena = {
		GetDescendants = function()
			return { pool, flow, plain }
		end,
	}
	local top = api.lavaTarget(V3.new(0, 0, 0))
	check(top and near(top.X, 60, 1e-4) and near(top.Y, 0, 1e-4) and near(top.Z, 0, 1e-4), "the drop aims at the top of the hottest lava part (LavaDps), not the nearest")
	check(api.lavaTarget(V3.new(SK.LavaSearchRadius + 100, 0, 0)) == nil, "lava farther than LavaSearchRadius is ignored")
	local owner = { Name = "AerieOwner", team = "Teal" }
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 20, 0)
	local victim = tossAndGrab(h, V3.new(10, 3, 0))
	h.fx = {}
	api.aerieStep(owner, eagleModel, sky, FLY + 0.3, false)
	local act = api.state()
	check(act and act.kind == "Grab" and api.holds[victim].kind == "Grab", "the eagle swoops on the horn-tossed enemy")
	check(h.gate.nonCountingTag(victim) == "VolcanoDrop", "the grab tags the victim VolcanoDrop")
	local carryFx = first(h.fx, ofKind("Carry"))
	check(carryFx and carryFx.args[1] == eagleModel and carryFx.args[2] == victim, "Carry fx (eagle, target, seconds)")
	check(api.ready.drop == FLY + 0.3 + SK.VolcanoCooldown, "volcano drop cooldown")
	local t, carried = runUntilFree(h, owner, eagleModel, sky, victim, FLY + 0.3)
	check(carried, "while carried the body hangs TalonOffset under the eagle")
	check(api.holds[victim] == nil and not victim.root.Anchored, "the body is let go at the landing")
	check(near(victim.root.Position.X, 60, 1e-3) and near(victim.root.Position.Y, 3, 1e-3), "it lands in the lava pool (root at its measured height above the surface)")
	local landing = first(h.log, ofSource("VolcanoDrop"))
	check(
		landing and landing.kind == "hazard" and landing.amount == SK.LavaDropDamage and landing.tagged == "VolcanoDrop",
		"LavaDropDamage on landing: hazard damage (nobody credited), tagged first"
	)
	local dropFx = first(h.fx, ofKind("Drop"))
	check(dropFx and dropFx.args[2] == true and near(dropFx.args[1].Y, 0, 1e-3), "Drop fx: a lava splash at the surface")
	check(h.gate.isNonCountingKill(victim, nil, nil), "the lava burn that follows (no attacker) does not count")
	check(not h.gate.isNonCountingKill(victim, { UserId = 5 }, "ar47_vandal"), "a real kill with a gun on the same body still counts")
	local back = api.aerieStep(owner, eagleModel, sky, t + SK.ReturnSeconds + 0.1, false)
	check(back == sky and api.state() == nil, "the eagle returns to its flight path")
end
do -- no lava in the arena: carried DropHeight up and dropped back where it was tossed
	local h = skillHarness()
	local api = h.api
	api.ready.slam, api.ready.ring = math.huge, math.huge
	local owner = { Name = "AerieOwner", team = "Teal" }
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 20, 0)
	local victim = tossAndGrab(h, V3.new(10, 3, 0))
	api.aerieStep(owner, eagleModel, sky, FLY + 0.3, false)
	local highest = 0
	local t = FLY + 0.3
	for _ = 1, 600 do
		t += 1 / 15
		api.aerieStep(owner, eagleModel, sky, t, false)
		api.stepHolds(t)
		highest = math.max(highest, victim.root.Position.Y)
		if api.holds[victim] == nil then
			break
		end
	end
	check(near(highest, 3 + SK.DropHeight - SK.TalonOffset, 0.5), "no lava: carried DropHeight up")
	check(not victim.root.Anchored and near(victim.root.Position.Y, 3, 1e-3) and near(victim.root.Position.X, 10, 1e-3), "and dropped back where it stood")
	local landing = first(h.log, ofSource("VolcanoDrop"))
	check(landing and landing.amount == SK.DropDamage, "DropDamage on landing")
	check(first(h.fx, ofKind("Drop")).args[2] == false, "Drop fx: dust, no lava")
end
do -- cancellation and target validation
	local h = skillHarness()
	local api = h.api
	api.ready.slam, api.ready.ring = math.huge, math.huge
	local owner = { Name = "AerieOwner", team = "Teal" }
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 20, 0)
	local victim = tossAndGrab(h, V3.new(10, 3, 0))
	api.aerieStep(owner, eagleModel, sky, FLY + 0.3, false)
	local t = FLY + 0.3
	repeat
		t += 1 / 15
		api.aerieStep(owner, eagleModel, sky, t, false)
		api.stepHolds(t)
		local act = api.state()
	until act == nil or act.kind == "Carry"
	t += 0.2
	api.aerieStep(owner, eagleModel, sky, t, false)
	check(victim.root.Position.Y > 3 + 4, "mid-carry, in the air")
	h.fx = {}
	api.cancelAerie()
	check(
		api.holds[victim] == nil and not victim.root.Anchored and near(victim.root.Position.Y, 3, 1e-6) and near(victim.root.Position.X, 10, 1e-6),
		"cancelled mid-carry: back where the hold began, unanchored"
	)
	check(h.gate.nonCountingTag(victim) == nil and fxKinds(h, "Release") == 1, "and the tag is cleared (alive), Release fx")
	-- a victim that dies in the talons: the eagle flies back, the tag stays for that death
	local h2 = skillHarness()
	h2.api.ready.slam, h2.api.ready.ring = math.huge, math.huge
	local v2 = tossAndGrab(h2, V3.new(10, 3, 0))
	h2.api.aerieStep(owner, eagleModel, sky, FLY + 0.3, false)
	v2.humanoid.Health = 0
	h2.api.aerieStep(owner, eagleModel, sky, FLY + 0.4, false)
	check(h2.api.holds[v2] == nil and not v2.root.Anchored and h2.api.state().kind == "Return", "a body that dies in the talons is dropped; the eagle returns")
	check(h2.gate.nonCountingTag(v2) == "VolcanoDrop", "its tag stays for that death")
	-- a respawn is a new body: the old hold lets go, the new body has no tag
	local h6 = skillHarness()
	h6.api.ready.slam, h6.api.ready.ring = math.huge, math.huge
	local v6 = tossAndGrab(h6, V3.new(10, 3, 0))
	v6.Parent = nil -- the character was removed
	h6.api.stepHolds(FLY + 0.4)
	check(h6.api.holds[v6] == nil and h6.gate.nonCountingTag(newModel("Respawned", V3.new(10, 3, 0), "Amber")) == nil, "a body that leaves ends its hold; a new body carries no tag")
	-- a real down mid-carry (the kill clears the tag, StatsSystem): let go where it is, never tagged again,
	-- no landing damage, so the death that follows counts
	for _, phase in { "Carry", "Fall" } do
		local h7 = skillHarness()
		h7.api.ready.slam, h7.api.ready.ring = math.huge, math.huge
		local v7 = tossAndGrab(h7, V3.new(10, 3, 0))
		local t7 = FLY + 0.3
		h7.api.aerieStep(owner, eagleModel, sky, t7, false)
		for _ = 1, 600 do
			t7 += 1 / 15
			h7.api.aerieStep(owner, eagleModel, sky, t7, false)
			h7.api.stepHolds(t7)
			local entry = h7.api.holds[v7]
			if entry and entry.kind == phase and t7 > entry.start then
				break
			end
		end
		check(h7.api.holds[v7] and h7.api.holds[v7].kind == phase, "reached the " .. phase .. " phase")
		local y = v7.root.Position.Y
		v7.attrs.Downed = true
		h7.gate.clearNonCounting(v7) -- StatsSystem's real-kill branch
		h7.log, h7.fx = {}, {}
		for _ = 1, 120 do
			t7 += 1 / 15
			h7.api.aerieStep(owner, eagleModel, sky, t7, false)
			h7.api.stepHolds(t7)
		end
		check(h7.api.holds[v7] == nil and not v7.root.Anchored and near(v7.root.Position.Y, y, 1e-6), phase .. ": a downed body is let go where it is")
		check(first(h7.log, ofSource("VolcanoDrop")) == nil and fxKinds(h7, "Drop") == 0, phase .. ": no landing damage on a downed body")
		check(h7.gate.nonCountingTag(v7) == nil and fxKinds(h7, "Release") == 1, phase .. ": not tagged again (its death counts), Release fx")
	end
	-- out of GrabRange
	local h3 = skillHarness()
	h3.api.ready.slam, h3.api.ready.ring = math.huge, math.huge
	tossAndGrab(h3, V3.new(10, 3, 0))
	h3.api.aerieStep(owner, eagleModel, CF.new(10 + SK.GrabRange + 10, 20, 0), FLY + 0.3, false)
	check(h3.api.state() == nil, "a held enemy beyond GrabRange is not grabbed")
	-- a held teammate of the Aerie's owner is never grabbed
	h3.api.aerieStep({ Name = "Rival", team = "Amber" }, eagleModel, sky, FLY + 0.3, false)
	check(h3.api.state() == nil, "the eagle never carries its owner's teammate")
	-- not enough flight left
	local cycle = _G.port.FlightSeconds + _G.port.RestSeconds
	local h4 = skillHarness()
	h4.api.ready.slam, h4.api.ready.ring = math.huge, math.huge
	local late = cycle - 1
	local v4 = newModel("Late", V3.new(10, 3, 0), "Amber", h4.world)
	h4.api.cairnLunge({ team = "Teal" }, V3.new(2, 3, 0), newModel("Bait", V3.new(10, 3, 0), "Amber"), 45, late)
	check(h4.api.holds[v4] ~= nil, "tossed late in the flight")
	h4.api.aerieStep(owner, eagleModel, sky, late + 0.1, false)
	check(h4.api.state() == nil, "no volcano drop that the end of the flight would cut short")
	-- ridden
	local h5 = skillHarness(true)
	h5.api.ready.slam, h5.api.ready.ring = math.huge, math.huge
	tossAndGrab(h5, V3.new(10, 3, 0))
	h5.api.aerieStep(owner, eagleModel, sky, FLY + 0.3, false)
	check(h5.api.state() == nil, "no Aerie skill while it is ridden")
end
do -- the ring trap leads into the volcano drop; resetSkills lets everyone go
	local h = skillHarness()
	local api = h.api
	api.ready.slam, api.ready.drop = math.huge, math.huge
	local owner = { Name = "AerieOwner", team = "Teal" }
	local eagleModel = { Name = "Aerie" }
	local sky = CF.new(0, 10, 0)
	local target = newModel("Target", V3.new(35, 3, 0), "Amber", h.world)
	api.aerieStep(owner, eagleModel, sky, FLY, false)
	api.aerieStep(owner, eagleModel, sky, FLY + SK.RingTravelSeconds, false)
	check(api.holds[target] and api.holds[target].kind == "Ring", "ring-trapped")
	api.ready.drop = 0
	h.fx = {}
	api.aerieStep(owner, eagleModel, sky, FLY + SK.RingTravelSeconds + 0.2, false)
	local act, _, ringHeld = api.state()
	check(
		act and act.kind == "Grab" and act.hold.model == target and ringHeld == nil and fxKinds(h, "Release") == 1 and fxKinds(h, "Carry") == 1,
		"the eagle grabs the ring-trapped enemy: the rings let go, the talons take over"
	)
	local tossed = newModel("Tossed", V3.new(-20, 3, 0), "Amber", h.world)
	api.cairnLunge({ team = "Teal" }, V3.new(-12, 3, 0), newModel("Bait", V3.new(-20, 3, 0), "Amber"), 45, FLY + 1)
	check(tossed.root.Anchored and target.root.Anchored, "two bodies held")
	local reset = api.resetSkills
	check(type(reset) == "function", "the block sets resetSkills")
	reset()
	check(next(api.holds) == nil and not tossed.root.Anchored and not target.root.Anchored and api.state() == nil, "resetSkills (match over) lets every held body go")
	check(api.ready.toss == 0 and api.ready.ring == 0 and api.ready.slam == 0 and api.ready.drop == 0, "and clears the cooldowns")
	check(h.gate.nonCountingTag(target) == nil and h.gate.nonCountingTag(tossed) == nil, "and clears the tags of the living")
end
print("Double bite, horn toss, ring trap, ground slam, volcano drop: range, cooldown, cancellation and targets passed")

-- 5. Gate: tags
do
	local g = freshGate()
	local body = {}
	g.markNonCounting(body, "RingTrap", 5, 100)
	check(g.nonCountingTag(body, 100) == nil, "an unlisted skill never tags")
	g.markNonCounting(body, "HornToss", 2, 100)
	check(g.nonCountingTag(body, 101.9) == "HornToss" and g.nonCountingTag(body, 102) == nil, "a tag expires on time")
	local long = {}
	g.markNonCounting(long, "VolcanoDrop", 1e9, 0)
	check(g.nonCountingTag(long, 29.9) == "VolcanoDrop" and g.nonCountingTag(long, 30.1) == nil, "a tag is clamped to a short beat")
	local both = {}
	g.markNonCounting(both, "HornToss", 10, 0)
	g.markNonCounting(both, "VolcanoDrop", 2, 0)
	check(g.nonCountingTag(both, 5) == "HornToss", "a tag is only ever extended")
	g.markNonCounting(both, "VolcanoDrop", 20, 1)
	check(g.nonCountingTag(both, 15) == "VolcanoDrop", "a longer mark takes over")
	g.clearNonCounting(both)
	check(g.nonCountingTag(both, 15) == nil, "clearNonCounting ends it")
	check(g.isNonCountingKill({}, { UserId = 1 }, "VolcanoDrop") and g.isNonCountingKill({}, nil, "HornToss"), "a listed source never counts")
	check(not g.isNonCountingKill({}, nil, nil) and not g.isNonCountingKill(nil, nil, nil) and not g.isNonCountingKill("x", nil, 5), "an untagged body or junk counts as usual")
	g.markNonCounting("body", "HornToss", 5)
	g.markNonCounting(5, "HornToss", 5)
	local nan = {}
	g.markNonCounting(nan, "HornToss", 0 / 0)
	g.markNonCounting(nan, "HornToss", math.huge)
	check(g.nonCountingTag(nan) == nil and g.nonCountingTag("body") == nil, "junk bodies and lengths tag nothing and never error")
end

-- 6. StatsSystem: the kill / death / assist path
local statsSource = normal("src/server/Systems/StatsSystem.luau")
local statsBlock = assert(statsSource:match("(local creatorDeaths:.-)local function onScored"), "StatsSystem kill / death block")
local function statsHarness()
	local gate = freshGate()
	local h = { gate = gate, fired = {}, byWho = {} }
	local env = {
		Gate = gate,
		TeamUtil = {
			teamOf = function(p)
				return p.team
			end,
		},
		live = function()
			return true
		end,
		recordOf = function(x)
			return if x ~= nil then h.byWho[x] else nil
		end,
		publish = function() end,
		records = {},
		damageLog = setmetatable({}, { __mode = "k" }),
		StatsSystem = {
			KillCounted = {
				Fire = function(_, ...)
					table.insert(h.fired, { ... })
				end,
			},
		},
		ASSIST_WINDOW = 6,
	}
	h.records = env.records
	h.api = luau.load(statsBlock .. "\nreturn { onDamaged = onDamaged, onEliminated = onEliminated, countDeath = countDeath }", {
		debugName = "StatsSystem",
		environment = env,
		injectGlobals = true,
	})()
	function h.row(key, who)
		local r = { key = key, kills = 0, deaths = 0, assists = 0, damage = 0, healed = 0, player = who }
		h.records[key] = r
		h.byWho[who] = r
		return r
	end
	return h
end
local function sum(rows)
	local k, d, a = 0, 0, 0
	for _, r in rows do
		k += r.kills
		d += r.deaths
		a += r.assists
	end
	return k, d, a
end
do
	local h = statsHarness()
	local owner, helper, victimP = { team = "Teal" }, { team = "Teal" }, { team = "Amber" }
	local rOwner, rHelper, rVictim = h.row("p1", owner), h.row("p2", helper), h.row("p3", victimP)
	local rows = { rOwner, rHelper, rVictim }
	-- a normal bite kill counts: kill, death, assist, KillCounted
	local body = rb.Instance.new("Model")
	h.api.onDamaged(helper, body, victimP, 20)
	h.api.onEliminated("Teal", "Owner", "Amber", owner, body, victimP, "Cairn")
	h.api.countDeath(rVictim, body)
	check(
		rOwner.kills == 1 and rVictim.deaths == 1 and rHelper.assists == 1 and #h.fired == 1 and h.fired[1][3] == "Cairn",
		"a normal bite kill counts (kill, death, assist, KillCounted)"
	)
	local function unchanged(what, run)
		local k0, d0, a0 = sum(rows)
		local f0 = #h.fired
		run()
		local k1, d1, a1 = sum(rows)
		check(k1 == k0 and d1 == d0 and a1 == a0 and #h.fired == f0, what)
	end
	unchanged("VolcanoDrop into lava (Eliminated first): no kill, death, assist or KillCounted", function()
		local b = rb.Instance.new("Model")
		h.gate.markNonCounting(b, "VolcanoDrop", 6)
		h.api.onDamaged(helper, b, victimP, 20)
		h.api.onEliminated("Amber", "Lava", "Amber", nil, b, victimP, nil)
		h.api.countDeath(rVictim, b)
	end)
	unchanged("VolcanoDrop (death signal first): nothing counts", function()
		local b = rb.Instance.new("Model")
		h.gate.markNonCounting(b, "VolcanoDrop", 6)
		h.api.onDamaged(helper, b, victimP, 20)
		h.api.countDeath(rVictim, b)
		h.api.onEliminated("Amber", "Aerie", "Amber", nil, b, victimP, nil)
	end)
	unchanged("a fall after the horn toss (no Eliminated at all): no death", function()
		local b = rb.Instance.new("Model")
		h.gate.markNonCounting(b, "HornToss", 6)
		h.api.countDeath(rVictim, b)
	end)
	unchanged("a credited VolcanoDrop / HornToss source never counts either", function()
		local b = rb.Instance.new("Model")
		h.api.onEliminated("Teal", "Owner", "Amber", owner, b, victimP, "VolcanoDrop")
		h.api.countDeath(rVictim, b)
		local c = rb.Instance.new("Model")
		h.api.onEliminated("Teal", "Owner", "Amber", owner, c, victimP, "HornToss")
		h.api.countDeath(rVictim, c)
	end)
	-- a real kill on a tagged body still counts, in either signal order
	local b1 = rb.Instance.new("Model")
	h.gate.markNonCounting(b1, "HornToss", 6)
	h.api.countDeath(rVictim, b1)
	h.api.onEliminated("Teal", "Owner", "Amber", owner, b1, victimP, "ar47_vandal")
	check(rOwner.kills == 2 and rVictim.deaths == 2 and #h.fired == 2, "a gun kill on a horn-tossed body counts (death signal first)")
	local b2 = rb.Instance.new("Model")
	h.gate.markNonCounting(b2, "VolcanoDrop", 6)
	h.api.onEliminated("Teal", "Owner", "Amber", owner, b2, victimP, "Cairn")
	h.api.countDeath(rVictim, b2)
	check(rOwner.kills == 3 and rVictim.deaths == 3 and #h.fired == 3, "a bite kill on a tagged body counts (Eliminated first)")
	-- downed by the skill (not counted), back up, then really killed: that kill and death count
	local b4 = rb.Instance.new("Model")
	h.gate.markNonCounting(b4, "VolcanoDrop", 6)
	h.api.onEliminated("Amber", "Aerie", "Amber", nil, b4, victimP, nil)
	h.api.onEliminated("Teal", "Owner", "Amber", owner, b4, victimP, "ar47_vandal")
	h.api.countDeath(rVictim, b4)
	check(rOwner.kills == 4 and rVictim.deaths == 4 and #h.fired == 4, "back up from a skill down, then a real kill: it counts")
	local b3 = rb.Instance.new("Model")
	h.api.countDeath(rVictim, b3)
	check(rVictim.deaths == 5, "a fresh body (respawn) carries no tag: its fall counts")
end

-- 7. Live pay and achievements refuse non-counting kills (a second guard behind KillCounted)
do
	local rewardSource = normal("src/server/Systems/RewardSystem.luau")
	local payKillSource = assert(rewardSource:match("(local function payKill%(.-\nend\n)"), "RewardSystem.payKill")
	local gate = freshGate()
	local paid = 0
	local PlayersStub = {}
	local env = {
		Gate = gate,
		liveKey = "match",
		paidVictims = {},
		livePaid = {},
		Players = PlayersStub,
		DataService = {
			get = function()
				return { rewarded = {} }
			end,
			update = function(_, fn)
				local data = { credits = 0 }
				fn(data)
				paid += data.credits
				return true
			end,
		},
		payouts = function()
			return { Elimination = 50 }
		end,
		Net = {
			event = function()
				return { FireClient = function() end }
			end,
		},
	}
	local payKill = luau.load(payKillSource .. "\nreturn payKill", { debugName = "payKill", environment = env, injectGlobals = true })()
	local player = { UserId = 7, Parent = PlayersStub }
	payKill(player, {}, "VolcanoDrop")
	payKill(player, {}, "HornToss")
	local tagged = {}
	gate.markNonCounting(tagged, "VolcanoDrop", 6)
	payKill(player, tagged, "VolcanoDrop")
	check(paid == 0, "no live credits for a non-counting kill")
	payKill(player, {}, "Cairn")
	check(paid == 50, "a bite kill pays")
	local achievementSource = normal("src/server/Systems/AchievementSystem.luau")
	local onKillSource = assert(achievementSource:match("(local function onKill%(.-\nend\n)"), "AchievementSystem.onKill")
	local updates = 0
	local onKill = luau.load(onKillSource .. "\nreturn onKill", {
		debugName = "onKill",
		environment = {
			Gate = gate,
			lives = {},
			MULTI_WINDOW = 4,
			CLOSE_CALL_HEALTH = 25,
			Mastery = {
				weaponForSource = function()
					return nil
				end,
				isMelee = function()
					return false
				end,
			},
			DataService = {
				update = function()
					updates += 1
				end,
			},
			state = function()
				return { n = {} }
			end,
		},
		injectGlobals = true,
	})()
	local achiever = {
		UserId = 8,
		GetAttribute = function()
			return nil
		end,
	}
	onKill(achiever, {}, "VolcanoDrop")
	onKill(achiever, {}, "HornToss")
	check(updates == 0, "no achievement progress for a non-counting kill")
	onKill(achiever, {}, "Cairn")
	check(updates == 1, "a bite kill counts toward achievements")
end
print("Non-counting gate: tags, stats, live pay and achievements passed")

-- 8. Client: CompanionSkillFx argument check
do
	local fxSource = normal("src/client/Controllers/CompanionSkillFx.luau")
	local from = assert(fxSource:find("-- Presentation constants", 1, true), "CompanionSkillFx constants")
	local to = assert(fxSource:find("\n-- Helpers\n", 1, true), "CompanionSkillFx helpers header")
	local place = rb.Instance.new("DataModel")
	local ws = place:GetService("Workspace")
	local env = table.clone(rb)
	env.CompanionSkillFx = {}
	env.Players = { LocalPlayer = {} }
	env.workspace = ws
	local parse = luau.load(fxSource:sub(from, to) .. "\nreturn CompanionSkillFx.parse", {
		debugName = "CompanionSkillFx",
		environment = env,
		injectGlobals = true,
	})()
	local eagleM, targetM, gone = rb.Instance.new("Model"), rb.Instance.new("Model"), rb.Instance.new("Model")
	eagleM.Parent, targetM.Parent = ws, ws
	local ok = parse("Rings", eagleM, targetM, SK.RingTravelSeconds, SK.RingHoldSeconds)
	check(ok and ok.eagle == eagleM and ok.target == targetM and ok.a == SK.RingTravelSeconds and ok.b == SK.RingHoldSeconds, "fx: Rings accepted")
	check(
		parse("Rings", eagleM, targetM, 0 / 0, 1) == nil
			and parse("Rings", eagleM, eagleM, 1, 1) == nil
			and parse("Rings", gone, targetM, 1, 1) == nil
			and parse("Rings", "x", targetM, 1, 1) == nil,
		"fx: bad Rings refused (NaN, same model, outside the workspace, not a model)"
	)
	local clamped = parse("Rings", eagleM, targetM, 1e9, -5)
	check(clamped and clamped.a <= 3 and clamped.b == 0, "fx: Rings times clamped")
	check(parse("Release", gone) ~= nil and parse("Release", 5) == nil, "fx: Release takes any model (even one that left)")
	check(parse("Toss", targetM, SK.HornTossHeight, SK.HornTossSeconds) ~= nil and parse("Toss", targetM, math.huge, 1) == nil, "fx: Toss")
	check(parse("Carry", eagleM, targetM, 2) ~= nil and parse("Carry", eagleM, targetM, "2") == nil, "fx: Carry")
	local slamEv = parse("Slam", V3.new(1, 2, 3), 1e6)
	check(
		slamEv and slamEv.at == V3.new(1, 2, 3) and slamEv.a <= 60 and parse("Slam", V3.new(0 / 0, 0, 0), 18) == nil and parse("Slam", CF.new(), 18) == nil,
		"fx: Slam (radius clamped, NaN and wrong types refused)"
	)
	check(parse("Drop", V3.new(), true).lava == true and parse("Drop", V3.new(), false).lava == false and parse("Drop", V3.new(), "yes") == nil, "fx: Drop")
	local shakeEv = parse("Shake", 99, 99)
	check(shakeEv and shakeEv.a <= 2 and shakeEv.b <= 3 and parse("Shake", -math.huge, 1) == nil, "fx: Shake clamped")
	check(parse("Nope", 1) == nil and parse(5) == nil and parse(nil) == nil, "fx: unknown kinds refused")
end
----------------------------------------------------------------------------------------------------
-- 9. [Cinematic] Sky lightning (Aerie) and the wolves (Frostfang, Anubis)
do
	local CLIPS = CinematicConfig.Clips
	for _, key in {
		"SkyRange", "SkyMaxTargets", "SkyDetachSeconds", "SkyClampSeconds", "SkyTelegraphSeconds", "SkyBreakRange",
		"SkyDamage", "SkyBoltHeight", "SkyCooldown", "WolfHowlSeconds", "WolfBiteSeconds", "WolfAbilitySeconds",
		"WolfHeelSide", "WolfHeelBack", "WolfSpeed", "WolfLeash", "WolfBiteReach", "WolfChestHeight", "WolfRecoverSeconds",
		"MoonHowlRadius", "MoonHowlRevealSeconds", "MoonHowlAllyRadius", "MoonHowlHaste", "MoonHowlHasteSeconds",
		"MoonHowlCooldown", "PounceRange", "PouncePinSeconds", "PounceDamage", "PounceCooldown", "FrostFangRange",
		"FrostFangDamage", "FrostFangSlow", "FrostFangSlowSeconds", "FrostFangCooldown", "PulseScanRadius",
		"PulseScanSeconds", "PulseScanCooldown", "EmpBiteRange", "EmpBiteDamage", "EmpBiteSeconds", "EmpBiteCooldown",
		"JudgmentLength", "JudgmentWidth", "JudgmentBodyRadius", "JudgmentDamage", "JudgmentCooldown",
	} do
		local v = SK[key]
		check(type(v) == "number" and v == v and v > 0 and v < math.huge, "Config.CompanionSkills." .. key .. " is a positive number")
	end
	local fps = CinematicConfig.Fps
	local launch = CLIPS.Aerie.Aerie_RingLaunch
	check(near(SK.SkyDetachSeconds, launch.markers.detach / fps) and near(SK.SkyClampSeconds, launch.markers.clamp / fps), "sky lightning times = Aerie_RingLaunch detach / clamp markers")
	check(SK.SkyMaxTargets == 2 and SK.SkyCooldown >= 60 and SK.SkyBreakRange >= SK.SkyRange and near(SK.SkyTelegraphSeconds, 0.8), "sky lightning: 2 targets, long cooldown, ~0.8 s telegraph")
	check(SK.SkyDamage >= 1000, "the bolt always kills")
	for _, wolf in { "Frostfang", "Anubis" } do
		local clips = CLIPS[wolf]
		check(clips and near(SK.WolfHowlSeconds, clips.Howl.markers.howl_start / fps) and near(SK.WolfBiteSeconds, clips.Bite.markers.contact / fps) and near(SK.WolfAbilitySeconds, clips.Ability.markers.release / fps), wolf .. ": skill hits on the Howl / Bite / Ability markers")
		check(_G.port.FollowerHeight[wolf] == 5.5 and _G.port.WildHeight[wolf] == 6.2 and _G.port.Health[wolf] and _G.port.Patrol[wolf], wolf .. ": sizes, health and patrol")
	end
	check(_G.port.WolfPounce.Frostfang == SK.PounceDamage and _G.port.WolfPounce.Anubis == SK.JudgmentDamage, "reveal mirror WolfPounce")
	check(_G.port.WolfBite.Frostfang == SK.FrostFangDamage and _G.port.WolfBite.Anubis == SK.EmpBiteDamage, "reveal mirror WolfBite")
	check(_G.port.WolfCall.Frostfang == SK.MoonHowlRadius and _G.port.WolfCall.Anubis == SK.PulseScanRadius, "reveal mirror WolfCall")
	for _, cd in { SK.MoonHowlCooldown, SK.PounceCooldown, SK.FrostFangCooldown, SK.PulseScanCooldown, SK.EmpBiteCooldown, SK.JudgmentCooldown } do
		check(cd >= 8 and cd <= 30, "wolf cooldowns are 8-30 s")
	end
	check(near(1 - SK.FrostFangSlow, 0.6) and near(SK.MoonHowlHaste, 1.15) and SK.JudgmentWidth == 3 and SK.JudgmentLength == 40, "wolf skill numbers as briefed")
	local sizes = { Aerie = { 4.5, 5.5 }, Buoy = { 4, 4.5 }, Brineback = { 4, 4.8 }, Cairn = { 6.5, 7.5 } }
	for id, hw in sizes do
		check(_G.port.FollowerHeight[id] == hw[1] and _G.port.WildHeight[id] == hw[2], id .. ": real follower / wild heights")
	end
	check(CinematicConfig.Actor.Height.Aerie == _G.port.FollowerHeight.Aerie, "the cinematic Aerie is its follower height")

	local function eagleOf()
		local m = { Name = "Aerie", attrs = {} }
		function m.SetAttribute(self, k, v)
			self.attrs[k] = v
		end
		return m
	end

	-- Sky lightning: launch, clamp, telegraph, bolt
	local h = skillHarness()
	local api = h.api
	api.ready.drop, api.ready.slam, api.ready.ring, api.ready.sky = math.huge, math.huge, math.huge, 0
	local owner = { Name = "Owner", team = "Teal" }
	local eagle = eagleOf()
	local skyCF = CF.new(0, 10, 0)
	local a = newModel("A", V3.new(10, 3, 0), "Amber", h.world)
	local b = newModel("B", V3.new(20, 3, 0), "Amber", h.world)
	local c = newModel("C", V3.new(30, 3, 0), "Amber", h.world)
	local mate = newModel("Mate", V3.new(5, 3, 0), "Teal", h.world)
	local far = newModel("Far", V3.new(SK.SkyRange + 10, 3, 0), "Amber", h.world)
	api.aerieStep(owner, eagle, skyCF, FLY, false)
	local shot = select(5, api.state())
	check(shot and #shot.targets == 2 and shot.targets[1].model == a and shot.targets[2].model == b, "sky lightning picks the 2 nearest enemies in range")
	check(fxKinds(h, "Sky") == 2 and eagle.attrs.SkillClip == "Aerie_RingLaunch" and eagle.attrs.ActionAt == FLY, "Sky fx per target; the eagle plays Aerie_RingLaunch")
	local skyFx = first(h.fx, ofKind("Sky"))
	check(skyFx.args[1] == eagle and skyFx.args[3] == SK.SkyClampSeconds and skyFx.args[4] == SK.SkyTelegraphSeconds, "Sky fx (eagle, target, clamp, telegraph)")
	check(api.ready.sky == FLY + SK.SkyCooldown and #h.log == 0 and not a.root.Anchored, "cooldown starts; nothing happens before the clamp")
	api.aerieStep(owner, eagle, skyCF, FLY + SK.SkyClampSeconds - 0.01, false)
	check(not a.root.Anchored and select(4, api.state()), "the rings still fly; the eagle is busy")
	api.aerieStep(owner, eagle, skyCF, FLY + SK.SkyClampSeconds, false)
	check(a.root.Anchored and b.root.Anchored and api.holds[a].kind == "Sky" and api.holds[b].kind == "Sky", "clamped: both held under the telegraph")
	check(h.gate.nonCountingTag(a) == "SkyLightning" and h.gate.nonCountingTag(b) == "SkyLightning", "both tagged non-counting at the clamp")
	check(not c.root.Anchored and not mate.root.Anchored and not far.root.Anchored, "a third enemy, teammates and enemies out of range are left alone")
	api.stepHolds(FLY + SK.SkyClampSeconds + SK.SkyTelegraphSeconds / 2)
	check(#h.log == 0 and a.root.Anchored, "the telegraph: no strike yet")
	api.stepHolds(FLY + SK.SkyClampSeconds + SK.SkyTelegraphSeconds + 0.01)
	local strikes = {}
	for _, e in h.log do
		strikes[e.model] = e
	end
	check(strikes[a] and strikes[a].kind == "hazard" and strikes[a].source == "SkyLightning" and strikes[a].amount == SK.SkyDamage and strikes[a].tagged == "SkyLightning", "the bolt: SkyDamage through hazardDamage, tagged first")
	check(strikes[b] and a.humanoid.Health == 0 and b.humanoid.Health == 0 and not a.root.Anchored and api.holds[a] == nil, "both struck dead and let go")
	check(fxKinds(h, "Bolt") == 2 and first(h.fx, ofKind("Bolt")).args[2] == SK.SkyBoltHeight, "a Bolt fx per strike")
	check(h.gate.isNonCountingKill(a, nil, nil) and h.gate.isNonCountingKill(b, nil, nil), "a sky lightning kill never counts")
	h.fx = {}
	api.aerieStep(owner, eagle, skyCF, FLY + 5, false)
	check(fxKinds(h, "Sky") == 0, "no sky lightning during SkyCooldown")
	check(not select(4, api.state()), "the eagle is free again")

	-- a miss (out of range at the clamp) and a teammate at the clamp
	local h2 = skillHarness()
	h2.api.ready.drop, h2.api.ready.slam, h2.api.ready.ring, h2.api.ready.sky = math.huge, math.huge, math.huge, 0
	local runner = newModel("Runner", V3.new(10, 3, 0), "Amber", h2.world)
	local turncoat = newModel("Turncoat", V3.new(12, 3, 0), "Amber", h2.world)
	h2.api.aerieStep(owner, eagle, skyCF, FLY, false)
	runner.root.CFrame = CF.new(SK.SkyBreakRange + 5, 3, 0)
	turncoat.attrs.CrosswireTeam = "Teal"
	h2.api.aerieStep(owner, eagle, skyCF, FLY + SK.SkyClampSeconds, false)
	check(not runner.root.Anchored and not turncoat.root.Anchored and fxKinds(h2, "Release") == 2 and #h2.log == 0, "out of range or no longer an enemy at the clamp: a miss")
	check(h2.api.ready.sky == FLY + SK.SkyCooldown and h2.gate.nonCountingTag(runner) == nil, "a miss keeps the cooldown and tags nobody")

	-- cancelled during the telegraph: no bolt, back where it stood, tag cleared
	local h3 = skillHarness()
	h3.api.ready.drop, h3.api.ready.slam, h3.api.ready.ring, h3.api.ready.sky = math.huge, math.huge, math.huge, 0
	local held = newModel("Held", V3.new(10, 3, 0), "Amber", h3.world)
	h3.api.aerieStep(owner, eagle, skyCF, FLY, false)
	h3.api.aerieStep(owner, eagle, skyCF, FLY + SK.SkyClampSeconds, false)
	check(held.root.Anchored, "held for the bolt")
	h3.api.cancelAerie()
	h3.api.stepHolds(FLY + SK.SkyClampSeconds + SK.SkyTelegraphSeconds + 1)
	check(not held.root.Anchored and #h3.log == 0 and h3.gate.nonCountingTag(held) == nil and held.humanoid.Health == 100, "cancelAerie during the telegraph: no strike, no tag")
	-- an EMP'd owner starts nothing
	local h4 = skillHarness()
	h4.api.ready.drop, h4.api.ready.slam, h4.api.ready.ring, h4.api.ready.sky = math.huge, math.huge, math.huge, 0
	newModel("Target", V3.new(10, 3, 0), "Amber", h4.world)
	local jammedOwner = { Name = "Jammed", team = "Teal", Character = newModel("JammedBody", V3.new(0, 3, 0), "Teal") }
	jammedOwner.Character.attrs.EmpUntil = h4.now + 3
	check(h4.api.jammed(jammedOwner) and not h4.api.jammed(owner), "jammed() reads EmpUntil against server time")
	h4.api.aerieStep(jammedOwner, eagle, skyCF, FLY, false)
	check(select(5, h4.api.state()) == nil and fxKinds(h4, "Sky") == 0, "an EMP'd owner's Aerie starts no skill")

	-- Frostfang: Moon Howl, Shadow Pounce, Frost Fang
	local function wolfOf(name)
		local m = { Name = name, attrs = {} }
		function m.SetAttribute(self, k, v)
			self.attrs[k] = v
		end
		return m
	end
	local function run(hh, own, id, wm, ownerRoot, cf, from, to)
		local out = cf
		local t = from
		while t < to do
			t += 1 / 30
			out = hh.api.wolfStep(own, id, wm, ownerRoot, out, t, 1 / 30, 1)
			hh.api.stepHolds(t)
		end
		return out, t
	end
	local hf = skillHarness()
	local ownerBody = newModel("OwnerBody", V3.new(0, 3, 0), "Teal")
	local wolfOwner = { Name = "WolfOwner", team = "Teal", Character = ownerBody }
	local mateBody = newModel("MateBody", V3.new(0, 3, 10), "Teal")
	local farMate = newModel("FarMate", V3.new(0, 3, 60), "Teal")
	local enemyBody = newModel("EnemyBody", V3.new(20, 3, 0), "Amber", hf.world)
	local mateP, farP, enemyP = { team = "Teal", Character = mateBody }, { team = "Teal", Character = farMate }, { team = "Amber", Character = enemyBody }
	hf.players = { wolfOwner, mateP, farP, enemyP }
	local frost = wolfOf("Frostfang")
	local t0 = FLY
	local cf = hf.api.wolfStep(wolfOwner, "Frostfang", frost, ownerBody.root, CF.new(4, 3, 3), t0, 1 / 30, 1)
	local w = hf.api.wolves.Frostfang
	check(w.act and w.act.skill == "MoonHowl" and frost.attrs.SkillClip == "Howl" and frost.attrs.ActionAt == t0, "Frostfang opens with Moon Howl (Howl clip)")
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, t0, t0 + SK.WolfHowlSeconds + 0.01)
	check(enemyBody.attrs.SpottedUntil == hf.now + SK.MoonHowlRevealSeconds and enemyBody.attrs.SpottedTeam == "Teal", "Moon Howl reveals the enemy to the owner's team")
	local hasted = {}
	for _, s in hf.statuses do
		if s.status == "Hasted" then
			hasted[s.model] = s
		end
	end
	check(hasted[ownerBody] and hasted[mateBody] and not hasted[farMate] and not hasted[enemyBody], "teammates near the owner (and the owner) are hasted; far ones and enemies are not")
	check(hasted[mateBody].factor == SK.MoonHowlHaste and hasted[mateBody].seconds == SK.MoonHowlHasteSeconds, "haste factor and seconds")
	check(fxKinds(hf, "Howl") == 1 and #hf.log == 0, "Howl fx, no damage")
	local t1 = t0 + SK.WolfHowlSeconds + SK.WolfRecoverSeconds + 0.05
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, t0 + SK.WolfHowlSeconds + 0.01, t1)
	check(w.act and w.act.skill == "ShadowPounce" and frost.attrs.SkillClip == "Ability", "then Shadow Pounce (Ability clip)")
	local pounceAt = w.act.hitAt
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, t1, pounceAt + 0.02)
	local pounce = first(hf.log, ofSource("ShadowPounce"))
	check(pounce and pounce.kind == "damage" and pounce.by == wolfOwner and pounce.amount == SK.PounceDamage and pounce.model == enemyBody, "the pounce bites on the release frame (credited, counts)")
	check((cf.Position - enemyBody.root.Position).Magnitude <= SK.WolfBiteReach + 0.5, "the wolf leapt onto the target")
	check(enemyBody.root.Anchored and hf.api.holds[enemyBody].kind == "Pin" and fxKinds(hf, "Pin") == 1, "the target is pinned (root anchored)")
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, pounceAt + 0.02, pounceAt + SK.PouncePinSeconds + 0.05)
	check(not enemyBody.root.Anchored and hf.api.holds[enemyBody] == nil, "the pin ends after PouncePinSeconds")
	enemyBody.root.CFrame = CF.new(8, 3, 0) -- the wolf has gone back to heel; the enemy walks into bite range
	local t2 = pounceAt + SK.PouncePinSeconds + 0.1
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, t2 - 0.05, t2)
	check(w.act and w.act.skill == "FrostFang" and frost.attrs.SkillClip == "Bite", "then Frost Fang (Bite clip)")
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, t2, w.act.hitAt + 0.02)
	local fang = first(hf.log, ofSource("FrostFang"))
	local slow = first(hf.statuses, function(s)
		return s.status == "Slowed"
	end)
	check(fang and fang.amount == SK.FrostFangDamage and slow and slow.model == enemyBody and slow.factor == SK.FrostFangSlow and slow.seconds == SK.FrostFangSlowSeconds, "Frost Fang: damage and a 60% slow")
	check(fxKinds(hf, "Frost") == 1, "Frost fx")
	-- cancel mid-pin
	hf.api.wolves.Frostfang.ready.ShadowPounce = 0
	hf.api.wolves.Frostfang.ready.MoonHowl = math.huge
	hf.api.wolves.Frostfang.act = nil
	enemyBody.humanoid.Health = 100
	cf = run(hf, wolfOwner, "Frostfang", frost, ownerBody.root, cf, 200, 200 + SK.WolfAbilitySeconds + 0.05)
	check(enemyBody.root.Anchored, "pinned again")
	hf.api.cancelWolf("Frostfang")
	check(not enemyBody.root.Anchored and hf.api.holds[enemyBody] == nil, "cancelWolf lets its pin go")
	-- no enemies: it heels at the owner's side
	local hh = skillHarness()
	local lone = { Name = "Lone", team = "Teal", Character = newModel("LoneBody", V3.new(0, 3, 0), "Teal") }
	local heelCF = run(hh, lone, "Frostfang", wolfOf("Frostfang"), lone.Character.root, CF.new(20, 3, 20), FLY, FLY + 3)
	local heelGoal = V3.new(SK.WolfHeelSide, 3, SK.WolfHeelBack)
	check((heelCF.Position - heelGoal).Magnitude < 0.1 and #hh.log == 0, "with nobody to fight the wolf heels beside its owner")

	-- Anubis: Pulse Scan (through walls), Judgment Beam (a line), EMP Bite
	local ha = skillHarness()
	local aOwnerBody = newModel("AOwner", V3.new(-4, 3, 3), "Teal")
	local aOwner = { Name = "AOwner", team = "Teal", Character = aOwnerBody }
	local inLine = newModel("InLine", V3.new(0, 4.5, -20), "Amber", ha.world)
	local alsoInLine = newModel("AlsoInLine", V3.new(1, 4.5, -30), "Amber", ha.world)
	local offLine = newModel("OffLine", V3.new(6, 4.5, -25), "Amber", ha.world)
	local behind = newModel("Behind", V3.new(0, 4.5, 35), "Amber", ha.world)
	local aMate = newModel("AMate", V3.new(0, 4.5, -25), "Teal", ha.world)
	local anubis = wolfOf("Anubis")
	local acf = ha.api.wolfStep(aOwner, "Anubis", anubis, aOwnerBody.root, CF.new(0, 3, 0), FLY, 1 / 30, 1)
	local aw = ha.api.wolves.Anubis
	check(aw.act and aw.act.skill == "PulseScan" and anubis.attrs.SkillClip == "Howl", "Anubis opens with Pulse Scan (Howl clip)")
	check(ha.near[#ha.near].walls == true and ha.near[#ha.near].radius == SK.PulseScanRadius, "Pulse Scan looks through walls")
	acf = run(ha, aOwner, "Anubis", anubis, aOwnerBody.root, acf, FLY, FLY + SK.WolfHowlSeconds + 0.01)
	check(inLine.attrs.SpottedUntil == ha.now + SK.PulseScanSeconds and behind.attrs.SpottedTeam == "Teal" and aMate.attrs.SpottedUntil == nil, "every enemy in the radius is revealed to the owner's team")
	check(fxKinds(ha, "Scan") == 1, "Scan fx")
	local ta = FLY + SK.WolfHowlSeconds + SK.WolfRecoverSeconds + 0.05
	acf = run(ha, aOwner, "Anubis", anubis, aOwnerBody.root, acf, FLY + SK.WolfHowlSeconds + 0.01, ta)
	check(aw.act and aw.act.skill == "JudgmentBeam" and anubis.attrs.SkillClip == "Ability", "no enemy in bite range: Judgment Beam (Ability clip)")
	acf = run(ha, aOwner, "Anubis", anubis, aOwnerBody.root, acf, ta, aw.act.hitAt + 0.02)
	local beamHits = {}
	for _, e in ha.log do
		if e.source == "JudgmentBeam" then
			beamHits[e.model] = e
		end
	end
	check(beamHits[inLine] and beamHits[alsoInLine] and beamHits[inLine].amount == SK.JudgmentDamage and beamHits[inLine].by == aOwner, "the beam hits every enemy in its line (credited, counts)")
	check(not beamHits[offLine] and not beamHits[behind] and not beamHits[aMate], "enemies off the line or behind and teammates are not hit")
	local beamFx = first(ha.fx, ofKind("Beam"))
	check(beamFx and near((beamFx.args[2] - beamFx.args[1]).Magnitude, SK.JudgmentLength, 1e-3), "Beam fx along JudgmentLength")
	inLine.root.CFrame = CF.new(0, 4.5, -8)
	local tb = aw.act.ends + 0.05
	acf = run(ha, aOwner, "Anubis", anubis, aOwnerBody.root, acf, aw.act.hitAt + 0.02, tb)
	check(aw.act and aw.act.skill == "EMPBite" and anubis.attrs.SkillClip == "Bite", "an enemy in bite range: EMP Bite (Bite clip)")
	acf = run(ha, aOwner, "Anubis", anubis, aOwnerBody.root, acf, tb, aw.act.hitAt + 0.02)
	local emp = first(ha.log, ofSource("EMPBite"))
	check(emp and emp.model == inLine and emp.amount == SK.EmpBiteDamage, "EMP Bite damage (counts)")
	check(inLine.attrs.EmpStart == ha.now and inLine.attrs.EmpUntil == ha.now + SK.EmpBiteSeconds and fxKinds(ha, "Emp") == 1, "EMP Bite sets EmpStart / EmpUntil (gadgets and skills offline)")
	-- a shielded bite target: a miss
	local hm = skillHarness()
	local mOwner = { Name = "M", team = "Teal", Character = newModel("MBody", V3.new(0, 3, 4), "Teal") }
	local shy = newModel("Shy", V3.new(0, 3, -8), "Amber", hm.world)
	local mw = wolfOf("Anubis")
	hm.api.wolves.Anubis = { owner = mOwner, at = nil, act = nil, ready = { PulseScan = math.huge, JudgmentBeam = math.huge } }
	local mcf = hm.api.wolfStep(mOwner, "Anubis", mw, mOwner.Character.root, CF.new(0, 3, 0), FLY, 1 / 30, 1)
	check(hm.api.wolves.Anubis.act and hm.api.wolves.Anubis.act.skill == "EMPBite", "bite started")
	shy.shield = true
	run(hm, mOwner, "Anubis", mw, mOwner.Character.root, mcf, FLY, FLY + SK.WolfBiteSeconds + 0.05)
	check(#hm.log == 0 and fxKinds(hm, "Release") == 0 and shy.attrs.EmpUntil == nil, "a ForceField at the contact frame: a miss (no Release: other holds' visuals stay)")
	-- a target that ducks behind a wall during the windup: the hit frame re-checks the line, a miss
	local hw = skillHarness()
	local wOwner = { Name = "W", team = "Teal", Character = newModel("WBody", V3.new(0, 3, 4), "Teal") }
	local ducker = newModel("Ducker", V3.new(0, 3, -8), "Amber", hw.world)
	local ww = wolfOf("Anubis")
	hw.api.wolves.Anubis = { owner = wOwner, at = nil, act = nil, ready = { PulseScan = math.huge, JudgmentBeam = math.huge } }
	local wcf = hw.api.wolfStep(wOwner, "Anubis", ww, wOwner.Character.root, CF.new(0, 3, 0), FLY, 1 / 30, 1)
	check(hw.api.wolves.Anubis.act and hw.api.wolves.Anubis.act.skill == "EMPBite", "bite started in the open")
	hw.wall = { IsDescendantOf = function() return false end }
	wcf = run(hw, wOwner, "Anubis", ww, wOwner.Character.root, wcf, FLY, FLY + SK.WolfBiteSeconds + 0.05)
	check(#hw.log == 0 and ducker.attrs.EmpUntil == nil and fxKinds(hw, "Emp") == 0, "a wall between wolf and target on the hit frame: no bite through it")
	check((wcf.Position - V3.new(0, 3, 0)).Magnitude < (ducker.root.Position - V3.new(0, 3, 0)).Magnitude - SK.WolfBiteReach + 0.01, "the leap stops short of the wall")
	-- the owner goes down or sits: the wolf keeps its cooldowns and its place
	local pounceReady = 777
	hw.api.wolves.Anubis.ready.EMPBite = pounceReady
	hw.api.cancelWolf("Anubis", true)
	check(hw.api.wolves.Anubis.owner == wOwner and hw.api.wolves.Anubis.ready.EMPBite == pounceReady and hw.api.wolves.Anubis.at ~= nil, "an interrupted wolf keeps owner, cooldowns and place")
	hw.api.cancelWolf("Anubis")
	hw.api.wolfStep(wOwner, "Anubis", ww, wOwner.Character.root, CF.new(0, 3, 0), FLY + 5, 1 / 30, 1)
	check(hw.api.wolves.Anubis.ready.EMPBite == pounceReady, "re-taming by the same owner does not recharge a skill")
	local other = { Name = "O", team = "Teal", Character = newModel("OBody", V3.new(0, 3, 4), "Teal") }
	hw.api.cancelWolf("Anubis")
	hw.api.wolfStep(other, "Anubis", ww, other.Character.root, CF.new(0, 3, 0), FLY + 6, 1 / 30, 1)
	check(hw.api.wolves.Anubis.owner == other and hw.api.wolves.Anubis.ready.EMPBite ~= pounceReady, "a new owner gets a fresh wolf")
	-- an EMP'd owner's wolf starts nothing
	local hj = skillHarness()
	local jOwner = { Name = "J", team = "Teal", Character = newModel("JBody", V3.new(0, 3, 4), "Teal") }
	jOwner.Character.attrs.EmpUntil = hj.now + 2
	newModel("Foe", V3.new(0, 3, -8), "Amber", hj.world)
	hj.api.wolfStep(jOwner, "Frostfang", wolfOf("Frostfang"), jOwner.Character.root, CF.new(0, 3, 0), FLY, 1 / 30, 1)
	check(hj.api.wolves.Frostfang.act == nil, "an EMP'd owner's wolf starts no skill")
end

-- 10. Client: the new CompanionSkillFx kinds
do
	local fxSource = normal("src/client/Controllers/CompanionSkillFx.luau")
	local from = assert(fxSource:find("-- Presentation constants", 1, true))
	local to = assert(fxSource:find("\n-- Helpers\n", 1, true))
	local place = rb.Instance.new("DataModel")
	local ws = place:GetService("Workspace")
	local env = table.clone(rb)
	env.CompanionSkillFx = {}
	env.Players = { LocalPlayer = {} }
	env.workspace = ws
	env.SK = SK
	local parse = luau.load(fxSource:sub(from, to) .. "\nreturn CompanionSkillFx.parse", { debugName = "CompanionSkillFx", environment = env, injectGlobals = true })()
	local eagleM, targetM = rb.Instance.new("Model"), rb.Instance.new("Model")
	eagleM.Parent, targetM.Parent = ws, ws
	local skyEv = parse("Sky", eagleM, targetM, SK.SkyClampSeconds, SK.SkyTelegraphSeconds)
	check(skyEv and skyEv.a == SK.SkyClampSeconds and skyEv.b == SK.SkyTelegraphSeconds and parse("Sky", eagleM, eagleM, 1, 1) == nil and parse("Sky", eagleM, targetM, 0 / 0, 1) == nil, "fx: Sky")
	local boltEv = parse("Bolt", V3.new(1, 2, 3), SK.SkyBoltHeight)
	check(boltEv and boltEv.a == SK.SkyBoltHeight and parse("Bolt", V3.new(1, 2, 3), 1e9).a <= 200 and parse("Bolt", V3.new(0 / 0, 0, 0), 120) == nil, "fx: Bolt (height clamped)")
	check(parse("Howl", targetM, 40) and parse("Scan", targetM, 60).a == 60 and parse("Howl", "x", 40) == nil and parse("Scan", targetM, math.huge) == nil, "fx: Howl / Scan")
	for _, kind in { "Pin", "Frost", "Emp" } do
		check(parse(kind, targetM, 3) ~= nil and parse(kind, targetM, "3") == nil and parse(kind, 5, 3) == nil, "fx: " .. kind)
	end
	local beamEv = parse("Beam", V3.new(0, 1, 0), V3.new(0, 1, -40))
	check(beamEv and beamEv.at == V3.new(0, 1, 0) and beamEv.to == V3.new(0, 1, -40) and parse("Beam", V3.new(), V3.new(0, 0, 500)) == nil and parse("Beam", V3.new(), 5) == nil, "fx: Beam (length capped)")
end

print(string.format("Cinematic companion skills: %d checks passed", checks))
