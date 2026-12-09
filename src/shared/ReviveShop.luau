--!strict
-- BLACKLINE revive tokens (docs/blackline/REVIVE_SHOP.md). Config for the stored, optional
-- full-health revive: what it costs, where it can be used, and the Robux developer products.
--
-- A revive token is permanent inventory (profile.reviveTokens) until a player spends one. Buying is
-- only possible in HQ (Armory > DAILY > REVIVES); spending is only possible from the downed / death
-- panel in an eligible mode, at most MaxUsesPerMatch per match. The free respawn always stays.
--
-- Robux: while a product's productId is 0 the product does not exist and its button reads
-- "COMING SOON". The OWNER creates each developer product in Creator Hub (Monetization > Developer
-- Products), confirms the price, and pastes its id into that product's productId field below.
-- PurchaseSystem (the game's only ProcessReceipt) then grants the tokens once per receipt.
-- displayRobux is only the target price the shop shows until the live price loads from MarketplaceService.
-- Credits: creditPrice is checked on the server against the price the player saw (PriceVersion
-- changes whenever a price changes, so an open shop asks for a fresh review).

local ReviveShop = {}

export type Sku = "revive_1" | "revive_3"
export type Product = {
	sku: Sku,
	tokens: number,
	productId: number, -- Roblox developer product id; 0 = not created yet ("COMING SOON")
	displayRobux: number, -- target price shown until MarketplaceService answers
	creditPrice: number?, -- nil = not sold for Credits
	title: string,
	subtitle: string,
}

-- Bump when any price below changes: clients holding an older review are asked to look again.
ReviveShop.PriceVersion = 1

ReviveShop.Products = {
	revive_1 = {
		sku = "revive_1",
		tokens = 1,
		productId = 0,
		displayRobux = 5,
		creditPrice = 75,
		title = "1 Revive Token",
		subtitle = "+1 TO YOUR REVIVE TOKENS",
	},
	revive_3 = {
		sku = "revive_3",
		tokens = 3,
		productId = 0,
		displayRobux = 12,
		creditPrice = nil,
		title = "3 Revive Tokens",
		subtitle = "+3 TO YOUR REVIVE TOKENS",
	},
} :: { [Sku]: Product }

ReviveShop.Order = { "revive_1", "revive_3" } :: { Sku }

-- Where a token may be used. The match modes that exist today are both casual (no ranked queue
-- yet): "Core" (Floodline) and "TDM" (every other arena). A future ranked or timed mode simply stays
-- out of this list and keeps its normal rules (the panel never offers a token there).
ReviveShop.EligibleModes = { "Core", "TDM" } :: { string }

ReviveShop.UseEnabled = true -- false hides USE REVIVE everywhere (buying stays possible)

ReviveShop.MaxUsesPerMatch = 1
ReviveShop.MaxStoredTokens = 999 -- sanity cap on stored inventory (paid tokens never drop below it)

-- Placement: the last death position is used when it is open floor with head room and no enemy is
-- close; otherwise the player comes back on a team spawn point.
ReviveShop.EnemyRadius = 10 -- studs: no living enemy this close to the death position
ReviveShop.FloorProbe = 8 -- studs to look down for floor under the death position
ReviveShop.MinFloorNormalY = 0.7 -- floor flatter than about 45 degrees
ReviveShop.Clearance = Vector3.new(3, 5, 3) -- open box the character needs above the floor
-- A dead player's free respawn comes after Config.Match.RespawnSeconds; a token request must arrive
-- at least this long before it so the two never race.
ReviveShop.DeadRequestMargin = 0.6

-- Downed / death panel input (bound only while the panel shows; touch and mouse use the buttons).
ReviveShop.Keys = {
	Use = Enum.KeyCode.T,
	Respawn = Enum.KeyCode.Y,
	UsePad = Enum.KeyCode.DPadLeft,
	RespawnPad = Enum.KeyCode.DPadRight,
}

-- Anti-spam (seconds between accepted requests per player).
ReviveShop.UseCooldown = 0.5
ReviveShop.BuyCooldown = 0.5
ReviveShop.MaxOpIds = 30 -- Credits operation ids remembered per profile (idempotent retries)

local SKUS: { [string]: Sku } = { revive_1 = "revive_1", revive_3 = "revive_3" }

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

return ReviveShop
