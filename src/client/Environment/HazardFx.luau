--!strict
-- Client effects for industrial hazards (cosmetic only; HazardService owns every state).
--   * EnvFx "Explosion" { model, pos, radius, at }: a visual-only Explosion (no blast pressure, no joint breaking) and
--     a large metal burst.
--   * EnvFx "Detach" { model, part, debris, pos, at }: the shot-off valve's debris chunks fly along the vent direction.
--   * attributes on EnvHazard models, so late joiners see the current state:
--       Burning / BurnUntil   a Fire at the kit's fire position until BurnUntil
--       Venting / VentAt / VentSeconds   a gas jet at the vent, along the vent direction, until VentAt + VentSeconds

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local SurfaceImpact = require(script.Parent.SurfaceImpact)

export type SpawnChunk = (template: BasePart?, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material,
	velocity: Vector3, lifetime: number) -> ()

local HazardFx = {}

local spawnChunk: SpawnChunk? = nil
local effectDistance = 400
local rateScale = 1 -- min(1, particleScale): Medium / Low thin the jets, High / Ultra keep the authored rate
local lowFx = false -- Low / mobile: no fire lights, fires and jets culled beyond effectDistance
local JET_RATE = 90
local watched: { [Model]: boolean } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

local function inRange(pos: Vector3): boolean
	local cam = Workspace.CurrentCamera
	return not cam or (cam.CFrame.Position - pos).Magnitude <= effectDistance
end

local function anchorAt(model: Model, name: string, pos: Vector3, look: Vector3?): Attachment?
	local root = model.PrimaryPart
	if not root then
		return nil
	end
	local a = root:FindFirstChild(name)
	if not (a and a:IsA("Attachment")) then
		local n = Instance.new("Attachment")
		n.Name = name
		n.Parent = root
		a = n
	end
	local att = a :: Attachment
	if look and look.Magnitude > 1e-3 then
		-- ParticleEmitters emit along the attachment's +Y: point +Y along the vent direction
		att.CFrame = CFrame.lookAt(pos, pos + look) * CFrame.Angles(-math.pi / 2, 0, 0)
	else
		att.Position = pos
	end
	return att
end

-- ------------------------------------------------------------------------------------------------ fire
local function updateFire(model: Model)
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local x = kit and kit.explosion
	if not x then
		return
	end
	local att = anchorAt(model, "HazardFire", x.firePosition)
	if not att then
		return
	end
	local until_ = (model:GetAttribute("BurnUntil") :: number?) or 0
	local on = model:GetAttribute("Burning") == true and now() < until_
	local fire = att:FindFirstChild("Fire") :: Fire?
	if on and not fire then
		local f = Instance.new("Fire")
		f.Size = 6
		f.Heat = 12
		f.Color = Color3.fromRGB(255, 140, 40)
		f.SecondaryColor = Color3.fromRGB(255, 60, 20)
		f.Enabled = not lowFx or inRange(att.WorldPosition)
		f.Parent = att
		if not lowFx then
			local light = Instance.new("PointLight")
			light.Name = "FireLight"
			light.Color = Color3.fromRGB(255, 150, 60)
			light.Range = 16
			light.Brightness = 2
			light.Parent = att
		end
		task.delay(math.max(0, until_ - now()), function()
			updateFire(model)
		end)
	elseif not on and fire then
		fire:Destroy()
		local l = att:FindFirstChild("FireLight")
		if l then
			l:Destroy()
		end
	end
end

-- ------------------------------------------------------------------------------------------------ vent
local function updateVent(model: Model)
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local v = kit and kit.valve
	if not v then
		return
	end
	local att = anchorAt(model, "HazardVent", v.vent.position, v.vent.direction)
	if not att then
		return
	end
	local at = (model:GetAttribute("VentAt") :: number?) or 0
	local secs = (model:GetAttribute("VentSeconds") :: number?) or v.vent.seconds
	local on = model:GetAttribute("Venting") == true and now() < at + secs
	local jet = att:FindFirstChild("Jet") :: ParticleEmitter?
	if on and not jet then
		local p = Instance.new("ParticleEmitter")
		p.Name = "Jet"
		p.Color = ColorSequence.new(Color3.fromRGB(235, 240, 245))
		p.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 1) })
		p.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1.6) })
		p.Speed = NumberRange.new(v.vent.jetLength * 5, v.vent.jetLength * 7)
		p.Lifetime = NumberRange.new(0.18, 0.3)
		p.SpreadAngle = Vector2.new(8, 8)
		p.Rate = JET_RATE * rateScale
		p.Drag = 3
		p.LightEmission = 0.1
		p.Enabled = not lowFx or inRange(att.WorldPosition)
		p.Parent = att
		task.delay(math.max(0, at + secs - now()), function()
			updateVent(model)
		end)
	elseif not on and jet then
		jet:Destroy()
	end
end

local function watch(model: Instance)
	if not model:IsA("Model") then
		return
	end
	watched[model] = true
	for _, a in { "Burning", "BurnUntil" } do
		model:GetAttributeChangedSignal(a):Connect(function()
			updateFire(model)
		end)
	end
	for _, a in { "Venting", "VentAt" } do
		model:GetAttributeChangedSignal(a):Connect(function()
			updateVent(model)
		end)
	end
	updateFire(model)
	updateVent(model)
end

-- ------------------------------------------------------------------------------------------------ one-shots
function HazardFx.explosion(payload: any)
	local pos = payload.pos
	if typeof(pos) ~= "Vector3" then
		return
	end
	local cam = Workspace.CurrentCamera
	if cam and (cam.CFrame.Position - pos).Magnitude > effectDistance then
		return
	end
	local radius = if type(payload.radius) == "number" then payload.radius else 12
	local e = Instance.new("Explosion")
	e.Position = pos
	e.BlastRadius = radius
	e.BlastPressure = 0 -- visual only: the server already applied the damage
	e.DestroyJointRadiusPercent = 0
	e.ExplosionType = Enum.ExplosionType.NoCraters
	e.Parent = Workspace
	SurfaceImpact.burst(pos, Vector3.yAxis, "metal", 3)
	SurfaceImpact.burst(pos, Vector3.yAxis, "concrete", 2)
end

function HazardFx.detach(payload: any)
	local model = payload.model
	if typeof(model) ~= "Instance" or not model:IsA("Model") or not spawnChunk then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local root = model.PrimaryPart
	if not kit or not kit.valve or not root then
		return
	end
	local byName: { [string]: EnvKit.KitDebris } = {}
	for _, d in kit.debris do
		byName[d.name] = d
	end
	local dir = root.CFrame:VectorToWorldSpace(kit.valve.vent.direction)
	for _, name in kit.valve.debris do
		local d = byName[name]
		if d then
			local cf = root.CFrame * CFrame.new(d.offset)
			local v = dir * (10 + math.random() * 6) + Vector3.new(0, 6 + math.random() * 4, 0)
			;(spawnChunk :: SpawnChunk)(EnvKit.meshTemplate(kit.id, name), d.size, cf, EnvConfig.CategoryColor.metal,
				Enum.Material.Metal, v, d.lifetime)
		end
	end
	SurfaceImpact.sparks(root.CFrame * kit.valve.vent.position)
end

-- Called a few times a second (EnvClient): Low culls running fires / jets by camera distance; every tier keeps the
-- jet rate in step with the quality preset. Only hazards with a live effect do any work.
function HazardFx.step()
	for model in watched do
		local root = model.Parent and model.PrimaryPart
		if not root then
			if not model.Parent then
				watched[model] = nil
			end
			continue
		end
		local fa = root:FindFirstChild("HazardFire")
		local fire = fa and fa:FindFirstChild("Fire") :: Fire?
		if fire then
			fire.Enabled = not lowFx or inRange((fa :: Attachment).WorldPosition)
			local l = (fa :: Attachment):FindFirstChild("FireLight")
			if l and lowFx then
				l:Destroy()
			end
		end
		local va = root:FindFirstChild("HazardVent")
		local jet = va and va:FindFirstChild("Jet") :: ParticleEmitter?
		if jet then
			jet.Enabled = not lowFx or inRange((va :: Attachment).WorldPosition)
			jet.Rate = JET_RATE * rateScale
		end
	end
end

function HazardFx.setQuality(q: EnvConfig.QualityPreset)
	effectDistance = q.effectDistance * 1.5 -- explosions are big events: visible a bit further than impacts
	rateScale = math.min(1, q.particleScale)
	lowFx = q.lowFx == true
	HazardFx.step()
end

-- for EnvDev / profiling: live hazard effects on this client
function HazardFx.counts(): { fires: number, lights: number, jets: number, jetRate: number }
	local c = { fires = 0, lights = 0, jets = 0, jetRate = 0 }
	for model in watched do
		local root = model.PrimaryPart
		local fa = root and root:FindFirstChild("HazardFire")
		if fa and fa:FindFirstChild("Fire") then
			c.fires += 1
		end
		if fa and fa:FindFirstChild("FireLight") then
			c.lights += 1
		end
		local va = root and root:FindFirstChild("HazardVent")
		local jet = va and va:FindFirstChild("Jet") :: ParticleEmitter?
		if jet then
			c.jets += 1
			c.jetRate = jet.Rate
		end
	end
	return c
end

function HazardFx.start(spawn: SpawnChunk)
	spawnChunk = spawn
	local tag = EnvConfig.Tags.Hazard
	for _, m in CollectionService:GetTagged(tag) do
		task.spawn(watch, m)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(watch)
end

return HazardFx
