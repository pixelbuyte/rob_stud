--!strict
-- Derived from the same lifetime victory counter that RewardSystem saves.
local Cups = {}
Cups.tiers = {
	{ name = "FIRST LIGHT", finish = "BRONZE", wins = 1, metal = Color3.fromRGB(231, 143, 86) },
	{ name = "HIGH TIDE", finish = "SILVER", wins = 5, metal = Color3.fromRGB(195, 217, 246) },
	{ name = "SOLSTICE", finish = "GOLD", wins = 15, metal = Color3.fromRGB(255, 196, 60) },
	{ name = "APEX", finish = "EMERALD", wins = 30, metal = Color3.fromRGB(60, 238, 187) },
}
function Cups.count(wins: number): number
	local earned = 0
	for i, spec in Cups.tiers do
		if wins >= spec.wins then
			earned = i
		end
	end
	return earned
end
return Cups
