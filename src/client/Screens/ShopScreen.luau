--!strict
-- BLACKLINE ARMORY / SHOP (client screen; docs/blackline/EQUIPMENT_SPEC.md section 5). The look
-- follows the "Direction FORGE" shop mockup (near-black graphite panels, thin orange outlines,
-- orange "/" accents, rounded corners) with the "Arcade Armory" structure.
-- Credits only: every price is Credits, nothing is ever sold for Robux, no developer products.
-- (The separate Design Shop, Screens/DesignShopScreen, offers real Roblox catalog items through
-- Roblox's own purchase window; it sells no game items.)
--
-- One Kit.modal with an orange outline, laid out in base pixels (PANEL) and scaled to the screen
-- (Kit.scale fill: 90% of a desktop screen's width, 98% of a phone's, always fitted; phones get a
-- shorter 720 x 396 panel with taller touch controls, picked on the first build; landscape only):
--   * header: a round "<" back button (closes), "SHOP /", and on the right the wallet (CR coin +
--     balance) and a square cart button (item count badge, a "C" key badge on keyboards) that opens
--     and closes the cart panel; key C does the same while the Armory is open. No TAB button: the scoreboard is a hold-to-peek layer drawn under
--     this modal, so a button for it here would show nothing;
--   * a slim, quiet tab row: PRIMARY / SECONDARY / MELEE / GADGETS / COSMETICS / DAILY (a dot when
--     the daily claim is ready), with SEASON and MY ITEMS at its right end;
--   * the stage (a dark warehouse backdrop) under three columns:
--       left: a narrow column of landscape item tiles (icon only; orange outline when selected; a
--         lock, owned tick, equipped dot or in-cart mark), with up / down chevrons when it scrolls;
--       centre: the large preview of the REAL model (Armory/Preview.luau, opened with
--         hideModeToggle: drag to rotate, ROTATE / ZOOM / RESET, gadget demos and usage steps).
--         Weapons, melee and gadgets show on the player's own avatar by default;
--       right: the detail card: "NAME /", slot and rarity, a one-line description behind an orange
--         bar, quiet stat bars (weapons, melee) or usage steps (gadgets), the segmented
--         ON MY AVATAR | MODEL ONLY toggle, the price box (CR coin + price, a small +CART / -CART
--         button) and the wide orange main button: PURCHASE (adds the item to the cart when needed
--         and checks the cart out), EQUIP, EQUIPPED, CART FULL, the reward line for earned items;
--         a wishlist star in the card's corner for items not owned;
--   * the bottom cart bar: "CART (NAME)" or "CART (n ITEMS)", a strip of cart chips (thumbnail,
--     name, CR price, an x to remove), the total with the balance after purchase (or the purchase
--     message; shown only for 2+ items or a message) and CHECKOUT. "Cart empty" when there is nothing in it;
--   * the cart panel (header cart button): every cart line with a remove button, the total, the
--     balance after purchase, the message and CHECKOUT, over the detail card;
--   * the DAILY tab (Armory/DailyPanel.luau): seven day cards and CLAIM, in place of the columns.
--
-- The server owns every result. This screen only sends
--   ShopBuy({ ids })   the cart, all or nothing (ShopSystem)
--   ShopEquip(id)      put an owned item in its slot (ShopSystem -> LoadoutSystem)
--   ShopWishlist(id, starred)
--   DailyClaim()       (DailyPanel)
-- and reads the answers from the Player attributes DataService mirrors: Credits, Owned (comma list,
-- free items included), Equipped_<slot> / Loadout_<slot>, Tracer, Charm, Wishlist, DailyDay /
-- DailyReadyAt / DailyResetAt. A purchase is done when every bought id shows up in Owned; a
-- ShopError FlowNotice ends the wait with the server's text; with no answer in PURCHASE_TIMEOUT
-- seconds the cart says so. Buying works in any flow state. Equipping during live play applies from
-- the next spawn (the button says so); in HQ or the briefing it applies at once.
--
-- Opening or closing clears held fire and aim (InputController.clear()) and frees / restores the
-- mouse. The Armory closes itself when the player's FlowState changes, the session or match phase
-- changes during a session, the character dies, or the drone takes over. Closing destroys the
-- preview's models.
--
-- API (HQScreen, FlowController, LoadoutController, the HUD and the results screen use these)
--   ShopScreen.open(tab?, opts?)  tab: "Armory" | "Shop" (the last item tab), "Weapons" | "Primary",
--                                 "Secondary", "Melee", "Gadgets", "Cosmetics" | "Tracers", "Daily"
--                                 (case and spaces ignored). opts.item opens on that item (and its
--                                 tab); opts.onClosed(reason) runs once, the next time the Armory
--                                 closes: "user" (the player closed it) or "external" (code,
--                                 Kit.closeAll, a flow change).
--   ShopScreen.close()            closes it (reason "external").
--   ShopScreen.show() / hide() / isOpen()   the FLOW_SPEC screen trio.
--   ShopScreen.Opened, ShopScreen.Closed(reason)   Signals.
--   ShopScreen.isOwned(id), ShopScreen.dailyReady()   for badges elsewhere.
-- Nothing here yields; the UI is built on the first open.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local State = require(Shared.State)
local Progression = require(Shared.Progression)
local SignalModule = require(Shared.Util.Signal)
local Kit = require(script.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Armory.Common)
local ItemStats = require(script.Parent.Parent.UI.ItemStats)
local RankBadge = require(script.Parent.Parent.UI.RankBadge)
local Wildlife = require(Shared.PortWildlife)
local ProgressPanel = require(script.Parent.Armory.ProgressPanel)
local Preview = require(script.Parent.Armory.Preview)
local DailyPanel = require(script.Parent.Armory.DailyPanel)

type Button = Kit.Button
type Modal = Kit.Modal
type ShopItem = Progression.ShopItem

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left
local RIGHT = Enum.TextXAlignment.Right
local CENTER = Enum.TextXAlignment.Center

local ShopScreen = {}

ShopScreen.Opened = SignalModule.new()
ShopScreen.Closed = SignalModule.new() -- (reason: "user" | "external")

-- Layout, base pixels before Kit's scale ---------------------------------------------------------

local FILL: Kit.ScaleFill = { width = 0.9, compactWidth = 0.98 }
local HEADER_Y = 26 -- header row centre (panel coordinates)
local INSET = 6 -- columns sit this far inside the stage
local RAIL_W = 96
local TILE_W = 88 -- landscape item tiles, like the mockup's gun pictures
local TILE_H = 52
local TILE_ICON = 64 -- square icon box, centred; the tile clips its transparent margins
local TILE_GAP = 6
local DETAIL_W = 214
local CARD_PAD = 10
local BUY_H = 44 -- the main button (Kit.button never renders under Kit.Layout.MinTouch)
local PRICE_H = 32
local CLOAK_H = 44 -- the Ghost Module upgrade panel, in the price box's place
-- Detail card, top-aligned: the toggle sits right under the description; what follows it (power
-- line, stats or steps, price box, main button) is stacked in refreshDetail and the card's height
-- follows what is shown.
local NAME_Y = 6
local NAME_H = 34
local SLOT_Y = 40
local DESC_Y = 54
local DESC_H = 24
local TOGGLE_Y = 82
local STATS_H = 40
local STEPS_H = 54
local CART_LABEL_W = 100
local CHIP_W = 188
local CHIP_H = 38
local SUMMARY_W = 132
local CHECKOUT_W = 118
local CHECKOUT_H = 44 -- Kit.button's real minimum height
local OVERLAY_BOTTOM = 132 -- summary, balance after, message and CHECKOUT under the cart panel list
local RADIUS = 8

-- Two sizes, picked when the Armory is first built (applyLayout): the desktop panel, and a shorter,
-- narrower one for phones (touch, or a screen whose short side is under Kit.Layout.CompactShortSide)
-- so a landscape phone keeps a scale near 0.9 and the touch targets stay usable.
local COMPACT = false
local PANEL = Vector2.new(760, 450)
local BODY_W, BODY_H = 0, 0 -- Kit.modal's body: 14 px each side, 52 px header, 12 px foot
local TAB_H, CONTENT_Y, CONTENT_H = 0, 0, 0
local CART_H, CART_Y, STRIP_H = 0, 0, 0
local CHEVRON_H, RAIL_H = 0, 0
local DETAIL_X, DETAIL_H = 0, 0
local PREVIEW_X, PREVIEW_W = 0, 0
local TOGGLE_H = 0
local OVERLAY_Y, OVERLAY_H = 0, 0

local function applyLayout(compact: boolean)
	COMPACT = compact
	PANEL = if compact then Vector2.new(720, 396) else Vector2.new(760, 450)
	BODY_W = PANEL.X - 28
	BODY_H = PANEL.Y - 64
	TAB_H = if compact then 30 else 32
	CONTENT_Y = TAB_H + (if compact then 4 else 6)
	CART_H = if compact then 52 else 56
	CART_Y = BODY_H - CART_H
	STRIP_H = CART_H - 4
	-- Phones drop the bottom cart bar (the header cart button and the cart panel still check out):
	-- its height goes to the columns, so the detail card has room for a gun's stat bars.
	CONTENT_H = if compact then BODY_H - 2 - CONTENT_Y else CART_Y - 8 - CONTENT_Y
	CHEVRON_H = if compact then 32 else 24
	RAIL_H = CONTENT_H - INSET * 2
	DETAIL_X = BODY_W - INSET - DETAIL_W
	DETAIL_H = CONTENT_H - INSET * 2 -- the most the card may grow to
	PREVIEW_X = INSET + RAIL_W + INSET
	PREVIEW_W = DETAIL_X - INSET - PREVIEW_X
	TOGGLE_H = if compact then 38 else 30
	OVERLAY_Y = CONTENT_Y + INSET
	OVERLAY_H = BODY_H - OVERLAY_Y
end
applyLayout(false)
-- Above Kit's default modal order (30), so it can sit over a briefing, and one above the loadout
-- picker (34): opened from the HUD while the picker is up, the Armory must draw on top of it.
local DISPLAY_ORDER = 35
local SCROLLBAR = 4

-- Look (presentation only).
local ACCENT_HEX = "#6BDAFF"
local ACCENT = Color3.fromHex(ACCENT_HEX)
local ACTION = Color3.fromRGB(20, 98, 194)
local INK = Color3.fromRGB(8, 18, 36) -- card fill
local TILE_BG = Color3.fromRGB(20, 38, 62)
local TILE_SELECTED = Color3.fromRGB(19, 72, 124)
local LINE_FAINT = 0.86 -- UIStroke transparency of quiet outlines

-- Client-side waits. Not gameplay tuning: the server decides every result.
local PURCHASE_TIMEOUT = 8
local EQUIP_PENDING_SECONDS = 2.5
local DONE_SECONDS = 3
local TICK_SECONDS = 0.25
local MOUSE_STEP = "BlacklineArmoryMouse"

type TabSpec = { id: string, label: string, width: number }
local TABS: { TabSpec } = {
	{ id = "Primary", label = "PRIMARY", width = 70 },
	{ id = "Secondary", label = "SECONDARY", width = 86 },
	{ id = "Melee", label = "MELEE", width = 56 },
	{ id = "Gadgets", label = "GADGETS", width = 70 },
	{ id = "Cosmetics", label = "COSMETICS", width = 86 },
	{ id = "Daily", label = "DAILY", width = 60 },
}
-- "" = the Armory itself: the last item tab.
local TAB_ALIASES: { [string]: string } = {
	armory = "",
	shop = "",
	store = "",
	all = "",
	featured = "",
	home = "",
	weapons = "Primary",
	weapon = "Primary",
	guns = "Primary",
	primary = "Primary",
	secondary = "Secondary",
	pistols = "Secondary",
	sidearms = "Secondary",
	melee = "Melee",
	knives = "Melee",
	gadgets = "Gadgets",
	gadget = "Gadgets",
	gear = "Gadgets",
	cosmetics = "Cosmetics",
	cosmetic = "Cosmetics",
	tracers = "Cosmetics",
	tracer = "Cosmetics",
	charms = "Cosmetics",
	daily = "Daily",
	dailysupplies = "Daily",
	supplies = "Daily",
}
local SLOT_TAB: { [string]: string } = {
	Primary = "Primary",
	Secondary = "Secondary",
	Melee = "Melee",
	Gadget = "Gadgets",
	Tracer = "Cosmetics",
	Charm = "Cosmetics",
	Banner = "Cosmetics",
	Skin = "Cosmetics",
}

-- State -------------------------------------------------------------------------------------------

type Status = "Equipped" | "Equipping" | "Owned" | "InCart" | "Locked" | "Reward"
type Purchase = { ids: { string }, total: number, state: string, message: string } -- pending | error | done
type StatRow = { label: TextLabel, track: Frame, fill: Frame }
type Tile = {
	id: string,
	root: TextButton,
	stroke: UIStroke,
	lock: Frame,
	check: Frame,
	dot: Frame,
	cartMark: GuiObject,
}
type TabRef = { button: TextButton, underline: Frame }

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local tabRefs: { [string]: TabRef } = {}
local tiles: { Tile } = {}
local cart: { string } = {}
local cartSignature = "\0" -- forces the first cart build
local currentTab = "Primary"
local filterText = ""
local lastItemTab = "Primary"
local selectedByTab: { [string]: string } = {}
local selectedId: string? = nil
local purchase: Purchase? = nil
local equipPending: { [string]: number } = {}
local closeReason: string? = nil
local closeCallbacks: { (string) -> () } = {}
local tickConn: RBXScriptConnection? = nil
local mouseBound = false
local cartOpen = false
local wantMode: Preview.Mode = "Equipped" -- the player's preview choice ("On My Avatar" first)
local preview: Preview.View? = nil
local daily: DailyPanel.Panel? = nil
local watchers: { RBXScriptConnection } = {}
local watcherCleanups: { () -> () } = {}
local openedAt = 0 -- os.clock() of the last open (the B press that opened it is not a cart toggle)

-- Helpers -----------------------------------------------------------------------------------------

local function normalizeTab(tab: string?): string?
	if typeof(tab) ~= "string" then
		return nil
	end
	return TAB_ALIASES[string.lower((string.gsub(tab, "[^%w]", "")))]
end

local RICH_ESCAPES: { [string]: string } = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&apos;" }
local function escapeRich(text: string): string
	return (string.gsub(text, "[&<>\"']", RICH_ESCAPES))
end

-- Slash carries the shop accent (RichText).
local function slashTitle(text: string): string
	return escapeRich(text) .. ' <font color="' .. ACCENT_HEX .. '">/</font>'
end

local function corner(parent: Instance, radius: number?)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, radius or RADIUS) }, parent)
end

-- Border mode, so a stroke on a TextButton outlines the box and not the text.
local function stroke(parent: Instance, color: Color3, thickness: number?, transparency: number?): UIStroke
	return Kit.new("UIStroke", {
		Color = color,
		Thickness = thickness or 1,
		Transparency = transparency or 0,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
end

-- A rounded flat box.
local function box(parent: Instance, name: string, size: UDim2, position: UDim2, anchor: Vector2?, color: Color3, transparency: number?, zIndex: number?, radius: number?): Frame
	local frame: Frame = Kit.new("Frame", {
		Name = name,
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundColor3 = color,
		BackgroundTransparency = transparency or 0,
		BorderSizePixel = 0,
		ZIndex = zIndex or 1,
	}, parent)
	corner(frame, radius)
	return frame
end

-- A rounded flat button (no label; add content to it).
local function flatButton(parent: Instance, name: string, size: UDim2, position: UDim2, anchor: Vector2?, color: Color3, zIndex: number?): TextButton
	local button: TextButton = Kit.new("TextButton", {
		Name = name,
		Text = "",
		AutoButtonColor = false,
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = zIndex or 1,
	}, parent)
	corner(button)
	return button
end

-- A chevron from two bars (no font glyph needed). Returns the bars so they can be dimmed.
local function chevron(parent: Instance, up: boolean): { Frame }
	local bars: { Frame } = {}
	for index, side in { -1, 1 } do
		local bar: Frame = Kit.new("Frame", {
			Name = "Bar" .. index,
			Size = UDim2.fromOffset(9, 2),
			Position = UDim2.new(0.5, side * 3, 0.5, 0),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Rotation = (if up then side else -side) * 40,
			BackgroundColor3 = COLORS.Text,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, parent)
		table.insert(bars, bar)
	end
	return bars
end

-- InputController, required lazily (Controllers may require this screen).
local function clearInput()
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild("InputController") else nil
	if module and module:IsA("ModuleScript") then
		local ok, input = pcall(require, module)
		if ok and typeof(input) == "table" and typeof((input :: any).clear) == "function" then
			(input :: any).clear()
		end
	end
end

-- True while the recon drone has the controls (the Armory closes then and never opens over it).
local function droneActive(): boolean
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild("InputController") else nil
	if module and module:IsA("ModuleScript") then
		local ok, input = pcall(require, module)
		if ok and typeof(input) == "table" and typeof((input :: any).mode) == "function" then
			local okMode, mode = pcall((input :: any).mode)
			return okMode and mode ~= nil and mode ~= "Foot"
		end
	end
	return false
end

local function inputModeSignal(): any
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild("InputController") else nil
	if module and module:IsA("ModuleScript") then
		local ok, input = pcall(require, module)
		if ok and typeof(input) == "table" then
			return (input :: any).ModeChanged
		end
	end
	return nil
end

local function inCart(id: string): boolean
	return table.find(cart, id) ~= nil
end

local function isEquipPending(id: string): boolean
	local at = equipPending[id]
	return at ~= nil and os.clock() - at < EQUIP_PENDING_SECONDS
end

local function isBusy(): boolean
	local p = purchase
	return p ~= nil and p.state == "pending"
end

local function liveCombat(): boolean
	local flow = player:GetAttribute("FlowState")
	return (flow == nil or flow == "InMatch") and State.isCombatLive()
end

-- Items the preview can put in the player's hands.
local function holdable(item: ShopItem?): boolean
	return Preview.canEquip(item)
end

local function statusOf(item: ShopItem): Status
	if Common.owns(item.id) then
		if Common.isEquipped(item) then
			return "Equipped"
		end
		if isEquipPending(item.id) then
			return "Equipping"
		end
		return "Owned"
	end
	if inCart(item.id) then
		return "InCart"
	end
	if not item.forSale then
		return "Reward"
	end
	return "Locked"
end

local function cartTotal(): number
	local total = 0
	for _, id in cart do
		local item = Progression.shopItem(id)
		if item then
			total += item.price
		end
	end
	return total
end

local function isOpen(): boolean
	local m = modal
	return m ~= nil and m:isOpen()
end

-- The tab's default pick: what the player has equipped there, else the first item.
local function defaultSelection(tab: string): string?
	local items = Progression.itemsForTab(tab)
	for _, item in items do
		if (item.kind == "Weapon" or item.kind == "Melee" or item.kind == "Tracer") and Common.isEquipped(item) then
			return item.id
		end
	end
	return if items[1] then items[1].id else nil
end

-- Refresh is defined once every piece exists; actions reach it through this slot.
local refresh: () -> () = function() end

-- Actions ---------------------------------------------------------------------------------------

-- Shows the item in the preview, on the avatar when the player picked "On My Avatar" and the item
-- can be held (Preview itself falls back to the model alone for everything else).
local function showInPreview(id: string?)
	local view = preview
	if view == nil or not isOpen() then
		return
	end
	local item = if id then Progression.shopItem(id) else nil
	if holdable(item) and view:getMode() ~= wantMode then
		view:setMode(wantMode)
	end
	view:show(id)
end

local function selectItem(id: string?)
	selectedId = id
	if id and filterText == "" then
		selectedByTab[currentTab] = id
	end
	showInPreview(id)
	refresh()
end

local function setPreviewMode(mode: Preview.Mode)
	local item = if selectedId then Progression.shopItem(selectedId) else nil
	if mode == "Equipped" and not holdable(item) then
		return
	end
	wantMode = mode
	local view = preview
	if view then
		view:setMode(mode)
	end
	refresh()
end

-- One receipt at a time, anchored outside the inspection focal point.
local receiptVersion = 0
local function cartReceipt(action: string)
	receiptVersion += 1
	local version = receiptVersion
	local label: TextLabel = refs.cartReceipt
	label.Text = string.format("%s   /   CART %d of %d", action, #cart, Progression.MaxCartItems)
	label.TextColor3 = if action == "ADDED" then COLORS.Good else COLORS.Text
	label.Visible = true
	task.delay(1.65, function()
		if version == receiptVersion then
			label.Visible = false
		end
	end)
end

local function addToCart(id: string)
	if isBusy() or inCart(id) or Common.owns(id) or not Progression.isForSale(id) then
		return
	end
	if #cart >= Progression.MaxCartItems then
		Kit.toast("YOUR CART IS FULL", { tone = "bad" })
		return
	end
	table.insert(cart, id)
	cartReceipt("ADDED")
	local p = purchase
	if p and p.state ~= "pending" then
		purchase = nil
	end
	refresh()
end

local function removeFromCart(id: string)
	if isBusy() then
		return
	end
	local index = table.find(cart, id)
	if index then
		table.remove(cart, index)
		cartReceipt("REMOVED")
		local p = purchase
		if p and p.state == "error" then
			purchase = nil
		end
		refresh()
	end
end

local function toggleCartItem()
	local id = selectedId
	if id == nil then
		return
	end
	if inCart(id) then
		removeFromCart(id)
	else
		addToCart(id)
	end
end

local function equip(item: ShopItem)
	if not Common.owns(item.id) or Common.isEquipped(item) or isEquipPending(item.id) then
		return
	end
	equipPending[item.id] = os.clock()
	Net.event("ShopEquip"):FireServer(item.id)
	refresh()
	task.delay(EQUIP_PENDING_SECONDS + 0.05, refresh) -- falls back to the server's word
end

-- Wishlist (ShopSystem: ShopWishlist). The server mirrors the starred ids to "Wishlist".
local function wishlisted(id: string): boolean
	local raw = player:GetAttribute("Wishlist")
	return typeof(raw) == "string" and table.find(string.split(raw, ","), id) ~= nil
end

local function toggleWishlist()
	local id = selectedId
	if id == nil or Common.owns(id) then
		return
	end
	Net.event("ShopWishlist"):FireServer(id, not wishlisted(id))
end

-- On a phone the cart bar (which shows purchase messages) is hidden: unless the cart panel is open,
-- a purchase message goes out as a toast so a failed or finished PURCHASE never looks like nothing.
local function compactNotice(message: string, tone: string)
	if COMPACT and not cartOpen and message ~= "" then
		Kit.toast(message, { tone = tone })
	end
end

-- Done once every id shows in Owned. Also after the client-side timeout ("error"): a slow answer
-- that lands later still completes instead of inviting a second buy.
local function checkPurchaseDone()
	local p = purchase
	if p == nil or (p.state ~= "pending" and p.state ~= "error") then
		return
	end
	local owned = Common.readOwned()
	for _, id in p.ids do
		if not owned[id] then
			return
		end
	end
	p.state = "done"
	p.message = "UNLOCKED. TAP EQUIP TO USE IT."
	refresh()
	compactNotice(p.message, "good")
	task.delay(DONE_SECONDS, function()
		if purchase == p then
			purchase = nil
			refresh()
		end
	end)
end

-- CHECKOUT: the whole cart, all or nothing.
local function confirmPurchase()
	if isBusy() then
		return
	end
	local ids: { string } = {}
	for _, id in cart do
		if Progression.isForSale(id) and not Common.owns(id) then
			table.insert(ids, id)
		end
	end
	if #ids == 0 then
		return
	end
	local total = 0
	for _, id in ids do
		local item = Progression.shopItem(id)
		total += if item then item.price else 0
	end
	local balance = Common.credits()
	if balance < total then
		purchase = { ids = ids, total = total, state = "error", message = "NOT ENOUGH CREDITS: " .. Common.cr(total - balance) .. " MORE NEEDED." }
		refresh()
		compactNotice((purchase :: Purchase).message, "bad")
		return
	end
	local p: Purchase = { ids = ids, total = total, state = "pending", message = "" }
	purchase = p
	Net.event("ShopBuy"):FireServer(table.clone(ids))
	refresh()
	task.delay(PURCHASE_TIMEOUT, function()
		if purchase == p and p.state == "pending" then
			p.state = "error"
			p.message = "NO ANSWER YET. CHECK OWNED ITEMS BEFORE TRYING AGAIN."
			refresh()
			compactNotice(p.message, "bad")
		end
	end)
end

-- PURCHASE: one tap buys it. The item joins the cart if it is not there yet, then the cart checks
-- out (anything else already in the cart is bought with it; the button says so).
local function purchaseNow(item: ShopItem)
	if isBusy() then
		return
	end
	local added = false
	if not inCart(item.id) then
		addToCart(item.id)
		if not inCart(item.id) then
			return -- full, owned or no longer for sale (addToCart said so)
		end
		added = true
	end
	confirmPurchase()
	-- The client-side credit check failed at once (a server answer would still be pending): the
	-- player never chose to cart this item, so it leaves again. The error message stays.
	local p = purchase
	if added and p and p.state == "error" then
		local index = table.find(cart, item.id)
		if index then
			table.remove(cart, index)
			refresh()
		end
	end
end

local function primaryAction()
	local id = selectedId
	local item = if id then Progression.shopItem(id) else nil
	if item == nil then
		return
	end
	local status = statusOf(item)
	if status == "Locked" or status == "InCart" then
		purchaseNow(item)
	elseif status == "Owned" then
		equip(item)
	elseif status == "Equipped" and (item.kind == "Skin" or item.kind == "Banner") then
		Net.event("ShopEquip"):FireServer(item.id) -- the server toggles the skin off
	end
end

local function setCartOpen(open: boolean)
	cartOpen = open
	refresh()
end

-- Item tiles ------------------------------------------------------------------------------------

local function buildTile(parent: Instance, item: ShopItem, order: number): Tile
	local root = flatButton(parent, "Item_" .. item.id, UDim2.fromOffset(TILE_W, TILE_H), UDim2.new(), nil, TILE_BG, 2)
	root.LayoutOrder = order
	root.ClipsDescendants = true -- the square icon box is taller than the tile
	local outline = stroke(root, COLORS.Border, 1, LINE_FAINT)
	Common.itemIcon(root, item, if filterText ~= "" then 44 else TILE_ICON,
		UDim2.fromScale(0.5, if filterText ~= "" then 0.38 else 0.5), Vector2.new(0.5, 0.5))
	RankBadge.draw(root, item.rarity, 2, 1, 17)
	if filterText ~= "" then
		Kit.text(root, item.displayName, UDim2.new(1, -19, 0, 13), UDim2.new(0, 3, 1, -15), nil,
			{ name = "ResultName", maxTextSize = 10, alignX = LEFT, truncate = true, zIndex = 4 })
	end
	local lock = Common.lock(root, 10, UDim2.new(1, -4, 1, -4), Vector2.new(1, 1))
	local check = Common.check(root, 11, UDim2.new(1, -4, 1, -4), Vector2.new(1, 1))
	local dot: Frame = Kit.new("Frame", {
		Name = "EquippedDot",
		Size = UDim2.fromOffset(7, 7),
		Position = UDim2.new(1, -5, 0, 5),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, root)
	corner(dot, 4)
	local cartMark = Kit.icon(root, "cart", UDim2.fromOffset(11, 11), UDim2.new(1, -4, 1, -4), Vector2.new(1, 1), {
		name = "CartMark",
		color = Common.AfterColor,
		zIndex = 3,
	})
	root.Activated:Connect(function()
		selectItem(item.id)
	end)
	return { id = item.id, root = root, stroke = outline, lock = lock, check = check, dot = dot, cartMark = cartMark }
end

local function updateChevrons()
	local list: ScrollingFrame? = refs.list
	if list == nil then
		return
	end
	local scrollable = list.Visible and list.AbsoluteCanvasSize.Y > list.AbsoluteWindowSize.Y + 1
	local up: TextButton = refs.chevronUp
	local down: TextButton = refs.chevronDown
	up.Visible = scrollable
	down.Visible = scrollable
	local atTop = list.CanvasPosition.Y <= 1
	for _, bar in refs.chevronUpBars :: { Frame } do
		bar.BackgroundTransparency = if atTop then 0.7 else 0
	end
end

local function scrollRail(direction: number)
	local list: ScrollingFrame = refs.list
	local y = math.max(0, list.CanvasPosition.Y + direction * (TILE_H + TILE_GAP) * 2)
	list.CanvasPosition = Vector2.new(0, y) -- the frame clamps the far end itself
end

-- A player can search from any tab without knowing which slot holds an item.
-- Keep the normal tab selection intact so clearing the query restores it.
local species: { [string]: string } = {
	pet_Aerie = "eagle bird",
	pet_Buoy = "robot dog bot",
	pet_Brineback = "frog turtle",
	pet_Cairn = "wolf",
}

local function matches(item: ShopItem, query: string): boolean
	local fields = string.lower(table.concat({
		item.displayName, item.id, item.role, item.rarity, item.collection or "",
		item.kind, item.slot, item.category, species[item.id] or "",
		if item.collection == "Companions" then "creatures pets" else "",
	}, " "))
	local simplified = fields:gsub("[_%-]", "")
	for word in query:gmatch("%S+") do
		if not fields:find(word, 1, true) and not simplified:find(word, 1, true) then
			return false
		end
	end
	return true
end

local function rebuildList()
	for _, tile in tiles do
		tile.root:Destroy()
	end
	table.clear(tiles)
	local list: ScrollingFrame = refs.list
	if currentTab ~= "Daily" then
		for _, tab in TABS do
			if tab.id == "Daily" or (filterText == "" and tab.id ~= currentTab) then continue end
			for _, item in Progression.itemsForTab(tab.id) do
				if filterText == "" or matches(item, filterText) then
					table.insert(tiles, buildTile(list, item, #tiles + 1))
				end
			end
		end
	end
	-- [TrapPlants] One TRAP PLANTS card at the end of the Gadgets tab (opens the Credits-only trap shop).
	-- Its card is drawn for a wide list; here it becomes one more icon-only tile.
	local oldTrapCard = list:FindFirstChild("TrapPlantsCard")
	if oldTrapCard then
		oldTrapCard:Destroy()
	end
	if (currentTab == "Gadgets" or filterText ~= "") and string.find("trap plants", filterText, 1, true) then
		local controllers = script.Parent.Parent:FindFirstChild("Controllers")
		local module = controllers and controllers:FindFirstChild("TrapPlantController")
		if module and module:IsA("ModuleScript") then
			local ok, trap = pcall(require, module)
			if ok and typeof(trap) == "table" and typeof(trap.shopCard) == "function" then
				local made, card = pcall(trap.shopCard, list, 1000)
				if made and typeof(card) == "Instance" and card:IsA("GuiObject") then
					card.Size = UDim2.fromOffset(TILE_W, TILE_H)
					for _, child in card:GetChildren() do
						if child:IsA("TextLabel") then
							child.Visible = false
						elseif child.Name == "Well" and child:IsA("GuiObject") then
							child.Position = UDim2.fromScale(0.5, 0.5)
							child.AnchorPoint = Vector2.new(0.5, 0.5)
						end
					end
				end
			end
		end
	end
	list.CanvasPosition = Vector2.zero
	local emptyLabel: TextLabel = refs.listEmpty
	emptyLabel.Text = if filterText == "" then "NOTHING HERE YET" else "NO MATCHES"
	emptyLabel.Visible = currentTab ~= "Daily" and #tiles == 0 and not list:FindFirstChild("TrapPlantsCard")
	local count = #tiles + (if list:FindFirstChild("TrapPlantsCard") then 1 else 0)
	refs.title.Text = slashTitle(if filterText == "" then "SHOP" elseif count == 1 then "1 RESULT" else count .. " RESULTS")
	task.defer(updateChevrons) -- after the canvas has grown
end

local function showView()
	local isDaily = currentTab == "Daily"
	refs.rail.Visible = not isDaily
	refs.detail.Visible = not isDaily
	local view = preview
	if view then
		view.root.Visible = not isDaily
	end
	local panel = daily
	if panel then
		panel.root.Visible = isDaily
	end
end

local function setTab(tab: string)
	currentTab = tab
	filterText = ""
	refs.search.Text = ""
	refs.search.Visible = tab ~= "Daily"
	refs.clearFilter.Visible = false
	if tab ~= "Daily" then
		lastItemTab = tab
	end
	rebuildList()
	showView()
	if tab == "Daily" then
		local view = preview
		if view then
			view:clear()
		end
		selectedId = nil
		local panel = daily
		if panel then
			panel:refresh()
		end
		refresh()
		return
	end
	local remembered = selectedByTab[tab]
	if remembered == nil or not Progression.isAvailable(remembered) then
		remembered = defaultSelection(tab)
	end
	selectItem(remembered)
end

-- Build -----------------------------------------------------------------------------------------

local function buildHeader(m: Modal)
	local panel = m.panel
	-- Back the chamfer with an opaque panel so the lobby never shows through the shop.
	panel.BackgroundTransparency = 0
	panel.BackgroundColor3 = INK
	Kit.setOutline(panel, Color3.fromRGB(51, 112, 164))
	local slash = panel:FindFirstChild("Slash")
	if slash and slash:IsA("GuiObject") then
		slash.Visible = false -- the title carries its own "/"
	end
	local title = m.titleLabel
	title.RichText = true
	title.Text = slashTitle("SHOP")
	title.TextSize = 24
	title.Position = UDim2.fromOffset(62, HEADER_Y)
	title.Size = UDim2.fromOffset(220, 30)

	-- "<" back: closes the Armory (a player's close).
	local back = flatButton(panel, "Back", UDim2.fromOffset(40, 40), UDim2.new(0, 12, 0, HEADER_Y), Vector2.new(0, 0.5), INK, 3)
	stroke(back, COLORS.Border, 1, 0.7)
	Kit.text(back, "<", UDim2.fromScale(1, 1), UDim2.fromOffset(0, -1), nil, {
		name = "Glyph",
		font = FONTS.Heavy,
		textSize = 20,
		zIndex = 4,
	})
	refs.back = back -- wired in build(): closeWith("user")

	-- Cart button: count badge, "C" key badge on keyboards; opens / closes the cart panel.
	local cartButton = flatButton(panel, "CartButton", UDim2.fromOffset(42, 42), UDim2.new(1, -14, 0, HEADER_Y), Vector2.new(1, 0.5), INK, 3)
	refs.cartButtonStroke = stroke(cartButton, ACCENT, 1.5, 0)
	Kit.icon(cartButton, "cart", UDim2.fromOffset(22, 22), UDim2.new(0.5, 0, 0.5, -3), Vector2.new(0.5, 0.5), { name = "Icon", zIndex = 4 })
	local key = Kit.text(cartButton, "C", UDim2.fromOffset(12, 10), UDim2.new(0.5, 0, 1, -2), Vector2.new(0.5, 1), {
		name = "Key",
		font = FONTS.Heavy,
		textSize = 10,
		zIndex = 4,
	})
	refs.cartKey = key
	local badge: Frame = Kit.new("Frame", {
		Name = "Count",
		Size = UDim2.fromOffset(18, 18),
		Position = UDim2.new(1, 5, 0, -5),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
	}, cartButton)
	corner(badge, 9)
	refs.cartBadge = badge
	refs.cartBadgeLabel = Kit.text(badge, "0", UDim2.fromScale(1, 1), UDim2.new(), nil, {
		name = "Value",
		font = FONTS.Heavy,
		color = INK,
		textSize = 10,
		zIndex = 6,
	})
	cartButton.Activated:Connect(function()
		setCartOpen(not cartOpen)
	end)
	refs.cartButton = cartButton

	-- Wallet: CR coin + balance.
	local wallet = box(panel, "Wallet", UDim2.fromOffset(132, 34), UDim2.new(1, -66, 0, HEADER_Y), Vector2.new(1, 0.5), INK, 0, 3)
	stroke(wallet, COLORS.Border, 1, 0.7)
	Common.creditChip(wallet, 20, UDim2.new(0, 8, 0.5, 0), Vector2.new(0, 0.5))
	refs.wallet = Kit.text(wallet, "0", UDim2.new(1, -40, 0, 22), UDim2.new(1, -10, 0.5, 0), Vector2.new(1, 0.5), {
		name = "Balance",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = RIGHT,
		zIndex = 4,
	})

	refs.title = title
	refs.walletBox = wallet

	-- A faint rule under the header.
	Kit.new("Frame", {
		Name = "HeaderRule",
		Size = UDim2.new(1, -24, 0, 1),
		Position = UDim2.fromOffset(12, 50),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.85,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, panel)
end

-- Roblox draws its own buttons (menu, chat, ...) over the top-left (and sometimes top-right) of the
-- screen, above every game GUI. The panel is centred and nearly full width, so its header row sits
-- under them: on a phone the "<" back button could not be tapped. Slide the header's left items
-- (back, title) right of Roblox's left buttons and its right items (cart, wallet) left of any on the
-- right, whenever the header row reaches into the top bar.
local HEADER_LEFT, TITLE_X, CART_RIGHT, WALLET_RIGHT = 12, 62, 14, 66
local function fitHeaderToTopbar(panel: Frame)
	local back: GuiObject? = refs.back
	local title: TextLabel? = refs.title
	local cartButton: GuiObject? = refs.cartButton
	local wallet: GuiObject? = refs.walletBox
	if back == nil or title == nil or cartButton == nil or wallet == nil then
		return
	end
	local inset = GuiService.TopbarInset
	local scale = panel.AbsoluteSize.X / math.max(PANEL.X, 1)
	local left, right = 0, 0
	-- The modal's ScreenGui ignores the GUI inset, so panel coordinates and TopbarInset share the
	-- screen's top-left origin.
	if inset.Height > 0 and scale > 0.05 and panel.AbsolutePosition.Y < inset.Max.Y then
		local panelLeft = panel.AbsolutePosition.X
		local panelRight = panelLeft + panel.AbsoluteSize.X
		left = math.max(0, (inset.Min.X + 6 - panelLeft) / scale - HEADER_LEFT)
		if inset.Width > 0 then
			right = math.max(0, (panelRight - (inset.Max.X - 6)) / scale - CART_RIGHT)
		end
	end
	back.Position = UDim2.new(0, HEADER_LEFT + left, 0, HEADER_Y)
	title.Position = UDim2.fromOffset(TITLE_X + left, HEADER_Y)
	cartButton.Position = UDim2.new(1, -(CART_RIGHT + right), 0, HEADER_Y)
	wallet.Position = UDim2.new(1, -(WALLET_RIGHT + right), 0, HEADER_Y)
	-- The title never runs under the wallet.
	local walletLeft = PANEL.X - (WALLET_RIGHT + right) - wallet.Size.X.Offset
	title.Size = UDim2.fromOffset(math.clamp(walletLeft - 8 - (TITLE_X + left), 40, 220), 30)
end

local function quietButton(parent: Instance, name: string, label: string, width: number, color: Color3, order: number): TextButton
	local button: TextButton = Kit.new("TextButton", {
		Name = name,
		Text = label,
		AutoButtonColor = false,
		Size = UDim2.fromOffset(width, TAB_H - 4),
		BackgroundColor3 = INK,
		BackgroundTransparency = 0.2,
		BorderSizePixel = 0,
		Font = FONTS.Heavy,
		TextSize = 10,
		TextColor3 = color,
		LayoutOrder = order,
		ZIndex = 2,
	}, parent)
	corner(button, 6)
	stroke(button, COLORS.Border, 1, 0.8)
	return button
end

local function buildTabs(body: Frame)
	local row: Frame = Kit.new("Frame", {
		Name = "Tabs",
		Size = UDim2.fromOffset(BODY_W, TAB_H),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	Kit.new("Frame", {
		Name = "Rule",
		Size = UDim2.new(1, 0, 0, 1),
		Position = UDim2.new(0, 0, 1, -1),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.88,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, row)
	local left: Frame = Kit.new("Frame", {
		Name = "Left",
		Size = UDim2.new(0, 438, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, row)
	Kit.list(left, Enum.FillDirection.Horizontal, 2, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	for index, spec in TABS do
		local button: TextButton = Kit.new("TextButton", {
			Name = "Tab_" .. spec.id,
			Text = spec.label,
			AutoButtonColor = false,
			Size = UDim2.fromOffset(spec.width, TAB_H),
			BackgroundTransparency = 1,
			Font = FONTS.Heavy,
			TextSize = 10,
			TextColor3 = COLORS.Muted,
			LayoutOrder = index,
			ZIndex = 2,
		}, left)
		local underline: Frame = Kit.new("Frame", {
			Name = "Underline",
			Size = UDim2.new(1, -18, 0, 2),
			Position = UDim2.new(0.5, 0, 1, -1),
			AnchorPoint = Vector2.new(0.5, 1),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
			Visible = false,
			ZIndex = 3,
		}, button)
		button.Activated:Connect(function()
			if currentTab ~= spec.id or filterText ~= "" then
				setTab(spec.id)
			end
		end)
		tabRefs[spec.id] = { button = button, underline = underline }
	end
	local dot: Frame = Kit.new("Frame", {
		Name = "ReadyDot",
		Size = UDim2.fromOffset(6, 6),
		Position = UDim2.new(1, -4, 0, 7),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = COLORS.Good,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 3,
	}, tabRefs.Daily.button)
	corner(dot, 3)
	refs.dailyDot = dot
	local search: TextBox = Kit.new("TextBox", {
		Name = "Filter",
		Position = UDim2.fromOffset(444, 2),
		Size = UDim2.new(1, -600, 1, -5),
		Font = FONTS.Bold,
		TextSize = 12,
		TextColor3 = COLORS.Text,
		PlaceholderText = "Search all",
		PlaceholderColor3 = Color3.fromRGB(169, 201, 229),
		Text = "",
		ClearTextOnFocus = false,
		TextEditable = true,
		Active = true,
		ClipsDescendants = true,
		BackgroundColor3 = TILE_BG,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, row)
	corner(search, 5)
	local border = stroke(search, ACCENT, 1, 0.65)
	local reset = flatButton(row, "ClearSearch", UDim2.new(0, 24, 1, -4), UDim2.new(1, -156, 0, 2), Vector2.new(1, 0), TILE_SELECTED, 6)
	reset.Text = "×"
	reset.TextColor3 = ACCENT
	reset.TextSize = 19
	reset.Font = FONTS.Heavy
	reset.Visible = false
	refs.clearFilter = reset
	refs.search = search
	reset.Activated:Connect(function() search.Text = "" end)
	search.Focused:Connect(function() border.Transparency = 0 end)
	search.FocusLost:Connect(function() border.Transparency = 0.65 end)
	search:GetPropertyChangedSignal("Text"):Connect(function()
		local hasText = search.Text ~= ""
		reset.Visible = hasText and currentTab ~= "Daily"
		search.Size = UDim2.new(1, if hasText then -628 else -600, 1, -5)
		local query = string.lower(search.Text):sub(1, 64):gsub("^%s+", ""):gsub("%s+$", "")
		if query == filterText or currentTab == "Daily" then return end
		filterText = query
		rebuildList()
		local preferred = if query == "" then selectedByTab[currentTab] else selectedId
		for _, tile in tiles do
			if tile.id == preferred then
				if preferred == selectedId then refresh() else selectItem(preferred) end
				return
			end
		end
		selectItem(if tiles[1] then tiles[1].id else nil)
	end)

	-- SEASON pass window (SeasonSystem) and MY ITEMS (collections, wishlist, purchase history).
	local right: Frame = Kit.new("Frame", {
		Name = "Right",
		Position = UDim2.new(1, -148, 0, 0),
		Size = UDim2.new(0, 148, 1, 0),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, row)
	Kit.list(right, Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Right, Enum.VerticalAlignment.Center)
	local seasonButton = quietButton(right, "Season", "SEASON", 66, ACCENT, 1)
	seasonButton.Activated:Connect(function()
		require(script.Parent.Armory.SeasonPanel).open()
	end)
	local myItems = quietButton(right, "MyItems", "MY ITEMS", 76, COLORS.Text, 2)
	myItems.Activated:Connect(function()
		require(script.Parent.Armory.MyItemsPanel).open()
	end)
end

-- The dark warehouse backdrop behind the three columns.
local function buildStage(body: Frame)
	local stage = box(body, "Stage", UDim2.fromOffset(BODY_W, CONTENT_H), UDim2.fromOffset(0, CONTENT_Y), nil, Color3.new(1, 1, 1), 0, 0)
	stage.ClipsDescendants = true
	Kit.new("UIGradient", {
		Rotation = 90,
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(31, 61, 96)),
			ColorSequenceKeypoint.new(0.55, Color3.fromRGB(17, 38, 65)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(6, 15, 29)),
		}),
	}, stage)
	stroke(stage, COLORS.Border, 1, LINE_FAINT)
	local function deco(name: string, size: UDim2, position: UDim2, color: Color3, transparency: number, round: number?)
		local frame: Frame = Kit.new("Frame", {
			Name = name,
			Size = size,
			Position = position,
			AnchorPoint = Vector2.new(0.5, 0),
			BackgroundColor3 = color,
			BackgroundTransparency = transparency,
			BorderSizePixel = 0,
			ZIndex = 0,
		}, stage)
		if round then
			corner(frame, round)
		end
	end
	-- Pillars and a floor line.
	for _, x in { 0.2, 0.47, 0.74 } do
		deco("Pillar", UDim2.new(0, 22, 1, 0), UDim2.fromScale(x, 0), Color3.fromRGB(11, 24, 43), 0.68)
	end
	deco("Floor", UDim2.new(1, 0, 0, 1), UDim2.fromScale(0.5, 0.8), COLORS.Border, 0.9)
	-- Ceiling lights.
	for _, x in { 0.3, 0.55, 0.8 } do
		deco("CeilingLight", UDim2.fromOffset(54, 3), UDim2.new(x, 0, 0, 10), Color3.fromRGB(232, 234, 238), 0.3, 2)
		deco("CeilingGlow", UDim2.fromOffset(120, 46), UDim2.new(x, 0, 0, 12), Color3.fromRGB(232, 234, 238), 0.95, 23)
	end
	-- Cyan floor lights.
	for _, x in { 0.24, 0.62 } do
		deco("FloorLight", UDim2.fromOffset(44, 4), UDim2.new(x, 0, 0.8, -12), ACCENT, 0.15, 2)
		deco("FloorGlow", UDim2.fromOffset(110, 30), UDim2.new(x, 0, 0.8, -24), ACCENT, 0.9, 15)
	end
	refs.stage = stage
end

local function buildRail(body: Frame)
	local rail: Frame = Kit.new("Frame", {
		Name = "Rail",
		Position = UDim2.fromOffset(INSET, CONTENT_Y + INSET),
		Size = UDim2.fromOffset(RAIL_W, RAIL_H),
		BackgroundTransparency = 1,
		ZIndex = 2,
	}, body)
	refs.rail = rail
	local up = flatButton(rail, "Up", UDim2.new(1, 0, 0, CHEVRON_H), UDim2.new(), nil, INK, 3)
	up.BackgroundTransparency = 0.25
	stroke(up, COLORS.Border, 1, LINE_FAINT)
	refs.chevronUpBars = chevron(up, true)
	up.Activated:Connect(function()
		scrollRail(-1)
	end)
	refs.chevronUp = up
	local down = flatButton(rail, "Down", UDim2.new(1, 0, 0, CHEVRON_H), UDim2.new(0, 0, 1, 0), Vector2.new(0, 1), INK, 3)
	down.BackgroundTransparency = 0.25
	stroke(down, COLORS.Border, 1, LINE_FAINT)
	chevron(down, false)
	down.Activated:Connect(function()
		scrollRail(1)
	end)
	refs.chevronDown = down

	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(0, CHEVRON_H + 2),
		Size = UDim2.new(1, 0, 1, -(CHEVRON_H + 2) * 2),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = 0, -- the chevrons stand in for the bar
		ZIndex = 2,
	}, rail)
	-- 3 px of padding keeps the selected tile's 2 px outline inside the clip.
	Kit.pad(list, 3, 3, 3, 3)
	Kit.list(list, Enum.FillDirection.Vertical, TILE_GAP, Enum.HorizontalAlignment.Center)
	refs.list = list
	for _, property in { "AbsoluteCanvasSize", "AbsoluteWindowSize", "CanvasPosition" } do
		list:GetPropertyChangedSignal(property):Connect(updateChevrons)
	end
	local emptyLabel = Kit.text(rail, "NOTHING HERE YET", UDim2.new(1, 0, 0, 60), UDim2.fromOffset(0, CHEVRON_H + 10), nil, {
		name = "ListEmpty",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		wrap = true,
		zIndex = 3,
	})
	emptyLabel.Visible = false
	refs.listEmpty = emptyLabel
	up.Visible = false
	down.Visible = false
end

-- Preview: the avatar holding the item fills the middle of the stage.
local function buildPreview(body: Frame)
	local view = Preview.new(body, UDim2.fromOffset(PREVIEW_W, CONTENT_H), UDim2.fromOffset(PREVIEW_X, CONTENT_Y), { hideModeToggle = true })
	-- Keep Preview's own dark warehouse backdrop: the ViewportFrame is see-through, so without it
	-- the game world behind the shop shows through the stage.
	local empty = view.root:FindFirstChild("Empty")
	if empty and empty:IsA("TextLabel") then
		empty.TextColor3 = COLORS.Muted -- readable on the dark stage
	end
	refs.cartReceipt = Kit.new("TextLabel", {
		Name = "CartReceipt", AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -10, 0, 10), Size = UDim2.fromOffset(170, 28),
		BackgroundColor3 = COLORS.Track, BackgroundTransparency = 0.06,
		BorderSizePixel = 0, Font = FONTS.Bold, TextSize = 12,
		Text = "", Visible = false, ZIndex = 8,
	}, view.root)
	corner(refs.cartReceipt, 5)
 refs.statsButton=ItemStats.button(view.root,UDim2.fromOffset(10,10),function()
  return if selectedId then Progression.shopItem(selectedId) else nil
 end)
	preview = view
end

-- The segmented ON MY AVATAR | MODEL ONLY control.
local function buildToggle(detail: Frame)
	local holder = box(detail, "ModeToggle", UDim2.new(1, -CARD_PAD * 2, 0, TOGGLE_H), UDim2.fromOffset(CARD_PAD, TOGGLE_Y), nil, TILE_BG, 0, 3)
	stroke(holder, COLORS.Border, 1, 0.75)
	local function half(name: string, label: string, x: number): (TextButton, UIStroke)
		local button = flatButton(holder, name, UDim2.new(0.5, -3, 1, -4), UDim2.new(x, if x == 0 then 2 else 1, 0, 2), nil, ACTION, 4)
		button.Text = label
		button.Font = FONTS.Heavy
		button.TextSize = 10
		button.TextColor3 = COLORS.Text
		local outline = stroke(button, ACCENT, 1.5, 0)
		return button, outline
	end
	local avatar, avatarStroke = half("OnMyAvatar", "ON MY AVATAR", 0)
	local model, modelStroke = half("ModelOnly", "MODEL ONLY", 0.5)
	avatar.Activated:Connect(function()
		setPreviewMode("Equipped")
	end)
	model.Activated:Connect(function()
		setPreviewMode("Model")
	end)
	refs.toggle = holder
	refs.toggleAvatar = avatar
	refs.toggleAvatarStroke = avatarStroke
	refs.toggleModel = model
	refs.toggleModelStroke = modelStroke
	-- Companions have no Avatar toggle. Use that space for a live bond meter instead.
	local bond = flatButton(detail, "Bond", holder.Size, holder.Position, nil, TILE_BG, 3)
	bond.Visible = false
	refs.bond = bond
	refs.bondText = Kit.text(bond, "", UDim2.new(1, -16, 1, -6), UDim2.fromOffset(8, 0), nil,
		{ name = "BondStatus", textSize = 11, alignX = LEFT, zIndex = 4 })
	Kit.text(bond, ">", UDim2.fromOffset(16, 16), UDim2.new(1, -6, 0.5, -2), Vector2.new(1, 0.5),
		{ textSize = 12, color = ACCENT, zIndex = 4 })
	local track = box(bond, "Track", UDim2.new(1, -16, 0, 3), UDim2.new(0, 8, 1, -7), nil, TILE_SELECTED, 0, 4)
	refs.bondFill = box(track, "Fill", UDim2.fromScale(0, 1), UDim2.new(), nil, ACCENT, 0, 5)
	bond.Activated:Connect(function()
		ProgressPanel.open("Bonds")
	end)
end

local function buildDetail(body: Frame)
	local detail = box(body, "Detail", UDim2.fromOffset(DETAIL_W, DETAIL_H), UDim2.fromOffset(DETAIL_X, CONTENT_Y + INSET), nil, INK, 0.06, 2, 10)
	stroke(detail, COLORS.Border, 1, 0.8)
	refs.detail = detail
	local innerW = -CARD_PAD * 2

	refs.insignia = box(detail, "RarityBadge", UDim2.fromOffset(32, 32), UDim2.fromOffset(CARD_PAD, NAME_Y), nil, INK, 1, 3)
	refs.name = Kit.text(detail, "", UDim2.new(1, innerW - 66, 0, NAME_H), UDim2.fromOffset(CARD_PAD + 34, NAME_Y), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 28,
		alignX = LEFT,
		truncate = true,
		rich = true,
		zIndex = 3,
	})
	-- Long names ("AR-47 VANDAL /") shrink to fit before they truncate.
	refs.name.TextScaled = true
	Kit.new("UITextSizeConstraint", { MaxTextSize = 26, MinTextSize = 10 }, refs.name)
	-- Wishlist star (hidden for owned items).
	local wish: TextButton = Kit.new("TextButton", {
		Name = "Wishlist",
		Text = "\u{2606}",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(36, 36),
		Position = UDim2.new(1, -2, 0, 3),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextSize = 20,
		TextColor3 = COLORS.Muted,
		ZIndex = 4,
	}, detail)
	wish.Activated:Connect(toggleWishlist)
	refs.wishlist = wish
	refs.slot = Kit.text(detail, "", UDim2.new(1, innerW - 70, 0, 12), UDim2.fromOffset(CARD_PAD, SLOT_Y), nil, {
		name = "SlotRole",
		font = FONTS.Heavy,
		maxTextSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
		zIndex = 3,
	})
	refs.rarity = Kit.text(detail, "", UDim2.fromOffset(70, 12), UDim2.new(1, -CARD_PAD, 0, SLOT_Y), Vector2.new(1, 0), {
		name = "Rarity",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = RIGHT,
		zIndex = 3,
	})
	-- Two lines of copy next to the accent rule.
	Kit.new("Frame", {
		Name = "DescriptionBar",
		Size = UDim2.fromOffset(2, DESC_H - 2),
		Position = UDim2.fromOffset(CARD_PAD, DESC_Y + 1),
		BackgroundColor3 = ACCENT,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, detail)
	refs.desc = Kit.text(detail, "", UDim2.new(1, innerW - 8, 0, DESC_H), UDim2.fromOffset(CARD_PAD + 8, DESC_Y), nil, {
		name = "Description",
		font = FONTS.Bold,
		textSize = 10,
		color = Color3.fromRGB(195, 215, 237),
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Center,
		wrap = true,
		truncate = true,
		zIndex = 3,
	})
	refs.power = Kit.text(detail, "", UDim2.new(1, innerW, 0, 12), UDim2.fromOffset(CARD_PAD, TOGGLE_Y), nil, {
		name = "Power",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		truncate = true,
		zIndex = 3,
	})

	-- Quiet stat bars (weapons and melee).
	local stats: Frame = Kit.new("Frame", {
		Name = "Stats",
		Size = UDim2.new(1, innerW, 0, STATS_H),
		Position = UDim2.fromOffset(CARD_PAD, TOGGLE_Y),
		BackgroundTransparency = 1,
		ZIndex = 3,
	}, detail)
	local rows: { StatRow } = {}
	for index = 1, 4 do
		local y = (index - 1) * 10
		local label = Kit.text(stats, "", UDim2.fromOffset(70, 10), UDim2.fromOffset(0, y), nil, {
			name = "Label" .. index,
			font = FONTS.Heavy,
			textSize = 10,
			color = COLORS.Muted,
			alignX = LEFT,
			zIndex = 3,
		})
		local track: Frame = Kit.new("Frame", {
			Name = "Track" .. index,
			Size = UDim2.new(1, -74, 0, 3),
			Position = UDim2.new(0, 74, 0, y + 5),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = COLORS.Track,
			BorderSizePixel = 0,
			ZIndex = 3,
		}, stats)
		local fill: Frame = Kit.new("Frame", {
			Name = "Fill",
			Size = UDim2.fromScale(0.5, 1),
			BackgroundColor3 = ACCENT,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, track)
		table.insert(rows, { label = label, track = track, fill = fill })
	end
	refs.stats = stats
	refs.statRows = rows

	-- Usage steps (gadgets).
	local steps: Frame = Kit.new("Frame", {
		Name = "Steps",
		Size = UDim2.new(1, innerW, 0, STEPS_H),
		Position = UDim2.fromOffset(CARD_PAD, TOGGLE_Y),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 3,
	}, detail)
	Kit.text(steps, "HOW TO USE", UDim2.new(1, 0, 0, 12), UDim2.fromOffset(0, 0), nil, {
		name = "Header",
		font = FONTS.Heavy,
		textSize = 10,
		color = ACCENT,
		alignX = LEFT,
		zIndex = 3,
	})
	local stepLines: { TextLabel } = {}
	for index = 1, 3 do
		local y = 12 + (index - 1) * 14
		Kit.text(steps, tostring(index), UDim2.fromOffset(10, 12), UDim2.fromOffset(0, y + 1), nil, {
			name = "Number" .. index,
			font = FONTS.Heavy,
			textSize = 10,
			color = ACCENT,
			alignX = LEFT,
			zIndex = 3,
		})
		table.insert(stepLines, Kit.text(steps, "", UDim2.new(1, -12, 0, 14), UDim2.fromOffset(12, y), nil, {
			name = "Step" .. index,
			font = FONTS.Bold,
			textSize = 10,
			alignX = LEFT,
			alignY = Enum.TextYAlignment.Top,
			wrap = true,
			truncate = true,
			zIndex = 3,
		}))
	end
	refs.steps = steps
	refs.stepLines = stepLines

	buildToggle(detail)

	-- Price box: CR coin + price (or OWNED / FREE / the reward line) and +CART / -CART.
	-- (refreshDetail stacks it, the cloak panel and the main button under what the card shows.)
	local priceBox = box(detail, "PriceBox", UDim2.new(1, innerW, 0, PRICE_H), UDim2.fromOffset(CARD_PAD, TOGGLE_Y), nil, TILE_BG, 0, 3)
	stroke(priceBox, COLORS.Border, 1, 0.55)
	refs.priceBox = priceBox
	local priceFrame, priceLabel = Common.priceTag(priceBox, UDim2.new(1, 0, 1, 0), UDim2.new(), nil, 18, false, "Price")
	local priceLayout = priceFrame:FindFirstChildOfClass("UIListLayout")
	if priceLayout then
		priceLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	end
	priceFrame.ZIndex = 4
	refs.boxPrice = priceFrame
	refs.boxPriceLabel = priceLabel
	refs.boxCaption = Kit.text(priceBox, "", UDim2.new(0.5, -8, 1, -6), UDim2.new(0, 8, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		wrap = true,
		truncate = true,
		zIndex = 4,
	})
	refs.boxState = Kit.text(priceBox, "", UDim2.new(1, -16, 1, 0), UDim2.new(0.5, 0, 0.5, 0), Vector2.new(0.5, 0.5), {
		name = "State",
		font = FONTS.Heavy,
		textSize = 15,
		zIndex = 4,
	})
	-- + CART / - CART: a small face inside a 56 x 36 transparent hit area (thumb-sized on phones).
	local cartToggle: TextButton = Kit.new("TextButton", {
		Name = "CartToggle",
		Text = "",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(56, 36),
		Position = UDim2.new(1, -2, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 5,
	}, priceBox)
	local cartFace = box(cartToggle, "Face", UDim2.fromOffset(50, 24), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), INK, 0, 5, 6)
	refs.cartToggleStroke = stroke(cartFace, COLORS.Border, 1, 0.6)
	refs.cartToggleLabel = Kit.text(cartFace, "+ CART", UDim2.fromScale(1, 1), UDim2.new(), nil, {
		name = "Label",
		font = FONTS.Heavy,
		textSize = 10,
		zIndex = 6,
	})
	cartToggle.Activated:Connect(toggleCartItem)
	refs.cartToggle = cartToggle
	-- [GadgetsV2] Ghost Module cloak upgrades: shown in place of the price box once it is owned.
	refs.cloakPanel = require(script.Parent.Armory.CloakUpgradePanel).new(detail, UDim2.new(1, innerW, 0, CLOAK_H), UDim2.fromOffset(CARD_PAD, TOGGLE_Y))

	local primary = Kit.button(detail, "PURCHASE", {
		name = "Primary",
		variant = "primary",
		fill = ACTION,
		size = UDim2.new(1, innerW, 0, BUY_H),
		position = UDim2.fromOffset(CARD_PAD, DETAIL_H - CARD_PAD - BUY_H), -- layoutCard moves it
		anchor = Vector2.zero,
		textSize = 14,
		zIndex = 3,
	})
	primary.Activated:Connect(primaryAction)
	refs.primary = primary
end

-- Bottom cart bar: label, chip strip, total / balance after / message, CHECKOUT.
local function buildCartBar(body: Frame)
	local bar = box(body, "CartBar", UDim2.fromOffset(BODY_W, CART_H), UDim2.fromOffset(0, CART_Y), nil, INK, 0.1, 1)
	stroke(bar, COLORS.Border, 1, LINE_FAINT)
	bar.Visible = not COMPACT -- phones: the columns use this space (see applyLayout)
	refs.cartBar = bar
	-- "CART" over "(AR-47)": both lines the same quiet size, as in the mockup.
	refs.cartLabel = Kit.text(bar, "CART", UDim2.fromOffset(CART_LABEL_W - 12, 14), UDim2.new(0, 12, 0.5, -1), Vector2.new(0, 1), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = LEFT,
		zIndex = 2,
	})
	refs.cartSub = Kit.text(bar, "", UDim2.fromOffset(CART_LABEL_W - 12, 14), UDim2.new(0, 12, 0.5, 1), Vector2.new(0, 0), {
		name = "Sub",
		font = FONTS.Heavy,
		textSize = 11,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	Kit.new("Frame", {
		Name = "Divider",
		Size = UDim2.fromOffset(1, 34),
		Position = UDim2.new(0, CART_LABEL_W + 4, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.7,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, bar)

	-- One outlined strip: chips, a divider, the summary column (only for 2+ items or a message;
	-- refreshCart moves the divider and sizes the chips) and CHECKOUT.
	local stripX = CART_LABEL_W + 14
	local strip = box(bar, "Strip", UDim2.new(1, -stripX - 6, 0, STRIP_H), UDim2.new(0, stripX, 0.5, 0), Vector2.new(0, 0.5), Color3.fromRGB(12, 13, 17), 0, 2)
	stroke(strip, COLORS.Border, 1, 0.65)
	local chipsW = -(CHECKOUT_W + 18)
	local chips: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Chips",
		Position = UDim2.fromOffset(4, 0),
		Size = UDim2.new(1, chipsW, 1, 0),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.X,
		ScrollingDirection = Enum.ScrollingDirection.X,
		ScrollBarThickness = 2,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.5,
		ZIndex = 3,
	}, strip)
	Kit.list(chips, Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	Kit.pad(chips, 2, 2, 0, 0)
	refs.cartChips = chips
	refs.cartEmpty = Kit.text(strip, "Cart empty", UDim2.new(1, chipsW, 1, 0), UDim2.fromOffset(14, 0), nil, {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		zIndex = 3,
	})
	refs.stripDivider = Kit.new("Frame", {
		Name = "Divider",
		Size = UDim2.fromOffset(1, STRIP_H - 16),
		Position = UDim2.new(1, -(CHECKOUT_W + 12), 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.7,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, strip)
	local summary: Frame = Kit.new("Frame", {
		Name = "Summary",
		Size = UDim2.new(0, SUMMARY_W, 1, 0),
		Position = UDim2.new(1, -(SUMMARY_W + CHECKOUT_W + 10), 0, 0),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 3,
	}, strip)
	refs.cartSummary = summary
	refs.cartTotal = Kit.text(summary, "", UDim2.fromOffset(SUMMARY_W, 14), UDim2.fromOffset(0, 5), nil, {
		name = "Total",
		font = FONTS.Heavy,
		textSize = 11,
		alignX = LEFT,
		truncate = true,
		zIndex = 3,
	})
	refs.cartAfter = Kit.text(summary, "", UDim2.fromOffset(SUMMARY_W, 12), UDim2.fromOffset(0, 22), nil, {
		name = "After",
		font = FONTS.Heavy,
		textSize = 10,
		color = Common.AfterColor,
		alignX = LEFT,
		truncate = true,
		zIndex = 3,
	})
	refs.cartMessage = Kit.text(summary, "", UDim2.fromOffset(SUMMARY_W, 24), UDim2.fromOffset(0, 20), nil, {
		name = "Message",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Bad,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		truncate = true,
		zIndex = 3,
	})
	local checkout = Kit.button(strip, "CHECKOUT", {
		name = "Checkout",
		variant = "primary",
		fill = ACTION,
		size = UDim2.fromOffset(CHECKOUT_W, CHECKOUT_H),
		position = UDim2.new(1, -2, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 13,
		zIndex = 3,
	})
	checkout.Activated:Connect(confirmPurchase)
	refs.checkout = checkout
end

-- The full cart panel (header cart button), over the detail card.
local function buildCartPanel(body: Frame)
	local panel = box(body, "Cart", UDim2.fromOffset(DETAIL_W, OVERLAY_H), UDim2.fromOffset(DETAIL_X, OVERLAY_Y), nil, INK, 0, 6, 10)
	stroke(panel, ACCENT, 1.5, 0)
	panel.Active = true -- taps on the cart never reach the columns underneath
	panel.Visible = false
	refs.cartPanel = panel
	refs.cartTitle = Kit.text(panel, "", UDim2.new(1, -80, 0, 22), UDim2.fromOffset(12, 22), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = LEFT,
		rich = true,
		zIndex = 7,
	})
	local hide = Kit.button(panel, "HIDE", {
		name = "Hide",
		size = UDim2.fromOffset(54, 44),
		position = UDim2.new(1, -2, 0, 0),
		anchor = Vector2.new(1, 0),
		textSize = 11,
		zIndex = 7,
	})
	hide.Activated:Connect(function()
		setCartOpen(false)
	end)

	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(6, 46),
		Size = UDim2.new(1, -12, 1, -46 - OVERLAY_BOTTOM),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		VerticalScrollBarInset = Enum.ScrollBarInset.None,
		ZIndex = 7,
	}, panel)
	Kit.list(list, Enum.FillDirection.Vertical, 4)
	refs.cartList = list
	refs.cartListEmpty = Kit.text(panel, "Cart empty. Add items with + CART, or tap PURCHASE.", UDim2.new(1, -24, 0, 30), UDim2.fromOffset(12, 52), nil, {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		zIndex = 7,
	})

	local function bottom(offset: number): UDim2
		return UDim2.new(0.5, 0, 1, -offset)
	end
	refs.cartPanelSummary = Kit.text(panel, "", UDim2.new(1, -16, 0, 16), bottom(OVERLAY_BOTTOM - 4), Vector2.new(0.5, 0), {
		name = "Summary",
		font = FONTS.Heavy,
		textSize = 12,
		zIndex = 7,
	})
	Kit.text(panel, "AFTER PURCHASE", UDim2.new(1, -16, 0, 12), bottom(OVERLAY_BOTTOM - 22), Vector2.new(0.5, 0), {
		name = "AfterCaption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		zIndex = 7,
	})
	refs.cartPanelAfter = Kit.text(panel, "", UDim2.new(1, -16, 0, 22), bottom(OVERLAY_BOTTOM - 34), Vector2.new(0.5, 0), {
		name = "After",
		font = FONTS.Heavy,
		textSize = 18,
		color = Common.AfterColor,
		zIndex = 7,
	})
	refs.cartPanelMessage = Kit.text(panel, "", UDim2.new(1, -16, 0, 22), bottom(OVERLAY_BOTTOM - 58), Vector2.new(0.5, 0), {
		name = "Message",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Bad,
		wrap = true,
		truncate = true, -- two lines at most: a long server message must not run under CHECKOUT
		zIndex = 7,
	})
	local confirm = Kit.button(panel, "CHECKOUT", {
		name = "Confirm",
		variant = "primary",
		fill = ACTION,
		size = UDim2.new(1, -16, 0, 40),
		position = UDim2.new(0.5, 0, 1, -8),
		anchor = Vector2.new(0.5, 1),
		textSize = 14,
		zIndex = 7,
	})
	confirm.Activated:Connect(confirmPurchase)
	refs.cartConfirm = confirm
end

-- Refresh ---------------------------------------------------------------------------------------

local function refreshTile(tile: Tile)
	local item = Progression.shopItem(tile.id)
	if item == nil then
		return
	end
	local status = statusOf(item)
	local selected = tile.id == selectedId
	tile.root.BackgroundColor3 = if selected then TILE_SELECTED else TILE_BG
	tile.stroke.Color = if selected then ACCENT else COLORS.Border
	tile.stroke.Thickness = if selected then 2 else 1
	tile.stroke.Transparency = if selected then 0 else LINE_FAINT
	tile.lock.Visible = status == "Locked" or status == "Reward"
	tile.check.Visible = status == "Owned"
	tile.dot.Visible = status == "Equipped" or status == "Equipping"
	tile.dot.BackgroundColor3 = if status == "Equipped" then ACCENT else COLORS.Muted
	tile.cartMark.Visible = status == "InCart"
end

local function refreshToggle(item: ShopItem?)
	local canHold = holdable(item)
	local view = preview
	local mode: Preview.Mode = if canHold and view then view:getMode() else "Model"
	local avatar: TextButton = refs.toggleAvatar
	local model: TextButton = refs.toggleModel
	local avatarStroke: UIStroke = refs.toggleAvatarStroke
	local modelStroke: UIStroke = refs.toggleModelStroke
	local onAvatar = mode == "Equipped"
	avatar.BackgroundTransparency = if onAvatar then 0.15 else 1
	avatarStroke.Enabled = onAvatar
	avatar.TextColor3 = if onAvatar then COLORS.Text elseif canHold then COLORS.Muted else COLORS.Track
	model.BackgroundTransparency = if onAvatar then 1 else 0.15
	modelStroke.Enabled = not onAvatar
	model.TextColor3 = if onAvatar then COLORS.Muted else COLORS.Text
	refs.toggle.Visible = item ~= nil and item.kind ~= "Banner" and item.collection ~= "Companions"
	refs.bond.Visible = item ~= nil and item.collection == "Companions"
end

-- Stacks the card from the top, as in the mockup: the toggle right under the description, then the
-- power line, stats or steps (each only while it still fits), the price box (or the cloak panel)
-- and the main button. The card ends under the button, never taller than DETAIL_H.
local function layoutCard(cloak: boolean)
	local detail: Frame = refs.detail
	local toggle: Frame = refs.toggle
	local powerLabel: TextLabel = refs.power
	local priceH = if cloak then CLOAK_H else PRICE_H
	local bottomH = priceH + 4 + BUY_H + CARD_PAD
	local y = TOGGLE_Y
	if toggle.Visible or refs.bond.Visible then
		toggle.Position = UDim2.fromOffset(CARD_PAD, y)
		y += TOGGLE_H + 6
	end
	local function place(gui: GuiObject, height: number, gap: number)
		if gui.Visible and y + height + gap + bottomH <= DETAIL_H then
			gui.Position = UDim2.fromOffset(CARD_PAD, y)
			y += height + gap
		else
			gui.Visible = false
		end
	end
	powerLabel.Visible = powerLabel.Text ~= ""
	place(powerLabel, 12, 2)
	place(refs.stats, STATS_H, 6)
	place(refs.steps, STEPS_H, 6)
	local priceBox: Frame = refs.priceBox
	priceBox.Position = UDim2.fromOffset(CARD_PAD, y)
	if refs.cloakPanel then
		refs.cloakPanel.root.Position = UDim2.fromOffset(CARD_PAD, y)
	end
	y += priceH + 4
	local primary: Button = refs.primary
	primary.root.Position = UDim2.fromOffset(CARD_PAD, y)
	y += BUY_H + CARD_PAD
	detail.Size = UDim2.fromOffset(DETAIL_W, math.min(y, DETAIL_H))
end

local function refreshDetail()
 if refs.statsButton then refs.statsButton.Visible=selectedId~=nil and currentTab~="Daily" end
	local id = selectedId
	local item = if id then Progression.shopItem(id) else nil
	local detail: Frame = refs.detail
	local badge: Frame = refs.insignia
	local rarity = if item then item.rarity else nil
	if badge:GetAttribute("Rarity") ~= rarity then
		badge:SetAttribute("Rarity", rarity)
		badge:ClearAllChildren()
		if rarity then
			RankBadge.draw(badge, rarity, 0, 0, 32)
		end
	end
	-- [GadgetsV2] The cloak upgrade panel replaces the price box for an owned Ghost Module.
	local cloak = false
	if refs.cloakPanel then
		cloak = item ~= nil and item.id == "ghost_module" and Common.owns(item.id)
		refs.cloakPanel:setVisible(cloak)
		refs.priceBox.Visible = not cloak
	end
	refreshToggle(item)
	local primary: Button = refs.primary
	local wish: TextButton = refs.wishlist
	local cartToggle: TextButton = refs.cartToggle
	local caption: TextLabel = refs.boxCaption
	local priceFrame: Frame = refs.boxPrice
	local stateLabel: TextLabel = refs.boxState
	if item == nil then
		refs.name.Text = if currentTab == "Daily" then "" else slashTitle("NOTHING SELECTED")
		refs.slot.Text = ""
		refs.rarity.Text = ""
		refs.desc.Text = ""
		refs.power.Text = ""
		refs.stats.Visible = false
		refs.steps.Visible = false
		primary:setLabel("SELECT AN ITEM")
		primary:setPrimary(false)
		primary:setEnabled(false)
		primary:setSelected(false)
		caption.Text = ""
		priceFrame.Visible = false
		stateLabel.Text = ""
		cartToggle.Visible = false
		wish.Visible = false
		layoutCard(cloak)
		return
	end
	detail.Visible = currentTab ~= "Daily"
	refs.name.Text = slashTitle(string.upper(item.displayName))
	refs.slot.Text = Common.slotLine(item)
	refs.rarity.Text = string.upper(item.rarity)
	refs.rarity.TextColor3 = Common.RarityColors[item.rarity] or COLORS.Muted
	refs.desc.Text = item.description
	if item.collection == "Companions" then
		local xp = tonumber(player:GetAttribute("PetXP_" .. item.id:sub(5))) or 0
		local level = Wildlife.level(xp)
		local base = if level == 1 then 0 else Wildlife.Level2
		local cap = if level == 1 then Wildlife.Level2 else Wildlife.Level3
		local progress = if level == 3 then "MAX" else string.format("%d / %d XP", xp, cap)
		refs.bondText.Text = string.format("BOND LV %d     /     %s", level, progress)
		refs.bondFill.Size = UDim2.fromScale(if level == 3 then 1 else math.clamp((xp - base) / (cap - base), 0, 1), 1)
		refs.desc.Text = item.description .. "\nHQ follower. Tame in Breakwater."
	end

	local power = item.power
	local powerLabel: TextLabel = refs.power
	if power then
		powerLabel.Text = "POWER  //  " .. string.upper(power.name)
		powerLabel.TextColor3 = power.color
	else
		powerLabel.Text = ""
	end

	local bars = Progression.statBars(item.id)
	local stats: Frame = refs.stats
	local steps: Frame = refs.steps
	if bars then
		stats.Visible = true
		steps.Visible = false
		local rows: { StatRow } = refs.statRows
		for index, row in rows do
			local entry = bars[index]
			row.label.Text = if entry then entry.label else ""
			row.fill.Size = UDim2.fromScale(if entry then entry.value else 0, 1)
			row.track.Visible = entry ~= nil
		end
	else
		stats.Visible = false
		local lines = item.steps
		steps.Visible = lines ~= nil
		local labels: { TextLabel } = refs.stepLines
		for index, label in labels do
			label.Text = if lines and lines[index] then lines[index] else ""
		end
	end

	local status = statusOf(item)
	local busy = isBusy()
	local full = #cart >= Progression.MaxCartItems

	-- Price box.
	local cartTogglable = status == "Locked" or status == "InCart"
	cartToggle.Visible = cartTogglable
	local cartStroke: UIStroke = refs.cartToggleStroke
	local cartLabel: TextLabel = refs.cartToggleLabel
	if status == "InCart" then
		cartLabel.Text = "- CART"
		cartLabel.TextColor3 = ACCENT
		cartStroke.Color = ACCENT
		cartStroke.Transparency = 0
	else
		cartLabel.Text = "+ CART"
		cartLabel.TextColor3 = if full or busy then COLORS.Muted else COLORS.Text
		cartStroke.Color = COLORS.Border
		cartStroke.Transparency = 0.6
	end
	cartToggle.Active = not busy and (status == "InCart" or not full)
	priceFrame.Size = if cartTogglable then UDim2.new(1, -58, 1, 0) else UDim2.fromScale(1, 1)
	if item.free then
		caption.Text = "STANDARD ISSUE"
		priceFrame.Visible = false
		stateLabel.Text = "FREE"
		stateLabel.TextXAlignment = RIGHT
		stateLabel.TextColor3 = COLORS.Text
	elseif status == "Reward" then
		caption.Text = if item.earn then item.earn.caption else ""
		priceFrame.Visible = false
		stateLabel.Text = if item.earn then item.earn.state else "REWARD"
		stateLabel.TextXAlignment = if caption.Text ~= "" then RIGHT else CENTER
		stateLabel.TextColor3 = COLORS.Text
	elseif status == "Equipped" or status == "Owned" or status == "Equipping" then
		caption.Text = ""
		priceFrame.Visible = false
		stateLabel.Text = "OWNED"
		stateLabel.TextXAlignment = CENTER
		stateLabel.TextColor3 = COLORS.Good
	else
		caption.Text = ""
		priceFrame.Visible = true
		refs.boxPriceLabel.Text = Common.commas(item.price)
		stateLabel.Text = ""
	end

	-- Main button.
	primary:setSelected(false)
	if status == "Locked" or status == "InCart" then
		local others = #cart - (if status == "InCart" then 1 else 0)
		if busy then
			primary:setLabel("BUYING...")
			primary:setEnabled(false)
		elseif status == "Locked" and full then
			primary:setLabel("CART FULL")
			primary:setEnabled(false)
		else
			primary:setLabel(if others > 0 then "PURCHASE ALL (" .. (others + 1) .. ")" else "PURCHASE")
			primary:setEnabled(true)
		end
		primary:setPrimary(true)
	elseif status == "Reward" then
		primary:setLabel(if item.earn then item.earn.button else "NOT FOR SALE")
		primary:setPrimary(false)
		primary:setEnabled(false)
	elseif status == "Owned" then
		local later = liveCombat() and holdable(item)
		primary:setLabel(if later then "EQUIP  ·  NEXT SPAWN" else "EQUIP")
		primary:setPrimary(true)
		primary:setEnabled(true)
	elseif status == "Equipping" then
		primary:setLabel("EQUIPPING...")
		primary:setPrimary(false)
		primary:setEnabled(false)
	else
		primary:setLabel(if item.kind == "Banner" then "REMOVE BANNER" elseif item.kind == "Skin" then "REMOVE SKIN" elseif item.kind == "Gadget" and Common.isQueued(item.id) then "EQUIPPED · NEXT SPAWN" else "EQUIPPED")
		primary:setPrimary(false)
		primary:setEnabled(true)
		primary:setSelected(true)
	end

	local starred = wishlisted(item.id)
	wish.Visible = not Common.owns(item.id)
	wish.Text = if starred then "\u{2605}" else "\u{2606}"
	wish.TextColor3 = if starred then ACCENT else COLORS.Muted
	layoutCard(cloak)
end

-- One cart line in the bar. A lone item sits straight on the strip (thumbnail, name over price, x),
-- as in the mockup; several get a faint chip each so they read apart.
local function buildChip(parent: Instance, item: ShopItem, index: number, busy: boolean, single: boolean)
	local chip = box(parent, "Chip_" .. item.id, UDim2.fromOffset(CHIP_W, CHIP_H), UDim2.new(), nil, TILE_BG, if single then 1 else 0, 4)
	chip.LayoutOrder = index
	if not single then
		stroke(chip, COLORS.Border, 1, 0.8)
	end
	local well = box(chip, "Thumb", UDim2.fromOffset(52, CHIP_H - 8), UDim2.new(0, 4, 0.5, 0), Vector2.new(0, 0.5), COLORS.GraphiteRaised, if single then 1 else 0, 4, 6)
	Common.itemIcon(well, item, CHIP_H - 6, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	Kit.text(chip, string.upper(item.displayName), UDim2.new(1, -100, 0, 14), UDim2.fromOffset(62, 4), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		truncate = true,
		zIndex = 5,
	})
	local priceFrame, priceLabel = Common.priceTag(chip, UDim2.new(1, -100, 0, 14), UDim2.fromOffset(62, CHIP_H - 18), nil, 10, false, "Price")
	priceFrame.ZIndex = 5
	priceLabel.Text = Common.commas(item.price)
	local remove: TextButton = Kit.new("TextButton", {
		Name = "Remove",
		Text = "\u{00D7}",
		AutoButtonColor = false,
		Size = UDim2.fromOffset(34, CHIP_H),
		Position = UDim2.new(1, 0, 0.5, 0),
		AnchorPoint = Vector2.new(1, 0.5),
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextSize = 16,
		TextColor3 = if busy then COLORS.Track else COLORS.Text,
		Active = not busy,
		ZIndex = 5,
	}, chip)
	remove.Activated:Connect(function()
		removeFromCart(item.id)
	end)
end

local function buildPanelRow(parent: Instance, item: ShopItem, index: number, busy: boolean)
	local row = box(parent, "Row_" .. item.id, UDim2.new(1, -SCROLLBAR - 2, 0, 44), UDim2.new(), nil, TILE_BG, 0, 7)
	row.LayoutOrder = index
	Kit.text(row, string.upper(item.displayName), UDim2.new(1, -56, 0, 16), UDim2.fromOffset(8, 5), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 11,
		alignX = LEFT,
		truncate = true,
		zIndex = 8,
	})
	Kit.text(row, Common.cr(item.price) .. "  ·  PERMANENT", UDim2.new(1, -56, 0, 14), UDim2.fromOffset(8, 23), nil, {
		name = "Price",
		font = FONTS.Bold,
		textSize = 10,
		color = ACCENT,
		alignX = LEFT,
		truncate = true,
		zIndex = 8,
	})
	local remove = Kit.button(row, "X", {
		name = "Remove",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, 0, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 13,
		enabled = not busy,
		zIndex = 8,
	})
	remove.Activated:Connect(function()
		removeFromCart(item.id)
	end)
end

local function rebuildCartRows()
	local busy = isBusy()
	local signature = table.concat(cart, ",") .. "|" .. tostring(busy)
	if signature == cartSignature then
		return
	end
	cartSignature = signature
	for _, holder in { refs.cartChips :: Instance, refs.cartList :: Instance } do
		for _, child in holder:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
	end
	local single = #cart == 1
	for index, id in cart do
		local item = Progression.shopItem(id)
		if item then
			buildChip(refs.cartChips, item, index, busy, single)
			buildPanelRow(refs.cartList, item, index, busy)
		end
	end
end

local function refreshCart()
	rebuildCartRows()
	local count = #cart
	local total = cartTotal()
	local balance = Common.credits()
	local short = total > balance

	-- Header button.
	refs.cartBadge.Visible = count > 0
	refs.cartBadgeLabel.Text = tostring(count)
	refs.cartKey.Visible = not Kit.isTouch()
	local buttonStroke: UIStroke = refs.cartButtonStroke
	buttonStroke.Thickness = if cartOpen then 2 else 1.5
	buttonStroke.Transparency = if cartOpen or count > 0 then 0 else 0.5
	refs.cartPanel.Visible = cartOpen

	-- Bottom bar.
	local first = if count >= 1 then Progression.shopItem(cart[1]) else nil
	refs.cartSub.Text = if count == 1 and first then "(" .. string.upper(first.displayName) .. ")" elseif count > 1 then "(" .. count .. " ITEMS)" else ""
	refs.cartEmpty.Visible = count == 0
	refs.cartTotal.Text = if count == 0 then "" else "TOTAL  " .. Common.cr(total)
	local after: TextLabel = refs.cartAfter
	local panelAfter: TextLabel = refs.cartPanelAfter
	local afterText = if short then "-" .. Common.cr(total - balance) else Common.cr(balance - total)
	local afterColor = if short then COLORS.Bad else Common.AfterColor
	after.Text = if count == 0 then "" else "AFTER  " .. afterText
	after.TextColor3 = afterColor
	panelAfter.Text = afterText
	panelAfter.TextColor3 = afterColor
	refs.cartTitle.Text = slashTitle("CART (" .. count .. ")")
	refs.cartListEmpty.Visible = count == 0
	refs.cartPanelSummary.Text = if count == 1 then "1 ITEM  ·  " .. Common.cr(total) else count .. " ITEMS  ·  " .. Common.cr(total)

	-- Message and CHECKOUT (both cart views).
	local text = ""
	local color = COLORS.Bad
	local label = "CHECKOUT"
	local enabled = count > 0 and not short
	local p = purchase
	if p and p.state == "pending" then
		text = "UNLOCKING..."
		color = COLORS.Muted
		label = "BUYING..."
		enabled = false
	elseif p and p.state == "done" then
		text = p.message
		color = COLORS.Good
	else
		text = if p then p.message elseif short and count > 0 then "NOT ENOUGH CREDITS." else ""
		if p and p.state == "error" and count > 0 then
			label = "TRY AGAIN"
		end
	end
	for _, message in { refs.cartMessage :: TextLabel, refs.cartPanelMessage :: TextLabel } do
		message.Text = text
		message.TextColor3 = color
	end
	after.Visible = text == "" -- the bar's message takes the balance line's place
	-- The TOTAL / AFTER column only for 2+ items or a message; a lone item already shows its price
	-- on its chip, so the divider then sits right next to CHECKOUT.
	local showSummary = count >= 2 or text ~= ""
	refs.cartSummary.Visible = showSummary
	local reserved = if showSummary then SUMMARY_W + CHECKOUT_W + 18 else CHECKOUT_W + 18
	local stripDivider: Frame = refs.stripDivider
	stripDivider.Position = UDim2.new(1, -(reserved - 6), 0.5, 0)
	local chips: ScrollingFrame = refs.cartChips
	chips.Size = UDim2.new(1, -reserved, 1, 0)
	local emptyLabel: TextLabel = refs.cartEmpty
	emptyLabel.Size = UDim2.new(1, -reserved, 1, 0)
	for _, button in { refs.checkout :: Button, refs.cartConfirm :: Button } do
		button:setLabel(label)
		button:setEnabled(enabled)
	end
end

local function refreshTabs()
	for id, tab in tabRefs do
		local selected = id == currentTab and filterText == ""
		tab.button.TextColor3 = if selected then ACCENT else COLORS.Muted
		tab.underline.Visible = selected
	end
	local panel = daily
	refs.dailyDot.Visible = panel ~= nil and panel:isReady()
end

-- Bought items leave the cart; so do ids that are no longer for sale.
local function pruneCart()
	for index = #cart, 1, -1 do
		local id = cart[index]
		if not Progression.isForSale(id) or Common.owns(id) then
			table.remove(cart, index)
		end
	end
end

refresh = function()
	if not built then
		return
	end
	pruneCart()
	refs.wallet.Text = Common.commas(Common.credits())
	for _, tile in tiles do
		refreshTile(tile)
	end
	refreshDetail()
	refreshCart()
	refreshTabs()
end

-- Server answers --------------------------------------------------------------------------------

local function onNotice(kind: any, text: any)
	if typeof(kind) ~= "string" then
		return
	end
	local message = if typeof(text) == "string" then text else ""
	local panel = daily
	if panel then
		panel:onNotice(kind, message)
	end
	if kind == "ShopEquipError" or kind == "LoadoutError" then
		if next(equipPending) ~= nil then
			table.clear(equipPending)
			refresh()
		end
		return
	end
	if kind == "ShopEquipped" then
		table.clear(equipPending)
		refresh()
		return
	end
	local p = purchase
	if p and p.state == "pending" then
		if kind == "ShopError" then
			p.state = "error"
			p.message = string.upper(if message ~= "" then message else "The purchase did not go through.")
			refresh()
			compactNotice(p.message, "bad")
		elseif kind == "ShopBought" then
			task.defer(checkPurchaseDone) -- the notice may arrive before Owned replicates
		end
	end
end

local function onAttribute(name: string)
	if name == "Owned" then
		checkPurchaseDone()
	elseif name == "Tracer" or name == "Charm" or name == "Banner" or name == "Skins" or string.sub(name, 1, 9) == "Equipped_" or string.sub(name, 1, 8) == "Loadout_" or string.sub(name, 1, 7) == "Queued_" then
		table.clear(equipPending) -- the server answered
	end
	if isOpen() then
		refresh()
	end
end

-- Open / close ----------------------------------------------------------------------------------

-- Runs after the camera scripts every frame while open, so a first-person lock can't trap the
-- cursor under the Armory.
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
	end
	-- Only live play hides the cursor (first person); HQ and the briefing keep it.
	local flow = player:GetAttribute("FlowState")
	if flow == nil or flow == "InMatch" then
		UserInputService.MouseIconEnabled = false
	end
end

local function startTicker()
	if tickConn then
		return
	end
	local acc = 0
	tickConn = RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < TICK_SECONDS then
			return
		end
		acc = 0
		local panel = daily
		if panel and currentTab == "Daily" then
			panel:refresh()
		end
		refreshTabs()
	end)
end

local function stopTicker()
	local conn = tickConn
	if conn then
		conn:Disconnect()
		tickConn = nil
	end
end

local function closeWith(reason: string)
	local m = modal
	if m == nil or not m:isOpen() then
		return
	end
	closeReason = reason
	m:close()
	closeReason = nil
end

local function stopWatching()
	for _, conn in watchers do
		conn:Disconnect()
	end
	table.clear(watchers)
	for _, cleanup in watcherCleanups do
		cleanup()
	end
	table.clear(watcherCleanups)
end

local SESSION_FLOWS: { [string]: boolean } = { Voting = true, Briefing = true, InMatch = true, Results = true }

-- While open: close on a flow change, a phase change during a session, death or the drone.
local function startWatching()
	stopWatching()
	local flowAtOpen = player:GetAttribute("FlowState")
	table.insert(watchers, player:GetAttributeChangedSignal("FlowState"):Connect(function()
		if player:GetAttribute("FlowState") ~= flowAtOpen then
			closeWith("external")
		end
	end))
	table.insert(watchers, State.changed("SessionPhase", function(_value: any)
		local flow = player:GetAttribute("FlowState")
		if typeof(flow) == "string" and SESSION_FLOWS[flow] then
			closeWith("external")
		end
	end))
	table.insert(watchers, State.changed("Phase", function(_value: any)
		local flow = player:GetAttribute("FlowState")
		if flow == nil or flow == "InMatch" then
			closeWith("external")
		end
	end))
	local function watchCharacter(character: Model?)
		if character == nil then
			return
		end
		local humanoid = character:FindFirstChildOfClass("Humanoid")
		if humanoid then
			table.insert(watchers, humanoid.Died:Connect(function()
				closeWith("external")
			end))
		end
	end
	watchCharacter(player.Character)
	-- C toggles the cart. B backs out of the topmost panel.
	-- the Armory (HudController binds B to open it) is ignored.
	local openedAt = os.clock()
	table.insert(watchers, UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
		local key = input.KeyCode
		if os.clock() - openedAt < 0.2 then return end
		local focus = UserInputService:GetFocusedTextBox()
		if focus then
			if key == Enum.KeyCode.Escape and focus == refs.search then focus:ReleaseFocus() end
			return
		end
		if processed and key ~= Enum.KeyCode.Escape and key ~= Enum.KeyCode.ButtonB then return end
		if key == Enum.KeyCode.B or key == Enum.KeyCode.ButtonB or key == Enum.KeyCode.Escape then
			if ItemStats.close() or ProgressPanel.close() then return end
			if cartOpen then setCartOpen(false) else closeWith("user") end
		elseif key == Enum.KeyCode.C and not ItemStats.isOpen() and not ProgressPanel.isOpen() then
			setCartOpen(not cartOpen)
		end
	end))
	table.insert(watchers, player.CharacterAdded:Connect(function()
		closeWith("external") -- a respawn means the old life ended
	end))
	local modeChanged = inputModeSignal()
	if modeChanged and typeof(modeChanged.Connect) == "function" then
		local disconnect = modeChanged:Connect(function(mode: any)
			if mode ~= "Foot" then
				closeWith("external") -- the drone took over
			end
		end)
		if typeof(disconnect) == "function" then
			table.insert(watcherCleanups, disconnect)
		end
	end
end

local function onModalClosed()
	ItemStats.close()
	ProgressPanel.close()
	refs.cartReceipt.Visible = false
	refs.search:ReleaseFocus()
	refs.cloakPanel:setVisible(false)
	local reason = closeReason or "external"
	stopTicker()
	stopWatching()
	unbindMouse()
	clearInput()
	local view = preview
	if view then
		view:setActive(false)
		view:clear() -- destroys the preview models
	end
	-- A cart error or success message goes away with the Armory; a pending buy keeps waiting.
	local p = purchase
	if p and p.state ~= "pending" then
		purchase = nil
	end
	cartOpen = false
	ShopScreen.Closed:Fire(reason)
	local callbacks = closeCallbacks
	closeCallbacks = {}
	for _, callback in callbacks do
		task.spawn(callback, reason)
	end
end

local function build()
	if built then
		return
	end
	-- Phones get the shorter panel (see applyLayout): a touch device, or a small short side.
	local camera = workspace.CurrentCamera
	local viewport = if camera then camera.ViewportSize else Vector2.new(844, 390)
	applyLayout(Kit.isTouch() or math.min(viewport.X, viewport.Y) < Kit.Layout.CompactShortSide)
	local m = Kit.modal("BlacklineArmory", {
		title = "SHOP",
		size = PANEL,
		closable = false, -- our own back button, so a player's close can be told from code's
		dismissOnDim = false,
		exclusive = false, -- sits over HQ, the briefing or the HUD without closing them
		displayOrder = DISPLAY_ORDER,
		fill = FILL,
	})
	modal = m
	local body = m.body

	buildHeader(m)
	local back: TextButton = refs.back
	back.Activated:Connect(function()
		closeWith("user")
	end)
	local panel = m.panel
	local function refit()
		fitHeaderToTopbar(panel)
	end
	panel:GetPropertyChangedSignal("AbsolutePosition"):Connect(refit)
	panel:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(refit)
	m.Opened:Connect(refit)
	task.defer(refit)

	buildTabs(body)
	buildStage(body)
	buildPreview(body)
	buildRail(body)
	buildDetail(body)
	daily = DailyPanel.new(body, Vector2.new(BODY_W, CONTENT_H), UDim2.fromOffset(0, CONTENT_Y))
	buildCartBar(body)
	buildCartPanel(body)

	m.Closed:Connect(onModalClosed)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	for _, name in {
		"Credits", "Owned", "Tracer", "Charm", "Banner", "Skins", "Wishlist", "FlowState", "ProfileLoaded",
		"PetXP_Aerie", "PetXP_Buoy", "PetXP_Brineback", "PetXP_Cairn",
		"Equipped_Primary", "Equipped_Secondary", "Equipped_Melee", "Equipped_Gadget1", "Equipped_Gadget2",
		"Loadout_Primary", "Loadout_Secondary", "Loadout_Melee", "Queued_Gadget1", "Queued_Gadget2",
	} do
		player:GetAttributeChangedSignal(name):Connect(function()
			onAttribute(name)
		end)
	end
	UserInputService.LastInputTypeChanged:Connect(function()
		if built and isOpen() then
			task.defer(refresh) -- the "C" key badge follows keyboard vs touch
		end
	end)
	built = true
end

-- API -------------------------------------------------------------------------------------------

export type OpenOptions = {
	item: string?, -- open on this item (and its tab)
	onClosed: ((reason: string) -> ())?, -- runs once when the Armory next closes
}

function ShopScreen.open(tab: string?, opts: OpenOptions?)
	build()
	local m = modal
	if m == nil then
		return
	end
	local o: OpenOptions = opts or {}
	if not m:isOpen() and droneActive() then
		-- The drone view owns the camera and the mouse; the Armory waits until it ends. A caller
		-- waiting on the close still hears back.
		local early = o.onClosed
		if early then
			task.spawn(early, "external")
		end
		return
	end
	local callback = o.onClosed
	if callback then
		table.insert(closeCallbacks, callback)
	end
	local focusId = o.item
	local focus = if focusId and Progression.isAvailable(focusId) then Progression.shopItem(focusId) else nil
	local target = normalizeTab(tab)
	if target == nil or target == "" then
		if focus then
			target = SLOT_TAB[focus.slot] or lastItemTab
		elseif target == "" or not m:isOpen() then
			target = lastItemTab
		else
			target = currentTab
		end
	end
	local wasOpen = m:isOpen()
	if not wasOpen then
		clearInput() -- drop a held trigger / aim so nothing keeps firing under the panel
		m:open()
		bindMouse()
		startTicker()
		startWatching()
		local view = preview
		if view then
			view:setActive(true)
		end
	end
	if focus and target == SLOT_TAB[focus.slot] then
		selectedByTab[target :: string] = focus.id
	end
	if target ~= currentTab or not wasOpen or (focus and filterText ~= "") then
		setTab(target :: string)
	elseif focus then
		selectItem(focus.id)
	end
	if not wasOpen then
		ShopScreen.Opened:Fire()
	end
	refresh()
end

-- Nothing is charged here. Checkout shows the combined cart and requires another action.
function ShopScreen.reviewSet(items: { string })
	ShopScreen.open("Cosmetics", { item = items[1] })
	if not isOpen() or isBusy() then
		return
	end
	local missing: { string } = {}
	for _, id in items do
		if not Common.owns(id) and not inCart(id) and Progression.isForSale(id) and not table.find(missing, id) then
			table.insert(missing, id)
		end
	end
	if #cart + #missing > Progression.MaxCartItems then
		Kit.toast("MAKE ROOM IN YOUR CART FOR THIS SET", { tone = "bad" })
	else
		for _, id in missing do
			addToCart(id)
		end
	end
	setCartOpen(true)
end

function ShopScreen.close()
	closeWith("external")
end

function ShopScreen.show()
	ShopScreen.open()
end

function ShopScreen.hide()
	ShopScreen.close()
end

function ShopScreen.isOpen(): boolean
	return isOpen()
end

-- True when the item is free or in the server's Owned list (fresh read, works before the first open).
function ShopScreen.isOwned(id: string): boolean
	return Common.owns(id)
end

-- True when the daily supplies can be claimed now (false until the profile has loaded).
function ShopScreen.dailyReady(): boolean
	local readyValue = player:GetAttribute("DailyReadyAt")
	local resetValue = player:GetAttribute("DailyResetAt")
	if typeof(readyValue) ~= "number" then
		return false
	end
	local now = workspace:GetServerTimeNow()
	if typeof(resetValue) == "number" and resetValue > 0 and now >= resetValue then
		return true
	end
	return readyValue <= now
end

return ShopScreen
