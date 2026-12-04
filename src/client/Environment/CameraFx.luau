--!strict
-- Security cameras on the client (cosmetic; CameraService moves only the hit box): poses the head visuals on the
-- shared sweep (EnvKit.panAngle(serverTime + PanPhase), or the server's PanFrozen angle once broken) and blinks the
-- red LED until the camera is broken. Cameras beyond the effect distance are not posed; Low poses at 15 Hz.

local CollectionService = game:GetService("CollectionService")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)

type Cam = { model: Model, kit: EnvKit.Kit, pivot: BasePart, parts: { { part: BasePart, off: CFrame } }, led: Part?,
	ledOff: CFrame? }

local CameraFx = {}

local cams: { [Model]: Cam } = {}
local effectDistance = 200
local lowFx = false
local LOW_STEP = 1 / 15
local acc = 0

local function watch(model: Instance)
	if not model:IsA("Model") or cams[model] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local pivot = model:WaitForChild("PanPivot", 10)
	if not kit or not kit.pan or not (pivot and pivot:IsA("BasePart")) then
		return
	end
	local c: Cam = { model = model, kit = kit, pivot = pivot, parts = {} }
	local visual = model:FindFirstChild("Visual")
	for _, d in (if visual then visual:GetDescendants() else {}) do
		local off = d:GetAttribute("PanOffset")
		if d:IsA("BasePart") and typeof(off) == "CFrame" then
			table.insert(c.parts, { part = d, off = off })
		end
	end
	if kit.led then
		local p = Instance.new("Part")
		p.Name = "LED"
		p.Shape = Enum.PartType.Ball
		p.Size = Vector3.new(0.07, 0.07, 0.07)
		p.Material = Enum.Material.Neon
		p.Color = kit.led.color
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Parent = model -- client-only part
		c.led = p
		c.ledOff = CFrame.new(kit.led.position - kit.pan.pivot)
	end
	cams[model] = c
end

local function stepCam(c: Cam, t: number, camPos: Vector3?)
	local pan = c.kit.pan :: any
	local pivotCF = c.pivot.CFrame
	if camPos and (pivotCF.Position - camPos).Magnitude > effectDistance then
		return
	end
	local frozen = c.model:GetAttribute("PanFrozen")
	local deg = if type(frozen) == "number"
		then frozen
		else EnvKit.panAngle(pan, t + ((c.model:GetAttribute("PanPhase") :: number?) or 0))
	for _, p in c.parts do
		p.part.CFrame = EnvKit.panPose(pivotCF, pan.axis, deg, p.off)
	end
	local led, led2 = c.led, c.kit.led
	if led and led2 then
		local state = (c.model:GetAttribute("State") :: number?) or 1
		local on = state < led2.offState and (t % led2.blinkSeconds) < led2.blinkSeconds * 0.5
		led.Transparency = if on then 0 else 1
		led.CFrame = EnvKit.panPose(pivotCF, pan.axis, deg, c.ledOff :: CFrame)
	end
end

-- every render frame from EnvClient
function CameraFx.step(dt: number)
	if next(cams) == nil then
		return
	end
	if lowFx then
		acc += dt
		if acc < LOW_STEP then
			return
		end
		acc = 0
	end
	local t = Workspace:GetServerTimeNow()
	local cam = Workspace.CurrentCamera
	local camPos = cam and cam.CFrame.Position
	for m, c in cams do
		if not m.Parent then
			cams[m] = nil
			continue
		end
		stepCam(c, t, camPos)
	end
end

function CameraFx.setQuality(q: EnvConfig.QualityPreset)
	effectDistance = q.effectDistance
	lowFx = q.lowFx == true
end

function CameraFx.count(): number
	local n = 0
	for _ in cams do
		n += 1
	end
	return n
end

function CameraFx.start()
	local tag = EnvConfig.Tags.Camera
	for _, m in CollectionService:GetTagged(tag) do
		task.spawn(watch, m)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(watch)
end

return CameraFx
