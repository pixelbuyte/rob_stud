--!strict
-- InputController: the one client action handler. HUD buttons and key bindings all call perform().
-- Owns the local target selection, the crane key bindings (only while operating), the Locker's EquipPaint
-- intent and the client-only friend invite flow (SocialService; no server remote, no reward).

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SocialService = game:GetService("SocialService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local Signal = require(Shared:WaitForChild("Signal"))

local ClientState = require(script.Parent.ClientState)

export type Action = "Start" | "RunAgain" | "CycleNext" | "CyclePrev" | "Primary" | "Exit" | "Invite"

local LocalPlayer = Players.LocalPlayer
local INVITE_UNAVAILABLE = "Invites are not available here"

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
	InviteChanged: Signal.Signal<()>, -- the session's invite eligibility changed (the HUD re-renders)
	_state: ClientState.ClientState,
	_selected: string?,
	_bound: boolean,
	_signalConnections: { Signal.Connection },
	_alive: boolean,
	_inviteChecked: boolean, -- the one eligibility check after the first snapshot has started
	_inviteEligible: boolean, -- false only after that check succeeded and returned false
	_inviteBusy: boolean, -- a CanSendGameInviteAsync call is in flight; presses are ignored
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
	local inviteChanged: Signal.Signal<()> = Signal.new()
	local self = setmetatable(
		{
			SelectionChanged = selectionChanged,
			InviteChanged = inviteChanged,
			_state = state,
			_selected = nil,
			_bound = false,
			_signalConnections = {},
			_alive = true,
			_inviteChecked = false,
			_inviteEligible = true,
			_inviteBusy = false,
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
	if not self._inviteChecked and self._state.snapshot ~= nil then
		self._inviteChecked = true
		self:_checkInviteEligibility()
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
	elseif action == "Invite" then
		self:_invite()
	end
end

function InputController.getSelectedTarget(self: InputController): string?
	return self._selected
end

-- Locker rows. Only skips requests that cannot help (wrong phase, already worn); the server validates the rest
-- (GAME.md "EquipPaint") and answers with PaintEquipped or Denied, except a request inside its rate limit,
-- which it drops silently.
function InputController.equipPaint(self: InputController, paintId: string)
	if not self._alive or typeof(paintId) ~= "string" then
		return
	end
	local snapshot = self._state.snapshot
	if not snapshot or (snapshot.phase ~= "Dock" and snapshot.phase ~= "Debrief") then
		return
	end
	local progress = self._state:myProgress()
	if progress ~= nil and progress.equippedPaint == paintId then
		return
	end
	self._state:request("EquipPaint", paintId)
end

-- Friend invites ---------------------------------------------------------------------------------------

-- Seconds until the Invite button may show in a failed run's debrief, or nil when that wait does not apply.
function InputController.inviteDelayLeft(self: InputController): number?
	local snapshot = self._state.snapshot
	if not snapshot or snapshot.phase ~= "Debrief" then
		return nil
	end
	local debrief = snapshot.debrief
	if debrief == nil or debrief.result == "Rescued" then
		return nil
	end
	local endedAt = debrief.endedAt
	if typeof(endedAt) ~= "number" then
		return nil
	end
	local left = endedAt + GameConfig.InviteDelayAfterFailSeconds - self._state:serverNow()
	return if left > 0 then left else nil
end

-- GAME.md invite rule: Dock, or Debrief once it is Rescued or InviteDelayAfterFailSeconds old. Never Running,
-- and never again this session after the eligibility check said no.
function InputController.inviteVisible(self: InputController): boolean
	if not self._alive or not self._inviteEligible then
		return false
	end
	local snapshot = self._state.snapshot
	if not snapshot then
		return false
	end
	if snapshot.phase == "Dock" then
		return true
	elseif snapshot.phase ~= "Debrief" then
		return false
	end
	local debrief = snapshot.debrief
	if debrief == nil then
		return false
	elseif debrief.result == "Rescued" then
		return true
	end
	-- A debrief without endedAt (an older server) keeps the button hidden rather than guess.
	return typeof(debrief.endedAt) == "number" and self:inviteDelayLeft() == nil
end

-- pcall'd SocialService calls (both can error: Studio, privacy settings, a service hiccup).
local function canSendInvite(): (boolean, any)
	return pcall(function(): boolean
		return SocialService:CanSendGameInviteAsync(LocalPlayer)
	end)
end

local function promptInvite(): boolean
	local ok = pcall(function()
		SocialService:PromptGameInvite(LocalPlayer)
	end)
	return ok
end

-- Once per session, after the first snapshot. Only a call that succeeds and says no hides the button; an
-- error (Studio, a hiccup) keeps it, and the press decides.
function InputController._checkInviteEligibility(self: InputController)
	self._inviteBusy = true
	task.spawn(function()
		local ok, canSend = canSendInvite()
		self._inviteBusy = false
		if not self._alive then
			return
		end
		if ok and canSend == false then
			self._inviteEligible = false
			self.InviteChanged:Fire()
		end
	end)
end

-- The press. Never opens a prompt on its own, gives nothing for inviting and tells the server nothing.
function InputController._invite(self: InputController)
	if self._inviteBusy or not self:inviteVisible() then
		return
	end
	self._inviteBusy = true
	task.spawn(function()
		local ok, canSend = canSendInvite()
		self._inviteBusy = false
		if not self._alive then
			return
		end
		-- The check yields: a run that started meanwhile must not get a prompt over it.
		if not self:inviteVisible() then
			return
		end
		local prompted = false
		if ok and canSend == true then
			prompted = promptInvite()
		end
		if not prompted then
			-- The local cosmetic Denied gives the same toast path every other refusal uses.
			self._state.Cue:Fire("Denied", { reason = INVITE_UNAVAILABLE })
		end
	end)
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
	self.InviteChanged:DisconnectAll()
end

return InputController
