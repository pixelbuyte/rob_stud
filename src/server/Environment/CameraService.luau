--!strict
-- Security cameras (EnvCamera, kit.pan): keeps each intact camera's head hit box on its sweep so shots land where the
-- head is drawn. The sweep is EnvKit.panAngle(serverTime + PanPhase), a pure function of time, so clients pose the
-- head visuals themselves (CameraFx) and only the small query-only hit box moves here, at 10 Hz.
--   * on the pan stop state (Broken) the angle freezes: attribute PanFrozen = degrees, so every client poses the
--     broken head where it was hit, late joiners included
--   * resetAll() clears PanFrozen (the next tick puts the hit box back on the sweep)

local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")

local Env = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared"):WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local DestructionService = require(script.Parent.DestructionService)

type Cam = { model: Model, kit: EnvKit.Kit, pivot: BasePart, boxes: { { part: BasePart, off: CFrame } } }

local CameraService = {}

local TICK = 0.1
local cams: { [Model]: Cam } = {}

local function angleOf(c: Cam): number
	local frozen = c.model:GetAttribute("PanFrozen")
	if type(frozen) == "number" then
		return frozen
	end
	local phase = (c.model:GetAttribute("PanPhase") :: number?) or 0
	return EnvKit.panAngle(c.kit.pan :: any, Workspace:GetServerTimeNow() + phase)
end

local function pose(c: Cam)
	local pan = c.kit.pan :: any
	local deg = angleOf(c)
	for _, b in c.boxes do
		b.part.CFrame = EnvKit.panPose(c.pivot.CFrame, pan.axis, deg, b.off)
	end
end

function CameraService.register(model: Instance)
	if not model:IsA("Model") or cams[model] then
		return
	end
	local kit = EnvKit.get(model:GetAttribute("KitId") :: any)
	local pivot = model:FindFirstChild("PanPivot")
	if not kit or not kit.pan or not (pivot and pivot:IsA("BasePart")) then
		return
	end
	local c: Cam = { model = model, kit = kit, pivot = pivot, boxes = {} }
	local col = model:FindFirstChild("Collision")
	for _, b in (if col then col:GetChildren() else {}) do
		local off = b:GetAttribute("PanOffset")
		if b:IsA("BasePart") and typeof(off) == "CFrame" then
			table.insert(c.boxes, { part = b, off = off })
		end
	end
	cams[model] = c
	model.Destroying:Connect(function()
		cams[model] = nil
	end)
end

function CameraService.count(): number
	local n = 0
	for _ in cams do
		n += 1
	end
	return n
end

function CameraService.resetAll()
	for m, c in cams do
		m:SetAttribute("PanFrozen", nil)
		pose(c)
	end
end

function CameraService.start()
	for _, m in CollectionService:GetTagged(EnvConfig.Tags.Camera) do
		CameraService.register(m)
	end
	CollectionService:GetInstanceAddedSignal(EnvConfig.Tags.Camera):Connect(CameraService.register)
	DestructionService.StateChanged:Connect(function(m: Model, state: number, prev: number)
		local c = cams[m]
		if not c then
			return
		end
		local stop = (c.kit.pan :: any).stopState
		if state >= stop and prev < stop then
			m:SetAttribute("PanFrozen", angleOf(c))
		elseif state < stop then
			m:SetAttribute("PanFrozen", nil)
		end
		pose(c)
	end)
	local acc = 0
	RunService.Heartbeat:Connect(function(dt)
		acc += dt
		if acc < TICK then
			return
		end
		acc = 0
		for m, c in cams do
			if not m.Parent then
				cams[m] = nil
			elseif m:GetAttribute("PanFrozen") == nil then
				pose(c)
			end
		end
	end)
end

return CameraService
