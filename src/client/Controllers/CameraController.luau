--!strict
-- First-person camera, aim-down-sights zoom, and cosmetic recoil.
-- Recoil is a per-frame pitch offset applied after the default camera, so it climbs during
-- sustained fire and recovers on its own. Shots go through the screen center as rendered.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)
local InputController = require(script.Parent.InputController)

local player = Players.LocalPlayer

local CameraController = {}

local kick = 0 -- degrees currently applied

function CameraController.kick(degrees: number)
	kick = math.min(kick + degrees, 6)
end

local function setFov(target: number)
	local camera = workspace.CurrentCamera
	if camera then
		TweenService:Create(camera, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { FieldOfView = target }):Play()
	end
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
	InputController.AimChanged:Connect(function(aiming: boolean)
		setFov(if aiming then Config.Blaster.AimFov else Config.Blaster.DefaultFov)
		UserInputService.MouseDeltaSensitivity = if aiming then Config.Blaster.AimSensitivity else 1
	end)
	player:GetPropertyChangedSignal("CameraMode"):Connect(function()
		if player.CameraMode ~= Enum.CameraMode.LockFirstPerson then
			player.CameraMode = Enum.CameraMode.LockFirstPerson
		end
	end)
	RunService:BindToRenderStep("CrosswireRecoil", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		local cam = workspace.CurrentCamera
		if cam and kick > 0.001 then
			cam.CFrame = cam.CFrame * CFrame.Angles(math.rad(kick), 0, 0)
			kick = math.max(0, kick - Config.Blaster.RecoilRecoverPerSecond * dt)
		end
	end)
end

return CameraController
