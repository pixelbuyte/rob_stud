--!strict
-- BLACKLINE Robux purchases: the game's only MarketplaceService.ProcessReceipt.
-- Today it sells one product, the Starter Pack (Config.StarterPack). While its ProductId is 0 the
-- product does not exist and nothing can be bought (the shop shows "Coming soon"): the OWNER creates
-- the developer product in Creator Hub, confirms the price, and puts the id in Config.StarterPack.
--
-- Grant rules (receipt idempotency):
--   * a receipt is granted only into a loaded, saving profile (volatile / not loaded -> NotProcessedYet,
--     Roblox retries later);
--   * profile.receipts[PurchaseId] marks a grant; a receipt seen again is never granted twice;
--   * PurchaseGranted is returned only after DataService.saveNow succeeds, so a failed save is retried
--     by Roblox without granting again.
-- Known limit before going live: DataService has no cross-server session lock (see its header).
--
-- Player attribute StarterPackOwned (true once any Starter Pack receipt is in the profile).
--
-- Revive tokens (shared/ReviveShop.luau, docs/blackline/REVIVE_SHOP.md): developer products
-- revive_1, revive_3, revive_special_1, revive_special_2 and revive_loyal. The receipt, the tokens
-- and the counters (reviveRobuxBuys for loyalty, reviveSpecials for the one-time offers) go into the
-- profile in ONE update (the receipt key is the idempotency key). A revive receipt is always
-- granted, even when the player was not eligible for that offer: money already taken is never
-- refused. FlowNotice ReviveGranted and the ReviveGranted signal (ReviveTokenSystem: use the token
-- at once when the purchase came from the downed / death panel) fire only after the save succeeded.
-- ProductId 0 = not created yet: no receipt can match it.
-- Studio test stub: PurchaseSystem.devReceipt(player, sku, purchaseId) runs a fake receipt through
-- this same handler (no Robux, Studio only; DevCommands /cwrevive receipt | now).

local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Net = require(Shared.Net)
local DataService = require(script.Parent.DataService)
local Season = require(Shared.Season)
local ReviveShop = require(Shared.ReviveShop)
local Signal = require(Shared.Util.Signal)

local PurchaseSystem = {}

-- (player, product: ReviveShop.Product, isTest: boolean) after a revive receipt is granted AND saved
-- (also on a Roblox retry of a receipt granted earlier). Handlers run in their own thread.
PurchaseSystem.ReviveGranted = Signal.new()

local PACK = Config.StarterPack

-- Studio-only fake product ids for devReceipt: negative and unique per sku, so they can never be a
-- real product and never collide (several products grant 1 token).
local testProducts: { [number]: ReviveShop.Product } = {}
local function testIdFor(product: ReviveShop.Product): number
	return -(100 + (table.find(ReviveShop.Order, product.sku) or 0))
end

local function packOwned(profile: any): boolean
	if PACK.ProductId == 0 then
		return false
	end
	for _, productId in profile.receipts do
		if productId == PACK.ProductId then
			return true
		end
	end
	return false
end

local function grantStarterPack(profile: any)
	profile.credits += PACK.Credits
	for _, id in PACK.Items do
		profile.owned[id] = true
	end
end

local function processReceipt(info: any): Enum.ProductPurchaseDecision
	local player = Players:GetPlayerByUserId(info.PlayerId)
	if player == nil then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local profile = DataService.get(player)
	if profile == nil or DataService.isVolatile(player) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local purchaseId = tostring(info.PurchaseId)
	local revive = ReviveShop.productForId(info.ProductId) or testProducts[info.ProductId]
	local reviveNotice: string? = nil
	if revive then
		-- Also on a Roblox retry whose grant is already in the profile (an earlier saveNow failed):
		-- the client line waits for ReviveGranted, and this is the one PurchaseGranted for the receipt.
		local product = revive :: ReviveShop.Product
		reviveNotice = if profile.receipts[purchaseId] == nil
			then string.format("+%d %srevive token%s added", product.tokens, if product.tag then product.tag .. " " else "", if product.tokens == 1 then "" else "s")
			else "Revive token purchase delivered"
		if testProducts[info.ProductId] then
			-- The Studio stub must never read like a real paid purchase.
			reviveNotice = "STUDIO TEST RECEIPT (no Robux): " .. (reviveNotice :: string)
		end
	end
	if revive and profile.receipts[purchaseId] == nil then
		local product = revive :: ReviveShop.Product
		-- Always granted (eligibility only limits what the shop offers). Counters in the same update.
		DataService.update(player, function(p)
			p.receipts[purchaseId] = info.ProductId
			p.reviveTokens = math.min(p.reviveTokens + product.tokens, 1e6)
			if ReviveShop.countsForLoyalty(product) then
				p.reviveRobuxBuys = math.min(p.reviveRobuxBuys + 1, 1e6)
			end
			if product.kind == "Special" then
				p.reviveSpecials[product.sku] = true
			end
		end)
	elseif profile.receipts[purchaseId] == nil then
		-- Season premium (shared/Season.luau): the receipt itself is the grant; SeasonSystem sees it
		-- on the next profile change and pays every premium tier already reached.
		local seasonDef: Season.Def? = nil
		for _, def in Season.List do
			if def.premiumProductId ~= 0 and def.premiumProductId == info.ProductId then
				seasonDef = def
			end
		end
		if seasonDef then
			DataService.update(player, function(p)
				p.receipts[purchaseId] = info.ProductId
			end)
			Net.event("FlowNotice"):FireClient(player, "Purchase", "Season " .. seasonDef.number .. " premium unlocked: " .. seasonDef.name)
		else
			if info.ProductId ~= PACK.ProductId or PACK.ProductId == 0 then
				warn("[Blackline] receipt for an unknown product " .. tostring(info.ProductId))
				return Enum.ProductPurchaseDecision.NotProcessedYet
			end
			DataService.update(player, function(p)
				p.receipts[purchaseId] = info.ProductId
				grantStarterPack(p)
			end)
			player:SetAttribute("StarterPackOwned", true)
			Net.event("FlowNotice"):FireClient(player, "Purchase", "Starter Pack added: +" .. PACK.Credits .. " Credits and 3 cosmetics")
		end
	end
	-- Granted (now or earlier): confirm only once the profile holding the grant is stored.
	if DataService.saveNow(player) then
		if reviveNotice and player.Parent == Players then
			Net.event("FlowNotice"):FireClient(player, "ReviveGranted", reviveNotice)
			PurchaseSystem.ReviveGranted:Fire(player, revive, testProducts[info.ProductId] ~= nil)
		end
		return Enum.ProductPurchaseDecision.PurchaseGranted
	end
	return Enum.ProductPurchaseDecision.NotProcessedYet
end

-- Studio test stub (never live): sends a fake revive-pack receipt through processReceipt, so the
-- grant-once rule can be checked without Robux. Repeat the same purchaseId to test a duplicate.
function PurchaseSystem.devReceipt(player: Player, sku: string, purchaseId: string): string
	if not RunService:IsStudio() then
		return "Studio only"
	end
	local product = ReviveShop.product(sku)
	if product == nil then
		return "Unknown sku (" .. table.concat(ReviveShop.Order, " | ") .. ")"
	end
	local fakeId = testIdFor(product)
	testProducts[fakeId] = product
	-- Receipt keys over 64 characters are dropped when a profile loads, which would let a repeated
	-- test id grant again after a rejoin: keep the id short and plain.
	local cleanId = string.sub(string.gsub(purchaseId, "[^%w%-_]", ""), 1, 40)
	if cleanId == "" then
		cleanId = "1"
	end
	local decision = processReceipt({ PlayerId = player.UserId, PurchaseId = "studio-test-" .. cleanId, ProductId = fakeId, CurrencySpent = 0 })
	local profile = DataService.get(player)
	return string.format(
		"%s -> %s (tokens now %s, Robux revive buys %s)",
		sku,
		decision.Name,
		if profile then tostring(profile.reviveTokens) else "?",
		if profile then tostring(profile.reviveRobuxBuys) else "?"
	)
end

function PurchaseSystem.init()
	MarketplaceService.ProcessReceipt = processReceipt
	DataService.Changed:Connect(function(player: Player, profile: any)
		local owned = packOwned(profile)
		if player:GetAttribute("StarterPackOwned") ~= owned then
			player:SetAttribute("StarterPackOwned", owned)
		end
	end)
end

return PurchaseSystem
