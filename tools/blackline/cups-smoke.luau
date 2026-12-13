--!strict
local fs, luau, rb = require("@lune/fs"), require("@lune/luau"), require("@lune/roblox")
local cups = luau.load(
	fs.readFile("src/shared/CareerCups.luau"),
	{ environment = { Color3 = rb.Color3 }, injectGlobals = true }
)()
local cases =
	{ { 0, 0 }, { 1, 1 }, { 4, 1 }, { 5, 2 }, { 14, 2 }, { 15, 3 }, { 29, 3 }, { 30, 4 }, { 31, 4 }, { 999, 4 } }
for _, pair in cases do
	assert(cups.count(pair[1]) == pair[2], tostring(pair[1]))
end
for i, entry in cups.tiers do
	assert(cups.count(entry.wins - 1) == i - 1 and cups.count(entry.wins) == i)
end
print("Career cup checks passed", #cases, "cases", #cups.tiers, "thresholds")
