--!strict
-- Unified input across keyboard/mouse, touch and gamepad, in two modes.
--   Foot (default)
--     Keyboard/mouse: LMB fire, RMB aim (hold), R reload, 1/2/3 weapon slots, V melee, wheel
--                     next/previous, Left Shift sprint (hold), C crouch (toggle), F inspect,
--                     G gadget slot 1, Q gadget slot 2 (whatever the player has equipped in
--                     Equipped_Gadget1 / Equipped_Gadget2; Gadgets.Loadout when unset).
--                     Space jump comes from the default controls.
--     Touch:          the joystick and buttons are built by ControlsController, which drives the
--                     setters below. Every finger on FIRE holds the trigger and turns the camera
--                     (CameraController.addLook). Pushing the stick fully forward sprints.
--     Gamepad:        R2 fire, L2 aim, X reload, Y next weapon, L3 sprint (toggle), B crouch (toggle),
--                     D-pad up inspect, D-pad left gadget slot 1, D-pad right gadget slot 2.
--   Drone
--     Move with WASD / the left stick (read from the default controls by DroneController).
--     Space / R2 up, Left Ctrl / C / L2 down; B (pad) or the drone's own slot key (G / D-pad left
--     when it sits in Gadget1) exits. Touch: UP / DOWN / EXIT buttons.
-- setMode() and the Roblox menu opening both clear every held input, so nothing stays pressed.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Gadgets = require(Shared.Weapons.Gadgets)
local Signal = require(Shared.Util.Signal)

export type Mode = "Foot" | "Drone"

local InputController = {}
InputController.ReloadRequested = Signal.new()
InputController.AimChanged = Signal.new() -- (aiming: boolean)
InputController.SlotRequested = Signal.new() -- ("Primary" | "Secondary" | "Melee" | "Next" | "Previous" | "Last")
InputController.InspectRequested = Signal.new()
InputController.GadgetRequested = Signal.new() -- (gadgetId: string)
InputController.DroneExitRequested = Signal.new()
InputController.ModeChanged = Signal.new() -- (mode: Mode)

local player = Players.LocalPlayer
local mode: Mode = "Foot"

-- Foot
local mouseFire = false
local padFire = false
local touchFires: { [InputObject]: boolean } = {}
local tapPending = false -- a press that began and ended between two frames still fires once
local stick = Vector2.zero -- touch joystick, x right / y down, length <= 1
local stickForwardSince: number? = nil -- auto-sprint: the stick has been pushed straight ahead since
local mouseAim = false
local padAim = false
local touchAim = false
local lastAiming = false
local keySprint = false
local padSprint = false
local touchSprint = false
local crouching = false

-- Drone
local keyUp = false
local keyDown = false
local padUp = false
local padDown = false
local touchUp: InputObject? = nil
local touchDown: InputObject? = nil

local function live(input: InputObject?): boolean
	return input ~= nil
		and input.UserInputState ~= Enum.UserInputState.End
		and input.UserInputState ~= Enum.UserInputState.Cancel
end

function InputController.mode(): Mode
	return mode
end

function InputController.isSprintHeld(): boolean
	-- Setting_autoSprint (SettingsScreen) turns the push-forward sprint off; nil keeps the default (on).
	local stickRun = stickForwardSince ~= nil
		and player:GetAttribute("Setting_autoSprint") ~= false
		and os.clock() - stickForwardSince >= Config.Controls.AutoSprintSeconds
	return mode == "Foot" and (keySprint or padSprint or touchSprint or stickRun)
end

-- Gamepad and touch sprint are toggles; the weapon controller ends them when the player stops or fires.
function InputController.endSprint()
	padSprint = false
	touchSprint = false
end

local function touchFiring(): boolean
	for input in touchFires do
		if live(input) then
			return true
		end
		touchFires[input] = nil
	end
	return false
end

-- Called once per frame by the weapon controller. A tap shorter than a frame still counts once.
function InputController.isFiring(): boolean
	local pending = tapPending
	tapPending = false
	return mode == "Foot" and (mouseFire or padFire or touchFiring() or pending)
end

function InputController.isAiming(): boolean
	return mode == "Foot" and (mouseAim or padAim or touchAim)
end

function InputController.isCrouching(): boolean
	return mode == "Foot" and crouching
end

local function refreshAim()
	local aiming = InputController.isAiming()
	if aiming ~= lastAiming then
		lastAiming = aiming
		InputController.AimChanged:Fire(aiming)
	end
end

-- -1 (down) .. 1 (up) while piloting.
function InputController.droneVertical(): number
	if mode ~= "Drone" then
		return 0
	end
	local up = keyUp or padUp or live(touchUp)
	local down = keyDown or padDown or live(touchDown)
	return (if up then 1 else 0) - (if down then 1 else 0)
end

-- Releases every held input (fire, aim, sprint, crouch, drone climb).
function InputController.clear()
	mouseFire = false
	padFire = false
	table.clear(touchFires)
	tapPending = false
	stick = Vector2.zero
	stickForwardSince = nil
	mouseAim = false
	padAim = false
	touchAim = false
	keySprint = false
	padSprint = false
	touchSprint = false
	crouching = false
	keyUp = false
	keyDown = false
	padUp = false
	padDown = false
	touchUp = nil
	touchDown = nil
	refreshAim()
end

function InputController.setMode(newMode: Mode)
	if newMode == mode then
		return
	end
	mode = newMode
	InputController.clear()
	InputController.ModeChanged:Fire(newMode)
end

-- Touch setters (ControlsController)
function InputController.addTouchFire(input: InputObject)
	if mode == "Foot" then
		touchFires[input] = true
		tapPending = true
	end
end

function InputController.isTouchFiring(): boolean
	return touchFiring()
end

-- Touch joystick (ControlsController). Pushing it to the forward edge sprints, like most mobile shooters.
function InputController.setStick(value: Vector2)
	stick = if mode == "Foot" or mode == "Drone" then value else Vector2.zero
	-- Going straight (mostly forward, pushed most of the way) starts a sprint after a short hold.
	local forward = mode == "Foot" and value.Magnitude > 0.8 and value.Y < -0.75
	if forward then
		stickForwardSince = stickForwardSince or os.clock()
	else
		stickForwardSince = nil
	end
end

function InputController.stickVector(): Vector2
	return stick
end

function InputController.toggleTouchAim()
	touchAim = mode == "Foot" and not touchAim
	refreshAim()
end

function InputController.isTouchAim(): boolean
	return touchAim
end

function InputController.toggleTouchSprint()
	touchSprint = mode == "Foot" and not touchSprint
	if touchSprint then
		crouching = false
	end
end

function InputController.isTouchSprint(): boolean
	return touchSprint
end

function InputController.setCrouch(on: boolean)
	crouching = mode == "Foot" and on
	if crouching then
		touchSprint = false
		padSprint = false
	end
end

function InputController.setTouchClimb(direction: number, input: InputObject?)
	if mode ~= "Drone" then
		return
	end
	if direction > 0 then
		touchUp = input
	else
		touchDown = input
	end
end

-- The gadget a key uses: G / D-pad left = slot 1, Q / D-pad right = slot 2, per the player's
-- equipped gadgets (server-mirrored attributes).
local function gadgetFor(key: Enum.KeyCode): string?
	local slot = Gadgets.slotForKey(key)
	if slot == nil then
		return nil
	end
	return Gadgets.equippedId(player, slot)
end

local function droneBegan(input: InputObject, processed: boolean)
	local key = input.KeyCode
	if processed then
		return -- chat, the Roblox menu or a selected GUI already took it
	end
	if key == Enum.KeyCode.Space then
		keyUp = true
	elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.C then
		keyDown = true
	elseif key == Enum.KeyCode.ButtonR2 then
		padUp = true
	elseif key == Enum.KeyCode.ButtonL2 then
		padDown = true
	elseif
		key == Enum.KeyCode.ButtonB
		or gadgetFor(key) == "recon_drone"
		-- The slots changed mid-flight and no longer hold the drone: any gadget key still exits.
		or (Gadgets.slotForKey(key) ~= nil and Gadgets.slotOf(player, "recon_drone") == nil)
	then
		InputController.DroneExitRequested:Fire()
	end
end

local function footBegan(input: InputObject, processed: boolean)
	local kind = input.UserInputType
	local key = input.KeyCode
	if kind == Enum.UserInputType.MouseButton1 then
		if not processed then
			mouseFire = true
			tapPending = true
		end
		return
	elseif kind == Enum.UserInputType.MouseButton2 then
		if not processed then
			mouseAim = true
			refreshAim()
		end
		return
	end
	if kind == Enum.UserInputType.Keyboard then
		if processed then
			return -- typing in chat or a text box
		end
		if key == Enum.KeyCode.R then
			InputController.ReloadRequested:Fire()
		elseif key == Enum.KeyCode.One then
			InputController.SlotRequested:Fire("Primary")
		elseif key == Enum.KeyCode.Two then
			InputController.SlotRequested:Fire("Secondary")
		elseif key == Enum.KeyCode.Three or key == Enum.KeyCode.V then
			InputController.SlotRequested:Fire("Melee")
		elseif key == Enum.KeyCode.LeftShift then
			keySprint = true
			crouching = false
		elseif key == Enum.KeyCode.C then
			InputController.setCrouch(not crouching)
		elseif key == Enum.KeyCode.F then
			InputController.InspectRequested:Fire()
		else
			local gadget = gadgetFor(key)
			if gadget then
				InputController.GadgetRequested:Fire(gadget)
			end
		end
		return
	end
	-- Gamepad
	if key == Enum.KeyCode.ButtonY then
		InputController.SlotRequested:Fire("Next")
	elseif key == Enum.KeyCode.ButtonL3 then
		padSprint = not padSprint
		if padSprint then
			crouching = false
		end
	elseif key == Enum.KeyCode.ButtonB then
		InputController.setCrouch(not crouching)
	elseif key == Enum.KeyCode.DPadUp then
		InputController.InspectRequested:Fire()
	elseif key == Enum.KeyCode.ButtonR2 then
		padFire = true
		tapPending = true
	elseif key == Enum.KeyCode.ButtonL2 then
		padAim = true
		refreshAim()
	elseif key == Enum.KeyCode.ButtonX then
		InputController.ReloadRequested:Fire()
	else
		local gadget = gadgetFor(key)
		if gadget then
			InputController.GadgetRequested:Fire(gadget)
		end
	end
end

function InputController.init()
	UserInputService.InputBegan:Connect(function(input, processed)
		if mode == "Drone" then
			droneBegan(input, processed)
		else
			footBegan(input, processed)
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
			padUp = false
		elseif key == Enum.KeyCode.ButtonL2 then
			padAim = false
			padDown = false
			refreshAim()
		elseif key == Enum.KeyCode.LeftShift then
			keySprint = false
		elseif key == Enum.KeyCode.Space then
			keyUp = false
		elseif key == Enum.KeyCode.LeftControl or key == Enum.KeyCode.C then
			keyDown = false
		end
	end)
	UserInputService.TouchEnded:Connect(function(input)
		touchFires[input] = nil
		if input == touchUp then
			touchUp = nil
		end
		if input == touchDown then
			touchDown = nil
		end
	end)
	UserInputService.InputChanged:Connect(function(input, processed)
		if mode == "Foot" and input.UserInputType == Enum.UserInputType.MouseWheel and not processed then
			InputController.SlotRequested:Fire(if input.Position.Z > 0 then "Previous" else "Next")
		end
	end)
	-- Losing focus or opening the Roblox menu mid-fight must not leave a trigger held.
	UserInputService.WindowFocusReleased:Connect(InputController.clear)
	GuiService.MenuOpened:Connect(InputController.clear)
end

return InputController
