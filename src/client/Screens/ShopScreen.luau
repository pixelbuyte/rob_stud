--!strict
-- BLACKLINE ARMORY (client screen; docs/blackline/EQUIPMENT_SPEC.md section 5, targets
-- ui_armory_weapon.png, ui_armory_gadgets.png, ui_armory_shop_cart.png and ui_daily_supplies.png).
-- Credits only: every price is Credits, nothing is ever sold for Robux, no developer products.
--
-- One Kit.modal, laid out in base pixels and scaled to the screen (Kit.scale fill: 90% of a desktop
-- screen's width, 98% of a phone's, always fitted):
--   * top bar: ARMORY, the wallet (CR chip + balance) and close;
--   * tab row: PRIMARY / SECONDARY / MELEE / GADGETS / COSMETICS / DAILY (a dot when the daily
--     claim is ready), and on phones a CART button with the item count;
--   * left: a compact list of small item cards (icon, name, price / OWNED / EQUIPPED / IN CART,
--     a lock on locked items);
--   * centre: the large preview of the REAL model (Armory/Preview.luau: RigBuilder in a
--     ViewportFrame, drag to rotate, ZOOM, RESET, MODEL / EQUIPPED with the player's own avatar
--     holding it, a looping demo and numbered usage steps for gadgets and melee powers);
--   * right: name, slot and role, rarity, a one-line description, stat bars (damage, fire rate,
--     accuracy, mobility; from the Registry def) or the usage steps, PERMANENT UNLOCK / price, and
--     the primary button: ADD TO CART, REMOVE FROM CART, EQUIP, EQUIPPED;
--   * the cart: items with remove buttons, total, balance after purchase and CONFIRM. Docked as a
--     right-hand column on desktop; on phones it is collapsible and slides over the detail column;
--   * the DAILY tab (Armory/DailyPanel.luau): seven day cards and CLAIM.
--
-- The server owns every result. This screen only sends
--   ShopBuy({ ids })   the cart, all or nothing (ShopSystem)
--   ShopEquip(id)      put an owned item in its slot (ShopSystem -> LoadoutSystem)
--   DailyClaim()       (DailyPanel)
-- and reads the answers from the Player attributes DataService mirrors: Credits, Owned (comma list,
-- free items included), Equipped_<slot> / Loadout_<slot>, Tracer, Charm, DailyDay / DailyReadyAt /
-- DailyResetAt. A purchase is done when every bought id shows up in Owned; a ShopError FlowNotice
-- ends the wait with the server's text; with no answer in PURCHASE_TIMEOUT seconds the cart says so.
-- Buying works in any flow state. Equipping during live play applies from the next spawn (the
-- button says so); in HQ or the briefing it applies at once.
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

local ShopScreen = {}

ShopScreen.Opened = SignalModule.new()
ShopScreen.Closed = SignalModule.new() -- (reason: "user" | "external")

-- Layout, base pixels before Kit's scale ---------------------------------------------------------

local COMPACT = Vector2.new(680, 372) -- phones: the cart collapses over the detail column
local DOCKED = Vector2.new(864, 372) -- desktop: the cart is its own column
local FILL: Kit.ScaleFill = { width = 0.9, compactWidth = 0.98 }
local MAIN_W = 652 -- tabs, list, preview, detail (the body width at COMPACT)
local BODY_H = 372 - 64
local CART_X = MAIN_W + 8
local CART_W = 176
local TAB_H = 44
local CONTENT_Y = 52
local CONTENT_H = BODY_H - CONTENT_Y
local LIST_W = 150
local CARD_H = 50
local PREVIEW_X = LIST_W + 8
local PREVIEW_W = 268
local DETAIL_X = PREVIEW_X + PREVIEW_W + 8
local DETAIL_W = MAIN_W - DETAIL_X
local CART_BOTTOM = 136 -- summary, balance after, message and CONFIRM under the cart list
-- Above Kit's default modal order (30), so it can sit over a briefing, and one above the loadout
-- picker (34): opened from the HUD while the picker is up, the Armory must draw on top of it.
local DISPLAY_ORDER = 35
local SCROLLBAR = 4

-- Client-side waits. Not gameplay tuning: the server decides every result.
local PURCHASE_TIMEOUT = 8
local EQUIP_PENDING_SECONDS = 2.5
local DONE_SECONDS = 3
local TICK_SECONDS = 0.25
local MOUSE_STEP = "BlacklineArmoryMouse"

type TabSpec = { id: string, label: string, width: number }
local TABS: { TabSpec } = {
	{ id = "Primary", label = "PRIMARY", width = 96 },
	{ id = "Secondary", label = "SECONDARY", width = 104 },
	{ id = "Melee", label = "MELEE", width = 76 },
	{ id = "Gadgets", label = "GADGETS", width = 92 },
	{ id = "Cosmetics", label = "COSMETICS", width = 104 },
	{ id = "Daily", label = "DAILY", width = 76 },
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
	Skin = "Cosmetics",
}

-- State -------------------------------------------------------------------------------------------

type Status = "Equipped" | "Equipping" | "Owned" | "InCart" | "Locked" | "Reward"
type Purchase = { ids: { string }, total: number, state: string, message: string } -- pending | error | done
type StatRow = { label: TextLabel, track: Frame, fill: Frame }
type Card = {
	id: string,
	button: Button,
	sub: TextLabel,
	price: Frame,
	priceLabel: TextLabel,
	lock: Frame,
}

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local tabButtons: { [string]: Button } = {}
local cards: { Card } = {}
local cart: { string } = {}
local cartSignature = "\0" -- forces the first cart build
local currentTab = "Primary"
local lastItemTab = "Primary"
local selectedByTab: { [string]: string } = {}
local selectedId: string? = nil
local purchase: Purchase? = nil
local equipPending: { [string]: number } = {}
local closeReason: string? = nil
local closeCallbacks: { (string) -> () } = {}
local tickConn: RBXScriptConnection? = nil
local mouseBound = false
local docked = false
local cartOpen = false
local preview: Preview.View? = nil
local daily: DailyPanel.Panel? = nil
local watchers: { RBXScriptConnection } = {}
local watcherCleanups: { () -> () } = {}

-- Helpers -----------------------------------------------------------------------------------------

local function normalizeTab(tab: string?): string?
	if typeof(tab) ~= "string" then
		return nil
	end
	return TAB_ALIASES[string.lower((string.gsub(tab, "[^%w]", "")))]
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

local function selectItem(id: string?)
	selectedId = id
	if id then
		selectedByTab[currentTab] = id
	end
	local view = preview
	if view and isOpen() then
		view:show(id)
	end
	refresh()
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
		local p = purchase
		if p and p.state == "error" then
			purchase = nil
		end
		refresh()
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

local function primaryAction()
	local id = selectedId
	local item = if id then Progression.shopItem(id) else nil
	if item == nil then
		return
	end
	local status = statusOf(item)
	if status == "Locked" then
		addToCart(item.id)
	elseif status == "InCart" then
		removeFromCart(item.id)
	elseif status == "Owned" then
		equip(item)
	elseif status == "Equipped" and item.kind == "Skin" then
		Net.event("ShopEquip"):FireServer(item.id) -- the server toggles the skin off
	end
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
	task.delay(DONE_SECONDS, function()
		if purchase == p then
			purchase = nil
			refresh()
		end
	end)
end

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
		end
	end)
end

-- Layout (docked cart on desktop, collapsible cart on phones) --------------------------------------

local function wantDocked(): boolean
	if Kit.isTouch() then
		return false
	end
	local camera = workspace.CurrentCamera
	local size = if camera then camera.ViewportSize else Vector2.new(1100, 600)
	return math.min(size.X, size.Y) >= Kit.Layout.CompactShortSide and size.X >= 900
end

local function applyLayout()
	local m = modal
	if m == nil then
		return
	end
	docked = wantDocked()
	local size = if docked then DOCKED else COMPACT
	m.panel.Size = UDim2.fromOffset(size.X, size.Y)
	Kit.scale(m.panel, 1, size, FILL)
	local panel: Frame = refs.cart
	if docked then
		panel.Position = UDim2.fromOffset(CART_X, 0)
		panel.Size = UDim2.fromOffset(CART_W, BODY_H)
		panel.Visible = true
	else
		panel.Position = UDim2.fromOffset(DETAIL_X - 4, CONTENT_Y)
		panel.Size = UDim2.fromOffset(DETAIL_W + 4, CONTENT_H)
		panel.Visible = cartOpen
	end
	local toggle: Button = refs.cartToggle
	toggle.root.Visible = not docked
	local hide: Button = refs.cartHide
	hide.root.Visible = not docked
end

local function setCartOpen(open: boolean)
	cartOpen = open
	applyLayout()
	refresh()
end

-- List ------------------------------------------------------------------------------------------

local function buildCard(parent: Instance, item: ShopItem, order: number): Card
	local button = Kit.button(parent, "", {
		name = "Item_" .. item.id,
		size = UDim2.new(1, -SCROLLBAR - 6, 0, CARD_H),
		layoutOrder = order,
	})
	local root = button.root
	local well: Frame = Kit.new("Frame", {
		Name = "Well",
		Size = UDim2.fromOffset(40, 40),
		Position = UDim2.new(0, 5, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, root)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 4) }, well)
	Common.itemIcon(well, item, 32, UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5))
	-- Two lines, so long names ("PHANTOM KARAMBIT") read in a 150-px list.
	Kit.text(root, string.upper(item.displayName), UDim2.new(1, -56, 0, 24), UDim2.fromOffset(51, 4), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Center,
		wrap = true,
		truncate = true,
		zIndex = 2,
	})
	local sub = Kit.text(root, "", UDim2.new(1, -70, 0, 16), UDim2.fromOffset(51, 29), nil, {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	local price, priceLabel = Common.priceTag(root, UDim2.new(1, -70, 0, 16), UDim2.fromOffset(51, 29), nil, 10, false, "Price")
	local lock = Common.lock(root, 12, UDim2.new(1, -6, 1, -6), Vector2.new(1, 1))
	button.Activated:Connect(function()
		selectItem(item.id)
	end)
	return { id = item.id, button = button, sub = sub, price = price, priceLabel = priceLabel, lock = lock }
end

local function rebuildList()
	for _, card in cards do
		card.button:destroy()
	end
	table.clear(cards)
	local list: ScrollingFrame = refs.list
	if currentTab ~= "Daily" then
		for index, item in Progression.itemsForTab(currentTab) do
			table.insert(cards, buildCard(list, item, index))
		end
	end
	list.CanvasPosition = Vector2.zero
	local emptyLabel: TextLabel = refs.listEmpty
	emptyLabel.Visible = currentTab ~= "Daily" and #cards == 0
end

local function showView()
	local isDaily = currentTab == "Daily"
	refs.list.Visible = not isDaily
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

local function buildTabs(body: Frame)
	local row: Frame = Kit.new("Frame", {
		Name = "Tabs",
		Size = UDim2.fromOffset(MAIN_W, TAB_H),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	Kit.list(row, Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	for index, spec in TABS do
		local tab = Kit.button(row, spec.label, {
			name = "Tab_" .. spec.id,
			size = UDim2.fromOffset(spec.width, TAB_H),
			textSize = 12,
			layoutOrder = index,
		})
		tab.Activated:Connect(function()
			if currentTab ~= spec.id then
				setTab(spec.id)
			end
		end)
		tabButtons[spec.id] = tab
	end
	local dot: Frame = Kit.new("Frame", {
		Name = "ReadyDot",
		Size = UDim2.fromOffset(8, 8),
		Position = UDim2.new(1, -7, 0, 7),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = COLORS.Good,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 3,
	}, tabButtons.Daily.root)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
	refs.dailyDot = dot

	local toggle = Kit.button(body, "CART 0", {
		name = "CartToggle",
		size = UDim2.fromOffset(76, TAB_H),
		position = UDim2.fromOffset(MAIN_W, 0),
		anchor = Vector2.new(1, 0),
		textSize = 12,
	})
	toggle.Activated:Connect(function()
		setCartOpen(not cartOpen)
	end)
	refs.cartToggle = toggle
end

local function buildList(body: Frame)
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.fromOffset(LIST_W, CONTENT_H),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		VerticalScrollBarInset = Enum.ScrollBarInset.None,
		ZIndex = 1,
	}, body)
	-- 3 px of padding keeps the selection outline (drawn outside the card) inside the clip.
	Kit.pad(list, 3, 0, 3, 3)
	Kit.list(list, Enum.FillDirection.Vertical, 5)
	refs.list = list
	local emptyLabel = Kit.text(body, "NOTHING HERE YET", UDim2.fromOffset(LIST_W, 40), UDim2.fromOffset(0, CONTENT_Y + 20), nil, {
		name = "ListEmpty",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		wrap = true,
	})
	emptyLabel.Visible = false
	refs.listEmpty = emptyLabel
end

local function buildDetail(body: Frame)
	local detail: Frame = Kit.new("Frame", {
		Name = "Detail",
		Position = UDim2.fromOffset(DETAIL_X, CONTENT_Y),
		Size = UDim2.fromOffset(DETAIL_W, CONTENT_H),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	refs.detail = detail
	Kit.new("Frame", {
		Name = "Accent",
		Size = UDim2.fromOffset(3, 36),
		Position = UDim2.fromOffset(0, 2),
		BackgroundColor3 = COLORS.Orange,
		BorderSizePixel = 0,
	}, detail)
	refs.name = Kit.text(detail, "", UDim2.new(1, -10, 0, 22), UDim2.fromOffset(10, 0), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 18,
		alignX = LEFT,
		truncate = true,
	})
	refs.slot = Kit.text(detail, "", UDim2.new(1, -80, 0, 14), UDim2.fromOffset(10, 24), nil, {
		name = "SlotRole",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
	refs.rarity = Kit.text(detail, "", UDim2.fromOffset(70, 14), UDim2.new(1, 0, 0, 24), Vector2.new(1, 0), {
		name = "Rarity",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = RIGHT,
	})
	refs.desc = Kit.text(detail, "", UDim2.new(1, 0, 0, 28), UDim2.fromOffset(0, 42), nil, {
		name = "Description",
		font = FONTS.Bold,
		textSize = 11,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	refs.power = Kit.text(detail, "", UDim2.new(1, 0, 0, 12), UDim2.fromOffset(0, 72), nil, {
		name = "Power",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		truncate = true,
	})

	-- Stat bars (weapons and melee).
	local stats: Frame = Kit.new("Frame", {
		Name = "Stats",
		Size = UDim2.new(1, 0, 0, 60),
		Position = UDim2.fromOffset(0, 88),
		BackgroundTransparency = 1,
	}, detail)
	local rows: { StatRow } = {}
	for index = 1, 4 do
		local y = (index - 1) * 15
		local label = Kit.text(stats, "", UDim2.fromOffset(78, 12), UDim2.fromOffset(0, y), nil, {
			name = "Label" .. index,
			font = FONTS.Heavy,
			textSize = 9,
			color = COLORS.Muted,
			alignX = LEFT,
		})
		local track: Frame = Kit.new("Frame", {
			Name = "Track" .. index,
			Size = UDim2.new(1, -84, 0, 5),
			Position = UDim2.new(0, 82, 0, y + 6),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = COLORS.Track,
			BorderSizePixel = 0,
		}, stats)
		local fill: Frame = Kit.new("Frame", {
			Name = "Fill",
			Size = UDim2.fromScale(0.5, 1),
			BackgroundColor3 = COLORS.Text,
			BorderSizePixel = 0,
		}, track)
		table.insert(rows, { label = label, track = track, fill = fill })
	end
	refs.stats = stats
	refs.statRows = rows

	-- Usage steps (gadgets).
	local steps: Frame = Kit.new("Frame", {
		Name = "Steps",
		Size = UDim2.new(1, 0, 0, 80),
		Position = UDim2.fromOffset(0, 72),
		BackgroundTransparency = 1,
		Visible = false,
	}, detail)
	Kit.text(steps, "HOW TO USE", UDim2.new(1, 0, 0, 12), UDim2.fromOffset(0, 0), nil, {
		name = "Header",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Orange,
		alignX = LEFT,
	})
	local stepLines: { TextLabel } = {}
	for index = 1, 3 do
		Kit.text(steps, tostring(index), UDim2.fromOffset(12, 12), UDim2.fromOffset(0, 14 + (index - 1) * 22), nil, {
			name = "Number" .. index,
			font = FONTS.Heavy,
			textSize = 10,
			color = COLORS.Orange,
			alignX = LEFT,
		})
		table.insert(stepLines, Kit.text(steps, "", UDim2.new(1, -14, 0, 22), UDim2.fromOffset(14, 13 + (index - 1) * 22), nil, {
			name = "Step" .. index,
			font = FONTS.Bold,
			textSize = 9,
			alignX = LEFT,
			alignY = Enum.TextYAlignment.Top,
			wrap = true,
		}))
	end
	refs.steps = steps
	refs.stepLines = stepLines

	-- PERMANENT UNLOCK / price.
	local box = Kit.panel(detail, UDim2.new(1, 0, 0, 44), UDim2.fromOffset(0, CONTENT_H - 44 - 8 - 44), nil, {
		name = "PriceBox",
		style = "fill",
		color = COLORS.GraphiteRaised,
	})
	refs.boxCaption = Kit.text(box, "PERMANENT\nUNLOCK", UDim2.fromOffset(82, 32), UDim2.new(0, 10, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
	})
	Kit.text(box, "/", UDim2.fromOffset(14, 30), UDim2.new(0, 92, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Slash",
		font = FONTS.Heavy,
		textSize = 22,
		color = COLORS.Orange,
	})
	local priceFrame, priceLabel = Common.priceTag(box, UDim2.new(1, -116, 0, 28), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), 17, true, "Price")
	priceLabel.TextColor3 = COLORS.Orange
	refs.boxPrice = priceFrame
	refs.boxPriceLabel = priceLabel
	refs.boxState = Kit.text(box, "", UDim2.new(1, -116, 0, 28), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), {
		name = "State",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = RIGHT,
	})

	local primary = Kit.button(detail, "ADD TO CART", {
		name = "Primary",
		variant = "primary",
		size = UDim2.new(1, -52, 0, 44),
		position = UDim2.new(0, 0, 1, -4),
		anchor = Vector2.new(0, 1),
		textSize = 14,
	})
	primary.Activated:Connect(primaryAction)
	refs.primary = primary
	-- Wishlist star beside the main button (hidden for owned items).
	local wish = Kit.button(detail, "\u{2606}", {
		name = "Wishlist",
		size = UDim2.fromOffset(46, 44),
		position = UDim2.new(1, 0, 1, -4),
		anchor = Vector2.new(1, 1),
		textSize = 22,
	})
	wish.Activated:Connect(toggleWishlist)
	refs.wishlist = wish
end

local function buildCart(body: Frame)
	local panel = Kit.panel(body, UDim2.fromOffset(CART_W, BODY_H), UDim2.fromOffset(CART_X, 0), nil, {
		name = "Cart",
		zIndex = 5,
	})
	panel.Active = true -- taps on the cart never reach the detail column underneath
	refs.cart = panel
	Kit.slash(panel, { size = UDim2.fromOffset(16, 16), position = UDim2.fromOffset(10, 22) })
	refs.cartTitle = Kit.text(panel, "CART", UDim2.new(1, -86, 0, 20), UDim2.fromOffset(30, 22), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = LEFT,
	})
	local hide = Kit.button(panel, "HIDE", {
		name = "Hide",
		size = UDim2.fromOffset(54, 44),
		position = UDim2.new(1, -2, 0, 0),
		anchor = Vector2.new(1, 0),
		textSize = 11,
	})
	hide.Activated:Connect(function()
		setCartOpen(false)
	end)
	refs.cartHide = hide

	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(6, 44),
		Size = UDim2.new(1, -12, 1, -44 - CART_BOTTOM),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		VerticalScrollBarInset = Enum.ScrollBarInset.None,
		ZIndex = 1,
	}, panel)
	Kit.list(list, Enum.FillDirection.Vertical, 2)
	refs.cartList = list
	refs.cartEmpty = Kit.text(panel, "EMPTY. ADD LOCKED ITEMS TO UNLOCK THEM.", UDim2.new(1, -24, 0, 30), UDim2.fromOffset(12, 52), nil, {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})

	local function bottom(offset: number): UDim2
		return UDim2.new(0.5, 0, 1, -offset)
	end
	refs.cartSummary = Kit.text(panel, "", UDim2.new(1, -16, 0, 16), bottom(CART_BOTTOM - 4), Vector2.new(0.5, 0), {
		name = "Summary",
		font = FONTS.Heavy,
		textSize = 12,
	})
	Kit.text(panel, "AFTER PURCHASE", UDim2.new(1, -16, 0, 12), bottom(CART_BOTTOM - 24), Vector2.new(0.5, 0), {
		name = "AfterCaption",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
	})
	refs.cartAfter = Kit.text(panel, "", UDim2.new(1, -16, 0, 22), bottom(CART_BOTTOM - 38), Vector2.new(0.5, 0), {
		name = "After",
		font = FONTS.Heavy,
		textSize = 20,
		color = Common.AfterColor,
	})
	refs.cartMessage = Kit.text(panel, "", UDim2.new(1, -16, 0, 22), bottom(CART_BOTTOM - 62), Vector2.new(0.5, 0), {
		name = "Message",
		font = FONTS.Bold,
		textSize = 9,
		color = COLORS.Bad,
		wrap = true,
		truncate = true, -- two lines at most: a long server message must not run under CONFIRM
	})
	local confirm = Kit.button(panel, "CONFIRM", {
		name = "Confirm",
		variant = "primary",
		size = UDim2.new(1, -12, 0, 44),
		position = UDim2.new(0.5, 0, 1, -6),
		anchor = Vector2.new(0.5, 1),
		textSize = 16,
	})
	confirm.Activated:Connect(confirmPurchase)
	refs.cartConfirm = confirm
end

-- Refresh ---------------------------------------------------------------------------------------

local function refreshCard(card: Card)
	local item = Progression.shopItem(card.id)
	if item == nil then
		return
	end
	local status = statusOf(item)
	card.button:setSelected(card.id == selectedId)
	card.lock.Visible = status == "Locked" or status == "InCart" or status == "Reward"
	local showPrice = status == "Locked"
	card.price.Visible = showPrice
	card.sub.Visible = not showPrice
	if showPrice then
		card.priceLabel.Text = Common.cr(item.price)
	elseif status == "Equipped" then
		card.sub.Text = "EQUIPPED"
		card.sub.TextColor3 = COLORS.Orange
	elseif status == "Equipping" then
		card.sub.Text = "EQUIPPING..."
		card.sub.TextColor3 = COLORS.Muted
	elseif status == "InCart" then
		card.sub.Text = "IN CART"
		card.sub.TextColor3 = Common.AfterColor
	elseif status == "Reward" then
		card.sub.Text = if item.earn then item.earn.card else "REWARD"
		card.sub.TextColor3 = COLORS.Muted
	else
		card.sub.Text = if item.free then "STANDARD ISSUE" else "OWNED"
		card.sub.TextColor3 = COLORS.Muted
	end
end

local function refreshDetail()
	local id = selectedId
	local item = if id then Progression.shopItem(id) else nil
	local detail: Frame = refs.detail
	if item == nil then
		refs.name.Text = if currentTab == "Daily" then "" else "NOTHING SELECTED"
		refs.slot.Text = ""
		refs.rarity.Text = ""
		refs.desc.Text = ""
		refs.power.Text = ""
		refs.stats.Visible = false
		refs.steps.Visible = false
		local primary: Button = refs.primary
		primary:setLabel("SELECT AN ITEM")
		primary:setPrimary(false)
		primary:setEnabled(false)
		refs.boxCaption.Text = ""
		refs.boxPrice.Visible = false
		refs.boxState.Text = ""
		return
	end
	detail.Visible = currentTab ~= "Daily"
	refs.name.Text = string.upper(item.displayName)
	refs.slot.Text = Common.slotLine(item)
	refs.rarity.Text = string.upper(item.rarity)
	refs.rarity.TextColor3 = Common.RarityColors[item.rarity] or COLORS.Muted
	refs.desc.Text = item.description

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
		stats.Position = UDim2.fromOffset(0, if power then 88 else 76)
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
	local caption: TextLabel = refs.boxCaption
	local priceFrame: Frame = refs.boxPrice
	local stateLabel: TextLabel = refs.boxState
	if item.free then
		caption.Text = "STANDARD\nISSUE"
		priceFrame.Visible = false
		stateLabel.Text = "FREE"
		stateLabel.TextColor3 = COLORS.Text
	elseif status == "Reward" then
		caption.Text = if item.earn then item.earn.caption else "REWARD"
		priceFrame.Visible = false
		stateLabel.Text = if item.earn then item.earn.state else ""
		stateLabel.TextColor3 = COLORS.Text
	elseif status == "Equipped" or status == "Owned" or status == "Equipping" then
		caption.Text = "PERMANENT\nUNLOCK"
		priceFrame.Visible = false
		stateLabel.Text = "OWNED"
		stateLabel.TextColor3 = COLORS.Good
	else
		caption.Text = "PERMANENT\nUNLOCK"
		priceFrame.Visible = true
		refs.boxPriceLabel.Text = Common.cr(item.price)
		stateLabel.Text = ""
	end

	local primary: Button = refs.primary
	primary:setSelected(false)
	if status == "Locked" then
		primary:setLabel(if #cart >= Progression.MaxCartItems then "CART FULL" else "ADD TO CART")
		primary:setPrimary(true)
		primary:setEnabled(not isBusy() and #cart < Progression.MaxCartItems)
	elseif status == "InCart" then
		primary:setLabel("REMOVE FROM CART")
		primary:setPrimary(false)
		primary:setEnabled(not isBusy())
	elseif status == "Reward" then
		primary:setLabel(if item.earn then item.earn.button else "NOT FOR SALE")
		primary:setPrimary(false)
		primary:setEnabled(false)
	elseif status == "Owned" then
		local later = liveCombat() and (item.kind == "Weapon" or item.kind == "Melee" or item.kind == "Gadget")
		primary:setLabel(if later then "EQUIP  ·  NEXT SPAWN" else "EQUIP")
		primary:setPrimary(true)
		primary:setEnabled(true)
	elseif status == "Equipping" then
		primary:setLabel("EQUIPPING...")
		primary:setPrimary(false)
		primary:setEnabled(false)
	else
		primary:setLabel(if item.kind == "Skin" then "REMOVE SKIN" elseif item.kind == "Gadget" and Common.isQueued(item.id) then "EQUIPPED · NEXT SPAWN" else "EQUIPPED")
		primary:setPrimary(false)
		primary:setEnabled(true)
		primary:setSelected(true)
	end

	local wish: Button = refs.wishlist
	local starred = wishlisted(item.id)
	wish.root.Visible = not Common.owns(item.id)
	wish:setLabel(if starred then "\u{2605}" else "\u{2606}")
	wish:setSelected(starred)
end

local function rebuildCartRows()
	local signature = table.concat(cart, ",") .. "|" .. tostring(isBusy())
	if signature == cartSignature then
		return
	end
	cartSignature = signature
	local list: ScrollingFrame = refs.cartList
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, id in cart do
		local item = Progression.shopItem(id)
		if item then
			local row: Frame = Kit.new("Frame", {
				Name = "Row_" .. id,
				Size = UDim2.new(1, -SCROLLBAR - 2, 0, 44),
				BackgroundTransparency = 1,
				LayoutOrder = index,
				ZIndex = 1,
			}, list)
			Kit.text(row, string.upper(item.displayName), UDim2.new(1, -50, 0, 16), UDim2.fromOffset(2, 5), nil, {
				name = "ItemName",
				font = FONTS.Heavy,
				textSize = 11,
				alignX = LEFT,
				truncate = true,
			})
			Kit.text(row, Common.cr(item.price) .. "  ·  PERMANENT", UDim2.new(1, -50, 0, 14), UDim2.fromOffset(2, 23), nil, {
				name = "Price",
				font = FONTS.Bold,
				textSize = 9,
				color = COLORS.Orange,
				alignX = LEFT,
				truncate = true,
			})
			local remove = Kit.button(row, "X", {
				name = "Remove",
				size = UDim2.fromOffset(44, 44),
				position = UDim2.new(1, 0, 0.5, 0),
				anchor = Vector2.new(1, 0.5),
				textSize = 13,
				enabled = not isBusy(),
			})
			remove.Activated:Connect(function()
				removeFromCart(id)
			end)
		end
	end
end

local function refreshCart()
	rebuildCartRows()
	local count = #cart
	local total = cartTotal()
	local balance = Common.credits()
	refs.cartTitle.Text = "CART (" .. count .. ")"
	local toggle: Button = refs.cartToggle
	toggle:setLabel("CART " .. count)
	toggle:setSelected(cartOpen and not docked)
	toggle:setPrimary(count > 0 and not cartOpen)
	refs.cartEmpty.Visible = count == 0
	refs.cartSummary.Text = if count == 1 then "1 ITEM  ·  " .. Common.cr(total) else count .. " ITEMS  ·  " .. Common.cr(total)
	local after: TextLabel = refs.cartAfter
	after.Text = Common.cr(balance - total)
	after.TextColor3 = if total > balance then COLORS.Bad else Common.AfterColor
	if total > balance then
		after.Text = "-" .. Common.cr(total - balance)
	end
	local message: TextLabel = refs.cartMessage
	local confirm: Button = refs.cartConfirm
	local p = purchase
	if p and p.state == "pending" then
		message.Text = "UNLOCKING..."
		message.TextColor3 = COLORS.Muted
		confirm:setLabel("BUYING...")
		confirm:setEnabled(false)
	elseif p and p.state == "done" then
		message.Text = p.message
		message.TextColor3 = COLORS.Good
		confirm:setLabel("CONFIRM")
		confirm:setEnabled(count > 0 and total <= balance)
	else
		message.Text = if p then p.message elseif total > balance then "NOT ENOUGH CREDITS." else ""
		message.TextColor3 = COLORS.Bad
		confirm:setLabel(if p and p.state == "error" and count > 0 then "TRY AGAIN" else "CONFIRM")
		confirm:setEnabled(count > 0 and total <= balance)
	end
end

local function refreshTabs()
	for id, tab in tabButtons do
		tab:setSelected(id == currentTab)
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
	refs.wallet.Text = Common.cr(Common.credits())
	for _, card in cards do
		refreshCard(card)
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
		elseif kind == "ShopBought" then
			task.defer(checkPurchaseDone) -- the notice may arrive before Owned replicates
		end
	end
end

local function onAttribute(name: string)
	if name == "Owned" then
		checkPurchaseDone()
	elseif name == "Tracer" or name == "Charm" or name == "Skins" or string.sub(name, 1, 9) == "Equipped_" or string.sub(name, 1, 8) == "Loadout_" or string.sub(name, 1, 7) == "Queued_" then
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
	local m = Kit.modal("BlacklineArmory", {
		title = "ARMORY",
		size = COMPACT,
		closable = false, -- our own close button, so a player's close can be told from code's
		dismissOnDim = false,
		exclusive = false, -- sits over HQ, the briefing or the HUD without closing them
		displayOrder = DISPLAY_ORDER,
		fill = FILL,
	})
	modal = m
	local panel = m.panel
	local body = m.body

	local closeButton = Kit.button(panel, "", {
		name = "Close",
		icon = "exit",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, -4, 0, 4),
		anchor = Vector2.new(1, 0),
	})
	if closeButton.icon == nil then
		closeButton:setLabel("X")
	end
	closeButton.Activated:Connect(function()
		closeWith("user")
	end)

	-- Wallet (top right).
	local pill = Kit.panel(panel, UDim2.fromOffset(150, 34), UDim2.new(1, -56, 0, 26), Vector2.new(1, 0.5), {
		name = "Wallet",
		style = "fill",
		color = COLORS.GraphiteRaised,
		outline = COLORS.Orange,
		sliceScale = 0.5,
	})
	Common.creditChip(pill, 20, UDim2.new(0, 10, 0.5, 0), Vector2.new(0, 0.5))
	-- MY ITEMS (collections, wishlist, purchase history) beside the wallet.
	local myItems = Kit.button(panel, "MY ITEMS", {
		name = "MyItems",
		size = UDim2.fromOffset(120, 44),
		position = UDim2.new(1, -214, 0, 26),
		anchor = Vector2.new(1, 0.5),
		textSize = 12,
	})
	myItems.Activated:Connect(function()
		require(script.Parent.Armory.MyItemsPanel).open()
	end)
	-- SEASON pass window (SeasonSystem), left of MY ITEMS.
	local seasonButton = Kit.button(panel, "SEASON", {
		name = "Season",
		variant = "primary",
		size = UDim2.fromOffset(110, 44),
		position = UDim2.new(1, -342, 0, 26),
		anchor = Vector2.new(1, 0.5),
		textSize = 12,
	})
	seasonButton.Activated:Connect(function()
		require(script.Parent.Armory.SeasonPanel).open()
	end)
	refs.wallet = Kit.text(pill, "0 CR", UDim2.new(1, -42, 0, 22), UDim2.new(1, -10, 0.5, 0), Vector2.new(1, 0.5), {
		name = "Balance",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = RIGHT,
	})

	buildTabs(body)
	buildList(body)
	preview = Preview.new(body, UDim2.fromOffset(PREVIEW_W, CONTENT_H), UDim2.fromOffset(PREVIEW_X, CONTENT_Y))
	buildDetail(body)
	daily = DailyPanel.new(body, Vector2.new(MAIN_W, CONTENT_H), UDim2.fromOffset(0, CONTENT_Y))
	buildCart(body)

	m.Closed:Connect(onModalClosed)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	for _, name in {
		"Credits", "Owned", "Tracer", "Charm", "Skins", "Wishlist", "FlowState", "ProfileLoaded",
		"Equipped_Primary", "Equipped_Secondary", "Equipped_Melee", "Equipped_Gadget1", "Equipped_Gadget2",
		"Loadout_Primary", "Loadout_Secondary", "Loadout_Melee", "Queued_Gadget1", "Queued_Gadget2",
	} do
		player:GetAttributeChangedSignal(name):Connect(function()
			onAttribute(name)
		end)
	end
	local function relayout()
		if built then
			applyLayout()
		end
	end
	Kit.ScaleChanged:Connect(relayout)
	UserInputService.LastInputTypeChanged:Connect(function()
		task.defer(relayout) -- after Kit has switched between touch and desktop sizing
	end)
	local function watchViewport()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(relayout)
		end
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(watchViewport)
	watchViewport()
	built = true
	applyLayout()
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
	if target ~= currentTab or not wasOpen then
		setTab(target :: string)
	elseif focus then
		selectItem(focus.id)
	end
	if not wasOpen then
		ShopScreen.Opened:Fire()
	end
	refresh()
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
