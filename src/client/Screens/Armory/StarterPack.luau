--!strict
-- Starter Pack offer (server: PurchaseSystem). A modal listing exactly what the pack contains, the
-- real Robux price from MarketplaceService once the product exists, and one Roblox purchase prompt.
-- ProductId 0 (not created yet) shows "Coming soon"; an owner of the pack sees "Owned".

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Kit = require(script.Parent.Parent.Parent.UI.Kit)

local player = Players.LocalPlayer
local PACK = Config.StarterPack

local StarterPack = {}

local modal: any = nil
local buyButton: any = nil
local priceLabel: TextLabel? = nil

local function refresh()
	if buyButton == nil then
		return
	end
	if PACK.ProductId == 0 then
		buyButton:setLabel("COMING SOON")
		buyButton:setEnabled(false)
	elseif player:GetAttribute("StarterPackOwned") then
		buyButton:setLabel("OWNED")
		buyButton:setEnabled(false)
	else
		buyButton:setLabel("BUY")
		buyButton:setEnabled(true)
	end
end

local function build()
	modal = Kit.modal("BlacklineStarterPack", {
		title = "STARTER PACK",
		size = Vector2.new(520, 300),
		exclusive = false, -- opens over the Armory without closing it
		displayOrder = 40,
	})
	local body: Frame = modal.body
	Kit.text(body, "One-time pack for new operators. Cosmetics and Credits only: no combat advantage.", UDim2.new(1, -24, 0, 34), UDim2.fromOffset(12, 6), nil, { textSize = 13, wrap = true })
	local lines = { string.format("+%s Credits", tostring(PACK.Credits)) }
	for _, id in PACK.Items do
		table.insert(lines, Kit.itemName(id))
	end
	for i, line in lines do
		Kit.text(body, "\u{2022}  " .. line, UDim2.new(1, -24, 0, 22), UDim2.fromOffset(18, 44 + (i - 1) * 24), nil, { textSize = 15 })
	end
	priceLabel = Kit.text(body, "\u{E002} " .. PACK.DisplayRobux, UDim2.fromOffset(200, 30), UDim2.new(0, 14, 1, -48), nil, { textSize = 20 })
	buyButton = Kit.button(body, "BUY", {
		name = "BuyStarterPack",
		variant = "primary",
		size = UDim2.fromOffset(180, 44),
		position = UDim2.new(1, -14, 1, -54),
		anchor = Vector2.new(1, 0),
	})
	buyButton.Activated:Connect(function()
		if PACK.ProductId ~= 0 and not player:GetAttribute("StarterPackOwned") then
			MarketplaceService:PromptProductPurchase(player, PACK.ProductId)
		end
	end)
	player:GetAttributeChangedSignal("StarterPackOwned"):Connect(refresh)
	if PACK.ProductId ~= 0 then
		task.spawn(function()
			local ok, info = pcall(function()
				return MarketplaceService:GetProductInfo(PACK.ProductId, Enum.InfoType.Product)
			end)
			if ok and info and info.PriceInRobux and priceLabel then
				priceLabel.Text = "\u{E002} " .. tostring(info.PriceInRobux)
			end
		end)
	end
	refresh()
end

function StarterPack.open()
	if modal == nil then
		build()
	end
	refresh()
	modal:open()
end

return StarterPack
