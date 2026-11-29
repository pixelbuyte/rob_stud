--!strict
-- Player controls UI (the BLACKLINE "Player Controls Build System"), styled after the owner's
-- mock-up: angular graphite panels with light borders, orange "//" accents, hexagon buttons.
--   Every platform: HP panel bottom left, ammo panel bottom right, and a slot strip above the ammo
--     (three weapons, then the gadgets with cooldowns). Keyboard players get key hints.
--   Touch, on foot: our own joystick (styled like the Roblox one, a little up from the bottom; full
--     forward sprints) with SPRINT above it, one compact bar bottom centre (health, weapon cards
--     with ammo, gadgets), and the right cluster against the edge: FIRE, AIM to its left, RELOAD
--     and GADGET above, CROUCH and JUMP below. The Roblox thumbstick and jump are switched off.
--   FIRE sinks its touch and turns the camera itself (CameraController.addLook), so the shots
--     follow the thumb, and a second finger dragging open screen still pans the default camera.
--     Several fingers can hold FIRE. Every control acts only on a touch that starts on it, so a
--     drag across never triggers one, and greyed-out controls ignore presses.
--   Drone: the combat UI hides; a RECON FEED panel with the battery, a reticle, the joystick, and
--     UP / DOWN / EXIT (touch) or key hints (keyboard) show instead.
-- Sprites come from Config.Controls.Images; with no ids yet, plain rounded shapes stand in.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Registry = require(Shared.Weapons.Registry)
local Gadgets = require(Shared.Weapons.Gadgets)
local InputController = require(script.Parent.InputController)
local CameraController = require(script.Parent.CameraController)
local WeaponController = require(script.Parent.WeaponController)
local GadgetController = require(script.Parent.GadgetController)
local DroneController = require(script.Parent.DroneController)
local HudController = require(script.Parent.HudController)

local player = Players.LocalPlayer

local ControlsController = {}

local C = Config.Controls
local IMG = C.Images
local GRAPHITE = Color3.fromRGB(24, 27, 34)
local GRAPHITE_PRESSED = Color3.fromRGB(70, 76, 90)
local BORDER = Color3.fromRGB(201, 205, 212)
local ORANGE = Color3.fromRGB(255, 122, 26)
local ORANGE_PRESSED = Color3.fromRGB(255, 166, 96)
local ORANGE_DIM = Color3.fromRGB(120, 58, 16)
local FILL = Color3.fromRGB(140, 70, 20)
local WHITE = Color3.new(1, 1, 1)
local MUTED = Color3.fromRGB(150, 156, 168)
local RED = Color3.fromRGB(255, 80, 80)
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack

-- Base layout (pixels before UIScale)
local CLUSTER = Vector2.new(250, 285)
local JOY_HIT = 126
local JOY_LIFT = 30 -- the stick sits a little up from the bottom edge, where thumbs rest
local CARD = Vector2.new(62, 42) -- touch bar weapon card
local GCARD = Vector2.new(42, 42) -- touch bar gadget card
local HP_SIZE = Vector2.new(164, 38)
local AMMO_SIZE = Vector2.new(116, 40)
local STRIP_SIZE = Vector2.new(224, 34)
local CHIP = Vector2.new(40, 34)

type Shape = { image: ImageLabel, usesImage: boolean }

type Button = {
	root: ImageButton,
	fill: Shape,
	border: ImageLabel?,
	scale: UIScale,
	gradient: UIGradient,
	icons: { [string]: GuiObject },
	label: TextLabel?,
	badge: TextLabel,
	accent: boolean,
	pressed: InputObject?,
	active: boolean,
	available: boolean,
	progress: number?,
	onPress: (input: InputObject) -> (),
}

type Chip = {
	root: ImageButton,
	fill: Shape,
	icon: GuiObject,
	key: TextLabel,
	value: TextLabel,
}

local touchCapable = UserInputService.TouchEnabled
local lastTouch = touchCapable and not UserInputService.KeyboardEnabled
local buttons: { Button } = {}
local refs: { [string]: any } = {}
local weaponChips: { [string]: Chip } = {}
-- Gadget chips and cards are per slot (Gadget1 / Gadget2) and follow the player's
-- Equipped_Gadget1 / Equipped_Gadget2 attributes (Gadgets.Loadout when unset).
local gadgetChips: { [string]: Chip } = {}
local slotIds: { [string]: string? } = {} -- the gadget id in each slot right now
local selectedSlot: Gadgets.Slot = "Gadget1" -- the touch GADGET button uses this slot
local fireTouches: { [InputObject]: boolean } = {}
local stickInput: InputObject? = nil
local stickValue = Vector2.zero
local stickWasMoving = false
local spawnedAt = os.clock()

local function touchUI(): boolean
	return touchCapable and lastTouch
end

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

local function round(parent: Instance, radius: UDim?)
	new("UICorner", { CornerRadius = radius or UDim.new(0.5, 0) }, parent)
end

local function text(parent: Instance, name: string, value: string, size: UDim2, position: UDim2, anchor: Vector2, color: Color3?, font: Enum.Font?): TextLabel
	return new("TextLabel", {
		Name = name,
		Text = value,
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundTransparency = 1,
		TextColor3 = color or WHITE,
		Font = font or FONT,
		TextScaled = true,
	}, parent)
end

-- An image layer that can be tinted (ImageColor3) and faded, or a rounded plain frame when the
-- sprite hasn't been uploaded yet. `slice` turns on 9-slice scaling for panels.
local function shape(parent: Instance, name: string, id: string, z: number, slice: Rect?, corner: UDim?): Shape
	local usesImage = id ~= ""
	local image: ImageLabel = new("ImageLabel", {
		Name = name,
		Size = UDim2.fromScale(1, 1),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = if usesImage then 1 else 0.2,
		BackgroundColor3 = GRAPHITE,
		BorderSizePixel = 0,
		Image = id,
		ZIndex = z,
	}, parent)
	if usesImage and slice then
		image.ScaleType = Enum.ScaleType.Slice
		image.SliceCenter = slice
	end
	if not usesImage then
		round(image, corner)
	end
	return { image = image, usesImage = usesImage }
end

local function tint(s: Shape, color: Color3, transparency: number)
	if s.usesImage then
		s.image.ImageColor3 = color
		s.image.ImageTransparency = transparency
	else
		s.image.BackgroundColor3 = color
		s.image.BackgroundTransparency = transparency
	end
end

-- Icons -----------------------------------------------------------------------------------------
-- Uploaded white icons when available; otherwise simple shapes drawn from frames.

local ICON_SPRITE: { [string]: string } = {
	fire = "bullet",
	aim = "crosshair",
	reload = "reload",
	recon_drone = "drone",
	breach_charge = "charge",
	jump = "jump",
	crouch = "crouch",
	sprint = "sprint",
	up = "up",
	down = "down",
	exit = "exit",
	Primary = "rifle",
	Secondary = "pistol",
	Melee = "knife",
}

local function bar(parent: Instance, w: number, h: number, x: number, y: number, rotation: number?): Frame
	return new("Frame", {
		Size = UDim2.fromScale(w, h),
		Position = UDim2.fromScale(x, y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = rotation or 0,
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
	}, parent)
end

local function dot(parent: Instance, size: number, x: number, y: number): Frame
	local f = bar(parent, size, size, x, y)
	round(f)
	return f
end

local function ring(parent: Instance, size: number, thickness: number, x: number?, y: number?)
	local f = new("Frame", {
		Size = UDim2.fromScale(size, size),
		Position = UDim2.fromScale(x or 0.5, y or 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, parent)
	round(f)
	new("UIStroke", { Color = WHITE, Thickness = thickness }, f)
end

local function chevron(parent: Instance, direction: string, cx: number, cy: number, size: number)
	local length = size * 0.62
	local d = length * 0.707 / 2
	if direction == "up" then
		bar(parent, length, 0.1, cx - d, cy, -45)
		bar(parent, length, 0.1, cx + d, cy, 45)
	elseif direction == "down" then
		bar(parent, length, 0.1, cx - d, cy, 45)
		bar(parent, length, 0.1, cx + d, cy, -45)
	else
		bar(parent, length, 0.1, cx, cy - d, 45)
		bar(parent, length, 0.1, cx, cy + d, -45)
	end
end

local function drawFallback(box: Instance, kind: string)
	if kind == "fire" or kind == "aim" then
		ring(box, 0.6, 2.5)
		bar(box, 0.08, 0.26, 0.5, 0.1)
		bar(box, 0.08, 0.26, 0.5, 0.9)
		bar(box, 0.26, 0.08, 0.1, 0.5)
		bar(box, 0.26, 0.08, 0.9, 0.5)
		dot(box, 0.13, 0.5, 0.5)
	elseif kind == "reload" then
		ring(box, 0.76, 2.5)
		chevron(box, "up", 0.84, 0.36, 0.42)
	elseif kind == "recon_drone" then
		bar(box, 0.78, 0.08, 0.5, 0.5, 45)
		bar(box, 0.78, 0.08, 0.5, 0.5, -45)
		for _, p in { { 0.2, 0.2 }, { 0.8, 0.2 }, { 0.2, 0.8 }, { 0.8, 0.8 } } do
			ring(box, 0.26, 1.5, p[1], p[2])
		end
	elseif kind == "breach_charge" then
		bar(box, 0.78, 0.4, 0.5, 0.52)
	elseif kind == "decoy_projector" then
		-- Two figures, the back one smaller: the operator and the hologram.
		dot(box, 0.2, 0.36, 0.3)
		round(bar(box, 0.34, 0.34, 0.36, 0.66), UDim.new(0.35, 0))
		dot(box, 0.16, 0.68, 0.36)
		round(bar(box, 0.26, 0.28, 0.68, 0.66), UDim.new(0.35, 0))
	elseif kind == "ghost_module" then
		-- A hood with a visor slit.
		ring(box, 0.8, 2)
		bar(box, 0.5, 0.13, 0.5, 0.48)
	elseif kind == "jump" or kind == "up" then
		chevron(box, "up", 0.5, 0.42, 0.7)
	elseif kind == "crouch" or kind == "down" then
		chevron(box, "down", 0.5, 0.58, 0.7)
	elseif kind == "sprint" then
		chevron(box, "right", 0.36, 0.5, 0.62)
		chevron(box, "right", 0.66, 0.5, 0.62)
	elseif kind == "exit" then
		bar(box, 0.8, 0.1, 0.5, 0.5, 45)
		bar(box, 0.8, 0.1, 0.5, 0.5, -45)
	elseif kind == "Primary" or kind == "Secondary" then
		bar(box, 0.86, 0.22, 0.5, 0.42)
		bar(box, 0.18, 0.36, 0.42, 0.66, 12)
	elseif kind == "Melee" then
		bar(box, 0.8, 0.12, 0.5, 0.5, -35)
	end
end

local function icon(parent: Instance, kind: string, size: number, y: number, color: Color3?): GuiObject
	-- Gadgets name their own sprite (Gadgets.iconId); an empty id draws the fallback shape.
	local id = if Gadgets.get(kind) then Gadgets.iconId(kind) else (IMG.Icons[ICON_SPRITE[kind] or kind] or "")
	local wide = kind == "Primary" or kind == "Secondary"
	if id ~= "" then
		local image: ImageLabel = new("ImageLabel", {
			Name = "Icon_" .. kind,
			Size = if wide then UDim2.fromScale(size * 1.3, size * 0.65) else UDim2.fromScale(size, size),
			SizeConstraint = if wide then Enum.SizeConstraint.RelativeXY else Enum.SizeConstraint.RelativeYY,
			Position = UDim2.fromScale(0.5, y),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = id,
			ImageColor3 = color or WHITE,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 4,
		}, parent)
		return image
	end
	local box: CanvasGroup = new("CanvasGroup", {
		Name = "Icon_" .. kind,
		Size = UDim2.fromScale(size, size),
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		Position = UDim2.fromScale(0.5, y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		GroupColor3 = color or WHITE,
		ZIndex = 4,
	}, parent)
	drawFallback(box, kind)
	return box
end

local function fadeIcon(target: GuiObject, transparency: number, color: Color3?)
	if target:IsA("ImageLabel") then
		target.ImageTransparency = transparency
		if color then
			target.ImageColor3 = color
		end
	elseif target:IsA("CanvasGroup") then
		target.GroupTransparency = transparency
		if color then
			target.GroupColor3 = color
		end
	end
end

-- Buttons ---------------------------------------------------------------------------------------

local function makeButton(parent: Instance, name: string, size: number, center: Vector2, kinds: { string }, caption: string?, isRound: boolean, accent: boolean, onPress: (InputObject) -> ()): Button
	local root: ImageButton = new("ImageButton", {
		Name = name,
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(center.X, center.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
	}, parent)
	local fill = shape(root, "Fill", if isRound then IMG.CircleFill else IMG.HexFill, 1, nil, UDim.new(if isRound then 0.5 else 0.3, 0))
	local gradient: UIGradient = new("UIGradient", { Rotation = -90 }, fill.image)
	local borderId = if isRound then IMG.CircleBorder else IMG.HexBorder
	local border: ImageLabel? = nil
	if borderId ~= "" then
		border = new("ImageLabel", {
			Name = "Border",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = borderId,
			ImageColor3 = if accent then ORANGE else BORDER,
			ZIndex = 2,
		}, root)
	else
		new("UIStroke", { Color = if accent then ORANGE else BORDER, Transparency = 0.35, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, fill.image)
	end
	local scale: UIScale = new("UIScale", {}, root)
	local icons: { [string]: GuiObject } = {}
	for index, kind in kinds do
		local i = icon(root, kind, if caption then 0.42 else 0.5, if caption then 0.42 else 0.5, if accent then ORANGE else WHITE)
		i.Visible = index == 1
		icons[kind] = i
	end
	local label: TextLabel? = nil
	if caption then
		label = text(root, "Caption", caption, UDim2.fromScale(0.7, 0.14), UDim2.fromScale(0.5, 0.79), Vector2.new(0.5, 0.5))
		label.ZIndex = 4
	end
	local badge = text(root, "Badge", "", UDim2.fromScale(0.6, 0.34), UDim2.fromScale(0.5, 0.48), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	badge.ZIndex = 5
	badge.Visible = false
	local button: Button = {
		root = root,
		fill = fill,
		border = border,
		scale = scale,
		gradient = gradient,
		icons = icons,
		label = label,
		badge = badge,
		accent = accent,
		pressed = nil,
		active = false,
		available = true,
		progress = nil,
		onPress = onPress,
	}
	root.InputBegan:Connect(function(input)
		-- Only a touch that starts here counts; a drag that slides in arrives in the Change state.
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		button.pressed = input
		if button.available then
			button.onPress(input)
		end
	end)
	table.insert(buttons, button)
	return button
end

local function sequence(progress: number?, base: Color3): ColorSequence
	if progress == nil then
		return ColorSequence.new(base)
	end
	local p = math.clamp(progress, 0.002, 0.996)
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, FILL),
		ColorSequenceKeypoint.new(p, FILL),
		ColorSequenceKeypoint.new(p + 0.002, base),
		ColorSequenceKeypoint.new(1, base),
	})
end

local function paint(b: Button)
	local pressed = b.pressed ~= nil and b.available
	local lit = b.active
	local fillColor = if lit then (if pressed then ORANGE_PRESSED else ORANGE)
		elseif pressed then GRAPHITE_PRESSED
		else GRAPHITE
	-- The fill is white (sprite) or a white frame; the gradient carries the colour and progress.
	b.gradient.Color = sequence(b.progress, fillColor)
	tint(b.fill, WHITE, if not b.available then C.DisabledTransparency elseif lit then 0.08 else C.ButtonTransparency)
	if b.border and not b.accent then
		b.border.ImageColor3 = if lit then ORANGE else BORDER
		b.border.ImageTransparency = if b.available then 0.15 else 0.55
	end
	b.scale.Scale = if pressed then 0.9 else 1
	local fade = if b.available then 0 else 0.55
	for _, target in b.icons do
		fadeIcon(target, fade, if b.accent and not lit then ORANGE elseif b.accent then WHITE else nil)
	end
	if b.label then
		b.label.TextTransparency = fade
	end
end

local function showIcon(b: Button, kind: string?)
	for name, target in b.icons do
		target.Visible = name == kind
	end
end

local function humanoid(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

-- Panels: HP, ammo, slot strip --------------------------------------------------------------------

local PANEL_SLICE = Rect.new(16, 16, 80, 32)

local function slash(parent: Instance, x: number, height: number): GuiObject
	if IMG.Slash ~= "" then
		return new("ImageLabel", {
			Name = "Slash",
			Size = UDim2.fromOffset(height, height),
			Position = UDim2.new(0, x, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundTransparency = 1,
			Image = IMG.Slash,
			ZIndex = 3,
		}, parent)
	end
	local label = text(parent, "Slash", "//", UDim2.fromOffset(height, height), UDim2.new(0, x, 0.5, 0), Vector2.new(0, 0.5), ORANGE, FONT_HEAVY)
	label.ZIndex = 3
	return label
end

local function holder(gui: Instance, name: string, size: Vector2, anchor: Vector2): (Frame, UIScale)
	local frame: Frame = new("Frame", {
		Name = name,
		Size = UDim2.fromOffset(size.X, size.Y),
		AnchorPoint = anchor,
		BackgroundTransparency = 1,
	}, gui)
	return frame, new("UIScale", {}, frame)
end

local function buildPanels(gui: ScreenGui)
	-- HP
	local hp, hpScale = holder(gui, "HP", HP_SIZE, Vector2.new(0, 1))
	refs.hp, refs.hpScale = hp, hpScale
	shape(hp, "Panel", IMG.Panel, 1, PANEL_SLICE, UDim.new(0, 6))
	slash(hp, 6, 22)
	local hpLabel = text(hp, "Label", "HP", UDim2.fromOffset(22, 12), UDim2.fromOffset(30, 6), Vector2.zero, MUTED, FONT_HEAVY)
	hpLabel.ZIndex = 3
	refs.hpValue = text(hp, "Value", "100", UDim2.fromOffset(44, 20), UDim2.fromOffset(54, 2), Vector2.zero, WHITE, FONT_HEAVY)
	refs.hpValue.TextXAlignment = Enum.TextXAlignment.Left
	refs.hpValue.ZIndex = 3
	local track: Frame = new("Frame", {
		Name = "Track",
		Size = UDim2.new(1, -40, 0, 6),
		Position = UDim2.new(0, 30, 1, -9),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundColor3 = Color3.fromRGB(60, 64, 74),
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, hp)
	refs.hpFill = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0, ZIndex = 4 }, track)

	-- Ammo
	local ammo, ammoScale = holder(gui, "Ammo", AMMO_SIZE, Vector2.new(1, 1))
	refs.ammo, refs.ammoScale = ammo, ammoScale
	shape(ammo, "Panel", IMG.Panel, 1, PANEL_SLICE, UDim.new(0, 6))
	slash(ammo, 6, 22)
	refs.ammoCount = text(ammo, "Count", "30", UDim2.fromOffset(40, 26), UDim2.new(0, 32, 0.5, 0), Vector2.new(0, 0.5), WHITE, FONT_HEAVY)
	refs.ammoCount.TextXAlignment = Enum.TextXAlignment.Right
	refs.ammoCount.ZIndex = 3
	refs.ammoMax = text(ammo, "Max", "/ 30", UDim2.fromOffset(38, 16), UDim2.new(0, 76, 0.5, 2), Vector2.new(0, 0.5), MUTED, FONT_HEAVY)
	refs.ammoMax.TextXAlignment = Enum.TextXAlignment.Left
	refs.ammoMax.ZIndex = 3
	refs.weaponName = text(ammo, "Weapon", "", UDim2.fromOffset(110, 11), UDim2.new(1, -4, 0, -3), Vector2.new(1, 1), ORANGE, FONT_HEAVY)
	refs.weaponName.TextXAlignment = Enum.TextXAlignment.Right
	local reloadTrack: Frame = new("Frame", {
		Size = UDim2.new(1, -16, 0, 3),
		Position = UDim2.new(0.5, 0, 1, -4),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, ammo)
	refs.reloadFill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0, ZIndex = 4 }, reloadTrack)

	-- Slot strip: weapons, then gadgets.
	local strip, stripScale = holder(gui, "Slots", STRIP_SIZE, Vector2.new(1, 1))
	refs.strip, refs.stripScale = strip, stripScale
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 4),
	}, strip)
	local function chip(name: string, order: number, kind: string, key: string): Chip
		local root: ImageButton = new("ImageButton", {
			Name = name,
			Image = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			LayoutOrder = order,
			Size = UDim2.fromOffset(CHIP.X, CHIP.Y),
		}, strip)
		local fill = shape(root, "Fill", IMG.PanelFill, 1, PANEL_SLICE, UDim.new(0, 5))
		local glyph = icon(root, kind, 0.62, 0.5)
		local keyLabel = text(root, "Key", key, UDim2.fromOffset(12, 10), UDim2.fromOffset(3, 2), Vector2.zero, MUTED, FONT_HEAVY)
		keyLabel.ZIndex = 5
		local value = text(root, "Value", "", UDim2.new(1, -4, 0, 16), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
		value.ZIndex = 6
		return { root = root, fill = fill, icon = glyph, key = keyLabel, value = value }
	end
	for index, slot in Registry.SLOTS do
		local c = chip(slot, index, slot, tostring(index))
		c.root.InputBegan:Connect(function(input)
			if input.UserInputState == Enum.UserInputState.Begin and input.UserInputType == Enum.UserInputType.Touch then
				InputController.SlotRequested:Fire(slot)
			end
		end)
		weaponChips[slot] = c
	end
	new("Frame", { Name = "Gap", LayoutOrder = 10, Size = UDim2.fromOffset(4, CHIP.Y), BackgroundTransparency = 1 }, strip)
	-- One chip per gadget slot; refreshGadgets swaps the icon when the equipped gadget changes.
	for index, slot in Gadgets.SLOTS do
		local c = chip(slot, 10 + index, "", Gadgets.SlotKeys[slot].label)
		c.root.InputBegan:Connect(function(input)
			if input.UserInputState == Enum.UserInputState.Begin and input.UserInputType == Enum.UserInputType.Touch then
				selectedSlot = slot -- the GADGET hexagon uses the selected slot
			end
		end)
		gadgetChips[slot] = c
	end

	-- Keyboard hints for the first seconds after each spawn (bottom centre is free on desktop).
	-- The gadget part of the text follows the equipped gadgets (refreshGadgets).
	refs.hints = text(gui, "Hints", "RMB aim   R reload   SHIFT sprint   C crouch   SPACE jump   V melee", UDim2.fromOffset(620, 14), UDim2.new(0.5, 0, 1, -26), Vector2.new(0.5, 1), MUTED, FONT)
end

-- Touch: one compact bar at the bottom centre (health line, weapon cards with ammo, gadget cards)
-- so the middle of the screen stays clear. Desktop keeps the corner panels.
type TCard = { root: ImageButton, fill: Shape, name: TextLabel, value: TextLabel, icon: GuiObject? }
local touchWeaponCards: { [string]: TCard } = {}
local touchGadgetCards: { [string]: TCard } = {}

local function buildTouchBar(gui: ScreenGui)
	local width = CARD.X * 3 + GCARD.X * 2 + 4 * 3 + 10
	local frame, scale = holder(gui, "TouchBar", Vector2.new(width, CARD.Y + 16), Vector2.new(0.5, 1))
	refs.touchBar, refs.touchBarScale = frame, scale
	refs.tbHp = text(frame, "HP", "100", UDim2.fromOffset(28, 12), UDim2.fromOffset(0, 0), Vector2.zero, WHITE, FONT_HEAVY)
	refs.tbHp.TextXAlignment = Enum.TextXAlignment.Left
	local track: Frame = new("Frame", {
		Size = UDim2.new(1, -32, 0, 5),
		Position = UDim2.fromOffset(32, 4),
		BackgroundColor3 = Color3.fromRGB(60, 64, 74),
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, frame)
	refs.tbHpFill = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0 }, track)
	local row: Frame = new("Frame", {
		Name = "Cards",
		Size = UDim2.new(1, 0, 0, CARD.Y),
		Position = UDim2.fromOffset(0, 16),
		BackgroundTransparency = 1,
	}, frame)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 4),
	}, row)
	local function card(name: string, size: Vector2, order: number): (ImageButton, Shape)
		local root: ImageButton = new("ImageButton", {
			Name = name,
			Image = "",
			AutoButtonColor = false,
			BackgroundTransparency = 1,
			LayoutOrder = order,
			Size = UDim2.fromOffset(size.X, size.Y),
		}, row)
		return root, shape(root, "Fill", IMG.PanelFill, 1, PANEL_SLICE, UDim.new(0, 5))
	end
	local function pressed(input: InputObject): boolean
		return input.UserInputState == Enum.UserInputState.Begin and input.UserInputType == Enum.UserInputType.Touch
	end
	for index, slot in Registry.SLOTS do
		local root, fill = card(slot, CARD, index)
		local name = text(root, "Name", "", UDim2.new(1, -8, 0, 11), UDim2.new(0.5, 0, 0, 4), Vector2.new(0.5, 0), MUTED, FONT_HEAVY)
		name.ZIndex = 3
		local value = text(root, "Ammo", "", UDim2.new(1, -8, 0, 18), UDim2.new(0.5, 0, 1, -4), Vector2.new(0.5, 1), WHITE, FONT_HEAVY)
		value.ZIndex = 3
		root.InputBegan:Connect(function(input)
			if pressed(input) then
				InputController.SlotRequested:Fire(slot)
			end
		end)
		touchWeaponCards[slot] = { root = root, fill = fill, name = name, value = value, icon = nil }
	end
	new("Frame", { Name = "Gap", LayoutOrder = 10, Size = UDim2.fromOffset(6, CARD.Y), BackgroundTransparency = 1 }, row)
	for index, slot in Gadgets.SLOTS do
		local root, fill = card(slot, GCARD, 10 + index)
		local glyph = icon(root, "", 0.5, 0.4)
		local name = text(root, "Name", "", UDim2.new(1, -4, 0, 9), UDim2.new(0.5, 0, 1, -3), Vector2.new(0.5, 1), MUTED, FONT_HEAVY)
		name.ZIndex = 3
		local value = text(root, "Cooldown", "", UDim2.new(1, -6, 0, 18), UDim2.fromScale(0.5, 0.42), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
		value.ZIndex = 6
		root.InputBegan:Connect(function(input)
			if pressed(input) then
				selectedSlot = slot -- the GADGET button uses the selected slot
			end
		end)
		touchGadgetCards[slot] = { root = root, fill = fill, name = name, value = value, icon = glyph }
	end
end

-- Rebuilds the gadget chips, cards and hints from the equipped gadgets (Equipped_Gadget1/2).
local function refreshGadgets()
	for _, slot in Gadgets.SLOTS do
		local id = Gadgets.equippedId(player, slot)
		slotIds[slot] = id
		local def = if id then Gadgets.get(id) else nil
		local c = gadgetChips[slot]
		if c then
			c.icon:Destroy()
			c.icon = icon(c.root, id or "", 0.62, 0.5)
		end
		local card = touchGadgetCards[slot]
		if card then
			local old = card.icon
			if old then
				old:Destroy()
			end
			card.icon = icon(card.root, id or "", 0.5, 0.4)
			card.name.Text = if def then def.short else ""
		end
	end
	-- The GADGET button keeps a slot that holds something.
	if slotIds[selectedSlot] == nil then
		for _, slot in Gadgets.SLOTS do
			if slotIds[slot] ~= nil then
				selectedSlot = slot
				break
			end
		end
	end
	local hint = "RMB aim   R reload   SHIFT sprint   C crouch   SPACE jump   V melee"
	for _, slot in Gadgets.SLOTS do
		local id = slotIds[slot]
		local def = if id then Gadgets.get(id) else nil
		if def then
			hint ..= "   " .. Gadgets.SlotKeys[slot].label .. " " .. string.lower(def.short)
		end
	end
	refs.hints.Text = hint
	local droneSlot = Gadgets.slotOf(player, "recon_drone")
	local exitKey = if droneSlot then Gadgets.SlotKeys[droneSlot].label else "G"
	refs.droneHints.Text = "WASD move    SPACE up    CTRL down    MOUSE look    " .. exitKey .. " exit"
end

local function shortName(def: Registry.Def): string
	local name = def.displayName
	return string.upper(if def.fireMode == "Melee" then (string.match(name, "(%S+)$") or name) else name)
end

local function updatePanels()
	local h = humanoid()
	local hp = if h then math.max(0, h.Health) else 0
	local maxHp = if h and h.MaxHealth > 0 then h.MaxHealth else 100
	refs.hpValue.Text = tostring(math.ceil(hp))
	refs.hpFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
	refs.hpFill.BackgroundColor3 = if hp <= maxHp * 0.25 then RED else ORANGE

	local equipped = WeaponController.equippedSlot()
	local def, ammo, reload = WeaponController.slotInfo(equipped)
	if def and def.fireMode ~= "Melee" then
		refs.ammoCount.Text = tostring(ammo)
		refs.ammoCount.TextColor3 = if ammo <= math.floor(def.magazine / 4) then Config.Colors.Warning else WHITE
		refs.ammoMax.Text = "/ " .. def.magazine
	else
		refs.ammoCount.Text = "—"
		refs.ammoCount.TextColor3 = WHITE
		refs.ammoMax.Text = ""
	end
	refs.weaponName.Text = if def then shortName(def) else ""
	refs.weaponName.Visible = not touchUI() -- on phones the orange slot chip already says which gun
	refs.reloadFill.Size = UDim2.fromScale(reload or 0, 1)

	if touchUI() then
		refs.tbHp.Text = tostring(math.ceil(hp))
		refs.tbHpFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
		refs.tbHpFill.BackgroundColor3 = if hp <= maxHp * 0.25 then RED else ORANGE
		for slot, c in touchWeaponCards do
			local slotDef, slotAmmo, slotReload = WeaponController.slotInfo(slot :: Registry.Slot)
			local isEquipped = slot == equipped
			c.root.Visible = slotDef ~= nil
			if slotDef then
				-- Cards are narrow: first word for guns (AR-47), last for knives (TANTO).
				local full = slotDef.displayName
				c.name.Text = string.upper(if slotDef.fireMode == "Melee" then (string.match(full, "(%S+)$") or full) else (string.match(full, "^(%S+)") or full))
				if slotDef.fireMode == "Melee" then
					c.value.Text = "MELEE"
					c.value.TextColor3 = WHITE
				elseif slotReload then
					c.value.Text = "RELOAD"
					c.value.TextColor3 = ORANGE
				else
					c.value.Text = string.format("%d / %d", slotAmmo, slotDef.magazine)
					c.value.TextColor3 = if slotAmmo <= math.floor(slotDef.magazine / 4) then Config.Colors.Warning else WHITE
				end
			end
			tint(c.fill, if isEquipped then ORANGE_DIM else GRAPHITE, if isEquipped then 0.05 else 0.3)
			c.name.TextColor3 = if isEquipped then ORANGE else MUTED
		end
		for slot, c in touchGadgetCards do
			local id = slotIds[slot]
			local left = if id then GadgetController.cooldownLeft(id) else 0
			local selected = slot == selectedSlot
			c.root.Visible = id ~= nil
			c.value.Text = if left > 0 then tostring(math.ceil(left)) else ""
			tint(c.fill, if selected then ORANGE_DIM else GRAPHITE, if left > 0 then 0.5 else 0.3)
			if c.icon then
				fadeIcon(c.icon, if left > 0 then 0.75 else 0, if selected then ORANGE else WHITE)
			end
			c.name.TextColor3 = if selected then ORANGE else MUTED
		end
	end

	local showKeys = not touchUI()
	for slot, c in weaponChips do
		local slotDef = WeaponController.slotInfo(slot :: Registry.Slot)
		local isEquipped = slot == equipped
		c.root.Visible = slotDef ~= nil
		tint(c.fill, if isEquipped then ORANGE_DIM else GRAPHITE, if isEquipped then 0.05 else 0.25)
		fadeIcon(c.icon, if isEquipped then 0 else 0.3, if isEquipped then ORANGE else WHITE)
		c.key.Visible = showKeys
	end
	for slot, c in gadgetChips do
		local id = slotIds[slot]
		local left = if id then GadgetController.cooldownLeft(id) else 0
		local selected = touchUI() and slot == selectedSlot
		c.root.Visible = id ~= nil
		c.value.Text = if left > 0 then tostring(math.ceil(left)) else ""
		tint(c.fill, if selected then ORANGE_DIM else GRAPHITE, if left > 0 then 0.5 else 0.25)
		fadeIcon(c.icon, if left > 0 then 0.75 else 0, if selected then ORANGE else WHITE)
		c.key.Visible = showKeys
	end
	refs.hints.Visible = not touchUI() and os.clock() - spawnedAt < C.DesktopHintSeconds
end

-- Touch: joystick and the right cluster -----------------------------------------------------------

local function releaseStick()
	stickInput = nil
	stickValue = Vector2.zero
	InputController.setStick(Vector2.zero)
	if refs.knob then
		refs.knob.Position = UDim2.fromScale(0.5, 0.5)
	end
end

local function buildJoystick(gui: ScreenGui)
	local hit, scale = holder(gui, "Joystick", Vector2.new(JOY_HIT, JOY_HIT), Vector2.new(0, 1))
	refs.joy, refs.joyScale = hit, scale
	local area: ImageButton = new("ImageButton", {
		Name = "Area",
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	}, hit)
	-- Looks like the Roblox thumbstick the owner preferred: a light translucent ring and a dark knob.
	local baseSize = C.JoystickSize
	local base: ImageLabel = new("ImageLabel", {
		Name = "Base",
		Size = UDim2.fromOffset(baseSize, baseSize),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = if IMG.CircleFill ~= "" then 1 else 0.7,
		Image = IMG.CircleFill,
		ImageColor3 = Color3.new(0, 0, 0),
		ImageTransparency = 0.72,
	}, hit)
	if IMG.CircleFill == "" then
		round(base)
	end
	if IMG.CircleBorder ~= "" then
		new("ImageLabel", {
			Name = "Ring",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = IMG.CircleBorder,
			ImageColor3 = WHITE,
			ImageTransparency = 0.45,
		}, base)
	else
		new("UIStroke", { Color = WHITE, Transparency = 0.45, Thickness = 2 }, base)
	end
	local knob: ImageLabel = new("ImageLabel", {
		Name = "Knob",
		Size = UDim2.fromOffset(baseSize * 0.46, baseSize * 0.46),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(35, 38, 46),
		BackgroundTransparency = if IMG.CircleFill ~= "" then 1 else 0.2,
		Image = IMG.CircleFill,
		ImageColor3 = Color3.fromRGB(35, 38, 46),
		ImageTransparency = 0.2,
		ZIndex = 2,
	}, hit)
	if IMG.CircleFill == "" then
		round(knob)
	end
	if IMG.CircleBorder ~= "" then
		new("ImageLabel", {
			Name = "Ring",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = IMG.CircleBorder,
			ImageColor3 = WHITE,
			ImageTransparency = 0.55,
			ZIndex = 3,
		}, knob)
	end
	refs.knob = knob

	-- SPRINT sits above the stick, as in the first layout.
	local S = C.ButtonSize
	local sprintHolder, sprintScale = holder(gui, "SprintHolder", Vector2.new(S, S), Vector2.new(0.5, 1))
	refs.sprintHolder, refs.sprintScale = sprintHolder, sprintScale
	refs.sprint = makeButton(sprintHolder, "Sprint", S, Vector2.new(S / 2, S / 2), { "sprint" }, "SPRINT", false, false, function()
		InputController.toggleTouchSprint()
	end)

	local function track(input: InputObject)
		local center = base.AbsolutePosition + base.AbsoluteSize / 2
		local radius = math.max(1, base.AbsoluteSize.X / 2)
		local offset = Vector2.new(input.Position.X, input.Position.Y) - center
		local clamped = if offset.Magnitude > radius then offset.Unit * radius else offset
		local value = clamped / radius
		if value.Magnitude < C.JoystickDeadzone then
			value = Vector2.zero
		end
		stickValue = value
		InputController.setStick(value)
		local s = math.max(0.01, scale.Scale) -- knob offsets are in unscaled holder pixels
		knob.Position = UDim2.new(0.5, clamped.X / s, 0.5, clamped.Y / s)
	end
	area.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch and input.UserInputState == Enum.UserInputState.Begin and stickInput == nil then
			stickInput = input
			track(input)
		end
	end)
	UserInputService.TouchMoved:Connect(function(input)
		if input == stickInput then
			track(input)
		end
	end)
end

local function buildCluster(gui: ScreenGui)
	local S = C.ButtonSize
	local cluster, scale = holder(gui, "Cluster", CLUSTER, Vector2.new(1, 1))
	refs.cluster, refs.clusterScale = cluster, scale

	-- FIRE: sinks its touch; that touch turns the camera through CameraController.addLook.
	-- Arrangement the owner picked from the first layout: RELOAD and GADGET above FIRE, AIM to its
	-- left, CROUCH and JUMP below; the whole cluster hugs the right edge.
	refs.fire = makeButton(cluster, "Fire", C.FireSize, Vector2.new(160, 160), { "fire" }, nil, true, true, function(input)
		fireTouches[input] = true
		InputController.addTouchFire(input)
	end)
	refs.aim = makeButton(cluster, "Aim", S, Vector2.new(62, 160), { "aim" }, "AIM", false, false, function()
		InputController.toggleTouchAim()
	end)
	refs.reload = makeButton(cluster, "Reload", S, Vector2.new(118, 62), { "reload" }, "RELOAD", false, false, function()
		InputController.ReloadRequested:Fire()
	end)
	-- One icon per gadget; update() shows the one in the selected slot.
	refs.gadget = makeButton(cluster, "Gadget", S, Vector2.new(214, 40), Gadgets.ids(), nil, false, false, function()
		local id = slotIds[selectedSlot]
		if id then
			GadgetController.use(id)
		end
	end)
	refs.crouch = makeButton(cluster, "Crouch", S, Vector2.new(104, 252), { "crouch" }, "CROUCH", false, false, function()
		InputController.setCrouch(not InputController.isCrouching())
	end)
	refs.jump = makeButton(cluster, "Jump", S, Vector2.new(214, 252), { "jump" }, "JUMP", false, false, function()
		local h = humanoid()
		if h and h.Health > 0 then
			InputController.setCrouch(false)
			h.Jump = true
		end
	end)

	UserInputService.TouchMoved:Connect(function(input)
		if fireTouches[input] then
			CameraController.addLook(Vector2.new(input.Delta.X, input.Delta.Y))
		end
	end)
end

-- Drone layout ----------------------------------------------------------------------------------

local function bracket(parent: Instance, anchor: Vector2, position: UDim2)
	local frame = new("Frame", {
		Size = UDim2.fromOffset(26, 26),
		AnchorPoint = anchor,
		Position = position,
		BackgroundTransparency = 1,
	}, parent)
	new("Frame", {
		Size = UDim2.new(1, 0, 0, 2),
		Position = UDim2.fromScale(0, anchor.Y),
		AnchorPoint = Vector2.new(0, anchor.Y),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, frame)
	new("Frame", {
		Size = UDim2.new(0, 2, 1, 0),
		Position = UDim2.fromScale(anchor.X, 0),
		AnchorPoint = Vector2.new(anchor.X, 0),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, frame)
end

local function buildDrone(gui: ScreenGui)
	local layer = new("Frame", {
		Name = "DroneLayer",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	refs.droneLayer = layer
	bracket(layer, Vector2.new(0, 0), UDim2.fromOffset(18, 76))
	bracket(layer, Vector2.new(1, 0), UDim2.new(1, -18, 0, 76))
	bracket(layer, Vector2.new(0, 1), UDim2.new(0, 18, 1, -18))
	bracket(layer, Vector2.new(1, 1), UDim2.new(1, -18, 1, -18))
	local reticle = new("Frame", {
		Name = "Reticle",
		Size = UDim2.fromOffset(70, 52),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, layer)
	bracket(reticle, Vector2.new(0, 0), UDim2.fromOffset(0, 0))
	bracket(reticle, Vector2.new(1, 0), UDim2.fromScale(1, 0))
	bracket(reticle, Vector2.new(0, 1), UDim2.fromScale(0, 1))
	bracket(reticle, Vector2.new(1, 1), UDim2.fromScale(1, 1))
	new("Frame", {
		Size = UDim2.fromOffset(4, 4),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
	}, reticle)

	-- RECON FEED panel with the battery.
	local header, headerScale = holder(layer, "Header", Vector2.new(184, 48), Vector2.new(0, 1))
	refs.droneHeader, refs.droneHeaderScale = header, headerScale
	shape(header, "Panel", IMG.Panel, 1, PANEL_SLICE, UDim.new(0, 6))
	refs.recDot = new("Frame", {
		Size = UDim2.fromOffset(8, 8),
		Position = UDim2.fromOffset(12, 13),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = RED,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, header)
	round(refs.recDot)
	local title = text(header, "Title", "RECON FEED", UDim2.fromOffset(120, 14), UDim2.fromOffset(26, 6), Vector2.zero, WHITE, FONT_HEAVY)
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.ZIndex = 3
	local battery = text(header, "BatteryLabel", "BATTERY", UDim2.fromOffset(50, 10), UDim2.fromOffset(12, 28), Vector2.zero, MUTED, FONT_HEAVY)
	battery.TextXAlignment = Enum.TextXAlignment.Left
	battery.ZIndex = 3
	local track: Frame = new("Frame", {
		Size = UDim2.fromOffset(84, 6),
		Position = UDim2.fromOffset(64, 30),
		BackgroundColor3 = Color3.fromRGB(60, 64, 74),
		BorderSizePixel = 0,
		ZIndex = 3,
	}, header)
	refs.batteryFill = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0, ZIndex = 4 }, track)
	refs.batteryText = text(header, "Percent", "100%", UDim2.fromOffset(30, 11), UDim2.new(1, -6, 0, 27), Vector2.new(1, 0), WHITE, FONT_HEAVY)
	refs.batteryText.TextXAlignment = Enum.TextXAlignment.Right
	refs.batteryText.ZIndex = 3

	local cluster, scale = holder(layer, "DroneCluster", Vector2.new(240, 240), Vector2.new(1, 1))
	refs.droneCluster, refs.droneScale = cluster, scale
	local D = C.DroneButtonSize
	refs.up = makeButton(cluster, "Up", D, Vector2.new(182, 66), { "up" }, "UP", false, false, function(input)
		InputController.setTouchClimb(1, input)
	end)
	refs.down = makeButton(cluster, "Down", D, Vector2.new(182, 158), { "down" }, "DOWN", false, false, function(input)
		InputController.setTouchClimb(-1, input)
	end)
	refs.exit = makeButton(cluster, "Exit", C.ButtonSize, Vector2.new(92, 186), { "exit" }, "EXIT", false, false, function()
		DroneController.exit()
	end)
	refs.droneHints = text(layer, "Hints", "WASD move    SPACE up    CTRL down    MOUSE look    G exit", UDim2.fromOffset(520, 16), UDim2.new(0.5, 0, 1, -22), Vector2.new(0.5, 1), WHITE, FONT)
end

-- Layout ----------------------------------------------------------------------------------------

local function scaleFor(): number
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local short = math.min(size.X, size.Y)
	if touchUI() then
		return math.clamp(short / C.BaseShortSide, C.MinScale, C.MaxScale)
	end
	return C.DesktopScale * math.clamp(short / 800, 0.9, 1.3)
end

local function layout()
	local u = scaleFor()
	for _, key in { "hpScale", "ammoScale", "stripScale", "joyScale", "clusterScale", "droneScale", "droneHeaderScale", "sprintScale" } do
		if refs[key] then
			refs[key].Scale = u
		end
	end
	refs.touchBarScale.Scale = u * 0.92
	if touchUI() then
		-- Stick a little up from the bottom edge with SPRINT above it; the compact bar in the
		-- middle; the cluster against the right edge.
		local lift = JOY_LIFT * u
		refs.joy.Position = UDim2.new(0, 12, 1, -lift)
		refs.sprintHolder.Position = UDim2.new(0, 12 + JOY_HIT * u / 2, 1, -(lift + JOY_HIT * u + 2))
		refs.touchBar.Position = UDim2.new(0.5, 0, 1, -6)
		refs.cluster.Position = UDim2.new(1, -2, 1, -4)
		refs.droneCluster.Position = UDim2.new(1, -2, 1, -4)
		refs.droneHeader.AnchorPoint = Vector2.new(0, 1)
		refs.droneHeader.Position = UDim2.new(0, 14, 1, -(lift + JOY_HIT * u + 10))
	else
		refs.hp.Position = UDim2.new(0, 24, 1, -24)
		refs.ammo.Position = UDim2.new(1, -24, 1, -24)
		refs.strip.Position = UDim2.new(1, -24, 1, -(24 + AMMO_SIZE.Y * u + 16))
		refs.droneHeader.AnchorPoint = Vector2.new(0, 0)
		refs.droneHeader.Position = UDim2.fromOffset(16, 16)
	end
end

-- The Roblox thumbstick and jump button make way for ours while the touch layout is showing.
local function setDefaultTouchControls(enabled: boolean)
	pcall(function()
		GuiService.TouchControlsEnabled = enabled
	end)
end

-- Per frame -------------------------------------------------------------------------------------

local function update()
	local mode = InputController.mode()
	local onFoot = mode == "Foot"
	local touch = touchUI()
	local alive = WeaponController.isAlive()
	refs.hp.Visible = onFoot and not touch
	refs.ammo.Visible = onFoot and not touch
	refs.strip.Visible = onFoot and not touch
	refs.touchBar.Visible = onFoot and touch
	refs.sprintHolder.Visible = onFoot and touch
	refs.droneLayer.Visible = not onFoot
	refs.joy.Visible = touch
	refs.cluster.Visible = touch and onFoot
	refs.droneCluster.Visible = touch
	refs.droneHints.Visible = not touch
	HudController.setDroneMode(not onFoot)

	if onFoot then
		updatePanels()
	else
		refs.hints.Visible = false
		local battery = DroneController.battery()
		refs.batteryFill.Size = UDim2.fromScale(battery, 1)
		refs.batteryFill.BackgroundColor3 = if battery <= 0.25 then RED else ORANGE
		refs.batteryText.Text = string.format("%d%%", math.floor(battery * 100 + 0.5))
		refs.recDot.BackgroundTransparency = if os.clock() % 1 < 0.6 then 0 else 0.8
	end

	if touch then
		local def = WeaponController.equippedDef()
		local gun = def ~= nil and def.fireMode ~= "Melee"
		local fire: Button = refs.fire
		fire.available = alive
		fire.active = InputController.isTouchFiring()
		fire.progress = WeaponController.reloadProgress()

		local aim: Button = refs.aim
		aim.available = alive and gun
		aim.active = InputController.isTouchAim() and aim.available
		local reload: Button = refs.reload
		reload.progress = WeaponController.reloadProgress()
		reload.available = WeaponController.canReload() or reload.progress ~= nil
		local gadget: Button = refs.gadget
		local gadgetId = slotIds[selectedSlot]
		local gadgetDef = if gadgetId then Gadgets.get(gadgetId) else nil
		local left = if gadgetId then GadgetController.cooldownLeft(gadgetId) else 0
		showIcon(gadget, if left > 0 then nil else gadgetId)
		gadget.available = alive and gadgetDef ~= nil and left <= 0
		gadget.active = gadgetId ~= nil and GadgetController.isActive(gadgetId) -- decoy standing, cloak running
		gadget.progress = if left > 0 and gadgetDef then 1 - left / gadgetDef.cooldown else nil
		gadget.badge.Visible = left > 0
		gadget.badge.Text = tostring(math.ceil(left))
		local jump: Button = refs.jump
		jump.available = alive
		if jump.pressed and alive then
			local h = humanoid()
			if h then
				h.Jump = true -- held JUMP keeps hopping, like the default button
			end
		end
		local crouch: Button = refs.crouch
		crouch.available = alive
		crouch.active = InputController.isCrouching()
		local sprint: Button = refs.sprint
		sprint.available = alive
		sprint.active = InputController.isSprintHeld()
		refs.up.active = InputController.droneVertical() > 0
		refs.down.active = InputController.droneVertical() < 0
	end
	for _, b in buttons do
		if b.pressed and (b.pressed.UserInputState == Enum.UserInputState.End or b.pressed.UserInputState == Enum.UserInputState.Cancel) then
			b.pressed = nil
		end
		paint(b)
	end
end

-- Moves the character from our joystick, after the default control script has run.
local function stickStep()
	if not touchUI() or InputController.mode() ~= "Foot" then
		return
	end
	local moving = stickValue.Magnitude > 0
	if moving or stickWasMoving then
		player:Move(Vector3.new(stickValue.X, 0, stickValue.Y), true)
	end
	stickWasMoving = moving
end

function ControlsController.start()
	local gui: ScreenGui = new("ScreenGui", {
		Name = "BlacklineControls",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 6,
	})
	refs.gui = gui
	buildPanels(gui)
	buildTouchBar(gui)
	buildJoystick(gui)
	buildCluster(gui)
	buildDrone(gui)
	refreshGadgets()
	for _, slot in Gadgets.SLOTS do
		player:GetAttributeChangedSignal("Equipped_" .. slot):Connect(refreshGadgets)
	end
	gui.Parent = player:WaitForChild("PlayerGui")

	local function refreshMode()
		setDefaultTouchControls(not touchUI())
		layout()
	end
	refreshMode()
	-- Touch laptops, tablets with keyboards and Chromebooks switch layouts with the last input.
	UserInputService.LastInputTypeChanged:Connect(function(kind)
		local wasTouch = lastTouch
		if kind == Enum.UserInputType.Touch then
			lastTouch = touchCapable
		elseif kind == Enum.UserInputType.Keyboard or kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.MouseMovement then
			lastTouch = false
		end
		if lastTouch ~= wasTouch then
			refreshMode()
		end
	end)
	local function watchCamera()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(layout)
		end
		layout()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()

	local function release(input: InputObject)
		for _, b in buttons do
			if b.pressed == input then
				b.pressed = nil
			end
		end
		fireTouches[input] = nil
		if input == stickInput then
			releaseStick()
		end
	end
	UserInputService.InputEnded:Connect(release)
	UserInputService.TouchEnded:Connect(release)
	-- Mode changes, the Roblox menu and respawns clear held inputs in InputController; drop the
	-- pressed looks, the FIRE touches and the stick with them so nothing appears stuck.
	local function releaseAll()
		for _, b in buttons do
			b.pressed = nil
		end
		table.clear(fireTouches)
		CameraController.clearLook()
		releaseStick()
	end
	InputController.ModeChanged:Connect(releaseAll)
	GuiService.MenuOpened:Connect(releaseAll)
	player.CharacterAdded:Connect(function()
		spawnedAt = os.clock()
		releaseAll()
	end)
	RunService:BindToRenderStep("BlacklineStick", Enum.RenderPriority.Input.Value + 1, stickStep)
	RunService.RenderStepped:Connect(update)
end

return ControlsController
