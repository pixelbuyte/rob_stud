--!strict
-- [DragonV2] Client side of the dragons (Monastery Roof Gnawer, Ashwater Ash Dragon). Server:
-- RoofGnawerSystem (+ src/server/Systems/Dragon/*), tuning: src/shared/Encounters/DragonConfig.luau.
-- Everything here is presentation, input or prediction; the server owns the fight, damage, the claim,
-- the ride timer, every skill and the landing.
--   * Every dragon (tags BlacklineRoofGnawer / BlacklineDragon): DragonAnimator (procedural joints or
--     Animator clips), DragonVfx (breath, projectiles, burns, impacts, dash / dive / burst / roar /
--     snatch), DragonTelegraphs (floor warnings for every move), DragonStatusHud (boss bar, MOVE! /
--     SCANNED / SNATCHED banners, claim board with the hold ring).
--   * Claim: a local "Claim Dragon" ProximityPrompt on the model's ClaimPoint (under the saddle, standing
--     height; range Claim.Distance x SizeFactor), only for eligible players (alive, on
--     ClaimTeam, in the match, not downed / held / seated). Holding sends DragonAction("Claim"),
--     releasing early sends ("ClaimCancel"); the server times the hold (ClaimHoldEndsAt) and mounts.
--   * Riding (model RiderId = the local player): InputController "Bike" mode, a chase camera (the old
--     camera comes back exactly), DragonRiderHud with three skill slots. The client predicts flight like
--     the server and sends DragonControl ~20 Hz; while the server drives (autopilot, Dive Strike, Dash)
--     it follows the model. Skills: DragonAction("Skill", id, aimPoint) where aimPoint is where the
--     centre crosshair hits.
--   * Snatched (character DragonSnatched): a follow camera on the carried character until dropped.
--   * Camera shake from impacts / roars / bursts, scaled by Reduce Motion.
-- Cleans up on dismount, death, respawn, model removal, round end and arena change.

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config) :: any
local Net = require(Shared.Net) :: any
local State = require(Shared.State) :: any
local CameraController = require(script.Parent.CameraController) :: any
local InputController = require(script.Parent.InputController) :: any
local DragonKit = require(script.Parent.DragonKit)
local DragonTelegraphs = require(script.Parent.DragonTelegraphs)
local DragonVfx = require(script.Parent.DragonVfx)
local DragonAnimator = require(script.Parent.DragonAnimator)
local DragonRiderHud = require(script.Parent.DragonRiderHud)
local DragonStatusHud = require(script.Parent.DragonStatusHud)

local RoofGnawerController = {}

local K = DragonKit
local CFG = Config.RoofGnawer
local RENDER_NAME = "BlacklineDragonRide"
local SNATCH_RENDER = "BlacklineDragonSnatchCam"
local SHAKE_RENDER = "BlacklineDragonShake"
local SEND_INTERVAL = 1 / 20
local SURFACE_GAP = 0.05
local ACTION_PRIORITY = Enum.ContextActionPriority.High.Value + 50
local SKILL_GUARD = 0.3

-- The model's SizeFactor attribute (DragonConfig.Size; the server scales the same ranges with it).
local function sizeFactor(model: Model): number
	local v = K.numberAttr(model, "SizeFactor")
	return if v and v > 0 then math.clamp(v, 1, 3) else 1
end
local ACTIONS = {
	"DragonAscend",
	"DragonDescend",
	"DragonBreath",
	"DragonMobility",
	"DragonUtility",
	"DragonCycleMobility",
	"DragonCycleUtility",
	"DragonDismount",
}

local player = Players.LocalPlayer

local function topReserve(): number
	local ok, hud = pcall(function()
		return require(script.Parent.HudController) :: any
	end)
	if ok and type(hud) == "table" and type(hud.topReserve) == "function" then
		local ok2, value = pcall(hud.topReserve)
		if ok2 and type(value) == "number" then
			return value
		end
	end
	return 64
end

-- Warn once per section instead of spamming the output every frame.
local warned: { [string]: boolean } = {}
local function guarded(name: string, fn: (...any) -> (), ...: any)
	local ok, err = pcall(fn, ...)
	if not ok and not warned[name] then
		warned[name] = true
		warn(string.format("[DragonV2] %s failed: %s", name, tostring(err)))
	end
end

-- Dragons --------------------------------------------------------------------------------------------------

type Dragon = {
	model: Model,
	prompt: ProximityPrompt?,
	holding: boolean,
	completed: boolean,
	connections: { RBXScriptConnection },
}

local dragons: { [Model]: Dragon } = {}

local function humanoidOf(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

local function claimable(model: Model): boolean
	if model:GetAttribute("RiderId") ~= nil then
		return false
	end
	if model:GetAttribute("Phase") == "Claimable" then
		return true
	end
	local endsAt = K.numberAttr(model, "ClaimEndsAt")
	return endsAt ~= nil and endsAt > K.serverNow() and model:GetAttribute("ClaimTeam") ~= nil
end

local function claimEligible(model: Model): boolean
	if not claimable(model) then
		return false
	end
	local team = K.myTeam()
	if team == nil or team ~= model:GetAttribute("ClaimTeam") then
		return false
	end
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil and flow ~= "InMatch" then
		return false
	end
	local character = player.Character
	local humanoid = humanoidOf()
	if not (character and humanoid and humanoid.Health > 0) then
		return false
	end
	if
		character:GetAttribute("Downed")
		or character:GetAttribute("BellvineHeld")
		or character:GetAttribute("DragonSnatched")
		or humanoid.Sit
	then
		return false
	end
	return true
end

local function destroyPrompt(d: Dragon)
	if d.prompt then
		if d.holding and not d.completed and d.model.Parent then
			Net.event("DragonAction"):FireServer("ClaimCancel")
		end
		d.prompt:Destroy()
		d.prompt = nil
	end
	d.holding = false
	d.completed = false
end

local function updateClaim(d: Dragon)
	local model = d.model
	local eligible = claimEligible(model)
	-- The prompt hangs on ClaimPoint (standing height under the saddle; the server measures the claim
	-- distance from it), so it shows from the ground however high the saddle sits. Older models: the Seat.
	local seat = model:FindFirstChild("ClaimPoint") or model:FindFirstChild("Seat", true)
	if eligible and d.prompt == nil and seat and seat:IsA("BasePart") then
		local holdSeconds = K.claimValue("HoldSeconds", 3)
		local prompt = K.make("ProximityPrompt", {
			Name = "ClaimDragon",
			ActionText = "Claim Dragon",
			ObjectText = string.upper(tostring(K.variant(model).displayName or "Dragon")),
			HoldDuration = holdSeconds,
			MaxActivationDistance = math.max(K.claimValue("Distance", 12) * sizeFactor(model) - 1, 4),
			RequiresLineOfSight = false,
			KeyboardKeyCode = Enum.KeyCode.E,
			GamepadKeyCode = Enum.KeyCode.ButtonX,
		}, seat) :: ProximityPrompt
		prompt.PromptButtonHoldBegan:Connect(function()
			d.holding = true
			d.completed = false
			Net.event("DragonAction"):FireServer("Claim")
		end)
		prompt.Triggered:Connect(function()
			d.completed = true
		end)
		local function released()
			task.defer(function()
				if d.holding and not d.completed and model.Parent then
					Net.event("DragonAction"):FireServer("ClaimCancel")
				end
				d.holding = false
			end)
		end
		prompt.PromptButtonHoldEnded:Connect(released)
		prompt.PromptHidden:Connect(released)
		d.prompt = prompt
	elseif not eligible and d.prompt then
		destroyPrompt(d)
	end
	DragonStatusHud.updateClaim(model, eligible)
end

local removeDragon: (model: Model) -> ()

local function addDragon(instance: Instance)
	if not instance:IsA("Model") or dragons[instance] then
		return
	end
	local model = instance
	local d: Dragon = { model = model, prompt = nil, holding = false, completed = false, connections = {} }
	dragons[model] = d
	DragonAnimator.add(model)
	table.insert(
		d.connections,
		model.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				removeDragon(model)
			end
		end)
	)
	-- The rigged visual kit may be swapped in after the model streams in: re-scan joints / clips.
	table.insert(
		d.connections,
		model.ChildAdded:Connect(function(child)
			if child:IsA("Model") or child:IsA("AnimationController") or child:IsA("Folder") then
				task.defer(function()
					if dragons[model] then
						DragonAnimator.remove(model)
						DragonAnimator.add(model)
					end
				end)
			end
		end)
	)
end

local exit: (reason: string) -> ()
local riding: Model? = nil

removeDragon = function(model: Model)
	local d = dragons[model]
	if d == nil then
		return
	end
	dragons[model] = nil
	for _, c in d.connections do
		c:Disconnect()
	end
	destroyPrompt(d)
	DragonAnimator.remove(model)
	DragonTelegraphs.clearFor(model)
	DragonVfx.clearFor(model)
	DragonStatusHud.removeModel(model)
	if riding == model then
		exit("server")
	end
end

-- Riding state -----------------------------------------------------------------------------------------------

local leftModel: Model? = nil -- the dragon we just got off: no re-entry until the server clears RiderId
local position = Vector3.zero
local yaw = 0
local speed = 0
local lookYaw = 0
local lookPitch = math.rad(-14)
local sendClock = 0
local skillGuard = 0
local serverDrivenUntil = 0 -- os.clock(): the server moves the dragon (Dive Strike / Dash)
local wasServerDriven = false
local params: RaycastParams? = nil
local paramsClock = 0
local aimParams: RaycastParams? = nil
local aimClock = 0
local controls: any = nil
local saved: { cameraType: Enum.CameraType, subject: Instance?, fov: number }? = nil
local connections: { RBXScriptConnection } = {}
local lookTouches: { [InputObject]: boolean } = {}
local pendingLook = Vector2.zero
local padLook = Vector2.zero
local keyAscend, keyDescend = false, false
local touchAscend: InputObject? = nil
local touchDescend: InputObject? = nil
local rideTotal = 30
local lastCamera = CFrame.identity

local function held(input: InputObject?): boolean
	return input ~= nil
		and input.UserInputState ~= Enum.UserInputState.End
		and input.UserInputState ~= Enum.UserInputState.Cancel
end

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

local function collisionParams(model: Model): RaycastParams
	local list: { Instance } = { model, K.folder() }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	for _, name in { "BlacklineGadgets", "BlacklineVehicles", "CrosswireBots", "CrosswireDummies", "CrosswireRuntime" } do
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

-- The server's sweep: stop short of the first surface, never cross one. `radius` = the body sphere's.
local function sweep(from: Vector3, path: Vector3, p: RaycastParams, radius: number): Vector3
	local length = path.Magnitude
	if length < 0.0005 then
		return from
	end
	local unit = path.Unit
	local allowed = length
	local sphere = workspace:Spherecast(from, radius, path, p)
	if sphere then
		allowed = math.max(0, sphere.Distance - SURFACE_GAP)
	end
	local ray = workspace:Raycast(from, unit * (allowed + radius + SURFACE_GAP), p)
	if ray then
		allowed = math.min(allowed, math.max(0, ray.Distance - radius - SURFACE_GAP))
	end
	local to = from + unit * allowed
	if allowed > 0.001 and workspace:Raycast(to, from - to, p) then
		return from
	end
	return to
end

-- Same clamp as the server's DragonCore.clampAir: AirMargin everywhere plus AirBodyShare (the arena's
-- AirspaceZone BodyInset, 0 when missing) x half the body length on X / Z.
local function clampAirspace(model: Model, p: Vector3): Vector3
	local cf = model:GetAttribute("AirCFrame")
	local size = model:GetAttribute("AirSize")
	local margin = K.numberAttr(model, "AirMargin") or CFG.AirspaceMargin
	if typeof(cf) ~= "CFrame" or typeof(size) ~= "Vector3" then
		return p
	end
	local o = cf:PointToObjectSpace(p)
	local h = (size / 2 - Vector3.one * margin):Max(Vector3.zero)
	local dc = K.config()
	if dc and type(dc.airHalf) == "function" then
		local bodyLength = K.numberAttr(model, "BodyLength")
		local share = K.numberAttr(model, "AirBodyShare") or 0
		local ok, result = pcall(dc.airHalf, size, margin, if bodyLength then bodyLength / 2 else 10, share)
		if ok and typeof(result) == "Vector3" then
			h = result
		end
	end
	return cf:PointToWorldSpace(
		Vector3.new(math.clamp(o.X, -h.X, h.X), math.clamp(o.Y, -h.Y, h.Y), math.clamp(o.Z, -h.Z, h.Z))
	)
end

-- Aim: where the centre of the screen points (enemies included), excluding the dragon, me and fx.
local function aimPoint(model: Model): Vector3
	local camera = workspace.CurrentCamera
	if camera == nil then
		return model:GetPivot().Position + model:GetPivot().LookVector * 40
	end
	if aimParams == nil or os.clock() > aimClock then
		local p = RaycastParams.new()
		p.FilterType = Enum.RaycastFilterType.Exclude
		local list: { Instance } = { model, K.folder() }
		if player.Character then
			table.insert(list, player.Character)
		end
		p.FilterDescendantsInstances = list
		p.IgnoreWater = false
		aimParams = p
		aimClock = os.clock() + 1
	end
	local vp = camera.ViewportSize
	local ray = camera:ViewportPointToRay(vp.X / 2, vp.Y / 2)
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 400, aimParams)
	return if hit then hit.Position else ray.Origin + ray.Direction * 300
end

local function skillReason(model: Model, id: string): string?
	local blocked = model:GetAttribute("SkillsBlocked")
	if type(blocked) == "string" and blocked ~= "" then
		return blocked
	end
	if model:GetAttribute("Autopilot") == true then
		return "Landing"
	end
	local endsAt = K.numberAttr(model, "RideEndsAt")
	if endsAt and K.serverNow() >= endsAt then
		return "Ride over"
	end
	local left, _, spent = DragonRiderHud.cooldown(model, id)
	if spent then
		return "Used"
	end
	if left > 0.05 then
		return "Cooldown"
	end
	return nil
end

local function previewSkill(model: Model, id: string)
	local color = K.teamColor(model:GetAttribute("RiderTeam"))
	local pivot = model:GetPivot()
	local skill = K.skill(id)
	local aim = aimPoint(model)
	local origin = pivot.Position
	local flatTo = Vector3.new(aim.X - origin.X, 0, aim.Z - origin.Z)
	if id == "bomb" or id == "dive" then
		local range = K.num(skill, "range", 60)
		local target = if flatTo.Magnitude > range
			then origin + flatTo.Unit * range + Vector3.new(0, aim.Y - origin.Y, 0)
			else aim
		if id == "bomb" then
			DragonTelegraphs.preview(
				model,
				{ shape = "circle", center = target, radius = K.num(skill, "radius", 9) },
				0.7,
				color
			)
		else
			local floor = K.ground(origin, 80) or origin
			DragonTelegraphs.preview(
				model,
				{
					shape = "path",
					center = floor,
					to = target,
					width = K.num(skill, "pathWidth", 7),
					radius = K.num(skill, "radius", 10),
				},
				0.7,
				color
			)
		end
	elseif id == "burst" then
		local floor = K.ground(origin, 60) or origin
		DragonTelegraphs.preview(
			model,
			{
				shape = "fan",
				center = floor,
				dir = pivot.LookVector,
				radius = K.num(skill, "radius", 20),
				angle = K.num(skill, "angle", 120),
			},
			0.7,
			color
		)
	elseif id == "dash" then
		local floor = K.ground(origin, 60) or origin
		DragonTelegraphs.preview(
			model,
			{
				shape = "line",
				center = floor,
				to = floor + K.flat(pivot.LookVector) * K.num(skill, "distance", 26),
				width = 3,
			},
			0.6,
			color
		)
	elseif id == "breath" then
		DragonTelegraphs.preview(
			model,
			{
				shape = "cone",
				center = DragonVfx.mouthPoint(model),
				dir = (aim - origin),
				radius = K.num(skill, "range", 34),
				angle = K.num(skill, "angle", 44),
			},
			0.6,
			color
		)
	end
end

local function requestSkill(slot: string)
	local model = riding
	if model == nil or os.clock() < skillGuard then
		return
	end
	local id = DragonRiderHud.selected(slot)
	if skillReason(model, id) ~= nil then
		return
	end
	skillGuard = os.clock() + SKILL_GUARD
	local aim = aimPoint(model)
	if not K.finiteVector(aim) then
		return
	end
	Net.event("DragonAction"):FireServer("Skill", id, aim)
end

local function cycleSlot(slot: string, dir: number)
	DragonRiderHud.cycle(slot, dir)
	if riding then
		previewSkill(riding, DragonRiderHud.selected(slot))
	end
end

-- Ride step ---------------------------------------------------------------------------------------------

local function step(frameDt: number)
	local dt = math.min(frameDt, 1 / 20)
	local model = riding
	if model == nil then
		return
	end
	if model.Parent == nil or model:GetAttribute("RiderId") ~= player.UserId then
		exit("server")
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

	-- Look offsets (mouse, right-side drags, right stick); they ease back behind the dragon.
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
	if not looked then
		lookYaw *= math.exp(-dt * 1.2)
	end
	lookYaw = math.clamp(lookYaw, -2.6, 2.6)
	lookPitch = math.clamp(lookPitch, math.rad(-70), math.rad(25))

	local serverDriven = model:GetAttribute("Autopilot") == true or os.clock() < serverDrivenUntil
	if serverDriven then
		-- The server flies (landing autopilot, Dive Strike, Dash): follow it.
		local pivot = model:GetPivot()
		position = pivot.Position
		local look = pivot.LookVector
		yaw = math.atan2(-look.X, -look.Z)
		speed = if os.clock() < serverDrivenUntil then CFG.Speed else 0
		wasServerDriven = true
	else
		if wasServerDriven then
			wasServerDriven = false
			local pivot = model:GetPivot()
			position = pivot.Position
		end
		local stick = InputController.stickVector()
		local move = moveVector() + Vector3.new(stick.X, 0, stick.Y)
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
		local wantSpeed = throttle * CFG.Speed * (if throttle < 0 then 0.5 else 1)
		local delta = wantSpeed - speed
		speed += math.sign(delta) * math.min(math.abs(delta), CFG.Accel * dt)
		yaw -= steer * CFG.TurnRate * dt
		local up = (if keyAscend or held(touchAscend) then 1 else 0)
			- (if keyDescend or held(touchDescend) then 1 else 0)
		local forward = CFrame.Angles(0, yaw, 0).LookVector
		local wanted = forward * speed * dt + Vector3.new(0, up * CFG.VerticalSpeed * dt, 0)
		-- Wall-check sphere: the kit-fitted BodyRadius / BodyCenterY attributes, else the placeholder's.
		local bodyRadius = K.numberAttr(model, "BodyRadius") or CFG.BodyRadius
		local lift = Vector3.new(0, K.numberAttr(model, "BodyCenterY") or CFG.BodyHeight, 0)
		local swept = sweep(position + lift, wanted, p, bodyRadius) - lift
		if wanted.Magnitude > 0.01 and (swept - position).Magnitude < wanted.Magnitude * 0.9 then
			speed *= 0.4 -- hit a wall
		end
		position = clampAirspace(model, swept)
		local bank = -steer * math.clamp(math.abs(speed) / CFG.Speed, 0, 1) * 0.35
		local pitch = up * 0.18 - math.clamp(speed / CFG.Speed, -1, 1) * 0.06
		model:PivotTo(CFrame.new(position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, bank))
		sendClock -= dt
		if sendClock <= 0 then
			sendClock = SEND_INTERVAL
			Net.unreliable("DragonControl"):FireServer(position, yaw)
		end
	end

	-- Chase camera (shake is added on top by the shake step).
	local speedFraction = math.clamp(math.abs(speed) / CFG.Speed, 0, 1)
	-- Look from at least saddle height (the imported kits sit their saddle higher than the placeholder's).
	local seatPart = model:FindFirstChild("Seat")
	local eye = 6.5
	if seatPart and seatPart:IsA("BasePart") then
		eye = math.max(eye, model:GetPivot():PointToObjectSpace(seatPart.Position).Y)
	end
	local target = CFrame.new(position + Vector3.new(0, eye, 0))
		* CFrame.Angles(0, yaw + lookYaw, 0)
		* CFrame.Angles(lookPitch, 0, 0)
		* CFrame.new(0, 3, 22 + speedFraction * 4) -- the play-tested distance for both variants
	-- Light smoothing so server-driven dashes do not snap the view.
	lastCamera = if serverDriven then lastCamera:Lerp(target, 1 - math.exp(-dt * 14)) else target
	camera.CFrame = lastCamera
	camera.FieldOfView = 70 + speedFraction * 10 + (if os.clock() < serverDrivenUntil then 8 else 0)

	if InputController.droneFiring() then
		requestSkill("breath")
	end
	DragonRiderHud.update(model, rideTotal)
end

local function bindActions()
	local function bind(name: string, fn: (state: Enum.UserInputState, input: InputObject) -> (), ...: Enum.KeyCode)
		ContextActionService:BindActionAtPriority(
			name,
			function(_n: string, state: Enum.UserInputState, input: InputObject)
				fn(state, input)
				return Enum.ContextActionResult.Sink
			end,
			false,
			ACTION_PRIORITY,
			...
		)
	end
	local function onBegin(fn: () -> ()): (Enum.UserInputState, InputObject) -> ()
		return function(state: Enum.UserInputState, _input: InputObject)
			if state == Enum.UserInputState.Begin then
				fn()
			end
		end
	end
	-- High priority so Space never reaches the default jump (a seated jump would unseat the rider).
	bind("DragonAscend", function(state)
		keyAscend = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
	end, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	bind("DragonDescend", function(state)
		keyDescend = state == Enum.UserInputState.Begin or state == Enum.UserInputState.Change
	end, Enum.KeyCode.LeftControl, Enum.KeyCode.C, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonL2)
	bind(
		"DragonBreath",
		onBegin(function()
			requestSkill("breath")
		end),
		Enum.KeyCode.One,
		Enum.KeyCode.F,
		Enum.KeyCode.ButtonR2,
		Enum.KeyCode.ButtonR1
	)
	bind(
		"DragonMobility",
		onBegin(function()
			requestSkill("mobility")
		end),
		Enum.KeyCode.Two,
		Enum.KeyCode.ButtonX
	)
	bind(
		"DragonUtility",
		onBegin(function()
			requestSkill("utility")
		end),
		Enum.KeyCode.Three,
		Enum.KeyCode.ButtonY
	)
	bind(
		"DragonCycleMobility",
		onBegin(function()
			cycleSlot("mobility", 1)
		end),
		Enum.KeyCode.Q,
		Enum.KeyCode.DPadLeft
	)
	bind(
		"DragonCycleUtility",
		onBegin(function()
			cycleSlot("utility", 1)
		end),
		Enum.KeyCode.E,
		Enum.KeyCode.DPadRight
	)
	bind(
		"DragonDismount",
		onBegin(function()
			task.defer(exit, "dismount")
		end),
		Enum.KeyCode.X,
		Enum.KeyCode.ButtonB
	)
end

local function unbindActions()
	for _, name in ACTIONS do
		ContextActionService:UnbindAction(name)
	end
	keyAscend, keyDescend = false, false
	touchAscend, touchDescend = nil, nil
end

local function enter(model: Model)
	if riding ~= nil then
		return
	end
	local humanoid = humanoidOf()
	local camera = workspace.CurrentCamera
	if not (humanoid and humanoid.Health > 0 and camera) then
		return
	end
	riding = model
	saved = { cameraType = camera.CameraType, subject = camera.CameraSubject, fov = camera.FieldOfView }
	local pivot = model:GetPivot()
	position = pivot.Position
	local look = pivot.LookVector
	yaw = math.atan2(-look.X, -look.Z)
	speed = 0
	lookYaw = 0
	lookPitch = math.rad(-14)
	sendClock = 0
	skillGuard = 0
	serverDrivenUntil = 0
	wasServerDriven = false
	params = nil
	aimParams = nil
	lastCamera = camera.CFrame
	table.clear(lookTouches)
	pendingLook = Vector2.zero
	rideTotal = math.max(
		1,
		(K.numberAttr(model, "RideEndsAt") or (K.serverNow() + K.mountedValue("RideSeconds", 30))) - K.serverNow()
	)
	InputController.setMode("Bike")
	CameraController.setSuspended(true)
	humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
	bindActions()
	DragonRiderHud.resetSelection()
	DragonRiderHud.build(model, {
		skill = requestSkill,
		cycle = cycleSlot,
		dismount = function()
			exit("dismount")
		end,
		ascend = function(input: InputObject?)
			touchAscend = input
		end,
		descend = function(input: InputObject?)
			touchDescend = input
		end,
	}, topReserve())
	table.insert(
		connections,
		model:GetAttributeChangedSignal("CorrectSeq"):Connect(function()
			local corrected = model:GetAttribute("Correct")
			if typeof(corrected) == "Vector3" then
				position = corrected
				speed *= 0.5
			end
		end)
	)
	table.insert(
		connections,
		model:GetAttributeChangedSignal("RideEndsAt"):Connect(function()
			local endsAt = K.numberAttr(model, "RideEndsAt")
			if endsAt then
				rideTotal = math.max(rideTotal, endsAt - K.serverNow())
			end
		end)
	)
	table.insert(
		connections,
		humanoid.Died:Connect(function()
			exit("died")
		end)
	)
	RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 3, function(dt)
		guarded("ride step", step, dt)
	end)
end

local function restoreCamera(before: { cameraType: Enum.CameraType, subject: Instance?, fov: number }?)
	local camera = workspace.CurrentCamera
	local humanoid = humanoidOf()
	if camera then
		camera.CameraType = if before then before.cameraType else Enum.CameraType.Custom
		local subject = if before then before.subject else nil
		if subject and subject.Parent ~= nil then
			camera.CameraSubject = subject
		elseif humanoid then
			camera.CameraSubject = humanoid
		end
		camera.FieldOfView = if before then before.fov else Config.Blaster.DefaultFov
	end
end

exit = function(reason: string)
	local model = riding
	if model == nil then
		return
	end
	riding = nil
	leftModel = model
	RunService:UnbindFromRenderStep(RENDER_NAME)
	for _, connection in connections do
		connection:Disconnect()
	end
	table.clear(connections)
	table.clear(lookTouches)
	unbindActions()
	DragonRiderHud.destroy()
	DragonStatusHud.clearSight()
	if reason == "dismount" and model.Parent and model:GetAttribute("RiderId") == player.UserId then
		Net.event("DragonAction"):FireServer("Dismount")
	end
	local before = saved
	saved = nil
	restoreCamera(before)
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

function RoofGnawerController.isRiding(): boolean
	return riding ~= nil
end

-- Snatched camera ------------------------------------------------------------------------------------------

local snatchSaved: { cameraType: Enum.CameraType, subject: Instance?, fov: number }? = nil
local snatchYaw = 0

local function snatchStep(dt: number)
	local camera = workspace.CurrentCamera
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if camera == nil or not (root and root:IsA("BasePart")) then
		return
	end
	camera.CameraType = Enum.CameraType.Scriptable
	snatchYaw += dt * 0.6
	local focus = root.Position
	local offset = CFrame.Angles(0, snatchYaw, 0) * Vector3.new(0, 7, 16)
	local want = CFrame.lookAt(focus + offset, focus)
	camera.CFrame = camera.CFrame:Lerp(want, 1 - math.exp(-dt * 8))
end

local function setSnatchCamera(on: boolean)
	if on and snatchSaved == nil and riding == nil then
		local camera = workspace.CurrentCamera
		if camera == nil then
			return
		end
		snatchSaved = { cameraType = camera.CameraType, subject = camera.CameraSubject, fov = camera.FieldOfView }
		snatchYaw = 0
		CameraController.setSuspended(true)
		RunService:BindToRenderStep(SNATCH_RENDER, Enum.RenderPriority.Camera.Value + 3, function(dt)
			guarded("snatch camera", snatchStep, dt)
		end)
	elseif not on and snatchSaved ~= nil then
		RunService:UnbindFromRenderStep(SNATCH_RENDER)
		local before = snatchSaved
		snatchSaved = nil
		restoreCamera(before)
		if riding == nil then
			CameraController.setSuspended(false)
		end
	end
end

local function snatchedNow(): boolean
	local character = player.Character
	if character == nil then
		return false
	end
	local v = character:GetAttribute("DragonSnatched")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return v ~= nil and v ~= false and humanoid ~= nil and humanoid.Health > 0
end

-- Effects (DragonFx) -------------------------------------------------------------------------------------

local function isModel(v: any): boolean
	return typeof(v) == "Instance" and v:IsA("Model")
end

local function onMove(model: Model, moveId: string, info: any)
	if type(info) ~= "table" then
		return
	end
	local phase = info.phase
	if phase ~= "windup" and phase ~= "active" and phase ~= "recover" then
		return
	end
	local now = K.serverNow()
	local endsAt = if type(info.endsAt) == "number" and info.endsAt == info.endsAt then info.endsAt else now + 1
	local seconds = math.clamp(endsAt - now, 0, 10)
	DragonAnimator.setMove(model, moveId, phase, endsAt)
	if phase == "windup" then
		-- My dragon: the server ignores flight input from the request until a Dive Strike / Dash ends,
		-- so hold position through the windup instead of predicting movement it will throw away.
		if model == riding and (moveId == "dive" or moveId == "dash") then
			serverDrivenUntil = os.clock() + seconds + K.num(K.skill(moveId), "active", 0.5) + 0.15
		end
		if moveId == "breath" or moveId == "bomb" or moveId == "spit" then
			DragonVfx.charge(model, seconds, if moveId == "breath" then K.FLAME_CORE else K.FLAME, "mouth")
		elseif moveId == "dive" or moveId == "pounce" or moveId == "snatch" then
			K.playSound("Screech", model:GetPivot().Position, 0.7, 1.1)
		end
	elseif phase == "active" then
		if moveId == "dive" or moveId == "snatch" then
			DragonVfx.dive(model, seconds)
		elseif moveId == "burst" then
			DragonVfx.burst(model, K.num(K.skill("burst"), "radius", 20))
		elseif moveId == "shove" then
			DragonVfx.burst(model, K.num(K.move("shove"), "radius", 14))
		elseif moveId == "tail" then
			K.playSound("Wingbeat", model:GetPivot().Position, 1.4, 0.7)
		end
		-- My dragon: the server moves it during Dive Strike / Dash.
		if model == riding and (moveId == "dive" or moveId == "dash") then
			serverDrivenUntil = os.clock() + seconds + 0.15
		end
	end
end

local function onFx(kind: any, model: any, a: any, b: any)
	if type(kind) ~= "string" then
		return
	end
	local m: Model? = if isModel(model) then model :: Model else nil
	if kind == "Telegraph" then
		DragonTelegraphs.show(m, a)
	elseif kind == "TelegraphClear" then
		DragonTelegraphs.clear(a)
		DragonVfx.endBurn(a) -- burning patches end early through the same id
	elseif kind == "Impact" and K.finiteVector(a) then
		local color = if m then K.variantColor(m, "telegraphColor", K.FLAME) else K.FLAME
		DragonVfx.impact(a, if type(b) == "number" then b else 8, color)
	elseif kind == "Projectile" then
		DragonVfx.projectile(a)
	elseif kind == "Burn" then
		DragonVfx.burn(a)
	elseif kind == "Scanned" then
		if type(a) == "number" then
			DragonStatusHud.setScanned(a)
		end
	elseif m == nil then
		return
	elseif kind == "Move" and type(a) == "string" then
		onMove(m, a, b)
	elseif kind == "Breath" then
		if a == "start" then
			DragonVfx.breathStart(m, b)
		elseif a == "stop" then
			DragonVfx.breathStop(m)
		end
	elseif kind == "Dash" and type(a) == "table" then
		DragonVfx.dash(m, a.from, a.to)
	elseif kind == "Expose" and type(a) == "number" then
		DragonVfx.expose(m, a)
	elseif kind == "Roar" or kind == "Screech" then
		DragonVfx.roar(m)
		DragonAnimator.roar(m)
	elseif kind == "SightScan" then
		if m:GetAttribute("RiderId") == player.UserId then
			DragonStatusHud.sightScan(a)
		end
	elseif kind == "Snatch" then
		DragonVfx.snatch(m, a, b)
	elseif kind == "FlameWindup" then -- legacy server
		DragonVfx.charge(m, if type(a) == "number" then a else 0.6, K.FLAME, "mouth")
	elseif kind == "FlameBurst" and K.finiteVector(a) and K.finiteVector(b) then -- legacy server
		DragonVfx.breathStart(m, { origin = a, dir = b, range = CFG.FlameRange, angle = CFG.FlameConeDegrees * 2 })
		task.delay(0.6, function()
			DragonVfx.breathStop(m)
		end)
	end
end

-- Lifecycle -----------------------------------------------------------------------------------------------

local function resetAll()
	exit("server")
	setSnatchCamera(false)
	DragonTelegraphs.clearAll()
	DragonVfx.clearAll()
	DragonStatusHud.clearSight()
end

local claimClock = 0

local function frame(dt: number)
	guarded("animator", DragonAnimator.step, dt)
	guarded("telegraphs", DragonTelegraphs.step, dt)
	guarded("vfx", DragonVfx.step, dt)
	claimClock -= dt
	local refresh = claimClock <= 0
	if refresh then
		claimClock = 0.2
	end
	local models: { Model } = {}
	for model, d in dragons do
		if model.Parent == nil then
			removeDragon(model)
			continue
		end
		table.insert(models, model)
		if refresh then
			guarded("claim", updateClaim, d)
			local mine = model:GetAttribute("RiderId") == player.UserId
			if leftModel == model and not mine then
				leftModel = nil
			end
			if riding == nil and mine and leftModel ~= model then
				setSnatchCamera(false)
				enter(model)
			end
		end
	end
	if refresh then
		setSnatchCamera(snatchedNow())
	end
	local danger, left, name = false, 0, nil
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if riding == nil and root and root:IsA("BasePart") then
		danger, left, name = DragonTelegraphs.dangerAt(root.Position, K.myTeam())
	end
	guarded("status hud", DragonStatusHud.step, {
		models = models,
		topReserve = topReserve(),
		danger = danger,
		dangerLeft = left,
		dangerName = name,
		riding = riding ~= nil,
	})
end

local function shakeStep(dt: number)
	local offset = K.shakeOffset(dt)
	if offset == CFrame.identity then
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local mode = CameraController.getMode()
	if riding ~= nil or snatchSaved ~= nil or mode == "Match" then
		camera.CFrame = camera.CFrame * offset
	end
end

function RoofGnawerController.init()
	Net.event("DragonFx").OnClientEvent:Connect(function(kind, model, a, b)
		guarded("fx " .. tostring(kind), onFx, kind, model, a, b)
	end)
end

function RoofGnawerController.start()
	for _, tag in K.TAGS do
		for _, model in CollectionService:GetTagged(tag) do
			addDragon(model)
		end
		CollectionService:GetInstanceAddedSignal(tag):Connect(addDragon)
		CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance: Instance)
			if instance:IsA("Model") then
				removeDragon(instance)
			end
		end)
	end
	RunService.RenderStepped:Connect(frame)
	RunService:BindToRenderStep(SHAKE_RENDER, Enum.RenderPriority.Camera.Value + 4, function(dt)
		guarded("shake", shakeStep, dt)
	end)
	player.CharacterRemoving:Connect(function()
		exit("died")
		setSnatchCamera(false)
	end)
	task.spawn(function()
		local ok = pcall(function()
			State.changed("Phase", function(phase)
				if phase == "PostMatch" or phase == "Waiting" or phase == "PreMatch" then
					resetAll()
				end
			end)
			State.changed("ArenaId", function()
				resetAll()
			end)
		end)
		if not ok then
			warn("[DragonV2] could not watch match state for cleanup")
		end
	end)
	UserInputService.TouchStarted:Connect(function(input, processed)
		local camera = workspace.CurrentCamera
		if riding and not processed and camera and input.Position.X > camera.ViewportSize.X * 0.38 then
			lookTouches[input] = true
		end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		if riding and lookTouches[input] then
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

return RoofGnawerController
