--!strict
-- CREATOR MODE ability bar (docs/blackline/CREATOR_MODE.md section 4.3; owner decision D20).
-- A ScreenGui "CreatorHud" with one button per visible creator ability, in this order: ASCEND,
-- DESCEND, DODGE, PUNCH, HAND SHOT, DOMAIN, SLASH, GOGGLES, BURST. Which ones show comes from
-- CreatorClient.abilityVisible; a press goes through CreatorClient.press (the same handler the keys
-- use), so this module never fires a remote. CreatorController mounts it while CreatorMode is on.
--   * Touch: square buttons, Ui.HudButton (56) x Kit.getScale(), never under Ui.HudButtonMin (44),
--     in columns on the right that grow leftwards. Placement is measured, not guessed: every button
--     keeps clear of what is really on screen (ControlsController's buttons, joystick, quickbar and
--     ammo panel, the HUD score plate, top-right row and crosshair, the HQ panels, the Roblox jump
--     button, the swim buttons and the CREATOR launcher), read from their AbsolutePosition and
--     AbsoluteSize. The top stays below HudController.topReserve() + Ui.HudTopClearance. Where the
--     cluster leaves room (tablets) the buttons sit above it; on a phone, where the cluster fills the
--     right edge from the top plate down, they form a column against the cluster's left side,
--     shrinking to 44 px and then spreading left before they would ever cover a control.
--   * Keyboard / mouse: a slim row at the bottom right above the ammo panel, with key hints
--     (CreatorConfig.Keys).
--   * Gamepad: every button is Selectable; the pad keys in CreatorConfig.Keys work as usual.
--   * A cooldown drain and seconds come from CreatorClient.cooldownLeft(actionId).
--   * A magenta TEST SESSION chip shows while CreatorClient.testSession().
--   * Shown only while CreatorClient.isEnabled() and FlowController.view() is "Match" or "HQ".
-- CreatorHud.occupied(...) and CreatorHud.hits(...) are exported so the CREATOR launcher
-- (CreatorScreen) and the goggles overlay can place themselves with the same measurements.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Kit = require(script.Parent.Kit)
local CreatorClient = require(script.Parent.CreatorClient)

local player = Players.LocalPlayer
local UI = CreatorConfig.Ui
-- Keys hold KeyCodes and UserInputTypes (MouseButton1 / MouseButton2) side by side.
local KEYS: { [string]: { EnumItem } } = CreatorConfig.Keys :: any

local CreatorHud = {}

export type Rect = { x0: number, y0: number, x1: number, y1: number }
-- Every rect is in AbsolutePosition space (measured from below the top bar in every ScreenGui).
export type Occupied = {
	area: Rect, -- the measuring frame (a full-size frame in a CoreUISafeInsets gui = the safe area)
	topLimit: number, -- HUD buttons stay below this y (under the HUD score plate and top-right row)
	hard: { Rect }, -- controls and panels: never covered
	soft: { Rect }, -- HUD text (switch chips, status line, kill feed, Core line): avoided while there is room
	groups: { Rect }, -- whole boxes of button clusters: kept clear first, so nothing lands between their buttons
}
export type OccupiedOptions = {
	skipLauncher: boolean?, -- the launcher measuring itself
	includeCreatorHud: boolean?, -- add this HUD's visible buttons (for overlays placed beside it)
}

type AbilityId = "Ascend" | "Descend" | "Dodge" | "Punch" | "HandShot" | "Domain" | "Slash" | "SlashAngle" | "Goggles" | "Burst"
type Spec = {
	id: AbilityId,
	label: string,
	action: string?, -- the CreatorAction whose cooldown drains this button
	accent: Color3,
}
type Button = {
	spec: Spec,
	root: TextButton,
	press: UIScale,
	stroke: UIStroke,
	label: TextLabel,
	labelMax: UITextSizeConstraint?,
	hint: TextLabel,
	drain: Frame,
	seconds: TextLabel,
	held: InputObject?, -- the touch / mouse input holding it down
	total: number, -- length of the cooldown being drained
	lastLeft: number,
	lit: boolean,
}
type Cell = { x: number, y: number, w: number, h: number, col: number }
type Maid = { () -> () }
type Pass = { size: number, blockers: { Rect }, share: number }

-- Button order and look (D20). Ascend and Descend are holds; the rest are taps, but every button
-- reports press and release so the owners can treat a held button as they treat a held key.
local SPECS: { Spec } = {
	{ id = "Ascend", label = "ASCEND", accent = UI.Cyan },
	{ id = "Descend", label = "DESCEND", accent = UI.Cyan },
	{ id = "Dodge", label = "DODGE", action = "Dodge", accent = UI.Cyan },
	{ id = "Punch", label = "PUNCH", action = "Punch", accent = UI.Magenta },
	{ id = "HandShot", label = "HAND SHOT", action = "HandShot", accent = UI.Magenta },
	{ id = "Domain", label = "DOMAIN", action = "DomainCast", accent = UI.Crimson },
	{ id = "Slash", label = "SLASH", action = "Slash", accent = UI.Crimson },
	{ id = "SlashAngle", label = "LEVEL", accent = UI.Crimson }, -- label: the current blade angle
	{ id = "Goggles", label = "GOGGLES", accent = UI.Cyan },
	{ id = "Burst", label = "BURST", action = "Burst", accent = UI.Magenta },
}

-- Presentation only (pixels unless noted).
local TICK_HZ = 15 -- cooldown repaint rate
local LAYOUT_EVERY = 0.5 -- seconds between placement checks (other HUDs move on resize / input change)
local EDGE_PAD = 4 -- clearance kept around measured controls
local CROSSHAIR_CLEAR = 24 -- extra clearance around the HUD crosshair, base pixels (x scale)
local BOTTOM_MARGIN = 4
local MIN_GAP = 4
local SCAN_STEP = 4 -- vertical search step inside a column
local FULLSCREEN_SHARE = 0.6 -- a measured frame wider and taller than this share is a layer, not a control
local SHARE_RIGHT = 0.5 -- buttons stay on the right half of the safe area ...
local SHARE_WIDE = 0.15 -- ... unless that cannot fit them without covering a control
local PC_SLIM = 0.8 -- keyboard row height = Ui.HudButtonMin x scale x this (never under HudButtonMin)
local PC_ASPECT = 1.55 -- keyboard row button width / height
local PC_BOTTOM = 70 -- base pixels above the bottom when the ammo panel is not on screen (HQ)
local CHIP_SIZE = Vector2.new(124, 22) -- TEST SESSION chip, base pixels
local CHIP_SEARCH = 0.35 -- the chip searches upwards from the bottom-left corner to this share of the height
local COOLDOWN_SHOW_MIN = 0.25 -- seconds; shorter cooldowns (Punch, HandShot) draw no drain
local GLASS_T = 0.22
local CORNER = UDim.new(0.22, 0)

local KEY_NAMES: { [string]: string } = {
	Space = "SPACE",
	LeftControl = "CTRL",
	RightControl = "CTRL",
	LeftShift = "SHIFT",
	RightShift = "SHIFT",
	LeftAlt = "ALT",
	Backquote = "`",
	Equals = "=",
	Minus = "-",
	Zero = "0",
	One = "1",
	Two = "2",
	Three = "3",
	Four = "4",
	Five = "5",
	Six = "6",
	Seven = "7",
	Eight = "8",
	Nine = "9",
	MouseButton1 = "LMB",
	MouseButton2 = "RMB",
	MouseButton3 = "MMB",
	ButtonA = "A",
	ButtonB = "B",
	ButtonX = "X",
	ButtonY = "Y",
	ButtonL1 = "L1",
	ButtonR1 = "R1",
	ButtonL2 = "L2",
	ButtonR2 = "R2",
	ButtonL3 = "L3",
	ButtonR3 = "R3",
	DPadUp = "UP",
	DPadDown = "DOWN",
	DPadLeft = "LEFT",
	DPadRight = "RIGHT",
}

local GAMEPADS: { [Enum.UserInputType]: boolean } = {
	[Enum.UserInputType.Gamepad1] = true,
	[Enum.UserInputType.Gamepad2] = true,
	[Enum.UserInputType.Gamepad3] = true,
	[Enum.UserInputType.Gamepad4] = true,
	[Enum.UserInputType.Gamepad5] = true,
	[Enum.UserInputType.Gamepad6] = true,
	[Enum.UserInputType.Gamepad7] = true,
	[Enum.UserInputType.Gamepad8] = true,
}

-- State (one HUD per client) ------------------------------------------------------------------

local gui: ScreenGui? = nil
local area: Frame? = nil
local chip: TextLabel? = nil
local order: { Button } = {}
local visible: { Button } = {}
local maid: Maid = {}
local layoutKey = ""
local refreshQueued = false
local tickClock = 0
local layoutClock = 0

-- Helpers -------------------------------------------------------------------------------------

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
			warn("[CreatorHud] cleanup failed: " .. tostring(err))
		end
	end
end

local function isFinite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function gamepadLast(): boolean
	return GAMEPADS[UserInputService:GetLastInputType()] == true
end

-- Read-only controller access, required lazily so this UI module never joins a require cycle
-- (section 1.3 allows FlowController.view(); section 4.3 reads HudController.topReserve()).
local controllerCache: { [string]: any } = {}
local function controller(name: string): any
	local cached = controllerCache[name]
	if cached ~= nil then
		return cached
	end
	local folder = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if folder then folder:FindFirstChild(name) else nil
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module :: ModuleScript)
	if ok and typeof(result) == "table" then
		controllerCache[name] = result
		return result
	end
	return nil
end

--- The routed view from FlowController ("Match", "HQ", ...), or nil when it is not known.
function CreatorHud.view(): string?
	local flow = controller("FlowController")
	if flow == nil or typeof(flow.view) ~= "function" then
		return nil
	end
	local ok, view = pcall(flow.view)
	if ok and typeof(view) == "string" then
		return view
	end
	return nil
end

local function wanted(): boolean
	if not CreatorClient.isEnabled() then
		return false
	end
	if controller("FlowController") == nil then
		return true -- no router to ask (should not happen): show rather than strand the creator
	end
	local view = CreatorHud.view()
	return view == "Match" or view == "HQ"
end

local function isPadKey(item: EnumItem): boolean
	if item.EnumType ~= Enum.KeyCode then
		return false
	end
	local name = item.Name
	return string.sub(name, 1, 6) == "Button" or string.sub(name, 1, 4) == "DPad" or string.sub(name, 1, 10) == "Thumbstick"
end

--- The first key bound to `id` in CreatorConfig.Keys for the pad (true) or keyboard / mouse
--- (false), as a short hint ("" when there is none).
function CreatorHud.keyHint(id: string, pad: boolean): string
	local list = KEYS[id]
	if list == nil then
		return ""
	end
	for _, item in list do
		if typeof(item) == "EnumItem" and isPadKey(item) == pad then
			return KEY_NAMES[item.Name] or string.upper(item.Name)
		end
	end
	return ""
end

local function q(n: number): string
	return tostring(math.floor(n + 0.5))
end

-- Measuring -----------------------------------------------------------------------------------

-- True when the object and every GuiObject above it are Visible, up to its LayerCollector.
local function shown(object: GuiObject): boolean
	local node: Instance? = object
	while node ~= nil do
		if node:IsA("GuiObject") then
			if not (node :: GuiObject).Visible then
				return false
			end
		elseif node:IsA("LayerCollector") then
			return true
		end
		node = node.Parent
	end
	return false
end

local function enabledGui(playerGui: Instance, name: string): ScreenGui?
	local found = playerGui:FindFirstChild(name)
	if found and found:IsA("ScreenGui") and (found :: ScreenGui).Enabled then
		return found :: ScreenGui
	end
	return nil
end

local function addRect(list: { Rect }, object: Instance?, pad: number, limit: Vector2)
	if object == nil or not object:IsA("GuiObject") then
		return
	end
	local guiObject = object :: GuiObject
	if not shown(guiObject) then
		return
	end
	local p = guiObject.AbsolutePosition
	local s = guiObject.AbsoluteSize
	if s.X < 1 or s.Y < 1 then
		return
	end
	if s.X > limit.X * FULLSCREEN_SHARE and s.Y > limit.Y * FULLSCREEN_SHARE then
		return -- a full-screen layer (drone brackets, backdrops), not a control
	end
	table.insert(list, { x0 = p.X - pad, y0 = p.Y - pad, x1 = p.X + s.X + pad, y1 = p.Y + s.Y + pad })
end

--- True when `rect` overlaps any rect in `list`.
function CreatorHud.hits(rect: Rect, list: { Rect }): boolean
	for _, r in list do
		if rect.x0 < r.x1 and r.x0 < rect.x1 and rect.y0 < r.y1 and r.y0 < rect.y1 then
			return true
		end
	end
	return false
end
local hits = CreatorHud.hits

--- Measures what is on screen right now, relative to `frame` (a full-size frame in the caller's
--- CoreUISafeInsets ScreenGui). Read-only: it never changes another screen.
function CreatorHud.occupied(frame: GuiObject, options: OccupiedOptions?): Occupied
	local o: OccupiedOptions = options or {}
	local origin = frame.AbsolutePosition
	local size = frame.AbsoluteSize
	local areaRect: Rect = { x0 = origin.X, y0 = origin.Y, x1 = origin.X + size.X, y1 = origin.Y + size.Y }
	local hard: { Rect } = {}
	local soft: { Rect } = {}
	local groups: { Rect } = {}
	local result: Occupied = {
		area = areaRect,
		topLimit = areaRect.y0 + UI.HudTopClearance,
		hard = hard,
		soft = soft,
		groups = groups,
	}
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then
		return result
	end
	local limit = Vector2.new(math.max(size.X, 1), math.max(size.Y, 1))
	local scale = Kit.getScale()

	-- The match HUD (HudController): score plate, top-right row and crosshair are hard; its text
	-- lines are soft. Its top reserve (full-screen pixels) becomes the top limit.
	local hud = enabledGui(playerGui, "CrosswireHUD")
	if hud then
		addRect(hard, hud:FindFirstChild("TopBar"), EDGE_PAD, limit)
		addRect(hard, hud:FindFirstChild("TopRight"), EDGE_PAD, limit)
		addRect(hard, hud:FindFirstChild("Crosshair"), CROSSHAIR_CLEAR * scale, limit)
		for _, name in { "Switches", "Status", "KillFeed", "Core" } do
			addRect(soft, hud:FindFirstChild(name), 2, limit)
		end
		local hudController = controller("HudController")
		if hudController and typeof(hudController.topReserve) == "function" then
			local ok, reserve = pcall(hudController.topReserve)
			if ok and isFinite(reserve) then
				local inset = GuiService:GetGuiInset()
				result.topLimit = math.max(result.topLimit, (reserve :: number) - inset.Y + UI.HudTopClearance)
			end
		end
	end

	-- ControlsController: every visible holder, and the cluster's buttons one by one (its box has
	-- free corners) plus the whole box as a group. The drone layer is full screen and skipped.
	local controls = enabledGui(playerGui, "BlacklineControls")
	if controls then
		for _, child in controls:GetChildren() do
			if child.Name == "Cluster" then
				if child:IsA("GuiObject") and shown(child :: GuiObject) then
					for _, button in child:GetChildren() do
						addRect(hard, button, EDGE_PAD, limit)
					end
					addRect(groups, child, EDGE_PAD, limit)
				end
			elseif child.Name ~= "DroneLayer" then
				addRect(hard, child, EDGE_PAD, limit)
			end
		end
	end

	-- SwimHud's UP / DOWN buttons while swimming.
	local swim = enabledGui(playerGui, "BlacklineSwim")
	if swim then
		local cluster = swim:FindFirstChild("SwimCluster")
		if cluster then
			for _, button in cluster:GetChildren() do
				addRect(hard, button, EDGE_PAD, limit)
			end
			addRect(groups, cluster, EDGE_PAD, limit)
		end
	end

	-- HQ overlay: chips + deploy column (right) and the side buttons (left).
	local hq = enabledGui(playerGui, "BlacklineHQ")
	if hq then
		addRect(hard, hq:FindFirstChild("Right"), EDGE_PAD, limit)
		addRect(hard, hq:FindFirstChild("Left"), EDGE_PAD, limit)
	end

	-- The Roblox jump button (HQ and every view where the default touch controls show).
	local touchGui = enabledGui(playerGui, "TouchGui")
	if touchGui then
		local controlFrame = touchGui:FindFirstChild("TouchControlFrame")
		addRect(hard, if controlFrame then controlFrame:FindFirstChild("JumpButton") else nil, EDGE_PAD * 2, limit)
	end

	if not o.skipLauncher then
		local launcher = enabledGui(playerGui, "CreatorLauncher")
		if launcher then
			addRect(hard, launcher:FindFirstChild("Launcher", true), EDGE_PAD, limit)
		end
	end

	if o.includeCreatorHud then
		local own = gui
		if own and own.Enabled then
			for _, button in visible do
				addRect(hard, button.root, EDGE_PAD, limit)
			end
			addRect(hard, chip, EDGE_PAD, limit)
		end
	end
	return result
end

-- Placement -----------------------------------------------------------------------------------

-- Touch: columns from the right edge leftwards. Inside a column the search runs from the bottom up
-- in small steps, so a button also fits between two controls; a column with no room at all slides
-- left in small steps, so the first column hugs whatever blocks the right edge (the cluster).
-- Returned in reading order: right column first, top to bottom.
local function columnCells(count: number, size: number, gap: number, blockers: { Rect }, share: number, occ: Occupied): { Cell }
	local chosen: { Cell } = {}
	local a = occ.area
	local minX = a.x0 + (a.x1 - a.x0) * share
	local top = occ.topLimit
	local bottom = a.y1 - BOTTOM_MARGIN
	if count < 1 or bottom - top < size then
		return chosen
	end
	local col = 0
	local x1 = a.x1 - UI.HudRightMargin
	while #chosen < count do
		local x0 = x1 - size
		if x0 < minX then
			break
		end
		local found = 0
		local y1 = bottom
		while y1 - size >= top and #chosen < count do
			local rect: Rect = { x0 = x0, y0 = y1 - size, x1 = x1, y1 = y1 }
			if hits(rect, blockers) then
				y1 -= SCAN_STEP
			else
				table.insert(chosen, { x = x0, y = y1 - size, w = size, h = size, col = col })
				found += 1
				y1 -= size + gap
			end
		end
		if found > 0 then
			col += 1
			x1 = x0 - gap
		else
			x1 -= SCAN_STEP
		end
	end
	table.sort(chosen, function(p: Cell, r: Cell): boolean
		if p.col ~= r.col then
			return p.col < r.col
		end
		return p.y < r.y
	end)
	return chosen
end

-- Keyboard: rows upwards from `bottom`, each filled from the right edge leftwards. Reading order:
-- lowest row first, left to right.
local function rowCells(count: number, w: number, h: number, gap: number, blockers: { Rect }, share: number, occ: Occupied, bottom: number): { Cell }
	local chosen: { Cell } = {}
	local a = occ.area
	local right = a.x1 - UI.HudRightMargin
	local minX = a.x0 + (a.x1 - a.x0) * share
	local row = 0
	while #chosen < count do
		local y1 = bottom - row * (h + gap)
		local y0 = y1 - h
		if y0 < occ.topLimit then
			break
		end
		local col = 0
		while #chosen < count do
			local x1 = right - col * (w + gap)
			local x0 = x1 - w
			if x0 < minX then
				break
			end
			local rect: Rect = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
			if not hits(rect, blockers) then
				table.insert(chosen, { x = x0, y = y0, w = w, h = h, col = col })
			end
			col += 1
		end
		row += 1
	end
	table.sort(chosen, function(p: Cell, r: Cell): boolean
		if p.y ~= r.y then
			return p.y > r.y
		end
		return p.x < r.x
	end)
	return chosen
end

-- Keyboard row baseline: just above the ammo panel and the power diamond when they are on screen.
local function pcBottom(occ: Occupied, scale: number): number
	local playerGui = player:FindFirstChildOfClass("PlayerGui")
	local controls = if playerGui then enabledGui(playerGui, "BlacklineControls") else nil
	local top: number? = nil
	if controls then
		for _, name in { "Ammo", "Power" } do
			local object = controls:FindFirstChild(name)
			if object and object:IsA("GuiObject") and shown(object :: GuiObject) and (object :: GuiObject).AbsoluteSize.Y > 0 then
				local y = (object :: GuiObject).AbsolutePosition.Y
				top = if top then math.min(top, y) else y
			end
		end
	end
	return top or (occ.area.y1 - PC_BOTTOM * scale)
end

local function joined(first: { Rect }, second: { Rect }?, extra: Rect?): { Rect }
	local out = table.clone(first)
	if second then
		for _, r in second do
			table.insert(out, r)
		end
	end
	if extra then
		table.insert(out, extra)
	end
	return out
end

-- Touch: a tidy block clear of the whole cluster box first (preferred size, then 44 px, then
-- further left), then the gaps between cluster buttons, then over the soft HUD text. Keyboard:
-- every keep-out, then hard ones only, then further left. The last resort ignores keep-outs
-- (absurdly small screens only), so every visible ability always has a button.
local function solve(count: number, occ: Occupied, touch: boolean, scale: number, chipRect: Rect?): { Cell }
	local hard = joined(occ.hard, nil, chipRect)
	local all = joined(hard, occ.soft, nil)
	local tidy = joined(all, occ.groups, nil)
	local gap = math.floor(math.max(MIN_GAP, UI.HudGap * scale))
	local minimum = UI.HudButtonMin
	if touch then
		local preferred = math.floor(math.max(UI.HudButton * scale, minimum))
		local passes: { Pass } = {
			{ size = preferred, blockers = tidy, share = SHARE_RIGHT },
			{ size = minimum, blockers = tidy, share = SHARE_RIGHT },
			{ size = minimum, blockers = tidy, share = SHARE_WIDE },
			{ size = minimum, blockers = all, share = SHARE_WIDE },
			{ size = minimum, blockers = hard, share = SHARE_WIDE },
		}
		for _, pass in passes do
			local cells = columnCells(count, pass.size, gap, pass.blockers, pass.share, occ)
			if #cells >= count then
				return cells
			end
		end
		return columnCells(count, minimum, gap, {}, 0, occ)
	end
	local h = math.floor(math.max(minimum, minimum * scale * PC_SLIM))
	local w = math.floor(h * PC_ASPECT)
	local bottom = pcBottom(occ, scale) - gap
	local passes: { Pass } = {
		{ size = h, blockers = all, share = SHARE_RIGHT },
		{ size = h, blockers = hard, share = SHARE_RIGHT },
		{ size = h, blockers = hard, share = SHARE_WIDE },
	}
	for _, pass in passes do
		local cells = rowCells(count, w, h, gap, pass.blockers, pass.share, occ, bottom)
		if #cells >= count then
			return cells
		end
	end
	return rowCells(count, w, h, gap, {}, 0, occ, bottom)
end

-- The TEST SESSION chip searches upwards from the bottom-left corner (above the joystick on
-- phones). It is a plain label, so wherever it sits it never takes a touch.
local function placeChip(occ: Occupied, scale: number): Rect?
	local label = chip
	if label == nil then
		return nil
	end
	if not CreatorClient.testSession() then
		label.Visible = false
		return nil
	end
	local size = CHIP_SIZE * math.max(scale, 0.8)
	local blockers = joined(occ.hard, occ.soft, nil)
	local a = occ.area
	local x0 = a.x0 + UI.HudRightMargin
	local y = a.y1 - BOTTOM_MARGIN - size.Y
	local stop = a.y0 + (a.y1 - a.y0) * CHIP_SEARCH
	while y >= stop do
		local rect: Rect = { x0 = x0, y0 = y, x1 = x0 + size.X, y1 = y + size.Y }
		if not hits(rect, blockers) then
			label.Size = UDim2.fromOffset(math.floor(size.X), math.floor(size.Y))
			label.Position = UDim2.fromOffset(math.floor(x0 - a.x0), math.floor(y - a.y0))
			label.TextSize = math.max(9, math.floor(size.Y * 0.5))
			label.Visible = true
			return rect
		end
		y -= size.Y / 2
	end
	label.Visible = false
	return nil
end

-- Buttons -------------------------------------------------------------------------------------

local function paint(button: Button)
	local active = button.held ~= nil or button.lit
	local accent = button.spec.accent
	button.press.Scale = if button.held ~= nil then 0.92 else 1
	button.root.BackgroundColor3 = if active then UI.Glass:Lerp(accent, 0.45) else UI.Glass
	button.root.BackgroundTransparency = if active then 0.08 else GLASS_T
	button.stroke.Transparency = if active then 0 else 0.15
end

local function release(button: Button)
	local input = button.held
	if input == nil then
		return
	end
	button.held = nil
	paint(button)
	CreatorClient.press(button.spec.id, false, input)
end

local function releaseAll()
	for _, button in order do
		release(button)
	end
end

local function makeButton(parent: Instance, spec: Spec): Button
	local root: TextButton = Kit.new("TextButton", {
		Name = "Ability_" .. spec.id,
		Text = "",
		AutoButtonColor = false,
		BackgroundColor3 = UI.Glass,
		BackgroundTransparency = GLASS_T,
		BorderSizePixel = 0,
		Selectable = true,
		Visible = false,
		Size = UDim2.fromOffset(UI.HudButton, UI.HudButton),
		ZIndex = 1,
	}, parent)
	Kit.new("UICorner", { CornerRadius = CORNER }, root)
	local stroke: UIStroke = Kit.new("UIStroke", {
		Color = spec.accent,
		Thickness = 2,
		Transparency = 0.15,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, root)
	local press: UIScale = Kit.new("UIScale", { Name = "Press" }, root)
	local drain: Frame = Kit.new("Frame", {
		Name = "Cooldown",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.fromScale(1, 0),
		BackgroundColor3 = Color3.new(0, 0, 0),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 2,
	}, root)
	Kit.new("UICorner", { CornerRadius = CORNER }, drain)
	-- Scaled text (capped), so "HAND SHOT" and "DESCEND" always fit a 44 px button.
	local label = Kit.text(root, spec.label, UDim2.new(1, -6, 0.42, 0), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), {
		name = "Label",
		font = Kit.Fonts.Heavy,
		maxTextSize = 12,
		color = UI.Text,
		wrap = true,
		zIndex = 3,
	})
	local maxSize = label:FindFirstChild("MaxSize")
	local labelMax: UITextSizeConstraint? = if maxSize and maxSize:IsA("UITextSizeConstraint") then maxSize :: UITextSizeConstraint else nil
	local hint = Kit.text(root, "", UDim2.new(1, -6, 0.26, 0), UDim2.new(0.5, 0, 0, 3), Vector2.new(0.5, 0), {
		name = "Key",
		font = Kit.Fonts.Bold,
		textSize = 9,
		color = spec.accent,
		truncate = true,
		zIndex = 3,
	})
	hint.Visible = false
	local seconds = Kit.text(root, "", UDim2.fromScale(1, 0.4), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), {
		name = "Seconds",
		font = Kit.Fonts.Heavy,
		textSize = 14,
		color = UI.Text,
		zIndex = 4,
	})
	seconds.Visible = false

	local button: Button = {
		spec = spec,
		root = root,
		press = press,
		stroke = stroke,
		label = label,
		labelMax = labelMax,
		hint = hint,
		drain = drain,
		seconds = seconds,
		held = nil,
		total = 0,
		lastLeft = 0,
		lit = false,
	}

	-- Touch and mouse: only an input that starts on the button counts. The global InputEnded
	-- watcher releases it, so a finger that slides off still releases.
	root.InputBegan:Connect(function(input: InputObject)
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		local kind = input.UserInputType
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		if button.held ~= nil then
			return
		end
		button.held = input
		paint(button)
		CreatorClient.press(spec.id, true, input)
	end)
	-- Gamepad: the selected button activated with A is a tap.
	root.Activated:Connect(function(input: InputObject?)
		if input == nil or not GAMEPADS[input.UserInputType] then
			return
		end
		CreatorClient.press(spec.id, true, input)
		task.defer(function()
			CreatorClient.press(spec.id, false, input)
		end)
	end)
	return button
end

local function updateCooldown(button: Button)
	local action = button.spec.action
	if action == nil then
		return
	end
	local ok, value = pcall(CreatorClient.cooldownLeft, action)
	local left = if ok and isFinite(value) then math.max(value :: number, 0) else 0
	if left <= 0 then
		if button.lastLeft > 0 or button.drain.Visible then
			button.lastLeft = 0
			button.total = 0
			button.drain.Visible = false
			button.seconds.Visible = false
			button.label.Visible = true
		end
		return
	end
	-- A fresh cooldown (or a longer one) restarts the drain at full height.
	if left > button.lastLeft + 0.05 or left > button.total then
		button.total = left
	end
	button.lastLeft = left
	if button.total < COOLDOWN_SHOW_MIN then
		button.drain.Visible = false
		button.seconds.Visible = false
		button.label.Visible = true
		return
	end
	button.drain.Visible = true
	button.drain.Size = UDim2.fromScale(1, math.clamp(left / button.total, 0, 1))
	local showSeconds = left >= COOLDOWN_SHOW_MIN
	button.seconds.Visible = showSeconds
	button.label.Visible = not showSeconds
	if showSeconds then
		button.seconds.Text = if left >= 10 then string.format("%d", math.ceil(left)) else string.format("%.1f", left)
	end
end

local function updateLit(button: Button)
	local lit = false
	if button.spec.id == "Goggles" then
		local ok, open = pcall(CreatorClient.gogglesOpen)
		lit = ok and open == true
	elseif button.spec.id == "SlashAngle" then
		local ok, _, _, name = pcall(CreatorClient.slashAngle)
		if ok and typeof(name) == "string" and button.label.Text ~= name then
			button.label.Text = name
		end
	end
	if lit ~= button.lit then
		button.lit = lit
		paint(button)
	end
end

-- Layout --------------------------------------------------------------------------------------

local function layout(force: boolean?)
	local screen, holder = gui, area
	if screen == nil or holder == nil or not screen.Enabled then
		return
	end
	local size = holder.AbsoluteSize
	if size.X < 10 or size.Y < 10 then
		return -- not laid out yet; the next check retries
	end
	local occ = CreatorHud.occupied(holder)
	local touch = Kit.isTouch()
	local scale = Kit.getScale()
	local pad = gamepadLast()
	local test = CreatorClient.testSession()

	-- Skip the work while nothing that matters has moved.
	local parts: { string } = {
		if touch then "T" else "K",
		if pad then "P" else "-",
		if test then "S" else "-",
		string.format("%.3f", scale),
		q(occ.area.x0),
		q(occ.area.y0),
		q(occ.area.x1),
		q(occ.area.y1),
		q(occ.topLimit),
	}
	for _, button in visible do
		table.insert(parts, button.spec.id)
	end
	for _, list in { occ.hard, occ.soft } do
		for _, r in list do
			table.insert(parts, q(r.x0) .. "," .. q(r.y0) .. "," .. q(r.x1) .. "," .. q(r.y1))
		end
		table.insert(parts, "|")
	end
	local key = table.concat(parts, ";")
	if not force and key == layoutKey then
		return
	end
	layoutKey = key

	local chipRect = placeChip(occ, scale)
	local cells = solve(#visible, occ, touch, scale, chipRect)
	for index, button in visible do
		local cell = cells[index]
		if cell then
			button.root.Visible = true
			button.root.Size = UDim2.fromOffset(cell.w, cell.h)
			button.root.Position = UDim2.fromOffset(math.floor(cell.x - occ.area.x0), math.floor(cell.y - occ.area.y0))
			local hintText = if touch and not pad then "" else CreatorHud.keyHint(button.spec.id, pad)
			button.hint.Text = hintText
			button.hint.Visible = hintText ~= ""
			button.hint.TextSize = math.max(8, math.floor(cell.h * 0.18))
			local labelMax = button.labelMax
			if labelMax then
				labelMax.MaxTextSize = math.max(9, math.floor(math.min(cell.h * 0.24, 15)))
			end
			button.label.Position = if hintText ~= "" then UDim2.fromScale(0.5, 0.62) else UDim2.fromScale(0.5, 0.5)
			button.seconds.TextSize = math.max(11, math.floor(cell.h * 0.3))
		else
			-- Only on a screen too small for even the fallback grid.
			release(button)
			button.root.Visible = false
		end
	end
end

-- Visibility ----------------------------------------------------------------------------------

local function queueRefresh()
	if refreshQueued then
		return
	end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		CreatorHud.refresh()
	end)
end

local function step(dt: number)
	local screen = gui
	if screen == nil or not screen.Enabled then
		return
	end
	tickClock += dt
	layoutClock += dt
	if tickClock >= 1 / TICK_HZ then
		tickClock = 0
		for _, button in visible do
			updateCooldown(button)
			updateLit(button)
		end
	end
	if layoutClock >= LAYOUT_EVERY then
		layoutClock = 0
		layout(false)
	end
end

local function onInputEnded(input: InputObject)
	local mouse = input.UserInputType == Enum.UserInputType.MouseButton1
	for _, button in order do
		local held = button.held
		if held ~= nil and (held == input or (mouse and held.UserInputType == Enum.UserInputType.MouseButton1)) then
			release(button)
		end
	end
end

-- Public API ----------------------------------------------------------------------------------

--- Rebuilds the visible buttons from CreatorClient.abilityVisible and re-places them.
function CreatorHud.refresh()
	local screen = gui
	if screen == nil then
		return
	end
	local want = wanted()
	if screen.Enabled ~= want then
		screen.Enabled = want
		layoutKey = ""
	end
	if not want then
		releaseAll()
		return
	end
	local list: { Button } = {}
	for _, button in order do
		local ok, value = pcall(CreatorClient.abilityVisible, button.spec.id)
		if ok and value == true then
			table.insert(list, button)
		else
			release(button)
			button.root.Visible = false
		end
	end
	visible = list
	for _, button in visible do
		updateCooldown(button)
		updateLit(button)
	end
	layout(false)
end

--- Creates the ScreenGui "CreatorHud" (idempotent). CreatorController calls it while CreatorMode is on.
function CreatorHud.mount()
	CreatorClient.ensure()
	if gui ~= nil then
		CreatorHud.refresh()
		return
	end
	-- Kit.screen: ResetOnSpawn false, ScreenInsets CoreUISafeInsets, IgnoreGuiInset false.
	local screen = Kit.screen("CreatorHud", UI.HudDisplayOrder)
	screen.Enabled = false
	local holder: Frame = Kit.new("Frame", {
		Name = "Area",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
	}, screen)
	gui = screen
	area = holder

	local label = Kit.text(holder, "TEST SESSION", UDim2.fromOffset(CHIP_SIZE.X, CHIP_SIZE.Y), UDim2.new(), nil, {
		name = "TestSession",
		font = Kit.Fonts.Heavy,
		textSize = 11,
		color = UI.Text,
		zIndex = 2,
	})
	label.BackgroundColor3 = UI.Magenta:Lerp(UI.Glass, 0.4)
	label.BackgroundTransparency = 0.1
	label.Visible = false
	Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, label)
	Kit.new("UIStroke", { Color = UI.Magenta, Thickness = 1.5, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, label)
	chip = label

	for _, spec in SPECS do
		table.insert(order, makeButton(holder, spec))
	end

	trackSignal(maid, CreatorClient.Changed:Connect(function()
		queueRefresh()
	end))
	trackSignal(maid, CreatorClient.AbilitiesChanged:Connect(function()
		queueRefresh()
	end))
	local flow = controller("FlowController")
	if flow and flow.ViewChanged then
		trackSignal(maid, flow.ViewChanged:Connect(function()
			queueRefresh()
		end))
	end
	trackSignal(maid, Kit.ScaleChanged:Connect(function()
		layoutKey = ""
		queueRefresh()
	end))
	track(maid, UserInputService.InputEnded:Connect(onInputEnded))
	track(maid, UserInputService.LastInputTypeChanged:Connect(function()
		layoutClock = LAYOUT_EVERY -- re-check placement and key hints on the next frame
	end))
	track(maid, GuiService.MenuOpened:Connect(releaseAll))
	track(maid, player.CharacterRemoving:Connect(function()
		releaseAll()
	end))
	track(maid, holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		layoutKey = ""
		layoutClock = LAYOUT_EVERY
	end))
	track(maid, RunService.Heartbeat:Connect(step))
	CreatorHud.refresh()
end

--- Destroys the HUD, releases every held button and disconnects everything.
function CreatorHud.unmount()
	releaseAll()
	cleanup(maid)
	local screen = gui
	gui = nil
	area = nil
	chip = nil
	table.clear(order)
	visible = {}
	layoutKey = ""
	refreshQueued = false
	if screen then
		screen:Destroy()
	end
end

function CreatorHud.isMounted(): boolean
	return gui ~= nil
end

return CreatorHud
