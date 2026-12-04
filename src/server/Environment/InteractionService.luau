--!strict
-- Server-owned interactions: doors, light switches, drawers, alarms. One service, data-driven by tags; no per-object
-- scripts. Input is a ProximityPrompt (keyboard E, gamepad X, touch tap; the client may rebind the key locally), so the
-- engine enforces distance and line of sight; this service adds the per-object and per-player cooldowns, the optional
-- match gate and the state checks.
--
-- Doors: attributes Open (bool), OpenSign (+1/-1: swings away from whoever opened it), OpenAt (server time). Clients
-- tween the leaf visuals during the swing; the server poses the leaf (visuals + collision) when the swing ends, after an
-- occupancy check, so nobody is shoved or trapped. A door that stays blocked keeps its previous pose.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local Signal = require(Shared.Util.Signal)
local DestructionService = require(script.Parent.DestructionService)
local ElectricalService = require(script.Parent.ElectricalService)

local C = EnvConfig.Interaction
local T = EnvConfig.Tags

type Door = {
	model: Model,
	kit: EnvKit.Kit,
	hinge: BasePart,
	leaf: { BasePart }, -- visuals + collision boxes with a LeafOffset attribute
	baseSign: number, -- +1 when a positive hinge angle swings toward kit.hinge.openToward
	axis: Vector3,
	angle: number, -- current settled angle (degrees, signed)
	generation: number,
	prompt: ProximityPrompt,
}

local InteractionService = {}
InteractionService.Interacted = Signal.new() -- (player: Player, model: Model, action: string)

local doors: { [Model]: Door } = {}
local lastUse: { [Instance]: number } = setmetatable({}, { __mode = "k" }) :: any
local lastPlayerUse: { [Player]: number } = {}
local gate: (() -> boolean)? = nil
local registered: { [Instance]: { RBXScriptConnection } } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- ------------------------------------------------------------------------------------------------ prompt plumbing
local function makePrompt(parent: Instance, action: string, object: string): ProximityPrompt
	local p = Instance.new("ProximityPrompt")
	p.Name = "EnvPrompt"
	p.ActionText = action
	p.ObjectText = object
	p.MaxActivationDistance = C.MaxDistance
	p.HoldDuration = C.HoldSeconds
	p.RequiresLineOfSight = C.RequireLineOfSight
	p.KeyboardKeyCode = C.KeyboardKey
	p.GamepadKeyCode = C.GamepadKey
	p.Style = Enum.ProximityPromptStyle.Default
	p:SetAttribute("EnvPrompt", true)
	CollectionService:AddTag(p, EnvConfig.Tags.Prompt)
	p.Parent = parent
	return p
end

local function promptAnchor(model: Model, socket: string, fallback: Vector3?): Attachment
	local root = model.PrimaryPart or model:FindFirstChild("Root") :: BasePart
	local a = root:FindFirstChild("S_" .. socket)
	if a and a:IsA("Attachment") then
		return a
	end
	local n = Instance.new("Attachment")
	n.Name = "S_" .. socket
	n.Position = fallback or Vector3.new(0, 3.5, 0)
	n.Parent = root
	return n
end

local function allowed(player: Player, obj: Instance): boolean
	if gate and not gate() then
		return false
	end
	local t = os.clock()
	if (lastUse[obj] or -1e9) + C.Cooldown > t or (lastPlayerUse[player] or -1e9) + C.PlayerCooldown > t then
		return false
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not hum or hum.Health <= 0 then
		return false
	end
	lastUse[obj] = t
	lastPlayerUse[player] = t
	return true
end

local function track(inst: Instance, conn: RBXScriptConnection)
	registered[inst] = registered[inst] or {}
	table.insert(registered[inst], conn)
end

local function untrack(inst: Instance)
	for _, c in registered[inst] or {} do
		c:Disconnect()
	end
	registered[inst] = nil
	doors[inst :: any] = nil
end

-- ------------------------------------------------------------------------------------------------ doors
local function poseLeaf(d: Door, angle: number)
	local rot = CFrame.fromAxisAngle(d.axis, math.rad(angle))
	local hcf = d.hinge.CFrame
	for _, p in d.leaf do
		local off = p:GetAttribute("LeafOffset")
		if typeof(off) == "CFrame" then
			p.CFrame = hcf * rot * off
		end
	end
end

local function leafBoxes(d: Door): { BasePart }
	local out = {}
	for _, p in d.leaf do
		if p.Parent and p.Parent.Name == "Collision" then
			table.insert(out, p)
		end
	end
	return out
end

local function blockedAt(d: Door, angle: number): boolean
	local chars = {}
	for _, pl in Players:GetPlayers() do
		if pl.Character then
			table.insert(chars, pl.Character)
		end
	end
	local bots = Workspace:FindFirstChild("CrosswireBots")
	if bots then
		table.insert(chars, bots)
	end
	if #chars == 0 then
		return false
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = chars
	local rot = CFrame.fromAxisAngle(d.axis, math.rad(angle))
	for _, b in leafBoxes(d) do
		if b:GetAttribute("StateIndex") ~= d.model:GetAttribute("State") and b:GetAttribute("StateIndex") ~= 0 then
			continue
		end
		local off = b:GetAttribute("LeafOffset")
		if typeof(off) == "CFrame" then
			local cf = d.hinge.CFrame * rot * off
			if #Workspace:GetPartBoundsInBox(cf, b.Size - Vector3.new(0.1, 0.1, 0.1), params) > 0 then
				return true
			end
		end
	end
	return false
end

local function setLeafCollision(d: Door, enabled: boolean)
	if enabled then
		local e = DestructionService.entryForPart(d.hinge)
		if e then
			DestructionService.refresh(e)
			return
		end
	end
	for _, b in leafBoxes(d) do
		b.CanCollide = enabled and b:GetAttribute("Collide") ~= false
	end
end

local function doorBroken(d: Door): boolean
	local s = d.model:GetAttribute("State")
	local st = type(s) == "number" and d.kit.states[s] or nil
	if st ~= nil and st.traversable then
		return true
	end
	-- a hinged panel on a breakable object (fuse box door) is gone once no leaf part shows in this state
	local hasLeaf = false
	for _, kp in d.kit.parts do
		if kp.attach == "Leaf" and kp.role ~= "debris" then
			hasLeaf = true
			if type(s) == "number" and table.find(kp.showIn, s) then
				return false
			end
		end
	end
	return hasLeaf
end

local function swing(d: Door, open: boolean, sign: number)
	local h = d.kit.hinge :: any
	local target = if open then h.openAngle * sign * d.baseSign else 0
	local prevAngle = d.angle
	local prevOpen = d.model:GetAttribute("Open")
	d.generation += 1
	local gen = d.generation
	d.model:SetAttribute("OpenSign", sign * d.baseSign)
	d.model:SetAttribute("Open", open)
	d.model:SetAttribute("OpenAt", now())
	d.prompt.ActionText = if open then "Close" else "Open"
	setLeafCollision(d, false)
	local dur = if open then h.openSeconds else h.closeSeconds
	task.delay(dur, function()
		local waited = 0
		while gen == d.generation and blockedAt(d, target) and waited < C.DoorCloseMaxWait do
			task.wait(C.DoorCloseBlockedRetry)
			waited += C.DoorCloseBlockedRetry
		end
		if gen ~= d.generation then
			return
		end
		if blockedAt(d, target) then
			-- stays where it was: clients tween back to the previous pose
			d.model:SetAttribute("Open", prevOpen)
			d.model:SetAttribute("OpenAt", now())
			d.prompt.ActionText = if prevOpen then "Close" else "Open"
			poseLeaf(d, prevAngle)
		else
			d.angle = target
			poseLeaf(d, target)
		end
		setLeafCollision(d, true)
	end)
end

local function registerDoor(model: Model)
	if doors[model] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local hinge = model:FindFirstChild("Hinge")
	if not kit or not kit.hinge or not (hinge and hinge:IsA("BasePart")) then
		return
	end
	local leaf: { BasePart } = {}
	local centre = Vector3.zero
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and typeof(d:GetAttribute("LeafOffset")) == "CFrame" then
			table.insert(leaf, d)
			centre += (d:GetAttribute("LeafOffset") :: CFrame).Position
		end
	end
	if #leaf == 0 then
		return
	end
	centre /= #leaf
	local axis = kit.hinge.axis.Unit
	local probe = CFrame.fromAxisAngle(axis, math.rad(5)) * centre - centre
	local baseSign = if probe:Dot(kit.hinge.openToward) >= 0 then 1 else -1
	local anchor = promptAnchor(model, "Center", kit.sockets.Center)
	local d: Door = {
		model = model, kit = kit, hinge = hinge, leaf = leaf, baseSign = baseSign, axis = axis, angle = 0,
		generation = 0, prompt = makePrompt(anchor, "Open", kit.displayName),
	}
	doors[model] = d
	model:SetAttribute("Open", false)
	model:SetAttribute("OpenSign", baseSign)
	model:SetAttribute("OpenAt", 0)
	track(model, d.prompt.Triggered:Connect(function(player)
		if doorBroken(d) or not allowed(player, model) then
			return
		end
		local open = not (model:GetAttribute("Open") == true)
		local sign = 1
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if open and root then
			local toward = d.hinge.CFrame:VectorToWorldSpace(kit.hinge.openToward)
			local doorCentre = model:GetPivot() * (kit.sockets.Center or Vector3.new(0, 3.5, 0))
			-- swing away from the player
			sign = if (root.Position - doorCentre):Dot(toward) > 0 then -1 else 1
		elseif not open then
			sign = ((model:GetAttribute("OpenSign") :: number?) or 1) * d.baseSign
		end
		swing(d, open, sign)
		InteractionService.Interacted:Fire(player, model, if open then "DoorOpen" else "DoorClose")
	end))
	track(model, model:GetAttributeChangedSignal("State"):Connect(function()
		d.prompt.Enabled = not doorBroken(d)
	end))
end

-- ------------------------------------------------------------------------------------------------ switches
local function poseToggle(model: Model, on: boolean)
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local t = kit and kit.toggle
	local folder = model:FindFirstChild("Visual") and (model :: any).Visual:FindFirstChild(t and t.part or "Toggle")
	if not (kit and t and folder) then
		return
	end
	local rootCF = model:GetPivot()
	local rot = CFrame.new(t.pivot) * CFrame.fromAxisAngle(t.axis.Unit, math.rad(if on then t.onAngle else t.offAngle))
		* CFrame.new(-t.pivot)
	for _, p in folder:GetDescendants() do
		if p:IsA("BasePart") then
			local home = p:GetAttribute("HomeOffset")
			if typeof(home) ~= "CFrame" then
				home = rootCF:ToObjectSpace(p.CFrame)
				p:SetAttribute("HomeOffset", home)
			end
			p.CFrame = rootCF * rot * (home :: CFrame)
		end
	end
end

local function registerSwitch(model: Model)
	if registered[model] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local on = model:GetAttribute("On")
	if on == nil then
		on = true
		model:SetAttribute("On", true)
	end
	model:SetAttribute("DefaultOn", on)
	poseToggle(model, on :: boolean)
	local prompt = makePrompt(promptAnchor(model, "Center", kit and kit.sockets.Center), if on then "Turn off" else "Turn on",
		if kit then kit.displayName else "Light switch")
	track(model, prompt.Triggered:Connect(function(player)
		if not allowed(player, model) then
			return
		end
		local v = not (model:GetAttribute("On") == true)
		model:SetAttribute("On", v)
		prompt.ActionText = if v then "Turn off" else "Turn on"
		poseToggle(model, v)
		ElectricalService.setGroupPower((model:GetAttribute("Group") :: string?) or "", v)
		InteractionService.Interacted:Fire(player, model, if v then "SwitchOn" else "SwitchOff")
	end))
end

-- ------------------------------------------------------------------------------------------------ drawers
local function registerDrawer(model: Model)
	local visual = model:FindFirstChild("Visual")
	local folder = visual and visual:FindFirstChild("Drawer")
	if not folder or registered[folder] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local dp = kit and kit.parts.Drawer
	local slide = if dp then dp.size.Z * 0.8 else 1.2
	local parts: { BasePart } = {}
	for _, p in folder:GetDescendants() do
		if p:IsA("BasePart") then
			table.insert(parts, p)
			p:SetAttribute("HomeOffset", model:GetPivot():ToObjectSpace(p.CFrame))
		end
	end
	model:SetAttribute("DrawerOpen", false)
	local prompt = makePrompt(promptAnchor(model, "Drawer", if dp then dp.centre - Vector3.new(0, 0, dp.size.Z / 2) else nil),
		"Open drawer", if kit then kit.displayName else "Desk")
	prompt.MaxActivationDistance = 6
	local function pose(open: boolean, instant: boolean?)
		local rootCF = model:GetPivot()
		for _, p in parts do
			local home = p:GetAttribute("HomeOffset") :: CFrame
			-- model front is -Z (Blender -Y): the drawer slides out toward the front
			local goal = rootCF * CFrame.new(0, 0, if open then -slide else 0) * home
			if instant then
				p.CFrame = goal
			else
				TweenService:Create(p, TweenInfo.new(0.3, Enum.EasingStyle.Quad), { CFrame = goal }):Play()
			end
		end
	end
	registered[folder] = {}
	track(model, prompt.Triggered:Connect(function(player)
		if not allowed(player, folder) then
			return
		end
		local open = not (model:GetAttribute("DrawerOpen") == true)
		model:SetAttribute("DrawerOpen", open)
		prompt.ActionText = if open then "Close drawer" else "Open drawer"
		pose(open)
		InteractionService.Interacted:Fire(player, model, if open then "DrawerOpen" else "DrawerClose")
	end))
	model:SetAttribute("DrawerReset", true)
	track(model, model:GetAttributeChangedSignal("DrawerReset"):Connect(function()
		pose(false, true)
		prompt.ActionText = "Open drawer"
	end))
end

-- ------------------------------------------------------------------------------------------------ alarms
local function registerAlarm(model: Model)
	if registered[model] then
		return
	end
	model:SetAttribute("Active", false)
	model:SetAttribute("ActiveAt", 0)
	if model:GetAttribute("NoPrompt") == true then
		return -- e.g. an emergency light: reacts to its group's Emergency attribute only
	end
	local anchor = promptAnchor(model, "Panel", nil)
	local prompt = makePrompt(anchor, "Sound alarm", (model:GetAttribute("DisplayName") :: string?) or "Alarm")
	local gen = 0
	track(model, prompt.Triggered:Connect(function(player)
		if not allowed(player, model) then
			return
		end
		local active = not (model:GetAttribute("Active") == true)
		gen += 1
		local my = gen
		model:SetAttribute("Active", active)
		model:SetAttribute("ActiveAt", now())
		prompt.ActionText = if active then "Silence alarm" else "Sound alarm"
		if active then
			task.delay(C.AlarmSeconds, function()
				if my == gen then
					model:SetAttribute("Active", false)
					prompt.ActionText = "Sound alarm"
				end
			end)
		end
		InteractionService.Interacted:Fire(player, model, if active then "AlarmOn" else "AlarmOff")
	end))
end

-- ------------------------------------------------------------------------------------------------ api
function InteractionService.setGate(fn: (() -> boolean)?)
	gate = fn
end

function InteractionService.resetAll()
	for _, d in doors do
		d.generation += 1
		d.angle = 0
		poseLeaf(d, 0)
		d.model:SetAttribute("Open", false)
		d.model:SetAttribute("OpenAt", 0)
		d.prompt.ActionText = "Open"
		d.prompt.Enabled = true
		setLeafCollision(d, true)
	end
	for _, m in CollectionService:GetTagged(T.Switch) do
		if m:IsA("Model") then
			local def = m:GetAttribute("DefaultOn")
			local on = if def == nil then true else def == true
			m:SetAttribute("On", on)
			poseToggle(m, on)
			local p = m:FindFirstChild("EnvPrompt", true)
			if p and p:IsA("ProximityPrompt") then
				p.ActionText = if on then "Turn off" else "Turn on"
			end
		end
	end
	for _, m in CollectionService:GetTagged(T.Alarm) do
		m:SetAttribute("Active", false)
		local p = m:FindFirstChild("EnvPrompt", true)
		if p and p:IsA("ProximityPrompt") then
			p.ActionText = "Sound alarm"
		end
	end
	for _, m in CollectionService:GetTagged(T.Drawer) do
		m:SetAttribute("DrawerOpen", false)
		m:SetAttribute("DrawerReset", not (m:GetAttribute("DrawerReset") == true))
	end
end

function InteractionService.start()
	local function hook(tag: string, fn: (Model) -> ())
		for _, m in CollectionService:GetTagged(tag) do
			if m:IsA("Model") then
				fn(m)
			end
		end
		CollectionService:GetInstanceAddedSignal(tag):Connect(function(m)
			if m:IsA("Model") then
				fn(m)
			end
		end)
		CollectionService:GetInstanceRemovedSignal(tag):Connect(untrack)
	end
	-- destructibles register first (DestructionService.start) so doors can refresh their collision through it
	hook(T.Door, registerDoor)
	hook(T.Switch, registerSwitch)
	hook(T.Drawer, registerDrawer)
	hook(T.Alarm, registerAlarm)
	Players.PlayerRemoving:Connect(function(p)
		lastPlayerUse[p] = nil
	end)
end

return InteractionService
