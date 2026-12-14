--!strict
-- [GadgetsV2] Gadget upgrade tuning shared by the server (UpgradeSystem, GadgetSystem) and the
-- Armory card (Screens/Armory/CloakUpgradePanel). docs/blackline/GADGETS_V2.md "Owner feedback pass".
--
-- Ghost Module cloak duration:
--   level below 10      Base (8 s, the original duration)
--   level 10 .. 20      StartSeconds + (level - 10) * PerLevel   (8.4 s at 10 -> 24.6 s at 20)
--   level above 20      Max (24.6 s)
-- plus TierSeconds per bought upgrade tier (Credits, 10 tiers), and the total never passes Max.

local GadgetUpgrades = {}

GadgetUpgrades.Cloak = {
	Base = 8,
	LevelStart = 10,
	LevelEnd = 20,
	StartSeconds = 8.4,
	PerLevel = 1.62,
	Max = 24.6,
	TierSeconds = 1.62,
	MaxTier = 10,
	-- Credits price of tier 1..10.
	Prices = { 150, 250, 400, 600, 850, 1150, 1500, 1900, 2350, 2850 },
}

-- Bump when any price changes: a client showing an old price gets UpgradePriceChanged.
GadgetUpgrades.PriceVersion = 1
GadgetUpgrades.BuyCooldown = 0.5 -- seconds between buy requests per player
GadgetUpgrades.MaxOpIds = 30 -- remembered purchase ids per profile (idempotency)

local function round2(x: number): number
	return math.floor(x * 100 + 0.5) / 100
end

-- Seconds of cloak from the player's level alone.
function GadgetUpgrades.cloakLevelSeconds(level: number): number
	local c = GadgetUpgrades.Cloak
	if level ~= level or level < c.LevelStart then
		return c.Base
	end
	if level >= c.LevelEnd then
		return c.Max
	end
	return round2(c.StartSeconds + (math.floor(level) - c.LevelStart) * c.PerLevel)
end

-- Total cloak seconds for a level and a bought tier (0..MaxTier), capped at Max.
function GadgetUpgrades.cloakSeconds(level: number, tier: number): number
	local c = GadgetUpgrades.Cloak
	local t = math.clamp(math.floor(if tier == tier then tier else 0), 0, c.MaxTier)
	return round2(math.min(c.Max, GadgetUpgrades.cloakLevelSeconds(level) + t * c.TierSeconds))
end

-- Price of the next tier after `tier`, or nil when every tier is bought.
function GadgetUpgrades.nextPrice(tier: number): number?
	return GadgetUpgrades.Cloak.Prices[math.floor(tier) + 1]
end

return GadgetUpgrades
