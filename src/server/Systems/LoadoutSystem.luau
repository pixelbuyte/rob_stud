--!strict
-- BLACKLINE loadouts, server side (docs/blackline/EQUIPMENT_SPEC.md section 5). The equipped loadout
-- lives in the player's profile (DataService `equipped`), so it persists between sessions.
--
-- Ownership: every slot only takes an item the player owns (Progression.owns: free items, or the
-- profile's `owned` set filled by ShopSystem purchases). Nothing is ever equipped by a purchase.
--
-- Slots
--   Primary / Secondary / Melee: a weapon with a Registry def in that slot that is pickable
--     (Registry.Options, or an Armory item for that slot) and owned. The pick is stored in
--     WeaponSystem as the preferred loadout, so it is what the player spawns with from then on.
--   Gadget1 / Gadget2: an owned gadget id from Gadgets.all(). Picking the gadget that sits in the
--     other slot swaps the two, so both slots never hold the same gadget.
--
-- When a pick takes effect
--   * HQ, queue, vote, briefing, results: at once (it is the saved loadout; the player is unarmed).
--   * Deployed (FlowState InMatch) outside live combat (PreMatch / PostMatch): at once; a living
--     player gets the new weapon in hand.
--   * Deployed during live combat (Active / SuddenDeath): from the next spawn. Weapons through
--     WeaponSystem.setPreferred (the current life keeps its weapons, so a pick can't refill a
--     magazine). Gadgets are queued here and applied on the next spawn or when combat ends:
--     GadgetSystem reads Equipped_Gadget1/2 at use time and cooldowns are per gadget, so a
--     mid-fight swap would let an owner chain every gadget.
--
-- Attributes on the Player (replicated, so the screens show the server's answer):
--   Equipped_<slot> for all five slots (DataService mirrors them too), and the older
--   Loadout_<Primary|Secondary|Melee> that older readers use. Queued_<Gadget1|Gadget2>: a gadget
--   pick waiting for the next spawn (nil when none).
--
-- On join the saved loadout is applied (WeaponSystem.setPreferred) once DataService is ready;
-- anything no longer valid or not owned falls back to the defaults and the profile is corrected.
--
-- API (also used by ShopSystem)
--   LoadoutSystem.select(player, slot, id): (boolean, string?)   the LoadoutSelect rules; on success
--     the string, when present, is an info note ("(from your next spawn)")
--   LoadoutSystem.equipGadget(player, id): (boolean, string?)    ShopEquip for a gadget: keeps it
--     if already equipped, otherwise puts it in the slot holding a free gadget (Gadget1 = slot 4 first)
--   LoadoutSystem.gadgets(player): { string }                    { Gadget1, Gadget2 } ids
--   LoadoutSystem.weaponAllowed(player, slot, id): boolean       the weapon rule above
--
-- Validation: rate limit first (cheap), then slot and id types and length, then the slot rules.
-- Failures answer with FlowNotice("LoadoutError", text); a queued gadget answers
-- FlowNotice("LoadoutQueued", text).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Net = require(Shared.Net)
local Progression = require(Shared.Progression)
local State = require(Shared.State)
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local DataService = require(script.Parent.DataService)
local WeaponSystem = require(script.Parent.WeaponSystem)

type Slot = Registry.Slot

local LoadoutSystem = {}

-- Anti-spam, not tuning: a person tapping cards never gets near this, a script flooding the
-- remote (each accepted out-of-combat pick re-attaches a world weapon) gets cut off.
local RATE_WINDOW = 1 -- seconds
local RATE_MAX = 6 -- events per window
local MAX_ID_LENGTH = 64

local GADGET_SLOTS = { "Gadget1", "Gadget2" }
local NEXT_SPAWN = "(from your next spawn)"

type Window = { count: number, startedAt: number }
local windows: { [Player]: Window } = {}
local applying: { [Player]: boolean } = {}
-- Gadget picks made during live combat, applied on the next spawn (slot -> id).
local queued: { [Player]: { [string]: string } } = {}

local function allow(player: Player): boolean
	local now = os.clock()
	local window = windows[player]
	if window == nil or now - window.startedAt >= RATE_WINDOW then
		window = { count = 0, startedAt = now }
		windows[player] = window
	end
	local current = window :: Window
	current.count += 1
	return current.count <= RATE_MAX
end

local function isGadgetSlot(value: any): boolean
	return value == "Gadget1" or value == "Gadget2"
end

local function otherGadgetSlot(slot: string): string
	return if slot == "Gadget1" then "Gadget2" else "Gadget1"
end

local function defaultGadget(slot: string): string
	local index = if slot == "Gadget1" then 1 else 2
	return Gadgets.Loadout[index] or Progression.DefaultEquipped[slot]
end

-- A free gadget other than `exclude` (the slot's default first), so a swap never leaves both
-- slots holding the same gadget.
local function freeGadgetExcept(slot: string, exclude: string): string
	local preferred = defaultGadget(slot)
	if preferred ~= exclude then
		return preferred
	end
	for _, id in Gadgets.ids() do
		if id ~= exclude and Progression.isFree(id) then
			return id
		end
	end
	return preferred
end

-- Deployed and in live combat: picks wait for the next spawn.
local function inLiveCombat(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	return (flow == nil or flow == "InMatch") and State.isCombatLive()
end

local function isAlive(player: Player): boolean
	local character = player.Character
	if character == nil then
		return false
	end
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

-- A new pick goes straight into the player's hands only on the arena, outside live combat.
local function canSwapNow(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	if flow ~= nil and flow ~= "InMatch" then
		return false
	end
	return not State.isCombatLive() and isAlive(player)
end

local function setWeaponAttributes(player: Player, slot: Slot, id: string)
	player:SetAttribute("Loadout_" .. slot, id)
	player:SetAttribute("Equipped_" .. slot, id)
end

local function setGadgetAttributes(player: Player, equipped: { [string]: string })
	for _, slot in GADGET_SLOTS do
		player:SetAttribute("Equipped_" .. slot, equipped[slot])
	end
end

-- Mirrors gadget picks waiting for the next spawn as Queued_<Gadget1|Gadget2> (nil = none), so
-- the Armory and the picker can show the pick as taken while Equipped_* keeps the gadget this
-- life actually carries.
local function publishQueued(player: Player)
	local pending = queued[player]
	for _, slot in GADGET_SLOTS do
		player:SetAttribute("Queued_" .. slot, if pending then pending[slot] else nil)
	end
end

local function ownedSet(player: Player): { [string]: boolean }?
	local profile = DataService.get(player)
	return if profile then profile.owned else nil
end

-- A weapon the game has for that slot, offered for it, and owned (or free).
function LoadoutSystem.weaponAllowed(player: Player, slot: string, id: string): boolean
	if not Registry.isSlot(slot) then
		return false
	end
	local def = Registry.get(id)
	if def == nil or def.slot ~= slot then
		return false
	end
	local item = Progression.shopItem(id)
	local offered = Registry.isOption(slot :: Slot, id) or (item ~= nil and item.slot == slot)
	return offered and Progression.owns(ownedSet(player), id)
end

-- Owned or free, and a gadget the game actually has.
local function gadgetAllowed(player: Player, id: string): boolean
	if Gadgets.get(id) == nil then
		return false
	end
	return Progression.owns(ownedSet(player), id)
end

local function selectWeapon(player: Player, slot: Slot, id: string): (boolean, string?)
	local def = Registry.get(id)
	if def == nil or def.slot ~= slot then
		return false, "That weapon isn't available."
	end
	if not DataService.isLoaded(player) then
		return false, "Your profile is still loading."
	end
	if not LoadoutSystem.weaponAllowed(player, slot, id) then
		local item = Progression.shopItem(id)
		if item and not Progression.owns(ownedSet(player), id) then
			return false, "Unlock " .. item.displayName .. " in the Armory first."
		end
		return false, "That weapon isn't available."
	end
	-- setPreferred is idempotent, so it always runs: that re-syncs the server loadout with the
	-- attribute even if something else (a /cw dev swap) changed one without the other.
	if not WeaponSystem.setPreferred(player, slot, id) then
		return false, "That weapon isn't available."
	end
	local unchanged = player:GetAttribute("Loadout_" .. slot) == id
	setWeaponAttributes(player, slot, id)
	DataService.update(player, function(profile)
		profile.equipped[slot] = id
	end)
	-- Re-picking the current weapon never re-equips, so it can't be used as a free refill.
	if not unchanged and canSwapNow(player) then
		WeaponSystem.setLoadout(player, id)
	end
	return true, if inLiveCombat(player) then NEXT_SPAWN else nil
end

-- Writes a gadget pick into the profile (swapping the slots when needed) and mirrors it.
local function writeGadget(player: Player, slot: string, id: string)
	local other = otherGadgetSlot(slot)
	DataService.update(player, function(profile)
		local current = profile.equipped[slot]
		if profile.equipped[other] == id then
			profile.equipped[other] = if current and current ~= id then current else freeGadgetExcept(other, id)
		end
		profile.equipped[slot] = id
	end)
	local profile = DataService.get(player)
	if profile then
		setGadgetAttributes(player, profile.equipped)
	end
end

local function selectGadget(player: Player, slot: string, id: string): (boolean, string?)
	if not DataService.isLoaded(player) then
		return false, "Your profile is still loading."
	end
	local def = Gadgets.get(id)
	if def == nil then
		return false, "That gadget isn't available."
	end
	if not gadgetAllowed(player, id) then
		return false, "Unlock " .. def.displayName .. " in the Armory first."
	end
	local before = DataService.get(player)
	if before and before.equipped[slot] == id then
		local pending = queued[player]
		if pending then
			pending[slot] = nil -- picking the current gadget again cancels a queued change
			if next(pending) == nil then
				queued[player] = nil
			end
			publishQueued(player)
		end
		return true, nil -- already there; no write, no save
	end
	if inLiveCombat(player) then
		local pending = queued[player]
		if pending == nil then
			pending = {}
			queued[player] = pending
		end
		local map = pending :: { [string]: string }
		map[slot] = id
		if map[otherGadgetSlot(slot)] == id then
			map[otherGadgetSlot(slot)] = nil
		end
		publishQueued(player)
		return true, NEXT_SPAWN
	end
	writeGadget(player, slot, id)
	return true, nil
end

-- Applies gadget picks queued during live combat (next spawn, or combat over).
local function flushQueued(player: Player)
	local pending = queued[player]
	if pending == nil then
		return
	end
	queued[player] = nil
	for _, slot in GADGET_SLOTS do
		local id = pending[slot]
		if id and gadgetAllowed(player, id) then
			writeGadget(player, slot, id)
		end
	end
	publishQueued(player)
end

function LoadoutSystem.select(player: Player, slot: string, id: string): (boolean, string?)
	if Registry.isSlot(slot) then
		return selectWeapon(player, slot :: Slot, id)
	elseif isGadgetSlot(slot) then
		return selectGadget(player, slot, id)
	end
	return false, "Unknown loadout slot."
end

function LoadoutSystem.gadgets(player: Player): { string }
	local profile = DataService.get(player)
	local equipped: { [string]: string } = if profile then profile.equipped else Progression.DefaultEquipped
	return { equipped.Gadget1 or defaultGadget("Gadget1"), equipped.Gadget2 or defaultGadget("Gadget2") }
end

function LoadoutSystem.equipGadget(player: Player, id: string): (boolean, string?)
	local profile = DataService.get(player)
	if profile == nil then
		return false, "Your profile is still loading."
	end
	for _, slot in GADGET_SLOTS do
		if profile.equipped[slot] == id then
			return true, nil -- already equipped
		end
	end
	-- Slot 4 (Gadget1, the prepared gadget on the quickbar) first, so a new gadget is in hand on
	-- key 4; Gadget2 (the small quick-use chip) only when Gadget1 already holds a bought gadget.
	local target = "Gadget1"
	local inSecond = profile.equipped.Gadget2
	local inFirst = profile.equipped.Gadget1
	if not (inFirst == nil or Progression.isFree(inFirst)) and (inSecond == nil or Progression.isFree(inSecond)) then
		target = "Gadget2"
	end
	return selectGadget(player, target, id)
end

local function onSelect(player: Player, slot: any, id: any)
	if not allow(player) then
		return
	end
	if typeof(slot) ~= "string" or typeof(id) ~= "string" or #id == 0 or #id > MAX_ID_LENGTH then
		return
	end
	if not (Registry.isSlot(slot) or isGadgetSlot(slot)) then
		return
	end
	local ok, reason = LoadoutSystem.select(player, slot, id)
	if not ok and reason then
		Net.event("FlowNotice"):FireClient(player, "LoadoutError", reason)
	elseif ok and reason then
		local item = Progression.shopItem(id)
		local name = if item then item.displayName else id
		Net.event("FlowNotice"):FireClient(player, "LoadoutQueued", name .. " " .. reason)
	end
end

-- Applies the saved loadout once the profile has loaded, correcting anything no longer valid.
local function applySaved(player: Player)
	local profile = DataService.ready(player)
	if profile == nil or player.Parent ~= Players then
		return
	end
	local fixes: { [string]: string } = {}
	for _, slot in Registry.SLOTS do
		local id = profile.equipped[slot]
		if typeof(id) ~= "string" or not LoadoutSystem.weaponAllowed(player, slot, id) then
			id = Registry.StarterLoadout[slot]
			fixes[slot] = id
		end
		WeaponSystem.setPreferred(player, slot, id)
		setWeaponAttributes(player, slot, id)
	end
	local chosen: { [string]: string } = {}
	for _, slot in GADGET_SLOTS do
		local id = profile.equipped[slot]
		if typeof(id) ~= "string" or not gadgetAllowed(player, id) then
			id = defaultGadget(slot)
			fixes[slot] = id
		end
		chosen[slot] = id
	end
	if chosen.Gadget1 == chosen.Gadget2 then
		-- Both slots resolved to one gadget: give the second slot the other default.
		local fallback = defaultGadget("Gadget2")
		if fallback == chosen.Gadget1 then
			fallback = defaultGadget("Gadget1")
		end
		chosen.Gadget2 = fallback
		fixes.Gadget2 = fallback
	end
	if next(fixes) ~= nil then
		DataService.update(player, function(data)
			for slot, id in fixes do
				data.equipped[slot] = id
			end
		end)
	end
	setGadgetAttributes(player, chosen)
end

local function onPlayerAdded(player: Player)
	if applying[player] then
		return -- PlayerAdded and start() can both see a player who joined during startup
	end
	applying[player] = true
	-- WeaponSystem starts every player on the starter loadout; mirror it so the picker opens on
	-- the right cards until the saved loadout arrives.
	for _, slot in Registry.SLOTS do
		if player:GetAttribute("Loadout_" .. slot) == nil then
			player:SetAttribute("Loadout_" .. slot, Registry.StarterLoadout[slot])
		end
	end
	player.CharacterAdded:Connect(function()
		-- A new life: queued gadget picks apply now (before the player can use a gadget).
		flushQueued(player)
	end)
	task.spawn(applySaved, player)
end

function LoadoutSystem.init()
	Net.event("LoadoutSelect").OnServerEvent:Connect(onSelect)
	Players.PlayerAdded:Connect(onPlayerAdded)
	Players.PlayerRemoving:Connect(function(player: Player)
		windows[player] = nil
		applying[player] = nil
		queued[player] = nil
	end)
	-- Combat over (PostMatch, a reset): queued gadget picks apply.
	State.changed("Phase", function(_phase: any)
		if not State.isCombatLive() then
			for player in table.clone(queued) do
				flushQueued(player)
			end
		end
	end)
end

function LoadoutSystem.start()
	-- Players who joined before init (Studio play solo can beat the server script).
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return LoadoutSystem
