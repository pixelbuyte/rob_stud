--!strict
-- Unified input across mouse+keyboard, touch, and gamepad.
--   Keyboard/mouse: LMB fire, RMB aim (hold), R reload, 1/2/3 weapon slots, Q last weapon,
--                   wheel next/previous, Left Shift sprint (hold), F inspect
--   Touch:   FIRE buttons (right, and an optional left one), AIM toggle, R reload, SWAP next
--            weapon. Move/look use the default thumbstick + drag camera.
--   Gamepad: R2 fire, L2 aim, X reload, Y next weapon, L3 sprint (toggle), D-pad up inspect

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Signal = require(Shared.Util.Signal)

local player = Players.LocalPlayer

local InputController = {}
InputController.ReloadRequested = Signal.new()
InputController.AimChanged = Signal.new() -- (aiming: boolean)
InputController.SlotRequested = Signal.new() -- ("Primary" | "Secondary" | "Melee" | "Next" | "Previous" | "Last")
InputController.InspectRequested = Signal.new()

local mouseFire = false
local padFire = false
local touchFires: { [InputObject]: boolean } = {}
local mouseAim = false
local padAim = false
local touchAim = false
local lastAiming = false
local keySprint = false
local padSprint = false

function InputController.isSprintHeld(): boolean
	return keySprint or padSprint
end

-- Gamepad sprint is a toggle; the weapon controller ends it when the player stops or fires.
function InputController.endSprint()
	padSprint = false
end

function InputController.isFiring(): boolean
	return mouseFire or padFire or next(touchFires) ~= nil
end

function InputController.isAiming(): boolean
	return mouseAim or padAim or touchAim
end

local function refreshAim()
	local aiming = InputController.isAiming()
	if aiming ~= lastAiming then
		lastAiming = aiming
		InputController.AimChanged:Fire(aiming)
	end
end

function InputController.clear()
	mouseFire = false
	padFire = false
	table.clear(touchFires)
	mouseAim = false
	padAim = false
	touchAim = false
	keySprint = false
	padSprint = false
	refreshAim()
end

local function makeButton(parent: Instance, name: string, text: string, size: number, anchor: Vector2, position: UDim2, accent: Color3): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.Text = text
	button.Font = Enum.Font.GothamBlack
	button.TextScaled = true
	button.TextColor3 = Color3.new(1, 1, 1)
	button.AutoButtonColor = false
	button.BackgroundColor3 = Color3.fromRGB(14, 16, 22)
	button.BackgroundTransparency = 0.3
	button.Size = UDim2.fromOffset(size, size)
	button.AnchorPoint = anchor
	button.Position = position
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.5, 0)
	corner.Parent = button
	local stroke = Instance.new("UIStroke")
	stroke.Color = accent
	stroke.Thickness = 3
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = button
	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0.22, 0)
	padding.PaddingRight = UDim.new(0.22, 0)
	padding.PaddingTop = UDim.new(0.3, 0)
	padding.PaddingBottom = UDim.new(0.3, 0)
	padding.Parent = button
	button.Parent = parent
	return button
end

local function buildTouchControls()
	local gui = Instance.new("ScreenGui")
	gui.Name = "CrosswireTouch"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.Parent = player:WaitForChild("PlayerGui")

	local accent = Color3.fromRGB(255, 255, 255)
	-- Right-hand cluster sits above the default jump button (bottom-right) on short phones.
	local fireButtons = { makeButton(gui, "Fire", "FIRE", 96, Vector2.new(1, 0.5), UDim2.new(1, -22, 0.5, 0), accent) }
	if Config.Input.LeftFireButton then
		-- Optional: fire with the left thumb while the right thumb drags to aim.
		table.insert(fireButtons, makeButton(gui, "FireLeft", "FIRE", 72, Vector2.new(0, 0.5), UDim2.new(0, 24, 0.42, 0), accent))
	end
	local reload = makeButton(gui, "Reload", "R", 52, Vector2.new(1, 0.5), UDim2.new(1, -132, 0.38, 0), Color3.fromRGB(200, 210, 225))
	local aim = makeButton(gui, "Aim", "AIM", 52, Vector2.new(1, 0.5), UDim2.new(1, -132, 0.62, 0), Color3.fromRGB(200, 210, 225))
	local swap = makeButton(gui, "Swap", "SWAP", 52, Vector2.new(1, 0.5), UDim2.new(1, -196, 0.5, 0), Color3.fromRGB(255, 122, 26))
	swap.Activated:Connect(function()
		InputController.SlotRequested:Fire("Next")
	end)

	for _, fire in fireButtons do
		fire.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.Touch then
				touchFires[input] = true
			end
		end)
	end
	reload.Activated:Connect(function()
		InputController.ReloadRequested:Fire()
	end)
	aim.Activated:Connect(function()
		touchAim = not touchAim
		local stroke = aim:FindFirstChildOfClass("UIStroke")
		if stroke then
			stroke.Color = if touchAim then Config.Colors.Switch else Color3.fromRGB(200, 210, 225)
		end
		refreshAim()
	end)
	UserInputService.TouchEnded:Connect(function(input)
		touchFires[input] = nil
	end)
end

function InputController.init()
	UserInputService.InputBegan:Connect(function(input, processed)
		local kind = input.UserInputType
		local key = input.KeyCode
		if kind == Enum.UserInputType.MouseButton1 then
			if not processed then
				mouseFire = true
			end
		elseif kind == Enum.UserInputType.MouseButton2 then
			if not processed then
				mouseAim = true
				refreshAim()
			end
		elseif key == Enum.KeyCode.R then
			if not processed then
				InputController.ReloadRequested:Fire()
			end
		elseif key == Enum.KeyCode.One or key == Enum.KeyCode.Two or key == Enum.KeyCode.Three or key == Enum.KeyCode.Q then
			if not processed then
				local slot = if key == Enum.KeyCode.One
					then "Primary"
					elseif key == Enum.KeyCode.Two then "Secondary"
					elseif key == Enum.KeyCode.Three then "Melee"
					else "Last"
				InputController.SlotRequested:Fire(slot)
			end
		elseif key == Enum.KeyCode.LeftShift then
			if not processed then
				keySprint = true
			end
		elseif key == Enum.KeyCode.F then
			if not processed then
				InputController.InspectRequested:Fire()
			end
		elseif key == Enum.KeyCode.ButtonY then
			InputController.SlotRequested:Fire("Next")
		elseif key == Enum.KeyCode.ButtonL3 then
			padSprint = not padSprint
		elseif key == Enum.KeyCode.DPadUp then
			InputController.InspectRequested:Fire()
		elseif key == Enum.KeyCode.ButtonR2 then
			padFire = true
		elseif key == Enum.KeyCode.ButtonL2 then
			padAim = true
			refreshAim()
		elseif key == Enum.KeyCode.ButtonX then
			InputController.ReloadRequested:Fire()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		local key = input.KeyCode
		if kind == Enum.UserInputType.MouseButton1 then
			mouseFire = false
		elseif kind == Enum.UserInputType.MouseButton2 then
			mouseAim = false
			refreshAim()
		elseif key == Enum.KeyCode.ButtonR2 then
			padFire = false
		elseif key == Enum.KeyCode.ButtonL2 then
			padAim = false
			refreshAim()
		elseif key == Enum.KeyCode.LeftShift then
			keySprint = false
		end
	end)
	UserInputService.InputChanged:Connect(function(input, processed)
		if input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
			InputController.SlotRequested:Fire(if input.Position.Z > 0 then "Previous" else "Next")
		end
	end)
	UserInputService.WindowFocusReleased:Connect(InputController.clear)
end

function InputController.start()
	if UserInputService.TouchEnabled then
		buildTouchControls()
	end
end

return InputController
