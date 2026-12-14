--!strict
-- HQ / CART: revive tokens (docs/blackline/REVIVE_SHOP.md, art REVIVE_AND_CART_V2.png left half).
-- Opened from the Armory's DAILY tab (REVIVES). Server: ReviveTokenSystem (Credits) and
-- PurchaseSystem (Robux receipts); config shared/ReviveShop.luau.
--
-- Offers (left): 1 Revive Token for Credits or Robux (the Robux price is the LOYAL R$3 product once
-- the player has made ReviveShop.LoyalAfterPurchases Robux revive purchases), 3 Revive Tokens for
-- Robux, and a SPECIAL row: after the first Robux revive purchase two one-time offers (R$1, R$2)
-- unlock, each usable once (attributes ReviveRobuxBuys / ReviveSpecials). Tapping a price adds
-- that pack to the cart (one line per pack and currency). Cart (right): every line is reviewed and
-- checked out on its own; Credits and Robux subtotals are shown separately and never charged as one.
--   Credits line: BUY -> CONFIRM (a second tap) -> ReviveBuy(opId, sku, price, PriceVersion). The
--     opId stays with the line until it is granted, so a retry can never charge twice.
--   Robux line: BUY opens Roblox's own purchase window for that one product (one prompt at a time).
--     Closing it unpaid = CANCELED (the line stays); paid = DELIVERING until the server's receipt
--     handler answers ReviveGranted; only then the line goes away. The prompt closing is never
--     treated as a grant. ProductId 0 (not created yet) = COMING SOON, nothing can be bought.
--   A price that changed since the line was added (REFRESH PRICES, or the server answering
--   RevivePriceChanged) needs a fresh REVIEW tap before checkout.
-- Balances show the server-owned Credits and token stock only; Roblox shows the Robux balance itself.

local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local ReviveShop = require(Shared.ReviveShop)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Common)

type Sku = ReviveShop.Sku
type Currency = "CR" | "Robux"
type LineState = "idle" | "confirm" | "waiting" | "paid" | "granted" | "canceled" | "failed" | "review"
type Line = {
	key: string,
	sku: Sku,
	currency: Currency,
	reviewed: number, -- the price the player last reviewed for this line
	state: LineState,
	message: string,
	opId: string?,
	stamp: number, -- os.clock() of the last state change (confirm / waiting timeouts)
	root: Frame?,
	label: TextLabel?,
	status: TextLabel?,
	checkout: Kit.Button?,
	remove: Kit.Button?,
}

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local ROBUX = "\u{E002}"

local RevivePanel = {}

local MODAL_SIZE = Vector2.new(620, 384)
local LEFT_W = 330
local ROW_H = 78
local SPECIAL_GOLD = Color3.fromRGB(255, 196, 64)
local CART_X = 338
local CART_W = 254
local LINE_H = 58
local CONFIRM_SECONDS = 5 -- a CONFIRM tap must follow BUY within this (client UI only)
local CR_TIMEOUT = 8 -- seconds without a server answer to a Credits checkout
local DELIVERY_TIMEOUT = 45 -- seconds a paid Robux line waits for the receipt before saying "delayed"
local GRANTED_HOLD = 1.6 -- seconds a granted line stays visible before it leaves the cart

local modal: Kit.Modal? = nil
local lines: { Line } = {}
local livePrice: { [string]: number } = {}
local rowOutlines: { [string]: Frame } = {}
local robuxButtons: { [string]: Kit.Button } = {}
local specialButtons: { [string]: Kit.Button } = {}
local specialNote: TextLabel? = nil
local balanceLabel: TextLabel? = nil
local cartList: Frame? = nil
local emptyLabel: TextLabel? = nil
local totalsLabel: TextLabel? = nil
local pendingCr: Line? = nil
local pendingRobux: Line? = nil

local function product(sku: Sku): ReviveShop.Product
	return ReviveShop.Products[sku]
end

local function robuxReady(sku: Sku): boolean
	return product(sku).productId ~= 0
end

local function price(sku: Sku, currency: Currency): number
	local p = product(sku)
	if currency == "CR" then
		return p.creditPrice or 0
	end
	return livePrice[sku] or p.displayRobux
end

local function priceText(sku: Sku, currency: Currency): string
	return if currency == "CR" then Common.cr(price(sku, currency)) else ROBUX .. " " .. tostring(price(sku, currency))
end

local function tokens(): number
	local value = player:GetAttribute("ReviveTokens")
	return if typeof(value) == "number" and value == value then math.max(0, math.floor(value)) else 0
end

-- Loyalty / specials as the server mirrors them (offer eligibility; the server re-checks nothing it
-- would refuse: a receipt always grants).
local function robuxBuys(): number
	local value = player:GetAttribute("ReviveRobuxBuys")
	return if typeof(value) == "number" and value == value then math.max(0, math.floor(value)) else 0
end

local function canBuy(sku: Sku): boolean
	return ReviveShop.canBuy(sku, robuxBuys(), ReviveShop.parseSpecials(player:GetAttribute("ReviveSpecials")))
end

-- The single-token Robux product in the first row: LOYAL once earned, else the standard one.
local function singleRobuxSku(): Sku
	return if canBuy("revive_loyal") then "revive_loyal" else "revive_1"
end

-- Which product a row's Robux button sells right now.
local function rowRobuxSku(rowSku: Sku): Sku
	return if rowSku == "revive_1" then singleRobuxSku() else rowSku
end

local function findLine(key: string): Line?
	for _, line in lines do
		if line.key == key then
			return line
		end
	end
	return nil
end

-- Painting ----------------------------------------------------------------------------------------

local paintCart: () -> ()

local function paintLine(line: Line)
	local label, status, checkout, remove = line.label, line.status, line.checkout, line.remove
	if not (label and status and checkout and remove) then
		return
	end
	local p = product(line.sku)
	label.Text = string.format("%s \u{00B7} %s", string.upper(p.title), priceText(line.sku, line.currency))
	local text, color, button, enabled, primary = "", COLORS.Muted, "BUY", true, line.currency == "CR"
	local robuxBusy = line.currency == "Robux" and pendingRobux ~= nil and pendingRobux ~= line
	local crBusy = line.currency == "CR" and pendingCr ~= nil and pendingCr ~= line
	if line.state == "idle" then
		text = if line.currency == "CR" then "CREDITS \u{00B7} CONFIRMED BY THE SERVER" else "ROBUX \u{00B7} ROBLOX ASKS YOU TO CONFIRM"
		button = "BUY"
		enabled = not robuxBusy and not crBusy
		if line.currency == "Robux" and not robuxReady(line.sku) then
			text, button, enabled = "ROBUX PACK NOT CREATED YET", "COMING SOON", false
		elseif line.currency == "Robux" and not canBuy(line.sku) then
			text, button, enabled = "THIS OFFER IS NO LONGER AVAILABLE \u{00B7} REMOVE IT", "USED", false
		elseif robuxBusy then
			text = "ANOTHER ROBLOX PURCHASE IS OPEN"
		end
	elseif line.state == "confirm" then
		text, color, button, primary = "TAP AGAIN TO SPEND " .. priceText(line.sku, line.currency), COLORS.Orange, "CONFIRM", true
	elseif line.state == "waiting" then
		text, button, enabled = if line.currency == "CR" then "WAITING FOR THE SERVER..." else "WAITING FOR ROBLOX...", "WAITING", false
	elseif line.state == "paid" then
		text, button, enabled = "PAID \u{00B7} DELIVERING YOUR TOKENS...", "WAITING", false
	elseif line.state == "granted" then
		text, color, button, enabled = line.message, COLORS.Good, "GRANTED", false
	elseif line.state == "canceled" then
		text, button = "CANCELED \u{00B7} STILL IN YOUR CART", "BUY"
		enabled = not robuxBusy
	elseif line.state == "failed" then
		text, color, button = line.message, COLORS.Bad, "RETRY"
		enabled = not robuxBusy and not crBusy
		if line.currency == "Robux" and string.find(line.message, "DELAYED", 1, true) then
			button, enabled = "PENDING", false -- paid: Roblox re-delivers the receipt; never prompt again
		end
	elseif line.state == "review" then
		text, color, button = line.message, COLORS.Orange, "REVIEW"
	end
	status.Text = text
	status.TextColor3 = color
	checkout:setLabel(button)
	checkout:setPrimary(primary and enabled)
	checkout:setEnabled(enabled)
	remove:setEnabled(line.state ~= "waiting" and line.state ~= "paid" and line.state ~= "granted")
end

local function paintOffers()
	for rowSku, outline in rowOutlines do
		local robuxSku = rowRobuxSku(rowSku :: Sku)
		outline.Visible = findLine(rowSku .. ":CR") ~= nil or findLine(robuxSku .. ":Robux") ~= nil
	end
	for rowSku, button in robuxButtons do
		local sku = rowRobuxSku(rowSku :: Sku)
		local tag = product(sku).tag
		local prefix = if tag then tag .. " " else ""
		if robuxReady(sku) then
			button:setLabel(prefix .. priceText(sku, "Robux"))
			button:setEnabled(true)
		else
			button:setLabel(prefix .. ROBUX .. " " .. tostring(product(sku).displayRobux) .. " \u{00B7} SOON")
			button:setEnabled(false)
		end
	end
	-- SPECIAL row: the one-time offers this player has unlocked and not used yet.
	local anyOpen = false
	for sku, button in specialButtons do
		local open = canBuy(sku :: Sku)
		anyOpen = anyOpen or open
		button.root.Visible = open
		if robuxReady(sku :: Sku) then
			button:setLabel(priceText(sku :: Sku, "Robux"))
			button:setEnabled(open)
		else
			button:setLabel(ROBUX .. " " .. tostring(product(sku :: Sku).displayRobux) .. " \u{00B7} SOON")
			button:setEnabled(false)
		end
	end
	local note = specialNote
	if note then
		if anyOpen then
			note.Text = "ONE-TIME THANK-YOU OFFERS \u{00B7} EACH CAN BE BOUGHT ONCE"
		elseif robuxBuys() >= 1 then
			note.Text = "BOTH SPECIAL OFFERS USED \u{00B7} THANK YOU"
		else
			note.Text = "BUY ANY ROBUX REVIVE TO UNLOCK TWO ONE-TIME OFFERS: " .. ROBUX .. " 1 AND " .. ROBUX .. " 2"
		end
		if robuxBuys() < ReviveShop.LoyalAfterPurchases then
			note.Text ..= string.format("\nLOYALTY: %d/%d ROBUX REVIVES \u{2192} " .. ROBUX .. " %d SINGLE REVIVES", robuxBuys(), ReviveShop.LoyalAfterPurchases, product("revive_loyal").displayRobux)
		else
			note.Text ..= "\nLOYAL PRICE ACTIVE ON SINGLE REVIVES"
		end
	end
	local balance = balanceLabel
	if balance then
		balance.Text = string.format("YOUR BALANCES   %s   \u{00B7}   REVIVE TOKENS %d", Common.cr(Common.credits()), tokens())
	end
end

local function removeLine(line: Line)
	local index = table.find(lines, line)
	if index then
		table.remove(lines, index)
	end
	if pendingCr == line then
		pendingCr = nil
	end
	if pendingRobux == line then
		pendingRobux = nil
	end
	if line.root then
		line.root:Destroy()
		line.root = nil
	end
	paintCart()
end

local function setState(line: Line, state: LineState, message: string?)
	line.state = state
	line.message = message or ""
	line.stamp = os.clock()
	paintCart()
	if state == "granted" then
		task.delay(GRANTED_HOLD, function()
			if line.state == "granted" then
				removeLine(line)
			end
		end)
	end
end

-- Checkout ----------------------------------------------------------------------------------------

local function checkoutCredits(line: Line)
	if pendingCr ~= nil then
		return
	end
	if line.state ~= "confirm" then
		setState(line, "confirm")
		return
	end
	if line.opId == nil then
		line.opId = HttpService:GenerateGUID(false)
	end
	pendingCr = line
	setState(line, "waiting")
	Net.event("ReviveBuy"):FireServer(line.opId, line.sku, line.reviewed, ReviveShop.PriceVersion)
end

local function checkoutRobux(line: Line)
	local p = product(line.sku)
	if p.productId == 0 or pendingRobux ~= nil then
		return
	end
	pendingRobux = line
	setState(line, "waiting")
	local ok, err = pcall(function()
		MarketplaceService:PromptProductPurchase(player, p.productId)
	end)
	if not ok then
		pendingRobux = nil
		setState(line, "failed", "ROBLOX COULDN'T OPEN THE PURCHASE: " .. string.upper(tostring(err)))
	end
end

local function onCheckout(line: Line)
	if line.state == "review" then
		line.reviewed = price(line.sku, line.currency)
		setState(line, "idle")
		return
	end
	if line.state == "waiting" or line.state == "paid" or line.state == "granted" then
		return
	end
	if line.reviewed ~= price(line.sku, line.currency) then
		setState(line, "review", "PRICE CHANGED TO " .. priceText(line.sku, line.currency) .. " \u{00B7} REVIEW")
		return
	end
	if line.currency == "CR" then
		checkoutCredits(line)
	else
		checkoutRobux(line)
	end
end

-- Cart --------------------------------------------------------------------------------------------

local function buildLine(line: Line)
	local list = cartList
	if list == nil then
		return
	end
	local root = Kit.panel(list, UDim2.fromOffset(CART_W, LINE_H), UDim2.new(), nil, { name = "Line_" .. line.key, style = "fill", color = COLORS.GraphiteRaised })
	line.root = root
	line.label = Kit.text(root, "", UDim2.new(1, -150, 0, 18), UDim2.fromOffset(8, 8), nil, {
		name = "Item",
		font = FONTS.Heavy,
		textSize = 11,
		alignX = Enum.TextXAlignment.Left,
		truncate = true,
		zIndex = 2,
	})
	line.status = Kit.text(root, "", UDim2.new(1, -150, 0, 26), UDim2.fromOffset(8, 26), nil, {
		name = "Status",
		font = FONTS.Bold,
		textSize = 9,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		zIndex = 2,
	})
	local checkout = Kit.button(root, "BUY", {
		name = "Checkout",
		size = UDim2.fromOffset(92, 44),
		position = UDim2.new(1, -52, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 11,
		zIndex = 2,
	})
	local remove = Kit.button(root, "X", {
		name = "Remove",
		size = UDim2.fromOffset(44, 44),
		position = UDim2.new(1, -4, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 13,
		zIndex = 2,
	})
	line.checkout = checkout
	line.remove = remove
	checkout.Activated:Connect(function()
		onCheckout(line)
	end)
	remove.Activated:Connect(function()
		if line.state ~= "waiting" and line.state ~= "paid" and line.state ~= "granted" then
			removeLine(line)
		end
	end)
end

local function addLine(sku: Sku, currency: Currency)
	local key = sku .. ":" .. currency
	if findLine(key) ~= nil then
		return
	end
	local line: Line = {
		key = key,
		sku = sku,
		currency = currency,
		reviewed = price(sku, currency),
		state = "idle",
		message = "",
		opId = nil,
		stamp = os.clock(),
	}
	table.insert(lines, line)
	buildLine(line)
	paintCart()
end

paintCart = function()
	local crTotal, robuxTotal = 0, 0
	for index, line in lines do
		if line.root then
			line.root.LayoutOrder = index
		end
		if line.state ~= "granted" then
			if line.currency == "CR" then
				crTotal += price(line.sku, "CR")
			else
				robuxTotal += price(line.sku, "Robux")
			end
		end
		paintLine(line)
	end
	if emptyLabel then
		emptyLabel.Visible = #lines == 0
	end
	if totalsLabel then
		totalsLabel.Text = string.format("CREDITS SUBTOTAL  %s\nROBUX SUBTOTAL  %s %d  \u{00B7}  EACH PACK IS ITS OWN ROBLOX PURCHASE", Common.cr(crTotal), ROBUX, robuxTotal)
	end
	paintOffers()
end

-- Prices ------------------------------------------------------------------------------------------

local function refreshPrices()
	for _, sku in ReviveShop.Order do
		local p = product(sku)
		if p.productId ~= 0 then
			task.spawn(function()
				local ok, info = pcall(function()
					return MarketplaceService:GetProductInfo(p.productId, Enum.InfoType.Product)
				end)
				if ok and typeof(info) == "table" and typeof(info.PriceInRobux) == "number" then
					livePrice[sku] = info.PriceInRobux
					for _, line in lines do
						if line.sku == sku and line.currency == "Robux" and line.reviewed ~= info.PriceInRobux and (line.state == "idle" or line.state == "canceled" or line.state == "failed") then
							line.state = "review"
							line.message = "PRICE CHANGED TO " .. ROBUX .. " " .. tostring(info.PriceInRobux) .. " \u{00B7} REVIEW"
						end
					end
					paintCart()
				end
			end)
		end
	end
end

-- Server answers ----------------------------------------------------------------------------------

local function onNotice(kind: any, text: any)
	local message = if typeof(text) == "string" then string.upper(text) else ""
	if kind == "ReviveBought" or kind == "ReviveBuyError" or kind == "RevivePriceChanged" then
		local line = pendingCr
		if line == nil then
			return
		end
		pendingCr = nil
		if kind == "ReviveBought" then
			line.opId = nil
			setState(line, "granted", message)
		elseif kind == "RevivePriceChanged" then
			setState(line, "review", message)
		else
			setState(line, "failed", message .. " NOTHING WAS CHARGED.")
		end
	elseif kind == "ReviveGranted" then
		-- The receipt handler saved the tokens. Match the paid (or delayed) Robux line.
		local target: Line? = pendingRobux
		if target == nil then
			for _, line in lines do
				if line.currency == "Robux" and line.state == "failed" and line.message:find("DELAYED") then
					target = line
					break
				end
			end
		end
		if target then
			if pendingRobux == target then
				pendingRobux = nil
			end
			setState(target, "granted", message)
		end
		Kit.toast(if typeof(text) == "string" then text else "Revive tokens added", { tone = "good" })
	end
end

local function onPromptFinished(userId: number, productId: number, isPurchased: boolean)
	if userId ~= player.UserId then
		return
	end
	local line = pendingRobux
	if line == nil or product(line.sku).productId ~= productId or line.state ~= "waiting" then
		return
	end
	if isPurchased then
		-- Not a grant: the tokens count only when the server's receipt handler confirms them.
		setState(line, "paid")
	else
		pendingRobux = nil
		setState(line, "canceled")
	end
end

-- Timeouts for answers that never came (client UI only; the server decides every result).
local function tick()
	local now = os.clock()
	for _, line in lines do
		if line.state == "confirm" and now - line.stamp > CONFIRM_SECONDS then
			setState(line, "idle")
		elseif line.state == "waiting" and line.currency == "CR" and now - line.stamp > CR_TIMEOUT then
			if pendingCr == line then
				pendingCr = nil
			end
			setState(line, "failed", "NO ANSWER FROM THE SERVER. TRY AGAIN (YOU WON'T BE CHARGED TWICE).")
		elseif line.state == "paid" and now - line.stamp > DELIVERY_TIMEOUT then
			if pendingRobux == line then
				pendingRobux = nil
			end
			setState(line, "failed", "DELIVERY DELAYED \u{00B7} ROBLOX RETRIES IT AUTOMATICALLY. DON'T BUY AGAIN.")
		end
	end
end

-- Build -------------------------------------------------------------------------------------------

local function buildOffer(body: Frame, sku: Sku, y: number)
	local p = product(sku)
	local row = Kit.panel(body, UDim2.fromOffset(LEFT_W, ROW_H), UDim2.fromOffset(0, y), nil, { name = "Offer_" .. sku, style = "fill", color = COLORS.GraphiteRaised })
	local outline: Frame = Kit.new("Frame", {
		Name = "InCart",
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Visible = false,
		ZIndex = 3,
	}, row)
	Kit.new("UIStroke", { Color = COLORS.Orange, Thickness = 2 }, outline)
	Kit.new("UICorner", { CornerRadius = UDim.new(0, 4) }, outline)
	Common.check(outline, 14, UDim2.fromOffset(8, 8), nil, COLORS.Orange)
	rowOutlines[sku] = outline

	local well: Frame = Kit.new("Frame", {
		Name = "Icon",
		Size = UDim2.fromOffset(38, 38),
		Position = UDim2.fromOffset(28, 8),
		BackgroundColor3 = COLORS.Graphite,
		BorderSizePixel = 0,
		ZIndex = 2,
	}, row)
	Kit.new("UICorner", { CornerRadius = UDim.new(0.3, 0) }, well)
	Kit.new("UIStroke", { Color = COLORS.Border, Thickness = 1.5, Transparency = 0.3 }, well)
	Kit.text(well, if p.tokens > 1 then "+" .. p.tokens else "+", UDim2.fromScale(1, 1), UDim2.new(), nil, { name = "Plus", font = FONTS.Heavy, textSize = 20, zIndex = 3 })
	Kit.text(row, p.title, UDim2.new(1, -84, 0, 18), UDim2.fromOffset(76, 6), nil, { name = "Title", font = FONTS.Heavy, textSize = 16, alignX = Enum.TextXAlignment.Left, zIndex = 2 })
	Kit.text(row, p.subtitle, UDim2.new(1, -84, 0, 12), UDim2.fromOffset(76, 22), nil, { name = "Subtitle", font = FONTS.Bold, textSize = 10, color = COLORS.Muted, alignX = Enum.TextXAlignment.Left, zIndex = 2 })

	if p.creditPrice then
		local crButton = Kit.button(row, Common.cr(p.creditPrice), {
			name = "AddCredits",
			variant = "primary",
			size = UDim2.fromOffset(118, 44),
			position = UDim2.fromOffset(76, 30),
			textSize = 14,
			zIndex = 2,
		})
		crButton.Activated:Connect(function()
			addLine(sku, "CR")
		end)
	end
	local robuxButton = Kit.button(row, ROBUX .. " " .. tostring(p.displayRobux), {
		name = "AddRobux",
		size = UDim2.fromOffset(130, 44),
		position = UDim2.new(1, -6, 0, 30),
		anchor = Vector2.new(1, 0),
		textSize = 14,
		zIndex = 2,
	})
	robuxButton.Activated:Connect(function()
		local robuxSku = rowRobuxSku(sku) -- revive_1 becomes revive_loyal once earned
		if robuxReady(robuxSku) and canBuy(robuxSku) then
			addLine(robuxSku, "Robux")
		end
	end)
	robuxButtons[sku] = robuxButton
end

-- SPECIAL row: R$1 and R$2 one-time offers (shown once unlocked, hidden once used).
local function buildSpecials(body: Frame, y: number)
	local row = Kit.panel(body, UDim2.fromOffset(LEFT_W, ROW_H), UDim2.fromOffset(0, y), nil, { name = "Offer_Special", style = "fill", color = COLORS.GraphiteRaised })
	Kit.new("UIStroke", { Color = SPECIAL_GOLD, Thickness = 1.5, Transparency = 0.2 }, row)
	Kit.text(row, "SPECIAL", UDim2.fromOffset(64, 18), UDim2.fromOffset(8, 6), nil, { name = "Tag", font = FONTS.Heavy, textSize = 14, color = SPECIAL_GOLD, alignX = Enum.TextXAlignment.Left, zIndex = 2 })
	specialNote = Kit.text(row, "", UDim2.new(1, -84, 0, 24), UDim2.fromOffset(76, 4), nil, {
		name = "Note",
		font = FONTS.Bold,
		textSize = 9,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
		zIndex = 2,
	})
	for i, sku in ReviveShop.SpecialOrder do
		local p = product(sku)
		local button = Kit.button(row, ROBUX .. " " .. tostring(p.displayRobux), {
			name = "AddSpecial_" .. sku,
			variant = "primary",
			fill = Color3.fromRGB(46, 184, 92),
			size = UDim2.fromOffset(118, 44),
			position = UDim2.fromOffset(76 + (i - 1) * 126, 30),
			textSize = 14,
			zIndex = 2,
		})
		button.Activated:Connect(function()
			if robuxReady(sku) and canBuy(sku) then
				addLine(sku, "Robux")
			end
		end)
		specialButtons[sku] = button
	end
end

local function build(): Kit.Modal
	local m = Kit.modal("BlacklineRevives", {
		title = "HQ / CART \u{00B7} REVIVE TOKENS",
		size = MODAL_SIZE,
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body = m.body

	balanceLabel = Kit.text(body, "", UDim2.fromOffset(LEFT_W, 18), UDim2.fromOffset(0, 0), nil, {
		name = "Balances",
		font = FONTS.Heavy,
		textSize = 11,
		color = Common.CreditColor,
		alignX = Enum.TextXAlignment.Left,
	})
	buildOffer(body, "revive_1", 20)
	buildOffer(body, "revive_3", 20 + (ROW_H + 4))
	buildSpecials(body, 20 + 2 * (ROW_H + 4))
	local anyLive = false
	for _, sku in ReviveShop.Order do
		anyLive = anyLive or robuxReady(sku)
	end
	Kit.text(
		body,
		string.format(
			"CHECKOUT (HQ): purchases add revive tokens to your account. Using one when you're downed or eliminated is a separate action in the match: full health, up to %d revives per match, eligible modes only.",
			ReviveShop.MaxUsesPerMatch
		) .. (if anyLive then "" else "\nROBUX: COMING SOON (the developer products are not created yet)."),
		UDim2.fromOffset(LEFT_W, 50),
		UDim2.fromOffset(0, 20 + 3 * (ROW_H + 4)),
		nil,
		{ name = "Note", font = FONTS.Bold, textSize = 10, color = COLORS.Muted, alignX = Enum.TextXAlignment.Left, alignY = Enum.TextYAlignment.Top, wrap = true }
	)

	Kit.text(body, "CART", UDim2.fromOffset(CART_W, 18), UDim2.fromOffset(CART_X, 0), nil, { name = "CartTitle", font = FONTS.Heavy, textSize = 13, alignX = Enum.TextXAlignment.Left })
	local list: Frame = Kit.new("Frame", {
		Name = "CartLines",
		Size = UDim2.fromOffset(CART_W, 3 * (LINE_H + 4)),
		Position = UDim2.fromOffset(CART_X, 22),
		BackgroundTransparency = 1,
	}, body)
	Kit.list(list, Enum.FillDirection.Vertical, 4, Enum.HorizontalAlignment.Left, Enum.VerticalAlignment.Top)
	cartList = list
	emptyLabel = Kit.text(body, "Tap a price to add a pack.\nEach line checks out on its own.", UDim2.fromOffset(CART_W, 40), UDim2.fromOffset(CART_X, 40), nil, {
		name = "Empty",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Muted,
		wrap = true,
	})
	totalsLabel = Kit.text(body, "", UDim2.fromOffset(CART_W, 30), UDim2.fromOffset(CART_X, 212), nil, {
		name = "Totals",
		font = FONTS.Heavy,
		textSize = 9,
		alignX = Enum.TextXAlignment.Left,
		alignY = Enum.TextYAlignment.Top,
		wrap = true,
	})
	local refresh = Kit.button(body, "REFRESH PRICES", {
		name = "RefreshPrices",
		size = UDim2.fromOffset(CART_W, 44),
		position = UDim2.fromOffset(CART_X, 242),
		textSize = 12,
	})
	refresh.Activated:Connect(refreshPrices)

	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	MarketplaceService.PromptProductPurchaseFinished:Connect(onPromptFinished)
	for _, name in { "Credits", "ReviveTokens" } do
		player:GetAttributeChangedSignal(name):Connect(paintOffers)
	end
	for _, name in { "ReviveRobuxBuys", "ReviveSpecials" } do
		player:GetAttributeChangedSignal(name):Connect(paintCart) -- offers and line eligibility
	end
	task.spawn(function()
		while true do
			task.wait(0.5)
			if #lines > 0 then
				tick()
			end
		end
	end)
	refreshPrices()
	paintCart()
	return m
end

function RevivePanel.open()
	local m = modal or build()
	modal = m
	paintCart()
	m:open()
end

return RevivePanel
