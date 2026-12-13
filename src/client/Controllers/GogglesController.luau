--!strict
-- [Creator] Goggles: the creator's scope view (docs/blackline/CREATOR_MODE.md 4.5, owner decision D10).
--
--   Open / close   the Goggles ability (Keys.Goggles or the HUD GOGGLES button) while isOn("Goggles").
--                  It closes on death, CharacterRemoving, CreatorMode or Goggles off, a view other than
--                  Match / HQ, and a camera mode other than Match / HQ (drone, opening).
--   Zoom           Goggles.Zooms presets. FOV = max(Goggles.MinFov, base FOV / zoom) with look
--                  sensitivity Goggles.Sensitivity[i], through CameraController.setZoomOverride; closing
--                  hands the camera back (setZoomOverride(nil, nil)). ZoomIn / ZoomOut abilities:
--                  Keys.ZoomIn / Keys.ZoomOut and the - / + buttons.
--   Overlay        ScreenGui "CreatorGoggles" (DisplayOrder Ui.HudDisplayOrder - 1, the whole viewport, so
--                  the reticle sits on the camera centre): cyan / magenta scope brackets, reticle, scan
--                  lines (Goggles.ScanLineCount, halved on touch, still with Setting_reduceMotion), a
--                  lock box on the target and its info (name, team, HP, metres, status) from
--                  CreatorClient.targetInfo.
--   Target lock    Goggles.RefreshHz times a second: the combatant (CrosswireBots, CrosswireDummies, other
--                  players' characters; never a teammate) nearest the screen centre inside
--                  Target.LockConeDegrees and Target.MaxRangeStuds that a raycast from the camera can
--                  see. Written with CreatorClient.setTarget; the target stays after closing (console).
--   Powers         FREEZE (shows 8 / 12 / 15 s), DETONATE, TRACK: Keys.Freeze / Detonate / Track and, on
--                  touch (or a gamepad without a keyboard), 56 px buttons left of the creator HUD grid.
--                  They send CreatorClient.action; the server re-validates range, LOS and policy.
-- Every key goes through ContextActionService at High + Fly.ActionPriorityOffset and through
-- CreatorClient.press, so keys and buttons share one handler per ability.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local CreatorConfig = require(Shared.CreatorConfig)
local TeamUtil = require(Shared.Util.TeamUtil)
local Client = script.Parent.Parent
local CreatorClient = require(Client.UI.CreatorClient)
local Kit = require(Client.UI.Kit)
local CameraController = require(script.Parent.CameraController)
local FlowController = require(script.Parent.FlowController)
local HudController = require(script.Parent.HudController)

local player = Players.LocalPlayer

local GOGGLES = CreatorConfig.Goggles
local TARGET = CreatorConfig.Target
local UI = CreatorConfig.Ui
local KEYS = CreatorConfig.Keys
local PRIORITY = Enum.ContextActionPriority.High.Value + CreatorConfig.Fly.ActionPriorityOffset
local STUDS_PER_METER = Config.Scale.StudsPerMeter

-- Presentation only (CREATOR_MODE.md section 0 allows local look-and-feel constants).
local SCOPE_SHARE = 0.62 -- the bracket square, as a share of the short screen side
local BRACKET_ARM = 34 -- px
local BRACKET_THICK = 3
local RETICLE_GAP = 7
local RETICLE_TICK = 12
local RING_SIZE = 64
local TINT_TRANSPARENCY = 0.8 -- outside the scope square
local SCAN_TRANSPARENCY = 0.86
local SWEEP_TRANSPARENCY = 0.5
local SCAN_DRIFT = 0.15 -- the grid lines drift at this share of the sweep speed
local INFO_SIZE = Vector2.new(232, 112)
local INFO_OFFSET = 74 -- px right of the reticle
local LOCK_MIN = 30 -- px, smallest lock box
local LOCK_TOP = 2.2 -- studs above the root, lock box top
local LOCK_BOTTOM = 3.2 -- studs below the root, lock box bottom
local STICKY_DEGREES = 1.5 -- the current target wins against a rival this much closer (no flicker)
local NO_TARGET_SECONDS = 0.9
local FLASH_SECONDS = 0.15
local LAYOUT_SECONDS = 0.5
local WIDE_BUTTON = 1.35 -- FREEZE / DETONATE / TRACK are this much wider than a square button
local ROW_LEFT_SHARE = 0.25 -- the touch buttons never reach into the left quarter of the screen
local RENDER_NAME = "CreatorGoggles"

local ACTION_GOGGLES = "CreatorGoggles"
-- Keys bound only while the view is open: CAS action name -> ability id.
local OPEN_ACTIONS: { [string]: string } = {
	CreatorGogglesZoomIn = "ZoomIn",
	CreatorGogglesZoomOut = "ZoomOut",
	CreatorGogglesFreeze = "Freeze",
	CreatorGogglesDetonate = "Detonate",
	CreatorGogglesTrack = "Track",
}
local ABILITY_KEYS: { [string]: { any } } = {
	Goggles = KEYS.Goggles,
	ZoomIn = KEYS.ZoomIn,
	ZoomOut = KEYS.ZoomOut,
	Freeze = KEYS.Freeze,
	Detonate = KEYS.Detonate,
	Track = KEYS.Track,
}
local POWER_IDS = { "Freeze", "Detonate", "Track" }
-- Touch row, left to right (FREEZE sits nearest the HUD grid and the thumb).
local ROW_ORDER = { "ZoomOut", "ZoomIn", "Track", "Detonate", "Freeze" }

type Overlay = {
	gui: ScreenGui,
	tints: { Frame },
	scope: Frame,
	lines: { Frame },
	sweep: Frame,
	header: TextLabel,
	headerScale: UIScale,
	hints: TextLabel,
	lock: Frame,
	info: Frame,
	infoScale: UIScale,
	infoName: TextLabel,
	infoTeam: TextLabel,
	hpFill: Frame,
	hpText: TextLabel,
	infoStatus: TextLabel,
	noTarget: TextLabel,
}

type Buttons = {
	gui: ScreenGui,
	root: Frame,
	byId: { [string]: TextButton },
	strokes: { [string]: UIStroke },
	connections: { RBXScriptConnection },
}

local GogglesController = {}

local open = false
local zoomIndex = GOGGLES.DefaultZoomIndex
local overlay: Overlay? = nil
local buttons: Buttons? = nil
local gogglesKeyBound = false
local openKeysBound = false
local rendering = false
local lockClock = 0
local layoutClock = 0
local scanPhase = 0
local noTargetUntil = 0
local lastViewport = Vector2.zero
local cosmeticFolders: { Instance } = {}

---------------------------------------------------------------------------------------------------
-- Small helpers

local function clampZoom(index: number): number
	return math.clamp(math.floor(index), 1, #GOGGLES.Zooms)
end

local function zoomOf(index: number): number
	return GOGGLES.Zooms[clampZoom(index)]
end

local function reduceMotion(): boolean
	return player:GetAttribute("Setting_reduceMotion") == true
end

local function wantsButtons(): boolean
	if Kit.isTouch() then
		return true
	end
	return UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled
end

local function aliveHumanoid(): Humanoid?
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid and humanoid.Health > 0 then
		return humanoid
	end
	return nil
end

local function viewAllowed(): boolean
	local view = FlowController.view()
	if view ~= "Match" and view ~= "HQ" then
		return false
	end
	local mode = CameraController.getMode()
	return mode == "Match" or mode == "HQ"
end

local function canOpen(): boolean
	return CreatorClient.isOn("Goggles") and aliveHumanoid() ~= nil and viewAllowed()
end

local function keyText(id: string): string
	local keys = ABILITY_KEYS[id]
	local first = if keys then keys[1] else nil
	if typeof(first) == "EnumItem" and first.EnumType == Enum.KeyCode then
		local ok, text = pcall(function()
			return UserInputService:GetStringForKeyCode(first)
		end)
		if ok and typeof(text) == "string" and text ~= "" then
			return string.upper(text)
		end
		return first.Name
	end
	return "?"
end

local function frame(parent: Instance, props: { [string]: any }): Frame
	props.BorderSizePixel = 0
	return Kit.new("Frame", props, parent)
end

---------------------------------------------------------------------------------------------------
-- Overlay

local function buildOverlay(playerGui: PlayerGui): Overlay
	local gui: ScreenGui = Kit.new("ScreenGui", {
		Name = "CreatorGoggles",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ScreenInsets = Enum.ScreenInsets.None,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = UI.HudDisplayOrder - 1,
	})

	-- Dark glass outside the scope square (top, bottom, left, right; sized in layoutOverlay).
	local tints: { Frame } = {}
	for i = 1, 4 do
		table.insert(tints, frame(gui, {
			Name = "Tint" .. i,
			BackgroundColor3 = UI.Glass,
			BackgroundTransparency = TINT_TRANSPARENCY,
			Active = false,
		}))
	end

	local scope = frame(gui, {
		Name = "Scope",
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
		Active = false,
	})
	-- Corner brackets: cyan top-left / bottom-right, magenta the other two.
	for _, corner in { Vector2.new(0, 0), Vector2.new(1, 0), Vector2.new(0, 1), Vector2.new(1, 1) } do
		local color = if corner.X == corner.Y then UI.Cyan else UI.Magenta
		local at = UDim2.fromScale(corner.X, corner.Y)
		frame(scope, { Name = "ArmH", AnchorPoint = corner, Position = at, Size = UDim2.fromOffset(BRACKET_ARM, BRACKET_THICK), BackgroundColor3 = color, ZIndex = 3 })
		frame(scope, { Name = "ArmV", AnchorPoint = corner, Position = at, Size = UDim2.fromOffset(BRACKET_THICK, BRACKET_ARM), BackgroundColor3 = color, ZIndex = 3 })
	end
	-- Scan lines (half as many on touch) and one brighter sweep.
	local count = GOGGLES.ScanLineCount
	if Kit.isTouch() then
		count = math.max(1, math.floor(count / 2))
	end
	local lines: { Frame } = {}
	for i = 1, count do
		table.insert(lines, frame(scope, {
			Name = "Scan",
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.fromScale(0, (i - 1) / count),
			BackgroundColor3 = UI.Cyan,
			BackgroundTransparency = SCAN_TRANSPARENCY,
			ZIndex = 1,
		}))
	end
	local sweep = frame(scope, {
		Name = "Sweep",
		Size = UDim2.new(1, 0, 0, 2),
		BackgroundColor3 = UI.Magenta,
		BackgroundTransparency = SWEEP_TRANSPARENCY,
		ZIndex = 2,
	})

	-- Reticle: a ring, a centre dot and four ticks with a gap, on the true viewport centre.
	local reticle = frame(gui, { Name = "Reticle", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(RING_SIZE, RING_SIZE), BackgroundTransparency = 1, ZIndex = 4 })
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, reticle)
	Kit.new("UIStroke", { Color = UI.Cyan, Thickness = 1.5, Transparency = 0.35 }, reticle)
	frame(reticle, { Name = "Dot", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(4, 4), BackgroundColor3 = UI.Magenta, ZIndex = 5 })
	for _, dir in { Vector2.new(1, 0), Vector2.new(-1, 0), Vector2.new(0, 1), Vector2.new(0, -1) } do
		local offset = dir * (RETICLE_GAP + RETICLE_TICK / 2)
		local size = if dir.X ~= 0 then UDim2.fromOffset(RETICLE_TICK, 2) else UDim2.fromOffset(2, RETICLE_TICK)
		frame(reticle, { Name = "Tick", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, offset.X, 0.5, offset.Y), Size = size, BackgroundColor3 = UI.Cyan, ZIndex = 5 })
	end

	local header = Kit.text(gui, "SCAN // ZOOM 2x", UDim2.fromOffset(280, 22), UDim2.fromScale(0.5, 0.2), Vector2.new(0.5, 1), {
		name = "Header",
		color = UI.Cyan,
		font = Kit.Fonts.Heavy,
		textSize = 16,
		zIndex = 4,
	})
	local headerScale: UIScale = Kit.new("UIScale", { Scale = 1 }, header)
	local hints = Kit.text(gui, "", UDim2.fromOffset(640, 20), UDim2.fromScale(0.5, 0.8), Vector2.new(0.5, 0), {
		name = "Hints",
		color = UI.Text,
		font = Kit.Fonts.Bold,
		textSize = 13,
		transparency = 0.2,
		zIndex = 4,
	})
	Kit.new("UIScale", { Scale = 1 }, hints)

	-- The lock box follows the target on screen.
	local lock = frame(gui, { Name = "Lock", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, Visible = false, ZIndex = 4 })
	Kit.new("UIStroke", { Color = UI.Magenta, Thickness = 2, Transparency = 0.1 }, lock)
	Kit.text(lock, "LOCK", UDim2.fromOffset(60, 14), UDim2.new(0, 0, 0, -3), Vector2.new(0, 1), {
		name = "LockTag",
		color = UI.Magenta,
		font = Kit.Fonts.Heavy,
		textSize = 12,
		alignX = Enum.TextXAlignment.Left,
		zIndex = 5,
	})

	-- Target info, right of the reticle.
	local info = frame(gui, {
		Name = "Info",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0.5, INFO_OFFSET, 0.5, 0),
		Size = UDim2.fromOffset(INFO_SIZE.X, INFO_SIZE.Y),
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = UI.GlassTransparency,
		Visible = false,
		ZIndex = 6,
	})
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, info)
	local infoStroke: UIStroke = Kit.new("UIStroke", { Color = UI.Cyan, Thickness = 1, Transparency = 0.2 }, info)
	Kit.new("UIGradient", {
		Color = ColorSequence.new(UI.Cyan, UI.Magenta),
		Rotation = 0,
	}, infoStroke)
	local infoScale: UIScale = Kit.new("UIScale", { Scale = 1 }, info)
	local function infoLine(name: string, y: number, height: number, color: Color3, font: Enum.Font, size: number): TextLabel
		return Kit.text(info, "", UDim2.new(1, -20, 0, height), UDim2.fromOffset(10, y), nil, {
			name = name,
			color = color,
			font = font,
			textSize = size,
			alignX = Enum.TextXAlignment.Left,
			truncate = true,
			zIndex = 7,
		})
	end
	local infoName = infoLine("Name", 8, 20, UI.Cyan, Kit.Fonts.Heavy, 17)
	local infoTeam = infoLine("Team", 30, 16, UI.Text, Kit.Fonts.Medium, 13)
	local hpBack = frame(info, { Name = "HpBack", Position = UDim2.fromOffset(10, 52), Size = UDim2.new(1, -20, 0, 8), BackgroundColor3 = Kit.Colors.Track, ZIndex = 7 })
	local hpFill = frame(hpBack, { Name = "Fill", Size = UDim2.fromScale(1, 1), BackgroundColor3 = UI.Ice, ZIndex = 8 })
	local hpText = infoLine("Hp", 64, 16, UI.Text, Kit.Fonts.Bold, 13)
	local infoStatus = infoLine("Status", 84, 18, UI.Magenta, Kit.Fonts.Heavy, 13)

	local noTarget = Kit.text(gui, "NO TARGET", UDim2.fromOffset(200, 20), UDim2.new(0.5, 0, 0.5, RING_SIZE / 2 + 10), Vector2.new(0.5, 0), {
		name = "NoTarget",
		color = UI.Crimson,
		font = Kit.Fonts.Heavy,
		textSize = 15,
		zIndex = 6,
	})
	noTarget.Visible = false

	gui.Parent = playerGui
	return {
		gui = gui,
		tints = tints,
		scope = scope,
		lines = lines,
		sweep = sweep,
		header = header,
		headerScale = headerScale,
		hints = hints,
		lock = lock,
		info = info,
		infoScale = infoScale,
		infoName = infoName,
		infoTeam = infoTeam,
		hpFill = hpFill,
		hpText = hpText,
		infoStatus = infoStatus,
		noTarget = noTarget,
	}
end

local function headerText(): string
	return string.format("SCAN // ZOOM %dx", zoomOf(zoomIndex))
end

local function hintText(): string
	return string.format(
		"[%s] FREEZE %ds   [%s] DETONATE   [%s] TRACK   [%s] [%s] ZOOM   [%s] CLOSE",
		keyText("Freeze"),
		math.floor(CreatorClient.freezeSeconds()),
		keyText("Detonate"),
		keyText("Track"),
		keyText("ZoomOut"),
		keyText("ZoomIn"),
		keyText("Goggles")
	)
end

-- Places the scope square, the tint around it, the header and the key hints for this viewport.
local function layoutOverlay(o: Overlay, viewport: Vector2)
	local side = math.floor(SCOPE_SHARE * math.min(viewport.X, viewport.Y))
	local left = math.floor((viewport.X - side) / 2)
	local top = math.floor((viewport.Y - side) / 2)
	o.scope.Size = UDim2.fromOffset(side, side)
	local tints = o.tints
	tints[1].Position, tints[1].Size = UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, top)
	tints[2].Position, tints[2].Size = UDim2.fromOffset(0, top + side), UDim2.new(1, 0, 1, -(top + side))
	tints[3].Position, tints[3].Size = UDim2.fromOffset(0, top), UDim2.fromOffset(left, side)
	tints[4].Position, tints[4].Size = UDim2.fromOffset(left + side, top), UDim2.new(1, -(left + side), 0, side)
	local scale = Kit.getScale()
	o.header.Position = UDim2.new(0.5, 0, 0, top - 6)
	o.headerScale.Scale = scale
	o.header.Text = headerText()
	o.hints.Position = UDim2.new(0.5, 0, 0, top + side + 8)
	o.hints.Visible = not wantsButtons()
	o.hints.Text = hintText()
	o.infoScale.Scale = math.min(scale, 1.25)
end

---------------------------------------------------------------------------------------------------
-- Touch / gamepad buttons

local function buttonLabel(id: string): string
	if id == "Freeze" then
		return string.format("FREEZE\n%ds", math.floor(CreatorClient.freezeSeconds()))
	elseif id == "Detonate" then
		return "DETONATE"
	elseif id == "Track" then
		return "TRACK"
	elseif id == "ZoomIn" then
		return "+"
	end
	return "-"
end

local function destroyButtons()
	local b = buttons
	buttons = nil
	if b then
		for _, connection in b.connections do
			connection:Disconnect()
		end
		b.gui:Destroy()
	end
end

local function buildButtons()
	destroyButtons()
	local gui = Kit.screen("CreatorGogglesControls", UI.HudDisplayOrder)
	local root = frame(gui, { Name = "Root", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Active = false })
	local b: Buttons = { gui = gui, root = root, byId = {}, strokes = {}, connections = {} }
	for order, id in ROW_ORDER do
		local power = table.find(POWER_IDS, id) ~= nil
		local button: TextButton = Kit.new("TextButton", {
			Name = id,
			Text = buttonLabel(id),
			Font = Kit.Fonts.Heavy,
			TextColor3 = UI.Text,
			TextScaled = true,
			AutoButtonColor = false,
			BackgroundColor3 = UI.Glass,
			BackgroundTransparency = UI.GlassTransparency,
			BorderSizePixel = 0,
			Selectable = true,
			Visible = false, -- shown by the first layout (the gui has no size on its first frame)
			LayoutOrder = order,
			ZIndex = 2,
		}, root)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 8) }, button)
		Kit.new("UIPadding", {
			PaddingLeft = UDim.new(0, 4),
			PaddingRight = UDim.new(0, 4),
			PaddingTop = UDim.new(0, 4),
			PaddingBottom = UDim.new(0, 4),
		}, button)
		Kit.new("UITextSizeConstraint", { MaxTextSize = if power then 15 else 26, MinTextSize = 9 }, button)
		local stroke: UIStroke = Kit.new("UIStroke", {
			Color = if id == "Detonate" then UI.Crimson elseif power then UI.Magenta else UI.Cyan,
			Thickness = 2,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, button)
		b.byId[id] = button
		b.strokes[id] = stroke
		table.insert(b.connections, button.Activated:Connect(function(input: InputObject?)
			CreatorClient.press(id :: any, true, input)
			CreatorClient.press(id :: any, false, input)
		end))
	end
	buttons = b
end

-- The creator HUD's visible buttons in `root`'s pixel space: (left edge, bottom edge), or nil.
local function hudBounds(root: Frame): (number?, number?)
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local hud = if playerGui then playerGui:FindFirstChild("CreatorHud") else nil
	if hud == nil or not hud:IsA("ScreenGui") or not hud.Enabled then
		return nil, nil
	end
	local origin = root.AbsolutePosition
	local left: number? = nil
	local bottom: number? = nil
	for _, item in hud:GetDescendants() do
		if item:IsA("GuiButton") and item.Visible and item.AbsoluteSize.X > 0 then
			local x = item.AbsolutePosition.X - origin.X
			local y = item.AbsolutePosition.Y + item.AbsoluteSize.Y - origin.Y
			left = if left == nil then x else math.min(left, x)
			bottom = if bottom == nil then y else math.max(bottom, y)
		end
	end
	return left, bottom
end

-- One row left of the HUD grid, its bottom level with the grid's bottom; two rows (powers below,
-- zoom above) when one does not fit; never above HudController.topReserve() + Ui.HudTopClearance.
local function layoutButtons(b: Buttons)
	local area = b.root.AbsoluteSize
	if area.X < 10 or area.Y < 10 then
		return
	end
	local scale = Kit.getScale()
	local size = math.floor(math.max(UI.HudButton * scale, UI.HudButtonMin))
	local wide = math.floor(size * WIDE_BUTTON)
	local gap = UI.HudGap
	local hudLeft, hudBottom = hudBounds(b.root)
	if hudLeft == nil or hudBottom == nil then
		local columns = UI.HudColumns
		hudLeft = area.X - UI.HudRightMargin - (columns * size + (columns - 1) * gap)
		hudBottom = area.Y - UI.HudClusterClearance * scale
	end
	local right = (hudLeft :: number) - gap
	local bottom = hudBottom :: number
	local minTop = HudController.topReserve() - GuiService:GetGuiInset().Y + UI.HudTopClearance

	local function widthOf(ids: { string }): number
		local total = 0
		for i, id in ids do
			total += if table.find(POWER_IDS, id) then wide else size
			if i > 1 then
				total += gap
			end
		end
		return total
	end
	local rows: { { string } }
	if right - widthOf(ROW_ORDER) >= area.X * ROW_LEFT_SHARE then
		rows = { ROW_ORDER }
	else
		rows = { { "Track", "Detonate", "Freeze" }, { "ZoomOut", "ZoomIn" } } -- bottom row first
	end
	local height = #rows * size + (#rows - 1) * gap
	if bottom - height < minTop then
		bottom = minTop + height
	end
	bottom = math.min(bottom, area.Y)
	for rowIndex, ids in rows do
		local y = bottom - rowIndex * size - (rowIndex - 1) * gap
		local x = right
		for i = #ids, 1, -1 do
			local id = ids[i]
			local w = if table.find(POWER_IDS, id) then wide else size
			x -= w
			local button = b.byId[id]
			if button then
				button.Size = UDim2.fromOffset(w, size)
				button.Position = UDim2.fromOffset(x, y)
				button.Visible = true
			end
			x -= gap
		end
	end
end

local function refreshButtonLabels()
	local b = buttons
	if b then
		for id, button in b.byId do
			button.Text = buttonLabel(id)
		end
	end
	local o = overlay
	if o then
		o.hints.Text = hintText()
	end
end

-- Dims a power while its cooldown hint runs or there is no target.
local function refreshButtonStates(hasTarget: boolean)
	local b = buttons
	if b == nil then
		return
	end
	for _, id in POWER_IDS do
		local button = b.byId[id]
		if button then
			local ready = hasTarget and CreatorClient.cooldownLeft(id) <= 0
			button.TextTransparency = if ready then 0 else 0.45
			local stroke = b.strokes[id]
			if stroke then
				stroke.Transparency = if ready then 0 else 0.5
			end
		end
	end
	for _, id in { "ZoomIn", "ZoomOut" } do
		local button = b.byId[id]
		if button then
			local atEnd = (id == "ZoomIn" and zoomIndex >= #GOGGLES.Zooms) or (id == "ZoomOut" and zoomIndex <= 1)
			button.TextTransparency = if atEnd then 0.45 else 0
		end
	end
end

local function flashButton(id: string, color: Color3)
	local b = buttons
	local button = if b then b.byId[id] else nil
	if button == nil then
		return
	end
	button.BackgroundColor3 = color
	button.BackgroundTransparency = 0.35
	task.delay(FLASH_SECONDS, function()
		if button.Parent then
			button.BackgroundColor3 = UI.Glass
			button.BackgroundTransparency = UI.GlassTransparency
		end
	end)
end

---------------------------------------------------------------------------------------------------
-- Target lock

local function addModels(folder: Instance?, out: { Model })
	if folder then
		for _, child in folder:GetChildren() do
			if child:IsA("Model") then
				table.insert(out, child)
			end
		end
	end
end

local function findCosmetics(): { Instance }
	local found: { Instance } = {}
	for _, child in workspace:GetChildren() do
		if child:IsA("Model") then
			local cosmetic = child:FindFirstChild("Cosmetic")
			if cosmetic then
				table.insert(found, cosmetic)
			end
		end
	end
	return found
end

-- Raycast filter: bodies, server runtime objects, client effects and decor never block the lock.
local function lockParams(camera: Camera): RaycastParams
	local exclude: { Instance } = { camera }
	for _, name in { "CrosswireBots", "CrosswireDummies", "CrosswireRuntime", "CreatorFxClient" } do
		local folder = workspace:FindFirstChild(name)
		if folder then
			table.insert(exclude, folder)
		end
	end
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(exclude, other.Character)
		end
	end
	for _, folder in cosmeticFolders do
		if folder.Parent then
			table.insert(exclude, folder)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true
	return params
end

type Candidate = { model: Model, point: Vector3, angle: number }

local function pickTarget(camera: Camera): Model?
	local myTeam = TeamUtil.teamOf(player)
	local models: { Model } = {}
	addModels(workspace:FindFirstChild("CrosswireBots"), models)
	addModels(workspace:FindFirstChild("CrosswireDummies"), models)
	for _, other in Players:GetPlayers() do
		if other ~= player and other.Character then
			table.insert(models, other.Character)
		end
	end
	local view = camera.CFrame
	local origin = view.Position
	local look = view.LookVector
	local cone = math.cos(math.rad(TARGET.LockConeDegrees))
	local current = CreatorClient.target()
	local candidates: { Candidate } = {}
	for _, model in models do
		if model ~= player.Character then
			local humanoid = model:FindFirstChildOfClass("Humanoid")
			local root = model:FindFirstChild("HumanoidRootPart")
			if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
				local _, _, team = TeamUtil.resolveCharacter(root)
				if myTeam == nil or team == nil or team ~= myTeam then
					local offset = root.Position - origin
					local distance = offset.Magnitude
					if distance > 0.5 and distance <= TARGET.MaxRangeStuds then
						local dot = offset.Unit:Dot(look)
						if dot >= cone then
							local angle = math.deg(math.acos(math.clamp(dot, -1, 1)))
							if model == current then
								angle -= STICKY_DEGREES
							end
							table.insert(candidates, { model = model, point = root.Position, angle = angle })
						end
					end
				end
			end
		end
	end
	if #candidates == 0 then
		return nil
	end
	table.sort(candidates, function(a: Candidate, b: Candidate): boolean
		return a.angle < b.angle
	end)
	local params = lockParams(camera)
	for _, candidate in candidates do
		local toward = candidate.point - origin
		local hit = workspace:Raycast(origin, toward, params)
		if hit == nil or (hit.Position - candidate.point).Magnitude <= TARGET.LosToleranceStuds then
			return candidate.model
		end
	end
	return nil
end

---------------------------------------------------------------------------------------------------
-- Overlay updates

local function refreshInfo(o: Overlay, target: Model?)
	local info = if target then CreatorClient.targetInfo(target) else nil
	if info == nil then
		o.info.Visible = false
		return
	end
	o.info.Visible = true
	o.infoName.Text = string.upper(info.name)
	o.infoTeam.Text = if info.team then "TEAM " .. string.upper(info.team) else "NO TEAM"
	local maxHealth = if info.maxHealth > 0 then info.maxHealth else 1
	local share = math.clamp(info.health / maxHealth, 0, 1)
	o.hpFill.Size = UDim2.fromScale(share, 1)
	o.hpFill.BackgroundColor3 = if share > 0.35 then UI.Ice else UI.Crimson
	local metres = info.distance / STUDS_PER_METER
	o.hpText.Text = string.format("HP %d / %d   DIST %d m", math.ceil(info.health), math.ceil(info.maxHealth), math.floor(metres + 0.5))
	o.infoStatus.Text = if #info.status > 0 then table.concat(info.status, "  ") else "ACTIVE"
end

-- Projects the lock box around the target (hidden when it is off screen or behind the camera).
local function placeLock(o: Overlay, camera: Camera, target: Model?)
	local root = if target then target:FindFirstChild("HumanoidRootPart") else nil
	if root == nil or not root:IsA("BasePart") then
		o.lock.Visible = false
		return
	end
	local topPoint, topOn = camera:WorldToViewportPoint(root.Position + Vector3.new(0, LOCK_TOP, 0))
	local bottomPoint, bottomOn = camera:WorldToViewportPoint(root.Position - Vector3.new(0, LOCK_BOTTOM, 0))
	if (not topOn and not bottomOn) or topPoint.Z <= 0 or bottomPoint.Z <= 0 then
		o.lock.Visible = false
		return
	end
	local height = math.max(LOCK_MIN, math.abs(bottomPoint.Y - topPoint.Y))
	local width = math.max(LOCK_MIN, height * 0.6)
	o.lock.Position = UDim2.fromOffset((topPoint.X + bottomPoint.X) / 2, (topPoint.Y + bottomPoint.Y) / 2)
	o.lock.Size = UDim2.fromOffset(width, height)
	o.lock.Visible = true
end

local function animateScan(o: Overlay, dt: number)
	if reduceMotion() then
		o.sweep.Visible = false
		return
	end
	o.sweep.Visible = true
	scanPhase = (scanPhase + dt * GOGGLES.ScanSpeed) % 1
	o.sweep.Position = UDim2.fromScale(0, scanPhase)
	local count = #o.lines
	local drift = (scanPhase * SCAN_DRIFT) % 1
	for i, line in o.lines do
		line.Position = UDim2.fromScale(0, ((i - 1) / count + drift) % 1)
	end
end

---------------------------------------------------------------------------------------------------
-- Zoom

local function applyZoom()
	zoomIndex = clampZoom(zoomIndex)
	local zoom = zoomOf(zoomIndex)
	local fov = math.max(GOGGLES.MinFov, CameraController.baseFov() / zoom)
	local sensitivity = GOGGLES.Sensitivity[zoomIndex] or GOGGLES.Sensitivity[#GOGGLES.Sensitivity]
	CameraController.setZoomOverride(fov, sensitivity)
	local o = overlay
	if o then
		o.header.Text = headerText()
	end
end

local function stepZoom(delta: number)
	if not open then
		return
	end
	local wanted = clampZoom(zoomIndex + delta)
	if wanted == zoomIndex then
		return
	end
	zoomIndex = wanted
	applyZoom()
	refreshButtonStates(CreatorClient.target() ~= nil)
end

---------------------------------------------------------------------------------------------------
-- Powers

local function showNoTarget()
	noTargetUntil = os.clock() + NO_TARGET_SECONDS
	local o = overlay
	if o then
		o.noTarget.Visible = true
	end
end

local function firePower(id: string)
	if not open then
		return
	end
	if CreatorClient.cooldownLeft(id) > 0 then
		return
	end
	local target = CreatorClient.target()
	if target == nil or target.Parent == nil then
		showNoTarget()
		return
	end
	if id == "Freeze" then
		CreatorClient.action("Freeze", target, CreatorClient.freezeSeconds())
	elseif id == "Detonate" then
		CreatorClient.action("Detonate", target)
	elseif id == "Track" then
		CreatorClient.action("Track", target)
	else
		return
	end
	flashButton(id, if id == "Detonate" then UI.Crimson elseif id == "Freeze" then UI.Ice else UI.Cyan)
end

---------------------------------------------------------------------------------------------------
-- Key bindings

local function onKey(actionName: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	local id = if actionName == ACTION_GOGGLES then "Goggles" else OPEN_ACTIONS[actionName]
	if id == nil then
		return Enum.ContextActionResult.Pass
	end
	if state == Enum.UserInputState.Begin then
		local live = if id == "Goggles" then CreatorClient.isOn("Goggles") else open
		if not live then
			return Enum.ContextActionResult.Pass
		end
		CreatorClient.press(id :: any, true, input)
		return Enum.ContextActionResult.Sink
	end
	if state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		CreatorClient.press(id :: any, false, input)
	end
	return Enum.ContextActionResult.Pass
end

local function setGogglesKey(on: boolean)
	if on == gogglesKeyBound then
		return
	end
	gogglesKeyBound = on
	if on then
		ContextActionService:BindActionAtPriority(ACTION_GOGGLES, onKey, false, PRIORITY, table.unpack(KEYS.Goggles))
	else
		ContextActionService:UnbindAction(ACTION_GOGGLES)
	end
end

local function setOpenKeys(on: boolean)
	if on == openKeysBound then
		return
	end
	openKeysBound = on
	for actionName, id in OPEN_ACTIONS do
		if on then
			local keys = ABILITY_KEYS[id]
			if keys and #keys > 0 then
				ContextActionService:BindActionAtPriority(actionName, onKey, false, PRIORITY, table.unpack(keys))
			end
		else
			ContextActionService:UnbindAction(actionName)
		end
	end
end

---------------------------------------------------------------------------------------------------
-- Per frame (while open)

local function step(dt: number)
	if not open then
		return
	end
	if not canOpen() then
		GogglesController.setOpen(false)
		return
	end
	local o = overlay
	local camera = workspace.CurrentCamera
	if o == nil or camera == nil then
		return
	end
	animateScan(o, dt)

	-- Layout: on a viewport change, a touch / keyboard switch and every LAYOUT_SECONDS.
	layoutClock += dt
	local viewport = camera.ViewportSize
	if viewport ~= lastViewport or layoutClock >= LAYOUT_SECONDS then
		layoutClock = 0
		lastViewport = viewport
		layoutOverlay(o, viewport)
		local want = wantsButtons()
		if want and buttons == nil then
			buildButtons()
			layoutClock = LAYOUT_SECONDS -- lay the new buttons out next frame, once the gui has a size
		elseif not want and buttons ~= nil then
			destroyButtons()
		end
		local b = buttons
		if b then
			layoutButtons(b)
		end
	end

	-- Lock and info at Goggles.RefreshHz.
	lockClock += dt
	if lockClock >= 1 / GOGGLES.RefreshHz then
		lockClock = 0
		local best = pickTarget(camera)
		if best ~= CreatorClient.target() then
			CreatorClient.setTarget(best)
		end
		local target = CreatorClient.target()
		refreshInfo(o, target)
		refreshButtonStates(target ~= nil)
	end
	placeLock(o, camera, CreatorClient.target())
	if o.noTarget.Visible and os.clock() >= noTargetUntil then
		o.noTarget.Visible = false
	end
end

---------------------------------------------------------------------------------------------------
-- Open / close

local function teardown()
	if rendering then
		rendering = false
		RunService:UnbindFromRenderStep(RENDER_NAME)
	end
	setOpenKeys(false)
	destroyButtons()
	local o = overlay
	overlay = nil
	if o then
		o.gui:Destroy()
	end
end

function GogglesController.isOpen(): boolean
	return open
end

function GogglesController.setOpen(on: boolean)
	if on then
		if open or not canOpen() then
			return
		end
		local playerGui = player:FindFirstChildOfClass("PlayerGui")
		if playerGui == nil then
			return
		end
		open = true
		cosmeticFolders = findCosmetics()
		overlay = buildOverlay(playerGui)
		lastViewport = Vector2.zero -- forces the first layout
		layoutClock = 0
		lockClock = math.huge -- lock on the first frame
		applyZoom()
		setOpenKeys(true)
		if not rendering then
			rendering = true
			RunService:BindToRenderStep(RENDER_NAME, Enum.RenderPriority.Camera.Value + 2, step)
		end
		CreatorClient.setGogglesOpen(true)
	else
		if not open then
			return
		end
		open = false
		CameraController.setZoomOverride(nil, nil)
		teardown()
		CreatorClient.setGogglesOpen(false)
	end
end

local function syncToggle()
	local on = CreatorClient.isOn("Goggles")
	setGogglesKey(on)
	if not on then
		GogglesController.setOpen(false)
	end
end

---------------------------------------------------------------------------------------------------
-- Lifecycle

function GogglesController.init()
	CreatorClient.ensure()
end

function GogglesController.start()
	-- Ability handlers (this controller owns these ids for the session).
	CreatorClient.registerAbility("Goggles", function(pressed: boolean, _input: InputObject?)
		if pressed then
			GogglesController.setOpen(not open)
		end
	end)
	CreatorClient.registerAbility("ZoomIn", function(pressed: boolean, _input: InputObject?)
		if pressed then
			stepZoom(1)
		end
	end)
	CreatorClient.registerAbility("ZoomOut", function(pressed: boolean, _input: InputObject?)
		if pressed then
			stepZoom(-1)
		end
	end)
	for _, id in POWER_IDS do
		CreatorClient.registerAbility(id :: any, function(pressed: boolean, _input: InputObject?)
			if pressed then
				firePower(id)
			end
		end)
	end

	CreatorClient.Changed:Connect(function(key: string, _value: any)
		if key == "CreatorMode" or key == "Goggles" then
			syncToggle()
		elseif key == "FreezeSeconds" then
			refreshButtonLabels()
		end
	end)
	FlowController.ViewChanged:Connect(function(view: any, _previous: any)
		if open and view ~= "Match" and view ~= "HQ" then
			GogglesController.setOpen(false)
		end
	end)
	player.CharacterRemoving:Connect(function()
		GogglesController.setOpen(false)
	end)
	Kit.ScaleChanged:Connect(function()
		layoutClock = LAYOUT_SECONDS -- re-layout on the next frame
	end)
	syncToggle()
end

return GogglesController
