--!strict
-- [GadgetsV2] UpgradeSystem: Credits upgrades for gadgets (docs/blackline/GADGETS_V2.md, "Owner
-- feedback pass"). Today one upgrade: the Ghost Module cloak, 10 tiers of +1.62 s each on top of the
-- level-based duration, total capped at 24.6 s (tuning in shared/Weapons/GadgetUpgrades.luau).
--
-- Remote (Net): GadgetUpgradeBuy(opId, upgradeId, tier, shownPrice, priceVersion)
--   * rate limited (GadgetUpgrades.BuyCooldown); opId 8..64 chars of [%w-_{}];
--   * profile loaded and not volatile; the same opId again answers "already completed" (never
--     charged twice); tier must be exactly current + 1; the shown price and price version must match,
--     otherwise UpgradePriceChanged; enough Credits; one DataService.update debits and grants.
--   Answers: FlowNotice UpgradeBought / UpgradeError / UpgradePriceChanged.
-- Player attributes mirrored on every profile change: CloakTier (0..10), CloakSeconds (number).
--
-- API
--   UpgradeSystem.level(player) -> number         profile level (or a Studio /cwcloak level override)
--   UpgradeSystem.cloakSeconds(player) -> number  cloak duration GadgetSystem uses at activation
--   UpgradeSystem.dev(player, args) -> string     /cwcloak [info | level <n|off> | tier <n>] (Studio only)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local GadgetUpgrades = require(Shared.Weapons.GadgetUpgrades)
local DataService = require(script.Parent.DataService)

local UpgradeSystem = {}

local lastBuy: { [Player]: number } = {}
local devLevel: { [Player]: number } = {} -- Studio only

local function notice(player: Player, kind: string, text: string)
	if player.Parent == Players then
		Net.event("FlowNotice"):FireClient(player, kind, text)
	end
end

local function isOpId(value: any): boolean
	return typeof(value) == "string" and #value >= 8 and #value <= 64 and string.match(value, "^[%w%-_{}]+$") ~= nil
end

local function trimOps(ops: { [string]: number })
	local keys: { string } = {}
	for key in ops do
		table.insert(keys, key)
	end
	if #keys <= GadgetUpgrades.MaxOpIds then
		return
	end
	table.sort(keys, function(a: string, b: string)
		return ops[a] < ops[b]
	end)
	for i = 1, #keys - GadgetUpgrades.MaxOpIds do
		ops[keys[i]] = nil
	end
end

function UpgradeSystem.level(player: Player): number
	local override = devLevel[player]
	if override then
		return override
	end
	local profile = DataService.get(player)
	if profile then
		return Progression.levelFromXp(profile.xp)
	end
	local attr = player:GetAttribute("Level")
	return if typeof(attr) == "number" then attr else 1
end

local function tierOf(player: Player): number
	local profile = DataService.get(player)
	return if profile then profile.cloakTier else 0
end

function UpgradeSystem.cloakSeconds(player: Player): number
	return GadgetUpgrades.cloakSeconds(UpgradeSystem.level(player), tierOf(player))
end

local function publish(player: Player)
	local tier = tierOf(player)
	local seconds = UpgradeSystem.cloakSeconds(player)
	if player:GetAttribute("CloakTier") ~= tier then
		player:SetAttribute("CloakTier", tier)
	end
	if player:GetAttribute("CloakSeconds") ~= seconds then
		player:SetAttribute("CloakSeconds", seconds)
	end
end

local function onBuy(player: Player, opId: any, upgradeId: any, tier: any, shownPrice: any, priceVersion: any)
	local now = os.clock()
	local last = lastBuy[player]
	if last and now - last < GadgetUpgrades.BuyCooldown then
		return
	end
	lastBuy[player] = now
	if not isOpId(opId) then
		return
	end
	if upgradeId ~= "cloak" then
		notice(player, "UpgradeError", "That upgrade doesn't exist.")
		return
	end
	if typeof(tier) ~= "number" or tier ~= tier or tier % 1 ~= 0 then
		return
	end
	local profile = DataService.get(player)
	if profile == nil then
		notice(player, "UpgradeError", "Your profile is still loading.")
		return
	end
	if DataService.isVolatile(player) then
		notice(player, "UpgradeError", "Upgrades are unavailable because your progress didn't load.")
		return
	end
	if profile.upgradeOps[opId] ~= nil then
		notice(player, "UpgradeBought", "Upgrade already completed.")
		return
	end
	if not Progression.owns(profile.owned, "ghost_module") then
		notice(player, "UpgradeError", "Unlock the Ghost Module first.")
		return
	end
	local current = profile.cloakTier
	if current >= GadgetUpgrades.Cloak.MaxTier then
		notice(player, "UpgradeError", "The cloak is fully upgraded.")
		return
	end
	if GadgetUpgrades.cloakSeconds(UpgradeSystem.level(player), current) >= GadgetUpgrades.Cloak.Max then
		notice(player, "UpgradeError", string.format("Your cloak already lasts the maximum %.1f s.", GadgetUpgrades.Cloak.Max))
		return
	end
	if tier ~= current + 1 then
		notice(player, "UpgradePriceChanged", string.format("You're on tier %d now. Review it and confirm again.", current))
		return
	end
	local price = GadgetUpgrades.nextPrice(current) :: number
	if priceVersion ~= GadgetUpgrades.PriceVersion or shownPrice ~= price then
		notice(player, "UpgradePriceChanged", string.format("The price is now %d CR. Review it and confirm again.", price))
		return
	end
	if profile.credits < price then
		notice(player, "UpgradeError", string.format("Not enough Credits: %d CR needed, %d CR available.", price, profile.credits))
		return
	end
	local bought = false
	DataService.update(player, function(p)
		if p.upgradeOps[opId] ~= nil or p.credits < price or p.cloakTier ~= current then
			return
		end
		p.credits -= price
		p.cloakTier = current + 1
		p.upgradeOps[opId] = math.floor(workspace:GetServerTimeNow())
		trimOps(p.upgradeOps)
		bought = true
	end)
	if bought then
		notice(player, "UpgradeBought", string.format("Cloak tier %d: %.1f s for %d CR", current + 1, UpgradeSystem.cloakSeconds(player), price))
	else
		notice(player, "UpgradeError", "The upgrade didn't go through. Nothing was charged.")
	end
end

-- Studio only (DevCommands): /cwcloak [info | level <n|off> | tier <n>]
function UpgradeSystem.dev(player: Player, args: { string }): string
	if not RunService:IsStudio() then
		return "Studio only."
	end
	local sub = string.lower(args[2] or "info")
	if sub == "level" then
		local value = args[3]
		if value == nil or string.lower(value) == "off" then
			devLevel[player] = nil
		else
			local n = tonumber(value)
			if n == nil then
				return "Usage: /cwcloak level <n|off>"
			end
			devLevel[player] = math.clamp(math.floor(n), 1, 999)
		end
	elseif sub == "tier" then
		local n = tonumber(args[3] or "")
		if n == nil then
			return "Usage: /cwcloak tier <0-10>"
		end
		DataService.update(player, function(p)
			p.cloakTier = math.clamp(math.floor(n), 0, GadgetUpgrades.Cloak.MaxTier)
		end)
	elseif sub ~= "info" then
		return "Usage: /cwcloak [info | level <n|off> | tier <n>]"
	end
	publish(player)
	local level = UpgradeSystem.level(player)
	return string.format(
		"Cloak: level %d%s, tier %d/%d -> %.2f s (level part %.2f s, max %.1f s)",
		level,
		if devLevel[player] then " (override)" else "",
		tierOf(player),
		GadgetUpgrades.Cloak.MaxTier,
		UpgradeSystem.cloakSeconds(player),
		GadgetUpgrades.cloakLevelSeconds(level),
		GadgetUpgrades.Cloak.Max
	)
end

function UpgradeSystem.init()
	Net.event("GadgetUpgradeBuy").OnServerEvent:Connect(onBuy)
	DataService.Changed:Connect(function(player: Player)
		publish(player)
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastBuy[player] = nil
		devLevel[player] = nil
	end)
end

function UpgradeSystem.start()
	for _, player in Players:GetPlayers() do
		publish(player)
	end
end

return UpgradeSystem
