-- Minimal Roblox mocks for running the TIDELIFT server modules under the Luau CLI. Test-only; not part of the place.
-- Fake clock + scheduler; generic instances; translation-only CFrame.

NOW = 1000
local queue = {} -- { thread, wake, args }
WARNINGS = {}
CUES = {} -- { player = userId|nil, name, payload }
SNAPSHOTS = 0

local realPrint = print
function warn(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	local msg = table.concat(parts, " ")
	table.insert(WARNINGS, msg)
	realPrint("WARN " .. msg)
end

-- typeof that honours __type on tables
local realTypeof = typeof
function typeof(v)
	if type(v) == "table" then
		local mt = getmetatable(v)
		if type(mt) == "table" and rawget(mt, "__type") then
			return rawget(mt, "__type")
		end
	end
	return realTypeof(v)
end

os = { clock = function() return NOW end, time = function() return math.floor(NOW) end }

-- Scheduler ------------------------------------------------------------------------------------------
local function schedule(thread, wake, ...)
	table.insert(queue, { thread = thread, wake = wake, args = table.pack(...) })
end

local function resume(thread, ...)
	local ok, err = coroutine.resume(thread, ...)
	if not ok then
		error("thread error: " .. tostring(err) .. "\n" .. debug.traceback(thread), 0)
	end
end

task = {}
function task.spawn(fn, ...)
	local thread = if type(fn) == "thread" then fn else coroutine.create(fn)
	resume(thread, ...)
	return thread
end
function task.defer(fn, ...)
	local thread = if type(fn) == "thread" then fn else coroutine.create(fn)
	schedule(thread, NOW, ...)
	return thread
end
function task.delay(sec, fn, ...)
	local thread = coroutine.create(fn)
	schedule(thread, NOW + (sec or 0), ...)
	return thread
end
function task.wait(sec)
	local start = NOW
	local thread = coroutine.running()
	schedule(thread, NOW + (sec or 0))
	coroutine.yield()
	return NOW - start
end
function task.cancel(thread)
	for i = #queue, 1, -1 do
		if queue[i].thread == thread then
			table.remove(queue, i)
		end
	end
	if coroutine.status(thread) == "suspended" then
		coroutine.close(thread)
	end
end

-- Runs everything due up to NOW + dt in time order.
function advance(dt)
	local target = NOW + dt
	while true do
		local bestIndex, best = nil, nil
		for i, item in queue do
			if item.wake <= target + 1e-9 and (best == nil or item.wake < best.wake - 1e-12) then
				bestIndex, best = i, item
			end
		end
		if not best then
			break
		end
		table.remove(queue, bestIndex)
		if best.wake > NOW then
			NOW = best.wake
		end
		if coroutine.status(best.thread) == "suspended" then
			resume(best.thread, table.unpack(best.args, 1, best.args.n))
		end
	end
	NOW = target
end

-- Math types -----------------------------------------------------------------------------------------
local V3 = {}
V3.__index = function(self, k)
	if k == "Magnitude" then
		return math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
	elseif k == "Unit" then
		local m = math.sqrt(self.X * self.X + self.Y * self.Y + self.Z * self.Z)
		return Vector3.new(self.X / m, self.Y / m, self.Z / m)
	end
	return V3[k]
end
V3.__type = "Vector3"
V3.__add = function(a, b) return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z) end
V3.__sub = function(a, b) return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z) end
V3.__mul = function(a, b)
	if type(a) == "number" then a, b = b, a end
	if type(b) == "number" then return Vector3.new(a.X * b, a.Y * b, a.Z * b) end
	return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
V3.__div = function(a, b) return Vector3.new(a.X / b, a.Y / b, a.Z / b) end
V3.__unm = function(a) return Vector3.new(-a.X, -a.Y, -a.Z) end
V3.__eq = function(a, b) return a.X == b.X and a.Y == b.Y and a.Z == b.Z end
V3.__tostring = function(a) return string.format("(%g, %g, %g)", a.X, a.Y, a.Z) end
function V3.Lerp(a, b, t) return a + (b - a) * t end
function V3.Dot(a, b) return a.X * b.X + a.Y * b.Y + a.Z * b.Z end
Vector3 = {}
function Vector3.new(x, y, z) return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3) end
Vector3.zero = Vector3.new(0, 0, 0)
Vector3.one = Vector3.new(1, 1, 1)
Vector3.xAxis = Vector3.new(1, 0, 0)
Vector3.yAxis = Vector3.new(0, 1, 0)
Vector3.zAxis = Vector3.new(0, 0, 1)

local CF = {}
CF.__type = "CFrame"
CF.__index = function(self, k)
	if k == "RightVector" then return Vector3.xAxis end
	if k == "LookVector" then return -Vector3.zAxis end
	if k == "UpVector" then return Vector3.yAxis end
	return CF[k]
end
CF.__mul = function(a, b)
	if typeof(b) == "Vector3" then return a.Position + b end
	return CFrame.new(a.Position + b.Position)
end
CF.__add = function(a, b) return CFrame.new(a.Position + b) end
CF.__sub = function(a, b) return CFrame.new(a.Position - b) end
CF.__eq = function(a, b) return a.Position == b.Position end
function CF.ToObjectSpace(a, b) return CFrame.new(b.Position - a.Position) end
CFrame = {}
function CFrame.new(x, y, z)
	if typeof(x) == "Vector3" then return setmetatable({ Position = x }, CF) end
	return setmetatable({ Position = Vector3.new(x or 0, y or 0, z or 0) }, CF)
end
function CFrame.lookAt(a) return CFrame.new(a) end
function CFrame.Angles() return CFrame.new(0, 0, 0) end
CFrame.identity = CFrame.new(0, 0, 0)

Color3 = {}
function Color3.fromRGB(r, g, b) return setmetatable({ R = r, G = g, B = b }, { __type = "Color3" }) end
UDim = { new = function(s, o) return { Scale = s, Offset = o } end }
UDim2 = {
	new = function(a, b, c, d) return { a, b, c, d } end,
	fromScale = function(a, b) return { a, 0, b, 0 } end,
	fromOffset = function(a, b) return { 0, a, 0, b } end,
}

local function enumProxy(path)
	return setmetatable({}, {
		__index = function(_, k) return path .. "." .. k end,
	})
end
Enum = setmetatable({}, { __index = function(_, k) return enumProxy("Enum." .. k) end })

-- Signals ---------------------------------------------------------------------------------------------
function newSignal()
	local handlers = {}
	local sig = {}
	function sig:Connect(fn)
		local entry = { fn = fn }
		table.insert(handlers, entry)
		return { Disconnect = function() entry.fn = nil end, Connected = true }
	end
	function sig:Fire(...)
		for _, entry in table.clone(handlers) do
			if entry.fn then
				task.spawn(entry.fn, ...)
			end
		end
	end
	function sig:Wait()
		local thread = coroutine.running()
		local conn
		conn = sig:Connect(function(...)
			conn.Disconnect()
			task.spawn(thread, ...)
		end)
		return coroutine.yield()
	end
	return sig
end

-- Instances ------------------------------------------------------------------------------------------
local ISA = {
	Part = { "BasePart", "PVInstance" },
	SpawnLocation = { "Part", "BasePart", "PVInstance" },
	Model = { "PVInstance" },
	SurfaceGui = { "LayerCollector" },
	BillboardGui = { "LayerCollector" },
	Humanoid = {},
}

local Inst = {}
local instMethods = {}
Inst.__type = "Instance"
Inst.__index = function(self, k)
	local props = rawget(self, "_props")
	if k == "Position" then
		local cf = props.CFrame
		if cf then return cf.Position end
	end
	local v = props[k]
	if v ~= nil then return v end
	if instMethods[k] then return instMethods[k] end
	if k == "Parent" then return nil end
	-- child by name
	for _, child in rawget(self, "_children") do
		if child.Name == k then return child end
	end
	return nil
end
Inst.__newindex = function(self, k, v)
	local props = rawget(self, "_props")
	if k == "Parent" then
		local old = props.Parent
		if old == v then return end
		if old then
			local list = rawget(old, "_children")
			for i, c in list do
				if c == self then table.remove(list, i) break end
			end
		end
		props.Parent = v
		if v then table.insert(rawget(v, "_children"), self) end
		return
	end
	if k == "Position" then
		props.CFrame = CFrame.new(v)
		return
	end
	props[k] = v
end
Inst.__tostring = function(self) return self.Name end

function instMethods:IsA(name)
	if self.ClassName == name then return true end
	for _, base in ISA[self.ClassName] or {} do
		if base == name then return true end
	end
	return name == "Instance"
end
function instMethods:GetChildren() return table.clone(rawget(self, "_children")) end
function instMethods:GetDescendants()
	local out = {}
	local function walk(n)
		for _, c in rawget(n, "_children") do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(self)
	return out
end
function instMethods:FindFirstChild(name, recursive)
	for _, c in rawget(self, "_children") do
		if c.Name == name then return c end
	end
	if recursive then
		for _, c in rawget(self, "_children") do
			local f = c:FindFirstChild(name, true)
			if f then return f end
		end
	end
	return nil
end
function instMethods:FindFirstChildOfClass(cls)
	for _, c in rawget(self, "_children") do
		if c.ClassName == cls then return c end
	end
	return nil
end
function instMethods:WaitForChild(name)
	local c = self:FindFirstChild(name)
	if not c then error("WaitForChild missing " .. tostring(name)) end
	return c
end
function instMethods:SetAttribute(k, v) rawget(self, "_props")["@" .. k] = v end
function instMethods:GetAttribute(k) return rawget(self, "_props")["@" .. k] end
function instMethods:Destroy() self.Parent = nil end
function instMethods:PivotTo(cf) rawget(self, "_props").Pivot = cf end
function instMethods:GetPivot() return rawget(self, "_props").Pivot or CFrame.identity end
function instMethods:GetFullName() return self.Name end
function instMethods:IsDescendantOf(other)
	local p = self.Parent
	while p do
		if p == other then return true end
		p = p.Parent
	end
	return false
end

function newInstance(className, props)
	local self = setmetatable({ _props = { ClassName = className, Name = className }, _children = {} }, Inst)
	if className == "ProximityPrompt" then
		rawget(self, "_props").Triggered = newSignal()
		rawget(self, "_props").Enabled = true
	elseif className == "RemoteEvent" then
		rawget(self, "_props").OnServerEvent = newSignal()
		local remote = self
		rawget(self, "_props").FireAllClients = function(_, a, b)
			if remote.Name == "Cue" then
				table.insert(CUES, { player = nil, name = a, payload = b })
			elseif remote.Name == "Snapshot" then
				SNAPSHOTS += 1
				LAST_SNAPSHOT = a
			end
		end
		rawget(self, "_props").FireClient = function(_, player, a, b)
			if remote.Name == "Cue" then
				table.insert(CUES, { player = player.UserId, name = a, payload = b })
			end
		end
	end
	for k, v in props or {} do
		self[k] = v
	end
	return self
end

Instance = { new = function(cls) return newInstance(cls) end }

OverlapParams = { new = function() return {} end }
RaycastParams = { new = function() return {} end }

-- Services ---------------------------------------------------------------------------------------------
Workspace = newInstance("Workspace", { Name = "Workspace" })
local ReplicatedStorage = newInstance("ReplicatedStorage", { Name = "ReplicatedStorage" })
local Lighting = newInstance("Lighting", { Name = "Lighting" })
Players = newInstance("Players", { Name = "Players" })
rawget(Players, "_props").PlayerAdded = newSignal()
rawget(Players, "_props").PlayerRemoving = newSignal()
rawget(Players, "_props").GetPlayers = function()
	local out = {}
	for _, c in rawget(Players, "_children") do
		if c.ClassName == "Player" then table.insert(out, c) end
	end
	return out
end
rawget(Workspace, "_props").GetServerTimeNow = function() return NOW end

-- Characters are approximated by their root position (a point) for the clearance box.
rawget(Workspace, "_props").GetPartBoundsInBox = function(_, cf, size, params)
	local out = {}
	local c = cf.Position
	for _, character in params.FilterDescendantsInstances or {} do
		local root = character:FindFirstChild("HumanoidRootPart")
		if root then
			local p = root.Position
			if math.abs(p.X - c.X) <= size.X / 2 and math.abs(p.Y - c.Y) <= size.Y / 2 and math.abs(p.Z - c.Z) <= size.Z / 2 then
				table.insert(out, root)
			end
		end
	end
	return out
end
-- Ground ray: hits if FLOOR_AT(x, z) is within the ray.
FLOOR_AT = function(_x, _z) return nil end
rawget(Workspace, "_props").Raycast = function(_, origin, dir)
	local floor = FLOOR_AT(origin.X, origin.Z)
	if floor and floor <= origin.Y and floor >= origin.Y + dir.Y then
		return { Position = Vector3.new(origin.X, floor, origin.Z) }
	end
	return nil
end

rawget(Players, "_props").GetPlayerByUserId = function(_, userId)
	for _, c in rawget(Players, "_children") do
		if c.ClassName == "Player" and c.UserId == userId then return c end
	end
	return nil
end

-- RunService / HttpService (Milestone 3) ------------------------------------------------------------------
IS_STUDIO = false -- RunService:IsStudio(); set before a PlayerData is created
local RunService = { IsStudio = function() return IS_STUDIO end }
local guidCount = 0
local HttpService = {
	GenerateGUID = function()
		guidCount += 1
		return string.format("guid-%d", guidCount)
	end,
}

-- DataStoreService (Milestone 3) ------------------------------------------------------------------------
-- Values are deep-copied in and out. UpdateAsync waits the latency, runs the transform in a coroutine (an error
-- if it yields), and writes unless it returned nil. The fail list is a queue of injected failures, decided when a
-- call starts: "before" throws without writing; "after" writes, then throws (a lost reply). A table entry
-- { key = k, mode = m, store = s? } only matches key k (and store s). failAll makes every call throw.
-- The game's service (game:GetService) is driven by the globals below; newDataStoreService() makes a separate
-- one with its own storage and flags, for a second simulated server or an isolated PlayerData.
DATASTORE_DISABLED = false -- GetDataStore throws (Studio without API access)
DATASTORES = {} -- store name -> key -> value
DS_LATENCY = 0.1
DS_FAIL = {}
DS_FAIL_ALL = false
DS_GET_FAIL = false -- GetAsync throws (the Studio probe fails)
DS_CALLS = {} -- { op, store, key, wrote, done, at = start time, doneAt = reply time }
DS_BUDGET = 100
DS_STORE_NAMES = {} -- every name GetDataStore was asked for

-- Deep copy that rejects anything a DataStore cannot hold (functions, metatables, non-finite numbers).
local function dsCopy(value, path)
	path = path or "value"
	local t = type(value)
	if t == "nil" or t == "boolean" or t == "string" then
		return value
	elseif t == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			error("DataStore cannot store " .. path .. " = " .. tostring(value))
		end
		return value
	elseif t == "table" then
		if getmetatable(value) ~= nil then
			error("DataStore cannot store a table with a metatable at " .. path)
		end
		local out = {}
		for k, v in value do
			if type(k) ~= "string" and type(k) ~= "number" then
				error("DataStore cannot store key type " .. type(k) .. " at " .. path)
			end
			out[k] = dsCopy(v, path .. "." .. tostring(k))
		end
		return out
	end
	error("DataStore cannot store " .. t .. " at " .. path)
end
DS_COPY = dsCopy

-- env fields: stores, calls, names, fail, failAll, getFail, disabled, budget, latency.
local function makeDataStoreService(env)
	local function takeFailure(storeName, key)
		local list = env.fail
		for i, f in list do
			if type(f) == "string" then
				table.remove(list, i)
				return f
			elseif f.key == key and (f.store == nil or f.store == storeName) then
				table.remove(list, i)
				return f.mode
			end
		end
		return nil
	end

	local storeCache = {}
	local function makeStore(name)
		if storeCache[name] then return storeCache[name] end
		env.stores[name] = env.stores[name] or {}
		local store = {}
		function store:UpdateAsync(key, fn)
			local call = { op = "UpdateAsync", store = name, key = key, wrote = false, done = false, at = NOW }
			table.insert(env.calls, call)
			local failure = takeFailure(name, key) -- decided at call start: a call already in flight never takes it
			task.wait(env.latency)
			call.done = true
			call.doneAt = NOW
			if env.failAll then error("mock DataStore outage") end
			if failure == "before" then error("mock DataStore failure before write") end
			local data = env.stores[name]
			local co = coroutine.create(fn)
			local ok, result = coroutine.resume(co, dsCopy(data[key]), nil)
			if not ok then error("UpdateAsync transform errored: " .. tostring(result)) end
			if coroutine.status(co) ~= "dead" then error("UpdateAsync transform yielded") end
			if result ~= nil then
				data[key] = dsCopy(result)
				call.wrote = true
			end
			if failure == "after" then error("mock DataStore lost reply after write") end
			if result == nil then return nil end
			return dsCopy(data[key]), {}
		end
		function store:GetAsync(key)
			local call = { op = "GetAsync", store = name, key = key, wrote = false, done = false, at = NOW }
			table.insert(env.calls, call)
			task.wait(env.latency)
			call.done = true
			call.doneAt = NOW
			if env.getFail or env.failAll then error("mock GetAsync failure") end
			return dsCopy(env.stores[name][key])
		end
		function store:SetAsync(key, value)
			table.insert(env.calls, { op = "SetAsync", store = name, key = key, wrote = true, done = true })
			task.wait(env.latency)
			env.stores[name][key] = dsCopy(value)
		end
		function store:RemoveAsync(key)
			table.insert(env.calls, { op = "RemoveAsync", store = name, key = key, wrote = true, done = true })
			task.wait(env.latency)
			env.stores[name][key] = nil
		end
		storeCache[name] = store
		return store
	end

	return {
		GetDataStore = function(_, name)
			table.insert(env.names, name)
			if env.disabled then
				error("You must publish this place to the web to access DataStore. Studio access to APIs is not allowed.")
			end
			return makeStore(name)
		end,
		GetRequestBudgetForRequestType = function(_, _requestType)
			return env.budget
		end,
	}
end

-- The game's service reads the globals at every call, so tests can reassign them.
local GLOBAL_DS_ENV = setmetatable({}, {
	__index = function(_, k)
		if k == "stores" then return DATASTORES
		elseif k == "calls" then return DS_CALLS
		elseif k == "names" then return DS_STORE_NAMES
		elseif k == "fail" then return DS_FAIL
		elseif k == "failAll" then return DS_FAIL_ALL
		elseif k == "getFail" then return DS_GET_FAIL
		elseif k == "disabled" then return DATASTORE_DISABLED
		elseif k == "budget" then return DS_BUDGET
		elseif k == "latency" then return DS_LATENCY
		end
		return nil
	end,
})
local DataStoreService = makeDataStoreService(GLOBAL_DS_ENV)

-- A separate DataStoreService (another simulated server's view of its own data, or an isolated test). Its
-- storage and flags are fields of the returned table: stores, calls, names, fail, failAll, getFail, disabled,
-- budget, latency.
function newDataStoreService()
	local env = {
		stores = {},
		calls = {},
		names = {},
		fail = {},
		failAll = false,
		getFail = false,
		disabled = false,
		budget = 100,
		latency = 0.1,
	}
	local service = makeDataStoreService(env)
	env.GetDataStore = service.GetDataStore
	env.GetRequestBudgetForRequestType = service.GetRequestBudgetForRequestType
	return env
end

-- AnalyticsService (Milestone 3) -------------------------------------------------------------------------
ANALYTICS = {} -- { kind = "Onboarding" | "Funnel", userId, step, stepName, funnelName?, sessionId? }
ANALYTICS_FAIL = false
local AnalyticsService = {
	LogOnboardingFunnelStepEvent = function(_, player, step, stepName)
		if ANALYTICS_FAIL then error("mock analytics failure") end
		table.insert(ANALYTICS, { kind = "Onboarding", userId = player.UserId, step = step, stepName = stepName })
	end,
	LogFunnelStepEvent = function(_, player, funnelName, sessionId, step, stepName)
		if ANALYTICS_FAIL then error("mock analytics failure") end
		table.insert(ANALYTICS, {
			kind = "Funnel",
			userId = player.UserId,
			funnelName = funnelName,
			sessionId = sessionId,
			step = step,
			stepName = stepName,
		})
	end,
}

CLOSE_HANDLERS = {} -- game:BindToClose functions, in bind order

local services = {
	Workspace = Workspace,
	ReplicatedStorage = ReplicatedStorage,
	Lighting = Lighting,
	Players = Players,
	RunService = RunService,
	HttpService = HttpService,
	DataStoreService = DataStoreService,
	AnalyticsService = AnalyticsService,
}
game = {
	JobId = "sim-job",
	GetService = function(_, name) return services[name] or error("no service " .. name) end,
	BindToClose = function(_, fn) table.insert(CLOSE_HANDLERS, fn) end,
}
SERVICES = services

-- Players ----------------------------------------------------------------------------------------------
local nextUserId = 100
-- `userId` reuses an id (a rejoin); otherwise the next free one is taken.
function addPlayer(name, position, userId)
	local id = userId
	if id == nil then
		nextUserId += 1
		id = nextUserId
	end
	local player = newInstance("Player", { Name = name, DisplayName = name, UserId = id })
	rawget(player, "_props").CharacterAdded = newSignal()
	rawget(player, "_props").CharacterRemoving = newSignal()
	local function spawnCharacter(pos)
		local character = newInstance("Model", { Name = name })
		local humanoid = newInstance("Humanoid", {
			Name = "Humanoid",
			Health = 100,
			HipHeight = 2,
			RigType = "Enum.HumanoidRigType.R15",
			FloorMaterial = "Enum.Material.Concrete",
			WalkSpeed = 16,
		})
		rawget(humanoid, "_props").Died = newSignal()
		humanoid.Parent = character
		local root = newInstance("Part", { Name = "HumanoidRootPart", Size = Vector3.new(2, 2, 1) })
		root.CFrame = CFrame.new(pos)
		root.Parent = character
		player.Character = character
		character.Parent = Workspace
		player.CharacterAdded:Fire(character)
		return character
	end
	rawget(player, "_props").SpawnCharacter = spawnCharacter
	rawget(player, "_props").LoadCharacterAsync = function(self)
		if self.Character then
			self.CharacterRemoving:Fire(self.Character)
			self.Character.Parent = nil
		end
		self.LOADS = (self.LOADS or 0) + 1
		spawnCharacter(Vector3.new(-12, 15, -6))
	end
	player.Parent = Players
	Players.PlayerAdded:Fire(player)
	spawnCharacter(position)
	return player
end

function removePlayer(player)
	Players.PlayerRemoving:Fire(player)
	player.Parent = nil
end

-- Moves a player's root so its feet stand on floor Y (R15 hip 2, root half-height 1).
function standAt(player, x, floorY, z)
	player.Character.HumanoidRootPart.CFrame = CFrame.new(Vector3.new(x, floorY + 3, z))
end

-- Module loader ---------------------------------------------------------------------------------------
MODULE_DEFS = {}
local cache = {}
local function marker(folder, name)
	return { __marker = true, folder = folder, name = name }
end
function makeFolder(folderName, names)
	local folder = newInstance("Folder", { Name = folderName })
	for _, n in names do
		local m = newInstance("ModuleScript", { Name = n })
		rawget(m, "_props").__marker = marker(folderName, n)
		m.Parent = folder
	end
	return folder
end
local realRequire = require
function require(target)
	local m = if type(target) == "table" and rawget(target, "_props") then target.__marker else target
	if type(m) ~= "table" or not m.__marker then
		return realRequire(target)
	end
	local key = m.folder .. "/" .. m.name
	if cache[key] ~= nil then return cache[key] end
	local def = MODULE_DEFS[key] or error("no module " .. key)
	local folder = FOLDERS[m.folder]
	local script = { Parent = folder, Name = m.name }
	local result = def(script)
	cache[key] = result
	return result
end
FOLDERS = {}
