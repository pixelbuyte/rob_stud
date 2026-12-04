--!strict
-- Studio test harness for the M2 interactive test room. Never runs on its own: call it from the command bar or
-- DevCommands, e.g.
--   local Dev = require(game.ServerScriptService.CrosswireServer.Environment.EnvDev)
--   Dev.buildTestRoom()          -- workspace.EnvTestRoom, from the test_room_shell kit (or a parts shell if absent)
--   Dev.selfTest()               -- headless logic checks, prints PASS/FAIL per check, returns (passed, results)
--   Dev.damage("wall_concrete", 200)   Dev.breachAll()   Dev.reset()   Dev.stats()
--   Dev.mapTest("Blacksite")     -- arena placement data checks (+ a live place / register / remove when the arena is up)
--
-- The room follows the M2 brief: main room + back room split by a partition holding the destructible wall, the
-- door (with its light switch beside it) and the glass window; chair + crates as physics props, an office desk with a
-- drawer, three ceiling lamps on one switch group, an alarm beacon, and protected spawn volumes at both ends.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local Environment = require(script.Parent.Environment)
local DestructionService = require(script.Parent.DestructionService)
local HazardService = require(script.Parent.HazardService)

local EnvDev = {}

local GROUP = "TestRoom"
local DYNAMIC = { office_chair = true, crate_wood = true }

-- Fallback placements (Roblox model space of the room: floor at y 0, main room z < 8, partition at z = 8,
-- module fronts face -Z = the main room). Used when the shell kit has no slots yet.
local FALLBACK_SLOTS = {
	{ module = "wall_concrete", position = Vector3.new(0, 0, 8), rotationY = 0 },
	{ module = "door_wood", position = Vector3.new(-12, 0, 8), rotationY = 0 },
	{ module = "window_glass", position = Vector3.new(12, 3, 8), rotationY = 0 },
	{ module = "light_switch", position = Vector3.new(-8.6, 3.6, 7.5), rotationY = 0 },
	{ module = "ceiling_lamp", position = Vector3.new(-10, 11, -6), rotationY = 0 },
	{ module = "ceiling_lamp", position = Vector3.new(10, 11, -6), rotationY = 0 },
	{ module = "ceiling_lamp", position = Vector3.new(0, 11, 14), rotationY = 0 },
	{ module = "office_chair", position = Vector3.new(-5, 0, -4), rotationY = 30 },
	{ module = "desk_office", position = Vector3.new(-18.4, 0, -12), rotationY = -90 },
	{ module = "crate_wood", position = Vector3.new(14, 0, -12), rotationY = 10 },
	{ module = "crate_wood", position = Vector3.new(15.5, 0, -6.5), rotationY = -5 },
	{ module = "office_chair", position = Vector3.new(6, 0, 14), rotationY = 160 },
}

local function part(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, mat: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = mat
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

-- Parts-only shell matching FALLBACK_SLOTS (40 x 40 interior, storey 11, openings for every module).
local function partsShell(parent: Instance, o: CFrame)
	local wall = Color3.fromRGB(150, 148, 143)
	local low = Color3.fromRGB(75, 78, 82)
	local function box(name: string, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number,
		color: Color3?, mat: Enum.Material?)
		local c = Vector3.new((x0 + x1) / 2, (y0 + y1) / 2, (z0 + z1) / 2)
		part(parent, name, Vector3.new(x1 - x0, y1 - y0, z1 - z0), o * CFrame.new(c), color or wall,
			mat or Enum.Material.Concrete)
	end
	box("Floor", -21, -1, -21, 21, 0, 21, Color3.fromRGB(92, 93, 95), Enum.Material.Concrete)
	box("Ceiling", -21, 11, -21, 21, 12, 21, Color3.fromRGB(59, 60, 63), Enum.Material.Concrete)
	box("WallW", -21, 0, -21, -20, 11, 21)
	box("WallE", 20, 0, -21, 21, 11, 21)
	box("WallN", -20, 0, 20, 20, 11, 21)
	box("WallS_L", -20, 0, -21, -3, 11, -20)
	box("WallS_R", 3, 0, -21, 20, 11, -20)
	box("WallS_Head", -3, 8.5, -21, 3, 11, -20)
	-- partition at z 7.5..8.5
	box("Part_1", -20, 0, 7.5, -14.75, 11, 8.5)
	box("Part_DoorHead", -14.75, 8.25, 7.5, -9.25, 11, 8.5)
	box("Part_2", -9.25, 0, 7.5, -4, 11, 8.5)
	box("Part_3", 4, 0, 7.5, 9, 11, 8.5)
	box("Part_WinSill", 9, 0, 7.5, 15, 3, 8.5)
	box("Part_WinHead", 9, 7, 7.5, 15, 11, 8.5)
	box("Part_4", 15, 0, 7.5, 20, 11, 8.5)
	-- dark wainscot band on the main-room side, yellow safety line on the floor
	box("Band", -20, 0, 7.48, -14.75, 3.2, 7.5, low)
	box("Band2", -9.25, 0, 7.48, -4, 3.2, 7.5, low)
	box("Band3", 4, 0, 7.48, 9, 3.0, 7.5, low)
	box("SafetyLine", -19.5, 0, 4.6, 19.5, 0.02, 5.0, Color3.fromRGB(214, 169, 42), Enum.Material.SmoothPlastic)
end

local function alarm(parent: Instance, cf: CFrame): Model
	local m = Instance.new("Model")
	m.Name = "AlarmBeacon"
	local root = part(m, "Root", Vector3.new(0.9, 0.9, 0.6), cf, Color3.fromRGB(40, 40, 42), Enum.Material.Metal)
	m.PrimaryPart = root
	local beacon = part(m, "Beacon", Vector3.new(0.7, 0.9, 0.7), cf * CFrame.new(0, 0, -0.55),
		Color3.fromRGB(220, 40, 30), Enum.Material.SmoothPlastic)
	beacon.Shape = Enum.PartType.Cylinder
	beacon.CFrame = cf * CFrame.new(0, 0, -0.55) * CFrame.Angles(0, math.rad(90), 0)
	local a = Instance.new("Attachment")
	a.Name = "S_Panel"
	a.Position = Vector3.new(0, -1.6, -0.6)
	a.Parent = root
	m:SetAttribute("Group", GROUP)
	m:SetAttribute("DisplayName", "Alarm")
	m.Parent = parent
	CollectionService:AddTag(m, EnvConfig.Tags.Alarm)
	return m
end

local function protectedVolume(parent: Instance, name: string, cf: CFrame, size: Vector3)
	local p = part(parent, name, size, cf, Color3.fromRGB(0, 200, 120), Enum.Material.ForceField)
	p.Transparency = 0.85
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	CollectionService:AddTag(p, EnvConfig.Tags.Protected)
end

function EnvDev.buildTestRoom(origin: CFrame?): Model
	local o = origin or CFrame.new(0, 0.05, 400)
	local old = Workspace:FindFirstChild("EnvTestRoom")
	if old then
		old:Destroy()
	end
	local room = Instance.new("Model")
	room.Name = "EnvTestRoom"
	room.Parent = Workspace
	local shellKit = EnvKit.get("test_room_shell")
	local slots = FALLBACK_SLOTS
	if shellKit then
		Environment.build("test_room_shell", o, { parent = room, name = "Shell" })
		if shellKit.slots and #shellKit.slots > 0 then
			slots = shellKit.slots :: any
		end
	else
		local shell = Instance.new("Model")
		shell.Name = "Shell"
		shell.Parent = room
		partsShell(shell, o)
	end
	local missing: { [string]: boolean } = {}
	local built = 0
	for i, s in slots do
		if not EnvKit.get(s.module) then
			missing[s.module] = true
			continue
		end
		local cf = o * CFrame.new(s.position) * CFrame.Angles(0, math.rad(s.rotationY), 0)
		local m = Environment.build(s.module, cf, { parent = room, name = ("%s_%02d"):format(s.module, i),
			group = (s :: any).group or GROUP, dynamic = DYNAMIC[s.module] == true })
		if m then
			built += 1
		end
	end
	local fixtures = shellKit and shellKit.fixtures
	if fixtures and #fixtures > 0 then
		-- the shell lists where the alarm button, beacon and emergency light go; they are plain Studio parts
		local beacon, button
		for _, f in fixtures do
			local cf = o * CFrame.new(f.position) * CFrame.Angles(0, math.rad(f.rotationY), 0)
			if f.kind == "alarm_beacon" then
				beacon = cf
			elseif f.kind == "alarm_button" then
				button = cf
			elseif f.kind == "emergency_light" then
				local m = alarm(room, cf)
				m.Name = f.name
				m:SetAttribute("NoPrompt", true)
				m:SetAttribute("DisplayName", "Emergency light")
			end
		end
		if beacon then
			local m = alarm(room, beacon)
			if button then
				local a = (m.PrimaryPart :: BasePart):FindFirstChild("S_Panel") :: Attachment
				a.WorldPosition = button.Position
				part(m, "Button", Vector3.new(0.8, 1.0, 0.25), button * CFrame.new(0, 0, -0.12), Color3.fromRGB(200, 30, 25),
					Enum.Material.SmoothPlastic)
			end
		end
	else
		alarm(room, o * CFrame.new(-6.5, 9, 7.45))
	end
	if shellKit and shellKit.protected and #shellKit.protected > 0 then
		for i, b in shellKit.protected do
			protectedVolume(room, "Protected_" .. i, o * b.cf, b.size)
		end
	else
		protectedVolume(room, "Protected_SpawnMain", o * CFrame.new(0, 4, -16), Vector3.new(14, 8, 7))
		protectedVolume(room, "Protected_SpawnBack", o * CFrame.new(0, 4, 17), Vector3.new(14, 8, 5))
	end
	for name in missing do
		warn(("[EnvDev] kit '%s' not exported / converted yet; slot skipped"):format(name))
	end
	print(("[EnvDev] test room built: %d modules at %s"):format(built, tostring(o.Position)))
	return room
end

-- ------------------------------------------------------------------------------------------------ dev actions
local function modelsOf(kitId: string?): { Model }
	local out = {}
	for m, _ in DestructionService.entries() do
		if kitId == nil or m:GetAttribute("KitId") == kitId then
			table.insert(out, m)
		end
	end
	return out
end

local function anyBox(m: Model): BasePart?
	local col = m:FindFirstChild("Collision")
	if not col then
		return nil
	end
	for _, b in col:GetChildren() do
		if b:IsA("BasePart") and b.CanQuery then
			return b
		end
	end
	return nil
end

function EnvDev.damage(kitId: string?, amount: number)
	for _, m in modelsOf(kitId) do
		local b = anyBox(m)
		if b then
			Environment.applyDamage(b, amount, b.Position, -b.CFrame.LookVector, nil)
		end
	end
end

function EnvDev.breachAll()
	EnvDev.damage(nil, 1000)
end

function EnvDev.reset()
	Environment.reset()
end

function EnvDev.stats(): { [string]: number }
	local s = Environment.stats()
	print("[EnvDev]", s)
	return s
end

-- ------------------------------------------------------------------------------------------------ arena placements
-- Validates an arena's placement data (kits exist, no overlaps, inside bounds, clear of spawn pads). With an arena
-- model in Workspace it also places everything, checks that it registered, and (unless keep) removes it again.
--   Dev.mapTest("Blacksite")                       -- uses workspace.Blacksite if present
--   Dev.mapTest("Blacksite", workspace.Blacksite, true)
function EnvDev.mapTest(arenaId: string?, arenaModel: Model?, keep: boolean?): boolean
	local id = arenaId or "Blacksite"
	local model = arenaModel
	if not model then
		local found = Workspace:FindFirstChild(id)
		model = if found and found:IsA("Model") then found else nil
	end
	local ok, results = Environment.validateArena(id, model)
	for _, r in results do
		print(("[EnvDev] %s  %s  %s"):format(if r.ok then "PASS" else "FAIL", r.name, r.detail))
	end
	if model and model:IsDescendantOf(Workspace) then
		local MapPlacer = require(script.Parent.MapPlacer)
		local folder = Environment.placeForArena(id, model)
		local want = MapPlacer.expected(id)
		local walls, rolling, windows, hinged, covers, cameras = 0, 0, 0, 0, 0, 0
		for _, d in (if folder then folder:GetDescendants() else {}) do
			if d:IsA("Model") then
				local kit = EnvKit.get((d:GetAttribute("KitId") :: string?) or "")
				local registered = kit ~= nil and d.PrimaryPart ~= nil
					and DestructionService.entryForPart(d.PrimaryPart :: BasePart) ~= nil
				if kit and registered and kit.cover then
					covers += 1
				elseif kit and registered and kit.pan and CollectionService:HasTag(d, EnvConfig.Tags.Camera) then
					cameras += 1
				elseif kit and registered and kit.kind == "wall" then
					walls += 1
				elseif kit and registered and kit.id == "window_glass" then
					windows += 1
				elseif kit and registered and kit.kind == "door" and CollectionService:HasTag(d, EnvConfig.Tags.Door) then
					hinged += 1
				elseif CollectionService:HasTag(d, "EnvRollingDoor") then
					rolling += 1
				end
			end
		end
		local placedOk = folder ~= nil and walls == want.walls and rolling == want.rollingDoors
			and windows == want.windows and hinged == want.hingedDoors and covers == want.covers and cameras == want.cameras
		print(("[EnvDev] %s  live placement: walls %d/%d, windows %d/%d, hinged doors %d/%d, loading doors %d/%d, cover %d/%d, cameras %d/%d registered")
			:format(if placedOk then "PASS" else "FAIL", walls, want.walls, windows, want.windows, hinged, want.hingedDoors,
				rolling, want.rollingDoors, covers, want.covers, cameras, want.cameras))
		ok = ok and placedOk
		if not keep then
			MapPlacer.clear()
		end
	else
		print("[EnvDev] (arena model not in Workspace: data checks only)")
	end
	print(("[EnvDev] mapTest %s %s"):format(id, if ok then "PASSED" else "FAILED"))
	return ok
end

-- ------------------------------------------------------------------------------------------------ self test
-- Logic checks that need no players. Builds its own modules far from the map and removes them afterwards.
function EnvDev.selfTest(): (boolean, { { name: string, ok: boolean, detail: string } })
	assert(RunService:IsServer(), "run selfTest on the server")
	local results = {}
	local function check(name: string, ok: boolean, detail: string?)
		table.insert(results, { name = name, ok = ok, detail = detail or "" })
		print(("[EnvDev] %s  %s  %s"):format(if ok then "PASS" else "FAIL", name, detail or ""))
	end
	local area = Instance.new("Model")
	area.Name = "EnvSelfTest"
	area.Parent = Workspace
	local base = CFrame.new(0, 0, -900)

	local function activeBoxes(m: Model): { BasePart }
		local out = {}
		for _, b in (m :: any).Collision:GetChildren() do
			if b:IsA("BasePart") and b.CanCollide then
				table.insert(out, b)
			end
		end
		return out
	end
	local function rayClear(m: Model, localPoint: Vector3): boolean
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Include
		params.FilterDescendantsInstances = { (m :: any).Collision }
		local o = m:GetPivot() * (localPoint + Vector3.new(0, 0, -3))
		local dir = m:GetPivot():VectorToWorldSpace(Vector3.new(0, 0, 6))
		return Workspace:Raycast(o, dir, params) == nil
	end

	-- wall: progressive states, breach opening, reset, protected cap
	local wallKit = EnvKit.get("wall_concrete")
	if wallKit then
		local w = Environment.build("wall_concrete", base, { parent = area }) :: Model
		task.wait()
		local e = DestructionService.entryForPart(anyBox(w) :: BasePart)
		check("wall registers", e ~= nil)
		check("wall starts intact", w:GetAttribute("State") == 1 and not rayClear(w, Vector3.new(0, 3, 0)))
		local seen = { [1] = true }
		local mult = EnvConfig.Damage.MaterialMultiplier[wallKit.materialCategory] or 1
		local bullet = 25
		local hits = 0
		while (w:GetAttribute("State") :: number) < #wallKit.states and hits < 2000 do
			Environment.applyDamage(anyBox(w) :: BasePart, bullet, w:GetPivot().Position, Vector3.zAxis, nil)
			seen[w:GetAttribute("State") :: number] = true
			hits += 1
			if hits % 50 == 0 then
				task.wait(1.05) -- stay under MaxHitsPerSecond
			end
		end
		local all = true
		for i = 1, #wallKit.states do
			all = all and seen[i] == true
		end
		check("wall passes through every state under rifle fire", all,
			("%d hits of %d (x%.2f concrete)"):format(hits, bullet, mult))
		local s = wallKit.states[#wallKit.states]
		check("breached wall is traversable at 4.5 x 7", s.traversable and rayClear(w, Vector3.new(0, 1, 0))
			and rayClear(w, Vector3.new(0, 6.8, 0)) and rayClear(w, Vector3.new(-2.2, 3.5, 0)) and rayClear(w, Vector3.new(2.2, 3.5, 0)))
		check("breached wall keeps its pillars", not rayClear(w, Vector3.new(-3.8, 5, 0)) and not rayClear(w, Vector3.new(3.8, 5, 0)))
		Environment.reset()
		check("reset restores intact collision", w:GetAttribute("State") == 1 and not rayClear(w, Vector3.new(0, 3, 0))
			and w:GetAttribute("Durability") == wallKit.maxDurability)
		local w2 = Environment.build("wall_concrete", base * CFrame.new(20, 0, 0), { parent = area }) :: Model
		Environment.applyDamage(anyBox(w2) :: BasePart, 1000, w2:GetPivot().Position, Vector3.zAxis, nil)
		check("breaching charge (1000) fully opens a wall", w2:GetAttribute("State") == #wallKit.states,
			"state " .. tostring(w2:GetAttribute("State")))
		local vol = Instance.new("Part")
		vol.Anchored = true
		vol.CanCollide = false
		vol.Size = Vector3.new(4, 4, 4)
		vol.CFrame = base * CFrame.new(40, 2, 0)
		vol.Parent = area
		CollectionService:AddTag(vol, EnvConfig.Tags.Protected)
		local w3 = Environment.build("wall_concrete", base * CFrame.new(40, 0, 0), { parent = area }) :: Model
		task.wait()
		Environment.applyDamage(anyBox(w3) :: BasePart, 5000, w3:GetPivot().Position, Vector3.zAxis, nil)
		check("wall touching a protected volume never opens", not rayClear(w3, Vector3.new(0, 3, 0)),
			"stopped at state " .. tostring(w3:GetAttribute("State")))
		local visibleStates = 0
		for _, f in (w :: any).Visual:GetChildren() do
			local vis = false
			for _, p in f:GetDescendants() do
				if p:IsA("BasePart") and p.Transparency < 1 then
					vis = true
				end
			end
			if vis and f:GetAttribute("Role") == "state" then
				visibleStates += 1
			end
		end
		check("exactly one state visual shown", visibleStates == 1, tostring(visibleStates))
		check("visual parts never block shots", (function()
			for _, p in (w :: any).Visual:GetDescendants() do
				if p:IsA("BasePart") and (p.CanQuery or p.CanCollide) then
					return false
				end
			end
			return true
		end)())
		local _ = activeBoxes
	else
		check("wall_concrete kit present", false, "run rig_to_luau.mjs")
	end

	-- glass: two rifle hits shatter it and the pane stops blocking
	if EnvKit.get("window_glass") then
		local g = Environment.build("window_glass", base * CFrame.new(-20, 3, 0), { parent = area }) :: Model
		task.wait()
		local blocked = not rayClear(g, Vector3.new(0, 2, 0))
		for _ = 1, 4 do
			local b = anyBox(g)
			if b then
				Environment.applyDamage(b, 25, b.Position, Vector3.zAxis, nil)
			end
		end
		check("glass blocks when intact and opens when shattered", blocked and rayClear(g, Vector3.new(0, 2, 0)),
			"state " .. tostring(g:GetAttribute("State")))
	else
		check("window_glass kit present", false, "run rig_to_luau.mjs")
	end

	-- rate limit
	if wallKit then
		local w4 = Environment.build("wall_concrete", base * CFrame.new(60, 0, 0), { parent = area }) :: Model
		task.wait()
		for _ = 1, 500 do
			Environment.applyDamage(anyBox(w4) :: BasePart, 1, w4:GetPivot().Position, Vector3.zAxis, nil)
		end
		local taken = wallKit.maxDurability - (w4:GetAttribute("Durability") :: number)
		local cap = EnvConfig.Damage.MaxHitsPerSecond * (EnvConfig.Damage.MaterialMultiplier[wallKit.materialCategory] or 1)
		check("per-object hit rate limit holds", taken <= cap + 1e-6, ("%.1f damage from 500 instant hits"):format(taken))
	end

	-- industrial hazards (each far enough from the others that one blast reaches nothing else)
	if EnvKit.get("barrel_explosive") then
		local booms = 0
		local conn = Environment.Exploded:Connect(function()
			booms += 1
		end)
		local b1 = Environment.build("barrel_explosive", base * CFrame.new(80, 0, 0), { parent = area }) :: Model
		local b2 = Environment.build("barrel_explosive", base * CFrame.new(83, 0, 0), { parent = area }) :: Model
		task.wait()
		HazardService.detonate(b1)
		task.wait(0.7)
		conn() -- Util/Signal's Connect returns the disconnect function
		local trig = (EnvKit.get("barrel_explosive") :: any).explosion.triggerState
		check("explosive barrel ruptures and explodes once", b1:GetAttribute("State") == trig and booms >= 1,
			("state %s, %d explosions"):format(tostring(b1:GetAttribute("State")), booms))
		check("a barrel close by goes off in a chain", b2:GetAttribute("State") == trig and booms == 2,
			("second barrel state %s"):format(tostring(b2:GetAttribute("State"))))
	else
		check("barrel_explosive kit present", false, "run rig_to_luau.mjs")
	end
	if EnvKit.get("gas_cylinder") then
		local g = Environment.build("gas_cylinder", base * CFrame.new(110, 0, 0), { parent = area }) :: Model
		task.wait()
		local valveBox: BasePart? = nil
		for _, b in (g :: any).Collision:GetChildren() do
			if b:IsA("BasePart") and b:GetAttribute("Attach") == "Valve" and b.CanQuery then
				valveBox = b
			end
		end
		local before = g:GetAttribute("Durability")
		if valveBox then
			Environment.applyDamage(valveBox, 20, valveBox.Position, Vector3.xAxis, nil)
		end
		check("shooting the gas valve detaches it and vents",
			valveBox ~= nil and g:GetAttribute("Venting") == true and not (valveBox :: BasePart).CanQuery,
			if valveBox then "" else "no queryable valve box")
		check("the valve hit leaves the cylinder body undamaged", g:GetAttribute("Durability") == before)
	else
		check("gas_cylinder kit present", false, "run rig_to_luau.mjs")
	end
	if EnvKit.get("fuse_box") and EnvKit.get("ceiling_lamp") then
		local lamp = Environment.build("ceiling_lamp", base * CFrame.new(140, 10, 0), { parent = area, group = "HazTest" }) :: Model
		local fuse = Environment.build("fuse_box", base * CFrame.new(140, 0, 4), { parent = area, group = "HazTest" }) :: Model
		task.wait()
		local e = DestructionService.entryForPart(fuse.PrimaryPart :: BasePart)
		local el = (EnvKit.get("fuse_box") :: any).electrical
		if e then
			DestructionService.setState(e, el.flickerState)
		end
		local flick = lamp:GetAttribute("Flicker") == true
		if e then
			DestructionService.setState(e, el.killState)
		end
		check("damaged fuse box flickers its circuit, destroyed one cuts it",
			flick and lamp:GetAttribute("PanelDead") == true,
			("flicker %s, dead %s"):format(tostring(flick), tostring(lamp:GetAttribute("PanelDead"))))
		check("fuse box panel door is an interactive door", CollectionService:HasTag(fuse, EnvConfig.Tags.Door))
	else
		check("fuse_box kit present", false, "run rig_to_luau.mjs")
	end
	if EnvKit.get("metal_shelving") then
		local s = Environment.build("metal_shelving", base * CFrame.new(170, 0, 0), { parent = area }) :: Model
		task.wait()
		local nProps = #((EnvKit.get("metal_shelving") :: any).props or {})
		local e = DestructionService.entryForPart(s.PrimaryPart :: BasePart)
		if e then
			DestructionService.setState(e, #e.kit.states)
		end
		check("a collapsing shelf drops its boxes as physics props", HazardService.looseCount() >= nProps,
			("%d loose of %d"):format(HazardService.looseCount(), nProps))
	else
		check("metal_shelving kit present", false, "run rig_to_luau.mjs")
	end
	if EnvKit.get("jersey_barrier") then
		local j = Environment.build("jersey_barrier", base * CFrame.new(200, 0, 0), { parent = area }) :: Model
		check("jersey barrier is tagged cover with its height", CollectionService:HasTag(j, EnvConfig.Tags.Cover)
			and j:GetAttribute("CoverHeight") ~= nil)
	end
	if EnvKit.get("barrier_cover") then
		local kit = EnvKit.get("barrier_cover") :: any
		local bc = Environment.build("barrier_cover", base * CFrame.new(215, 0, 0), { parent = area }) :: Model
		local e = DestructionService.entryForPart(bc.PrimaryPart :: BasePart)
		local h0 = bc:GetAttribute("CoverHeight")
		if e then
			DestructionService.setState(e, #kit.states, nil, nil, true)
		end
		check("barrier is cover and drops to a low lip when destroyed", CollectionService:HasTag(bc, EnvConfig.Tags.Cover)
			and h0 == kit.cover.height and bc:GetAttribute("CoverHeight") == kit.cover.destroyedHeight,
			("%s -> %s"):format(tostring(h0), tostring(bc:GetAttribute("CoverHeight"))))
	else
		check("barrier_cover kit present", false, "run rig_to_luau.mjs")
	end
	if EnvKit.get("security_camera") then
		local kit = EnvKit.get("security_camera") :: any
		local cam = Environment.build("security_camera", base * CFrame.new(230, 6, 0), { parent = area }) :: Model
		local pivot = cam:FindFirstChild("PanPivot") :: BasePart
		local head: BasePart? = nil
		for _, b in (cam :: any).Collision:GetChildren() do
			if b:GetAttribute("PanOffset") ~= nil then
				head = b
			end
		end
		task.wait(0.25)
		local onSweep = false
		if head and pivot then
			local deg = EnvKit.panAngle(kit.pan, workspace:GetServerTimeNow() + ((cam:GetAttribute("PanPhase") :: number?) or 0))
			local want = EnvKit.panPose(pivot.CFrame, kit.pan.axis, deg, head:GetAttribute("PanOffset") :: CFrame)
			onSweep = (want.Position - head.Position).Magnitude < 0.2 -- one 0.1 s tick behind at most (25 deg/s, 0.6 stud arm)
		end
		check("camera head hit box follows the pan sweep", head ~= nil and onSweep)
		if head then
			Environment.applyDamage(head, 30, head.Position, Vector3.zAxis)
		end
		check("one rifle hit breaks the camera and freezes its head",
			cam:GetAttribute("State") == kit.pan.stopState and type(cam:GetAttribute("PanFrozen")) == "number"
				and head ~= nil and head.CanQuery == false, tostring(cam:GetAttribute("State")))
		Environment.reset()
		check("reset restores the camera's sweep", cam:GetAttribute("State") == 1 and cam:GetAttribute("PanFrozen") == nil)
	else
		check("security_camera kit present", false, "run rig_to_luau.mjs")
	end
	if HazardService.count() > 0 then
		Environment.reset()
		local clean = HazardService.looseCount() == 0
		for _, m in area:GetChildren() do
			if m:IsA("Model") and CollectionService:HasTag(m, EnvConfig.Tags.Hazard) then
				clean = clean and m:GetAttribute("State") == 1 and m:GetAttribute("Venting") ~= true
					and m:GetAttribute("Burning") ~= true
				for _, b in (m :: any).Collision:GetChildren() do
					clean = clean and b:GetAttribute("Detached") == nil
				end
			end
		end
		check("reset re-arms barrels, re-attaches valves and clears loose boxes", clean)
	end

	-- invalid arguments are ignored
	local okBad = pcall(function()
		Environment.applyDamage(nil :: any, 100, Vector3.zero, Vector3.zero, nil)
		Environment.applyDamage(Workspace.Terrain :: any, 0 / 0, Vector3.new(0 / 0, 0, 0), Vector3.zero, nil)
	end)
	check("bad applyDamage arguments are rejected safely", okBad)

	area:Destroy()
	Environment.reset()
	local passed = true
	for _, r in results do
		passed = passed and r.ok
	end
	print(("[EnvDev] selfTest %s (%d checks)"):format(if passed then "PASSED" else "FAILED", #results))
	return passed, results
end

return EnvDev
