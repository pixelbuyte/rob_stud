--!strict
-- BLACKLINE shop (client screen; docs/blackline/FLOW_SPEC.md, "ShopScreen"). Credits only: every
-- price is Credits, nothing is ever sold for Robux and no developer products exist.
--
-- Layout follows the owner's shop reference (docs/blackline/reference/ui_shop_cart.png), cut down
-- to fit a 667x375 phone: one Kit.modal of 640x340 base pixels.
--   * Title bar: SHOP // STORE, the Credits balance (currency chip + amount), close.
--   * Top row: tabs ALL / TRACERS / GADGETS / DAILY (a green dot when the daily crate is ready).
--   * Left: the item grid (preview, rarity, price, or EQUIP / EQUIPPED for owned items), an item's
--     details (big preview, description, ADD TO CART / BUY NOW / EQUIP, or the two gadget slots),
--     or Daily Supplies (claim button or a countdown to DailyReadyAt).
--   * Right: the cart sidebar (items with remove buttons, total, balance after, CHECKOUT).
--   * A dialog over the panel: CONFIRM PURCHASE -> BUYING -> PURCHASE COMPLETE (or the error).
--
-- The server owns every result. This screen only sends
--   ShopBuy({ ids })          the cart, all or nothing (ShopSystem)
--   ShopEquip(id)             equip an owned tracer (ShopSystem)
--   LoadoutSelect(slot, id)   put an owned gadget in Gadget1 / Gadget2 (LoadoutSystem)
--   DailyClaim()
-- and reads the answers from the Player attributes DataService mirrors: Credits, Owned (comma
-- list, free items included), Tracer, Equipped_Gadget1 / Equipped_Gadget2, DailyReadyAt (server
-- time; 0 = ready now). A purchase is done when every bought id shows up in Owned. A FlowNotice
-- whose kind mentions the shop, a purchase or the daily crate and reads like an error ends the
-- wait with the server's text. With no answer in PURCHASE_TIMEOUT seconds the dialog says so and
-- lets the player try again.
--
-- API (FlowController, HQScreen and LoadoutController use these)
--   ShopScreen.open(tab?, opts?)  tab: "All" | "Tracers" | "Gadgets" | "Daily" (case and spaces
--                                 ignored; "DailySupplies" works too). opts.item opens that item's
--                                 details; opts.onClosed(reason) runs once, the next time the shop
--                                 closes: reason "user" (the player closed it) or "external" (code,
--                                 Kit.closeAll or another screen closed it).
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
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local Gadgets = require(Shared.Weapons.Gadgets)
local SignalModule = require(Shared.Util.Signal)
local Kit = require(script.Parent.Parent.UI.Kit)

type Button = Kit.Button
type Modal = Kit.Modal
type ShopItem = Progression.ShopItem
type GadgetSlot = Gadgets.Slot

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left
local RIGHT = Enum.TextXAlignment.Right

local ShopScreen = {}

ShopScreen.Opened = SignalModule.new()
ShopScreen.Closed = SignalModule.new() -- (reason: "user" | "external")

-- Layout, base pixels before Kit's scale ---------------------------------------------------------

local MODAL_SIZE = Vector2.new(640, 340)
local BODY = Vector2.new(MODAL_SIZE.X - 28, MODAL_SIZE.Y - 64) -- Kit.modal's body (612 x 276)
local TAB_H = 44
local LEFT_W = 400
local CART_X = LEFT_W + 10
local CART_W = BODY.X - CART_X
local VIEW_Y = TAB_H + 8
local VIEW_H = BODY.Y - VIEW_Y
local CARD = Vector2.new(126, 132)
local CARD_GAP = 8
local SCROLLBAR = 4
local CART_ROW_H = 44
local DIALOG = Vector2.new(392, 264)
local DISPLAY_ORDER = 34 -- above Kit's default modal order (30), so it can sit over a briefing

-- Client-side waits. Not gameplay tuning: the server decides every result.
local PURCHASE_TIMEOUT = 8
local CLAIM_TIMEOUT = 8
local EQUIP_PENDING_SECONDS = 2.5
local TICK_SECONDS = 0.25
local MOUSE_STEP = "BlacklineShopMouse"

-- Currency chip. Uses an uploaded icon under Config.Controls.Images.Icons.credits when there is
-- one; otherwise a drawn gold diamond.
local CREDIT_ICON_KEY = "credits"
local CREDIT_COLOR = Color3.fromRGB(255, 196, 64)
local CREDIT_CORE = Color3.fromRGB(120, 78, 12)
local RARITY_COLORS: { [string]: Color3 } = {
	Common = COLORS.Border,
	Rare = Color3.fromRGB(86, 156, 255),
	Epic = Color3.fromRGB(176, 108, 255),
	Legendary = Color3.fromRGB(255, 196, 64),
}
local KIND_LABEL: { [string]: string } = { Tracer = "TRACER", Gadget = "GADGET" }

type TabSpec = { id: string, label: string, width: number }
local TABS: { TabSpec } = {
	{ id = "All", label = "ALL", width = 78 },
	{ id = "Tracers", label = "TRACERS", width = 104 },
	{ id = "Gadgets", label = "GADGETS", width = 104 },
	{ id = "Daily", label = "DAILY", width = 96 },
}
local TAB_ALIASES: { [string]: string } = {
	all = "All",
	featured = "All",
	home = "All",
	shop = "All",
	tracers = "Tracers",
	tracer = "Tracers",
	gadgets = "Gadgets",
	gadget = "Gadgets",
	daily = "Daily",
	dailysupplies = "Daily",
	supplies = "Daily",
}

-- State -------------------------------------------------------------------------------------------

type Purchase = { ids: { string }, total: number, state: string, message: string } -- state: confirm | pending | error | done
type Card = { id: string, button: Button, action: Button, glyph: GuiObject, badge: TextLabel }
type PriceRow = { frame: Frame, label: TextLabel, glyph: GuiObject }

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local tabButtons: { [string]: Button } = {}
local cards: { Card } = {}
local cart: { string } = {}
local cartSignature = "\0" -- forces the first cart build
local owned: { [string]: boolean } = {}
local currentTab = "All"
local view = "Grid" -- Grid | Details | Daily
local detailId: string? = nil
local detailShown: string? = nil
local purchase: Purchase? = nil
local equipPending: { [string]: number } = {}
local claimPendingAt: number? = nil
local dailyError = ""
local closeReason: string? = nil
local closeCallbacks: { (string) -> () } = {}
local tickConn: RBXScriptConnection? = nil
local mouseBound = false

-- Pure helpers ----------------------------------------------------------------------------------

local function commas(value: number): string
	local text = tostring(math.floor(math.max(0, value)))
	while true do
		local replaced, count = string.gsub(text, "^(%d+)(%d%d%d)", "%1,%2")
		text = replaced
		if count == 0 then
			break
		end
	end
	return text
end

-- "hh:mm:ss" (the daily cooldown is many hours; Kit.formatClock is mm:ss).
local function formatLong(seconds: number): string
	local s = if seconds == seconds and seconds > 0 then math.ceil(seconds) else 0
	return string.format("%02d:%02d:%02d", s // 3600, (s % 3600) // 60, s % 60)
end

local function normalizeTab(tab: string?): string?
	if typeof(tab) ~= "string" then
		return nil
	end
	return TAB_ALIASES[string.lower((string.gsub(tab, "[^%w]", "")))]
end

local function readOwned(): { [string]: boolean }
	local set: { [string]: boolean } = {}
	local raw = player:GetAttribute("Owned")
	if typeof(raw) == "string" then
		for part in string.gmatch(raw, "[^,]+") do
			local id = string.match(part, "^%s*(.-)%s*$")
			if id and id ~= "" then
				set[id] = true
			end
		end
	end
	return set
end

local function owns(id: string): boolean
	return Progression.owns(owned, id)
end

local function credits(): number
	local value = player:GetAttribute("Credits")
	if typeof(value) == "number" and value == value and value < math.huge then
		return math.max(0, math.floor(value))
	end
	return 0
end

local function equippedTracer(): string
	local value = player:GetAttribute("Tracer")
	if typeof(value) == "string" and value ~= "" then
		return value
	end
	return Progression.DefaultEquipped.tracer or "tracer_default"
end

local function isEquipped(item: ShopItem): boolean
	if item.kind == "Tracer" then
		return equippedTracer() == item.id
	end
	return Gadgets.get(item.id) ~= nil and Gadgets.slotOf(player, item.id) ~= nil
end

local function isEquipPending(id: string): boolean
	local at = equipPending[id]
	return at ~= nil and os.clock() - at < EQUIP_PENDING_SECONDS
end

local function inCart(id: string): boolean
	return table.find(cart, id) ~= nil
end

-- Equipped | Equipping | Owned | InCart | Locked
local function statusOf(item: ShopItem): string
	if owns(item.id) then
		if isEquipped(item) then
			return "Equipped"
		end
		if isEquipPending(item.id) then
			return "Equipping"
		end
		return "Owned"
	end
	return if inCart(item.id) then "InCart" else "Locked"
end

local function isBusy(): boolean
	local p = purchase
	return p ~= nil and p.state == "pending"
end

local function priceOf(ids: { string }): number
	local total = 0
	for _, id in ids do
		local item = Progression.shopItem(id)
		if item then
			total += item.price
		end
	end
	return total
end

-- Catalog in display order: Progression.ShopOrder first, then anything it forgot (sorted).
local function orderedItems(): { ShopItem }
	local out: { ShopItem } = {}
	local seen: { [string]: boolean } = {}
	for _, id in Progression.ShopOrder do
		local item = Progression.shopItem(id)
		if item and not seen[id] then
			seen[id] = true
			table.insert(out, item)
		end
	end
	local rest: { ShopItem } = {}
	for id, item in Progression.ShopCatalog do
		if not seen[id] then
			table.insert(rest, item)
		end
	end
	table.sort(rest, function(a: ShopItem, b: ShopItem): boolean
		return a.id < b.id
	end)
	for _, item in rest do
		table.insert(out, item)
	end
	return out
end

local function itemsFor(tab: string): { ShopItem }
	local out: { ShopItem } = {}
	for _, item in orderedItems() do
		if tab == "All" or (tab == "Tracers" and item.kind == "Tracer") or (tab == "Gadgets" and item.kind == "Gadget") then
			table.insert(out, item)
		end
	end
	return out
end

local function dailyReadyAt(): number?
	local value = player:GetAttribute("DailyReadyAt")
	if typeof(value) == "number" and value == value then
		return value
	end
	return nil -- profile not loaded yet
end

local function isDailyReady(): boolean
	local readyAt = dailyReadyAt()
	return readyAt ~= nil and readyAt <= workspace:GetServerTimeNow()
end

-- Visual helpers --------------------------------------------------------------------------------

local function creditGlyph(parent: Instance, size: number, position: UDim2?, anchor: Vector2?, layoutOrder: number?): GuiObject
	local id = Kit.iconId(CREDIT_ICON_KEY)
	if id ~= "" then
		local image: ImageLabel = Kit.new("ImageLabel", {
			Name = "CreditIcon",
			Size = UDim2.fromOffset(size, size),
			Position = position or UDim2.new(),
			AnchorPoint = anchor or Vector2.zero,
			BackgroundTransparency = 1,
			Image = id,
			ImageColor3 = CREDIT_COLOR,
			ScaleType = Enum.ScaleType.Fit,
			LayoutOrder = layoutOrder or 0,
			ZIndex = 1,
		}, parent)
		return image
	end
	local holder: Frame = Kit.new("Frame", {
		Name = "CreditIcon",
		Size = UDim2.fromOffset(size, size),
		Position = position or UDim2.new(),
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		LayoutOrder = layoutOrder or 0,
		ZIndex = 1,
	}, parent)
	local chip: Frame = Kit.new("Frame", {
		Name = "Chip",
		Size = UDim2.fromScale(0.66, 0.66),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = CREDIT_COLOR,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, holder)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.2, 0) }, chip)
	Kit.new("Frame", {
		Name = "Core",
		Size = UDim2.fromScale(0.4, 0.4),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = CREDIT_CORE,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, chip)
	return holder
end

-- Currency chip + amount, laid out left to right (or right-aligned).
local function priceRow(parent: Instance, size: UDim2, position: UDim2, anchor: Vector2?, textSize: number, alignRight: boolean, name: string?): PriceRow
	local frame: Frame = Kit.new("Frame", {
		Name = name or "Price",
		Size = size,
		Position = position,
		AnchorPoint = anchor or Vector2.zero,
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, parent)
	Kit.list(frame, Enum.FillDirection.Horizontal, 4, if alignRight then Enum.HorizontalAlignment.Right else Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	local glyph = creditGlyph(frame, textSize, nil, nil, 1)
	local label: TextLabel = Kit.new("TextLabel", {
		Name = "Amount",
		Text = "0",
		Size = UDim2.fromScale(0, 1),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundTransparency = 1,
		Font = FONTS.Heavy,
		TextSize = textSize,
		TextColor3 = COLORS.Text,
		LayoutOrder = 2,
		ZIndex = 1,
	}, frame)
	return { frame = frame, label = label, glyph = glyph }
end

-- "GADGET  //  RARE" with the rarity in its colour (RichText).
local function kindLine(item: ShopItem): string
	local kind = KIND_LABEL[item.kind] or string.upper(item.kind)
	local color = RARITY_COLORS[item.rarity]
	if color == nil then
		return kind
	end
	return string.format('%s  //  <font color="#%s">%s</font>', kind, color:ToHex(), string.upper(item.rarity))
end

-- Item art inside `host` (replaces the previous one): a glowing beam in the tracer's colour, or
-- the gadget's icon (initials until a sprite is uploaded).
local function preview(host: Instance, item: ShopItem, big: boolean)
	local old = host:FindFirstChild("Art")
	if old then
		old:Destroy()
	end
	local art: Frame = Kit.new("Frame", {
		Name = "Art",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, host)
	if item.kind == "Tracer" then
		local color = item.color or COLORS.Text
		local core = if big then 6 else 3
		local layers = {
			{ thickness = core * 4, transparency = 0.82 },
			{ thickness = core * 2, transparency = 0.55 },
			{ thickness = core, transparency = 0 },
		}
		for index, spec in layers do
			local beam: Frame = Kit.new("Frame", {
				Name = "Beam" .. index,
				Size = UDim2.new(0.74, 0, 0, spec.thickness),
				Position = UDim2.fromScale(0.5, 0.5),
				AnchorPoint = Vector2.new(0.5, 0.5),
				Rotation = -12,
				BackgroundColor3 = color,
				BackgroundTransparency = spec.transparency,
				BorderSizePixel = 0,
				ZIndex = index,
			}, art)
			Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, beam)
		end
	else
		local key = if Kit.iconId(item.icon) ~= "" then item.icon else item.id
		local size = if big then 72 else 30
		Kit.icon(art, key, UDim2.fromOffset(size, size), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), { name = "Icon" })
	end
end

-- A check mark from two bars (no font glyph needed).
local function checkMark(parent: Instance, size: number, position: UDim2, color: Color3): Frame
	local box: Frame = Kit.new("Frame", {
		Name = "Check",
		Size = UDim2.fromOffset(size, size),
		Position = position,
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, parent)
	Kit.new("Frame", {
		Name = "Short",
		Size = UDim2.fromScale(0.38, 0.16),
		Position = UDim2.fromScale(0.3, 0.64),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = 45,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, box)
	Kit.new("Frame", {
		Name = "Long",
		Size = UDim2.fromScale(0.74, 0.16),
		Position = UDim2.fromScale(0.62, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Rotation = -50,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, box)
	return box
end

-- Refresh is defined once every piece exists; actions below call it through this slot.
local refresh: () -> () = function() end

local function isShopOpen(): boolean
	local m = modal
	return m ~= nil and m:isOpen()
end

-- Actions ---------------------------------------------------------------------------------------

local function showView(name: string)
	view = name
	if built then
		refs.grid.Visible = name == "Grid"
		refs.gridEmpty.Visible = name == "Grid" and #cards == 0
		refs.details.Visible = name == "Details"
		refs.daily.Visible = name == "Daily"
	end
end

local function showDetails(id: string)
	if Progression.shopItem(id) == nil then
		return
	end
	detailId = id
	showView("Details")
	refresh()
end

local function showGrid()
	detailId = nil
	showView(if currentTab == "Daily" then "Daily" else "Grid")
	refresh()
end

local function addToCart(id: string)
	if inCart(id) or owns(id) or Progression.shopItem(id) == nil then
		return
	end
	if #cart >= Progression.MaxCartItems then
		Kit.toast("Your cart is full.", { tone = "bad" })
		return
	end
	table.insert(cart, id)
	refresh()
end

local function removeFromCart(id: string)
	local index = table.find(cart, id)
	if index then
		table.remove(cart, index)
		refresh()
	end
end

local function equipTracer(id: string)
	local item = Progression.shopItem(id)
	if item == nil or item.kind ~= "Tracer" or not owns(id) or equippedTracer() == id or isEquipPending(id) then
		return
	end
	table.clear(equipPending) -- one tracer at a time
	equipPending[id] = os.clock()
	Net.event("ShopEquip"):FireServer(id)
	refresh()
	task.delay(EQUIP_PENDING_SECONDS + 0.05, refresh) -- falls back to the server's word
end

local function equipGadget(id: string, slot: GadgetSlot)
	if Gadgets.get(id) == nil or not owns(id) or isEquipPending(id) then
		return
	end
	if Gadgets.equippedId(player, slot) == id then
		return
	end
	-- Already in the other slot: LoadoutSystem swaps the two, so the request goes through as is.
	equipPending[id] = os.clock()
	Net.event("LoadoutSelect"):FireServer(slot, id)
	refresh()
	task.delay(EQUIP_PENDING_SECONDS + 0.05, refresh)
end

-- The small button on a card: add / remove from the cart, equip a tracer, or open a gadget's
-- details to choose its slot.
local function cardAction(id: string)
	local item = Progression.shopItem(id)
	if item == nil then
		return
	end
	local status = statusOf(item)
	if status == "Locked" then
		addToCart(id)
	elseif status == "InCart" then
		removeFromCart(id)
	elseif status == "Owned" then
		if item.kind == "Tracer" then
			equipTracer(id)
		else
			showDetails(id)
		end
	end
end

local function startCheckout(ids: { string })
	if isBusy() then
		return
	end
	local list: { string } = {}
	for _, id in ids do
		if Progression.shopItem(id) ~= nil and not owns(id) and table.find(list, id) == nil then
			table.insert(list, id)
		end
	end
	if #list == 0 then
		return
	end
	purchase = { ids = list, total = priceOf(list), state = "confirm", message = "" }
	refresh()
end

-- The shop was closed while the server answered: drop the dialog. The server's own FlowNotice
-- (ShopBought / ShopError) is already toasted by FlowController, so only answers it never sends
-- (the client-side timeout) pass a text here.
local function finishPurchaseClosed(p: Purchase, text: string?, tone: string?)
	if purchase == p then
		purchase = nil
	end
	if text then
		Kit.toast(text, { tone = tone or "normal" })
	end
end

-- Done once every id shows in Owned. Also after the client-side timeout ("error"): a slow answer
-- that lands later still completes the dialog instead of inviting a second buy.
local function checkPurchaseDone()
	local p = purchase
	if p == nil or (p.state ~= "pending" and p.state ~= "error") then
		return
	end
	for _, id in p.ids do
		if not owned[id] then
			return
		end
	end
	p.state = "done"
	p.message = ""
	if not isShopOpen() then
		finishPurchaseClosed(p, nil, nil)
	end
	refresh()
end

local function confirmPurchase()
	local p = purchase
	if p == nil or (p.state ~= "confirm" and p.state ~= "error") then
		return
	end
	if credits() < p.total then
		p.state = "error"
		p.message = "Not enough Credits."
		refresh()
		return
	end
	p.state = "pending"
	p.message = ""
	Net.event("ShopBuy"):FireServer(table.clone(p.ids))
	refresh()
	task.delay(PURCHASE_TIMEOUT, function()
		if purchase == p and p.state == "pending" then
			p.state = "error"
			p.message = "No answer from the server. Nothing is charged unless the items show as owned."
			if not isShopOpen() then
				finishPurchaseClosed(p, "The shop did not answer. Check your Credits and try again.", "bad")
			end
			refresh()
		end
	end)
end

local function closeDialog()
	if isBusy() then
		return
	end
	purchase = nil
	refresh()
end

-- The dialog's right-hand button: BUY / TRY AGAIN, or after a purchase EQUIP NOW / CHOOSE SLOT /
-- CONTINUE.
local function dialogPrimary()
	local p = purchase
	if p == nil then
		return
	end
	if p.state ~= "done" then
		confirmPurchase()
		return
	end
	purchase = nil
	if #p.ids == 1 then
		local id = p.ids[1]
		local item = Progression.shopItem(id)
		if item and item.kind == "Tracer" then
			equipTracer(id)
		elseif item then
			showDetails(id)
			return
		end
	end
	refresh()
end

local function claimDaily()
	if claimPendingAt ~= nil or not isDailyReady() then
		return
	end
	local stamp = os.clock()
	claimPendingAt = stamp
	dailyError = ""
	Net.event("DailyClaim"):FireServer()
	refresh()
	task.delay(CLAIM_TIMEOUT, function()
		if claimPendingAt == stamp then
			claimPendingAt = nil
			dailyError = "NO ANSWER FROM THE SERVER. TRY AGAIN."
			refresh()
		end
	end)
end

-- Grid ------------------------------------------------------------------------------------------

local function buildCard(parent: Instance, item: ShopItem, order: number): Card
	local button = Kit.button(parent, "", {
		name = "Item_" .. item.id,
		size = UDim2.fromOffset(CARD.X, CARD.Y),
		layoutOrder = order,
	})
	local root = button.root
	local well = Kit.panel(root, UDim2.new(1, -12, 0, 40), UDim2.fromOffset(6, 6), nil, {
		name = "PreviewWell",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.5,
	})
	preview(well, item, false)
	local badge = Kit.text(root, "", UDim2.fromOffset(84, 12), UDim2.new(1, -10, 0, 10), Vector2.new(1, 0), {
		name = "Badge",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = RIGHT,
		zIndex = 2,
	})
	Kit.text(root, string.upper(item.displayName), UDim2.new(1, -16, 0, 16), UDim2.fromOffset(8, 50), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 13,
		alignX = LEFT,
		truncate = true,
	})
	Kit.text(root, kindLine(item), UDim2.new(1, -16, 0, 12), UDim2.fromOffset(8, 67), nil, {
		name = "Kind",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		rich = true,
		truncate = true,
	})
	local action = Kit.button(root, "", {
		name = "Action",
		size = UDim2.new(1, -12, 0, 44),
		position = UDim2.new(0, 6, 1, -6),
		anchor = Vector2.new(0, 1),
		textSize = 14,
	})
	-- The price chip sits in the button's centred content row, left of the label.
	local content = action.root:FindFirstChild("Content")
	local glyph = creditGlyph(if content then content else action.root, 14, nil, nil, 0)
	button.Activated:Connect(function()
		showDetails(item.id)
	end)
	action.Activated:Connect(function()
		cardAction(item.id)
	end)
	return { id = item.id, button = button, action = action, glyph = glyph, badge = badge }
end

local function rebuildGrid()
	for _, card in cards do
		card.button:destroy()
	end
	table.clear(cards)
	if currentTab ~= "Daily" then
		for index, item in itemsFor(currentTab) do
			table.insert(cards, buildCard(refs.grid, item, index))
		end
	end
	refs.grid.CanvasPosition = Vector2.zero
end

local function setTab(tab: string)
	currentTab = tab
	detailId = nil
	rebuildGrid()
	showView(if tab == "Daily" then "Daily" else "Grid")
	refresh()
end

-- Build -----------------------------------------------------------------------------------------

local function buildTabs(body: Frame)
	local row: Frame = Kit.new("Frame", {
		Name = "Tabs",
		Size = UDim2.fromOffset(LEFT_W, TAB_H),
		BackgroundTransparency = 1,
		ZIndex = 1,
	}, body)
	Kit.list(row, Enum.FillDirection.Horizontal, 6, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	for index, spec in TABS do
		local tab = Kit.button(row, spec.label, {
			name = "Tab_" .. spec.id,
			size = UDim2.fromOffset(spec.width, TAB_H),
			textSize = 14,
			layoutOrder = index,
		})
		tab.Activated:Connect(function()
			setTab(spec.id)
		end)
		tabButtons[spec.id] = tab
	end
	local dot: Frame = Kit.new("Frame", {
		Name = "ReadyDot",
		Size = UDim2.fromOffset(8, 8),
		Position = UDim2.new(1, -8, 0, 8),
		AnchorPoint = Vector2.new(1, 0),
		BackgroundColor3 = COLORS.Good,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 2,
	}, tabButtons.Daily.root)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
	refs.dailyDot = dot
end

local function buildGrid(body: Frame)
	local grid: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.fromOffset(0, VIEW_Y),
		Size = UDim2.fromOffset(LEFT_W, VIEW_H),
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
	Kit.pad(grid, 3, 0, 3, 6)
	Kit.new("UIGridLayout", {
		CellSize = UDim2.fromOffset(CARD.X, CARD.Y),
		CellPadding = UDim2.fromOffset(CARD_GAP, CARD_GAP),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)
	refs.grid = grid
	refs.gridEmpty = Kit.text(body, "NOTHING IN THIS AISLE YET", UDim2.fromOffset(LEFT_W, 20), UDim2.fromOffset(0, VIEW_Y + 40), nil, {
		name = "GridEmpty",
		font = FONTS.Heavy,
		textSize = 14,
		color = COLORS.Muted,
	})
	refs.gridEmpty.Visible = false
end

local function buildDetails(body: Frame)
	local details: Frame = Kit.new("Frame", {
		Name = "Details",
		Position = UDim2.fromOffset(0, VIEW_Y - 8),
		Size = UDim2.fromOffset(LEFT_W, VIEW_H + 8),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 1,
	}, body)
	refs.details = details

	local back = Kit.button(details, "BACK", { name = "Back", size = UDim2.fromOffset(96, 44), textSize = 14 })
	back.Activated:Connect(showGrid)
	refs.detailRarity = Kit.text(details, "", UDim2.fromOffset(280, 14), UDim2.fromOffset(108, 22), Vector2.new(0, 0.5), {
		name = "Kind",
		font = FONTS.Heavy,
		textSize = 12,
		color = COLORS.Muted,
		alignX = LEFT,
		rich = true,
	})

	local previewBox = Kit.panel(details, UDim2.fromOffset(150, 120), UDim2.fromOffset(0, 52), nil, {
		name = "Preview",
		style = "fill",
		color = COLORS.GraphiteRaised,
	})
	refs.detailPreview = previewBox

	local x = 162
	refs.detailName = Kit.text(details, "", UDim2.new(1, -x, 0, 24), UDim2.fromOffset(x, 52), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = LEFT,
		truncate = true,
	})
	refs.detailDesc = Kit.text(details, "", UDim2.new(1, -x, 0, 60), UDim2.fromOffset(x, 80), nil, {
		name = "Description",
		font = FONTS.Bold,
		textSize = 12,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	refs.detailPrice = priceRow(details, UDim2.new(1, -x, 0, 22), UDim2.fromOffset(x, 146), nil, 18, false, "Price")
	refs.detailStatus = Kit.text(details, "", UDim2.new(1, -x, 0, 16), UDim2.fromOffset(x, 149), nil, {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Muted,
		alignX = LEFT,
	})

	local buttonY = 52 + 120 + 8
	local buyNow = Kit.button(details, "BUY NOW", { name = "BuyNow", size = UDim2.fromOffset(150, 44), position = UDim2.fromOffset(0, buttonY), textSize = 15 })
	buyNow.Activated:Connect(function()
		local id = detailId
		if id then
			startCheckout({ id })
		end
	end)
	refs.detailBuyNow = buyNow

	local primary = Kit.button(details, "ADD TO CART", {
		name = "Primary",
		variant = "primary",
		size = UDim2.fromOffset(LEFT_W - x, 44),
		position = UDim2.fromOffset(x, buttonY),
		textSize = 15,
	})
	primary.Activated:Connect(function()
		local id = detailId
		local item = if id then Progression.shopItem(id) else nil
		if item == nil then
			return
		end
		local status = statusOf(item)
		if status == "Locked" then
			addToCart(item.id)
		elseif status == "InCart" then
			removeFromCart(item.id)
		elseif status == "Owned" and item.kind == "Tracer" then
			equipTracer(item.id)
		end
	end)
	refs.detailPrimary = primary

	-- Owned gadgets: one button per gadget slot instead of EQUIP.
	local slotWidth = (LEFT_W - x - 8) / 2
	local slotButtons: { Button } = {}
	for index, slot in Gadgets.SLOTS do
		local slotButton = Kit.button(details, "EQUIP G" .. index, {
			name = "Equip" .. slot,
			size = UDim2.fromOffset(slotWidth, 44),
			position = UDim2.fromOffset(x + (index - 1) * (slotWidth + 8), buttonY),
			textSize = 14,
		})
		slotButton.Activated:Connect(function()
			local id = detailId
			if id then
				equipGadget(id, slot)
			end
		end)
		slotButtons[index] = slotButton
	end
	refs.detailSlots = slotButtons
end

local function buildDaily(body: Frame)
	local daily = Kit.panel(body, UDim2.fromOffset(LEFT_W, VIEW_H), UDim2.fromOffset(0, VIEW_Y), nil, { name = "Daily" })
	daily.Visible = false
	refs.daily = daily
	Kit.slash(daily, { size = UDim2.fromOffset(22, 22), position = UDim2.fromOffset(14, 24) })
	Kit.text(daily, "DAILY SUPPLIES", UDim2.new(1, -60, 0, 24), UDim2.fromOffset(44, 24), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 20,
		alignX = LEFT,
	})
	Kit.text(daily, string.format("A fresh crate of Credits every %d hours. Spend them in the shop; nothing here costs Robux.", Config.Shop.DailyCooldownHours), UDim2.new(1, -28, 0, 30), UDim2.fromOffset(14, 42), nil, {
		name = "Description",
		font = FONTS.Bold,
		textSize = 12,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	local reward = priceRow(daily, UDim2.new(1, 0, 0, 40), UDim2.new(0.5, 0, 0, 100), Vector2.new(0.5, 0.5), 34, false, "Reward")
	-- Centre the chip + amount pair.
	local layout = reward.frame:FindFirstChildOfClass("UIListLayout")
	if layout then
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	end
	reward.label.Text = "+" .. commas(Progression.DailySupplies.credits)
	refs.dailyStatus = Kit.text(daily, "", UDim2.new(1, -28, 0, 16), UDim2.new(0.5, 0, 0, 140), Vector2.new(0.5, 0.5), {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 14,
	})
	local claim = Kit.button(daily, "CLAIM", {
		name = "Claim",
		variant = "primary",
		size = UDim2.fromOffset(220, 44),
		position = UDim2.new(0.5, 0, 1, -12),
		anchor = Vector2.new(0.5, 1),
	})
	claim.Activated:Connect(claimDaily)
	refs.dailyClaim = claim
end

local function buildCart(body: Frame)
	local panel = Kit.panel(body, UDim2.fromOffset(CART_W, BODY.Y), UDim2.fromOffset(CART_X, 0), nil, { name = "Cart" })
	Kit.slash(panel, { size = UDim2.fromOffset(18, 18), position = UDim2.fromOffset(10, 20) })
	refs.cartTitle = Kit.text(panel, "CART (0)", UDim2.new(1, -44, 0, 20), UDim2.fromOffset(34, 20), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 16,
		alignX = LEFT,
	})
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(6, 38),
		Size = UDim2.new(1, -12, 0, 124),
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
	Kit.list(list, Enum.FillDirection.Vertical, 4)
	refs.cartList = list
	refs.cartEmpty = Kit.text(panel, "Your cart is empty. Tap a price to add an item.", UDim2.new(1, -28, 0, 40), UDim2.new(0.5, 0, 0, 90), Vector2.new(0.5, 0.5), {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 12,
		color = COLORS.Muted,
		wrap = true,
	})
	Kit.new("Frame", {
		Name = "Rule",
		Size = UDim2.new(1, -20, 0, 1),
		Position = UDim2.fromOffset(10, 168),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.7,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, panel)
	Kit.text(panel, "TOTAL", UDim2.fromOffset(70, 16), UDim2.fromOffset(10, 184), Vector2.new(0, 0.5), {
		name = "TotalLabel",
		font = FONTS.Heavy,
		textSize = 13,
		color = COLORS.Muted,
		alignX = LEFT,
	})
	refs.cartTotal = priceRow(panel, UDim2.new(1, -90, 0, 20), UDim2.new(1, -10, 0, 184), Vector2.new(1, 0.5), 16, true, "Total")
	refs.cartBalance = Kit.text(panel, "", UDim2.new(1, -20, 0, 14), UDim2.fromOffset(10, 204), Vector2.new(0, 0.5), {
		name = "Balance",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
	local checkout = Kit.button(panel, "CHECKOUT", {
		name = "Checkout",
		variant = "primary",
		size = UDim2.new(1, -16, 0, 44),
		position = UDim2.new(0.5, 0, 1, -8),
		anchor = Vector2.new(0.5, 1),
	})
	checkout.Activated:Connect(function()
		startCheckout(cart)
	end)
	refs.checkout = checkout
end

local function buildDialog(panel: Frame)
	-- Covers the whole shop panel and swallows taps, so nothing underneath reacts.
	local overlay: TextButton = Kit.new("TextButton", {
		Name = "PurchaseDialog",
		Text = "",
		AutoButtonColor = false,
		Selectable = false,
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = COLORS.Dim,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
		Visible = false,
		ZIndex = 5,
	}, panel)
	refs.dialog = overlay
	local box = Kit.panel(overlay, UDim2.fromOffset(DIALOG.X, DIALOG.Y), UDim2.fromScale(0.5, 0.5), Vector2.new(0.5, 0.5), { name = "Box" })
	refs.dialogSlash = Kit.slash(box, { size = UDim2.fromOffset(20, 20), position = UDim2.fromOffset(12, 22) })
	refs.dialogCheck = checkMark(box, 20, UDim2.fromOffset(12, 22), COLORS.Good)
	refs.dialogTitle = Kit.text(box, "CONFIRM PURCHASE", UDim2.new(1, -60, 0, 24), UDim2.fromOffset(40, 22), Vector2.new(0, 0.5), {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 18,
		alignX = LEFT,
	})
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Position = UDim2.fromOffset(12, 42),
		Size = UDim2.new(1, -24, 0, 92),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = COLORS.Border,
		ScrollBarImageTransparency = 0.4,
		ZIndex = 1,
	}, box)
	Kit.list(list, Enum.FillDirection.Vertical, 2)
	refs.dialogList = list
	Kit.new("Frame", {
		Name = "Rule",
		Size = UDim2.new(1, -24, 0, 1),
		Position = UDim2.fromOffset(12, 140),
		BackgroundColor3 = COLORS.Border,
		BackgroundTransparency = 0.7,
		BorderSizePixel = 0,
		ZIndex = 1,
	}, box)
	refs.dialogTotalLabel = Kit.text(box, "TOTAL", UDim2.fromOffset(120, 18), UDim2.fromOffset(12, 154), Vector2.new(0, 0.5), {
		name = "TotalLabel",
		font = FONTS.Heavy,
		textSize = 14,
		color = COLORS.Muted,
		alignX = LEFT,
	})
	refs.dialogTotal = priceRow(box, UDim2.new(1, -150, 0, 20), UDim2.new(1, -12, 0, 154), Vector2.new(1, 0.5), 17, true, "Total")
	refs.dialogBalance = Kit.text(box, "", UDim2.new(1, -24, 0, 14), UDim2.fromOffset(12, 174), Vector2.new(0, 0.5), {
		name = "Balance",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Muted,
		alignX = LEFT,
	})
	refs.dialogMessage = Kit.text(box, "", UDim2.new(1, -24, 0, 26), UDim2.fromOffset(12, 182), nil, {
		name = "Message",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Bad,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	local cancel = Kit.button(box, "CANCEL", {
		name = "Cancel",
		size = UDim2.fromOffset(170, 44),
		position = UDim2.new(0, 12, 1, -10),
		anchor = Vector2.new(0, 1),
		textSize = 15,
	})
	cancel.Activated:Connect(closeDialog)
	refs.dialogCancel = cancel
	local buy = Kit.button(box, "BUY", {
		name = "Confirm",
		variant = "primary",
		size = UDim2.fromOffset(DIALOG.X - 24 - 170 - 10, 44),
		position = UDim2.new(1, -12, 1, -10),
		anchor = Vector2.new(1, 1),
		textSize = 15,
	})
	buy.Activated:Connect(dialogPrimary)
	refs.dialogBuy = buy
end

-- Refresh ---------------------------------------------------------------------------------------

local function refreshCard(card: Card)
	local item = Progression.shopItem(card.id)
	if item == nil then
		return
	end
	local status = statusOf(item)
	local action = card.action
	local badge = ""
	local badgeColor = COLORS.Muted
	card.glyph.Visible = false
	action:setPrimary(false)
	action:setSelected(false)
	if status == "Equipped" then
		badge, badgeColor = "EQUIPPED", COLORS.Good
		action:setLabel("EQUIPPED")
		action:setEnabled(false)
	elseif status == "Equipping" then
		badge = "OWNED"
		action:setLabel("EQUIPPING")
		action:setEnabled(false)
	elseif status == "Owned" then
		badge = "OWNED"
		action:setLabel("EQUIP")
		action:setEnabled(not isBusy())
	elseif status == "InCart" then
		badge, badgeColor = "IN CART", COLORS.Text
		action:setLabel("IN CART")
		action:setSelected(true)
		action:setEnabled(not isBusy())
	else
		action:setLabel(commas(item.price))
		card.glyph.Visible = true
		action:setEnabled(not isBusy())
	end
	card.badge.Text = badge
	card.badge.TextColor3 = badgeColor
	card.button:setSelected(status == "InCart")
end

local function refreshCart()
	local signature = table.concat(cart, ",")
	if signature ~= cartSignature then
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
				local row = Kit.panel(list, UDim2.new(1, -SCROLLBAR - 2, 0, CART_ROW_H), UDim2.new(), nil, {
					name = "Row_" .. id,
					style = "fill",
					color = COLORS.GraphiteRaised,
					sliceScale = 0.5,
					layoutOrder = index,
				})
				Kit.text(row, string.upper(item.displayName), UDim2.new(1, -60, 0, 16), UDim2.fromOffset(8, 5), nil, {
					name = "ItemName",
					font = FONTS.Heavy,
					textSize = 12,
					alignX = LEFT,
					truncate = true,
				})
				local price = priceRow(row, UDim2.new(1, -60, 0, 14), UDim2.fromOffset(8, 24), nil, 12, false, "Price")
				price.label.Text = commas(item.price)
				local remove = Kit.button(row, "", {
					name = "Remove",
					icon = "exit",
					size = UDim2.fromOffset(44, 44),
					position = UDim2.new(1, 0, 0.5, 0),
					anchor = Vector2.new(1, 0.5),
				})
				if remove.icon == nil then
					remove:setLabel("X")
				end
				remove.Activated:Connect(function()
					removeFromCart(id)
				end)
			end
		end
	end
	local total = priceOf(cart)
	local balance = credits()
	local busy = isBusy()
	refs.cartTitle.Text = string.format("CART (%d)", #cart)
	refs.cartEmpty.Visible = #cart == 0
	refs.cartTotal.label.Text = commas(total)
	local balanceLabel: TextLabel = refs.cartBalance
	if #cart == 0 then
		balanceLabel.Text = ""
	elseif total > balance then
		balanceLabel.Text = "NEED " .. commas(total - balance) .. " MORE CREDITS"
		balanceLabel.TextColor3 = COLORS.Bad
	else
		balanceLabel.Text = "BALANCE AFTER  " .. commas(balance - total)
		balanceLabel.TextColor3 = COLORS.Muted
	end
	local checkout: Button = refs.checkout
	checkout:setEnabled(#cart > 0 and total <= balance and not busy)
end

local function refreshDetails()
	local id = detailId
	local item = if id then Progression.shopItem(id) else nil
	if item == nil then
		return
	end
	if detailShown ~= item.id then
		detailShown = item.id
		preview(refs.detailPreview, item, true)
		refs.detailName.Text = string.upper(item.displayName)
		refs.detailRarity.Text = kindLine(item)
		refs.detailDesc.Text = item.description
	end
	local status = statusOf(item)
	local busy = isBusy()
	local primary: Button = refs.detailPrimary
	local buyNow: Button = refs.detailBuyNow
	local slots: { Button } = refs.detailSlots
	local price: PriceRow = refs.detailPrice
	local statusLabel: TextLabel = refs.detailStatus

	local forSale = status == "Locked" or status == "InCart"
	price.frame.Visible = forSale
	price.label.Text = commas(item.price)
	price.label.TextColor3 = if forSale and item.price > credits() then COLORS.Bad else COLORS.Text
	statusLabel.Visible = not forSale
	buyNow.root.Visible = forSale
	buyNow:setEnabled(forSale and not busy)
	local gadgetSlots = not forSale and item.kind == "Gadget"
	primary.root.Visible = not gadgetSlots
	for _, slotButton in slots do
		slotButton.root.Visible = gadgetSlots
	end

	if status == "Locked" then
		primary:setLabel("ADD TO CART")
		primary:setPrimary(true)
		primary:setSelected(false)
		primary:setEnabled(not busy)
	elseif status == "InCart" then
		primary:setLabel("REMOVE FROM CART")
		primary:setPrimary(false)
		primary:setSelected(true)
		primary:setEnabled(not busy)
	elseif gadgetSlots then
		local holder = Gadgets.slotOf(player, item.id)
		if holder then
			statusLabel.Text = "EQUIPPED IN " .. (if holder == "Gadget1" then "GADGET 1" else "GADGET 2")
			statusLabel.TextColor3 = COLORS.Good
		else
			statusLabel.Text = "OWNED  //  PICK A GADGET SLOT"
			statusLabel.TextColor3 = COLORS.Muted
		end
		local pending = isEquipPending(item.id)
		for index, slot in Gadgets.SLOTS do
			local slotButton = slots[index]
			if slotButton then
				local here = holder == slot
				-- "IN GADGET 1" is wider than the 115-px button; the status line names the slot.
				-- Moving it to the other slot is allowed: LoadoutSystem swaps the two.
				slotButton:setLabel(if here then "EQUIPPED" elseif pending then "EQUIPPING" else "EQUIP G" .. index)
				slotButton:setSelected(here)
				slotButton:setEnabled(not here and not pending and Gadgets.get(item.id) ~= nil)
			end
		end
	else
		-- An owned tracer.
		primary:setSelected(false)
		if status == "Equipped" then
			statusLabel.Text = "EQUIPPED"
			statusLabel.TextColor3 = COLORS.Good
			primary:setLabel("EQUIPPED")
			primary:setPrimary(false)
			primary:setEnabled(false)
		elseif status == "Equipping" then
			statusLabel.Text = "OWNED"
			statusLabel.TextColor3 = COLORS.Muted
			primary:setLabel("EQUIPPING")
			primary:setPrimary(false)
			primary:setEnabled(false)
		else
			statusLabel.Text = "OWNED"
			statusLabel.TextColor3 = COLORS.Muted
			primary:setLabel("EQUIP")
			primary:setPrimary(true)
			primary:setEnabled(true)
		end
	end
end

local function refreshDaily()
	local claim: Button = refs.dailyClaim
	local statusLabel: TextLabel = refs.dailyStatus
	local readyAt = dailyReadyAt()
	if readyAt == nil then
		statusLabel.Text = "LOADING YOUR PROFILE"
		statusLabel.TextColor3 = COLORS.Muted
		claim:setLabel("CLAIM")
		claim:setPrimary(true)
		claim:setEnabled(false)
		return
	end
	local left = readyAt - workspace:GetServerTimeNow()
	if claimPendingAt ~= nil then
		statusLabel.Text = "OPENING THE CRATE..."
		statusLabel.TextColor3 = COLORS.Muted
		claim:setLabel("CLAIMING")
		claim:setPrimary(true)
		claim:setEnabled(false)
	elseif left <= 0 then
		statusLabel.Text = if dailyError ~= "" then dailyError else "READY TO CLAIM"
		statusLabel.TextColor3 = if dailyError ~= "" then COLORS.Bad else COLORS.Good
		claim:setLabel("CLAIM")
		claim:setPrimary(true)
		claim:setEnabled(true)
	else
		statusLabel.Text = "NEXT SUPPLY IN " .. formatLong(left)
		statusLabel.TextColor3 = COLORS.Text
		claim:setLabel("CLAIMED")
		claim:setPrimary(false)
		claim:setEnabled(false)
	end
end

local function renderDialog()
	local overlay: TextButton = refs.dialog
	local p = purchase
	if p == nil then
		overlay.Visible = false
		return
	end
	overlay.Visible = true
	local done = p.state == "done"
	local balance = credits()

	local list: ScrollingFrame = refs.dialogList
	for _, child in list:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, id in p.ids do
		local item = Progression.shopItem(id)
		local row: Frame = Kit.new("Frame", {
			Name = "Row_" .. id,
			Size = UDim2.new(1, -SCROLLBAR - 2, 0, 22),
			BackgroundTransparency = 1,
			LayoutOrder = index,
			ZIndex = 1,
		}, list)
		Kit.text(row, string.upper(if item then item.displayName else id), UDim2.new(1, -110, 1, 0), UDim2.new(), nil, {
			name = "ItemName",
			font = FONTS.Heavy,
			textSize = 13,
			alignX = LEFT,
			truncate = true,
		})
		if done then
			Kit.text(row, "UNLOCKED", UDim2.fromOffset(100, 22), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), {
				name = "State",
				font = FONTS.Heavy,
				textSize = 12,
				color = COLORS.Good,
				alignX = RIGHT,
			})
		else
			local price = priceRow(row, UDim2.fromOffset(100, 22), UDim2.new(1, 0, 0, 0), Vector2.new(1, 0), 13, true, "Price")
			price.label.Text = commas(if item then item.price else 0)
		end
	end

	refs.dialogCheck.Visible = done
	refs.dialogSlash.Visible = not done
	refs.dialogTitle.Text = if done then "PURCHASE COMPLETE" elseif p.state == "pending" then "BUYING..." else "CONFIRM PURCHASE"
	refs.dialogTotalLabel.Text = if done then "SPENT" else "TOTAL"
	refs.dialogTotal.label.Text = commas(p.total)
	local balanceLabel: TextLabel = refs.dialogBalance
	if done then
		balanceLabel.Text = "BALANCE  " .. commas(balance) .. " CREDITS"
		balanceLabel.TextColor3 = COLORS.Muted
	elseif p.total > balance then
		balanceLabel.Text = "NOT ENOUGH CREDITS  //  YOU HAVE " .. commas(balance)
		balanceLabel.TextColor3 = COLORS.Bad
	else
		balanceLabel.Text = "PAID IN CREDITS  //  BALANCE AFTER " .. commas(balance - p.total)
		balanceLabel.TextColor3 = COLORS.Muted
	end
	refs.dialogMessage.Text = if p.state == "error" then p.message else ""

	local cancel: Button = refs.dialogCancel
	local buy: Button = refs.dialogBuy
	if done then
		cancel:setLabel("CLOSE")
		cancel:setEnabled(true)
		local single = if #p.ids == 1 then Progression.shopItem(p.ids[1]) else nil
		buy:setLabel(if single and single.kind == "Tracer" then "EQUIP NOW" elseif single then "CHOOSE SLOT" else "CONTINUE")
		buy:setEnabled(true)
	elseif p.state == "pending" then
		cancel:setLabel("CANCEL")
		cancel:setEnabled(false)
		buy:setLabel("BUYING")
		buy:setEnabled(false)
	else
		cancel:setLabel("CANCEL")
		cancel:setEnabled(true)
		buy:setLabel(if p.state == "error" then "TRY AGAIN" else "BUY")
		buy:setEnabled(p.total <= balance)
	end
end

local function refreshTabs()
	for id, tab in tabButtons do
		tab:setSelected(id == currentTab)
	end
	refs.dailyDot.Visible = isDailyReady() and claimPendingAt == nil
end

-- Bought items leave the cart; so do ids the catalog no longer has.
local function pruneCart()
	for index = #cart, 1, -1 do
		local id = cart[index]
		if Progression.shopItem(id) == nil or owns(id) then
			table.remove(cart, index)
		end
	end
end

refresh = function()
	if not built then
		return
	end
	pruneCart()
	refs.creditsLabel.Text = commas(credits())
	for _, card in cards do
		refreshCard(card)
	end
	refreshCart()
	refreshDetails()
	refreshDaily()
	refreshTabs()
	renderDialog()
	refs.gridEmpty.Visible = view == "Grid" and #cards == 0
end

-- Server answers --------------------------------------------------------------------------------

local function mentions(text: string, words: { string }): boolean
	for _, word in words do
		if string.find(text, word, 1, true) then
			return true
		end
	end
	return false
end

local ERROR_WORDS = { "error", "fail", "denied", "reject", "insufficient", "invalid", "notenough", "cannot", "unavailable" }

local function onNotice(kind: any, text: any)
	if typeof(kind) ~= "string" then
		return
	end
	local lower = string.lower((string.gsub(kind, "[^%w]", "")))
	local message = if typeof(text) == "string" then text else ""
	local isError = mentions(lower, ERROR_WORDS)
	-- ShopEquipError / LoadoutError answer an equip, never a purchase.
	local isEquip = mentions(lower, { "equip", "loadout" })
	if isEquip then
		if isError and next(equipPending) ~= nil then
			table.clear(equipPending)
			refresh()
		end
		return
	end
	local p = purchase
	if p and p.state == "pending" and (mentions(lower, { "shop", "purchase", "buy" }) or lower == "error") then
		if isError then
			p.state = "error"
			p.message = if message ~= "" then message else "The purchase did not go through."
			if not isShopOpen() then
				finishPurchaseClosed(p, nil, nil) -- FlowController already toasted the notice
			end
			refresh()
		else
			task.defer(checkPurchaseDone) -- success notices may arrive before Owned replicates
		end
	end
	if claimPendingAt ~= nil and isError and (mentions(lower, { "daily", "supply", "supplies", "claim" }) or lower == "error") then
		claimPendingAt = nil
		dailyError = if message ~= "" then string.upper(message) else "COULD NOT CLAIM. TRY AGAIN."
		refresh()
	end
end

local function onAttribute(name: string)
	if name == "Owned" then
		owned = readOwned()
		checkPurchaseDone()
	elseif name == "Tracer" or name == "Equipped_Gadget1" or name == "Equipped_Gadget2" then
		table.clear(equipPending) -- the server answered
	elseif name == "DailyReadyAt" then
		-- The server answered (its DailyClaimed notice is toasted by FlowController).
		claimPendingAt = nil
		dailyError = ""
	end
	refresh()
end

-- Open / close ----------------------------------------------------------------------------------

-- Runs after the camera scripts every frame while open, so a first-person lock can't trap the
-- cursor under the shop.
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
		refreshDaily()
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

local function onModalClosed()
	local reason = closeReason or "external"
	stopTicker()
	unbindMouse()
	-- A dialog that is not waiting on the server goes away with the shop.
	local p = purchase
	if p and p.state ~= "pending" then
		purchase = nil
	end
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
	local m = Kit.modal("BlacklineShop", {
		title = "SHOP  //  STORE",
		size = MODAL_SIZE,
		closable = false, -- our own close button, so a player's close can be told from code's
		dismissOnDim = false,
		exclusive = false, -- sits over HQ or the loadout editor without closing them
		displayOrder = DISPLAY_ORDER,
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
	m.dim.Activated:Connect(function()
		if not isBusy() then
			closeWith("user")
		end
	end)

	local pill = Kit.panel(panel, UDim2.fromOffset(162, 32), UDim2.new(1, -56, 0, 26), Vector2.new(1, 0.5), {
		name = "Credits",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.5,
	})
	creditGlyph(pill, 18, UDim2.new(0, 10, 0.5, 0), Vector2.new(0, 0.5))
	refs.creditsLabel = Kit.text(pill, "0", UDim2.fromOffset(76, 20), UDim2.new(0, 34, 0.5, 0), Vector2.new(0, 0.5), {
		name = "Amount",
		font = FONTS.Heavy,
		textSize = 17,
		alignX = LEFT,
	})
	Kit.text(pill, "CREDITS", UDim2.fromOffset(46, 12), UDim2.new(1, -8, 0.5, 0), Vector2.new(1, 0.5), {
		name = "Unit",
		font = FONTS.Heavy,
		textSize = 9,
		color = COLORS.Muted,
		alignX = RIGHT,
	})

	buildTabs(body)
	buildGrid(body)
	buildDetails(body)
	buildDaily(body)
	buildCart(body)
	buildDialog(panel)

	m.Closed:Connect(onModalClosed)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	for _, name in { "Credits", "Owned", "Tracer", "Equipped_Gadget1", "Equipped_Gadget2", "DailyReadyAt", "ProfileLoaded" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			onAttribute(name)
		end)
	end
	owned = readOwned()
	built = true
	rebuildGrid()
	showView(view)
end

-- API -------------------------------------------------------------------------------------------

export type OpenOptions = {
	item: string?, -- open this item's details
	onClosed: ((reason: string) -> ())?, -- runs once when the shop next closes
}

function ShopScreen.open(tab: string?, opts: OpenOptions?)
	build()
	local m = modal
	if m == nil then
		return
	end
	local o: OpenOptions = opts or {}
	local callback = o.onClosed
	if callback then
		table.insert(closeCallbacks, callback)
	end
	owned = readOwned()
	local focusId = o.item
	local focus = if focusId then Progression.shopItem(focusId) else nil
	local target = normalizeTab(tab)
	if target == nil then
		target = if focus and focus.kind == "Gadget" then "Gadgets" elseif focus then "Tracers" elseif m:isOpen() then currentTab else "All"
	end
	if target ~= currentTab or not m:isOpen() then
		setTab(target :: string)
	end
	if focus then
		showDetails(focus.id)
	end
	if not m:isOpen() then
		m:open()
		bindMouse()
		startTicker()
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
	return isShopOpen()
end

-- True when the item is free or in the server's Owned list (fresh read, works before the first open).
function ShopScreen.isOwned(id: string): boolean
	return Progression.owns(readOwned(), id)
end

-- True when the daily crate can be claimed now (false until the profile has loaded).
function ShopScreen.dailyReady(): boolean
	return isDailyReady()
end

return ShopScreen
