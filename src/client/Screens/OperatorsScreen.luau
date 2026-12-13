--!strict
-- OPERATORS (docs/blackline/FLOW_SPEC.md, "Client screens"): a Kit modal showing the player's own
-- R15 avatar in a ViewportFrame (a scripts-free clone of the current character, anchored in a
-- WorldModel). Drag on the preview to turn it; left alone it slowly turns by itself. The side panel
-- shows the operator's details and previews gestures before requesting one in HQ.
-- The clone is rebuilt each time the modal opens and destroyed when it closes.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Kit = require(script.Parent.Parent.UI.Kit)

local Shared = game:GetService("ReplicatedStorage").CrosswireShared
local Net = require(Shared.Net)
local poses = require(Shared.Config).OperatorPoses
local Pose = require(script.Parent.Parent.UI.OperatorPose)
local LandmarkCharm = require(script.Parent.Parent.UI.LandmarkCharm)
local player = Players.LocalPlayer
local Colors = Kit.Colors
local Fonts = Kit.Fonts

local OperatorsScreen = {}

-- Layout (base pixels; the modal scales and fits the screen).
local MODAL_SIZE = Vector2.new(600, 408)
local VIEW_WIDTH = 240
local SIDE_X = VIEW_WIDTH + 16
local selected = poses.Emotes[1]
local poseStart = -math.huge
local solve: (({ [string]: CFrame }) -> ())? = nil
-- Preview feel.
local VIEW_FOV = 30
local START_YAW = math.rad(-25) -- three-quarter view
local DRAG_RATE = 0.012 -- radians per dragged pixel
local IDLE_SPIN = 0.35 -- radians per second once left alone
local IDLE_DELAY = 2.5 -- seconds after a drag before the idle spin resumes
local FRAME_HEIGHT = 0.74 -- leave space around the avatar for raised arms

type Refs = {
	modal: Kit.Modal,
	viewport: ViewportFrame,
	world: WorldModel,
	camera: Camera,
	hint: TextLabel,
	name: TextLabel,
	user: TextLabel,
	level: TextLabel,
}

local refs: Refs? = nil
local avatar: Model? = nil
local yaw = START_YAW
local dragInput: InputObject? = nil
local dragX = 0
local lastDragAt = -math.huge
local stepConn: RBXScriptConnection? = nil

-- Parts of a character that must not run, sound, collide or float labels inside the preview.
local function strip(model: Model)
	for _, item in model:GetDescendants() do
		if item:IsA("LuaSourceContainer") or item:IsA("Sound") or item:IsA("ForceField") or item:IsA("BillboardGui")
			or item:IsA("ProximityPrompt") or item:IsA("Tool") or item:IsA("ParticleEmitter") or item:IsA("Trail")
			or item:IsA("Beam") or item:IsA("Animator") or item:IsA("IKControl")
		then
			item:Destroy()
		elseif item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			item.CanQuery = false
			item.CanTouch = false
			item.LocalTransparencyModifier = 0
		elseif item:IsA("Decal") then
			item.LocalTransparencyModifier = 0
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	end
end

local function cloneAvatar(): Model?
	local character = player.Character
	if character == nil or character.PrimaryPart == nil then
		return nil
	end
	local wasArchivable = character.Archivable
	character.Archivable = true
	local ok, copy = pcall(function() return character:Clone() end)
	character.Archivable = wasArchivable
	if not ok or copy == nil then
		return nil
	end
	copy.Name = "Operator"
	strip(copy)
	return copy
end

local function pose(model: Model)
	model:PivotTo(CFrame.Angles(0, yaw, 0))
end

-- Frames the camera on the model's bounding box (character front faces -Z at yaw 0).
local function frame(model: Model, camera: Camera)
	model:PivotTo(CFrame.new())
	local box, size = model:GetBoundingBox()
	local center = box.Position
	local height = math.max(size.Y, 2)
	local distance = (height * FRAME_HEIGHT) / math.tan(math.rad(VIEW_FOV / 2))
	camera.FieldOfView = VIEW_FOV
	camera.CFrame = CFrame.lookAt(center + Vector3.new(0, height * 0.04, -distance), center)
	pose(model)
end

local function clearAvatar()
	local current = avatar
	avatar = nil
	solve = nil
	if current then
		current:Destroy()
	end
end

local function stopStep()
	local conn = stepConn
	stepConn = nil
	if conn then
		conn:Disconnect()
	end
	dragInput = nil
end

local function startStep()
	stopStep()
	stepConn = RunService.RenderStepped:Connect(function(dt: number)
		local model = avatar
		if model == nil or model.Parent == nil then
			return
		end
		local now = os.clock()
		local reduced = player:GetAttribute("Setting_reduceMotion") == true
		local playing = now - poseStart < poses.Seconds[selected]
		if not reduced and not playing and dragInput == nil and now - lastDragAt > IDLE_DELAY then
			yaw += IDLE_SPIN * dt
		end
		pose(model)
		local update = solve
		if update then
			update(if playing then Pose.sample(selected, now - poseStart) elseif reduced then {} else Pose.sample("Idle", now))
		end
	end)
end

local function levelText(): string
	local level = player:GetAttribute("Level")
	return if typeof(level) == "number" then string.format("LVL %d", math.floor(level)) else "LVL --"
end

local function build(): Refs
	local m = Kit.modal("Operators", { title = "OPERATORS", size = MODAL_SIZE })
	local body = m.body

	-- Preview (left).
	local holder = Kit.panel(body, UDim2.new(0, VIEW_WIDTH, 1, 0), UDim2.fromOffset(0, 0), nil, { name = "Preview" })
	local viewport: ViewportFrame = Kit.new("ViewportFrame", {
		Name = "Viewport",
		Size = UDim2.new(1, -12, 1, -12),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Colors.GraphiteRaised,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Active = true,
		Ambient = Color3.fromRGB(150, 150, 160),
		LightColor = Color3.fromRGB(255, 244, 230),
		LightDirection = Vector3.new(-0.6, -1, 0.4),
		ZIndex = 1,
	}, holder)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, viewport)
	local world: WorldModel = Kit.new("WorldModel", { Name = "World" }, viewport)
	local camera: Camera = Kit.new("Camera", { Name = "PreviewCamera", FieldOfView = VIEW_FOV }, viewport)
	viewport.CurrentCamera = camera
	local hint = Kit.text(holder, "DRAG TO ROTATE", UDim2.new(1, -20, 0, 16), UDim2.new(0.5, 0, 1, -12), Vector2.new(0.5, 1), {
		name = "Hint",
		font = Fonts.Bold,
		textSize = 11,
		color = Colors.Muted,
		zIndex = 2,
	})

	-- Side panel (right).
	local side: Frame = Kit.new("Frame", {
		Name = "Side",
		Size = UDim2.new(1, -SIDE_X, 1, 0),
		Position = UDim2.fromOffset(SIDE_X, 0),
		BackgroundTransparency = 1,
	}, body)
	require(script.Parent.Parent.UI.PlayerBanner).equipped(side, UDim2.new(1, 0, 0, 65), UDim2.new(), 1)
	Kit.text(side, "ACTIVE OPERATOR", UDim2.new(1, -20, 0, 14), UDim2.fromOffset(10, 2), nil, {
		zIndex = 3,
		name = "Caption",
		textSize = 11,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
	})
	local nameLabel = Kit.text(side, "", UDim2.new(1, -20, 0, 28), UDim2.fromOffset(10, 14), nil, {
		zIndex = 3,
		name = "DisplayName",
		font = Fonts.Heavy,
		textSize = 24,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local userLabel = Kit.text(side, "", UDim2.new(1, -94, 0, 16), UDim2.fromOffset(10, 44), nil, {
		zIndex = 3,
		name = "Username",
		font = Fonts.Medium,
		textSize = 12,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local levelLabel = Kit.text(side, "", UDim2.fromOffset(80, 16), UDim2.new(1, 0, 0, 44), Vector2.new(1, 0), {
		name = "Level",
		zIndex = 3,
		font = Fonts.Heavy,
		textSize = 13,
		alignX = Enum.TextXAlignment.Right,
	})
	local status = Kit.statusPanel(side, "STANDARD ISSUE", "YOUR ROBLOX AVATAR - EQUIPPED", {
		name = "Equipped",
		size = UDim2.new(1, 0, 0, 56),
		position = UDim2.fromOffset(0, 70),
	})
	status:setStatus("YOUR ROBLOX AVATAR - EQUIPPED", "good")

	local choices: { [string]: Kit.Button } = {}
	local play: Kit.Button
	for index, name in poses.Emotes do
		local column = (index - 1) % 2
		choices[name] = Kit.button(side, string.upper(name), {
			name = name, selected = name == selected,
			position = UDim2.new(.5 * column, 4 * column, 0, 138 + math.floor((index - 1) / 2) * 50),
			size = UDim2.new(.5, -4, 0, 44),
			onActivated = function()
				selected = name
				poseStart = os.clock()
				lastDragAt = poseStart
				yaw = START_YAW
				for key, button in choices do
					button:setSelected(key == selected)
				end
				play:setLabel("PLAY " .. string.upper(selected) .. " IN HQ")
			end,
		})
	end
	play = Kit.button(side, "PLAY " .. string.upper(selected) .. " IN HQ", {
		name = "PlayGesture", variant = "primary",
		position = UDim2.fromOffset(0, 291), size = UDim2.new(1, 0, 0, 44),
		debounce = poses.Cooldown,
		onActivated = function()
			local flow = player:GetAttribute("FlowState")
			if flow ~= "HQ" and flow ~= "Queued" then
				hint.Text = "AVAILABLE IN HQ"
				return
			end
			local character = player.Character
			local root = character and character:FindFirstChild("HumanoidRootPart")
			local human = character and character:FindFirstChildOfClass("Humanoid")
			if not human or human.Sit or human.Health <= 0 or not root or not root:IsA("BasePart")
				or root.AssemblyLinearVelocity.Magnitude > poses.MovingSpeed then
				hint.Text = "STAND STILL TO PLAY"
				return
			end
			Net.event("HQEmote"):FireServer(selected)
			m:close()
		end,
	})

	-- Drag to rotate (touch or mouse). Moves are tracked globally so a drag can leave the preview.
	viewport.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragInput = input
			dragX = input.Position.X
			lastDragAt = os.clock()
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local held = dragInput
		if held == nil then
			return
		end
		local mouseDrag = held.UserInputType == Enum.UserInputType.MouseButton1
			and input.UserInputType == Enum.UserInputType.MouseMovement
		if input == held or mouseDrag then
			local x = input.Position.X
			yaw += (x - dragX) * DRAG_RATE
			dragX = x
			lastDragAt = os.clock()
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local held = dragInput
		if held == nil then
			return
		end
		local mouseUp = held.UserInputType == Enum.UserInputType.MouseButton1
			and input.UserInputType == Enum.UserInputType.MouseButton1
		if input == held or mouseUp then
			dragInput = nil
			lastDragAt = os.clock()
		end
	end)

	m.Closed:Connect(function()
		stopStep()
		clearAvatar()
	end)

	return {
		modal = m,
		viewport = viewport,
		world = world,
		camera = camera,
		hint = hint,
		name = nameLabel,
		user = userLabel,
		level = levelLabel,
	}
end

local function ensure(): Refs
	local existing = refs
	if existing then
		return existing
	end
	local created = build()
	refs = created
	return created
end

local function refresh(r: Refs)
	r.name.Text = string.upper(player.DisplayName)
	r.user.Text = "@" .. player.Name
	r.level.Text = levelText()
	clearAvatar()
	yaw = START_YAW
	local model = cloneAvatar()
	if model then
		model.Parent = r.world
		frame(model, r.camera)
		avatar = model
		local update = Pose.bindPreview(model)
		local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")
		local charm = if torso then LandmarkCharm.build(player:GetAttribute("Charm") or "") else nil
		if charm and torso and torso:IsA("BasePart") then
			charm:ScaleTo(.32)
			charm.Parent = model
			solve = function(offsets)
				update(offsets)
				LandmarkCharm.position(charm, torso)
			end
		else
			solve = update
		end
		poseStart = if player:GetAttribute("Setting_reduceMotion") == true then -math.huge else os.clock()
		lastDragAt = os.clock()
		r.hint.Text = "DRAG TO ROTATE"
	else
		r.hint.Text = "AVATAR LOADS WHEN YOU SPAWN"
	end
end

function OperatorsScreen.open()
	local r = ensure()
	refresh(r)
	r.modal:open()
	startStep()
end

function OperatorsScreen.close()
	local r = refs
	if r then
		r.modal:close()
	end
end

function OperatorsScreen.isOpen(): boolean
	local r = refs
	return r ~= nil and r.modal:isOpen()
end

-- The common screen interface ({ show, hide, isOpen }).
OperatorsScreen.show = OperatorsScreen.open
OperatorsScreen.hide = OperatorsScreen.close

return OperatorsScreen
