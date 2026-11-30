--!strict
-- Client-side surface impacts (brief ENV 05): per-material dust / chips / sparks bursts, persistent impact marks and
-- sounds. Everything is pooled: one emitter set per surface category on a single anchored host, marks in a ring buffer
-- (oldest reused first), at most MAX_VOICES impact sounds at once. Nothing here affects gameplay.
--
--   SurfaceImpact.play(part: BasePart?, position: Vector3, normal: Vector3, surface: string?)
--       surface: explicit category, else the kit module's Material attribute, else the part's Roblox Material.
--   SurfaceImpact.setQuality(preset)   SurfaceImpact.clear()

local Workspace = game:GetService("Workspace")
local SoundService = game:GetService("SoundService")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)

local SurfaceImpact = {}

local MAX_VOICES = 24
local quality: EnvConfig.QualityPreset = EnvConfig.Quality[EnvConfig.DefaultQuality]

local fxFolder: Folder? = nil
local host: Part? = nil
type Set = { att: Attachment, dust: ParticleEmitter, chips: ParticleEmitter?, sparks: ParticleEmitter? }
local sets: { [string]: Set } = {}
local marks: { { part: Part, born: number } } = {}
local markHead = 0
local voices: { Sound } = {}
local voiceHead = 0

local function folder(): Folder
	if fxFolder and fxFolder.Parent then
		return fxFolder
	end
	local f = Workspace:FindFirstChild(EnvConfig.FxFolderName)
	if not f then
		f = Instance.new("Folder")
		f.Name = EnvConfig.FxFolderName
		f.Parent = Workspace
	end
	fxFolder = f :: Folder
	return fxFolder :: Folder
end

local function hostPart(): Part
	if host and host.Parent then
		return host
	end
	local p = Instance.new("Part")
	p.Name = "ImpactHost"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Transparency = 1
	p.Size = Vector3.one * 0.2
	p.Parent = folder()
	host = p
	return p
end

local function emitter(att: Attachment, color: Color3, kind: string): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Enabled = false
	e.LockedToPart = false
	e.Color = ColorSequence.new(color)
	e.LightInfluence = 1
	if kind == "dust" then
		e.Lifetime = NumberRange.new(0.5, 1.1)
		e.Speed = NumberRange.new(2, 6)
		e.SpreadAngle = Vector2.new(35, 35)
		e.Drag = 4
		e.Acceleration = Vector3.new(0, -2, 0)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.3), NumberSequenceKeypoint.new(1, 1.4) })
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-40, 40)
	elseif kind == "chips" then
		e.Lifetime = NumberRange.new(0.4, 0.8)
		e.Speed = NumberRange.new(8, 16)
		e.SpreadAngle = Vector2.new(50, 50)
		e.Acceleration = Vector3.new(0, -60, 0)
		e.Size = NumberSequence.new(0.12)
		e.Transparency = NumberSequence.new(0)
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-300, 300)
	else -- sparks
		e.Lifetime = NumberRange.new(0.15, 0.35)
		e.Speed = NumberRange.new(14, 30)
		e.SpreadAngle = Vector2.new(60, 60)
		e.Acceleration = Vector3.new(0, -50, 0)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.12), NumberSequenceKeypoint.new(1, 0) })
		e.LightEmission = 1
		e.LightInfluence = 0
		e.Orientation = Enum.ParticleOrientation.VelocityParallel
		e.Squash = NumberSequence.new(-1.5)
		e.Color = ColorSequence.new(Color3.fromRGB(255, 200, 110), Color3.fromRGB(255, 120, 40))
	end
	e.Parent = att
	return e
end

local function setFor(surface: string): Set
	local s = sets[surface]
	if s then
		return s
	end
	local style = EnvConfig.Surfaces[surface] or EnvConfig.Surfaces.concrete
	local att = Instance.new("Attachment")
	att.Name = surface
	att.Parent = hostPart()
	s = {
		att = att,
		dust = emitter(att, style.dust, "dust"),
		chips = if style.chips then emitter(att, style.chips, "chips") else nil,
		sparks = if style.sparks then emitter(att, Color3.new(1, 0.7, 0.3), "sparks") else nil,
	}
	sets[surface] = s
	return s :: Set
end

local function resolve(part: BasePart?, surface: string?): string
	if surface and EnvConfig.Surfaces[surface] then
		return surface
	end
	if part then
		local m: Instance? = part
		while m and m ~= Workspace do
			local a = m:GetAttribute("Material")
			if type(a) == "string" and EnvConfig.Surfaces[a] then
				return a
			end
			m = m.Parent
		end
		return EnvConfig.MaterialToSurface[part.Material] or "concrete"
	end
	return "concrete"
end

-- The kit module a part belongs to may carry "Exposed" (EnvConfig.Exposed key) and its current "State".
local function exposedOf(part: BasePart?): ({ surface: string, fromState: number, scale: number }?, number)
	local m: Instance? = part
	while m and m ~= Workspace do
		local a = m:GetAttribute("Exposed")
		if type(a) == "string" then
			local st = m:GetAttribute("State")
			return EnvConfig.Exposed[a], if type(st) == "number" then st else 1
		end
		m = m.Parent
	end
	return nil, 1
end

local function mark(style: EnvConfig.SurfaceStyle, part: BasePart?, pos: Vector3, normal: Vector3)
	if style.markSize <= 0 or quality.marksMax <= 0 then
		return
	end
	-- only on static, solid surfaces (marks on moving props would float)
	if part and (not part.Anchored or part.Transparency > 0.9 and not part.CanQuery) then
		return
	end
	markHead = markHead % quality.marksMax + 1
	local slot = marks[markHead]
	local p: Part
	if slot then
		p = slot.part
	else
		p = Instance.new("Part")
		p.Name = "Mark"
		p.Shape = Enum.PartType.Cylinder
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.SmoothPlastic
		p.Parent = folder()
		marks[markHead] = { part = p, born = 0 }
		slot = marks[markHead]
	end
	local s = style.markSize * (0.8 + math.random() * 0.4)
	p.Size = Vector3.new(0.02, s, s)
	p.Color = style.mark
	p.Transparency = 0.15
	-- cylinder axis is X: point it along the surface normal
	local n = if normal.Magnitude > 1e-3 then normal.Unit else Vector3.yAxis
	local up = if math.abs(n.Y) > 0.95 then Vector3.xAxis else Vector3.yAxis
	p.CFrame = CFrame.fromMatrix(pos + n * 0.012, n, up:Cross(n).Unit)
	;(slot :: any).born = os.clock()
end

local function sound(style: EnvConfig.SurfaceStyle, pos: Vector3)
	if style.sound == "" then
		return
	end
	voiceHead = voiceHead % MAX_VOICES + 1
	local s = voices[voiceHead]
	if not s then
		s = Instance.new("Sound")
		s.RollOffMaxDistance = 140
		s.RollOffMinDistance = 6
		voices[voiceHead] = s
	end
	local att = setFor("concrete").att -- any attachment on the host gives 3D position
	s.SoundId = style.sound
	s.Volume = style.volume
	s.PlaybackSpeed = 0.9 + math.random() * 0.2
	s.Parent = att
	att.WorldPosition = pos
	s:Play()
	local _ = SoundService
end

function SurfaceImpact.play(part: BasePart?, pos: Vector3, normal: Vector3, surface: string?)
	local cam = Workspace.CurrentCamera
	if cam and (cam.CFrame.Position - pos).Magnitude > quality.effectDistance then
		return
	end
	local cat = resolve(part, surface)
	local style = EnvConfig.Surfaces[cat] or EnvConfig.Surfaces.concrete
	local s = setFor(cat)
	local n = if normal.Magnitude > 1e-3 then normal.Unit else Vector3.yAxis
	s.att.WorldCFrame = CFrame.lookAt(pos, pos + n) * CFrame.Angles(-math.pi / 2, 0, 0) -- emit along +Y = normal
	local k = quality.particleScale
	s.dust:Emit(math.max(1, math.round(6 * k)))
	if s.chips then
		s.chips:Emit(math.max(1, math.round(5 * k)))
	end
	if s.sparks then
		s.sparks:Emit(math.max(1, math.round(8 * k)))
	end
	mark(style, part, pos, n)
	sound(style, pos)
	-- a broken face shows what is behind it (plaster: lath splinters; concrete: rebar sparks)
	local ex, state = exposedOf(part)
	if ex and state >= ex.fromState then
		local e = setFor(ex.surface)
		e.att.WorldCFrame = s.att.WorldCFrame
		local ek = k * ex.scale
		if e.chips then
			e.chips:Emit(math.max(1, math.round(5 * ek)))
		end
		if e.sparks then
			e.sparks:Emit(math.max(1, math.round(8 * ek)))
		end
	end
end

-- Big burst used for state changes (wall cracks, breach, glass shatter, lamp spark).
function SurfaceImpact.burst(pos: Vector3, normal: Vector3, surface: string, scale: number)
	local s = setFor(surface)
	local n = if normal.Magnitude > 1e-3 then normal.Unit else Vector3.yAxis
	s.att.WorldCFrame = CFrame.lookAt(pos, pos + n) * CFrame.Angles(-math.pi / 2, 0, 0)
	local k = quality.particleScale * scale
	s.dust:Emit(math.max(2, math.round(20 * k)))
	if s.chips then
		s.chips:Emit(math.max(2, math.round(16 * k)))
	end
	if s.sparks then
		s.sparks:Emit(math.max(2, math.round(14 * k)))
	end
end

function SurfaceImpact.sparks(pos: Vector3)
	local s = setFor("metal")
	s.att.WorldPosition = pos
	if s.sparks then
		s.sparks:Emit(math.round(24 * quality.particleScale))
	end
end

function SurfaceImpact.setQuality(preset: EnvConfig.QualityPreset)
	quality = preset
	for i = #marks, preset.marksMax + 1, -1 do
		marks[i].part:Destroy()
		marks[i] = nil
	end
	markHead = math.min(markHead, preset.marksMax)
end

function SurfaceImpact.clear()
	for _, m in marks do
		m.part:Destroy()
	end
	table.clear(marks)
	markHead = 0
	for _, s in sets do
		s.dust:Clear()
		if s.chips then
			s.chips:Clear()
		end
		if s.sparks then
			s.sparks:Clear()
		end
	end
end

-- expire old marks (called by EnvClient a few times a second)
function SurfaceImpact.step()
	local t = os.clock()
	for _, m in marks do
		if m.born > 0 and t - m.born > quality.markLifetime then
			m.part.Transparency = 1
			m.born = 0
		end
	end
end

return SurfaceImpact
