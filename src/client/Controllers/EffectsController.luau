--!strict
-- Client-only visuals and sounds: tracers, impacts, muzzle flashes, other players' shots,
-- and switch warnings (deck flash + beeps, a glowing curtain on the opening about to close).
-- Everything lives in a local folder with CanQuery off, so it never affects shot queries.

local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Registry = require(ReplicatedStorage.CrosswireShared.Weapons.Registry)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local EffectsController = {}

local folder: Folder = nil :: any

function EffectsController.folder(): Folder
	return folder
end

local function fxPart(name: string, size: Vector3, cframe: CFrame, color: Color3, transparency: number, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Transparency = transparency
	p.Size = size
	p.CFrame = cframe
	p.Parent = folder
	return p
end

function EffectsController.tracer(from: Vector3, to: Vector3, color: Color3)
	local delta = to - from
	local length = delta.Magnitude
	if length < 0.5 then
		return
	end
	local beam = fxPart("Tracer", Vector3.new(0.14, 0.14, length), CFrame.lookAt(from + delta / 2, to), color, 0.1)
	local life = Config.Blaster.TracerSeconds
	TweenService:Create(beam, TweenInfo.new(life, Enum.EasingStyle.Linear), {
		Transparency = 1,
		Size = Vector3.new(0.04, 0.04, length),
	}):Play()
	Debris:AddItem(beam, life + 0.05)
end

function EffectsController.impact(position: Vector3, color: Color3)
	local spark = fxPart("Impact", Vector3.new(0.4, 0.4, 0.4), CFrame.new(position), color, 0.1, Enum.PartType.Ball)
	TweenService:Create(spark, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Transparency = 1,
		Size = Vector3.new(1.6, 1.6, 1.6),
	}):Play()
	Debris:AddItem(spark, 0.25)
end

function EffectsController.muzzleFlash(at: CFrame, color: Color3)
	local flash = fxPart("Muzzle", Vector3.new(0.45, 0.45, 0.45), at, color, 0.2, Enum.PartType.Ball)
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = 8
	light.Brightness = 3
	light.Parent = flash
	Debris:AddItem(flash, 0.05)
end

local function mapChild(path: { string }): Instance?
	local node: Instance? = workspace:FindFirstChild("FloodlineStation")
	for _, name in path do
		if node == nil then
			return nil
		end
		node = node:FindFirstChild(name)
	end
	return node
end

local function pulseHighlight(target: Instance?, color: Color3, duration: number)
	if target == nil then
		return
	end
	local highlight = Instance.new("Highlight")
	highlight.FillColor = color
	highlight.OutlineColor = color
	highlight.OutlineTransparency = 0
	highlight.DepthMode = Enum.HighlightDepthMode.Occluded
	highlight.Adornee = target
	highlight.Parent = folder
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < duration and highlight.Parent do
			local on = math.floor((os.clock() - t0) * 8) % 2 == 0
			highlight.FillTransparency = if on then 0.2 else 0.85
			task.wait(1 / 30)
		end
		highlight:Destroy()
	end)
end

local function pulsePart(part: Part, duration: number)
	task.spawn(function()
		local t0 = os.clock()
		while os.clock() - t0 < duration and part.Parent do
			local on = math.floor((os.clock() - t0) * 8) % 2 == 0
			part.Transparency = if on then 0.25 else 0.8
			task.wait(1 / 30)
		end
		part:Destroy()
	end)
end

local function beeps(at: Vector3, duration: number)
	for i = 0, 3 do
		task.delay(i * duration / 4, function()
			Sfx.play("WarningBeep", at)
		end)
	end
end

local DECK_CENTER = Vector3.new(0, 12, 0)
local LAMP_OFF = Color3.fromRGB(60, 42, 12)

-- Bridge warning lamps: every part tagged WarningLamp=true in the map. Their neon parts
-- (graybox lens or Blender skin) blink and their light turns on while the bridge is live.
local lampToken = 0
local function flashLamps(duration: number, hertz: number)
	lampToken += 1
	local token = lampToken
	local cosmeticFolder = mapChild({ "Cosmetic" })
	if cosmeticFolder == nil then
		return
	end
	local neon: { BasePart } = {}
	local lights: { Light } = {}
	for _, d in cosmeticFolder:GetDescendants() do
		if d:IsA("BasePart") and d:GetAttribute("WarningLamp") then
			for _, inner in d:GetDescendants() do
				if inner:IsA("BasePart") and inner.Material == Enum.Material.Neon then
					table.insert(neon, inner)
				elseif inner:IsA("Light") then
					table.insert(lights, inner)
				end
			end
		end
	end
	task.spawn(function()
		local t0 = os.clock()
		while lampToken == token and os.clock() - t0 < duration do
			local on = math.floor((os.clock() - t0) * hertz * 2) % 2 == 0
			for _, p in neon do
				p.Color = if on then Config.Colors.Switch else LAMP_OFF
			end
			for _, l in lights do
				l.Enabled = on
			end
			task.wait(1 / 30)
		end
		if lampToken == token then
			for _, p in neon do
				p.Color = Config.Colors.Switch
			end
			for _, l in lights do
				l.Enabled = false
			end
		end
	end)
end

-- Barrier arms at both bridge ends (cosmetic models with a Hinge attribute). Angle -90 is
-- raised (pointing up), 0 is lowered across the bridge end.
local armToken = 0
local armAngle = -90
local function swingArms(lowered: boolean, duration: number)
	armToken += 1
	local token = armToken
	local cosmeticFolder = mapChild({ "Cosmetic" })
	if cosmeticFolder == nil then
		return
	end
	local arms: { Model } = {}
	for _, child in cosmeticFolder:GetChildren() do
		if child:IsA("Model") and child.Name == "BarrierArm" then
			table.insert(arms, child)
		end
	end
	local from = armAngle
	local to = if lowered then 0 else -90
	task.spawn(function()
		local t0 = os.clock()
		while armToken == token do
			local alpha = if duration > 0 then math.clamp((os.clock() - t0) / duration, 0, 1) else 1
			local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Back, if lowered then Enum.EasingDirection.Out else Enum.EasingDirection.In)
			armAngle = from + (to - from) * eased
			for _, arm in arms do
				local hinge = arm:GetAttribute("Hinge")
				if typeof(hinge) == "Vector3" then
					arm:PivotTo(CFrame.new(hinge) * CFrame.Angles(math.rad(armAngle), 0, 0))
				end
			end
			if alpha >= 1 then
				break
			end
			RunService.RenderStepped:Wait()
		end
	end)
end

local lastBridgePhase: string? = nil
local function onBridgePhase(phase: string?)
	local previous = lastBridgePhase
	lastBridgePhase = phase
	if phase == "Warning" then
		local duration = Config.Switches.Bridge.WarningSeconds
		pulseHighlight(mapChild({ "Dynamic", "DeckWest" }), Config.Colors.Warning, duration)
		pulseHighlight(mapChild({ "Dynamic", "DeckEast" }), Config.Colors.Warning, duration)
		flashLamps(duration, 4)
		swingArms(true, duration * 0.8)
		beeps(DECK_CENTER, duration)
	elseif phase == "Active" then
		flashLamps(Config.Switches.Bridge.RetractedSeconds, 1)
		swingArms(true, 0.2)
		Sfx.play("DeckMove", DECK_CENTER)
	elseif phase == "Restoring" then
		swingArms(false, 0.9)
	elseif previous == "Restoring" and (phase == "Cooldown" or phase == "Ready") then
		flashLamps(0, 1)
		Sfx.play("DeckMove", DECK_CENTER)
	elseif phase == "Ready" then
		flashLamps(0, 1) -- match reset mid-sequence: lamps and arms back to idle
		swingArms(false, 0.3)
	end
end

-- Where a stowed shutter will land: its current pivot minus its StowOffset attribute.
local function deployedCFrame(model: Instance?): CFrame?
	if model == nil or not model:IsA("Model") then
		return nil
	end
	local offset = model:GetAttribute("StowOffset")
	local pivot = model:GetPivot()
	if typeof(offset) == "Vector3" then
		return pivot - offset
	end
	return pivot
end

local function onShutterPhase(phase: string?)
	if phase == "Warning" then
		task.defer(function()
			local side = State.get("ShutterWarnSide")
			if side ~= "West" and side ~= "East" then
				return
			end
			local duration = Config.Switches.Shutter.WarningSeconds
			local closing = mapChild({ "Dynamic", "Shutter" .. side })
			local opening = mapChild({ "Dynamic", if side == "West" then "ShutterEast" else "ShutterWest" })
			local spot = deployedCFrame(closing)
			if spot then
				-- Glowing curtain where the shutter is about to drop.
				local curtain = fxPart("ShutterWarning", Vector3.new(6, 10, 0.3), spot, Config.Colors.Warning, 0.4)
				pulsePart(curtain, duration)
				beeps(spot.Position, duration)
			end
			pulseHighlight(opening, Config.Colors.Switch, duration)
		end)
	elseif phase == "Active" then
		local side = State.get("ShutterWarnSide")
		local closing = mapChild({ "Dynamic", if side == "East" then "ShutterEast" else "ShutterWest" })
		local at = if closing and closing:IsA("Model") then closing:GetPivot().Position else DECK_CENTER
		Sfx.play("ShutterMove", at)
	end
end

-- The barrel tip of the shooter's third-person weapon (WorldWeapon), posed to their aim pitch by
-- CharacterRigController. shooter is a Player, or a bot Model.
local function muzzleOf(shooter: Instance): CFrame?
	local character: Instance? = if shooter:IsA("Player") then shooter.Character elseif shooter:IsA("Model") then shooter else nil
	local weapon = if character then character:FindFirstChild("BlacklineWorldWeapon") else nil
	local muzzle = if weapon then weapon:FindFirstChild("Muzzle", true) else nil
	if muzzle and muzzle:IsA("Attachment") then
		return muzzle.WorldCFrame
	end
	return nil
end

local REMOTE_FLASH_DISTANCE = 250 -- studs: other players' muzzle flashes beyond this are skipped

function EffectsController.init()
	local existing = workspace:FindFirstChild("CrosswireLocalFx")
	if existing then
		existing:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = "CrosswireLocalFx"
	folder.Parent = workspace
end

function EffectsController.start()
	Net.unreliable("ShotFx").OnClientEvent:Connect(function(shooter: Instance?, origin: Vector3, hit: any, team: string, weaponId: any)
		if typeof(origin) ~= "Vector3" then
			return
		end
		local hits: { Vector3 } = {}
		if typeof(hit) == "Vector3" then
			hits = { hit }
		elseif typeof(hit) == "table" then
			for i = 1, math.min(#hit, 16) do
				if typeof(hit[i]) == "Vector3" then
					table.insert(hits, hit[i])
				end
			end
		end
		if #hits == 0 then
			return
		end
		local color = TeamUtil.color(team)
		-- Visual start only: the server traced the shot from the shooter's eye (origin); the tracer
		-- leaves their gun's barrel tip and ends at the server's hit point.
		local muzzle = if shooter and typeof(shooter) == "Instance" then muzzleOf(shooter) else nil
		local from = if muzzle then muzzle.Position else origin
		for _, hitPos in hits do
			EffectsController.tracer(from, hitPos, color)
			EffectsController.impact(hitPos, color)
		end
		local camera = workspace.CurrentCamera
		if muzzle and camera and (camera.CFrame.Position - from).Magnitude < REMOTE_FLASH_DISTANCE then
			EffectsController.muzzleFlash(muzzle, color)
		end
		if camera and (camera.CFrame.Position - from).Magnitude < 160 then
			local def = if typeof(weaponId) == "string" then Registry.get(weaponId) else nil
			Sfx.play(if def then def.sound else "Fire", from, 0.7)
		end
	end)

	lastBridgePhase = State.get("BridgePhase")
	if lastBridgePhase == "Warning" or lastBridgePhase == "Active" then
		swingArms(true, 0) -- joined while the deck is out
	end
	State.changed("BridgePhase", onBridgePhase)
	State.changed("ShutterPhase", onShutterPhase)
end

return EffectsController
