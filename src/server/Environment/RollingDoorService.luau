--!strict
-- Roll-up loading doors (Blacksite docks): built from parts, server-owned, opened and closed from either side.
--
-- Model (tag EnvRollingDoor), built by RollingDoorService.build:
--   Root          invisible anchor at the top-centre of the opening, in the curtain plane
--   Curtain       visual steel curtain (no collision, no queries); its height is Height when closed, 0.8 when rolled up
--   BottomBar     visual bar that rides on the curtain's lower edge
--   Collision     invisible blocker filling the opening; collides + stops shots only while the door is closed
--   ControlIn / ControlOut   small control boxes beside the jamb carrying the ProximityPrompts
-- Attributes: Open (bool), OpenAt (server time), RollSeconds, Height, Width.
-- Opening: the collision drops when the curtain is fully up. Closing: the opening must be clear first (deferred up to
-- DoorCloseMaxWait, then the close is skipped), and the blocker only returns once the curtain is down; if someone
-- stepped under it meanwhile, the door rolls back up. Clients animate the curtain from Open / OpenAt (EnvClient).

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)

local C = EnvConfig.Interaction
local TAG = "EnvRollingDoor"
local ROLLED = 0.8

local RollingDoorService = {}
RollingDoorService.Tag = TAG

type Door = { model: Model, root: BasePart, curtain: BasePart, bar: BasePart, col: BasePart, prompts: { ProximityPrompt },
	generation: number, lastUse: number }
local doors: { [Model]: Door } = {}
local gate: (() -> boolean)? = nil

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function part(model: Model, name: string, size: Vector3, cf: CFrame, color: Color3, mat: Enum.Material,
	visible: boolean): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = mat
	p.CastShadow = visible
	p.Transparency = if visible then 0 else 1
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = model
	return p
end

-- Pose the curtain for a given rolled height (server: final poses; EnvClient mirrors this for the animation).
function RollingDoorService.pose(root: BasePart, curtain: BasePart, bar: BasePart, height: number)
	local w = curtain.Size.X
	curtain.Size = Vector3.new(w, math.max(height, 0.05), curtain.Size.Z)
	curtain.CFrame = root.CFrame * CFrame.new(0, -height / 2, 0)
	bar.CFrame = root.CFrame * CFrame.new(0, -height - bar.Size.Y / 2 + 0.15, 0)
end

local function blocked(d: Door): boolean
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
	-- a little deeper than the curtain so someone standing in the doorway counts
	return #Workspace:GetPartBoundsInBox(d.col.CFrame, d.col.Size + Vector3.new(-0.2, -0.2, 2.5), params) > 0
end

local function setPrompts(d: Door, text: string)
	for _, p in d.prompts do
		p.ActionText = text
	end
end

local function roll(d: Door, open: boolean)
	d.generation += 1
	local gen = d.generation
	local m = d.model
	local secs = (m:GetAttribute("RollSeconds") :: number?) or 2
	local height = (m:GetAttribute("Height") :: number?) or 12
	if not open then
		-- wait for the opening to clear before the curtain starts down
		local waited = 0
		while blocked(d) and waited < C.DoorCloseMaxWait do
			task.wait(C.DoorCloseBlockedRetry)
			waited += C.DoorCloseBlockedRetry
			if gen ~= d.generation then
				return
			end
		end
		if blocked(d) then
			return -- stays open; nobody gets trapped under the curtain
		end
	end
	m:SetAttribute("Open", open)
	m:SetAttribute("OpenAt", now())
	setPrompts(d, if open then "Close door" else "Open door")
	task.delay(secs, function()
		if gen ~= d.generation then
			return
		end
		if open then
			d.col.CanCollide = false
			d.col.CanQuery = false
			RollingDoorService.pose(d.root, d.curtain, d.bar, ROLLED)
		elseif blocked(d) then
			-- someone ducked under while it came down: roll back up
			m:SetAttribute("Open", true)
			m:SetAttribute("OpenAt", now())
			setPrompts(d, "Close door")
			task.delay(secs, function()
				if gen == d.generation then
					RollingDoorService.pose(d.root, d.curtain, d.bar, ROLLED)
				end
			end)
		else
			d.col.CanCollide = true
			d.col.CanQuery = true
			RollingDoorService.pose(d.root, d.curtain, d.bar, height)
		end
	end)
end

local function register(model: Instance)
	if not model:IsA("Model") or doors[model] then
		return
	end
	local root = model:FindFirstChild("Root") :: BasePart?
	local curtain = model:FindFirstChild("Curtain") :: BasePart?
	local bar = model:FindFirstChild("BottomBar") :: BasePart?
	local col = model:FindFirstChild("Collision") :: BasePart?
	if not (root and curtain and bar and col) then
		return
	end
	local d: Door = { model = model, root = root, curtain = curtain, bar = bar, col = col, prompts = {}, generation = 0,
		lastUse = 0 }
	for _, name in { "ControlIn", "ControlOut" } do
		local box = model:FindFirstChild(name)
		if box and box:IsA("BasePart") then
			local p = Instance.new("ProximityPrompt")
			p.Name = "EnvPrompt"
			p.ActionText = if model:GetAttribute("Open") == true then "Close door" else "Open door"
			p.ObjectText = "Loading door"
			p.MaxActivationDistance = C.MaxDistance
			p.RequiresLineOfSight = C.RequireLineOfSight
			p.KeyboardKeyCode = C.KeyboardKey
			p.GamepadKeyCode = C.GamepadKey
			p:SetAttribute("EnvPrompt", true)
			CollectionService:AddTag(p, EnvConfig.Tags.Prompt)
			p.Parent = box
			table.insert(d.prompts, p)
			p.Triggered:Connect(function(player)
				if gate and not gate() then
					return
				end
				local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
				if not hum or hum.Health <= 0 or os.clock() - d.lastUse < C.Cooldown then
					return
				end
				d.lastUse = os.clock()
				roll(d, not (model:GetAttribute("Open") == true))
			end)
		end
	end
	doors[model] = d
	model.Destroying:Connect(function()
		doors[model] = nil
	end)
end

-- Build one door into `parent`. `bay` is the dock bay module's CFrame; the opening is given in its local frame.
function RollingDoorService.build(parent: Instance, name: string, bay: CFrame, width: number, sill: number, top: number,
	curtainZ: number): Model
	local m = Instance.new("Model")
	m.Name = name
	local height = top - sill
	local rootCF = bay * CFrame.new(0, top, curtainZ)
	local olive = Color3.fromRGB(86, 92, 74)
	local root = part(m, "Root", Vector3.new(0.4, 0.4, 0.4), rootCF, olive, Enum.Material.Metal, false)
	m.PrimaryPart = root
	local curtain = part(m, "Curtain", Vector3.new(width - 0.1, height, 0.22), rootCF, Color3.fromRGB(118, 122, 112),
		Enum.Material.CorrodedMetal, true)
	local bar = part(m, "BottomBar", Vector3.new(width - 0.05, 0.35, 0.36), rootCF, Color3.fromRGB(42, 44, 46),
		Enum.Material.Metal, true)
	local col = part(m, "Collision", Vector3.new(width, height, 0.6), rootCF * CFrame.new(0, -height / 2, 0), olive,
		Enum.Material.Metal, false)
	col.CanCollide = true
	col.CanQuery = true
	for _, s in { { "ControlIn", curtainZ - 0.55 }, { "ControlOut", 0.45 } } do
		local box = part(m, s[1] :: string, Vector3.new(0.7, 1.1, 0.35), bay * CFrame.new(width / 2 + 1.9, sill + 4, s[2] :: number),
			Color3.fromRGB(214, 169, 42), Enum.Material.SmoothPlastic, true)
		local btn = part(m, (s[1] :: string) .. "_Button", Vector3.new(0.3, 0.3, 0.1),
			box.CFrame * CFrame.new(0, 0.15, if (s[2] :: number) < 0 then -0.2 else 0.2), Color3.fromRGB(200, 40, 30),
			Enum.Material.Neon, true)
		btn.Shape = Enum.PartType.Cylinder
	end
	RollingDoorService.pose(root, curtain, bar, height)
	m:SetAttribute("Open", false)
	m:SetAttribute("OpenAt", 0)
	m:SetAttribute("RollSeconds", 2.2)
	m:SetAttribute("Height", height)
	m:SetAttribute("Width", width)
	m:SetAttribute("Material", "metal")
	m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	CollectionService:AddTag(m, TAG)
	m.Parent = parent
	register(m) -- synchronous, like Environment.build
	return m
end

function RollingDoorService.setGate(fn: (() -> boolean)?)
	gate = fn
end

function RollingDoorService.resetAll()
	for _, d in doors do
		d.generation += 1
		d.model:SetAttribute("Open", false)
		d.model:SetAttribute("OpenAt", 0)
		d.col.CanCollide = true
		d.col.CanQuery = true
		RollingDoorService.pose(d.root, d.curtain, d.bar, (d.model:GetAttribute("Height") :: number?) or 12)
		setPrompts(d, "Open door")
	end
end

function RollingDoorService.count(): number
	local n = 0
	for _ in doors do
		n += 1
	end
	return n
end

function RollingDoorService.start()
	for _, m in CollectionService:GetTagged(TAG) do
		register(m)
	end
	CollectionService:GetInstanceAddedSignal(TAG):Connect(register)
end

return RollingDoorService
