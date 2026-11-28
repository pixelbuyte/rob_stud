--!strict
-- Canal Ward weather: everything the player sees and hears. LocalScript in StarterPlayer.StarterPlayerScripts.
--   * two rain layers that follow the camera (far curtain + dense near layer), blown by the server wind
--   * rain switches off over the camera when it is under cover (awning, canopy, bridge, indoors) and the rain bed
--     crossfades to the "rain on roof" loop
--   * splashes on open ground and expanding ripples on puddles / the canal, placed by ray casts from the sky down,
--     so they only land on surfaces open to the rain
--   * drips from every CW_DripEdge (awnings, shelter, market eaves), steam from CW_Steam vents
--   * lightning bolt + double flash + distance-delayed thunder, all synced from the server state
-- Effects scale with the player's graphics quality level and are lighter on touch devices.

local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Config = require(ReplicatedStorage:WaitForChild("WeatherConfig")) :: any
local state = ReplicatedStorage:WaitForChild("CW_Weather")
local camera = Workspace.CurrentCamera
local player = Players.LocalPlayer
local TAGS = Config.Tags

local fx = Instance.new("Folder")
fx.Name = "CW_WeatherFX"
fx.Parent = Workspace -- local instance: never replicates

-- ------------------------------------------------------------------ helpers
local function quality(): number
	local ok, lvl = pcall(function()
		return (UserSettings():GetService("UserGameSettings") :: any).SavedQualityLevel.Value
	end)
	local q = (ok and type(lvl) == "number" and lvl > 0) and lvl or 6 -- 0 = Automatic
	local s = math.clamp(q / 10, 0.25, 1)
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		s *= 0.6
	end
	return s
end

local function host(name: string, size: Vector3): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Transparency = 1
	p.Size = size
	p.Parent = fx
	return p
end

local function emitter(parent: Instance, props: { [string]: any }): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.LockedToPart = false
	for k, v in props do
		(e :: any)[k] = v
	end
	e.Parent = parent
	return e
end

local function sound(id: string, looped: boolean, volume: number): Sound?
	if id == "" then
		return nil
	end
	local s = Instance.new("Sound")
	s.SoundId = id
	s.Looped = looped
	s.Volume = volume
	s.Parent = SoundService
	return s
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = false
local function refreshFilter()
	local list: { Instance } = { fx }
	if player.Character then
		table.insert(list, player.Character)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	rayParams.FilterDescendantsInstances = list
end
refreshFilter()
player.CharacterAdded:Connect(refreshFilter)
Players.PlayerAdded:Connect(function(p)
	p.CharacterAdded:Connect(refreshFilter)
end)

-- ------------------------------------------------------------------ rain layers
local tex = Config.Textures
local P = Config.Particles
local rainColor = ColorSequence.new(Color3.fromRGB(198, 210, 226))
local farHost = host("RainFar", Vector3.new(150, 1, 150))
local nearHost = host("RainNear", Vector3.new(34, 1, 34))
local rainProps = {
	Texture = tex.RainStreak,
	Orientation = Enum.ParticleOrientation.VelocityParallel,
	EmissionDirection = Enum.NormalId.Bottom,
	Shape = Enum.ParticleEmitterShape.Box,
	ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
	Speed = NumberRange.new(P.RainSpeed * 0.9, P.RainSpeed * 1.1),
	Size = NumberSequence.new(2.4),
	Squash = NumberSequence.new(tex.RainStreak == "" and -2.5 or 0), -- stretch the default sprite into a streak
	Transparency = NumberSequence.new(0.55),
	LightInfluence = 0.85, -- streaks pick up the lamp and neon colours
	LightEmission = 0.15,
	Brightness = 1.4,
	Color = rainColor,
}
local farRain = emitter(farHost, rainProps)
farRain.Lifetime = NumberRange.new(1.0, 1.15)
local nearRain = emitter(nearHost, rainProps)
nearRain.Lifetime = NumberRange.new(0.4, 0.5)
nearRain.Transparency = NumberSequence.new(0.7)

-- ------------------------------------------------------------------ splashes + ripples
local splashHost = host("Splashes", Vector3.new(1, 1, 1))
local splashAtt = Instance.new("Attachment")
splashAtt.Parent = splashHost
local splash = emitter(splashAtt, {
	Texture = tex.Splash,
	Enabled = false,
	Orientation = Enum.ParticleOrientation.FacingCameraWorldUp,
	Lifetime = NumberRange.new(0.18, 0.28),
	Speed = NumberRange.new(0),
	Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0.8) }),
	Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) }),
	LightInfluence = 0.9,
	Color = rainColor,
})
local ripple = emitter(splashAtt, {
	Texture = tex.Ripple,
	Enabled = false,
	Orientation = Enum.ParticleOrientation.VelocityPerpendicular, -- lies flat: velocity is straight up
	EmissionDirection = Enum.NormalId.Top,
	SpreadAngle = Vector2.zero,
	Lifetime = NumberRange.new(0.6, 0.9),
	Speed = NumberRange.new(0.01),
	Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1.6) }),
	Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1) }),
	LightInfluence = 1,
	Color = rainColor,
})

local function isWater(result: RaycastResult): boolean
	local inst = result.Instance
	if inst:IsA("Terrain") then
		return result.Material == Enum.Material.Water
	end
	return CollectionService:HasTag(inst, TAGS.Puddle) or CollectionService:HasTag(inst, TAGS.Water)
end

local rng = Random.new()
local splashBudget = 0
local function stepSplashes(dt: number, rain: number, q: number)
	splashBudget += P.SplashesPerSecond * rain * q * dt
	local camPos = camera.CFrame.Position
	local look = camera.CFrame.LookVector
	local centre = camPos + Vector3.new(look.X, 0, look.Z).Unit * P.SplashRadius * 0.55
	while splashBudget >= 1 do
		splashBudget -= 1
		local a = rng:NextNumber(0, 2 * math.pi)
		local r = P.SplashRadius * math.sqrt(rng:NextNumber())
		local o = Vector3.new(centre.X + math.cos(a) * r, camPos.Y + 120, centre.Z + math.sin(a) * r)
		local hit = Workspace:Raycast(o, Vector3.new(0, -260, 0), rayParams)
		-- the first thing hit from the sky is, by definition, open to the rain
		if hit and hit.Normal.Y > 0.75 and not CollectionService:HasTag(hit.Instance, TAGS.NoRain) then
			splashAtt.WorldPosition = hit.Position + hit.Normal * 0.05
			if isWater(hit) then
				ripple:Emit(1)
			else
				splash:Emit(1)
			end
		end
	end
end

-- ------------------------------------------------------------------ drips + steam (tagged parts)
local drips: { [BasePart]: ParticleEmitter } = {}
local function addDrip(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	drips[part] = emitter(part, {
		Texture = tex.Drip,
		Shape = Enum.ParticleEmitterShape.Box,
		ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume,
		EmissionDirection = Enum.NormalId.Bottom,
		Orientation = Enum.ParticleOrientation.VelocityParallel,
		Speed = NumberRange.new(2, 5),
		Acceleration = Vector3.new(0, -Workspace.Gravity * 0.5, 0),
		Lifetime = NumberRange.new(0.5, 0.8),
		Size = NumberSequence.new(0.35),
		Transparency = NumberSequence.new(0.35),
		LightInfluence = 0.9,
		Color = rainColor,
		Rate = 0,
	})
end
local function addSteam(part: Instance)
	if not part:IsA("BasePart") then
		return
	end
	emitter(part, {
		Texture = tex.Mist,
		EmissionDirection = Enum.NormalId.Top,
		Speed = NumberRange.new(2, 4),
		SpreadAngle = Vector2.new(12, 12),
		Lifetime = NumberRange.new(4, 6),
		Rotation = NumberRange.new(0, 360),
		RotSpeed = NumberRange.new(-15, 15),
		Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.2), NumberSequenceKeypoint.new(1, 7) }),
		Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.55), NumberSequenceKeypoint.new(1, 1) }),
		LightInfluence = 1,
		Color = ColorSequence.new(Color3.fromRGB(190, 196, 204)),
		Rate = P.SteamRate,
	})
end
for _, p in CollectionService:GetTagged(TAGS.DripEdge) do
	addDrip(p)
end
for _, p in CollectionService:GetTagged(TAGS.Steam) do
	addSteam(p)
end
CollectionService:GetInstanceAddedSignal(TAGS.DripEdge):Connect(addDrip)
CollectionService:GetInstanceAddedSignal(TAGS.Steam):Connect(addSteam)
CollectionService:GetInstanceRemovedSignal(TAGS.DripEdge):Connect(function(p)
	drips[p :: BasePart] = nil
end)

local dripTimer = 0
local function stepDrips(dt: number, rain: number, q: number)
	dripTimer -= dt
	if dripTimer > 0 then
		return
	end
	dripTimer = 0.5
	local camPos = camera.CFrame.Position
	for part, e in drips do
		local near = (part.Position - camPos).Magnitude < P.DripRange
		e.Rate = near and part.Size.X * 2.5 * rain * q or 0
	end
end

-- ------------------------------------------------------------------ audio
local rainBed = sound(Config.Sounds.RainLoop, true, 0)
local roofBed = sound(Config.Sounds.RainOnRoof, true, 0)
if rainBed then
	rainBed:Play()
end
if roofBed then
	roofBed:Play()
end

-- ------------------------------------------------------------------ lightning
local function bolt(pos: Vector3, seed: number)
	local r = Random.new(seed)
	local top = pos + Vector3.new(r:NextNumber(-60, 60), 700, r:NextNumber(-60, 60))
	local pts = { top }
	local n = 12
	for i = 1, n do
		local t = i / n
		local base = top:Lerp(pos, t)
		table.insert(pts, base + Vector3.new(r:NextNumber(-25, 25), 0, r:NextNumber(-25, 25)) * (1 - t * 0.5))
	end
	local parts = {}
	for i = 1, #pts - 1 do
		local a, b = pts[i], pts[i + 1]
		local seg = Instance.new("Part")
		seg.Anchored = true
		seg.CanCollide = false
		seg.CanQuery = false
		seg.CanTouch = false
		seg.CastShadow = false
		seg.Material = Enum.Material.Neon
		seg.Color = Color3.fromRGB(205, 220, 255)
		seg.Size = Vector3.new(2.2, 2.2, (b - a).Magnitude)
		seg.CFrame = CFrame.lookAt((a + b) / 2, b)
		seg.Parent = fx
		table.insert(parts, seg)
	end
	task.delay(0.22, function()
		for _, p in parts do
			p:Destroy()
		end
	end)
end

local flashing = false
local function flash()
	if flashing then
		return
	end
	flashing = true
	local F = Config.Lighting.Flash
	local b0, e0 = Lighting.Brightness, Lighting.ExposureCompensation
	for _ = 1, F.Flickers do
		Lighting.Brightness = F.Brightness
		Lighting.ExposureCompensation = F.Exposure
		task.wait(F.Duration * 0.5)
		Lighting.Brightness = b0 + (F.Brightness - b0) * 0.25
		Lighting.ExposureCompensation = e0 + 0.3
		task.wait(F.Duration * 0.7)
	end
	Lighting.Brightness = b0
	Lighting.ExposureCompensation = e0
	flashing = false
end

local function onStrike()
	if ((state:GetAttribute("Strike") :: number?) or 0) == 0 then
		return
	end
	local pos = (state:GetAttribute("StrikePos") :: Vector3?) or Vector3.new(600, 0, 0)
	local seed = (state:GetAttribute("StrikeSeed") :: number?) or 1
	bolt(pos, seed)
	task.spawn(flash)
	local ids = Config.Sounds.Thunder
	local id = ids[rng:NextInteger(1, #ids)]
	if id ~= "" then
		local dist = (camera.CFrame.Position - pos).Magnitude
		task.delay(dist / Config.Lightning.SpeedOfSound, function()
			local s = sound(id, false, math.clamp(1.4 - dist / 1400, 0.35, 1))
			if s then
				s.PlaybackSpeed = rng:NextNumber(0.85, 1.08)
				s:Play()
				s.Ended:Once(function()
					s:Destroy()
				end)
			end
		end)
	end
end
state:GetAttributeChangedSignal("Strike"):Connect(onStrike)

-- ------------------------------------------------------------------ per frame
local cover = 0 -- 0 open sky .. 1 under cover (smoothed)
local coverTimer = 0
local q = quality()
local qTimer = 0

RunService.RenderStepped:Connect(function(dt)
	local rain = (state:GetAttribute("Rain") :: number?) or 0.8
	local wind = (state:GetAttribute("Wind") :: Vector3?) or Vector3.zero
	qTimer -= dt
	if qTimer <= 0 then
		qTimer = 2
		q = quality()
	end
	local cf = camera.CFrame
	local pos = cf.Position
	local flat = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	flat = flat.Magnitude > 1e-3 and flat.Unit or Vector3.zAxis
	-- cover test a few times a second
	coverTimer -= dt
	if coverTimer <= 0 then
		coverTimer = 0.15
		local hit = Workspace:Raycast(pos, Vector3.new(0, 300, 0), rayParams)
		local target = (hit and not CollectionService:HasTag(hit.Instance, TAGS.NoRain)) and 1 or 0
		cover += (target - cover) * 0.5
	end
	-- the curtain sits upwind so blown rain arrives over the camera
	farHost.CFrame = CFrame.new(pos + flat * 45 + Vector3.new(0, 55, 0) - wind * 0.5)
	nearHost.CFrame = CFrame.new(pos + flat * 6 + Vector3.new(0, 20, 0) - wind * 0.2)
	farRain.Acceleration = wind * 2
	nearRain.Acceleration = wind * 2
	farRain.Rate = P.RainRate * rain * q
	nearRain.Rate = P.RainNearRate * rain * q * (1 - cover)
	stepSplashes(dt, rain, q)
	stepDrips(dt, rain, q)
	if rainBed then
		rainBed.Volume = (0.2 + 0.55 * rain) * (1 - cover * 0.6)
	end
	if roofBed then
		roofBed.Volume = (0.15 + 0.5 * rain) * cover
	end
end)
