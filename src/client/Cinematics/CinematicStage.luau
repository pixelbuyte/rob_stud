--!strict
-- CinematicStage: the client-only floating set the companion unlock cinematic plays on.
--
-- CinematicStage.open() builds a floating grass-and-rock island at CinematicConfig.Stage.Origin (far
-- above every map), soft cloud banks, a sea of clouds and a distant mountain ring, then takes the
-- camera (Scriptable), hides every other ScreenGui (touch controls included), the chat and the
-- emote menu, freezes character movement input, and adds letterbox bars, a flash layer and a SKIP
-- button that slides in after CinematicConfig.Stage.SkipAfterSeconds. stage:close() puts all of it
-- back: camera type, subject, field of view and CFrame, lighting, sky, atmosphere, post effects,
-- ScreenGuis, chat and input. close() is safe mid-shot and safe to call twice, and every method is a
-- harmless no-op once the stage is closed.
--
-- Nothing here talks to the server, fires a remote or touches server state: every instance is a
-- local one under stage.root, PlayerGui or Lighting, and close() destroys it.
--
-- Conventions for the other cinematic modules
--   * stage.origin is the centre of the grass top (its Y is the ground height, with no rotation).
--     The grass disc has a radius of TUNING.GroundRadius (60) studs; keep the action within about
--     25 studs of the centre. stage.root carries the attributes GroundY and GroundRadius. Only the
--     grass top, the lava and props answer raycasts (CanQuery); nothing on the stage collides.
--   * Parent actors and stand-ins under stage.root: close() destroys the whole tree. Stop calling
--     into the stage after close() (a skip callback is the signal to wrap up).
--   * shot() and follow() take world CFrames and positions. The camera is written every frame by
--     the render step "CinematicStageCamera" (Camera priority + 10, after CameraController).
--   * ScreenGuis that exist when the stage opens are hidden (and kept hidden if something turns
--     them back on) unless they are named "RarityReveal" / "BlacklineReveal" or carry the attribute
--     CinematicOverlay = true or CinematicUI = true. ScreenGuis created after open() are left alone
--     (the Roblox TouchGui excepted). The bars and flash use DisplayOrder 45 and the SKIP button 80,
--     so the reveal card (70) shows over the letterbox and under SKIP.
--   * Lighting, Sky, Atmosphere and post-effect properties go back to what they were when the stage
--     opened, or to whatever another script set while it was open.
--   * Reduce Motion (GuiService.ReducedMotionEnabled or the player attribute Setting_reduceMotion)
--     scales camera shakes and flashes down.
--   * If the stage stays open past CinematicConfig.Stage.MaxSeconds plus a grace period, it fires
--     the skip callbacks itself and closes shortly after, so a broken director never strands the
--     player on the stage.
--
-- Tuning numbers live in CinematicConfig.StageSet (the sky presets below stay here).

local ContextActionService = game:GetService("ContextActionService")
local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local CinematicConfig = require(Shared.CinematicConfig)
local Kit = require(script.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer

----------------------------------------------------------------------------------------------------
-- Tuning (studs and seconds; positions are relative to the stage origin)

local TUNING = CinematicConfig.StageSet -- tuning lives in src/shared/CinematicConfig.luau

----------------------------------------------------------------------------------------------------
-- Sky presets: Lighting, Atmosphere, Sky and the stage's own post effects. Every preset sets the same
-- keys (the "day" base fills in whatever a preset leaves out), so switching never leaves a value
-- behind from the previous preset.

type SkySection = { [string]: any }
type SkyPreset = {
	lighting: SkySection,
	atmosphere: SkySection,
	sky: SkySection,
	grade: SkySection,
	bloom: SkySection,
	sunRays: SkySection,
	keyLight: boolean,
	speedLines: boolean,
	hideSet: boolean,
}

local SKY_SECTIONS = { "lighting", "atmosphere", "sky", "grade", "bloom", "sunRays" }
local SKY_FLAGS = { "keyLight", "speedLines", "hideSet" }

local SKY_BASE: SkyPreset = {
	lighting = {
		Ambient = Color3.fromRGB(112, 116, 128),
		OutdoorAmbient = Color3.fromRGB(140, 148, 164),
		Brightness = 2.6,
		ClockTime = 13.2,
		GeographicLatitude = 28,
		ColorShift_Top = Color3.fromRGB(0, 0, 0),
		ColorShift_Bottom = Color3.fromRGB(0, 0, 0),
		EnvironmentDiffuseScale = 0.6,
		EnvironmentSpecularScale = 0.5,
		ExposureCompensation = 0.1,
		FogColor = Color3.fromRGB(190, 214, 245),
		FogStart = 0,
		FogEnd = 100000,
		GlobalShadows = true,
	},
	atmosphere = {
		Density = 0.26,
		Offset = 0.12,
		Color = Color3.fromRGB(199, 221, 255),
		Decay = Color3.fromRGB(104, 140, 196),
		Glare = 0.1,
		Haze = 0.9,
	},
	sky = { CelestialBodiesShown = true, StarCount = 0, SunAngularSize = 14, MoonAngularSize = 11 },
	grade = {
		Enabled = true,
		Brightness = 0.02,
		Contrast = 0.08,
		Saturation = 0.12,
		TintColor = Color3.fromRGB(255, 252, 246),
	},
	bloom = { Enabled = true, Intensity = 0.6, Size = 24, Threshold = 1.6 },
	sunRays = { Enabled = true, Intensity = 0.04, Spread = 0.6 },
	keyLight = false,
	speedLines = false,
	hideSet = false,
}

local function makePreset(delta: { [string]: any }): SkyPreset
	local out = table.clone(SKY_BASE)
	for _, section in SKY_SECTIONS do
		local merged = table.clone((SKY_BASE :: any)[section])
		local extra = delta[section]
		if extra then
			for key, value in extra do
				merged[key] = value
			end
		end
		(out :: any)[section] = merged
	end
	for _, flag in SKY_FLAGS do
		if delta[flag] ~= nil then
			(out :: any)[flag] = delta[flag]
		end
	end
	return out
end

local SKY_PRESETS: { [string]: SkyPreset } = {
	-- Clear midday.
	day = makePreset({}),
	-- Golden low sun, violet haze, a warm key light on the island: the pack-opening moment.
	reveal = makePreset({
		lighting = {
			Ambient = Color3.fromRGB(92, 82, 118),
			OutdoorAmbient = Color3.fromRGB(118, 100, 140),
			Brightness = 2.2,
			ClockTime = 17.6,
			GeographicLatitude = 18,
			ColorShift_Top = Color3.fromRGB(110, 70, 40),
			FogColor = Color3.fromRGB(255, 190, 150),
		},
		atmosphere = {
			Density = 0.36,
			Offset = 0.2,
			Color = Color3.fromRGB(255, 182, 140),
			Decay = Color3.fromRGB(98, 74, 150),
			Glare = 0.7,
			Haze = 1.8,
		},
		sky = { StarCount = 2500 },
		grade = { Brightness = 0, Contrast = 0.18, Saturation = 0.22, TintColor = Color3.fromRGB(255, 236, 222) },
		bloom = { Intensity = 1, Size = 30, Threshold = 1.1 },
		sunRays = { Intensity = 0.12, Spread = 0.8 },
		keyLight = true,
	}),
	-- Bright blue sky tunnel for the travel cutaway: dense blue haze, speed lines, the set hidden.
	blueCutaway = makePreset({
		lighting = {
			Ambient = Color3.fromRGB(124, 160, 214),
			OutdoorAmbient = Color3.fromRGB(150, 188, 240),
			Brightness = 3,
			ClockTime = 12.5,
			ExposureCompensation = 0.3,
			FogColor = Color3.fromRGB(120, 190, 255),
		},
		atmosphere = {
			Density = 0.5,
			Offset = 0,
			Color = Color3.fromRGB(122, 190, 255),
			Decay = Color3.fromRGB(40, 110, 255),
			Glare = 0,
			Haze = 2.6,
		},
		sky = { CelestialBodiesShown = false },
		grade = { Brightness = 0.05, Contrast = 0.05, Saturation = 0.35, TintColor = Color3.fromRGB(226, 240, 255) },
		bloom = { Intensity = 0.8, Size = 28, Threshold = 1.3 },
		sunRays = { Intensity = 0 },
		speedLines = true,
		hideSet = true,
	}),
	-- Smoky orange evening so the lava glows.
	volcano = makePreset({
		lighting = {
			Ambient = Color3.fromRGB(122, 80, 64),
			OutdoorAmbient = Color3.fromRGB(140, 98, 82),
			Brightness = 2,
			ClockTime = 17.1,
			GeographicLatitude = 22,
			ColorShift_Top = Color3.fromRGB(120, 60, 30),
			ExposureCompensation = 0.05,
			FogColor = Color3.fromRGB(255, 150, 100),
		},
		atmosphere = {
			Density = 0.42,
			Offset = 0.25,
			Color = Color3.fromRGB(255, 152, 104),
			Decay = Color3.fromRGB(130, 66, 60),
			Glare = 0.4,
			Haze = 2.2,
		},
		grade = { Contrast = 0.15, Saturation = 0.18, TintColor = Color3.fromRGB(255, 228, 206) },
		bloom = { Intensity = 1.2, Size = 32, Threshold = 1 },
		sunRays = { Intensity = 0.1, Spread = 0.7 },
	}),
}

local DEFAULT_SKY_MODE = "day"
local SKYBOX_FACES = { "SkyboxBk", "SkyboxDn", "SkyboxFt", "SkyboxLf", "SkyboxRt", "SkyboxUp" }

-- Movement inputs swallowed while the stage is open (the character stays put behind the scenes).
local SINK_INPUTS: { any } = {
	Enum.PlayerActions.CharacterForward,
	Enum.PlayerActions.CharacterBackward,
	Enum.PlayerActions.CharacterLeft,
	Enum.PlayerActions.CharacterRight,
	Enum.PlayerActions.CharacterJump,
	Enum.KeyCode.Thumbstick1,
}

local FLAT = CFrame.Angles(0, 0, math.rad(90)) -- turns a cylinder's X axis upright (a flat disc)

----------------------------------------------------------------------------------------------------
-- Types

type Override = { inst: Instance, prop: string, original: any, written: any }
type Animator = (now: number, dt: number) -> boolean -- false: done, remove it
type SpeedLine = {
	a0: Attachment,
	a1: Attachment,
	beam: Beam,
	angle: number,
	radius: number,
	z: number,
	length: number,
	speed: number,
}
type SavedCamera = { cameraType: Enum.CameraType, subject: Instance?, fov: number, cframe: CFrame }

export type Stage = {
	root: Model,
	origin: CFrame,
	shot: (self: Stage, from: CFrame, to: CFrame, seconds: number, fov: number?, easing: Enum.EasingStyle?) -> (),
	follow: (self: Stage, getFocus: () -> Vector3, offset: Vector3, seconds: number) -> (),
	shake: (self: Stage, intensity: number, seconds: number) -> (),
	flash: (self: Stage, color: Color3, seconds: number) -> (),
	sky: (self: Stage, mode: string) -> (),
	volcano: (self: Stage) -> Vector3,
	lavaSplash: (self: Stage, at: Vector3) -> (),
	shockRing: (self: Stage, at: Vector3, radius: number, color: Color3) -> (),
	beam: (self: Stage, from: () -> Vector3, to: () -> Vector3, color: Color3, seconds: number) -> (),
	prop: (self: Stage, kind: string, at: CFrame) -> Model,
	crack: (self: Stage, prop: Model, at: Vector3) -> (),
	onSkip: (self: Stage, callback: () -> ()) -> (),
	close: (self: Stage) -> (),
	isOpen: (self: Stage) -> boolean,
}

type State = {
	closed: boolean,
	openedAt: number,
	root: Model,
	set: Model,
	fx: Folder,
	props: Folder,
	origin: CFrame,
	saved: SavedCamera,
	overrides: { Override },
	overrideIndex: { [Instance]: { [string]: Override } },
	connections: { RBXScriptConnection },
	tweens: { Tween },
	animators: { Animator },
	created: { Instance },
	setParts: { BasePart },
	setEmitters: { ParticleEmitter },
	setLights: { Light },
	setHidden: boolean,
	coreGui: { [Enum.CoreGuiType]: boolean },
	inputSunk: boolean,
	skipKeyBound: boolean,
	camMode: string, -- "hold" | "shot" | "follow"
	camFrom: CFrame,
	camTo: CFrame,
	camT0: number,
	camDur: number,
	camStyle: Enum.EasingStyle,
	camDir: Enum.EasingDirection,
	camBase: CFrame,
	fov: number,
	fovFrom: number,
	fovTo: number,
	followFocus: (() -> Vector3)?,
	followOffset: Vector3,
	followEnd: number,
	followPos: Vector3,
	followLook: Vector3,
	shakeAmp: number,
	shakeStart: number,
	shakeEnd: number,
	shakeSeed: number,
	flashFrame: Frame?,
	flashTween: Tween?,
	skipHolder: Frame?,
	skipShown: boolean,
	skipped: boolean,
	watchdogFired: boolean,
	skipCallbacks: { () -> () },
	skyMode: string?,
	atmospheres: { Atmosphere },
	skies: { Sky },
	grade: ColorCorrectionEffect?,
	bloom: BloomEffect?,
	sunRays: SunRaysEffect?,
	keyLight: SpotLight?,
	speedRig: BasePart?,
	speedCloud: BasePart?,
	speedEmitter: ParticleEmitter?,
	speedLines: { SpeedLine },
	speedOn: boolean,
	lavaPoint: Vector3?,
	random: Random,
}

local CinematicStage = {}

local current: State? = nil
local warned: { [string]: boolean } = {}
local defaultSkyFaces: { [string]: string } = {}

----------------------------------------------------------------------------------------------------
-- Small helpers

local function clock(): number
	return os.clock()
end

local function warnOnce(key: string, message: string)
	if warned[key] then
		return
	end
	warned[key] = true
	warn("[CinematicStage] " .. message)
end

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function finiteVector(value: any): boolean
	return typeof(value) == "Vector3" and isFinite(value.X) and isFinite(value.Y) and isFinite(value.Z)
end

local function finiteCFrame(value: any): boolean
	return typeof(value) == "CFrame"
		and finiteVector(value.Position)
		and finiteVector(value.LookVector)
		and finiteVector(value.UpVector)
end

local function cleanSeconds(value: any, fallback: number): number
	if isFinite(value) then
		return math.clamp(value, 0, TUNING.MaxEffectSeconds)
	end
	return fallback
end

local function between(random: Random, range: Vector2): number
	return random:NextNumber(range.X, range.Y)
end

local function sequence(points: { { number } }): NumberSequence
	local keypoints = {}
	for _, point in points do
		table.insert(keypoints, NumberSequenceKeypoint.new(point[1], point[2]))
	end
	return NumberSequence.new(keypoints)
end

local function motionScale(): number
	local reduced = player ~= nil and player:GetAttribute("Setting_reduceMotion") == true
	if not reduced then
		local ok, value = pcall(function()
			return (GuiService :: any).ReducedMotionEnabled
		end)
		reduced = ok and value == true
	end
	return if reduced then TUNING.ReducedMotionScale else 1
end

local function easingDirection(style: Enum.EasingStyle): Enum.EasingDirection
	if style == Enum.EasingStyle.Back or style == Enum.EasingStyle.Bounce or style == Enum.EasingStyle.Elastic then
		return Enum.EasingDirection.Out
	end
	return Enum.EasingDirection.InOut
end

-- An anchored, non-colliding, non-queryable, shadowless part (callers opt back in per part).
local function newPart(className: string, size: Vector3, cframe: CFrame, props: { [string]: any }?, parent: Instance?): BasePart
	local part = Instance.new(className) :: BasePart
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	if props then
		local shape = props.Shape
		if shape ~= nil then
			(part :: any).Shape = shape -- before Size: a ball forces a uniform size
		end
		for key, value in props do
			if key ~= "Shape" then
				(part :: any)[key] = value
			end
		end
	end
	part.Size = size
	part.CFrame = cframe
	if parent then
		part.Parent = parent
	end
	return part
end

local function newEmitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local emitter = Instance.new("ParticleEmitter")
	emitter.Rate = 0
	for key, value in props do
		(emitter :: any)[key] = value
	end
	emitter.Parent = parent
	return emitter
end

local function emit(emitter: ParticleEmitter, count: number)
	pcall(function()
		emitter:Emit(count)
	end)
end

local function newLight(className: string, parent: Instance, props: { [string]: any }): Light
	local light = Instance.new(className) :: Light
	light.Shadows = false
	for key, value in props do
		(light :: any)[key] = value
	end
	light.Parent = parent
	return light
end

local function setProps(target: Instance?, props: { [string]: any })
	if target == nil then
		return
	end
	for key, value in props do
		local ok = pcall(function()
			(target :: any)[key] = value
		end)
		if not ok then
			warnOnce(target.ClassName .. "." .. key, "could not set " .. target.ClassName .. "." .. key)
		end
	end
end

-- One flat triangle (a, b, c) out of two thin wedges (the classic two-wedge triangle).
local function triangle(parent: Instance, a: Vector3, b: Vector3, c: Vector3, color: Color3, material: Enum.Material, thickness: number)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local normal = ac:Cross(ab)
	if normal.Magnitude < 1e-4 or bc.Magnitude < 1e-4 then
		return
	end
	local right = normal.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	if height < 0.02 then
		return
	end
	local depth1 = math.abs(ab:Dot(back))
	local depth2 = math.abs(ac:Dot(back))
	local props: { [string]: any } = { Name = "Face", Color = color, Material = material }
	if depth1 > 0.02 then
		newPart("WedgePart", Vector3.new(thickness, height, depth1), CFrame.fromMatrix((a + b) / 2, right, up, back), props, parent)
	end
	if depth2 > 0.02 then
		newPart("WedgePart", Vector3.new(thickness, height, depth2), CFrame.fromMatrix((a + c) / 2, -right, up, -back), props, parent)
	end
end

local function getDefaultSkyFaces(): { [string]: string }
	if next(defaultSkyFaces) == nil then
		local probe = Instance.new("Sky")
		for _, face in SKYBOX_FACES do
			defaultSkyFaces[face] = (probe :: any)[face]
		end
		probe:Destroy()
	end
	return defaultSkyFaces
end

----------------------------------------------------------------------------------------------------
-- Overrides: every property the stage changes on something it does not own (Lighting, the HQ's
-- Sky / Atmosphere / post effects, other ScreenGuis, the mouse). The first write remembers the
-- original; every frame the stage re-applies its value and, if another script changed it meanwhile,
-- remembers that newer value as the one to restore.

local function override(st: State, inst: Instance, prop: string, value: any)
	if st.closed then
		return
	end
	local byProp: { [string]: Override } = st.overrideIndex[inst] or {}
	st.overrideIndex[inst] = byProp
	local entry: Override? = byProp[prop]
	if entry == nil then
		local ok, original = pcall(function()
			return (inst :: any)[prop]
		end)
		if not ok then
			warnOnce(inst.ClassName .. "." .. prop, "cannot read " .. inst.ClassName .. "." .. prop)
			return
		end
		local created: Override = { inst = inst, prop = prop, original = original, written = original }
		entry = created
		byProp[prop] = created
		table.insert(st.overrides, created)
	end
	local okWrite = pcall(function()
		(inst :: any)[prop] = value
	end)
	if okWrite then
		local okRead, readBack = pcall(function()
			return (inst :: any)[prop]
		end)
		local record = entry :: Override
		record.written = if okRead then readBack else value
	else
		warnOnce(inst.ClassName .. "." .. prop .. "=", "cannot set " .. inst.ClassName .. "." .. prop)
	end
end

local function reassert(st: State)
	for _, entry in st.overrides do
		local ok, value = pcall(function()
			return (entry.inst :: any)[entry.prop]
		end)
		if ok and value ~= entry.written then
			entry.original = value -- another script changed it: that is what close() restores
			pcall(function()
				(entry.inst :: any)[entry.prop] = entry.written
			end)
		end
	end
end

local function restoreOverrides(st: State)
	for index = #st.overrides, 1, -1 do
		local entry = st.overrides[index]
		pcall(function()
			local value = (entry.inst :: any)[entry.prop]
			if value == entry.written then
				(entry.inst :: any)[entry.prop] = entry.original
			end
		end)
	end
	table.clear(st.overrides)
	table.clear(st.overrideIndex)
end

local function tweenOn(st: State, inst: Instance, info: TweenInfo, goals: { [string]: any }): Tween?
	if st.closed then
		return nil
	end
	local ok, tween = pcall(function()
		return TweenService:Create(inst, info, goals)
	end)
	if not ok then
		return nil
	end
	if #st.tweens > 48 then
		for index = #st.tweens, 1, -1 do
			local state = st.tweens[index].PlaybackState
			if state == Enum.PlaybackState.Completed or state == Enum.PlaybackState.Cancelled then
				table.remove(st.tweens, index)
			end
		end
	end
	table.insert(st.tweens, tween)
	tween:Play()
	return tween
end

----------------------------------------------------------------------------------------------------
-- The set (built once per open, before the root is parented, so it appears in one go)

local function collectSet(st: State, container: Instance)
	for _, item in container:GetDescendants() do
		if item:IsA("BasePart") then
			table.insert(st.setParts, item)
		elseif item:IsA("ParticleEmitter") then
			table.insert(st.setEmitters, item)
		elseif item:IsA("Light") then
			table.insert(st.setLights, item)
		end
	end
end

local function cloudBank(parent: Instance, center: Vector3, scale: number, random: Random)
	local base = TUNING.CloudPuffSize * scale
	local turn = CFrame.Angles(0, random:NextNumber(0, math.pi * 2), 0)
	local main = base * 1.35
	newPart("Part", Vector3.new(main, main, main), CFrame.new(center), {
		Name = "Puff",
		Shape = Enum.PartType.Ball,
		Material = Enum.Material.SmoothPlastic,
		Color = TUNING.CloudColor,
	}, parent)
	for _ = 2, TUNING.CloudPuffs do
		local offset = turn:VectorToWorldSpace(Vector3.new(
			random:NextNumber(-1.1, 1.1),
			random:NextNumber(-0.3, 0.3),
			random:NextNumber(-0.55, 0.55)
		)) * base
		local size = base * random:NextNumber(0.7, 1.05)
		newPart("Part", Vector3.new(size, size, size), CFrame.new(center + offset), {
			Name = "Puff",
			Shape = Enum.PartType.Ball,
			Material = Enum.Material.SmoothPlastic,
			Color = if offset.Y < 0 then TUNING.CloudShadeColor else TUNING.CloudColor,
		}, parent)
	end
end

local function buildIsland(st: State, random: Random)
	local o = st.origin.Position
	local island = Instance.new("Model")
	island.Name = "Island"
	island.Parent = st.set

	local radius = TUNING.GroundRadius
	local thickness = TUNING.GroundThickness
	newPart("Part", Vector3.new(thickness, radius * 2, radius * 2), CFrame.new(o - Vector3.new(0, thickness / 2, 0)) * FLAT, {
		Name = "Ground",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Grass,
		Color = TUNING.GrassColor,
		CanQuery = true,
	}, island)
	local dirt = TUNING.DirtRadius * 2
	newPart("Part", Vector3.new(TUNING.DirtDepth, dirt, dirt), CFrame.new(o - Vector3.new(0, TUNING.DirtTop + TUNING.DirtDepth / 2, 0)) * FLAT, {
		Name = "Dirt",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Ground,
		Color = TUNING.DirtColor,
	}, island)

	-- Faceted rock underside: rim ring -> middle ring -> a point far below.
	local segments = TUNING.UndersideSegments
	local rim: { Vector3 } = {}
	local middle: { Vector3 } = {}
	local rimY = -(TUNING.DirtTop + TUNING.DirtDepth) + 0.4
	for index = 1, segments do
		local angle = (index - 1) / segments * math.pi * 2 + random:NextNumber(-0.12, 0.12)
		local c, s = math.cos(angle), math.sin(angle)
		local r1 = TUNING.DirtRadius - 0.5 + random:NextNumber(-1, 1)
		local r2 = TUNING.UndersideMidRadius + random:NextNumber(-4, 4)
		rim[index] = o + Vector3.new(c * r1, rimY, s * r1)
		middle[index] = o + Vector3.new(c * r2, -TUNING.UndersideMidDepth + random:NextNumber(-3, 3), s * r2)
	end
	local apex = o + Vector3.new(random:NextNumber(-6, 6), -TUNING.UndersideDepth, random:NextNumber(-6, 6))
	for index = 1, segments do
		local nextIndex = index % segments + 1
		local color = if index % 2 == 0 then TUNING.RockColor else TUNING.RockDarkColor
		triangle(island, rim[index], rim[nextIndex], middle[nextIndex], color, Enum.Material.Slate, TUNING.FaceThickness)
		triangle(island, rim[index], middle[nextIndex], middle[index], color, Enum.Material.Slate, TUNING.FaceThickness)
		triangle(island, middle[index], middle[nextIndex], apex, TUNING.RockDarkColor, Enum.Material.Slate, TUNING.FaceThickness)
	end

	-- Boulders around the rim, clear of the fight in the middle.
	for _ = 1, TUNING.Boulders do
		local angle = random:NextNumber(0, math.pi * 2)
		local distance = between(random, TUNING.BoulderRing)
		local size = between(random, TUNING.BoulderSize)
		local position = o + Vector3.new(math.cos(angle) * distance, size * 0.22, math.sin(angle) * distance)
		newPart(
			"Part",
			Vector3.new(size, size * random:NextNumber(0.6, 0.9), size * random:NextNumber(0.8, 1.2)),
			CFrame.new(position) * CFrame.Angles(random:NextNumber(-0.4, 0.4), random:NextNumber(0, math.pi * 2), random:NextNumber(-0.4, 0.4)),
			{
				Name = "Boulder",
				Material = Enum.Material.Rock,
				Color = TUNING.RockColor:Lerp(TUNING.RockDarkColor, random:NextNumber()),
				CastShadow = true,
			},
			island
		)
	end
end

local function volcanoCenter(st: State): Vector3
	local o = st.origin.Position
	return Vector3.new(o.X + TUNING.VolcanoOffset.X, o.Y, o.Z + TUNING.VolcanoOffset.Z)
end

local function buildClouds(st: State, random: Random)
	local o = st.origin.Position
	local clouds = Instance.new("Model")
	clouds.Name = "Clouds"
	clouds.Parent = st.set

	local sea = TUNING.CloudSeaSize
	newPart("Part", Vector3.new(2, sea, sea), CFrame.new(o + Vector3.new(0, TUNING.CloudSeaY, 0)) * FLAT, {
		Name = "CloudSea",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.SmoothPlastic,
		Color = TUNING.CloudSeaColor,
	}, clouds)

	local volcano = volcanoCenter(st)
	for _ = 1, TUNING.NearCloudBanks do
		local spot: Vector3? = nil
		for _ = 1, TUNING.NearCloudTries do
			local angle = random:NextNumber(0, math.pi * 2)
			local distance = between(random, TUNING.NearCloudRadius)
			local position = o + Vector3.new(math.cos(angle) * distance, between(random, TUNING.NearCloudHeight), math.sin(angle) * distance)
			local flat = Vector3.new(position.X - volcano.X, 0, position.Z - volcano.Z)
			if flat.Magnitude >= TUNING.CloudVolcanoClearance then
				spot = position
				break
			end
		end
		local scale = between(random, TUNING.NearCloudScale)
		if spot then
			cloudBank(clouds, spot, scale, random)
		end
	end
	for _ = 1, TUNING.FarCloudBanks do
		local angle = random:NextNumber(0, math.pi * 2)
		local distance = between(random, TUNING.FarCloudRadius)
		local position = o + Vector3.new(math.cos(angle) * distance, between(random, TUNING.FarCloudHeight), math.sin(angle) * distance)
		cloudBank(clouds, position, between(random, TUNING.FarCloudScale), random)
	end
end

local function buildMountains(st: State, random: Random)
	local o = st.origin.Position
	local ring = Instance.new("Model")
	ring.Name = "Mountains"
	ring.Parent = st.set

	local count = TUNING.Mountains
	local sides = TUNING.MountainSides
	local thickness = TUNING.MountainThickness
	for index = 1, count do
		local angle = (index - 1) / count * math.pi * 2 + random:NextNumber(-0.22, 0.22)
		local distance = between(random, TUNING.MountainRadius)
		local center = o + Vector3.new(math.cos(angle) * distance, TUNING.CloudSeaY - 4, math.sin(angle) * distance)
		local baseRadius = between(random, TUNING.MountainBase)
		local height = between(random, TUNING.MountainHeight)
		local apex = center
			+ Vector3.new(random:NextNumber(-0.15, 0.15) * baseRadius, height, random:NextNumber(-0.15, 0.15) * baseRadius)
		local spin = random:NextNumber(0, math.pi * 2)
		local base: { Vector3 } = {}
		local snow: { Vector3 } = {}
		for side = 1, sides do
			local a = spin + (side - 1) / sides * math.pi * 2 + random:NextNumber(-0.2, 0.2)
			local r = baseRadius * random:NextNumber(0.8, 1.15)
			base[side] = center + Vector3.new(math.cos(a) * r, 0, math.sin(a) * r)
			snow[side] = base[side]:Lerp(apex, TUNING.SnowLine + random:NextNumber(-0.05, 0.05))
		end
		local rock = TUNING.MountainColor:Lerp(TUNING.RockDarkColor, random:NextNumber(0, 0.4))
		for side = 1, sides do
			local nextSide = side % sides + 1
			triangle(ring, base[side], base[nextSide], snow[nextSide], rock, Enum.Material.Rock, thickness)
			triangle(ring, base[side], snow[nextSide], snow[side], rock, Enum.Material.Rock, thickness)
			triangle(ring, snow[side], snow[nextSide], apex, TUNING.SnowColor, Enum.Material.Snow, thickness)
		end
	end
end

local function buildKeyLight(st: State)
	local o = st.origin.Position
	local position = o + TUNING.KeyLightOffset
	local holder = newPart("Part", Vector3.new(1, 1, 1), CFrame.lookAt(position, o + Vector3.new(0, 3, 0)), {
		Name = "KeyLight",
		Transparency = 1,
	}, st.root)
	st.keyLight = newLight("SpotLight", holder, {
		Face = Enum.NormalId.Front,
		Brightness = TUNING.KeyLightBrightness,
		Range = TUNING.KeyLightRange,
		Angle = TUNING.KeyLightAngle,
		Color = TUNING.KeyLightColor,
		Enabled = false,
	}) :: SpotLight
end

local function setSetHidden(st: State, hidden: boolean)
	if st.setHidden == hidden then
		return
	end
	st.setHidden = hidden
	local modifier = if hidden then 1 else 0
	for _, part in st.setParts do
		part.LocalTransparencyModifier = modifier
	end
	for _, item in st.props:GetDescendants() do -- set pieces belong to the island too
		if item:IsA("BasePart") then
			item.LocalTransparencyModifier = modifier
		end
	end
	for _, emitter in st.setEmitters do
		emitter.Enabled = not hidden
	end
	for _, light in st.setLights do
		light.Enabled = not hidden
	end
end

local function buildVolcano(st: State): Vector3
	local existing = st.lavaPoint
	if existing then
		return existing
	end
	local center = volcanoCenter(st)
	local o = st.origin.Position
	local baseY = o.Y + TUNING.VolcanoBaseY
	local topY = o.Y + TUNING.VolcanoTopY
	local lavaY = topY - TUNING.CraterDepth
	local midY = baseY + (topY - baseY) * TUNING.VolcanoMidHeight
	local lavaPoint = Vector3.new(center.X, lavaY, center.Z)
	st.lavaPoint = lavaPoint
	if st.closed then
		return lavaPoint
	end

	local random = Random.new(TUNING.Seed + 1)
	local model = Instance.new("Model")
	model.Name = "Volcano"
	local segments = TUNING.VolcanoSegments
	local base: { Vector3 } = {}
	local mid: { Vector3 } = {}
	local top: { Vector3 } = {}
	local inner: { Vector3 } = {}
	for index = 1, segments do
		local angle = (index - 1) / segments * math.pi * 2 + random:NextNumber(-0.1, 0.1)
		local c, s = math.cos(angle), math.sin(angle)
		local rBase = TUNING.VolcanoBaseRadius * random:NextNumber(0.9, 1.1)
		local rMid = TUNING.VolcanoMidRadius * random:NextNumber(0.9, 1.12)
		local rTop = TUNING.VolcanoTopRadius * random:NextNumber(0.92, 1.1)
		local rInner = TUNING.LavaRadius
		base[index] = Vector3.new(center.X + c * rBase, baseY, center.Z + s * rBase)
		mid[index] = Vector3.new(center.X + c * rMid, midY + random:NextNumber(-4, 4), center.Z + s * rMid)
		top[index] = Vector3.new(center.X + c * rTop, topY + random:NextNumber(-1.5, 1.5), center.Z + s * rTop)
		inner[index] = Vector3.new(center.X + c * rInner, lavaY - 0.4, center.Z + s * rInner)
	end
	local thickness = TUNING.VolcanoThickness
	for index = 1, segments do
		local nextIndex = index % segments + 1
		triangle(model, base[index], base[nextIndex], mid[nextIndex], TUNING.VolcanoColor, Enum.Material.Basalt, thickness)
		triangle(model, base[index], mid[nextIndex], mid[index], TUNING.VolcanoColor, Enum.Material.Basalt, thickness)
		triangle(model, mid[index], mid[nextIndex], top[nextIndex], TUNING.VolcanoUpperColor, Enum.Material.Basalt, thickness)
		triangle(model, mid[index], top[nextIndex], top[index], TUNING.VolcanoUpperColor, Enum.Material.Basalt, thickness)
		triangle(model, top[index], top[nextIndex], inner[nextIndex], TUNING.CraterColor, Enum.Material.Basalt, thickness)
		triangle(model, top[index], inner[nextIndex], inner[index], TUNING.CraterColor, Enum.Material.Basalt, thickness)
	end

	-- Lava pool: a glowing disc whose top is the returned point, with a light, embers and smoke.
	local lavaSize = (TUNING.LavaRadius + 1.5) * 2
	local lava = newPart("Part", Vector3.new(1.2, lavaSize, lavaSize), CFrame.new(lavaPoint - Vector3.new(0, 0.6, 0)) * FLAT, {
		Name = "Lava",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = TUNING.LavaColor,
		CanQuery = true,
	}, model)
	newLight("PointLight", lava, {
		Brightness = TUNING.LavaLightBrightness,
		Range = TUNING.LavaLightRange,
		Color = TUNING.LavaColor,
	})
	local spread = TUNING.LavaRadius * 1.6
	local vent = newPart("Part", Vector3.new(spread, 0.2, spread), CFrame.new(lavaPoint + Vector3.new(0, 0.2, 0)), {
		Name = "LavaVent",
		Transparency = 1,
	}, model)
	newEmitter(vent, {
		Name = "Embers",
		Texture = TUNING.Textures.Sparkles,
		Color = ColorSequence.new(Color3.fromRGB(255, 170, 70), Color3.fromRGB(255, 60, 20)),
		LightEmission = 1,
		LightInfluence = 0,
		Size = sequence({ { 0, 0.8 }, { 1, 0 } }),
		Speed = NumberRange.new(8, 16),
		SpreadAngle = Vector2.new(25, 25),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -4, 0),
		Lifetime = NumberRange.new(2, 3.5),
		Rate = TUNING.EmberRate,
	})
	newEmitter(vent, {
		Name = "Smoke",
		Texture = TUNING.Textures.Smoke,
		Color = ColorSequence.new(Color3.fromRGB(64, 58, 58)),
		Size = sequence({ { 0, 8 }, { 1, 20 } }),
		Transparency = sequence({ { 0, 0.6 }, { 1, 1 } }),
		Speed = NumberRange.new(6, 10),
		SpreadAngle = Vector2.new(10, 10),
		EmissionDirection = Enum.NormalId.Top,
		Lifetime = NumberRange.new(5, 7),
		Rate = TUNING.SmokeRate,
	})

	-- Clouds around the foot hide where the cone meets the cloud sea.
	for index = 1, TUNING.VolcanoCloudBanks do
		local angle = (index - 1) / TUNING.VolcanoCloudBanks * math.pi * 2 + random:NextNumber(-0.3, 0.3)
		local distance = random:NextNumber(70, 105)
		local position = Vector3.new(center.X + math.cos(angle) * distance, baseY + random:NextNumber(6, 18), center.Z + math.sin(angle) * distance)
		cloudBank(model, position, random:NextNumber(2, 3), random)
	end

	model.Parent = st.set
	local firstNew = #st.setParts + 1
	local firstEmitter = #st.setEmitters + 1
	local firstLight = #st.setLights + 1
	collectSet(st, model)
	if st.setHidden then
		for index = firstNew, #st.setParts do
			st.setParts[index].LocalTransparencyModifier = 1
		end
		for index = firstEmitter, #st.setEmitters do
			st.setEmitters[index].Enabled = false
		end
		for index = firstLight, #st.setLights do
			st.setLights[index].Enabled = false
		end
	end
	return lavaPoint
end

----------------------------------------------------------------------------------------------------
-- Speed lines ("blueCutaway"): thin beams streaming past the camera and cloud streaks rushing at it.

local function resetSpeedLine(st: State, line: SpeedLine, anywhere: boolean)
	local random = st.random
	line.angle = random:NextNumber(0, math.pi * 2)
	line.radius = between(random, TUNING.SpeedLineRadius)
	line.length = between(random, TUNING.SpeedLineLength)
	line.speed = between(random, TUNING.SpeedLineSpeed)
	line.z = if anywhere
		then random:NextNumber(TUNING.SpeedLineFar, TUNING.SpeedLineNear)
		else TUNING.SpeedLineFar - random:NextNumber(0, 20)
end

local function ensureSpeedRig(st: State)
	if st.speedRig or st.closed then
		return
	end
	local rig = newPart("Part", Vector3.new(1, 1, 1), st.camBase, { Name = "SpeedLines", Transparency = 1 }, st.root)
	st.speedRig = rig
	local fade = sequence({ { 0, 1 }, { 0.5, 0.3 }, { 1, 1 } })
	for _ = 1, TUNING.SpeedLineCount do
		local a0 = Instance.new("Attachment")
		a0.Parent = rig
		local a1 = Instance.new("Attachment")
		a1.Parent = rig
		local beam = Instance.new("Beam")
		beam.Attachment0 = a0
		beam.Attachment1 = a1
		beam.FaceCamera = true
		beam.Segments = 1
		beam.Width0 = TUNING.SpeedLineWidth
		beam.Width1 = TUNING.SpeedLineWidth
		beam.Color = ColorSequence.new(Color3.new(1, 1, 1))
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Transparency = fade
		beam.Enabled = false
		beam.Parent = rig
		local line: SpeedLine = { a0 = a0, a1 = a1, beam = beam, angle = 0, radius = 0, z = 0, length = 0, speed = 0 }
		resetSpeedLine(st, line, true)
		table.insert(st.speedLines, line)
	end
	local cloud = newPart("Part", TUNING.SpeedCloudArea, st.camBase * CFrame.new(0, 0, -TUNING.SpeedCloudDistance), {
		Name = "SpeedClouds",
		Transparency = 1,
	}, st.root)
	st.speedCloud = cloud
	st.speedEmitter = newEmitter(cloud, {
		Name = "Streaks",
		Texture = TUNING.Textures.Smoke,
		Color = ColorSequence.new(Color3.new(1, 1, 1)),
		LightEmission = 0.2,
		Size = sequence({ { 0, 10 }, { 1, 16 } }),
		Transparency = sequence({ { 0, 0.7 }, { 0.3, 0.55 }, { 1, 1 } }),
		Speed = NumberRange.new(TUNING.SpeedCloudSpeed.X, TUNING.SpeedCloudSpeed.Y),
		SpreadAngle = Vector2.new(12, 12),
		EmissionDirection = Enum.NormalId.Back, -- toward the camera
		Lifetime = NumberRange.new(0.35, 0.45),
		LockedToPart = true,
		Rate = TUNING.SpeedCloudRate * motionScale(),
		Enabled = false,
	})
end

local function setSpeedLines(st: State, on: boolean)
	if on then
		ensureSpeedRig(st)
	end
	st.speedOn = on and st.speedRig ~= nil
	for _, line in st.speedLines do
		line.beam.Enabled = st.speedOn
	end
	local emitter = st.speedEmitter
	if emitter then
		emitter.Enabled = st.speedOn
	end
end

local function updateSpeedLines(st: State, view: CFrame, dt: number)
	local rig = st.speedRig
	if rig == nil then
		return
	end
	rig.CFrame = view
	local cloud = st.speedCloud
	if cloud then
		cloud.CFrame = view * CFrame.new(0, 0, -TUNING.SpeedCloudDistance)
	end
	for _, line in st.speedLines do
		line.z += line.speed * dt
		if line.z > TUNING.SpeedLineNear then
			resetSpeedLine(st, line, false)
		end
		local x = math.cos(line.angle) * line.radius
		local y = math.sin(line.angle) * line.radius * TUNING.SpeedLineSquash
		line.a0.Position = Vector3.new(x, y, line.z - line.length)
		line.a1.Position = Vector3.new(x, y, line.z)
	end
end

----------------------------------------------------------------------------------------------------
-- Sky

local function applySky(st: State, mode: string)
	local preset = SKY_PRESETS[mode]
	if preset == nil then
		warnOnce("sky:" .. mode, 'unknown sky mode "' .. mode .. '" (use reveal, day, blueCutaway or volcano)')
		return
	end
	st.skyMode = mode
	for prop, value in preset.lighting do
		override(st, Lighting, prop, value)
	end
	for _, atmosphere in st.atmospheres do
		for prop, value in preset.atmosphere do
			override(st, atmosphere, prop, value)
		end
	end
	for _, sky in st.skies do
		for prop, value in preset.sky do
			override(st, sky, prop, value)
		end
	end
	setProps(st.grade, preset.grade)
	setProps(st.bloom, preset.bloom)
	setProps(st.sunRays, preset.sunRays)
	local keyLight = st.keyLight
	if keyLight then
		keyLight.Enabled = preset.keyLight
	end
	setSpeedLines(st, preset.speedLines)
	setSetHidden(st, preset.hideSet)
end

local function setupLighting(st: State, camera: Camera?)
	-- Every existing post effect (the HQ grade, a menu blur, depth of field) is off while open.
	local containers: { Instance } = { Lighting }
	if camera then
		table.insert(containers, camera)
	end
	for _, container in containers do
		for _, child in container:GetChildren() do
			if child:IsA("PostEffect") then
				override(st, child, "Enabled", false)
			end
		end
	end
	for _, child in Lighting:GetChildren() do
		if child:IsA("Atmosphere") then
			table.insert(st.atmospheres, child)
		elseif child:IsA("Sky") then
			table.insert(st.skies, child)
		end
	end
	if #st.atmospheres == 0 then
		local atmosphere = Instance.new("Atmosphere")
		atmosphere.Name = "CinematicAtmosphere"
		atmosphere.Parent = Lighting
		table.insert(st.created, atmosphere)
		table.insert(st.atmospheres, atmosphere)
	end
	if #st.skies == 0 then
		local sky = Instance.new("Sky")
		sky.Name = "CinematicSky"
		sky.Parent = Lighting
		table.insert(st.created, sky)
		table.insert(st.skies, sky)
	end
	-- The stage always uses the default Roblox sky box (restored on close).
	local faces = getDefaultSkyFaces()
	for _, sky in st.skies do
		for _, face in SKYBOX_FACES do
			local texture = faces[face]
			if texture then
				override(st, sky, face, texture)
			end
		end
	end
	local grade = Instance.new("ColorCorrectionEffect")
	grade.Name = "CinematicGrade"
	grade.Parent = Lighting
	st.grade = grade
	table.insert(st.created, grade)
	local bloom = Instance.new("BloomEffect")
	bloom.Name = "CinematicBloom"
	bloom.Parent = Lighting
	st.bloom = bloom
	table.insert(st.created, bloom)
	local sunRays = Instance.new("SunRaysEffect")
	sunRays.Name = "CinematicSunRays"
	sunRays.Parent = Lighting
	st.sunRays = sunRays
	table.insert(st.created, sunRays)
end

----------------------------------------------------------------------------------------------------
-- UI: letterbox bars, the flash layer and the SKIP button

local function keepGui(gui: Instance): boolean
	for _, attribute in TUNING.KeepGuiAttributes do
		if gui:GetAttribute(attribute) == true then
			return true
		end
	end
	return table.find(TUNING.KeepGuiNames, gui.Name) ~= nil
end

local function hideGuis(st: State, playerGui: Instance)
	for _, child in playerGui:GetChildren() do
		if child:IsA("ScreenGui") and not keepGui(child) then
			override(st, child, "Enabled", false)
		end
	end
	-- The Roblox touch controls come back on a respawn; hide them again if they are rebuilt.
	pcall(function()
		table.insert(
			st.connections,
			playerGui.ChildAdded:Connect(function(child: Instance)
				if
					not st.closed
					and child:IsA("ScreenGui")
					and table.find(TUNING.AlwaysHideGuiNames, child.Name) ~= nil
					and not keepGui(child)
				then
					override(st, child, "Enabled", false)
				end
			end)
		)
	end)
end

local triggerSkip: (st: State) -> ()

local function unbindSkipKey(st: State)
	if not st.skipKeyBound then
		return
	end
	st.skipKeyBound = false
	pcall(function()
		ContextActionService:UnbindAction(TUNING.SkipActionName)
	end)
end

local function bindSkipKey(st: State)
	if st.skipKeyBound or st.closed then
		return
	end
	local ok = pcall(function()
		ContextActionService:BindActionAtPriority(
			TUNING.SkipActionName,
			function(_name: string, state: Enum.UserInputState, _input: InputObject)
				if state == Enum.UserInputState.Begin then
					triggerSkip(st)
				end
				return Enum.ContextActionResult.Sink
			end,
			false,
			TUNING.InputSinkPriority + 1,
			table.unpack(TUNING.SkipKeys)
		)
	end)
	st.skipKeyBound = ok
end

local function skipShownPosition(): UDim2
	return UDim2.new(1, -TUNING.SkipMargin.X, 1, -TUNING.SkipMargin.Y)
end

local function skipHiddenPosition(): UDim2
	return UDim2.new(1, TUNING.SkipSize.X + 60, 1, -TUNING.SkipMargin.Y)
end

local function showSkip(st: State)
	if st.skipShown or st.skipped or st.closed then
		return
	end
	st.skipShown = true
	local holder = st.skipHolder
	if holder then
		holder.Visible = true
		tweenOn(st, holder, TweenInfo.new(TUNING.SkipSlideSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = skipShownPosition(),
		})
	end
	bindSkipKey(st)
end

local function hideSkip(st: State)
	local holder = st.skipHolder
	if holder then
		holder.Visible = false
		holder.Position = skipHiddenPosition()
	end
	unbindSkipKey(st)
end

local function safeCall(callback: () -> ())
	local ok, err = pcall(callback)
	if not ok then
		warn("[CinematicStage] skip callback failed: " .. tostring(err))
	end
end

triggerSkip = function(st: State)
	if st.closed or st.skipped then
		return
	end
	st.skipped = true
	hideSkip(st)
	for _, callback in table.clone(st.skipCallbacks) do
		task.spawn(safeCall, callback)
	end
end

local function fade(st: State, color: Color3, seconds: number, peak: number)
	local frame = st.flashFrame
	if frame == nil or st.closed then
		return
	end
	local running = st.flashTween
	if running then
		running:Cancel()
	end
	frame.BackgroundColor3 = color
	frame.BackgroundTransparency = peak
	st.flashTween = tweenOn(st, frame, TweenInfo.new(math.max(seconds, 0.05), Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		BackgroundTransparency = 1,
	})
end

local function buildUi(st: State, playerGui: Instance?)
	local ui = Instance.new("ScreenGui")
	ui.Name = "CinematicStageUI"
	ui.ResetOnSpawn = false
	ui.IgnoreGuiInset = true
	ui.ScreenInsets = Enum.ScreenInsets.None
	ui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	ui.DisplayOrder = TUNING.UiDisplayOrder
	ui:SetAttribute(TUNING.UiAttribute, true)
	table.insert(st.created, ui)

	for _, anchorY in { 0, 1 } do
		local bar = Instance.new("Frame")
		bar.Name = if anchorY == 0 then "BarTop" else "BarBottom"
		bar.BackgroundColor3 = Color3.new(0, 0, 0)
		bar.BorderSizePixel = 0
		bar.AnchorPoint = Vector2.new(0, anchorY)
		bar.Position = UDim2.fromScale(0, anchorY)
		bar.Size = UDim2.fromScale(1, 0)
		bar.ZIndex = 1
		bar.Parent = ui
		tweenOn(st, bar, TweenInfo.new(TUNING.BarSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(1, TUNING.BarScale),
		})
	end

	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.Size = UDim2.fromScale(1, 1)
	flash.BorderSizePixel = 0
	flash.BackgroundColor3 = Color3.new(0, 0, 0)
	flash.BackgroundTransparency = 1
	flash.ZIndex = 10
	flash.Parent = ui
	st.flashFrame = flash

	local skipGui = Instance.new("ScreenGui")
	skipGui.Name = "CinematicStageSkip"
	skipGui.ResetOnSpawn = false
	skipGui.IgnoreGuiInset = true
	skipGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets -- clear of notches and the home bar
	skipGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	skipGui.DisplayOrder = TUNING.SkipDisplayOrder
	skipGui:SetAttribute(TUNING.UiAttribute, true)
	table.insert(st.created, skipGui)

	local holder = Instance.new("Frame")
	holder.Name = "SkipHolder"
	holder.Size = UDim2.fromOffset(TUNING.SkipSize.X, TUNING.SkipSize.Y)
	holder.AnchorPoint = Vector2.new(1, 1)
	holder.Position = skipHiddenPosition()
	holder.BackgroundTransparency = 1
	holder.Visible = false
	holder.Parent = skipGui
	st.skipHolder = holder
	Kit.scale(holder)
	Kit.button(holder, "SKIP", {
		name = "Skip",
		size = UDim2.fromScale(1, 1),
		textSize = TUNING.SkipTextSize,
		onActivated = function()
			triggerSkip(st)
		end,
	})

	if playerGui then
		ui.Parent = playerGui
		skipGui.Parent = playerGui
	else
		task.spawn(function()
			local found = player:WaitForChild("PlayerGui", 5)
			if found and not st.closed then
				ui.Parent = found
				skipGui.Parent = found
			end
		end)
	end
end

----------------------------------------------------------------------------------------------------
-- Effects

local function lavaSplash(st: State, at: Vector3)
	if st.closed or not finiteVector(at) then
		return
	end
	local holder = newPart("Part", Vector3.new(4, 0.2, 4), CFrame.new(at), { Name = "LavaSplash", Transparency = 1 }, st.fx)
	local drops = newEmitter(holder, {
		Name = "Drops",
		Texture = TUNING.Textures.Fire,
		Color = ColorSequence.new(Color3.fromRGB(255, 200, 90), Color3.fromRGB(255, 70, 20)),
		LightEmission = 1,
		LightInfluence = 0,
		Size = sequence({ { 0, 1.6 }, { 1, 0.2 } }),
		Transparency = sequence({ { 0, 0 }, { 0.8, 0.2 }, { 1, 1 } }),
		Speed = NumberRange.new(25, 45),
		SpreadAngle = Vector2.new(35, 35),
		EmissionDirection = Enum.NormalId.Top,
		Acceleration = Vector3.new(0, -TUNING.Gravity, 0),
		Lifetime = NumberRange.new(0.6, 1.1),
	})
	local smoke = newEmitter(holder, {
		Name = "Smoke",
		Texture = TUNING.Textures.Smoke,
		Color = ColorSequence.new(Color3.fromRGB(70, 60, 56)),
		Size = sequence({ { 0, 4 }, { 1, 12 } }),
		Transparency = sequence({ { 0, 0.3 }, { 1, 1 } }),
		Speed = NumberRange.new(6, 10),
		SpreadAngle = Vector2.new(25, 25),
		EmissionDirection = Enum.NormalId.Top,
		Lifetime = NumberRange.new(1.4, 2.2),
	})
	emit(drops, TUNING.LavaSplashDrops)
	emit(smoke, TUNING.LavaSplashSmoke)
	local light = newLight("PointLight", holder, {
		Color = TUNING.LavaColor,
		Range = 30,
		Brightness = TUNING.LavaSplashLight,
	})
	tweenOn(st, light, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })
	local ring = newPart("Part", Vector3.new(0.4, 2, 2), CFrame.new(at + Vector3.new(0, 0.25, 0)) * FLAT, {
		Name = "SplashRing",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = TUNING.LavaColor,
		Transparency = 0.1,
	}, st.fx)
	local diameter = TUNING.LavaSplashRing * 2
	tweenOn(st, ring, TweenInfo.new(TUNING.LavaSplashSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.4, diameter, diameter),
		Transparency = 1,
	})
	Debris:AddItem(holder, TUNING.LavaSplashLife)
	Debris:AddItem(ring, TUNING.LavaSplashLife)
end

local function shockRing(st: State, at: Vector3, radius: number, color: Color3)
	if st.closed or not finiteVector(at) or not isFinite(radius) then
		return
	end
	local r = math.clamp(radius, 0.5, TUNING.ShockRingMaxRadius)
	local tint = if typeof(color) == "Color3" then color else Color3.new(1, 1, 1)
	local seconds = TUNING.ShockRingSeconds
	local center = at + Vector3.new(0, TUNING.ShockRingLift, 0)

	-- A flat glowing disc that races out to the radius and fades.
	local disc = newPart("Part", Vector3.new(0.15, 1, 1), CFrame.new(center) * FLAT, {
		Name = "ShockDisc",
		Shape = Enum.PartType.Cylinder,
		Material = Enum.Material.Neon,
		Color = tint,
		Transparency = 0.45,
	}, st.fx)
	tweenOn(st, disc, TweenInfo.new(seconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Size = Vector3.new(0.15, r * 2, r * 2),
		Transparency = 1,
	})

	-- A bright edge: a ring of straight beams whose corners grow with the disc.
	local holder = newPart("Part", Vector3.new(1, 1, 1), CFrame.new(center), { Name = "ShockRing", Transparency = 1 }, st.fx)
	local sides = TUNING.ShockRingSides
	local corners: { Attachment } = {}
	for index = 1, sides do
		local corner = Instance.new("Attachment")
		corner.Parent = holder
		corners[index] = corner
	end
	local beams: { Beam } = {}
	local tintSequence = ColorSequence.new(tint)
	for index = 1, sides do
		local beam = Instance.new("Beam")
		beam.Attachment0 = corners[index]
		beam.Attachment1 = corners[index % sides + 1]
		beam.FaceCamera = true
		beam.Segments = 1
		beam.Color = tintSequence
		beam.LightEmission = 1
		beam.LightInfluence = 0
		beam.Width0 = TUNING.ShockRingWidth
		beam.Width1 = TUNING.ShockRingWidth
		beam.Transparency = NumberSequence.new(0)
		beam.Parent = holder
		beams[index] = beam
	end
	local light = newLight("PointLight", holder, {
		Color = tint,
		Range = math.clamp(r * 1.2, 8, 60),
		Brightness = 4,
	})
	tweenOn(st, light, TweenInfo.new(seconds * 1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Brightness = 0 })

	local started = clock()
	local function place(alpha: number)
		local eased = 1 - (1 - alpha) * (1 - alpha)
		local ringRadius = 0.5 + (r - 0.5) * eased
		for index, corner in corners do
			local angle = (index - 1) / sides * math.pi * 2
			corner.Position = Vector3.new(math.cos(angle) * ringRadius, 0, math.sin(angle) * ringRadius)
		end
		local transparency = NumberSequence.new(math.clamp(alpha ^ 1.5, 0, 1))
		local width = TUNING.ShockRingWidth * (1 - 0.6 * alpha)
		for _, beam in beams do
			beam.Transparency = transparency
			beam.Width0 = width
			beam.Width1 = width
		end
	end
	place(0)
	table.insert(st.animators, function(now: number, _dt: number): boolean
		if holder.Parent == nil then
			return false
		end
		local alpha = math.clamp((now - started) / seconds, 0, 1)
		place(alpha)
		if alpha >= 1 then
			holder:Destroy()
			return false
		end
		return true
	end)

	-- Dust kicked out along the ground.
	local dustHolder = newPart("Part", Vector3.new(2, 0.2, 2), CFrame.new(center), { Name = "ShockDust", Transparency = 1 }, st.fx)
	local dust = newEmitter(dustHolder, {
		Name = "Dust",
		Texture = TUNING.Textures.Smoke,
		Color = ColorSequence.new(Color3.fromRGB(200, 190, 170)),
		Size = sequence({ { 0, 3 }, { 1, 7 } }),
		Transparency = sequence({ { 0, 0.35 }, { 1, 1 } }),
		Speed = NumberRange.new(r * 1.2, r * 1.8),
		Drag = 4,
		SpreadAngle = Vector2.new(80, 80),
		EmissionDirection = Enum.NormalId.Top,
		Lifetime = NumberRange.new(0.8, 1.2),
	})
	emit(dust, TUNING.ShockRingDust)
	Debris:AddItem(disc, TUNING.ShockRingLife)
	Debris:AddItem(dustHolder, TUNING.ShockRingLife)
	Debris:AddItem(holder, TUNING.ShockRingLife)
end

local function energyBeam(st: State, from: () -> Vector3, to: () -> Vector3, color: Color3, seconds: number)
	if st.closed or typeof(from) ~= "function" or typeof(to) ~= "function" then
		return
	end
	local duration = math.clamp(if isFinite(seconds) then seconds else 1, 0.05, TUNING.MaxEffectSeconds)
	local tint = if typeof(color) == "Color3" then color else Kit.Colors.Cyan
	local holder = newPart("Part", Vector3.new(1, 1, 1), CFrame.new(st.origin.Position), { Name = "EnergyBeam", Transparency = 1 }, st.fx)
	local a0 = Instance.new("Attachment")
	a0.Name = "From"
	a0.Parent = holder
	local a1 = Instance.new("Attachment")
	a1.Name = "To"
	a1.Parent = holder

	local main = Instance.new("Beam")
	main.Name = "Main"
	main.Attachment0 = a0
	main.Attachment1 = a1
	main.FaceCamera = true
	main.Segments = 1
	main.Texture = TUNING.Textures.Sparkles
	main.TextureMode = Enum.TextureMode.Wrap
	main.TextureLength = TUNING.BeamTextureLength
	main.TextureSpeed = TUNING.BeamTextureSpeed
	main.Width0 = TUNING.BeamWidth
	main.Width1 = TUNING.BeamWidth
	main.Color = ColorSequence.new(tint)
	main.LightEmission = 1
	main.LightInfluence = 0
	main.Transparency = NumberSequence.new(0.15)
	main.Parent = holder

	local core = Instance.new("Beam")
	core.Name = "Core"
	core.Attachment0 = a0
	core.Attachment1 = a1
	core.FaceCamera = true
	core.Segments = 1
	core.Width0 = TUNING.BeamCoreWidth
	core.Width1 = TUNING.BeamCoreWidth
	core.Color = ColorSequence.new(tint:Lerp(Color3.new(1, 1, 1), 0.65))
	core.LightEmission = 1
	core.LightInfluence = 0
	core.Transparency = NumberSequence.new(0)
	core.Parent = holder

	local glow = newLight("PointLight", a1, { Color = tint, Range = TUNING.BeamLightRange, Brightness = 2 })

	local anchor = holder.CFrame.Position
	local function place(): boolean
		local okFrom, p0 = pcall(from)
		local okTo, p1 = pcall(to)
		if not (okFrom and okTo and finiteVector(p0) and finiteVector(p1)) then
			return false
		end
		a0.Position = (p0 :: Vector3) - anchor
		a1.Position = (p1 :: Vector3) - anchor
		return true
	end
	if not place() then
		holder:Destroy()
		return
	end
	local started = clock()
	table.insert(st.animators, function(now: number, _dt: number): boolean
		if holder.Parent == nil then
			return false
		end
		local age = now - started
		if age >= duration or not place() then
			holder:Destroy()
			return false
		end
		local fadeStart = duration - TUNING.BeamFadeSeconds
		local fading = if age > fadeStart then math.clamp((age - fadeStart) / TUNING.BeamFadeSeconds, 0, 1) else 0
		local pulse = 1 + math.sin(age * TUNING.BeamPulseSpeed) * TUNING.BeamPulse
		main.Width0 = TUNING.BeamWidth * pulse
		main.Width1 = TUNING.BeamWidth * pulse
		main.Transparency = NumberSequence.new(math.clamp(0.15 + fading * 0.85, 0, 1))
		core.Transparency = NumberSequence.new(fading)
		glow.Brightness = 2 * (1 - fading)
		return true
	end)
end

----------------------------------------------------------------------------------------------------
-- Props and cracks

local function buildProp(st: State, kind: string, at: CFrame): Model
	local model = Instance.new("Model")
	if st.closed then
		return model
	end
	local base = if finiteCFrame(at) then at else st.origin
	local which = kind
	if which ~= "wall" and which ~= "pillar" then
		warnOnce("prop:" .. tostring(kind), 'unknown prop kind "' .. tostring(kind) .. '", building a wall')
		which = "wall"
	end
	local solid: { [string]: any } = { CanQuery = true, CastShadow = true }
	if which == "pillar" then
		model.Name = "Pillar"
		local foot = TUNING.PillarFoot
		local shaft = TUNING.PillarShaft
		local function piece(name: string, size: Vector3, y: number, color: Color3)
			local props = table.clone(solid)
			props.Name = name
			props.Material = Enum.Material.Limestone
			props.Color = color
			newPart("Part", size, base * CFrame.new(0, y, 0), props, model)
		end
		piece("Base", foot, foot.Y / 2, TUNING.TrimColor)
		piece("Body", shaft, foot.Y + shaft.Y / 2, TUNING.PillarColor)
		piece("Cap", foot, foot.Y + shaft.Y + foot.Y / 2, TUNING.TrimColor)
	else
		model.Name = "Wall"
		local size = TUNING.WallSize
		local trim = TUNING.WallTrimHeight
		local overhang = TUNING.WallTrimOverhang * 2
		local trimSize = Vector3.new(size.X + overhang, trim, size.Z + overhang)
		local function piece(name: string, partSize: Vector3, y: number, color: Color3, material: Enum.Material)
			local props = table.clone(solid)
			props.Name = name
			props.Material = material
			props.Color = color
			newPart("Part", partSize, base * CFrame.new(0, y, 0), props, model)
		end
		piece("Base", trimSize, trim / 2, TUNING.TrimColor, Enum.Material.Concrete)
		piece("Body", size, trim + size.Y / 2, TUNING.WallColor, Enum.Material.Brick)
		piece("Cap", trimSize, trim + size.Y + trim / 2, TUNING.TrimColor, Enum.Material.Concrete)
	end
	model.WorldPivot = base
	if st.setHidden then
		for _, item in model:GetDescendants() do
			if item:IsA("BasePart") then
				item.LocalTransparencyModifier = 1
			end
		end
	end
	model.Parent = st.props
	return model
end

local function crack(st: State, prop: Model, at: Vector3)
	if st.closed or typeof(prop) ~= "Instance" or not finiteVector(at) then
		return
	end
	if not prop:IsDescendantOf(st.root) then
		warnOnce("crack:outside", "crack() only cracks props on the stage")
		return
	end
	local cracks = prop:GetAttribute("Cracks")
	local count = if typeof(cracks) == "number" then cracks else 0
	if count >= TUNING.CrackMaxPerProp then
		return
	end
	prop:SetAttribute("Cracks", count + 1)

	-- The part closest to the impact.
	local best: BasePart? = nil
	local bestDistance = math.huge
	local bestLocal = Vector3.zero
	for _, item in prop:GetDescendants() do
		if item:IsA("BasePart") and item.Name ~= "Crack" then
			local localPoint = item.CFrame:PointToObjectSpace(at)
			local half = item.Size / 2
			local clamped = Vector3.new(
				math.clamp(localPoint.X, -half.X, half.X),
				math.clamp(localPoint.Y, -half.Y, half.Y),
				math.clamp(localPoint.Z, -half.Z, half.Z)
			)
			local distance = (localPoint - clamped).Magnitude
			if distance < bestDistance then
				best = item
				bestDistance = distance
				bestLocal = localPoint
			end
		end
	end
	local target = best
	if target == nil then
		return
	end

	-- The face the impact is on, and the hit point on it (kept inside the face).
	local half = target.Size / 2
	local p = bestLocal
	local rx = math.abs(p.X) / math.max(half.X, 1e-3)
	local ry = math.abs(p.Y) / math.max(half.Y, 1e-3)
	local rz = math.abs(p.Z) / math.max(half.Z, 1e-3)
	local normal: Vector3
	local u: Vector3
	local v: Vector3
	local extentU: number
	local extentV: number
	local depth: number
	if rx >= ry and rx >= rz then
		normal = Vector3.new(if p.X >= 0 then 1 else -1, 0, 0)
		u, v, extentU, extentV, depth = Vector3.zAxis, Vector3.yAxis, half.Z, half.Y, half.X
	elseif ry >= rz then
		normal = Vector3.new(0, if p.Y >= 0 then 1 else -1, 0)
		u, v, extentU, extentV, depth = Vector3.xAxis, Vector3.zAxis, half.X, half.Z, half.Y
	else
		normal = Vector3.new(0, 0, if p.Z >= 0 then 1 else -1)
		u, v, extentU, extentV, depth = Vector3.xAxis, Vector3.yAxis, half.X, half.Y, half.Z
	end
	local limitU = math.max(extentU - 0.15, 0)
	local limitV = math.max(extentV - 0.15, 0)
	local startU = math.clamp(p:Dot(u), -limitU * 0.85, limitU * 0.85)
	local startV = math.clamp(p:Dot(v), -limitV * 0.85, limitV * 0.85)
	local surface = normal * (depth + TUNING.CrackDepth * 0.3)
	local random = st.random

	-- Jagged crack lines spreading from the hit point.
	local lines = TUNING.CrackLines
	for line = 1, lines do
		local angle = (line - 1) / lines * math.pi * 2 + random:NextNumber(-0.35, 0.35)
		local cu, cv = startU, startV
		for segment = 1, TUNING.CrackSegments do
			angle += random:NextNumber(-0.5, 0.5)
			local length = between(random, TUNING.CrackSegmentLength) * (1 - 0.2 * (segment - 1))
			local nu = math.clamp(cu + math.cos(angle) * length, -limitU, limitU)
			local nv = math.clamp(cv + math.sin(angle) * length, -limitV, limitV)
			local delta = Vector2.new(nu - cu, nv - cv)
			if delta.Magnitude < 0.2 then
				break
			end
			local t = (segment - 1) / math.max(TUNING.CrackSegments - 1, 1)
			local width = TUNING.CrackWidth.X + (TUNING.CrackWidth.Y - TUNING.CrackWidth.X) * t
			local fromLocal = surface + u * cu + v * cv
			local toLocal = surface + u * nu + v * nv
			local mid = (fromLocal + toLocal) / 2
			local localFrame = CFrame.lookAt(mid, toLocal, normal)
			newPart("Part", Vector3.new(width, TUNING.CrackDepth, delta.Magnitude), target.CFrame * localFrame, {
				Name = "Crack",
				Material = Enum.Material.SmoothPlastic,
				Color = TUNING.CrackColor,
			}, prop)
			cu, cv = nu, nv
			if math.abs(nu) >= limitU or math.abs(nv) >= limitV then
				break
			end
		end
	end

	-- Chips flying off the face, bouncing once on the ground and fading.
	local worldNormal = target.CFrame:VectorToWorldSpace(normal)
	local worldU = target.CFrame:VectorToWorldSpace(u)
	local hitPoint = target.CFrame:PointToWorldSpace(surface + u * startU + v * startV)
	local groundY = st.origin.Position.Y
	for _ = 1, TUNING.ChipCount do
		local size = between(random, TUNING.ChipSize)
		local chip = newPart("Part", Vector3.new(size, size * random:NextNumber(0.6, 1), size * random:NextNumber(0.6, 1)), CFrame.new(hitPoint + worldNormal * 0.3), {
			Name = "Chip",
			Material = target.Material,
			Color = target.Color,
		}, st.fx)
		local position = chip.CFrame.Position
		local velocity = worldNormal * random:NextNumber(10, 20) + worldU * random:NextNumber(-8, 8) + Vector3.new(0, random:NextNumber(6, 14), 0)
		local spin = Vector3.new(random:NextNumber(-12, 12), random:NextNumber(-12, 12), random:NextNumber(-12, 12))
		local rotation = Vector3.zero
		local started = clock()
		table.insert(st.animators, function(now: number, dt: number): boolean
			if chip.Parent == nil then
				return false
			end
			local age = now - started
			if age >= TUNING.ChipSeconds then
				chip:Destroy()
				return false
			end
			velocity += Vector3.new(0, -TUNING.Gravity * dt, 0)
			position += velocity * dt
			local floor = groundY + size * 0.3
			if position.Y < floor then
				position = Vector3.new(position.X, floor, position.Z)
				velocity = Vector3.new(velocity.X * 0.4, math.abs(velocity.Y) * 0.25, velocity.Z * 0.4)
				spin *= 0.5
			end
			rotation += spin * dt
			chip.CFrame = CFrame.new(position) * CFrame.Angles(rotation.X, rotation.Y, rotation.Z)
			local fadeFrom = TUNING.ChipSeconds - 0.3
			if age > fadeFrom then
				chip.Transparency = math.clamp((age - fadeFrom) / 0.3, 0, 1)
			end
			return true
		end)
	end

	-- A puff of dust off the face.
	local puff = newPart("Part", Vector3.new(1, 1, 1), CFrame.lookAt(hitPoint, hitPoint + worldNormal), {
		Name = "CrackDust",
		Transparency = 1,
	}, st.fx)
	local dust = newEmitter(puff, {
		Name = "Dust",
		Texture = TUNING.Textures.Smoke,
		Color = ColorSequence.new(Color3.fromRGB(196, 184, 166)),
		Size = sequence({ { 0, 1.5 }, { 1, 5 } }),
		Transparency = sequence({ { 0, 0.4 }, { 1, 1 } }),
		Speed = NumberRange.new(4, 9),
		Drag = 3,
		SpreadAngle = Vector2.new(60, 60),
		EmissionDirection = Enum.NormalId.Front,
		Lifetime = NumberRange.new(0.8, 1.2),
	})
	emit(dust, TUNING.CrackDust)
	Debris:AddItem(puff, 2.5)
end

----------------------------------------------------------------------------------------------------
-- Camera

local function applyCamera(st: State, view: CFrame)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	if camera.CameraType ~= Enum.CameraType.Scriptable then
		camera.CameraType = Enum.CameraType.Scriptable
	end
	camera.CFrame = view
	camera.FieldOfView = st.fov
end

local function shakeAmplitude(st: State, now: number): number
	if now >= st.shakeEnd or st.shakeAmp <= 0 then
		return 0
	end
	local span = math.max(st.shakeEnd - st.shakeStart, 1e-3)
	return st.shakeAmp * (1 - (now - st.shakeStart) / span)
end

local function shakeOffset(st: State, now: number, amplitude: number): CFrame
	local t = now * TUNING.ShakeFrequency
	local seed = st.shakeSeed
	local angle = math.rad(TUNING.ShakeDegrees) * amplitude
	local studs = TUNING.ShakeStuds * amplitude
	return CFrame.new(math.noise(t, 3.1, seed) * studs, math.noise(4.7, t, seed) * studs, 0)
		* CFrame.Angles(math.noise(t, seed, 0.5) * angle, math.noise(seed, t, 1.7) * angle, math.noise(2.3, seed, t) * angle * 0.5)
end

local function startShot(st: State, from: CFrame, to: CFrame, seconds: number, fov: number?, easing: Enum.EasingStyle?)
	if st.closed then
		return
	end
	if not finiteCFrame(to) then
		warnOnce("shot:to", "shot() needs a finite target CFrame")
		return
	end
	local start = if finiteCFrame(from) then from else st.camBase
	local duration = cleanSeconds(seconds, 0)
	local targetFov = if isFinite(fov) then math.clamp(fov :: number, TUNING.MinFov, TUNING.MaxFov) else st.fov
	local style = TUNING.DefaultEasing
	if typeof(easing) == "EnumItem" and (easing :: any).EnumType == Enum.EasingStyle then
		style = easing :: Enum.EasingStyle
	end
	st.followFocus = nil
	if duration <= 0 then
		st.camMode = "hold"
		st.camBase = to
		st.fov = targetFov
		return
	end
	st.camMode = "shot"
	st.camFrom = start
	st.camTo = to
	st.camT0 = clock()
	st.camDur = duration
	st.camStyle = style
	st.camDir = easingDirection(style)
	st.fovFrom = st.fov
	st.fovTo = targetFov
	st.camBase = start
end

local function startFollow(st: State, getFocus: () -> Vector3, offset: Vector3, seconds: number)
	if st.closed or typeof(getFocus) ~= "function" then
		return
	end
	local off = if finiteVector(offset) then offset else TUNING.FollowDefaultOffset
	st.camMode = "follow"
	st.followFocus = getFocus
	st.followOffset = off
	st.followEnd = clock() + cleanSeconds(seconds, 2)
	st.followPos = st.camBase.Position
	st.followLook = st.camBase.Position + st.camBase.LookVector * math.max(off.Magnitude, 1)
end

local function stepCamera(st: State, now: number, dt: number)
	if st.camMode == "shot" then
		local alpha = math.clamp((now - st.camT0) / math.max(st.camDur, 1e-3), 0, 1)
		local eased = TweenService:GetValue(alpha, st.camStyle, st.camDir)
		st.camBase = st.camFrom:Lerp(st.camTo, eased)
		st.fov = st.fovFrom + (st.fovTo - st.fovFrom) * eased
		if alpha >= 1 then
			st.camMode = "hold"
			st.camBase = st.camTo
			st.fov = st.fovTo
		end
	elseif st.camMode == "follow" then
		local getFocus = st.followFocus
		local ok, focus = false, nil :: any
		if getFocus then
			ok, focus = pcall(getFocus)
		end
		if ok and finiteVector(focus) then
			local target = focus :: Vector3
			st.followPos = st.followPos:Lerp(target + st.followOffset, 1 - math.exp(-TUNING.FollowPositionRate * dt))
			st.followLook = st.followLook:Lerp(target, 1 - math.exp(-TUNING.FollowLookRate * dt))
			if (st.followLook - st.followPos).Magnitude > 0.05 then
				st.camBase = CFrame.lookAt(st.followPos, st.followLook)
			end
		else
			st.camMode = "hold" -- the focus is gone (actor destroyed); hold the last frame
			st.followFocus = nil
		end
		if now >= st.followEnd then
			st.camMode = "hold"
			st.followFocus = nil
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Frame step and close

local closeState: (st: State) -> ()

local function runAnimators(st: State, now: number, dt: number)
	local list = st.animators
	for index = #list, 1, -1 do
		if st.closed then
			return
		end
		local animator = list[index]
		if animator then
			local ok, keep = pcall(animator, now, dt)
			if (not ok or keep ~= true) and list[index] == animator then
				table.remove(list, index)
			end
		end
	end
end

local function step(st: State, dt: number)
	if st.closed then
		return
	end
	local now = clock()
	local delta = math.clamp(if isFinite(dt) then dt else 0, 0, TUNING.MaxStepSeconds)
	local elapsed = now - st.openedAt

	local skipAfter = CinematicConfig.Stage.SkipAfterSeconds
	if not st.skipShown and not st.skipped and elapsed >= (if isFinite(skipAfter) then skipAfter else 1) then
		showSkip(st)
	end
	local maxSeconds = CinematicConfig.Stage.MaxSeconds
	local limit = (if isFinite(maxSeconds) then maxSeconds else 32) + TUNING.WatchdogGraceSeconds
	if elapsed >= limit then
		if not st.watchdogFired then
			st.watchdogFired = true
			warn("[CinematicStage] the stage stayed open too long; skipping")
			triggerSkip(st)
			if st.closed then
				return
			end
		elseif elapsed >= limit + TUNING.WatchdogCloseSeconds then
			closeState(st)
			return
		end
	end

	stepCamera(st, now, delta)
	local view = st.camBase
	local amplitude = shakeAmplitude(st, now)
	if amplitude > 0 then
		view *= shakeOffset(st, now, amplitude)
	end
	applyCamera(st, view)
	if st.speedOn then
		updateSpeedLines(st, view, delta)
	end
	runAnimators(st, now, delta)
	if st.closed then
		return
	end
	reassert(st)
end

local function restoreCamera(st: State)
	local saved = st.saved
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	pcall(function()
		camera.FieldOfView = saved.fov
		camera.CFrame = saved.cframe
	end)
	pcall(function()
		local subject: Instance? = saved.subject
		if subject == nil or subject.Parent == nil then
			local character = player.Character
			subject = if character then character:FindFirstChildOfClass("Humanoid") else nil
		end
		if subject then
			camera.CameraSubject = subject
		end
	end)
	pcall(function()
		camera.CameraType = saved.cameraType
	end)
end

closeState = function(st: State)
	if st.closed then
		return
	end
	st.closed = true
	pcall(function()
		RunService:UnbindFromRenderStep(TUNING.RenderStepName)
	end)
	if st.inputSunk then
		st.inputSunk = false
		pcall(function()
			ContextActionService:UnbindAction(TUNING.SinkActionName)
		end)
	end
	unbindSkipKey(st)
	for _, connection in st.connections do
		connection:Disconnect()
	end
	table.clear(st.connections)
	for _, tween in st.tweens do
		pcall(function()
			tween:Cancel()
		end)
	end
	table.clear(st.tweens)
	st.flashTween = nil
	table.clear(st.animators)
	table.clear(st.skipCallbacks)
	st.followFocus = nil

	restoreOverrides(st)
	for kind in st.coreGui do
		pcall(function()
			if not StarterGui:GetCoreGuiEnabled(kind) then
				StarterGui:SetCoreGuiEnabled(kind, true)
			end
		end)
	end
	table.clear(st.coreGui)
	restoreCamera(st)

	for _, inst in st.created do
		pcall(function()
			inst:Destroy()
		end)
	end
	table.clear(st.created)
	pcall(function()
		st.root:Destroy()
	end)
	table.clear(st.setParts)
	table.clear(st.setEmitters)
	table.clear(st.setLights)
	table.clear(st.speedLines)
	st.speedRig = nil
	st.speedCloud = nil
	st.speedEmitter = nil
	st.keyLight = nil
	st.grade = nil
	st.bloom = nil
	st.sunRays = nil
	st.flashFrame = nil
	st.skipHolder = nil
	table.clear(st.atmospheres)
	table.clear(st.skies)
	if current == st then
		current = nil
	end
end

----------------------------------------------------------------------------------------------------
-- Open

local function stageOrigin(): CFrame
	local origin: any = CinematicConfig.Stage.Origin
	if typeof(origin) == "CFrame" and finiteCFrame(origin) then
		return CFrame.new(origin.Position)
	elseif finiteVector(origin) then
		return CFrame.new(origin)
	end
	return CFrame.new(0, 4000, 0)
end

local function newState(): State
	local origin = stageOrigin()
	local root = Instance.new("Model")
	root.Name = "CinematicStage"
	local set = Instance.new("Model")
	set.Name = "Set"
	set.Parent = root
	local props = Instance.new("Folder")
	props.Name = "Props"
	props.Parent = root
	local fx = Instance.new("Folder")
	fx.Name = "Effects"
	fx.Parent = root
	local camera = workspace.CurrentCamera
	local look = CFrame.lookAt(origin.Position + TUNING.OpenCameraOffset, origin.Position + TUNING.OpenLookOffset)
	local now = clock()
	return {
		closed = false,
		openedAt = now,
		root = root,
		set = set,
		fx = fx,
		props = props,
		origin = origin,
		saved = {
			cameraType = if camera then camera.CameraType else Enum.CameraType.Custom,
			subject = if camera then camera.CameraSubject else nil,
			fov = if camera then camera.FieldOfView else 70,
			cframe = if camera then camera.CFrame else CFrame.new(),
		},
		overrides = {},
		overrideIndex = {},
		connections = {},
		tweens = {},
		animators = {},
		created = {},
		setParts = {},
		setEmitters = {},
		setLights = {},
		setHidden = false,
		coreGui = {},
		inputSunk = false,
		skipKeyBound = false,
		camMode = "hold",
		camFrom = look,
		camTo = look,
		camT0 = now,
		camDur = 0,
		camStyle = TUNING.DefaultEasing,
		camDir = Enum.EasingDirection.InOut,
		camBase = look,
		fov = TUNING.DefaultFov,
		fovFrom = TUNING.DefaultFov,
		fovTo = TUNING.DefaultFov,
		followFocus = nil,
		followOffset = TUNING.FollowDefaultOffset,
		followEnd = now,
		followPos = look.Position,
		followLook = origin.Position,
		shakeAmp = 0,
		shakeStart = now,
		shakeEnd = now,
		shakeSeed = 0,
		flashFrame = nil,
		flashTween = nil,
		skipHolder = nil,
		skipShown = false,
		skipped = false,
		watchdogFired = false,
		skipCallbacks = {},
		skyMode = nil,
		atmospheres = {},
		skies = {},
		grade = nil,
		bloom = nil,
		sunRays = nil,
		keyLight = nil,
		speedRig = nil,
		speedCloud = nil,
		speedEmitter = nil,
		speedLines = {},
		speedOn = false,
		lavaPoint = nil,
		random = Random.new(),
	}
end

local function setup(st: State)
	local camera = workspace.CurrentCamera
	local playerGui = player:FindFirstChildOfClass("PlayerGui")

	-- Everything the player had on screen goes away first (the stage's own UI is made after).
	if playerGui then
		hideGuis(st, playerGui)
	end
	for _, kind in TUNING.HideCoreGui do
		pcall(function()
			if StarterGui:GetCoreGuiEnabled(kind) then
				StarterGui:SetCoreGuiEnabled(kind, false)
				st.coreGui[kind] = true
			end
		end)
	end
	pcall(function()
		GuiService.SelectedObject = nil
	end)
	-- The mouse stays free on desktop so SKIP can be clicked even from first person.
	override(st, UserInputService, "MouseBehavior", Enum.MouseBehavior.Default)
	override(st, UserInputService, "MouseIconEnabled", true)
	st.inputSunk = pcall(function()
		ContextActionService:BindActionAtPriority(TUNING.SinkActionName, function()
			return Enum.ContextActionResult.Sink
		end, false, TUNING.InputSinkPriority, table.unpack(SINK_INPUTS))
	end)

	-- The set.
	local random = Random.new(TUNING.Seed)
	buildIsland(st, random)
	buildClouds(st, random)
	buildMountains(st, random)
	buildKeyLight(st)
	collectSet(st, st.set)
	st.root:SetAttribute("GroundY", st.origin.Position.Y)
	st.root:SetAttribute("GroundRadius", TUNING.GroundRadius)
	st.root.WorldPivot = st.origin
	st.root.Parent = workspace

	-- Lighting, UI, camera.
	setupLighting(st, camera)
	applySky(st, DEFAULT_SKY_MODE)
	buildUi(st, playerGui)
	fade(st, Color3.new(0, 0, 0), TUNING.OpenFadeSeconds, 0) -- hides the cut from the HQ
	applyCamera(st, st.camBase)
	RunService:BindToRenderStep(TUNING.RenderStepName, TUNING.RenderPriority, function(dt: number)
		local ok, err = pcall(step, st, dt)
		if not ok then
			warnOnce("step", "frame step failed: " .. tostring(err))
		end
	end)
end

local function makeStage(st: State): Stage
	local stage: Stage = {
		root = st.root,
		origin = st.origin,
		shot = function(_self: Stage, from: CFrame, to: CFrame, seconds: number, fov: number?, easing: Enum.EasingStyle?)
			startShot(st, from, to, seconds, fov, easing)
		end,
		follow = function(_self: Stage, getFocus: () -> Vector3, offset: Vector3, seconds: number)
			startFollow(st, getFocus, offset, seconds)
		end,
		shake = function(_self: Stage, intensity: number, seconds: number)
			if st.closed or not isFinite(intensity) or not isFinite(seconds) then
				return
			end
			local amplitude = math.clamp(intensity, 0, TUNING.ShakeMax) * motionScale()
			local duration = math.clamp(seconds, 0, TUNING.MaxEffectSeconds)
			if amplitude <= 0 or duration <= 0 then
				return
			end
			local now = clock()
			if amplitude >= shakeAmplitude(st, now) then -- the stronger shake wins
				st.shakeAmp = amplitude
				st.shakeStart = now
				st.shakeEnd = now + duration
				st.shakeSeed = st.random:NextNumber(0, 1000)
			end
		end,
		flash = function(_self: Stage, color: Color3, seconds: number)
			if st.closed then
				return
			end
			local tint = if typeof(color) == "Color3" then color else Color3.new(1, 1, 1)
			local peak = 1 - (1 - TUNING.FlashPeakTransparency) * motionScale()
			fade(st, tint, cleanSeconds(seconds, 0.3), peak)
		end,
		sky = function(_self: Stage, mode: string)
			if st.closed or typeof(mode) ~= "string" then
				return
			end
			applySky(st, mode)
		end,
		volcano = function(_self: Stage): Vector3
			return buildVolcano(st)
		end,
		lavaSplash = function(_self: Stage, at: Vector3)
			lavaSplash(st, at)
		end,
		shockRing = function(_self: Stage, at: Vector3, radius: number, color: Color3)
			shockRing(st, at, radius, color)
		end,
		beam = function(_self: Stage, from: () -> Vector3, to: () -> Vector3, color: Color3, seconds: number)
			energyBeam(st, from, to, color, seconds)
		end,
		prop = function(_self: Stage, kind: string, at: CFrame): Model
			return buildProp(st, kind, at)
		end,
		crack = function(_self: Stage, prop: Model, at: Vector3)
			crack(st, prop, at)
		end,
		onSkip = function(_self: Stage, callback: () -> ())
			if st.closed or typeof(callback) ~= "function" then
				return
			end
			if st.skipped then
				task.spawn(safeCall, callback)
			else
				table.insert(st.skipCallbacks, callback)
			end
		end,
		close = function(_self: Stage)
			closeState(st)
		end,
		isOpen = function(_self: Stage): boolean
			return not st.closed
		end,
	}
	return stage
end

--- CinematicStage.open(): builds the stage and takes the screen. Only one stage is open at a time:
--- opening another closes the first.
function CinematicStage.open(): Stage
	local previous = current
	if previous then
		warn("[CinematicStage] open() while a stage was open; closing the old one first")
		closeState(previous)
	end
	local st = newState()
	current = st
	local ok, err = pcall(setup, st)
	if not ok then
		warn("[CinematicStage] could not open the stage: " .. tostring(err))
		closeState(st)
		-- Hand back a closed stage with a fresh, unparented root so callers can still parent into it.
		local spare = Instance.new("Model")
		spare.Name = "CinematicStage"
		st.root = spare
	end
	return makeStage(st)
end

--- True while a stage is open.
function CinematicStage.isOpen(): boolean
	return current ~= nil
end

return CinematicStage
