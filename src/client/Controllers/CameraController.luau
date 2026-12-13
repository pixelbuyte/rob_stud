--!strict
-- Camera modes for the player flow (docs/blackline/FLOW_SPEC.md), switched by FlowController
-- through CameraController.setMode:
--   "Opening": scriptable establishing shot through Workspace.BlacklineHQ's OpeningCamera part
--              (a slow sway keeps it alive). Until the part streams in the camera stays put.
--   "HQ":      the default Roblox third-person camera with the mouse free (lobby and menus).
--   "Match":   locked first person, per-weapon aim-down-sights zoom and sensitivity, cosmetic recoil.
--   "Drone":   DroneController drives the camera itself (setSuspended); this module stands aside.
-- Recoil (EQUIPMENT_SPEC.md section 8): a pitch/yaw kick offset. The default camera keeps whatever
-- rotation it finds each frame, so only the change in the offset is applied each frame: a shot adds
-- to it, recovery takes it back off, and the view returns to where it started. Sustained fire
-- climbs up to the weapon's cap (setRecoilClimb) and holds there; recovery starts a moment
-- (Config.CombatCore.RecoilRecoverDelay) after the last shot, at the weapon's rate plus
-- RecoilRecoverProportional per degree still kicked. Player look input is measured each frame
-- (the turn the default camera made since this step last ran, plus FIRE drags): pulling down
-- against the climb uses up the kick, so recovery only takes back what the player has not already
-- corrected and never drops the view below where they were aiming. Shots go through the screen
-- centre as rendered.
-- Look sensitivity: hip-fire mouse is Config.Blaster.HipMouseSensitivity and ADS is the weapon's
-- (scaled) ADS sensitivity, both through UserInputService.MouseDeltaSensitivity, which stacks on the
-- Roblox mouse setting. Touch free look (open-screen drags the default camera turns) is scaled
-- after the fact by Config.Controls.TouchLookSensitivity; FIRE drags by FireLookSensitivity.
-- Player settings (Setting_* attributes, mirrored by the server and previewed locally by
-- SettingsScreen): Setting_fov is the base field of view, Setting_adsSensitivity multiplies the
-- ADS sensitivity (mouse and touch), Setting_touchSensitivity multiplies touch look (FIRE drags
-- and free look), so a player can raise any of them again.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)

local player = Players.LocalPlayer

export type Mode = "Opening" | "HQ" | "Match" | "Drone"

local CameraController = {}

-- HQ / opening camera numbers. Candidates for Config.Camera (main owns Config).
local HQ_MIN_ZOOM = 8
local HQ_MAX_ZOOM = 18
local OPENING_FOV = 55
local OPENING_SWAY_DEGREES = 2.5
local OPENING_SWAY_SPEED = 0.15 -- radians of sway phase per second
local OPENING_LOOKUP_SECONDS = 0.5
local FOV_MIN = 50
local FOV_MAX = 110
local SENSITIVITY_MIN = 0.1
local SENSITIVITY_MAX = 5

local mode: Mode = "HQ"
local kickPitch = 0 -- degrees: the recoil offset the view should have now
local kickYaw = 0
local appliedPitch = 0 -- degrees of that offset already turned into the camera
local appliedYaw = 0
local lastKickAt = -math.huge
local recoverRate = Config.Blaster.RecoilRecoverPerSecond
local climbCap = 2 -- degrees; WeaponController sets it per weapon (Registry.recoilClimb)

local aimActive = false
local aimFov = Config.Blaster.AimFov
local aimSensitivity = Config.Blaster.AimSensitivity
local aimSeconds = 0.2
local suspended = false
-- Touch drag from the FIRE pad (pixels), applied once per frame after the default camera. The
-- default camera rebuilds its CFrame from the current look each frame, so the turn persists.
local pendingLook = Vector2.zero
-- Same per-pixel rates as the PlayerModule touch camera, so FIRE-drag and open-screen drag match.
local TOUCH_RATE = Vector2.new(0.00945 * math.pi, 0.003375 * math.pi)
local MAX_PITCH = math.rad(80)
-- The camera's yaw/pitch as this step left it last frame: the difference next frame is the
-- player's own look input (mouse, touch, pad through the default camera).
local trackValid = false
local trackYaw = 0
local trackPitch = 0
-- A bigger jump between frames is a respawn or a camera cut, not look input.
local MAX_INPUT_STEP = math.rad(30)
local MAX_LOOK_SCALE = 3

-- Cinematic layer (PowerCinematics, melee powers): a transient camera offset (position and roll
-- only, which the default camera rebuilds every frame, so nothing persists) and an FOV punch on top
-- of the blended FOV, applied at the end of the Match step. The FOV punch is taken back off at the
-- start of the next step (only when nobody else rewrote the FOV since).
-- [Creator] Several named sources compose (PowerCinematics is "Default"; creator mode adds e.g.
-- "CreatorShake" and "CreatorDodge"): sorted by name, offsets multiply and FOV punches add, the total
-- punch clamped to +-30.
export type CinematicSource = (dt: number, camera: Camera) -> (CFrame?, number)
local cinematicSources: { [string]: CinematicSource } = {}
local cinematicOrder: { string } = {} -- sorted keys of cinematicSources
local cinematicFov = 0
local cinematicWritten = 0

-- [Creator] Zoom override (GogglesController): FOV and look sensitivity that win over the weapon's
-- aim-down-sights values (WeaponController.refreshCamera -> setAim) in a match and in HQ.
local zoomFov: number? = nil
local zoomSensitivity: number? = nil

local openingPart: BasePart? = nil
local openingLookupAt = -math.huge
local openingClock = 0

local function settingNumber(name: string, default: number, min: number, max: number): number
	local value = player:GetAttribute("Setting_" .. name)
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return math.clamp(value, min, max)
	end
	return default
end

local function baseFov(): number
	return settingNumber("fov", Config.Blaster.DefaultFov, FOV_MIN, FOV_MAX)
end

local function adsMultiplier(): number
	return settingNumber("adsSensitivity", 1, SENSITIVITY_MIN, SENSITIVITY_MAX)
end

local function touchMultiplier(): number
	return settingNumber("touchSensitivity", 1, SENSITIVITY_MIN, SENSITIVITY_MAX)
end

-- Forgets the recoil offset without turning the camera back (the camera is being replaced anyway).
local function forgetKick()
	kickPitch = 0
	kickYaw = 0
	appliedPitch = 0
	appliedYaw = 0
	trackValid = false
end

-- Hip-fire mouse in a match, the ADS sensitivity while aiming, 1 everywhere else (HQ, menus,
-- the drone, which scales its own mouse look).
local function applyMouseSensitivity()
	local value = 1
	if mode == "Match" and not suspended then
		value = if aimActive then aimSensitivity * adsMultiplier() else Config.Blaster.HipMouseSensitivity
	end
	-- [Creator] The goggles zoom sensitivity wins over ADS (match and HQ).
	local zoomSens = zoomSensitivity
	if zoomSens and (mode == "Match" or mode == "HQ") and not suspended then
		value = zoomSens
	end
	UserInputService.MouseDeltaSensitivity = value
end

local function yawPitchOf(cf: CFrame): (number, number)
	local look = cf.LookVector
	return math.atan2(-look.X, -look.Z), math.asin(math.clamp(look.Y, -1, 1))
end

-- Yaw about the world up axis and pitch about the camera's right axis, the way the default camera
-- builds its rotation, so whatever turn this adds is kept by the default camera next frame.
local function setYawPitch(cam: Camera, yaw: number, pitch: number)
	cam.CFrame = CFrame.new(cam.CFrame.Position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
end

local function wrapAngle(angle: number): number
	return (angle + math.pi) % (2 * math.pi) - math.pi
end

-- Player look input (radians) against the kick: pulling the view back down (or sideways against
-- the sway) uses that much of the offset up, so recovery never takes it back a second time.
local function absorbInput(yawInput: number, pitchInput: number)
	local down = -math.deg(pitchInput)
	if down > 0 and kickPitch > 0 then
		-- Both drop by the same amount: the part of the kick already turned is cancelled by the pull,
		-- and a shot's kick that has not turned yet (fired since the last step) still turns, minus
		-- what the pull used up. appliedPitch may go below zero for that; the step evens it out.
		-- (Kick held at the look-up limit was dropped when it failed to turn, so none is left over.)
		local used = math.min(down, kickPitch)
		kickPitch -= used
		appliedPitch -= used
	end
	local yawDegrees = math.deg(yawInput)
	if kickYaw > 0 and yawDegrees < 0 then
		local used = math.min(-yawDegrees, kickYaw)
		kickYaw -= used
		appliedYaw -= used
	elseif kickYaw < 0 and yawDegrees > 0 then
		local used = math.min(yawDegrees, -kickYaw)
		kickYaw += used
		appliedYaw += used
	end
end

-- Touch free look runs through the default touch camera; it is scaled here after the fact.
local function touchFreeLook(): boolean
	return UserInputService.TouchEnabled and UserInputService:GetLastInputType() == Enum.UserInputType.Touch
end

local function resetKick()
	forgetKick()
	pendingLook = Vector2.zero
end

function CameraController.kick(degrees: number, yawDegrees: number?)
	if mode ~= "Match" or suspended then
		return
	end
	local yawCap = climbCap * Config.CombatCore.RecoilYawCapFraction
	kickPitch = math.clamp(kickPitch + degrees, 0, climbCap)
	kickYaw = math.clamp(kickYaw + (yawDegrees or 0), -yawCap, yawCap)
	lastKickAt = os.clock()
end

function CameraController.setRecover(degreesPerSecond: number)
	recoverRate = math.max(0.1, degreesPerSecond)
end

-- Most the view climbs during sustained fire, degrees.
function CameraController.setRecoilClimb(degrees: number)
	climbCap = math.max(0.5, degrees)
end

-- Called by the weapon controller whenever the aim state or the held weapon changes.
function CameraController.setAim(active: boolean, fov: number, sensitivity: number, seconds: number)
	aimActive = active
	aimFov = fov
	aimSensitivity = sensitivity
	aimSeconds = math.max(0.05, seconds)
	applyMouseSensitivity()
end

-- While the drone camera runs, the first-person FOV and recoil steps stand aside.
function CameraController.setSuspended(on: boolean)
	suspended = on
	pendingLook = Vector2.zero
	forgetKick() -- the drone camera replaces the view; nothing to turn back afterwards
	applyMouseSensitivity()
end

-- A touch that sinks into the FIRE pad turns the camera through here.
function CameraController.addLook(delta: Vector2)
	if not suspended and mode == "Match" then
		pendingLook += delta
	end
end

function CameraController.clearLook()
	pendingLook = Vector2.zero
end

function CameraController.pitch(): number
	local camera = workspace.CurrentCamera
	if camera == nil then
		return 0
	end
	return math.asin(math.clamp(camera.CFrame.LookVector.Y, -1, 1))
end

function CameraController.getMode(): Mode
	return mode
end

-- [Creator] Rebuilds the sorted source order after a source is added or removed.
local function sortCinematics()
	local order: { string } = {}
	for name in cinematicSources do
		table.insert(order, name)
	end
	table.sort(order)
	cinematicOrder = order
end

-- PowerCinematics registers its camera move here (nil to remove). [Creator] It is the "Default"
-- source of the multiplexed cinematic layer; its behaviour is unchanged.
function CameraController.setCinematicSource(source: CinematicSource?)
	if source then
		cinematicSources.Default = source
	else
		cinematicSources.Default = nil
	end
	sortCinematics()
end

-- [Creator] Adds a named cinematic source next to the others (domain shake, dodge FOV kick ...).
-- Returns a remover that clears it only while `name` still holds this same function.
function CameraController.addCinematicSource(name: string, source: CinematicSource): () -> ()
	if typeof(name) ~= "string" or typeof(source) ~= "function" then
		return function() end
	end
	cinematicSources[name] = source
	sortCinematics()
	return function()
		if cinematicSources[name] == source then
			cinematicSources[name] = nil
			sortCinematics()
		end
	end
end

-- [Creator] Goggles zoom: a field of view (clamped 1..120) and look sensitivity that win over the
-- weapon's ADS values. setZoomOverride(nil, nil) hands the camera back to the normal blend.
function CameraController.setZoomOverride(fov: number?, sensitivity: number?)
	if typeof(fov) == "number" and fov == fov then
		zoomFov = math.clamp(fov, 1, 120)
		zoomSensitivity = if typeof(sensitivity) == "number" and sensitivity == sensitivity
			then math.clamp(sensitivity, SENSITIVITY_MIN, SENSITIVITY_MAX)
			else nil
	else
		zoomFov = nil
		zoomSensitivity = nil
	end
	applyMouseSensitivity()
end

-- [Creator] The player's base field of view (Setting_fov, clamped), for zoom maths.
function CameraController.baseFov(): number
	return baseFov()
end

local function humanoid(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

-- Hands the camera back to the default scripts (after the opening shot).
local function restoreCustom(camera: Camera?)
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Custom then
		camera.CameraType = Enum.CameraType.Custom
	end
	local subject = humanoid()
	if subject and camera.CameraSubject ~= subject then
		camera.CameraSubject = subject
	end
end

local function applyMode()
	local camera = workspace.CurrentCamera
	if mode == "Match" then
		-- Min before max: the zoom range shrinks to first person.
		player.CameraMinZoomDistance = 0.5
		player.CameraMaxZoomDistance = 0.5
		player.CameraMode = Enum.CameraMode.LockFirstPerson
		UserInputService.MouseIconEnabled = false
		-- Re-applied after a respawn or leaving the drone: a kick left from the last life must not
		-- turn the fresh view down as it recovers.
		forgetKick()
		applyMouseSensitivity()
		restoreCustom(camera)
	elseif mode == "HQ" then
		-- Max before min: the range grows first, then the minimum pushes the zoom out of first person.
		player.CameraMode = Enum.CameraMode.Classic
		player.CameraMaxZoomDistance = HQ_MAX_ZOOM
		player.CameraMinZoomDistance = HQ_MIN_ZOOM
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		aimActive = false
		resetKick()
		applyMouseSensitivity()
		restoreCustom(camera)
	elseif mode == "Opening" then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		aimActive = false
		resetKick()
		applyMouseSensitivity()
		openingClock = 0
	end
	-- "Drone": DroneController owns the camera until it calls setSuspended(false).
	if mode == "Drone" then
		trackValid = false
		applyMouseSensitivity()
	end
end

--- setMode("Opening" | "HQ" | "Match" | "Drone"). Re-applies when called with the current mode
--- (FlowController does that after a respawn).
function CameraController.setMode(newMode: Mode)
	mode = newMode
	applyMode()
end

local function findOpeningPart(): BasePart?
	local cached = openingPart
	if cached and cached.Parent then
		return cached
	end
	openingPart = nil
	local now = os.clock()
	if now - openingLookupAt < OPENING_LOOKUP_SECONDS then
		return nil
	end
	openingLookupAt = now
	local hq = workspace:FindFirstChild("BlacklineHQ")
	local found = if hq then hq:FindFirstChild("OpeningCamera", true) else nil
	if found and found:IsA("BasePart") then
		openingPart = found
		return found
	end
	return nil
end

local function stepOpening(camera: Camera, dt: number)
	local part = findOpeningPart()
	if part == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	openingClock += dt
	local sway = math.sin(openingClock * OPENING_SWAY_SPEED) * math.rad(OPENING_SWAY_DEGREES)
	camera.CFrame = part.CFrame * CFrame.Angles(0, sway, 0)
	local fov = part:GetAttribute("Fov")
	camera.FieldOfView = if typeof(fov) == "number" and fov > 1 and fov < 120 then fov else OPENING_FOV
end

function CameraController.init()
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
		-- Our own leaderboard (ScoreboardController) replaces the Roblox player list, which also
		-- covered the HQ panel on the right.
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, false)
	end)
end

function CameraController.start()
	local camera = workspace.CurrentCamera
	if camera then
		camera.FieldOfView = baseFov()
	end
	-- The ADS slider (SettingsScreen) takes effect at once, even mid-aim.
	player:GetAttributeChangedSignal("Setting_adsSensitivity"):Connect(applyMouseSensitivity)
	player:GetPropertyChangedSignal("CameraMode"):Connect(function()
		if mode == "Match" and player.CameraMode ~= Enum.CameraMode.LockFirstPerson then
			player.CameraMode = Enum.CameraMode.LockFirstPerson
		end
	end)
	RunService:BindToRenderStep("BlacklineCamera", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		local cam = workspace.CurrentCamera
		if cam == nil then
			return
		end
		if cinematicFov ~= 0 then
			if math.abs(cam.FieldOfView - cinematicWritten) < 0.01 then
				cam.FieldOfView -= cinematicFov
			end
			cinematicFov = 0
		end
		if mode == "Opening" then
			trackValid = false
			stepOpening(cam, dt)
			return
		end
		if suspended or mode == "Drone" then
			trackValid = false
			return
		end
		if mode ~= "Match" then
			trackValid = false
			-- HQ and menus: the cursor stays visible whatever a closing panel did to it.
			if not UserInputService.MouseIconEnabled then
				UserInputService.MouseIconEnabled = true
			end
			-- [Creator] The goggles zoom wins over the base FOV here too.
			local hqTarget = if mode == "HQ" and zoomFov then zoomFov else baseFov()
			cam.FieldOfView += (hqTarget - cam.FieldOfView) * (1 - math.exp(-dt * 8))
			return
		end
		-- [Creator] Touch look follows the goggles zoom sensitivity (it wins over ADS, like the mouse).
		local zoomSens = zoomSensitivity
		local aimScale = if zoomSens then zoomSens elseif aimActive then aimSensitivity * adsMultiplier() else 1
		-- 1) The player's own look input since last frame (mouse, pad and touch free look, all
		--    turned by the default camera). Touch free look is scaled to our rate here.
		local yaw, pitch = yawPitchOf(cam.CFrame)
		if trackValid then
			local inYaw = wrapAngle(yaw - trackYaw)
			local inPitch = pitch - trackPitch
			if math.abs(inYaw) < MAX_INPUT_STEP and math.abs(inPitch) < MAX_INPUT_STEP then
				if (math.abs(inYaw) > 1e-6 or math.abs(inPitch) > 1e-6) and touchFreeLook() then
					local k = math.clamp(Config.Controls.TouchLookSensitivity * touchMultiplier() * aimScale, 0, MAX_LOOK_SCALE)
					yaw = trackYaw + inYaw * k
					pitch = math.clamp(trackPitch + inPitch * k, -MAX_PITCH, MAX_PITCH)
					inYaw = wrapAngle(yaw - trackYaw)
					inPitch = pitch - trackPitch
					setYawPitch(cam, yaw, pitch)
				end
				absorbInput(inYaw, inPitch)
			end
		end
		-- 2) A drag that started on FIRE (ControlsController sinks it, so we turn the camera).
		if pendingLook.Magnitude > 0 then
			local settings = UserSettings():GetService("UserGameSettings")
			local k = aimScale * settings.MouseSensitivity * Config.Controls.FireLookSensitivity * touchMultiplier()
			local newYaw = yaw - pendingLook.X * TOUCH_RATE.X * k
			local newPitch = math.clamp(pitch - pendingLook.Y * TOUCH_RATE.Y * k, -MAX_PITCH, MAX_PITCH)
			setYawPitch(cam, newYaw, newPitch)
			absorbInput(newYaw - yaw, newPitch - pitch)
			yaw = newYaw
			pitch = newPitch
			pendingLook = Vector2.zero
		end
		-- [Creator] The goggles zoom (setZoomOverride) wins over refreshCamera's ADS FOV.
		local zoom = zoomFov
		local target = if zoom then zoom elseif aimActive then aimFov else baseFov()
		local blend = 1 - math.exp(-dt * 4 / aimSeconds)
		cam.FieldOfView += (target - cam.FieldOfView) * blend
		-- 3) Recoil: recover once the shots stop, then turn the camera by the change in offset only.
		if os.clock() - lastKickAt >= Config.CombatCore.RecoilRecoverDelay then
			local proportional = Config.CombatCore.RecoilRecoverProportional
			kickPitch = math.max(0, kickPitch - (recoverRate + kickPitch * proportional) * dt)
			local yawStep = (recoverRate * 0.6 + math.abs(kickYaw) * proportional) * dt
			kickYaw = if kickYaw > 0 then math.max(0, kickYaw - yawStep) else math.min(0, kickYaw + yawStep)
		end
		local dPitch = kickPitch - appliedPitch
		local dYaw = kickYaw - appliedYaw
		if math.abs(dPitch) > 1e-4 or math.abs(dYaw) > 1e-4 then
			-- Pitch clamped like the default camera, so the turn the default camera keeps is exactly
			-- the change.
			local newPitch = math.clamp(pitch + math.rad(dPitch), -MAX_PITCH, MAX_PITCH)
			yaw += math.rad(dYaw)
			setYawPitch(cam, yaw, newPitch)
			if dPitch > 0 then
				-- Count only the kick that really turned (none at the look-up limit) and drop the rest,
				-- so recovery never takes back more than the kick added and nothing is left to turn
				-- the view up later.
				appliedPitch += math.deg(newPitch - pitch)
				kickPitch = appliedPitch
			else
				-- Recovering: at the look-down limit the rest can't turn back; let it go.
				appliedPitch = kickPitch
			end
			appliedYaw = kickYaw
			pitch = newPitch
		end
		trackYaw = yaw
		trackPitch = pitch
		trackValid = true
		-- 4) Cinematic layer (after the look tracking, so it is never read back as look input).
		-- [Creator] Every named source in sorted order: offsets compose, FOV punches add, the total
		-- clamped to +-30 and written once. A source that errors is skipped for this frame.
		if #cinematicOrder > 0 then
			local totalFov = 0
			for _, name in cinematicOrder do
				local source = cinematicSources[name]
				if source then
					local ok, offset, fov = pcall(source, dt, cam)
					if ok then
						if typeof(offset) == "CFrame" then
							cam.CFrame *= offset
						end
						if typeof(fov) == "number" and fov == fov and fov ~= math.huge and fov ~= -math.huge then
							totalFov += fov
						end
					end
				end
			end
			if totalFov ~= 0 then
				cinematicFov = math.clamp(totalFov, -30, 30)
				cam.FieldOfView += cinematicFov
				cinematicWritten = cam.FieldOfView
			end
		end
	end)
end

return CameraController
