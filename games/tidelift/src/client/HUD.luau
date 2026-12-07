--!strict
-- HUD: the one TIDELIFT ScreenGui: objective pill, rescue and tide rows, timer, Start button, crane buttons,
-- spectator note, debrief (with the bolts line and its count-up), toasts, and the Milestone 3 progress cluster
-- (bolts, Locker, Invite friends, save banner) and Locker panel. Built in code from Theme only; every button
-- routes through InputController (perform, equipPaint).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage:WaitForChild("TideliftShared")
local GameConfig = require(Shared:WaitForChild("GameConfig"))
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
local TOAST_MIN_SECONDS = 1.2 -- a queued toast waits until the one on screen has been up this long
local TOAST_QUEUE_MAX = 3
local MAX_CREDIT_LINES = 8
local MIN_TAP = 44
local DOT = " \u{00B7} "

-- Top-centre column (pill, then the rescue and tide rows, then toasts). The pill's width scale keeps the
-- column clear of the crane panel on an iPhone SE in landscape (667 px wide).
local PILL_WIDTH_SCALE = 0.44
local TOP_MARGIN = 8
local ROW_GAP = 6 -- between the pill, the run rows and the toast
local RESCUE_ROW_HEIGHT = 24
local TIDE_ROW_HEIGHT = 28
local RUN_ROWS_GAP = 4
local RUN_HEIGHT = RESCUE_ROW_HEIGHT + RUN_ROWS_GAP + TIDE_ROW_HEIGHT
local BADGE_SIZE = 20
local WARNING_STROKE = 2 -- tide row border while a warning is up (1 px otherwise)

-- Debrief slot, shared by the Locker panel. Min height 300 fits the earnings line, eight credit lines at 12 px
-- and the four 44 px Locker rows; an iPhone SE in landscape still has about 317 px below the top bar.
local DEBRIEF_SIZE = UDim2.fromScale(0.46, 0.64)
local DEBRIEF_MIN = Vector2.new(300, 300)
local DEBRIEF_MAX = Vector2.new(560, 460)

-- Progress cluster, top left, Dock and Debrief only (Milestone 3). The width scale keeps it left of the
-- objective pill (0.28 of the width) and the debrief (300 px centred) on an iPhone SE in landscape (667 px).
local CLUSTER_MARGIN = 8
local CLUSTER_WIDTH_SCALE = 0.24
local CLUSTER_MIN_WIDTH = 150
local CLUSTER_MAX_WIDTH = 240
local CLUSTER_GAP = 6
local BOLTS_HEIGHT = 36
local BANNER_HEIGHT = 46 -- two lines of the longest banner at the minimum text size
local CLUSTER_HEIGHT = BOLTS_HEIGHT + 2 * (CLUSTER_GAP + MIN_TAP) + CLUSTER_GAP + BANNER_HEIGHT

-- Locker panel rows (44 px touch targets) and parts.
local LOCKER_NOTE_HEIGHT = 16
local LOCKER_FOOTER_HEIGHT = 16
local LOCKER_BAR_HEIGHT = 6
local LOCKER_GAP = 4
local LOCKER_ROW_GAP = 2
local SWATCH_SIZE = 26
local LOCKER_BUTTON_WIDTH = 96 -- Equip and Close

-- Debrief earnings count-up (GAME.md "Client expectations (Milestone 3)"): text only, Quad Out on the number.
local COUNT_UP_SECONDS = 0.8
local COUNT_UP_STALE_SECONDS = 1 -- a debrief older than this when it arrives shows the final numbers at once
local MAX_SHOWN_COUNT = 999999999 -- clamp for display only

local TARGET_LABELS: { [string]: string } = {}
for _, target in MapSpec.Targets do
	TARGET_LABELS[target.id] = target.label
end

-- Crane paints (GameConfig.Paints): label and Theme swatch colour per id.
local PAINT_LABELS: { [string]: string } = {}
local PAINT_COLORS: { [string]: Color3 } = {}
for _, paint in GameConfig.Paints do
	PAINT_LABELS[paint.id] = paint.label
	local color: any = (Theme :: any)[paint.themeKey]
	PAINT_COLORS[paint.id] = if typeof(color) == "Color3" then color else Theme.CraneYellow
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

-- A panel that fades (and, unless a list layout places it, slides) as one unit.
type Group = {
	root: GuiObject,
	basePosition: UDim2,
	props: { FadeProp },
	shown: boolean,
	hideThread: thread?,
	slides: boolean, -- false for items inside a UIListLayout, which owns their Position
}

-- The tide row: a panel whose border thickens and whose hazard badge shows during a warning.
type TideRow = {
	panel: Frame,
	stroke: UIStroke,
	badge: Frame,
	text: TextLabel,
}

-- A crane button: main label plus a small hint line (key name or state).
type HintedButton = {
	button: TextButton,
	text: TextLabel,
	hint: TextLabel,
}

-- One Locker row: swatch, label, then either a status text or the Equip button.
type LockerRow = {
	paintId: string,
	unlockAt: number,
	label: TextLabel,
	status: TextLabel,
	equip: TextButton,
	stroke: UIStroke, -- 1 px Accent outline on the equipped row (the word "Equipped" carries the meaning)
}

type LockerUi = {
	closeButton: TextButton,
	rows: { LockerRow },
	footer: TextLabel,
	barFill: Frame,
}

type Ui = {
	gui: ScreenGui,
	objective: TextLabel,
	status: TextLabel,
	rescueLabel: TextLabel,
	tide: TideRow,
	timerLabel: TextLabel,
	startButton: TextButton,
	spectatorLabel: TextLabel,
	target: HintedButton,
	primary: HintedButton,
	exit: HintedButton,
	debriefTitle: TextLabel,
	debriefStats: TextLabel,
	debriefEarnings: TextLabel,
	debriefCredits: TextLabel,
	runAgain: TextButton,
	debriefCountdown: TextLabel,
	toastLabel: TextLabel,
	boltsLabel: TextLabel,
	lockerButton: TextButton,
	inviteButton: TextButton,
	bannerLabel: TextLabel,
	bannerStroke: UIStroke,
	locker: LockerUi,
}

type Roots = {
	objective: GuiObject,
	run: GuiObject,
	timer: GuiObject,
	start: GuiObject,
	spectator: GuiObject,
	crane: GuiObject,
	debrief: GuiObject,
	toast: GuiObject,
	bolts: GuiObject,
	lockerButton: GuiObject,
	invite: GuiObject,
	banner: GuiObject,
	locker: GuiObject,
}

type Groups = {
	objective: Group,
	run: Group,
	timer: Group,
	start: Group,
	spectator: Group,
	crane: Group,
	debrief: Group,
	toast: Group,
	bolts: Group,
	lockerButton: Group,
	invite: Group,
	banner: Group,
	locker: Group,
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
	_toastQueue: { string },
	_toastText: string?, -- the toast on screen, nil while hidden
	_toastShownAt: number, -- os.clock() when it appeared
	_warningShown: boolean,
	_lockerOpen: boolean, -- the player opened the Locker (it still shows only in Dock and Debrief)
	_earningsKey: string?, -- the debrief whose earnings line has started; the count-up runs once per debrief
	_countUp: RBXScriptConnection?, -- per-frame count-up while it runs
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

-- A replicated count as a whole number for display (NaN and negatives read 0).
local function count(value: number?): number
	if typeof(value) ~= "number" or value ~= value then
		return 0
	end
	return math.clamp(math.floor(value), 0, MAX_SHOWN_COUNT)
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
		return mode :: InputMode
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

local function addStroke(parent: GuiObject): UIStroke
	local stroke = Instance.new("UIStroke")
	stroke.Color = Theme.Surface
	stroke.Thickness = 1
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Parent = parent
	return stroke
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

local function newPanel(name: string, parent: Instance): (Frame, UIStroke)
	local frame = Instance.new("Frame")
	frame.Name = name
	frame.BackgroundColor3 = Theme.BaseDark
	frame.BackgroundTransparency = Theme.PanelTransparency
	frame.BorderSizePixel = 0
	addCorner(frame)
	local stroke = addStroke(frame)
	frame.Parent = parent
	return frame, stroke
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

-- Makes room for the hazard badge at the left of the tide row while a warning is up.
local function layoutTideRow(row: TideRow, warning: boolean)
	local left = if warning then 6 + BADGE_SIZE + 6 else 10
	row.badge.Visible = warning
	row.text.AnchorPoint = Vector2.new(0, 0.5)
	row.text.Position = UDim2.new(0, left, 0.5, 0)
	row.text.Size = UDim2.new(1, -(left + 10), 1, -4)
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
	pill.Position = UDim2.new(0.5, 0, 0, TOP_MARGIN)
	pill.Size = UDim2.fromScale(PILL_WIDTH_SCALE, 0.12)
	addSizeLimit(pill, pillMin, pillMax)
	local pillContent = Instance.new("Frame")
	pillContent.Name = "Content"
	pillContent.BackgroundTransparency = 1
	inset(pillContent, 12, 5)
	pillContent.Parent = pill
	-- Min 14 so the longest objective ("Two saved: pull the ferry lever or go for the third") wraps to two
	-- lines inside the phone-size pill instead of spilling over the status line.
	local objective = newLabel("Title", pillContent, Theme.FontHeading, Theme.Text, 14, 34)
	objective.Size = UDim2.fromScale(1, 0.62)
	objective.Text = "Tidelift"
	local status = newLabel("Status", pillContent, Theme.FontBody, Theme.TextMuted, 12, 18)
	status.Position = UDim2.fromScale(0, 0.62)
	status.Size = UDim2.fromScale(1, 0.38)
	status.Text = "Connecting to the dock"

	-- Rescue and tide rows, Running only, hanging under the pill. An invisible anchor copies the pill's
	-- slot so the rows match its width at every screen size.
	local runAnchor = Instance.new("Frame")
	runAnchor.Name = "RunAnchor"
	runAnchor.BackgroundTransparency = 1
	runAnchor.AnchorPoint = pill.AnchorPoint
	runAnchor.Position = pill.Position
	runAnchor.Size = pill.Size
	addSizeLimit(runAnchor, pillMin, pillMax)
	runAnchor.Parent = gui
	local run = Instance.new("Frame")
	run.Name = "RunRows"
	run.BackgroundTransparency = 1
	run.AnchorPoint = Vector2.new(0.5, 0)
	run.Position = UDim2.new(0.5, 0, 1, ROW_GAP)
	run.Size = UDim2.new(1, 0, 0, RUN_HEIGHT)
	run.Parent = runAnchor
	local rescuePanel = newPanel("Rescue", run)
	rescuePanel.Size = UDim2.new(1, 0, 0, RESCUE_ROW_HEIGHT)
	local rescueLabel = newLabel("Text", rescuePanel, Theme.FontBody, Theme.Text, 12, 18)
	inset(rescueLabel, 10, 2)
	local tidePanel, tideStroke = newPanel("Tide", run)
	tidePanel.Position = UDim2.new(0, 0, 0, RESCUE_ROW_HEIGHT + RUN_ROWS_GAP)
	tidePanel.Size = UDim2.new(1, 0, 0, TIDE_ROW_HEIGHT)
	-- Hazard badge: a filled square holding "!". Shape and text read without colour; SignalWarn is extra.
	local badge = Instance.new("Frame")
	badge.Name = "HazardBadge"
	badge.AnchorPoint = Vector2.new(0, 0.5)
	badge.Position = UDim2.new(0, 6, 0.5, 0)
	badge.Size = UDim2.fromOffset(BADGE_SIZE, BADGE_SIZE)
	badge.BackgroundColor3 = Theme.SignalWarn
	badge.BackgroundTransparency = 0
	badge.BorderSizePixel = 0
	badge.Parent = tidePanel
	local badgeMark = newLabel("Mark", badge, Theme.FontHeading, Theme.BaseDark, 12, 18)
	badgeMark.Text = "!"
	inset(badgeMark, 1, 1)
	local tideText = newLabel("Text", tidePanel, Theme.FontBody, Theme.Text, 12, 18)
	local tideRow: TideRow = { panel = tidePanel, stroke = tideStroke, badge = badge, text = tideText }
	layoutTideRow(tideRow, false)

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
	toast.Position = UDim2.new(0.5, 0, 1, ROW_GAP)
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
	debrief.Size = DEBRIEF_SIZE
	addSizeLimit(debrief, DEBRIEF_MIN, DEBRIEF_MAX)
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
	-- Heights plus the five gaps sum to 0.98. Credits get the most room: 8 lines at 12 px fit the 300 px minimum.
	-- The earnings line (Milestone 3) sits between the stats and the credits; spectators have none.
	local debriefTitle = newLabel("Title", debriefContent, Theme.FontHeading, Theme.Text, 22, 38)
	debriefTitle.LayoutOrder = 1
	debriefTitle.Size = UDim2.fromScale(1, 0.11)
	local debriefStats = newLabel("Stats", debriefContent, Theme.FontBody, Theme.Text, 13, 20)
	debriefStats.LayoutOrder = 2
	debriefStats.Size = UDim2.fromScale(1, 0.08)
	local debriefEarnings = newLabel("Earnings", debriefContent, Theme.FontHeading, Theme.Text, 13, 22)
	debriefEarnings.LayoutOrder = 3
	debriefEarnings.Size = UDim2.fromScale(1, 0.08)
	debriefEarnings.Visible = false
	local debriefCredits = newLabel("Credits", debriefContent, Theme.FontBody, Theme.TextMuted, 12, 18)
	debriefCredits.LayoutOrder = 4
	debriefCredits.Size = UDim2.fromScale(1, 0.36)
	debriefCredits.TextYAlignment = Enum.TextYAlignment.Top
	local runAgain = newButton("RunAgainButton", debriefContent, Theme.CraneYellow, 0)
	runAgain.LayoutOrder = 5
	runAgain.Size = UDim2.fromScale(1, 0.18)
	addSizeLimit(runAgain, Vector2.new(0, 48), Vector2.new(math.huge, math.huge))
	addTextLimit(runAgain, 18, 30)
	runAgain.Text = "Run again"
	local debriefCountdown = newLabel("Countdown", debriefContent, Theme.FontBody, Theme.TextMuted, 12, 16)
	debriefCountdown.LayoutOrder = 6
	debriefCountdown.Size = UDim2.fromScale(1, 0.07)

	-- Progress cluster, top left below the top bar inset, Dock and Debrief only. A list so the Invite button
	-- and the banner leave no gap while hidden. Each item fades on its own (no slide: the list places them).
	local cluster = Instance.new("Frame")
	cluster.Name = "Progress"
	cluster.BackgroundTransparency = 1
	cluster.Position = UDim2.fromOffset(CLUSTER_MARGIN, CLUSTER_MARGIN)
	cluster.Size = UDim2.new(CLUSTER_WIDTH_SCALE, 0, 0, CLUSTER_HEIGHT)
	addSizeLimit(
		cluster,
		Vector2.new(CLUSTER_MIN_WIDTH, CLUSTER_HEIGHT),
		Vector2.new(CLUSTER_MAX_WIDTH, CLUSTER_HEIGHT)
	)
	cluster.Parent = gui
	local clusterList = Instance.new("UIListLayout")
	clusterList.FillDirection = Enum.FillDirection.Vertical
	clusterList.HorizontalAlignment = Enum.HorizontalAlignment.Left
	clusterList.SortOrder = Enum.SortOrder.LayoutOrder
	clusterList.Padding = UDim.new(0, CLUSTER_GAP)
	clusterList.Parent = cluster
	local boltsPanel = newPanel("Bolts", cluster)
	boltsPanel.LayoutOrder = 1
	boltsPanel.Size = UDim2.new(1, 0, 0, BOLTS_HEIGHT)
	local boltsLabel = newLabel("Text", boltsPanel, Theme.FontHeading, Theme.Text, 14, 22)
	inset(boltsLabel, 10, 4)
	boltsLabel.TextXAlignment = Enum.TextXAlignment.Left
	boltsLabel.Text = "Loading bolts"
	local lockerButton = newButton("LockerButton", cluster, Theme.BaseDark, Theme.PanelTransparency)
	lockerButton.LayoutOrder = 2
	lockerButton.Size = UDim2.new(1, 0, 0, MIN_TAP)
	lockerButton.TextColor3 = Theme.Text
	addTextLimit(lockerButton, 14, 20)
	lockerButton.Text = "Locker"
	local inviteButton = newButton("InviteButton", cluster, Theme.BaseDark, Theme.PanelTransparency)
	inviteButton.LayoutOrder = 3
	inviteButton.Size = UDim2.new(1, 0, 0, MIN_TAP)
	inviteButton.TextColor3 = Theme.Text
	addTextLimit(inviteButton, 14, 20)
	inviteButton.Text = "Invite friends"
	-- Save banner: the words carry the state; the border colour only repeats it.
	local banner, bannerStroke = newPanel("SaveBanner", cluster)
	banner.LayoutOrder = 4
	banner.Size = UDim2.new(1, 0, 0, BANNER_HEIGHT)
	local bannerLabel = newLabel("Text", banner, Theme.FontBody, Theme.Text, 12, 16)
	inset(bannerLabel, 10, 4)
	bannerLabel.TextXAlignment = Enum.TextXAlignment.Left

	-- Locker panel, the debrief's slot (the debrief hides while it is open). Header: title and Close; then the
	-- note, one row per paint, the footer and a plain progress bar.
	local locker = newPanel("Locker", gui)
	locker.AnchorPoint = Vector2.new(0.5, 0.5)
	locker.Position = UDim2.fromScale(0.5, 0.5)
	locker.Size = DEBRIEF_SIZE
	addSizeLimit(locker, DEBRIEF_MIN, DEBRIEF_MAX)
	local lockerContent = Instance.new("Frame")
	lockerContent.Name = "Content"
	lockerContent.BackgroundTransparency = 1
	inset(lockerContent, 12, 8)
	lockerContent.Parent = locker
	local lockerTitle = newLabel("Title", lockerContent, Theme.FontHeading, Theme.Text, 18, 28)
	lockerTitle.AnchorPoint = Vector2.new(0, 0.5)
	lockerTitle.Position = UDim2.new(0, 0, 0, MIN_TAP / 2)
	lockerTitle.Size = UDim2.new(1, -(LOCKER_BUTTON_WIDTH + 8), 0, MIN_TAP - 12)
	lockerTitle.TextXAlignment = Enum.TextXAlignment.Left
	lockerTitle.Text = "Crane paint"
	local closeButton = newButton("CloseButton", lockerContent, Theme.BaseDark, 0)
	closeButton.AnchorPoint = Vector2.new(1, 0)
	closeButton.Position = UDim2.fromScale(1, 0)
	closeButton.Size = UDim2.fromOffset(LOCKER_BUTTON_WIDTH, MIN_TAP)
	closeButton.TextColor3 = Theme.Text
	addTextLimit(closeButton, 14, 20)
	closeButton.Text = "Close"
	local noteTop = MIN_TAP + LOCKER_ROW_GAP
	local lockerNote = newLabel("Note", lockerContent, Theme.FontBody, Theme.TextMuted, 11, 15)
	lockerNote.Position = UDim2.fromOffset(0, noteTop)
	lockerNote.Size = UDim2.new(1, 0, 0, LOCKER_NOTE_HEIGHT)
	lockerNote.TextXAlignment = Enum.TextXAlignment.Left
	lockerNote.Text = "Shows on the crane while you operate"
	local rowsTop = noteTop + LOCKER_NOTE_HEIGHT + LOCKER_GAP
	local rowsBottom = LOCKER_GAP + LOCKER_FOOTER_HEIGHT + LOCKER_GAP + LOCKER_BAR_HEIGHT
	local rowsFrame = Instance.new("Frame")
	rowsFrame.Name = "Rows"
	rowsFrame.BackgroundTransparency = 1
	rowsFrame.Position = UDim2.fromOffset(0, rowsTop)
	rowsFrame.Size = UDim2.new(1, 0, 1, -(rowsTop + rowsBottom))
	rowsFrame.Parent = lockerContent
	local rowsList = Instance.new("UIListLayout")
	rowsList.FillDirection = Enum.FillDirection.Vertical
	rowsList.SortOrder = Enum.SortOrder.LayoutOrder
	rowsList.Padding = UDim.new(0, LOCKER_ROW_GAP)
	rowsList.Parent = rowsFrame
	local rows: { LockerRow } = {}
	for index, paint in GameConfig.Paints do
		local row = Instance.new("Frame")
		row.Name = paint.id
		row.LayoutOrder = index
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, MIN_TAP)
		addCorner(row)
		local rowStroke = addStroke(row)
		rowStroke.Color = Theme.Accent
		rowStroke.Enabled = false
		row.Parent = rowsFrame
		local swatch = Instance.new("Frame")
		swatch.Name = "Swatch"
		swatch.AnchorPoint = Vector2.new(0, 0.5)
		swatch.Position = UDim2.new(0, 6, 0.5, 0)
		swatch.Size = UDim2.fromOffset(SWATCH_SIZE, SWATCH_SIZE)
		swatch.BackgroundColor3 = PAINT_COLORS[paint.id]
		swatch.BackgroundTransparency = 0
		swatch.BorderSizePixel = 0
		addCorner(swatch)
		addStroke(swatch)
		swatch.Parent = row
		local labelLeft = 6 + SWATCH_SIZE + 8
		local label = newLabel("Label", row, Theme.FontBody, Theme.Text, 13, 18)
		label.AnchorPoint = Vector2.new(0, 0.5)
		label.Position = UDim2.new(0, labelLeft, 0.5, 0)
		label.Size = UDim2.new(0.5, -labelLeft, 1, -8)
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Text = paint.label
		local rowStatus = newLabel("Status", row, Theme.FontBody, Theme.TextMuted, 11, 16)
		rowStatus.AnchorPoint = Vector2.new(1, 0.5)
		rowStatus.Position = UDim2.new(1, -6, 0.5, 0)
		rowStatus.Size = UDim2.new(0.5, -12, 1, -6)
		rowStatus.TextXAlignment = Enum.TextXAlignment.Right
		local equip = newButton("EquipButton", row, Theme.CraneYellow, 0)
		equip.AnchorPoint = Vector2.new(1, 0.5)
		equip.Position = UDim2.fromScale(1, 0.5)
		equip.Size = UDim2.fromOffset(LOCKER_BUTTON_WIDTH, MIN_TAP)
		addTextLimit(equip, 14, 20)
		equip.Text = "Equip"
		equip.Visible = false
		table.insert(rows, {
			paintId = paint.id,
			unlockAt = paint.unlockAt,
			label = label,
			status = rowStatus,
			equip = equip,
			stroke = rowStroke,
		})
	end
	local lockerFooter = newLabel("Footer", lockerContent, Theme.FontBody, Theme.TextMuted, 11, 15)
	lockerFooter.AnchorPoint = Vector2.new(0, 1)
	lockerFooter.Position = UDim2.new(0, 0, 1, -(LOCKER_GAP + LOCKER_BAR_HEIGHT))
	lockerFooter.Size = UDim2.new(1, 0, 0, LOCKER_FOOTER_HEIGHT)
	lockerFooter.TextXAlignment = Enum.TextXAlignment.Left
	-- One flat fill on a flat track: no gradient, no animation beyond the panel fade.
	local barTrack = Instance.new("Frame")
	barTrack.Name = "ProgressBar"
	barTrack.AnchorPoint = Vector2.new(0, 1)
	barTrack.Position = UDim2.fromScale(0, 1)
	barTrack.Size = UDim2.new(1, 0, 0, LOCKER_BAR_HEIGHT)
	barTrack.BackgroundColor3 = Theme.Surface
	barTrack.BackgroundTransparency = 0.4
	barTrack.BorderSizePixel = 0
	barTrack.Parent = lockerContent
	local barFill = Instance.new("Frame")
	barFill.Name = "Fill"
	barFill.Size = UDim2.fromScale(0, 1)
	barFill.BackgroundColor3 = Theme.Accent
	barFill.BackgroundTransparency = 0
	barFill.BorderSizePixel = 0
	barFill.Parent = barTrack

	local ui: Ui = {
		gui = gui,
		objective = objective,
		status = status,
		rescueLabel = rescueLabel,
		tide = tideRow,
		timerLabel = timerLabel,
		startButton = startButton,
		spectatorLabel = spectatorLabel,
		target = target,
		primary = primary,
		exit = exit,
		debriefTitle = debriefTitle,
		debriefStats = debriefStats,
		debriefEarnings = debriefEarnings,
		debriefCredits = debriefCredits,
		runAgain = runAgain,
		debriefCountdown = debriefCountdown,
		toastLabel = toastLabel,
		boltsLabel = boltsLabel,
		lockerButton = lockerButton,
		inviteButton = inviteButton,
		bannerLabel = bannerLabel,
		bannerStroke = bannerStroke,
		locker = {
			closeButton = closeButton,
			rows = rows,
			footer = lockerFooter,
			barFill = barFill,
		},
	}
	local roots: Roots = {
		objective = pill,
		run = run,
		timer = timer,
		start = startButton,
		spectator = spectator,
		crane = crane,
		debrief = debrief,
		toast = toast,
		bolts = boltsPanel,
		lockerButton = lockerButton,
		invite = inviteButton,
		banner = banner,
		locker = locker,
	}
	return ui, roots
end

-- Collects every fading property under `root`, then parks the group hidden. `slides` false: fade only.
local function newGroup(root: GuiObject, slides: boolean?): Group
	local props: { FadeProp } = {}
	local function consider(instance: Instance)
		if instance:IsA("GuiObject") and instance.BackgroundTransparency < 1 then
			table.insert(props, {
				instance = instance :: Instance,
				prop = "BackgroundTransparency",
				base = instance.BackgroundTransparency,
			})
		end
		if instance:IsA("TextLabel") or instance:IsA("TextButton") then
			local text = instance :: TextLabel | TextButton
			table.insert(
				props,
				{ instance = instance :: Instance, prop = "TextTransparency", base = text.TextTransparency }
			)
		elseif instance:IsA("UIStroke") then
			table.insert(
				props,
				{ instance = instance :: Instance, prop = "Transparency", base = instance.Transparency }
			)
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
		slides = slides ~= false,
	}
	root.Visible = false
	if group.slides then
		root.Position = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS)
	end
	for _, entry in props do
		setNumber(entry.instance, entry.prop, 1)
	end
	return group
end

-- Text builders --------------------------------------------------------------------------------------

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

local function layoutLabel(snapshot: Snapshot): string?
	local label = snapshot.layoutLabel
	if typeof(label) == "string" and label ~= "" then
		return label
	end
	return nil
end

-- The line under the objective. The rescue and tide rows carry the pod and tide state while Running.
local function statusLine(snapshot: Snapshot): string
	local phase = snapshot.phase
	if phase == "Dock" then
		local label = layoutLabel(snapshot)
		return if label then "Next run: " .. label else craneStatus(snapshot)
	elseif phase == "Running" then
		return craneStatus(snapshot)
	end
	local rescue = snapshot.rescue
	return string.format("Pods delivered %d of %d", math.floor(rescue.delivered), math.floor(rescue.total))
end

local function rescueLine(snapshot: Snapshot): string
	local rescue = snapshot.rescue
	return string.format(
		"Pods saved %d of %d%s%d needed",
		math.floor(rescue.delivered),
		math.floor(rescue.total),
		DOT,
		math.floor(rescue.needed)
	)
end

-- The tide row text for a Running snapshot. `countdown` is seconds to the next stage (nil = none left).
local function tideLine(tide: RoundTypes.TideSnapshot, countdown: number?, warning: boolean): string
	local stage = math.floor(tide.stage)
	local stageCount = math.floor(tide.stageCount)
	if warning and countdown ~= nil then
		local floods = tide.nextFloods
		local seconds = string.format("Tide rising in %d s", math.ceil(countdown))
		return if typeof(floods) == "string" and floods ~= "" then seconds .. ": " .. floods else seconds
	end
	if stage >= stageCount then
		return string.format("Tide %d of %d%shighest", stage, stageCount, DOT)
	elseif countdown == nil then -- no stage scheduled (not expected while Running)
		return if stage <= 0 then "Tide calm" else string.format("Tide %d of %d", stage, stageCount)
	elseif stage <= 0 then
		return "Tide calm" .. DOT .. "rises in " .. formatClock(countdown, true)
	end
	return string.format("Tide %d of %d%snext rise in %s", stage, stageCount, DOT, formatClock(countdown, true))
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

local function payloadString(payload: Payload?, key: string): string?
	local value = if payload then payload[key] else nil
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return nil
end

local function payloadNumber(payload: Payload?, key: string): number?
	local value = if payload then payload[key] else nil
	if typeof(value) == "number" and value == value then
		return value
	end
	return nil
end

-- Toast text for a cue, or nil when the cue has no toast.
local function cueText(name: RoundTypes.CueName, payload: Payload?): string?
	local reason = payloadString(payload, "reason")
	if name == "Denied" then
		return reason or "Not right now"
	elseif name == "Claimed" then
		return "You have the crane"
	elseif name == "Released" then
		return reason or "Crane released"
	elseif name == "Ping" then
		if not payload then
			return "A teammate marked a target"
		end
		local targetId = payload.targetId
		local label = if typeof(targetId) == "string" then TARGET_LABELS[targetId] else nil
		local where = if label then "the " .. string.lower(label) else "a target"
		return string.format("%s marked %s", pingName(payload), where)
	elseif name == "TimeWarning" then
		local secondsLeft = payloadNumber(payload, "secondsLeft")
		if secondsLeft ~= nil and secondsLeft > 0 then
			return string.format("%d seconds left", math.floor(secondsLeft))
		end
		return "1 minute left"
	elseif name == "TideWarning" then
		local atServerTime = payloadNumber(payload, "atServerTime")
		local seconds = if atServerTime ~= nil
			then math.max(0, math.ceil(atServerTime - Workspace:GetServerTimeNow()))
			else GameConfig.Tide.WarningSeconds
		local floods = payloadString(payload, "floods")
		local head = string.format("Tide in %d s", seconds)
		return if floods then head .. ": " .. floods else head
	elseif name == "TideRise" then
		local stage = payloadNumber(payload, "stage")
		local floods = payloadString(payload, "floods")
		local head = if stage ~= nil then string.format("Tide %d", math.floor(stage)) else "Tide rising"
		return if floods then head .. ": " .. floods .. " flooding" else head
	elseif name == "PodFlooded" then
		local targetId = payloadString(payload, "targetId")
		local label = if targetId then TARGET_LABELS[targetId] else nil
		return if label then "A pod went under at " .. label else "A pod went under"
	elseif name == "GateMoved" then
		local gateState = payloadString(payload, "state")
		if gateState == "Open" then
			local who = payloadString(payload, "name")
			return if who then who .. " opened the gate" else "Gate open"
		elseif gateState == "Closed" then
			return "Gate closed"
		end
		return nil
	elseif name == "TwoSaved" then
		return "Two saved. Pull the ferry lever or go for the third"
	elseif name == "LeverPulled" then
		local who = payloadString(payload, "name")
		return (who or "A teammate") .. " pulled the ferry lever"
	elseif name == "Unlocked" or name == "PaintEquipped" then
		local paintId = payloadString(payload, "paintId")
		local label = payloadString(payload, "label") or (if paintId then PAINT_LABELS[paintId] else nil)
		if name == "Unlocked" then
			return if label then "Unlocked: " .. label .. " paint" else "New crane paint unlocked"
		end
		return if label then "Crane paint: " .. label else "Crane paint changed"
	end
	-- BoltsEarned has no toast: the debrief line shows it.
	return nil
end

-- Answers to this player's own presses replace whatever is on screen; everything else waits its turn.
local URGENT_CUES: { [string]: boolean } = {
	Denied = true,
	Released = true,
	Claimed = true,
	PaintEquipped = true,
}

-- Save banner text (GAME.md save states); nil while Loading or Ready.
local function bannerText(saveState: RoundTypes.SaveState?): string?
	if saveState == "Retrying" then
		return "Saving failed. Trying again"
	elseif saveState == "NotSaving" then
		return "Progress is not saving right now"
	elseif saveState == "Memory" then
		return "Studio test: progress is not saved"
	end
	return nil
end

-- This player's entry in the debrief earnings, or nil (a spectator, or a debrief from an older server).
local function myEarning(debrief: RoundTypes.Debrief): RoundTypes.BoltEarning?
	local earnings: any = debrief.earnings
	if typeof(earnings) ~= "table" then
		return nil
	end
	for _, entry in earnings do
		if typeof(entry) == "table" and entry.userId == LocalPlayer.UserId then
			return entry
		end
	end
	return nil
end

-- The debrief bolts line for shown values `bolts` and `total` (the count-up passes in-between values).
local function earningsText(entry: RoundTypes.BoltEarning, bolts: number, total: number): string
	local head = if count(entry.bolts) > 0 then string.format("+%d bolts", bolts) else "No bolts this run"
	if entry.saveState == "Loading" or entry.saveState == "NotSaving" then
		return head .. DOT .. string.format("%d this session, not saved", total)
	end
	return head .. DOT .. string.format("Total %d", total)
end

-- HUD ------------------------------------------------------------------------------------------------

function HUD.new(state: ClientState.ClientState, input: InputController.InputController): HUD
	local ui, roots = buildUi()
	local groups: Groups = {
		objective = newGroup(roots.objective),
		run = newGroup(roots.run),
		timer = newGroup(roots.timer),
		start = newGroup(roots.start),
		spectator = newGroup(roots.spectator),
		crane = newGroup(roots.crane),
		debrief = newGroup(roots.debrief),
		toast = newGroup(roots.toast),
		bolts = newGroup(roots.bolts, false),
		lockerButton = newGroup(roots.lockerButton, false),
		invite = newGroup(roots.invite, false),
		banner = newGroup(roots.banner, false),
		locker = newGroup(roots.locker),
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
			_toastQueue = {},
			_toastText = nil,
			_toastShownAt = 0,
			_warningShown = false,
			_lockerOpen = false,
			_earningsKey = nil,
			_countUp = nil,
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
	self:_wireButton(ui.lockerButton, function()
		self:_setLockerOpen(not self._lockerOpen)
	end)
	self:_wireButton(ui.locker.closeButton, function()
		self:_setLockerOpen(false)
	end)
	self:_wireButton(ui.inviteButton, function()
		input:perform("Invite")
	end)
	for _, row in ui.locker.rows do
		local paintId = row.paintId
		self:_wireButton(row.equip, function()
			input:equipPaint(paintId)
		end)
	end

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
				self:_toast(text, URGENT_CUES[name] == true)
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
		self._signalConnections,
		input.InviteChanged:Connect(function()
			self:_render()
		end)
	)
	table.insert(
		self._connections,
		UserInputService.LastInputTypeChanged:Connect(function(inputType: Enum.UserInputType)
			self:_onInputType(inputType)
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
		if group.slides then
			TweenService:Create(root, TWEEN_INFO, { Position = group.basePosition }):Play()
		end
		for _, entry in group.props do
			tweenNumber(entry.instance, entry.prop, entry.base)
		end
	else
		if group.slides then
			local hiddenPosition = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS)
			TweenService:Create(root, TWEEN_INFO, { Position = hiddenPosition }):Play()
		end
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

-- Shows a toast now, or queues it behind the one on screen until that has been readable for
-- TOAST_MIN_SECONDS. Bursts (tide rise then a flooded pod, a landing then "Two saved") then read in order.
function HUD._toast(self: HUD, text: string, urgent: boolean)
	if not self._alive then
		return
	end
	local current = self._toastText
	local elapsed = os.clock() - self._toastShownAt
	if urgent or current == nil or elapsed >= TOAST_MIN_SECONDS then
		self:_showToast(text)
		return
	end
	local queue = self._toastQueue
	if text == current or table.find(queue, text) ~= nil then
		return
	end
	if #queue >= TOAST_QUEUE_MAX then
		table.remove(queue, 1)
	end
	table.insert(queue, text)
	self:_scheduleToast(TOAST_MIN_SECONDS - elapsed)
end

function HUD._showToast(self: HUD, text: string)
	local group = self._groups.toast
	self._ui.toastLabel.Text = text
	self._toastText = text
	self._toastShownAt = os.clock()
	if group.shown then
		-- Already up: nudge it so a repeated or replaced message still reads as new.
		group.root.Position = group.basePosition + UDim2.fromOffset(0, SLIDE_PIXELS / 2)
		TweenService:Create(group.root, TWEEN_INFO, { Position = group.basePosition }):Play()
	else
		self:_setShown(group, true)
	end
	self:_scheduleToast(if #self._toastQueue > 0 then TOAST_MIN_SECONDS else TOAST_SECONDS)
end

-- After `delay`: the next queued toast, or hide.
function HUD._scheduleToast(self: HUD, delay: number)
	cancelThread(self._toastThread)
	self._toastThread = task.delay(math.max(delay, 0), function()
		self._toastThread = nil
		if not self._alive then
			return
		end
		local nextText = table.remove(self._toastQueue, 1)
		if nextText ~= nil then
			self:_showToast(nextText)
		else
			self._toastText = nil
			self:_setShown(self._groups.toast, false)
		end
	end)
end

-- The toast hangs under the run rows while they show, else under the pill.
function HUD._placeToast(self: HUD, belowRun: boolean)
	local group = self._groups.toast
	local offset = if belowRun then ROW_GAP + RUN_HEIGHT + ROW_GAP else ROW_GAP
	local basePosition = UDim2.new(0.5, 0, 1, offset)
	if group.basePosition == basePosition then
		return
	end
	group.basePosition = basePosition
	if group.shown then
		TweenService:Create(group.root, TWEEN_INFO, { Position = basePosition }):Play()
	else
		group.root.Position = basePosition + UDim2.fromOffset(0, SLIDE_PIXELS)
	end
end

function HUD._onInputType(self: HUD, inputType: Enum.UserInputType)
	local mode = modeFor(inputType)
	if mode == nil or mode == self._inputMode then
		return
	end
	self._inputMode = mode :: InputMode
	self:_renderCrane()
	if mode == "Gamepad" and GuiService.SelectedObject == nil then
		if self._groups.locker.shown then
			GuiService.SelectedObject = self:_lockerFirstSelection()
		elseif self._groups.debrief.shown then
			GuiService.SelectedObject = self._ui.runAgain
		end
	end
end

function HUD._clearSelection(self: HUD)
	local selected = GuiService.SelectedObject
	if selected and selected:IsDescendantOf(self._ui.gui) then
		GuiService.SelectedObject = nil
	end
end

function HUD._allGroups(self: HUD): { Group }
	local groups = self._groups
	return {
		groups.objective,
		groups.run,
		groups.timer,
		groups.start,
		groups.spectator,
		groups.crane,
		groups.debrief,
		groups.toast,
		groups.bolts,
		groups.lockerButton,
		groups.invite,
		groups.banner,
		groups.locker,
	}
end

-- First thing a gamepad lands on in the Locker: the first Equip button, else Close.
function HUD._lockerFirstSelection(self: HUD): GuiObject
	for _, row in self._ui.locker.rows do
		if row.equip.Visible then
			return row.equip
		end
	end
	return self._ui.locker.closeButton
end

-- A gamepad selection never stays on something hidden: an Equip button that just hid (its paint is now worn)
-- hands over to Close, and anything in a hidden group is dropped.
function HUD._dropHiddenSelection(self: HUD)
	local selected = GuiService.SelectedObject
	if selected == nil or not selected:IsDescendantOf(self._ui.gui) then
		return
	end
	for _, group in self:_allGroups() do
		if not group.shown and (selected == group.root or selected:IsDescendantOf(group.root)) then
			GuiService.SelectedObject = nil
			return
		end
	end
	if not selected.Visible then
		local inLocker = selected:IsDescendantOf(self._groups.locker.root)
		GuiService.SelectedObject = if inLocker then self._ui.locker.closeButton else nil
	end
end

-- Moves the gamepad selection when the Locker or the debrief opens or closes.
function HUD._updateSelection(
	self: HUD,
	lockerOpened: boolean,
	lockerClosed: boolean,
	debriefOpened: boolean,
	debriefClosed: boolean
)
	local gamepad = self._inputMode == "Gamepad"
	if lockerOpened then
		if gamepad then
			GuiService.SelectedObject = self:_lockerFirstSelection()
		end
	elseif debriefOpened then
		if gamepad then
			GuiService.SelectedObject = self._ui.runAgain
		end
	elseif lockerClosed then
		-- Back to the button that opened it, so the Locker reopens with one press.
		if gamepad and self._groups.lockerButton.shown then
			GuiService.SelectedObject = self._ui.lockerButton
		else
			self:_clearSelection()
		end
	elseif debriefClosed then
		self:_clearSelection()
	end
	self:_dropHiddenSelection()
end

-- The Locker opens only in Dock and Debrief; render closes it when a run starts.
function HUD._setLockerOpen(self: HUD, open: boolean)
	local snapshot = self._state.snapshot
	if open and (snapshot == nil or (snapshot.phase ~= "Dock" and snapshot.phase ~= "Debrief")) then
		return
	end
	if self._lockerOpen == open then
		return
	end
	self._lockerOpen = open
	self:_render()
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

	local running = phase == "Running"
	-- The progress cluster and the Locker belong to the Dock and the Debrief; a run start closes the Locker.
	local between = phase == "Dock" or phase == "Debrief"
	if not between then
		self._lockerOpen = false
	end
	local showLocker = self._lockerOpen and between

	self:_renderRun(snapshot)
	self:_setShown(groups.run, running)
	self:_placeToast(running)

	self:_setShown(groups.timer, running)
	-- The Locker covers the bottom centre on short screens; Start comes back when it closes.
	self:_setShown(groups.start, phase == "Dock" and not showLocker)
	self:_setShown(groups.spectator, running and not participant)

	self:_renderCrane()
	self:_setShown(groups.crane, operating)

	self:_renderProgress(between)
	local lockerWasShown = groups.locker.shown
	self:_renderLocker()
	self:_setShown(groups.locker, showLocker)

	local showDebrief = phase == "Debrief" and snapshot.debrief ~= nil and not showLocker
	local debriefWasShown = groups.debrief.shown
	self:_renderDebrief(snapshot)
	self:_setShown(groups.debrief, showDebrief)
	-- On short screens the centred debrief (or Locker) overlaps the pill; the debrief title already says the result.
	self:_setShown(groups.objective, not showDebrief and not showLocker)
	self:_updateSelection(
		showLocker and not lockerWasShown,
		lockerWasShown and not showLocker,
		showDebrief and not debriefWasShown,
		debriefWasShown and not showDebrief
	)

	self:_tick()
end

-- Bolts panel, save banner and the two buttons (Dock and Debrief only).
function HUD._renderProgress(self: HUD, between: boolean)
	local ui = self._ui
	local groups = self._groups
	local progress = self._state:myProgress()
	local saveState: RoundTypes.SaveState? = if progress then progress.saveState else nil
	if progress == nil or saveState == "Loading" then
		ui.boltsLabel.Text = "Loading bolts"
	else
		ui.boltsLabel.Text = string.format("%d bolts", count(progress.bolts))
	end
	local banner = bannerText(saveState)
	if banner ~= nil then
		ui.bannerLabel.Text = banner
		ui.bannerStroke.Color = if saveState == "Memory" then Theme.Surface else Theme.SignalWarn
	end
	self:_setShown(groups.bolts, between)
	self:_setShown(groups.lockerButton, between)
	self:_setShown(groups.invite, between and self._input:inviteVisible())
	self:_setShown(groups.banner, between and banner ~= nil)
end

-- Locker rows, footer and bar from this player's progress entry. Every row says Equipped, Equip, Loading, Locked
-- or Progress did not load in words; the swatch and the outline are extra.
function HUD._renderLocker(self: HUD)
	local locker = self._ui.locker
	local progress = self._state:myProgress()
	local loading = progress == nil or progress.saveState == "Loading"
	-- NotSaving after a failed or refused load: the entry counts this session only, so a paint it shows as
	-- locked may be owned in the saved record. Such rows say so instead of Locked.
	local notLoaded = progress ~= nil and not loading and progress.baseLoaded == false
	local lifetime = if progress then count(progress.lifetimeBolts) else 0
	local equipped = GameConfig.DefaultPaint
	local unlocked: { [string]: boolean } = { [GameConfig.DefaultPaint] = true }
	if progress ~= nil then
		if typeof(progress.equippedPaint) == "string" then
			equipped = progress.equippedPaint
		end
		local list: any = progress.unlockedPaints
		if typeof(list) == "table" then
			for _, id in list do
				if typeof(id) == "string" then
					unlocked[id] = true
				end
			end
		else
			for _, paint in GameConfig.Paints do
				if lifetime >= paint.unlockAt then
					unlocked[paint.id] = true
				end
			end
		end
	end

	for _, row in locker.rows do
		local isEquipped = row.paintId == equipped
		local isUnlocked = unlocked[row.paintId] == true
		local statusText: string? = nil
		if isEquipped then
			statusText = "Equipped"
		elseif isUnlocked or loading then
			-- The server refuses an equip until the profile has loaded, so no button until then; a locked row
			-- also reads Loading, because the saved record may already own it.
			statusText = if loading then "Loading" else nil
		elseif notLoaded then
			statusText = "Progress did not load"
		else
			statusText = string.format("Locked%s%d lifetime bolts", DOT, row.unlockAt)
		end
		row.stroke.Enabled = isEquipped
		row.label.TextColor3 = if isUnlocked then Theme.Text else Theme.TextMuted
		row.status.TextColor3 = if isEquipped then Theme.Text else Theme.TextMuted
		row.status.Text = statusText or ""
		row.status.Visible = statusText ~= nil
		row.equip.Visible = statusText == nil
	end

	-- Footer: the server's next unlock, else the first paint not yet unlocked.
	local nextId: string? = nil
	local nextAt: number? = nil
	if progress ~= nil and typeof(progress.nextPaintId) == "string" and typeof(progress.nextUnlockAt) == "number" then
		nextId, nextAt = progress.nextPaintId, progress.nextUnlockAt
	else
		for _, paint in GameConfig.Paints do
			if not unlocked[paint.id] then
				nextId, nextAt = paint.id, paint.unlockAt
				break
			end
		end
	end
	local fill = 1
	if progress == nil then
		locker.footer.Text = "Loading bolts"
		fill = 0
	elseif nextId ~= nil and nextAt ~= nil and nextAt > 0 then
		local label = PAINT_LABELS[nextId] or nextId
		local at = count(nextAt)
		locker.footer.Text = string.format("Next: %s at %d lifetime bolts (%d of %d)", label, at, lifetime, at)
		fill = math.clamp(lifetime / nextAt, 0, 1)
	else
		locker.footer.Text = "All paints unlocked"
	end
	locker.barFill.Size = UDim2.fromScale(fill, 1)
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

-- Rescue row and tide row (Running only). Called on every snapshot and every clock tick.
function HUD._renderRun(self: HUD, snapshot: Snapshot)
	if snapshot.phase ~= "Running" then
		return
	end
	local ui = self._ui
	local rescueText = rescueLine(snapshot)
	if ui.rescueLabel.Text ~= rescueText then
		ui.rescueLabel.Text = rescueText
	end
	local countdown = self._state:tideCountdown()
	local warning = self._state:tideWarningActive()
	local tideText = tideLine(snapshot.tide, countdown, warning)
	local row = ui.tide
	if row.text.Text ~= tideText then
		row.text.Text = tideText
	end
	if warning ~= self._warningShown then
		self._warningShown = warning
		-- No flashing: the badge appears, the border thickens, and the colour eases in once.
		layoutTideRow(row, warning)
		row.stroke.Thickness = if warning then WARNING_STROKE else 1
		TweenService:Create(row.stroke, TWEEN_INFO, { Color = if warning then Theme.SignalWarn else Theme.Surface })
			:Play()
	end
end

function HUD._renderDebrief(self: HUD, snapshot: Snapshot)
	local debrief = snapshot.debrief
	if not debrief then
		return
	end
	local ui = self._ui
	ui.debriefTitle.Text = RESULT_TITLES[debrief.result] or "Run over"
	ui.debriefStats.Text = string.format(
		"Pods delivered %d of %d%sTime %s",
		math.floor(debrief.delivered),
		math.floor(debrief.total),
		DOT,
		formatClock(debrief.durationSeconds, false)
	)
	self:_renderEarnings(snapshot, debrief)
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

function HUD._stopCountUp(self: HUD)
	local connection = self._countUp
	if connection ~= nil then
		connection:Disconnect()
		self._countUp = nil
	end
end

-- The bolts line. The first time a debrief shows with this player's entry, the numbers count up over
-- COUNT_UP_SECONDS (text only); a debrief that is already old when it arrives shows the final numbers.
function HUD._renderEarnings(self: HUD, snapshot: Snapshot, debrief: RoundTypes.Debrief)
	local label = self._ui.debriefEarnings
	local entry = myEarning(debrief)
	if entry == nil then
		label.Visible = false
		return
	end
	label.Visible = true
	local bolts, total = count(entry.bolts), count(entry.total)
	local endedAt: any = debrief.endedAt
	local key = string.format("%d:%s", snapshot.roundId, tostring(endedAt))
	if key == self._earningsKey then
		if self._countUp == nil then
			label.Text = earningsText(entry, bolts, total)
		end
		return
	end
	self._earningsKey = key
	self:_stopCountUp()
	local fresh = typeof(endedAt) == "number" and self._state:serverNow() - endedAt <= COUNT_UP_STALE_SECONDS
	if not fresh or bolts <= 0 then
		label.Text = earningsText(entry, bolts, total)
		return
	end
	local fromTotal = math.max(0, total - bolts)
	local startedAt = os.clock()
	label.Text = earningsText(entry, 0, fromTotal)
	self._countUp = RunService.Heartbeat:Connect(function()
		if not self._alive then
			self:_stopCountUp()
			return
		end
		local alpha = math.clamp((os.clock() - startedAt) / COUNT_UP_SECONDS, 0, 1)
		local eased = TweenService:GetValue(alpha, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		local shownBolts = math.floor(bolts * eased + 0.5)
		local shownTotal = math.floor(fromTotal + (total - fromTotal) * eased + 0.5)
		local text = earningsText(entry, shownBolts, shownTotal)
		if label.Text ~= text then
			label.Text = text
		end
		if alpha >= 1 then
			self:_stopCountUp()
		end
	end)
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
		self:_renderRun(snapshot)
		local tideLeft = self._state:tideCountdown()
		if tideLeft ~= nil and tideLeft > 0 then
			untilChange = math.min(untilChange, tideLeft - math.floor(tideLeft))
		end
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
				untilChange = math.min(untilChange, left - math.floor(left))
			end
		end
	elseif snapshot.phase == "Debrief" then
		local endsAt = snapshot.debriefEndsAt
		if endsAt ~= nil then
			local left = math.max(0, endsAt - Workspace:GetServerTimeNow())
			ui.debriefCountdown.Text = string.format("Back to dock in %ds", math.ceil(left))
			if left > 0 then
				untilChange = math.min(untilChange, left - math.floor(left))
			end
		else
			ui.debriefCountdown.Text = ""
		end
		-- After a failed run the Invite button waits InviteDelayAfterFailSeconds; wake right when it may show.
		local inviteLeft = self._input:inviteDelayLeft()
		if inviteLeft ~= nil then
			untilChange = math.min(untilChange, inviteLeft)
		end
		self:_setShown(self._groups.invite, self._input:inviteVisible())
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
	table.clear(self._toastQueue)
	self:_stopCountUp()
	for _, group in self:_allGroups() do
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
