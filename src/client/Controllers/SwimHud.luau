--!strict
-- Swimming HUD (docs/blackline/SWIMMING.md), driven every frame by SwimController.update():
--   * Oxygen meter under the crosshair. It shows while the own head is under water and while oxygen
--     refills, then hides Config.Swim.MeterLingerSeconds after it is full again. The value is the
--     server's Player attribute "Oxygen" (0..1, OxygenSystem), smoothed between server updates; the
--     label reads OXYGEN with the seconds left, or DROWNING (red, pulsing) once it is empty.
--   * Touch: UP and DOWN round buttons, only while swimming. They sit in the touch cluster's frame
--     (same anchor and scale as ControlsController's cluster) left of MELEE and RELOAD, so they never
--     cover FIRE, JUMP, AIM, CROUCH, the power diamond, the joystick or the quickbar
--     (Config.Swim.TouchUpCenter / TouchDownCenter). A button acts only on a touch that starts on it,
--     and it sinks that touch (no camera pan).
--   * Keyboard / gamepad: a key hint under the meter for Config.Swim.HintSeconds after entering water.
-- Built by SwimController.start(); this module is not in the controller ORDER.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")

local Config = require(ReplicatedStorage.CrosswireShared.Config)
local OxygenTiers = require(ReplicatedStorage.CrosswireShared.Util.OxygenTiers)
local HudController = require(script.Parent.HudController)

local S = Config.Swim
local C = Config.Controls
local IMG = C.Images

local SwimHud = {}

export type View = {
	alive: boolean,
	swimming: boolean, -- in water and the swim controls are live
	headUnder: boolean, -- the own head is under the surface (local check)
	rising: boolean,
	diving: boolean,
}

type TouchButton = {
	root: ImageButton,
	icon: GuiObject,
	caption: TextLabel,
	scale: UIScale,
	pressed: InputObject?,
}

-- Mirrors ControlsController's touch cluster: CLUSTER 260 x 290 at the bottom-right of the safe area,
-- 2 px from the right edge, 4 px from the bottom, AIM's top edge 4 px below the cluster's top.
local CLUSTER = Vector2.new(260, 290)
local CLUSTER_RIGHT = 2
local CLUSTER_BOTTOM = 4
local CLUSTER_TOP_CONTENT = 4

local GRAPHITE = Color3.fromRGB(24, 27, 34)
local GRAPHITE_PRESSED = Color3.fromRGB(70, 76, 90)
local ORANGE = Color3.fromRGB(255, 122, 26)
local BORDER = Color3.fromRGB(201, 205, 212)
local WHITE = Color3.new(1, 1, 1)
local MUTED = Color3.fromRGB(170, 190, 200)
local AIR = Color3.fromRGB(96, 206, 255)
local LOW = Color3.fromRGB(255, 80, 80)
local TRACK = Color3.fromRGB(16, 28, 36)
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack
local METER_H = 30
local LAYOUT_EVERY = 0.5 -- seconds between layout refreshes (screen size, top bar, last input)

local player = Players.LocalPlayer
local touchCapable = UserInputService.TouchEnabled
local lastTouch = touchCapable and not UserInputService.KeyboardEnabled

local refs: { [string]: any } = {}
local up: TouchButton? = nil
local down: TouchButton? = nil
local shown = 1 -- smoothed oxygen
local neededAt = -math.huge -- os.clock() when the meter was last needed
local swimSince: number? = nil
local layoutClock = math.huge -- forces a layout on the first update

local function new(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function round(target: GuiObject, radius: UDim?)
	new("UICorner", { CornerRadius = radius or UDim.new(0.5, 0) }, target)
end

local function touchUI(): boolean
	return touchCapable and lastTouch
end

local function gamepadLast(): boolean
	local kind = UserInputService:GetLastInputType()
	return kind == Enum.UserInputType.Gamepad1
		or kind == Enum.UserInputType.Gamepad2
		or kind == Enum.UserInputType.Gamepad3
		or kind == Enum.UserInputType.Gamepad4
end

local function live(input: InputObject?): boolean
	return input ~= nil
		and input.UserInputState ~= Enum.UserInputState.End
		and input.UserInputState ~= Enum.UserInputState.Cancel
end

-- Same scale rules as ControlsController (scaleFor + clusterScaleFor), so the buttons line up with
-- the cluster on every screen.
local function baseScale(): number
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local short = math.min(size.X, size.Y)
	if touchUI() then
		return math.clamp(short / C.BaseShortSide, C.MinScale, C.MaxScale)
	end
	return C.DesktopScale * math.clamp(short / 800, 0.9, 1.3)
end

local function clusterScale(u: number): number
	local camera = workspace.CurrentCamera
	local viewH = if camera then camera.ViewportSize.Y else 390
	local bottomEdge = viewH
	local gui: ScreenGui? = refs.gui
	if gui and gui.AbsoluteSize.Y > 0 then
		local topLeft = GuiService:GetGuiInset()
		bottomEdge = math.min(viewH, topLeft.Y + gui.AbsoluteSize.Y)
	end
	local room = bottomEdge - CLUSTER_BOTTOM - HudController.topReserve() - 6
	local fit = room / (CLUSTER.Y - CLUSTER_TOP_CONTENT)
	return math.clamp(math.min(u, fit), u * 0.75, u)
end

local function layout()
	local u = baseScale()
	refs.meterScale.Scale = u
	refs.clusterScale.Scale = if touchUI() then clusterScale(u) else u
end

local function makeButton(
	parent: Instance,
	name: string,
	center: Vector2,
	iconKey: string,
	glyph: string,
	caption: string
): TouchButton
	local size = S.TouchButtonSize
	local fillId: string = if IMG.RoundButton ~= "" then IMG.RoundButton else IMG.CircleFill
	local root: ImageButton = new("ImageButton", {
		Name = name,
		AutoButtonColor = false,
		Active = true,
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(center.X, center.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Image = fillId,
		ImageColor3 = GRAPHITE,
		ImageTransparency = C.ButtonTransparency,
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = if fillId ~= "" then 1 else C.ButtonTransparency,
	}, parent)
	if fillId == "" then
		round(root)
	end
	local ringId: string = if IMG.RoundButtonRing ~= "" then IMG.RoundButtonRing else IMG.CircleBorder
	if ringId ~= "" then
		new("ImageLabel", {
			Name = "Border",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = ringId,
			ImageColor3 = BORDER,
			ImageTransparency = 0.15,
			ZIndex = 2,
		}, root)
	else
		new("UIStroke", { Color = BORDER, Transparency = 0.35, Thickness = 1.5 }, root)
	end
	local iconId: string? = IMG.Icons[iconKey]
	local icon: GuiObject
	if iconId and iconId ~= "" then
		icon = new("ImageLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(0.4, 0.4),
			Position = UDim2.fromScale(0.5, 0.4),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = iconId,
			ImageColor3 = WHITE,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 3,
		}, root)
	else
		icon = new("TextLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(0.5, 0.36),
			Position = UDim2.fromScale(0.5, 0.4),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Text = glyph,
			TextColor3 = WHITE,
			TextScaled = true,
			Font = FONT_HEAVY,
			ZIndex = 3,
		}, root)
	end
	local label: TextLabel = new("TextLabel", {
		Name = "Caption",
		Size = UDim2.fromScale(0.7, 0.16),
		Position = UDim2.fromScale(0.5, 0.76),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Text = caption,
		TextColor3 = WHITE,
		TextScaled = true,
		Font = FONT_HEAVY,
		ZIndex = 3,
	}, root)
	local button: TouchButton = {
		root = root,
		icon = icon,
		caption = label,
		scale = new("UIScale", {}, root),
		pressed = nil,
	}
	root.InputBegan:Connect(function(input: InputObject)
		-- Only a touch (or click) that starts here counts; a drag sliding in arrives as Change.
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1 then
			button.pressed = input
		end
	end)
	return button
end

local function paint(button: TouchButton, active: boolean)
	local pressed = live(button.pressed)
	if not pressed then
		button.pressed = nil
	end
	local color = if active then ORANGE elseif pressed then GRAPHITE_PRESSED else GRAPHITE
	button.root.ImageColor3 = color
	button.root.BackgroundColor3 = color
	button.scale.Scale = if pressed then 0.9 else 1
end

local function buildMeter(gui: ScreenGui)
	local width = S.MeterWidth
	local meter: Frame = new("Frame", {
		Name = "Oxygen",
		Size = UDim2.fromOffset(width, METER_H),
		Position = UDim2.new(0.5, 0, 0.5, S.MeterOffsetY),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	refs.meter = meter
	refs.meterScale = new("UIScale", {}, meter)
	local title: TextLabel = new("TextLabel", {
		Name = "Title",
		Size = UDim2.new(0.62, 0, 0, 12),
		BackgroundTransparency = 1,
		Text = "OXYGEN",
		TextColor3 = WHITE,
		TextStrokeTransparency = 0.6,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextScaled = true,
		Font = FONT_HEAVY,
	}, meter)
	refs.title = title
	local seconds: TextLabel = new("TextLabel", {
		Name = "Seconds",
		Size = UDim2.new(0.38, 0, 0, 12),
		Position = UDim2.fromScale(1, 0),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = MUTED,
		TextStrokeTransparency = 0.6,
		TextXAlignment = Enum.TextXAlignment.Right,
		TextScaled = true,
		Font = FONT,
	}, meter)
	refs.seconds = seconds
	local track: Frame = new("Frame", {
		Name = "Track",
		Size = UDim2.new(1, 0, 0, 10),
		Position = UDim2.fromOffset(0, 16),
		BackgroundColor3 = TRACK,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, meter)
	round(track, UDim.new(0, 5))
	new("UIStroke", { Color = AIR, Transparency = 0.55, Thickness = 1 }, track)
	local fill: Frame = new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = AIR,
		BorderSizePixel = 0,
	}, track)
	round(fill, UDim.new(0, 5))
	refs.fill = fill
	refs.hint = new("TextLabel", {
		Name = "Hint",
		Size = UDim2.fromOffset(320, 14),
		Position = UDim2.new(0.5, 0, 0.5, S.MeterOffsetY + METER_H + 6),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		Text = "",
		TextColor3 = WHITE,
		TextStrokeTransparency = 0.5,
		TextSize = 14,
		Font = FONT,
		Visible = false,
	}, gui)
end

local function buildTouch(gui: ScreenGui)
	local cluster: Frame = new("Frame", {
		Name = "SwimCluster",
		Size = UDim2.fromOffset(CLUSTER.X, CLUSTER.Y),
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -CLUSTER_RIGHT, 1, -CLUSTER_BOTTOM),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	refs.cluster = cluster
	refs.clusterScale = new("UIScale", {}, cluster)
	up = makeButton(cluster, "SwimUp", S.TouchUpCenter, "up", "▲", "UP")
	down = makeButton(cluster, "SwimDown", S.TouchDownCenter, "down", "▼", "DOWN")
end

-- Touch UP / DOWN held right now (false when the buttons are hidden).
function SwimHud.touchHeld(): (boolean, boolean)
	local cluster: Frame? = refs.cluster
	if cluster == nil or not cluster.Visible then
		return false, false
	end
	return up ~= nil and live(up.pressed), down ~= nil and live(down.pressed)
end

function SwimHud.isTouch(): boolean
	return touchUI()
end

function SwimHud.update(dt: number, view: View)
	local gui: ScreenGui? = refs.gui
	if gui == nil then
		return
	end
	layoutClock += dt
	if layoutClock >= LAYOUT_EVERY then
		layoutClock = 0
		layout()
	end
	local now = os.clock()

	-- Oxygen meter.
	local raw = player:GetAttribute("Oxygen")
	local target = if typeof(raw) == "number" and raw == raw then math.clamp(raw, 0, 1) else 1
	if not view.alive then
		shown = 1
	else
		shown += (target - shown) * (1 - math.exp(-dt * 10))
		if math.abs(target - shown) < 0.002 then
			shown = target
		end
	end
	if view.alive and (view.headUnder or target < 0.995 or shown < 0.99) then
		neededAt = now
	end
	local meter: Frame = refs.meter
	meter.Visible = view.alive and now - neededAt <= S.MeterLingerSeconds
	if meter.Visible then
		local drowning = target <= 0 and view.headUnder
		local low = shown <= S.MeterLowShare
		local fill: Frame = refs.fill
		fill.Size = UDim2.fromScale(math.clamp(shown, 0, 1), 1)
		local pulse = if drowning then 0.5 + 0.5 * math.sin(now * 10) else 1
		fill.BackgroundColor3 = if low or drowning then LOW else AIR
		fill.BackgroundTransparency = if drowning then 0.6 - 0.6 * pulse else 0
		local title: TextLabel = refs.title
		title.Text = if drowning then "DROWNING" else "OXYGEN"
		title.TextColor3 = if drowning or low then LOW else WHITE
		local seconds: TextLabel = refs.seconds
		seconds.Text = if drowning
			then ""
			else string.format("%ds", math.max(0, math.ceil(shown * OxygenTiers.secondsForPlayer(player) - 0.05)))
	end

	-- Touch buttons and the key hint.
	if view.swimming and view.alive then
		swimSince = swimSince or now
	else
		swimSince = nil
	end
	local touch = touchUI()
	local cluster: Frame = refs.cluster
	cluster.Visible = touch and view.swimming and view.alive
	if not cluster.Visible then
		if up then
			up.pressed = nil
		end
		if down then
			down.pressed = nil
		end
	end
	if up then
		paint(up, view.rising)
	end
	if down then
		paint(down, view.diving)
	end
	local hint: TextLabel = refs.hint
	local since = swimSince
	hint.Visible = not touch and since ~= nil and now - since < S.HintSeconds
	if hint.Visible then
		hint.Text = if gamepadLast()
			then "A  swim up        B  swim down"
			else "SPACE  swim up        CTRL / C  swim down"
	end
end

function SwimHud.build()
	if refs.gui then
		return
	end
	local gui: ScreenGui = new("ScreenGui", {
		Name = "BlacklineSwim",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 7, -- over the controls (6)
	})
	refs.gui = gui
	buildMeter(gui)
	buildTouch(gui)
	layout()
	gui.Parent = player:WaitForChild("PlayerGui")
	-- Touch laptops and tablets with keyboards switch layouts with the last input (as ControlsController).
	UserInputService.LastInputTypeChanged:Connect(function(kind: Enum.UserInputType)
		if kind == Enum.UserInputType.Touch then
			lastTouch = touchCapable
		elseif
			kind == Enum.UserInputType.Keyboard
			or kind == Enum.UserInputType.MouseButton1
			or kind == Enum.UserInputType.MouseMovement
		then
			lastTouch = false
		end
	end)
	UserInputService.TouchEnded:Connect(function(input: InputObject)
		if up and up.pressed == input then
			up.pressed = nil
		end
		if down and down.pressed == input then
			down.pressed = nil
		end
	end)
end

return SwimHud
