--!strict
-- First-person camera, per-weapon aim-down-sights zoom and sensitivity, and cosmetic recoil.
-- Recoil is a per-frame pitch/yaw offset applied after the default camera, so it climbs during
-- sustained fire and recovers on its own. Shots go through the screen centre as rendered.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)

local player = Players.LocalPlayer

local CameraController = {}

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

function CameraController.kick(degrees: number, yawDegrees: number?)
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
	UserInputService.MouseDeltaSensitivity = if active then sensitivity else 1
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
	if not suspended then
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

function CameraController.init()
	player.CameraMode = Enum.CameraMode.LockFirstPerson
	player.CameraMaxZoomDistance = 0.5
	UserInputService.MouseIconEnabled = false
	pcall(function()
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Health, false)
		StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, false)
	end)
end

function CameraController.start()
	local camera = workspace.CurrentCamera
	if camera then
		camera.FieldOfView = Config.Blaster.DefaultFov
	end
	player:GetPropertyChangedSignal("CameraMode"):Connect(function()
		if player.CameraMode ~= Enum.CameraMode.LockFirstPerson then
			player.CameraMode = Enum.CameraMode.LockFirstPerson
		end
	end)
	RunService:BindToRenderStep("BlacklineCamera", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		local cam = workspace.CurrentCamera
		if cam == nil or suspended then
			return
		end
		if pendingLook.Magnitude > 0 then
			local settings = UserSettings():GetService("UserGameSettings")
			local k = (if aimActive then aimSensitivity else 1) * settings.MouseSensitivity * Config.Controls.FireLookSensitivity
			local look = cam.CFrame.LookVector
			local yaw = math.atan2(-look.X, -look.Z) - pendingLook.X * TOUCH_RATE.X * k
			local pitch = math.clamp(math.asin(math.clamp(look.Y, -1, 1)) - pendingLook.Y * TOUCH_RATE.Y * k, -MAX_PITCH, MAX_PITCH)
			cam.CFrame = CFrame.new(cam.CFrame.Position) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0)
			pendingLook = Vector2.zero
		end
		local target = if aimActive then aimFov else Config.Blaster.DefaultFov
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
