--!strict
-- Unified input across keyboard/mouse, touch and gamepad, in two modes.
--   Foot (default)
--     Keyboard/mouse: LMB fire, RMB aim (hold), R reload, 1/2/3/4 quickbar slots (4 prepares the
--                     gadget, EQUIPMENT_SPEC.md section 2), V quick melee strike (requestMeleeStrike;
--                     the touch MELEE button too), wheel next/previous, Left Shift
--                     sprint (hold), C crouch (toggle), F inspect, E melee power, G quick-use gadget
--                     slot 1, Q quick-use gadget slot 2 (whatever the player has equipped in
--                     Equipped_Gadget1 / Equipped_Gadget2; Gadgets.Loadout when unset).
--                     Space jump comes from the default controls.
--     Touch:          the joystick and buttons are built by ControlsController, which drives the
--                     setters below. Every finger on FIRE holds the trigger and turns the camera
--                     (CameraController.addLook). Pushing the stick fully forward sprints.
--     Gamepad:        R2 fire, L2 aim, X reload, Y next weapon, L3 sprint (toggle), B crouch (toggle),
--                     D-pad up inspect, D-pad down melee power, D-pad left gadget slot 1, D-pad
--                     right gadget slot 2.
--   E / D-pad down do nothing while a ProximityPrompt is showing (the prompt owns that key).
--   Crouch and sprint are match-only: they do nothing unless FlowState is "InMatch" (or unset, in an
--   old-style Studio test). A real slot swap clears held fire and aim only (clearFireAim); movement,
--   sprint and crouch keep going.
--   Drone
--     Move with WASD / the left stick (read from the default controls by DroneController).
--     Space / R2 up, Left Ctrl / C / L2 down; B (pad) or the drone's own slot key (G / D-pad left
--     when it sits in Gadget1) exits. Touch: UP / DOWN / EXIT buttons.
-- setMode() and the Roblox menu opening both clear every held input, so nothing stays pressed.
-- Swimming (SwimController) reads its own keys: Space / pad A up, Left Ctrl / C / pad B down, and
-- turns crouch off while in water; setFireBlocked(true) stops firing while the head is under water.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Gadgets = require(Shared.Weapons.Gadgets)
local Signal = require(Shared.Util.Signal)

export type Mode = "Foot" | "Drone" | "Bike"

local InputController = {}
InputController.ReloadRequested = Signal.new()
InputController.AimChanged = Signal.new() -- (aiming: boolean)
InputController.SlotRequested = Signal.new() -- ("Primary" | "Secondary" | "Melee" | "Gadget" | "Next" | "Previous" | "Last")
InputController.PowerRequested = Signal.new() -- () key E, pad D-pad down, the touch power diamond
InputController.InspectRequested = Signal.new()
InputController.GadgetRequested = Signal.new() -- (gadgetId: string)
InputController.DroneExitRequested = Signal.new()
InputController.VehicleExitRequested = Signal.new() -- F / pad B / touch EXIT while riding the NIGHTSHIFT
InputController.DroneGrenadeRequested = Signal.new() -- mouse 2 / F / pad L1 / touch GRENADE while piloting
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
-- Quick melee strike (requestMeleeStrike): fire reads as held until strikeUntil while the melee is in
-- hand; strikeSkip polls read released first, so the swap's fire latch in WeaponController clears.
local strikeUntil = 0
local strikeSkip = 0
local meleeDrawnAt = -math.huge -- os.clock() of the last swap to the melee (its equip delay may still run)
local activeSlot: () -> string? -- defined below (reads WeaponController lazily)

-- Drone
local keyUp = false
local keyDown = false
local padUp = false
local padDown = false
local mouseDroneFire = false
local padDroneFire = false
local touchDroneFire: InputObject? = nil
local touchUp: InputObject? = nil
local touchDown: InputObject? = nil

-- ProximityPrompts currently on screen (E belongs to them while any shows).
local shownPrompts: { [ProximityPrompt]: boolean } = {}

local function live(input: InputObject?): boolean
	return input ~= nil
		and input.UserInputState ~= Enum.UserInputState.End
		and input.UserInputState ~= Enum.UserInputState.Cancel
end

function InputController.mode(): Mode
	return mode
end

-- Deployed in a match: FlowState "InMatch", or no FlowState at all (an old-style Studio test).
-- Crouch and sprint only work here.
function InputController.inMatch(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == nil or flow == "InMatch"
end

function InputController.isSprintHeld(): boolean
	-- Setting_autoSprint (SettingsScreen) turns the push-forward sprint off; nil keeps the default (on).
	local stickRun = stickForwardSince ~= nil
		and player:GetAttribute("Setting_autoSprint") ~= false
		and os.clock() - stickForwardSince >= Config.Controls.AutoSprintSeconds
	return mode == "Foot" and InputController.inMatch() and (keySprint or padSprint or touchSprint or stickRun)
end

-- True while a ProximityPrompt is on screen (it owns E / its gamepad key then).
function InputController.isPromptShowing(): boolean
	for prompt in shownPrompts do
		if prompt.Parent ~= nil and prompt.Enabled then
			return true
		end
		shownPrompts[prompt] = nil
	end
	return false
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

-- The quick melee strike holds fire while its window runs and the melee is in hand (never a gun).
local function striking(): boolean
	if strikeUntil <= 0 then
		return false
	end
	if mode ~= "Foot" or os.clock() >= strikeUntil then
		strikeUntil = 0
		strikeSkip = 0
		return false
	end
	if strikeSkip > 0 then
		strikeSkip -= 1
		return false
	end
	return activeSlot() == "Melee"
end

-- SwimController: no shots, swings or thrown gadgets while the own head is under water
-- (Config.Swim.BlockFireUnderwater). Held inputs stay held and fire again once unblocked.
local fireBlocked = false

function InputController.setFireBlocked(on: boolean)
	fireBlocked = on == true
end

function InputController.isFireBlocked(): boolean
	return fireBlocked
end

-- Called once per frame by the weapon controller. A tap shorter than a frame still counts once.
function InputController.isFiring(): boolean
	local pending = tapPending
	tapPending = false
	local strike = striking()
	return mode == "Foot" and not fireBlocked and (mouseFire or padFire or touchFiring() or pending or strike)
end

function InputController.isAiming(): boolean
	return mode == "Foot" and (mouseAim or padAim or touchAim)
end

function InputController.isCrouching(): boolean
	return mode == "Foot" and crouching and InputController.inMatch()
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

-- Releases held fire and aim only (a quickbar swap); movement, sprint and crouch keep going.
function InputController.clearFireAim()
	mouseFire = false
	padFire = false
	table.clear(touchFires)
	tapPending = false
	mouseAim = false
	padAim = false
	touchAim = false
	refreshAim()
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
	strikeUntil = 0
	strikeSkip = 0
	keyUp = false
	keyDown = false
	padUp = false
	padDown = false
	mouseDroneFire = false
	padDroneFire = false
	touchDroneFire = nil
	touchUp = nil
	touchDown = nil
	refreshAim()
end

-- True while the pilot holds the drone gun's trigger (mouse 1, pad R1, the touch FIRE button).
-- The NIGHTSHIFT rider uses the same trigger for the side gun pods.
function InputController.droneFiring(): boolean
	if mode ~= "Drone" and mode ~= "Bike" then
		return false
	end
	return mouseDroneFire or padDroneFire or live(touchDroneFire)
end

function InputController.setTouchDroneFire(input: InputObject?)
	if mode == "Drone" or mode == "Bike" then
		touchDroneFire = input
	end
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
	stick = if mode == "Foot" or mode == "Drone" or mode == "Bike" then value else Vector2.zero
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
	touchSprint = mode == "Foot" and InputController.inMatch() and not touchSprint
	if touchSprint then
		crouching = false
	end
end

function InputController.isTouchSprint(): boolean
	return touchSprint
end

function InputController.setCrouch(on: boolean)
	crouching = mode == "Foot" and on and InputController.inMatch()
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

-- E / D-pad down / the touch diamond. Never while a ProximityPrompt is showing (E is its key).
function InputController.requestPower()
	if mode ~= "Foot" or not InputController.inMatch() or InputController.isPromptShowing() then
		return
	end
	InputController.PowerRequested:Fire()
end

-- Requests that name a slot ("Next" / "Previous" / "Last" do not).
local NAMED_SLOTS: { [string]: boolean } = { Primary = true, Secondary = true, Melee = true, Gadget = true }

-- WeaponController, required lazily (it requires this module).
local function weaponModule(): any
	local module = script.Parent:FindFirstChild("WeaponController")
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, weapon = pcall(require, module)
	return if ok and typeof(weapon) == "table" then weapon else nil
end

-- The slot in hand now.
activeSlot = function(): string?
	local weapon = weaponModule()
	if weapon == nil then
		return nil
	end
	local fn = weapon.activeSlot or weapon.equippedSlot
	if typeof(fn) ~= "function" then
		return nil
	end
	local okSlot, slot = pcall(fn)
	return if okSlot and typeof(slot) == "string" then slot else nil
end

local function positive(value: any): number?
	if typeof(value) == "number" and value == value and value >= 0 and value < math.huge then
		return value
	end
	return nil
end

-- Quick melee (V, the touch MELEE button): swap to the melee slot and swing once, through the normal
-- slot request and fire path, so WeaponController times the swing and the server checks the hit.
-- Does nothing without a melee in the loadout.
function InputController.requestMeleeStrike()
	if mode ~= "Foot" or not InputController.inMatch() then
		return
	end
	local weapon = weaponModule()
	if weapon == nil or typeof(weapon.slotInfo) ~= "function" then
		return
	end
	local ok, def = pcall(weapon.slotInfo, "Melee")
	if not ok or typeof(def) ~= "table" then
		return
	end
	local tuning = Config.MeleeButtons
	local stats = def.melee
	local swing = if typeof(stats) == "table" then positive(stats.swingSeconds) else nil
	-- The wait WeaponController (and the server) actually apply after a swap: CombatCore.EquipDelay
	-- by category, not the def's equipSeconds.
	local delays: { [string]: number } = Config.CombatCore.EquipDelay
	local equip = positive(delays[tostring(def.category)] or Config.CombatCore.EquipDelayDefault)
	local now = os.clock()
	local swapping = activeSlot() ~= "Melee"
	local window = tuning.StrikeWindowFallback
	if swing and equip then
		-- Drawn just now (key 3, then V): the rest of its equip delay still runs before the swing.
		local equipLeft = if swapping then equip else math.max(0, meleeDrawnAt + equip - now)
		window = equipLeft + swing * tuning.StrikeSwingShare
	end
	if swapping then
		InputController.SlotRequested:Fire("Melee") -- the swap (and its fire latch) happens right here
		if activeSlot() ~= "Melee" then
			return -- refused (dead, mid-respawn): no strike window, so a later manual swap never auto-swings
		end
		meleeDrawnAt = now
	end
	-- A repeat press never shortens a running strike or drops the frame that releases the swap's
	-- fire latch (that would lose the swing).
	strikeUntil = math.max(strikeUntil, now + window)
	strikeSkip = math.max(strikeSkip, if swapping then 1 else 0)
end

local function onSlotRequested(choice: any)
	-- Re-pressing the slot already in hand keeps the trigger; any real swap drops fire and aim.
	-- WeaponController decides whether a request swaps (a missing gadget, a dead player, "Next" with
	-- one weapon do not), and it calls clearFireAim itself on a swap; this is the fallback. Signal
	-- handlers run in connection order and this one connects first (init), so `before` is read
	-- before WeaponController acts and the check runs after it.
	if typeof(choice) ~= "string" then
		return
	end
	local before = activeSlot()
	if NAMED_SLOTS[choice] and before == choice then
		return
	end
	task.defer(function()
		local after = activeSlot()
		if after ~= nil and after ~= before then
			InputController.clearFireAim()
			if after == "Melee" then
				meleeDrawnAt = os.clock() -- deferred to the end of this frame: the swap just happened
			end
		end
	end)
end

local function droneBegan(input: InputObject, processed: boolean)
	local key = input.KeyCode
	if processed then
		return -- chat, the Roblox menu or a selected GUI already took it
	end
	local kind = input.UserInputType
	if kind == Enum.UserInputType.MouseButton1 or key == Enum.KeyCode.ButtonR1 then
		if kind == Enum.UserInputType.MouseButton1 then
			mouseDroneFire = true
		else
			padDroneFire = true
		end
		return
	elseif kind == Enum.UserInputType.MouseButton2 or key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonL1 then
		InputController.DroneGrenadeRequested:Fire()
		return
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

-- Riding the NIGHTSHIFT: mouse 1 / pad R1 fire the side pods, F / pad B get off.
local function bikeBegan(input: InputObject, processed: boolean)
	if processed then
		return
	end
	local kind = input.UserInputType
	local key = input.KeyCode
	if kind == Enum.UserInputType.MouseButton1 then
		mouseDroneFire = true
	elseif key == Enum.KeyCode.ButtonR1 then
		padDroneFire = true
	elseif key == Enum.KeyCode.F or key == Enum.KeyCode.ButtonB then
		InputController.VehicleExitRequested:Fire()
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
		elseif key == Enum.KeyCode.Three then
			InputController.SlotRequested:Fire("Melee")
		elseif key == Enum.KeyCode.V then
			InputController.requestMeleeStrike()
		elseif key == Enum.KeyCode.Four then
			InputController.SlotRequested:Fire("Gadget")
		elseif key == Enum.KeyCode.E then
			InputController.requestPower()
		elseif key == Enum.KeyCode.LeftShift then
			if InputController.inMatch() then
				keySprint = true
				crouching = false
			end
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
		padSprint = InputController.inMatch() and not padSprint
		if padSprint then
			crouching = false
		end
	elseif key == Enum.KeyCode.ButtonB then
		InputController.setCrouch(not crouching)
	elseif key == Enum.KeyCode.DPadUp then
		InputController.InspectRequested:Fire()
	elseif key == Enum.KeyCode.DPadDown then
		if not processed then
			InputController.requestPower()
		end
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
	InputController.SlotRequested:Connect(onSlotRequested)
	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = true
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = nil
	end)
	UserInputService.InputBegan:Connect(function(input, processed)
		if mode == "Drone" then
			droneBegan(input, processed)
		elseif mode == "Bike" then
			bikeBegan(input, processed)
		else
			footBegan(input, processed)
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		local key = input.KeyCode
		if key == Enum.KeyCode.ButtonR1 then
			padDroneFire = false
		end
		if kind == Enum.UserInputType.MouseButton1 then
			mouseFire = false
			mouseDroneFire = false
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
		if input == touchDroneFire then
			touchDroneFire = nil
		end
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
