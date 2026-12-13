--!strict
-- BLACKLINE UI kit: the shared component library for every flow screen (docs/blackline/FLOW_SPEC.md).
-- Distilled from ControlsController's helpers so new screens match the in-match controls:
--   * graphite chamfered panels (the Panel / PanelFill 9-slice sprites, SliceCenter 16,16,80,32) with
--     light borders, warm-white text, GothamBlack / GothamBold;
--   * orange #FF7A1A only for the primary action and the current selection, cyan for teammates;
--   * the orange "//" slash accent and the uploaded white icons (Config.Controls.Images.Icons).
-- With no sprite ids uploaded, every layer falls back to a rounded Frame with a UIStroke, so screens
-- still work in a fresh place.
--
-- Conventions
--   * Everything is built from Instances with clear names (editable in Studio), text stays live text.
--   * Sizes are base pixels for a 390-pixel-tall phone. Put each screen's content in a fixed-size
--     holder (Kit.canvas, or any Frame with Kit.scale) and the whole holder scales with the screen.
--     A holder of at most about 640x350 base pixels fits a 667x375 landscape phone.
--   * Component objects use colon methods: `button:setEnabled(false)`, `timer:setDeadline(t)`,
--     `modal:open()`. Their `Activated` / `Finished` / `Opened` / `Closed` fields are Signals:
--     `button.Activated:Connect(fn)` returns a function that disconnects.
--   * Nothing here yields or talks to the server; screens fire remotes from their own handlers.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Registry = require(Shared.Weapons.Registry)
local Gadgets = require(Shared.Weapons.Gadgets)
local SignalModule = require(Shared.Util.Signal)

local player = Players.LocalPlayer
local CONTROLS = Config.Controls
local IMG = CONTROLS.Images

export type Signal = SignalModule.Signal

local Kit = {}

----------------------------------------------------------------------------------------------------
-- Theme

--- Palette. Orange is for the primary action and the current selection only; Cyan marks teammates.
Kit.Colors = {
	Graphite = Color3.fromRGB(24, 27, 34), -- panel fill
	GraphiteRaised = Color3.fromRGB(38, 42, 52), -- inset boxes (icon wells, thumbnails loading)
	GraphitePressed = Color3.fromRGB(70, 76, 90), -- secondary button while held
	Track = Color3.fromRGB(60, 64, 74), -- empty bars
	Border = Color3.fromRGB(201, 205, 212), -- #C9CDD4
	Text = Color3.fromRGB(242, 238, 230), -- #F2EEE6 warm white
	Muted = Color3.fromRGB(150, 156, 168), -- captions, disabled text
	Orange = Color3.fromRGB(255, 122, 26), -- #FF7A1A
	OrangePressed = Color3.fromRGB(255, 166, 96),
	OrangeDim = Color3.fromRGB(120, 58, 16),
	Cyan = Color3.fromRGB(63, 208, 224), -- #3FD0E0 teammates
	Good = Color3.fromRGB(120, 220, 140),
	Bad = Color3.fromRGB(255, 80, 80),
	Dim = Color3.new(0, 0, 0), -- modal backdrop
	White = Color3.new(1, 1, 1), -- neutral tint (sprites drawn as authored)
	Teal = Config.Teams.Teal.Color,
	Amber = Config.Teams.Amber.Color,
}

--- Fonts. Heavy for titles, numbers and button labels; Bold for body lines.
Kit.Fonts = {
	Heavy = Enum.Font.GothamBlack,
	Bold = Enum.Font.GothamBold,
	Medium = Enum.Font.GothamMedium,
	Regular = Enum.Font.Gotham,
}

--- Shared layout numbers (base pixels before UIScale). Screens may read them to line things up.
Kit.Layout = {
	PanelSlice = Rect.new(16, 16, 80, 32), -- Panel / PanelFill 9-slice centre (96x48 sprites)
	MinTouch = 44, -- smallest touch target
	ButtonSize = Vector2.new(168, 44),
	ButtonTextSize = 17,
	PressScale = 0.95,
	Debounce = 0.2, -- seconds between accepted activations of one button
	OutlineWidth = 3, -- selection outline thickness
	-- Desktop scale = clamp(shortSide / DesktopBaseShortSide, DesktopMin, DesktopMax): 1 in an
	-- 1100x600 Studio viewport, 1.8 on a 1080p screen (base text 12 px reads at about 22 px there,
	-- roughly two thirds of its size on a phone relative to the screen).
	DesktopBaseShortSide = 600,
	DesktopMin = 1,
	DesktopMax = 1.8,
	FitMargin = 12, -- canvases keep this many pixels clear of the screen edge
	-- Big panels (vote, results) built with a Kit.canvas `fill` span this share of the screen width:
	PanelFill = 0.76, -- desktop
	PanelFillCompact = 0.92, -- phones (touch layout, or a screen whose short side is under CompactShortSide)
	CompactShortSide = 500,
	TimerHz = 10,
	MapCardSize = Vector2.new(184, 204),
	EquipSlotSize = Vector2.new(220, 56),
	StatusPanelSize = Vector2.new(280, 56),
	ModalSize = Vector2.new(560, 320),
	ModalDisplayOrder = 30,
	DimTransparency = 0.45,
	FadeSeconds = 0.16,
	ToastSeconds = 2.6,
	ToastMax = 3,
	ToastSize = Vector2.new(400, 44),
	ToastDisplayOrder = 50,
}
local UI = Kit.Layout
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

--- The sprite table (Config.Controls.Images), re-exported for screens that need a raw id.
Kit.Images = IMG

----------------------------------------------------------------------------------------------------
-- Small helpers

--- Kit.new(className, props, parent): creates an Instance, assigns every prop, then parents it.
function Kit.new(className: string, props: { [string]: any }, parent: Instance?): any
	local instance = Instance.new(className)
	for key, value in props do
		(instance :: any)[key] = value
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end
local new = Kit.new

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- "FIND MATCH" -> "FINDMATCH", for Instance names.
local function safeName(label: string): string
	local cleaned = string.gsub(label, "[^%w]", "")
	return if cleaned == "" then "Item" else cleaned
end

--- Kit.formatClock(seconds): "mm:ss" (minutes keep counting past 59). Negative shows 00:00.
function Kit.formatClock(seconds: number): string
	local s = if isFinite(seconds) then math.max(0, math.floor(seconds)) else 0
	return string.format("%02d:%02d", s // 60, s % 60)
end

local function prettify(id: string): string
	return string.upper((string.gsub(id, "_", " ")))
end

local function initials(key: string): string
	local out = ""
	for word in string.gmatch(prettify(key), "%w+") do
		out ..= string.sub(word, 1, 1)
		if #out >= 2 then
			break
		end
	end
	return if out == "" then "?" else out
end

----------------------------------------------------------------------------------------------------
-- Panel layers. A "layer" is an ImageLabel that is either the Panel sprite (graphite fill and light
-- border baked in; tint WHITE draws it as authored) or the PanelFill sprite (pure white chamfer,
-- tinted to any colour). With no sprite ids it is a rounded Frame and a UIStroke stands in for the
-- border.

local FALLBACK = IMG.Panel == "" or IMG.PanelFill == ""

local function layer(parent: Instance, name: string, outset: number?): ImageLabel
	local o = outset or 0
	local image: ImageLabel = new("ImageLabel", {
		Name = name,
		Size = UDim2.new(1, o * 2, 1, o * 2),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScaleType = Enum.ScaleType.Slice,
		SliceCenter = UI.PanelSlice,
		ZIndex = 0,
	}, parent)
	if FALLBACK then
		new("UICorner", { CornerRadius = UDim.new(0, 6) }, image)
		new("UIStroke", {
			Name = "Stroke",
			Color = COLORS.Border,
			Transparency = 0.4,
			Thickness = 1.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
			Enabled = false,
		}, image)
	end
	return image
end

-- style "Panel": bordered graphite sprite, `color` is a tint (COLORS.White = as drawn).
-- style "Fill": plain chamfer tinted `color`.
local function paintLayer(image: ImageLabel, style: string, color: Color3, transparency: number)
	local id = if style == "Panel" then IMG.Panel else IMG.PanelFill
	local stroke = image:FindFirstChild("Stroke") :: UIStroke?
	if id ~= "" then
		image.Image = id
		image.ImageColor3 = color
		image.ImageTransparency = transparency
		image.BackgroundTransparency = 1
		if stroke then
			stroke.Enabled = false
		end
	else
		image.Image = ""
		image.BackgroundColor3 = if style == "Panel" then COLORS.Graphite else color
		image.BackgroundTransparency = if style == "Panel" then math.max(transparency, 0.15) else transparency
		if stroke then
			stroke.Enabled = style == "Panel"
			stroke.Transparency = 0.4 + transparency * 0.6
		end
	end
end

-- Outline (hidden, orange) under Background. Both sit at ZIndex 0 and the outline is created first,
-- so it draws underneath; content added to the parent uses ZIndex 1 and draws on top.
local function chrome(parent: Instance): (ImageLabel, ImageLabel)
	local outline = layer(parent, "Outline", UI.OutlineWidth)
	paintLayer(outline, "Fill", COLORS.Orange, 0)
	outline.Visible = false
	local background = layer(parent, "Background")
	paintLayer(background, "Panel", COLORS.White, 0)
	return outline, background
end

--- Kit.setOutline(target, color?): shows the selection outline behind a Kit panel / card / button
--- in `color` (usually Kit.Colors.Orange); nil hides it. Creates the layer if the target has none.
function Kit.setOutline(target: Instance, color: Color3?)
	local existing = target:FindFirstChild("Outline")
	local outline: ImageLabel
	if existing and existing:IsA("ImageLabel") then
		outline = existing :: ImageLabel
	else
		if color == nil then
			return
		end
		outline = layer(target, "Outline", UI.OutlineWidth)
		outline.ZIndex = -1
	end
	if color then
		paintLayer(outline, "Fill", color, 0)
		outline.Visible = true
	else
		outline.Visible = false
	end
end

----------------------------------------------------------------------------------------------------
-- Screen scale

--- Kit.scale / Kit.canvas `fill`: size the holder to a share of its parent's width instead of the
--- base screen scale (still shrunk to fit). `compactWidth` applies on phones (touch layout, or a
--- parent whose short side is under Kit.Layout.CompactShortSide); it defaults to `width`.
export type ScaleFill = { width: number, compactWidth: number? }

type ScaleEntry = { multiplier: number, fit: Vector2?, fill: ScaleFill? }

local touchCapable = UserInputService.TouchEnabled
local lastTouch = touchCapable and not UserInputService.KeyboardEnabled
local scaled: { [UIScale]: ScaleEntry } = setmetatable({}, { __mode = "k" }) :: any
local currentScale = 1
local watching = false
local viewportConn: RBXScriptConnection? = nil

--- Fires (newScale) whenever the base screen scale changes (resize, rotation, touch <-> mouse).
Kit.ScaleChanged = SignalModule.new()

--- True when the touch layout should show (touch device, and the last input was touch).
function Kit.isTouch(): boolean
	return touchCapable and lastTouch
end

local function computeScale(): number
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local short = math.min(size.X, size.Y)
	if short < 2 then
		short = CONTROLS.BaseShortSide
	end
	if Kit.isTouch() then
		return math.clamp(short / CONTROLS.BaseShortSide, CONTROLS.MinScale, CONTROLS.MaxScale)
	end
	return math.clamp(short / UI.DesktopBaseShortSide, UI.DesktopMin, UI.DesktopMax)
end

local function applyScale(ui: UIScale, entry: ScaleEntry)
	local s = currentScale * entry.multiplier
	local fit = entry.fit
	if fit and fit.X > 0 and fit.Y > 0 then
		local target = ui.Parent
		local host = if target then target.Parent else nil
		if host and host:IsA("GuiBase2d") then
			local avail = (host :: GuiBase2d).AbsoluteSize
			if avail.X > 10 and avail.Y > 10 then
				local fill = entry.fill
				if fill then
					local compact = Kit.isTouch() or math.min(avail.X, avail.Y) < UI.CompactShortSide
					local share = if compact then fill.compactWidth or fill.width else fill.width
					s = avail.X * share / fit.X
				end
				s = math.min(s, (avail.X - UI.FitMargin * 2) / fit.X, (avail.Y - UI.FitMargin * 2) / fit.Y)
			end
		end
	end
	ui.Scale = math.max(s, 0.3)
end

local function refreshScales()
	local s = computeScale()
	local changed = math.abs(s - currentScale) > 1e-4
	currentScale = s
	for ui, entry in scaled do
		if ui.Parent then
			applyScale(ui, entry)
		end
	end
	if changed then
		Kit.ScaleChanged:Fire(s)
	end
end

local function watchCamera()
	if viewportConn then
		viewportConn:Disconnect()
		viewportConn = nil
	end
	local camera = workspace.CurrentCamera
	if camera then
		viewportConn = camera:GetPropertyChangedSignal("ViewportSize"):Connect(refreshScales)
	end
	refreshScales()
end

local function ensureWatcher()
	if watching then
		return
	end
	watching = true
	currentScale = computeScale()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	UserInputService.LastInputTypeChanged:Connect(function(kind)
		local was = lastTouch
		if kind == Enum.UserInputType.Touch then
			lastTouch = touchCapable
		elseif kind == Enum.UserInputType.Keyboard or kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.MouseMovement then
			lastTouch = false
		end
		if lastTouch ~= was then
			refreshScales()
		end
	end)
	watchCamera()
end

--- Current base scale (what Kit.scale applies before its multiplier).
function Kit.getScale(): number
	ensureWatcher()
	return currentScale
end

--- Kit.scale(gui, multiplier?, fitSize?, fill?): adds (or reuses) a UIScale named "KitScale" on `gui`
--- and keeps it live. Touch: clamp(shortSide / 390, 0.78, 1.3) (Config.Controls); desktop:
--- clamp(shortSide / 600, 1, 1.8) (Kit.Layout.Desktop*). With `fitSize` (the holder's base size) the scale also shrinks
--- so the holder fits inside its parent with Kit.Layout.FitMargin to spare. With `fitSize` and `fill`
--- the holder is sized to that share of its parent's width instead (multiplier ignored), then fitted.
--- Give `gui` a fixed offset Size: scale-sized children of a scaled holder grow with it.
function Kit.scale(gui: Instance, multiplier: number?, fitSize: Vector2?, fill: ScaleFill?): UIScale
	ensureWatcher()
	local existing = gui:FindFirstChild("KitScale")
	local ui: UIScale
	if existing and existing:IsA("UIScale") then
		ui = existing :: UIScale
	else
		ui = new("UIScale", { Name = "KitScale" }, gui)
	end
	local cleanFill: ScaleFill? = nil
	if fill and isFinite(fill.width) and fill.width > 0 then
		local compactWidth = fill.compactWidth
		cleanFill = {
			width = math.min(fill.width, 1),
			compactWidth = if compactWidth and isFinite(compactWidth) and compactWidth > 0 then math.min(compactWidth, 1) else nil,
		}
	end
	local hadEntry = scaled[ui] ~= nil
	local entry: ScaleEntry = {
		multiplier = if multiplier and isFinite(multiplier) and multiplier > 0 then multiplier else 1,
		fit = fitSize,
		fill = cleanFill,
	}
	scaled[ui] = entry
	if fitSize and not hadEntry then
		local host = gui.Parent
		if host and host:IsA("GuiBase2d") then
			(host :: GuiBase2d):GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
				local current = scaled[ui]
				if current and ui.Parent then
					applyScale(ui, current)
				end
			end)
		end
	end
	applyScale(ui, entry)
	return ui
end

export type CanvasOptions = {
	name: string?,
	position: UDim2?,
	anchor: Vector2?,
	multiplier: number?,
	zIndex: number?,
	fill: ScaleFill?, -- span this share of the parent's width (see Kit.scale)
}

--- Kit.canvas(parent, baseSize, opts?): a transparent fixed-size holder (centred by default) with a
--- live Kit.scale that also fits the parent. Build a screen's layout inside it in base pixels.
function Kit.canvas(parent: Instance, baseSize: Vector2, opts: CanvasOptions?): (Frame, UIScale)
	local o: CanvasOptions = opts or {}
	local frame: Frame = new("Frame", {
		Name = o.name or "Canvas",
		Size = UDim2.fromOffset(baseSize.X, baseSize.Y),
		Position = o.position or UDim2.fromScale(0.5, 0.5),
		AnchorPoint = o.anchor or Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = o.zIndex or 1,
	}, parent)
	return frame, Kit.scale(frame, o.multiplier, baseSize, o.fill)
end

----------------------------------------------------------------------------------------------------
-- Screens

--- Kit.screen(name, displayOrder?): a ScreenGui (ResetOnSpawn false, IgnoreGuiInset false,
--- ScreenInsets CoreUISafeInsets, ZIndexBehavior Sibling) parented to PlayerGui. Never yields: if
--- PlayerGui is not there yet it is parented as soon as it appears.
function Kit.screen(name: string, displayOrder: number?): ScreenGui
	local gui: ScreenGui = new("ScreenGui", {
		Name = name,
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = displayOrder or 0,
	})
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui then
		gui.Parent = playerGui
	else
		task.spawn(function()
			gui.Parent = player:WaitForChild("PlayerGui")
		end)
	end
	return gui
end

--- Kit.list(parent, direction?, gap?, alignX?, alignY?): a UIListLayout sorted by LayoutOrder.
function Kit.list(parent: Instance, direction: Enum.FillDirection?, gap: number?, alignX: Enum.HorizontalAlignment?, alignY: Enum.VerticalAlignment?): UIListLayout
	return new("UIListLayout", {
		Name = "List",
		FillDirection = direction or Enum.FillDirection.Vertical,
		Padding = UDim.new(0, gap or 8),
		HorizontalAlignment = alignX or Enum.HorizontalAlignment.Left,
		VerticalAlignment = alignY or Enum.VerticalAlignment.Top,
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, parent)
end

--- Kit.pad(parent, left, right?, top?, bottom?): a UIPadding in pixels (missing sides copy `left`).
function Kit.pad(parent: Instance, left: number, right: number?, top: number?, bottom: number?): UIPadding
	return new("UIPadding", {
		Name = "Padding",
		PaddingLeft = UDim.new(0, left),
		PaddingRight = UDim.new(0, right or left),
		PaddingTop = UDim.new(0, top or left),
		PaddingBottom = UDim.new(0, bottom or top or left),
	}, parent)
end

----------------------------------------------------------------------------------------------------
-- Text, panels, slash, icons

export type TextOptions = {
	name: string?,
	color: Color3?,
	font: Enum.Font?,
	textSize: number?, -- fixed size; omit to use TextScaled
	maxTextSize: number?, -- cap for TextScaled
	alignX: Enum.TextXAlignment?,
	alignY: Enum.TextYAlignment?,
	wrap: boolean?,
	truncate: boolean?,
	rich: boolean?,
	transparency: number?,
	zIndex: number?,
	layoutOrder: number?,
}

--- Kit.text(parent, text, size, position, anchor?, opts?): a transparent TextLabel in warm white
--- GothamBold. A fixed `textSize` is crisper; without it the text scales to fit (capped by
--- `maxTextSize`).
function Kit.text(parent: Instance?, text: string, size: UDim2, position: UDim2, anchor: Vector2?, opts: TextOptions?): TextLabel
	local o: TextOptions = opts or {}
	local label: TextLabel = new("TextLabel", {
		Name = o.name or "Text",
		Text = text,
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		TextColor3 = o.color or COLORS.Text,
		TextTransparency = o.transparency or 0,
		Font = o.font or FONTS.Bold,
		TextXAlignment = o.alignX or Enum.TextXAlignment.Center,
		TextYAlignment = o.alignY or Enum.TextYAlignment.Center,
		TextWrapped = o.wrap == true,
		TextTruncate = if o.truncate then Enum.TextTruncate.AtEnd else Enum.TextTruncate.None,
		RichText = o.rich == true,
		ZIndex = o.zIndex or 1,
		LayoutOrder = o.layoutOrder or 0,
	})
	local textSize = o.textSize
	local maxTextSize = o.maxTextSize
	if textSize then
		label.TextScaled = false
		label.TextSize = textSize
	else
		label.TextScaled = true
		if maxTextSize then
			new("UITextSizeConstraint", { Name = "MaxSize", MaxTextSize = maxTextSize }, label)
		end
	end
	if parent then
		label.Parent = parent
	end
	return label
end

export type PanelOptions = {
	name: string?,
	style: string?, -- "panel" (default: graphite with light border) or "fill" (plain chamfer in `color`)
	color: Color3?, -- tint; for "fill" the fill colour (default graphite)
	transparency: number?,
	outline: Color3?, -- show the selection outline in this colour
	sliceScale: number?, -- < 1 for panels shorter than 32 px
	clip: boolean?, -- ClipsDescendants (also clips the outline)
	scaled: boolean?, -- add Kit.scale to this panel (give it an offset size)
	zIndex: number?,
	layoutOrder: number?,
}

--- Kit.panel(parent, size, position, anchor?, opts?): a transparent Frame holding the chamfered
--- panel layers ("Outline", hidden, and "Background"). Add content to the returned Frame.
function Kit.panel(parent: Instance?, size: UDim2, position: UDim2, anchor: Vector2?, opts: PanelOptions?): Frame
	local o: PanelOptions = opts or {}
	local frame: Frame = new("Frame", {
		Name = o.name or "Panel",
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClipsDescendants = o.clip == true,
		ZIndex = o.zIndex or 1,
		LayoutOrder = o.layoutOrder or 0,
	})
	local outline, background = chrome(frame)
	local sliceScale = o.sliceScale
	if sliceScale and isFinite(sliceScale) and sliceScale > 0 then
		background.SliceScale = sliceScale
		outline.SliceScale = sliceScale
	end
	if o.style == "fill" then
		paintLayer(background, "Fill", o.color or COLORS.Graphite, o.transparency or 0)
	else
		paintLayer(background, "Panel", o.color or COLORS.White, o.transparency or 0)
	end
	local outlineColor = o.outline
	if outlineColor then
		paintLayer(outline, "Fill", outlineColor, 0)
		outline.Visible = true
	end
	if o.scaled then
		Kit.scale(frame)
	end
	if parent then
		frame.Parent = parent
	end
	return frame
end

export type SlashOptions = {
	size: UDim2?,
	position: UDim2?,
	anchor: Vector2?,
	zIndex: number?,
	layoutOrder: number?,
}

--- Kit.slash(parent, opts?): the orange "//" accent (Slash sprite; a "//" label without it).
--- Default 20x20 at the parent's left edge, vertically centred.
function Kit.slash(parent: Instance, opts: SlashOptions?): GuiObject
	local o: SlashOptions = opts or {}
	local size = o.size or UDim2.fromOffset(20, 20)
	local position = o.position or UDim2.new(0, 8, 0.5, 0)
	local anchor = o.anchor or Vector2.new(0, 0.5)
	if IMG.Slash ~= "" then
		local image: ImageLabel = new("ImageLabel", {
			Name = "Slash",
			Size = size,
			Position = position,
			AnchorPoint = anchor,
			BackgroundTransparency = 1,
			Image = IMG.Slash,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = o.zIndex or 1,
			LayoutOrder = o.layoutOrder or 0,
		}, parent)
		return image
	end
	local label = Kit.text(parent, "//", size, position, anchor, {
		name = "Slash",
		color = COLORS.Orange,
		font = FONTS.Heavy,
		zIndex = o.zIndex,
		layoutOrder = o.layoutOrder,
	})
	return label
end

-- Item ids whose icon has a different sprite name. Missing sprites fall back to initials.
local ICON_ALIAS: { [string]: string } = {
	recon_drone = "drone",
	breach_charge = "charge",
	decoy_projector = "decoy",
	ghost_module = "ghost",
	recon_pulse = "sonar",
	kinetic_barrier = "shield",
	emp_overcharge = "emp",
	warp_grapple = "grapple",
	Primary = "rifle",
	Secondary = "pistol",
	Melee = "knife",
	fire = "bullet",
	aim = "crosshair",
	close = "exit",
}

--- Kit.itemName(id?): upper-case display name of a weapon (Registry) or gadget (Gadgets); unknown
--- ids are prettified ("decoy_projector" -> "DECOY PROJECTOR"); nil or "" gives "EMPTY".
function Kit.itemName(id: string?): string
	if id == nil or id == "" then
		return "EMPTY"
	end
	local weapon = Registry.get(id)
	if weapon then
		return string.upper(weapon.displayName)
	end
	local gadget = Gadgets.get(id)
	if gadget then
		return string.upper(gadget.displayName)
	end
	return prettify(id)
end

--- Kit.itemIcon(id?): the icon asset id for a weapon or gadget id ("" when there is none yet).
--- Weapons use their class icon (rifle / pistol / knife); gadgets use their own sprite.
function Kit.itemIcon(id: string?): string
	if id == nil or id == "" then
		return ""
	end
	local direct: string? = IMG.Icons[id]
	if direct and direct ~= "" then
		return direct
	end
	local weapon = Registry.get(id)
	if weapon then
		local key = if weapon.slot == "Melee" then "knife" elseif weapon.slot == "Secondary" then "pistol" else "rifle"
		local found: string? = IMG.Icons[key]
		return found or ""
	end
	local alias = ICON_ALIAS[id]
	if alias then
		local found: string? = IMG.Icons[alias]
		return found or ""
	end
	return ""
end

--- Kit.iconId(key): resolves an icon key ("reload", "exit", a slot name, a weapon or gadget id) or
--- a raw "rbxassetid://" string to an asset id; "" when nothing matches.
function Kit.iconId(key: string): string
	if string.sub(key, 1, 8) == "rbxasset" then
		return key
	end
	local direct: string? = IMG.Icons[key]
	if direct and direct ~= "" then
		return direct
	end
	local alias = ICON_ALIAS[key]
	if alias then
		local found: string? = IMG.Icons[alias]
		if found and found ~= "" then
			return found
		end
	end
	return Kit.itemIcon(key)
end

export type IconOptions = {
	name: string?,
	color: Color3?,
	zIndex: number?,
	layoutOrder: number?,
}

--- Kit.icon(parent, key, size, position, anchor?, opts?): an ImageLabel for the icon, or (with no
--- sprite) a TextLabel with the key's initials so the slot still reads.
function Kit.icon(parent: Instance, key: string, size: UDim2, position: UDim2, anchor: Vector2?, opts: IconOptions?): GuiObject
	local o: IconOptions = opts or {}
	local id = Kit.iconId(key)
	if id ~= "" then
		local image: ImageLabel = new("ImageLabel", {
			Name = o.name or "Icon",
			Size = size,
			Position = position,
			AnchorPoint = anchor or Vector2.zero,
			BackgroundTransparency = 1,
			Image = id,
			ImageColor3 = o.color or COLORS.Text,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = o.zIndex or 1,
			LayoutOrder = o.layoutOrder or 0,
		}, parent)
		return image
	end
	return Kit.text(parent, initials(key), size, position, anchor, {
		name = o.name or "Icon",
		color = o.color or COLORS.Text,
		font = FONTS.Heavy,
		zIndex = o.zIndex,
		layoutOrder = o.layoutOrder,
	})
end

-- A check mark drawn from two bars (no font glyph needed).
local function checkMark(parent: Instance, size: UDim2, position: UDim2, anchor: Vector2, color: Color3): Frame
	local box: Frame = new("Frame", {
		Name = "Check",
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundTransparency = 1,
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		ZIndex = 2,
	}, parent)
	new("Frame", {
		Name = "Short",
		Size = UDim2.fromScale(0.38, 0.16),
		Position = UDim2.fromScale(0.3, 0.64),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, box)
	new("Frame", {
		Name = "Long",
		Size = UDim2.fromScale(0.74, 0.16),
		Position = UDim2.fromScale(0.62, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = -50,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, box)
	return box
end

----------------------------------------------------------------------------------------------------
-- Press handling shared by buttons and cards

local pressedSet: { [GuiObject]: () -> () } = {}
local releaseWatching = false

local function ensureReleaseWatcher()
	if releaseWatching then
		return
	end
	releaseWatching = true
	-- A finger that slides off a button never sends MouseButton1Up to it; drop every held look here.
	UserInputService.InputEnded:Connect(function(input)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1 then
			for _, release in table.clone(pressedSet) do
				release()
			end
		end
	end)
end

-- Wires press feedback and a debounced, enable-checked Activated signal onto a GuiButton.
local function wirePress(root: GuiButton, isEnabled: () -> boolean, setPressed: (boolean) -> (), debounce: number, onActivated: (() -> ())?): Signal
	ensureReleaseWatcher()
	local activated = SignalModule.new()
	local held = false
	local lastFire = -math.huge
	local function release()
		pressedSet[root] = nil
		if held then
			held = false
			setPressed(false)
		end
	end
	root.MouseButton1Down:Connect(function()
		if isEnabled() then
			held = true
			pressedSet[root] = release
			setPressed(true)
		end
	end)
	root.MouseButton1Up:Connect(release)
	root.MouseLeave:Connect(release)
	root.Activated:Connect(function()
		release()
		if not isEnabled() then
			return
		end
		local now = os.clock()
		if now - lastFire < debounce then
			return
		end
		lastFire = now
		if onActivated then
			task.spawn(onActivated)
		end
		activated:Fire()
	end)
	root.Destroying:Connect(function()
		pressedSet[root] = nil
	end)
	return activated
end

----------------------------------------------------------------------------------------------------
-- Button

export type ButtonOptions = {
	name: string?,
	variant: string?, -- "primary" (orange fill) or "secondary" (graphite, default)
	fill: Color3?, -- primary fill colour instead of orange (e.g. the Design Shop's green BUY NOW)
	fillPressed: Color3?, -- primary fill while held (default: fill lightened)
	icon: string?, -- icon key or asset id, shown left of the label
	size: UDim2?, -- default 168x44 (never below 44x44)
	position: UDim2?,
	anchor: Vector2?,
	textSize: number?,
	selected: boolean?,
	enabled: boolean?,
	debounce: number?,
	onActivated: (() -> ())?,
	zIndex: number?,
	layoutOrder: number?,
}

export type Button = {
	root: ImageButton,
	label: TextLabel,
	icon: ImageLabel?,
	Activated: Signal,
	setPrimary: (self: Button, primary: boolean) -> (),
	setSelected: (self: Button, selected: boolean) -> (),
	setEnabled: (self: Button, enabled: boolean) -> (),
	setLabel: (self: Button, text: string) -> (),
	isEnabled: (self: Button) -> boolean,
	destroy: (self: Button) -> (),
}

--- Kit.button(parent, label, opts?): a chamfered touch-safe button. Primary = orange fill; secondary
--- = graphite with a light border; selected secondary = orange outline and orange label. Presses
--- shrink it to 0.95. `Activated` fires on tap, click or gamepad select, never while disabled, and
--- at most once per Kit.Layout.Debounce seconds.
function Kit.button(parent: Instance?, label: string, opts: ButtonOptions?): Button
	local o: ButtonOptions = opts or {}
	local primary = o.variant == "primary"
	local selected = o.selected == true
	local enabled = o.enabled ~= false
	local pressed = false
	local size = o.size or UDim2.fromOffset(UI.ButtonSize.X, UI.ButtonSize.Y)
	local fillColor = o.fill or COLORS.Orange
	local fillPressedColor = o.fillPressed or (if o.fill then o.fill:Lerp(COLORS.White, 0.3) else COLORS.OrangePressed)

	local root: ImageButton = new("ImageButton", {
		Name = o.name or ("Button_" .. safeName(label)),
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = size,
		Position = o.position or UDim2.new(),
		AnchorPoint = o.anchor or Vector2.zero,
		ZIndex = o.zIndex or 1,
		LayoutOrder = o.layoutOrder or 0,
	})
	new("UISizeConstraint", { Name = "TouchMinimum", MinSize = Vector2.new(UI.MinTouch, UI.MinTouch) }, root)
	local press: UIScale = new("UIScale", { Name = "Press" }, root)
	local outline, background = chrome(root)

	local content: Frame = new("Frame", {
		Name = "Content",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, root)
	Kit.list(content, Enum.FillDirection.Horizontal, 8, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Center)
	Kit.pad(content, 10, 10, 0, 0)

	local iconImage: ImageLabel? = nil
	local iconKey = o.icon
	local iconId = if iconKey then Kit.iconId(iconKey) else ""
	if iconId ~= "" then
		iconImage = new("ImageLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(0.5, 0.5),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
			BackgroundTransparency = 1,
			Image = iconId,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 1,
			LayoutOrder = 1,
		}, content)
	end
	local text: TextLabel = new("TextLabel", {
		Name = "Label",
		Text = label,
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextSize = o.textSize or UI.ButtonTextSize,
		TextColor3 = COLORS.Text,
		ZIndex = 1,
		LayoutOrder = 2,
		Visible = label ~= "",
	}, content)

	local function paint()
		local textColor: Color3
		if primary then
			paintLayer(background, "Fill", if pressed then fillPressedColor else fillColor, if enabled then 0 else 0.55)
			textColor = COLORS.Text
		elseif pressed then
			paintLayer(background, "Fill", COLORS.GraphitePressed, 0.05)
			textColor = COLORS.Text
		else
			paintLayer(background, "Panel", COLORS.White, if enabled then 0 else 0.45)
			textColor = if selected then COLORS.Orange else COLORS.Text
		end
		if not enabled then
			textColor = COLORS.Muted
		end
		outline.Visible = selected and enabled
		text.TextColor3 = textColor
		if iconImage then
			iconImage.ImageColor3 = textColor
		end
		press.Scale = if pressed then UI.PressScale else 1
		root.Selectable = enabled
	end

	local activated = wirePress(root, function()
		return enabled
	end, function(isPressed: boolean)
		pressed = isPressed
		paint()
	end, o.debounce or UI.Debounce, o.onActivated)

	local button: Button = {
		root = root,
		label = text,
		icon = iconImage,
		Activated = activated,
		setPrimary = function(_self: Button, value: boolean)
			primary = value == true
			paint()
		end,
		setSelected = function(_self: Button, value: boolean)
			selected = value == true
			paint()
		end,
		setEnabled = function(_self: Button, value: boolean)
			enabled = value == true
			if not enabled then
				pressed = false
			end
			paint()
		end,
		setLabel = function(_self: Button, value: string)
			text.Text = value
			text.Visible = value ~= ""
		end,
		isEnabled = function(_self: Button): boolean
			return enabled
		end,
		destroy = function(_self: Button)
			root:Destroy()
		end,
	}
	paint()
	if parent then
		root.Parent = parent
	end
	return button
end

----------------------------------------------------------------------------------------------------
-- Timer

type TickFn = (now: number) -> ()
local tickers: { [TextLabel]: TickFn } = {}
local tickConn: RBXScriptConnection? = nil
local tickAccum = 0

local function ensureTicker()
	if tickConn then
		return
	end
	tickConn = RunService.Heartbeat:Connect(function(dt: number)
		tickAccum += dt
		if tickAccum < 1 / UI.TimerHz then
			return
		end
		tickAccum = 0
		local now = workspace:GetServerTimeNow()
		for _, step in tickers do
			step(now)
		end
	end)
end

export type TimerOptions = {
	name: string?,
	color: Color3?,
	font: Enum.Font?,
	textSize: number?,
	maxTextSize: number?,
	alignX: Enum.TextXAlignment?,
	prefix: string?, -- e.g. "SEARCHING "
	idleText: string?, -- shown with no deadline (default "--:--")
	countUp: boolean?, -- show time elapsed since the given time instead (queue timers)
	warnBelow: number?, -- seconds left at which the text turns warnColor
	warnColor: Color3?,
	zIndex: number?,
	layoutOrder: number?,
}

export type Timer = {
	label: TextLabel,
	Finished: Signal, -- fires once each time a countdown reaches zero
	setDeadline: (self: Timer, serverTime: number?) -> (),
	remaining: (self: Timer) -> number,
	destroy: (self: Timer) -> (),
}

--- Kit.timer(parent, size, position, anchor?, opts?): an "mm:ss" label bound to a server-time
--- deadline (workspace:GetServerTimeNow(), the same clock as SessionEndsAt / QueuedAt).
--- timer:setDeadline(t) re-targets it (nil or a non-finite value shows idleText). With
--- countUp, `t` is a start time and the label counts up from it.
function Kit.timer(parent: Instance?, size: UDim2, position: UDim2, anchor: Vector2?, opts: TimerOptions?): Timer
	ensureTicker()
	local o: TimerOptions = opts or {}
	local idleText = o.idleText or "--:--"
	local prefix = o.prefix or ""
	local baseColor = o.color or COLORS.Text
	local warnBelow = o.warnBelow
	local warnColor = o.warnColor or COLORS.Bad
	local countUp = o.countUp == true
	local label = Kit.text(parent, prefix .. idleText, size, position, anchor, {
		name = o.name or "Timer",
		color = baseColor,
		font = o.font or FONTS.Heavy,
		textSize = o.textSize,
		maxTextSize = o.maxTextSize,
		alignX = o.alignX,
		zIndex = o.zIndex,
		layoutOrder = o.layoutOrder,
	})
	local finished = SignalModule.new()
	local deadline: number? = nil
	local finishedFired = false
	local lastText = label.Text

	local function render(now: number)
		local t = deadline
		local value: string
		local warn = false
		if t == nil then
			value = idleText
		elseif countUp then
			value = Kit.formatClock(now - t)
		else
			local left = math.max(0, t - now)
			value = Kit.formatClock(math.ceil(left))
			warn = warnBelow ~= nil and left > 0 and left <= warnBelow
			if left <= 0 and not finishedFired then
				finishedFired = true
				finished:Fire()
			end
		end
		value = prefix .. value
		if value ~= lastText then
			lastText = value
			label.Text = value
		end
		label.TextColor3 = if warn then warnColor else baseColor
	end

	tickers[label] = render
	label.Destroying:Connect(function()
		tickers[label] = nil
	end)

	local timer: Timer = {
		label = label,
		Finished = finished,
		setDeadline = function(_self: Timer, serverTime: number?)
			local nextDeadline = if isFinite(serverTime) then serverTime else nil
			-- Only a new deadline re-arms Finished. Re-setting the same (already passed) deadline from
			-- a Finished handler must not fire it again, or the two call each other forever.
			if nextDeadline ~= deadline then
				finishedFired = false
			end
			deadline = nextDeadline
			render(workspace:GetServerTimeNow())
		end,
		remaining = function(_self: Timer): number
			local t = deadline
			if t == nil then
				return 0
			end
			local now = workspace:GetServerTimeNow()
			return if countUp then math.max(0, now - t) else math.max(0, t - now)
		end,
		destroy = function(_self: Timer)
			tickers[label] = nil
			label:Destroy()
		end,
	}
	return timer
end

----------------------------------------------------------------------------------------------------
-- Map card

export type MapInfo = { DisplayName: string, Description: string, Objective: string, Thumbnail: string }

export type MapCardOptions = {
	name: string?, -- display name override
	description: string?,
	mode: string?, -- small tag on the thumbnail, e.g. "TEAM DEATHMATCH"
	size: UDim2?, -- default 184x204
	position: UDim2?,
	anchor: Vector2?,
	votes: number?,
	showVotes: boolean?, -- default true
	selected: boolean?,
	enabled: boolean?,
	zIndex: number?,
	layoutOrder: number?,
}

export type MapCard = {
	root: ImageButton,
	arenaId: string,
	Activated: Signal,
	setVotes: (self: MapCard, count: number, total: number?) -> (),
	setSelected: (self: MapCard, selected: boolean) -> (),
	setEnabled: (self: MapCard, enabled: boolean) -> (),
	destroy: (self: MapCard) -> (),
}

--- Kit.mapCard(parent, arenaId, opts?): a vote card: thumbnail (Config.Maps[id].Thumbnail, or a
--- styled placeholder when empty), name, short description and live vote count with a bar.
--- card:setSelected(true) draws the orange outline and the "YOUR VOTE" check badge.
function Kit.mapCard(parent: Instance?, arenaId: string, opts: MapCardOptions?): MapCard
	local o: MapCardOptions = opts or {}
	local info: MapInfo? = (Config.Maps :: { [string]: MapInfo })[arenaId]
	local displayName = o.name or (if info then info.DisplayName else prettify(arenaId))
	local description = o.description or (if info then info.Description else "")
	local thumbnail = if info then info.Thumbnail else ""
	local selected = o.selected == true
	local enabled = o.enabled ~= false
	local pressed = false

	local root: ImageButton = new("ImageButton", {
		Name = "MapCard_" .. safeName(arenaId),
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = o.size or UDim2.fromOffset(UI.MapCardSize.X, UI.MapCardSize.Y),
		Position = o.position or UDim2.new(),
		AnchorPoint = o.anchor or Vector2.zero,
		ZIndex = o.zIndex or 1,
		LayoutOrder = o.layoutOrder or 0,
	})
	root:SetAttribute("ArenaId", arenaId)
	local press: UIScale = new("UIScale", { Name = "Press" }, root)
	local outline, background = chrome(root)

	-- Thumbnail (top half)
	local thumb: ImageLabel = new("ImageLabel", {
		Name = "Thumbnail",
		Size = UDim2.new(1, -12, 0.52, 0),
		Position = UDim2.new(0.5, 0, 0, 6),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Image = thumbnail,
		ScaleType = Enum.ScaleType.Crop,
		ClipsDescendants = true,
		ZIndex = 1,
	}, root)
	new("UICorner", { CornerRadius = UDim.new(0, 4) }, thumb)
	if thumbnail == "" then
		local placeholder: Frame = new("Frame", {
			Name = "Placeholder",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ZIndex = 1,
		}, thumb)
		Kit.text(placeholder, initials(displayName), UDim2.fromScale(0.6, 0.42), UDim2.fromScale(0.5, 0.42), Vector2.new(0.5, 0.5), {
			name = "Initials",
			color = COLORS.Track,
			font = FONTS.Heavy,
		})
		Kit.text(placeholder, "NO PREVIEW", UDim2.new(1, -8, 0, 12), UDim2.new(0.5, 0, 1, -6), Vector2.new(0.5, 1), {
			name = "Note",
			color = COLORS.Muted,
			font = FONTS.Heavy,
			textSize = 10,
		})
	end
	-- Darken the bottom of the image so the mode tag and badge read on any capture.
	local shade: Frame = new("Frame", {
		Name = "Shade",
		Size = UDim2.fromScale(1, 0.45),
		Position = UDim2.fromScale(0, 1),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundColor3 = COLORS.Dim,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, thumb)
	new("UIGradient", {
		Rotation = 90,
		Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0.35),
		}),
	}, shade)
	local mode = o.mode
	if mode and mode ~= "" then
		local tag = Kit.panel(thumb, UDim2.fromOffset(0, 18), UDim2.new(0, 5, 1, -5), Vector2.new(0, 1), {
			name = "ModeTag",
			style = "fill",
			color = COLORS.Graphite,
			transparency = 0.15,
			sliceScale = 0.4,
			zIndex = 2,
		})
		tag.AutomaticSize = Enum.AutomaticSize.X
		Kit.pad(tag, 6, 6, 0, 0)
		local tagText = Kit.text(tag, string.upper(mode), UDim2.fromScale(0, 1), UDim2.new(), nil, {
			name = "Label",
			font = FONTS.Heavy,
			textSize = 10,
			zIndex = 1,
		})
		tagText.AutomaticSize = Enum.AutomaticSize.X
	end

	-- "YOUR VOTE" badge (top right of the thumbnail)
	local badge = Kit.panel(thumb, UDim2.fromOffset(84, 20), UDim2.new(1, -5, 0, 5), Vector2.new(1, 0), {
		name = "YourVote",
		style = "fill",
		color = COLORS.Orange,
		sliceScale = 0.4,
		zIndex = 3,
	})
	checkMark(badge, UDim2.fromScale(0.62, 0.62), UDim2.new(0, 6, 0.5, 0), Vector2.new(0, 0.5), COLORS.Text)
	Kit.text(badge, "YOUR VOTE", UDim2.new(1, -24, 1, 0), UDim2.new(0, 22, 0, 0), nil, {
		name = "Label",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = Enum.TextXAlignment.Left,
		zIndex = 2,
	})

	-- Text block (bottom half). The name has the whole row and shrinks to fit long names; the vote
	-- count sits on its own line just above the vote bar, so the two never overlap.
	-- Measured in layout units (UITextSizeConstraint counts screen pixels, which a scaled canvas breaks).
	local nameWidth = (if o.size and o.size.X.Offset > 0 then o.size.X.Offset else UI.MapCardSize.X) - 20
	local nameSize = 16
	while nameSize > 10 and game:GetService("TextService"):GetTextSize(displayName, nameSize, FONTS.Heavy, Vector2.new(10000, 100)).X > nameWidth do
		nameSize -= 1
	end
	local nameLabel = Kit.text(root, displayName, UDim2.new(1, -20, 0, 20), UDim2.new(0, 10, 0.52, 12), nil, {
		name = "MapName",
		font = FONTS.Heavy,
		textSize = nameSize,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local votesLabel = Kit.text(root, "", UDim2.new(1, -20, 0, 14), UDim2.new(1, -10, 1, -16), Vector2.new(1, 1), {
		name = "Votes",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})
	local descLabel = Kit.text(root, description, UDim2.new(1, -20, 0.48, -66), UDim2.new(0, 10, 0.52, 34), nil, {
		name = "Description",
		font = FONTS.Medium,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	descLabel.TextTruncate = Enum.TextTruncate.AtEnd
	local track: Frame = new("Frame", {
		Name = "VoteTrack",
		Size = UDim2.new(1, -20, 0, 4),
		Position = UDim2.new(0.5, 0, 1, -10),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = COLORS.Track,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, root)
	local fill: Frame = new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = COLORS.Border,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, track)
	local showVotes = o.showVotes ~= false
	votesLabel.Visible = showVotes
	track.Visible = showVotes

	local function paint()
		outline.Visible = selected
		badge.Visible = selected
		fill.BackgroundColor3 = if selected then COLORS.Orange else COLORS.Border
		local fade = if enabled then 0 else 0.5
		if pressed then
			paintLayer(background, "Fill", COLORS.GraphitePressed, 0.05)
		else
			paintLayer(background, "Panel", COLORS.White, fade)
		end
		thumb.ImageTransparency = fade
		nameLabel.TextTransparency = fade
		descLabel.TextTransparency = fade
		press.Scale = if pressed then UI.PressScale else 1
		root.Selectable = enabled
	end

	local activated = wirePress(root, function()
		return enabled
	end, function(isPressed: boolean)
		pressed = isPressed
		paint()
	end, UI.Debounce, nil)

	local card: MapCard
	card = {
		root = root,
		arenaId = arenaId,
		Activated = activated,
		setVotes = function(_self: MapCard, count: number, total: number?)
			local n = if isFinite(count) then math.max(0, math.floor(count)) else 0
			votesLabel.Text = if n == 1 then "1 VOTE" else tostring(n) .. " VOTES"
			local all = if total ~= nil and isFinite(total) then total else 0
			fill.Size = UDim2.fromScale(if all > 0 then math.clamp(n / all, 0, 1) else 0, 1)
		end,
		setSelected = function(_self: MapCard, value: boolean)
			selected = value == true
			paint()
		end,
		setEnabled = function(_self: MapCard, value: boolean)
			enabled = value == true
			if not enabled then
				pressed = false
			end
			paint()
		end,
		destroy = function(_self: MapCard)
			root:Destroy()
		end,
	}
	card:setVotes(o.votes or 0, nil)
	paint()
	if parent then
		root.Parent = parent
	end
	return card
end

----------------------------------------------------------------------------------------------------
-- Equipment slot

local SLOT_CAPTION: { [string]: string } = {
	Primary = "PRIMARY",
	Secondary = "SECONDARY",
	Melee = "MELEE",
	Gadget = "GADGET",
	Gadget1 = "GADGET 1",
	Gadget2 = "GADGET 2",
	Weapon = "WEAPON",
}

export type EquipSlotOptions = {
	name: string?,
	caption: string?, -- override the "PRIMARY // RIFLE" line
	size: UDim2?, -- default 220x56
	position: UDim2?,
	anchor: Vector2?,
	selected: boolean?,
	zIndex: number?,
	layoutOrder: number?,
}

export type EquipSlot = {
	root: ImageButton,
	kind: string,
	Activated: Signal,
	setItem: (self: EquipSlot, id: string?) -> (),
	setSelected: (self: EquipSlot, selected: boolean) -> (),
	destroy: (self: EquipSlot) -> (),
}

--- Kit.equipSlot(parent, kind, id?, opts?): an icon well plus name for a weapon or gadget.
--- `kind` is a loadout slot ("Primary", "Secondary", "Melee", "Gadget1", "Gadget2") or "Weapon" /
--- "Gadget". Names come from Registry / Gadgets display names, icons from Config.Controls.Images.
--- Icons (initials stand in until a sprite exists). It is tappable: use `Activated` to open a picker.
function Kit.equipSlot(parent: Instance?, kind: string, id: string?, opts: EquipSlotOptions?): EquipSlot
	local o: EquipSlotOptions = opts or {}
	local selected = o.selected == true
	local root: ImageButton = new("ImageButton", {
		Name = o.name or ("Slot_" .. safeName(kind)),
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = o.size or UDim2.fromOffset(UI.EquipSlotSize.X, UI.EquipSlotSize.Y),
		Position = o.position or UDim2.new(),
		AnchorPoint = o.anchor or Vector2.zero,
		ZIndex = o.zIndex or 1,
		LayoutOrder = o.layoutOrder or 0,
	})
	new("UISizeConstraint", { Name = "TouchMinimum", MinSize = Vector2.new(UI.MinTouch, UI.MinTouch) }, root)
	local press: UIScale = new("UIScale", { Name = "Press" }, root)
	local outline, _background = chrome(root)

	local well = Kit.panel(root, UDim2.new(0, 64, 1, -12), UDim2.new(0, 6, 0.5, 0), Vector2.new(0, 0.5), {
		name = "IconWell",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.5,
	})
	local iconImage: ImageLabel = new("ImageLabel", {
		Name = "Icon",
		Size = UDim2.fromScale(0.78, 0.78),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ImageColor3 = COLORS.Text,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 1,
	}, well)
	local iconText = Kit.text(well, "", UDim2.fromScale(0.8, 0.6), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), {
		name = "IconInitials",
		font = FONTS.Heavy,
		color = COLORS.Muted,
	})
	local caption = Kit.text(root, "", UDim2.new(1, -86, 0, 14), UDim2.new(0, 78, 0.5, -2), Vector2.new(0, 1), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local nameLabel = Kit.text(root, "", UDim2.new(1, -86, 0, 22), UDim2.new(0, 78, 0.5, 0), Vector2.new(0, 0), {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 17,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})

	local function paint()
		outline.Visible = selected
		nameLabel.TextColor3 = if selected then COLORS.Orange else COLORS.Text
	end

	local activated = wirePress(root, function()
		return true
	end, function(isPressed: boolean)
		press.Scale = if isPressed then UI.PressScale else 1
	end, UI.Debounce, nil)

	local slot: EquipSlot = {
		root = root,
		kind = kind,
		Activated = activated,
		setItem = function(_self: EquipSlot, itemId: string?)
			local slotCaption = SLOT_CAPTION[kind] or string.upper(kind)
			local role: string? = if itemId then Registry.Roles[itemId] else nil
			caption.Text = o.caption or (if role then slotCaption .. "  //  " .. role else slotCaption)
			nameLabel.Text = Kit.itemName(itemId)
			local iconId = Kit.itemIcon(itemId)
			iconImage.Image = iconId
			iconImage.Visible = iconId ~= ""
			iconText.Text = if itemId and itemId ~= "" then initials(itemId) else "+"
			iconText.Visible = iconId == ""
			root:SetAttribute("ItemId", itemId)
		end,
		setSelected = function(_self: EquipSlot, value: boolean)
			selected = value == true
			paint()
		end,
		destroy = function(_self: EquipSlot)
			root:Destroy()
		end,
	}
	slot:setItem(id)
	paint()
	if parent then
		root.Parent = parent
	end
	return slot
end

----------------------------------------------------------------------------------------------------
-- Status panel

export type StatusPanelOptions = {
	name: string?,
	size: UDim2?, -- default 280x56
	position: UDim2?,
	anchor: Vector2?,
	icon: string?, -- optional icon key on the right
	zIndex: number?,
	layoutOrder: number?,
}

export type StatusPanel = {
	root: Frame,
	titleLabel: TextLabel,
	statusLabel: TextLabel,
	setTitle: (self: StatusPanel, title: string) -> (),
	setStatus: (self: StatusPanel, status: string, tone: string?) -> (),
	destroy: (self: StatusPanel) -> (),
}

local TONES: { [string]: Color3 } = {
	normal = COLORS.Text,
	muted = COLORS.Muted,
	good = COLORS.Good,
	bad = COLORS.Bad,
	team = COLORS.Cyan,
}

--- Kit.statusPanel(parent, title, status, opts?): a panel with the slash, a heavy title and one
--- status line. statusPanel:setStatus(text, tone?) where tone is "normal" | "muted" (default) |
--- "good" | "bad" | "team".
function Kit.statusPanel(parent: Instance?, title: string, status: string, opts: StatusPanelOptions?): StatusPanel
	local o: StatusPanelOptions = opts or {}
	local root = Kit.panel(nil, o.size or UDim2.fromOffset(UI.StatusPanelSize.X, UI.StatusPanelSize.Y), o.position or UDim2.new(), o.anchor, {
		name = o.name or ("Status_" .. safeName(title)),
		zIndex = o.zIndex,
		layoutOrder = o.layoutOrder,
	})
	Kit.slash(root, { size = UDim2.fromOffset(22, 22), position = UDim2.new(0, 8, 0.5, 0) })
	local iconKey = o.icon
	local rightInset = if iconKey then 44 else 10
	local titleLabel = Kit.text(root, title, UDim2.new(1, -(36 + rightInset), 0, 20), UDim2.new(0, 36, 0.5, 0), Vector2.new(0, 1), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local statusLabel = Kit.text(root, status, UDim2.new(1, -(36 + rightInset), 0, 16), UDim2.new(0, 36, 0.5, 2), nil, {
		name = "Status",
		font = FONTS.Bold,
		textSize = 12,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	if iconKey then
		Kit.icon(root, iconKey, UDim2.fromOffset(26, 26), UDim2.new(1, -10, 0.5, 0), Vector2.new(1, 0.5), { name = "Icon" })
	end
	local panel: StatusPanel = {
		root = root,
		titleLabel = titleLabel,
		statusLabel = statusLabel,
		setTitle = function(_self: StatusPanel, value: string)
			titleLabel.Text = value
		end,
		setStatus = function(_self: StatusPanel, value: string, tone: string?)
			statusLabel.Text = value
			statusLabel.TextColor3 = TONES[tone or "muted"] or COLORS.Muted
		end,
		destroy = function(_self: StatusPanel)
			root:Destroy()
		end,
	}
	if parent then
		root.Parent = parent
	end
	return panel
end

----------------------------------------------------------------------------------------------------
-- Modal

export type ModalOptions = {
	title: string?,
	size: Vector2?, -- panel base size, default 560x320 (fits a 667x375 phone)
	closable: boolean?, -- show the close button (default true)
	dismissOnDim: boolean?, -- tapping the backdrop closes (default = closable)
	exclusive: boolean?, -- opening closes every other Kit modal (default true)
	displayOrder: number?,
	fill: ScaleFill?, -- size the panel to this share of the screen width (see Kit.scale), still fitted
}

export type Modal = {
	name: string,
	gui: ScreenGui,
	dim: TextButton,
	panel: Frame,
	body: Frame, -- put the modal's content here (base pixels)
	titleLabel: TextLabel,
	closeButton: Button?,
	Opened: Signal,
	Closed: Signal,
	open: (self: Modal) -> (),
	close: (self: Modal) -> (),
	isOpen: (self: Modal) -> boolean,
	setTitle: (self: Modal, title: string) -> (),
	destroy: (self: Modal) -> (),
}

local modals: { [string]: Modal } = {}

--- Kit.modal(name, opts?): a full-screen dim with a centred, scaled panel (title, optional close
--- button, `body` frame) in its own ScreenGui "Modal_<name>". Starts closed. Calling it again with
--- the same name returns the existing modal. modal:open() / modal:close(); Closed fires however it
--- closes (button, backdrop, Kit.closeAll or code).
function Kit.modal(name: string, opts: ModalOptions?): Modal
	local existing = modals[name]
	if existing then
		return existing
	end
	local o: ModalOptions = opts or {}
	local size = o.size or UI.ModalSize
	local closable = o.closable ~= false
	local dismissOnDim = if o.dismissOnDim == nil then closable else o.dismissOnDim == true
	local exclusive = o.exclusive ~= false
	local isOpen = false

	local gui = Kit.screen("Modal_" .. safeName(name), o.displayOrder or UI.ModalDisplayOrder)
	gui.Enabled = false
	-- The backdrop covers the whole screen; the centred panel stays clear of notches by fitting.
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None

	local dim: TextButton = new("TextButton", {
		Name = "Dim",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = COLORS.Dim,
		BackgroundTransparency = UI.DimTransparency,
		BorderSizePixel = 0,
		ZIndex = 0,
	}, gui)
	local panel: Frame = new("Frame", {
		Name = "Panel",
		Size = UDim2.fromOffset(size.X, size.Y),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Active = true, -- taps on the panel never reach the backdrop
		ZIndex = 1,
	}, gui)
	chrome(panel)
	Kit.scale(panel, 1, size, o.fill)
	Kit.slash(panel, { size = UDim2.fromOffset(22, 22), position = UDim2.fromOffset(12, 26), anchor = Vector2.new(0, 0.5) })
	local titleLabel = Kit.text(panel, o.title or "", UDim2.new(1, -100, 0, 28), UDim2.fromOffset(40, 26), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local body: Frame = new("Frame", {
		Name = "Body",
		Size = UDim2.new(1, -28, 1, -64),
		Position = UDim2.fromOffset(14, 52),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, panel)

	local closeButton: Button? = nil
	if closable then
		closeButton = Kit.button(panel, "", {
			name = "Close",
			icon = "exit",
			size = UDim2.fromOffset(UI.MinTouch, UI.MinTouch),
			position = UDim2.new(1, -4, 0, 4),
			anchor = Vector2.new(1, 0),
		})
		if closeButton and closeButton.icon == nil then
			closeButton:setLabel("X")
		end
	end

	local opened = SignalModule.new()
	local closed = SignalModule.new()
	local fade = TweenInfo.new(UI.FadeSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	local modal: Modal = {
		name = name,
		gui = gui,
		dim = dim,
		panel = panel,
		body = body,
		titleLabel = titleLabel,
		closeButton = closeButton,
		Opened = opened,
		Closed = closed,
		open = function(self: Modal)
			if isOpen then
				return
			end
			if exclusive then
				Kit.closeAll(self)
			end
			isOpen = true
			gui.Enabled = true
			dim.BackgroundTransparency = 1
			if Players.LocalPlayer:GetAttribute("Setting_reduceMotion") == true then
				dim.BackgroundTransparency = UI.DimTransparency
				panel.Position = UDim2.fromScale(.5, .5)
			else
				TweenService:Create(dim, fade, { BackgroundTransparency = UI.DimTransparency }):Play()
				panel.Position = UDim2.new(0.5, 0, 0.5, 12)
				TweenService:Create(panel, fade, { Position = UDim2.fromScale(0.5, 0.5) }):Play()
			end
			opened:Fire()
		end,
		close = function(_self: Modal)
			if not isOpen then
				return
			end
			isOpen = false
			gui.Enabled = false
			closed:Fire()
		end,
		isOpen = function(_self: Modal): boolean
			return isOpen
		end,
		setTitle = function(_self: Modal, value: string)
			titleLabel.Text = value
		end,
		destroy = function(self: Modal)
			if modals[name] == self then
				modals[name] = nil
			end
			isOpen = false
			gui:Destroy()
		end,
	}
	modals[name] = modal

	if closeButton then
		closeButton.Activated:Connect(function()
			modal:close()
		end)
	end
	dim.Activated:Connect(function()
		if dismissOnDim then
			modal:close()
		end
	end)
	return modal
end

--- Kit.closeAll(except?): closes every open Kit modal except `except` (a Modal or a modal name).
function Kit.closeAll(except: (Modal | string)?)
	for name, modal in table.clone(modals) do
		local keep = except ~= nil and (except == name or except == modal)
		if not keep and modal:isOpen() then
			modal:close()
		end
	end
end

----------------------------------------------------------------------------------------------------
-- Toasts

export type ToastOptions = {
	seconds: number?, -- default 2.6
	tone: string?, -- "normal" (default) | "good" | "bad" | "muted" | "team"
}

local toastHolder: Frame? = nil
local toasts: { CanvasGroup } = {}
local toastSeq = 0
local lastToastText = ""
local lastToastAt = -math.huge

local function ensureToastHolder(): Frame
	local existing = toastHolder
	if existing and existing.Parent then
		return existing
	end
	local gui = Kit.screen("BlacklineToasts", UI.ToastDisplayOrder)
	local holder: Frame = new("Frame", {
		Name = "Stack",
		Size = UDim2.fromOffset(UI.ToastSize.X, UI.ToastSize.Y * UI.ToastMax + 6 * (UI.ToastMax - 1)),
		Position = UDim2.new(0.5, 0, 0, 8),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
	}, gui)
	Kit.list(holder, Enum.FillDirection.Vertical, 6, Enum.HorizontalAlignment.Center, Enum.VerticalAlignment.Top)
	Kit.scale(holder)
	toastHolder = holder
	return holder
end

--- Kit.toast(text, opts?): a short message at the top centre (BlacklineToasts ScreenGui), stacked
--- up to three, fading after a few seconds. The same text twice within half a second shows once.
--- Returns the toast's CanvasGroup, or nil when skipped.
function Kit.toast(text: string, opts: ToastOptions?): CanvasGroup?
	if typeof(text) ~= "string" or text == "" then
		return nil
	end
	local o: ToastOptions = opts or {}
	local now = os.clock()
	if text == lastToastText and now - lastToastAt < 0.5 then
		return nil
	end
	lastToastText, lastToastAt = text, now
	local holder = ensureToastHolder()
	toastSeq += 1

	local group: CanvasGroup = new("CanvasGroup", {
		Name = "Toast_" .. toastSeq,
		Size = UDim2.fromOffset(UI.ToastSize.X, UI.ToastSize.Y),
		BackgroundTransparency = 1,
		GroupTransparency = 1,
		LayoutOrder = toastSeq,
	})
	chrome(group)
	Kit.slash(group, { size = UDim2.fromOffset(20, 20), position = UDim2.new(0, 10, 0.5, 0) })
	Kit.text(group, text, UDim2.new(1, -48, 1, -6), UDim2.new(0, 38, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Message",
		font = FONTS.Bold,
		textSize = 15,
		color = TONES[o.tone or "normal"] or COLORS.Text,
		alignX = Enum.TextXAlignment.Left,
		wrap = true,
		truncate = true,
	})
	group.Parent = holder
	table.insert(toasts, group)
	while #toasts > UI.ToastMax do
		local oldest = table.remove(toasts, 1)
		if oldest then
			oldest:Destroy()
		end
	end

	local fade = TweenInfo.new(UI.FadeSeconds, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(group, fade, { GroupTransparency = 0 }):Play()
	local requested = o.seconds
	local seconds = if requested and isFinite(requested) and requested > 0 then requested else UI.ToastSeconds
	task.delay(seconds, function()
		if group.Parent == nil then
			return
		end
		local tween = TweenService:Create(group, fade, { GroupTransparency = 1 })
		tween.Completed:Connect(function()
			local index = table.find(toasts, group)
			if index then
				table.remove(toasts, index)
			end
			group:Destroy()
		end)
		tween:Play()
	end)
	return group
end

return Kit
