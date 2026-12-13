--!strict
-- SETTINGS (docs/blackline/FLOW_SPEC.md, "Client screens"): a Kit modal with four sliders (touch
-- sensitivity, ADS sensitivity, field of view, master volume) and three toggles.
--   * Every change is previewed at once by setting the Setting_<name> attribute on the local Player
--     (a local, non-replicating write). The readers: CameraController (fov, adsSensitivity,
--     touchSensitivity), InputController (autoSprint), FlowController (masterVolume through the
--     BlacklineMaster SoundGroup) and ControlsController (leftFire, once it reads it).
--   * Changes are sent with SettingsSave(settings) a moment after the last edit and again when the
--     modal closes. The server validates them, stores them in the profile and mirrors them back as
--     the same attributes, which overwrite the local preview.
-- Sliders drag on touch and mouse and also have -/+ buttons (44 px) for fine steps and gamepads.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local Colors = Kit.Colors
local Fonts = Kit.Fonts

local SettingsScreen = {}

export type SliderSpec = {
	key: string,
	label: string,
	min: number,
	max: number,
	step: number,
	default: number,
	unit: string, -- "x" | "deg" | "pct"
}
export type ToggleSpec = {
	key: string,
	label: string,
	hint: string,
	default: boolean,
}

-- Ranges, steps and defaults come from the schema the server enforces (Progression.Settings,
-- cleaned by ShopSystem's SettingsSave), so a slider can never offer a value the server clamps
-- away. Only the on-screen wording lives here.
local PRESENTATION: { [string]: { label: string, unit: string?, hint: string? } } = {
	touchSensitivity = { label = "TOUCH SENSITIVITY", unit = "x" },
	adsSensitivity = { label = "AIM (ADS) SENSITIVITY", unit = "x" },
	fov = { label = "FIELD OF VIEW", unit = "deg" },
	masterVolume = { label = "MASTER VOLUME", unit = "pct" },
	autoSprint = { label = "AUTO SPRINT", hint = "Push the stick fully forward to sprint." },
	leftFire = { label = "LEFT FIRE BUTTON", hint = "Adds a FIRE button for the left thumb (touch)." },
	reduceMotion = { label = "REDUCE MOTION", hint = "Reduce camera shake and automatic spins." },
}

local sliderSpecs: { SliderSpec } = {}
local toggleSpecs: { ToggleSpec } = {}
for _, key in Progression.SettingsOrder do
	local spec = Progression.Settings[key]
	if spec then
		local look = PRESENTATION[key]
		local label = if look then look.label else string.upper(spec.label)
		local default = spec.default
		if spec.kind == "number" and typeof(default) == "number" then
			local min = spec.min or 0
			local max = spec.max or 1
			local step = spec.step
			table.insert(sliderSpecs, {
				key = key,
				label = label,
				min = min,
				max = math.max(max, min),
				step = if step and step > 0 then step elseif max > min then (max - min) / 100 else 1,
				default = default,
				unit = (look and look.unit) or "x",
			})
		elseif spec.kind == "boolean" and typeof(default) == "boolean" then
			table.insert(toggleSpecs, {
				key = key,
				label = label,
				hint = (look and look.hint) or "",
				default = default,
			})
		end
	end
end

SettingsScreen.Sliders = sliderSpecs
SettingsScreen.Toggles = toggleSpecs

-- Layout (base pixels; the modal scales and fits the screen).
local MODAL_SIZE = Vector2.new(580, 336)
local LEFT_WIDTH = 320
local COLUMN_GAP = 20
local SLIDER_ROW = 62
local TOGGLE_ROW = 60
local SAVE_DELAY = 0.6 -- seconds after the last edit before SettingsSave fires

type Painter = (value: number | boolean) -> ()

local modal: Kit.Modal? = nil
local statusLabel: TextLabel? = nil
local painters: { [string]: Painter } = {}
local values: { [string]: number | boolean } = {}
local dragging: { [string]: boolean } = {}
local dirty = false
local saveToken = 0

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function snap(spec: SliderSpec, value: number): number
	local steps = math.round((value - spec.min) / spec.step)
	local snapped = math.clamp(spec.min + steps * spec.step, spec.min, spec.max)
	return math.round(snapped * 100) / 100 -- drop float noise (0.30000000004)
end

local function readNumber(spec: SliderSpec): number
	local value = player:GetAttribute("Setting_" .. spec.key)
	if isFinite(value) then
		return snap(spec, value :: number)
	end
	return spec.default
end

local function readBool(spec: ToggleSpec): boolean
	local value = player:GetAttribute("Setting_" .. spec.key)
	if typeof(value) == "boolean" then
		return value
	end
	return spec.default
end

local function format(spec: SliderSpec, value: number): string
	if spec.unit == "deg" then
		return string.format("%d°", math.round(value))
	elseif spec.unit == "pct" then
		return string.format("%d%%", math.round(value * 100))
	end
	return string.format("%.2fx", value)
end

local function setStatus(text: string, tone: Color3?)
	local label = statusLabel
	if label then
		label.Text = text
		label.TextColor3 = tone or Colors.Muted
	end
end

-- Builds the full settings table from the current values (unknown keys never leave the client).
local function payload(): { [string]: number | boolean }
	local out: { [string]: number | boolean } = {}
	for _, spec in SettingsScreen.Sliders do
		local value = values[spec.key]
		out[spec.key] = if typeof(value) == "number" then value else readNumber(spec)
	end
	for _, spec in SettingsScreen.Toggles do
		local value = values[spec.key]
		out[spec.key] = if typeof(value) == "boolean" then value else readBool(spec)
	end
	return out
end

local function flush()
	if not dirty then
		return
	end
	dirty = false
	saveToken += 1
	Net.event("SettingsSave"):FireServer(payload())
	setStatus("SAVED", Colors.Good)
end

local function scheduleSave()
	dirty = true
	saveToken += 1
	local token = saveToken
	setStatus("SAVING…", Colors.Muted)
	task.delay(SAVE_DELAY, function()
		if token == saveToken then
			flush()
		end
	end)
end

-- Stores, previews (local attribute) and repaints one setting; `commit` queues a save.
local function setValue(key: string, value: number | boolean, commit: boolean)
	values[key] = value
	player:SetAttribute("Setting_" .. key, value)
	local paint = painters[key]
	if paint then
		paint(value)
	end
	if commit then
		scheduleSave()
	end
end

----------------------------------------------------------------------------------------------------
-- Widgets

local function buildSlider(parent: Instance, spec: SliderSpec, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Slider_" .. spec.key,
		Size = UDim2.new(1, 0, 0, SLIDER_ROW),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
	Kit.text(row, spec.label, UDim2.new(1, -72, 0, 16), UDim2.fromOffset(0, 0), nil, {
		name = "Label",
		textSize = 13,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local valueLabel = Kit.text(row, "", UDim2.fromOffset(72, 16), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), {
		name = "Value",
		font = Fonts.Heavy,
		textSize = 13,
		alignX = Enum.TextXAlignment.Right,
	})
	local minus = Kit.button(row, "-", {
		name = "Minus",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.fromOffset(0, 18),
		textSize = 22,
	})
	local plus = Kit.button(row, "+", {
		name = "Plus",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, 0, 0, 18),
		anchor = Vector2.new(1, 0),
		textSize = 22,
	})
	-- The whole 44 px strip between the buttons is the drag target; the rail is drawn in its middle.
	local track: TextButton = Kit.new("TextButton", {
		Name = "Track",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -116, 0, 44),
		Position = UDim2.fromOffset(58, 18),
		ZIndex = 1,
	}, row)
	local rail: Frame = Kit.new("Frame", {
		Name = "Rail",
		Size = UDim2.new(1, 0, 0, 6),
		Position = UDim2.fromScale(0, 0.5),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Colors.Track,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, track)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, rail)
	local fill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Colors.Text,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, rail)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)
	local knob: Frame = Kit.new("Frame", {
		Name = "Knob",
		Size = UDim2.fromOffset(22, 22),
		Position = UDim2.fromScale(0, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = Colors.Text,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, rail)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)
	Kit.new("UIStroke", { Color = Colors.Graphite, Thickness = 3 }, knob)

	local function current(): number
		local value = values[spec.key]
		return if typeof(value) == "number" then value else readNumber(spec)
	end

	painters[spec.key] = function(value: number | boolean)
		if typeof(value) ~= "number" then
			return
		end
		local alpha = if spec.max > spec.min then (value - spec.min) / (spec.max - spec.min) else 0
		alpha = math.clamp(alpha, 0, 1)
		fill.Size = UDim2.fromScale(alpha, 1)
		knob.Position = UDim2.fromScale(alpha, 0.5)
		valueLabel.Text = format(spec, value)
		minus:setEnabled(value > spec.min + 1e-6)
		plus:setEnabled(value < spec.max - 1e-6)
	end

	local function valueAt(x: number): number
		local left = rail.AbsolutePosition.X
		local width = rail.AbsoluteSize.X
		if width <= 0 then
			return current()
		end
		local alpha = math.clamp((x - left) / width, 0, 1)
		return snap(spec, spec.min + alpha * (spec.max - spec.min))
	end

	minus.Activated:Connect(function()
		setValue(spec.key, snap(spec, current() - spec.step), true)
	end)
	plus.Activated:Connect(function()
		setValue(spec.key, snap(spec, current() + spec.step), true)
	end)

	local dragInput: InputObject? = nil
	local function isMouse(input: InputObject): boolean
		return input.UserInputType == Enum.UserInputType.MouseButton1
	end
	track.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch then
			dragInput = input
			dragging[spec.key] = true
			setValue(spec.key, valueAt(input.Position.X), false)
		end
	end)
	UserInputService.InputChanged:Connect(function(input: InputObject)
		local held = dragInput
		if held == nil then
			return
		end
		if input == held or (isMouse(held) and input.UserInputType == Enum.UserInputType.MouseMovement) then
			local value = valueAt(input.Position.X)
			if value ~= current() then
				setValue(spec.key, value, false)
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		local held = dragInput
		if held == nil then
			return
		end
		if input == held or (isMouse(held) and isMouse(input)) then
			dragInput = nil
			dragging[spec.key] = nil
			scheduleSave()
		end
	end)
end

local function buildToggle(parent: Instance, spec: ToggleSpec, order: number)
	local row: Frame = Kit.new("Frame", {
		Name = "Toggle_" .. spec.key,
		Size = UDim2.new(1, 0, 0, TOGGLE_ROW),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
	Kit.text(row, spec.label, UDim2.new(1, -96, 0, 16), UDim2.fromOffset(0, 4), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 13,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	Kit.text(row, spec.hint, UDim2.new(1, -96, 0, 40), UDim2.fromOffset(0, 22), nil, {
		name = "Hint",
		font = Fonts.Medium,
		textSize = 11,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	local switch = Kit.button(row, "OFF", {
		name = "Switch",
		size = UDim2.fromOffset(84, 44),
		position = UDim2.new(1, 0, 0, 4),
		anchor = Vector2.new(1, 0),
	})
	painters[spec.key] = function(value: number | boolean)
		local on = value == true
		switch:setLabel(if on then "ON" else "OFF")
		switch:setSelected(on)
	end
	switch.Activated:Connect(function()
		local value = values[spec.key]
		local on = if typeof(value) == "boolean" then value else readBool(spec)
		setValue(spec.key, not on, true)
	end)
end

-- Pulls the current values from the attributes (server mirror or local preview) into the widgets.
local function syncFromAttributes()
	for _, spec in SettingsScreen.Sliders do
		if not dragging[spec.key] then
			local value = readNumber(spec)
			values[spec.key] = value
			local paint = painters[spec.key]
			if paint then
				paint(value)
			end
		end
	end
	for _, spec in SettingsScreen.Toggles do
		local value = readBool(spec)
		values[spec.key] = value
		local paint = painters[spec.key]
		if paint then
			paint(value)
		end
	end
end

local function build(): Kit.Modal
	local m = Kit.modal("Settings", { title = "SETTINGS", size = MODAL_SIZE })
	local body = m.body

	local left: Frame = Kit.new("Frame", {
		Name = "Sliders",
		Size = UDim2.new(0, LEFT_WIDTH, 1, 0),
		BackgroundTransparency = 1,
	}, body)
	Kit.list(left, Enum.FillDirection.Vertical, 4)
	for index, spec in SettingsScreen.Sliders do
		buildSlider(left, spec, index)
	end

	local right: Frame = Kit.new("Frame", {
		Name = "Toggles",
		Size = UDim2.new(1, -(LEFT_WIDTH + COLUMN_GAP), 1, 0),
		Position = UDim2.fromOffset(LEFT_WIDTH + COLUMN_GAP, 0),
		BackgroundTransparency = 1,
	}, body)
	local toggles: Frame = Kit.new("Frame", {
		Name = "List",
		Size = UDim2.new(1, 0, 1, -76),
		BackgroundTransparency = 1,
	}, right)
	Kit.list(toggles, Enum.FillDirection.Vertical, 6)
	for index, spec in SettingsScreen.Toggles do
		buildToggle(toggles, spec, index)
	end

	statusLabel = Kit.text(right, "CHANGES SAVE AUTOMATICALLY", UDim2.new(1, 0, 0, 16), UDim2.new(0, 0, 1, -56), Vector2.new(0, 1), {
		name = "SaveStatus",
		font = Fonts.Medium,
		textSize = 11,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local reset = Kit.button(right, "RESET DEFAULTS", {
		name = "Reset",
		size = UDim2.new(1, 0, 0, 44),
		position = UDim2.fromScale(0, 1),
		anchor = Vector2.new(0, 1),
		textSize = 15,
	})
	reset.Activated:Connect(function()
		for _, spec in SettingsScreen.Sliders do
			setValue(spec.key, spec.default, false)
		end
		for _, spec in SettingsScreen.Toggles do
			setValue(spec.key, spec.default, false)
		end
		scheduleSave()
	end)

	m.Opened:Connect(function()
		syncFromAttributes()
		setStatus("CHANGES SAVE AUTOMATICALLY", Colors.Muted)
	end)
	m.Closed:Connect(function()
		table.clear(dragging)
		flush()
	end)
	-- The server's mirror (or another screen) changed a setting while the modal is open.
	player.AttributeChanged:Connect(function(name: string)
		if string.sub(name, 1, 8) ~= "Setting_" then
			return
		end
		if dirty then
			-- The mirror of an earlier save landed while newer edits still wait to be sent: keep
			-- the newer local preview so the slider does not jump back and the next save is right.
			local mine = values[string.sub(name, 9)]
			if mine ~= nil and player:GetAttribute(name) ~= mine then
				player:SetAttribute(name, mine)
			end
			return
		end
		if m:isOpen() then
			syncFromAttributes()
		end
	end)
	return m
end

local function ensure(): Kit.Modal
	local existing = modal
	if existing then
		return existing
	end
	local created = build()
	modal = created
	return created
end

function SettingsScreen.open()
	ensure():open()
end

function SettingsScreen.close()
	local m = modal
	if m then
		m:close()
	end
end

function SettingsScreen.isOpen(): boolean
	local m = modal
	return m ~= nil and m:isOpen()
end

-- The common screen interface ({ show, hide, isOpen }).
SettingsScreen.show = SettingsScreen.open
SettingsScreen.hide = SettingsScreen.close

return SettingsScreen
