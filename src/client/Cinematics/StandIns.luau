--!strict
-- Client-only "players" for the unlock cinematics: the figures Cairn bites and tosses and Aerie carries off.
--
-- look "player" copies the local player's appearance (their applied HumanoidDescription, or the one from their
-- user id) through Players:CreateHumanoidModelFromDescriptionAsync; if that fails or takes longer than
-- TUNING.PlayerTimeout seconds it falls back to "dummy", a grey blocky R15-like figure with no logos. The player
-- look is fetched once and cloned for later stand-ins (StandIns.preload() starts the fetch early).
--
-- Every motion is scripted: the root part is anchored, limbs hang on Motor6D joints posed through C0, and a
-- RunService loop moves everything. Nothing is simulated, so a toss lands the same way on every phone.
-- Nothing here touches server state, fires a remote or counts toward kills, stats or rewards: a "defeat" is a
-- knockOut() that lies flat and fades.
--
-- Frames: `at` and the ground frame are the point between the feet, facing LookVector. Attaching pins the
-- figure's shoulders (the grab point) under the given CFrame, so it hangs below talons.
--
-- API:
--   StandIns.spawn(parent, at, look) -> StandIn   ("player" may yield up to TUNING.PlayerTimeout seconds)
--   StandIns.preload() starts fetching the player look without waiting ; StandIns.Gravity (studs/s^2)
--   standIn.model, standIn.look ("player" | "dummy", what is shown), standIn.height (studs)
--   standIn:hit(dir, strength)        flinch, and slide `strength` studs along dir (0 = flinch in place)
--   standIn:launch(velocity, spin, floorY?)   ballistic flight (spin in rad/s about world axes) until it lands:
--                                     on floorY when given (only there, e.g. the lava surface), otherwise on any
--                                     queryable part below it or the floor it left from
--   standIn:stop()                    halts any flight / slide / carry and holds where it is
--   standIn:attach(getCFrame)         shoulders follow getCFrame() every frame (carried in talons)
--   standIn:detach()                  lets go: falls from there, keeping the carry's momentum
--   standIn:knockOut()                falls flat (on landing, if airborne), fades out ~1 s later; no damage anywhere
--   standIn:center() -> Vector3 ; standIn:predict(seconds) -> Vector3 (where a flight will be)
--   standIn:isAirborne() -> boolean ; standIn:onLanded(callback?) called with the landing point
--   standIn:destroy() (safe twice)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CinematicConfig = require(ReplicatedStorage.CrosswireShared.CinematicConfig)

-- Tuning lives in CinematicConfig.StandIn.
local TUNING = CinematicConfig.StandIn -- tuning lives in src/shared/CinematicConfig.luau

-- The dummy, an R15-like block figure: size and centre (feet at y = 0), colour key.
type PartSpec = { name: string, size: Vector3, at: Vector3, tone: string }
local DUMMY_PARTS: { PartSpec } = {
	{ name = "HumanoidRootPart", size = Vector3.new(2, 2, 1), at = Vector3.new(0, 3.0, 0), tone = "Torso" },
	{ name = "LowerTorso", size = Vector3.new(1.9, 0.45, 1), at = Vector3.new(0, 2.625, 0), tone = "Torso" },
	{ name = "UpperTorso", size = Vector3.new(2, 1.45, 1), at = Vector3.new(0, 3.575, 0), tone = "Torso" },
	{ name = "Head", size = Vector3.new(1.15, 1.15, 1.15), at = Vector3.new(0, 4.925, 0), tone = "Head" },
	{ name = "LeftUpperArm", size = Vector3.new(0.85, 1.1, 0.85), at = Vector3.new(-1.45, 3.7, 0), tone = "Limb" },
	{ name = "LeftLowerArm", size = Vector3.new(0.8, 1, 0.8), at = Vector3.new(-1.45, 2.65, 0), tone = "Limb" },
	{ name = "LeftHand", size = Vector3.new(0.75, 0.35, 0.75), at = Vector3.new(-1.45, 1.975, 0), tone = "End" },
	{ name = "RightUpperArm", size = Vector3.new(0.85, 1.1, 0.85), at = Vector3.new(1.45, 3.7, 0), tone = "Limb" },
	{ name = "RightLowerArm", size = Vector3.new(0.8, 1, 0.8), at = Vector3.new(1.45, 2.65, 0), tone = "Limb" },
	{ name = "RightHand", size = Vector3.new(0.75, 0.35, 0.75), at = Vector3.new(1.45, 1.975, 0), tone = "End" },
	{ name = "LeftUpperLeg", size = Vector3.new(0.9, 1.05, 0.9), at = Vector3.new(-0.5, 1.875, 0), tone = "Limb" },
	{ name = "LeftLowerLeg", size = Vector3.new(0.8, 1.05, 0.8), at = Vector3.new(-0.5, 0.825, 0), tone = "Limb" },
	{ name = "LeftFoot", size = Vector3.new(0.85, 0.3, 1), at = Vector3.new(-0.5, 0.15, -0.08), tone = "End" },
	{ name = "RightUpperLeg", size = Vector3.new(0.9, 1.05, 0.9), at = Vector3.new(0.5, 1.875, 0), tone = "Limb" },
	{ name = "RightLowerLeg", size = Vector3.new(0.8, 1.05, 0.8), at = Vector3.new(0.5, 0.825, 0), tone = "Limb" },
	{ name = "RightFoot", size = Vector3.new(0.85, 0.3, 1), at = Vector3.new(0.5, 0.15, -0.08), tone = "End" },
}
-- R15 joint names, so the player look and the dummy pose the same way.
type JointSpec = { name: string, part0: string, part1: string, at: Vector3 }
local DUMMY_JOINTS: { JointSpec } = {
	{ name = "Root", part0 = "HumanoidRootPart", part1 = "LowerTorso", at = Vector3.new(0, 2.625, 0) },
	{ name = "Waist", part0 = "LowerTorso", part1 = "UpperTorso", at = Vector3.new(0, 2.85, 0) },
	{ name = "Neck", part0 = "UpperTorso", part1 = "Head", at = Vector3.new(0, 4.3, 0) },
	{ name = "LeftShoulder", part0 = "UpperTorso", part1 = "LeftUpperArm", at = Vector3.new(-1.45, 4.15, 0) },
	{ name = "LeftElbow", part0 = "LeftUpperArm", part1 = "LeftLowerArm", at = Vector3.new(-1.45, 3.15, 0) },
	{ name = "LeftWrist", part0 = "LeftLowerArm", part1 = "LeftHand", at = Vector3.new(-1.45, 2.15, 0) },
	{ name = "RightShoulder", part0 = "UpperTorso", part1 = "RightUpperArm", at = Vector3.new(1.45, 4.15, 0) },
	{ name = "RightElbow", part0 = "RightUpperArm", part1 = "RightLowerArm", at = Vector3.new(1.45, 3.15, 0) },
	{ name = "RightWrist", part0 = "RightLowerArm", part1 = "RightHand", at = Vector3.new(1.45, 2.15, 0) },
	{ name = "LeftHip", part0 = "LowerTorso", part1 = "LeftUpperLeg", at = Vector3.new(-0.5, 2.4, 0) },
	{ name = "LeftKnee", part0 = "LeftUpperLeg", part1 = "LeftLowerLeg", at = Vector3.new(-0.5, 1.35, 0) },
	{ name = "LeftAnkle", part0 = "LeftLowerLeg", part1 = "LeftFoot", at = Vector3.new(-0.5, 0.3, 0) },
	{ name = "RightHip", part0 = "LowerTorso", part1 = "RightUpperLeg", at = Vector3.new(0.5, 2.4, 0) },
	{ name = "RightKnee", part0 = "RightUpperLeg", part1 = "RightLowerLeg", at = Vector3.new(0.5, 1.35, 0) },
	{ name = "RightAnkle", part0 = "RightLowerLeg", part1 = "RightFoot", at = Vector3.new(0.5, 0.3, 0) },
}
local POSED_JOINTS = {
	"Waist",
	"Neck",
	"LeftShoulder",
	"LeftElbow",
	"RightShoulder",
	"RightElbow",
	"LeftHip",
	"LeftKnee",
	"RightHip",
	"RightKnee",
}

-- Limb poses: joint -> (x, y, z) radians applied on top of the joint's rest C0. Arms hang along -Y, so a positive
-- shoulder X swings the arm forward and up; a negative knee X bends the shin back.
local POSES: { [string]: { [string]: Vector3 } } = {
	stand = { LeftShoulder = Vector3.new(0, 0, -0.06), RightShoulder = Vector3.new(0, 0, 0.06) },
	flinch = {
		Waist = Vector3.new(0.15, 0, 0),
		Neck = Vector3.new(0.3, 0, 0),
		LeftShoulder = Vector3.new(1.5, 0, -0.35),
		RightShoulder = Vector3.new(1.5, 0, 0.35),
		LeftElbow = Vector3.new(1.1, 0, 0),
		RightElbow = Vector3.new(1.1, 0, 0),
		LeftKnee = Vector3.new(-0.25, 0, 0),
		RightKnee = Vector3.new(-0.25, 0, 0),
	},
	flail = {
		Neck = Vector3.new(0.25, 0, 0),
		LeftShoulder = Vector3.new(2.2, 0, -0.6),
		RightShoulder = Vector3.new(2.2, 0, 0.6),
		LeftElbow = Vector3.new(0.5, 0, 0),
		RightElbow = Vector3.new(0.5, 0, 0),
		LeftHip = Vector3.new(0, 0, -0.15),
		RightHip = Vector3.new(0, 0, 0.15),
		LeftKnee = Vector3.new(-0.8, 0, 0),
		RightKnee = Vector3.new(-0.8, 0, 0),
	},
	dangle = {
		Neck = Vector3.new(-0.2, 0, 0),
		LeftShoulder = Vector3.new(2.7, 0, -0.35),
		RightShoulder = Vector3.new(2.7, 0, 0.35),
		LeftElbow = Vector3.new(0.4, 0, 0),
		RightElbow = Vector3.new(0.4, 0, 0),
		LeftKnee = Vector3.new(-0.35, 0, 0),
		RightKnee = Vector3.new(-0.35, 0, 0),
	},
	limp = {
		Neck = Vector3.new(0.25, 0.35, 0),
		LeftShoulder = Vector3.new(0.2, 0, -1.25),
		RightShoulder = Vector3.new(0.2, 0, 1.25),
		LeftElbow = Vector3.new(0.3, 0, 0),
		RightElbow = Vector3.new(0.3, 0, 0),
		LeftHip = Vector3.new(0, 0, -0.2),
		RightHip = Vector3.new(0, 0, 0.2),
	},
}

export type StandIn = {
	model: Model,
	look: string,
	height: number,
	hit: (self: StandIn, dir: Vector3, strength: number) -> (),
	launch: (self: StandIn, velocity: Vector3, spin: Vector3, floorY: number?) -> (),
	stop: (self: StandIn) -> (),
	attach: (self: StandIn, getCFrame: () -> CFrame) -> (),
	detach: (self: StandIn) -> (),
	knockOut: (self: StandIn) -> (),
	destroy: (self: StandIn) -> (),
	center: (self: StandIn) -> Vector3,
	predict: (self: StandIn, seconds: number) -> Vector3,
	isAirborne: (self: StandIn) -> boolean,
	onLanded: (self: StandIn, callback: ((at: Vector3) -> ())?) -> (),
}

type Flight = {
	start: number,
	p0: Vector3,
	v0: Vector3,
	spin: Vector3,
	r0: CFrame,
	floor: number?,
	explicit: boolean, -- floor came from the director: land there only (no ray), e.g. the lava surface
	last: Vector3,
}
type Slide = { start: number, from: CFrame, to: CFrame, axis: Vector3, lean: number }
type Carry = { get: () -> CFrame, last: Vector3?, velocity: Vector3, yaw: Vector3 }
type Fall = { start: number, feet: CFrame, axis: Vector3 }

local StandIns = {}
StandIns.Tuning = TUNING
StandIns.Gravity = TUNING.Gravity

local TAU = 2 * math.pi
local HALF_PI = math.pi / 2

local logged: { [string]: boolean } = {}
local function logOnce(key: string, message: string)
	if logged[key] then
		return
	end
	logged[key] = true
	warn("[StandIns] " .. message)
end

local function finite(x: number): boolean
	return x == x and x > -math.huge and x < math.huge
end

local function finiteVector(v: Vector3): boolean
	return finite(v.X) and finite(v.Y) and finite(v.Z)
end

local function cleanVector(v: any, limit: number): Vector3
	if typeof(v) ~= "Vector3" or not finiteVector(v) then
		return Vector3.zero
	end
	local value: Vector3 = v
	if value.Magnitude > limit then
		return value.Unit * limit
	end
	return value
end

local function ss(x: number): number
	x = math.clamp(x, 0, 1)
	return x * x * (3 - 2 * x)
end

local function rotationOf(cf: CFrame): CFrame
	return cf - cf.Position
end

-- A yaw-only frame at `at`, facing `look` flattened (keeps `fallback` when look is vertical).
local function yawFrame(at: Vector3, look: Vector3, fallback: Vector3): CFrame
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 1e-3 then
		flat = Vector3.new(fallback.X, 0, fallback.Z)
	end
	if flat.Magnitude < 1e-3 then
		flat = Vector3.new(0, 0, -1)
	end
	return CFrame.lookAt(at, at + flat.Unit)
end

----------------------------------------------------------------------------------------------------
-- Models

local function setupPart(part: BasePart)
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Massless = true
	part.Anchored = false
end

local function buildDummy(): Model
	local model = Instance.new("Model")
	model.Name = "DummyStandIn"
	local parts: { [string]: Part } = {}
	for _, spec in DUMMY_PARTS do
		local part = Instance.new("Part")
		part.Name = spec.name
		part.Size = spec.size
		part.CFrame = CFrame.new(spec.at)
		part.Color = TUNING.Colors[spec.tone]
		part.Material = Enum.Material.SmoothPlastic
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		part.CastShadow = true
		setupPart(part)
		parts[spec.name] = part
	end
	for _, spec in DUMMY_JOINTS do
		local part0, part1 = parts[spec.part0], parts[spec.part1]
		local joint = Instance.new("Motor6D")
		joint.Name = spec.name
		joint.Part0 = part0
		joint.Part1 = part1
		joint.C0 = part0.CFrame:ToObjectSpace(CFrame.new(spec.at))
		joint.C1 = part1.CFrame:ToObjectSpace(CFrame.new(spec.at))
		joint.Parent = part1
	end
	for _, spec in DUMMY_PARTS do
		parts[spec.name].Parent = model
	end
	local root = parts.HumanoidRootPart
	root.Transparency = 1
	root.CastShadow = false
	root.Anchored = true
	model.PrimaryPart = root
	return model
end

-- Strips a character model down to a posable, non-physical, non-interactive figure.
local function sanitize(model: Model): boolean
	for _, item in model:GetDescendants() do
		if
			item:IsA("LuaSourceContainer")
			or item:IsA("ForceField")
			or item:IsA("Tool")
			or item:IsA("Sound")
			or item:IsA("BillboardGui")
			or item:IsA("ProximityPrompt")
		then
			item:Destroy()
		elseif item:IsA("BasePart") then
			setupPart(item)
		end
	end
	local root = model:FindFirstChild("HumanoidRootPart")
	if not root or not root:IsA("BasePart") then
		return false
	end
	root.Anchored = true
	root.Transparency = 1
	model.PrimaryPart = root
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		pcall(function()
			humanoid.EvaluateStateMachine = false
			humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
			humanoid.BreakJointsOnDeath = false
			humanoid.RequiresNeck = false
		end)
	end
	return true
end

local function buildPlayerTemplate(): Model?
	local player = Players.LocalPlayer
	if not player then
		return nil
	end
	local description: HumanoidDescription? = nil
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid then
		local ok, result = pcall(humanoid.GetAppliedDescription, humanoid)
		if ok and typeof(result) == "Instance" then
			description = result
		end
	end
	if not description and player.UserId > 0 then
		local ok, result = pcall(function()
			return Players:GetHumanoidDescriptionFromUserIdAsync(player.UserId)
		end)
		if ok and typeof(result) == "Instance" then
			description = result
		end
	end
	if not description then
		return nil
	end
	local source: HumanoidDescription = description
	local ok, made = pcall(function()
		return Players:CreateHumanoidModelFromDescriptionAsync(source, Enum.HumanoidRigType.R15)
	end)
	source:Destroy()
	if not ok or typeof(made) ~= "Instance" or not made:IsA("Model") then
		logOnce("player-build", "player look unavailable: " .. tostring(made))
		return nil
	end
	local model: Model = made
	if not sanitize(model) then
		model:Destroy()
		return nil
	end
	model.Name = "PlayerStandIn"
	model.Archivable = true
	return model
end

local template: Model? = nil
local templateAt = -math.huge
local fetching = false
local failedAt = -math.huge

local function startFetch()
	if fetching or os.clock() - failedAt < TUNING.PlayerRetrySeconds then
		return
	end
	if template and os.clock() - templateAt < TUNING.PlayerCacheSeconds then
		return
	end
	fetching = true
	task.spawn(function()
		local ok, made = pcall(buildPlayerTemplate)
		if ok and made then
			local old = template
			template = made
			templateAt = os.clock()
			if old then
				old:Destroy()
			end
		else
			failedAt = os.clock()
			if not ok then
				logOnce("player-fetch", "player look failed: " .. tostring(made))
			end
		end
		fetching = false
	end)
end

-- The player look, waiting at most TUNING.PlayerTimeout seconds. A fetch that finishes later is kept for the
-- next stand-in. An older look is used at once while a refresh runs in the background.
local function playerModel(): Model?
	startFetch()
	local deadline = os.clock() + TUNING.PlayerTimeout
	while fetching and template == nil and os.clock() < deadline do
		task.wait()
	end
	local current = template
	if not current then
		return nil
	end
	local ok, copy = pcall(function()
		return current:Clone()
	end)
	return if ok and copy then copy else nil
end

function StandIns.preload()
	startFetch()
end

----------------------------------------------------------------------------------------------------
-- Shared update loop and the landing ray filter.

local live: { [StandIn]: (now: number, dt: number) -> () } = {}
local loop: RBXScriptConnection? = nil
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = false

local function refreshFilter()
	local list: { Instance } = {}
	for standIn in live do
		table.insert(list, standIn.model)
	end
	rayParams.FilterDescendantsInstances = list
end

local function ensureLoop()
	if loop then
		return
	end
	loop = RunService.Heartbeat:Connect(function(dt: number)
		local now = os.clock()
		local list: { StandIn } = {}
		for standIn in live do
			table.insert(list, standIn)
		end
		for _, standIn in list do
			local step = live[standIn]
			if step then
				local ok, err = pcall(step, now, dt)
				if not ok then
					logOnce("step", "update failed: " .. tostring(err))
				end
			end
		end
	end)
end

local function stopLoopIfIdle()
	if next(live) == nil and loop then
		loop:Disconnect()
		loop = nil
	end
end

----------------------------------------------------------------------------------------------------

function StandIns.spawn(parent: Instance, at: CFrame, look: string): StandIn
	local feet = if typeof(at) == "CFrame" and finiteVector(at.Position) and finiteVector(at.LookVector)
		then at
		else CFrame.new(CinematicConfig.Stage.Origin)

	local model: Model? = nil
	local shown = "dummy"
	if look == "player" then
		model = playerModel()
		if model then
			shown = "player"
		else
			logOnce("player-dummy", "showing the dummy instead of the player look")
		end
	end
	local figure: Model = model or buildDummy()
	figure:SetAttribute("CinematicStandIn", true)
	local hrp = figure.PrimaryPart :: BasePart

	-- Measure at identity: the feet, the waist (body centre) and the shoulders (grab point) above the ground.
	figure:PivotTo(CFrame.identity)
	local box, size = figure:GetBoundingBox()
	local bottom = box.Position.Y - size.Y / 2
	local height = size.Y
	local hrpH = -bottom
	local centreH = height * TUNING.CentreShare
	local shoulderH = height * TUNING.ShoulderShare
	local upper = figure:FindFirstChild("UpperTorso")
	if upper and upper:IsA("BasePart") then
		centreH = upper.CFrame.Position.Y - upper.Size.Y / 2 - bottom
		shoulderH = upper.CFrame.Position.Y + upper.Size.Y / 2 - bottom
	end
	local hrpFromCentre = CFrame.new(0, hrpH - centreH, 0)
	local hangFromGrab = CFrame.new(0, -(shoulderH - centreH), 0)

	local motors: { [string]: Motor6D } = {}
	local restC0: { [string]: CFrame } = {}
	local current: { [string]: CFrame } = {}
	local visuals: { Instance } = {}
	for _, item in figure:GetDescendants() do
		if item:IsA("Motor6D") then
			motors[item.Name] = item
			restC0[item.Name] = item.C0
			current[item.Name] = CFrame.identity
		elseif (item:IsA("BasePart") and item ~= hrp) or item:IsA("Decal") then
			table.insert(visuals, item)
		end
	end

	local dead = false
	local inGame = false
	local mode = "stand" -- stand | hit | flight | carried | stopped | falling | down | gone
	local body = feet * CFrame.new(0, centreH, 0)
	local slide: Slide? = nil
	local flight: Flight? = nil
	local carry: Carry? = nil
	local fall: Fall? = nil
	local lying = body
	local lyingSince = 0
	local fadeStart: number? = nil
	local knocked = false
	local flinchUntil = -math.huge
	local lastHit: Vector3? = nil
	local landedCallback: ((at: Vector3) -> ())? = nil

	local function setFade(alpha: number)
		for _, item in visuals do
			if item:IsA("BasePart") then
				item.LocalTransparencyModifier = alpha
			elseif item:IsA("Decal") then
				item.LocalTransparencyModifier = alpha
			end
		end
	end

	local function place()
		hrp.CFrame = body * hrpFromCentre
	end

	local function poseLimbs(name: string, now: number, dt: number)
		local targets = POSES[name] or POSES.stand
		local k = 1 - math.exp(-dt * TUNING.PoseResponse)
		for _, joint in POSED_JOINTS do
			local motor = motors[joint]
			if motor then
				local angles = targets[joint] or Vector3.zero
				if name == "flail" then
					local w = now * TUNING.FlailRate
					if joint == "LeftShoulder" then
						angles += Vector3.new(TUNING.FlailArms * math.sin(w), 0, 0)
					elseif joint == "RightShoulder" then
						angles += Vector3.new(TUNING.FlailArms * math.sin(w + math.pi), 0, 0)
					elseif joint == "LeftHip" then
						angles += Vector3.new(TUNING.FlailLegs * math.sin(w), 0, 0)
					elseif joint == "RightHip" then
						angles += Vector3.new(TUNING.FlailLegs * math.sin(w + math.pi), 0, 0)
					end
				elseif name == "dangle" then
					local w = now * TUNING.DangleRate
					if joint == "LeftHip" then
						angles += Vector3.new(TUNING.DangleLegs * math.sin(w), 0, 0)
					elseif joint == "RightHip" then
						angles += Vector3.new(TUNING.DangleLegs * math.sin(w + math.pi), 0, 0)
					end
				end
				local target = CFrame.Angles(angles.X, angles.Y, angles.Z)
				local now0 = current[joint] or CFrame.identity
				local nextPose = now0:Lerp(target, k)
				current[joint] = nextPose
				motor.C0 = restC0[joint] * nextPose
			end
		end
	end

	local standIn: StandIn

	local function startKnockOut(now: number)
		knocked = true
		if mode == "down" then
			fadeStart = fadeStart or (now + TUNING.KnockOutHoldSeconds)
			return
		end
		-- Fall away from the last hit, or backward.
		local away = Vector3.new(0, 0, 1)
		local hitDir = lastHit
		if hitDir then
			local localDir = feet:VectorToObjectSpace(hitDir)
			local flat = Vector3.new(localDir.X, 0, localDir.Z)
			if flat.Magnitude > 1e-3 then
				away = flat.Unit
			end
		end
		fall = { start = now, feet = feet, axis = Vector3.yAxis:Cross(away).Unit }
		mode = "falling"
	end

	local function land(at: Vector3, rotation: CFrame, groundY: number, spin: Vector3, now: number)
		local ground = Vector3.new(at.X, groundY, at.Z)
		local upright = rotation.UpVector.Y >= TUNING.LandUprightDot and spin.Magnitude < TUNING.LandUprightSpin
		flight = nil
		if upright then
			feet = yawFrame(ground, rotation.LookVector, feet.LookVector)
			body = feet * CFrame.new(0, centreH, 0)
			mode = "stand"
		else
			-- Lands sprawled on its back, head along the way it was flying.
			local frame = yawFrame(ground, rotation.UpVector, rotation.LookVector)
			feet = frame
			lying = frame * CFrame.new(0, TUNING.LieHeight, 0) * CFrame.Angles(HALF_PI, 0, 0)
			lyingSince = now
			body = lying
			mode = "down"
		end
		local callback = landedCallback
		if callback then
			task.spawn(callback, ground)
		end
		if knocked then
			startKnockOut(now)
		end
	end

	local function step(now: number, dt: number)
		if dead then
			return
		end
		if figure:IsDescendantOf(game) then
			inGame = true
		elseif inGame or figure.Parent == nil then
			standIn:destroy()
			return
		end
		if mode == "gone" then
			return
		end
		local limbs = "stand"
		if mode == "stand" then
			local breath = TUNING.BreathPitch * math.sin(now * TUNING.BreathRate * TAU)
			body = feet * CFrame.new(0, centreH, 0) * CFrame.Angles(breath, 0, 0)
		elseif mode == "hit" then
			local s = slide :: Slide
			local a = now - s.start
			local x = math.clamp(a / TUNING.HitSlideSeconds, 0, 1)
			local eased = 1 - (1 - x) * (1 - x)
			feet = s.from:Lerp(s.to, eased)
			local lean = s.lean
				* ss(a / TUNING.HitLeanRise)
				* (1 - ss((a - TUNING.HitSlideSeconds) / TUNING.HitRecoverSeconds))
			local p = feet.Position
			body = CFrame.new(p) * CFrame.fromAxisAngle(s.axis, lean) * CFrame.new(-p) * feet * CFrame.new(0, centreH, 0)
			limbs = if a < TUNING.HitSlideSeconds + TUNING.HitRecoverSeconds / 2 then "flinch" else "stand"
			if a >= TUNING.HitSlideSeconds + TUNING.HitRecoverSeconds then
				feet = s.to
				slide = nil
				mode = "stand"
			end
		elseif mode == "flight" then
			local f = flight :: Flight
			local tau = now - f.start
			local g = TUNING.Gravity
			local pos = f.p0 + f.v0 * tau + Vector3.new(0, -0.5 * g * tau * tau, 0)
			local spinRate = f.spin.Magnitude
			local rotation = if spinRate > 1e-3 then CFrame.fromAxisAngle(f.spin.Unit, spinRate * tau) * f.r0 else f.r0
			limbs = "flail"
			if f.v0.Y - g * tau < 0 then
				local groundY: number? = nil
				local floor = f.floor
				if floor and pos.Y - TUNING.LieHeight <= floor then
					groundY = floor
				elseif not f.explicit then
					-- No height from the director: land on whatever queryable part is below.
					local to = pos - Vector3.new(0, TUNING.LieHeight, 0)
					local delta = to - f.last
					if delta.Magnitude > 1e-4 then
						local result = workspace:Raycast(f.last, delta, rayParams)
						if result then
							groundY = result.Position.Y
						end
					end
				end
				if groundY then
					land(pos, rotation, groundY, f.spin, now)
					poseLimbs(if mode == "down" then "limp" else "stand", now, dt)
					place()
					return
				end
			end
			f.last = pos
			body = CFrame.new(pos) * rotation
			if tau > TUNING.FlightMaxSeconds then
				flight = nil
				mode = "stopped"
			end
		elseif mode == "carried" then
			local c = carry :: Carry
			local okGet, cf = pcall(c.get)
			if not okGet or typeof(cf) ~= "CFrame" or not finiteVector(cf.Position) then
				standIn:detach()
				return
			end
			local grab = cf.Position
			local last = c.last
			if last and dt > 0 then
				local velocity = (grab - last) / dt
				if finiteVector(velocity) then
					c.velocity = c.velocity:Lerp(velocity, 1 - math.exp(-dt * TUNING.VelocitySmoothing))
				end
			end
			c.last = grab
			local frame = yawFrame(grab, cf.LookVector, c.yaw)
			c.yaw = frame.LookVector
			local w = now * TUNING.CarrySwingRate * TAU
			local swing = TUNING.CarrySwing * math.sin(w)
			local roll = TUNING.CarryRoll * math.sin(w * 0.5 + 1)
			body = frame * CFrame.Angles(swing, 0, roll) * hangFromGrab
			feet = CFrame.new(body.Position - Vector3.new(0, centreH, 0)) * rotationOf(frame)
			limbs = "dangle"
		elseif mode == "falling" then
			local f = fall :: Fall
			local x = math.clamp((now - f.start) / TUNING.KnockOutFallSeconds, 0, 1)
			local angle = HALF_PI * x * x
			body = f.feet
				* CFrame.new(0, TUNING.LieHeight * x, 0)
				* CFrame.fromAxisAngle(f.axis, angle)
				* CFrame.new(0, centreH, 0)
			limbs = "limp"
			if x >= 1 then
				lying = body
				lyingSince = now
				fall = nil
				mode = "down"
				fadeStart = now + TUNING.KnockOutHoldSeconds
			end
		elseif mode == "down" then
			local s = now - lyingSince
			local bounce = TUNING.BounceHeight
				* math.max(0, 1 - s / TUNING.BounceSeconds)
				* math.abs(math.sin(s * TUNING.BounceRate))
			body = lying + Vector3.new(0, bounce, 0)
			limbs = "limp"
			local fadeAt = fadeStart
			if fadeAt and now >= fadeAt then
				local alpha = math.clamp((now - fadeAt) / TUNING.FadeSeconds, 0, 1)
				setFade(alpha)
				body -= Vector3.new(0, TUNING.FadeSink * alpha, 0)
				if alpha >= 1 then
					mode = "gone"
				end
			end
		end
		-- "stopped" holds the body where it is.
		if now < flinchUntil and limbs ~= "flinch" then
			limbs = "flinch"
		end
		poseLimbs(limbs, now, dt)
		place()
	end

	local function startFlight(velocity: Vector3, spin: Vector3, floorY: number?, now: number)
		local floor = floorY
		if floor == nil and (mode == "stand" or mode == "hit" or mode == "down") then
			floor = feet.Position.Y
		end
		slide = nil
		carry = nil
		fall = nil
		flight = {
			start = now,
			p0 = body.Position,
			v0 = velocity,
			spin = spin,
			r0 = rotationOf(body),
			floor = floor,
			explicit = floorY ~= nil,
			last = body.Position,
		}
		mode = "flight"
	end

	standIn = {
		model = figure,
		look = shown,
		height = height,

		hit = function(_: StandIn, dir: Vector3, strength: number)
			if dead or mode == "gone" then
				return
			end
			local now = os.clock()
			local push = if typeof(strength) == "number" and finite(strength)
				then math.clamp(strength, 0, TUNING.MaxKnockback)
				else 0
			local d = cleanVector(dir, math.huge)
			local flat = Vector3.new(d.X, 0, d.Z)
			local away = if flat.Magnitude > 1e-3 then flat.Unit else -feet.LookVector
			lastHit = away
			if mode == "flight" or mode == "carried" or mode == "falling" then
				flinchUntil = now + TUNING.FlinchSeconds
				return
			elseif mode == "down" then
				lyingSince = now
				flinchUntil = now + TUNING.FlinchSeconds
				return
			end
			local from = feet
			slide = {
				start = now,
				from = from,
				to = from + away * push,
				axis = Vector3.yAxis:Cross(away).Unit,
				lean = TUNING.HitLean * math.clamp(TUNING.HitLeanFloor + push / TUNING.HitLeanStrength, 0, 1),
			}
			mode = "hit"
		end,

		launch = function(_: StandIn, velocity: Vector3, spin: Vector3, floorY: number?)
			if dead or mode == "gone" then
				return
			end
			local floor = if typeof(floorY) == "number" and finite(floorY) then floorY else nil
			startFlight(cleanVector(velocity, TUNING.MaxLaunchSpeed), cleanVector(spin, TUNING.MaxSpin), floor, os.clock())
		end,

		stop = function(_: StandIn)
			if dead then
				return
			end
			if mode == "hit" then
				slide = nil
				mode = "stand"
			elseif mode == "flight" or mode == "carried" or mode == "falling" then
				flight = nil
				carry = nil
				fall = nil
				mode = "stopped"
			end
		end,

		attach = function(_: StandIn, getCFrame: () -> CFrame)
			if dead or mode == "gone" or typeof(getCFrame) ~= "function" then
				return
			end
			slide = nil
			flight = nil
			fall = nil
			carry = { get = getCFrame, last = nil, velocity = Vector3.zero, yaw = feet.LookVector }
			mode = "carried"
		end,

		detach = function(_: StandIn)
			if dead or mode ~= "carried" then
				return
			end
			local c = carry :: Carry
			startFlight(cleanVector(c.velocity, TUNING.MaxLaunchSpeed), TUNING.DetachSpin, nil, os.clock())
		end,

		knockOut = function(_: StandIn)
			if dead or mode == "gone" or mode == "falling" then
				return
			end
			if mode == "flight" or mode == "carried" then
				knocked = true -- lies flat and fades once it lands
				return
			end
			slide = nil
			startKnockOut(os.clock())
		end,

		destroy = function(_: StandIn)
			if dead then
				return
			end
			dead = true
			slide, flight, carry, fall = nil, nil, nil, nil
			landedCallback = nil
			live[standIn] = nil
			refreshFilter()
			stopLoopIfIdle()
			figure:Destroy()
		end,

		center = function(_: StandIn): Vector3
			return body.Position
		end,

		predict = function(_: StandIn, seconds: number): Vector3
			local f = flight
			if not f or mode ~= "flight" or typeof(seconds) ~= "number" or not finite(seconds) then
				return body.Position
			end
			local tau = os.clock() - f.start + math.max(seconds, 0)
			return f.p0 + f.v0 * tau + Vector3.new(0, -0.5 * TUNING.Gravity * tau * tau, 0)
		end,

		isAirborne = function(_: StandIn): boolean
			return mode == "flight" or mode == "carried"
		end,

		onLanded = function(_: StandIn, callback: ((at: Vector3) -> ())?)
			landedCallback = if typeof(callback) == "function" then callback else nil
		end,
	}

	-- Joints are set up before parenting, so nothing falls for a frame.
	place()
	poseLimbs("stand", os.clock(), 1)
	local parented = pcall(function()
		figure.Parent = parent
	end)
	if not parented then
		dead = true
		figure:Destroy()
		return standIn
	end
	live[standIn] = step
	refreshFilter()
	ensureLoop()
	return standIn
end

return StandIns
