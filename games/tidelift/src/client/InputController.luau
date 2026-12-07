--!strict
-- InputController: the one client action handler. HUD buttons and key bindings all call perform().
-- Owns the local target selection and the crane key bindings, which exist only while operating.

local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Signal = require(Shared:WaitForChild("Signal"))

local ClientState = require(script.Parent.ClientState)

export type Action = "Start" | "RunAgain" | "CycleNext" | "CyclePrev" | "Primary" | "Exit"

local ACTION_CYCLE = "TideliftCraneCycle"
local ACTION_PRIMARY = "TideliftCranePrimary"
local ACTION_EXIT = "TideliftCraneExit"
-- Above default character and prompt bindings so Q/E/F/Backspace belong to the crane while operating.
local BIND_PRIORITY = Enum.ContextActionPriority.High.Value + 50

local SOCKETS: { [string]: Vector3 } = {}
for _, target in MapSpec.Targets do
	SOCKETS[target.id] = target.socket
end

type ActionHandler = (string, Enum.UserInputState, InputObject) -> Enum.ContextActionResult

type InputFields = {
	SelectionChanged: Signal.Signal<string?>,
	_state: ClientState.ClientState,
	_selected: string?,
	_bound: boolean,
	_signalConnections: { Signal.Connection },
	_alive: boolean,
}

local InputController = {}
InputController.__index = InputController

export type InputController = typeof(setmetatable({} :: InputFields, InputController))

-- Wraps a binding: acts on Begin only and always sinks, except while the player types in a TextBox.
local function bindingHandler(onBegin: (InputObject) -> ()): ActionHandler
	return function(_: string, inputState: Enum.UserInputState, inputObject: InputObject): Enum.ContextActionResult
		if UserInputService:GetFocusedTextBox() ~= nil then
			return Enum.ContextActionResult.Pass
		end
		if inputState == Enum.UserInputState.Begin then
			onBegin(inputObject)
		end
		return Enum.ContextActionResult.Sink
	end
end

function InputController.new(state: ClientState.ClientState): InputController
	local selectionChanged: Signal.Signal<string?> = Signal.new()
	local self = setmetatable(
		{
			SelectionChanged = selectionChanged,
			_state = state,
			_selected = nil,
			_bound = false,
			_signalConnections = {},
			_alive = true,
		} :: InputFields,
		InputController
	)

	table.insert(
		self._signalConnections,
		state.Changed:Connect(function()
			self:_onChanged()
		end)
	)
	self:_onChanged()
	return self
end

function InputController._operating(self: InputController): boolean
	local snapshot = self._state.snapshot
	return snapshot ~= nil and snapshot.phase == "Running" and self._state:isOperator()
end

-- Keeps the selection inside validTargets. Defaults to the first entry (the solo-assist auto target).
function InputController._syncSelection(self: InputController)
	local snapshot = self._state.snapshot
	local valid: { string } = if snapshot then snapshot.crane.validTargets else {}
	local current = self._selected
	local nextSelected: string? = current
	if current == nil or table.find(valid, current) == nil then
		nextSelected = valid[1]
	end
	if nextSelected ~= current then
		self._selected = nextSelected
		self.SelectionChanged:Fire(nextSelected)
	end
end

function InputController._onChanged(self: InputController)
	if not self._alive then
		return
	end
	self:_syncSelection()
	local operating = self:_operating()
	if operating and not self._bound then
		self:_bind()
		self:_faceSelected()
	elseif not operating and self._bound then
		self:_unbind()
	end
end

function InputController._cycle(self: InputController, step: number)
	local snapshot = self._state.snapshot
	if not snapshot or not self:_operating() then
		return
	end
	local valid = snapshot.crane.validTargets
	local count = #valid
	if count == 0 then
		return
	end
	local current = self._selected
	local index = if current then table.find(valid, current) else nil
	local nextIndex = if index then ((index - 1 + step) % count) + 1 else 1
	local nextSelected = valid[nextIndex]
	self._selected = nextSelected
	-- Fires even when the selection did not move (one valid target) so views can acknowledge the press.
	self.SelectionChanged:Fire(nextSelected)
end

-- Turns the camera once toward the selected target. CameraType stays Custom; the camera module keeps
-- following the character from the new angle.
function InputController._faceSelected(self: InputController)
	local targetId = self._selected
	if targetId == nil then
		return
	end
	local socket: Vector3? = SOCKETS[targetId]
	local camera = Workspace.CurrentCamera
	if socket == nil or camera == nil then
		return
	end
	local origin = camera.CFrame.Position
	if (socket - origin).Magnitude < 1 then
		return
	end
	camera.CFrame = CFrame.lookAt(origin, socket)
end

function InputController._bind(self: InputController)
	self._bound = true
	ContextActionService:BindActionAtPriority(
		ACTION_CYCLE,
		bindingHandler(function(inputObject: InputObject)
			local key = inputObject.KeyCode
			if key == Enum.KeyCode.Q or key == Enum.KeyCode.ButtonL1 then
				self:perform("CyclePrev")
			else
				self:perform("CycleNext")
			end
		end),
		false,
		BIND_PRIORITY,
		Enum.KeyCode.Q,
		Enum.KeyCode.E,
		Enum.KeyCode.ButtonL1,
		Enum.KeyCode.ButtonR1
	)
	ContextActionService:BindActionAtPriority(
		ACTION_PRIMARY,
		bindingHandler(function()
			self:perform("Primary")
		end),
		false,
		BIND_PRIORITY,
		Enum.KeyCode.F,
		Enum.KeyCode.ButtonX
	)
	-- Escape is never bound: it keeps the Roblox menu.
	ContextActionService:BindActionAtPriority(
		ACTION_EXIT,
		bindingHandler(function()
			self:perform("Exit")
		end),
		false,
		BIND_PRIORITY,
		Enum.KeyCode.Backspace,
		Enum.KeyCode.ButtonB
	)
end

function InputController._unbind(self: InputController)
	self._bound = false
	ContextActionService:UnbindAction(ACTION_CYCLE)
	ContextActionService:UnbindAction(ACTION_PRIMARY)
	ContextActionService:UnbindAction(ACTION_EXIT)
end

-- The one action handler. Client checks only skip pointless requests; the server decides.
function InputController.perform(self: InputController, action: Action)
	if not self._alive then
		return
	end
	local state = self._state
	local snapshot = state.snapshot
	if action == "Start" then
		if snapshot and snapshot.phase == "Dock" then
			state:request("StartRound")
		end
	elseif action == "RunAgain" then
		if snapshot and snapshot.phase == "Debrief" then
			state:request("RunAgain")
		end
	elseif action == "CycleNext" then
		self:_cycle(1)
	elseif action == "CyclePrev" then
		self:_cycle(-1)
	elseif action == "Primary" then
		if not snapshot or not self:_operating() then
			return
		end
		-- A blocked press sends nothing; a local cosmetic Denied gives every input path the same toast and sound.
		local crane = snapshot.crane
		if crane.busy then
			state.Cue:Fire("Denied", { reason = "Crane is moving" })
			return
		end
		local selected = self._selected
		if selected == nil or table.find(crane.validTargets, selected) == nil then
			state.Cue:Fire("Denied", { reason = if crane.loaded then "No free landing pad" else "No pod to hook" })
			return
		end
		state:request("PrimaryAction", selected)
	elseif action == "Exit" then
		if state:isOperator() then
			state:request("ReleaseConsole")
		end
	end
end

function InputController.getSelectedTarget(self: InputController): string?
	return self._selected
end

-- Tests or teardown only: drops bindings and listeners.
function InputController.destroy(self: InputController)
	if not self._alive then
		return
	end
	self._alive = false
	if self._bound then
		self:_unbind()
	end
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)
	self.SelectionChanged:DisconnectAll()
end

return InputController
