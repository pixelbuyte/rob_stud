--!strict
-- HUD: the one TIDELIFT ScreenGui: objective pill, timer, Start button, crane buttons, spectator note,
-- debrief and toasts. Built in code from Theme only; every button routes through InputController:perform.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local MapSpec = require(Shared:WaitForChild("MapSpec"))
local RoundTypes = require(Shared:WaitForChild("RoundTypes"))
local Signal = require(Shared:WaitForChild("Signal"))
local Theme = require(Shared:WaitForChild("Theme"))

local ClientState = require(script.Parent.ClientState)
local InputController = require(script.Parent.InputController)

type Snapshot = RoundTypes.Snapshot
type Payload = { [string]: any }
type InputMode = "Keyboard" | "Gamepad" | "Touch"
type HintKeys = { target: string, primary: string, exit: string }

local LocalPlayer = Players.LocalPlayer

local TWEEN_INFO = TweenInfo.new(Theme.TweenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PRESS_INFO = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SLIDE_PIXELS = 8
local PRESSED_SCALE = 0.96
local TOAST_SECONDS = 2.5
local MAX_CREDIT_LINES = 8
local MIN_TAP = 44
local DOT = " \u{00B7} "

local TARGET_LABELS: { [string]: string } = {}
for _, target in MapSpec.Targets do
	TARGET_LABELS[target.id] = target.label
end

local RESULT_TITLES: { [string]: string } = {
	Rescued = "Rescue complete",
	OutOfTime = "Out of time",
	Cancelled = "Run cancelled",
}

local HINT_KEYS: { [string]: HintKeys } = {
	Keyboard = { target = "Q / E", primary = "F", exit = "Backspace" },
	Gamepad = { target = "L1 / R1", primary = "X", exit = "B" },
}

local GAMEPAD_INPUTS: { [Enum.UserInputType]: boolean } = {
	[Enum.UserInputType.Gamepad1] = true,
	[Enum.UserInputType.Gamepad2] = true,
	[Enum.UserInputType.Gamepad3] = true,
	[Enum.UserInputType.Gamepad4] = true,
	[Enum.UserInputType.Gamepad5] = true,
	[Enum.UserInputType.Gamepad6] = true,
	[Enum.UserInputType.Gamepad7] = true,
	[Enum.UserInputType.Gamepad8] = true,
}

local KEYBOARD_INPUTS: { [Enum.UserInputType]: boolean } = {
	[Enum.UserInputType.Keyboard] = true,
	[Enum.UserInputType.MouseButton1] = true,
	[Enum.UserInputType.MouseButton2] = true,
	[Enum.UserInputType.MouseButton3] = true,
	[Enum.UserInputType.MouseMovement] = true,
	[Enum.UserInputType.MouseWheel] = true,
}

-- A transparency property that fades with its panel, and the value it returns to when shown.
type FadeProp = { instance: Instance, prop: string, base: number }

-- A panel that fades and slides as one unit.
type Group = {
	root: GuiObject,
	basePosition: UDim2,
	props: { FadeProp },
	shown: boolean,
	hideThread: thread?,
}

-- A crane button: main label plus a small hint line (key name or state).
type HintedButton = {
	button: TextButton,
	text: TextLabel,
	hint: TextLabel,
}

type Ui = {
	gui: ScreenGui,
	objective: TextLabel,
	status: TextLabel,
	timerLabel: TextLabel,
	startButton: TextButton,
	spectatorLabel: TextLabel,
	target: HintedButton,
	primary: HintedButton,
	exit: HintedButton,
	debriefTitle: TextLabel,
	debriefStats: TextLabel,
	debriefCredits: TextLabel,
	runAgain: TextButton,
	debriefCountdown: TextLabel,
	toastLabel: TextLabel,
}

type Roots = {
	objective: GuiObject,
	timer: GuiObject,
	start: GuiObject,
	spectator: GuiObject,
	crane: GuiObject,
	debrief: GuiObject,
	toast: GuiObject,
}

type Groups = {
	objective: Group,
	timer: Group,
	start: Group,
	spectator: Group,
	crane: Group,
	debrief: Group,
	toast: Group,
}

type HUDFields = {
	_state: ClientState.ClientState,
	_input: InputController.InputController,
	_ui: Ui,
	_groups: Groups,
	_connections: { RBXScriptConnection },
	_signalConnections: { Signal.Connection },
	_inputMode: InputMode,
	_alive: boolean,
	_loopThread: thread?,
	_toastThread: thread?,
}

local HUD = {}
HUD.__index = HUD

export type HUD = typeof(setmetatable({} :: HUDFields, HUD))

-- Small helpers --------------------------------------------------------------------------------------

local function cancelThread(thread: thread?)
	if thread and coroutine.status(thread) == "suspended" then
		task.cancel(thread)
	end
end

local function setNumber(instance: Instance, prop: string, value: number)
	local target: any = instance
	target[prop] = value
end

local function tweenNumber(instance: Instance, prop: string, value: number)
	TweenService:Create(instance, TWEEN_INFO, { [prop] = value }):Play()
end

-- m:ss. Countdowns round up so 0:00 only shows when time is really out.
local function formatClock(seconds: number, roundUp: boolean): string
	local whole = math.max(0, if roundUp then math.ceil(seconds) else math.floor(seconds))
	return string.format("%d:%02d", whole // 60, whole % 60)
end

local function modeFor(inputType: Enum.UserInputType): InputMode?
	if inputType == Enum.UserInputType.Touch then
		return "Touch"
	elseif GAMEPAD_INPUTS[inputType] then
		return "Gamepad"
	elseif KEYBOARD_INPUTS[inputType] then
		return "Keyboard"
	end
	return nil
end

local function initialMode(): InputMode
	local mode = modeFor(UserInputService:GetLastInputType())
	if mode then
		return mode
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return "Keyboard"
end

-- Builders -------------------------------------------------------------------------------------------

local function addCorner(parent: GuiObject)
	local corner = Instance.new("UICorner")
	corner.CornerRadius = Theme.CornerRadius
	corner.Parent = parent
end

local function addStroke(parent: GuiObject)
	local stroke = Instance.new("UIStroke")
	stroke.Color = Theme.Surface
	stroke.Thickness = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
end

local function addSizeLimit(parent: GuiObject, minSize: Vector2, maxSize: Vector2)
	local constraint = Instance.new("UISizeConstraint")
	constraint.MinSize = minSize
	constraint.MaxSize = maxSize
	constraint.Parent = parent
end

local function addTextLimit(parent: GuiObject, minTextSize: number, maxTextSize: number)
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minTextSize
	constraint.MaxTextSize = maxTextSize
	constraint.Parent = parent
end

local function newPanel(name: string, parent: Instance): Frame
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = Theme.BaseDark
	frame.BackgroundTransparency = Theme.PanelTransparency
	frame.BorderSizePixel = 0
	addCorner(frame)
	addStroke(frame)
	frame.Parent = parent
	return frame
end

local function newLabel(
	name: string,
	parent: Instance,
	font: Enum.Font,
	color: Color3,
	minTextSize: number,
	maxTextSize: number
): TextLabel
	local label = Instance.new("TextLabel")
	label.Name = name
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Font = font
	label.TextColor3 = color
	label.TextScaled = true
	label.TextWrapped = true
	label.Text = ""
	addTextLimit(label, minTextSize, maxTextSize)
	label.Parent = parent
	return label
end

-- Centres a child inside its parent with a fixed pixel margin on each side.
local function inset(object: GuiObject, marginX: number, marginY: number)
	object.AnchorPoint = Vector2.new(0.5, 0.5)
	object.Position = UDim2.fromScale(0.5, 0.5)
	object.Size = UDim2.new(1, -2 * marginX, 1, -2 * marginY)
end

local function newButton(name: string, parent: Instance, fill: Color3, transparency: number): TextButton
	local button = Instance.new("TextButton")
	button.Name = name
	button.AutoButtonColor = false
	button.BackgroundColor3 = fill
	button.BackgroundTransparency = transparency
	button.BorderSizePixel = 0
	button.Font = Theme.FontHeading
	button.TextColor3 = Theme.BaseDark
	button.TextScaled = true
	button.TextWrapped = true
	button.Text = ""
	button.Selectable = true
	addCorner(button)
	addStroke(button)
	local scale = Instance.new("UIScale")
	scale.Parent = button
	button.Parent = parent
	return button
end

local function newHintedButton(name: string, parent: Instance, order: number): HintedButton
	local button = newButton(name, parent, Theme.BaseDark, Theme.PanelTransparency)
	button.LayoutOrder = order
	button.Size = UDim2.fromScale(1, 0.3)
	addSizeLimit(button, Vector2.new(0, MIN_TAP), Vector2.new(math.huge, math.huge))

	local text = newLabel("Label", button, Theme.FontHeading, Theme.Text, 14, 24)
	local hint = newLabel("Hint", button, Theme.FontBody, Theme.TextMuted, 11, 15)
	hint.AnchorPoint = Vector2.new(0.5, 1)
	hint.Position = UDim2.fromScale(0.5, 0.92)
	hint.Size = UDim2.new(1, -16, 0.3, 0)
	return { button = button, text = text, hint = hint }
end

-- Shows the hint line under the label, or lets the label fill the button when there is no hint.
local function layoutHint(refs: HintedButton, hintText: string?)
	local text = refs.text
	if hintText then
		refs.hint.Text = hintText
		refs.hint.Visible = true
		text.AnchorPoint = Vector2.new(0.5, 0)
		text.Position = UDim2.fromScale(0.5, 0.1)
		text.Size = UDim2.new(1, -16, 0.5, 0)
	else
		refs.hint.Visible = false
		text.AnchorPoint = Vector2.new(0.5, 0.5)
		text.Position = UDim2.fromScale(0.5, 0.5)
		text.Size = UDim2.new(1, -16, 0.66, 0)
	end
end

local function buildUi(): (Ui, Roots)
	local gui = Instance.new("ScreenGui")
	gui.Name = "TideliftHUD"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 10

	-- Objective pill, top centre. Hidden only while the debrief (which repeats its result) is up.
	local pillMin, pillMax = Vector2.new(260, 60), Vector2.new(600, 92)
	local pill = newPanel("Objective", gui)
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Position = UDim2.new(0.5, 0, 0, 8)
	pill.Size = UDim2.fromScale(0.46, 0.12)
	addSizeLimit(pill, pillMin, pillMax)
	local pillContent = Instance.new("Frame")
	pillContent.Name = "Content"
	pillContent.BackgroundTransparency = 1
	inset(pillContent, 12, 5)
	pillContent.Parent = pill
	local objective = newLabel("Title", pillContent, Theme.FontHeading, Theme.Text, 18, 34)
	objective.Size = UDim2.fromScale(1, 0.62)
	objective.Text = "Tidelift"
	local status = newLabel("Status", pillContent, Theme.FontBody, Theme.TextMuted, 12, 18)
	status.Position = UDim2.fromScale(0, 0.62)
	status.Size = UDim2.fromScale(1, 0.38)
	status.Text = "Connecting to the dock"

	-- Toast, a short line hanging under the pill. Its invisible anchor copies the pill's slot but is a
	-- top-level sibling drawn above the debrief, so toasts stay readable while the debrief is up.
	local toastAnchor = Instance.new("Frame")
	toastAnchor.Name = "ToastAnchor"
	toastAnchor.BackgroundTransparency = 1
	toastAnchor.AnchorPoint = pill.AnchorPoint
	toastAnchor.Position = pill.Position
	toastAnchor.Size = pill.Size
	toastAnchor.ZIndex = 2
	addSizeLimit(toastAnchor, pillMin, pillMax)
	toastAnchor.Parent = gui
	local toast = newPanel("Toast", toastAnchor)
	toast.AnchorPoint = Vector2.new(0.5, 0)
	toast.Position = UDim2.new(0.5, 0, 1, 8)
	toast.Size = UDim2.fromScale(1, 0.55)
	addSizeLimit(toast, Vector2.new(200, 32), Vector2.new(600, 48))
	local toastLabel = newLabel("Text", toast, Theme.FontBody, Theme.Text, 13, 20)
	inset(toastLabel, 10, 3)

	-- Timer, top right, Running only.
	local timer = newPanel("Timer", gui)
	timer.AnchorPoint = Vector2.new(1, 0)
	timer.Position = UDim2.new(1, -8, 0, 8)
	timer.Size = UDim2.fromScale(0.09, 0.08)
	addSizeLimit(timer, Vector2.new(76, MIN_TAP), Vector2.new(140, 64))
	local timerLabel = newLabel("Time", timer, Theme.FontHeading, Theme.Text, 18, 32)
	inset(timerLabel, 6, 4)
	timerLabel.Text = "0:00"

	-- Start button, bottom centre, Dock only. Clear of the thumbstick (left) and jump button (right).
	local startButton = newButton("StartButton", gui, Theme.CraneYellow, 0)
	startButton.AnchorPoint = Vector2.new(0.5, 1)
	startButton.Position = UDim2.new(0.5, 0, 1, -16)
	startButton.Size = UDim2.fromScale(0.22, 0.13)
	addSizeLimit(startButton, Vector2.new(160, 52), Vector2.new(340, 80))
	addTextLimit(startButton, 18, 30)
	startButton.Text = "Start rescue"

	-- Spectator note, same slot as Start (never shown together).
	local spectator = newPanel("SpectatorNote", gui)
	spectator.AnchorPoint = Vector2.new(0.5, 1)
	spectator.Position = UDim2.new(0.5, 0, 1, -16)
	spectator.Size = UDim2.fromScale(0.44, 0.09)
	addSizeLimit(spectator, Vector2.new(260, MIN_TAP), Vector2.new(600, 64))
	local spectatorLabel = newLabel("Text", spectator, Theme.FontBody, Theme.Text, 13, 20)
	inset(spectatorLabel, 12, 4)
	spectatorLabel.Text = "Rescue in progress. You will join the next run."

	-- Crane panel: right side, mid height, well above the native jump button.
	local crane = Instance.new("Frame")
	crane.Name = "CranePanel"
	crane.BackgroundTransparency = 1
	crane.AnchorPoint = Vector2.new(1, 0.5)
	crane.Position = UDim2.new(1, -12, 0.42, 0)
	crane.Size = UDim2.fromScale(0.22, 0.4)
	addSizeLimit(crane, Vector2.new(170, 156), Vector2.new(300, 240))
	crane.Parent = gui
	local craneList = Instance.new("UIListLayout")
	craneList.FillDirection = Enum.FillDirection.Vertical
	craneList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	craneList.VerticalAlignment = Enum.VerticalAlignment.Center
	craneList.SortOrder = Enum.SortOrder.LayoutOrder
	craneList.Padding = UDim.new(0.04, 0)
	craneList.Parent = crane
	local target = newHintedButton("TargetButton", crane, 1)
	local primary = newHintedButton("PrimaryButton", crane, 2)
	primary.button.BackgroundTransparency = 0
	local exit = newHintedButton("ExitButton", crane, 3)
	exit.text.Text = "Exit"
	layoutHint(target, nil)
	layoutHint(primary, nil)
	layoutHint(exit, nil)

	-- Debrief, centre, Debrief only.
	local debrief = newPanel("Debrief", gui)
	debrief.AnchorPoint = Vector2.new(0.5, 0.5)
	debrief.Position = UDim2.fromScale(0.5, 0.5)
	debrief.Size = UDim2.fromScale(0.46, 0.64)
	addSizeLimit(debrief, Vector2.new(300, 270), Vector2.new(560, 460))
	local debriefContent = Instance.new("Frame")
	debriefContent.Name = "Content"
	debriefContent.BackgroundTransparency = 1
	inset(debriefContent, 16, 14)
	debriefContent.Parent = debrief
	local debriefList = Instance.new("UIListLayout")
	debriefList.FillDirection = Enum.FillDirection.Vertical
	debriefList.HorizontalAlignment = Enum.HorizontalAlignment.Center
	debriefList.SortOrder = Enum.SortOrder.LayoutOrder
	debriefList.Padding = UDim.new(0.02, 0)
	debriefList.Parent = debriefContent
	-- Heights sum to 1 with the padding. Credits get the most room: 8 lines at 12 px fit a 270 px panel.
	local debriefTitle = newLabel("Title", debriefContent, Theme.FontHeading, Theme.Text, 22, 38)
	debriefTitle.LayoutOrder = 1
	debriefTitle.Size = UDim2.fromScale(1, 0.12)
	local debriefStats = newLabel("Stats", debriefContent, Theme.FontBody, Theme.Text, 13, 20)
	debriefStats.LayoutOrder = 2
	debriefStats.Size = UDim2.fromScale(1, 0.09)
	local debriefCredits = newLabel("Credits", debriefContent, Theme.FontBody, Theme.TextMuted, 12, 18)
	debriefCredits.LayoutOrder = 3
	debriefCredits.Size = UDim2.fromScale(1, 0.43)
	debriefCredits.TextYAlignment = Enum.TextYAlignment.Top
	local runAgain = newButton("RunAgainButton", debriefContent, Theme.CraneYellow, 0)
	runAgain.LayoutOrder = 4
	runAgain.Size = UDim2.fromScale(1, 0.2)
	addSizeLimit(runAgain, Vector2.new(0, 48), Vector2.new(math.huge, math.huge))
	addTextLimit(runAgain, 18, 30)
	runAgain.Text = "Run again"
	local debriefCountdown = newLabel("Countdown", debriefContent, Theme.FontBody, Theme.TextMuted, 12, 16)
	debriefCountdown.LayoutOrder = 5
	debriefCountdown.Size = UDim2.fromScale(1, 0.08)

	local ui: Ui = {
		gui = gui,
		objective = objective,
		status = status,
		timerLabel = timerLabel,
		startButton = startButton,
		spectatorLabel = spectatorLabel,
		target = target,
		primary = primary,
		exit = exit,
		debriefTitle = debriefTitle,
		debriefStats = debriefStats,
		debriefCredits = debriefCredits,
		runAgain = runAgain,
		debriefCountdown = debriefCountdown,
		toastLabel = toastLabel,
	}
	local roots: Roots = {
		objective = pill,
		timer = timer,
		start = startButton,
		spectator = spectator,
		crane = crane,
		debrief = debrief,
		toast = toast,
	}
	return ui, roots
end

-- Collects every fading property under `root`, then parks the group hidden.
local function newGroup(root: GuiObject): Group
	local props: { FadeProp } = {}
	local function consider(instance: Instance)
		if instance:IsA("GuiObject") and instance.BackgroundTransparency < 1 then
			table.insert(props, {
				instance = instance,
				prop = "BackgroundTransparency",
				base = instance.BackgroundTransparency,
			})
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") then
			local text = instance :: TextLabel | TextButton
			table.insert(props, { instance = instance, prop = "TextTransparency", base = text.TextTransparency })
		elseif instance:IsA("UIStroke") then
			table.insert(props, { instance = instance, prop = "Transparency", base = instance.Transparency })
		end
	end
	consider(root)
	for _, descendant in root:GetDescendants() do
		consider(descendant)
	end

	local group: Group = {
		root = root,
		basePosition = root.Position,
		props = props,
		shown = false,
		hideThread = nil,
	}
	root.Visible = false
	root.Position = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS)
	for _, entry in props do
		setNumber(entry.instance, entry.prop, 1)
	end
	return group
end

-- Text builders --------------------------------------------------------------------------------------

local function podStatus(snapshot: Snapshot): string?
	local pods = snapshot.pods
	local total = #pods
	if total == 0 then
		return nil
	end
	if total > 1 then
		local delivered = 0
		for _, pod in pods do
			if pod.state == "Delivered" then
				delivered += 1
			end
		end
		return string.format("Pods delivered %d/%d", delivered, total)
	end
	local pod = pods[1]
	if pod.state == "Hooked" then
		return "Pod on the hook"
	elseif pod.state == "Delivered" then
		return "Pod delivered"
	end
	local label = TARGET_LABELS[pod.targetId]
	return if label then "Pod on " .. string.lower(label) else "Pod waiting"
end

local function craneStatus(snapshot: Snapshot): string
	local crane = snapshot.crane
	local operatorUserId = crane.operatorUserId
	if operatorUserId == nil then
		return if snapshot.phase == "Running" then "Crane: free - use the console" else "Crane: free"
	end
	if operatorUserId == LocalPlayer.UserId then
		return "Crane: you"
	end
	return "Crane: " .. (crane.operatorName or "teammate")
end

local function statusLine(snapshot: Snapshot): string
	local phase = snapshot.phase
	if phase == "Dock" then
		local crew = #Players:GetPlayers()
		return craneStatus(snapshot) .. DOT .. string.format("Crew of %d", crew)
	end
	local pods = podStatus(snapshot)
	if phase == "Running" then
		return if pods then craneStatus(snapshot) .. DOT .. pods else craneStatus(snapshot)
	end
	return pods or "Run over"
end

local function pingName(payload: Payload): string
	local name = payload.name or payload.playerName
	if typeof(name) == "string" and name ~= "" then
		return name
	end
	local userId = payload.userId
	if typeof(userId) == "number" then
		if userId == LocalPlayer.UserId then
			return "You"
		end
		local player = Players:GetPlayerByUserId(userId)
		if player then
			return player.DisplayName
		end
	end
	return "A teammate"
end

-- Toast text for a cue, or nil when the cue has no toast.
local function cueText(name: RoundTypes.CueName, payload: Payload?): string?
	local reason = if payload then payload.reason else nil
	local hasReason = typeof(reason) == "string" and reason ~= ""
	if name == "Denied" then
		return if hasReason then reason else "Not right now"
	elseif name == "Claimed" then
		return "You have the crane"
	elseif name == "Released" then
		return if hasReason then reason else "Crane released"
	elseif name == "Ping" then
		if not payload then
			return "A teammate marked a target"
		end
		local targetId = payload.targetId
		local label = if typeof(targetId) == "string" then TARGET_LABELS[targetId] else nil
		local where = if label then "the " .. string.lower(label) else "a target"
		return string.format("%s marked %s", pingName(payload), where)
	elseif name == "TimeWarning" then
		local secondsLeft = if payload then payload.secondsLeft else nil
		if typeof(secondsLeft) == "number" and secondsLeft > 0 then
			return string.format("%d seconds left", math.floor(secondsLeft))
		end
		return "1 minute left"
	end
	return nil
end

-- HUD ------------------------------------------------------------------------------------------------

function HUD.new(state: ClientState.ClientState, input: InputController.InputController): HUD
	local ui, roots = buildUi()
	local groups: Groups = {
		objective = newGroup(roots.objective),
		timer = newGroup(roots.timer),
		start = newGroup(roots.start),
		spectator = newGroup(roots.spectator),
		crane = newGroup(roots.crane),
		debrief = newGroup(roots.debrief),
		toast = newGroup(roots.toast),
	}

	local self = setmetatable(
		{
			_state = state,
			_input = input,
			_ui = ui,
			_groups = groups,
			_connections = {},
			_signalConnections = {},
			_inputMode = initialMode(),
			_alive = true,
			_loopThread = nil,
			_toastThread = nil,
		} :: HUDFields,
		HUD
	)

	self:_wireButton(ui.startButton, function()
		input:perform("Start")
	end)
	self:_wireButton(ui.runAgain, function()
		input:perform("RunAgain")
	end)
	self:_wireButton(ui.target.button, function()
		input:perform("CycleNext")
	end)
	self:_wireButton(ui.primary.button, function()
		input:perform("Primary")
	end)
	self:_wireButton(ui.exit.button, function()
		input:perform("Exit")
	end)

	table.insert(
		self._signalConnections,
		state.Changed:Connect(function()
			self:_render()
		end)
	)
	table.insert(
		self._signalConnections,
		state.Cue:Connect(function(name: RoundTypes.CueName, payload: Payload?)
			local text = cueText(name, payload)
			if text then
				self:_toast(text)
			end
		end)
	)
	table.insert(
		self._signalConnections,
		input.SelectionChanged:Connect(function()
			self:_renderCrane()
		end)
	)
	table.insert(
		self._connections,
		UserInputService.LastInputTypeChanged:Connect(function(inputType: Enum.UserInputType)
			self:_onInputType(inputType)
		end)
	)
	-- Crew size in the Dock status line.
	table.insert(
		self._connections,
		Players.PlayerAdded:Connect(function()
			self:_render()
		end)
	)
	table.insert(
		self._connections,
		Players.PlayerRemoving:Connect(function()
			task.defer(function()
				if self._alive then
					self:_render()
				end
			end)
		end)
	)

	local playerGui = LocalPlayer:WaitForChild("PlayerGui")
	local old = playerGui:FindFirstChild(ui.gui.Name)
	if old then
		old:Destroy()
	end
	ui.gui.Parent = playerGui

	self:_render()

	-- The one timer loop: wakes when the shown second changes (at most once per second).
	self._loopThread = task.spawn(function()
		while self._alive do
			task.wait(self:_tick())
		end
	end)
	return self
end

function HUD._wireButton(self: HUD, button: TextButton, onActivate: () -> ())
	table.insert(
		self._connections,
		button.Activated:Connect(function()
			if self._alive then
				onActivate()
			end
		end)
	)
	local found = button:FindFirstChildOfClass("UIScale")
	if not found or not found:IsA("UIScale") then
		return
	end
	local scale = found :: UIScale
	local function press(value: number)
		TweenService:Create(scale, PRESS_INFO, { Scale = value }):Play()
	end
	table.insert(
		self._connections,
		button.MouseButton1Down:Connect(function()
			press(PRESSED_SCALE)
		end)
	)
	table.insert(
		self._connections,
		button.MouseButton1Up:Connect(function()
			press(1)
		end)
	)
	table.insert(
		self._connections,
		button.MouseLeave:Connect(function()
			press(1)
		end)
	)
end

-- Fade plus a short slide. Calling with the current state does nothing, so render can call it freely.
function HUD._setShown(self: HUD, group: Group, shown: boolean)
	if group.shown == shown then
		return
	end
	group.shown = shown
	cancelThread(group.hideThread)
	group.hideThread = nil
	local root = group.root
	if shown then
		root.Visible = true
		TweenService:Create(root, TWEEN_INFO, { Position = group.basePosition }):Play()
		for _, entry in group.props do
			tweenNumber(entry.instance, entry.prop, entry.base)
		end
	else
		local hiddenPosition = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS)
		TweenService:Create(root, TWEEN_INFO, { Position = hiddenPosition }):Play()
		for _, entry in group.props do
			tweenNumber(entry.instance, entry.prop, 1)
		end
		group.hideThread = task.delay(TWEEN_INFO.Time, function()
			group.hideThread = nil
			if self._alive and not group.shown then
				root.Visible = false
			end
		end)
	end
end

function HUD._toast(self: HUD, text: string)
	if not self._alive then
		return
	end
	local group = self._groups.toast
	self._ui.toastLabel.Text = text
	if group.shown then
		-- Already up: nudge it so a repeated message still reads as new.
		group.root.Position = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS / 2)
		TweenService:Create(group.root, TWEEN_INFO, { Position = group.basePosition }):Play()
	else
		self:_setShown(group, true)
	end
	cancelThread(self._toastThread)
	self._toastThread = task.delay(TOAST_SECONDS, function()
		self._toastThread = nil
		if self._alive then
			self:_setShown(group, false)
		end
	end)
end

function HUD._onInputType(self: HUD, inputType: Enum.UserInputType)
	local mode = modeFor(inputType)
	if mode == nil or mode == self._inputMode then
		return
	end
	self._inputMode = mode
	self:_renderCrane()
	if mode == "Gamepad" and self._groups.debrief.shown and GuiService.SelectedObject == nil then
		GuiService.SelectedObject = self._ui.runAgain
	end
end

function HUD._clearSelection(self: HUD)
	local selected = GuiService.SelectedObject
	if selected and selected:IsDescendantOf(self._ui.gui) then
		GuiService.SelectedObject = nil
	end
end

-- Rendering ------------------------------------------------------------------------------------------

function HUD._render(self: HUD)
	if not self._alive then
		return
	end
	local ui = self._ui
	local groups = self._groups
	local snapshot = self._state.snapshot
	if not snapshot then
		ui.objective.Text = "Tidelift"
		ui.status.Text = "Connecting to the dock"
		self:_setShown(groups.objective, true)
		return
	end

	local phase = snapshot.phase
	local operating = phase == "Running" and self._state:isOperator()
	local participant = self._state:isParticipant()

	ui.objective.Text = snapshot.objective
	ui.status.Text = statusLine(snapshot)

	self:_setShown(groups.timer, phase == "Running")
	self:_setShown(groups.start, phase == "Dock")
	self:_setShown(groups.spectator, phase == "Running" and not participant)

	self:_renderCrane()
	self:_setShown(groups.crane, operating)

	local showDebrief = phase == "Debrief" and snapshot.debrief ~= nil
	local debriefWasShown = groups.debrief.shown
	self:_renderDebrief(snapshot)
	self:_setShown(groups.debrief, showDebrief)
	-- On short screens the centred debrief overlaps the pill; the debrief title already says the result.
	self:_setShown(groups.objective, not showDebrief)
	if showDebrief and not debriefWasShown and self._inputMode == "Gamepad" then
		GuiService.SelectedObject = ui.runAgain
	elseif not showDebrief and debriefWasShown then
		self:_clearSelection()
	end

	self:_tick()
end

function HUD._renderCrane(self: HUD)
	if not self._alive then
		return
	end
	local ui = self._ui
	local snapshot = self._state.snapshot
	local crane = if snapshot then snapshot.crane else nil
	local selected = self._input:getSelectedTarget()
	local label = if selected then TARGET_LABELS[selected] else nil

	local loaded = crane ~= nil and crane.loaded
	local busy = crane ~= nil and crane.busy
	local valid = crane ~= nil and selected ~= nil and table.find(crane.validTargets, selected) ~= nil
	local canAct = valid and not busy

	ui.target.text.Text = "Target: " .. (label or "none")
	ui.primary.text.Text = if loaded then "Drop" else "Hook"
	-- Enabled reads as a bright filled button, dimmed as a dark one: the state survives without colour.
	ui.primary.button.BackgroundColor3 = if canAct then Theme.CraneYellow else Theme.BaseDark
	ui.primary.text.TextColor3 = if canAct then Theme.BaseDark else Theme.TextMuted
	ui.primary.hint.TextColor3 = if canAct then Theme.BaseDark else Theme.TextMuted

	local keys: HintKeys? = HINT_KEYS[self._inputMode]
	layoutHint(ui.target, if keys then keys.target else nil)
	local primaryHint: string? = nil
	if busy then
		primaryHint = "Crane moving"
	elseif not valid then
		primaryHint = "No target"
	elseif keys then
		primaryHint = keys.primary
	end
	layoutHint(ui.primary, primaryHint)
	layoutHint(ui.exit, if keys then keys.exit else nil)
end

function HUD._renderDebrief(self: HUD, snapshot: Snapshot)
	local debrief = snapshot.debrief
	if not debrief then
		return
	end
	local ui = self._ui
	ui.debriefTitle.Text = RESULT_TITLES[debrief.result] or "Run over"
	ui.debriefStats.Text = string.format(
		"Pods delivered %d/%d%sTime %s",
		math.floor(debrief.delivered),
		math.floor(debrief.total),
		DOT,
		formatClock(debrief.durationSeconds, false)
	)
	local lines: { string } = {}
	local credits = debrief.credits
	for index, credit in credits do
		if index > MAX_CREDIT_LINES then
			table.insert(lines, string.format("and %d more", #credits - MAX_CREDIT_LINES))
			break
		end
		table.insert(lines, credit.name .. " - " .. credit.text)
	end
	ui.debriefCredits.Text = if #lines > 0 then table.concat(lines, "\n") else "No credits this run"
end

-- Updates the clock texts. Returns how long to sleep until the shown second next changes.
function HUD._tick(self: HUD): number
	if not self._alive then
		return 1
	end
	local snapshot = self._state.snapshot
	if not snapshot then
		return 1
	end
	local ui = self._ui
	local untilChange = 1
	if snapshot.phase == "Running" then
		local left = self._state:timeLeft()
		if left ~= nil then
			local shown = math.ceil(left)
			ui.timerLabel.Text = formatClock(left, true)
			if shown < 10 then
				ui.timerLabel.TextColor3 = Theme.SignalBad
			elseif shown < 60 then
				ui.timerLabel.TextColor3 = Theme.SignalWarn
			else
				ui.timerLabel.TextColor3 = Theme.Text
			end
			if left > 0 then
				untilChange = left - math.floor(left)
			end
		end
	elseif snapshot.phase == "Debrief" then
		local endsAt = snapshot.debriefEndsAt
		if endsAt ~= nil then
			local left = math.max(0, endsAt - Workspace:GetServerTimeNow())
			ui.debriefCountdown.Text = string.format("Back to dock in %ds", math.ceil(left))
			if left > 0 then
				untilChange = left - math.floor(left)
			end
		else
			ui.debriefCountdown.Text = ""
		end
	end
	return math.clamp(untilChange + 0.02, 0.05, 1)
end

-- Tests or teardown only: stops the loop, drops every connection and removes the ScreenGui.
function HUD.destroy(self: HUD)
	if not self._alive then
		return
	end
	self._alive = false
	cancelThread(self._loopThread)
	self._loopThread = nil
	cancelThread(self._toastThread)
	self._toastThread = nil
	local groups = self._groups
	local all =
		{ groups.objective, groups.timer, groups.start, groups.spectator, groups.crane, groups.debrief, groups.toast }
	for _, group in all do
		cancelThread(group.hideThread)
		group.hideThread = nil
	end
	for _, connection in self._connections do
		connection:Disconnect()
	end
	table.clear(self._connections)
	for _, connection in self._signalConnections do
		connection:Disconnect()
	end
	table.clear(self._signalConnections)
	self:_clearSelection()
	self._ui.gui:Destroy()
end

return HUD
