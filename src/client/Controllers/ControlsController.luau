--!strict
-- Player controls UI (the BLACKLINE "Player Controls Build System").
--   Hotbar, every platform, bottom centre: health bar, weapon slots with ammo (the equipped slot
--     in orange) and gadget slots with cooldowns. Keyboard players see the key on each slot.
--   Touch, on foot: Sprint sits above the Roblox thumbstick (bottom left). The right cluster has a
--     large orange FIRE pad under the thumb, with AIM, RELOAD and GADGET around it and JUMP and
--     CROUCH below. The FIRE pad is a plain Frame that doesn't sink its touch: the touch that starts
--     on it fires, and the default camera keeps turning with the same thumb, so the shots follow it.
--     Every other control is a button that acts only on a touch that starts on it, so dragging the
--     camera across one never triggers it. Tap AIM toggles aim; hold FIRE for automatic fire, and
--     semi-automatic weapons fire once per fresh press (WeaponController).
--   Drone: the hotbar and combat buttons hide; a RECON FEED header with the battery, a reticle,
--     and UP / DOWN / EXIT buttons (touch) or key hints (keyboard) show instead.
--   Looks: translucent graphite buttons with white icons; orange for FIRE and anything active. Each
--     control shows normal, pressed, active and unavailable states, reload progress and gadget
--     cooldowns fill from the bottom. Everything scales with the screen's short side and stays
--     inside the Roblox safe area. The default jump button is hidden so there is exactly one jump.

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
local WeaponController = require(script.Parent.WeaponController)
local GadgetController = require(script.Parent.GadgetController)
local DroneController = require(script.Parent.DroneController)
local HudController = require(script.Parent.HudController)

local player = Players.LocalPlayer

local ControlsController = {}

local C = Config.Controls
local GRAPHITE = Color3.fromRGB(26, 29, 36)
local GRAPHITE_PRESSED = Color3.fromRGB(72, 78, 92)
local ORANGE = Color3.fromRGB(255, 122, 26)
local ORANGE_PRESSED = Color3.fromRGB(255, 166, 96)
local FILL = Color3.fromRGB(140, 70, 20)
local WHITE = Color3.new(1, 1, 1)
local MUTED = Color3.fromRGB(150, 156, 168)
local RED = Color3.fromRGB(255, 80, 80)
local GREEN = Color3.fromRGB(120, 255, 170)
local FONT = Enum.Font.GothamBold
local FONT_HEAVY = Enum.Font.GothamBlack

type Button = {
	root: TextButton,
	scale: UIScale,
	gradient: UIGradient,
	stroke: UIStroke,
	icons: { [string]: CanvasGroup },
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
	root: TextButton,
	stroke: UIStroke,
	name: TextLabel,
	ammo: TextLabel,
	key: TextLabel,
	bar: Frame,
	fill: Frame,
	icon: CanvasGroup?,
}

local touchUI = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local buttons: { Button } = {}
local refs: { [string]: any } = {}
local weaponCards: { [string]: Card } = {}
local gadgetCards: { [string]: Card } = {}
local selectedGadget = Gadgets.Loadout[1]
local firePress: InputObject? = nil
local spawnedAt = os.clock()
local slowClock = 0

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

-- Icons -----------------------------------------------------------------------------------------
-- Drawn from frames inside a square box (scale units), so they stay crisp at any size.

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

local function ring(parent: Instance, size: number, thickness: number, x: number?, y: number?): (Frame, UIStroke)
	local f = new("Frame", {
		Size = UDim2.fromScale(size, size),
		Position = UDim2.fromScale(x or 0.5, y or 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, parent)
	round(f)
	local stroke = new("UIStroke", { Color = WHITE, Thickness = thickness }, f)
	return f, stroke
end

local function chevron(parent: Instance, direction: string, cx: number, cy: number, size: number)
	local length = size * 0.62
	local d = length * 0.707 / 2
	local t = 0.1
	if direction == "up" then
		bar(parent, length, t, cx - d, cy, -45)
		bar(parent, length, t, cx + d, cy, 45)
	elseif direction == "down" then
		bar(parent, length, t, cx - d, cy, 45)
		bar(parent, length, t, cx + d, cy, -45)
	else -- right
		bar(parent, length, t, cx, cy - d, 45)
		bar(parent, length, t, cx, cy + d, -45)
	end
end

local function drawIcon(box: Instance, kind: string)
	if kind == "fire" then
		ring(box, 0.6, 2.5)
		bar(box, 0.08, 0.26, 0.5, 0.1)
		bar(box, 0.08, 0.26, 0.5, 0.9)
		bar(box, 0.26, 0.08, 0.1, 0.5)
		bar(box, 0.26, 0.08, 0.9, 0.5)
		dot(box, 0.13, 0.5, 0.5)
	elseif kind == "aim" then
		ring(box, 0.86, 2)
		ring(box, 0.42, 1.5)
		dot(box, 0.12, 0.5, 0.5)
	elseif kind == "reload" then
		local _, stroke = ring(box, 0.76, 2.5)
		new("UIGradient", {
			Rotation = 0,
			Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0),
				NumberSequenceKeypoint.new(0.72, 0),
				NumberSequenceKeypoint.new(0.73, 1),
				NumberSequenceKeypoint.new(1, 1),
			}),
		}, stroke)
		chevron(box, "up", 0.84, 0.36, 0.42)
	elseif kind == "recon_drone" then
		bar(box, 0.78, 0.08, 0.5, 0.5, 45)
		bar(box, 0.78, 0.08, 0.5, 0.5, -45)
		local body = bar(box, 0.32, 0.32, 0.5, 0.5)
		round(body, UDim.new(0.25, 0))
		for _, p in { { 0.2, 0.2 }, { 0.8, 0.2 }, { 0.2, 0.8 }, { 0.8, 0.8 } } do
			ring(box, 0.26, 1.5, p[1], p[2])
		end
	elseif kind == "breach_charge" then
		local slab = new("Frame", {
			Size = UDim2.fromScale(0.78, 0.46),
			Position = UDim2.fromScale(0.5, 0.52),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
		}, box)
		round(slab, UDim.new(0.15, 0))
		new("UIStroke", { Color = WHITE, Thickness = 2 }, slab)
		dot(box, 0.13, 0.66, 0.52)
		bar(box, 0.24, 0.08, 0.36, 0.52)
		bar(box, 0.08, 0.2, 0.5, 0.2)
	elseif kind == "jump" then
		chevron(box, "up", 0.5, 0.42, 0.7)
		bar(box, 0.6, 0.09, 0.5, 0.84)
	elseif kind == "crouch" then
		bar(box, 0.6, 0.09, 0.5, 0.16)
		chevron(box, "down", 0.5, 0.58, 0.7)
	elseif kind == "sprint" then
		chevron(box, "right", 0.36, 0.5, 0.62)
		chevron(box, "right", 0.66, 0.5, 0.62)
	elseif kind == "up" then
		chevron(box, "up", 0.5, 0.36, 0.7)
		chevron(box, "up", 0.5, 0.66, 0.7)
	elseif kind == "down" then
		chevron(box, "down", 0.5, 0.34, 0.7)
		chevron(box, "down", 0.5, 0.64, 0.7)
	elseif kind == "exit" then
		bar(box, 0.8, 0.1, 0.5, 0.5, 45)
		bar(box, 0.8, 0.1, 0.5, 0.5, -45)
	end
end

local function iconBox(parent: Instance, kind: string, size: number, y: number): CanvasGroup
	local box = new("CanvasGroup", {
		Name = "Icon_" .. kind,
		Size = UDim2.fromScale(size, size),
		Position = UDim2.fromScale(0.5, y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, parent)
	new("UIAspectRatioConstraint", { AspectRatio = 1 }, box)
	drawIcon(box, kind)
	return box
end

-- Buttons ---------------------------------------------------------------------------------------

local function makeButton(parent: Instance, name: string, size: number, center: Vector2, kinds: { string }, caption: string?, accent: boolean, onPress: (InputObject) -> ()): Button
	local root: TextButton = new("TextButton", {
		Name = name,
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(center.X, center.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = C.ButtonTransparency,
		BorderSizePixel = 0,
	}, parent)
	round(root)
	local stroke: UIStroke = new("UIStroke", {
		Color = WHITE,
		Transparency = 0.72,
		Thickness = 1.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, root)
	local gradient: UIGradient = new("UIGradient", { Rotation = -90, Color = ColorSequence.new(GRAPHITE) }, root)
	local scale: UIScale = new("UIScale", {}, root)
	local icons: { [string]: CanvasGroup } = {}
	for index, kind in kinds do
		local box = iconBox(root, kind, if caption then 0.42 else 0.5, if caption then 0.42 else 0.5)
		box.Visible = index == 1
		icons[kind] = box
	end
	local label: TextLabel? = nil
	if caption then
		label = text(root, "Caption", caption, UDim2.fromScale(0.74, 0.15), UDim2.fromScale(0.5, 0.78), Vector2.new(0.5, 0.5))
	end
	local badge = text(root, "Badge", "", UDim2.fromScale(0.62, 0.36), UDim2.fromScale(0.5, 0.44), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	badge.ZIndex = 3
	badge.Visible = false
	local button: Button = {
		root = root,
		scale = scale,
		gradient = gradient,
		stroke = stroke,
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
		local kind = input.UserInputType
		if kind == Enum.UserInputType.Touch or kind == Enum.UserInputType.MouseButton1 then
			button.pressed = input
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
	local lit = b.accent or b.active
	local base = if lit then (if pressed then ORANGE_PRESSED else ORANGE) elseif pressed then GRAPHITE_PRESSED else GRAPHITE
	b.gradient.Color = sequence(b.progress, base)
	b.root.BackgroundTransparency = if not b.available then C.DisabledTransparency elseif lit then 0.1 else C.ButtonTransparency
	b.stroke.Transparency = if lit then 0.45 else 0.72
	b.scale.Scale = if pressed then 0.9 else 1
	local fade = if b.available then 0 else 0.55
	for _, box in b.icons do
		box.GroupTransparency = fade
	end
	if b.label then
		b.label.TextTransparency = fade
	end
end

local function showIcon(b: Button, kind: string)
	for name, box in b.icons do
		box.Visible = name == kind
	end
end

local function humanoid(): Humanoid?
	local character = player.Character
	return if character then character:FindFirstChildOfClass("Humanoid") else nil
end

-- Hotbar ----------------------------------------------------------------------------------------

local function shortName(def: Registry.Def): string
	local name = def.displayName
	if def.fireMode == "Melee" then
		return string.upper(string.match(name, "(%S+)$") or name)
	end
	return string.upper(string.match(name, "^(%S+)") or name)
end

local function makeCard(parent: Instance, name: string, width: number, order: number, keyHint: string, iconKind: string?): Card
	local root: TextButton = new("TextButton", {
		Name = name,
		Text = "",
		AutoButtonColor = false,
		LayoutOrder = order,
		Size = UDim2.fromOffset(width, 46),
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
	}, parent)
	round(root, UDim.new(0, 8))
	local stroke: UIStroke = new("UIStroke", {
		Color = WHITE,
		Transparency = 0.82,
		Thickness = 1.5,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, root)
	local key = text(root, "Key", keyHint, UDim2.fromOffset(14, 11), UDim2.fromOffset(5, 4), Vector2.zero, MUTED)
	key.TextXAlignment = Enum.TextXAlignment.Left
	key.Visible = not touchUI and keyHint ~= ""
	local icon: CanvasGroup? = nil
	local label: TextLabel
	local ammo: TextLabel
	if iconKind then
		icon = iconBox(root, iconKind, 0.5, 0.44)
		label = text(root, "Name", "", UDim2.new(1, -6, 0, 10), UDim2.new(0.5, 0, 1, -4), Vector2.new(0.5, 1), WHITE)
		ammo = text(root, "Cooldown", "", UDim2.new(1, -8, 0, 20), UDim2.fromScale(0.5, 0.44), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
		ammo.ZIndex = 3
	else
		label = text(root, "Name", "", UDim2.new(1, -22, 0, 11), UDim2.new(1, -5, 0, 4), Vector2.new(1, 0), WHITE)
		label.TextXAlignment = Enum.TextXAlignment.Right
		ammo = text(root, "Ammo", "", UDim2.new(1, -10, 0, 19), UDim2.new(0.5, 0, 1, -8), Vector2.new(0.5, 1), WHITE, FONT_HEAVY)
	end
	local barFrame: Frame = new("Frame", {
		Name = "Bar",
		Size = UDim2.new(1, -12, 0, 3),
		Position = UDim2.new(0.5, 0, 1, -4),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Color3.fromRGB(50, 54, 64),
		BorderSizePixel = 0,
		Visible = false,
	}, root)
	local fill: Frame = new("Frame", { Size = UDim2.fromScale(0, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0 }, barFrame)
	return { root = root, stroke = stroke, name = label, ammo = ammo, key = key, bar = barFrame, fill = fill, icon = icon }
end

local function buildHotbar(gui: ScreenGui)
	local hotbar = new("Frame", {
		Name = "Hotbar",
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -6),
		Size = UDim2.fromOffset(314, 68),
		BackgroundTransparency = 1,
	}, gui)
	refs.hotbarScale = new("UIScale", {}, hotbar)
	refs.hotbar = hotbar

	-- Health: number chip + bar across the top.
	local health = new("Frame", {
		Name = "Health",
		Size = UDim2.new(1, 0, 0, 14),
		BackgroundTransparency = 1,
	}, hotbar)
	refs.healthText = text(health, "Value", "100", UDim2.fromOffset(30, 14), UDim2.fromOffset(0, 0), Vector2.zero, WHITE, FONT_HEAVY)
	refs.healthText.TextXAlignment = Enum.TextXAlignment.Left
	local track = new("Frame", {
		Size = UDim2.new(1, -34, 0, 7),
		Position = UDim2.new(0, 34, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, health)
	round(track, UDim.new(0, 3))
	refs.healthFill = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0 }, track)
	round(refs.healthFill, UDim.new(0, 3))

	local row = new("Frame", {
		Name = "Slots",
		Size = UDim2.new(1, 0, 0, 46),
		Position = UDim2.fromOffset(0, 20),
		BackgroundTransparency = 1,
	}, hotbar)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 4),
	}, row)
	for index, slot in Registry.SLOTS do
		local card = makeCard(row, slot, 66, index, tostring(index), nil)
		card.root.Activated:Connect(function()
			InputController.SlotRequested:Fire(slot)
		end)
		weaponCards[slot] = card
	end
	new("Frame", { Name = "Gap", LayoutOrder = 10, Size = UDim2.fromOffset(4, 46), BackgroundTransparency = 1 }, row)
	for index, id in Gadgets.Loadout do
		local def = Gadgets.get(id)
		if def then
			local keyName = string.gsub(def.key.Name, "^%a+%.", "")
			local card = makeCard(row, id, 46, 10 + index, keyName, id)
			card.root.Activated:Connect(function()
				if touchUI then
					selectedGadget = id -- the GADGET button uses the selected one
				else
					GadgetController.use(id)
				end
			end)
			gadgetCards[id] = card
		end
	end

	-- Keyboard hints for the first seconds after each spawn.
	if not touchUI then
		refs.hints = text(gui, "Hints", "RMB aim   R reload   SHIFT sprint   C crouch   SPACE jump   V melee   F inspect", UDim2.fromOffset(560, 14), UDim2.new(0.5, 0, 1, -84), Vector2.new(0.5, 1), MUTED, FONT)
	end
end

local function updateHotbar()
	local h = humanoid()
	local hp = if h then math.max(0, h.Health) else 0
	local maxHp = if h and h.MaxHealth > 0 then h.MaxHealth else 100
	refs.healthText.Text = tostring(math.ceil(hp))
	refs.healthFill.Size = UDim2.fromScale(math.clamp(hp / maxHp, 0, 1), 1)
	refs.healthFill.BackgroundColor3 = if hp <= maxHp * 0.25 then RED else GREEN

	local equipped = WeaponController.equippedSlot()
	for slot, card in weaponCards do
		local def, ammo, reload = WeaponController.slotInfo(slot :: Registry.Slot)
		local isEquipped = slot == equipped
		card.root.Visible = def ~= nil
		if def then
			card.name.Text = shortName(def)
			if def.fireMode == "Melee" then
				card.ammo.Text = "MELEE"
				card.ammo.TextColor3 = WHITE
			else
				card.ammo.Text = string.format("%d / %d", ammo, def.magazine)
				card.ammo.TextColor3 = if ammo <= math.floor(def.magazine / 4) then Config.Colors.Warning else WHITE
			end
			card.bar.Visible = reload ~= nil
			if reload then
				card.fill.Size = UDim2.fromScale(reload, 1)
			end
		end
		card.stroke.Color = if isEquipped then ORANGE else WHITE
		card.stroke.Transparency = if isEquipped then 0 else 0.82
		card.stroke.Thickness = if isEquipped then 2 else 1.5
		card.name.TextColor3 = if isEquipped then ORANGE else MUTED
		card.root.BackgroundTransparency = if isEquipped then 0.18 else 0.45
	end
	for id, card in gadgetCards do
		local def = Gadgets.get(id)
		local left = GadgetController.cooldownLeft(id)
		local selected = touchUI and id == selectedGadget
		card.name.Text = if def then def.short else id
		card.ammo.Text = if left > 0 then tostring(math.ceil(left)) else ""
		if card.icon then
			card.icon.GroupTransparency = if left > 0 then 0.75 else 0
		end
		card.stroke.Color = if selected then ORANGE else WHITE
		card.stroke.Transparency = if selected then 0 else 0.82
		card.name.TextColor3 = if selected then ORANGE else MUTED
		card.root.BackgroundTransparency = if left > 0 then 0.6 else 0.4
	end
	if refs.hints then
		refs.hints.Visible = os.clock() - spawnedAt < C.DesktopHintSeconds
	end
end

-- Touch: on-foot cluster ------------------------------------------------------------------------

local function buildFootTouch(gui: ScreenGui)
	local S = C.ButtonSize
	local F = C.FireSize
	local cluster = new("Frame", {
		Name = "Cluster",
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -6),
		Size = UDim2.fromOffset(250, 280),
		BackgroundTransparency = 1,
	}, gui)
	refs.clusterScale = new("UIScale", {}, cluster)
	refs.cluster = cluster

	-- FIRE: a plain (non-sinking) Frame so the default camera keeps turning with the firing thumb.
	local fireCenter = Vector2.new(158, 130)
	local fire = new("Frame", {
		Name = "FirePad",
		Active = false,
		Size = UDim2.fromOffset(F, F),
		Position = UDim2.fromOffset(fireCenter.X, fireCenter.Y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = ORANGE,
		BackgroundTransparency = 0.12,
		BorderSizePixel = 0,
	}, cluster)
	round(fire)
	refs.fireStroke = new("UIStroke", { Color = WHITE, Transparency = 0.5, Thickness = 2 }, fire)
	refs.fireScale = new("UIScale", {}, fire)
	iconBox(fire, "fire", 0.4, 0.42)
	text(fire, "Caption", "FIRE", UDim2.fromScale(0.5, 0.13), UDim2.fromScale(0.5, 0.76), Vector2.new(0.5, 0.5), WHITE, FONT_HEAVY)
	refs.fire = fire

	-- Around FIRE: AIM, RELOAD and GADGET above, JUMP and CROUCH below.
	local radius = F / 2 + S / 2 + 10
	local function around(degrees: number): Vector2
		local a = math.rad(degrees)
		return fireCenter + Vector2.new(math.cos(a) * radius, -math.sin(a) * radius)
	end
	refs.aim = makeButton(cluster, "Aim", S, around(172), { "aim" }, "AIM", false, function()
		InputController.toggleTouchAim()
	end)
	refs.reload = makeButton(cluster, "Reload", S, around(128), { "reload" }, "RELOAD", false, function()
		InputController.ReloadRequested:Fire()
	end)
	refs.gadget = makeButton(cluster, "Gadget", S, around(82), Gadgets.Loadout, "GADGET", false, function()
		GadgetController.use(selectedGadget)
	end)
	refs.jump = makeButton(cluster, "Jump", S, around(-58), { "jump" }, "JUMP", false, function()
		local h = humanoid()
		if h and h.Health > 0 then
			InputController.setCrouch(false)
			h.Jump = true
		end
	end)
	refs.crouch = makeButton(cluster, "Crouch", S, around(-122), { "crouch" }, "CROUCH", false, function()
		InputController.setCrouch(not InputController.isCrouching())
	end)

	-- SPRINT above the Roblox thumbstick (placed by placeSprint once the thumbstick exists).
	local holder = new("Frame", {
		Name = "SprintHolder",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, 70, 1, -150),
		Size = UDim2.fromOffset(S, S),
		BackgroundTransparency = 1,
	}, gui)
	refs.sprintScale = new("UIScale", {}, holder)
	refs.sprintHolder = holder
	refs.sprint = makeButton(holder, "Sprint", S, Vector2.new(S / 2, S / 2), { "sprint" }, "SPRINT", false, function()
		InputController.toggleTouchSprint()
	end)

	-- The touch that starts on the FIRE pad holds the trigger until it lifts.
	UserInputService.TouchStarted:Connect(function(input, processed)
		if processed or InputController.mode() ~= "Foot" or not cluster.Visible then
			return
		end
		local playerGui = player:FindFirstChildOfClass("PlayerGui")
		if playerGui == nil then
			return
		end
		for _, hit in playerGui:GetGuiObjectsAtPosition(input.Position.X, input.Position.Y) do
			if hit == fire or hit:IsDescendantOf(fire) then
				firePress = input
				InputController.setTouchFire(input)
				return
			end
		end
	end)
end

-- Touch / keyboard: drone layout ----------------------------------------------------------------

local function bracket(parent: Instance, anchor: Vector2, position: UDim2)
	local holder = new("Frame", {
		Size = UDim2.fromOffset(26, 26),
		AnchorPoint = anchor,
		Position = position,
		BackgroundTransparency = 1,
	}, parent)
	local horizontal = if anchor.X == 0 then 0 else 1
	local vertical = if anchor.Y == 0 then 0 else 1
	new("Frame", {
		Size = UDim2.new(1, 0, 0, 2),
		Position = UDim2.fromScale(0, vertical),
		AnchorPoint = Vector2.new(0, vertical),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, holder)
	new("Frame", {
		Size = UDim2.new(0, 2, 1, 0),
		Position = UDim2.fromScale(horizontal, 0),
		AnchorPoint = Vector2.new(horizontal, 0),
		BackgroundColor3 = WHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, holder)
end

local function buildDrone(gui: ScreenGui)
	local layer = new("Frame", {
		Name = "DroneLayer",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	refs.droneLayer = layer

	-- Camera-feed framing: corner brackets and a centre reticle.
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
	dot(reticle, 0.06, 0.5, 0.5).SizeConstraint = Enum.SizeConstraint.RelativeYY

	-- RECON FEED header with the battery.
	local header = new("Frame", {
		Name = "Header",
		Size = UDim2.fromOffset(214, 52),
		Position = UDim2.fromOffset(16, 12),
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = 0.3,
		BorderSizePixel = 0,
	}, layer)
	round(header, UDim.new(0, 8))
	refs.recDot = dot(header, 0, 0, 0)
	refs.recDot.Size = UDim2.fromOffset(9, 9)
	refs.recDot.Position = UDim2.fromOffset(16, 16)
	refs.recDot.BackgroundColor3 = RED
	local title = text(header, "Title", "RECON FEED", UDim2.fromOffset(120, 16), UDim2.fromOffset(28, 8), Vector2.zero, WHITE, FONT_HEAVY)
	title.TextXAlignment = Enum.TextXAlignment.Left
	local batteryLabel = text(header, "BatteryLabel", "BATTERY", UDim2.fromOffset(56, 11), UDim2.fromOffset(12, 32), Vector2.zero, MUTED)
	batteryLabel.TextXAlignment = Enum.TextXAlignment.Left
	local track = new("Frame", {
		Size = UDim2.fromOffset(100, 8),
		Position = UDim2.fromOffset(72, 33),
		BackgroundColor3 = Color3.fromRGB(50, 54, 64),
		BorderSizePixel = 0,
	}, header)
	round(track, UDim.new(0, 3))
	refs.batteryFill = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = GREEN, BorderSizePixel = 0 }, track)
	round(refs.batteryFill, UDim.new(0, 3))
	refs.batteryText = text(header, "Percent", "100%", UDim2.fromOffset(34, 12), UDim2.new(1, -8, 0, 31), Vector2.new(1, 0), WHITE)
	refs.batteryText.TextXAlignment = Enum.TextXAlignment.Right

	if touchUI then
		local D = C.DroneButtonSize
		local cluster = new("Frame", {
			Name = "DroneCluster",
			AnchorPoint = Vector2.new(1, 1),
			Position = UDim2.new(1, -10, 1, -8),
			Size = UDim2.fromOffset(220, 240),
			BackgroundTransparency = 1,
		}, layer)
		refs.droneScale = new("UIScale", {}, cluster)
		refs.up = makeButton(cluster, "Up", D, Vector2.new(166, 64), { "up" }, "UP", false, function(input)
			InputController.setTouchClimb(1, input)
		end)
		refs.down = makeButton(cluster, "Down", D, Vector2.new(166, 160), { "down" }, "DOWN", false, function(input)
			InputController.setTouchClimb(-1, input)
		end)
		refs.exit = makeButton(cluster, "Exit", C.ButtonSize, Vector2.new(70, 176), { "exit" }, "EXIT", false, function()
			DroneController.exit()
		end)
	else
		text(layer, "Hints", "WASD move    SPACE up    CTRL down    MOUSE look    G exit", UDim2.fromOffset(520, 16), UDim2.new(0.5, 0, 1, -22), Vector2.new(0.5, 1), WHITE, FONT)
	end
end

local function updateDrone()
	local battery = DroneController.battery()
	refs.batteryFill.Size = UDim2.fromScale(battery, 1)
	refs.batteryFill.BackgroundColor3 = if battery <= 0.25 then RED else GREEN
	refs.batteryText.Text = string.format("%d%%", math.floor(battery * 100 + 0.5))
	refs.recDot.BackgroundTransparency = if os.clock() % 1 < 0.6 then 0 else 0.8
end

-- Layout ----------------------------------------------------------------------------------------

local function hideDefaultJump()
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local touchGui = if playerGui then playerGui:FindFirstChild("TouchGui") else nil
	local frame = if touchGui then touchGui:FindFirstChild("TouchControlFrame") else nil
	local jump = if frame then frame:FindFirstChild("JumpButton") else nil
	if jump and jump:IsA("GuiObject") and jump.Visible then
		jump.Visible = false -- our JUMP sits in the right cluster
	end
	return frame
end

local function scaleFor(): number
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local short = math.min(size.X, size.Y)
	if touchUI then
		return math.clamp(short / C.BaseShortSide, C.MinScale, C.MaxScale)
	end
	return C.DesktopScale * math.clamp(short / 800, 0.9, 1.3)
end

local function layout()
	local u = scaleFor()
	refs.hotbarScale.Scale = if touchUI then u * 0.9 else u
	if touchUI then
		refs.clusterScale.Scale = u
		refs.sprintScale.Scale = u
		if refs.droneScale then
			refs.droneScale.Scale = u
		end
	end
end

-- Sprint goes just above the thumbstick, wherever the default controls put it.
local function placeSprint(controlFrame: Instance?)
	local holder = refs.sprintHolder
	if holder == nil then
		return
	end
	local u = scaleFor()
	local stick = if controlFrame then controlFrame:FindFirstChild("ThumbstickFrame") else nil
	local layerAbs = refs.gui.AbsolutePosition
	if stick and stick:IsA("GuiObject") and stick.AbsoluteSize.X > 0 then
		local x = stick.AbsolutePosition.X + stick.AbsoluteSize.X / 2 - layerAbs.X
		local y = stick.AbsolutePosition.Y - (C.ButtonSize * u) / 2 - 16 * u - layerAbs.Y
		holder.Position = UDim2.fromOffset(x, y)
	else
		holder.Position = UDim2.new(0, 70 * u, 1, -165 * u)
	end
end

-- Per frame -------------------------------------------------------------------------------------

local function update(dt: number)
	local mode = InputController.mode()
	local onFoot = mode == "Foot"
	refs.hotbar.Visible = onFoot
	refs.droneLayer.Visible = not onFoot
	HudController.setDroneMode(not onFoot)
	if onFoot then
		updateHotbar()
	else
		updateDrone()
	end

	if touchUI then
		refs.cluster.Visible = onFoot
		refs.sprintHolder.Visible = onFoot
		local alive = WeaponController.isAlive()
		local def = WeaponController.equippedDef()
		local gun = def ~= nil and def.fireMode ~= "Melee"

		-- FIRE pad
		local held = InputController.touchFireInput()
		if held == nil then
			firePress = nil
		end
		local reloading = WeaponController.reloadProgress() ~= nil
		refs.fireScale.Scale = if held then 0.93 else 1
		refs.fire.BackgroundColor3 = if held then ORANGE_PRESSED else ORANGE
		refs.fire.BackgroundTransparency = if alive and not reloading then 0.12 else 0.5
		refs.fireStroke.Transparency = if held then 0.1 else 0.5

		local aim: Button = refs.aim
		aim.available = alive and gun
		aim.active = InputController.isTouchAim() and aim.available
		local reload: Button = refs.reload
		reload.progress = WeaponController.reloadProgress()
		reload.available = WeaponController.canReload() or reload.progress ~= nil
		reload.active = false
		local gadget: Button = refs.gadget
		local gadgetDef = Gadgets.get(selectedGadget)
		local left = GadgetController.cooldownLeft(selectedGadget)
		showIcon(gadget, selectedGadget)
		gadget.available = alive and left <= 0
		gadget.progress = if left > 0 and gadgetDef then 1 - left / gadgetDef.cooldown else nil
		gadget.badge.Visible = left > 0
		gadget.badge.Text = tostring(math.ceil(left))
		if gadget.label then
			gadget.label.Text = if gadgetDef then gadgetDef.short else "GADGET"
		end
		for _, box in gadget.icons do
			box.Visible = box.Visible and left <= 0
		end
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
		sprint.active = InputController.isTouchSprint()
		if refs.up then
			refs.up.active = InputController.droneVertical() > 0
			refs.down.active = InputController.droneVertical() < 0
		end

		slowClock -= dt
		if slowClock <= 0 then
			slowClock = 0.5
			placeSprint(hideDefaultJump())
		end
	end
	for _, b in buttons do
		if b.pressed and (b.pressed.UserInputState == Enum.UserInputState.End or b.pressed.UserInputState == Enum.UserInputState.Cancel) then
			b.pressed = nil
		end
		paint(b)
	end
end

function ControlsController.start()
	local gui: ScreenGui = new("ScreenGui", {
		Name = "BlacklineControls",
		ResetOnSpawn = false,
		IgnoreGuiInset = false,
		ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets,
		DisplayOrder = 6,
	})
	refs.gui = gui
	buildHotbar(gui)
	if touchUI then
		buildFootTouch(gui)
	end
	buildDrone(gui)
	gui.Parent = player:WaitForChild("PlayerGui")
	layout()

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
		if input == firePress then
			firePress = nil
		end
	end
	UserInputService.InputEnded:Connect(release)
	UserInputService.TouchEnded:Connect(release)
	-- Mode changes and the Roblox menu clear held inputs in InputController; drop the pressed
	-- looks with them so nothing appears stuck.
	local function releaseAll()
		for _, b in buttons do
			b.pressed = nil
		end
		firePress = nil
	end
	InputController.ModeChanged:Connect(releaseAll)
	GuiService.MenuOpened:Connect(releaseAll)
	player.CharacterAdded:Connect(function()
		spawnedAt = os.clock()
		releaseAll()
	end)
	RunService.RenderStepped:Connect(update)
end

return ControlsController
