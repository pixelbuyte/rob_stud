--!strict
-- Camera modes for the player flow (docs/blackline/FLOW_SPEC.md), switched by FlowController
-- through CameraController.setMode:
--   "Opening": scriptable establishing shot through Workspace.BlacklineHQ's OpeningCamera part
--              (a slow sway keeps it alive). Until the part streams in the camera stays put.
--   "HQ":      the default Roblox third-person camera with the mouse free (lobby and menus).
--   "Match":   locked first person, per-weapon aim-down-sights zoom and sensitivity, cosmetic recoil.
--   "Drone":   DroneController drives the camera itself (setSuspended); this module stands aside.
-- Recoil is a per-frame pitch/yaw offset applied after the default camera, so it climbs during
-- sustained fire and recovers on its own. Shots go through the screen centre as rendered.
-- Player settings (Setting_* attributes, mirrored by the server and previewed locally by
-- SettingsScreen): Setting_fov is the base field of view, Setting_adsSensitivity multiplies the
-- weapon's ADS sensitivity, Setting_touchSensitivity multiplies camera drags that start on FIRE.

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
local kickPitch = 0 -- degrees currently applied
local kickYaw = 0
local recoverRate = Config.Blaster.RecoilRecoverPerSecond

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

local function resetKick()
	kickPitch = 0
	kickYaw = 0
	pendingLook = Vector2.zero
end

function CameraController.kick(degrees: number, yawDegrees: number?)
	if mode ~= "Match" then
		return
	end
	kickPitch = math.min(kickPitch + degrees, 9)
	kickYaw = math.clamp(kickYaw + (yawDegrees or 0), -3, 3)
end

function CameraController.setRecover(degreesPerSecond: number)
	recoverRate = degreesPerSecond
end

-- Called by the weapon controller whenever the aim state or the held weapon changes.
function CameraController.setAim(active: boolean, fov: number, sensitivity: number, seconds: number)
	aimActive = active
	aimFov = fov
	aimSensitivity = sensitivity
	aimSeconds = math.max(0.05, seconds)
	UserInputService.MouseDeltaSensitivity = if active and mode == "Match" then sensitivity * adsMultiplier() else 1
end

-- While the drone camera runs, the first-person FOV and recoil steps stand aside.
function CameraController.setSuspended(on: boolean)
	suspended = on
	pendingLook = Vector2.zero
	if on then
		kickPitch = 0
		kickYaw = 0
	end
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
		restoreCustom(camera)
	elseif mode == "HQ" then
		-- Max before min: the range grows first, then the minimum pushes the zoom out of first person.
		player.CameraMode = Enum.CameraMode.Classic
		player.CameraMaxZoomDistance = HQ_MAX_ZOOM
		player.CameraMinZoomDistance = HQ_MIN_ZOOM
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		UserInputService.MouseDeltaSensitivity = 1
		aimActive = false
		resetKick()
		restoreCustom(camera)
	elseif mode == "Opening" then
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
		UserInputService.MouseIconEnabled = true
		UserInputService.MouseDeltaSensitivity = 1
		aimActive = false
		resetKick()
		openingClock = 0
	end
	-- "Drone": DroneController owns the camera until it calls setSuspended(false).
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
		if mode == "Opening" then
			stepOpening(cam, dt)
			return
		end
		if suspended or mode == "Drone" then
			return
		end
		if mode ~= "Match" then
			-- HQ and menus: the cursor stays visible whatever a closing panel did to it.
			if not UserInputService.MouseIconEnabled then
				UserInputService.MouseIconEnabled = true
			end
			cam.FieldOfView += (baseFov() - cam.FieldOfView) * (1 - math.exp(-dt * 8))
			return
		end
		if pendingLook.Magnitude > 0 then
			local settings = UserSettings():GetService("UserGameSettings")
			local k = (if aimActive then aimSensitivity * adsMultiplier() else 1)
				* settings.MouseSensitivity
				* Config.Controls.FireLookSensitivity
				* touchMultiplier()
			local look = cam.CFrame.LookVector
			local yaw = math.atan2(-look.X, -look.Z) - pendingLook.X * TOUCH_RATE.X * k
			local pitch = math.clamp(math.asin(math.clamp(look.Y, -1, 1)) - pendingLook.Y * TOUCH_RATE.Y * k, -MAX_PITCH, MAX_PITCH)
			cam.CFrame = CFrame.new(cam.CFrame.Position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
			pendingLook = Vector2.zero
		end
		local target = if aimActive then aimFov else baseFov()
		local blend = 1 - math.exp(-dt * 4 / aimSeconds)
		cam.FieldOfView += (target - cam.FieldOfView) * blend
		if kickPitch > 0.001 or math.abs(kickYaw) > 0.001 then
			cam.CFrame = cam.CFrame * CFrame.Angles(math.rad(kickPitch), math.rad(kickYaw), 0)
			kickPitch = math.max(0, kickPitch - recoverRate * dt)
			local yawStep = recoverRate * 0.6 * dt
			kickYaw = if kickYaw > 0 then math.max(0, kickYaw - yawStep) else math.min(0, kickYaw + yawStep)
		end
	end)
end

return CameraController
