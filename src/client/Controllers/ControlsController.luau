--!strict
-- Player controls UI (docs/blackline/EQUIPMENT_SPEC.md sections 2 and 4; targets
-- docs/blackline/reference/ui_gameplay_hud.png and ui_button_icons.png).
--   Every platform, on foot:
--     * bottom centre: the health bar ("+ 100 / 100") over the four-slot quickbar (Primary,
--       Secondary, Melee, Gadget; icon, short name, key number on desktop). The active slot has an
--       orange border, an orange underline and a check mark. Equipped_Gadget2, when set, shows as a
--       smaller fifth chip (quick use, key Q). Taps and keys 1-4 fire InputController.SlotRequested
--       ("Gadget" for slot 4); the fifth chip uses Gadget2 at once.
--     * the ammo panel "magazine / reserve" bottom right (a gadget in hand shows its cooldown);
--     * the melee power diamond (only while MeleeAbilityController.state().id ~= nil) beside FIRE on
--       touch, beside the ammo panel on desktop (key E). Colour per power (Config.Hud), states READY /
--       WINDUP (a ring sweeps clockwise round the diamond) / ACTIVE (glows) / COOLDOWN (dim, the ring
--       recharges, seconds left). A finished cooldown pulses the diamond (Config.MeleeButtons). With
--       no PowerRing sprite the border fills bottom to top instead.
--     * Desktop shows key hints (slot numbers, E, a hint line for the first seconds after a spawn).
--   Touch, on foot: our own joystick (styled like the Roblox one, a little up from the bottom; full
--     forward sprints by itself) with a small SPRINT button to its right; round action buttons on
--     the right: FIRE (large, orange ring), JUMP and AIM above it at the edge, RELOAD and CROUCH
--     around it, MELEE (a quick strike, match only) left of CROUCH, the power diamond left of FIRE.
--     The Roblox thumbstick and jump are switched off. Desktop's quick strike is V.
--   FIRE sinks its touch and turns the camera itself (CameraController.addLook), so the shots
--     follow the thumb, and a second finger dragging open screen still pans the default camera.
--     Several fingers can hold FIRE. Every control acts only on a touch that starts on it, so a
--     drag across never triggers one, and greyed-out controls ignore presses.
--   Drone: the combat UI hides; a RECON FEED panel with the battery, a reticle, the joystick, and
--     UP / DOWN / EXIT (touch) or key hints (keyboard) show instead.
-- Data: WeaponController.quickbar() / activeSlot() (EQUIPMENT_SPEC.md section 2) when present, else
-- the older WeaponController.slotInfo API plus GadgetController cooldowns. Sprites come from
-- Config.Controls.Images (RoundButton / RoundButtonRing / PowerDiamond / PowerDiamondGlow / SlotCard /
-- ItemIcons); with no ids, plain rounded shapes stand in. The wallet, cart, podium and score plate
-- live in HudController.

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
local SwingController = require(script.Parent.SwingController)
local SwimController = require(script.Parent.SwimController)

local player = Players.LocalPlayer

local ControlsController = {}

local C = Config.Controls
local H = Config.Hud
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
local GREEN = Color3.fromRGB(110, 214, 92)
local TRACK = Color3.fromRGB(60, 64, 74)
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack

-- Base layout (pixels before UIScale). Touch cluster coordinates are inside a CLUSTER-sized box
-- anchored to the bottom-right of the safe area.
local CLUSTER = Vector2.new(260, 290)
local FIRE_CENTER = Vector2.new(200, 194)
local JUMP_CENTER = Vector2.new(228, 100)
local AIM_CENTER = Vector2.new(228, 34)
local RELOAD_CENTER = Vector2.new(160, 72)
local CROUCH_CENTER = Vector2.new(108, 124)
local POWER_CENTER = Vector2.new(100, 202) -- the diamond, left of FIRE
-- MELEE, left of CROUCH (11 px gap at size 60): above the diamond's left corner, and high enough to
-- stay clear of the quickbar and the HUD's Core line at 667x375 and 844x390.
local MELEE_CENTER = Vector2.new(40, 124)
local CLUSTER_RIGHT = 2 -- pixels from the safe area's right edge
local CLUSTER_BOTTOM = 4
local JOY_HIT = 126
local JOY_LIFT = 30 -- the stick sits a little up from the bottom edge, where thumbs rest
local JOY_LEFT = 12
local CARD = H.SlotCard
local CHIP = H.SlotChip
local CARD_GAP = 4
local HEALTH_H = 14
local STATUS_H = 12 -- the "Recovering" / medkit "+N HP" line above the health bar
-- Four cards, the 2 px gap frame and the chip: six list items, five paddings.
local QUICK_W = CARD.X * 4 + CARD_GAP * 5 + 2 + CHIP
local QUICK_H = STATUS_H + HEALTH_H + 4 + CARD.Y
local HEAL_GREEN = Color3.fromRGB(80, 230, 150)
local TRAIL = Color3.fromRGB(255, 214, 196) -- the trailing "damage taken" segment
local QUICK_BOTTOM_TOUCH = 6
local QUICK_BOTTOM_DESKTOP = 24
local HOME_BAR_ALLOWANCE = 20 -- touch: the device bottom safe inset the full-screen HUD can't see
local AMMO_SIZE = Vector2.new(120, 34)
local POWER = H.PowerSize
local MB = Config.MeleeButtons
local SPRINT = H.SprintSize
local QUICK_SLOTS = { "Primary", "Secondary", "Melee", "Gadget" }
local SLOT_KEYS: { [string]: string } = { Primary = "1", Secondary = "2", Melee = "3", Gadget = "4" }

type Shape = { image: ImageLabel, usesImage: boolean }

type Button = {
	root: ImageButton,
	fill: Shape,
	border: ImageLabel?,
	stroke: UIStroke?,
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

type Card = {
	slot: string,
	root: ImageButton,
	fill: Shape,
	stroke: UIStroke,
	underline: Frame,
	check: Frame,
	iconHolder: Frame,
	icon: GuiObject?,
	iconKey: string,
	name: TextLabel,
	key: TextLabel,
	value: TextLabel,
	count: TextLabel, -- medkit charges (hidden for other items)
}

type QuickEntry = {
	slot: string,
	id: string?,
	name: string,
	ammo: number?,
	reserve: number?,
	active: boolean,
	cooldownLeft: number?,
	cooldownTotal: number?,
}

type PowerStage = "none" | "ready" | "windup" | "active" | "cooldown"
type PowerState = {
	id: string,
	name: string?,
	stage: PowerStage,
	cooldownLeft: number,
	cooldownTotal: number,
	windupLeft: number,
}

local touchCapable = UserInputService.TouchEnabled
local lastTouch = touchCapable and not UserInputService.KeyboardEnabled
local buttons: { Button } = {}
local refs: { [string]: any } = {}
local cards: { [string]: Card } = {}
local fireTouches: { [InputObject]: boolean } = {}
local stickInput: InputObject? = nil
local stickValue = Vector2.zero
local stickWasMoving = false
local spawnedAt = os.clock()
local powerInput: InputObject? = nil
local powerIconId = ""
local windupFrom = 0 -- windupLeft when the current windup started (for the fill)
local lastStage: PowerStage = "none"
local pulseAt = -math.huge -- os.clock() when the last cooldown ended (READY pulse)
-- Health bar extras (HEALTH_PROGRESSION_SPEC.md section 1).
local trailFrom = 0 -- HP the trailing "damage taken" segment reaches back to
local trailAt = -math.huge -- os.clock() of the last drop
local lastHp: number? = nil
local lastHpCharacter: Model? = nil

local function touchUI(): boolean
	return touchCapable and lastTouch
end

local function finite(value: any): number?
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return nil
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
	Gadget = "grenade",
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
	if kind == "fire" then
		-- A bolt: three slanted strokes.
		bar(box, 0.62, 0.12, 0.5, 0.5, -20)
		bar(box, 0.36, 0.1, 0.32, 0.3, -20)
		bar(box, 0.36, 0.1, 0.68, 0.7, -20)
	elseif kind == "aim" then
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
	elseif kind == "recon_pulse" then
		-- Sonar: a source dot and two rings spreading from it.
		dot(box, 0.16, 0.24, 0.5)
		ring(box, 0.5, 1.5, 0.36, 0.5)
		ring(box, 0.84, 1.5, 0.44, 0.5)
	elseif kind == "kinetic_barrier" then
		-- A shield plate.
		round(bar(box, 0.56, 0.7, 0.5, 0.5), UDim.new(0.3, 0))
	elseif kind == "emp_overcharge" then
		-- A bolt inside a ring.
		ring(box, 0.8, 2)
		bar(box, 0.46, 0.1, 0.5, 0.5, -60)
	elseif kind == "warp_grapple" then
		-- A tether line and its hook.
		bar(box, 0.78, 0.08, 0.46, 0.54, -40)
		ring(box, 0.3, 2, 0.78, 0.24)
	elseif kind == "jump" or kind == "up" then
		chevron(box, "up", 0.5, 0.36, 0.7)
		chevron(box, "up", 0.5, 0.62, 0.7)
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
	elseif kind == "Melee" or kind == "melee" then
		bar(box, 0.8, 0.12, 0.5, 0.5, -35)
	else
		-- Any other gadget: a grenade body and its lever.
		ring(box, 0.56, 2.5, 0.5, 0.58)
		bar(box, 0.3, 0.1, 0.56, 0.22)
	end
end

local function fallbackGroup(parent: Instance, kind: string, size: UDim2, position: UDim2, color: Color3?): CanvasGroup
	local box: CanvasGroup = new("CanvasGroup", {
		Name = "Icon_" .. kind,
		Size = size,
		SizeConstraint = Enum.SizeConstraint.RelativeYY,
		Position = position,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		GroupColor3 = color or WHITE,
		ZIndex = 4,
	}, parent)
	drawFallback(box, kind)
	return box
end

local function icon(parent: Instance, kind: string, size: number, y: number, color: Color3?): GuiObject
	-- Gadgets name their own sprite (Gadgets.iconId); an empty id draws the fallback shape.
	local sprite: string? = IMG.Icons[ICON_SPRITE[kind] or kind]
	local id = if Gadgets.get(kind) then Gadgets.iconId(kind) else (sprite or "")
	if id ~= "" then
		local image: ImageLabel = new("ImageLabel", {
			Name = "Icon_" .. kind,
			Size = UDim2.fromScale(size, size),
			SizeConstraint = Enum.SizeConstraint.RelativeYY,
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
	return fallbackGroup(parent, kind, UDim2.fromScale(size, size), UDim2.fromScale(0.5, y), color)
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

-- The icon for a quickbar slot: Images.ItemIcons[id] (rendered from the real model), else the
-- gadget's own sprite, else the generic rifle / pistol / knife / grenade icon, else a drawn shape.
-- Returns the asset id ("" = draw) and the fallback kind to draw.
local function slotIcon(slot: string, id: string?): (string, string)
	local itemIcons: { [string]: string } = IMG.ItemIcons
	local item = if id then itemIcons[id] else nil
	if item and item ~= "" then
		return item, slot
	end
	if slot == "Gadget" or slot == "Gadget2" then
		local own = if id and Gadgets.get(id) then Gadgets.iconId(id) else ""
		if own ~= "" then
			return own, id or "Gadget"
		end
		local generic: string? = IMG.Icons.gadget or IMG.Icons.grenade
		return generic or "", id or "Gadget"
	end
	local def = if id then Registry.get(id) else nil
	local kind = if def then def.slot else slot
	local generic: string? = IMG.Icons[ICON_SPRITE[kind] or "rifle"]
	return generic or "", kind
end

-- Buttons ---------------------------------------------------------------------------------------

-- A round action button (ui_button_icons.png): a dark translucent disc with a white icon and a small
-- label; RoundButton / RoundButtonRing sprites when uploaded, else the circle sprites, else a
-- rounded frame with a stroke. `accent` gives the orange ring (FIRE).
local function makeButton(parent: Instance, name: string, size: number, center: Vector2, kinds: { string }, caption: string?, accent: boolean, onPress: (InputObject) -> ()): Button
	local root: ImageButton = new("ImageButton", {
		Name = name,
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(center.X, center.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
	}, parent)
	local fillId = if IMG.RoundButton ~= "" then IMG.RoundButton else IMG.CircleFill
	local fill = shape(root, "Fill", fillId, 1, nil, UDim.new(0.5, 0))
	local gradient: UIGradient = new("UIGradient", { Rotation = -90 }, fill.image)
	local borderId = if IMG.RoundButtonRing ~= "" then IMG.RoundButtonRing else IMG.CircleBorder
	local border: ImageLabel? = nil
	local stroke: UIStroke? = nil
	if borderId ~= "" then
		border = new("ImageLabel", {
			Name = "Border",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = borderId,
			ImageColor3 = if accent then ORANGE else BORDER,
			ZIndex = 2,
		}, root)
	end
	if accent or borderId == "" then
		-- FIRE's ring is a thick orange stroke on top of (or instead of) the ring sprite.
		stroke = new("UIStroke", {
			Color = if accent then ORANGE else BORDER,
			Transparency = if accent then 0 else 0.35,
			Thickness = if accent then 4 else 1.5,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, fill.image)
	end
	local scale: UIScale = new("UIScale", {}, root)
	local icons: { [string]: GuiObject } = {}
	for index, kind in kinds do
		local i = icon(root, kind, if caption then 0.4 else 0.5, if caption then 0.4 else 0.5, WHITE)
		i.Visible = index == 1
		icons[kind] = i
	end
	local label: TextLabel? = nil
	if caption then
		label = text(root, "Caption", caption, UDim2.fromScale(0.66, 0.15), UDim2.fromScale(0.5, 0.76), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
		label.ZIndex = 4
	end
	local badge = text(root, "Badge", "", UDim2.fromScale(0.6, 0.34), UDim2.fromScale(0.5, 0.48), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	badge.ZIndex = 5
	badge.Visible = false
	local button: Button = {
		root = root,
		fill = fill,
		border = border,
		stroke = stroke,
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

local function sequence(progress: number?, base: Color3, filled: Color3?): ColorSequence
	if progress == nil then
		return ColorSequence.new(base)
	end
	local p = math.clamp(progress, 0.002, 0.996)
	local f = filled or FILL
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, f),
		ColorSequenceKeypoint.new(p, f),
		ColorSequenceKeypoint.new(p + 0.002, base),
		ColorSequenceKeypoint.new(1, base),
	})
end

-- States: normal (graphite), pressed (lighter, shrinks), active (orange), unavailable (dimmed).
local function paint(b: Button)
	local pressed = b.pressed ~= nil and b.available
	local lit = b.active
	local fillColor = if lit then (if pressed then ORANGE_PRESSED else ORANGE)
		elseif pressed then GRAPHITE_PRESSED
		else GRAPHITE
	-- The fill is white (sprite) or a white frame; the gradient carries the colour and progress.
	b.gradient.Color = sequence(b.progress, fillColor)
	tint(b.fill, WHITE, if not b.available then C.DisabledTransparency elseif lit then 0.08 else C.ButtonTransparency)
	if b.border then
		b.border.ImageColor3 = if b.accent or lit then ORANGE else BORDER
		b.border.ImageTransparency = if b.available then 0.15 else 0.55
	end
	if b.stroke and not b.accent then
		b.stroke.Color = if lit then ORANGE else BORDER
	end
	b.scale.Scale = if pressed then 0.9 else 1
	local fade = if b.available then 0 else 0.55
	for _, target in b.icons do
		fadeIcon(target, fade, WHITE)
	end
	if b.label then
		b.label.TextTransparency = fade
	end
end

local function humanoid(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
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

-- Data ------------------------------------------------------------------------------------------

local weaponApi: any = WeaponController

local function hasQuickbarApi(): boolean
	return typeof(weaponApi.quickbar) == "function"
end

local function shortName(def: Registry.Def): string
	local full = def.displayName
	-- Cards are narrow: first word for guns (SG-12), last for knives (TANTO).
	return string.upper(if def.fireMode == "Melee" then (string.match(full, "(%S+)$") or full) else (string.match(full, "^(%S+)") or full))
end

-- The short card label for an item: SG-12 / SIDEKICK-style weapon names, the gadget's own short
-- label; quickbar() reports full display names ("SG-12 Breaker"), which don't fit a 56 px card.
local function shortLabel(id: string?, fallback: string): string
	local def = if id then Registry.get(id) else nil
	if def then
		return shortName(def)
	end
	local gadget = if id then Gadgets.get(id) else nil
	if gadget then
		return string.upper(gadget.short)
	end
	return string.upper(fallback)
end

-- The four quickbar entries by slot: WeaponController.quickbar() when it exists and answers,
-- else built from the older slotInfo API and the gadget attributes.
local function readQuickbar(): { [string]: QuickEntry }
	local out: { [string]: QuickEntry } = {}
	if hasQuickbarApi() then
		local ok, list = pcall(weaponApi.quickbar)
		if ok and typeof(list) == "table" then
			for _, raw in list do
				if typeof(raw) == "table" and typeof(raw.slot) == "string" then
					local rawId = raw.id
					local id: string? = if typeof(rawId) == "string" and rawId ~= "" then rawId else nil
					local name = raw.name
					out[raw.slot] = {
						slot = raw.slot,
						id = id,
						name = shortLabel(id, if typeof(name) == "string" then name else ""),
						ammo = finite(raw.ammo),
						reserve = finite(raw.reserve),
						active = raw.active == true,
						cooldownLeft = finite(raw.cooldownLeft),
						cooldownTotal = finite(raw.cooldownTotal),
					}
				end
			end
			if next(out) ~= nil then
				return out
			end
		end
	end
	local equipped = WeaponController.equippedSlot()
	for _, slot in Registry.SLOTS do
		local def, ammo = WeaponController.slotInfo(slot)
		out[slot] = {
			slot = slot,
			id = if def then def.id else nil,
			name = if def then shortName(def) else "",
			ammo = if def and def.fireMode ~= "Melee" then ammo else nil,
			reserve = nil,
			active = slot == equipped,
			cooldownLeft = nil,
			cooldownTotal = nil,
		}
	end
	local gadgetId = Gadgets.equippedId(player, "Gadget1")
	local gadgetDef = if gadgetId then Gadgets.get(gadgetId) else nil
	out.Gadget = {
		slot = "Gadget",
		id = gadgetId,
		name = if gadgetDef then string.upper(gadgetDef.short) else "",
		ammo = nil,
		reserve = nil,
		active = false,
		cooldownLeft = if gadgetId then GadgetController.cooldownLeft(gadgetId) else nil,
		cooldownTotal = if gadgetDef then gadgetDef.cooldown else nil,
	}
	return out
end

-- The slot in hand: WeaponController.activeSlot() when present, else the quickbar's active entry,
-- else the old equippedSlot().
local function activeSlot(entries: { [string]: QuickEntry }): string
	if typeof(weaponApi.activeSlot) == "function" then
		local ok, slot = pcall(weaponApi.activeSlot)
		if ok and typeof(slot) == "string" then
			return slot
		end
	end
	for slot, entry in entries do
		if entry.active then
			return slot
		end
	end
	return WeaponController.equippedSlot()
end

local function gadgetCooldown(entry: QuickEntry?): (number, number)
	if entry == nil or entry.id == nil then
		return 0, 0
	end
	local id = entry.id :: string
	local left = entry.cooldownLeft or GadgetController.cooldownLeft(id)
	local def = Gadgets.get(id)
	local total = entry.cooldownTotal or (if def then def.cooldown else 0)
	return math.max(0, left), math.max(0, total)
end

-- MeleeAbilityController (another builder's module; may not exist yet), required lazily.
local abilityModule: any = nil -- false once it failed to load

local STAGES: { [string]: PowerStage } = { none = "none", ready = "ready", windup = "windup", active = "active", cooldown = "cooldown" }

local function powerState(): PowerState?
	if abilityModule == nil then
		local module = script.Parent:FindFirstChild("MeleeAbilityController")
		if module == nil or not module:IsA("ModuleScript") then
			return nil
		end
		local ok, result = pcall(require, module)
		abilityModule = if ok and typeof(result) == "table" then result else false
		if not ok then
			warn("[Controls] MeleeAbilityController failed to load: " .. tostring(result))
		end
	end
	if abilityModule == false then
		return nil
	end
	local fn = abilityModule.state
	if typeof(fn) ~= "function" then
		return nil
	end
	local ok, raw = pcall(fn)
	if not ok or typeof(raw) ~= "table" then
		return nil
	end
	local id = raw.id
	if typeof(id) ~= "string" or id == "" then
		return nil
	end
	local name = raw.name
	local stage: PowerStage = STAGES[tostring(raw.stage)] or "none"
	return {
		id = id,
		name = if typeof(name) == "string" and name ~= "" then name else nil,
		stage = stage,
		cooldownLeft = math.max(0, finite(raw.cooldownLeft) or 0),
		cooldownTotal = math.max(0, finite(raw.cooldownTotal) or 0),
		windupLeft = math.max(0, finite(raw.windupLeft) or 0),
	}
end

local function inMatchOnFoot(): boolean
	return InputController.mode() == "Foot" and InputController.inMatch()
end

-- Quickbar: health bar over four slot cards and the Gadget2 chip -------------------------------------

-- slot_card.png is 96x72 with SliceCenter [14, 14, 82, 58] (assets/ui/blackline/manifest.json); the
-- PanelFill fallback is the 96x48 panel sprite (16, 16, 80, 32).
local CARD_SLICE = if IMG.SlotCard ~= "" then Rect.new(14, 14, 82, 58) else Rect.new(16, 16, 80, 32)

local function drawCheck(parent: Instance): Frame
	local badge: Frame = new("Frame", {
		Name = "Check",
		Size = UDim2.fromOffset(14, 14),
		Position = UDim2.new(1, 3, 0, -3),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = ORANGE,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 7,
	}, parent)
	round(badge)
	local tick1 = bar(badge, 0.32, 0.14, 0.36, 0.58, 45)
	local tick2 = bar(badge, 0.56, 0.14, 0.58, 0.48, -50)
	tick1.ZIndex = 8
	tick2.ZIndex = 8
	return badge
end

local function makeCard(row: Instance, slot: string, size: Vector2, order: number, onPress: () -> ()): Card
	local root: ImageButton = new("ImageButton", {
		Name = slot,
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		LayoutOrder = order,
		Size = UDim2.fromOffset(size.X, size.Y),
	}, row)
	local fillId = if IMG.SlotCard ~= "" then IMG.SlotCard else IMG.PanelFill
	local fill = shape(root, "Fill", fillId, 1, CARD_SLICE, UDim.new(0, 6))
	local stroke: UIStroke = new("UIStroke", {
		Color = ORANGE,
		Thickness = 2,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Enabled = false,
	}, fill.image)
	local underline: Frame = new("Frame", {
		Name = "Underline",
		Size = UDim2.new(0.6, 0, 0, 3),
		Position = UDim2.new(0.5, 0, 1, -2),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = ORANGE,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 6,
	}, root)
	local iconHolder: Frame = new("Frame", {
		Name = "IconHolder",
		Size = UDim2.new(1, -8, 0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 4),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, root)
	local name = text(root, "Name", "", UDim2.new(1, -6, 0, 11), UDim2.new(0.5, 0, 1, -6), Vector2.new(0.5, 1), WHITE, FONT_HEAVY)
	name.ZIndex = 5
	new("UITextSizeConstraint", { MaxTextSize = 11 }, name)
	local key = text(root, "Key", SLOT_KEYS[slot] or "", UDim2.fromOffset(10, 10), UDim2.fromOffset(3, 2), Vector2.zero, MUTED, FONT_HEAVY)
	key.ZIndex = 5
	local value = text(root, "Cooldown", "", UDim2.new(1, -8, 0, 18), UDim2.fromScale(0.5, 0.36), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	value.ZIndex = 6
	-- Medkit charges, at the icon's lower right (clear of the active check badge).
	local count = text(root, "Count", "", UDim2.fromOffset(14, 12), UDim2.new(1, -3, 0, 15), Vector2.new(1, 0), WHITE, FONT_HEAVY)
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.TextStrokeTransparency = 0.3
	count.ZIndex = 7
	count.Visible = false
	local card: Card = {
		slot = slot,
		root = root,
		fill = fill,
		stroke = stroke,
		underline = underline,
		check = drawCheck(root),
		iconHolder = iconHolder,
		icon = nil,
		iconKey = "",
		name = name,
		key = key,
		value = value,
		count = count,
	}
	root.InputBegan:Connect(function(input: InputObject)
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1 then
			onPress()
		end
	end)
	return card
end

-- Swaps a card's icon when its item changes.
local function setCardIcon(card: Card, id: string?)
	local asset, kind = slotIcon(card.slot, id)
	local key = (id or "") .. "|" .. asset .. "|" .. kind
	if key == card.iconKey then
		return
	end
	card.iconKey = key
	local old = card.icon
	if old then
		old:Destroy()
	end
	if id == nil then
		card.icon = nil
		return
	end
	if asset ~= "" then
		local image: ImageLabel = new("ImageLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = asset,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 4,
		}, card.iconHolder)
		card.icon = image
	else
		card.icon = fallbackGroup(card.iconHolder, kind, UDim2.fromScale(1, 1), UDim2.fromScale(0.5, 0.5), WHITE)
	end
end

local function buildQuickbar(gui: ScreenGui)
	local frame, scale = holder(gui, "Quickbar", Vector2.new(QUICK_W, QUICK_H), Vector2.new(0.5, 1))
	refs.quick, refs.quickScale = frame, scale

	-- Health: "+ 100 / 100" and the bar, as wide as the four cards.
	local health: Frame = new("Frame", {
		Name = "Health",
		Size = UDim2.fromOffset(CARD.X * 4 + CARD_GAP * 3, HEALTH_H),
		Position = UDim2.new(0.5, 0, 0, STATUS_H),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
	}, frame)
	refs.health = health
	local plus = text(health, "Plus", "+", UDim2.fromOffset(12, HEALTH_H), UDim2.fromOffset(0, 0), Vector2.zero, WHITE, FONT_HEAVY)
	plus.TextXAlignment = Enum.TextXAlignment.Left
	refs.hpText = text(health, "Value", "100 / 100", UDim2.fromOffset(60, 12), UDim2.new(0, 14, 0.5, 0), Vector2.new(0, 0.5), WHITE, FONT_HEAVY)
	refs.hpText.TextXAlignment = Enum.TextXAlignment.Left
	local track: Frame = new("Frame", {
		Name = "Track",
		Size = UDim2.new(1, -80, 0, 6),
		Position = UDim2.new(1, 0, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundColor3 = TRACK,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
	}, health)
	round(track, UDim.new(0, 3))
	-- The trailing "damage taken" segment sits behind the fill and fades after a hit.
	refs.hpTrail = new("Frame", { Name = "Trail", Size = UDim2.fromScale(0, 1), BackgroundColor3 = TRAIL, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 1 }, track)
	round(refs.hpTrail, UDim.new(0, 3))
	refs.hpFill = new("Frame", { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0, ZIndex = 2 }, track)
	round(refs.hpFill, UDim.new(0, 3))

	-- Status line above the bar: "Recovering · +5 HP/s", or a medkit progress ring and "+N HP".
	local status: Frame = new("Frame", {
		Name = "HealthStatus",
		Size = UDim2.new(1, 0, 0, STATUS_H),
		Position = UDim2.fromOffset(0, -STATUS_H),
		BackgroundTransparency = 1,
	}, health)
	refs.regenLabel = text(status, "Recovering", string.format("Recovering · +%d HP/s", Config.Health.RegenPerSecond), UDim2.new(1, 0, 0, 11), UDim2.new(0, 0, 0.5, 0), Vector2.new(0, 0.5), HEAL_GREEN, FONT_HEAVY)
	refs.regenLabel.TextXAlignment = Enum.TextXAlignment.Left
	refs.regenLabel.TextStrokeTransparency = 0.5
	refs.regenLabel.Visible = false
	-- Progress ring: two clipped halves of a stroked circle, each revealed by a hard-edged gradient
	-- rotated with the progress (right half 0..50%, left half 50..100%, clockwise from 12 o'clock).
	local RING = 11
	local ring: Frame = new("Frame", {
		Name = "HealRing",
		Size = UDim2.fromOffset(RING, RING),
		Position = UDim2.new(0, 1, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
	}, status)
	local back: Frame = new("Frame", { Name = "Back", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, ring)
	round(back)
	new("UIStroke", { Color = TRACK, Thickness = 2, Transparency = 0.2 }, back)
	local reveal = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0),
		NumberSequenceKeypoint.new(0.5, 0),
		NumberSequenceKeypoint.new(0.501, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	local function half(name: string, x: number): UIGradient
		local clip: Frame = new("Frame", {
			Name = name,
			Size = UDim2.fromScale(0.5, 1),
			Position = UDim2.fromScale(x, 0),
			BackgroundTransparency = 1,
			ClipsDescendants = true,
		}, ring)
		local circle: Frame = new("Frame", {
			Size = UDim2.fromScale(2, 1),
			Position = UDim2.fromScale(-2 * x, 0),
			BackgroundTransparency = 1,
		}, clip)
		round(circle)
		local stroke: UIStroke = new("UIStroke", { Color = HEAL_GREEN, Thickness = 2 }, circle)
		return new("UIGradient", { Transparency = reveal, Rotation = 0 }, stroke)
	end
	refs.healRing = ring
	refs.healRight = half("Right", 0.5)
	refs.healLeft = half("Left", 0)
	refs.healLabel = text(status, "HealAmount", "+0 HP", UDim2.new(1, -(RING + 6), 0, 11), UDim2.new(0, RING + 5, 0.5, 0), Vector2.new(0, 0.5), HEAL_GREEN, FONT_HEAVY)
	refs.healLabel.TextXAlignment = Enum.TextXAlignment.Left
	refs.healLabel.TextStrokeTransparency = 0.5
	refs.healLabel.Visible = false

	local row: Frame = new("Frame", {
		Name = "Cards",
		Size = UDim2.new(1, 0, 0, CARD.Y),
		Position = UDim2.fromOffset(0, STATUS_H + HEALTH_H + 4),
		BackgroundTransparency = 1,
	}, frame)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, CARD_GAP),
	}, row)
	for index, slot in QUICK_SLOTS do
		cards[slot] = makeCard(row, slot, CARD, index, function()
			if not inMatchOnFoot() then
				return
			end
			if slot == "Gadget" and not hasQuickbarApi() then
				-- Older combat core: no prepared-gadget slot yet, so the card uses the gadget.
				GadgetController.useSlot("Gadget1")
				return
			end
			InputController.SlotRequested:Fire(slot)
		end)
	end
	new("Frame", { Name = "Gap", LayoutOrder = 10, Size = UDim2.fromOffset(2, CARD.Y), BackgroundTransparency = 1 }, row)
	-- Gadget2: a smaller quick-use chip (key Q).
	local chip = makeCard(row, "Gadget2", Vector2.new(CHIP, CHIP), 11, function()
		if inMatchOnFoot() then
			GadgetController.useSlot("Gadget2")
		end
	end)
	chip.key.Text = Gadgets.SlotKeys.Gadget2.label
	chip.name.Visible = false
	chip.iconHolder.Size = UDim2.new(1, -12, 1, -12)
	chip.iconHolder.Position = UDim2.fromScale(0.5, 0.5)
	chip.iconHolder.AnchorPoint = Vector2.new(0.5, 0.5)
	chip.value.Position = UDim2.fromScale(0.5, 0.5)
	cards.Gadget2 = chip

	-- Keyboard hints for the first seconds after each spawn (under the quickbar on desktop).
	refs.hints = text(gui, "Hints", "", UDim2.new(1, -40, 0, 14), UDim2.new(0.5, 0, 1, -5), Vector2.new(0.5, 1), MUTED, FONT)
	refs.hints.TextScaled = false
	refs.hints.TextSize = 12
	refs.hints.TextTruncate = Enum.TextTruncate.AtEnd
end

-- Ammo panel: "magazine / reserve" ---------------------------------------------------------------

local PANEL_SLICE = Rect.new(16, 16, 80, 32)

local function buildAmmo(gui: ScreenGui)
	local ammo, scale = holder(gui, "Ammo", AMMO_SIZE, Vector2.new(1, 1))
	refs.ammo, refs.ammoScale = ammo, scale
	shape(ammo, "Panel", IMG.Panel, 1, PANEL_SLICE, UDim.new(0, 6))
	local bullets = icon(ammo, "fire", 0.5, 0.5, WHITE)
	if IMG.Icons.bullet and IMG.Icons.bullet ~= "" then
		bullets.Position = UDim2.new(0, 18, 0.5, 0)
	else
		bullets:Destroy()
		local slash = text(ammo, "Slash", "//", UDim2.fromOffset(22, 20), UDim2.new(0, 8, 0.5, 0), Vector2.new(0, 0.5), ORANGE, FONT_HEAVY)
		slash.ZIndex = 3
	end
	refs.ammoCount = text(ammo, "Count", "0", UDim2.fromOffset(44, 26), UDim2.new(0, 76, 0.5, 0), Vector2.new(1, 0.5), WHITE, FONT_HEAVY)
	refs.ammoCount.TextXAlignment = Enum.TextXAlignment.Right
	refs.ammoCount.ZIndex = 3
	refs.ammoMax = text(ammo, "Reserve", "/ 0", UDim2.fromOffset(40, 16), UDim2.new(0, 78, 0.5, 2), Vector2.new(0, 0.5), MUTED, FONT_HEAVY)
	refs.ammoMax.TextXAlignment = Enum.TextXAlignment.Left
	refs.ammoMax.ZIndex = 3
	refs.ammoWide = text(ammo, "Status", "", UDim2.new(1, -40, 0, 18), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), WHITE, FONT_HEAVY)
	refs.ammoWide.ZIndex = 3
	refs.weaponName = text(ammo, "Weapon", "", UDim2.fromOffset(116, 11), UDim2.new(1, -4, 0, -3), Vector2.new(1, 1), ORANGE, FONT_HEAVY)
	refs.weaponName.TextXAlignment = Enum.TextXAlignment.Right
	-- Reload wait bar under the gun's ammo count: fills while a reload runs, then the magazine is full again.
	local reloadTrack: Frame = new("Frame", {
		Name = "ReloadBar",
		Size = UDim2.new(1, -16, 0, 5),
		Position = UDim2.new(0.5, 0, 1, -3),
		AnchorPoint = Vector2.new(0.5, 1),
		BackgroundColor3 = Color3.fromRGB(20, 21, 24),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, ammo)
	refs.reloadFill = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = ORANGE, BorderSizePixel = 0, ZIndex = 4 }, reloadTrack)
end

-- Power diamond ---------------------------------------------------------------------------------

-- The uploaded power glyphs (Images.Icons) by power id.
local POWER_SPRITE: { [string]: string } = {
	kinetic_pulse = "power_pulse",
	glacial_slam = "power_slam",
	shadow_dash = "power_dash",
	magma_eruption = "power_erupt",
}

-- The WINDUP / COOLDOWN sweep ring needs both sprites: power_ring.png shares power_diamond.png's frame.
local RING_MODE = IMG.PowerDiamond ~= "" and IMG.PowerRing ~= ""
-- Opaque behind the gradient's centre line, transparent past it: a half-plane mask.
local HALF_MASK = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 0),
	NumberSequenceKeypoint.new(0.5, 0),
	NumberSequenceKeypoint.new(0.502, 1),
	NumberSequenceKeypoint.new(1, 1),
})

local function powerColor(id: string): Color3
	local colors: { [string]: Color3 } = H.PowerColors
	local own = colors[id]
	if own then
		return own
	end
	-- A power this HUD has no colour for: ask MeleeAbilityController (its Powers data).
	if typeof(abilityModule) == "table" and typeof(abilityModule.color) == "function" then
		local ok, color = pcall(abilityModule.color, id)
		if ok and typeof(color) == "Color3" then
			return color
		end
	end
	return H.PowerDefaultColor
end

local function powerLabel(state: PowerState): string
	local labels: { [string]: string } = H.PowerLabels
	return labels[state.id] or string.upper(state.name or state.id)
end

local function drawPowerIcon(box: Instance, id: string)
	if id == "shadow_dash" then
		chevron(box, "right", 0.36, 0.5, 0.7)
		chevron(box, "right", 0.66, 0.5, 0.7)
	elseif id == "glacial_slam" then
		bar(box, 0.16, 0.8, 0.5, 0.5)
		bar(box, 0.12, 0.5, 0.26, 0.62, -18)
		bar(box, 0.12, 0.5, 0.74, 0.62, 18)
	elseif id == "kinetic_pulse" then
		bar(box, 0.9, 0.08, 0.5, 0.5)
		bar(box, 0.1, 0.6, 0.38, 0.48, 18)
		bar(box, 0.1, 0.6, 0.6, 0.52, -18)
	elseif id == "magma_eruption" then
		bar(box, 0.18, 0.5, 0.24, 0.68)
		bar(box, 0.2, 0.8, 0.5, 0.52)
		bar(box, 0.16, 0.42, 0.76, 0.72)
	else
		dot(box, 0.5, 0.5, 0.5)
	end
end

local function setPowerIcon(id: string)
	if id == powerIconId then
		return
	end
	powerIconId = id
	local old: GuiObject? = refs.powerIcon
	if old then
		old:Destroy()
	end
	local holderFrame: Frame = refs.powerIconHolder
	local sprite: string? = IMG.Icons[POWER_SPRITE[id] or id]
	if sprite and sprite ~= "" then
		refs.powerIcon = new("ImageLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = sprite,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 5,
		}, holderFrame)
	else
		local box: CanvasGroup = new("CanvasGroup", {
			Name = "Icon",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ZIndex = 5,
		}, holderFrame)
		drawPowerIcon(box, id)
		refs.powerIcon = box
	end
end

local function buildPower(gui: ScreenGui)
	local frame, scale = holder(gui, "Power", Vector2.new(POWER, POWER), Vector2.new(0.5, 0.5))
	refs.power, refs.powerScale = frame, scale
	frame.Visible = false
	local hit: ImageButton = new("ImageButton", {
		Name = "Hit",
		Image = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
	}, frame)
	local side = POWER / math.sqrt(2) -- a square rotated 45 degrees fills the holder corner to corner
	-- Glow behind the diamond while ACTIVE.
	local glow: GuiObject
	if IMG.PowerDiamondGlow ~= "" then
		glow = new("ImageLabel", {
			Name = "Glow",
			Size = UDim2.fromScale(1.5, 1.5),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = IMG.PowerDiamondGlow,
			ZIndex = 1,
		}, hit)
	else
		glow = new("Frame", {
			Name = "Glow",
			Size = UDim2.fromOffset(side + 12, side + 12),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = 45,
			BackgroundTransparency = 0.55,
			BorderSizePixel = 0,
			ZIndex = 1,
		}, hit)
		round(glow, UDim.new(0, 6))
	end
	glow.Visible = false
	refs.powerGlow = glow
	-- The diamond: the sprite (drawn upright, tinted), or a rotated square with a coloured edge.
	local diamond: GuiObject
	local edge: UIStroke? = nil
	if IMG.PowerDiamond ~= "" then
		diamond = new("ImageLabel", {
			Name = "Diamond",
			Size = UDim2.fromScale(1, 1),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = IMG.PowerDiamond,
			ZIndex = 2,
		}, hit)
	else
		diamond = new("Frame", {
			Name = "Diamond",
			Size = UDim2.fromOffset(side, side),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = 45,
			BackgroundColor3 = WHITE,
			BackgroundTransparency = 0.1,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, hit)
		round(diamond, UDim.new(0, 5))
		edge = new("UIStroke", { Thickness = 2.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, diamond)
	end
	refs.powerDiamond = diamond
	refs.powerEdge = edge
	-- The fill colour and the WINDUP / COOLDOWN progress (bottom to top on screen).
	refs.powerGradient = new("UIGradient", { Rotation = if IMG.PowerDiamond ~= "" then -90 else -135 }, diamond)
	-- The sweep ring: two copies of power_ring.png, each clipped to one half of the holder. A
	-- half-plane UIGradient on each turns with the sweep (setRing), so the ring shows clockwise from
	-- the top: the right copy covers the first half turn, the left copy the second.
	if RING_MODE then
		local clips: { Frame } = {}
		local images: { ImageLabel } = {}
		local gradients: { UIGradient } = {}
		for index, x in { 0.5, 0 } do
			local clip: Frame = new("Frame", {
				Name = if index == 1 then "RingRight" else "RingLeft",
				Size = UDim2.fromScale(0.5, 1),
				Position = UDim2.fromScale(x, 0),
				BackgroundTransparency = 1,
				ClipsDescendants = true,
				Visible = false,
				ZIndex = 3,
			}, hit)
			local ringImage: ImageLabel = new("ImageLabel", {
				Name = "Ring",
				Size = UDim2.fromScale(2, 1), -- the whole holder, so it lines up with the diamond
				Position = UDim2.fromScale(-2 * x, 0),
				BackgroundTransparency = 1,
				Image = IMG.PowerRing,
				ZIndex = 3,
			}, clip)
			table.insert(clips, clip)
			table.insert(images, ringImage)
			table.insert(gradients, new("UIGradient", { Transparency = HALF_MASK }, ringImage))
		end
		refs.powerRingClips = clips
		refs.powerRingImages = images
		refs.powerRingGradients = gradients
	end
	refs.powerScaleFx = new("UIScale", {}, hit)
	refs.powerIconHolder = new("Frame", {
		Name = "IconHolder",
		Size = UDim2.fromScale(0.42, 0.42),
		Position = UDim2.fromScale(0.5, 0.4),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 5,
	}, hit)
	refs.powerName = text(hit, "Name", "", UDim2.fromScale(0.5, 0.13), UDim2.fromScale(0.5, 0.68), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	refs.powerName.ZIndex = 6
	refs.powerSeconds = text(hit, "Seconds", "", UDim2.fromScale(0.44, 0.24), UDim2.fromScale(0.5, 0.6), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	refs.powerSeconds.ZIndex = 7
	refs.powerKey = text(hit, "Key", "E", UDim2.fromOffset(14, 13), UDim2.new(1, 0, 1, 0), Vector2.new(1, 1), MUTED, FONT_HEAVY)
	refs.powerKey.ZIndex = 7

	hit.InputBegan:Connect(function(input: InputObject)
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		powerInput = input
		if inMatchOnFoot() then
			InputController.PowerRequested:Fire()
		end
	end)
end

-- Shows `progress` (0..1, nil hides it) of the sweep ring, clockwise from the top. Each half's
-- gradient is a half-plane whose edge passes through the centre; Rotation r keeps the half that ends
-- at angle r (clockwise from the top), so the right copy turns 0 -> 180 over the first half of the
-- sweep and the left copy 180 -> 360 over the second, each clipped to its own side.
local function setRing(progress: number?, color: Color3, transparency: number)
	local clips: { Frame }? = refs.powerRingClips
	if clips == nil then
		return
	end
	local images: { ImageLabel } = refs.powerRingImages
	local gradients: { UIGradient } = refs.powerRingGradients
	local p = if progress then math.clamp(progress, 0, 1) else 0
	local rotations = { math.min(p, 0.5) * 360, 180 + math.max(p - 0.5, 0) * 360 }
	for index, clip in clips do
		clip.Visible = progress ~= nil and (if index == 1 then p > 0 else p > 0.5)
		images[index].ImageColor3 = color
		images[index].ImageTransparency = transparency
		gradients[index].Rotation = rotations[index]
	end
end

local function paintPower(state: PowerState?)
	local frame: Frame = refs.power
	if state == nil then
		frame.Visible = false
		lastStage = "none"
		pulseAt = -math.huge
		return
	end
	frame.Visible = true
	setPowerIcon(state.id)
	local color = powerColor(state.id)
	local stage = state.stage
	if stage == "windup" and lastStage ~= "windup" then
		windupFrom = math.max(state.windupLeft, 0.05)
	end
	if stage == "ready" and lastStage == "cooldown" then
		pulseAt = os.clock() -- the cooldown just ended: READY pulse
	end
	lastStage = stage
	local dim = color:Lerp(GRAPHITE, 0.55)
	local cooling = stage == "cooldown" or stage == "none"
	-- WINDUP / COOLDOWN progress, 0..1.
	local progress: number? = nil
	if stage == "windup" then
		progress = 1 - math.clamp(state.windupLeft / windupFrom, 0, 1)
	elseif stage == "cooldown" and state.cooldownTotal > 0 then
		progress = 1 - math.clamp(state.cooldownLeft / state.cooldownTotal, 0, 1)
	end
	local gradient: UIGradient = refs.powerGradient
	local diamond: GuiObject = refs.powerDiamond
	if diamond:IsA("ImageLabel") then
		-- The sprite's border is white and its fill dark, so the gradient colours the border: the
		-- power colour when READY, lighter when ACTIVE, dimmed as the track under the sweep ring.
		local base = if stage == "active" then color:Lerp(WHITE, 0.3) elseif stage == "ready" then color else dim
		if RING_MODE or progress == nil then
			gradient.Color = ColorSequence.new(base)
		else
			-- No ring sprite: the border fills bottom to top instead.
			gradient.Color = sequence(progress, base, if stage == "windup" then color else dim:Lerp(color, 0.4))
		end
		diamond.ImageTransparency = if cooling then 0.35 else 0.05
	else
		-- Plain-shape fallback: a white frame, so the gradient is the fill (graphite, rising colour).
		local base = if stage == "active" then color:Lerp(GRAPHITE, 0.25) else GRAPHITE
		gradient.Color = sequence(progress, base, if stage == "windup" then color else dim:Lerp(GRAPHITE, 0.4))
		diamond.BackgroundTransparency = if cooling then 0.3 else 0.1
	end
	if stage == "windup" then
		setRing(progress, color, 0)
	elseif stage == "cooldown" then
		setRing(progress, dim:Lerp(color, 0.45), 0.2)
	else
		setRing(nil, color, 0)
	end
	local edge: UIStroke? = refs.powerEdge
	if edge then
		edge.Color = if cooling then color:Lerp(GRAPHITE, 0.6) else color
		edge.Thickness = if stage == "active" then 3.5 else 2.5
	end
	-- Glow: on while ACTIVE; after a cooldown it flashes and fades over ReadyFlashSeconds.
	local sincePulse = os.clock() - pulseAt
	local flashing = sincePulse >= 0 and sincePulse < MB.ReadyFlashSeconds
	local fade = if stage == "active" then 0 elseif flashing then sincePulse / MB.ReadyFlashSeconds else 1
	local glow: GuiObject = refs.powerGlow
	glow.Visible = stage == "active" or flashing
	if glow:IsA("ImageLabel") then
		glow.ImageColor3 = color
		glow.ImageTransparency = fade
	else
		glow.BackgroundColor3 = color
		glow.BackgroundTransparency = 0.55 + 0.45 * fade
	end
	local iconObject: GuiObject? = refs.powerIcon
	if iconObject then
		local iconColor = if stage == "active" then WHITE else color
		fadeIcon(iconObject, if cooling then 0.6 else 0, iconColor)
		if iconObject:IsA("CanvasGroup") then
			iconObject.GroupColor3 = iconColor
		end
	end
	local seconds: TextLabel = refs.powerSeconds
	seconds.Visible = stage == "cooldown" and state.cooldownLeft > 0
	seconds.Text = string.format("%ds", math.ceil(state.cooldownLeft))
	local name: TextLabel = refs.powerName
	name.Text = powerLabel(state)
	name.TextTransparency = if cooling then 0.45 else 0
	name.Visible = not seconds.Visible -- COOLDOWN shows the seconds where the label sits
	refs.powerKey.Visible = not touchUI()
	-- Pressed shrinks to 0.92; the READY pulse scales 1 -> ReadyPulseScale -> 1.
	local pulse = 1
	if sincePulse >= 0 and sincePulse < MB.ReadyPulseSeconds then
		pulse = 1 + (MB.ReadyPulseScale - 1) * math.sin(math.pi * sincePulse / MB.ReadyPulseSeconds)
	end
	refs.powerScaleFx.Scale = (if powerInput ~= nil then 0.92 else 1) * pulse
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

	-- A small SPRINT button to the right of the stick (the stick pushed straight ahead also sprints).
	local sprintHolder, sprintScale = holder(gui, "SprintHolder", Vector2.new(SPRINT, SPRINT), Vector2.new(0.5, 0.5))
	refs.sprintHolder, refs.sprintScale = sprintHolder, sprintScale
	refs.sprint = makeButton(sprintHolder, "Sprint", SPRINT, Vector2.new(SPRINT / 2, SPRINT / 2), { "sprint" }, nil, false, function()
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
	-- Layout (ui_gameplay_hud.png): FIRE large at the bottom right, JUMP and AIM above it at the
	-- edge, RELOAD and CROUCH around it, the power diamond to its left, the ammo panel under it.
	refs.fire = makeButton(cluster, "Fire", C.FireSize, FIRE_CENTER, { "fire" }, "FIRE", true, function(input)
		fireTouches[input] = true
		InputController.addTouchFire(input)
	end)
	refs.aim = makeButton(cluster, "Aim", S, AIM_CENTER, { "aim" }, "AIM", false, function()
		InputController.toggleTouchAim()
	end)
	refs.reload = makeButton(cluster, "Reload", S, RELOAD_CENTER, { "reload" }, "RELOAD", false, function()
		InputController.ReloadRequested:Fire()
	end)
	refs.jump = makeButton(cluster, "Jump", S, JUMP_CENTER, { "jump" }, "JUMP", false, function()
		local h = humanoid()
		if h and h.Health > 0 then
			InputController.setCrouch(false)
			-- On a swing bar JUMP lets go (Humanoid.Jump is often already true there, so no change fires).
			if SwingController.isSwinging() then
				SwingController.requestRelease()
				return
			end
			SwingController.noteJump()
			SwimController.noteJump()
			h.Jump = true
		end
	end)
	refs.crouch = makeButton(cluster, "Crouch", H.CrouchSize, CROUCH_CENTER, { "crouch" }, "CROUCH", false, function()
		InputController.setCrouch(not InputController.isCrouching())
	end)
	-- MELEE (ui_button_icons.png): swap to the melee and swing once (InputController.requestMeleeStrike,
	-- the same as V). Icons.melee, else a drawn blade; RoundButton sprites, else plain shapes.
	refs.melee = makeButton(cluster, "Melee", MB.MeleeSize, MELEE_CENTER, { "melee" }, "MELEE", false, function()
		InputController.requestMeleeStrike()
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
		BackgroundColor3 = TRACK,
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
	refs.up = makeButton(cluster, "Up", D, Vector2.new(182, 66), { "up" }, "UP", false, function(input)
		InputController.setTouchClimb(1, input)
	end)
	refs.down = makeButton(cluster, "Down", D, Vector2.new(182, 158), { "down" }, "DOWN", false, function(input)
		InputController.setTouchClimb(-1, input)
	end)
	refs.droneFire = makeButton(cluster, "DroneFire", C.FireSize, Vector2.new(92, 110), { "fire" }, "FIRE", true, function(input)
		InputController.setTouchDroneFire(input)
	end)
	refs.droneNade = makeButton(cluster, "DroneNade", D, Vector2.new(104, 204), { "grenade" }, "NADE", false, function()
		InputController.DroneGrenadeRequested:Fire()
	end)
	refs.exit = makeButton(cluster, "Exit", C.ButtonSize, Vector2.new(24, 214), { "exit" }, "EXIT", false, function()
		DroneController.exit()
	end)
	-- Bullets and grenades left this flight.
	refs.droneAmmo = text(header, "Ammo", "40  |  2", UDim2.fromOffset(80, 14), UDim2.new(1, -8, 0, 6), Vector2.new(1, 0), WHITE, FONT_HEAVY)
	refs.droneAmmo.TextXAlignment = Enum.TextXAlignment.Right
	refs.droneAmmo.ZIndex = 3
	refs.droneHints = text(layer, "Hints", "WASD move    SPACE up    CTRL down    MOUSE look    LMB shoot    RMB/F grenade    G exit", UDim2.fromOffset(720, 16), UDim2.new(0.5, 0, 1, -22), Vector2.new(0.5, 1), WHITE, FONT)
end

-- Rebuilds the desktop hint lines from the equipped gadgets (Equipped_Gadget1/2).
local function refreshHints()
	local hint = "RMB aim   R reload   SHIFT sprint   C crouch   SPACE jump   1-4 slots   V melee   E power"
	for _, slot in Gadgets.SLOTS do
		local id = Gadgets.equippedId(player, slot)
		local def = if id then Gadgets.get(id) else nil
		if def then
			hint ..= "   " .. Gadgets.SlotKeys[slot].label .. " " .. string.lower(def.short)
		end
	end
	hint ..= "   B armory   TAB scores"
	refs.hints.Text = hint
	local droneSlot = Gadgets.slotOf(player, "recon_drone")
	local exitKey = if droneSlot then Gadgets.SlotKeys[droneSlot].label else "G"
	refs.droneHints.Text = "WASD move    SPACE up    CTRL down    MOUSE look    LMB shoot    RMB/F grenade    " .. exitKey .. " exit"
end

-- Per frame: quickbar, ammo, power -----------------------------------------------------------------

local function paintCard(card: Card, entry: QuickEntry?, active: boolean, showKeys: boolean)
	local id = if entry then entry.id else nil
	setCardIcon(card, id)
	local isGadget = card.slot == "Gadget" or card.slot == "Gadget2"
	local left = 0
	if isGadget then
		left = gadgetCooldown(entry)
	end
	local cooling = left > 0
	-- Field medkit: the charge count on the card; an empty medkit dims like a cooling gadget.
	local isMedkit = isGadget and id == Gadgets.MEDKIT_ID
	card.count.Visible = isMedkit
	if isMedkit then
		local charges = Gadgets.medkitCharges(player)
		card.count.Text = tostring(charges)
		card.count.TextColor3 = if charges > 0 then WHITE else RED
		cooling = cooling or charges < 1
	end
	card.name.Text = if entry and entry.name ~= "" then entry.name elseif id == nil then "EMPTY" else ""
	card.name.TextColor3 = if active then ORANGE elseif id == nil then MUTED else WHITE
	card.key.Visible = showKeys
	card.value.Text = if left > 0 then tostring(math.ceil(left)) else ""
	card.stroke.Enabled = active
	card.underline.Visible = active
	card.check.Visible = active
	tint(card.fill, if active then ORANGE_DIM else GRAPHITE, if active then 0.1 elseif id == nil then 0.6 else 0.3)
	local iconObject = card.icon
	if iconObject then
		fadeIcon(iconObject, if cooling then 0.75 elseif id == nil then 0.6 else 0, WHITE)
	end
end

local function updateQuickbar(entries: { [string]: QuickEntry }, active: string)
	local showKeys = not touchUI()
	for _, slot in QUICK_SLOTS do
		local card = cards[slot]
		if card then
			paintCard(card, entries[slot], slot == active, showKeys)
		end
	end
	-- Gadget2 chip: only when the player has a second gadget equipped.
	local chip = cards.Gadget2
	if chip then
		local id2 = Gadgets.equippedId(player, "Gadget2")
		chip.root.Visible = id2 ~= nil
		if id2 then
			local def2 = Gadgets.get(id2)
			local entry: QuickEntry = {
				slot = "Gadget2",
				id = id2,
				name = if def2 then string.upper(def2.short) else "",
				ammo = nil,
				reserve = nil,
				active = false,
				cooldownLeft = GadgetController.cooldownLeft(id2),
				cooldownTotal = if def2 then def2.cooldown else nil,
			}
			paintCard(chip, entry, false, showKeys)
		end
	end

	-- Health
	local h = humanoid()
	local hp = if h then math.max(0, h.Health) else 0
	local maxHp = if h and h.MaxHealth > 0 then h.MaxHealth else 100
	refs.hpText.Text = string.format("%d / %d", math.ceil(hp), math.floor(maxHp + 0.5))
	refs.hpFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
	refs.hpFill.BackgroundColor3 = if hp <= maxHp * H.LowHealthShare then RED else GREEN

	-- Trailing "damage taken" segment: on a drop it holds the HP lost, then fades.
	local character = player.Character
	local clock = os.clock()
	if character ~= lastHpCharacter then
		lastHpCharacter = character
		lastHp = nil
		trailAt = -math.huge -- a new life clears the previous one's damage
	end
	local previous = lastHp
	if previous and hp < previous - 0.01 then
		trailFrom = if clock - trailAt < Config.Health.DamageTrailSeconds then math.max(trailFrom, previous) else previous
		trailAt = clock
	end
	lastHp = hp
	local trailK = (clock - trailAt) / Config.Health.DamageTrailSeconds
	local trail: Frame = refs.hpTrail
	if trailK < 1 and trailFrom > hp then
		trail.Size = UDim2.fromScale(math.clamp(trailFrom / maxHp, 0, 1), 1)
		trail.BackgroundTransparency = 0.25 + 0.75 * trailK
	else
		trail.BackgroundTransparency = 1
	end

	-- Status line: medkit heal (ring + real HP gained), else "Recovering · +5 HP/s".
	local now = workspace:GetServerTimeNow()
	local healStart = if character then character:GetAttribute(Gadgets.HEAL_START) else nil
	local healUntil = if character then character:GetAttribute(Gadgets.HEAL_UNTIL) else nil
	local healing = false
	if typeof(healStart) == "number" and typeof(healUntil) == "number" and hp > 0 then
		healing = now >= healStart and now < healUntil + Config.Health.HealLingerSeconds
		if healing then
			local span = math.max(healUntil - healStart, 0.01)
			local progress = math.clamp((now - healStart) / span, 0, 1)
			refs.healRight.Rotation = math.clamp(progress, 0, 0.5) * 360
			refs.healLeft.Rotation = math.clamp(progress, 0.5, 1) * 360
			local amount = if character then character:GetAttribute(Gadgets.HEAL_AMOUNT) else nil
			local broken = if character then character:GetAttribute(Gadgets.HEAL_BROKEN) else nil
			local interrupted = typeof(broken) == "number" and broken >= healStart
			local label: TextLabel = refs.healLabel
			label.Text = string.format("+%d HP", if typeof(amount) == "number" then math.max(0, math.floor(amount)) else 0)
			label.TextColor3 = if interrupted then RED else HEAL_GREEN
		end
	end
	refs.healRing.Visible = healing
	refs.healLabel.Visible = healing
	local regen = if character then character:GetAttribute("RegenActive") else nil
	refs.regenLabel.Visible = not healing and regen == true and hp > 0 and hp < maxHp - Config.Health.FullEpsilon
end

local function updateAmmo(entries: { [string]: QuickEntry }, active: string)
	local entry = entries[active]
	local count: TextLabel = refs.ammoCount
	local reserve: TextLabel = refs.ammoMax
	local wide: TextLabel = refs.ammoWide
	local def = WeaponController.equippedDef()
	local reload = WeaponController.reloadProgress()
	local status = ""
	if active == "Gadget" then
		local left = gadgetCooldown(entry)
		status = if left > 0 then string.format("%ds", math.ceil(left)) else "READY"
		if entry and entry.id == Gadgets.MEDKIT_ID then
			status = if GadgetController.isActive(Gadgets.MEDKIT_ID)
				then "HEALING"
				elseif Gadgets.medkitCharges(player) > 0 then "READY"
				else "EMPTY"
		end
	elseif active == "Melee" or (entry and entry.ammo == nil and def ~= nil and def.fireMode == "Melee") then
		status = "MELEE"
	end
	if status ~= "" then
		count.Visible = false
		reserve.Visible = false
		wide.Visible = true
		wide.Text = status
		wide.TextColor3 = if status == "READY" or status == "MELEE" then WHITE else MUTED
		refs.reloadFill.Size = UDim2.fromScale(0, 1)
	else
		count.Visible = true
		reserve.Visible = true
		wide.Visible = false
		local magazine = if def and def.fireMode ~= "Melee" then def.magazine else 0
		local ammo = if entry and entry.ammo then entry.ammo else WeaponController.predictedAmmo()
		count.Text = tostring(math.max(0, math.floor(ammo)))
		count.TextColor3 = if magazine > 0 and ammo <= math.floor(magazine / 4) then Config.Colors.Warning else WHITE
		local rest = if entry and entry.reserve then entry.reserve else magazine
		reserve.Text = if Registry.unlimitedReserve() then "/ ∞" else "/ " .. tostring(math.max(0, math.floor(rest)))
		refs.reloadFill.Size = UDim2.fromScale(reload or 0, 1)
	end
	local name = if entry and entry.name ~= "" then entry.name elseif def then shortName(def) else ""
	refs.weaponName.Text = name
	refs.weaponName.Visible = not touchUI() -- on phones the orange slot card already says which item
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

-- Touch: the cluster's scale, shrunk (never below 75%) when the top of AIM would reach up into the
-- HUD's score plate / wallet row (HudController.topReserve(), full-screen pixels). That happens on
-- narrow phones when the wallet row cannot sit inside the Roblox top bar.
local function clusterScaleFor(u: number): number
	local camera = workspace.CurrentCamera
	local viewH = if camera then camera.ViewportSize.Y else 390
	-- This gui is inset (top bar, device safe area); its bottom edge in full-screen pixels.
	local bottomEdge = viewH
	local gui: ScreenGui? = refs.gui
	if gui and gui.AbsoluteSize.Y > 0 then
		local topLeft = GuiService:GetGuiInset()
		bottomEdge = math.min(viewH, topLeft.Y + gui.AbsoluteSize.Y)
	end
	local aimTop = AIM_CENTER.Y - C.ButtonSize / 2 -- cluster pixels from the cluster's top
	local room = bottomEdge - CLUSTER_BOTTOM - HudController.topReserve() - 6
	local fit = room / (CLUSTER.Y - aimTop)
	return math.clamp(math.min(u, fit), u * 0.75, u)
end

local lastTopReserve = -1

local function layout()
	local u = scaleFor()
	for _, key in { "quickScale", "ammoScale", "powerScale", "joyScale", "clusterScale", "droneScale", "droneHeaderScale", "sprintScale" } do
		if refs[key] then
			refs[key].Scale = u
		end
	end
	local touch = touchUI()
	local lift = JOY_LIFT * u
	lastTopReserve = HudController.topReserve()
	if touch then
		-- The right cluster, the ammo panel under FIRE and the diamond beside it share one scale.
		local cu = clusterScaleFor(u)
		refs.clusterScale.Scale = cu
		refs.ammoScale.Scale = cu
		refs.powerScale.Scale = cu
		-- Stick a little up from the bottom edge with SPRINT to its right; the quickbar in the
		-- middle; the cluster against the right edge with the ammo panel under FIRE and the power
		-- diamond left of FIRE.
		refs.joy.Position = UDim2.new(0, JOY_LEFT, 1, -lift)
		refs.sprintHolder.Position = UDim2.new(0, JOY_LEFT + (JOY_HIT + 6 + SPRINT / 2) * u, 1, -(lift + 40 * u))
		refs.quick.Position = UDim2.new(0.5, 0, 1, -QUICK_BOTTOM_TOUCH)
		refs.cluster.Position = UDim2.new(1, -CLUSTER_RIGHT, 1, -CLUSTER_BOTTOM)
		refs.ammo.Position = UDim2.new(1, -(CLUSTER_RIGHT + 2 * cu), 1, -(CLUSTER_BOTTOM + 2 * cu))
		refs.power.Position = UDim2.new(
			1,
			-(CLUSTER_RIGHT + (CLUSTER.X - POWER_CENTER.X) * cu),
			1,
			-(CLUSTER_BOTTOM + (CLUSTER.Y - POWER_CENTER.Y) * cu)
		)
		refs.droneCluster.Position = UDim2.new(1, -2, 1, -4)
		refs.droneHeader.AnchorPoint = Vector2.new(0, 1)
		refs.droneHeader.Position = UDim2.new(0, 14, 1, -(lift + JOY_HIT * u + 10))
		-- This gui sits inside the device safe area but the HUD is full screen, so allow for a
		-- landscape home-indicator inset under the quickbar.
		HudController.setBottomReserve(QUICK_BOTTOM_TOUCH + QUICK_H * u + 10 + HOME_BAR_ALLOWANCE)
	else
		-- Desktop: quickbar bottom centre over the hint line, ammo bottom right, the power diamond
		-- to the ammo panel's left.
		refs.quick.Position = UDim2.new(0.5, 0, 1, -QUICK_BOTTOM_DESKTOP)
		refs.ammo.Position = UDim2.new(1, -24, 1, -24)
		refs.power.Position = UDim2.new(1, -(24 + (AMMO_SIZE.X + 14 + POWER / 2) * u), 1, -(24 + AMMO_SIZE.Y / 2 * u))
		refs.droneHeader.AnchorPoint = Vector2.new(0, 0)
		refs.droneHeader.Position = UDim2.fromOffset(16, 16)
		HudController.setBottomReserve(QUICK_BOTTOM_DESKTOP + QUICK_H * u + 8)
	end
end

-- The Roblox thumbstick and jump button make way for ours while the touch layout is showing.
local function setDefaultTouchControls(enabled: boolean)
	pcall(function()
		GuiService.TouchControlsEnabled = enabled
	end)
end

local function update()
	-- The HUD's top row moved (top bar inset, screen size): refit the touch cluster under it.
	if HudController.topReserve() ~= lastTopReserve then
		layout()
	end
	local mode = InputController.mode()
	local onFoot = mode == "Foot"
	local touch = touchUI()
	local alive = WeaponController.isAlive()
	refs.quick.Visible = onFoot
	refs.ammo.Visible = onFoot
	refs.sprintHolder.Visible = onFoot and touch
	refs.droneLayer.Visible = mode == "Drone" -- the NIGHTSHIFT draws its own layer (BikeController)
	refs.joy.Visible = touch
	refs.cluster.Visible = touch and onFoot
	refs.droneCluster.Visible = touch
	refs.droneHints.Visible = not touch
	HudController.setDroneMode(mode == "Drone")

	local entries = readQuickbar()
	local active = activeSlot(entries)
	if onFoot then
		updateQuickbar(entries, active)
		updateAmmo(entries, active)
		paintPower(if alive then powerState() else nil)
		refs.hints.Visible = not touch and os.clock() - spawnedAt < C.DesktopHintSeconds
	else
		refs.power.Visible = false
		refs.hints.Visible = false
		local battery = DroneController.battery()
		refs.batteryFill.Size = UDim2.fromScale(battery, 1)
		refs.batteryFill.BackgroundColor3 = if battery <= 0.25 then RED else ORANGE
		refs.batteryText.Text = string.format("%d%%", math.floor(battery * 100 + 0.5))
		refs.recDot.BackgroundTransparency = if os.clock() % 1 < 0.6 then 0 else 0.8
		local bullets, grenades = DroneController.ammo()
		refs.droneAmmo.Text = string.format("%d  |  %d", bullets, grenades)
		refs.droneAmmo.TextColor3 = if bullets <= 0 then RED else WHITE
	end

	if touch then
		local def = WeaponController.equippedDef()
		local gun = def ~= nil and def.fireMode ~= "Melee" and active ~= "Gadget" and active ~= "Melee"
		local fire: Button = refs.fire
		fire.available = alive
		fire.active = InputController.isTouchFiring()
		fire.progress = WeaponController.reloadProgress()

		local aim: Button = refs.aim
		aim.available = alive and gun
		aim.active = InputController.isTouchAim() and aim.available
		local reload: Button = refs.reload
		reload.progress = WeaponController.reloadProgress()
		reload.available = gun and (WeaponController.canReload() or reload.progress ~= nil)
		local jump: Button = refs.jump
		jump.available = alive
		if jump.pressed and alive then
			local h = humanoid()
			if h then
				h.Jump = true -- held JUMP keeps hopping, like the default button
			end
		end
		local matchOnly = InputController.inMatch()
		local crouch: Button = refs.crouch
		crouch.available = alive and matchOnly
		crouch.active = InputController.isCrouching()
		local sprint: Button = refs.sprint
		sprint.available = alive and matchOnly
		sprint.active = InputController.isSprintHeld()
		-- MELEE shows only in a match, and greys out without a melee in the loadout.
		local melee: Button = refs.melee
		local meleeEntry = entries.Melee
		melee.root.Visible = matchOnly
		melee.available = alive and matchOnly and meleeEntry ~= nil and meleeEntry.id ~= nil
		local droneBullets, droneGrenades = DroneController.ammo()
		local droneFire: Button = refs.droneFire
		droneFire.available = droneBullets > 0
		droneFire.active = InputController.droneFiring()
		local droneNade: Button = refs.droneNade
		droneNade.available = droneGrenades > 0
		refs.up.active = InputController.droneVertical() > 0
		refs.down.active = InputController.droneVertical() < 0
	end
	for _, b in buttons do
		if b.pressed and (b.pressed.UserInputState == Enum.UserInputState.End or b.pressed.UserInputState == Enum.UserInputState.Cancel) then
			b.pressed = nil
		end
		paint(b)
	end
	local held = powerInput
	if held and (held.UserInputState == Enum.UserInputState.End or held.UserInputState == Enum.UserInputState.Cancel) then
		powerInput = nil
	end
end

-- Moves the character from our joystick, after the default control script has run.
local function stickStep()
	if not touchUI() or InputController.mode() ~= "Foot" then
		return
	end
	local gui: ScreenGui? = refs.gui
	if gui and not gui.Enabled and stickValue.Magnitude > 0 then
		releaseStick() -- hidden controls never steer (the default thumbstick may own movement now)
	end
	-- A cancelled touch (system gesture, notification shade, incoming call) may never send TouchEnded:
	-- drop the stick when its input is finished, as the buttons and the power hold already do.
	local held = stickInput
	if held and (held.UserInputState == Enum.UserInputState.End or held.UserInputState == Enum.UserInputState.Cancel) then
		releaseStick()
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
	buildQuickbar(gui)
	buildAmmo(gui)
	buildJoystick(gui)
	buildCluster(gui)
	buildPower(gui) -- after the cluster, so the diamond draws over it
	buildDrone(gui)
	refreshHints()
	for _, slot in Gadgets.SLOTS do
		player:GetAttributeChangedSignal("Equipped_" .. slot):Connect(refreshHints)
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
	-- The safe area (and so this gui's size) can change on rotation or a top-bar change.
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)

	local function release(input: InputObject)
		for _, b in buttons do
			if b.pressed == input then
				b.pressed = nil
			end
		end
		fireTouches[input] = nil
		if input == powerInput then
			powerInput = nil
		end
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
		powerInput = nil
		CameraController.clearLook()
		releaseStick()
	end
	InputController.ModeChanged:Connect(releaseAll)
	GuiService.MenuOpened:Connect(releaseAll)
	-- The app lost focus (home swipe, call): InputController.clear zeroes its stick, but stickStep
	-- drives player:Move from stickValue here, so drop ours too or the character keeps walking.
	UserInputService.WindowFocusReleased:Connect(releaseAll)
	-- FlowController disables this gui outside the match view: a finger still on the stick or FIRE
	-- must not keep walking the character (stickStep) or turning the camera behind the new screen.
	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if not gui.Enabled then
			releaseAll()
		end
	end)
	player.CharacterAdded:Connect(function()
		spawnedAt = os.clock()
		releaseAll()
	end)
	RunService:BindToRenderStep("BlacklineStick", Enum.RenderPriority.Input.Value + 1, stickStep)
	RunService.RenderStepped:Connect(update)
end

return ControlsController
