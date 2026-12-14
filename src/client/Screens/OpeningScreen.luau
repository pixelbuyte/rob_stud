--!strict
-- OPENING (docs/blackline/FLOW_SPEC.md, "Client screens" 1): the first thing a player sees.
-- FlowController puts the camera on the HQ's OpeningCamera part (CameraController "Opening" mode);
-- this screen draws over it: a bottom shade, the BLACKLINE wordmark, a status line that reads
-- LOADING PROFILE / PREPARING HQ until the profile mirror (the Credits attribute) and
-- Workspace.BlacklineHQ both exist and Config.Flow.OpeningMinSeconds has passed, then
-- ENTER HQ (primary) and SETTINGS. ENTER HQ (or Enter on a keyboard, or the gamepad's selection)
-- fires FlowEnterHQ; the server answers by setting FlowState to "HQ", which moves FlowController on.
-- If no answer arrives within a few seconds the button comes back so the player can retry.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Season = require(Shared.Season)
local Net = require(Shared.Net)
local Kit = require(script.Parent.Parent.UI.Kit)
local SettingsScreen = require(script.Parent.SettingsScreen)

local player = Players.LocalPlayer
local Colors = Kit.Colors
local Fonts = Kit.Fonts

local OpeningScreen = {}

-- Layout (base pixels; the content canvas scales and fits the screen).
local CANVAS = Vector2.new(604, 258)
local BOTTOM_MARGIN = 20
local DISPLAY_ORDER = 20
-- Behaviour.
local POLL_SECONDS = 0.25
local ENTER_TIMEOUT = 4 -- seconds ENTER HQ waits for the server before it can be pressed again
-- After this long ENTER HQ unlocks even if the profile mirror or the HQ model has not shown up on
-- this client (a slow DataStore, or HQ not streamed in yet); the server still validates the
-- request, so this only stops the opening from becoming a dead end.
local STALL_SECONDS = 10
local HQ_NAME = "BlacklineHQ"

type Refs = {
	gui: ScreenGui,
	status: TextLabel,
	season: TextLabel,
	checks: { Frame },
	enter: Kit.Button,
	settings: Kit.Button,
}

local refs: Refs? = nil
local open = false
local shownAt = 0
local enterSentAt: number? = nil
local pollConn: RBXScriptConnection? = nil
local wasReady = false

local function profileReady(): boolean
	return player:GetAttribute("Credits") ~= nil
end

local function hqReady(): boolean
	return workspace:FindFirstChild(HQ_NAME) ~= nil
end

local function entering(): boolean
	return enterSentAt ~= nil and os.clock() - (enterSentAt :: number) < ENTER_TIMEOUT
end

local function dots(): string
	return string.rep(".", math.floor(os.clock() * 3) % 4)
end

local function stalled(): boolean
	return os.clock() - shownAt >= STALL_SECONDS
end

-- True when ENTER HQ may be pressed (ignoring a request already in flight).
local function canEnterNow(): boolean
	local waited = os.clock() - shownAt >= Config.Flow.OpeningMinSeconds
	return waited and ((profileReady() and hqReady()) or stalled())
end

local function refresh()
	local r = refs
	if r == nil then
		return
	end
	local waited = os.clock() - shownAt >= Config.Flow.OpeningMinSeconds
	local ready = canEnterNow()
	local text: string
	local color = Colors.Muted
	if entering() then
		text = "ENTERING HQ" .. dots()
	elseif ready and not (profileReady() and hqReady()) then
		text = "STILL LOADING - YOU CAN TRY TO ENTER"
	elseif not profileReady() then
		text = "LOADING PROFILE" .. dots()
	elseif not hqReady() then
		text = "PREPARING HQ" .. dots()
	elseif not waited then
		text = "SYNCING" .. dots()
	else
		text = "READY"
		color = Colors.Good
	end
	r.status.Text = text
	r.status.TextColor3 = color
	local season = Season.current(workspace:GetServerTimeNow())
	r.season.Text = if season then string.format("SEASON %02d    /    %s", season.number, string.upper(season.name)) else "BLACKLINE    /    HEADQUARTERS"
	for i, complete in { profileReady(), hqReady(), waited } do
		r.checks[i].BackgroundColor3 = if complete then Colors.Orange else Colors.GraphiteRaised
	end
	local canEnter = ready and not entering()
	r.enter:setEnabled(canEnter)
	r.enter:setLabel(if entering() then "ENTERING..." else "ENTER HQ")
	-- Gamepads land on ENTER HQ the moment it becomes available.
	if canEnter and not wasReady and UserInputService.GamepadEnabled then
		pcall(function()
			GuiService.SelectedObject = r.enter.root
		end)
	end
	wasReady = canEnter
end

local function enter()
	if not open or entering() then
		return
	end
	if not canEnterNow() then
		return
	end
	enterSentAt = os.clock()
	Net.event("FlowEnterHQ"):FireServer()
	refresh()
end

local function build(): Refs
	local gui = Kit.screen("BlacklineOpening", DISPLAY_ORDER)
	gui.Enabled = false
	gui.IgnoreGuiInset = true

	-- Darkens the lower part of the establishing shot so the wordmark and buttons read.
	local background = require(script.Parent.Parent.UI.RealmArt).mount(gui,"Hangar")
	if background then background.ZIndex=0 end
	local shade: Frame = Kit.new("Frame", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Colors.Dim,
		BorderSizePixel = 0,
		ZIndex = 0,
	}, gui)
	Kit.new("UIGradient", {
		Name = "Fade",
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.9),
			NumberSequenceKeypoint.new(0.45, 0.85),
			NumberSequenceKeypoint.new(1, 0.2),
		}),
	}, shade)

	local canvas = Kit.canvas(gui, CANVAS, {
		name = "Content",
		position = UDim2.new(0.5, 0, 1, -BOTTOM_MARGIN),
		anchor = Vector2.new(0.5, 1),
	})

	local season = Kit.text(canvas, "", UDim2.new(1, 0, 0, 20), UDim2.new(), nil, {
		name = "Season", font = Fonts.Heavy, textSize = 14, color = Colors.Orange,
	})
	local checks: { Frame } = {}
	for index, name in { "Profile", "Headquarters", "Intro" } do
		checks[index] = Kit.new("Frame", {
			Name = name, Size = UDim2.fromOffset(124, 3), BorderSizePixel = 0,
			Position = UDim2.fromOffset(111 + (index - 1) * 129, 143),
			BackgroundColor3 = Colors.GraphiteRaised,
		}, canvas)
	end
	local wordmark = Kit.text(canvas, 'BLACKLINE <font color="#FF7A1A">///</font>', UDim2.new(1, 0, 0, 80), UDim2.fromOffset(0, 23), nil, {
		name = "Wordmark",
		font = Fonts.Heavy,
		maxTextSize = 72, -- scales down to fit the canvas width
		rich = true,
	})
	wordmark.TextStrokeTransparency = 0.75
	pcall(function()
		local heavy = Font.fromEnum(Enum.Font.GothamBlack)
		wordmark.FontFace = Font.new(heavy.Family, Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
	end)
	Kit.text(canvas, "COMPETITIVE  4V4  TACTICAL  SHOOTER", UDim2.new(1, 0, 0, 18), UDim2.fromOffset(0, 105), nil, {
		name = "Tagline",
		font = Fonts.Bold,
		textSize = 13,
		color = Colors.Muted,
	})
	local status = Kit.text(canvas, "", UDim2.new(1, 0, 0, 18), UDim2.fromOffset(0, 162), nil, {
		name = "Status",
		font = Fonts.Heavy,
		textSize = 14,
		color = Colors.Muted,
	})

	local row: Frame = Kit.new("Frame", {
		Name = "Buttons",
		Size = UDim2.new(1, 0, 0, 52),
		Position = UDim2.new(0, 0, 1, 0),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = 1,
	}, canvas)
	Kit.list(row, Enum.FillDirection.Horizontal, 12, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Center)
	local enterButton = Kit.button(row, "ENTER HQ", {
		name = "EnterHQ",
		variant = "primary",
		size = UDim2.fromOffset(220, 52),
		textSize = 20,
		enabled = false,
		layoutOrder = 1,
	})
	enterButton.Activated:Connect(enter)
	local settingsButton = Kit.button(row, "SETTINGS", {
		name = "Settings",
		size = UDim2.fromOffset(150, 52),
		textSize = 16,
		layoutOrder = 2,
	})
	settingsButton.Activated:Connect(SettingsScreen.open)

	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or not open or SettingsScreen.isOpen() then
			return
		end
		if input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.KeypadEnter then
			enter()
		end
	end)

	return { gui = gui, season = season, checks = checks, status = status, enter = enterButton, settings = settingsButton }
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

function OpeningScreen.show()
	local r = ensure()
	if open then
		return
	end
	open = true
	shownAt = os.clock()
	enterSentAt = nil
	wasReady = false
	r.gui.Enabled = true
	refresh()
	local accumulated = 0
	pollConn = RunService.Heartbeat:Connect(function(dt: number)
		accumulated += dt
		if accumulated >= POLL_SECONDS then
			accumulated = 0
			refresh()
		end
	end)
end

function OpeningScreen.hide()
	open = false
	enterSentAt = nil
	local conn = pollConn
	pollConn = nil
	if conn then
		conn:Disconnect()
	end
	local r = refs
	if r then
		r.gui.Enabled = false
	end
end

function OpeningScreen.isOpen(): boolean
	return open
end

return OpeningScreen
