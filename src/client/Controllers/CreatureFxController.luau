--!strict
-- [Creatures] Client effects for the Ashwater creatures (server: CinderOrchidSystem, ChoirMossSystem,
-- CloisterHuskSystem; tuning: Shared/Encounters/CreatureConfig; spec: docs/blackline/CREATURES.md).
-- Visuals, audio and camera only: every timer, hit, slow and health change is decided on the server.
--
-- Readable on a phone with the sound off: every attack paints a big neon shape on the floor first, it pulses
-- faster as the hit gets closer and fills in as time runs out, with a large "!" / "SLAM" / "SAFE" label.
--   Cinder Orchid (tag "CinderOrchid")    cups glow on Charge; CreatureFx OrchidMark paints three orange impact
--                                         circles; OrchidFire arcs embers from the cups into them (impact flash,
--                                         sparks, a small shake when close). Burning characters (attribute
--                                         CinderBurnUntil) carry flames.
--   Choir Moss (tag "ChoirMoss")          tubes sing (pulse) on Swell with a ring at the coming cloud's edge;
--                                         MossCloud grows a spore volume (particles) that holds then fades; a
--                                         green screen tint + "SLOWED" while you stand in it.
--   Stalks (tag "ChoirMossStalk")         a pulsing glow shell and a small health bar once damaged; StalkBreak
--                                         bursts shards; the shell regrows when Broken clears.
--   Cloister Husk (tag "CloisterHusk")    Motor6D animation (breathe, rear up with arms high, slam, slump), the
--                                         slam line painted red during the wind-up and the dodge lane painted
--                                         green "SAFE"; HuskSlam runs a shockwave wall with popping debris and a
--                                         camera shake; the chest weak point blazes with a "WEAK POINT" tag while
--                                         WeakOpen; a health bar; HuskCrumble breaks it into falling rubble.
-- Camera shake honours Settings > Reduce Motion (Player attribute Setting_reduceMotion): 20% strength.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local Net = require(Shared:WaitForChild("Net"))
local CreatureConfig = require(Shared:WaitForChild("Encounters"):WaitForChild("CreatureConfig"))
local BoneClipPlayer = require(script.Parent.BoneClipPlayer)

local FX = CreatureConfig.Fx
local player = Players.LocalPlayer

local CreatureFxController = {}

local EMBER = Color3.fromRGB(255, 120, 30)
local EMBER_HOT = Color3.fromRGB(255, 220, 120)
local DANGER = Color3.fromRGB(255, 60, 40)
local SAFE = Color3.fromRGB(70, 255, 170)
local SPORE = Color3.fromRGB(120, 255, 170)
local SPORE_ALT = Color3.fromRGB(170, 130, 255)
local STONE = Color3.fromRGB(122, 116, 108)
local CRACK = Color3.fromRGB(255, 160, 70)

local SOUND_BEEP = "rbxasset://sounds/volume_slider.ogg"
local SOUND_BOOM = "rbxasset://sounds/impact_explosion_03.mp3"
local SOUND_SWOOSH = "rbxasset://sounds/swoosh.wav"

local fxRoot: Folder

-- ===== helpers =====

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function reduced(): boolean
	return player:GetAttribute("Setting_reduceMotion") == true
end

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

local function fxPart(props: { [string]: any }): BasePart
	local p = make("Part", {
		Anchored = true,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Material = Enum.Material.Neon,
		TopSurface = Enum.SurfaceType.Smooth,
		BottomSurface = Enum.SurfaceType.Smooth,
	})
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = fxRoot
	return p
end

local function tween(inst: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local t = TweenService:Create(inst, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end

local function later(seconds: number, inst: Instance)
	task.delay(seconds, function()
		inst:Destroy()
	end)
end

local function sound(id: string, at: Vector3, volume: number, speed: number)
	local holder = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 })
	local s = make("Sound", {
		SoundId = id,
		Volume = volume,
		PlaybackSpeed = speed,
		RollOffMinDistance = 12,
		RollOffMaxDistance = 160,
	}, holder)
	s:Play()
	later(4, holder)
end

local function localRoot(): BasePart?
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	return if root and root:IsA("BasePart") then root else nil
end

local function flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

-- Flat disc on the floor (a cylinder lying down).
local function disc(centre: Vector3, radius: number, color: Color3, transparency: number, lift: number): BasePart
	return fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.12, radius * 2, radius * 2),
		CFrame = CFrame.new(centre + Vector3.new(0, lift, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color,
		Transparency = transparency,
	})
end

local function label(at: Vector3, text: string, color: Color3, px: number, seconds: number): BasePart
	local anchor = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(at), Transparency = 1 })
	local gui = make("BillboardGui", {
		Size = UDim2.fromOffset(px * 4, px * 1.3),
		AlwaysOnTop = true,
		LightInfluence = 0,
		MaxDistance = 160,
	}, anchor)
	make("TextLabel", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Text = text,
		TextColor3 = color,
		TextStrokeTransparency = 0,
		TextStrokeColor3 = Color3.new(0, 0, 0),
		Font = Enum.Font.GothamBlack,
		TextSize = px,
	}, gui)
	later(seconds, anchor)
	return anchor
end

-- Pulses `part` between two transparencies, faster as `seconds` runs out.
local function pulse(part: BasePart, seconds: number, low: number, high: number)
	task.spawn(function()
		local start = os.clock()
		local on = true
		while part.Parent and os.clock() - start < seconds do
			local left = seconds - (os.clock() - start)
			part.Transparency = if on then low else high
			on = not on
			task.wait(math.clamp(left / 6, 0.06, 0.22))
		end
		if part.Parent then
			part.Transparency = low
		end
	end)
end

-- Big readable warning circle: dark edge, pulsing body, a fill that grows to the edge as time runs out, "!".
local function warnDisc(centre: Vector3, radius: number, seconds: number, color: Color3, keep: number)
	local edge = disc(centre, radius + 0.5, Color3.new(0.12, 0.02, 0), 0.1, 0.06)
	local body = disc(centre, radius, color, 0.45, 0.08)
	local fill = disc(centre, 0.3, EMBER_HOT, 0.2, 0.1)
	tween(fill, seconds, { Size = Vector3.new(0.12, radius * 2, radius * 2) }, Enum.EasingStyle.Linear)
	pulse(body, seconds, 0.25, 0.7)
	label(centre + Vector3.new(0, 3.5, 0), "!", color, 56, seconds + keep)
	later(seconds + keep, edge)
	later(seconds + keep, body)
	later(seconds + keep, fill)
end

-- Rectangle on the floor from `a` to `b`.
local function strip(a: Vector3, b: Vector3, width: number, color: Color3, transparency: number, lift: number): BasePart
	local flatB = Vector3.new(b.X, a.Y, b.Z)
	local length = math.max((flatB - a).Magnitude, 0.1)
	return fxPart({
		Size = Vector3.new(width, 0.12, length),
		CFrame = CFrame.lookAt((a + flatB) / 2 + Vector3.new(0, lift, 0), flatB + Vector3.new(0, lift, 0)),
		Color = color,
		Transparency = transparency,
	})
end

-- ===== camera shake =====

local shakeAmp = 0
local shakeUntil = 0
local shakeLength = 0.0001

local function shake(amp: number, seconds: number)
	local a = if reduced() then amp * 0.2 else amp
	if os.clock() + seconds > shakeUntil or a > shakeAmp then
		shakeAmp = math.max(a, if os.clock() < shakeUntil then shakeAmp else 0)
		shakeUntil = os.clock() + seconds
		shakeLength = seconds
	end
end

local function shakeStep()
	local left = shakeUntil - os.clock()
	if left <= 0 then
		return
	end
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local k = shakeAmp * (left / shakeLength)
	local rx = (math.random() - 0.5) * 2 * math.rad(k)
	local ry = (math.random() - 0.5) * 2 * math.rad(k)
	camera.CFrame = camera.CFrame * CFrame.Angles(rx, ry, 0)
end

-- ===== screen tint (spores) =====

local tint: Frame? = nil
local tintText: TextLabel? = nil

local function buildGui()
	local gui = make("ScreenGui", {
		Name = "CreatureFxGui",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 3,
	})
	tint = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = SPORE,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Visible = false,
	}, gui)
	tintText = make("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.2),
		Size = UDim2.fromOffset(420, 44),
		BackgroundTransparency = 1,
		Text = "SLOWED BY SPORES",
		TextColor3 = SPORE,
		TextStrokeTransparency = 0,
		Font = Enum.Font.GothamBlack,
		TextScaled = true,
		Visible = false,
	}, gui)
	gui.Parent = player:WaitForChild("PlayerGui")
end

type Cloud = { centre: Vector3, radius: number, start: number, spread: number, hold: number }
local clouds: { Cloud } = {}

local function updateTint()
	local root = localRoot()
	local inside = false
	local t = os.clock()
	for i = #clouds, 1, -1 do
		local c = clouds[i]
		if t > c.start + c.spread + c.hold then
			table.remove(clouds, i)
		elseif root then
			local r = c.radius * math.clamp((t - c.start) / c.spread, 0, 1)
			local dy = root.Position.Y - c.centre.Y
			if flatDistance(root.Position, c.centre) <= r and dy > -3 and dy < 14 then
				inside = true
			end
		end
	end
	local f, txt = tint, tintText
	if f and txt then
		f.Visible = inside
		f.BackgroundTransparency = if inside then 0.82 else 1
		txt.Visible = inside
	end
end

-- ===== Cinder Orchid =====

local function orchidCups(model: Model): { BasePart }
	local cups: { BasePart } = {}
	for i = 1, 3 do
		local cup = model:FindFirstChild("Cup" .. i)
		if cup and cup:IsA("BasePart") then
			table.insert(cups, cup)
		end
	end
	return cups
end

local function orchidState(model: Model)
	local state = model:GetAttribute("State")
	local cups = orchidCups(model)
	if state == "Charge" then
		for _, cup in cups do
			local light = cup:FindFirstChildOfClass("PointLight")
			if light then
				tween(light, 0.3, { Brightness = 4, Range = 16 })
			end
			-- a hot halo (local) that swells over the charge
			local halo = fxPart({
				Shape = Enum.PartType.Ball,
				Size = Vector3.new(1, 1, 1),
				CFrame = cup.CFrame,
				Color = EMBER_HOT,
				Transparency = 0.3,
			})
			tween(halo, 0.9, { Size = Vector3.new(3.2, 3.2, 3.2), Transparency = 0.75 })
			later(1.4, halo)
		end
	elseif state == "Idle" or state == "Recover" then
		for _, cup in cups do
			local light = cup:FindFirstChildOfClass("PointLight")
			if light then
				tween(light, 0.6, { Brightness = 0.8, Range = 10 })
			end
		end
	end
end

local function emberFly(from: Vector3, to: Vector3, seconds: number)
	local ball = fxPart({
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.4, 1.4, 1.4),
		CFrame = CFrame.new(from),
		Color = EMBER_HOT,
	})
	make("PointLight", { Color = EMBER, Range = 12, Brightness = 3 }, ball)
	make("ParticleEmitter", {
		Color = ColorSequence.new(EMBER_HOT, DANGER),
		LightEmission = 1,
		Size = NumberSequence.new(1.1, 0),
		Lifetime = NumberRange.new(0.25, 0.45),
		Rate = 70,
		Speed = NumberRange.new(0.5, 2),
		SpreadAngle = Vector2.new(180, 180),
	}, ball)
	local mid = (from + to) / 2 + Vector3.new(0, 10, 0)
	local start = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local p = math.clamp((os.clock() - start) / math.max(seconds, 0.05), 0, 1)
		local a = from:Lerp(mid, p)
		local b = mid:Lerp(to, p)
		if ball.Parent then
			ball.CFrame = CFrame.new(a:Lerp(b, p))
		end
		if p >= 1 then
			conn:Disconnect()
			ball:Destroy()
		end
	end)
end

local function emberImpact(centre: Vector3, radius: number)
	local flash = fxPart({
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(2, 2, 2),
		CFrame = CFrame.new(centre + Vector3.new(0, 1, 0)),
		Color = EMBER_HOT,
		Transparency = 0.1,
	})
	tween(flash, 0.35, { Size = Vector3.new(radius * 2.2, radius * 2.2, radius * 2.2), Transparency = 1 })
	later(0.5, flash)
	local scorch = disc(centre, radius, Color3.fromRGB(40, 16, 8), 0.35, 0.05)
	tween(scorch, 2.5, { Transparency = 1 }, Enum.EasingStyle.Linear)
	later(2.6, scorch)
	local sparkHolder = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(centre + Vector3.new(0, 0.5, 0)), Transparency = 1 })
	local sparks = make("ParticleEmitter", {
		Color = ColorSequence.new(EMBER_HOT, EMBER),
		LightEmission = 1,
		Size = NumberSequence.new(0.5, 0),
		Lifetime = NumberRange.new(0.4, 0.9),
		Rate = 0,
		Speed = NumberRange.new(12, 24),
		SpreadAngle = Vector2.new(70, 70),
		Acceleration = Vector3.new(0, -30, 0),
		EmissionDirection = Enum.NormalId.Top,
	}, sparkHolder)
	sparks:Emit(28)
	later(1.2, sparkHolder)
	sound(SOUND_BOOM, centre, 0.5, 1.6)
	local root = localRoot()
	if root and (root.Position - centre).Magnitude < radius + 10 then
		shake(1.2, 0.25)
	end
end

local function onOrchidMark(model: Model, centres: { Vector3 }, radius: number, seconds: number)
	for _, c in centres do
		warnDisc(c, radius, seconds, EMBER, 0.45)
	end
	local pivot = model.PrimaryPart
	sound(SOUND_BEEP, if pivot then pivot.Position else centres[1], 1, 1.4)
end

local function onOrchidFire(model: Model, centres: { Vector3 }, radius: number, travel: number)
	local cups = orchidCups(model)
	local pivot = model.PrimaryPart
	local fallback = if pivot then pivot.Position + Vector3.new(0, 7, 0) else centres[1] + Vector3.new(0, 10, 0)
	for i, c in centres do
		local cup = cups[((i - 1) % math.max(#cups, 1)) + 1]
		emberFly(if cup then cup.Position else fallback, c + Vector3.new(0, 0.5, 0), travel)
		task.delay(travel, function()
			emberImpact(c, radius)
		end)
	end
	sound(SOUND_SWOOSH, fallback, 0.8, 0.8)
end

-- Flames on burning characters (CinderBurnUntil, set by the server for a short burn).
local burning: { [Model]: Instance } = {}
local function updateBurns()
	local t = serverNow()
	local seen: { [Model]: boolean } = {}
	local function check(model: Instance)
		if not model:IsA("Model") then
			return
		end
		local untilAt = model:GetAttribute("CinderBurnUntil")
		if typeof(untilAt) == "number" and untilAt > t then
			seen[model] = true
			if burning[model] == nil then
				local root = model:FindFirstChild("HumanoidRootPart")
				if root then
					burning[model] = make("ParticleEmitter", {
						Name = "CinderBurn",
						Color = ColorSequence.new(EMBER_HOT, DANGER),
						LightEmission = 1,
						Size = NumberSequence.new(1.6, 0),
						Lifetime = NumberRange.new(0.3, 0.6),
						Rate = 40,
						Speed = NumberRange.new(2, 5),
						SpreadAngle = Vector2.new(25, 25),
						Acceleration = Vector3.new(0, 8, 0),
					}, root)
				end
			end
		end
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			check(p.Character)
		end
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, b in bots:GetChildren() do
			check(b)
		end
	end
	for model, emitter in burning do
		if not seen[model] then
			emitter:Destroy()
			burning[model] = nil
		end
	end
end

-- ===== Choir Moss =====

type MossView = { model: Model, tubes: { BasePart } }
local mosses: { [Model]: MossView } = {}

local function mossState(view: MossView)
	local state = view.model:GetAttribute("State")
	if state == "Swell" then
		for i, tube in view.tubes do
			task.delay(i * 0.04, function()
				if tube.Parent then
					local halo = fxPart({
						Shape = Enum.PartType.Ball,
						Size = Vector3.new(0.8, 0.8, 0.8),
						CFrame = CFrame.new(tube.Position + Vector3.new(0, tube.Size.X / 2, 0)),
						Color = if i % 3 == 0 then SPORE_ALT else SPORE,
						Transparency = 0.2,
					})
					tween(halo, 1.1, { Size = Vector3.new(3, 3, 3), Transparency = 1 })
					later(1.2, halo)
				end
			end)
		end
	end
end

local function onMossSwell(model: Model, seconds: number)
	local pivot = model.PrimaryPart
	if pivot == nil then
		return
	end
	local radius = model:GetAttribute("CloudRadius")
	local r = if typeof(radius) == "number" then radius else 20
	local centre = pivot.Position
	local edge = disc(centre, r + 0.6, SPORE_ALT, 0.35, 0.06)
	local inner = disc(centre, r, Color3.fromRGB(10, 30, 20), 0.55, 0.08)
	pulse(edge, seconds, 0.15, 0.7)
	label(centre + Vector3.new(0, 9, 0), "SPORES!", SPORE, 44, seconds)
	later(seconds + 0.2, edge)
	later(seconds + 0.2, inner)
	sound(SOUND_BEEP, centre, 0.9, 0.7)
end

local function onMossCloud(_model: Model, centre: Vector3, radius: number, spread: number, hold: number)
	table.insert(clouds, { centre = centre, radius = radius, start = os.clock(), spread = spread, hold = hold })
	local height = 12
	local volume = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(height, 2, 2),
		CFrame = CFrame.new(centre + Vector3.new(0, height / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)),
		Color = SPORE,
		Material = Enum.Material.ForceField,
		Transparency = 0.2,
	})
	local floor = disc(centre, 1, Color3.fromRGB(40, 90, 60), 0.4, 0.07)
	tween(volume, spread, { Size = Vector3.new(height, radius * 2, radius * 2) }, Enum.EasingStyle.Sine)
	tween(floor, spread, { Size = Vector3.new(0.12, radius * 2, radius * 2) }, Enum.EasingStyle.Sine)
	local emitterBox = fxPart({
		Size = Vector3.new(radius * 2, height, radius * 2),
		CFrame = CFrame.new(centre + Vector3.new(0, height / 2, 0)),
		Transparency = 1,
	})
	local emitter = make("ParticleEmitter", {
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		Color = ColorSequence.new(SPORE, SPORE_ALT),
		LightEmission = 0.35,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, 0.55),
			NumberSequenceKeypoint.new(1, 1),
		}),
		Size = NumberSequence.new(4, 7),
		Lifetime = NumberRange.new(2, 3),
		Rate = math.clamp(radius * 2.5, 15, 70),
		Speed = NumberRange.new(0.3, 1.2),
		RotSpeed = NumberRange.new(-20, 20),
		Rotation = NumberRange.new(0, 360),
	}, emitterBox)
	task.delay(spread + hold, function()
		emitter.Enabled = false
		tween(volume, 0.8, { Transparency = 1 })
		tween(floor, 0.8, { Transparency = 1 })
	end)
	later(spread + hold + 3.2, emitterBox)
	later(spread + hold + 1, volume)
	later(spread + hold + 1, floor)
	sound(SOUND_SWOOSH, centre, 0.9, 0.5)
end

-- Stalks: a local pulsing shell (never touches the server part) and a health bar once hurt.
type StalkView = { part: BasePart, shell: BasePart, bar: BillboardGui, fill: Frame, conns: { RBXScriptConnection } }
local stalks: { [BasePart]: StalkView } = {}

local function stalkRefresh(view: StalkView)
	local broken = view.part:GetAttribute("Broken") == true
	local hp = view.part:GetAttribute("StalkHP")
	local maxHp = view.part:GetAttribute("StalkMaxHP")
	if broken then
		view.shell.Transparency = 1
		view.bar.Enabled = false
		return
	end
	if typeof(hp) == "number" and typeof(maxHp) == "number" and maxHp > 0 then
		view.fill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
		view.bar.Enabled = hp < maxHp
	end
end

local function bindStalk(part: Instance)
	if not part:IsA("BasePart") or stalks[part] then
		return
	end
	local shell = fxPart({
		Size = part.Size + Vector3.new(0.8, 0.6, 0.8),
		CFrame = part.CFrame,
		Color = SPORE,
		Material = Enum.Material.ForceField,
		Transparency = 0.4,
	})
	local bar = make("BillboardGui", {
		Size = UDim2.fromOffset(90, 12),
		StudsOffset = Vector3.new(0, part.Size.Y / 2 + 1.5, 0),
		AlwaysOnTop = true,
		MaxDistance = 90,
		Enabled = false,
		Adornee = part,
	}, shell)
	local back = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, bar)
	local fill = make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = SPORE,
		BorderSizePixel = 0,
	}, back)
	local view: StalkView = { part = part, shell = shell, bar = bar, fill = fill, conns = {} }
	stalks[part] = view
	local wasBroken = part:GetAttribute("Broken") == true
	table.insert(view.conns, part.AttributeChanged:Connect(function()
		local broken = part:GetAttribute("Broken") == true
		if wasBroken and not broken then
			-- regrow
			shell.Size = Vector3.new(0.4, 0.4, 0.4)
			shell.Transparency = 0.4
			tween(shell, 0.8, { Size = part.Size + Vector3.new(0.8, 0.6, 0.8) }, Enum.EasingStyle.Back)
		end
		wasBroken = broken
		stalkRefresh(view)
	end))
	stalkRefresh(view)
end

local function unbindStalk(part: Instance)
	local view = stalks[part :: BasePart]
	if view then
		for _, c in view.conns do
			c:Disconnect()
		end
		view.shell:Destroy()
		stalks[part :: BasePart] = nil
	end
end

local function onStalkBreak(part: BasePart)
	if typeof(part) ~= "Instance" or not part:IsA("BasePart") then
		return
	end
	for i = 1, 8 do
		local shard = fxPart({
			Size = Vector3.new(0.5, 1.4, 0.5),
			CFrame = part.CFrame * CFrame.new(0, (i - 4) * 0.8, 0),
			Color = if i % 2 == 0 then SPORE else SPORE_ALT,
		})
		local dir = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5).Unit
		tween(shard, 0.7, {
			CFrame = shard.CFrame * CFrame.new(dir * 6) * CFrame.Angles(math.random() * 3, math.random() * 3, 0),
			Transparency = 1,
		})
		later(0.8, shard)
	end
	local flash = fxPart({ Shape = Enum.PartType.Ball, Size = Vector3.new(2, 2, 2), CFrame = part.CFrame, Color = SPORE, Transparency = 0.2 })
	tween(flash, 0.4, { Size = Vector3.new(7, 7, 7), Transparency = 1 })
	later(0.5, flash)
	label(part.Position + Vector3.new(0, part.Size.Y / 2 + 2, 0), "STALK BROKEN", SPORE, 26, 1.4)
	sound(SOUND_BOOM, part.Position, 0.4, 2.4)
end

-- ===== Cloister Husk =====

type HuskView = {
	model: Model,
	body: Motor6D?,
	armL: Motor6D?,
	armR: Motor6D?,
	crack: BasePart?,
	shell: BasePart?,
	weakTag: BasePart?,
	bar: BillboardGui?,
	barFill: Frame?,
	barText: TextLabel?,
	flinchAt: number,
	crumbled: boolean,
	conns: { RBXScriptConnection },
	fx: { Instance },
	-- Bone clips (rigged Tripo mesh, CreatureAnim.cloister_husk); when set, the Motor6D poses are skipped.
	bones: any?,
	boneVisual: Model?,
	boneCheckAt: number,
	boneBase: string?,
	lastPivot: Vector3?,
	groundSpeed: number,
}
local husks: { [Model]: HuskView } = {}

-- Husk state -> bone clip, played once when the state starts.
local HUSK_STATE_CLIPS: { [string]: string } = {
	Alert = "roar",
	Rear = "slam", -- the chop clip covers the wind-up and the slam; sped to fit Rear + Slam
}

local function tryHuskBones(view: HuskView): boolean
	if view.bones then
		return true
	end
	if os.clock() < view.boneCheckAt then
		return false
	end
	view.boneCheckAt = os.clock() + 1
	local bone = view.model:FindFirstChildWhichIsA("Bone", true)
	if bone == nil then
		return false
	end
	local visual = bone:FindFirstAncestorWhichIsA("Model") or view.model
	view.boneVisual = visual
	view.bones = BoneClipPlayer.new(visual, "cloister_husk")
	-- The rig is posed by bones now: leave the placeholder joints at rest.
	for _, motor in { view.body, view.armL, view.armR } do
		if motor then
			motor.Transform = CFrame.identity
		end
	end
	return true
end

local function huskBoneState(view: HuskView)
	local bones = view.bones
	if bones == nil then
		return
	end
	local state = view.model:GetAttribute("State")
	local clip = if type(state) == "string" then HUSK_STATE_CLIPS[state] else nil
	if clip == nil then
		return
	end
	local info = BoneClipPlayer.clipInfo("cloister_husk", clip)
	local speed = 1
	local duration = view.model:GetAttribute("StateDuration")
	if info and clip == "slam" and typeof(duration) == "number" and duration > 0 then
		local slam = CreatureConfig.Husk.SlamTravelSeconds or 0.55
		speed = math.clamp(info.length / (duration + slam), 0.8, 4)
	end
	bones:play(clip, { fade = 0.12, speed = speed })
end

local function stepHuskBones(view: HuskView, dt: number)
	local bones = view.bones
	local pivot = view.model:GetPivot().Position
	if view.lastPivot and dt > 0 then
		local flat = Vector3.new(pivot.X - view.lastPivot.X, 0, pivot.Z - view.lastPivot.Z).Magnitude / dt
		view.groundSpeed += (math.min(flat, 100) - view.groundSpeed) * (1 - math.exp(-dt * 6))
	end
	view.lastPivot = pivot
	local want = if view.groundSpeed > 1.5 then "walk" else "idle"
	if want ~= view.boneBase then
		-- Fade the outgoing base out explicitly so loops never stack (whatever priority the clips carry).
		if view.boneBase then
			bones:stop(view.boneBase, 0.3)
		end
		bones:play(want, { fade = 0.3 })
		view.boneBase = want
	end
	if want == "walk" then
		local info = BoneClipPlayer.clipInfo("cloister_husk", "walk")
		local scale = (view.boneVisual or view.model):GetScale()
		if info and info.rootSpeed > 0 and scale > 0 then
			bones:setSpeed("walk", math.clamp(view.groundSpeed / (info.rootSpeed * scale), 0.4, 2.5))
		end
	end
end

local function easeOut(p: number): number
	return 1 - (1 - p) * (1 - p)
end

local function clearHuskFx(view: HuskView)
	for _, inst in view.fx do
		inst:Destroy()
	end
	table.clear(view.fx)
end

local function hideHusk(view: HuskView, rubble: boolean)
	view.crumbled = true
	local visual = view.model:FindFirstChild("Visual")
	if visual == nil then
		return
	end
	for _, d in visual:GetDescendants() do
		if d:IsA("BasePart") then
			if rubble and d.Transparency < 1 and d.Size.Magnitude > 0.8 then
				local chunk = fxPart({
					Size = d.Size * 0.9,
					CFrame = d.CFrame,
					Color = d.Color,
					Material = d.Material,
				})
				local fall = d.Position.Y - view.model:GetPivot().Position.Y
				local drift = Vector3.new(math.random() - 0.5, 0, math.random() - 0.5) * 6
				tween(chunk, 0.9 + math.random() * 0.4, {
					CFrame = CFrame.new(d.Position + drift - Vector3.new(0, math.max(fall - d.Size.Y / 2, 0), 0))
						* CFrame.Angles(math.random() * 2, math.random() * 2, math.random() * 2),
				}, Enum.EasingStyle.Bounce)
				task.delay(4, function()
					if chunk.Parent then
						tween(chunk, 1.2, { Transparency = 1 })
					end
				end)
				later(5.4, chunk)
			end
			d.LocalTransparencyModifier = 1
		elseif d:IsA("PointLight") then
			d.Enabled = false
		end
	end
	if view.shell then
		view.shell.Transparency = 1
	end
	if view.bar then
		view.bar.Enabled = false
	end
end

local function huskBar(view: HuskView)
	local bar, fill, text = view.bar, view.barFill, view.barText
	if not (bar and fill and text) then
		return
	end
	local hp = view.model:GetAttribute("Health")
	local maxHp = view.model:GetAttribute("MaxHealth")
	if typeof(hp) == "number" and typeof(maxHp) == "number" and maxHp > 0 then
		fill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
		text.Text = string.format("CLOISTER HUSK  %d / %d", math.max(0, math.floor(hp)), math.floor(maxHp))
	end
end

local function paintSlamLine(view: HuskView, seconds: number)
	local from = view.model:GetAttribute("SlamFrom")
	local to = view.model:GetAttribute("SlamTo")
	local width = view.model:GetAttribute("SlamWidth")
	if typeof(from) ~= "Vector3" or typeof(to) ~= "Vector3" or typeof(width) ~= "number" then
		return
	end
	local edge = strip(from, to, width + 1, Color3.new(0.15, 0, 0), 0.1, 0.06)
	local body = strip(from, to, width, DANGER, 0.4, 0.08)
	pulse(body, seconds, 0.2, 0.7)
	-- fill creeps from the husk toward the far end as the wind-up runs out
	local dir = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local length = dir.Magnitude
	local fill = strip(from, from + dir.Unit * 0.2, width * 0.6, EMBER_HOT, 0.25, 0.1)
	local startCf = fill.CFrame
	local step = os.clock()
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		local p = math.clamp((os.clock() - step) / seconds, 0, 1)
		if fill.Parent == nil or p >= 1 then
			conn:Disconnect()
			return
		end
		local l = math.max(length * p, 0.2)
		fill.Size = Vector3.new(width * 0.6, 0.12, l)
		fill.CFrame = startCf.Rotation + (from + dir.Unit * (l / 2) + Vector3.new(0, 0.1, 0))
	end)
	table.insert(view.fx, edge)
	table.insert(view.fx, body)
	table.insert(view.fx, fill)
	table.insert(view.fx, label((from + to) / 2 + Vector3.new(0, 4, 0), "SLAM!", DANGER, 50, seconds + 0.6))
	-- dodge lane: green SAFE
	local dcf = view.model:GetAttribute("DodgeCFrame")
	local dsize = view.model:GetAttribute("DodgeSize")
	if typeof(dcf) == "CFrame" and typeof(dsize) == "Vector3" then
		local safe = fxPart({
			Size = Vector3.new(dsize.X, 0.12, dsize.Z),
			CFrame = dcf + Vector3.new(0, 0.1, 0),
			Color = SAFE,
			Transparency = 0.35,
		})
		pulse(safe, seconds, 0.2, 0.55)
		table.insert(view.fx, safe)
		table.insert(view.fx, label(dcf.Position + Vector3.new(0, 4, 0), "SAFE", SAFE, 46, seconds + 0.6))
	end
	for _, inst in view.fx do
		later(seconds + 0.7, inst)
	end
	sound(SOUND_BEEP, from, 1, 0.55)
end

local function onHuskSlam(model: Model, from: Vector3, to: Vector3, width: number, travel: number)
	local dir = Vector3.new(to.X - from.X, 0, to.Z - from.Z)
	local length = dir.Magnitude
	if length < 0.5 then
		return
	end
	local unit = dir.Unit
	local wall = fxPart({
		Size = Vector3.new(width + 1, 3.2, 1.6),
		CFrame = CFrame.lookAt(from + Vector3.new(0, 1.6, 0), from + unit + Vector3.new(0, 1.6, 0)),
		Color = EMBER,
		Transparency = 0.15,
	})
	make("ParticleEmitter", {
		Color = ColorSequence.new(Color3.fromRGB(140, 120, 100)),
		Size = NumberSequence.new(2.5, 5),
		Transparency = NumberSequence.new(0.3, 1),
		Lifetime = NumberRange.new(0.6, 1.1),
		Rate = 60,
		Speed = NumberRange.new(3, 7),
		SpreadAngle = Vector2.new(60, 60),
		EmissionDirection = Enum.NormalId.Top,
	}, wall)
	tween(wall, travel, { CFrame = CFrame.lookAt(to + Vector3.new(0, 1.6, 0), to + unit + Vector3.new(0, 1.6, 0)) }, Enum.EasingStyle.Linear)
	task.delay(travel, function()
		if wall.Parent then
			tween(wall, 0.3, { Transparency = 1, Size = Vector3.new(width + 1, 0.4, 1.6) })
		end
	end)
	later(travel + 1.2, wall)
	-- crack left behind, popping rocks along the line
	local crack = strip(from, to, width * 0.35, Color3.fromRGB(30, 12, 6), 0.2, 0.09)
	tween(crack, 3, { Transparency = 1 }, Enum.EasingStyle.Linear)
	later(3.1, crack)
	local steps = math.floor(length / 3)
	for i = 0, steps do
		local along = i * 3
		task.delay(travel * (along / length), function()
			local side = (math.random() - 0.5) * width
			local perp = Vector3.new(-unit.Z, 0, unit.X)
			local base = from + unit * along + perp * side
			local rock = fxPart({
				Size = Vector3.new(1, 1, 1) * (0.8 + math.random() * 1.4),
				CFrame = CFrame.new(base - Vector3.new(0, 1, 0)) * CFrame.Angles(math.random() * 3, math.random() * 3, 0),
				Color = STONE,
				Material = Enum.Material.Rock,
			})
			tween(rock, 0.18, { CFrame = CFrame.new(base + Vector3.new(0, 2.4, 0)) * CFrame.Angles(math.random() * 3, math.random() * 3, 0) })
			task.delay(0.2, function()
				if rock.Parent then
					tween(rock, 0.5, { CFrame = CFrame.new(base + Vector3.new(0, 0.3, 0)), Transparency = 1 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
				end
			end)
			later(0.8, rock)
		end)
	end
	sound(SOUND_BOOM, from, 1, 0.5)
	local root = localRoot()
	if root then
		-- distance from the line segment
		local rel = root.Position - from
		local along = math.clamp(rel.X * unit.X + rel.Z * unit.Z, 0, length)
		local nearest = from + unit * along
		local d = flatDistance(root.Position, nearest)
		if d < 40 then
			shake(math.clamp(3.5 * (1 - d / 40), 0.4, 3.5), 0.55)
		end
	end
	local view = husks[model]
	if view then
		view.flinchAt = 0
	end
end

local function onHuskCrumble(model: Model)
	local view = husks[model]
	local pivot = model:GetPivot().Position
	local dust = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(pivot + Vector3.new(0, 3, 0)), Transparency = 1 })
	local e = make("ParticleEmitter", {
		Color = ColorSequence.new(Color3.fromRGB(150, 140, 125)),
		Size = NumberSequence.new(4, 9),
		Transparency = NumberSequence.new(0.2, 1),
		Lifetime = NumberRange.new(1.2, 2.2),
		Rate = 0,
		Speed = NumberRange.new(4, 12),
		SpreadAngle = Vector2.new(180, 60),
	}, dust)
	e:Emit(40)
	later(3, dust)
	label(pivot + Vector3.new(0, 15, 0), "HUSK DOWN", CRACK, 48, 2.5)
	sound(SOUND_BOOM, pivot, 1, 0.4)
	local root = localRoot()
	if root and (root.Position - pivot).Magnitude < 60 then
		shake(2.5, 0.8)
	end
	if view and not view.crumbled then
		hideHusk(view, true)
	end
end

local function huskState(view: HuskView)
	local state = view.model:GetAttribute("State")
	local duration = view.model:GetAttribute("StateDuration")
	if state == "Rear" and typeof(duration) == "number" then
		clearHuskFx(view)
		paintSlamLine(view, duration)
		sound(SOUND_SWOOSH, view.model:GetPivot().Position, 0.8, 0.5)
	elseif state == "Crumbled" and not view.crumbled then
		hideHusk(view, false) -- the HuskCrumble remote brings the rubble; this covers a missed remote
	end
	huskBar(view)
end

local function bindHusk(model: Instance)
	if not model:IsA("Model") or husks[model] then
		return
	end
	local function motor(name: string): Motor6D?
		local m = model:FindFirstChild(name, true)
		return if m and m:IsA("Motor6D") then m else nil
	end
	local crack = model:FindFirstChild("ChestCrack", true)
	local view: HuskView = {
		model = model,
		body = motor("BodyJoint"),
		armL = motor("ArmLJoint"),
		armR = motor("ArmRJoint"),
		crack = if crack and crack:IsA("BasePart") then crack else nil,
		flinchAt = 0,
		crumbled = false,
		conns = {},
		fx = {},
		bones = nil,
		boneVisual = nil,
		boneCheckAt = 0,
		boneBase = nil,
		lastPivot = nil,
		groundSpeed = 0,
	}
	husks[model] = view
	-- weak point shell + tag
	local crackPart = view.crack
	if crackPart then
		local shell = fxPart({
			Size = crackPart.Size + Vector3.new(0.9, 0.9, 0.3),
			CFrame = crackPart.CFrame,
			Color = Color3.fromRGB(255, 240, 200),
			Transparency = 1,
		})
		make("PointLight", { Name = "WeakBlaze", Color = CRACK, Range = 18, Brightness = 0 }, shell)
		local tag = make("BillboardGui", {
			Size = UDim2.fromOffset(200, 44),
			StudsOffset = Vector3.new(0, 2.6, 0),
			AlwaysOnTop = true,
			MaxDistance = 140,
			Enabled = false,
		}, shell)
		make("TextLabel", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Text = "WEAK POINT",
			TextColor3 = CRACK,
			TextStrokeTransparency = 0,
			Font = Enum.Font.GothamBlack,
			TextScaled = true,
		}, tag)
		view.shell = shell
	end
	-- health bar on the body hitbox
	local hitbox = model:FindFirstChild("Hitbox")
	if hitbox and hitbox:IsA("BasePart") then
		local bar = make("BillboardGui", {
			Size = UDim2.fromOffset(260, 34),
			StudsOffset = Vector3.new(0, hitbox.Size.Y / 2 + 2.5, 0),
			AlwaysOnTop = true,
			MaxDistance = 130,
			Adornee = hitbox,
			ResetOnSpawn = false,
		}, player:WaitForChild("PlayerGui"))
		local back = make("Frame", {
			AnchorPoint = Vector2.new(0, 1),
			Position = UDim2.fromScale(0, 1),
			Size = UDim2.new(1, 0, 0, 12),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.25,
			BorderSizePixel = 0,
		}, bar)
		view.barFill = make("Frame", {
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = CRACK,
			BorderSizePixel = 0,
		}, back)
		view.barText = make("TextLabel", {
			Size = UDim2.new(1, 0, 0, 20),
			BackgroundTransparency = 1,
			TextColor3 = Color3.new(1, 1, 1),
			TextStrokeTransparency = 0,
			Font = Enum.Font.GothamBold,
			TextScaled = true,
			Text = "CLOISTER HUSK",
		}, bar)
		view.bar = bar
	end
	local lastSeq = model:GetAttribute("StateSeq")
	local lastHit = model:GetAttribute("HitSeq")
	table.insert(view.conns, model.AttributeChanged:Connect(function(attr: string)
		if attr == "StateSeq" then
			local seq = model:GetAttribute("StateSeq")
			if seq ~= lastSeq then
				lastSeq = seq
				huskState(view)
				huskBoneState(view)
			end
		elseif attr == "Health" or attr == "MaxHealth" then
			huskBar(view)
		elseif attr == "HitSeq" then
			local seq = model:GetAttribute("HitSeq")
			if seq ~= lastHit then
				lastHit = seq
				view.flinchAt = os.clock()
				if view.bones and not view.bones:isPlaying("slam") then
					view.bones:play("hurt", { fade = 0.08 })
				end
				local shell = view.shell
				if shell and model:GetAttribute("LastHitWeak") then
					local spark = fxPart({ Shape = Enum.PartType.Ball, Size = Vector3.new(1, 1, 1), CFrame = shell.CFrame, Color = EMBER_HOT, Transparency = 0.1 })
					tween(spark, 0.25, { Size = Vector3.new(4, 4, 4), Transparency = 1 })
					later(0.3, spark)
				end
			end
		end
	end))
	if model:GetAttribute("State") == "Crumbled" then
		hideHusk(view, false)
	end
	huskBar(view)
end

local function unbindHusk(model: Instance)
	local view = husks[model :: Model]
	if view == nil then
		return
	end
	for _, c in view.conns do
		c:Disconnect()
	end
	if view.bones then
		pcall(function()
			view.bones:destroy()
		end)
		view.bones = nil
	end
	clearHuskFx(view)
	if view.shell then
		view.shell:Destroy()
	end
	if view.bar then
		view.bar:Destroy()
	end
	husks[model :: Model] = nil
end

-- Pose per frame (local Motor6D.Transform only).
local function animateHusk(view: HuskView, t: number)
	local model = view.model
	local state = model:GetAttribute("State")
	local endsAt = model:GetAttribute("StateEndsAt")
	local duration = model:GetAttribute("StateDuration")
	local p = 1
	if typeof(endsAt) == "number" and typeof(duration) == "number" and duration > 0 then
		p = math.clamp(1 - (endsAt - serverNow()) / duration, 0, 1)
	end
	local lean = 0 -- degrees, + = back
	local arms = 0 -- degrees about X, negative = raised
	local twist = math.sin(t * 0.8) * 2
	if state == "Rear" then
		local e = easeOut(p)
		lean = 20 * e
		arms = -165 * e
		twist = 0
	elseif state == "Slam" then
		local q = math.clamp(p * 4, 0, 1)
		lean = 20 - 48 * q
		arms = -165 + 150 * q
		twist = 0
	elseif state == "Recover" then
		lean = -22 + 6 * math.sin(t * 2)
		arms = -10
		twist = 0
	elseif state == "Alert" then
		lean = -6
		arms = -20
	else
		lean = math.sin(t * 1.3) * 2
		arms = math.sin(t * 1.1) * 3
	end
	local flinch = os.clock() - view.flinchAt
	local jolt = if flinch < 0.15 then (1 - flinch / 0.15) * 4 else 0
	if view.body then
		view.body.Transform = CFrame.Angles(math.rad(lean + jolt), math.rad(twist), 0)
	end
	if view.armL then
		view.armL.Transform = CFrame.Angles(math.rad(arms), 0, math.rad(-6))
	end
	if view.armR then
		view.armR.Transform = CFrame.Angles(math.rad(arms), 0, math.rad(6))
	end
	-- weak point blaze while WeakOpen
	local shell, crack = view.shell, view.crack
	if shell and crack and not view.crumbled then
		shell.CFrame = crack.CFrame
		local open = model:GetAttribute("WeakOpen") == true
		local blaze = shell:FindFirstChild("WeakBlaze") :: PointLight?
		local tag = shell:FindFirstChildOfClass("BillboardGui") :: BillboardGui?
		if open then
			shell.Transparency = 0.15 + 0.25 * (0.5 + 0.5 * math.sin(t * 12))
			if blaze then
				blaze.Brightness = 3 + math.sin(t * 12)
			end
		else
			shell.Transparency = 1
			if blaze then
				blaze.Brightness = 0
			end
		end
		if tag then
			tag.Enabled = open
		end
	end
end

-- ===== moss / orchid binding =====

local orchidConns: { [Model]: RBXScriptConnection } = {}

local function bindOrchid(model: Instance)
	if not model:IsA("Model") or orchidConns[model] then
		return
	end
	local last = model:GetAttribute("StateSeq")
	orchidConns[model] = model:GetAttributeChangedSignal("StateSeq"):Connect(function()
		local seq = model:GetAttribute("StateSeq")
		if seq ~= last then
			last = seq
			orchidState(model)
		end
	end)
end

local function unbindOrchid(model: Instance)
	local c = orchidConns[model :: Model]
	if c then
		c:Disconnect()
		orchidConns[model :: Model] = nil
	end
end

local mossConns: { [Model]: RBXScriptConnection } = {}

local function bindMoss(model: Instance)
	if not model:IsA("Model") or mosses[model] then
		return
	end
	local view: MossView = { model = model, tubes = {} }
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Name == "Tube" then
			table.insert(view.tubes, d)
		end
	end
	mosses[model] = view
	local last = model:GetAttribute("StateSeq")
	mossConns[model] = model:GetAttributeChangedSignal("StateSeq"):Connect(function()
		local seq = model:GetAttribute("StateSeq")
		if seq ~= last then
			last = seq
			mossState(view)
		end
	end)
end

local function unbindMoss(model: Instance)
	local c = mossConns[model :: Model]
	if c then
		c:Disconnect()
		mossConns[model :: Model] = nil
	end
	mosses[model :: Model] = nil
end

local function watchTag(tag: string, bind: (Instance) -> (), unbind: (Instance) -> ())
	CollectionService:GetInstanceAddedSignal(tag):Connect(bind)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(unbind)
	for _, inst in CollectionService:GetTagged(tag) do
		task.spawn(bind, inst)
	end
end

-- ===== remote =====

local function vecList(v: any): { Vector3 }?
	if typeof(v) ~= "table" then
		return nil
	end
	local out: { Vector3 } = {}
	for _, item in v do
		if typeof(item) == "Vector3" then
			table.insert(out, item)
		end
	end
	return if #out > 0 then out else nil
end

local function num(v: any, fallback: number): number
	return if typeof(v) == "number" and v == v then v else fallback
end

local function onFx(kind: any, a: any, b: any, c: any, d: any, e: any)
	if kind == FX.StalkBreak then
		onStalkBreak(a)
		return
	end
	if typeof(a) ~= "Instance" or not a:IsA("Model") then
		return
	end
	local model = a :: Model
	if kind == FX.OrchidMark then
		local list = vecList(b)
		if list then
			onOrchidMark(model, list, num(c, 5), num(d, 1))
		end
	elseif kind == FX.OrchidFire then
		local list = vecList(b)
		if list then
			onOrchidFire(model, list, num(c, 5), num(d, 0.35))
		end
	elseif kind == FX.MossSwell then
		onMossSwell(model, num(b, 1.2))
	elseif kind == FX.MossCloud then
		if typeof(b) == "Vector3" then
			onMossCloud(model, b, num(c, 20), num(d, 1.5), num(e, 5))
		end
	elseif kind == FX.HuskSlam then
		if typeof(b) == "Vector3" and typeof(c) == "Vector3" then
			onHuskSlam(model, b, c, num(d, 6), num(e, 0.5))
		end
	elseif kind == FX.HuskCrumble then
		onHuskCrumble(model)
	end
end

-- ===== lifecycle =====

function CreatureFxController.init()
	fxRoot = Instance.new("Folder")
	fxRoot.Name = "CreatureFxLocal"
	fxRoot.Parent = workspace
	buildGui()
	Net.event("CreatureFx").OnClientEvent:Connect(onFx)
end

function CreatureFxController.start()
	watchTag("CinderOrchid", bindOrchid, unbindOrchid)
	watchTag("ChoirMoss", bindMoss, unbindMoss)
	watchTag("ChoirMossStalk", bindStalk, unbindStalk)
	watchTag("CloisterHusk", bindHusk, unbindHusk)
	RunService:BindToRenderStep("CreatureFxShake", Enum.RenderPriority.Camera.Value + 4, shakeStep)
	local acc = 0
	RunService.RenderStepped:Connect(function(dt: number)
		local t = os.clock()
		local root = localRoot()
		for _, view in husks do
			if view.model.Parent and not view.crumbled then
				local near = root == nil or (root.Position - view.model:GetPivot().Position).Magnitude < 260
				if tryHuskBones(view) then
					stepHuskBones(view, dt) -- BoneClipPlayer does its own distance cut-off
				elseif near then
					animateHusk(view, t)
				end
			end
		end
		acc += dt
		if acc >= 0.2 then
			acc = 0
			updateBurns()
			updateTint()
		end
	end)
end

return CreatureFxController
