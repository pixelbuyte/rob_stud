--!strict
-- DESIGN SHOP preview: the local player's avatar on a glowing neon podium inside a ViewportFrame
-- (docs/blackline/DESIGN_SHOP.md).
--   * The avatar is a copy of the live character (Archivable clone), so it shows exactly what the
--     player wears now, Design Shop outfit included.
--   * Try-on: the character's applied HumanoidDescription plus the tried items (shared/DesignOutfit)
--     becomes a new model through Players:CreateHumanoidModelFromDescription(Async). If this engine
--     refuses that on the client, the clone gets Humanoid:ApplyDescription instead; if that is
--     refused too, the clone stays as it is and a note says to WEAR the item to see it.
--   * Drag to rotate (mouse or finger), mouse wheel zooms; the ROTATE / ZOOM / RESET buttons are the
--     screen's (rotate(), zoomStep(), reset()).
-- Every model part is anchored, non-colliding and non-query. The render loop only runs while
-- setActive(true); clear() / destroy() remove the models.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local DesignOutfit = require(Shared.DesignOutfit)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local FONTS = Kit.Fonts

local AvatarPreview = {}

export type View = {
	root: Frame,
	viewport: ViewportFrame,
	show: (self: View, tryOn: { DesignOutfit.Item }) -> (),
	rotate: (self: View) -> boolean, -- toggles the turntable; returns whether it spins
	zoomStep: (self: View) -> (),
	reset: (self: View) -> (),
	setActive: (self: View, active: boolean) -> (),
	clear: (self: View) -> (),
	destroy: (self: View) -> (),
}

-- Look (presentation only).
local FOV = 30
local FIT = 0.95
local ZOOM_STEPS = { 1, 0.72, 0.5 }
local ZOOM_MIN, ZOOM_MAX = 0.4, 1.5
local SPIN_SPEED = 0.5
local DRAG_YAW = 0.012
local DRAG_PITCH = 0.008
local PITCH_MIN, PITCH_MAX = -1.0, 0.5
local DEFAULT_YAW, DEFAULT_PITCH = math.pi, -0.1
local PURPLE = Color3.fromRGB(176, 92, 255)
local TEAL = Color3.fromRGB(63, 228, 224)
local BACK_TOP = Color3.fromRGB(34, 22, 52)
local BACK_BOTTOM = Color3.fromRGB(12, 14, 22)

local function hasMember(instance: Instance, name: string): boolean
	local ok, value = pcall(function(): any
		return (instance :: any)[name]
	end)
	return ok and value ~= nil
end

local HAS_CREATE_ASYNC = hasMember(Players, "CreateHumanoidModelFromDescriptionAsync")

local function settle(model: Instance)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			item.CanQuery = false
			item.CanTouch = false
			item.CastShadow = false
			item.LocalTransparencyModifier = 0
		elseif item:IsA("Decal") then
			item.LocalTransparencyModifier = 0
		end
	end
end

local function strip(model: Instance)
	for _, item in model:GetDescendants() do
		local extra = item:IsA("LuaSourceContainer") or item:IsA("ForceField") or item:IsA("Tool") or item:IsA("IKControl")
			or item:IsA("Sound") or item:IsA("ParticleEmitter") or item:IsA("BillboardGui") or item:IsA("Highlight")
		local gear = item:IsA("Model") and (item.Name == "BlacklineWorldWeapon" or string.sub(item.Name, 1, 16) == "BlacklineGadget_")
		if extra or gear then
			item:Destroy()
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
end

local function liveHumanoid(): (Model?, Humanoid?)
	local character = player.Character
	if character == nil or character:FindFirstChild("HumanoidRootPart") == nil then
		return nil, nil
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if humanoid == nil or humanoid.Health <= 0 then
		return nil, nil
	end
	return character, humanoid
end

local function cloneLive(): Model?
	local character = liveHumanoid()
	if character == nil then
		return nil
	end
	local was = character.Archivable
	character.Archivable = true
	local ok, copy = pcall(function(): Model?
		return character:Clone() :: Model?
	end)
	character.Archivable = was
	if not ok or copy == nil then
		return nil
	end
	local model = copy :: Model
	model.Name = "Avatar"
	strip(model)
	return model
end

-- (model?, note) for the live look plus the tried items. Yields.
local function buildTryOn(tryOn: { DesignOutfit.Item }): (Model?, string)
	local _character, humanoid = liveHumanoid()
	if humanoid == nil then
		return nil, "YOUR AVATAR ISN'T AVAILABLE RIGHT NOW"
	end
	local okBase, base = pcall(function(): HumanoidDescription
		return humanoid:GetAppliedDescription()
	end)
	if not okBase or base == nil then
		return cloneLive(), "TRY-ON ISN'T AVAILABLE HERE. WEAR AN ITEM TO SEE IT ON YOUR AVATAR."
	end
	local description = base:Clone()
	DesignOutfit.apply(description, tryOn)
	local rigType = humanoid.RigType
	local okCreate, created = pcall(function(): Model
		local service: any = Players
		if HAS_CREATE_ASYNC then
			return service:CreateHumanoidModelFromDescriptionAsync(description, rigType)
		end
		return service:CreateHumanoidModelFromDescription(description, rigType)
	end)
	if okCreate and typeof(created) == "Instance" and created:IsA("Model") then
		local model = created :: Model
		model.Name = "Avatar"
		strip(model)
		return model, ""
	end
	-- Fallback: dress a clone of the live character.
	local clone = cloneLive()
	if clone == nil then
		return nil, "YOUR AVATAR ISN'T AVAILABLE RIGHT NOW"
	end
	local cloneHumanoid = clone:FindFirstChildOfClass("Humanoid")
	if cloneHumanoid then
		local okApply = pcall(function()
			local h: any = cloneHumanoid
			if hasMember(cloneHumanoid, "ApplyDescriptionAsync") then
				h:ApplyDescriptionAsync(description)
			else
				h:ApplyDescription(description)
			end
		end)
		if okApply then
			return clone, ""
		end
	end
	return clone, "TRY-ON ISN'T AVAILABLE HERE. WEAR AN ITEM TO SEE IT ON YOUR AVATAR."
end

local function neonPart(name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, parent: Instance): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Shape = Enum.PartType.Cylinder
	part.Size = size
	part.CFrame = cf
	part.Color = color
	part.Material = material
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.TopSurface = Enum.SurfaceType.Smooth
	part.BottomSurface = Enum.SurfaceType.Smooth
	part.Parent = parent
	return part
end

-- A dark disc with two neon rings (purple on the rim, teal inside), its top at y = 0.
local function buildPodium(parent: Instance): Model
	local model = Instance.new("Model")
	model.Name = "Podium"
	local upright = CFrame.Angles(0, 0, math.pi / 2)
	neonPart("Base", Vector3.new(0.6, 6.4, 6.4), CFrame.new(0, -0.3, 0) * upright, Color3.fromRGB(26, 26, 34), Enum.Material.SmoothPlastic, model)
	neonPart("Rim", Vector3.new(0.12, 6.6, 6.6), CFrame.new(0, -0.5, 0) * upright, PURPLE, Enum.Material.Neon, model)
	neonPart("Top", Vector3.new(0.05, 5.6, 5.6), CFrame.new(0, 0.005, 0) * upright, Color3.fromRGB(34, 34, 44), Enum.Material.SmoothPlastic, model)
	neonPart("Ring", Vector3.new(0.06, 4.6, 4.6), CFrame.new(0, 0.02, 0) * upright, TEAL, Enum.Material.Neon, model)
	neonPart("Inner", Vector3.new(0.07, 4.3, 4.3), CFrame.new(0, 0.03, 0) * upright, Color3.fromRGB(30, 30, 40), Enum.Material.SmoothPlastic, model)
	model.Parent = parent
	return model
end

function AvatarPreview.new(parent: Instance, size: UDim2, position: UDim2): View
	local root: Frame = Kit.new("Frame", {
		Name = "AvatarPreview",
		Size = size,
		Position = position,
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		ZIndex = 1,
	}, parent)
	local backdrop: Frame = Kit.new("Frame", {
		Name = "Backdrop",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.new(1, 1, 1),
		BorderSizePixel = 0,
		ZIndex = 1,
	}, root)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, backdrop)
	Kit.new("UIGradient", { Rotation = 90, Color = ColorSequence.new(BACK_TOP, BACK_BOTTOM) }, backdrop)
	Kit.new("UIStroke", { Color = PURPLE, Transparency = 0.4, Thickness = 1.5 }, backdrop)
	local viewport: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "Viewport",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Active = true,
		Ambient = Color3.fromRGB(150, 140, 170),
		LightColor = Color3.fromRGB(255, 246, 255),
		LightDirection = Vector3.new(-0.4, -1, -0.6),
		ZIndex = 2,
	}, root)
	local world: WorldModel = Kit.new("WorldModel", { Name = "World" }, viewport)
	local camera: Camera = Kit.new("Camera", { Name = "PreviewCamera", FieldOfView = FOV }, viewport)
	viewport.CurrentCamera = camera
	local podium = buildPodium(world)
	local note = Kit.text(root, "", UDim2.new(1, -24, 0, 40), UDim2.new(0.5, 0, 1, -58), Vector2.new(0.5, 1), {
		name = "Note",
		font = FONTS.Heavy,
		textSize = 10,
		color = Color3.fromRGB(210, 200, 230),
		wrap = true,
		zIndex = 3,
	})

	local avatar: Model? = nil
	local token = 0
	local focus = Vector3.new(0, 2.6, 0)
	local radius = 3
	local yaw, pitch, zoom = DEFAULT_YAW, DEFAULT_PITCH, 1
	local zoomIndex = 1
	local spinning = false
	local active = false
	local stepConn: RBXScriptConnection? = nil
	local dragInput: InputObject? = nil
	local dragLast = Vector2.zero

	local function updateCamera()
		local dist = radius / math.sin(math.rad(FOV / 2)) * FIT * zoom
		camera.CFrame = CFrame.new(focus) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.new(0, 0, dist)
	end

	local function clearAvatar()
		local a = avatar
		avatar = nil
		if a then
			a:Destroy()
		end
	end

	local function place(model: Model)
		-- Parent with only the root anchored for a frame so joints can settle, then freeze it all.
		model:PivotTo(CFrame.new(0, 50, 0))
		local rootPart = model:FindFirstChild("HumanoidRootPart")
		if rootPart and rootPart:IsA("BasePart") then
			rootPart.Anchored = true
		end
		model.Parent = world
		RunService.Heartbeat:Wait()
		settle(model)
		-- Stand on the podium (its top is y = 0), facing the default camera.
		local box, extent = model:GetBoundingBox()
		local pivot = model:GetPivot()
		local lift = pivot.Position.Y - (box.Position.Y - extent.Y / 2)
		model:PivotTo(CFrame.new(0, lift, 0))
		local framed, framedExtent = model:GetBoundingBox()
		focus = framed.Position - Vector3.new(0, framedExtent.Y * 0.08, 0)
		radius = math.max(framedExtent.Magnitude / 2, 1.5)
		podium:PivotTo(CFrame.new())
	end

	local function show(tryOn: { DesignOutfit.Item })
		token += 1
		local mine = token
		note.Text = "LOADING..."
		task.spawn(function()
			local model: Model?
			local message = ""
			if #tryOn == 0 then
				model = cloneLive()
				if model == nil then
					message = "YOUR AVATAR ISN'T AVAILABLE RIGHT NOW"
				end
			else
				model, message = buildTryOn(tryOn)
			end
			if mine ~= token then
				if model then
					model:Destroy()
				end
				return
			end
			clearAvatar()
			if model then
				avatar = model
				local placed, err = pcall(place, model)
				if not placed and mine == token then
					warn("[DesignShop] preview placement failed: " .. tostring(err))
				end
				if mine ~= token then
					return
				end
			end
			note.Text = message
			updateCamera()
		end)
	end

	local function animate(dt: number)
		if dragInput == nil and spinning then
			yaw += SPIN_SPEED * dt
		end
		updateCamera()
	end

	local function stopLoop()
		local conn = stepConn
		stepConn = nil
		if conn then
			conn:Disconnect()
		end
	end

	local connections: { RBXScriptConnection } = {}
	table.insert(connections, viewport.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragInput = input
			dragLast = Vector2.new(input.Position.X, input.Position.Y)
		end
	end))
	table.insert(connections, viewport.InputChanged:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseWheel then
			zoom = math.clamp(zoom * (1 - 0.1 * input.Position.Z), ZOOM_MIN, ZOOM_MAX)
		end
	end))
	table.insert(connections, UserInputService.InputChanged:Connect(function(input: InputObject)
		local drag = dragInput
		if drag == nil then
			return
		end
		local moved = input == drag or (drag.UserInputType == Enum.UserInputType.MouseButton1 and input.UserInputType == Enum.UserInputType.MouseMovement)
		if not moved then
			return
		end
		local at = Vector2.new(input.Position.X, input.Position.Y)
		local delta = at - dragLast
		dragLast = at
		yaw -= delta.X * DRAG_YAW
		pitch = math.clamp(pitch - delta.Y * DRAG_PITCH, PITCH_MIN, PITCH_MAX)
	end))
	table.insert(connections, UserInputService.InputEnded:Connect(function(input: InputObject)
		local drag = dragInput
		if drag and (input == drag or input.UserInputType == drag.UserInputType) then
			dragInput = nil
		end
	end))

	local view: View = {
		root = root,
		viewport = viewport,
		show = function(_self: View, tryOn: { DesignOutfit.Item })
			show(tryOn)
		end,
		rotate = function(_self: View): boolean
			spinning = not spinning
			return spinning
		end,
		zoomStep = function(_self: View)
			zoomIndex = zoomIndex % #ZOOM_STEPS + 1
			zoom = ZOOM_STEPS[zoomIndex]
		end,
		reset = function(_self: View)
			yaw, pitch, zoom, zoomIndex = DEFAULT_YAW, DEFAULT_PITCH, 1, 1
			spinning = false
		end,
		setActive = function(_self: View, value: boolean)
			active = value == true
			if active then
				if stepConn == nil then
					stepConn = RunService.RenderStepped:Connect(animate)
				end
			else
				stopLoop()
				dragInput = nil
			end
		end,
		clear = function(_self: View)
			token += 1
			clearAvatar()
			note.Text = ""
		end,
		destroy = function(_self: View)
			token += 1
			stopLoop()
			clearAvatar()
			for _, conn in connections do
				conn:Disconnect()
			end
			table.clear(connections)
			root:Destroy()
		end,
	}
	updateCamera()
	return view
end

return AvatarPreview
