--!strict
-- TrapPlantController: everything the player sees of the trap plants (TrapPlantSystem owns the rules).
--   * Plants in workspace.BlacklineGadgets.TrapPlants: idle breathing, an "aware" lean toward the
--     nearest enemy, the claw snap (petals open -> shut, lunge from where it was planted), wither fade.
--   * TrapPlantFx: ember warning circles that fill over the 0.8s warning (big, high contrast, readable
--     on a phone with the sound off) plus a "MOVE!" banner when you stand in one, the burst and burning
--     patch, the Bell Snare ring, shot-open fragments, teammates' HELP markers.
--   * Held local player (Player attribute PlantHeldUntil): "HELD 12s" banner, CALL FOR HELP button
--     (H / gamepad Y; hold Alt to free the cursor), jump blocked.
--   * Teammates of a held player: the knots' "Cut Roots" prompts are enabled only for them, plus a
--     "FREE <name>" marker over the cage.
--   * Deploy: Z plants the selected trap, X cycles (gamepad R3: tap plants, hold 0.5s cycles); touch
--     PLANT (76px) + cycle (52px) buttons on the left edge; a desktop chip bottom-left.
--   * Shop: TrapPlantController.shopCard(list, order) adds the TRAP PLANTS entry to the Shop's Gadgets
--     tab; it opens a Credits-only shop modal (BUY -> CONFIRM, the server validates everything).

local ContextActionService = game:GetService("ContextActionService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local Net = require(Shared.Net)
local TrapPlants = require(Shared.TrapPlants)
local InputController = require(script.Parent.InputController)
local Kit = require(script.Parent.Parent.UI.Kit)

local A = TrapPlants.Attr
local C = TrapPlants.Colors
local player = Players.LocalPlayer

local TrapPlantController = {}

type PlantView = {
	model: Model,
	visual: Model?,
	base: CFrame?,
	phase: number,
	snapUntil: number,
	freeTag: BillboardGui?,
}

local views: { [Model]: PlantView } = {}
local fxFolder: Folder? = nil
local selectedIndex = 1
local hud: { [string]: any } = {}
local heldGui: ScreenGui? = nil
local moveBanner: TextLabel? = nil
local iconCache: { [string]: Model } = {}

-- Helpers -----------------------------------------------------------------------------------------

local function now(): number
	return workspace:GetServerTimeNow()
end

local function myTeam(): string?
	return if player.Team then player.Team.Name else nil
end

local function getFxFolder(): Folder
	if fxFolder and fxFolder.Parent then
		return fxFolder
	end
	local f = Instance.new("Folder")
	f.Name = "TrapPlantFx"
	f.Parent = workspace.CurrentCamera
	fxFolder = f
	return f
end

local function fxPart(size: Vector3, cf: CFrame, color: Color3, transparency: number?, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = Enum.Material.Neon
	p.Color = color
	p.Size = size
	p.CFrame = cf
	p.Transparency = transparency or 0
	if shape then
		p.Shape = shape
	end
	p.Parent = getFxFolder()
	return p
end

local function tween(target: Instance, seconds: number, props: { [string]: any }, style: Enum.EasingStyle?, dir: Enum.EasingDirection?): Tween
	local t = TweenService:Create(target, TweenInfo.new(seconds, style or Enum.EasingStyle.Quad, dir or Enum.EasingDirection.Out), props)
	t:Play()
	return t
end

local function playSound(spec: { id: string, volume: number, pitch: number? }, at: Vector3?)
	local sound = Instance.new("Sound")
	sound.SoundId = spec.id
	sound.Volume = spec.volume
	sound.PlaybackSpeed = spec.pitch or 1
	if at then
		local holder = fxPart(Vector3.one * 0.1, CFrame.new(at), Color3.new(), 1)
		sound.RollOffMaxDistance = 120
		sound.Parent = holder
		sound.Ended:Connect(function()
			holder:Destroy()
		end)
		task.delay(6, function()
			holder:Destroy()
		end)
	else
		sound.Parent = workspace.CurrentCamera
		sound.Ended:Connect(function()
			sound:Destroy()
		end)
	end
	sound:Play()
end

-- A flat disc lying on the ground (cylinder rotated so its axis points up).
local function disc(centre: Vector3, radius: number, color: Color3, transparency: number, height: number?): Part
	return fxPart(Vector3.new(height or 0.12, radius * 2, radius * 2), CFrame.new(centre) * CFrame.Angles(0, 0, math.rad(90)), color, transparency, Enum.PartType.Cylinder)
end

local function character(): (Model?, Humanoid?)
	local c = player.Character
	local h = if c then c:FindFirstChildOfClass("Humanoid") else nil
	return c, h
end

local function canAct(): boolean
	local c, h = character()
	if c == nil or h == nil or h.Health <= 0 then
		return false
	end
	if c:GetAttribute("Downed") or c:GetAttribute("BellvineHeld") then
		return false
	end
	return InputController.inMatch() and InputController.mode() == "Foot"
end

-- Plant views -------------------------------------------------------------------------------------

local function petals(visual: Model): { Model }
	local list = {}
	for _, child in visual:GetChildren() do
		if child:IsA("Model") and child.Name == "Petal" then
			table.insert(list, child)
		end
	end
	return list
end

local function setPetals(view: PlantView, alpha: number)
	local visual = view.visual
	if visual == nil then
		return
	end
	local rootCf = visual:GetPivot() -- the placeholder's pivot is the plant root (plus any lean / lunge)
	for _, petal in petals(visual) do
		local hinge = petal:GetAttribute("HingeLocal")
		local open = petal:GetAttribute("OpenAngle")
		local closed = petal:GetAttribute("ClosedAngle")
		if typeof(hinge) == "CFrame" and typeof(open) == "number" and typeof(closed) == "number" then
			petal:PivotTo(rootCf * hinge * CFrame.Angles(open + (closed - open) * alpha, 0, 0))
		end
	end
end

local function bindVisual(view: PlantView)
	local visual = view.model:FindFirstChild("Visual")
	if visual and visual:IsA("Model") then
		view.visual = visual
		view.base = visual:GetPivot()
	else
		view.visual = nil
		view.base = nil
	end
end

local function fade(model: Model)
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			tween(d, TrapPlants.WitherFade, { Transparency = 1, Color = Color3.fromRGB(40, 36, 34) })
		end
	end
end

local function updateFreeTag(view: PlantView)
	local model = view.model
	local heldTeam = model:GetAttribute(A.HeldTeam)
	local heldUser = model:GetAttribute(A.HeldUserId)
	local mine = heldTeam ~= nil and heldTeam == myTeam() and heldUser ~= player.UserId
	for _, d in model:GetDescendants() do
		if d:IsA("ProximityPrompt") and d.Name == "CutRootsPrompt" then
			d.Enabled = mine and model:GetAttribute(A.State) == "Holding"
		end
	end
	if mine and model:GetAttribute(A.State) == "Holding" then
		if view.freeTag == nil then
			local tag = Instance.new("BillboardGui")
			tag.Name = "FreeTag"
			tag.Size = UDim2.fromOffset(220, 54)
			tag.StudsOffsetWorldSpace = Vector3.new(0, 8.5, 0)
			tag.AlwaysOnTop = true
			tag.MaxDistance = 200
			tag.Adornee = model.PrimaryPart
			local label = Instance.new("TextLabel")
			label.Size = UDim2.fromScale(1, 1)
			label.BackgroundColor3 = Color3.fromRGB(10, 14, 24)
			label.BackgroundTransparency = 0.25
			label.TextColor3 = C.Teal
			label.Font = Enum.Font.GothamBlack
			label.TextScaled = true
			label.Text = "FREE " .. string.upper(tostring(model:GetAttribute(A.HeldName) or "TEAMMATE"))
			local stroke = Instance.new("UIStroke")
			stroke.Color = C.Teal
			stroke.Thickness = 2
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Parent = label
			local pad = Instance.new("UIPadding")
			pad.PaddingLeft = UDim.new(0, 8)
			pad.PaddingRight = UDim.new(0, 8)
			pad.Parent = label
			label.Parent = tag
			tag.Parent = getFxFolder()
			view.freeTag = tag
		end
	elseif view.freeTag then
		view.freeTag:Destroy()
		view.freeTag = nil
	end
end

local function snap(view: PlantView, from: Vector3?)
	bindVisual(view)
	view.snapUntil = os.clock() + TrapPlants.Claw.SnapTime
	local visual, base = view.visual, view.base
	if visual == nil or base == nil then
		return
	end
	setPetals(view, 0)
	local start = os.clock()
	local offset = if from then from - base.Position else Vector3.zero
	local conn: RBXScriptConnection
	conn = RunService.RenderStepped:Connect(function()
		if visual.Parent == nil then
			conn:Disconnect()
			return
		end
		local t = math.clamp((os.clock() - start) / TrapPlants.Claw.SnapTime, 0, 1)
		-- Back-out easing: overshoots shut, then settles.
		local s = 1.70158
		local e = 1 + (s + 1) * (t - 1) ^ 3 + s * (t - 1) ^ 2
		visual:PivotTo(base + offset * (1 - math.min(1, t * 1.6)))
		setPetals(view, e)
		if t >= 1 then
			conn:Disconnect()
			visual:PivotTo(base)
			setPetals(view, 1)
		end
	end)
	playSound(TrapPlants.Sounds.Snap, base.Position)
end

local function watchPlant(model: Model)
	if views[model] then
		return
	end
	local view: PlantView = { model = model, visual = nil, base = nil, phase = math.random() * 6, snapUntil = 0, freeTag = nil }
	views[model] = view
	bindVisual(view)
	model.ChildAdded:Connect(function(child)
		if child.Name == "Visual" then
			bindVisual(view)
		end
	end)
	model:GetAttributeChangedSignal(A.State):Connect(function()
		local s = model:GetAttribute(A.State)
		if s == "Withered" or s == "Broken" then
			fade(model)
		end
		updateFreeTag(view)
	end)
	model:GetAttributeChangedSignal(A.HeldTeam):Connect(function()
		updateFreeTag(view)
	end)
	model.DescendantAdded:Connect(function(d)
		if d:IsA("ProximityPrompt") then
			task.defer(updateFreeTag, view)
		end
	end)
	model.AncestryChanged:Connect(function()
		if model.Parent == nil then
			if view.freeTag then
				view.freeTag:Destroy()
			end
			views[model] = nil
		end
	end)
	updateFreeTag(view)
end

local function enemyNear(team: any, at: Vector3, radius: number): Vector3?
	local best, bestD = nil, radius
	local function consider(model: Instance?, t: any)
		if model == nil or not model:IsA("Model") or t == team or t == nil then
			return
		end
		local root = model:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local d = (root.Position - at).Magnitude
			if d < bestD then
				best, bestD = root.Position, d
			end
		end
	end
	for _, other in Players:GetPlayers() do
		consider(other.Character, if other.Team then other.Team.Name else nil)
	end
	local bots = workspace:FindFirstChild("CrosswireBots")
	if bots then
		for _, bot in bots:GetChildren() do
			consider(bot, bot:GetAttribute("CrosswireTeam"))
		end
	end
	return best
end

local function animatePlants(dt: number)
	local camera = workspace.CurrentCamera
	if camera == nil then
		return
	end
	local camPos = camera.CFrame.Position
	for model, view in views do
		local visual, base = view.visual, view.base
		if visual == nil or base == nil or visual.Parent == nil or os.clock() < view.snapUntil then
			continue
		end
		local state = model:GetAttribute(A.State)
		if state ~= "Armed" and state ~= "Spent" then
			continue
		end
		if (base.Position - camPos).Magnitude > 120 then
			continue
		end
		view.phase += dt
		local breathe = math.sin(view.phase * 2.1) * 0.035
		local lean = CFrame.identity
		local target = enemyNear(model:GetAttribute(A.Team), base.Position, TrapPlants.Hud.AwareRadius)
		if target then
			local local3 = base:PointToObjectSpace(target)
			local flat = Vector3.new(local3.X, 0, local3.Z)
			if flat.Magnitude > 0.1 then
				flat = flat.Unit
				lean = CFrame.Angles(-flat.Z * 0.16, 0, flat.X * 0.16)
				breathe *= 2.5 -- agitated
			end
		end
		if state == "Spent" then
			breathe = math.sin(view.phase * 18) * 0.06 -- the pod shudders before it bursts
		end
		visual:PivotTo(base * lean * CFrame.new(0, breathe, 0) * CFrame.Angles(0, breathe * 0.6, 0))
		if model:GetAttribute(A.Kind) == "claw" and state == "Armed" then
			setPetals(view, 0.12 + 0.08 * math.sin(view.phase * 1.6) + (if target then 0.15 else 0))
		end
	end
end

-- Fx ----------------------------------------------------------------------------------------------

local function showMoveBanner(seconds: number)
	local banner = moveBanner
	if banner == nil then
		return
	end
	banner.Visible = true
	task.delay(seconds, function()
		banner.Visible = false
	end)
end

local function insideAny(centres: { Vector3 }, radius: number): boolean
	local c = player.Character
	local root = c and c:FindFirstChild("HumanoidRootPart")
	if root == nil or not root:IsA("BasePart") then
		return false
	end
	for _, centre in centres do
		local d = root.Position - centre
		if Vector3.new(d.X, 0, d.Z).Magnitude <= radius + TrapPlants.Cinder.HitMargin and math.abs(d.Y) < 6 then
			return true
		end
	end
	return false
end

local function onMark(centres: { Vector3 }, info: { warn: number, radius: number })
	local warn = if typeof(info) == "table" and typeof(info.warn) == "number" then math.clamp(info.warn, 0.1, 3) else TrapPlants.Cinder.WarnSeconds
	local radius = if typeof(info) == "table" and typeof(info.radius) == "number" then math.clamp(info.radius, 0.5, 12) else TrapPlants.Cinder.CircleRadius
	for _, centre in centres do
		if typeof(centre) ~= "Vector3" then
			continue
		end
		local at = centre + Vector3.new(0, 0.08, 0)
		local rim = disc(at, radius, C.Warning, 0.15, 0.1)
		local hole = disc(at + Vector3.new(0, 0.02, 0), radius - 0.35, Color3.fromRGB(30, 8, 4), 0.35, 0.1)
		hole.Material = Enum.Material.SmoothPlastic
		local fill = disc(at + Vector3.new(0, 0.04, 0), 0.2, C.Ember, 0.1, 0.1)
		tween(fill, warn, { Size = Vector3.new(0.1, (radius - 0.35) * 2, (radius - 0.35) * 2) }, Enum.EasingStyle.Linear)
		-- Pulse the rim so it reads even in motion.
		task.spawn(function()
			local t0 = os.clock()
			while rim.Parent and os.clock() - t0 < warn do
				rim.Transparency = 0.15 + 0.4 * (0.5 + 0.5 * math.sin((os.clock() - t0) * 28))
				task.wait()
			end
		end)
		task.delay(warn + 0.05, function()
			rim:Destroy()
			hole:Destroy()
			fill:Destroy()
		end)
	end
	playSound(TrapPlants.Sounds.Mark, centres[1])
	if insideAny(centres, radius) then
		showMoveBanner(warn)
	end
end

local function onBurst(centres: { Vector3 }, patchSeconds: number)
	local seconds = if typeof(patchSeconds) == "number" then math.clamp(patchSeconds, 0, 6) else 2
	for _, centre in centres do
		if typeof(centre) ~= "Vector3" then
			continue
		end
		local flash = fxPart(Vector3.one * 1.5, CFrame.new(centre + Vector3.new(0, 1, 0)), C.Ember, 0.1, Enum.PartType.Ball)
		tween(flash, 0.35, { Size = Vector3.one * TrapPlants.Cinder.CircleRadius * 2.4, Transparency = 1 })
		task.delay(0.4, function()
			flash:Destroy()
		end)
		local patch = disc(centre + Vector3.new(0, 0.1, 0), TrapPlants.Cinder.PatchRadius, C.Lava, 0.25, 0.15)
		local fire = Instance.new("ParticleEmitter")
		fire.Texture = "rbxasset://textures/particles/fire_main.dds"
		fire.Color = ColorSequence.new(C.Ember, C.Lava)
		fire.Size = NumberSequence.new(1.2, 0.2)
		fire.Lifetime = NumberRange.new(0.4, 0.8)
		fire.Rate = 40
		fire.Speed = NumberRange.new(2, 5)
		fire.SpreadAngle = Vector2.new(20, 20)
		fire.EmissionDirection = Enum.NormalId.Right -- the disc's local X points up
		fire.LightEmission = 1
		fire.Parent = patch
		local embers = fire:Clone()
		embers.Rate = 0
		embers.Speed = NumberRange.new(10, 22)
		embers.SpreadAngle = Vector2.new(60, 60)
		embers.Size = NumberSequence.new(0.5, 0)
		embers.Parent = patch
		embers:Emit(30)
		task.delay(seconds, function()
			fire.Enabled = false
			tween(patch, 0.4, { Transparency = 1 })
		end)
		task.delay(seconds + 1, function()
			patch:Destroy()
		end)
	end
	playSound(TrapPlants.Sounds.Burst, centres[1])
end

local function onRing(model: Model?, at: Vector3, radius: number)
	if typeof(at) ~= "Vector3" then
		return
	end
	local r = if typeof(radius) == "number" then math.clamp(radius, 1, 20) else TrapPlants.Bell.Radius
	local ring = disc(at + Vector3.new(0, 0.15, 0), 0.5, C.Teal, 0.2, 0.15)
	tween(ring, 0.5, { Size = Vector3.new(0.15, r * 2, r * 2), Transparency = 0.85 })
	local ring2 = disc(at + Vector3.new(0, 0.2, 0), 0.5, C.Teal, 0.5, 0.1)
	task.delay(0.15, function()
		tween(ring2, 0.6, { Size = Vector3.new(0.1, r * 2, r * 2), Transparency = 1 })
	end)
	task.delay(0.9, function()
		ring:Destroy()
		ring2:Destroy()
	end)
	playSound(TrapPlants.Sounds.Chime, at)
	-- Swing the bells.
	if model and model.Parent then
		local view = views[model]
		if view then
			view.phase += 3
		end
	end
end

local function onBreak(at: Vector3)
	if typeof(at) ~= "Vector3" then
		return
	end
	for _ = 1, 8 do
		local bit = fxPart(Vector3.new(0.4, 0.4, 0.2), CFrame.new(at) * CFrame.Angles(math.random() * 6, math.random() * 6, 0), if math.random() < 0.5 then C.Teal else C.Navy, 0)
		bit.Material = Enum.Material.SmoothPlastic
		local dir = Vector3.new(math.random() - 0.5, math.random() * 0.8, math.random() - 0.5).Unit
		tween(bit, 0.5, { CFrame = bit.CFrame + dir * 4, Transparency = 1 })
		task.delay(0.55, function()
			bit:Destroy()
		end)
	end
	playSound(TrapPlants.Sounds.Break, at)
end

local function onHelp(at: Vector3, name: string)
	if typeof(at) ~= "Vector3" then
		return
	end
	local anchor = fxPart(Vector3.one * 0.2, CFrame.new(at + Vector3.new(0, 3, 0)), Color3.new(), 1)
	local tag = Instance.new("BillboardGui")
	tag.Size = UDim2.fromOffset(200, 50)
	tag.AlwaysOnTop = true
	tag.MaxDistance = 400
	tag.StudsOffsetWorldSpace = Vector3.new(0, 4, 0)
	local label = Instance.new("TextLabel")
	label.Size = UDim2.fromScale(1, 1)
	label.BackgroundColor3 = Color3.fromRGB(10, 14, 24)
	label.BackgroundTransparency = 0.2
	label.TextColor3 = C.Teal
	label.Font = Enum.Font.GothamBlack
	label.TextScaled = true
	label.Text = "HELP " .. string.upper(string.sub(tostring(name), 1, 20))
	label.Parent = tag
	tag.Parent = anchor
	task.delay(6, function()
		anchor:Destroy()
	end)
	playSound(TrapPlants.Sounds.Mark)
end

local function onFx(kind: any, model: any, a: any, b: any)
	if typeof(kind) ~= "string" then
		return
	end
	local m: Model? = if typeof(model) == "Instance" and model:IsA("Model") then model else nil
	if kind == "Mark" and typeof(a) == "table" then
		onMark(a, b)
	elseif kind == "Burst" and typeof(a) == "table" then
		onBurst(a, b)
	elseif kind == "Ring" then
		onRing(m, a, b)
	elseif kind == "Break" then
		onBreak(a)
	elseif kind == "Help" then
		onHelp(a, b)
	elseif kind == "Plant" then
		if typeof(a) == "Vector3" then
			playSound(TrapPlants.Sounds.Plant, a)
		end
	elseif kind == "Snap" and m then
		watchPlant(m)
		local view = views[m]
		if view then
			snap(view, if typeof(b) == "Vector3" then b else nil)
		end
	end
end

-- Held HUD ----------------------------------------------------------------------------------------

local function setJumpBlocked(blocked: boolean)
	local _, h = character()
	if h then
		h:SetStateEnabled(Enum.HumanoidStateType.Jumping, not blocked)
	end
end

local function callForHelp()
	Net.event("TrapPlantHelp"):FireServer()
end

local function closeHeld()
	if heldGui then
		heldGui:Destroy()
		heldGui = nil
	end
	ContextActionService:UnbindAction("TrapPlantHelp")
	setJumpBlocked(false)
end

local function openHeld()
	closeHeld()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TrapPlantHeld"
	gui.DisplayOrder = 9
	gui.IgnoreGuiInset = true
	gui.ResetOnSpawn = false
	local tint = Instance.new("Frame")
	tint.Size = UDim2.fromScale(1, 1)
	tint.BackgroundColor3 = C.NavyDark
	tint.BackgroundTransparency = 0.78
	tint.BorderSizePixel = 0
	tint.Parent = gui
	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.new(0.5, 0, 0.16, 0)
	panel.Size = UDim2.fromOffset(420, 104)
	panel.BackgroundColor3 = Color3.fromRGB(10, 14, 24)
	panel.BackgroundTransparency = 0.15
	panel.BorderSizePixel = 0
	panel.Parent = gui
	local stroke = Instance.new("UIStroke")
	stroke.Color = C.Teal
	stroke.Thickness = 3
	stroke.Parent = panel
	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Size = UDim2.new(1, -20, 0, 58)
	title.Position = UDim2.fromOffset(10, 6)
	title.Font = Enum.Font.GothamBlack
	title.TextColor3 = C.Teal
	title.TextScaled = true
	title.Text = "HELD"
	title.Parent = panel
	local sub = Instance.new("TextLabel")
	sub.Name = "Sub"
	sub.BackgroundTransparency = 1
	sub.Size = UDim2.new(1, -20, 0, 32)
	sub.Position = UDim2.fromOffset(10, 64)
	sub.Font = Enum.Font.GothamBold
	sub.TextColor3 = Color3.new(1, 1, 1)
	sub.TextScaled = true
	sub.Text = "Teammates can cut the roots or shoot them"
	sub.Parent = panel
	local button = Instance.new("TextButton")
	button.Name = "CallForHelp"
	button.AnchorPoint = Vector2.new(0.5, 1)
	button.Position = UDim2.new(0.5, 0, 1, -110)
	button.Size = UDim2.fromOffset(320, 84)
	button.BackgroundColor3 = C.Teal
	button.TextColor3 = C.NavyDark
	button.Font = Enum.Font.GothamBlack
	button.TextScaled = true
	button.AutoButtonColor = true
	button.Text = if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then "CALL FOR HELP" else "CALL FOR HELP  [H]"
	button.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.Parent = button
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = button
	local cooldownUntil = 0
	local function press()
		if os.clock() < cooldownUntil then
			return
		end
		cooldownUntil = os.clock() + TrapPlants.HelpCooldown
		callForHelp()
		button.Text = "HELP CALLED"
		task.delay(TrapPlants.HelpCooldown, function()
			if button.Parent then
				button.Text = "CALL FOR HELP"
			end
		end)
	end
	button.Activated:Connect(press)
	ContextActionService:BindActionAtPriority("TrapPlantHelp", function(_, state)
		if state == Enum.UserInputState.Begin then
			press()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, 3000, Enum.KeyCode.H, Enum.KeyCode.ButtonY)
	gui.Parent = player:WaitForChild("PlayerGui")
	heldGui = gui
	setJumpBlocked(true)
	-- Countdown + Alt frees the cursor so the mouse can press the button.
	task.spawn(function()
		while heldGui == gui do
			local untilAt = player:GetAttribute(A.HeldUntil)
			if typeof(untilAt) ~= "number" then
				break
			end
			local left = math.max(0, math.ceil(untilAt - now()))
			title.Text = string.format("HELD  %ds", left)
			local by = player:GetAttribute(A.HeldBy)
			sub.Text = string.format("%s: teammates can cut the roots or shoot them", if typeof(by) == "string" then by else "Trap plant")
			local alt = UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt)
			button.Modal = alt
			task.wait(0.1)
		end
	end)
end

local function onHeldChanged()
	local untilAt = player:GetAttribute(A.HeldUntil)
	if typeof(untilAt) == "number" and untilAt > now() then
		openHeld()
	else
		closeHeld()
	end
end

-- Deploy HUD --------------------------------------------------------------------------------------

local function owned(): { TrapPlants.Item }
	local list = {}
	for _, id in TrapPlants.Order do
		local n = player:GetAttribute(A.CountPrefix .. id)
		if typeof(n) == "number" and n > 0 then
			table.insert(list, TrapPlants.Items[id])
		end
	end
	return list
end

local function selected(): TrapPlants.Item?
	local list = owned()
	if #list == 0 then
		return nil
	end
	if selectedIndex > #list or selectedIndex < 1 then
		selectedIndex = 1
	end
	return list[selectedIndex]
end

-- A ViewportFrame showing the plant's placeholder model.
local function viewport(parent: Instance, kind: TrapPlants.Kind, size: UDim2, position: UDim2, anchor: Vector2?): ViewportFrame
	local vp = Instance.new("ViewportFrame")
	vp.Name = "Icon"
	vp.Size = size
	vp.Position = position
	vp.AnchorPoint = anchor or Vector2.zero
	vp.BackgroundTransparency = 1
	vp.Ambient = Color3.fromRGB(170, 170, 190)
	vp.LightColor = Color3.new(1, 1, 1)
	local model = iconCache[kind]
	if model == nil then
		model = TrapPlants.buildVisual(kind, nil)
		iconCache[kind] = model
	end
	local clone = model:Clone()
	clone.Parent = vp
	local cam = Instance.new("Camera")
	cam.FieldOfView = 40
	local height = if kind == "bell" then 1.6 else 1.3
	cam.CFrame = CFrame.lookAt(Vector3.new(3.4, height + 2.2, -5.2), Vector3.new(0, height, 0))
	cam.Parent = vp
	vp.CurrentCamera = cam
	vp.Parent = parent
	return vp
end

local function plantNow()
	if not canAct() then
		return
	end
	local item = selected()
	if item == nil then
		Kit.toast("No trap plants. Buy them in the Shop (Gadgets tab).", { tone = "bad" })
		return
	end
	local camera = workspace.CurrentCamera
	local look = if camera then camera.CFrame.LookVector else nil
	Net.event("TrapPlantDeploy"):FireServer(item.id, look)
end

local function cycle()
	local c, h = character()
	if c and (c:GetAttribute("DragonRider") or (h and h.SeatPart)) then
		return
	end
	local list = owned()
	if #list <= 1 then
		return
	end
	selectedIndex = (selectedIndex % #list) + 1
end

local function buildHud()
	local gui = Instance.new("ScreenGui")
	gui.Name = "TrapPlantHud"
	gui.DisplayOrder = 5
	gui.ResetOnSpawn = false
	gui.Enabled = false
	-- Desktop chip.
	local chip = Instance.new("Frame")
	chip.Name = "Chip"
	chip.AnchorPoint = Vector2.new(0, 1)
	chip.Position = TrapPlants.Hud.ChipPosition
	chip.Size = UDim2.fromOffset(250, 58)
	chip.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
	chip.BackgroundTransparency = 0.2
	chip.BorderSizePixel = 0
	chip.Parent = gui
	local chipStroke = Instance.new("UIStroke")
	chipStroke.Color = C.Teal
	chipStroke.Transparency = 0.4
	chipStroke.Parent = chip
	local chipName = Instance.new("TextLabel")
	chipName.Name = "ItemName"
	chipName.BackgroundTransparency = 1
	chipName.Position = UDim2.fromOffset(60, 6)
	chipName.Size = UDim2.new(1, -66, 0, 24)
	chipName.Font = Enum.Font.GothamBlack
	chipName.TextColor3 = Color3.new(1, 1, 1)
	chipName.TextScaled = true
	chipName.TextXAlignment = Enum.TextXAlignment.Left
	chipName.Parent = chip
	local chipHint = Instance.new("TextLabel")
	chipHint.Name = "Hint"
	chipHint.BackgroundTransparency = 1
	chipHint.Position = UDim2.fromOffset(60, 32)
	chipHint.Size = UDim2.new(1, -66, 0, 18)
	chipHint.Font = Enum.Font.GothamBold
	chipHint.TextColor3 = C.Teal
	chipHint.TextScaled = true
	chipHint.TextXAlignment = Enum.TextXAlignment.Left
	chipHint.Text = "[Z] PLANT   [X] NEXT"
	chipHint.Parent = chip
	-- Touch buttons.
	local touch = Instance.new("Frame")
	touch.Name = "Touch"
	touch.BackgroundTransparency = 1
	touch.Position = TrapPlants.Hud.TouchPosition
	touch.AnchorPoint = Vector2.new(0, 0.5)
	touch.Size = UDim2.fromOffset(TrapPlants.Hud.TouchPlantSize + TrapPlants.Hud.TouchCycleSize + 10, TrapPlants.Hud.TouchPlantSize)
	touch.Parent = gui
	local plantButton = Instance.new("TextButton")
	plantButton.Name = "Plant"
	plantButton.Size = UDim2.fromOffset(TrapPlants.Hud.TouchPlantSize, TrapPlants.Hud.TouchPlantSize)
	plantButton.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
	plantButton.BackgroundTransparency = 0.15
	plantButton.Text = ""
	plantButton.Parent = touch
	local pc = Instance.new("UICorner")
	pc.CornerRadius = UDim.new(1, 0)
	pc.Parent = plantButton
	local ps = Instance.new("UIStroke")
	ps.Color = C.Teal
	ps.Thickness = 3
	ps.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	ps.Parent = plantButton
	local plantLabel = Instance.new("TextLabel")
	plantLabel.Name = "Label"
	plantLabel.BackgroundTransparency = 1
	plantLabel.AnchorPoint = Vector2.new(0.5, 1)
	plantLabel.Position = UDim2.new(0.5, 0, 1, -6)
	plantLabel.Size = UDim2.new(1, -10, 0, 18)
	plantLabel.Font = Enum.Font.GothamBlack
	plantLabel.TextColor3 = Color3.new(1, 1, 1)
	plantLabel.TextScaled = true
	plantLabel.Text = "PLANT"
	plantLabel.ZIndex = 3
	plantLabel.Parent = plantButton
	local cycleButton = Instance.new("TextButton")
	cycleButton.Name = "Cycle"
	cycleButton.AnchorPoint = Vector2.new(0, 0.5)
	cycleButton.Position = UDim2.new(0, TrapPlants.Hud.TouchPlantSize + 10, 0.5, 0)
	cycleButton.Size = UDim2.fromOffset(TrapPlants.Hud.TouchCycleSize, TrapPlants.Hud.TouchCycleSize)
	cycleButton.BackgroundColor3 = Color3.fromRGB(14, 18, 26)
	cycleButton.BackgroundTransparency = 0.15
	cycleButton.TextColor3 = C.Teal
	cycleButton.Font = Enum.Font.GothamBlack
	cycleButton.TextScaled = true
	cycleButton.Text = ">"
	cycleButton.Parent = touch
	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(1, 0)
	cc.Parent = cycleButton
	plantButton.Activated:Connect(plantNow)
	cycleButton.Activated:Connect(cycle)
	gui.Parent = player:WaitForChild("PlayerGui")
	hud = { gui = gui, chip = chip, chipName = chipName, touch = touch, plantLabel = plantLabel, plantButton = plantButton, cycleButton = cycleButton, iconKind = nil, chipIcon = nil, touchIcon = nil }
	-- "MOVE!" banner for a cinder circle under you.
	local banner = Instance.new("TextLabel")
	banner.Name = "MoveBanner"
	banner.AnchorPoint = Vector2.new(0.5, 0.5)
	banner.Position = UDim2.fromScale(0.5, 0.36)
	banner.Size = UDim2.fromOffset(460, 70)
	banner.BackgroundColor3 = Color3.fromRGB(60, 10, 4)
	banner.BackgroundTransparency = 0.15
	banner.TextColor3 = C.Ember
	banner.Font = Enum.Font.GothamBlack
	banner.TextScaled = true
	banner.Text = "EMBER BURST! MOVE!"
	banner.Visible = false
	local bs = Instance.new("UIStroke")
	bs.Color = C.Warning
	bs.Thickness = 3
	bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	bs.Parent = banner
	local warnGui = Instance.new("ScreenGui")
	warnGui.Name = "TrapPlantWarn"
	warnGui.DisplayOrder = 10
	warnGui.ResetOnSpawn = false
	banner.Parent = warnGui
	warnGui.Parent = player:WaitForChild("PlayerGui")
	moveBanner = banner
end

local function refreshHud()
	local gui: ScreenGui? = hud.gui
	if gui == nil then
		return
	end
	local item = selected()
	local c, h = character()
	local show = item ~= nil and InputController.inMatch() and c ~= nil and h ~= nil and h.Health > 0 and heldGui == nil
	gui.Enabled = show
	if not show or item == nil then
		return
	end
	local isTouch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	hud.chip.Visible = not isTouch
	hud.touch.Visible = isTouch
	local count = player:GetAttribute(A.CountPrefix .. item.id) or 0
	hud.chipName.Text = string.format("%s  x%d", item.short, count)
	hud.plantLabel.Text = string.format("PLANT x%d", count)
	hud.cycleButton.Visible = #owned() > 1
	if hud.iconKind ~= item.id then
		hud.iconKind = item.id
		if hud.chipIcon then
			hud.chipIcon:Destroy()
		end
		if hud.touchIcon then
			hud.touchIcon:Destroy()
		end
		hud.chipIcon = viewport(hud.chip, item.kind, UDim2.fromOffset(50, 50), UDim2.fromOffset(4, 4))
		hud.touchIcon = viewport(hud.plantButton, item.kind, UDim2.new(1, -16, 1, -26), UDim2.fromOffset(8, 4))
	end
end

-- Shop --------------------------------------------------------------------------------------------

local shopModal: Kit.Modal? = nil
local shopRows: { [string]: { owned: TextLabel, buy: Kit.Button, confirmUntil: number } } = {}

local function refreshShop()
	for id, row in shopRows do
		local item = TrapPlants.Items[id]
		local n = player:GetAttribute(A.CountPrefix .. id)
		local count = if typeof(n) == "number" then n else 0
		row.owned.Text = string.format("CARRIED %d/%d", count, TrapPlants.MaxStack)
		if os.clock() >= row.confirmUntil then
			row.buy:setLabel(string.format("BUY  %d CR", item.price))
			row.buy:setPrimary(false)
		end
		row.buy:setEnabled(count < TrapPlants.MaxStack)
	end
end

local function openShop()
	if shopModal == nil then
		local modal = Kit.modal("TrapPlantShop", { title = "TRAP PLANTS", size = Vector2.new(600, 330), exclusive = false, displayOrder = 40 })
		local body = modal.body
		local scroll = Instance.new("ScrollingFrame")
		scroll.Name = "Rows"
		scroll.Size = UDim2.fromScale(1, 1)
		scroll.BackgroundTransparency = 1
		scroll.BorderSizePixel = 0
		scroll.ScrollBarThickness = 4
		scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		scroll.CanvasSize = UDim2.new()
		scroll.Parent = body
		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 8)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = scroll
		for index, id in TrapPlants.Order do
			local item = TrapPlants.Items[id]
			local row = Instance.new("Frame")
			row.Name = "Row_" .. id
			row.LayoutOrder = index
			row.Size = UDim2.new(1, -8, 0, 92)
			row.BackgroundColor3 = Kit.Colors.GraphiteRaised
			row.BorderSizePixel = 0
			row.Parent = scroll
			local well = Instance.new("Frame")
			well.Size = UDim2.fromOffset(80, 80)
			well.Position = UDim2.new(0, 6, 0.5, 0)
			well.AnchorPoint = Vector2.new(0, 0.5)
			well.BackgroundColor3 = Kit.Colors.Graphite
			well.BorderSizePixel = 0
			well.Parent = row
			viewport(well, item.kind, UDim2.fromScale(1, 1), UDim2.new())
			Kit.text(row, string.upper(item.name), UDim2.new(1, -290, 0, 22), UDim2.fromOffset(96, 6), nil, { font = Kit.Fonts.Heavy, textSize = 16, alignX = Enum.TextXAlignment.Left } :: any)
			Kit.text(row, item.blurb, UDim2.new(1, -290, 0, 58), UDim2.fromOffset(96, 30), nil, { font = Kit.Fonts.Medium, textSize = 11, color = Kit.Colors.Muted, alignX = Enum.TextXAlignment.Left, wrap = true } :: any)
			local ownedLabel = Kit.text(row, "", UDim2.fromOffset(170, 18), UDim2.new(1, -10, 0, 10), Vector2.new(1, 0), { font = Kit.Fonts.Heavy, textSize = 12, color = Kit.Colors.Text, alignX = Enum.TextXAlignment.Right } :: any)
			local buy = Kit.button(row, string.format("BUY  %d CR", item.price), {
				name = "Buy",
				size = UDim2.fromOffset(170, 48),
				position = UDim2.new(1, -10, 1, -8),
				anchor = Vector2.new(1, 1),
				textSize = 14,
			})
			local rec = { owned = ownedLabel, buy = buy, confirmUntil = 0 }
			shopRows[id] = rec
			buy.Activated:Connect(function()
				if os.clock() < rec.confirmUntil then
					rec.confirmUntil = 0
					Net.event("TrapPlantBuy"):FireServer(HttpService:GenerateGUID(false), id, item.price, TrapPlants.PriceVersion)
					buy:setLabel("BUYING...")
					task.delay(1.5, refreshShop)
				else
					rec.confirmUntil = os.clock() + 3
					buy:setLabel(string.format("CONFIRM %d CR", item.price))
					buy:setPrimary(true)
					task.delay(3.05, refreshShop)
				end
			end)
		end
		shopModal = modal
	end
	refreshShop();
	(shopModal :: Kit.Modal):open()
end

-- Shop hook (ShopScreen.rebuildList, Gadgets tab): one card that opens the trap shop.
function TrapPlantController.shopCard(list: Instance, order: number?): Instance
	local button = Kit.button(list, "", {
		name = "TrapPlantsCard",
		size = UDim2.new(1, -10, 0, 50),
		layoutOrder = order or TrapPlants.Hud.ShopCardOrder,
	})
	local root = button.root
	local well = Instance.new("Frame")
	well.Name = "Well"
	well.Size = UDim2.fromOffset(40, 40)
	well.Position = UDim2.new(0, 5, 0.5, 0)
	well.AnchorPoint = Vector2.new(0, 0.5)
	well.BackgroundColor3 = Kit.Colors.GraphiteRaised
	well.BorderSizePixel = 0
	well.ZIndex = 1
	well.Parent = root
	viewport(well, "claw", UDim2.fromScale(1, 1), UDim2.new())
	Kit.text(root, "TRAP PLANTS", UDim2.new(1, -56, 0, 24), UDim2.fromOffset(51, 4), nil, { font = Kit.Fonts.Heavy, textSize = 10, alignX = Enum.TextXAlignment.Left, zIndex = 2 } :: any)
	Kit.text(root, "4 TRAPS · CREDITS", UDim2.new(1, -56, 0, 16), UDim2.fromOffset(51, 29), nil, { font = Kit.Fonts.Heavy, textSize = 10, color = Kit.Colors.Cyan, alignX = Enum.TextXAlignment.Left, zIndex = 2 } :: any)
	button.Activated:Connect(openShop)
	return root
end

function TrapPlantController.openShop()
	openShop()
end

-- Lifecycle ---------------------------------------------------------------------------------------

local function onInput(input: InputObject, processed: boolean)
	if processed then
		return
	end
	if input.KeyCode == Enum.KeyCode.Z then
		plantNow()
	elseif input.KeyCode == Enum.KeyCode.X then
		local c = player.Character
		if c and c:GetAttribute("DragonRider") then
			return -- X is the dragon dismount while riding
		end
		if canAct() then
			cycle()
		end
	end
end

function TrapPlantController.init() end

function TrapPlantController.start()
	Net.event("TrapPlantFx").OnClientEvent:Connect(onFx)
	buildHud()
	UserInputService.InputBegan:Connect(onInput)

	-- Gamepad R3: tap plants, hold 0.5s cycles.
	local r3Down: number? = nil
	local r3Cycled = false
	UserInputService.InputBegan:Connect(function(input, processed)
		if not processed and input.KeyCode == Enum.KeyCode.ButtonR3 then
			r3Down = os.clock()
			r3Cycled = false
			task.delay(0.5, function()
				if r3Down and not r3Cycled and os.clock() - r3Down >= 0.49 then
					r3Cycled = true
					cycle()
				end
			end)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.KeyCode == Enum.KeyCode.ButtonR3 then
			if r3Down and not r3Cycled then
				plantNow()
			end
			r3Down = nil
		end
	end)

	player:GetAttributeChangedSignal(A.HeldUntil):Connect(onHeldChanged)
	player.CharacterAdded:Connect(function()
		task.defer(onHeldChanged)
	end)
	onHeldChanged()
	for _, id in TrapPlants.Order do
		player:GetAttributeChangedSignal(A.CountPrefix .. id):Connect(function()
			refreshShop()
		end)
	end
	player:GetPropertyChangedSignal("Team"):Connect(function()
		for _, view in views do
			updateFreeTag(view)
		end
	end)

	RunService.RenderStepped:Connect(function(dt)
		animatePlants(dt)
	end)
	task.spawn(function()
		while true do
			refreshHud()
			task.wait(0.25)
		end
	end)

	local gadgets = workspace:WaitForChild("BlacklineGadgets")
	local folder = gadgets:WaitForChild(TrapPlants.FolderName)
	for _, child in folder:GetChildren() do
		if child:IsA("Model") then
			watchPlant(child)
		end
	end
	folder.ChildAdded:Connect(function(child)
		if child:IsA("Model") then
			watchPlant(child)
		end
	end)
end

return TrapPlantController
