--!strict
-- [Bellvine] Monastery greenhouse trap on the client (server: Systems/BellvineSystem; docs/blackline/ENCOUNTERS.md).
-- Effects only; every timer, hit, hold and rescue decision is on the server.
--   * Plant (tag "BellvinePlant"): follows the replicated State attribute. Chime = bell shake, rings and
--     sound; Sweep = the head swings round with a low glowing blade and trail; Recover = droop;
--     GrabWindup = lean back and two rings; GrabWarn = a root-shaped warning painted at GrabAt that fills
--     in over the warning; GrabClose = roots snap up; Exposed = drooped head with the stem lit up.
--   * Cage (tag "BellvineCage"): bars grow up out of the floor; knots (tag "BellvineKnot") pulse and their
--     Cut Roots prompt is enabled only for teammates of the held player (the server checks anyway).
--   * Held local player (Player attribute BellvineHeldUntil): "Trapped · 20s" countdown, a large
--     CALL FOR HELP button (mouse with Alt to free the cursor, touch, H, gamepad Y), jumping disabled
--     (the server anchors the body; the camera still turns). BellvineInvite opens Roblox's friend invite.
--   * Teammates: BellvineRescuePing shows a "RESCUE AT GREENHOUSE" waypoint until the trap ends.
--   * [BellvineV2] (src/shared/Encounters/BellvineConfig.luau): the head and stems turn toward ObjectValue
--     "Focus" (or the grab footprint / lunge lane while those run); Alert = head snap + one ring; HitSeq =
--     flinch; Chime2 = one red ring before the reverse sweep (SweepDir -1); LungeWindup = a big lane painted
--     on the floor that fills toward the far end; Lunge = the whip; EruptSeq = an ember disc filling under a
--     player who stood still, then a root burst. Fury brightens the clappers and adds a tremble. All
--     warnings read with the sound off (shape + colour + flash).

local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local Config = require(Shared:WaitForChild("Config"))
local Net = require(Shared:WaitForChild("Net"))

local BellvineConfig = require(Shared:WaitForChild("Encounters"):WaitForChild("BellvineConfig"))

local B = Config.Bellvine
local player = Players.LocalPlayer
local TURN_RATE = math.rad(220) -- [BellvineV2] head turn speed toward the focus (radians / s)
local SNAP_RATE = math.rad(720) -- during Alert / lunge windup

local BellvineController = {}

type SoundSpec = { Id: string, Volume: number, Speed: number }

type PlantView = {
	model: Model,
	head: Model?,
	rest: CFrame?,
	base: CFrame,
	pose: CFrame,
	target: CFrame,
	state: string,
	stateStart: number,
	stateDuration: number,
	fx: { Instance },
	stems: { { part: BasePart, color: Color3, material: Enum.Material, rest: CFrame } },
	conns: { RBXScriptConnection },
	-- [BellvineV2]
	t: any, -- BellvineConfig.resolve(Variant): merged tuning (colours, lunge width, ...)
	yaw: number,
	flinchAt: number,
	clapperLights: { PointLight },
}

local plants: { [Model]: PlantView } = {}

local function serverNow(): number
	return workspace:GetServerTimeNow()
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

local function playSound(spec: SoundSpec, at: Vector3?, parent: Instance?)
	local holder: Instance
	local temp: BasePart? = nil
	if parent then
		holder = parent
	else
		temp = make("Part", {
			Anchored = true,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Transparency = 1,
			Size = Vector3.new(0.2, 0.2, 0.2),
			CFrame = CFrame.new(at or Vector3.zero),
		}, workspace.CurrentCamera)
		holder = temp :: BasePart
	end
	local sound = make("Sound", {
		SoundId = spec.Id,
		Volume = spec.Volume,
		PlaybackSpeed = spec.Speed,
		RollOffMinDistance = 10,
		RollOffMaxDistance = 140,
	}, holder)
	sound:Play()
	task.delay(4, function()
		sound:Destroy()
		if temp then
			temp:Destroy()
		end
	end)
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
	p.Parent = workspace.CurrentCamera
	return p
end

local function tween(inst: Instance, seconds: number, goal: { [string]: any }, style: Enum.EasingStyle?)
	local t = TweenService:Create(
		inst,
		TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
		goal
	)
	t:Play()
	return t
end

local function clearFx(view: PlantView)
	for _, inst in view.fx do
		inst:Destroy()
	end
	table.clear(view.fx)
end

local function bellPosition(view: PlantView): Vector3
	local bell = if view.head then view.head:FindFirstChild("Bell") else nil
	if bell and bell:IsA("BasePart") then
		return bell.Position
	end
	return view.base.Position + Vector3.new(0, 8, 0)
end

-- One bell ring: sound plus an expanding glow shell around the bell.
local function ring(view: PlantView, color: Color3?)
	local at = bellPosition(view)
	playSound(B.BellSound :: SoundSpec, at)
	for i = 0, 1 do
		task.delay(i * 0.12, function()
			local shell = fxPart({
				Shape = Enum.PartType.Ball,
				Size = Vector3.new(3, 3, 3),
				CFrame = CFrame.new(at),
				Color = color or view.t.ClapperColor,
				Transparency = 0.45,
				Material = Enum.Material.ForceField,
			})
			tween(shell, 0.55, { Size = Vector3.new(11, 11, 11), Transparency = 1 })
			task.delay(0.6, function()
				shell:Destroy()
			end)
		end)
	end
end

local function setStemsExposed(view: PlantView, on: boolean)
	for _, s in view.stems do
		if on then
			s.part.Material = Enum.Material.Neon
			s.part.Color = Color3.fromRGB(200, 255, 120)
		else
			s.part.Material = s.material
			s.part.Color = s.color
		end
	end
end

-- Root-shaped warning on the floor at `at`: a fading disc that fills in over `duration`, plus bent roots.
local function paintWarning(view: PlantView, at: Vector3, radius: number, duration: number)
	local flat = CFrame.new(at + Vector3.new(0, 0.08, 0)) * CFrame.Angles(0, 0, math.rad(90))
	local outer = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.1, radius * 2, radius * 2),
		CFrame = flat,
		Color = B.WarnColor,
		Transparency = 0.7,
	})
	local fill = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.12, 0.2, 0.2),
		CFrame = flat * CFrame.new(0.02, 0, 0),
		Color = B.WarnColor,
		Transparency = 0.45,
	})
	tween(fill, duration, { Size = Vector3.new(0.12, radius * 2, radius * 2) }, Enum.EasingStyle.Linear)
	table.insert(view.fx, outer)
	table.insert(view.fx, fill)
	for i = 1, 7 do
		local a = (i / 7) * math.pi * 2 + math.random() * 0.3
		local bend = a + (if i % 2 == 0 then 0.35 else -0.35)
		local mid = at + Vector3.new(math.cos(a), 0, math.sin(a)) * radius * 0.5
		local tip = mid + Vector3.new(math.cos(bend), 0, math.sin(bend)) * radius * 0.55
		for _, seg in { { at, mid }, { mid, tip } } do
			local a0, a1 = seg[1] + Vector3.new(0, 0.15, 0), seg[2] + Vector3.new(0, 0.15, 0)
			local root = fxPart({
				Size = Vector3.new(0.35, 0.12, (a1 - a0).Magnitude),
				CFrame = CFrame.lookAt((a0 + a1) / 2, a1),
				Color = B.WarnColor,
				Transparency = 0.15,
			})
			table.insert(view.fx, root)
		end
	end
	-- Pulse the outline.
	task.spawn(function()
		local t0 = os.clock()
		while outer.Parent and os.clock() - t0 < duration + 0.5 do
			outer.Transparency = 0.55 + 0.25 * math.sin((os.clock() - t0) * 14)
			task.wait()
		end
	end)
end

local function snapRoots(at: Vector3, radius: number)
	playSound(B.RootSound :: SoundSpec, at)
	for i = 1, 8 do
		local a = (i / 8) * math.pi * 2
		local foot = at + Vector3.new(math.cos(a), 0, math.sin(a)) * radius * 0.8
		local spike = fxPart({
			Size = Vector3.new(0.5, 0.5, 0.2),
			CFrame = CFrame.lookAt(foot, foot + Vector3.new(0, 1, 0)),
			Color = B.RootColor,
			Material = Enum.Material.Wood,
		})
		tween(spike, 0.15, {
			Size = Vector3.new(0.5, 0.5, 5),
			CFrame = CFrame.lookAt(foot + Vector3.new(0, 2.5, 0), foot + Vector3.new(0, 6, 0)),
		})
		task.delay(0.45, function()
			tween(spike, 0.25, { Transparency = 1 })
			task.delay(0.3, function()
				spike:Destroy()
			end)
		end)
	end
end

local function startSweep(view: PlantView, duration: number, dir: number)
	local radius = (view.model:GetAttribute("SweepRadius") :: number?) or B.SweepRadius
	local color = if dir < 0 then view.t.ReverseColor else view.t.SweepColor
	local blade = fxPart({ Size = Vector3.new(0.35, 0.9, radius), Color = color, Transparency = 0.25 })
	local a0 = make("Attachment", { Position = Vector3.new(0, -0.4, -radius / 2) }, blade)
	local a1 = make("Attachment", { Position = Vector3.new(0, 0.4, -radius / 2) }, blade)
	make("Trail", {
		Attachment0 = a0,
		Attachment1 = a1,
		Lifetime = 0.3,
		Color = ColorSequence.new(color),
		Transparency = NumberSequence.new(0.2, 1),
		LightEmission = 1,
		FaceCamera = true,
	}, blade)
	table.insert(view.fx, blade)
	playSound(B.SweepSound :: SoundSpec, view.base.Position)
	local t0 = os.clock()
	task.spawn(function()
		while blade.Parent and os.clock() - t0 <= duration do
			local alpha = math.clamp((os.clock() - t0) / duration, 0, 1)
			-- Same angle convention as the server hit test: CFrame.Angles(0, a, 0) from the plant's facing.
			blade.CFrame = view.base
				* CFrame.Angles(0, math.rad(360 * alpha * dir), 0)
				* CFrame.new(0, 1.2, -radius / 2)
			RunService.RenderStepped:Wait()
		end
		blade:Destroy()
	end)
end

local function radiusRing(view: PlantView, radius: number, duration: number, color: Color3?)
	local disc = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.08, radius * 2, radius * 2),
		CFrame = view.base * CFrame.new(0, 0.06, 0) * CFrame.Angles(0, 0, math.rad(90)),
		Color = color or view.t.SweepColor,
		Transparency = 0.82,
	})
	table.insert(view.fx, disc)
	task.delay(duration + 0.7, function()
		disc:Destroy()
	end)
end

-- [BellvineV2] lunge lane: a pulsing outline over the whole lane plus a fill that grows from the plant to the
-- far end over the windup, with bright edge lines. Big and coloured so it reads on a phone with no sound.
local function paintLane(view: PlantView, from: Vector3, to: Vector3, width: number, duration: number)
	local a = Vector3.new(from.X, from.Y + 0.09, from.Z)
	local b = Vector3.new(to.X, from.Y + 0.09, to.Z)
	local len = (b - a).Magnitude
	if len < 0.5 then
		return
	end
	local frame = CFrame.lookAt(a, b)
	local color = view.t.LungeColor
	local outline = fxPart({
		Size = Vector3.new(width, 0.06, len),
		CFrame = frame * CFrame.new(0, 0, -len / 2),
		Color = color,
		Transparency = 0.75,
	})
	local fill = fxPart({
		Size = Vector3.new(width * 0.9, 0.08, 0.1),
		CFrame = frame * CFrame.new(0, 0.01, -0.05),
		Color = color,
		Transparency = 0.35,
	})
	tween(fill, duration, {
		Size = Vector3.new(width * 0.9, 0.08, len),
		CFrame = frame * CFrame.new(0, 0.01, -len / 2),
	}, Enum.EasingStyle.Linear)
	table.insert(view.fx, outline)
	table.insert(view.fx, fill)
	for _, side in { -1, 1 } do
		local edge = fxPart({
			Size = Vector3.new(0.25, 0.12, len),
			CFrame = frame * CFrame.new(side * width / 2, 0.02, -len / 2),
			Color = color,
			Transparency = 0.05,
		})
		table.insert(view.fx, edge)
	end
	task.spawn(function()
		local t0 = os.clock()
		while outline.Parent and os.clock() - t0 < duration + 0.4 do
			outline.Transparency = 0.6 + 0.3 * math.sin((os.clock() - t0) * 18)
			task.wait()
		end
	end)
end

-- [BellvineV2] the whip down the lane: a rod shooting out from the plant and snapping back.
local function lash(view: PlantView, from: Vector3, to: Vector3, duration: number)
	local a = from + Vector3.new(0, 2, 0)
	local b = Vector3.new(to.X, a.Y - 0.8, to.Z)
	local len = (b - a).Magnitude
	if len < 0.5 then
		return
	end
	local frame = CFrame.lookAt(a, b)
	local whip = fxPart({
		Size = Vector3.new(1.1, 1.1, 0.2),
		CFrame = frame,
		Color = view.t.RootColor,
		Material = view.t.RootMaterial,
		Transparency = 0,
	})
	local tip = fxPart({
		Shape = Enum.PartType.Ball,
		Size = Vector3.new(1.6, 1.6, 1.6),
		CFrame = frame,
		Color = view.t.LungeColor,
	})
	playSound(B.SweepSound :: SoundSpec, a)
	local strike = math.max(0.08, duration)
	tween(
		whip,
		strike,
		{ Size = Vector3.new(1.1, 1.1, len), CFrame = frame * CFrame.new(0, 0, -len / 2) },
		Enum.EasingStyle.Linear
	)
	tween(tip, strike, { CFrame = frame * CFrame.new(0, 0, -len) }, Enum.EasingStyle.Linear)
	task.delay(strike + 0.25, function()
		tween(whip, 0.25, { Size = Vector3.new(1.1, 1.1, 0.2), CFrame = frame, Transparency = 1 })
		tween(tip, 0.25, { CFrame = frame, Transparency = 1 })
		task.delay(0.3, function()
			whip:Destroy()
			tip:Destroy()
		end)
	end)
end

-- [BellvineV2] root eruption under a player who stood still: a filling ember disc, then a burst of spikes.
-- Not tied to the plant state (it can overlap a sweep), so it cleans itself up.
local function eruption(view: PlantView, at: Vector3, radius: number, warn: number)
	local color = view.t.EruptColor
	local flat = CFrame.new(at + Vector3.new(0, 0.1, 0)) * CFrame.Angles(0, 0, math.rad(90))
	local outer = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.1, radius * 2, radius * 2),
		CFrame = flat,
		Color = color,
		Transparency = 0.6,
	})
	local fill = fxPart({
		Shape = Enum.PartType.Cylinder,
		Size = Vector3.new(0.12, 0.2, 0.2),
		CFrame = flat * CFrame.new(0.02, 0, 0),
		Color = color,
		Transparency = 0.3,
	})
	tween(fill, warn, { Size = Vector3.new(0.12, radius * 2, radius * 2) }, Enum.EasingStyle.Linear)
	playSound({ Id = B.BellSound.Id, Volume = 0.45, Speed = 1.3 }, at)
	task.spawn(function()
		local t0 = os.clock()
		while outer.Parent and os.clock() - t0 < warn do
			outer.Transparency = 0.45 + 0.35 * math.sin((os.clock() - t0) * 22)
			task.wait()
		end
		outer:Destroy()
		fill:Destroy()
		playSound(B.RootSound :: SoundSpec, at)
		for i = 1, 9 do
			local a = (i / 9) * math.pi * 2
			local foot = at + Vector3.new(math.cos(a), 0, math.sin(a)) * radius * (if i % 2 == 0 then 0.35 else 0.75)
			local spike = fxPart({
				Size = Vector3.new(0.7, 0.7, 0.2),
				CFrame = CFrame.lookAt(foot, foot + Vector3.new(0, 1, 0)),
				Color = view.t.RootColor,
				Material = view.t.RootMaterial,
			})
			tween(spike, 0.12, {
				Size = Vector3.new(0.7, 0.7, 6),
				CFrame = CFrame.lookAt(foot + Vector3.new(0, 3, 0), foot + Vector3.new(0, 7, 0)),
			})
			task.delay(0.5, function()
				tween(spike, 0.25, { Transparency = 1 })
				task.delay(0.3, function()
					spike:Destroy()
				end)
			end)
		end
	end)
end

local POSES: { [string]: CFrame } = {
	Alert = CFrame.new(0, 0.8, 0.8) * CFrame.Angles(math.rad(-20), 0, 0), -- [BellvineV2]
	Chime2 = CFrame.identity,
	LungeWindup = CFrame.new(0, 1.2, 2.2) * CFrame.Angles(math.rad(-45), 0, 0),
	Lunge = CFrame.new(0, -4, -3) * CFrame.Angles(math.rad(50), 0, 0),
	Idle = CFrame.identity,
	Chime = CFrame.identity,
	Sweep = CFrame.new(0, -5, 1) * CFrame.Angles(math.rad(40), 0, 0),
	Recover = CFrame.new(0, -5.8, -1.5) * CFrame.Angles(math.rad(-25), 0, 0),
	GrabWindup = CFrame.new(0, 0.8, 1.6) * CFrame.Angles(math.rad(-35), 0, 0),
	GrabWarn = CFrame.new(0, 0.8, 1.6) * CFrame.Angles(math.rad(-35), 0, 0),
	GrabClose = CFrame.new(0, -3, -2) * CFrame.Angles(math.rad(30), 0, 0),
	Holding = CFrame.new(0, -1, 0) * CFrame.Angles(math.rad(10), 0, 0),
	Exposed = CFrame.new(0, -6.4, -1.5) * CFrame.Angles(math.rad(-15), 0, 0),
}

local function onState(view: PlantView)
	local model = view.model
	local state = (model:GetAttribute("State") :: string?) or "Idle"
	local duration = (model:GetAttribute("StateDuration") :: number?) or 0
	view.state = state
	view.stateStart = os.clock()
	view.stateDuration = duration
	view.target = POSES[state] or CFrame.identity
	if state ~= "GrabWarn" then
		clearFx(view)
	end
	setStemsExposed(view, state == "Exposed")
	if state == "Chime" then
		radiusRing(view, (model:GetAttribute("SweepRadius") :: number?) or B.SweepRadius, duration)
		ring(view)
		task.delay(duration * 0.45, function()
			if view.state == "Chime" then
				ring(view)
			end
		end)
	elseif state == "Sweep" then
		local dir = if model:GetAttribute("SweepDir") == -1 then -1 else 1
		view.yaw = 0 -- the arc starts and ends at the plant's facing
		startSweep(view, duration, dir)
	elseif state == "Alert" then
		-- [BellvineV2] it noticed you: head snap, one ring, a short reach flash on the floor.
		ring(view)
		radiusRing(view, (model:GetAttribute("SweepRadius") :: number?) or B.SweepRadius, 0.2)
	elseif state == "Chime2" then
		-- [BellvineV2] one red ring: the arc comes straight back the other way.
		radiusRing(view, (model:GetAttribute("SweepRadius") :: number?) or B.SweepRadius, duration, view.t.ReverseColor)
		ring(view, view.t.ReverseColor)
	elseif state == "LungeWindup" then
		local from, to = model:GetAttribute("LungeFrom"), model:GetAttribute("LungeTo")
		if typeof(from) == "Vector3" and typeof(to) == "Vector3" then
			paintLane(view, from, to, (model:GetAttribute("LungeWidth") :: number?) or view.t.LungeWidth, duration)
		end
		ring(view, view.t.LungeColor)
	elseif state == "Lunge" then
		local from, to = model:GetAttribute("LungeFrom"), model:GetAttribute("LungeTo")
		if typeof(from) == "Vector3" and typeof(to) == "Vector3" then
			lash(view, from, to, duration)
		end
	elseif state == "GrabWindup" then
		ring(view)
		task.delay(math.max(0.15, duration * 0.5), function()
			if view.state == "GrabWindup" then
				ring(view)
			end
		end)
	elseif state == "GrabWarn" then
		local at = model:GetAttribute("GrabAt")
		if typeof(at) == "Vector3" then
			paintWarning(view, at, (model:GetAttribute("GrabRadius") :: number?) or B.GrabRadius, duration)
		end
	elseif state == "GrabClose" then
		local at = model:GetAttribute("GrabAt")
		if typeof(at) == "Vector3" then
			snapRoots(at, (model:GetAttribute("GrabRadius") :: number?) or B.GrabRadius)
		end
	end
end

local function onRelease(view: PlantView)
	local reason = view.model:GetAttribute("ReleaseReason")
	local at = view.model:GetAttribute("ReleaseAt")
	if typeof(at) ~= "Vector3" then
		return
	end
	if reason == "rescued" then
		playSound(B.CutSound :: SoundSpec, at)
	end
	-- Root splinters either way.
	for i = 1, 6 do
		local dir = Vector3.new(math.cos(i), 0.6, math.sin(i)).Unit
		local chip = fxPart({
			Size = Vector3.new(0.4, 0.4, 1.2),
			CFrame = CFrame.lookAt(at + Vector3.new(0, 3, 0), at + Vector3.new(0, 3, 0) + dir),
			Color = B.RootColor,
			Material = Enum.Material.Wood,
		})
		tween(chip, 0.5, { CFrame = chip.CFrame + dir * 4, Transparency = 1 })
		task.delay(0.55, function()
			chip:Destroy()
		end)
	end
end

local function watchPlant(model: Model)
	if plants[model] then
		return
	end
	local head = model:FindFirstChild("Head")
	local headModel = if head and head:IsA("Model") then head else nil
	local variant = model:GetAttribute("Variant")
	local clapperLights: { PointLight } = {}
	if headModel then
		for _, d in headModel:GetDescendants() do
			if d:IsA("PointLight") then
				table.insert(clapperLights, d)
			end
		end
	end
	local view: PlantView = {
		model = model,
		head = headModel,
		rest = if headModel then headModel:GetPivot() else nil,
		base = (function(): CFrame
			local attr = model:GetAttribute("BaseCFrame")
			return if typeof(attr) == "CFrame" then attr else model:GetPivot()
		end)(),
		pose = CFrame.identity,
		target = CFrame.identity,
		state = "Idle",
		stateStart = os.clock(),
		stateDuration = 0,
		fx = {},
		stems = {},
		conns = {},
		t = BellvineConfig.resolve(if typeof(variant) == "string" then variant else nil),
		yaw = 0,
		flinchAt = -math.huge,
		clapperLights = clapperLights,
	}
	for _, d in model:GetChildren() do
		if d:IsA("BasePart") and d.Name == "Stem" then
			table.insert(view.stems, { part = d, color = d.Color, material = d.Material, rest = d.CFrame })
		end
	end
	plants[model] = view
	-- [BellvineV2] flinch, eruption warnings, fury glow.
	table.insert(
		view.conns,
		model:GetAttributeChangedSignal("HitSeq"):Connect(function()
			view.flinchAt = os.clock()
		end)
	)
	table.insert(
		view.conns,
		model:GetAttributeChangedSignal("EruptSeq"):Connect(function()
			local at = model:GetAttribute("EruptAt")
			local radius = model:GetAttribute("EruptRadius")
			local warn = model:GetAttribute("EruptWarn")
			if typeof(at) == "Vector3" and typeof(radius) == "number" and typeof(warn) == "number" then
				eruption(view, at, radius, warn)
			end
		end)
	)
	local function applyFury()
		local fury = model:GetAttribute("Fury")
		local level = if typeof(fury) == "number" then fury else 0
		for _, l in view.clapperLights do
			l.Brightness = 1.2 + 0.7 * level
			l.Range = 10 + 2 * level
		end
	end
	table.insert(view.conns, model:GetAttributeChangedSignal("Fury"):Connect(applyFury))
	applyFury()
	table.insert(
		view.conns,
		model:GetAttributeChangedSignal("StateSeq"):Connect(function()
			onState(view)
		end)
	)
	table.insert(
		view.conns,
		model:GetAttributeChangedSignal("ReleaseSeq"):Connect(function()
			onRelease(view)
		end)
	)
	onState(view)
end

local function unwatchPlant(model: Model)
	local view = plants[model]
	if view == nil then
		return
	end
	plants[model] = nil
	for _, c in view.conns do
		c:Disconnect()
	end
	clearFx(view)
end

-- [BellvineV2] where the head should look: the grab footprint / lunge lane while those run, else the focus.
local function lookTarget(view: PlantView): Vector3?
	local model = view.model
	local state = view.state
	if state == "GrabWindup" or state == "GrabWarn" or state == "GrabClose" then
		local at = model:GetAttribute("GrabAt")
		if typeof(at) == "Vector3" then
			return at
		end
	elseif state == "LungeWindup" or state == "Lunge" then
		local to = model:GetAttribute("LungeTo")
		if typeof(to) == "Vector3" then
			return to
		end
	end
	local focus = model:FindFirstChild("Focus")
	local target = if focus and focus:IsA("ObjectValue") then focus.Value else nil
	local root = if target then target:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root.Position
	end
	return nil
end

local function animatePlants(dt: number)
	for _, view in plants do
		local head, rest = view.head, view.rest
		if head and rest and head.Parent then
			view.pose = view.pose:Lerp(view.target, math.min(1, dt * 9))
			local extra = CFrame.identity
			local t = os.clock() - view.stateStart
			local state = view.state
			if state == "Chime" or state == "GrabWindup" or state == "Chime2" or state == "LungeWindup" then
				extra = CFrame.Angles(0, 0, math.rad(9) * math.sin(t * 38))
			else
				local fury = view.model:GetAttribute("Fury")
				if typeof(fury) == "number" and fury > 0 then
					extra = CFrame.Angles(0, 0, math.rad(1.4 * fury) * math.sin(os.clock() * 21))
				end
			end
			-- flinch when shot
			local k = 1 - (os.clock() - view.flinchAt) / 0.25
			if k > 0 then
				extra = extra * CFrame.Angles(math.rad(-18) * k, 0, math.rad(7) * k)
			end
			local turn: number
			if state == "Sweep" and view.stateDuration > 0 then
				-- The head swings round the trunk with the blade (SweepDir -1: the other way).
				local alpha = math.clamp(t / view.stateDuration, 0, 1)
				local dir = if view.model:GetAttribute("SweepDir") == -1 then -1 else 1
				turn = math.rad(360 * alpha * dir)
			else
				-- Turn toward what it is watching, at a capped rate.
				local target = lookTarget(view)
				if target then
					local rel = view.base:PointToObjectSpace(target)
					local desired = math.atan2(-rel.X, -rel.Z)
					local diff = (desired - view.yaw + math.pi) % (2 * math.pi) - math.pi
					local rate = if state == "Alert" or state == "LungeWindup" then SNAP_RATE else TURN_RATE
					local step = rate * dt
					view.yaw += math.clamp(diff, -step, step)
				end
				turn = view.yaw
			end
			local spin = view.base * CFrame.Angles(0, turn, 0)
			head:PivotTo(spin * view.base:ToObjectSpace(rest) * view.pose * extra)
			-- the neck turns with the head
			for _, s in view.stems do
				if s.part.Parent then
					s.part.CFrame = spin * view.base:ToObjectSpace(s.rest)
				end
			end
		end
	end
end

-- ===== cage and knots =====

local function growCage(cage: Instance)
	local i = 0
	local centre: Vector3? = nil
	for _, d in cage:GetChildren() do
		if d:IsA("BasePart") and d:GetAttribute("CageGrow") then
			i += 1
			local finalCf, finalSize = d.CFrame, d.Size
			centre = centre or finalCf.Position
			d.Size = Vector3.new(finalSize.X, finalSize.Y, 0.1)
			d.CFrame = finalCf * CFrame.new(0, 0, finalSize.Z / 2)
			task.delay((i % 8) * 0.025 + (if i > 8 then 0.12 else 0), function()
				if d.Parent then
					tween(d, 0.22, { Size = finalSize, CFrame = finalCf }, Enum.EasingStyle.Back)
				end
			end)
		end
	end
	if centre then
		playSound(B.RootSound :: SoundSpec, centre)
	end
end

local knots: { [BasePart]: boolean } = {}

local function myTeam(): string?
	return if player.Team then player.Team.Name else nil
end

local function updateKnots()
	local team = myTeam()
	local pulse = 1.5 + math.sin(os.clock() * 6) * 0.9
	for knot in knots do
		if knot.Parent == nil then
			knots[knot] = nil
		else
			local prompt = knot:FindFirstChildOfClass("ProximityPrompt")
			if prompt then
				prompt.Enabled = team ~= nil
					and knot:GetAttribute("HeldTeam") == team
					and knot:GetAttribute("HeldUserId") ~= player.UserId
			end
			local light = knot:FindFirstChildOfClass("PointLight")
			if light then
				light.Brightness = pulse
			end
		end
	end
end

-- ===== trapped HUD =====

type Hud = { gui: ScreenGui, title: TextLabel, status: TextLabel, button: TextButton, hint: TextLabel }
local hud: Hud? = nil
local helpReadyAt = 0
local jumpHumanoid: Humanoid? = nil
local ACTION_HELP = "BellvineCallForHelp"
local ACTION_CURSOR = "BellvineFreeCursor"
local iconBefore: boolean? = nil -- MouseIconEnabled before Alt freed the cursor

local function callForHelp()
	local h = hud
	if h == nil or os.clock() < helpReadyAt then
		return
	end
	helpReadyAt = os.clock() + B.HelpCooldown
	Net.event("BellvineHelp"):FireServer()
	h.status.Text = "Help called · teammates pinged"
end

local function buildHud(): Hud
	local gui =
		make("ScreenGui", { Name = "BellvineTrapped", ResetOnSpawn = false, IgnoreGuiInset = true, DisplayOrder = 9 })
	make("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(20, 60, 25),
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
	}, gui)
	local panel = make("Frame", {
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0.16),
		Size = UDim2.fromOffset(340, 96),
		BackgroundColor3 = Color3.fromRGB(14, 15, 18),
		BackgroundTransparency = 0.15,
		BorderSizePixel = 0,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 8) }, panel)
	make("UIStroke", { Color = B.KnotColor, Transparency = 0.25, Thickness = 2 }, panel)
	local title = make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 40),
		Position = UDim2.fromOffset(0, 8),
		BackgroundTransparency = 1,
		Text = "Trapped · " .. B.HoldSeconds .. "s",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Color3.new(1, 1, 1),
	}, panel)
	local status = make("TextLabel", {
		Size = UDim2.new(1, -16, 0, 36),
		Position = UDim2.fromOffset(8, 52),
		BackgroundTransparency = 1,
		TextWrapped = true,
		Text = "A teammate can cut the roots at either glowing knot",
		Font = Enum.Font.Gotham,
		TextSize = 14,
		TextColor3 = Color3.fromRGB(205, 215, 205),
	}, panel)
	local button = make("TextButton", {
		Name = "CallForHelp",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -110),
		Size = UDim2.fromOffset(320, 84),
		BackgroundColor3 = Color3.fromRGB(40, 170, 80),
		BorderSizePixel = 0,
		Text = "CALL FOR HELP",
		Font = Enum.Font.GothamBlack,
		TextSize = 30,
		TextColor3 = Color3.new(1, 1, 1),
		AutoButtonColor = true,
		Selectable = true,
	}, gui)
	make("UICorner", { CornerRadius = UDim.new(0, 12) }, button)
	make("UIStroke", {
		Color = Color3.new(1, 1, 1),
		Transparency = 0.4,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, button)
	local hint = make("TextLabel", {
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -86),
		Size = UDim2.fromOffset(360, 20),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamMedium,
		TextSize = 13,
		TextColor3 = Color3.fromRGB(220, 230, 220),
		Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
			then "Tap to ping teammates and invite friends"
			else "[H] or (Y)  ·  hold Alt to use the mouse",
	}, gui)
	button.Activated:Connect(callForHelp)
	gui.Parent = player:WaitForChild("PlayerGui")
	ContextActionService:BindActionAtPriority(ACTION_HELP, function(_, inputState)
		if inputState == Enum.UserInputState.Begin then
			callForHelp()
		end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.KeyCode.H, Enum.KeyCode.ButtonY)
	-- Holding Alt frees the first-person mouse lock (a visible Modal button), so the button can be clicked.
	ContextActionService:BindActionAtPriority(ACTION_CURSOR, function(_, inputState)
		local h = hud
		if h then
			local on = inputState == Enum.UserInputState.Begin
			h.button.Modal = on
			-- Match mode hides the mouse icon (CameraController), so show it while the cursor is free.
			if on and iconBefore == nil then
				iconBefore = UserInputService.MouseIconEnabled
				UserInputService.MouseIconEnabled = true
			elseif not on and iconBefore ~= nil then
				UserInputService.MouseIconEnabled = iconBefore
				iconBefore = nil
			end
		end
		return Enum.ContextActionResult.Pass
	end, false, 3000, Enum.KeyCode.LeftAlt, Enum.KeyCode.RightAlt)
	return { gui = gui, title = title, status = status, button = button, hint = hint }
end

local function setJumpBlocked(on: boolean)
	if on then
		local character = player.Character
		local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
		if humanoid and jumpHumanoid ~= humanoid then
			humanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, false)
			jumpHumanoid = humanoid
		end
	elseif jumpHumanoid then
		if jumpHumanoid.Parent then
			jumpHumanoid:SetStateEnabled(Enum.HumanoidStateType.Jumping, true)
		end
		jumpHumanoid = nil
	end
end

local function closeHud()
	local h = hud
	if h then
		hud = nil
		ContextActionService:UnbindAction(ACTION_HELP)
		ContextActionService:UnbindAction(ACTION_CURSOR)
		h.gui:Destroy()
	end
	if iconBefore ~= nil then
		UserInputService.MouseIconEnabled = iconBefore -- released while Alt was still held
		iconBefore = nil
	end
	setJumpBlocked(false)
end

local function updateHud()
	local untilAt = player:GetAttribute("BellvineHeldUntil")
	local left = if typeof(untilAt) == "number" then untilAt - serverNow() else 0
	if left <= 0 then
		closeHud()
		return
	end
	local h = hud or buildHud()
	hud = h
	setJumpBlocked(true)
	h.title.Text = string.format("Trapped · %ds", math.ceil(left))
	local cooling = os.clock() < helpReadyAt
	h.button.Text = if cooling then "HELP CALLED" elseif helpReadyAt > 0 then "CALL AGAIN" else "CALL FOR HELP"
	h.button.BackgroundColor3 = if cooling then Color3.fromRGB(70, 90, 75) else Color3.fromRGB(40, 170, 80)
end

-- ===== invite =====

local function openInvite(message: any)
	local okCan, canSend = pcall(SocialService.CanSendGameInviteAsync, SocialService, player)
	if not (okCan and canSend) then
		local h = hud
		if h then
			h.status.Text = "Teammates pinged · friend invites aren't available here"
		end
		return
	end
	local options = Instance.new("ExperienceInviteOptions")
	if typeof(message) == "string" then
		options.PromptMessage = message
	end
	options.LaunchData = "bellvine:" .. player.UserId
	local ok = pcall(SocialService.PromptGameInvite, SocialService, player, options)
	local h = hud
	if h and not ok then
		h.status.Text = "Teammates pinged · the invite window couldn't open"
	end
end

-- ===== rescue ping (teammates) =====

type Ping = { part: BasePart, gui: BillboardGui, label: TextLabel, name: string, endsAt: number }
local ping: Ping? = nil

local function clearPing()
	local p = ping
	if p then
		ping = nil
		p.gui:Destroy()
		p.part:Destroy()
	end
end

local function showPing(position: Vector3, name: string, endsAt: number)
	clearPing()
	local anchor = fxPart({ Size = Vector3.new(0.2, 0.2, 0.2), CFrame = CFrame.new(position), Transparency = 1 })
	local gui = make("BillboardGui", {
		Name = "BellvineRescuePing",
		ResetOnSpawn = false, -- keep the waypoint when this teammate (or an arriving friend) respawns
		Size = UDim2.fromOffset(190, 50),
		StudsOffset = Vector3.new(0, 4, 0),
		AlwaysOnTop = true,
		MaxDistance = 2000,
		Adornee = anchor,
		LightInfluence = 0,
	})
	make("TextLabel", {
		Size = UDim2.new(1, 0, 0, 24),
		BackgroundColor3 = B.PingColor,
		BackgroundTransparency = 0.05,
		Text = "RESCUE AT GREENHOUSE",
		Font = Enum.Font.GothamBlack,
		TextSize = 14,
		TextColor3 = Color3.fromRGB(10, 30, 15),
	}, gui)
	local label = make("TextLabel", {
		Position = UDim2.fromOffset(0, 26),
		Size = UDim2.new(1, 0, 0, 20),
		BackgroundTransparency = 1,
		Font = Enum.Font.GothamBold,
		TextSize = 13,
		TextColor3 = Color3.new(1, 1, 1),
		TextStrokeTransparency = 0.4,
		Text = name,
	}, gui)
	gui.Parent = player:WaitForChild("PlayerGui")
	ping = { part = anchor, gui = gui, label = label, name = name, endsAt = endsAt }
end

local function updatePing()
	local p = ping
	if p == nil then
		return
	end
	local left = p.endsAt - serverNow()
	if left <= 0 then
		clearPing()
		return
	end
	local character = player.Character
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local dist = if root and root:IsA("BasePart") then math.floor((root.Position - p.part.Position).Magnitude) else 0
	p.label.Text = string.format("%s · %ds · %dm", p.name, math.ceil(left), dist)
end

-- ===== lifecycle =====

function BellvineController.start()
	CollectionService:GetInstanceAddedSignal("BellvinePlant"):Connect(function(inst)
		if inst:IsA("Model") then
			watchPlant(inst)
		end
	end)
	CollectionService:GetInstanceRemovedSignal("BellvinePlant"):Connect(function(inst)
		if inst:IsA("Model") then
			unwatchPlant(inst)
		end
	end)
	for _, inst in CollectionService:GetTagged("BellvinePlant") do
		if inst:IsA("Model") then
			watchPlant(inst)
		end
	end
	CollectionService:GetInstanceAddedSignal("BellvineCage"):Connect(growCage)
	CollectionService:GetInstanceAddedSignal("BellvineKnot"):Connect(function(inst)
		if inst:IsA("BasePart") then
			knots[inst] = true
		end
	end)
	for _, inst in CollectionService:GetTagged("BellvineKnot") do
		if inst:IsA("BasePart") then
			knots[inst] = true
		end
	end

	Net.event("BellvineRescuePing").OnClientEvent:Connect(function(active: any, position: any, name: any, endsAt: any)
		if active == true and typeof(position) == "Vector3" and typeof(endsAt) == "number" then
			showPing(position, if typeof(name) == "string" then name else "Teammate", endsAt)
		else
			clearPing()
		end
	end)
	Net.event("BellvineInvite").OnClientEvent:Connect(function(message: any)
		task.spawn(openInvite, message)
	end)

	RunService.RenderStepped:Connect(animatePlants)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			updateHud()
			updateKnots()
			updatePing()
		end
	end)
end

return BellvineController
