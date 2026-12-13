--!strict
-- BLACKLINE owner perks (owner request 2026-12-08: "since I'm the owner give me all the guns without
-- having to pay, or like 10k coins"). Live servers and Studio alike.
--
-- Who counts as the owner (server-side only, nothing the client can claim):
--   * the place's creator when the game is owned by a user (game.CreatorType == User and
--     player.UserId == game.CreatorId);
--   * the group owner (rank 255) when the game is owned by a group;
--   * any UserId listed in Config.Owner.ExtraUserIds.
-- What the owner gets, every time their profile loads:
--   * every weapon, melee weapon and gadget in Progression.ShopCatalog marked owned (kinds in
--     Config.Owner.GrantKinds), so nothing has to be bought;
--   * Credits topped up to at least Config.Owner.CreditsFloor (10,000). It is a floor, not a gift
--     per join: an owner with more keeps what they have, so Credits never inflate.
-- A volatile profile (failed load) is left alone so nothing is granted into a record that won't save.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local Progression = require(Shared.Progression)
local DataService = require(script.Parent.DataService)

local OwnerPerks = {}

local OWNER: any = (Config :: any).Owner or {}
local EXTRA: { number } = if typeof(OWNER.ExtraUserIds) == "table" then OWNER.ExtraUserIds else {}
local FLOOR: number = if typeof(OWNER.CreditsFloor) == "number" then OWNER.CreditsFloor else 10000
local KINDS: { [string]: boolean } = {}
-- [Creator] default kinds include "Weapon" (ShopItem.kind for guns) to match Config.Owner.GrantKinds.
for _, kind in (if typeof(OWNER.GrantKinds) == "table" then OWNER.GrantKinds else { "Weapon", "Primary", "Secondary", "Melee", "Gadget" }) do
	KINDS[kind] = true
end

local function isOwner(player: Player): boolean
	for _, id in EXTRA do
		if id == player.UserId then
			return true
		end
	end
	if game.CreatorType == Enum.CreatorType.User then
		return game.CreatorId ~= 0 and player.UserId == game.CreatorId
	end
	if game.CreatorType == Enum.CreatorType.Group and game.CreatorId ~= 0 then
		local ok, rank = pcall(function(): number
			return player:GetRankInGroup(game.CreatorId)
		end)
		return ok and rank >= 255
	end
	return false
end

local function grant(player: Player)
	if not (OWNER.Enabled ~= false and isOwner(player)) then
		return
	end
	local profile = DataService.ready(player)
	if profile == nil or DataService.isVolatile(player) then
		return
	end
	local added = 0
	DataService.update(player, function(p)
		for id, item in Progression.ShopCatalog do
			local kind = (item :: any).kind
			if typeof(kind) == "string" and KINDS[kind] and not p.owned[id] then
				p.owned[id] = true
				added += 1
			end
		end
		if p.credits < FLOOR then
			p.credits = FLOOR
		end
	end)
	print(string.format("[Blackline] owner perks for %s: %d items added, credits >= %d", player.Name, added, FLOOR))
end

function OwnerPerks.init() end

function OwnerPerks.start()
	Players.PlayerAdded:Connect(function(player)
		task.spawn(grant, player)
	end)
	for _, player in Players:GetPlayers() do
		task.spawn(grant, player)
	end
end

return OwnerPerks
