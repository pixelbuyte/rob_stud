--!strict
-- BLACKLINE gadgets, client side: input, cooldown HUD, and rig animation / effects.
--   Recon Drone (tag BlacklineDrone): rotors spin on their hub pivots (Motor6D.Transform about
--     local Y, i.e. Blender Z), the gimbal pitches the camera down about its axle, and the lens rides
--     with the gimbal. A scan ring pulses on each LastScan, and the drone sparks out when destroyed.
--   Breaching Charge (tag BlacklineCharge): the clamps swing shut about their hinges, the screen
--     blinks faster until ArmedAt, then a breach flash on DetonatedAt.
--   Marked enemies (SpottedUntil / SpottedTeam == my team) get a red outline.
-- The server owns use, cooldown, flight and marking (GadgetSystem). This module only reads them.

local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local Gadgets = require(Shared.Weapons.Gadgets)
local EffectsController = require(script.Parent.EffectsController)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local GadgetController = {}

local ORANGE = Color3.fromRGB(255, 122, 26)
local SCAN_BLUE = Color3.fromRGB(70, 190, 255)
local MARK_RED = Color3.fromRGB(255, 60, 60)

local labels: { [string]: TextLabel } = {}
local lastScan: { [Model]: number } = {}
local highlights: { [Model]: Highlight } = {}
local seenDetonation: { [Model]: boolean } = {}
local chargeBorn: { [Model]: number } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function use(id: string)
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local camera = workspace.CurrentCamera
	if not (humanoid and humanoid.Health > 0 and camera) then
		return
	end
	local readyAt = player:GetAttribute(Gadgets.readyAttribute(id))
	if typeof(readyAt) == "number" and serverNow() < readyAt then
		Sfx.play("Empty")
		return
	end
	Net.event("GadgetUse"):FireServer(id, camera.CFrame.LookVector)
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "BlacklineGadgets"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 5
	local touch = UserInputService.TouchEnabled
	local row = Instance.new("Frame")
	row.Name = "Row"
	row.BackgroundTransparency = 1
	row.AnchorPoint = if touch then Vector2.new(1, 0) else Vector2.new(1, 1)
	row.Position = if touch then UDim2.new(1, -16, 0, 112) else UDim2.new(1, -24, 1, -104)
	row.Size = UDim2.fromOffset(170, 26)
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.Padding = UDim.new(0, 6)
	layout.Parent = row
	for index, id in Gadgets.Loadout do
		local def = Gadgets.get(id)
		if def then
			local button = Instance.new("TextButton")
			button.Name = id
			button.LayoutOrder = index
			button.Size = UDim2.fromOffset(82, 26)
			button.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
			button.BackgroundTransparency = 0.25
			button.AutoButtonColor = false
			button.Font = Enum.Font.GothamBold
			button.TextScaled = true
			button.TextColor3 = Color3.new(1, 1, 1)
			button.Text = def.short
			local stroke = Instance.new("UIStroke")
			stroke.Color = ORANGE
			stroke.Thickness = 1.5
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Parent = button
			local padding = Instance.new("UIPadding")
			padding.PaddingTop = UDim.new(0, 4)
			padding.PaddingBottom = UDim.new(0, 4)
			padding.Parent = button
			button.Activated:Connect(function()
				use(id)
			end)
			button.Parent = row
			labels[id] = button
		end
	end
	row.Parent = gui
	gui.Parent = player:WaitForChild("PlayerGui")
end

local function updateHud()
	local t = serverNow()
	for id, label in labels do
		local def = Gadgets.get(id)
		if def then
			local readyAt = player:GetAttribute(Gadgets.readyAttribute(id))
			local keyName = string.gsub(def.key.Name, "^%a+%.", "")
			if typeof(readyAt) == "number" and readyAt > t then
				label.Text = string.format("%s %ds", def.short, math.ceil(readyAt - t))
				label.TextColor3 = Color3.fromRGB(150, 156, 168)
			else
				label.Text = if UserInputService.TouchEnabled then def.short else string.format("[%s] %s", keyName, def.short)
				label.TextColor3 = Color3.new(1, 1, 1)
			end
		end
	end
end

local function motorsOf(model: Model): { [string]: Motor6D }
	local out: { [string]: Motor6D } = {}
	local handle = model:FindFirstChild("Handle")
	if handle then
		for _, child in handle:GetChildren() do
			if child:IsA("Motor6D") then
				out[child.Name] = child
			end
		end
	end
	return out
end

local function pulse(at: Vector3, color: Color3, radius: number, seconds: number)
	local ring = Instance.new("Part")
	ring.Shape = Enum.PartType.Cylinder
	ring.Anchored = true
	ring.CanCollide = false
	ring.CanQuery = false
	ring.CanTouch = false
	ring.CastShadow = false
	ring.Material = Enum.Material.Neon
	ring.Color = color
	ring.Transparency = 0.35
	ring.Size = Vector3.new(0.15, 1, 1)
	ring.CFrame = CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90))
	ring.Parent = EffectsController.folder()
	local start = os.clock()
	local connection: RBXScriptConnection
	connection = RunService.RenderStepped:Connect(function()
		local k = math.clamp((os.clock() - start) / seconds, 0, 1)
		local size = 1 + radius * 2 * k
		ring.Size = Vector3.new(0.15, size, size)
		ring.Transparency = 0.35 + 0.65 * k
		if k >= 1 then
			connection:Disconnect()
			ring:Destroy()
		end
	end)
end

local function animateDrone(model: Model, t: number)
	local motors = motorsOf(model)
	local spin = t * 38 -- radians per second
	for name, motor in motors do
		if string.sub(name, 1, 6) == "Rotor_" then
			-- Opposite pairs spin opposite ways, like a real quadcopter.
			local dir = if name == "Rotor_FL" or name == "Rotor_BR" then 1 else -1
			motor.Transform = CFrame.Angles(0, spin * dir, 0)
		end
	end
	-- Gimbal looks down and sweeps a little; the lens turns about the same axle.
	local gimbal = motors.Gimbal
	if gimbal then
		local pitch = math.rad(-32 + math.sin(t * 0.9) * 8)
		local turn = CFrame.Angles(pitch, 0, 0)
		gimbal.Transform = turn
		local lens = motors.Lens
		if lens then
			local axle = gimbal.C0.Position
			local lensPivot = lens.C0
			local around = CFrame.new(axle) * turn * CFrame.new(-axle)
			lens.Transform = lensPivot:Inverse() * around * lensPivot
		end
	end
	local scanAt = model:GetAttribute("LastScan")
	if typeof(scanAt) == "number" and scanAt ~= lastScan[model] then
		lastScan[model] = scanAt
		local def = Gadgets.get("recon_drone")
		local pivot = model:GetPivot().Position
		pulse(pivot - Vector3.new(0, 1.5, 0), SCAN_BLUE, if def and def.scanRadius then math.min(def.scanRadius, 40) else 30, 0.9)
	end
	if model:GetAttribute("Destroyed") and not seenDetonation[model] then
		seenDetonation[model] = true
		EffectsController.impact(model:GetPivot().Position, ORANGE)
		Sfx.play("Eliminate", model:GetPivot().Position, 0.6)
	end
end

local function animateCharge(model: Model, t: number)
	local motors = motorsOf(model)
	local born = chargeBorn[model]
	if born == nil then
		born = t
		chargeBorn[model] = born
		Sfx.play("MagIn", model:GetPivot().Position)
	end
	-- Clamps swing shut over 0.35 s about their hinges.
	local close = math.clamp((t - born) / 0.35, 0, 1)
	local open = math.rad(30) * (1 - close) -- hinge travel from the lane: L +30, R -30 about local Z
	if motors.Clamp_L then
		motors.Clamp_L.Transform = CFrame.Angles(0, open, 0)
	end
	if motors.Clamp_R then
		motors.Clamp_R.Transform = CFrame.Angles(0, -open, 0)
	end
	local screen = model:FindFirstChild("Screen", true)
	local armedAt = model:GetAttribute("ArmedAt")
	if screen and screen:IsA("BasePart") and typeof(armedAt) == "number" then
		local left = math.max(0, armedAt - serverNow())
		local rate = 2 + 10 * (1 - math.clamp(left / 2.5, 0, 1))
		screen.LocalTransparencyModifier = if math.sin(t * rate * math.pi) > 0 then 0 else 0.6
	end
	local detonated = model:GetAttribute("DetonatedAt")
	if detonated and not seenDetonation[model] then
		seenDetonation[model] = true
		local at = model:GetPivot().Position
		pulse(at, ORANGE, 7, 0.45)
		EffectsController.impact(at, ORANGE)
		Sfx.play("Eliminate", at, 1)
	end
end

local function updateMarks()
	local myTeam = TeamUtil.teamOf(player)
	local t = serverNow()
	local live: { [Model]: boolean } = {}
	local candidates: { Instance } = {}
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(candidates, other.Character)
		end
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, bot in bots:GetChildren() do
			table.insert(candidates, bot)
		end
	end
	for _, instance in candidates do
		if instance:IsA("Model") then
			local untilAt = instance:GetAttribute("SpottedUntil")
			local team = instance:GetAttribute("SpottedTeam")
			if typeof(untilAt) == "number" and untilAt > t and team == myTeam then
				live[instance] = true
				if highlights[instance] == nil then
					local h = Instance.new("Highlight")
					h.Name = "BlacklineSpotted"
					h.FillTransparency = 0.85
					h.FillColor = MARK_RED
					h.OutlineColor = MARK_RED
					h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
					h.Parent = instance
					highlights[instance] = h
				end
			end
		end
	end
	for model, h in highlights do
		if not live[model] then
			h:Destroy()
			highlights[model] = nil
		end
	end
end

function GadgetController.start()
	task.spawn(buildHud)
	UserInputService.InputBegan:Connect(function(input, processed)
		if processed then
			return
		end
		for _, id in Gadgets.Loadout do
			local def = Gadgets.get(id)
			if def and (input.KeyCode == def.key or input.KeyCode == def.padKey) then
				use(id)
			end
		end
	end)
	Net.event("GadgetResult").OnClientEvent:Connect(function(id: any, ok: any)
		if ok ~= true then
			Sfx.play("Empty") -- e.g. no wall in reach for the charge
		end
	end)
	CollectionService:GetInstanceRemovedSignal("BlacklineDrone"):Connect(function(instance)
		if instance:IsA("Model") then
			lastScan[instance] = nil
			seenDetonation[instance] = nil
		end
	end)
	CollectionService:GetInstanceRemovedSignal("BlacklineCharge"):Connect(function(instance)
		if instance:IsA("Model") then
			chargeBorn[instance] = nil
			seenDetonation[instance] = nil
		end
	end)
	local markClock = 0
	RunService.RenderStepped:Connect(function(dt)
		local t = os.clock()
		for _, drone in CollectionService:GetTagged("BlacklineDrone") do
			if drone:IsA("Model") then
				animateDrone(drone, t)
			end
		end
		for _, charge in CollectionService:GetTagged("BlacklineCharge") do
			if charge:IsA("Model") then
				animateCharge(charge, t)
			end
		end
		markClock += dt
		if markClock >= 0.2 then
			markClock = 0
			updateMarks()
			updateHud()
		end
	end)
end

return GadgetController
