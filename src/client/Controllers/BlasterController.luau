--!strict
-- Client side of the pulse blaster: cadence, aim ray, prediction, and instant feedback.
-- The client never decides hits or ammo. It sends each shot with a sequence number; the
-- server acks with authoritative ammo, so the display is
--     predicted = serverAmmo - (shotsSent - shotsAcked)
-- which stays correct when the server rejects a shot or a packet arrives late.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local TeamUtil = require(Shared.Util.TeamUtil)
local CameraController = require(script.Parent.CameraController)
local EffectsController = require(script.Parent.EffectsController)
local HudController = require(script.Parent.HudController)
local InputController = require(script.Parent.InputController)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local BlasterController = {}

local HIP = CFrame.new(0.95, -0.9, -1.9)
local AIM = CFrame.new(0, -0.62, -1.45)

local serverAmmo = Config.Blaster.MagazineSize
local reloadEndsAt = 0
local sentSeq = 0
local ackSeq = 0
local nextShotAt = 0
local alive = false
local humanoid: Humanoid? = nil
local viewmodel: Model? = nil
local muzzle: Attachment? = nil
local coils: { BasePart } = {}
local aimAlpha = 0
local kickBack = 0
local bobClock = 0

function BlasterController.predictedAmmo(): number
	return math.max(0, serverAmmo - (sentSeq - ackSeq))
end

local function reloadProgress(): number?
	local now = os.clock()
	if reloadEndsAt > now then
		return 1 - (reloadEndsAt - now) / Config.Blaster.ReloadSeconds
	end
	return nil
end

local function teamColor(): Color3
	return TeamUtil.color(TeamUtil.teamOf(player))
end

local function buildViewmodel()
	local model = Instance.new("Model")
	model.Name = "CrosswireViewmodel"
	local function piece(name: string, size: Vector3, offset: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
		local p = Instance.new("Part")
		p.Name = name
		if shape then
			p.Shape = shape
		end
		p.Size = size
		p.CFrame = offset
		p.Color = color
		p.Material = material
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Parent = model
		return p
	end
	local dark = Color3.fromRGB(34, 36, 42)
	local body = piece("Body", Vector3.new(0.42, 0.55, 1.7), CFrame.identity, dark, Enum.Material.SmoothPlastic)
	piece("Grip", Vector3.new(0.3, 0.7, 0.4), CFrame.new(0, -0.5, 0.45) * CFrame.Angles(math.rad(-15), 0, 0), dark, Enum.Material.SmoothPlastic)
	piece("Barrel", Vector3.new(0.9, 0.28, 0.28), CFrame.new(0, 0.08, -1.2) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(70, 76, 84), Enum.Material.Metal, Enum.PartType.Cylinder)
	local tip = piece("Tip", Vector3.new(0.12, 0.34, 0.34), CFrame.new(0, 0.08, -1.68) * CFrame.Angles(0, math.rad(90), 0), teamColor(), Enum.Material.Neon, Enum.PartType.Cylinder)
	coils = {
		piece("CoilR", Vector3.new(0.1, 0.12, 1.3), CFrame.new(0.22, 0.12, -0.1), teamColor(), Enum.Material.Neon),
		piece("CoilL", Vector3.new(0.1, 0.12, 1.3), CFrame.new(-0.22, 0.12, -0.1), teamColor(), Enum.Material.Neon),
		tip,
	}
	local attachment = Instance.new("Attachment")
	attachment.Name = "Muzzle"
	attachment.Position = Vector3.new(0.08, 0, 0) -- cylinder's local +X points forward
	attachment.Parent = tip
	muzzle = attachment
	model.PrimaryPart = body
	viewmodel = model
end

local function recolor()
	local color = teamColor()
	for _, coil in coils do
		coil.Color = color
	end
end

local function localParams(): RaycastParams
	local exclude: { Instance } = { EffectsController.folder() }
	local camera = workspace.CurrentCamera
	if camera then
		table.insert(exclude, camera)
	end
	if player.Character then
		table.insert(exclude, player.Character)
	end
	local myTeam = TeamUtil.teamOf(player)
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Character and TeamUtil.teamOf(other) == myTeam then
			table.insert(exclude, other.Character)
		end
	end
	local botFolder = workspace:FindFirstChild("CrosswireBots")
	if botFolder then
		for _, bot in botFolder:GetChildren() do
			if bot:GetAttribute("CrosswireTeam") == myTeam then
				table.insert(exclude, bot) -- shots pass through teammate bots
			end
		end
	end
	local map = workspace:FindFirstChild("FloodlineStation")
	local cosmetic = if map then map:FindFirstChild("Cosmetic") else nil
	if cosmetic then
		table.insert(exclude, cosmetic)
	end
	local runtime = workspace:FindFirstChild("CrosswireRuntime")
	if runtime then
		table.insert(exclude, runtime)
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

local function requestReload()
	local now = os.clock()
	if reloadEndsAt > now or BlasterController.predictedAmmo() >= Config.Blaster.MagazineSize then
		return
	end
	reloadEndsAt = now + Config.Blaster.ReloadSeconds -- predicted; AmmoState corrects it
	Net.event("Reload"):FireServer()
	Sfx.play("Reload")
end

local function fire()
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local viewport = camera.ViewportSize
	local ray = camera:ViewportPointToRay(viewport.X / 2, viewport.Y / 2)
	local origin = ray.Origin
	local direction = ray.Direction.Unit
	local range = Config.Blaster.Range
	local params = localParams()
	local result: RaycastResult? = nil
	for _ = 1, 4 do -- skip bodies of eliminated players, like the server does
		result = workspace:Raycast(origin, direction * range, params)
		if result == nil then
			break
		end
		local body = TeamUtil.resolveCharacter(result.Instance)
		local bodyHumanoid = if body then body:FindFirstChildOfClass("Humanoid") else nil
		if body and bodyHumanoid and bodyHumanoid.Health <= 0 then
			params:AddToFilter(body)
		else
			break
		end
	end
	local hitPos = if result then result.Position else origin + direction * range

	local claimedPart: BasePart? = nil
	local claimedPos: Vector3? = nil
	local myTeam = TeamUtil.teamOf(player)
	if result then
		local model, _, team = TeamUtil.resolveCharacter(result.Instance)
		if model and team and team ~= myTeam and result.Instance:IsA("BasePart") then
			claimedPart = result.Instance
			claimedPos = result.Position
		end
	end

	sentSeq += 1
	Net.event("FireShot"):FireServer(sentSeq, origin, direction, claimedPart, claimedPos)

	local color = teamColor()
	local muzzleCFrame = if muzzle then muzzle.WorldCFrame else CFrame.new(origin)
	EffectsController.tracer(muzzleCFrame.Position, hitPos, color)
	EffectsController.impact(hitPos, color)
	EffectsController.muzzleFlash(muzzleCFrame, color)
	CameraController.kick(Config.Blaster.RecoilKickDegrees)
	kickBack = math.min(kickBack + 0.12, 0.3)
	Sfx.play("Fire")
end

local function tryFire()
	local now = os.clock()
	if now < nextShotAt or reloadEndsAt > now then
		return
	end
	if BlasterController.predictedAmmo() <= 0 then
		requestReload()
		Sfx.play("Empty")
		nextShotAt = now + 0.35
		return
	end
	fire()
	local interval = 1 / Config.Blaster.ShotsPerSecond
	nextShotAt = if now - nextShotAt > interval then now + interval else nextShotAt + interval
end

local function step(dt: number)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local target = if InputController.isAiming() then 1 else 0
	aimAlpha += (target - aimAlpha) * math.min(1, dt * 12)
	kickBack = math.max(0, kickBack - dt * 2.5)

	local model = viewmodel
	if model then
		if alive then
			model.Parent = camera
			local speed = if humanoid then math.min(1, humanoid.MoveDirection.Magnitude) else 0
			bobClock += dt * (5 + 7 * speed)
			local sway = (1 - aimAlpha) * speed
			local bob = CFrame.new(math.cos(bobClock) * 0.035 * sway, math.abs(math.sin(bobClock)) * 0.045 * sway, 0)
			model:PivotTo(camera.CFrame * HIP:Lerp(AIM, aimAlpha) * bob * CFrame.new(0, 0, kickBack))
		else
			model.Parent = nil
		end
	end

	if alive and InputController.isFiring() then
		tryFire()
	end
end

local function onCharacter(character: Model)
	local found = character:WaitForChild("Humanoid", 10)
	if not (found and found:IsA("Humanoid")) then
		return
	end
	local h: Humanoid = found
	humanoid = h
	alive = true
	nextShotAt = 0
	recolor()
	h.Died:Connect(function()
		if humanoid == h then
			alive = false
		end
	end)
end

function BlasterController.init()
	buildViewmodel()
	HudController.setAmmoSource(function()
		return BlasterController.predictedAmmo(), Config.Blaster.MagazineSize, reloadProgress()
	end)
end

function BlasterController.start()
	Net.event("AmmoState").OnClientEvent:Connect(function(ammo: any, remaining: any, ack: any)
		if typeof(ammo) ~= "number" or typeof(remaining) ~= "number" or typeof(ack) ~= "number" then
			return
		end
		serverAmmo = ammo
		ackSeq = math.max(ackSeq, ack)
		if remaining > 0 then
			reloadEndsAt = os.clock() + remaining
		elseif ammo >= Config.Blaster.MagazineSize then
			reloadEndsAt = 0
		end
	end)
	InputController.ReloadRequested:Connect(requestReload)
	player:GetPropertyChangedSignal("Team"):Connect(recolor)
	player.CharacterAdded:Connect(onCharacter)
	if player.Character then
		task.spawn(onCharacter, player.Character)
	end
	RunService:BindToRenderStep("CrosswireBlaster", Enum.RenderPriority.Camera.Value + 2, step)
end

return BlasterController
