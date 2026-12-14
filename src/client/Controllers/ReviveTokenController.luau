--!strict
-- The paid revive panel on the downed / death screen (server: ReviveTokenSystem; config
-- shared/ReviveShop; docs/blackline/REVIVE_SHOP.md).
-- Shows when the server published an offer for this life (player attributes ReviveTicket,
-- ReviveTicketKind, ReviveTicketAt, ReviveOffer) and a revive is left this match (ReviveUsesLeft).
--   REVIVE NOW  R$x  [U / D-pad up]     big green button: Robux developer product. Tells the server
--                                       the life it is for (ReviveToken("Intent")), then opens the
--                                       Roblox prompt. The granted receipt revives at once while this
--                                       life lasts, else the token is kept (FlowNotice ReviveKept).
--                                       SPECIAL / LOYAL offers replace R$5 when the player has them.
--                                       Product id 0 = "SOON" (disabled).
--   USE TOKEN (n) [T / D-pad left]      only with a stored token: ReviveToken("Use")
--   REVIVE 89 CR  [J / D-pad down]      Credits; tap twice (the second tap confirms the price shown):
--                                       ReviveToken("Credits", ticket, price, PriceVersion)
--   FREE RESPAWN  [Y / D-pad right]     downed: bleed out now; dead: close (the respawn is automatic)
-- Desktop: a dead player's cursor is freed while the panel shows; a downed player holds Alt.
-- Sits above DownedController's "YOU'RE DOWN" panel; for a dead player it is the death panel.

local ContextActionService = game:GetService("ContextActionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local ReviveShop = require(Shared.ReviveShop)
local Kit = require(script.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local ReviveTokenController = {}

local SIZE = Vector2.new(400, 80) -- a slim strip (was a 420 x 156 card with a 54 px green button)
local PAD = 8
local ROW_Y = 20
local ROW_H = 44 -- Kit.button never renders under Kit.Layout.MinTouch
local ROW_GAP = 5
local PENDING_TIMEOUT = 8 -- seconds without an answer before the buttons free up (client wait only)
local ROBUX_WAIT_TIMEOUT = 60 -- seconds a paid purchase waits for the receipt before saying so
local GREEN = Color3.fromRGB(46, 184, 92)
local SPECIAL_GOLD = Color3.fromRGB(255, 196, 64)
local CREDIT = Color3.fromRGB(255, 176, 48)
local ACTIONS = {
	Use = "BlacklineReviveUse",
	Respawn = "BlacklineReviveRespawn",
	Robux = "BlacklineReviveRobux",
	Credits = "BlacklineReviveCredits",
	Cursor = "BlacklineReviveCursor",
}

type Ui = {
	gui: ScreenGui,
	title: TextLabel,
	stock: TextLabel,
	tag: TextLabel,
	status: TextLabel,
	robux: Kit.Button,
	use: Kit.Button,
	credits: Kit.Button,
	respawn: Kit.Button,
}

type RobuxState = "idle" | "waiting" | "paid" | "canceled"

local ui: Ui? = nil
local shownTicket: number? = nil -- ticket the panel currently shows (nil = hidden)
local dismissedTicket: number? = nil
-- The body that chose FREE RESPAWN while downed: its bleed-out issues a fresh "Dead" ticket, which
-- must not pop the panel straight back up for the same life.
local dismissedCharacter: Model? = nil
local pendingTicket: number? = nil -- a Use / Credits request is in flight
local pendingAt = 0
local errorText = ""
local dirty = true
local bound = false
local creditConfirmUntil = 0
local creditConfirmPrice = 0
local robuxState: RobuxState = "idle"
local robuxProductId = 0
local robuxAt = 0
local cursorFreed = false
local iconBefore: boolean? = nil
local livePrice: { [number]: number } = {} -- productId -> live Robux price
local priceAsked: { [number]: boolean } = {}

local function numberAttr(name: string): number?
	local value = player:GetAttribute(name)
	return if typeof(value) == "number" and value == value then value else nil
end

local function currentOffer(): ReviveShop.Product
	return ReviveShop.singleOffer(numberAttr("ReviveRobuxBuys") or 0, ReviveShop.parseSpecials(player:GetAttribute("ReviveSpecials")))
end

local function robuxPrice(product: ReviveShop.Product): number
	local id = product.productId
	if id ~= 0 and not priceAsked[id] then
		priceAsked[id] = true
		task.spawn(function()
			local ok, info = pcall(function()
				return MarketplaceService:GetProductInfo(id, Enum.InfoType.Product)
			end)
			if ok and typeof(info) == "table" and typeof(info.PriceInRobux) == "number" then
				livePrice[id] = info.PriceInRobux
				dirty = true
			end
		end)
	end
	return livePrice[id] or product.displayRobux
end

local function build(): Ui
	local gui = Kit.screen("BlacklineReviveToken", 9)
	gui.Enabled = false
	-- Same screen space as DownedController's panel (IgnoreGuiInset, centred at 0.62): this panel sits
	-- just ABOVE it, because below it does not fit a 375 px tall phone.
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	local holder = Kit.canvas(gui, SIZE, { name = "Holder", position = UDim2.new(0.5, 0, 0.62, -54), anchor = Vector2.new(0.5, 1) })
	local panel = Kit.panel(holder, UDim2.fromScale(1, 1), UDim2.new(), nil, { name = "Panel" })
	-- One slim strip: a title line, one row of buttons (Kit.button's 44 px touch minimum), a status line.
	local title = Kit.text(panel, "", UDim2.new(0.5, 0, 0, 14), UDim2.fromOffset(PAD, 4), nil, {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 12,
		alignX = Enum.TextXAlignment.Left,
	})
	local stock = Kit.text(panel, "", UDim2.new(0.55, -PAD, 0, 14), UDim2.new(1, -PAD, 0, 4), Vector2.new(1, 0), {
		name = "Stock",
		font = FONTS.Bold,
		textSize = 10,
		color = COLORS.Muted,
		alignX = Enum.TextXAlignment.Right,
	})
	local robux = Kit.button(panel, "REVIVE", {
		name = "ReviveNow",
		variant = "primary",
		fill = GREEN,
		size = UDim2.fromOffset(150, ROW_H),
		position = UDim2.fromOffset(PAD, ROW_Y),
		textSize = 14,
	})
	local tag = Kit.text(robux.root, "", UDim2.fromOffset(48, 12), UDim2.new(1, -3, 0, 2), Vector2.new(1, 0), {
		name = "Tag",
		font = FONTS.Heavy,
		textSize = 9,
		color = Color3.fromRGB(20, 20, 20),
	})
	tag.BackgroundTransparency = 0
	tag.BackgroundColor3 = SPECIAL_GOLD
	tag.Visible = false
	tag.ZIndex = 10
	local use = Kit.button(panel, "TOKEN", { name = "UseToken", size = UDim2.fromOffset(80, ROW_H), position = UDim2.fromOffset(160, ROW_Y), textSize = 12 })
	local credits = Kit.button(panel, "CR", { name = "ReviveCredits", size = UDim2.fromOffset(80, ROW_H), position = UDim2.fromOffset(245, ROW_Y), textSize = 12 })
	local respawn = Kit.button(panel, "RESPAWN", { name = "FreeRespawn", size = UDim2.fromOffset(80, ROW_H), position = UDim2.fromOffset(330, ROW_Y), textSize = 11 })
	local status = Kit.text(panel, "", UDim2.new(1, -PAD * 2, 0, 11), UDim2.new(0.5, 0, 1, -3), Vector2.new(0.5, 1), {
		name = "Status",
		font = FONTS.Bold,
		textSize = 9,
		color = COLORS.Muted,
	})
	return { gui = gui, title = title, stock = stock, tag = tag, status = status, robux = robux, use = use, credits = credits, respawn = respawn }
end

-- The ticket to offer now, or nil.
local function offerTicket(): number?
	if not ReviveShop.UseEnabled then
		return nil
	end
	local ticket = numberAttr("ReviveTicket")
	if ticket == nil or ticket == dismissedTicket or player:GetAttribute("ReviveOffer") ~= true then
		return nil
	end
	if (numberAttr("ReviveUsesLeft") or 0) < 1 then
		return nil
	end
	local kind = player:GetAttribute("ReviveTicketKind")
	if kind == "Downed" then
		local character = player.Character
		if not (character and character:GetAttribute("Downed") == true) then
			return nil
		end
	elseif kind == "Dead" then
		if dismissedCharacter ~= nil and player.Character == dismissedCharacter then
			return nil
		end
		local at = numberAttr("ReviveTicketAt") or 0
		-- An open Robux checkout holds the respawn (ReviveHoldUntil), so the panel stays.
		local deadline = math.max(at + Config.Match.RespawnSeconds, numberAttr("ReviveHoldUntil") or 0)
		if workspace:GetServerTimeNow() > deadline - ReviveShop.DeadRequestMargin then
			return nil
		end
	else
		return nil
	end
	return ticket
end

local function busy(): boolean
	return pendingTicket ~= nil or robuxState == "waiting" or robuxState == "paid"
end

local function sendUse()
	local ticket = shownTicket
	if ticket == nil or busy() or (numberAttr("ReviveTokens") or 0) < 1 then
		return
	end
	pendingTicket = ticket
	pendingAt = os.clock()
	errorText = ""
	dirty = true
	Net.event("ReviveToken"):FireServer("Use", ticket)
end

local function sendCredits()
	local ticket = shownTicket
	local price = numberAttr("ReviveCreditPrice")
	if ticket == nil or busy() or price == nil then
		return
	end
	dirty = true
	if os.clock() > creditConfirmUntil or creditConfirmPrice ~= price then
		-- First tap: show the exact price to confirm (a second tap inside the window sends it).
		creditConfirmUntil = os.clock() + ReviveShop.CreditConfirmSeconds
		creditConfirmPrice = price
		errorText = ""
		return
	end
	creditConfirmUntil = 0
	pendingTicket = ticket
	pendingAt = os.clock()
	errorText = ""
	Net.event("ReviveToken"):FireServer("Credits", ticket, price, ReviveShop.PriceVersion)
end

local function sendRobux()
	local ticket = shownTicket
	if ticket == nil or busy() then
		return
	end
	local product = currentOffer()
	if product.productId == 0 then
		errorText = "ROBUX REVIVES ARE COMING SOON"
		dirty = true
		return
	end
	robuxState = "waiting"
	robuxProductId = product.productId
	robuxAt = os.clock()
	errorText = ""
	dirty = true
	Net.event("ReviveToken"):FireServer("Intent", ticket, product.sku)
	local ok = pcall(function()
		MarketplaceService:PromptProductPurchase(player, product.productId)
	end)
	if not ok then
		robuxState = "idle"
		errorText = "THE ROBLOX PURCHASE WINDOW DIDN'T OPEN"
		Net.event("ReviveToken"):FireServer("IntentEnd", ticket) -- the server paused the clock for it
	end
end

local function sendRespawn()
	local ticket = shownTicket
	if ticket == nil then
		return
	end
	-- Never blocked by another request: the free respawn must always work.
	if player:GetAttribute("ReviveTicketKind") == "Downed" then
		dismissedCharacter = player.Character
		Net.event("ReviveToken"):FireServer("Respawn", ticket)
	end
	dismissedTicket = ticket -- dead: just close it; the free respawn is on its way
end

local function setCursorFree(on: boolean)
	local r = ui
	if r == nil or on == cursorFreed then
		return
	end
	cursorFreed = on
	r.robux.root.Modal = on -- a visible Modal button frees the first-person mouse lock
	if on and iconBefore == nil then
		iconBefore = UserInputService.MouseIconEnabled
		UserInputService.MouseIconEnabled = true
	elseif not on and iconBefore ~= nil then
		UserInputService.MouseIconEnabled = iconBefore
		iconBefore = nil
	end
end

local function bindKeys(on: boolean)
	if on == bound then
		return
	end
	bound = on
	local K = ReviveShop.Keys
	if on then
		local priority = Enum.ContextActionPriority.High.Value + 10
		local function bind(name: string, fn: () -> (), ...: Enum.KeyCode)
			ContextActionService:BindActionAtPriority(name, function(_, state)
				if state == Enum.UserInputState.Begin then
					fn()
				end
				return Enum.ContextActionResult.Sink
			end, false, priority, ...)
		end
		bind(ACTIONS.Use, sendUse, K.Use, K.UsePad)
		bind(ACTIONS.Respawn, sendRespawn, K.Respawn, K.RespawnPad)
		bind(ACTIONS.Robux, sendRobux, K.Robux, K.RobuxPad)
		bind(ACTIONS.Credits, sendCredits, K.Credits, K.CreditsPad)
		-- Downed players keep mouse look: holding Alt frees the cursor to click the panel.
		ContextActionService:BindActionAtPriority(ACTIONS.Cursor, function(_, state)
			if player:GetAttribute("ReviveTicketKind") == "Downed" then
				setCursorFree(state == Enum.UserInputState.Begin)
			end
			return Enum.ContextActionResult.Pass
		end, false, priority, Enum.KeyCode.LeftAlt, Enum.KeyCode.RightAlt)
	else
		for _, name in ACTIONS do
			ContextActionService:UnbindAction(name)
		end
	end
end

local function paint(r: Ui, ticket: number)
	local kind = player:GetAttribute("ReviveTicketKind")
	local tokens = math.floor(numberAttr("ReviveTokens") or 0)
	local left = math.floor(numberAttr("ReviveUsesLeft") or 0)
	local price = numberAttr("ReviveCreditPrice")
	local touch = Kit.isTouch()
	local function key(k: string): string
		return if touch then "" else " [" .. k .. "]"
	end

	local nowAt = workspace:GetServerTimeNow()
	local held = (numberAttr("ReviveHoldUntil") or 0) > nowAt
	if held then
		r.title.Text = "CHECKING OUT \u{00B7} CLOCK PAUSED"
		r.title.TextColor3 = SPECIAL_GOLD
	elseif kind == "Downed" then
		local untilAt = player.Character and player.Character:GetAttribute("DownedUntil")
		local secs = if typeof(untilAt) == "number" then math.max(0, math.ceil(untilAt - nowAt)) else 0
		r.title.Text = string.format("DOWNED \u{00B7} %ds", secs)
		r.title.TextColor3 = COLORS.Text
	else
		r.title.Text = "ELIMINATED"
		r.title.TextColor3 = COLORS.Text
	end
	r.stock.Text = string.format("TOKENS %d \u{00B7} %d/%d LEFT", tokens, left, ReviveShop.MaxUsesPerMatch)

	-- The Robux button leads the row.
	local offer = currentOffer()
	local robuxLabel: string
	if robuxState == "waiting" then
		robuxLabel = "WAITING..."
	elseif robuxState == "paid" then
		robuxLabel = "REVIVING..."
	elseif robuxState == "canceled" then
		robuxLabel = "CANCELED"
	elseif offer.productId == 0 then
		robuxLabel = string.format("R$%d \u{00B7} SOON", offer.displayRobux)
	else
		robuxLabel = string.format("REVIVE R$%d%s", robuxPrice(offer), key("U"))
	end
	r.robux:setLabel(robuxLabel)
	r.robux:setEnabled(offer.productId ~= 0 and robuxState ~= "waiting" and robuxState ~= "paid" and pendingTicket == nil)
	r.tag.Text = offer.tag or ""
	r.tag.Visible = offer.tag ~= nil

	-- Then only the buttons that apply.
	local pending = pendingTicket == ticket
	local row: { Kit.Button } = { r.robux }
	r.use.root.Visible = tokens >= 1
	if tokens >= 1 then
		r.use:setLabel(if pending then "..." else string.format("TOKEN %d%s", tokens, key("T")))
		r.use:setEnabled(not busy())
		table.insert(row, r.use)
	end
	r.credits.root.Visible = price ~= nil
	if price ~= nil then
		local confirming = os.clock() <= creditConfirmUntil and creditConfirmPrice == price
		r.credits:setLabel(if confirming then string.format("PAY %d?", price) else string.format("%d CR%s", price, key("J")))
		r.credits.label.TextColor3 = if confirming then COLORS.Text else CREDIT
		r.credits:setSelected(confirming)
		r.credits:setEnabled(not busy())
		table.insert(row, r.credits)
	end
	if kind == "Dead" then
		local at = numberAttr("ReviveTicketAt") or 0
		local countdown = math.max(0, math.ceil(at + Config.Match.RespawnSeconds - nowAt))
		r.respawn:setLabel(if held then "RESPAWN" else string.format("RESPAWN %ds", countdown))
	else
		r.respawn:setLabel("RESPAWN" .. key("Y"))
	end
	r.respawn:setEnabled(true)
	table.insert(row, r.respawn)
	-- The Robux button gets a wider share of the strip than the others.
	local weights = 0
	for i in row do
		weights += if i == 1 then 1.7 else 1
	end
	local unit = (SIZE.X - PAD * 2 - ROW_GAP * (#row - 1)) / weights
	local x = PAD
	for i, button in row do
		local width = unit * (if i == 1 then 1.7 else 1)
		button.root.Size = UDim2.fromOffset(width, ROW_H)
		button.root.Position = UDim2.fromOffset(x, ROW_Y)
		x += width + ROW_GAP
	end

	r.status.TextColor3 = if errorText ~= "" then COLORS.Bad else COLORS.Muted
	if errorText ~= "" then
		r.status.Text = errorText
	elseif held then
		r.status.Text = "THE TIMER WAITS WHILE THE ROBLOX WINDOW IS OPEN"
	elseif kind == "Downed" and not touch then
		r.status.Text = "FULL HEALTH \u{00B7} NOTHING CHARGED IF IT FAILS \u{00B7} HOLD ALT FOR THE MOUSE"
	else
		r.status.Text = "FULL HEALTH \u{00B7} NOTHING CHARGED IF IT FAILS"
	end
end

local function hide()
	shownTicket = nil
	errorText = ""
	creditConfirmUntil = 0
	setCursorFree(false)
	if ui then
		ui.gui.Enabled = false
	end
	bindKeys(false)
end

local lastSecond = -1

local function step()
	if pendingTicket ~= nil and os.clock() - pendingAt > PENDING_TIMEOUT then
		pendingTicket = nil
		errorText = "NO ANSWER FROM THE SERVER. NOTHING WAS CHARGED."
		dirty = true
	end
	-- A canceled label clears after 2 s; a prompt that never reported back frees up after the timeout.
	if (robuxState == "canceled" and os.clock() - robuxAt > 2) or (robuxState == "waiting" and os.clock() - robuxAt > ROBUX_WAIT_TIMEOUT) then
		robuxState = "idle"
		dirty = true
	elseif robuxState == "paid" and os.clock() - robuxAt > ROBUX_WAIT_TIMEOUT then
		robuxState = "idle"
		errorText = "STILL DELIVERING: THE TOKEN ARRIVES IN YOUR INVENTORY"
		dirty = true
	end
	if creditConfirmUntil > 0 and os.clock() > creditConfirmUntil then
		creditConfirmUntil = 0
		dirty = true
	end
	local ticket = offerTicket()
	if ticket == nil and pendingTicket ~= nil and shownTicket == pendingTicket then
		ticket = shownTicket -- keep showing "REVIVING..." until the server answers
	end
	-- (A Robux purchase still open when the life ends is answered by a toast: ReviveKept.)
	if ticket == nil then
		if shownTicket ~= nil then
			hide()
		end
		return
	end
	local r = ui or build()
	ui = r
	if shownTicket ~= ticket then
		shownTicket = ticket
		dirty = true
		if pendingTicket ~= ticket then
			errorText = ""
		end
		r.gui.Enabled = true
		bindKeys(true)
	end
	-- A dead player has nothing else to aim at: free the cursor so the buttons are clickable.
	if player:GetAttribute("ReviveTicketKind") == "Dead" then
		setCursorFree(true)
	end
	local second = math.floor(workspace:GetServerTimeNow())
	if dirty or second ~= lastSecond then
		dirty = false
		lastSecond = second
		paint(r, ticket)
	end
end

local function onNotice(kind: any, text: any)
	local message = if typeof(text) == "string" then text else ""
	if kind == "ReviveUsed" then
		pendingTicket = nil
		robuxState = "idle"
		errorText = ""
		dirty = true
		Kit.toast(message, { tone = "good" })
	elseif kind == "ReviveUseError" then
		pendingTicket = nil
		errorText = string.upper(message)
		dirty = true
		if shownTicket == nil then
			Kit.toast(message, { tone = "bad" })
		end
	elseif kind == "ReviveUsePrice" then
		-- The price moved: show the new one and wait for a fresh confirmation.
		pendingTicket = nil
		creditConfirmUntil = 0
		errorText = string.upper(message)
		dirty = true
	elseif kind == "ReviveKept" then
		robuxState = "idle"
		dirty = true
		Kit.toast(message, { tone = "normal" })
	elseif kind == "ReviveGranted" and robuxState ~= "idle" then
		-- The receipt is saved; ReviveUsed or ReviveKept follows from the server.
		robuxState = "paid"
		robuxAt = os.clock()
		dirty = true
	end
end

function ReviveTokenController.start()
	local r = build()
	ui = r
	r.robux.Activated:Connect(sendRobux)
	r.use.Activated:Connect(sendUse)
	r.credits.Activated:Connect(sendCredits)
	r.respawn.Activated:Connect(sendRespawn)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, productId: number, purchased: boolean)
		if userId ~= player.UserId or productId ~= robuxProductId or robuxState ~= "waiting" then
			return
		end
		robuxAt = os.clock()
		robuxState = if purchased then "paid" else "canceled"
		dirty = true
		if not purchased then
			-- Closed without buying: the server restarts the bleed-out / respawn clock.
			local ticket = numberAttr("ReviveTicket")
			if ticket then
				Net.event("ReviveToken"):FireServer("IntentEnd", ticket)
			end
		end
	end)
	for _, name in { "ReviveTokens", "ReviveUsesLeft", "ReviveCreditPrice", "ReviveRobuxBuys", "ReviveSpecials", "ReviveHoldUntil" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			dirty = true
		end)
	end
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc >= 0.1 then
			acc = 0
			step()
		end
	end)
end

return ReviveTokenController
