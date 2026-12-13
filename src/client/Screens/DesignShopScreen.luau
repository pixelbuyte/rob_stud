--!strict
-- BLACKLINE DESIGN SHOP (client screen; docs/blackline/DESIGN_SHOP.md). REAL Roblox catalog clothing
-- and UGC accessories: browse, try on a 3D preview of your own avatar, wear (kept on your character
-- in HQ and in matches) and buy with Robux through Roblox's own purchase window. The game never sells
-- Robux, never charges anything itself and never grants an item; every price, name, creator and
-- LIMITED flag shown is what the catalog returned (no invented rarity, ratings or popularity).
--
-- One Kit.modal ("// DESIGN SHOP"), laid out in base pixels and scaled to the screen like the Armory:
--   * top bar: the player chip (headshot, display name, @name; games can't read a Robux balance, so
--     none is shown) and close;
--   * tabs: FEATURED (Config.DesignShop.Featured searches) / CLOTHING (classic + layered) /
--     UGC ACCESSORIES (hats, hair, face, neck, shoulder, front, back, waist, shoes) / MY CART (n);
--   * left: search box + a grid of item cards (thumbnail, name, price or OFFSALE / FREE, LIMITED,
--     WORN, OWNED); more pages load as the grid scrolls to its end. MY CART lists the cart instead,
--     with TRY ALL ON and BUY CART;
--   * centre: the avatar on a neon podium (DesignShop/AvatarPreview): drag to rotate, ROTATE, ZOOM,
--     RESET, TRY ON (preview only), "PREVIEW: <item>", CLEAR TRY-ON and TAKE OFF ALL;
--   * right: big image, name, type chips, creator, price, description, BUY NOW - <price> (green),
--     ADD TO CART (orange), WEAR / TAKE OFF, and the cart summary.
--
-- Server traffic
--   DesignOutfitSet(assetIds)  WEAR / TAKE OFF / TAKE OFF ALL (Systems/OutfitSystem validates and saves;
--                              answers FlowNotice OutfitSaved / OutfitError). The worn list is the
--                              DesignOutfit attribute (DataService mirror).
--   DesignCartBuy(assetIds)    BUY CART with two or more items (PromptBulkPurchase is server-only);
--                              a CartError FlowNotice says when it couldn't open.
--   BUY NOW (and a one-item cart) calls MarketplaceService:PromptPurchase on the client. Ownership:
--   PromptPurchaseFinished / PromptBulkPurchaseFinished and PlayerOwnsAsset (cached, DesignShop/Catalog).
--
-- Open / close follow the Armory: opening clears held fire and aim and frees the mouse; it closes on a
-- FlowState change, a phase change during a session, death, a respawn or the drone taking over.
--
-- API
--   DesignShopScreen.open(tab?)   "Featured" | "Clothing" | "Accessories" | "Cart" (case ignored)
--   DesignShopScreen.close() / show() / hide() / isOpen()
--   DesignShopScreen.Opened, DesignShopScreen.Closed(reason: "user" | "external")

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local State = require(Shared.State)
local DesignOutfit = require(Shared.DesignOutfit)
local SignalModule = require(Shared.Util.Signal)
local Kit = require(script.Parent.Parent.UI.Kit)
local Catalog = require(script.Parent.DesignShop.Catalog)
local AvatarPreview = require(script.Parent.DesignShop.AvatarPreview)

type Button = Kit.Button
type Modal = Kit.Modal
type Item = Catalog.Item
type Feed = Catalog.Feed

local SETTINGS = Config.DesignShop
local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left
local RIGHT = Enum.TextXAlignment.Right

local DesignShopScreen = {}
DesignShopScreen.Opened = SignalModule.new()
DesignShopScreen.Closed = SignalModule.new() -- (reason: "user" | "external")

-- Look and layout (base pixels before Kit's scale) -------------------------------------------------

local PURPLE = Color3.fromRGB(176, 92, 255)
local TEAL = Color3.fromRGB(63, 228, 224)
local GREEN = Color3.fromRGB(46, 184, 92)
local LIMITED_GREEN = Color3.fromRGB(40, 150, 80)
local PRICE_COLOR = Color3.fromRGB(120, 230, 150)

local PANEL = Vector2.new(760, 400)
local FILL: Kit.ScaleFill = { width = 0.9, compactWidth = 0.98 }
local BODY_W = PANEL.X - 28
local BODY_H = PANEL.Y - 64
local TAB_H = 40
local CONTENT_Y = 48
local CONTENT_H = BODY_H - CONTENT_Y
local LEFT_W = 226
local PREVIEW_X = LEFT_W + 8
local PREVIEW_W = 272
local DETAIL_X = PREVIEW_X + PREVIEW_W + 8
local DETAIL_W = BODY_W - DETAIL_X
local SEARCH_H = 44
local GRID_Y = SEARCH_H + 6
local STATUS_H = 16
local GRID_H = CONTENT_H - GRID_Y - STATUS_H - 2
local CELL = Vector2.new(68, 96)
local SCROLLBAR = 4
local DISPLAY_ORDER = 36 -- over the Armory (35)

-- Client-side waits (not gameplay tuning; the server decides every result).
local WEAR_TIMEOUT = 8
local OWNERSHIP_RECHECK = 2.5
local TICK_SECONDS = 0.5
local MOUSE_STEP = "BlacklineDesignShopMouse"

type TabId = "Featured" | "Clothing" | "Accessories" | "Cart"
type TabSpec = { id: TabId, label: string, width: number }
local TABS: { TabSpec } = {
	{ id = "Featured", label = "FEATURED", width = 104 },
	{ id = "Clothing", label = "CLOTHING", width = 104 },
	{ id = "Accessories", label = "UGC ACCESSORIES", width = 152 },
	{ id = "Cart", label = "MY CART (0)", width = 120 },
}
local TAB_ALIASES: { [string]: TabId } = {
	featured = "Featured",
	designshop = "Featured",
	shop = "Featured",
	clothing = "Clothing",
	clothes = "Clothing",
	accessories = "Accessories",
	ugc = "Accessories",
	ugcaccessories = "Accessories",
	cart = "Cart",
	mycart = "Cart",
}

-- State -------------------------------------------------------------------------------------------

type Card = {
	item: Item,
	button: Button,
	price: TextLabel,
	worn: Frame,
	owned: Frame,
}

local built = false
local modal: Modal? = nil
local refs: { [string]: any } = {}
local tabButtons: { [TabId]: Button } = {}
local cards: { Card } = {}
local cardFeed: Feed? = nil
local currentTab: TabId = "Featured"
local lastItemTab: TabId = "Featured"
local searchText = ""
local feed: Feed? = nil
local selected: Item? = nil
local cart: { Item } = {}
local tryOn: { Item } = {}
local wearPendingAt: number? = nil
local cartCooldownUntil = 0
local closeReason: string? = nil
local tickConn: RBXScriptConnection? = nil
local mouseBound = false
local preview: AvatarPreview.View? = nil
local watchers: { RBXScriptConnection } = {}
local watcherCleanups: { () -> () } = {}

local function normalizeTab(tab: string?): TabId?
	if typeof(tab) ~= "string" then
		return nil
	end
	return TAB_ALIASES[string.lower((string.gsub(tab, "[^%w]", "")))]
end

local function isOpen(): boolean
	local m = modal
	return m ~= nil and m:isOpen()
end

local function controllerModule(name: string): any
	local controllers = script.Parent.Parent:FindFirstChild("Controllers")
	local module = if controllers then controllers:FindFirstChild(name) else nil
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and typeof(result) == "table" then
			return result
		end
	end
	return nil
end

local function clearInput()
	local input = controllerModule("InputController")
	if input and typeof(input.clear) == "function" then
		input.clear()
	end
end

local function droneActive(): boolean
	local input = controllerModule("InputController")
	if input and typeof(input.mode) == "function" then
		local ok, mode = pcall(input.mode)
		return ok and mode ~= nil and mode ~= "Foot"
	end
	return false
end

-- The worn list (DataService mirrors profile.outfit as a comma list).
local function wornIds(): { number }
	local raw = player:GetAttribute("DesignOutfit")
	local list: { number } = {}
	if typeof(raw) == "string" and raw ~= "" then
		for _, part in string.split(raw, ",") do
			local id = tonumber(part)
			if id then
				table.insert(list, id)
			end
		end
	end
	return list
end

local function isWorn(id: number): boolean
	return table.find(wornIds(), id) ~= nil
end

local function cartIndex(id: number): number?
	for index, item in cart do
		if item.id == id then
			return index
		end
	end
	return nil
end

local function tryIndex(id: number): number?
	for index, item in tryOn do
		if item.id == id then
			return index
		end
	end
	return nil
end

local function wearPending(): boolean
	local at = wearPendingAt
	return at ~= nil and os.clock() - at < WEAR_TIMEOUT
end

local function tryOnItems(): { DesignOutfit.Item }
	local list: { DesignOutfit.Item } = {}
	for _, item in tryOn do
		table.insert(list, { id = item.id, assetTypeId = item.assetTypeId })
	end
	return list
end

local function cartTotal(): (number, number)
	local total, count = 0, 0
	for _, item in cart do
		if Catalog.buyable(item) and Catalog.cachedOwns(item.id) ~= true then
			total += item.price or 0
			count += 1
		end
	end
	return total, count
end

local function typeChips(item: Item): { string }
	local info = DesignOutfit.info(item.assetTypeId)
	local chips: { string } = {}
	if info then
		table.insert(chips, info.label)
		table.insert(chips, if info.layered then "LAYERED CLOTHING" elseif info.group == "Clothing" then "CLASSIC CLOTHING" else "ACCESSORY")
	end
	if item.limited then
		table.insert(chips, "LIMITED")
	end
	return chips
end

local refresh: () -> () = function() end
local rebuildPreview: () -> () = function() end

-- Specs per tab ------------------------------------------------------------------------------------

local function specsFor(tab: TabId, keyword: string): { Catalog.Spec }
	if keyword ~= "" then
		local types: { string } = if tab == "Clothing" then SETTINGS.ClothingAssetTypes elseif tab == "Accessories" then SETTINGS.AccessoryAssetTypes else {}
		return { { Keyword = keyword, AssetTypes = types } }
	end
	if tab == "Clothing" then
		return { { Keyword = "", AssetTypes = SETTINGS.ClothingAssetTypes } }
	elseif tab == "Accessories" then
		return { { Keyword = "", AssetTypes = SETTINGS.AccessoryAssetTypes } }
	end
	local list: { Catalog.Spec } = {}
	for _, entry in SETTINGS.Featured do
		local e: any = entry
		table.insert(list, {
			Keyword = if typeof(e.Keyword) == "string" then e.Keyword else "",
			Category = if typeof(e.Category) == "string" then e.Category else nil,
			Sort = if typeof(e.Sort) == "string" then e.Sort else nil,
			AssetTypes = if typeof(e.AssetTypes) == "table" then e.AssetTypes else {},
		})
	end
	return list
end

-- Actions -----------------------------------------------------------------------------------------

local function selectItem(item: Item?)
	selected = item
	if item then
		Catalog.details(item, function()
			if selected == item then
				refresh()
			end
		end)
		Catalog.owns(item.id, function()
			refresh()
		end)
	end
	refresh()
end

local function toggleTryOn()
	local item = selected
	if item == nil then
		return
	end
	local index = tryIndex(item.id)
	if index then
		table.remove(tryOn, index)
	else
		if #tryOn >= SETTINGS.MaxOutfitItems then
			Kit.toast("YOU CAN TRY " .. SETTINGS.MaxOutfitItems .. " ITEMS AT ONCE", { tone = "bad" })
			return
		end
		table.insert(tryOn, item)
	end
	rebuildPreview()
	refresh()
end

local function clearTryOn()
	if #tryOn == 0 then
		return
	end
	table.clear(tryOn)
	rebuildPreview()
	refresh()
end

local function sendOutfit(ids: { number })
	if wearPending() then
		return
	end
	wearPendingAt = os.clock()
	Net.event("DesignOutfitSet"):FireServer(ids)
	refresh()
	task.delay(WEAR_TIMEOUT + 0.05, refresh)
end

local function toggleWear()
	local item = selected
	if item == nil or wearPending() then
		return
	end
	local ids = wornIds()
	local index = table.find(ids, item.id)
	if index then
		table.remove(ids, index)
	else
		if #ids >= SETTINGS.MaxOutfitItems then
			Kit.toast("YOU CAN WEAR " .. SETTINGS.MaxOutfitItems .. " SHOP ITEMS AT ONCE", { tone = "bad" })
			return
		end
		table.insert(ids, item.id)
	end
	sendOutfit(ids)
end

local function takeOffAll()
	if #wornIds() == 0 then
		Kit.toast("YOU'RE ALREADY IN YOUR OWN AVATAR", { tone = "muted" })
		return
	end
	sendOutfit({})
end

-- Only ever opens Roblox's own window; Roblox shows the price and asks the player to confirm.
local function promptPurchase(item: Item)
	local ok, err = pcall(function()
		MarketplaceService:PromptPurchase(player, item.id)
	end)
	if not ok then
		warn("[DesignShop] PromptPurchase failed: " .. tostring(err))
		Kit.toast("ROBLOX COULDN'T OPEN THE PURCHASE WINDOW", { tone = "bad" })
	end
end

local function buyNow()
	local item = selected
	if item == nil or not Catalog.buyable(item) or Catalog.cachedOwns(item.id) == true then
		return
	end
	promptPurchase(item)
end

local function addToCart()
	local item = selected
	if item == nil or cartIndex(item.id) or not Catalog.buyable(item) or Catalog.cachedOwns(item.id) == true then
		return
	end
	if #cart >= SETTINGS.MaxCartItems then
		Kit.toast("YOUR CART IS FULL (" .. SETTINGS.MaxCartItems .. " ITEMS)", { tone = "bad" })
		return
	end
	table.insert(cart, item)
	refresh()
end

local function removeFromCart(id: number)
	local index = cartIndex(id)
	if index then
		table.remove(cart, index)
		refresh()
	end
end

local function tryAllOn()
	table.clear(tryOn)
	for _, item in cart do
		if #tryOn < SETTINGS.MaxOutfitItems then
			table.insert(tryOn, item)
		end
	end
	rebuildPreview()
	refresh()
end

local function buyCart()
	if os.clock() < cartCooldownUntil then
		return
	end
	local list: { Item } = {}
	for _, item in cart do
		if Catalog.buyable(item) and Catalog.cachedOwns(item.id) ~= true then
			table.insert(list, item)
		end
	end
	if #list == 0 then
		refs.cartMessage.Text = "NOTHING IN THE CART CAN BE BOUGHT RIGHT NOW."
		return
	end
	cartCooldownUntil = os.clock() + SETTINGS.CartCooldown
	if #list == 1 then
		promptPurchase(list[1])
	else
		local ids: { number } = {}
		for _, item in list do
			table.insert(ids, item.id)
		end
		Net.event("DesignCartBuy"):FireServer(ids)
	end
	refs.cartMessage.Text = "CONFIRM IN ROBLOX'S PURCHASE WINDOW."
	refs.cartMessage.TextColor3 = COLORS.Muted
	refresh()
	task.delay(SETTINGS.CartCooldown + 0.05, refresh)
end

-- Re-asks Roblox about every cart item (after a purchase window closes) and drops owned ones.
local function recheckCart()
	for _, item in table.clone(cart) do
		Catalog.forgetOwned(item.id)
		Catalog.owns(item.id, function(owned: boolean)
			if owned then
				removeFromCart(item.id)
			end
			refresh()
		end)
	end
end

-- Grid --------------------------------------------------------------------------------------------

local function badge(parent: Instance, text: string, color: Color3, position: UDim2, anchor: Vector2, name: string): Frame
	local frame: Frame = Kit.new("Frame", {
		Name = name,
		Size = UDim2.fromOffset(0, 12),
		AutomaticSize = Enum.AutomaticSize.X,
		Position = position,
		AnchorPoint = anchor,
		BackgroundColor3 = color,
		BorderSizePixel = 0,
		ZIndex = 3,
	}, parent)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 3) }, frame)
	Kit.pad(frame, 3, 3, 0, 0)
	local label = Kit.text(frame, text, UDim2.fromScale(0, 1), UDim2.new(), nil, {
		name = "Label",
		font = FONTS.Heavy,
		textSize = 8,
		zIndex = 3,
	})
	label.AutomaticSize = Enum.AutomaticSize.X
	return frame
end

local function buildCard(parent: Instance, item: Item, order: number): Card
	local button = Kit.button(parent, "", {
		name = "Item_" .. item.id,
		size = UDim2.fromOffset(CELL.X, CELL.Y),
		layoutOrder = order,
	})
	local root = button.root
	Kit.setOutline(root, TEAL)
	button:setSelected(false)
	local thumb: ImageLabel = Kit.new("ImageLabel", {
		Name = "Thumb",
		Size = UDim2.new(1, -8, 0, 58),
		Position = UDim2.fromOffset(4, 4),
		BackgroundColor3 = COLORS.GraphiteRaised,
		BorderSizePixel = 0,
		Image = Catalog.thumbnail(item.id, 150),
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 2,
	}, root)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 4) }, thumb)
	if item.limited then
		badge(thumb, "LIMITED", LIMITED_GREEN, UDim2.fromOffset(2, 2), Vector2.zero, "Limited")
	end
	local worn = badge(thumb, "WORN", PURPLE, UDim2.new(1, -2, 1, -2), Vector2.new(1, 1), "Worn")
	local owned = badge(thumb, "OWNED", Color3.fromRGB(70, 76, 90), UDim2.new(0, 2, 1, -2), Vector2.new(0, 1), "Owned")
	Kit.text(root, string.upper(item.name), UDim2.new(1, -6, 0, 13), UDim2.fromOffset(3, 64), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 9,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	local price = Kit.text(root, "", UDim2.new(1, -6, 0, 13), UDim2.fromOffset(3, 78), nil, {
		name = "Price",
		font = FONTS.Heavy,
		textSize = 10,
		alignX = LEFT,
		truncate = true,
		zIndex = 2,
	})
	button.Activated:Connect(function()
		selectItem(item)
	end)
	return { item = item, button = button, price = price, worn = worn, owned = owned }
end

local function refreshCard(card: Card)
	local item = card.item
	card.button:setSelected(selected ~= nil and (selected :: Item).id == item.id)
	local text = Catalog.priceText(item)
	card.price.Text = text
	card.price.TextColor3 = if item.offsale or text == "" then COLORS.Muted else PRICE_COLOR
	card.worn.Visible = isWorn(item.id)
	card.owned.Visible = Catalog.cachedOwns(item.id) == true and not card.worn.Visible
end

local function clearCards()
	for _, card in cards do
		card.button:destroy()
	end
	table.clear(cards)
	cardFeed = nil
end

-- Adds cards for feed items not drawn yet (feeds only ever grow).
local function syncCards()
	local f = feed
	if f == nil then
		clearCards()
		return
	end
	if cardFeed ~= f then
		clearCards()
		cardFeed = f
		local grid: ScrollingFrame = refs.grid
		grid.CanvasPosition = Vector2.zero
	end
	local grid: ScrollingFrame = refs.grid
	for index = #cards + 1, #f.items do
		table.insert(cards, buildCard(grid, f.items[index], index))
	end
end

local function statusText(): (string, Color3)
	local f = feed
	if f == nil then
		return "", COLORS.Muted
	end
	if f.err then
		return f.err, COLORS.Bad
	elseif f.loading then
		return "LOADING...", COLORS.Muted
	elseif #f.items == 0 and f.finished then
		return if searchText ~= "" then "NOTHING FOUND FOR \"" .. string.upper(searchText) .. "\"" else "NOTHING HERE RIGHT NOW", COLORS.Muted
	elseif f.finished then
		return string.format("%d ITEMS", #f.items), COLORS.Muted
	end
	return "SCROLL FOR MORE", COLORS.Muted
end

local function onFeedChanged()
	if not built then
		return
	end
	syncCards()
	refresh()
end

local function loadMoreIfNeeded()
	local f = feed
	if f == nil or currentTab == "Cart" or not isOpen() then
		return
	end
	local grid: ScrollingFrame = refs.grid
	local bottom = grid.CanvasPosition.Y + grid.AbsoluteWindowSize.Y
	if #f.items == 0 or bottom >= grid.AbsoluteCanvasSize.Y - CELL.Y then
		f:loadMore(onFeedChanged)
	end
end

local function openFeed()
	if currentTab == "Cart" then
		return
	end
	local key = currentTab .. "|" .. string.lower(searchText)
	feed = Catalog.feed(key, specsFor(currentTab, searchText))
	syncCards()
	loadMoreIfNeeded()
	refresh()
end

local function runSearch()
	local box: TextBox = refs.searchBox
	local text = string.sub(string.gsub(box.Text, "^%s+", ""), 1, 50)
	text = (string.gsub(text, "%s+$", ""))
	if currentTab == "Cart" then
		return
	end
	searchText = text
	openFeed()
end

-- Tabs and views ----------------------------------------------------------------------------------

local function setTab(tab: TabId)
	currentTab = tab
	local isCart = tab == "Cart"
	refs.gridView.Visible = not isCart
	refs.cartView.Visible = isCart
	if not isCart then
		if lastItemTab ~= tab then
			searchText = ""
			local box: TextBox = refs.searchBox
			box.Text = ""
		end
		lastItemTab = tab
		openFeed()
	else
		recheckCart()
	end
	refresh()
end

-- Build -------------------------------------------------------------------------------------------

local function buildTopBar(panel: Frame)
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
		local m = modal
		if m and m:isOpen() then
			closeReason = "user"
			m:close()
			closeReason = nil
		end
	end)
	local chip = Kit.panel(panel, UDim2.fromOffset(200, 36), UDim2.new(1, -56, 0, 26), Vector2.new(1, 0.5), {
		name = "PlayerChip",
		style = "fill",
		color = COLORS.GraphiteRaised,
		outline = PURPLE,
		sliceScale = 0.5,
	})
	local headshot: ImageLabel = Kit.new("ImageLabel", {
		Name = "Headshot",
		Size = UDim2.fromOffset(28, 28),
		Position = UDim2.new(0, 5, 0.5, 0),
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = COLORS.Graphite,
		BorderSizePixel = 0,
		Image = if player.UserId > 0 then string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=48&h=48", player.UserId) else "",
		ZIndex = 1,
	}, chip)
	Kit.new("UICorner", { CornerRadius = UDim.new(1, 0) }, headshot)
	Kit.text(chip, player.DisplayName, UDim2.new(1, -44, 0, 15), UDim2.fromOffset(38, 3), nil, {
		name = "DisplayName",
		font = FONTS.Heavy,
		textSize = 12,
		alignX = LEFT,
		truncate = true,
	})
	Kit.text(chip, "@" .. player.Name, UDim2.new(1, -44, 0, 12), UDim2.fromOffset(38, 19), nil, {
		name = "UserName",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
end

local function buildTabs(body: Frame)
	local row: Frame = Kit.new("Frame", {
		Name = "Tabs",
		Size = UDim2.fromOffset(BODY_W, TAB_H),
		BackgroundTransparency = 1,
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
	-- A thin neon underline under the tab row.
	Kit.new("Frame", {
		Name = "Underline",
		Size = UDim2.new(1, 0, 0, 2),
		Position = UDim2.fromOffset(0, TAB_H + 2),
		BackgroundColor3 = PURPLE,
		BackgroundTransparency = 0.5,
		BorderSizePixel = 0,
	}, body)
end

local function buildGridView(body: Frame)
	local view: Frame = Kit.new("Frame", {
		Name = "GridView",
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.fromOffset(LEFT_W, CONTENT_H),
		BackgroundTransparency = 1,
	}, body)
	refs.gridView = view
	local boxPanel = Kit.panel(view, UDim2.new(1, -52, 0, SEARCH_H), UDim2.new(), nil, {
		name = "Search",
		style = "fill",
		color = COLORS.GraphiteRaised,
		sliceScale = 0.5,
	})
	local box: TextBox = Kit.new("TextBox", {
		Name = "SearchBox",
		Size = UDim2.new(1, -16, 1, 0),
		Position = UDim2.fromOffset(8, 0),
		BackgroundTransparency = 1,
		ClearTextOnFocus = false,
		Text = "",
		PlaceholderText = "Search clothing & UGC...",
		PlaceholderColor3 = COLORS.Muted,
		TextColor3 = COLORS.Text,
		Font = FONTS.Bold,
		TextSize = 12,
		TextXAlignment = LEFT,
		TextTruncate = Enum.TextTruncate.AtEnd,
		ZIndex = 2,
	}, boxPanel)
	box.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			runSearch()
		end
	end)
	refs.searchBox = box
	local go = Kit.button(view, "GO", {
		name = "SearchGo",
		size = UDim2.fromOffset(46, SEARCH_H),
		position = UDim2.new(1, 0, 0, 0),
		anchor = Vector2.new(1, 0),
		textSize = 12,
		fill = PURPLE,
		variant = "primary",
	})
	go.Activated:Connect(runSearch)

	local grid: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Grid",
		Position = UDim2.fromOffset(0, GRID_Y),
		Size = UDim2.fromOffset(LEFT_W, GRID_H),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = PURPLE,
		ScrollBarImageTransparency = 0.3,
		VerticalScrollBarInset = Enum.ScrollBarInset.None,
	}, view)
	Kit.pad(grid, 3, 0, 3, 3)
	Kit.new("UIGridLayout", {
		Name = "Grid",
		CellSize = UDim2.fromOffset(CELL.X, CELL.Y),
		CellPadding = UDim2.fromOffset(5, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}, grid)
	grid:GetPropertyChangedSignal("CanvasPosition"):Connect(loadMoreIfNeeded)
	grid:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(loadMoreIfNeeded)
	refs.grid = grid
	refs.status = Kit.text(view, "", UDim2.new(1, 0, 0, STATUS_H), UDim2.new(0, 0, 1, 0), Vector2.new(0, 1), {
		name = "Status",
		font = FONTS.Heavy,
		textSize = 9,
		color = COLORS.Muted,
		truncate = true,
	})
end

local function buildCartView(body: Frame)
	local view: Frame = Kit.new("Frame", {
		Name = "CartView",
		Position = UDim2.fromOffset(0, CONTENT_Y),
		Size = UDim2.fromOffset(LEFT_W, CONTENT_H),
		BackgroundTransparency = 1,
		Visible = false,
	}, body)
	refs.cartView = view
	local list: ScrollingFrame = Kit.new("ScrollingFrame", {
		Name = "Items",
		Size = UDim2.new(1, 0, 1, -102),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollBarThickness = SCROLLBAR,
		ScrollBarImageColor3 = PURPLE,
		ScrollBarImageTransparency = 0.3,
	}, view)
	Kit.list(list, Enum.FillDirection.Vertical, 4)
	refs.cartList = list
	refs.cartEmpty = Kit.text(view, "YOUR CART IS EMPTY. ADD ITEMS FROM THE OTHER TABS.", UDim2.new(1, -16, 0, 30), UDim2.fromOffset(8, 10), nil, {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	refs.cartTotal = Kit.text(view, "", UDim2.new(1, 0, 0, 16), UDim2.new(0, 0, 1, -98), nil, {
		name = "Total",
		font = FONTS.Heavy,
		textSize = 12,
		alignX = LEFT,
		truncate = true,
	})
	refs.cartMessage = Kit.text(view, "", UDim2.new(1, 0, 0, 28), UDim2.new(0, 0, 1, -80), nil, {
		name = "Message",
		font = FONTS.Bold,
		textSize = 9,
		color = COLORS.Muted,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		truncate = true,
	})
	local tryAll = Kit.button(view, "TRY ALL ON", {
		name = "TryAll",
		size = UDim2.new(0.5, -3, 0, 44),
		position = UDim2.new(0, 0, 1, 0),
		anchor = Vector2.new(0, 1),
		textSize = 11,
	})
	tryAll.Activated:Connect(tryAllOn)
	refs.tryAll = tryAll
	local buy = Kit.button(view, "BUY CART", {
		name = "BuyCart",
		variant = "primary",
		fill = GREEN,
		size = UDim2.new(0.5, -3, 0, 44),
		position = UDim2.new(1, 0, 1, 0),
		anchor = Vector2.new(1, 1),
		textSize = 11,
	})
	buy.Activated:Connect(buyCart)
	refs.buyCart = buy
end

local function buildPreview(body: Frame)
	local view = AvatarPreview.new(body, UDim2.fromOffset(PREVIEW_W, CONTENT_H), UDim2.fromOffset(PREVIEW_X, CONTENT_Y))
	preview = view
	local root = view.root
	local function tool(label: string, y: number): Button
		return Kit.button(root, label, {
			name = "Tool_" .. label,
			size = UDim2.fromOffset(64, 44),
			position = UDim2.fromOffset(6, y),
			textSize = 10,
			zIndex = 4,
		})
	end
	local rotate = tool("ROTATE", 73)
	rotate.Activated:Connect(function()
		rotate:setSelected(view:rotate())
	end)
	tool("ZOOM", 121).Activated:Connect(function()
		view:zoomStep()
	end)
	tool("RESET", 169).Activated:Connect(function()
		view:reset()
		rotate:setSelected(false)
	end)
	local tryButton = Kit.button(root, "TRY ON", {
		name = "TryOn",
		variant = "primary",
		fill = PURPLE,
		size = UDim2.fromOffset(92, 44),
		position = UDim2.new(1, -6, 0, 6),
		anchor = Vector2.new(1, 0),
		textSize = 11,
		zIndex = 4,
	})
	tryButton.Activated:Connect(toggleTryOn)
	refs.tryOn = tryButton
	local label = Kit.panel(root, UDim2.new(1, -111, 0, 42), UDim2.fromOffset(6, 7), nil, {
		name = "PreviewLabel",
		style = "fill",
		color = COLORS.Graphite,
		transparency = 0.2,
		sliceScale = 0.5,
		zIndex = 4,
	})
	Kit.text(label, "PREVIEW", UDim2.new(1, -12, 0, 12), UDim2.fromOffset(6, 6), nil, {
		name = "Caption",
		font = FONTS.Heavy,
		textSize = 9,
		color = TEAL,
		alignX = LEFT,
		zIndex = 5,
	})
	refs.previewName = Kit.text(label, "", UDim2.new(1, -12, 0, 15), UDim2.fromOffset(6, 19), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 11,
		alignX = LEFT,
		truncate = true,
		zIndex = 5,
	})
	local clear = Kit.button(root, "CLEAR TRY-ON", {
		name = "ClearTryOn",
		size = UDim2.new(0.5, -9, 0, 44),
		position = UDim2.new(0, 6, 1, -6),
		anchor = Vector2.new(0, 1),
		textSize = 10,
		zIndex = 4,
	})
	clear.Activated:Connect(clearTryOn)
	refs.clearTryOn = clear
	local takeOff = Kit.button(root, "TAKE OFF ALL", {
		name = "TakeOffAll",
		size = UDim2.new(0.5, -9, 0, 44),
		position = UDim2.new(1, -6, 1, -6),
		anchor = Vector2.new(1, 1),
		textSize = 10,
		zIndex = 4,
	})
	takeOff.Activated:Connect(takeOffAll)
	refs.takeOffAll = takeOff
end

local function buildDetail(body: Frame)
	local detail: Frame = Kit.new("Frame", {
		Name = "Detail",
		Position = UDim2.fromOffset(DETAIL_X, CONTENT_Y),
		Size = UDim2.fromOffset(DETAIL_W, CONTENT_H),
		BackgroundTransparency = 1,
	}, body)
	refs.detail = detail
	local imageWell: Frame = Kit.new("Frame", {
		Name = "ImageWell",
		Size = UDim2.new(1, 0, 0, 72),
		BackgroundColor3 = Color3.fromRGB(40, 28, 60),
		BorderSizePixel = 0,
	}, detail)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 6) }, imageWell)
	Kit.new("UIStroke", { Color = TEAL, Transparency = 0.3, Thickness = 1.5 }, imageWell)
	refs.image = Kit.new("ImageLabel", {
		Name = "Image",
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundTransparency = 1,
		ScaleType = Enum.ScaleType.Fit,
		ZIndex = 2,
	}, imageWell)
	refs.name = Kit.text(detail, "", UDim2.new(1, 0, 0, 18), UDim2.fromOffset(0, 76), nil, {
		name = "ItemName",
		font = FONTS.Heavy,
		textSize = 14,
		alignX = LEFT,
		truncate = true,
	})
	local chips: Frame = Kit.new("Frame", {
		Name = "Chips",
		Size = UDim2.new(1, 0, 0, 14),
		Position = UDim2.fromOffset(0, 96),
		BackgroundTransparency = 1,
		ClipsDescendants = true,
	}, detail)
	Kit.list(chips, Enum.FillDirection.Horizontal, 4, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Center)
	refs.chips = chips
	refs.creator = Kit.text(detail, "", UDim2.new(1, 0, 0, 12), UDim2.fromOffset(0, 112), nil, {
		name = "Creator",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
	refs.price = Kit.text(detail, "", UDim2.new(0.6, 0, 0, 16), UDim2.fromOffset(0, 126), nil, {
		name = "Price",
		font = FONTS.Heavy,
		textSize = 14,
		color = PRICE_COLOR,
		alignX = LEFT,
		truncate = true,
	})
	refs.state = Kit.text(detail, "", UDim2.new(0.4, 0, 0, 16), UDim2.new(1, 0, 0, 126), Vector2.new(1, 0), {
		name = "State",
		font = FONTS.Heavy,
		textSize = 11,
		color = TEAL,
		alignX = RIGHT,
		truncate = true,
	})
	refs.desc = Kit.text(detail, "", UDim2.new(1, 0, 0, 28), UDim2.fromOffset(0, 144), nil, {
		name = "Description",
		font = FONTS.Medium,
		textSize = 9,
		alignX = LEFT,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		truncate = true,
	})
	local buy = Kit.button(detail, "BUY NOW", {
		name = "BuyNow",
		variant = "primary",
		fill = GREEN,
		size = UDim2.new(1, 0, 0, 44),
		position = UDim2.fromOffset(0, 174),
		textSize = 13,
	})
	buy.Activated:Connect(buyNow)
	refs.buy = buy
	local add = Kit.button(detail, "ADD TO CART", {
		name = "AddToCart",
		variant = "primary",
		size = UDim2.new(0.5, -3, 0, 44),
		position = UDim2.fromOffset(0, 222),
		textSize = 11,
	})
	add.Activated:Connect(function()
		local item = selected
		if item and cartIndex(item.id) then
			removeFromCart(item.id)
		else
			addToCart()
		end
	end)
	refs.add = add
	local wear = Kit.button(detail, "WEAR", {
		name = "Wear",
		size = UDim2.new(0.5, -3, 0, 44),
		position = UDim2.new(1, 0, 0, 222),
		anchor = Vector2.new(1, 0),
		textSize = 11,
	})
	wear.Activated:Connect(toggleWear)
	refs.wear = wear
	local summary: TextButton = Kit.new("TextButton", {
		Name = "CartSummary",
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.new(0, 0, 1, 0),
		AnchorPoint = Vector2.new(0, 1),
		BackgroundTransparency = 1,
		Text = "",
		AutoButtonColor = false,
		Font = FONTS.Heavy,
		TextSize = 10,
		TextColor3 = COLORS.Text,
		TextXAlignment = LEFT,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, detail)
	summary.Activated:Connect(function()
		setTab("Cart")
	end)
	refs.summary = summary
end

-- Refresh -----------------------------------------------------------------------------------------

local function refreshChips(item: Item?)
	local holder: Frame = refs.chips
	for _, child in holder:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if item == nil then
		return
	end
	for index, text in typeChips(item) do
		local chip: Frame = Kit.new("Frame", {
			Name = "Chip" .. index,
			Size = UDim2.fromOffset(0, 14),
			AutomaticSize = Enum.AutomaticSize.X,
			BackgroundColor3 = if text == "LIMITED" then LIMITED_GREEN else COLORS.GraphiteRaised,
			BorderSizePixel = 0,
			LayoutOrder = index,
		}, holder)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 3) }, chip)
		Kit.pad(chip, 4, 4, 0, 0)
		local label = Kit.text(chip, text, UDim2.fromScale(0, 1), UDim2.new(), nil, {
			name = "Label",
			font = FONTS.Heavy,
			textSize = 8,
			color = if text == "LIMITED" then COLORS.Text else COLORS.Muted,
		})
		label.AutomaticSize = Enum.AutomaticSize.X
	end
end

local function refreshDetail()
	local item = selected
	local buy: Button = refs.buy
	local add: Button = refs.add
	local wear: Button = refs.wear
	local tryButton: Button = refs.tryOn
	refreshChips(item)
	if item == nil then
		refs.image.Image = ""
		refs.name.Text = "SELECT AN ITEM"
		refs.creator.Text = ""
		refs.price.Text = ""
		refs.state.Text = ""
		refs.desc.Text = "Pick something from the grid to see it here, try it on, wear it or buy it."
		buy:setLabel("BUY NOW")
		buy:setEnabled(false)
		add:setLabel("ADD TO CART")
		add:setEnabled(false)
		wear:setLabel("WEAR")
		wear:setEnabled(false)
		tryButton:setLabel("TRY ON")
		tryButton:setEnabled(false)
		return
	end
	refs.image.Image = Catalog.thumbnail(item.id, 420)
	refs.name.Text = string.upper(item.name)
	refs.creator.Text = if item.creator ~= "" then "BY " .. string.upper(item.creator) else ""
	local priceText = Catalog.priceText(item)
	local priceLabel: TextLabel = refs.price
	priceLabel.Text = priceText
	priceLabel.TextColor3 = if item.offsale or priceText == "" then COLORS.Muted else PRICE_COLOR
	refs.desc.Text = item.description
	local owned = Catalog.cachedOwns(item.id)
	local worn = isWorn(item.id)
	local stateLabel: TextLabel = refs.state
	stateLabel.Text = if worn and owned then "OWNED · WORN" elseif worn then "WORN" elseif owned then "OWNED" else ""

	if owned == true then
		buy:setLabel("OWNED")
		buy:setEnabled(false)
	elseif not Catalog.buyable(item) then
		buy:setLabel(if item.offsale then "OFFSALE" else "NOT FOR SALE")
		buy:setEnabled(false)
	else
		buy:setLabel(if item.price == 0 then "GET NOW - FREE" else string.format("BUY NOW - %d R$", item.price :: number))
		buy:setEnabled(true)
	end
	local inCart = cartIndex(item.id) ~= nil
	add:setLabel(if inCart then "REMOVE FROM CART" else "ADD TO CART")
	add:setPrimary(not inCart)
	add:setEnabled(inCart or (Catalog.buyable(item) and owned ~= true and #cart < SETTINGS.MaxCartItems))
	local pending = wearPending()
	wear:setLabel(if pending then "SAVING..." elseif worn then "TAKE OFF" else "WEAR")
	wear:setSelected(worn and not pending)
	wear:setEnabled(not pending)
	local trying = tryIndex(item.id) ~= nil
	tryButton:setLabel(if trying then "UNDO TRY" else "TRY ON")
	tryButton:setEnabled(true)
end

local function refreshPreviewLabel()
	local last = tryOn[#tryOn]
	local text = if last then string.upper(last.name) else "YOUR AVATAR"
	if #tryOn > 1 then
		text ..= string.format("  +%d", #tryOn - 1)
	end
	refs.previewName.Text = text
	local clear: Button = refs.clearTryOn
	clear:setEnabled(#tryOn > 0)
	local takeOff: Button = refs.takeOffAll
	takeOff:setEnabled(#wornIds() > 0 and not wearPending())
end

local cartSignature = "\0"
local function rebuildCartRows()
	local parts: { string } = {}
	for _, item in cart do
		table.insert(parts, tostring(item.id) .. ":" .. tostring(Catalog.cachedOwns(item.id)) .. ":" .. Catalog.priceText(item))
	end
	local signature = table.concat(parts, ",")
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
	for index, item in cart do
		local row: Frame = Kit.new("Frame", {
			Name = "Row_" .. item.id,
			Size = UDim2.new(1, -SCROLLBAR - 2, 0, 44),
			BackgroundTransparency = 1,
			LayoutOrder = index,
		}, list)
		local thumb: ImageButton = Kit.new("ImageButton", {
			Name = "Thumb",
			Size = UDim2.fromOffset(40, 40),
			Position = UDim2.new(0, 0, 0.5, 0),
			AnchorPoint = Vector2.new(0, 0.5),
			BackgroundColor3 = COLORS.GraphiteRaised,
			BorderSizePixel = 0,
			Image = Catalog.thumbnail(item.id, 150),
			ScaleType = Enum.ScaleType.Fit,
			AutoButtonColor = false,
		}, row)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, 4) }, thumb)
		thumb.Activated:Connect(function()
			selectItem(item)
		end)
		Kit.text(row, string.upper(item.name), UDim2.new(1, -96, 0, 16), UDim2.fromOffset(46, 5), nil, {
			name = "ItemName",
			font = FONTS.Heavy,
			textSize = 10,
			alignX = LEFT,
			truncate = true,
		})
		local owned = Catalog.cachedOwns(item.id) == true
		Kit.text(row, if owned then "OWNED" else Catalog.priceText(item), UDim2.new(1, -96, 0, 14), UDim2.fromOffset(46, 23), nil, {
			name = "Price",
			font = FONTS.Bold,
			textSize = 9,
			color = if owned or item.offsale then COLORS.Muted else PRICE_COLOR,
			alignX = LEFT,
			truncate = true,
		})
		local remove = Kit.button(row, "X", {
			name = "Remove",
			size = UDim2.fromOffset(44, 44),
			position = UDim2.new(1, 0, 0.5, 0),
			anchor = Vector2.new(1, 0.5),
			textSize = 12,
		})
		remove.Activated:Connect(function()
			removeFromCart(item.id)
		end)
	end
end

local function refreshCart()
	rebuildCartRows()
	local total, count = cartTotal()
	refs.cartEmpty.Visible = #cart == 0
	refs.cartTotal.Text = if count == 1 then string.format("1 ITEM  ·  %d R$", total) else string.format("%d ITEMS  ·  %d R$", count, total)
	local buy: Button = refs.buyCart
	local cooling = os.clock() < cartCooldownUntil
	buy:setLabel(if cooling then "OPENING..." elseif count > 0 then string.format("BUY CART - %d R$", total) else "BUY CART")
	buy:setEnabled(count > 0 and not cooling)
	local tryAll: Button = refs.tryAll
	tryAll:setEnabled(#cart > 0)
	local summary: TextButton = refs.summary
	summary.Text = if #cart == 0 then "CART SUMMARY  ·  EMPTY" else string.format("CART SUMMARY  ·  %d  ·  %d R$  >", #cart, total)
	local cartTab = tabButtons["Cart"]
	if cartTab then
		cartTab:setLabel(string.format("MY CART (%d)", #cart))
	end
end

local function refreshTabs()
	for id, tab in tabButtons do
		tab:setSelected(id == currentTab)
	end
end

refresh = function()
	if not built then
		return
	end
	for _, card in cards do
		refreshCard(card)
	end
	local text, color = statusText()
	local status: TextLabel = refs.status
	status.Text = text
	status.TextColor3 = color
	refreshDetail()
	refreshPreviewLabel()
	refreshCart()
	refreshTabs()
end

rebuildPreview = function()
	local view = preview
	if view and isOpen() then
		view:show(tryOnItems())
	end
end

-- Server answers and purchases --------------------------------------------------------------------

local function onNotice(kind: any, text: any)
	if typeof(kind) ~= "string" then
		return
	end
	if kind == "OutfitSaved" or kind == "OutfitError" then
		wearPendingAt = nil
		if kind == "OutfitSaved" then
			-- Worn items no longer need a try-on; show the real character once the server dressed it.
			local worn = wornIds()
			for index = #tryOn, 1, -1 do
				if table.find(worn, tryOn[index].id) then
					table.remove(tryOn, index)
				end
			end
			task.delay(1.2, rebuildPreview)
		end
		refresh()
	elseif kind == "CartError" then
		cartCooldownUntil = 0
		if built then
			local message: TextLabel = refs.cartMessage
			message.Text = string.upper(if typeof(text) == "string" then text else "THE PURCHASE WINDOW DIDN'T OPEN.")
			message.TextColor3 = COLORS.Bad
		end
		refresh()
	end
end

local function onPurchaseFinished(who: any, assetId: any, purchased: any)
	if who ~= player or typeof(assetId) ~= "number" then
		return
	end
	if purchased == true then
		Catalog.markOwned(assetId)
		removeFromCart(assetId)
		Kit.toast("PURCHASED. IT'S IN YOUR ROBLOX INVENTORY.", { tone = "good" })
	end
	refresh()
end

local function onBulkFinished(who: any, _status: any, _results: any)
	if who ~= player then
		return
	end
	cartCooldownUntil = 0
	if built then
		refs.cartMessage.Text = ""
	end
	-- Ask Roblox again rather than trusting the client-side result table.
	recheckCart()
	task.delay(OWNERSHIP_RECHECK, recheckCart)
	refresh()
end

-- Open / close ------------------------------------------------------------------------------------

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
	local flow = player:GetAttribute("FlowState")
	if flow == nil or flow == "InMatch" then
		UserInputService.MouseIconEnabled = false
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
	local character = player.Character
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid then
		table.insert(watchers, humanoid.Died:Connect(function()
			closeWith("external")
		end))
	end
	table.insert(watchers, player.CharacterAdded:Connect(function()
		closeWith("external")
	end))
	local input = controllerModule("InputController")
	local modeChanged = if input then input.ModeChanged else nil
	if modeChanged and typeof(modeChanged.Connect) == "function" then
		local disconnect = modeChanged:Connect(function(mode: any)
			if mode ~= "Foot" then
				closeWith("external")
			end
		end)
		if typeof(disconnect) == "function" then
			table.insert(watcherCleanups, disconnect)
		end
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
		local f = feed
		if f and f.err and os.clock() >= f.retryAt and currentTab ~= "Cart" then
			f:loadMore(onFeedChanged) -- retry after a failed or rate-limited page
		end
	end)
end

local function stopTicker()
	local conn = tickConn
	if conn then
		conn:Disconnect()
		tickConn = nil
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
		view:clear()
	end
	table.clear(tryOn) -- try-ons are preview-only
	DesignShopScreen.Closed:Fire(reason)
end

local function build()
	if built then
		return
	end
	local m = Kit.modal("BlacklineDesignShop", {
		title = "DESIGN SHOP",
		size = PANEL,
		closable = false, -- our own close button tells a player's close from code's
		dismissOnDim = false,
		exclusive = false, -- sits over HQ or the results screen without closing them
		displayOrder = DISPLAY_ORDER,
		fill = FILL,
	})
	modal = m
	m.titleLabel.TextColor3 = COLORS.Text
	local stripe: Frame = Kit.new("Frame", {
		Name = "NeonStripe",
		Size = UDim2.new(1, -24, 0, 2),
		Position = UDim2.fromOffset(12, 47),
		BackgroundColor3 = TEAL,
		BackgroundTransparency = 0.35,
		BorderSizePixel = 0,
	}, m.panel)
	Kit.new("UIGradient", { Color = ColorSequence.new(PURPLE, TEAL) }, stripe)
	buildTopBar(m.panel)
	local body = m.body
	buildTabs(body)
	buildGridView(body)
	buildCartView(body)
	buildPreview(body)
	buildDetail(body)

	m.Closed:Connect(onModalClosed)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	MarketplaceService.PromptPurchaseFinished:Connect(onPurchaseFinished)
	pcall(function()
		local market: any = MarketplaceService
		market.PromptBulkPurchaseFinished:Connect(onBulkFinished)
	end)
	player:GetAttributeChangedSignal("DesignOutfit"):Connect(function()
		if isOpen() then
			refresh()
		end
	end)
	built = true
end

-- API ---------------------------------------------------------------------------------------------

function DesignShopScreen.open(tab: string?)
	if SETTINGS.Enabled == false then
		Kit.toast("THE DESIGN SHOP IS CLOSED RIGHT NOW", { tone = "muted" })
		return
	end
	build()
	local m = modal
	if m == nil then
		return
	end
	if not m:isOpen() and droneActive() then
		return -- the drone view owns the camera and mouse
	end
	local target = normalizeTab(tab) or (if m:isOpen() then currentTab else lastItemTab)
	local wasOpen = m:isOpen()
	if not wasOpen then
		clearInput()
		m:open()
		bindMouse()
		startTicker()
		startWatching()
		local view = preview
		if view then
			view:setActive(true)
			view:show(tryOnItems())
		end
	end
	if target ~= currentTab or not wasOpen then
		setTab(target)
	end
	if not wasOpen then
		DesignShopScreen.Opened:Fire()
	end
	refresh()
end

function DesignShopScreen.close()
	closeWith("external")
end

function DesignShopScreen.show()
	DesignShopScreen.open()
end

function DesignShopScreen.hide()
	DesignShopScreen.close()
end

function DesignShopScreen.isOpen(): boolean
	return isOpen()
end

return DesignShopScreen
