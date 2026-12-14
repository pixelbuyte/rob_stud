--!strict
-- HUD: score + clock, phase status, switch chips and warnings, crosshair + hitmarker,
-- ammo + reload, health, Core status, kill feed, toasts, result banner, damage direction,
-- and world markers (Core objective marker; your deposit pad while you carry the Core).
-- Everything reads the replicated State attributes, so all clients show the same match.
-- Touch devices get a layout that keeps clear of the thumbstick and the fire buttons.
-- BLACKLINE layout (docs/blackline/EQUIPMENT_SPEC.md section 4, target ui_gameplay_hud.png):
--   * top centre: the score plate, BLUE (Teal) left and RED (Amber) right, names and colours from
--     Config.Teams[...].DisplayName / Color, the clock between. It sits in the free part of the
--     Roblox top bar (GuiService.TopbarInset) when there is room, else just under it;
--   * top right, in the same row: the wallet (credit chip + live Credits attribute), the cart
--     (opens the Armory: Screens.ShopScreen.open("Armory"); key B) and the podium (hold to peek
--     the live scoreboard: ScoreboardController.peek(true / false); Tab works on desktop);
--   * health, ammo and the quickbar live in ControlsController (bottom), which tells this module
--     how much of the bottom it uses (setBottomReserve) so the Core line stays above it.
-- HudController.topReserve() is the screen y (pixels, top-bar inset included) under the score
-- plate and the top-right row; the scoreboard pop-up starts there.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local TeamUtil = require(Shared.Util.TeamUtil)
local Types = require(Shared.Types)
local BotNames = require(Shared.BotNames) -- the kill feed's bot marker
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer

local HudController = {}

type AmmoSource = () -> (number, number, number?) -- ammo, magazine, reload progress 0..1 (nil if not reloading)
local ammoSource: AmmoSource? = nil

function HudController.setAmmoSource(source: AmmoSource)
	ammoSource = source
end

type WeaponSource = () -> string -- display name of the held weapon
local weaponSource: WeaponSource? = nil

function HudController.setWeaponSource(source: WeaponSource)
	weaponSource = source
end

local FONT = Enum.Font.GothamBlack
local FONT_MED = Enum.Font.GothamBold
local WHITE = Color3.new(1, 1, 1)
local MUTED = Color3.fromRGB(170, 180, 196)
local DIM_SWITCH = Color3.fromRGB(160, 140, 80)

local PHASE_LABEL: { [string]: string } = {
	Waiting = "WARMUP",
	PreMatch = "GET READY",
	Active = "FIRST TO " .. Config.Match.ScoreToWin,
	SuddenDeath = "SUDDEN DEATH",
	PostMatch = "MATCH OVER",
}

-- Team deathmatch arenas: no Core, no switches; the score is kills.
local function isDeathmatch(): boolean
	return State.get("Mode") == "TDM"
end

local function target(): number
	return State.get("ScoreToWin") or Config.Match.ScoreToWin
end

local refs: { [string]: any } = {}

-- Top row (screen pixels, unscaled like the rest of this HUD).
local TOP_BUTTON = 44 -- wallet height, cart and podium squares (touch minimum)
local WALLET_W = 96
local TOP_GAP = 6
local TOP_ROW_W = WALLET_W + TOP_BUTTON * 2 + TOP_GAP * 2
local PLATE_TOUCH = Vector2.new(240, 46)
local PLATE_DESKTOP = Vector2.new(320, 52)
local ORANGE = Color3.fromRGB(255, 122, 26)
local GRAPHITE = Color3.fromRGB(24, 27, 34)
local BORDER = Color3.fromRGB(201, 205, 212)

local topReserve = 120 -- screen y under the plate and the top-right row (layoutTop updates it)
local bottomReserve = 90 -- pixels the controls use at the bottom (ControlsController sets it)

local droneMode = false

-- Drone view: the on-foot crosshair hides (the drone layer draws its own reticle).
function HudController.setDroneMode(on: boolean)
	droneMode = on
	local cross = refs.crosshair
	if cross then
		cross.Visible = not on
	end
	-- On phones the kill feed sits top left, where the RECON FEED header goes.
	if refs.touch and refs.feed then
		refs.feed.Visible = not on
	end
	-- The Core line sits over the drone's UP / DOWN / EXIT on phones; the drone has its own HUD.
	if refs.core then
		refs.core.Visible = not on
	end
end

local hitToken = 0
local toastToken = 0
local feedOrder = 0
local coreMarker: BillboardGui = nil :: any
local depositMarker: BillboardGui = nil :: any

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

local function label(parent: Instance, name: string, text: string, size: UDim2, position: UDim2, anchor: Vector2, color: Color3?, font: Enum.Font?): TextLabel
	return new("TextLabel", {
		Name = name,
		Text = text,
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundTransparency = 1,
		Font = font or FONT,
		TextColor3 = color or WHITE,
		TextScaled = true,
		TextStrokeTransparency = 0.5,
	}, parent)
end

local function panel(parent: Instance, name: string, size: UDim2, position: UDim2, anchor: Vector2): Frame
	local frame = new("Frame", {
		Name = name,
		Size = size,
		Position = position,
		AnchorPoint = anchor,
		BackgroundColor3 = Color3.fromRGB(10, 12, 18),
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
	}, parent)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, frame)
	return frame
end

local function formatClock(seconds: number): string
	local s = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", s // 60, s % 60)
end

local function escapeRich(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

-- What players call a team: Teal shows as BLUE, Amber as RED (Config.Teams[...].DisplayName).
local function teamLabel(team: any): string
	if team == "Teal" or team == "Amber" then
		return Config.Teams[team].DisplayName
	end
	return string.upper(if typeof(team) == "string" then team else "")
end

local function sideName(side: any): string
	-- West portal is on Teal's side, East on Amber's.
	if side == "West" then
		return Config.Teams.Teal.Symbol .. " TEAL-SIDE"
	elseif side == "East" then
		return Config.Teams.Amber.Symbol .. " AMBER-SIDE"
	end
	return ""
end

-- 2850 -> "2,850"
local function withCommas(value: number): string
	local text = tostring(math.max(0, math.floor(value)))
	local formatted = text
	repeat
		local count: number
		formatted, count = string.gsub(formatted, "^(%d+)(%d%d%d)", "%1,%2")
	until count == 0
	return formatted
end

local function credits(): number
	local value = player:GetAttribute("Credits")
	if typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge then
		return value
	end
	return 0
end

-- Another client module, required lazily (it may require this one, or not exist yet).
local function lazyModule(folder: Instance?, name: string): any
	local module = if folder then folder:FindFirstChild(name) else nil
	if module == nil or not module:IsA("ModuleScript") then
		return nil
	end
	local ok, result = pcall(require, module)
	if ok and typeof(result) == "table" then
		return result
	end
	warn(string.format("[HUD] %s failed to load: %s", name, tostring(result)))
	return nil
end

-- Deployed on the arena (FlowState InMatch; no FlowState at all = an old-style Studio test).
-- Match announcements and world markers go to everyone, but HQ players must not hear or see them.
local function deployed(): boolean
	local flow = player:GetAttribute("FlowState")
	return flow == nil or flow == "InMatch"
end

-- The cart button and key B: the Armory (ShopScreen, another builder's screen).
local function openArmory()
	if droneMode then
		return -- piloting the drone: the Armory would open over the feed with the drone still flying
	end
	local shop = lazyModule(script.Parent.Parent:FindFirstChild("Screens"), "ShopScreen")
	if shop and typeof(shop.open) == "function" then
		-- While the Armory is open, B belongs to it (it toggles the cart panel).
		if typeof(shop.isOpen) == "function" and shop.isOpen() then
			return
		end
		local ok, err = pcall(shop.open, "Armory")
		if not ok then
			warn("[HUD] ShopScreen.open failed: " .. tostring(err))
		end
	end
end

-- The podium: hold to peek the live scoreboard (ScoreboardController requires this module, so
-- it is looked up lazily).
local function peekScoreboard(held: boolean)
	local board = lazyModule(script.Parent, "ScoreboardController")
	if board and typeof(board.peek) == "function" then
		pcall(board.peek, held)
	end
end

-- A square top-row button: graphite disc-cornered tile with a light border, glyph drawn inside.
local function topButton(parent: Instance, name: string, order: number): ImageButton
	local button: ImageButton = new("ImageButton", {
		Name = name,
		Image = "",
		AutoButtonColor = false,
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		LayoutOrder = order,
		Size = UDim2.fromOffset(TOP_BUTTON, TOP_BUTTON),
	}, parent)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, button)
	new("UIStroke", { Color = BORDER, Transparency = 0.55, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, button)
	return button
end

local function glyphBar(parent: Instance, w: number, h: number, x: number, y: number, rotation: number?): Frame
	return new("Frame", {
		Size = UDim2.fromScale(w, h),
		Position = UDim2.fromScale(x, y),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = rotation or 0,
		BackgroundColor3 = WHITE,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, parent)
end

local function glyphBox(parent: Instance, name: string): Frame
	return new("Frame", {
		Name = name,
		Size = UDim2.fromScale(0.58, 0.58),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, parent)
end

-- Uploaded icon when there is one (Config.Controls.Images.Icons[key]); else a drawn glyph.
local function topIcon(parent: Instance, key: string, draw: (Frame) -> ())
	local icons: { [string]: string } = Config.Controls.Images.Icons
	local id = icons[key]
	if id and id ~= "" then
		new("ImageLabel", {
			Name = "Icon",
			Size = UDim2.fromScale(0.62, 0.62),
			Position = UDim2.fromScale(0.5, 0.5),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundTransparency = 1,
			Image = id,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = 2,
		}, parent)
		return
	end
	draw(glyphBox(parent, "Icon"))
end

local function buildTopRight(gui: ScreenGui)
	local row: Frame = new("Frame", {
		Name = "TopRight",
		Size = UDim2.fromOffset(TOP_ROW_W, TOP_BUTTON),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 8),
		BackgroundTransparency = 1,
	}, gui)
	new("UIListLayout", {
		FillDirection = Enum.FillDirection.Horizontal,
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, TOP_GAP),
	}, row)
	refs.topRow = row

	-- Wallet: the credit chip (sprite, or an orange "CR" tag) and the live Credits balance.
	local wallet: Frame = new("Frame", {
		Name = "Wallet",
		Size = UDim2.fromOffset(WALLET_W, TOP_BUTTON),
		BackgroundColor3 = GRAPHITE,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		LayoutOrder = 1,
	}, row)
	new("UICorner", { CornerRadius = UDim.new(0, 8) }, wallet)
	new("UIStroke", { Color = BORDER, Transparency = 0.55, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, wallet)
	local chipId = Config.Controls.Images.CreditChip
	if chipId ~= "" then
		new("ImageLabel", {
			Name = "Chip",
			Size = UDim2.fromOffset(28, 28),
			Position = UDim2.new(0, 8, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundTransparency = 1,
			Image = chipId,
			ScaleType = Enum.ScaleType.Fit,
		}, wallet)
	else
		local tag: TextLabel = new("TextLabel", {
			Name = "Chip",
			Text = "CR",
			Size = UDim2.fromOffset(28, 20),
			Position = UDim2.new(0, 8, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = ORANGE,
			BorderSizePixel = 0,
			Font = FONT,
			TextColor3 = GRAPHITE,
			TextScaled = true,
		}, wallet)
		new("UICorner", { CornerRadius = UDim.new(0, 4) }, tag)
		new("UIPadding", { PaddingTop = UDim.new(0, 3), PaddingBottom = UDim.new(0, 3), PaddingLeft = UDim.new(0, 3), PaddingRight = UDim.new(0, 3) }, tag)
	end
	local amount = label(wallet, "Credits", "0", UDim2.new(1, -46, 0, 22), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), WHITE, FONT)
	amount.TextXAlignment = Enum.TextXAlignment.Right
	amount.TextStrokeTransparency = 1
	refs.credits = amount

	-- Cart: opens the Armory.
	local cart = topButton(row, "Cart", 2)
	topIcon(cart, "cart", function(box: Frame)
		glyphBar(box, 0.3, 0.08, 0.14, 0.18, 0) -- handle
		glyphBar(box, 0.64, 0.4, 0.58, 0.46) -- basket
		local w1 = glyphBar(box, 0.16, 0.16, 0.38, 0.86)
		local w2 = glyphBar(box, 0.16, 0.16, 0.78, 0.86)
		new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, w1)
		new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, w2)
	end)
	cart.Activated:Connect(openArmory)
	refs.cart = cart
	refs.cartKey = label(cart, "Key", "B", UDim2.fromOffset(12, 11), UDim2.new(1, -3, 1, -2), Vector2.new(1, 1), MUTED, FONT)
	refs.cartKey.ZIndex = 3

	-- Podium: hold to peek the scoreboard. Only the touch (or click) that starts on it counts,
	-- and its own end hides the board; other fingers are untouched.
	local podium = topButton(row, "Podium", 3)
	topIcon(podium, "podium", function(box: Frame)
		glyphBar(box, 0.3, 0.42, 0.18, 0.79) -- 2nd
		glyphBar(box, 0.3, 0.66, 0.5, 0.67) -- 1st
		glyphBar(box, 0.3, 0.28, 0.82, 0.86) -- 3rd
	end)
	refs.podium = podium
	refs.podiumKey = label(podium, "Key", "TAB", UDim2.fromOffset(22, 10), UDim2.new(1, -3, 1, -2), Vector2.new(1, 1), MUTED, FONT)
	refs.podiumKey.ZIndex = 3
	local peekInput: InputObject? = nil
	podium.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		if input.UserInputState ~= Enum.UserInputState.Begin then
			return
		end
		if kind ~= Enum.UserInputType.Touch and kind ~= Enum.UserInputType.MouseButton1 then
			return
		end
		peekInput = input
		podium.BackgroundColor3 = ORANGE
		peekScoreboard(true)
	end)
	local function release(input: InputObject)
		if input == peekInput or (peekInput ~= nil and input.UserInputType == Enum.UserInputType.MouseButton1 and peekInput.UserInputType == Enum.UserInputType.MouseButton1) then
			peekInput = nil
			podium.BackgroundColor3 = GRAPHITE
			peekScoreboard(false)
		end
	end
	UserInputService.InputEnded:Connect(release)
	UserInputService.TouchEnded:Connect(release)
	refs.releasePodium = function()
		if peekInput ~= nil then
			peekInput = nil
			podium.BackgroundColor3 = GRAPHITE
			peekScoreboard(false)
		end
	end
end

-- Left / right device safe-area insets (notch, punch-hole camera, rounded corners) in full-screen
-- pixels: a full-size frame in this HUD (ScreenInsets None) against one in a DeviceSafeInsets
-- gui. Both share one coordinate origin, so the differences are the insets.
local function safeInsets(view: Vector2): (number, number)
	local full: Frame? = refs.fullArea
	local safe: Frame? = refs.safeArea
	if full == nil or safe == nil or safe.AbsoluteSize.X <= 0 or full.AbsoluteSize.X <= 0 then
		return 0, 0
	end
	local left = safe.AbsolutePosition.X - full.AbsolutePosition.X
	local right = (full.AbsolutePosition.X + full.AbsoluteSize.X) - (safe.AbsolutePosition.X + safe.AbsoluteSize.X)
	local limit = view.X / 4
	return math.clamp(left, 0, limit), math.clamp(right, 0, limit)
end

-- Places the score plate and the top-right row in the free part of the Roblox top bar when it is
-- tall enough and wide enough, else just under it; then everything hanging off the top.
local function layoutTop()
	local top: Frame? = refs.top
	local row: Frame? = refs.topRow
	if top == nil or row == nil then
		return
	end
	local touch = refs.touch == true
	local camera = workspace.CurrentCamera
	local view = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local plate = if touch then PLATE_TOUCH else PLATE_DESKTOP
	local inset = GuiService.TopbarInset
	local barH = inset.Height
	if barH <= 0 then
		local topLeft = GuiService:GetGuiInset()
		barH = topLeft.Y
	end
	local centre = view.X / 2
	local safeLeft, safeRight = safeInsets(view)
	local screenRight = view.X - safeRight -- the right edge of the device safe area
	local barRight = if inset.Width > 0 then math.min(inset.Max.X, screenRight) - 6 else screenRight - 10
	-- The plate and the row each go in the bar when they fit there; deciding them separately keeps
	-- the row up in the bar on narrow phones (667 px), where under the bar it would reach down into
	-- the AIM button at the top of the touch cluster.
	local plateIn = inset.Width > 0
		and barH >= plate.Y + 4
		and inset.Min.X <= centre - plate.X / 2 - 8
	local rowLimit = if plateIn then centre + plate.X / 2 + 8 else inset.Min.X + 8
	local rowIn = inset.Width > 0 and barH >= TOP_BUTTON + 4 and barRight - TOP_ROW_W >= rowLimit
	local plateTop = if plateIn then math.max(2, (barH - plate.Y) / 2) else barH + 4
	local rowTop: number
	local rowRight: number
	if rowIn then
		rowTop = math.max(2, (barH - TOP_BUTTON) / 2)
		rowRight = barRight
	else
		rowTop = barH + 4 + (if plateIn then 0 else (plate.Y - TOP_BUTTON) / 2)
		rowRight = screenRight - 10
	end
	top.Size = UDim2.fromOffset(plate.X, plate.Y)
	top.Position = UDim2.new(0.5, 0, 0, plateTop)
	row.Position = UDim2.new(0, rowRight, 0, rowTop)
	topReserve = math.max(plateTop + plate.Y, rowTop + TOP_BUTTON)

	-- Under the plate: switch chips, then the status line.
	local chipH = if touch then 18 else 22
	refs.switches.Position = UDim2.new(0.5, 0, 0, topReserve + 4)
	refs.status.Position = UDim2.new(0.5, 0, 0, topReserve + 6 + chipH)
	-- Kill feed: desktop top right under the row, touch top left.
	if touch then
		refs.feed.Position = UDim2.new(0, 16 + safeLeft, 0, topReserve + 6)
	else
		refs.feed.Position = UDim2.new(1, -(16 + safeRight), 0, topReserve + 8)
		local room = math.clamp((view.X - 420) / 2 - 28, 170, 330)
		refs.feed.Size = UDim2.fromOffset(room, 136)
	end
end

-- Keeps the Core line clear of the quickbar (ControlsController).
local function layoutBottom()
	local core: TextLabel? = refs.core
	if core then
		core.Position = UDim2.new(0.5, 0, 1, -(bottomReserve + 4))
	end
end

--- Screen y (pixels from the very top, top-bar inset included) under the score plate and the
--- top-right row. The scoreboard pop-up opens below it.
function HudController.topReserve(): number
	return topReserve
end

--- ControlsController reports how many pixels of the bottom of the screen the quickbar uses.
function HudController.setBottomReserve(pixels: number)
	if typeof(pixels) ~= "number" or pixels ~= pixels or pixels < 0 or pixels > 2000 then
		return
	end
	bottomReserve = pixels
	layoutBottom()
end

local function build()
	local touch = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
	refs.touch = touch
	local gui = new("ScreenGui", {
		Name = "CrosswireHUD",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
		DisplayOrder = 5,
	}, player:WaitForChild("PlayerGui"))
	-- Full-screen coordinates, the same space as GuiService.TopbarInset.
	gui.ScreenInsets = Enum.ScreenInsets.None
	refs.gui = gui
	-- Safe-area probe (safeInsets): an empty full-size frame here and one in a DeviceSafeInsets gui.
	-- Nothing in either is visible or Active.
	refs.fullArea = new("Frame", { Name = "FullArea", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, gui)
	local safeGui: ScreenGui = new("ScreenGui", {
		Name = "CrosswireHUDSafeArea",
		ResetOnSpawn = false,
		DisplayOrder = 0,
	}, gui.Parent)
	safeGui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	refs.safeArea = new("Frame", { Name = "SafeArea", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }, safeGui)

	-- Damage flash sits underneath everything else
	refs.vignette = new("Frame", {
		Name = "DamageFlash",
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(255, 30, 40),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
	}, gui)

	-- Score plate: BLUE (Teal) left, RED (Amber) right, clock and phase in the middle. Each side is
	-- the score over the team's display name. layoutTop() sizes and places it.
	local plate = if touch then PLATE_TOUCH else PLATE_DESKTOP
	local top = panel(gui, "TopBar", UDim2.fromOffset(plate.X, plate.Y), UDim2.new(0.5, 0, 0, 8), Vector2.new(0.5, 0))
	refs.top = top
	local teal = Config.Teams.Teal
	local amber = Config.Teams.Amber
	refs.teal = label(top, "Teal", "0", UDim2.new(0.26, 0, 0.62, 0), UDim2.new(0, 10, 0, 2), Vector2.zero, teal.Color)
	refs.tealName = label(top, "TealName", teal.DisplayName, UDim2.new(0.26, 0, 0.3, 0), UDim2.new(0, 10, 1, -3), Vector2.new(0, 1), teal.Color, FONT_MED)
	refs.amber = label(top, "Amber", "0", UDim2.new(0.26, 0, 0.62, 0), UDim2.new(1, -10, 0, 2), Vector2.new(1, 0), amber.Color)
	refs.amberName = label(top, "AmberName", amber.DisplayName, UDim2.new(0.26, 0, 0.3, 0), UDim2.new(1, -10, 1, -3), Vector2.new(1, 1), amber.Color, FONT_MED)
	refs.clock = label(top, "Clock", "--:--", UDim2.new(0.4, 0, 0.6, 0), UDim2.new(0.5, 0, 0, 3), Vector2.new(0.5, 0))
	refs.phase = label(top, "Phase", "", UDim2.new(0.44, 0, 0.28, 0), UDim2.new(0.5, 0, 1, -3), Vector2.new(0.5, 1), MUTED, FONT_MED)
	-- BLACKLINE skin: an angled score plate with team emblems and orange accents, once the
	-- sprites are uploaded (Config.Controls.Images).
	local images = Config.Controls.Images
	if images.ScorePlate ~= "" then
		top.BackgroundTransparency = 1
		local corner = top:FindFirstChildOfClass("UICorner")
		if corner then
			corner:Destroy()
		end
		new("ImageLabel", {
			Name = "Plate",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			Image = images.ScorePlate,
			ScaleType = Enum.ScaleType.Slice,
			SliceCenter = Rect.new(18, 6, 142, 46),
			ImageTransparency = 0.08,
			ZIndex = 0,
		}, top)
	end
	local function emblem(id: string, color: Color3, anchorX: number, x: number)
		if id ~= "" then
			new("ImageLabel", {
				Name = "Emblem",
				Size = UDim2.fromOffset(34, 34),
				Position = UDim2.new(anchorX, x, 0.5, 0),
				AnchorPoint = Vector2.new(anchorX, 0.5),
				BackgroundTransparency = 1,
				Image = id,
				ImageColor3 = color,
			}, top)
		end
	end
	-- Emblems only on the wider desktop plate; the phone plate keeps the room for the numbers.
	if not touch and images.EmblemTeal ~= "" and images.EmblemAmber ~= "" then
		emblem(images.EmblemTeal, Config.Teams.Teal.Color, 0, 8)
		emblem(images.EmblemAmber, Config.Teams.Amber.Color, 1, -8)
		for _, key in { "teal", "tealName" } do
			local l: TextLabel = refs[key]
			l.Position = UDim2.new(0, 44, l.Position.Y.Scale, l.Position.Y.Offset)
			l.Size = UDim2.new(0.2, 0, l.Size.Y.Scale, 0)
		end
		for _, key in { "amber", "amberName" } do
			local l: TextLabel = refs[key]
			l.Position = UDim2.new(1, -44, l.Position.Y.Scale, l.Position.Y.Offset)
			l.Size = UDim2.new(0.2, 0, l.Size.Y.Scale, 0)
		end
	end

	-- Chips tuck right under the score plate, the status line goes below them, and both stay
	-- well above the crosshair even on 360-pixel-tall phones (layoutTop places them).
	refs.status = label(gui, "Status", "", UDim2.fromOffset(if touch then 300 else 640, if touch then 20 else 28), UDim2.new(0.5, 0, 0, if touch then 144 else 132), Vector2.new(0.5, 0))

	local chips = new("Frame", {
		Name = "Switches",
		Size = UDim2.fromOffset(if touch then 300 else 400, if touch then 18 else 22),
		Position = UDim2.new(0.5, 0, 0, if touch then 121 else 164),
		AnchorPoint = Vector2.new(0.5, 0),
		BackgroundTransparency = 1,
	}, gui)
	refs.switches = chips
	refs.bridgeChip = label(chips, "Bridge", "", UDim2.new(0.5, -6, 1, 0), UDim2.new(0, 0, 0, 0), Vector2.zero, Config.Colors.Switch, FONT_MED)
	refs.shutterChip = label(chips, "Shutter", "", UDim2.new(0.5, -6, 1, 0), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), Config.Colors.Switch, FONT_MED)

	refs.warning = label(gui, "Warning", "", UDim2.fromOffset(if touch then 340 else 620, if touch then 28 else 40), UDim2.new(0.5, 0, if touch then 0.33 else 0.3, 0), Vector2.new(0.5, 0.5), Config.Colors.Warning)
	refs.warning.Visible = false
	refs.toast = label(gui, "Toast", "", UDim2.fromOffset(720, 50), UDim2.new(0.5, 0, 0.22, 0), Vector2.new(0.5, 0.5))
	refs.toast.TextTransparency = 1
	refs.toast.TextStrokeTransparency = 1
	refs.banner = label(gui, "Banner", "", UDim2.fromOffset(780, 86), UDim2.fromScale(0.5, 0.42), Vector2.new(0.5, 0.5))
	refs.banner.Visible = false

	-- Crosshair + hitmarker
	local cross = new("Frame", {
		Name = "Crosshair",
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
	}, gui)
	refs.crosshair = cross
	for _, spec in { { 0, -12, 2, 8 }, { 0, 12, 2, 8 }, { -12, 0, 8, 2 }, { 12, 0, 8, 2 }, { 0, 0, 2, 2 } } do
		new("Frame", {
			Size = UDim2.fromOffset(spec[3], spec[4]),
			Position = UDim2.new(0.5, spec[1], 0.5, spec[2]),
			AnchorPoint = Vector2.new(0.5, 0.5),
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
		}, cross)
	end
	local hit = new("Frame", {
		Name = "Hitmarker",
		Size = UDim2.fromOffset(44, 44),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		Visible = false,
	}, gui)
	for _, degrees in { 45, 135, 225, 315 } do
		local r = math.rad(degrees)
		new("Frame", {
			Size = UDim2.fromOffset(3, 10),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, math.sin(r) * 12, 0.5, -math.cos(r) * 12),
			Rotation = degrees,
			BackgroundColor3 = WHITE,
			BorderSizePixel = 0,
		}, hit)
	end
	refs.hitmarker = hit
	refs.damagePip = label(gui, "DamagePip", "▲", UDim2.fromOffset(26, 26), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), Color3.fromRGB(255, 60, 60))
	refs.damagePip.TextTransparency = 1
	refs.damagePip.TextStrokeTransparency = 1

	-- Ammo + reload
	-- Touch: score/timer top center, health top left, ammo top right (all clear of the
	-- crosshair and the route ahead). Desktop keeps ammo and health along the bottom.
	local ammo = panel(
		gui,
		"Ammo",
		if touch then UDim2.fromOffset(124, 50) else UDim2.fromOffset(170, 72),
		if touch then UDim2.new(1, -16, 0, 56) else UDim2.new(1, -24, 1, -24),
		if touch then Vector2.new(1, 0) else Vector2.new(1, 1)
	)
	refs.ammo = label(ammo, "Count", "24", UDim2.new(0.5, 0, 0.66, 0), UDim2.new(0, 12, 0, 6), Vector2.zero)
	refs.ammoMax = label(ammo, "Max", "/ " .. Config.Blaster.MagazineSize, UDim2.new(0.38, 0, 0.36, 0), UDim2.new(1, -12, 0, 24), Vector2.new(1, 0), MUTED, FONT_MED)
	refs.weaponName = label(ammo, "Weapon", "", UDim2.new(1, -12, 0, if touch then 14 else 18), UDim2.new(1, -12, 0, -4), Vector2.new(1, 1), Color3.fromRGB(255, 122, 26), FONT_MED)
	refs.weaponName.TextXAlignment = Enum.TextXAlignment.Right
	local reloadBar = new("Frame", {
		Name = "ReloadBar",
		Size = UDim2.new(1, -24, 0, 6),
		Position = UDim2.new(0, 12, 1, -12),
		BackgroundColor3 = Color3.fromRGB(40, 44, 54),
		BorderSizePixel = 0,
	}, ammo)
	refs.reloadFill = new("Frame", {
		Size = UDim2.fromScale(0, 1),
		BackgroundColor3 = Config.Colors.Switch,
		BorderSizePixel = 0,
	}, reloadBar)

	-- Health
	local health = panel(
		gui,
		"Health",
		UDim2.fromOffset(if touch then 124 else 220, 44),
		if touch then UDim2.new(0, 16, 0, 56) else UDim2.new(0, 24, 1, -24),
		if touch then Vector2.zero else Vector2.new(0, 1)
	)
	local healthBar = new("Frame", {
		Size = UDim2.new(1, if touch then -60 else -74, 0, 14),
		Position = UDim2.new(0, 12, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = Color3.fromRGB(40, 44, 54),
		BorderSizePixel = 0,
	}, health)
	refs.healthFill = new("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(120, 255, 170),
		BorderSizePixel = 0,
	}, healthBar)
	-- The controls hotbar (ControlsController) shows health and ammo now; these panels stay as
	-- data holders only.
	ammo.Visible = false
	health.Visible = false
	refs.health = label(health, "Value", "100", UDim2.new(0, if touch then 40 else 52, 0.7, 0), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5))

	-- Core status line, above the quickbar (layoutBottom keeps it clear of the controls).
	refs.core = label(gui, "Core", "", UDim2.fromOffset(if touch then 260 else 520, if touch then 22 else 26), UDim2.new(0.5, 0, 1, if touch then -78 else -52), Vector2.new(0.5, 1))

	-- Kill feed (top right on desktop under the wallet row, top left on touch; layoutTop)
	refs.feed = new("Frame", {
		Name = "KillFeed",
		Size = if touch then UDim2.fromOffset(150, 72) else UDim2.fromOffset(330, 136),
		Position = if touch then UDim2.new(0, 16, 0, 104) else UDim2.new(1, -16, 0, 52),
		AnchorPoint = if touch then Vector2.zero else Vector2.new(1, 0),
		BackgroundTransparency = 1,
	}, gui)
	new("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		HorizontalAlignment = if touch then Enum.HorizontalAlignment.Left else Enum.HorizontalAlignment.Right,
		Padding = UDim.new(0, 4),
	}, refs.feed)
	buildTopRight(gui)
	layoutTop()
	layoutBottom()

	-- World markers (always on top): the Core, and your deposit pad while you carry it
	local playerGui = player:WaitForChild("PlayerGui")
	coreMarker = new("BillboardGui", {
		Name = "CrosswireCoreMarker",
		AlwaysOnTop = true,
		ResetOnSpawn = false,
		LightInfluence = 0,
		Size = UDim2.fromOffset(120, 44),
		StudsOffset = Vector3.new(0, 2.8, 0),
	}, playerGui)
	refs.coreMarkerTitle = label(coreMarker, "Title", "◈ CORE", UDim2.new(1, 0, 0.6, 0), UDim2.fromScale(0, 0), Vector2.zero, Config.Colors.Core)
	refs.coreMarkerDistance = label(coreMarker, "Distance", "", UDim2.new(1, 0, 0.4, 0), UDim2.fromScale(0, 0.6), Vector2.zero, MUTED, FONT_MED)
	depositMarker = new("BillboardGui", {
		Name = "CrosswireDepositMarker",
		AlwaysOnTop = true,
		ResetOnSpawn = false,
		LightInfluence = 0,
		Size = UDim2.fromOffset(150, 40),
		StudsOffset = Vector3.new(0, 5, 0),
		Enabled = false,
	}, playerGui)
	refs.depositMarkerTitle = label(depositMarker, "Title", "DEPOSIT", UDim2.fromScale(1, 1), UDim2.fromScale(0, 0), Vector2.zero)
end

local function toast(text: string, color: Color3)
	local t: TextLabel = refs.toast
	t.Text = text
	t.TextColor3 = color
	t.TextTransparency = 0
	t.TextStrokeTransparency = 0.4
	toastToken += 1
	local token = toastToken
	task.delay(2.2, function()
		if token == toastToken then
			TweenService:Create(t, TweenInfo.new(0.4), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end

function HudController.hitmarker(kind: string)
	local color = if kind == "Eliminated"
		then Config.Colors.Kill
		elseif kind == "Switch" then Config.Colors.Switch
		elseif kind == "Shielded" then Color3.fromRGB(120, 180, 255)
		else Config.Colors.Hit
	local marker: Frame = refs.hitmarker
	for _, arm in marker:GetChildren() do
		if arm:IsA("Frame") then
			arm.BackgroundColor3 = color
		end
	end
	marker.Visible = true
	hitToken += 1
	local token = hitToken
	task.delay(if kind == "Eliminated" then 0.32 else 0.12, function()
		if token == hitToken then
			marker.Visible = false
		end
	end)
	Sfx.play(if kind == "Eliminated" then "Eliminate" elseif kind == "Switch" then "Switch" else "Hit")
end

local function onDamaged(from: any)
	local flash: Frame = refs.vignette
	flash.BackgroundTransparency = 0.72
	TweenService:Create(flash, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	local camera = workspace.CurrentCamera
	if camera == nil or typeof(from) ~= "Vector3" then
		return
	end
	local look = camera.CFrame.LookVector
	local toward = from - camera.CFrame.Position
	local flatLook = Vector3.new(look.X, 0, look.Z)
	local flatTo = Vector3.new(toward.X, 0, toward.Z)
	if flatLook.Magnitude < 0.01 or flatTo.Magnitude < 0.01 then
		return
	end
	flatLook, flatTo = flatLook.Unit, flatTo.Unit
	-- Positive cross.Y means the attacker is to the left; screen angles grow clockwise.
	local angle = -math.atan2(flatLook:Cross(flatTo).Y, flatLook:Dot(flatTo))
	local pip: TextLabel = refs.damagePip
	pip.Position = UDim2.new(0.5, math.sin(angle) * 84, 0.5, -math.cos(angle) * 84)
	pip.Rotation = math.deg(angle)
	pip.TextTransparency = 0
	pip.TextStrokeTransparency = 0.6
	TweenService:Create(pip, TweenInfo.new(0.9), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
end

-- [Bot marker] A bot arrives as its model name "Bot <name>": show the name plus the small grey
-- BOT tag (shared/BotNames, Config.Session). A player whose display name happens to start the same
-- way is never tagged.
local function feedName(raw: any): string
	local text = tostring(raw)
	local botName = BotNames.fromModelName(text)
	if botName then
		for _, other in Players:GetPlayers() do
			if other.DisplayName == text or other.Name == text then
				return escapeRich(text)
			end
		end
		local tag = BotNames.richTag()
		return (if tag ~= "" then tag .. " " else "") .. escapeRich(botName)
	end
	return escapeRich(text)
end
-- [/Bot marker]

local function onKillFeed(killer: any, killerTeam: any, victim: any, victimTeam: any)
	feedOrder += 1
	local text = string.format(
		'<font color="#%s">%s %s</font>  ×  <font color="#%s">%s %s</font>',
		TeamUtil.color(killerTeam):ToHex(),
		TeamUtil.symbol(killerTeam),
		feedName(killer),
		TeamUtil.color(victimTeam):ToHex(),
		TeamUtil.symbol(victimTeam),
		feedName(victim)
	)
	local row = new("TextLabel", {
		Name = "Entry",
		LayoutOrder = feedOrder,
		Size = UDim2.new(1, 0, 0, 22),
		BackgroundColor3 = Color3.fromRGB(10, 12, 18),
		BackgroundTransparency = 0.45,
		BorderSizePixel = 0,
		RichText = true,
		Text = text,
		Font = FONT_MED,
		TextScaled = true,
		TextColor3 = WHITE,
		TextXAlignment = Enum.TextXAlignment.Center,
	}, refs.feed)
	new("UITextSizeConstraint", { MaxTextSize = 15, MinTextSize = 9 }, row)
	local rows = {}
	for _, child in (refs.feed :: Frame):GetChildren() do
		if child:IsA("TextLabel") then
			table.insert(rows, child)
		end
	end
	table.sort(rows, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	while #rows > 5 do
		(table.remove(rows, 1) :: TextLabel):Destroy()
	end
	task.delay(6, function()
		if row.Parent then
			row:Destroy()
		end
	end)
end

local function onAnnounce(message: any)
	if typeof(message) ~= "table" or not deployed() then
		return
	end
	local a = message :: Types.Announcement
	local teamName = teamLabel(a.team)
	if a.kind == "Score" then
		toast(TeamUtil.symbol(a.team) .. " " .. teamName .. " SCORED", TeamUtil.color(a.team))
		Sfx.play("Score")
	elseif a.kind == "CoreTaken" then
		toast(TeamUtil.symbol(a.team) .. " " .. string.upper(a.player or teamName) .. " HAS THE CORE", TeamUtil.color(a.team))
	elseif a.kind == "CoreDropped" then
		toast("CORE DROPPED", Config.Colors.Core)
	elseif a.kind == "CoreReturned" then
		toast(a.text or "CORE RETURNED TO MID", Config.Colors.Core)
	elseif a.kind == "SwitchJammed" then
		toast(a.text or "SHUTTER JAMMED", Config.Colors.Switch)
	elseif a.kind == "MatchStart" then
		local where = if a.text then a.text .. "  ·  " else ""
		if isDeathmatch() then
			toast(where .. "TEAM DEATHMATCH: FIRST TO " .. target() .. " KILLS", WHITE)
		else
			toast(where .. "FIGHT!  FIRST TO " .. target(), WHITE)
		end
	elseif a.kind == "SuddenDeath" then
		toast(if isDeathmatch() then "SUDDEN DEATH: NEXT KILL WINS" else "SUDDEN DEATH: NEXT SCORE WINS", Config.Colors.Warning)
	end
end

local function chip(name: string, phase: any, readyAt: number, phaseEndsAt: number, now: number): (string, Color3)
	if phase == nil or phase == "Ready" then
		return "⚡ " .. name .. " READY", Config.Colors.Switch
	elseif phase == "Warning" then
		return "⚠ " .. name .. " ARMING", Config.Colors.Warning
	elseif phase == "Active" then
		if name == "BRIDGE" and phaseEndsAt > 0 then
			return string.format("⚠ BRIDGE DOWN %d", math.max(0, math.ceil(phaseEndsAt - now))), Config.Colors.Warning
		end
		return "⚠ " .. name .. " MOVING", Config.Colors.Warning
	elseif phase == "Restoring" then
		return "⚠ " .. name .. " RETURNING", Config.Colors.Warning
	end
	return string.format("%s %ds", name, math.max(0, math.ceil(readyAt - now))), DIM_SWITCH
end

local function findCore(): BasePart?
	local runtime = workspace:FindFirstChild("CrosswireRuntime")
	local core = if runtime then runtime:FindFirstChild("Core") else nil
	if core and core:IsA("BasePart") then
		return core
	end
	return nil
end

local function findDeposit(team: string?): BasePart?
	if team == nil then
		return nil
	end
	local map = workspace:FindFirstChild("FloodlineStation")
	local objective = if map then map:FindFirstChild("Objective") else nil
	local pad = if objective then objective:FindFirstChild("Deposit" .. team) else nil
	if pad and pad:IsA("BasePart") then
		return pad
	end
	return nil
end

local function update()
	local now = State.now()
	local phase = State.get("Phase") or "Waiting"
	local endsAt = State.get("PhaseEndsAt") or 0
	local myTeam = TeamUtil.teamOf(player)

	refs.teal.Text = tostring(State.get("ScoreTeal") or 0)
	refs.amber.Text = tostring(State.get("ScoreAmber") or 0)
	refs.credits.Text = withCommas(credits())
	local keys = not refs.touch
	refs.cartKey.Visible = keys
	refs.podiumKey.Visible = keys
	refs.clock.Text = if phase == "Waiting" then "--:--" else formatClock(endsAt - now)
	refs.clock.TextColor3 = if phase == "SuddenDeath" then Config.Colors.Warning else WHITE
	local deathmatch = isDeathmatch()
	local arenaName = State.get("ArenaName") or ""
	if phase == "Active" then
		refs.phase.Text = if deathmatch then string.format("%s · FIRST TO %d KILLS", arenaName, target()) else string.format("%s · FIRST TO %d", arenaName, target())
	elseif phase == "PreMatch" and arenaName ~= "" then
		refs.phase.Text = arenaName .. (if deathmatch then " · TEAM DEATHMATCH" else " · CORE")
	else
		refs.phase.Text = PHASE_LABEL[phase] or ""
	end
	refs.bridgeChip.Parent.Visible = not deathmatch

	local status = ""
	if phase == "Waiting" then
		status = string.format("WAITING FOR PLAYERS  %d / %d", State.get("PlayerCount") or 0, State.get("MinPlayers") or Config.Match.MinPlayers)
	elseif phase == "PreMatch" then
		status = string.format("MATCH STARTS IN %d", math.max(0, math.ceil(endsAt - now)))
	elseif phase == "SuddenDeath" then
		status = if deathmatch then "SUDDEN DEATH: NEXT KILL WINS" else "SUDDEN DEATH: NEXT SCORE WINS"
	elseif phase == "PostMatch" then
		-- The session flow ends PostMatch at once (the results screen follows); the old loop counted down.
		status = if endsAt > now then string.format("NEXT MATCH IN %d", math.ceil(endsAt - now)) else "MATCH OVER"
	end
	refs.status.Text = status

	local banner: TextLabel = refs.banner
	if phase == "PostMatch" then
		local winner = State.get("Winner")
		banner.Visible = true
		if winner == "Teal" or winner == "Amber" then
			banner.Text = TeamUtil.symbol(winner) .. " " .. teamLabel(winner) .. " WINS"
			banner.TextColor3 = TeamUtil.color(winner)
		else
			banner.Text = "DRAW"
			banner.TextColor3 = WHITE
		end
	else
		banner.Visible = false
	end

	local bridgeText, bridgeColor = chip("BRIDGE", State.get("BridgePhase"), State.get("BridgeReadyAt") or 0, State.get("BridgePhaseEndsAt") or 0, now)
	refs.bridgeChip.Text = bridgeText
	refs.bridgeChip.TextColor3 = bridgeColor
	local shutterText, shutterColor = chip("SHUTTER", State.get("ShutterPhase"), State.get("ShutterReadyAt") or 0, State.get("ShutterPhaseEndsAt") or 0, now)
	refs.shutterChip.Text = shutterText
	refs.shutterChip.TextColor3 = shutterColor

	-- Flashing warning banner
	local warning: TextLabel = refs.warning
	local warnText = ""
	if State.get("BridgePhase") == "Warning" then
		warnText = "⚠ BRIDGE RETRACTING"
	elseif State.get("ShutterPhase") == "Warning" then
		warnText = "⚠ SHUTTER SWAP: " .. sideName(State.get("ShutterWarnSide")) .. " OPENING CLOSING"
	end
	warning.Visible = warnText ~= "" and not deathmatch
	warning.Text = warnText
	warning.TextTransparency = if math.floor(os.clock() * 8) % 2 == 0 then 0 else 0.45

	-- Core status + markers
	local coreState = State.get("CoreState") or "Home"
	local coreTeam = State.get("CoreTeam")
	local carrierId = State.get("CoreCarrier") or 0
	local core: TextLabel = refs.core
	local carryingSelf = coreState == "Carried" and carrierId == player.UserId
	if coreState == "Carried" then
		if carryingSelf then
			core.Text = "◈ YOU HAVE THE CORE → " .. TeamUtil.symbol(myTeam) .. " DEPOSIT"
			core.TextColor3 = TeamUtil.color(myTeam)
		elseif coreTeam == myTeam then
			core.Text = "◈ " .. TeamUtil.symbol(coreTeam) .. " YOUR TEAM HAS THE CORE: ESCORT"
			core.TextColor3 = TeamUtil.color(coreTeam)
		else
			core.Text = "◈ " .. TeamUtil.symbol(coreTeam) .. " ENEMY HAS THE CORE: STOP THEM"
			core.TextColor3 = TeamUtil.color(coreTeam)
		end
	elseif coreState == "Dropped" then
		core.Text = string.format("◈ CORE DROPPED · RETURNS IN %d", math.max(0, math.ceil((State.get("CoreReturnAt") or now) - now)))
		core.TextColor3 = Config.Colors.Core
	else
		core.Text = if phase == "Active" or phase == "SuddenDeath" then "◈ CORE AT MID" else ""
		core.TextColor3 = Config.Colors.Core
	end

	if deathmatch then
		core.Text = ""
	end
	local corePart = findCore()
	coreMarker.Adornee = corePart
	local onArena = deployed()
	coreMarker.Enabled = onArena and corePart ~= nil and not carryingSelf and phase ~= "Waiting" and not deathmatch
	if corePart then
		local camera = workspace.CurrentCamera
		local distance = if camera then (camera.CFrame.Position - corePart.Position).Magnitude else 0
		refs.coreMarkerDistance.Text = string.format("%dm", math.floor(distance + 0.5))
		local markerColor = if coreState == "Carried" then TeamUtil.color(coreTeam) else Config.Colors.Core
		refs.coreMarkerTitle.TextColor3 = markerColor
		refs.coreMarkerTitle.Text = if coreState == "Dropped" then "◈ CORE (DROPPED)" else "◈ CORE"
	end
	local pad = findDeposit(myTeam)
	depositMarker.Adornee = pad
	depositMarker.Enabled = onArena and carryingSelf and pad ~= nil and not deathmatch
	refs.depositMarkerTitle.Text = TeamUtil.symbol(myTeam) .. " DEPOSIT"
	refs.depositMarkerTitle.TextColor3 = TeamUtil.color(myTeam)

	-- Health
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	local hp = if humanoid then math.max(0, humanoid.Health) else 0
	local maxHp = if humanoid and humanoid.MaxHealth > 0 then humanoid.MaxHealth else Config.Blaster.MaxHealth
	refs.health.Text = tostring(math.ceil(hp))
	refs.healthFill.Size = UDim2.fromScale(hp / maxHp, 1)
	refs.healthFill.BackgroundColor3 = if hp <= 25 then Color3.fromRGB(255, 80, 80) else Color3.fromRGB(120, 255, 170)

	-- Ammo
	local source = ammoSource
	if source then
		local count, magazine, reload = source()
		if magazine <= 0 then
			-- Melee: no magazine to show.
			refs.ammo.Text = "—"
			refs.ammo.TextColor3 = WHITE
			refs.ammoMax.Text = ""
			refs.reloadFill.Size = UDim2.fromScale(0, 1)
		else
			refs.ammo.Text = tostring(count)
			refs.ammo.TextColor3 = if count <= math.floor(magazine / 4) then Config.Colors.Warning else WHITE
			refs.ammoMax.Text = "/ " .. magazine
			refs.reloadFill.Size = UDim2.fromScale(if reload then reload else count / magazine, 1)
			refs.reloadFill.BackgroundColor3 = if reload then WHITE else Config.Colors.Switch
		end
	end
	local weapon = weaponSource
	if weapon then
		refs.weaponName.Text = string.upper(weapon())
	end
end

function HudController.init()
	build()
end

function HudController.start()
	-- Top layout follows the screen size and the free part of the Roblox top bar.
	local function watchCamera()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(layoutTop)
		end
		layoutTop()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchCamera)
	watchCamera()
	pcall(function()
		GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(layoutTop)
	end)
	-- Rotation or a safe-area change moves the notch side.
	local safe: Frame = refs.safeArea
	safe:GetPropertyChangedSignal("AbsoluteSize"):Connect(layoutTop)
	safe:GetPropertyChangedSignal("AbsolutePosition"):Connect(layoutTop)
	-- Key B opens the Armory in a match (desktop); typing in chat or a text box never does.
	UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		if processed or input.KeyCode ~= Enum.KeyCode.B or input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end
		if UserInputService:GetFocusedTextBox() ~= nil or not deployed() then
			return
		end
		openArmory()
	end)
	-- Leaving the match view (or a menu opening) must not leave the scoreboard peeking.
	player:GetAttributeChangedSignal("FlowState"):Connect(function()
		refs.releasePodium()
	end)
	GuiService.MenuOpened:Connect(function()
		refs.releasePodium()
	end)
	Net.event("HitConfirm").OnClientEvent:Connect(function(kind: any)
		if typeof(kind) == "string" then
			HudController.hitmarker(kind)
		end
	end)
	Net.event("Damaged").OnClientEvent:Connect(onDamaged)
	Net.event("KillFeed").OnClientEvent:Connect(onKillFeed)
	Net.event("Announce").OnClientEvent:Connect(onAnnounce)
	local accumulator = 0
	RunService.RenderStepped:Connect(function(dt: number)
		accumulator += dt
		if accumulator >= 1 / 20 then
			accumulator = 0
			update()
		end
	end)
end

return HudController
