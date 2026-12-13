--!strict
-- Air supply by profile level (Config.Swim.OxygenTiers; docs/blackline/SWIMMING.md). Shared so the
-- server (OxygenSystem drains by it) and the client (oxygen meter seconds, HQ progress line, the
-- OXYGEN UPGRADED banner) always agree. Levels come from the Player attribute "Level" (DataService).

local Config = require(script.Parent.Parent.Config)

local OxygenTiers = {}

export type Tier = { level: number, seconds: number }

local FALLBACK_SECONDS = 14

-- Tiers sorted by level, lowest first (read once; Config is static).
local tiers: { Tier } = {}
for _, entry in Config.Swim.OxygenTiers do
	table.insert(tiers, { level = entry.level, seconds = entry.seconds })
end
table.sort(tiers, function(a: Tier, b: Tier): boolean
	return a.level < b.level
end)

local function levelOf(value: any): number
	if typeof(value) == "number" and value == value and value > -math.huge and value < math.huge then
		return math.floor(value)
	end
	return 1
end

-- Index of the tier a level falls in (the first tier also covers anything below it).
local function indexFor(level: number): number
	local index = 1
	for i, tier in tiers do
		if level >= tier.level then
			index = i
		end
	end
	return index
end

-- Seconds of air underwater at `level` (anything not a number counts as level 1).
function OxygenTiers.secondsFor(level: any): number
	local tier = tiers[indexFor(levelOf(level))]
	return if tier then tier.seconds else FALLBACK_SECONDS
end

-- The lowest tier's seconds (bots, players without a profile yet).
function OxygenTiers.baseSeconds(): number
	local tier = tiers[1]
	return if tier then tier.seconds else FALLBACK_SECONDS
end

-- The tier at `level` and the next one up (nil at the top tier).
function OxygenTiers.tiersAround(level: any): (Tier?, Tier?)
	local index = indexFor(levelOf(level))
	return tiers[index], tiers[index + 1]
end

-- Seconds of air for a player right now (their Level attribute).
function OxygenTiers.secondsForPlayer(player: Player): number
	return OxygenTiers.secondsFor(player:GetAttribute("Level"))
end

return OxygenTiers
