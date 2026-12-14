--!strict
-- BLACKLINE revives (docs/blackline/REVIVE_SHOP.md). Config for the optional full-health revive:
-- what it costs, where it can be used, and the Robux developer products.
--
-- Three ways back from the downed / death panel (client ReviveTokenController), at most
-- MaxUsesPerMatch per match, all counted together. The free respawn always stays.
--   * USE TOKEN   spends one stored token (profile.reviveTokens, permanent until spent).
--   * REVIVE CR   pays Credits directly. The price climbs within a match: CreditRevivePrices[n] for
--                 the n-th revive this match (89, 129, 184). The server checks the exact price the
--                 player saw plus PriceVersion; a mismatch charges nothing.
--   * REVIVE NOW  buys a token with Robux (a developer product) straight from the panel. When the
--                 receipt is granted (and saved) and the player is still downed / dead in the same
--                 life, the token is used at once; otherwise it stays in inventory. A receipt is
--                 NEVER refused for eligibility: money already taken always becomes a token.
-- HQ (Armory > DAILY > REVIVES) sells tokens for Credits (revive_1.creditPrice) and Robux.
--
-- Robux offers (server-checked eligibility; the panel and HQ only offer what the player may buy):
--   revive_1          always (the standard single token)
--   revive_3          always (pack)
--   revive_special_1  SPECIAL, R$1: unlocks after the first Robux revive purchase, once ever
--   revive_special_2  SPECIAL, R$2: unlocks after the first Robux revive purchase, once ever
--   revive_loyal      LOYAL, R$3: after LoyalAfterPurchases Robux revive purchases it replaces
--                     revive_1 as the single offer
--   The single-token offer shown is the cheapest open one: special_1, special_2, loyal, revive_1.
--
-- While a product's productId is 0 the product does not exist and its button reads "SOON"
-- (COMING SOON). The OWNER creates each developer product in Creator Hub (Monetization >
-- Developer Products) at the price in displayRobux and pastes its id into productId below.
-- PurchaseSystem (the game's only ProcessReceipt) then grants the token once per receipt.
-- displayRobux is only the price shown until the live price loads from MarketplaceService.

local ReviveShop = {}

export type Sku = "revive_1" | "revive_3" | "revive_special_1" | "revive_special_2" | "revive_loyal"
export type Kind = "Single" | "Pack" | "Special" | "Loyal"
export type Product = {
	sku: Sku,
	kind: Kind,
	tag: string?, -- badge text ("SPECIAL" / "LOYAL")
	tokens: number,
	productId: number, -- Roblox developer product id; 0 = not created yet ("SOON")
	displayRobux: number, -- price shown until MarketplaceService answers
	creditPrice: number?, -- HQ Credits price; nil = not sold for Credits
	title: string,
	subtitle: string,
}

-- Bump when any price below changes: clients holding an older review are asked to look again.
ReviveShop.PriceVersion = 2

ReviveShop.Products = {
	revive_1 = {
		sku = "revive_1",
		kind = "Single",
		tag = nil,
		tokens = 1,
		productId = 3742160353,
		displayRobux = 5,
		creditPrice = 89,
		title = "1 Revive Token",
		subtitle = "+1 TO YOUR REVIVE TOKENS",
	},
	revive_3 = {
		sku = "revive_3",
		kind = "Pack",
		tag = nil,
		tokens = 3,
		productId = 3742160580,
		displayRobux = 12,
		creditPrice = nil,
		title = "3 Revive Tokens",
		subtitle = "+3 TO YOUR REVIVE TOKENS",
	},
	revive_special_1 = {
		sku = "revive_special_1",
		kind = "Special",
		tag = "SPECIAL",
		tokens = 1,
		productId = 3742160596,
		displayRobux = 1,
		creditPrice = nil,
		title = "Special Revive",
		subtitle = "ONE-TIME THANK-YOU OFFER",
	},
	revive_special_2 = {
		sku = "revive_special_2",
		kind = "Special",
		tag = "SPECIAL",
		tokens = 1,
		productId = 3742160612,
		displayRobux = 2,
		creditPrice = nil,
		title = "Special Revive",
		subtitle = "ONE-TIME THANK-YOU OFFER",
	},
	revive_loyal = {
		sku = "revive_loyal",
		kind = "Loyal",
		tag = "LOYAL",
		tokens = 1,
		productId = 3742160622,
		displayRobux = 3,
		creditPrice = nil,
		title = "1 Revive Token",
		subtitle = "LOYALTY PRICE",
	},
} :: { [Sku]: Product }

ReviveShop.Order = { "revive_1", "revive_3", "revive_special_1", "revive_special_2", "revive_loyal" } :: { Sku }
ReviveShop.SpecialOrder = { "revive_special_1", "revive_special_2" } :: { Sku }

-- Where a revive may be used. The match modes that exist today are both casual (no ranked queue
-- yet): "Core" (Floodline) and "TDM" (every other arena). A future ranked or timed mode simply stays
-- out of this list and keeps its normal rules (the panel never offers a revive there).
ReviveShop.EligibleModes = { "Core", "TDM" } :: { string }

ReviveShop.UseEnabled = true -- false hides every paid revive on the panel (buying in HQ stays)

ReviveShop.MaxUsesPerMatch = 3 -- tokens, Credits and Robux revives together
ReviveShop.MaxStoredTokens = 999 -- cap for Credits purchases (Robux receipts always grant)

-- Credits revive from the panel: the n-th revive this match costs CreditRevivePrices[n] (every kind
-- of revive counts toward n). The Robux price never climbs.
ReviveShop.CreditRevivePrices = { 89, 129, 184 } :: { number }
ReviveShop.CreditConfirmSeconds = 3 -- the REVIVE CR button needs a second tap within this window

-- Loyalty and first-purchase reward.
ReviveShop.LoyalAfterPurchases = 3 -- Robux revive purchases before revive_loyal replaces revive_1
ReviveShop.LoyaltyCountsSpecials = true -- special purchases count toward loyalty

-- A Robux purchase started from the panel is tied to that life for this long; a receipt that lands
-- later (or after the free respawn) keeps the token in inventory instead of using it.
ReviveShop.IntentSeconds = 90

-- While the Robux checkout from the panel is open, the clock stops: a downed player's bleed-out is
-- paused and a dead player's free respawn waits, so the Roblox purchase window can't send them back
-- to base mid-checkout. One checkout holds at most CheckoutHoldSeconds; all checkouts in one life
-- together at most CheckoutHoldTotal. Closing the window without buying restarts the clock with
-- what was left, but never less than ResumeMinSeconds.
ReviveShop.CheckoutHoldSeconds = 40
ReviveShop.CheckoutHoldTotal = 60
ReviveShop.ResumeMinSeconds = 4

-- Placement: the last death position is used when it is open floor with head room and no enemy is
-- close; otherwise the player comes back on a team spawn point.
ReviveShop.EnemyRadius = 10 -- studs: no living enemy this close to the death position
ReviveShop.FloorProbe = 8 -- studs to look down for floor under the death position
ReviveShop.MinFloorNormalY = 0.7 -- floor flatter than about 45 degrees
ReviveShop.Clearance = Vector3.new(3, 5, 3) -- open box the character needs above the floor
-- A dead player's free respawn comes after Config.Match.RespawnSeconds; a revive request must
-- arrive at least this long before it so the two never race.
ReviveShop.DeadRequestMargin = 0.6

-- Downed / death panel input (bound only while the panel shows; touch and mouse use the buttons;
-- hold Alt to free the mouse while downed, a dead player's cursor is free).
ReviveShop.Keys = {
	Use = Enum.KeyCode.T,
	Respawn = Enum.KeyCode.Y,
	Robux = Enum.KeyCode.U,
	Credits = Enum.KeyCode.J,
	UsePad = Enum.KeyCode.DPadLeft,
	RespawnPad = Enum.KeyCode.DPadRight,
	RobuxPad = Enum.KeyCode.DPadUp,
	CreditsPad = Enum.KeyCode.DPadDown,
}

-- Anti-spam (seconds between accepted requests per player and action).
ReviveShop.UseCooldown = 0.5
ReviveShop.BuyCooldown = 0.5
ReviveShop.MaxOpIds = 30 -- Credits operation ids remembered per profile (idempotent retries)

local SKUS: { [string]: Sku } = {
	revive_1 = "revive_1",
	revive_3 = "revive_3",
	revive_special_1 = "revive_special_1",
	revive_special_2 = "revive_special_2",
	revive_loyal = "revive_loyal",
}

function ReviveShop.product(sku: any): Product?
	if typeof(sku) ~= "string" then
		return nil
	end
	local key = SKUS[sku]
	return if key then ReviveShop.Products[key] else nil
end

-- The product a live receipt is for (only real, non-zero ids match).
function ReviveShop.productForId(productId: number): Product?
	if productId == 0 then
		return nil
	end
	for _, sku in ReviveShop.Order do
		local product = ReviveShop.Products[sku]
		if product.productId == productId then
			return product
		end
	end
	return nil
end

function ReviveShop.isEligibleMode(mode: any): boolean
	return typeof(mode) == "string" and table.find(ReviveShop.EligibleModes, mode) ~= nil
end

-- Credits price of the next revive when `usedThisMatch` revives were already used; nil past the end.
function ReviveShop.creditRevivePrice(usedThisMatch: number): number?
	local n = math.floor(usedThisMatch) + 1
	if n < 1 then
		n = 1
	end
	return ReviveShop.CreditRevivePrices[n]
end

-- Does this purchase count toward loyalty?
function ReviveShop.countsForLoyalty(product: Product): boolean
	return product.kind ~= "Special" or ReviveShop.LoyaltyCountsSpecials
end

-- May a player with `robuxBuys` Robux revive purchases and `specialsUsed` buy `sku` now?
-- (Offer eligibility only: a receipt that arrives anyway is still granted.)
function ReviveShop.canBuy(sku: any, robuxBuys: number, specialsUsed: { [string]: boolean }): boolean
	local product = ReviveShop.product(sku)
	if product == nil then
		return false
	end
	if product.kind == "Special" then
		return robuxBuys >= 1 and not specialsUsed[product.sku]
	elseif product.kind == "Loyal" then
		return robuxBuys >= ReviveShop.LoyalAfterPurchases
	end
	return true
end

-- The single-token Robux offer to show: the cheapest one this player may buy.
function ReviveShop.singleOffer(robuxBuys: number, specialsUsed: { [string]: boolean }): Product
	for _, sku in { "revive_special_1", "revive_special_2", "revive_loyal" } :: { Sku } do
		if ReviveShop.canBuy(sku, robuxBuys, specialsUsed) then
			return ReviveShop.Products[sku]
		end
	end
	return ReviveShop.Products.revive_1
end

-- Specials still open to this player, in order.
function ReviveShop.openSpecials(robuxBuys: number, specialsUsed: { [string]: boolean }): { Product }
	local list: { Product } = {}
	for _, sku in ReviveShop.SpecialOrder do
		if ReviveShop.canBuy(sku, robuxBuys, specialsUsed) then
			table.insert(list, ReviveShop.Products[sku])
		end
	end
	return list
end

-- The ReviveSpecials attribute is a comma list of used special skus.
function ReviveShop.parseSpecials(raw: any): { [string]: boolean }
	local set: { [string]: boolean } = {}
	if typeof(raw) == "string" then
		for part in string.gmatch(raw, "[^,]+") do
			if SKUS[part] then
				set[part] = true
			end
		end
	end
	return set
end

function ReviveShop.encodeSpecials(set: { [string]: boolean }): string
	local list: { string } = {}
	for _, sku in ReviveShop.SpecialOrder do
		if set[sku] then
			table.insert(list, sku)
		end
	end
	return table.concat(list, ",")
end

return ReviveShop
