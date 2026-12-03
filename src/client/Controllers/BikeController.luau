--!strict
-- Rides the NIGHTSHIFT combat bike (server: VehicleSystem). When the server seats the local player on
-- a bike (tag BlacklineBike), the client switches to bike mode:
--   * InputController "Bike": every held input clears, the weapon hides (WeaponController), jumping
--     is off; mouse 1 / pad R1 / touch FIRE fire the side pods, F / pad B / touch EXIT get off;
--   * W/S or the stick's forward axis throttle and brake, A/D or its side axis steer (default
--     controls plus the BLACKLINE touch joystick);
--   * the client predicts with the server's rules (Vehicles.Nightshift: speed, kerb height, the hull
--     sphere sweep, map box) and sends BikeControl ~20 Hz; Correct + CorrectSeq snap it back;
--   * a chase camera sits behind and above; the mouse / right-side drags / right stick look around;
--     the pods aim where the screen centre points, held inside their cone around the bike's nose;
--   * a HUD shows hull, pod heat, rider armor pips (Intact / Used / Depleted) and speed.
-- Getting off, the bike being wrecked, dying or leaving the match all end the ride.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local Vehicles = require(Shared.Vehicles)
local CameraController = require(script.Parent.CameraController)
local EffectsController = require(script.Parent.EffectsController)
local InputController = require(script.Parent.InputController)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer
local DEF = Vehicles.Nightshift

local BikeController = {}

local RENDER_NAME = "BlacklineBikeRide"
local SEND_INTERVAL = 1 / 20
local SURFACE_GAP = 0.05
local ORANGE = Color3.fromRGB(255, 106, 26)
local PANEL = Color3.fromRGB(14, 15, 18)

local bike: Model? = nil
local position = Vector3.zero
local yaw = 0
local speed = 0
local lookYaw = 0
local lookPitch = math.rad(-12)
local lastLookAt = 0
local sendClock = 0
local gunClock = 0
local muzzleSide = 0
local params: RaycastParams? = nil
local paramsClock = 0
local controls: any = nil
local connections: { RBXScriptConnection } = {}
local lookTouches: { [InputObject]: boolean } = {}
local pendingLook = Vector2.zero
local padLook = Vector2.zero
local hud: ScreenGui? = nil
local hudRefs: { [string]: any } = {}

local exit: (reason: string) -> ()

local function getControls(): any
	if controls == nil then
		local scripts = player:FindFirstChild("PlayerScripts")
		local module = if scripts then scripts:FindFirstChild("PlayerModule") else nil
		if module and module:IsA("ModuleScript") then
			local ok, result = pcall(function()
				return (require(module) :: any):GetControls()
			end)
			if ok then
				controls = result
			end
		end
	end
	return controls
end

local function moveVector(): Vector3
	local c = getControls()
	if c then
		local ok, value = pcall(function()
			return c:GetMoveVector()
		end)
		if ok and typeof(value) == "Vector3" then
			return value
		end
	end
	return Vector3.zero
end

local function humanoidOf(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function collisionParams(model: Model): RaycastParams
	local list: { Instance } = { model, EffectsController.folder() }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	for _, name in { "BlacklineGadgets", "BlacklineVehicles", "CrosswireBots" } do
		local found = workspace:FindFirstChild(name)
		if found then
			table.insert(list, found)
		end
	end
	local p = RaycastParams.new()
	p.FilterType = Enum.RaycastFilterType.Exclude
	p.FilterDescendantsInstances = list
	p.IgnoreWater = true
	p.RespectCanCollide = true
	return p
end

-- The server's sweep (VehicleSystem): stop short of the first surface, never cross one.
local function sweep(from: Vector3, path: Vector3, p: RaycastParams): Vector3
	local length = path.Magnitude
	if length < 0.0005 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, DEF.radius, path, p)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + DEF.radius + SURFACE_GAP), p)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - DEF.radius - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, p) then
		return from
	end
	return to
end

local function groundY(x: number, z: number, fromY: number, p: RaycastParams): number?
	local hit = workspace:Raycast(Vector3.new(x, fromY, z), Vector3.new(0, -80, 0), p)
	return if hit then hit.Position.Y else nil
end

-- HUD ------------------------------------------------------------------------------------------------

local function make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function bar(parent: Instance, label: string, order: number, color: Color3): Frame
	local row = make("Frame", { Name = label, Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, LayoutOrder = order }, parent)
	make("TextLabel", {
		Size = UDim2.new(0, 52, 1, 0), BackgroundTransparency = 1, Text = label, Font = Enum.Font.GothamBold,
		TextSize = 11, TextColor3 = Color3.fromRGB(200, 204, 210), TextXAlignment = Enum.TextXAlignment.Left,
	}, row)
	local track = make("Frame", { Size = UDim2.new(1, -58, 0, 8), Position = UDim2.new(0, 56, 0.5, -4), BackgroundColor3 = Color3.fromRGB(40, 43, 48), BorderSizePixel = 0 }, row)
	make("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = color, BorderSizePixel = 0 }, track)
	return track
end

local function buildHud()
	local gui = make("ScreenGui", { Name = "BlacklineBikeHud", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 6 })
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	local panel = make("Frame", {
		Name = "Panel", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, if touch then -12 else -18),
		Size = UDim2.fromOffset(250, 104), BackgroundColor3 = PANEL, BackgroundTransparency = 0.18, BorderSizePixel = 0,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 6) }, panel)
	make("UIStroke", { Color = ORANGE, Thickness = 1, Transparency = 0.35 }, panel)
	make("UIPadding", { PaddingLeft = UDim.new(0, 10), PaddingRight = UDim.new(0, 10), PaddingTop = UDim.new(0, 6), PaddingBottom = UDim.new(0, 6) }, panel)
	local list = make("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, panel)
	make("UIListLayout", { Padding = UDim.new(0, 3), SortOrder = Enum.SortOrder.LayoutOrder }, list)
	local header = make("Frame", { Size = UDim2.new(1, 0, 0, 18), BackgroundTransparency = 1, LayoutOrder = 0 }, list)
	make("TextLabel", {
		Size = UDim2.fromScale(0.6, 1), BackgroundTransparency = 1, Text = "// " .. DEF.displayName, Font = Enum.Font.GothamBlack,
		TextSize = 14, TextColor3 = ORANGE, TextXAlignment = Enum.TextXAlignment.Left,
	}, header)
	hudRefs.speed = make("TextLabel", {
		Size = UDim2.fromScale(0.4, 1), Position = UDim2.fromScale(0.6, 0), BackgroundTransparency = 1, Text = "0",
		Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = Color3.new(1, 1, 1), TextXAlignment = Enum.TextXAlignment.Right,
	}, header)
	hudRefs.hull = bar(list, "HULL", 1, Color3.fromRGB(220, 224, 230))
	hudRefs.heat = bar(list, "PODS", 2, ORANGE)
	local armorRow = make("Frame", { Size = UDim2.new(1, 0, 0, 16), BackgroundTransparency = 1, LayoutOrder = 3 }, list)
	make("TextLabel", {
		Size = UDim2.new(0, 52, 1, 0), BackgroundTransparency = 1, Text = "ARMOR", Font = Enum.Font.GothamBold,
		TextSize = 11, TextColor3 = Color3.fromRGB(200, 204, 210), TextXAlignment = Enum.TextXAlignment.Left,
	}, armorRow)
	hudRefs.pips = {}
	for i = 1, 4 do
		local pip = make("Frame", {
			Size = UDim2.fromOffset(26, 9), Position = UDim2.new(0, 56 + (i - 1) * 31, 0.5, -4.5),
			BackgroundColor3 = ORANGE, BorderSizePixel = 0,
		}, armorRow)
		make("UICorner", { CornerRadius = UDim.new(0, 2) }, pip)
		hudRefs.pips[i] = pip
	end
	if not touch then
		make("TextLabel", {
			Size = UDim2.new(1, 0, 0, 14), BackgroundTransparency = 1, LayoutOrder = 4,
			Text = "W/S throttle   A/D steer   LMB pods   F get off", Font = Enum.Font.Gotham, TextSize = 10,
			TextColor3 = Color3.fromRGB(150, 156, 165),
		}, list)
	else
		-- Touch: a big FIRE on the right, EXIT above it. The joystick (ControlsController) steers.
		local fire = make("TextButton", {
			Name = "BikeFire", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -28, 1, -40), Size = UDim2.fromOffset(104, 104),
			BackgroundColor3 = ORANGE, BackgroundTransparency = 0.15, Text = "FIRE", Font = Enum.Font.GothamBlack, TextSize = 18,
			TextColor3 = Color3.new(1, 1, 1), AutoButtonColor = false,
		}, gui)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, fire)
		fire.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType == Enum.UserInputType.Touch or input.UserInputType == Enum.UserInputType.MouseButton1 then
				InputController.setTouchDroneFire(input)
			end
		end)
		local exitButton = make("TextButton", {
			Name = "BikeExit", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -150, 1, -40), Size = UDim2.fromOffset(64, 64),
			BackgroundColor3 = PANEL, BackgroundTransparency = 0.15, Text = "EXIT", Font = Enum.Font.GothamBold, TextSize = 13,
			TextColor3 = Color3.new(1, 1, 1),
		}, gui)
		make("UICorner", { CornerRadius = UDim.new(1, 0) }, exitButton)
		make("UIStroke", { Color = ORANGE, Thickness = 1.5 }, exitButton)
		exitButton.Activated:Connect(function()
			InputController.VehicleExitRequested:Fire()
		end)
	end
	gui.Parent = player:WaitForChild("PlayerGui")
	hud = gui
end

local function updateHud(model: Model)
	if hud == nil then
		return
	end
	local health = model:GetAttribute("Health")
	local maxHealth = model:GetAttribute("MaxHealth")
	local heat = model:GetAttribute("Heat")
	local heatMax = model:GetAttribute("HeatMax")
	local h = if typeof(health) == "number" and typeof(maxHealth) == "number" and maxHealth > 0 then health / maxHealth else 1
	local q = if typeof(heat) == "number" and typeof(heatMax) == "number" and heatMax > 0 then heat / heatMax else 1
	hudRefs.hull.Fill.Size = UDim2.fromScale(math.clamp(h, 0, 1), 1)
	hudRefs.hull.Fill.BackgroundColor3 = if h < 0.3 then Color3.fromRGB(239, 90, 90) else Color3.fromRGB(220, 224, 230)
	hudRefs.heat.Fill.Size = UDim2.fromScale(math.clamp(q, 0, 1), 1)
	hudRefs.heat.Fill.BackgroundColor3 = if q < 0.15 then Color3.fromRGB(239, 90, 90) else ORANGE
	local character = player.Character
	local armor = if character then character:GetAttribute(Vehicles.ARMOR_ATTR) else nil
	local armorMax = if character then character:GetAttribute(Vehicles.ARMOR_MAX_ATTR) else nil
	local fraction = if typeof(armor) == "number" and typeof(armorMax) == "number" and armorMax > 0 then armor / armorMax else 0
	local state = Vehicles.armorState(armor :: number?, armorMax :: number?)
	local pulse = if state == "Used" then 0.35 + 0.35 * math.sin(os.clock() * 6) else 0
	for i, pip in hudRefs.pips do
		local filled = fraction * 4 >= i - 0.5
		pip.BackgroundColor3 = if filled then ORANGE else Color3.fromRGB(55, 58, 63)
		pip.BackgroundTransparency = if filled then pulse else 0
	end
	hudRefs.speed.Text = string.format("%d st/s", math.floor(math.abs(speed) + 0.5))
end

-- Firing -----------------------------------------------------------------------------------------------

local function muzzles(model: Model): (Vector3, Vector3)
	local fallback = position + Vector3.new(0, 2, 0)
	local function at(name: string): Vector3
		local pod = model:FindFirstChild(name, true)
		local m = if pod then pod:FindFirstChild("Muzzle") else nil
		return if m and m:IsA("Attachment") then m.WorldPosition else fallback
	end
	return at("Pod_L"), at("Pod_R")
end

local function fire(model: Model)
	local heat = model:GetAttribute("Heat")
	if typeof(heat) == "number" and heat < 1 then
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local left, right = muzzles(model)
	muzzleSide = 1 - muzzleSide
	local origin = if muzzleSide == 0 then left else right
	local rayParams = collisionParams(model)
	local look = camera.CFrame.LookVector
	local aimHit = workspace:Raycast(camera.CFrame.Position, look * DEF.gunRange, rayParams)
	local aimPoint = if aimHit then aimHit.Position else camera.CFrame.Position + look * DEF.gunRange
	local dir = (aimPoint - origin)
	dir = if dir.Magnitude > 0.01 then dir.Unit else look
	-- Hold the shot inside the pods' cone (a little inside the server's limit).
	local forward = CFrame.Angles(0, yaw, 0).LookVector
	local limit = math.rad(DEF.gunConeDegrees - 2)
	if dir:Dot(forward) < math.cos(limit) then
		local side = dir - forward * dir:Dot(forward)
		dir = if side.Magnitude > 1e-3 then (forward * math.cos(limit) + side.Unit * math.sin(limit)).Unit else forward
	end
	Net.event("BikeFire"):FireServer(dir)
	local hit = workspace:Raycast(origin, dir * DEF.gunRange, rayParams)
	local hitPos = if hit then hit.Position else origin + dir * DEF.gunRange
	local color = TeamUtil.color(model:GetAttribute("Team") :: string?)
	EffectsController.tracer(origin, hitPos, color)
	if hit then
		EffectsController.impact(hitPos, color)
	end
	Sfx.play("Fire", origin, 0.4)
end

-- Ride --------------------------------------------------------------------------------------------------

local function step(frameDt: number)
	-- A hitch must not become one huge move the server clamps (and corrects) away.
	local dt = math.min(frameDt, 1 / 20)
	local model = bike
	if model == nil then
		return
	end
	if model.Parent == nil or model:GetAttribute("Destroyed") then
		exit("wrecked")
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	paramsClock -= dt
	if params == nil or paramsClock <= 0 then
		params = collisionParams(model)
		paramsClock = 1
	end
	local p = params :: RaycastParams

	-- Look offsets (mouse, right-side drags, right stick); they ease back behind the bike when idle.
	local sens = math.rad(Config.Controls.DroneLookSensitivity)
	local looked = false
	if not UserInputService.TouchEnabled or UserInputService.KeyboardEnabled then
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
		local mouse = UserInputService:GetMouseDelta()
		if mouse.Magnitude > 0 then
			local mouseSens = math.rad(Config.Controls.DroneMouseSensitivity)
			lookYaw -= mouse.X * mouseSens
			lookPitch -= mouse.Y * mouseSens
			looked = true
		end
	end
	if pendingLook.Magnitude > 0 then
		lookYaw -= pendingLook.X * sens
		lookPitch -= pendingLook.Y * sens
		pendingLook = Vector2.zero
		looked = true
	end
	if padLook.Magnitude > 0.15 then
		lookYaw -= padLook.X * math.rad(150) * dt
		lookPitch += padLook.Y * math.rad(90) * dt
		looked = true
	end
	if looked then
		lastLookAt = os.clock()
	elseif os.clock() - lastLookAt > 1.2 and math.abs(speed) > 8 then
		lookYaw *= math.exp(-dt * 2.5)
	end
	lookYaw = math.clamp(lookYaw, -2.8, 2.8)
	lookPitch = math.clamp(lookPitch, math.rad(-45), math.rad(20))

	-- Throttle and steering.
	local stick = InputController.stickVector()
	local move = moveVector() + Vector3.new(stick.X, 0, stick.Y)
	-- WASD / arrows read directly as well: the default controls ignore the keyboard in some setups
	-- (touch device emulation, a disabled control module).
	if move.Magnitude < 0.05 and UserInputService:GetFocusedTextBox() == nil then
		local function down(a: Enum.KeyCode, b: Enum.KeyCode): number
			return if UserInputService:IsKeyDown(a) or UserInputService:IsKeyDown(b) then 1 else 0
		end
		move = Vector3.new(
			down(Enum.KeyCode.D, Enum.KeyCode.Right) - down(Enum.KeyCode.A, Enum.KeyCode.Left),
			0,
			down(Enum.KeyCode.S, Enum.KeyCode.Down) - down(Enum.KeyCode.W, Enum.KeyCode.Up)
		)
	end
	local throttle = math.clamp(-move.Z, -1, 1)
	local steer = math.clamp(move.X, -1, 1)
	if throttle > 0.05 then
		speed = if speed < 0 then math.min(0, speed + DEF.brake * dt) else math.min(DEF.maxSpeed * throttle, speed + DEF.accel * dt)
	elseif throttle < -0.05 then
		speed = if speed > 0 then math.max(0, speed - DEF.brake * dt) else math.max(-DEF.reverseSpeed, speed - DEF.accel * 0.5 * dt)
	else
		local drop = DEF.drag * dt
		speed = if speed > 0 then math.max(0, speed - drop) else math.min(0, speed + drop)
	end
	local grip = math.clamp(math.abs(speed) / 14, 0.25, 1)
	yaw -= steer * DEF.turnRate * grip * (if speed < 0 then -1 else 1) * dt

	-- Move: hull sweep against walls, then follow the ground (kerbs up to stepHeight, ledges down).
	local forward = CFrame.Angles(0, yaw, 0).LookVector
	local hull = Vector3.new(0, DEF.hullHeight, 0)
	local wanted = forward * speed * dt
	local swept = sweep(position + hull, wanted, p)
	local reached = Vector3.new(swept.X - position.X, 0, swept.Z - position.Z)
	if wanted.Magnitude > 0.01 and reached.Magnitude < wanted.Magnitude * 0.9 then
		speed *= 0.25 -- hit a wall
	end
	local target = Vector3.new(swept.X, position.Y, swept.Z)
	local gy = groundY(target.X, target.Z, position.Y + DEF.stepHeight + 0.5, p)
	if gy == nil or gy - position.Y > DEF.stepHeight + 0.3 then
		speed = 0
	else
		position = Vector3.new(target.X, gy, target.Z)
	end
	local lo = model:GetAttribute("BoundsMin")
	local hi = model:GetAttribute("BoundsMax")
	if typeof(lo) == "Vector3" and typeof(hi) == "Vector3" then
		position = Vector3.new(math.clamp(position.X, lo.X, math.max(lo.X, hi.X)), position.Y, math.clamp(position.Z, lo.Z, math.max(lo.Z, hi.Z)))
	end

	-- Pose: pitch to the slope under the wheels, lean into turns (visual only).
	local front = groundY(position.X + forward.X * 3.2, position.Z + forward.Z * 3.2, position.Y + 3, p) or position.Y
	local back = groundY(position.X - forward.X * 3.2, position.Z - forward.Z * 3.2, position.Y + 3, p) or position.Y
	local slope = math.atan2(front - back, 6.4)
	local lean = -steer * math.clamp(math.abs(speed) / DEF.maxSpeed, 0, 1) * 0.32
	model:PivotTo(CFrame.new(position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(slope, 0, lean))

	-- Chase camera.
	local speedFraction = math.clamp(math.abs(speed) / DEF.maxSpeed, 0, 1)
	camera.CFrame = CFrame.new(position + Vector3.new(0, 3.4, 0))
		* CFrame.Angles(0, yaw + lookYaw, 0)
		* CFrame.Angles(lookPitch, 0, 0)
		* CFrame.new(0, 1.4, 11 + speedFraction * 2.5)
	camera.FieldOfView = 70 + speedFraction * 14

	sendClock -= dt
	if sendClock <= 0 then
		sendClock = SEND_INTERVAL
		Net.unreliable("BikeControl"):FireServer(position, yaw)
	end
	gunClock -= dt
	if InputController.droneFiring() and gunClock <= 0 then
		gunClock = 1 / DEF.gunRate
		fire(model)
	end
	updateHud(model)
end

local function enter(model: Model)
	if bike ~= nil then
		return
	end
	local humanoid = humanoidOf()
	if not (humanoid and humanoid.Health > 0) then
		return
	end
	bike = model
	local pivot = model:GetPivot()
	position = pivot.Position
	local look = pivot.LookVector
	yaw = math.atan2(-look.X, -look.Z)
	speed = 0
	lookYaw = 0
	lookPitch = math.rad(-12)
	sendClock = 0
	gunClock = 0
	params = nil
	table.clear(lookTouches)
	pendingLook = Vector2.zero
	InputController.setMode("Bike")
	CameraController.setSuspended(true)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	buildHud()
	table.insert(connections, model:GetAttributeChangedSignal("CorrectSeq"):Connect(function()
		local corrected = model:GetAttribute("Correct")
		if typeof(corrected) == "Vector3" then
			position = corrected
			speed *= 0.5 -- lose momentum, don't stall dead (a wall hit already slows it in step)
		end
	end))
	table.insert(connections, model.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			exit("wrecked")
		end
	end))
	table.insert(connections, humanoid.Died:Connect(function()
		exit("died")
	end))
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 3, step)
end

exit = function(reason: string)
	local model = bike
	if model == nil then
		return
	end
	bike = nil
	RunService:UnbindFromRenderStep(RENDER_NAME)
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	table.clear(lookTouches)
	if hud then
		hud:Destroy()
		hud = nil
	end
	table.clear(hudRefs)
	if reason == "exit" and model.Parent then
		Net.event("BikeExit"):FireServer()
	end
	local camera = workspace.CurrentCamera
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		camera.FieldOfView = Config.Blaster.DefaultFov
	end
	CameraController.setSuspended(false)
	local humanoid = humanoidOf()
	if humanoid then
		humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
	end
	InputController.setMode("Foot")
	if CameraController.getMode() ~= "Match" then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

function BikeController.exit()
	exit("exit")
end

function BikeController.isRiding(): boolean
	return bike ~= nil
end

-- The server seats the rider; follow the humanoid's seat.
local function watchCharacter(character: Model)
	local humanoid = character:WaitForChild("Humanoid", 10)
	if not (humanoid and humanoid:IsA("Humanoid")) then
		return
	end
	humanoid.Seated:Connect(function(active: boolean, seatPart: BasePart?)
		if active and seatPart then
			local model = seatPart:FindFirstAncestorWhichIsA("Model")
			if model and CollectionService:HasTag(model, Vehicles.BIKE_TAG) then
				enter(model)
			end
		elseif bike ~= nil then
			exit("unseated")
		end
	end)
end

function BikeController.start()
	if player.Character then
		task.spawn(watchCharacter, player.Character)
	end
	player.CharacterAdded:Connect(watchCharacter)
	player.CharacterRemoving:Connect(function()
		exit("died")
	end)
	InputController.VehicleExitRequested:Connect(function()
		exit("exit")
	end)
	UserInputService.TouchStarted:Connect(function(input, processed)
		local camera = workspace.CurrentCamera
		if bike and not processed and camera and input.Position.X > camera.ViewportSize.X * 0.38 then
			lookTouches[input] = true
		end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		if bike and lookTouches[input] then
			pendingLook += Vector2.new(input.Delta.X, input.Delta.Y)
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		lookTouches[input] = nil
	end)
	UserInputService.InputChanged:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.Thumbstick2 then
			padLook = Vector2.new(input.Position.X, input.Position.Y)
		end
	end)
end

return BikeController
