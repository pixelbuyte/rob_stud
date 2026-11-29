--!strict
-- Third-person weapon pose for every armed character (players and bots).
-- The server builds the world weapon on a Motor6D ("BlacklineHold") off the UpperTorso, with
-- IKControls pulling both hands onto its Grip / Support sockets (WorldWeapon.luau). Here each
-- client tilts that hold to the character's aim: the camera pitch for the local player, the
-- replicated "AimPitch" attribute (smoothed) for everyone else. The local player's own world
-- weapon is hidden, because they see the first-person viewmodel instead.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Registry = require(Shared.Weapons.Registry)
local RigBuilder = require(Shared.Weapons.RigBuilder)
local CameraController = require(script.Parent.CameraController)
local InputController = require(script.Parent.InputController)

local player = Players.LocalPlayer

local CharacterRigController = {}

local TAG = "BlacklineArmed"
local SEND_INTERVAL = 0.1
local MAX_DISTANCE = 350

local smoothed: { [Model]: number } = {}
local lastSent = 0
local lastSentPitch = 0
local lastFootPitch = 0

local function hideLocal(weapon: Instance)
	for _, part in weapon:GetDescendants() do
		if part:IsA("BasePart") then
			part.LocalTransparencyModifier = 1
		end
	end
end

local function step(dt: number)
	local camera = workspace.CurrentCamera
	local eye = if camera then camera.CFrame.Position else Vector3.zero
	local mine = player.Character
	local blend = 1 - math.exp(-dt * 12)
	-- While piloting the drone the camera is the drone's: hold the body's gun at the last on-foot
	-- pitch, so other players don't see it follow (and give away) where the drone looks.
	if InputController.mode() == "Foot" then
		lastFootPitch = CameraController.pitch()
	end
	local aimPitch = lastFootPitch
	for _, instance in CollectionService:GetTagged(TAG) do
		if not instance:IsA("Model") then
			continue
		end
		local character = instance
		local weapon = character:FindFirstChild("BlacklineWorldWeapon")
		local handle = if weapon then weapon:FindFirstChild("Handle") else nil
		local hold = if handle then handle:FindFirstChild("BlacklineHold") else nil
		if not (weapon and hold and hold:IsA("Motor6D")) then
			continue
		end
		local id = weapon:GetAttribute("WeaponId")
		local def = if typeof(id) == "string" then Registry.get(id) else nil
		if def == nil then
			continue
		end
		local pitch: number
		if character == mine then
			pitch = aimPitch
			hideLocal(weapon)
		else
			local root = character:FindFirstChild("HumanoidRootPart")
			if root and root:IsA("BasePart") and (root.Position - eye).Magnitude > MAX_DISTANCE then
				continue
			end
			local target = character:GetAttribute("AimPitch")
			local goal = if typeof(target) == "number" then target else 0
			local current = smoothed[character] or goal
			current += (goal - current) * blend
			smoothed[character] = current
			pitch = current
		end
		hold.C0 = RigBuilder.worldHoldC0(def, pitch)
	end

	-- Tell the server where we look, so other clients can pose our weapon.
	local t = os.clock()
	if mine and t - lastSent >= SEND_INTERVAL then
		local pitch = aimPitch
		if math.abs(pitch - lastSentPitch) > 0.02 then
			lastSent = t
			lastSentPitch = pitch
			Net.unreliable("AimPitch"):FireServer(pitch)
		end
	end
end

function CharacterRigController.start()
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(instance)
		if instance:IsA("Model") then
			smoothed[instance] = nil
		end
	end)
	RunService:BindToRenderStep("BlacklineCharacterRig", Enum.RenderPriority.Character.Value + 1, step)
end

return CharacterRigController
