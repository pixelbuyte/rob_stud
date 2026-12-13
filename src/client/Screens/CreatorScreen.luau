--!strict
-- CREATOR MODE console (docs/blackline/CREATOR_MODE.md section 4.4; owner decision D19).
-- A Kit modal "CreatorConsole" restyled as dark glass with a cyan-to-magenta edge, plus the small
-- CREATOR launcher button (ScreenGui "CreatorLauncher", top right under the Roblox top bar).
--   * Header: CREATOR MODE ON/OFF (CreatorClient.setEnabled), ENABLE ALL / DISABLE ALL
--     (CreatorClient.setAll), and a session chip in the title bar: "TEST SESSION - NO REWARDS"
--     while CreatorClient.testSession(), "REWARDS OFF" while the Creator_RewardsOff attribute is set.
--   * Tabs on a rail at the left: POWERS, COMBAT, TARGET, WORLD, TESTS. Switch rows come from
--     CreatorCatalog (order, name, description) in the SettingsScreen toggle-row pattern (label
--     left, switch right), two to a row. A switch shows the replicated state and never flips
--     locally: a tap marks it pending (orange outline, "...") until CreatorClient.Changed arrives.
--   * POWERS also has the SPEED slider (x1.0-x4.0, CreatorConfig.Speed.Step); COMBAT the CAST
--     DOMAIN and BURST buttons; TARGET the freeze chips (8 / 12 / 15), the target panel from
--     CreatorClient.targetInfo(CreatorClient.target()) (refreshed on TargetChanged and 4 times a
--     second while open) and FREEZE / DETONATE / TRACK; WORLD and TESTS the one-shot actions.
--   * Every control calls CreatorClient only (no remotes here). The server re-checks everything.
--   * Touch: the compact size (Ui.ConsoleSizeCompact) and every control at least 44 screen pixels
--     after the modal's scale. Gamepad: the master switch is selected on open, L1 / R1 change tab,
--     B closes. While open the mouse is free (first-person play locks it).
--   * Nothing is created for a player who is not authorized; losing authorization tears it down.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)
local UIFolder = script.Parent.Parent.UI
local Kit = require(UIFolder.Kit)
local CreatorClient = require(UIFolder.CreatorClient)
local CreatorHud = require(UIFolder.CreatorHud) -- shared on-screen measuring for the launcher

local player = Players.LocalPlayer
local UI = CreatorConfig.Ui
local Colors = Kit.Colors
local Fonts = Kit.Fonts
local MIN_TOUCH = Kit.Layout.MinTouch

local CreatorScreen = {}

export type Tab = "POWERS" | "COMBAT" | "TARGET" | "WORLD" | "TESTS"
type ToggleId = "Fly" | "SuperSpeed" | "SuperJump" | "Dodge" | "OneShot" | "Goggles" | "Betrayal" | "Domain"
	| "BuildingSlash" | "HandCombat" | "OverloadBurst" | "NoCooldowns" | "Shielded"
type Maid = { () -> () }
type Pending = { want: boolean, at: number }
type ActionSpec = { label: string, name: string, run: () -> (), enabled: (() -> boolean)? }
type Built = {
	modal: Kit.Modal,
	compact: boolean,
	tap: number,
	maid: Maid, -- lives as long as the modal
	openMaid: Maid, -- lives while it is open
	pages: { [Tab]: ScrollingFrame },
	tabButtons: { [Tab]: Kit.Button },
	tab: Tab,
	painters: { () -> () }, -- repaint from CreatorClient state
	tickers: { () -> () }, -- run 4 times a second while open
	first: GuiObject?, -- gamepad selection on open
	chip: TextLabel,
}
type Launcher = {
	gui: ScreenGui,
	area: Frame,
	button: TextButton,
	dot: Frame,
	maid: Maid,
	key: string,
	clock: number,
}

local TABS: { Tab } = { "POWERS", "COMBAT", "TARGET", "WORLD", "TESTS" }
local TAB_SET: { [string]: boolean } = { POWERS = true, COMBAT = true, TARGET = true, WORLD = true, TESTS = true }

-- Which switches live on which tab (contract order; rows are sorted by CreatorCatalog order).
local TAB_TOGGLES: { [string]: { ToggleId } } = {
	POWERS = { "Fly", "SuperSpeed", "SuperJump", "Dodge", "NoCooldowns", "Shielded" },
	COMBAT = { "OneShot", "HandCombat", "OverloadBurst", "Domain", "BuildingSlash", "Betrayal" },
	TARGET = { "Goggles" },
}

-- Plain words for each switch, shown in cyan before the catalog description when the catalog
-- name differs ("NULL ROUND" -> "ONE SHOT").
local TOGGLE_WORDS: { [string]: string } = {
	Fly = "FLY",
	SuperSpeed = "SUPER SPEED",
	SuperJump = "SUPER JUMP",
	Dodge = "DODGE",
	OneShot = "ONE SHOT",
	Goggles = "GOGGLES",
	Betrayal = "BETRAYAL",
	Domain = "DOMAIN",
	BuildingSlash = "BUILDING SLASH",
	HandCombat = "HAND COMBAT",
	OverloadBurst = "OVERLOAD BURST",
	NoCooldowns = "NO COOLDOWNS",
	Shielded = "SHIELDED",
}

-- Presentation only (base pixels inside the modal unless noted).
local TITLE = "CREATOR MODE // BLACKLINE"
local MASTER = "CreatorMode" -- pending key for the master switch
local TAP_MAX = 56 -- touch targets grow to stay >= 44 screen pixels when the modal scales down
local GAP = 8
local RAIL_W = 132
local RAIL_W_COMPACT = 104
local SWITCH_W = 76
local SWITCH_W_COMPACT = 64
local ROW_MIN = 60
local ROW_MIN_COMPACT = 56
local TARGET_PANEL_H = 104
local CHIP_W = 196
local CHIP_W_COMPACT = 172
local PENDING_SECONDS = 2.5 -- a switch stops looking pending if nothing came back
local TICK_SECONDS = 0.25 -- target panel / cooldown labels while open
local SPEED_SEND_GAP = 0.12 -- seconds between SetSpeed sends while dragging
local SPEED_HOLD = 1.5 -- seconds the slider keeps the local value while the attribute catches up
local TOGGLE_DEBOUNCE = 0.15 -- toggle() twice in this window (Backquote + ConsoleRequested) counts once
local LAUNCHER_ASPECT = 2.3
local LAUNCHER_MARGIN = 6
local LAUNCHER_SCAN = 6
local LAUNCHER_EVERY = 0.5
local LAUNCHER_ORDER_OFFSET = 2 -- above the HQ overlay (8) so its taps reach the button; below Kit modals
local MOUSE_STEP = "BlacklineCreatorConsoleMouse"
local CAS_TABS = "BlacklineCreatorConsoleTabs"
local ON_FILL = UI.Cyan:Lerp(UI.Glass, 0.5)
local TAB_FILL = UI.Magenta:Lerp(UI.Glass, 0.45)
local CELL_T = 0.4

-- State -----------------------------------------------------------------------------------------

local built: Built? = nil
local launcher: Launcher? = nil
local watchMaid: Maid = {}
local watching = false
local pending: { [string]: Pending } = {}
local paintQueued = false
local lastToggleAt = -math.huge
local mouseBound = false
local speedPreview: number? = nil
local speedPreviewAt = 0
local speedSentAt = 0
local speedDirty = false
local speedDragging = false
local freezePending: number? = nil
local freezePendingAt = 0

-- Helpers ---------------------------------------------------------------------------------------

local function track(m: Maid, connection: RBXScriptConnection)
	table.insert(m, function()
		connection:Disconnect()
	end)
end

-- Shared.Util.Signal returns a disconnect function; accept an RBXScriptConnection too.
local function trackSignal(m: Maid, handle: any)
	if typeof(handle) == "function" then
		table.insert(m, handle)
	elseif typeof(handle) == "RBXScriptConnection" then
		track(m, handle)
	end
end

local function cleanup(m: Maid)
	for index = #m, 1, -1 do
		local fn = m[index]
		m[index] = nil
		local ok, err = pcall(fn)
		if not ok then
			warn("[CreatorScreen] cleanup failed: " .. tostring(err))
		end
	end
end

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function escape(text: string): string
	local out = string.gsub(text, "&", "&amp;")
	out = string.gsub(out, "<", "&lt;")
	out = string.gsub(out, ">", "&gt;")
	return out
end

local function authorized(): boolean
	local ok, value = pcall(CreatorClient.isAuthorized)
	return ok and value == true
end

local function enabled(): boolean
	local ok, value = pcall(CreatorClient.isEnabled)
	return ok and value == true
end

local function isOn(id: ToggleId): boolean
	local ok, value = pcall(CreatorClient.isOn, id)
	return ok and value == true
end

local function cooldownLeft(action: string): number
	local ok, value = pcall(CreatorClient.cooldownLeft, action)
	return if ok and isFinite(value) then math.max(value :: number, 0) else 0
end

local function currentTarget(): Model?
	local ok, value = pcall(CreatorClient.target)
	if ok and typeof(value) == "Instance" and (value :: Instance):IsA("Model") then
		return value :: Model
	end
	return nil
end

local function speedValue(): number
	local ok, value = pcall(CreatorClient.speedMul)
	return if ok and isFinite(value) then value :: number else CreatorConfig.Speed.Default
end

local function freezeValue(): number
	local ok, value = pcall(CreatorClient.freezeSeconds)
	return if ok and isFinite(value) then value :: number else CreatorConfig.Freeze.DefaultSeconds
end

local function snapSpeed(value: number): number
	local spec = CreatorConfig.Speed
	local step = if spec.Step > 0 then spec.Step else 0.1
	local snapped = spec.Min + math.floor((value - spec.Min) / step + 0.5) * step
	snapped = math.clamp(snapped, spec.Min, spec.Max)
	return math.floor(snapped * 100 + 0.5) / 100
end

-- Pending switch state: the value the player asked for until the replicated one matches.
local function shownState(key: string, actual: boolean): (boolean, boolean)
	local p = pending[key]
	if p and (p.want == actual or os.clock() - p.at > PENDING_SECONDS) then
		pending[key] = nil
		p = nil
	end
	if p then
		return p.want, true
	end
	return actual, false
end

local function paintSwitch(button: Kit.Button, on: boolean, waiting: boolean, onText: string, offText: string)
	if waiting then
		button:setPrimary(false)
		button:setSelected(true)
		button:setLabel("...")
	else
		button:setSelected(false)
		button:setPrimary(on)
		button:setLabel(if on then onText else offText)
	end
end

-- Modal scale the way Kit.scale fits it (the modal gui is full screen), so a control can be made
-- big enough to stay >= 44 screen pixels on small phones.
local function panelScaleFor(size: Vector2): number
	local camera = workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(844, 390)
	local margin = Kit.Layout.FitMargin * 2
	local s = Kit.getScale()
	if viewport.X > margin + 10 and viewport.Y > margin + 10 then
		s = math.min(s, (viewport.X - margin) / size.X, (viewport.Y - margin) / size.Y)
	end
	return math.max(s, 0.3)
end

-- Repaint -------------------------------------------------------------------------------------

local function paintAll()
	local b = built
	if b == nil then
		return
	end
	for _, painter in b.painters do
		local ok, err = pcall(painter)
		if not ok then
			warn("[CreatorScreen] paint failed: " .. tostring(err))
		end
	end
end

local function queuePaint()
	if paintQueued then
		return
	end
	paintQueued = true
	task.defer(function()
		paintQueued = false
		paintAll()
	end)
end

-- Mouse (first-person play locks it; the console needs it) ----------------------------------------

local function freeMouse()
	UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	UserInputService.MouseIconEnabled = true
end

local function bindMouse()
	if not mouseBound then
		RunService:BindToRenderStep(MOUSE_STEP, Enum.RenderPriority.Last.Value, freeMouse)
		mouseBound = true
	end
end

local function unbindMouse()
	if mouseBound then
		RunService:UnbindFromRenderStep(MOUSE_STEP)
		mouseBound = false
		-- Only live play hides the cursor (first person); the other views keep it.
		local flow = player:GetAttribute("FlowState")
		if flow == nil or flow == "InMatch" then
			UserInputService.MouseIconEnabled = false
		end
	end
end

-- Building blocks ---------------------------------------------------------------------------------

local function caption(parent: Instance, text: string, order: number, color: Color3?): TextLabel
	return Kit.text(parent, text, UDim2.new(1, 0, 0, 18), UDim2.new(), nil, {
		name = "Caption",
		font = Fonts.Heavy,
		textSize = 12,
		color = color or UI.Cyan,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
		layoutOrder = order,
	})
end

local function glassCell(parent: Instance, name: string, size: UDim2, position: UDim2): Frame
	local cell: Frame = Kit.new("Frame", {
		Name = name,
		Size = size,
		Position = position,
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = CELL_T,
		BorderSizePixel = 0,
	}, parent)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, cell)
	Kit.new("UIStroke", {
		Color = UI.Cyan,
		Transparency = 0.75,
		Thickness = 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, cell)
	return cell
end

local function row(parent: Instance, name: string, height: number, order: number): Frame
	return Kit.new("Frame", {
		Name = name,
		Size = UDim2.new(1, 0, 0, height),
		BackgroundTransparency = 1,
		LayoutOrder = order,
	}, parent)
end

-- One switch cell (SettingsScreen toggle-row pattern: label and hint left, switch right).
local function toggleCell(b: Built, parent: Instance, id: ToggleId, slot: number)
	local entry = CreatorCatalog.forToggle(id)
	local words = TOGGLE_WORDS[id] or string.upper(id)
	local name = if entry then string.upper(entry.name) else words
	local description = if entry then entry.description else ""
	local switchW = if b.compact then SWITCH_W_COMPACT else SWITCH_W
	local cell = glassCell(parent, "Toggle_" .. id, UDim2.new(0.5, -GAP / 2, 1, 0), UDim2.new(slot * 0.5, slot * GAP / 2, 0, 0))
	Kit.pad(cell, 8, 6, 4, 4)
	local textW = -(switchW + 8)
	Kit.text(cell, name, UDim2.new(1, textW, 0, 16), UDim2.fromOffset(0, 2), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 13,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local hint = if words ~= name
		then string.format('<font color="#%s">%s</font>  %s', UI.Cyan:ToHex(), escape(words), escape(description))
		else escape(description)
	Kit.text(cell, hint, UDim2.new(1, textW, 1, -20), UDim2.fromOffset(0, 19), nil, {
		name = "Hint",
		font = Fonts.Medium,
		textSize = 10,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		truncate = true,
		rich = true,
	})
	local switch = Kit.button(cell, "OFF", {
		name = "Switch",
		fill = ON_FILL,
		size = UDim2.fromOffset(switchW, b.tap),
		position = UDim2.new(1, 0, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 13,
	})
	switch.Activated:Connect(function()
		if not enabled() then
			return
		end
		local now, _ = shownState(id, isOn(id))
		pending[id] = { want = not now, at = os.clock() }
		if CreatorClient.toggle(id, not now) == false then
			pending[id] = nil -- not sent (throttled or refused locally): show the real state again
		end
		paintAll()
	end)
	table.insert(b.painters, function()
		local on, waiting = shownState(id, isOn(id))
		paintSwitch(switch, on, waiting, "ON", "OFF")
		switch:setEnabled(enabled())
	end)
end

-- Switch rows for a tab, two to a row, in CreatorCatalog order.
local function toggleRows(b: Built, page: Instance, ids: { ToggleId }, order: number): number
	local sorted = table.clone(ids)
	local rank: { [string]: number } = {}
	for index, id in ids do
		local entry = CreatorCatalog.forToggle(id)
		rank[id] = if entry and isFinite(entry.order) then entry.order else 1000 + index
	end
	table.sort(sorted, function(p: ToggleId, r: ToggleId): boolean
		return rank[p] < rank[r]
	end)
	local height = math.max(b.tap + 12, if b.compact then ROW_MIN_COMPACT else ROW_MIN)
	local index = 1
	while index <= #sorted do
		local holder = row(page, "Row" .. order, height, order)
		toggleCell(b, holder, sorted[index], 0)
		if sorted[index + 1] then
			toggleCell(b, holder, sorted[index + 1], 1)
		end
		index += 2
		order += 1
	end
	return order
end

-- Rows of evenly sized action buttons. Returns the next layout order and the buttons by name.
local function buttonRow(b: Built, page: Instance, specs: { ActionSpec }, columns: number, order: number): (number, { [string]: Kit.Button })
	local byName: { [string]: Kit.Button } = {}
	local index = 1
	while index <= #specs do
		local holder = row(page, "Buttons" .. order, b.tap, order)
		for column = 0, columns - 1 do
			local spec = specs[index + column]
			if spec == nil then
				break
			end
			local button = Kit.button(holder, spec.label, {
				name = spec.name,
				size = UDim2.new(1 / columns, -GAP * (columns - 1) / columns, 0, b.tap),
				position = UDim2.new(column / columns, column * GAP / columns, 0, 0),
				textSize = if b.compact then 13 else 14,
			})
			button.Activated:Connect(function()
				if not enabled() then
					return
				end
				local gate = spec.enabled
				if gate and not gate() then
					return
				end
				spec.run()
			end)
			local gate = spec.enabled
			table.insert(b.painters, function()
				button:setEnabled(enabled() and (gate == nil or gate()))
			end)
			byName[spec.name] = button
		end
		index += columns
		order += 1
	end
	return order, byName
end

-- "Turn creator mode on" line at the top of every page while it is off.
local function offNotice(b: Built, page: Instance)
	local label = Kit.text(page, "CREATOR MODE IS OFF - TURN IT ON ABOVE", UDim2.new(1, 0, 0, 20), UDim2.new(), nil, {
		name = "OffNotice",
		font = Fonts.Heavy,
		textSize = 12,
		color = UI.Magenta,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
		layoutOrder = 0,
	})
	table.insert(b.painters, function()
		label.Visible = not enabled()
	end)
end

-- SPEED slider (SettingsScreen pattern: - / drag track / +). Sends CreatorClient.setSpeed, at most
-- every SPEED_SEND_GAP while dragging and once more on release.
local function speedRow(b: Built, page: Instance, order: number)
	local spec = CreatorConfig.Speed
	local holder = row(page, "Speed", b.tap + 22, order)
	local entry = CreatorCatalog.forToggle("SuperSpeed")
	local title = if entry then string.upper(entry.name) .. " SPEED" else "SPEED"
	Kit.text(holder, title, UDim2.new(1, -72, 0, 16), UDim2.fromOffset(0, 0), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 12,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local valueLabel = Kit.text(holder, "", UDim2.fromOffset(72, 16), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), {
		name = "Value",
		font = Fonts.Heavy,
		textSize = 13,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Right,
	})
	local minus = Kit.button(holder, "-", {
		name = "Minus",
		size = UDim2.fromOffset(b.tap, b.tap),
		position = UDim2.fromOffset(0, 20),
		textSize = 22,
	})
	local plus = Kit.button(holder, "+", {
		name = "Plus",
		size = UDim2.fromOffset(b.tap, b.tap),
		position = UDim2.new(1, 0, 0, 20),
		anchor = Vector2.new(1, 0),
		textSize = 22,
	})
	-- The whole strip between the buttons is the drag target; the rail is drawn in its middle.
	local trackButton: TextButton = Kit.new("TextButton", {
		Name = "Track",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -(b.tap * 2 + 28), 0, b.tap),
		Position = UDim2.fromOffset(b.tap + 14, 20),
		ZIndex = 1,
	}, holder)
	local rail: Frame = Kit.new("Frame", {
		Name = "Rail",
		Size = UDim2.new(1, 0, 0, 6),
		Position = UDim2.fromScale(0, 0.5),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Colors.Track,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, trackButton)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, rail)
	local fill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = UI.Cyan,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, rail)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, fill)
	Kit.new("UIGradient", { Color = ColorSequence.new(UI.Cyan, UI.Magenta) }, fill)
	local knob: Frame = Kit.new("Frame", {
		Name = "Knob",
		Size = UDim2.fromOffset(22, 22),
		Position = UDim2.fromScale(0, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = UI.Text,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, rail)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)
	Kit.new("UIStroke", { Color = UI.Magenta, Thickness = 3 }, knob)

	local function current(): number
		local preview = speedPreview
		if preview ~= nil then
			if speedDragging or speedDirty then
				return preview
			end
			local actual = speedValue()
			if math.abs(actual - preview) < 1e-3 or os.clock() - speedPreviewAt > SPEED_HOLD then
				speedPreview = nil
				return actual
			end
			return preview
		end
		return speedValue()
	end

	local function paintSpeed()
		local value = current()
		local alpha = if spec.Max > spec.Min then (value - spec.Min) / (spec.Max - spec.Min) else 0
		alpha = math.clamp(alpha, 0, 1)
		fill.Size = UDim2.fromScale(alpha, 1)
		knob.Position = UDim2.fromScale(alpha, 0.5)
		valueLabel.Text = string.format("x%.1f", value)
		local on = enabled()
		minus:setEnabled(on and value > spec.Min + 1e-6)
		plus:setEnabled(on and value < spec.Max - 1e-6)
		knob.BackgroundTransparency = if on then 0 else 0.5
	end
	table.insert(b.painters, paintSpeed)

	local function send(value: number, final: boolean)
		speedPreview = value
		speedPreviewAt = os.clock()
		local now = os.clock()
		if final or now - speedSentAt >= SPEED_SEND_GAP then
			speedSentAt = now
			speedDirty = false
			CreatorClient.setSpeed(value)
		else
			speedDirty = true
		end
		paintSpeed()
	end
	-- A throttled value still waiting goes out on the next tick.
	table.insert(b.tickers, function()
		if speedDirty and os.clock() - speedSentAt >= SPEED_SEND_GAP then
			local value = speedPreview
			if value ~= nil then
				send(value, true)
			else
				speedDirty = false
			end
		end
		if speedPreview ~= nil and not speedDragging then
			paintSpeed()
		end
	end)

	local function valueAt(x: number): number
		local left = rail.AbsolutePosition.X
		local width = rail.AbsoluteSize.X
		if width <= 0 then
			return current()
		end
		local alpha = math.clamp((x - left) / width, 0, 1)
		return snapSpeed(spec.Min + alpha * (spec.Max - spec.Min))
	end

	minus.Activated:Connect(function()
		if enabled() then
			send(snapSpeed(current() - spec.Step), true)
		end
	end)
	plus.Activated:Connect(function()
		if enabled() then
			send(snapSpeed(current() + spec.Step), true)
		end
	end)

	local dragInput: InputObject? = nil
	local function isMouse(input: InputObject): boolean
		return input.UserInputType == Enum.UserInputType.MouseButton1
	end
	local function stopDrag()
		if dragInput == nil then
			return
		end
		dragInput = nil
		speedDragging = false
		local value = speedPreview
		if value ~= nil then
			send(value, true)
		end
	end
	trackButton.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if (kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.Touch) and enabled() then
			dragInput = input
			speedDragging = true
			send(valueAt(input.Position.X), false)
		end
	end)
	track(b.maid, UserInputService.InputChanged:Connect(function(input: InputObject)
		local held = dragInput
		if held == nil then
			return
		end
		if input == held or (isMouse(held) and input.UserInputType == Enum.UserInputType.MouseMovement) then
			local value = valueAt(input.Position.X)
			if value ~= current() then
				send(value, false)
			end
		end
	end))
	track(b.maid, UserInputService.InputEnded:Connect(function(input: InputObject)
		local held = dragInput
		if held ~= nil and (input == held or (isMouse(held) and isMouse(input))) then
			stopDrag()
		end
	end))
	trackSignal(b.maid, b.modal.Closed:Connect(stopDrag))
end

-- FREEZE TIME chips (8 / 12 / 15 s, CreatorClient.setFreezeSeconds).
local function freezeRow(b: Built, page: Instance, order: number)
	local holder = row(page, "FreezeTime", b.tap, order)
	Kit.text(holder, "FREEZE TIME", UDim2.new(0.3, 0, 1, 0), UDim2.new(), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 12,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local strip: Frame = Kit.new("Frame", {
		Name = "Chips",
		Size = UDim2.new(0.7, 0, 1, 0),
		Position = UDim2.fromScale(0.3, 0),
		BackgroundTransparency = 1,
	}, holder)
	local choices = CreatorConfig.Freeze.Choices
	local count = math.max(#choices, 1)
	for index, seconds in choices do
		local column = index - 1
		local chipButton = Kit.button(strip, string.format("%ds", seconds), {
			name = "Freeze" .. tostring(seconds),
			fill = ON_FILL,
			size = UDim2.new(1 / count, -GAP * (count - 1) / count, 0, b.tap),
			position = UDim2.new(column / count, column * GAP / count, 0, 0),
			textSize = 14,
		})
		chipButton.Activated:Connect(function()
			if not enabled() then
				return
			end
			freezePending = seconds
			freezePendingAt = os.clock()
			CreatorClient.setFreezeSeconds(seconds)
			paintAll()
		end)
		table.insert(b.painters, function()
			local actual = freezeValue()
			local want = freezePending
			if want ~= nil and (want == actual or os.clock() - freezePendingAt > PENDING_SECONDS) then
				freezePending = nil
				want = nil
			end
			local selected = math.abs(actual - seconds) < 1e-3
			if want ~= nil then
				chipButton:setPrimary(false)
				chipButton:setSelected(want == seconds)
			else
				chipButton:setSelected(false)
				chipButton:setPrimary(selected)
			end
			chipButton:setEnabled(enabled())
		end)
	end
end

-- The locked target (CreatorClient.targetInfo(CreatorClient.target())).
local function targetPanel(b: Built, page: Instance, order: number)
	local holder = row(page, "Target", TARGET_PANEL_H, order)
	local panel = glassCell(holder, "Panel", UDim2.fromScale(1, 1), UDim2.new())
	local stroke = panel:FindFirstChildOfClass("UIStroke")
	if stroke then
		stroke.Transparency = 0.35
	end
	Kit.pad(panel, 10, 10, 6, 6)
	local nameLabel = Kit.text(panel, "", UDim2.new(0.62, 0, 0, 18), UDim2.new(), nil, {
		name = "TargetName",
		font = Fonts.Heavy,
		textSize = 15,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local distanceLabel = Kit.text(panel, "", UDim2.new(0.38, 0, 0, 18), UDim2.fromScale(1, 0), Vector2.new(1, 0), {
		name = "Distance",
		font = Fonts.Heavy,
		textSize = 13,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Right,
	})
	local teamLabel = Kit.text(panel, "", UDim2.new(1, 0, 0, 14), UDim2.fromOffset(0, 20), nil, {
		name = "Team",
		font = Fonts.Bold,
		textSize = 11,
		color = Colors.Muted,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
	})
	local rail: Frame = Kit.new("Frame", {
		Name = "HpRail",
		Size = UDim2.new(1, 0, 0, 8),
		Position = UDim2.fromOffset(0, 38),
		BackgroundColor3 = Colors.Track,
		BorderSizePixel = 0,
	}, panel)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, rail)
	local hpFill: Frame = Kit.new("Frame", {
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Colors.Good,
		BorderSizePixel = 0,
	}, rail)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, hpFill)
	local hpLabel = Kit.text(panel, "", UDim2.new(1, 0, 0, 14), UDim2.fromOffset(0, 49), nil, {
		name = "Hp",
		font = Fonts.Bold,
		textSize = 11,
		color = UI.Text,
		alignX = Enum.TextXAlignment.Left,
	})
	local statusLabel = Kit.text(panel, "", UDim2.new(1, 0, 1, -66), UDim2.fromOffset(0, 66), nil, {
		name = "Status",
		font = Fonts.Bold,
		textSize = 11,
		color = UI.Ice,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		truncate = true,
	})
	local emptyLabel = Kit.text(panel, "", UDim2.fromScale(1, 1), UDim2.new(), nil, {
		name = "NoTarget",
		font = Fonts.Medium,
		textSize = 12,
		color = Colors.Muted,
		wrap = true,
		rich = true,
	})
	local goggles = CreatorCatalog.forToggle("Goggles")
	local gogglesName = if goggles then string.upper(goggles.name) else "GOGGLES"
	local keyHint = CreatorHud.keyHint("Goggles", false)
	emptyLabel.Text = string.format(
		'<font color="#%s"><b>NO TARGET</b></font>\nTurn on %s, open them (%s or the GOGGLES button) and aim at a bot, dummy or player.',
		UI.Magenta:ToHex(),
		escape(gogglesName),
		if keyHint ~= "" then escape(keyHint) else "the goggles key"
	)
	local detail: { GuiObject } = { nameLabel, distanceLabel, teamLabel, rail, hpLabel, statusLabel }

	local function paintTarget()
		if b.tab ~= "TARGET" then
			return -- only the visible page asks for target info
		end
		local model = currentTarget()
		local info: any = nil
		if model then
			local ok, value = pcall(CreatorClient.targetInfo, model)
			if ok and typeof(value) == "table" then
				info = value
			end
		end
		local has = info ~= nil
		for _, object in detail do
			object.Visible = has
		end
		emptyLabel.Visible = not has
		if not has then
			return
		end
		nameLabel.Text = string.upper(tostring(info.name or (if model then model.Name else "")))
		local team = info.team
		local teams: any = Config.Teams
		local teamInfo = if typeof(team) == "string" then teams[team] else nil
		if teamInfo then
			teamLabel.Text = "TEAM " .. tostring(teamInfo.DisplayName)
			teamLabel.TextColor3 = teamInfo.Color
		elseif typeof(team) == "string" and team ~= "" then
			teamLabel.Text = "TEAM " .. string.upper(team)
			teamLabel.TextColor3 = UI.Text
		else
			teamLabel.Text = "NO TEAM"
			teamLabel.TextColor3 = Colors.Muted
		end
		local health = if isFinite(info.health) then math.max(info.health, 0) else 0
		local maxHealth = if isFinite(info.maxHealth) and info.maxHealth > 0 then info.maxHealth else 100
		local fraction = math.clamp(health / maxHealth, 0, 1)
		hpFill.Size = UDim2.fromScale(fraction, 1)
		hpFill.BackgroundColor3 = if fraction > 0.5 then Colors.Good elseif fraction > 0.25 then Colors.Orange else Colors.Bad
		hpLabel.Text = string.format("HP %d / %d", math.ceil(health), math.ceil(maxHealth))
		local distance = if isFinite(info.distance) then info.distance else 0
		local studsPerMeter = Config.Scale.StudsPerMeter
		distanceLabel.Text = string.format("%d m", math.floor(distance / (if studsPerMeter > 0 then studsPerMeter else 1) + 0.5))
		local lines: { string } = {}
		if typeof(info.status) == "table" then
			for _, line in info.status do
				if typeof(line) == "string" and line ~= "" then
					table.insert(lines, line)
				end
			end
		end
		statusLabel.Text = if #lines > 0 then table.concat(lines, "   ") else "NO STATUS"
		statusLabel.TextColor3 = if #lines > 0 then UI.Ice else Colors.Muted
	end
	-- Repainted with everything else: on TargetChanged, on tab change and every tick while open.
	table.insert(b.painters, paintTarget)
end

-- Pages ---------------------------------------------------------------------------------------

local function buildPowers(b: Built, page: Instance)
	local order = 1
	local ids = TAB_TOGGLES.POWERS
	-- Fly + SuperSpeed first, then the slider right under them, then the rest.
	local first: { ToggleId } = {}
	local rest: { ToggleId } = {}
	for _, id in ids do
		if id == "Fly" or id == "SuperSpeed" then
			table.insert(first, id)
		else
			table.insert(rest, id)
		end
	end
	order = toggleRows(b, page, first, order)
	speedRow(b, page, order)
	order += 1
	toggleRows(b, page, rest, order)
end

local function buildCombat(b: Built, page: Instance)
	local order = toggleRows(b, page, TAB_TOGGLES.COMBAT, 1)
	caption(page, "CAST NOW", order)
	order += 1
	local casts = {
		{ name = "CastDomain", label = "CAST DOMAIN", action = "DomainCast", toggle = "Domain" :: ToggleId },
		{ name = "Burst", label = "BURST", action = "Burst", toggle = "OverloadBurst" :: ToggleId },
	}
	local specs: { ActionSpec } = {}
	for _, cast in casts do
		table.insert(specs, {
			label = cast.label,
			name = cast.name,
			run = function()
				CreatorClient.action(cast.action)
			end,
			enabled = function(): boolean
				return isOn(cast.toggle)
			end,
		})
	end
	local _, buttons = buttonRow(b, page, specs, 2, order)
	-- Cooldown seconds on the cast buttons while they recharge.
	table.insert(b.tickers, function()
		if b.tab ~= "COMBAT" then
			return
		end
		for _, cast in casts do
			local button = buttons[cast.name]
			if button then
				local left = cooldownLeft(cast.action)
				button:setLabel(if left >= 0.5 then string.format("%s %ds", cast.label, math.ceil(left)) else cast.label)
			end
		end
	end)
end

local function buildTarget(b: Built, page: Instance)
	local order = toggleRows(b, page, TAB_TOGGLES.TARGET, 1)
	freezeRow(b, page, order)
	order += 1
	targetPanel(b, page, order)
	order += 1
	local freezeName = "FREEZE"
	local specs: { ActionSpec } = {
		{
			label = freezeName,
			name = "Freeze",
			run = function()
				local model = currentTarget()
				if model then
					CreatorClient.action("Freeze", model, freezeValue())
				end
			end,
			enabled = function(): boolean
				return currentTarget() ~= nil
			end,
		},
		{
			label = "DETONATE",
			name = "Detonate",
			run = function()
				local model = currentTarget()
				if model then
					CreatorClient.action("Detonate", model)
				end
			end,
			enabled = function(): boolean
				return currentTarget() ~= nil
			end,
		},
		{
			label = "TRACK",
			name = "Track",
			run = function()
				local model = currentTarget()
				if model then
					CreatorClient.action("Track", model)
				end
			end,
			enabled = function(): boolean
				return currentTarget() ~= nil
			end,
		},
	}
	local _, buttons = buttonRow(b, page, specs, 3, order)
	-- FREEZE shows the seconds it will use.
	local freezeButton = buttons.Freeze
	if freezeButton then
		table.insert(b.painters, function()
			freezeButton:setLabel(string.format("%s %ds", freezeName, math.floor(freezeValue() + 0.5)))
		end)
	end
end

local function buildWorld(b: Built, page: Instance)
	local order = 1
	caption(page, "BUILDINGS", order)
	order += 1
	order = buttonRow(b, page, {
		{
			label = "RESTORE BUILDINGS",
			name = "Restore",
			run = function()
				CreatorClient.action("Restore")
			end,
		},
	}, 1, order)
	local creatures = CreatorConfig.Creatures
	caption(page, string.format("CREATURES (MAX %d)", creatures.Max), order)
	order += 1
	local specs: { ActionSpec } = {}
	for _, id in creatures.Ids do
		local display = creatures.Names[id] or id
		table.insert(specs, {
			label = "SPAWN " .. string.upper(display),
			name = "Spawn_" .. id,
			run = function()
				CreatorClient.action("SpawnCreature", id)
			end,
		})
	end
	order = buttonRow(b, page, specs, 2, order)
	buttonRow(b, page, {
		{
			label = "CLEAR CREATURES",
			name = "ClearCreatures",
			run = function()
				CreatorClient.action("ClearCreatures")
			end,
		},
	}, 1, order)
end

local function buildTests(b: Built, page: Instance)
	caption(page, "QUICK TESTS", 1)
	buttonRow(b, page, {
		{
			label = "RESET",
			name = "QuickReset",
			run = function()
				CreatorClient.action("QuickReset")
			end,
		},
		{
			label = "HEAL",
			name = "QuickHeal",
			run = function()
				CreatorClient.action("QuickHeal")
			end,
		},
		{
			label = "SPAWN DUMMY",
			name = "SpawnDummy",
			run = function()
				CreatorClient.action("SpawnDummy")
			end,
		},
		{
			label = "CLEAR EFFECTS",
			name = "ClearEffects",
			run = function()
				CreatorClient.action("ClearEffects")
			end,
		},
		{
			label = "RECHARGE",
			name = "Recharge",
			run = function()
				CreatorClient.action("Recharge")
			end,
		},
	}, 2, 2)
end

-- Tabs ----------------------------------------------------------------------------------------

local function selectTab(b: Built, tab: Tab)
	b.tab = tab
	for _, name in TABS do
		local page = b.pages[name]
		if page then
			page.Visible = name == tab
		end
		local button = b.tabButtons[name]
		if button then
			button:setPrimary(name == tab)
		end
	end
	paintAll()
end

local function cycleTab(b: Built, delta: number)
	local index = table.find(TABS, b.tab) or 1
	local nextIndex = ((index - 1 + delta) % #TABS) + 1
	selectTab(b, TABS[nextIndex])
end

-- Modal ---------------------------------------------------------------------------------------

-- Dark glass and a cyan-to-magenta edge over Kit's panel layers (this modal only; Kit unchanged).
local function restyle(m: Kit.Modal, compact: boolean)
	local panel = m.panel
	local background = panel:FindFirstChild("Background")
	if background and background:IsA("GuiObject") then
		background.Visible = false
	end
	local glass: Frame = Kit.new("Frame", {
		Name = "Glass",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = UI.GlassTransparency,
		BorderSizePixel = 0,
		ZIndex = 0,
	}, panel)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 10) }, glass)
	local edge: UIStroke = Kit.new("UIStroke", {
		Thickness = 2,
		Color = Color3.new(1, 1, 1),
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, glass)
	Kit.new("UIGradient", {
		Color = ColorSequence.new(UI.Cyan, UI.Magenta),
		Rotation = 25,
	}, edge)
	local slash = panel:FindFirstChild("Slash")
	if slash and slash:IsA("ImageLabel") then
		slash.ImageColor3 = UI.Magenta
	elseif slash and slash:IsA("TextLabel") then
		slash.TextColor3 = UI.Magenta
	end
	m.titleLabel.TextColor3 = UI.Text
	if compact then
		m.titleLabel.TextSize = 16
	end
	m.dim.BackgroundColor3 = UI.Glass
end

local function onOpened(b: Built)
	bindMouse()
	paintAll()
	local accum = 0
	track(b.openMaid, RunService.Heartbeat:Connect(function(dt: number)
		accum += dt
		if accum < TICK_SECONDS then
			return
		end
		accum = 0
		for _, ticker in b.tickers do
			local ok, err = pcall(ticker)
			if not ok then
				warn("[CreatorScreen] tick failed: " .. tostring(err))
			end
		end
		paintAll() -- pending switches time out, enabled states follow the target
	end))
	ContextActionService:BindActionAtPriority(CAS_TABS, function(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult?
		if state ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		if input.KeyCode == Enum.KeyCode.ButtonL1 then
			cycleTab(b, -1)
		elseif input.KeyCode == Enum.KeyCode.ButtonR1 then
			cycleTab(b, 1)
		elseif input.KeyCode == Enum.KeyCode.ButtonB then
			b.modal:close()
		else
			return Enum.ContextActionResult.Pass
		end
		return Enum.ContextActionResult.Sink
	end, false, Enum.ContextActionPriority.High.Value + 60, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonR1, Enum.KeyCode.ButtonB)
	table.insert(b.openMaid, function()
		ContextActionService:UnbindAction(CAS_TABS)
	end)
	local first = b.first
	if first and UserInputService.GamepadEnabled then
		pcall(function()
			GuiService.SelectedObject = first
		end)
	end
end

local function onClosed(b: Built)
	cleanup(b.openMaid)
	unbindMouse()
	local selected = GuiService.SelectedObject
	if selected and selected:IsDescendantOf(b.modal.gui) then
		pcall(function()
			GuiService.SelectedObject = nil
		end)
	end
end

local function build(): Built
	local compact = Kit.isTouch()
	local size = if compact then UI.ConsoleSizeCompact else UI.ConsoleSize
	local m = Kit.modal("CreatorConsole", {
		title = TITLE,
		size = size,
		exclusive = false,
		displayOrder = UI.ConsoleDisplayOrder,
	})
	local tap = math.clamp(math.ceil(MIN_TOUCH / panelScaleFor(size)), MIN_TOUCH, TAP_MAX)
	restyle(m, compact)

	-- Session chip in the title bar, left of the close button.
	local chipW = if compact then CHIP_W_COMPACT else CHIP_W
	local chip = Kit.text(m.panel, "", UDim2.fromOffset(chipW, 22), UDim2.new(1, -56, 0, 26), Vector2.new(1, 0.5), {
		name = "SessionChip",
		font = Fonts.Heavy,
		maxTextSize = if compact then 10 else 11, -- scales down to fit the chip
		color = UI.Text,
		truncate = true,
		zIndex = 2,
	})
	chip.BackgroundColor3 = UI.Magenta:Lerp(UI.Glass, 0.45)
	chip.BackgroundTransparency = 0.1
	chip.Visible = false
	Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, chip)
	Kit.new("UIStroke", { Color = UI.Magenta, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, chip)

	local b: Built = {
		modal = m,
		compact = compact,
		tap = tap,
		maid = {},
		openMaid = {},
		pages = {},
		tabButtons = {},
		tab = "POWERS",
		painters = {},
		tickers = {},
		first = nil,
		chip = chip,
	}

	table.insert(b.painters, function()
		local text = ""
		if CreatorClient.testSession() then
			text = CreatorConfig.Notices.TestSession
		elseif player:GetAttribute("Creator_RewardsOff") == true then
			text = "REWARDS OFF"
		end
		chip.Text = text
		chip.Visible = text ~= ""
		m.titleLabel.Size = if text ~= "" then UDim2.new(1, -(100 + chipW + 8), 0, 28) else UDim2.new(1, -100, 0, 28)
	end)

	local body = m.body
	local railW = if compact then RAIL_W_COMPACT else RAIL_W

	-- Tab rail (left).
	local rail: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Tabs",
		Size = UDim2.new(0, railW, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		ScrollBarImageColor3 = UI.Magenta,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		CanvasSize = UDim2.new(),
		Selectable = false,
	}, body)
	Kit.list(rail, Enum.FillDirection.Vertical, 6)
	for index, tab in TABS do
		local button = Kit.button(rail, tab, {
			name = "Tab_" .. tab,
			fill = TAB_FILL,
			size = UDim2.new(1, -4, 0, tap),
			textSize = 13,
			layoutOrder = index,
		})
		button.Activated:Connect(function()
			selectTab(b, tab)
		end)
		b.tabButtons[tab] = button
	end

	-- Right side: header row and the pages.
	local right: Frame = Kit.new("Frame", {
		Name = "Content",
		Size = UDim2.new(1, -(railW + 10), 1, 0),
		Position = UDim2.fromOffset(railW + 10, 0),
		BackgroundTransparency = 1,
	}, body)
	local header: Frame = Kit.new("Frame", {
		Name = "Header",
		Size = UDim2.new(1, 0, 0, tap),
		BackgroundTransparency = 1,
	}, right)
	Kit.list(header, Enum.FillDirection.Horizontal, GAP)
	local headerText = if compact then 12 else 14
	local master = Kit.button(header, "CREATOR MODE: OFF", {
		name = "Master",
		fill = ON_FILL,
		size = UDim2.new(0.38, -6, 0, tap),
		textSize = headerText,
		layoutOrder = 1,
	})
	local enableAll = Kit.button(header, "ENABLE ALL", {
		name = "EnableAll",
		size = UDim2.new(0.31, -5, 0, tap),
		textSize = headerText,
		layoutOrder = 2,
	})
	local disableAll = Kit.button(header, "DISABLE ALL", {
		name = "DisableAll",
		size = UDim2.new(0.31, -5, 0, tap),
		textSize = headerText,
		layoutOrder = 3,
	})
	b.first = master.root

	master.Activated:Connect(function()
		local now, _ = shownState(MASTER, enabled())
		pending[MASTER] = { want = not now, at = os.clock() }
		if CreatorClient.setEnabled(not now) == false then
			pending[MASTER] = nil
		end
		paintAll()
	end)
	local function setAll(on: boolean)
		if not enabled() then
			return
		end
		if CreatorClient.setAll(on) == false then
			return
		end
		for _, id in CreatorConfig.ToggleIds do
			pending[id] = { want = on, at = os.clock() }
		end
		paintAll()
	end
	enableAll.Activated:Connect(function()
		setAll(true)
	end)
	disableAll.Activated:Connect(function()
		setAll(false)
	end)
	table.insert(b.painters, function()
		local on, waiting = shownState(MASTER, enabled())
		paintSwitch(master, on, waiting, "CREATOR MODE: ON", "CREATOR MODE: OFF")
		local mode = enabled()
		enableAll:setEnabled(mode)
		disableAll:setEnabled(mode)
	end)

	local builders: { [string]: (Built, Instance) -> () } = {
		POWERS = buildPowers,
		COMBAT = buildCombat,
		TARGET = buildTarget,
		WORLD = buildWorld,
		TESTS = buildTests,
	}
	for _, tab in TABS do
		local page: ScrollingFrame = Kit.new("ScrollingFrame", {
			Name = "Page_" .. tab,
			Size = UDim2.new(1, 0, 1, -(tap + GAP)),
			Position = UDim2.fromOffset(0, tap + GAP),
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = UI.Cyan,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			CanvasSize = UDim2.new(),
			Selectable = false,
			Visible = false,
		}, right)
		Kit.list(page, Enum.FillDirection.Vertical, 6)
		Kit.pad(page, 0, 8, 0, 6)
		offNotice(b, page)
		b.pages[tab] = page
		local builder = builders[tab]
		local ok, err = pcall(builder, b, page)
		if not ok then
			warn("[CreatorScreen] building " .. tab .. " failed: " .. tostring(err))
		end
	end

	trackSignal(b.maid, m.Opened:Connect(function()
		onOpened(b)
	end))
	trackSignal(b.maid, m.Closed:Connect(function()
		onClosed(b)
	end))
	selectTab(b, "POWERS")
	return b
end

local function destroyBuilt()
	local b = built
	if b == nil then
		return
	end
	built = nil
	if b.modal:isOpen() then
		b.modal:close() -- runs onClosed: mouse, selection and bindings
	end
	cleanup(b.openMaid)
	cleanup(b.maid)
	b.modal:destroy()
end

local function ensureBuilt(): Built
	local b = built
	if b and b.compact ~= Kit.isTouch() and not b.modal:isOpen() then
		destroyBuilt() -- switched between touch and mouse: rebuild at the other size
		b = nil
	end
	if b then
		return b
	end
	local created = build()
	built = created
	return created
end

-- Launcher ------------------------------------------------------------------------------------

local function paintLauncher()
	local l = launcher
	if l == nil then
		return
	end
	local on = enabled()
	l.dot.BackgroundColor3 = if on then UI.Magenta else Colors.Track
	l.button.BackgroundColor3 = if on then UI.Glass:Lerp(UI.Magenta, 0.18) else UI.Glass
end

local function placeLauncher(force: boolean)
	local l = launcher
	if l == nil then
		return
	end
	local view = CreatorHud.view()
	local show = view == nil or view == "Match" or view == "HQ"
	if l.gui.Enabled ~= show then
		l.gui.Enabled = show
		l.key = ""
	end
	if not show then
		return
	end
	local holder = l.area
	local areaSize = holder.AbsoluteSize
	if areaSize.X < 10 or areaSize.Y < 10 then
		return
	end
	local occ = CreatorHud.occupied(holder, { skipLauncher = true })
	local scale = Kit.getScale()
	local h = math.floor(math.max(UI.LauncherSize * scale, MIN_TOUCH))
	local w = math.floor(h * LAUNCHER_ASPECT)
	local parts: { string } = { tostring(h), tostring(math.floor(occ.area.x1)), tostring(math.floor(occ.area.y1)) }
	for _, list in { occ.hard, occ.soft } do
		for _, r in list do
			table.insert(parts, string.format("%d,%d,%d,%d", math.floor(r.x0), math.floor(r.y0), math.floor(r.x1), math.floor(r.y1)))
		end
	end
	local key = table.concat(parts, ";")
	if not force and key == l.key then
		return
	end
	l.key = key
	local blockers = table.clone(occ.hard)
	for _, r in occ.soft do
		table.insert(blockers, r)
	end
	local a = occ.area
	local minX = a.x0 + (a.x1 - a.x0) * 0.45
	local maxY = a.y0 + (a.y1 - a.y0) * 0.5
	local spotX, spotY = a.x1 - LAUNCHER_MARGIN - w, a.y0 + LAUNCHER_MARGIN
	local found = false
	local y = a.y0 + LAUNCHER_MARGIN
	while not found and y + h <= maxY do
		local x1 = a.x1 - LAUNCHER_MARGIN
		while x1 - w >= minX do
			local rect: CreatorHud.Rect = { x0 = x1 - w, y0 = y, x1 = x1, y1 = y + h }
			if not CreatorHud.hits(rect, blockers) then
				spotX, spotY = x1 - w, y
				found = true
				break
			end
			x1 -= LAUNCHER_SCAN
		end
		y += LAUNCHER_SCAN
	end
	l.button.Size = UDim2.fromOffset(w, h)
	l.button.Position = UDim2.fromOffset(math.floor(spotX - a.x0), math.floor(spotY - a.y0))
	local label = l.button:FindFirstChild("Label")
	if label and label:IsA("TextLabel") then
		label.TextSize = math.max(11, math.floor(h * 0.3))
	end
end

-- Watchers (created once for an authorized player, removed if authorization goes) ----------------

local teardown: () -> ()

local function ensureWatchers()
	if watching then
		return
	end
	watching = true
	trackSignal(watchMaid, CreatorClient.Changed:Connect(function(key: string, value: any)
		if key == "Authorized" and value ~= true then
			task.defer(teardown)
			return
		end
		paintLauncher()
		queuePaint()
	end))
	trackSignal(watchMaid, CreatorClient.TargetChanged:Connect(function()
		queuePaint()
	end))
	-- CreatorClient.ConsoleRequested is forwarded by CreatorController (section 4.2) to open / close /
	-- toggle here; listening as well would answer every request twice.
	track(watchMaid, player:GetAttributeChangedSignal("Creator_RewardsOff"):Connect(queuePaint))
	trackSignal(watchMaid, Kit.ScaleChanged:Connect(function()
		local b = built
		if b and not b.modal:isOpen() then
			destroyBuilt() -- control sizes depend on the scale; rebuild on the next open
		end
		placeLauncher(true)
	end))
end

teardown = function()
	CreatorScreen.unmountLauncher()
	destroyBuilt()
	cleanup(watchMaid)
	watching = false
	table.clear(pending)
	speedPreview = nil
	speedDirty = false
	speedDragging = false
	freezePending = nil
end

-- Public API ----------------------------------------------------------------------------------

--- Opens the console (on `tab` when given). Does nothing for a player who is not authorized.
function CreatorScreen.open(tab: Tab?)
	CreatorClient.ensure()
	if not authorized() then
		return
	end
	ensureWatchers()
	local b = ensureBuilt()
	if tab ~= nil and TAB_SET[tab] then
		selectTab(b, tab)
	end
	if not b.modal:isOpen() then
		b.modal:open()
	end
end

function CreatorScreen.close()
	local b = built
	if b and b.modal:isOpen() then
		b.modal:close()
	end
end

--- Opens or closes. Two calls inside TOGGLE_DEBOUNCE count once (the Backquote binding and a
--- ConsoleRequested listener may both forward the same request).
function CreatorScreen.toggle()
	local now = os.clock()
	if now - lastToggleAt < TOGGLE_DEBOUNCE then
		return
	end
	lastToggleAt = now
	if CreatorScreen.isOpen() then
		CreatorScreen.close()
	else
		CreatorScreen.open()
	end
end

function CreatorScreen.isOpen(): boolean
	local b = built
	return b ~= nil and b.modal:isOpen()
end

--- ScreenGui "CreatorLauncher": a small CREATOR button top right under the Roblox top bar. Only
--- for authorized players; idempotent.
function CreatorScreen.mountLauncher()
	CreatorClient.ensure()
	if not authorized() then
		return
	end
	ensureWatchers()
	if launcher ~= nil then
		placeLauncher(true)
		return
	end
	-- Kit.screen: ResetOnSpawn false, IgnoreGuiInset false (under the top bar), CoreUISafeInsets.
	local screen = Kit.screen("CreatorLauncher", UI.HudDisplayOrder + LAUNCHER_ORDER_OFFSET)
	local holder: Frame = Kit.new("Frame", {
		Name = "Area",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, screen)
	local size = math.max(UI.LauncherSize, MIN_TOUCH)
	local button: TextButton = Kit.new("TextButton", {
		Name = "Launcher",
		Text = "",
		AutoButtonColor = false,
		Selectable = true,
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = UI.GlassTransparency,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(math.floor(size * LAUNCHER_ASPECT), size),
		Position = UDim2.new(1, -(LAUNCHER_MARGIN + math.floor(size * LAUNCHER_ASPECT)), 0, LAUNCHER_MARGIN),
	}, holder)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 8) }, button)
	local stroke: UIStroke = Kit.new("UIStroke", {
		Thickness = 2,
		Color = Color3.new(1, 1, 1),
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, button)
	Kit.new("UIGradient", { Color = ColorSequence.new(UI.Cyan, UI.Magenta), Rotation = 20 }, stroke)
	local press: UIScale = Kit.new("UIScale", { Name = "Press" }, button)
	Kit.text(button, "CREATOR", UDim2.new(1, -22, 1, 0), UDim2.fromOffset(18, 0), nil, {
		name = "Label",
		font = Fonts.Heavy,
		textSize = 13,
		color = UI.Cyan,
		alignX = Enum.TextXAlignment.Left,
	})
	local dot: Frame = Kit.new("Frame", {
		Name = "Mode",
		Size = UDim2.fromOffset(8, 8),
		Position = UDim2.new(0, 7, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Colors.Track,
		BorderSizePixel = 0,
	}, button)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)

	local l: Launcher = {
		gui = screen,
		area = holder,
		button = button,
		dot = dot,
		maid = {},
		key = "",
		clock = 0,
	}
	launcher = l
	track(l.maid, button.Activated:Connect(function()
		CreatorScreen.toggle()
	end))
	track(l.maid, button.MouseButton1Down:Connect(function()
		press.Scale = 0.94
	end))
	track(l.maid, button.MouseButton1Up:Connect(function()
		press.Scale = 1
	end))
	track(l.maid, button.MouseLeave:Connect(function()
		press.Scale = 1
	end))
	track(l.maid, holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		placeLauncher(true)
	end))
	track(l.maid, RunService.Heartbeat:Connect(function(dt: number)
		l.clock += dt
		if l.clock >= LAUNCHER_EVERY then
			l.clock = 0
			placeLauncher(false)
		end
	end))
	paintLauncher()
	placeLauncher(true)
end

function CreatorScreen.unmountLauncher()
	local l = launcher
	if l == nil then
		return
	end
	launcher = nil
	cleanup(l.maid)
	l.gui:Destroy()
end

-- The common screen interface ({ show, hide, isOpen }).
CreatorScreen.show = CreatorScreen.open
CreatorScreen.hide = CreatorScreen.close

return CreatorScreen
