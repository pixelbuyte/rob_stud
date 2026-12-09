--!strict
-- Paid revive token on the downed / death panel (server: ReviveTokenSystem; config shared/ReviveShop).
-- Shows only when the server published an offer for this life (player attributes ReviveTicket,
-- ReviveTicketKind, ReviveTicketAt, ReviveOffer, ReviveUsesLeft) AND a token is in stock
-- (ReviveTokens). Two large actions, never a purchase:
--   USE 1 TOKEN [T / D-pad left]   ReviveToken("Use", ticket): full health at the death spot when safe,
--                                  else the team spawn; the server decides and answers with
--                                  FlowNotice ReviveUsed / ReviveUseError (the token is kept on failure)
--   FREE RESPAWN [Y / D-pad right] downed: bleed out now (ReviveToken("Respawn", ticket));
--                                  dead: dismiss the panel, the normal respawn comes on its own
-- Sits above DownedController's "YOU'RE DOWN" panel; for a dead player it is the death panel.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local ReviveShop = require(Shared.ReviveShop)
local Kit = require(script.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

local ReviveTokenController = {}

local SIZE = Vector2.new(360, 118)
local PENDING_TIMEOUT = 6 -- seconds without an answer before USE frees up again (client wait only)
local ACTION_USE = "BlacklineReviveTokenUse"
local ACTION_RESPAWN = "BlacklineReviveTokenRespawn"

type Ui = {
	gui: ScreenGui,
	title: TextLabel,
	stock: TextLabel,
	status: TextLabel,
	use: Kit.Button,
	respawn: Kit.Button,
}

local ui: Ui? = nil
local shownTicket: number? = nil -- ticket the panel currently shows (nil = hidden)
local dismissedTicket: number? = nil
-- The body that chose FREE RESPAWN while downed: its bleed-out issues a fresh "Dead" ticket, which
-- must not pop the panel straight back up for the same life.
local dismissedCharacter: Model? = nil
local pendingTicket: number? = nil
local pendingAt = 0
local errorText = ""
local lastCountdown = -1
local bound = false

local function numberAttr(name: string): number?
	local value = player:GetAttribute(name)
	return if typeof(value) == "number" and value == value then value else nil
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
	local title = Kit.text(panel, "", UDim2.new(0.5, 0, 0, 20), UDim2.fromOffset(12, 6), nil, {
		name = "Title",
		font = FONTS.Heavy,
		textSize = 15,
		alignX = Enum.TextXAlignment.Left,
	})
	local stock = Kit.text(panel, "", UDim2.new(0.5, -12, 0, 20), UDim2.new(1, -12, 0, 6), Vector2.new(1, 0), {
		name = "Stock",
		font = FONTS.Heavy,
		textSize = 13,
		color = Color3.fromRGB(255, 196, 64),
		alignX = Enum.TextXAlignment.Right,
	})
	local use = Kit.button(panel, "USE 1 TOKEN", {
		name = "UseToken",
		variant = "primary",
		size = UDim2.fromOffset(196, 52),
		position = UDim2.fromOffset(10, 32),
		textSize = 16,
	})
	local respawn = Kit.button(panel, "FREE RESPAWN", {
		name = "FreeRespawn",
		size = UDim2.fromOffset(140, 52),
		position = UDim2.new(1, -10, 0, 32),
		anchor = Vector2.new(1, 0),
		textSize = 13,
	})
	local status = Kit.text(panel, "", UDim2.new(1, -20, 0, 18), UDim2.new(0.5, 0, 1, -8), Vector2.new(0.5, 1), {
		name = "Status",
		font = FONTS.Bold,
		textSize = 11,
		color = COLORS.Muted,
	})
	return { gui = gui, title = title, stock = stock, status = status, use = use, respawn = respawn }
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
	if (numberAttr("ReviveTokens") or 0) < 1 or (numberAttr("ReviveUsesLeft") or 0) < 1 then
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
		if workspace:GetServerTimeNow() > at + Config.Match.RespawnSeconds - ReviveShop.DeadRequestMargin then
			return nil
		end
	else
		return nil
	end
	return ticket
end

local function sendUse()
	local ticket = shownTicket
	if ticket == nil or pendingTicket == ticket then
		return
	end
	pendingTicket = ticket
	pendingAt = os.clock()
	errorText = ""
	lastCountdown = -1 -- repaint now: REVIVING... and both buttons disabled
	Net.event("ReviveToken"):FireServer("Use", ticket)
end

local function sendRespawn()
	local ticket = shownTicket
	if ticket == nil or pendingTicket == ticket then
		return
	end
	if player:GetAttribute("ReviveTicketKind") == "Downed" then
		dismissedCharacter = player.Character
		Net.event("ReviveToken"):FireServer("Respawn", ticket)
	end
	dismissedTicket = ticket -- dead: just close it; the free respawn is on its way
end

local function bindKeys(on: boolean)
	if on == bound then
		return
	end
	bound = on
	if on then
		local priority = Enum.ContextActionPriority.High.Value + 10
		ContextActionService:BindActionAtPriority(ACTION_USE, function(_, state)
			if state == Enum.UserInputState.Begin then
				sendUse()
			end
			return Enum.ContextActionResult.Sink
		end, false, priority, ReviveShop.Keys.Use, ReviveShop.Keys.UsePad)
		ContextActionService:BindActionAtPriority(ACTION_RESPAWN, function(_, state)
			if state == Enum.UserInputState.Begin then
				sendRespawn()
			end
			return Enum.ContextActionResult.Sink
		end, false, priority, ReviveShop.Keys.Respawn, ReviveShop.Keys.RespawnPad)
	else
		ContextActionService:UnbindAction(ACTION_USE)
		ContextActionService:UnbindAction(ACTION_RESPAWN)
	end
end

local function paint(r: Ui, ticket: number)
	local kind = player:GetAttribute("ReviveTicketKind")
	local tokens = numberAttr("ReviveTokens") or 0
	r.title.Text = if kind == "Downed" then "DOWNED" else "ELIMINATED"
	r.stock.Text = "REVIVE TOKENS: " .. tostring(math.floor(tokens))
	local pending = pendingTicket == ticket
	r.use:setLabel(if pending then "REVIVING..." else "USE 1 TOKEN [T]")
	r.use:setEnabled(not pending)
	if kind == "Downed" then
		r.respawn:setLabel("FREE RESPAWN [Y]")
	end
	r.respawn:setEnabled(not pending)
	r.status.TextColor3 = if errorText ~= "" then COLORS.Bad else COLORS.Muted
	r.status.Text = if errorText ~= "" then errorText else "FULL HEALTH \u{00B7} ONE TOKEN PER MATCH \u{00B7} NO TOKEN IS SPENT IF IT FAILS"
end

local function step()
	if pendingTicket ~= nil and os.clock() - pendingAt > PENDING_TIMEOUT then
		pendingTicket = nil
		errorText = "NO ANSWER FROM THE SERVER. YOUR TOKEN IS SAFE."
		lastCountdown = -1
	end
	local ticket = offerTicket()
	if ticket == nil and pendingTicket ~= nil and shownTicket == pendingTicket then
		ticket = shownTicket -- keep showing "REVIVING..." until the server answers
	end
	if ticket == nil then
		if shownTicket ~= nil then
			shownTicket = nil
			errorText = ""
			if ui then
				ui.gui.Enabled = false
			end
			bindKeys(false)
		end
		return
	end
	local r = ui or build()
	ui = r
	if shownTicket ~= ticket then
		shownTicket = ticket
		lastCountdown = -1
		if pendingTicket ~= ticket then
			errorText = ""
		end
		r.gui.Enabled = true
		bindKeys(true)
	end
	-- Repaint on change only: the countdown second, or a state flip (lastCountdown reset).
	local countdown = 0
	if player:GetAttribute("ReviveTicketKind") == "Dead" then
		local at = numberAttr("ReviveTicketAt") or 0
		countdown = math.max(0, math.ceil(at + Config.Match.RespawnSeconds - workspace:GetServerTimeNow()))
	end
	if countdown ~= lastCountdown then
		lastCountdown = countdown
		if player:GetAttribute("ReviveTicketKind") == "Dead" then
			r.respawn:setLabel(string.format("FREE RESPAWN %ds", countdown))
		end
		paint(r, ticket)
	end
end

local function onNotice(kind: any, text: any)
	if kind ~= "ReviveUsed" and kind ~= "ReviveUseError" then
		return
	end
	local message = if typeof(text) == "string" then text else ""
	pendingTicket = nil
	lastCountdown = -1
	if kind == "ReviveUsed" then
		errorText = ""
		Kit.toast(message, { tone = "good" })
	else
		errorText = string.upper(message)
		if shownTicket == nil then
			Kit.toast(message, { tone = "bad" })
		end
	end
end

function ReviveTokenController.start()
	local r = build()
	ui = r
	r.use.Activated:Connect(sendUse)
	r.respawn.Activated:Connect(sendRespawn)
	Net.event("FlowNotice").OnClientEvent:Connect(onNotice)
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
