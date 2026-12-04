--!strict
-- BLACKLINE environment, client side (cosmetic only; the server owns every state):
--   * state-change bursts: dust / chips, debris chunks thrown from the kit's debris list (pooled, budgeted, cleaned
--     up), glass shards, lamp sparks. One-shots older than LATE_JOIN_GRACE are skipped, so late joiners just see the
--     current state (which arrives through replicated Transparency / attributes) without replaying old explosions.
--   * door swings: tweens the leaf visuals locally while the server's Open attribute changes; the server poses the
--     final leaf when the swing ends.
--   * lamp flicker (Flicker attribute) and alarm beacons (Active / Emergency attributes)
--   * industrial hazards (HazardFx): explosions, barrel fires, gas-cylinder vent jets, valve debris
--   * security cameras (CameraFx): head sweep and blinking LED
--   * quality presets (Low / Medium / High / Ultra): only cosmetic budgets change; collision is identical everywhere
--   * interaction key: ProximityPrompts created by the server are re-keyed locally (EnvClient.setInteractKey)
--   * SurfaceImpact for bullet impacts: call EnvClient.impact(part, pos, normal) from the weapon effects code.

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local EnvNet = require(Env.EnvNet)
local SurfaceImpact = require(script.Parent.SurfaceImpact)
local HazardFx = require(script.Parent.HazardFx)
local CameraFx = require(script.Parent.CameraFx)

local T = EnvConfig.Tags
local LATE_JOIN_GRACE = 1.5

local EnvClient = {}

local quality: EnvConfig.QualityPreset = EnvConfig.Quality[EnvConfig.DefaultQuality]
local debris: { { part: BasePart, dies: number } } = {}
local interactKey: Enum.KeyCode = EnvConfig.Interaction.KeyboardKey

local function fxFolder(): Instance
	local f = Workspace:FindFirstChild(EnvConfig.FxFolderName)
	if not f then
		f = Instance.new("Folder")
		f.Name = EnvConfig.FxFolderName
		f.Parent = Workspace
	end
	return f :: Instance
end

-- ------------------------------------------------------------------------------------------------ debris
local function dropOldest()
	local d = table.remove(debris, 1)
	if d then
		d.part:Destroy()
	end
end

local function spawnChunk(template: BasePart?, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material,
	velocity: Vector3, lifetime: number)
	while #debris >= quality.debrisMax do
		dropOldest()
	end
	local p: BasePart
	if template then
		p = template:Clone()
	else
		local n = Instance.new("Part")
		n.Size = size
		n.Color = color
		n.Material = material
		p = n
	end
	p.CFrame = cf
	p.Anchored = false
	p.CanCollide = quality.debrisCollide
	p.CanQuery = false -- never blocks shots
	p.CanTouch = false
	p.Massless = false
	p.CollisionGroup = EnvConfig.Props.DebrisCollisionGroup
	p.Parent = fxFolder()
	p.AssemblyLinearVelocity = velocity
	p.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 10
	table.insert(debris, { part = p, dies = os.clock() + math.min(lifetime, quality.debrisLifetime) })
end

local function burstFor(model: Model, kit: EnvKit.Kit, state: number, prev: number, pos: Vector3?, normal: Vector3?)
	local root = model.PrimaryPart
	if not root then
		return
	end
	local cam = Workspace.CurrentCamera
	local centre = pos or root.Position
	if cam and (cam.CFrame.Position - centre).Magnitude > quality.effectDistance then
		return
	end
	local st = kit.states[state]
	if not st then
		return
	end
	local surface = EnvKit.surfaceOf(kit)
	local n = normal or root.CFrame.LookVector * -1
	local scale = if st.traversable then 2.2 elseif state > prev then 1 else 0
	if scale <= 0 then
		return
	end
	SurfaceImpact.burst(centre, n, surface, scale)
	-- debris listed for this state (chunks fly away from the hit side)
	local color = EnvConfig.CategoryColor[surface] or Color3.new(0.5, 0.5, 0.5)
	local mat = EnvConfig.CategoryMaterial[surface] or Enum.Material.Concrete
	local byName: { [string]: EnvKit.KitDebris } = {}
	for _, d in kit.debris do
		byName[d.name] = d
	end
	local push = -n
	for _, name in st.debris do
		local d = byName[name]
		if d then
			local cf = root.CFrame * CFrame.new(d.offset)
			local v = push * (8 + math.random() * 10) + Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5) * 8
			spawnChunk(EnvKit.meshTemplate(kit.id, name), d.size, cf, color, mat, v, d.lifetime)
		end
	end
	-- glass: extra shards even without kit debris
	if surface == "glass" and st.traversable then
		for _ = 1, math.round(10 * quality.particleScale) do
			local s = 0.2 + math.random() * 0.4
			local cf = CFrame.new(centre + Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 3)
				* CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)
			spawnChunk(nil, Vector3.new(s, 0.04, s * 0.7), cf, Color3.fromRGB(190, 215, 225), Enum.Material.Glass,
				push * (6 + math.random() * 8) + Vector3.new(0, 4, 0), 4)
		end
	end
end

local function clearAll()
	for _, d in debris do
		d.part:Destroy()
	end
	table.clear(debris)
	SurfaceImpact.clear()
end

-- ------------------------------------------------------------------------------------------------ doors
type Swing = { model: Model, parts: { BasePart }, from: number, to: number, t0: number, dur: number, axis: Vector3 }
local swings: { [Model]: Swing } = {}
local doorAngle: { [Model]: number } = {}

local function leafParts(model: Model): { BasePart }
	local out = {}
	local visual = model:FindFirstChild("Visual")
	if visual then
		for _, d in visual:GetDescendants() do
			if d:IsA("BasePart") and typeof(d:GetAttribute("LeafOffset")) == "CFrame" then
				table.insert(out, d)
			end
		end
	end
	return out
end

local function watchDoor(model: Instance)
	if not model:IsA("Model") then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	if not (kit and kit.hinge) then
		return
	end
	local h = kit.hinge
	doorAngle[model] = if model:GetAttribute("Open") == true then h.openAngle * ((model:GetAttribute("OpenSign") :: number?) or 1) else 0
	model:GetAttributeChangedSignal("OpenAt"):Connect(function()
		local open = model:GetAttribute("Open") == true
		local sign = (model:GetAttribute("OpenSign") :: number?) or 1
		local target = if open then h.openAngle * sign else 0
		local at = (model:GetAttribute("OpenAt") :: number?) or 0
		local cur = doorAngle[model] or 0
		doorAngle[model] = target
		if Workspace:GetServerTimeNow() - at > LATE_JOIN_GRACE then
			return -- old news: the server's final pose is already replicated
		end
		swings[model] = { model = model, parts = leafParts(model), from = cur, to = target, t0 = os.clock(),
			dur = if open then h.openSeconds else h.closeSeconds, axis = h.axis.Unit }
	end)
end

local function stepSwings()
	local t = os.clock()
	for model, s in swings do
		local hinge = model:FindFirstChild("Hinge") :: BasePart?
		if not hinge or not model.Parent then
			swings[model] = nil
			continue
		end
		local a = math.clamp((t - s.t0) / s.dur, 0, 1)
		local e = 1 - (1 - a) * (1 - a) -- ease out
		local ang = s.from + (s.to - s.from) * e
		local rot = CFrame.fromAxisAngle(s.axis, math.rad(ang))
		for _, p in s.parts do
			local off = p:GetAttribute("LeafOffset")
			if typeof(off) == "CFrame" then
				p.CFrame = hinge.CFrame * rot * off
			end
		end
		if a >= 1 then
			swings[model] = nil
		end
	end
end

-- ------------------------------------------------------------------------------------------------ rolling doors
-- Server poses the curtain only at the end of a roll; clients animate it in between (mirrors RollingDoorService.pose).
type Roll = { root: BasePart, curtain: BasePart, bar: BasePart, from: number, to: number, t0: number, dur: number }
local rolls: { [Model]: Roll } = {}
local ROLLED = 0.8

local function poseCurtain(r: Roll, h: number)
	local w = r.curtain.Size.X
	r.curtain.Size = Vector3.new(w, math.max(h, 0.05), r.curtain.Size.Z)
	r.curtain.CFrame = r.root.CFrame * CFrame.new(0, -h / 2, 0)
	r.bar.CFrame = r.root.CFrame * CFrame.new(0, -h - r.bar.Size.Y / 2 + 0.15, 0)
end

local function watchRollingDoor(model: Instance)
	if not model:IsA("Model") then
		return
	end
	model:GetAttributeChangedSignal("OpenAt"):Connect(function()
		local root = model:FindFirstChild("Root") :: BasePart?
		local curtain = model:FindFirstChild("Curtain") :: BasePart?
		local bar = model:FindFirstChild("BottomBar") :: BasePart?
		local at = (model:GetAttribute("OpenAt") :: number?) or 0
		if not (root and curtain and bar) or Workspace:GetServerTimeNow() - at > LATE_JOIN_GRACE then
			return
		end
		local height = (model:GetAttribute("Height") :: number?) or 12
		local open = model:GetAttribute("Open") == true
		rolls[model] = { root = root, curtain = curtain, bar = bar, from = curtain.Size.Y, to = if open then ROLLED else height,
			t0 = os.clock(), dur = (model:GetAttribute("RollSeconds") :: number?) or 2 }
	end)
end

local function stepRolls()
	local t = os.clock()
	for model, r in rolls do
		if not model.Parent then
			rolls[model] = nil
			continue
		end
		local a = math.clamp((t - r.t0) / r.dur, 0, 1)
		local e = a * a * (3 - 2 * a)
		poseCurtain(r, r.from + (r.to - r.from) * e)
		if a >= 1 then
			rolls[model] = nil
		end
	end
end

-- ------------------------------------------------------------------------------------------------ lamps / alarms
local flicker: { [Model]: { light: Light, base: number } } = {}
type Alarm = { light: PointLight, part: BasePart? }
local alarms: { [Model]: Alarm } = {} -- every alarm (state applied on attribute change)
local pulsing: { [Model]: Alarm } = {} -- only Active alarms: the beacon pulse is the one per-frame write
local FLICKER_STEP = 1 / 15
local flickerAcc = 0

local function lampLight(model: Model): Light?
	local root = model.PrimaryPart
	local att = root and root:FindFirstChild("LightPoint")
	return att and att:FindFirstChildOfClass("PointLight") or nil
end

local function watchLamp(model: Instance)
	if not model:IsA("Model") then
		return
	end
	local function upd()
		if model:GetAttribute("Flicker") == true and model:GetAttribute("Broken") ~= true then
			local l = lampLight(model)
			if l and not flicker[model] then
				if l:GetAttribute("BaseBrightness") == nil then
					l:SetAttribute("BaseBrightness", l.Brightness)
				end
				flicker[model] = { light = l, base = l:GetAttribute("BaseBrightness") :: number }
			end
		else
			local f = flicker[model]
			flicker[model] = nil
			if f then
				f.light.Brightness = f.base
			end
		end
	end
	model:GetAttributeChangedSignal("Flicker"):Connect(upd)
	model:GetAttributeChangedSignal("Broken"):Connect(upd)
	upd()
end

local function watchAlarm(model: Instance)
	if not model:IsA("Model") then
		return
	end
	local root = model.PrimaryPart
	if not root then
		return
	end
	local light = root:FindFirstChildOfClass("PointLight")
	if not light then
		light = Instance.new("PointLight")
		light.Color = EnvConfig.Electrical.EmergencyColor
		light.Range = EnvConfig.Electrical.EmergencyRange
		light.Brightness = EnvConfig.Electrical.EmergencyBrightness
		light.Enabled = false
		light.Parent = root
	end
	local a: Alarm = { light = light :: PointLight, part = model:FindFirstChild("Beacon", true) :: BasePart? }
	alarms[model] = a
	local function upd()
		local active = model:GetAttribute("Active") == true
		local emergency = model:GetAttribute("Emergency") == true
		a.light.Enabled = active or emergency
		if emergency and not active then
			a.light.Brightness = EnvConfig.Electrical.EmergencyBrightness * 0.6
		end
		if a.part then
			a.part.Material = if active or emergency then Enum.Material.Neon else Enum.Material.SmoothPlastic
		end
		pulsing[model] = if active then a else nil
	end
	model:GetAttributeChangedSignal("Active"):Connect(upd)
	model:GetAttributeChangedSignal("Emergency"):Connect(upd)
	model.Destroying:Connect(function()
		alarms[model] = nil
		pulsing[model] = nil
	end)
	upd()
end

local function stepLights(dt: number)
	flickerAcc += dt
	if flickerAcc >= FLICKER_STEP then
		flickerAcc = 0
		for model, f in flicker do
			if not model.Parent then
				flicker[model] = nil
				continue
			end
			f.light.Brightness = if math.random() < 0.12 then f.base * 0.05 else f.base * (0.75 + math.random() * 0.25)
		end
	end
	local t = os.clock()
	for model, a in pulsing do
		if not model.Parent then
			pulsing[model] = nil
			continue
		end
		a.light.Brightness = EnvConfig.Electrical.EmergencyBrightness * (0.4 + 0.6 * math.abs(math.sin(t * 5)))
	end
end

-- ------------------------------------------------------------------------------------------------ prompts
local function rekey(p: Instance)
	if p:IsA("ProximityPrompt") then
		p.KeyboardKeyCode = interactKey
	end
end

function EnvClient.setInteractKey(key: Enum.KeyCode)
	interactKey = key
	for _, p in CollectionService:GetTagged(T.Prompt) do
		rekey(p)
	end
end

-- ------------------------------------------------------------------------------------------------ api
function EnvClient.setQuality(name: string)
	local q = EnvConfig.Quality[name]
	if not q then
		return
	end
	quality = q
	SurfaceImpact.setQuality(q)
	HazardFx.setQuality(q)
	CameraFx.setQuality(q)
	while #debris > q.debrisMax do
		dropOldest()
	end
end

function EnvClient.impact(part: BasePart?, pos: Vector3, normal: Vector3, surface: string?)
	SurfaceImpact.play(part, pos, normal, surface)
end

function EnvClient.debrisCount(): number
	return #debris
end

-- for EnvDev / profiling: per-frame light work on this client
function EnvClient.lightCounts(): { alarms: number, pulsing: number, flickering: number }
	local c = { alarms = 0, pulsing = 0, flickering = 0 }
	for _ in alarms do
		c.alarms += 1
	end
	for _ in pulsing do
		c.pulsing += 1
	end
	for _ in flicker do
		c.flickering += 1
	end
	return c
end

function EnvClient.hazardCounts()
	return HazardFx.counts()
end

function EnvClient.init()
	local touchOnly = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	EnvClient.setQuality(if touchOnly then EnvConfig.MobileQuality else EnvConfig.DefaultQuality)
end

function EnvClient.start()
	EnvNet.fx().OnClientEvent:Connect(function(kind: string, payload: any)
		if type(payload) ~= "table" then
			return
		end
		if kind == "Reset" then
			clearAll()
			return
		end
		local at = payload.at
		if type(at) == "number" and Workspace:GetServerTimeNow() - at > LATE_JOIN_GRACE then
			return
		end
		if kind == "State" then
			local model = payload.model
			if typeof(model) ~= "Instance" or not model:IsA("Model") then
				return
			end
			local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
			if kit then
				burstFor(model, kit, payload.state, payload.prev, payload.pos, payload.normal)
			end
		elseif kind == "Spark" and typeof(payload.pos) == "Vector3" then
			SurfaceImpact.sparks(payload.pos)
		elseif kind == "Explosion" then
			HazardFx.explosion(payload)
		elseif kind == "Detach" then
			HazardFx.detach(payload)
		end
	end)
	EnvNet.impact().OnClientEvent:Connect(function(pos: Vector3, normal: Vector3, surface: string)
		if typeof(pos) == "Vector3" and typeof(normal) == "Vector3" then
			SurfaceImpact.play(nil, pos, normal, if type(surface) == "string" then surface else nil)
		end
	end)
	for tag, fn in { [T.Door] = watchDoor, [T.Lamp] = watchLamp, [T.Alarm] = watchAlarm, EnvRollingDoor = watchRollingDoor } do
		for _, m in CollectionService:GetTagged(tag) do
			task.spawn(fn, m)
		end
		CollectionService:GetInstanceAddedSignal(tag):Connect(fn)
	end
	HazardFx.start(spawnChunk)
	CameraFx.start()
	for _, p in CollectionService:GetTagged(T.Prompt) do
		rekey(p)
	end
	CollectionService:GetInstanceAddedSignal(T.Prompt):Connect(rekey)
	local acc = 0
	RunService.RenderStepped:Connect(function(dt)
		stepSwings()
		stepRolls()
		stepLights(dt)
		CameraFx.step(dt)
		acc += dt
		if acc > 0.25 then
			acc = 0
			local t = os.clock()
			for i = #debris, 1, -1 do
				local d = debris[i]
				if t > d.dies or not d.part.Parent then
					d.part:Destroy()
					table.remove(debris, i)
				end
			end
			SurfaceImpact.step()
			HazardFx.step()
		end
	end)
end

return EnvClient
