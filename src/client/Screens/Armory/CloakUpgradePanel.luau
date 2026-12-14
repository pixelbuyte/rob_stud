--!strict
-- [GadgetsV2] Ghost Module cloak upgrades on the Armory gadget card (docs/blackline/GADGETS_V2.md
-- "Owner feedback pass"). ShopScreen builds one in the detail column and shows it in place of the
-- price box while the selected item is an owned Ghost Module.
--
-- It shows the live cloak duration (Player attribute CloakSeconds, mirrored by UpgradeSystem; the
-- formula in shared/Weapons/GadgetUpgrades is the fallback), the tier (CloakTier) and the next
-- tier's price, and UPGRADE sends GadgetUpgradeBuy(opId, "cloak", tier + 1, shownPrice,
-- PriceVersion). The server answers with FlowNotice UpgradeBought / UpgradeError /
-- UpgradePriceChanged; with no answer in PENDING_TIMEOUT seconds the button frees itself.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local GadgetUpgrades = require(Shared.Weapons.GadgetUpgrades)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)
local Common = require(script.Parent.Common)

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts
local LEFT = Enum.TextXAlignment.Left

local PENDING_TIMEOUT = 8
local MESSAGE_SECONDS = 3

local CloakUpgradePanel = {}

export type Panel = {
	root: Frame,
	setVisible: (self: Panel, visible: boolean) -> (),
	refresh: (self: Panel) -> (),
}

local function numberAttr(name: string, default: number): number
	local value = player:GetAttribute(name)
	return if typeof(value) == "number" then value else default
end

function CloakUpgradePanel.new(parent: Instance, size: UDim2, position: UDim2): Panel
	local root = Kit.panel(parent, size, position, nil, {
		name = "CloakUpgrade",
		style = "fill",
		color = COLORS.GraphiteRaised,
	})
	root.Visible = false
	local title = Kit.text(root, "CLOAK", UDim2.new(1, -132, 0, 18), UDim2.fromOffset(10, 4), nil, {
		name = "Duration",
		font = FONTS.Heavy,
		textSize = 14,
		alignX = LEFT,
		truncate = true,
	})
	local sub = Kit.text(root, "", UDim2.new(1, -132, 0, 14), UDim2.fromOffset(10, 24), nil, {
		name = "Tier",
		font = FONTS.Heavy,
		textSize = 10,
		color = COLORS.Muted,
		alignX = LEFT,
		truncate = true,
	})
	local button = Kit.button(root, "UPGRADE", {
		name = "Upgrade",
		variant = "primary",
		size = UDim2.fromOffset(120, 44),
		position = UDim2.new(1, 0, 0.5, 0),
		anchor = Vector2.new(1, 0.5),
		textSize = 11,
	})

	local pendingUntil = 0
	local message = ""
	local messageUntil = 0
	local messageColor = COLORS.Muted

	local panel: Panel
	local function refresh()
		local tier = math.clamp(math.floor(numberAttr("CloakTier", 0)), 0, GadgetUpgrades.Cloak.MaxTier)
		local level = numberAttr("Level", 1)
		local seconds = numberAttr("CloakSeconds", GadgetUpgrades.cloakSeconds(level, tier))
		title.Text = string.format("CLOAK  %.1f s", seconds)
		local price = GadgetUpgrades.nextPrice(tier)
		local capped = seconds >= GadgetUpgrades.Cloak.Max - 0.005
		local now = os.clock()
		if now < messageUntil and message ~= "" then
			sub.Text = message
			sub.TextColor3 = messageColor
		else
			local nextSeconds = GadgetUpgrades.cloakSeconds(level, tier + 1)
			sub.Text = if price and not capped
				then string.format("TIER %d/%d  ·  LV %d  ·  NEXT %.1f s", tier, GadgetUpgrades.Cloak.MaxTier, level, nextSeconds)
				else string.format("TIER %d/%d  ·  LV %d  ·  MAX %.1f s", tier, GadgetUpgrades.Cloak.MaxTier, level, GadgetUpgrades.Cloak.Max)
			sub.TextColor3 = COLORS.Muted
		end
		if now < pendingUntil then
			button:setLabel("BUYING...")
			button:setEnabled(false)
		elseif price == nil or capped then
			button:setLabel("MAXED")
			button:setEnabled(false)
		else
			button:setLabel("UPGRADE  " .. Common.cr(price))
			button:setEnabled(Common.credits() >= price)
		end
	end

	local function say(text: string, color: Color3)
		message = string.upper(text)
		messageColor = color
		messageUntil = os.clock() + MESSAGE_SECONDS
		refresh()
		task.delay(MESSAGE_SECONDS + 0.05, function()
			if root.Parent then
				refresh()
			end
		end)
	end

	button.Activated:Connect(function()
		if os.clock() < pendingUntil then
			return
		end
		local tier = math.floor(numberAttr("CloakTier", 0))
		local price = GadgetUpgrades.nextPrice(tier)
		if price == nil then
			return
		end
		pendingUntil = os.clock() + PENDING_TIMEOUT
		refresh()
		Net.event("GadgetUpgradeBuy"):FireServer(HttpService:GenerateGUID(false), "cloak", tier + 1, price, GadgetUpgrades.PriceVersion)
		task.delay(PENDING_TIMEOUT + 0.05, function()
			if root.Parent and os.clock() >= pendingUntil and pendingUntil > 0 then
				pendingUntil = 0
				refresh()
			end
		end)
	end)

	Net.event("FlowNotice").OnClientEvent:Connect(function(kind: any, text: any)
		if kind ~= "UpgradeBought" and kind ~= "UpgradeError" and kind ~= "UpgradePriceChanged" then
			return
		end
		pendingUntil = 0
		local body = if typeof(text) == "string" then text else ""
		say(body, if kind == "UpgradeBought" then COLORS.Good else COLORS.Bad)
		if kind == "UpgradeBought" and body ~= "" then
			Kit.toast(body, { tone = "good" })
		end
	end)
	for _, name in { "CloakTier", "CloakSeconds", "Level", "Credits" } do
		player:GetAttributeChangedSignal(name):Connect(function()
			if root.Visible then
				refresh()
			end
		end)
	end

	panel = {
		root = root,
		setVisible = function(_self: Panel, visible: boolean)
			root.Visible = visible
			if visible then
				refresh()
			end
		end,
		refresh = function(_self: Panel)
			refresh()
		end,
	}
	return panel
end

return CloakUpgradePanel
