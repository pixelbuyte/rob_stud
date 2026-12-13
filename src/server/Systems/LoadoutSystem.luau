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
--   * [Creator] D17 (docs/blackline/CREATOR_MODE.md 5.11), for every player: during live combat a
--     living, armed, deployed player who has neither dealt nor taken damage for
--     CreatorConfig.Equip.OutOfCombatSeconds, and whose swap cooldown (Equip.SwapCooldownSeconds)
--     is over, gets the pick at once (canSwapLive): a weapon goes into the hand through
--     WeaponSystem.setLoadout (its normal equip delay applies), a gadget is written now. Downed,
--     Bellvine-held, dragon riders and frozen players wait as before. Per-life ammo memory: the
--     weapon swapped out keeps its magazine and reserve (WeaponSystem.heldAmmo), and swapping back
--     restores them (WeaponSystem.setHeldAmmo), so a swap never refills. Only the first draw of a
--     weapon in a life is full; the memory is dropped on a new character and when live combat ends.
--   * [Creator] LoadoutSystem.selectNow: creators in creator mode (CreatorAction "EquipNow", the
--     Creator/Equip handler) skip ownership, combat, live and cooldown checks.
--
-- Attributes on the Player (replicated, so the screens show the server's answer):
--   Equipped_<slot> for all five slots (DataService mirrors them too), and the older
--   Loadout_<Primary|Secondary|Melee> that older readers use. Queued_<Gadget1|Gadget2>: a gadget
--   pick waiting for the next spawn (nil when none).
--   [Creator] Loadout_CombatUntil (server time: last damage dealt or taken + OutOfCombatSeconds;
--   written at most every Equip.AttributeThrottleSeconds, with a trailing write) and
--   Loadout_SwapReadyAt (server time of the next allowed live swap). Display only: the server
--   checks its own tables.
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
--   [Creator] LoadoutSystem.selectNow(player, slot, id): (boolean, string?)   creators only (the
--     Creator/Equip handler has already checked authorization, creator mode and that the id fits the
--     slot): equips at once with no ownership / combat / live / cooldown checks. Weapons go through
--     setLoadout plus the ammo memory; owned items are saved to the profile, unowned ones only live
--     on the Player attributes (re-applied after every profile change) and in this server's loadout.
--   [Creator] LoadoutSystem.clearCreatorPicks(player)            puts back the saved loadout for
--     every slot holding an unowned selectNow pick (creator mode off / DISABLE ALL)
--
-- Validation: rate limit first (cheap), then slot and id types and length, then the slot rules.
-- Failures answer with FlowNotice("LoadoutError", text); a queued gadget answers
-- FlowNotice("LoadoutQueued", text).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService") -- [Creator] D17 (Studio counts a nil FlowState as deployed)

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig) -- [Creator] D17 tuning (Equip.*)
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

-- [Creator] D17 live swaps (CREATOR_MODE.md 5.11) ----------------------------------------------
local EQUIP = CreatorConfig.Equip
type AmmoMemo = { ammo: number, reserve: number }
local combatAt: { [Player]: number } = {} -- server time of the last damage dealt or taken
local swapAt: { [Player]: number } = {} -- server time when the next live swap is allowed
local ammoMemory: { [Player]: { [string]: AmmoMemo } } = {} -- this life: weapon id -> rounds left
local combatWrittenAt: { [Player]: number } = {} -- os.clock() of the last Loadout_CombatUntil write
local combatPending: { [Player]: boolean } = {} -- a trailing Loadout_CombatUntil write is scheduled
-- Unowned picks a creator made with selectNow (slot -> id). They never reach the profile, and
-- DataService re-mirrors Equipped_* from the profile on every update, so they are written back then.
local creatorPicks: { [Player]: { [string]: string } } = {}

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

-- [Creator] D17 helpers -------------------------------------------------------------------------

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function writeCombatUntil(player: Player)
	combatWrittenAt[player] = os.clock()
	local at = combatAt[player]
	if at then
		player:SetAttribute("Loadout_CombatUntil", at + EQUIP.OutOfCombatSeconds)
	end
end

-- Damage dealt or taken: the out-of-combat clock restarts. The attribute is throttled, with one
-- trailing write so it never ends up older than the server's own clock.
local function markCombat(player: Player)
	if player.Parent ~= Players then
		return
	end
	combatAt[player] = serverNow()
	local last = combatWrittenAt[player]
	local elapsed = if last then os.clock() - last else math.huge
	if elapsed >= EQUIP.AttributeThrottleSeconds then
		writeCombatUntil(player)
	elseif not combatPending[player] then
		combatPending[player] = true
		task.delay(EQUIP.AttributeThrottleSeconds - elapsed, function()
			combatPending[player] = nil
			if player.Parent == Players then
				writeCombatUntil(player)
			end
		end)
	end
end

local function markSwap(player: Player)
	local at = serverNow() + EQUIP.SwapCooldownSeconds
	swapAt[player] = at
	player:SetAttribute("Loadout_SwapReadyAt", at)
end

-- During live combat, may this pick go into the player's hands now?
local function canSwapLive(player: Player): boolean
	local flow = player:GetAttribute("FlowState")
	if not (flow == "InMatch" or (flow == nil and RunService:IsStudio())) then
		return false
	end
	if not State.isCombatLive() or not isAlive(player) or not WeaponSystem.isArmed(player) then
		return false
	end
	local now = serverNow()
	local lastCombat = combatAt[player]
	if lastCombat and now - lastCombat < EQUIP.OutOfCombatSeconds then
		return false
	end
	local readyAt = swapAt[player]
	if readyAt and now < readyAt then
		return false
	end
	local character = player.Character
	if character == nil then
		return false
	end
	if character:GetAttribute("Downed") or character:GetAttribute("BellvineHeld") ~= nil or character:GetAttribute("DragonRider") ~= nil then
		return false
	end
	local frozenUntil = character:GetAttribute("FrozenUntil")
	if typeof(frozenUntil) == "number" and frozenUntil > now then
		return false
	end
	return true
end

-- Puts a weapon into the player's hands now, through the per-life ammo memory: the weapon leaving
-- the slot is remembered, and a weapon already drawn this life comes back with what it had.
-- Returns (ok, changed); changed is false when that weapon already sits in the slot (nothing
-- happens, so re-picking can never refill). Uses WeaponSystem.heldAmmo / setHeldAmmo
-- (CREATOR_MODE.md 5.1): (nil, 0, 0) for an empty slot or an unarmed player, who only gets the
-- slot preference from setLoadout.
local function equipWeaponNow(player: Player, slot: Slot, id: string): (boolean, boolean)
	local heldId, ammo, reserve = WeaponSystem.heldAmmo(player, slot)
	if heldId == id then
		return true, false
	end
	local memory = ammoMemory[player]
	if memory == nil then
		memory = {}
		ammoMemory[player] = memory
	end
	local book = memory :: { [string]: AmmoMemo }
	if heldId ~= nil then
		book[heldId] = { ammo = ammo, reserve = reserve }
	end
	if not WeaponSystem.setLoadout(player, id) then
		return false, false
	end
	local saved = book[id]
	if saved and WeaponSystem.isArmed(player) and not WeaponSystem.setHeldAmmo(player, slot, id, saved.ammo, saved.reserve) then
		warn("[Loadout] ammo memory not restored for", player.Name, id)
	end
	return true, true
end

-- Drops gadget picks queued for the next spawn that a live write just replaced.
local function dropQueued(player: Player, slot: string, id: string)
	local pending = queued[player]
	if pending == nil then
		return
	end
	pending[slot] = nil
	local other = otherGadgetSlot(slot)
	if pending[other] == id then
		pending[other] = nil
	end
	if next(pending) == nil then
		queued[player] = nil
	end
	publishQueued(player)
end

-- Unowned creator picks: weapon slots one by one, gadget slots always as the full pair.
local function setCreatorPick(player: Player, slot: string, id: string)
	local picks = creatorPicks[player]
	if picks == nil then
		picks = {}
		creatorPicks[player] = picks
	end
	(picks :: { [string]: string })[slot] = id
end

-- Returns true when the slot held a creator pick.
local function dropCreatorPick(player: Player, slot: string): boolean
	local picks = creatorPicks[player]
	if picks == nil or picks[slot] == nil then
		return false
	end
	picks[slot] = nil
	if isGadgetSlot(slot) then
		picks[otherGadgetSlot(slot)] = nil -- the pair is only ever kept whole
	end
	if next(picks) == nil then
		creatorPicks[player] = nil
	end
	return true
end

-- After DataService re-mirrored Equipped_* from the profile, write the creator picks back.
local function reapplyCreatorPicks(player: Player)
	local picks = creatorPicks[player]
	if picks == nil then
		return
	end
	for slot, id in picks do
		if Registry.isSlot(slot) then
			setWeaponAttributes(player, slot :: Slot, id)
		else
			player:SetAttribute("Equipped_" .. slot, id)
		end
	end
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
	-- [Creator] A normal pick ends an unowned creator pick in this slot (the attributes follow below).
	dropCreatorPick(player, slot)
	setWeaponAttributes(player, slot, id)
	DataService.update(player, function(profile)
		profile.equipped[slot] = id
	end)
	-- Re-picking the current weapon never re-equips, so it can't be used as a free refill.
	if not unchanged and canSwapNow(player) then
		WeaponSystem.setLoadout(player, id)
	end
	if inLiveCombat(player) then
		-- [Creator] D17: out of combat the pick goes into the hands now (swap cooldown, ammo memory).
		-- The slot is compared with what is actually held, so a pick made earlier "for the next
		-- spawn" can be drawn now, and a weapon already held is never re-equipped.
		if canSwapLive(player) then
			local ok, changed = equipWeaponNow(player, slot, id)
			if ok then
				if changed then
					markSwap(player)
				end
				return true, nil
			end
		end
		return true, NEXT_SPAWN
	end
	return true, nil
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

-- `live` ([Creator] D17): the canSwapLive answer when the caller already has it (equipGadget makes
-- two picks that are one swap); nil asks here.
local function selectGadget(player: Player, slot: string, id: string, live: boolean?): (boolean, string?)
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
	-- [Creator] A normal pick ends unowned creator gadget picks: the saved pair shows again.
	if dropCreatorPick(player, slot) and before then
		setGadgetAttributes(player, before.equipped)
	end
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
		-- [Creator] D17: out of combat the gadget is written now (it is in hand at once).
		local swapLive = if live ~= nil then live else canSwapLive(player)
		if swapLive then
			dropQueued(player, slot, id)
			writeGadget(player, slot, id)
			markSwap(player)
			return true, nil
		end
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
	-- Armory EQUIP always puts the gadget in slot 4 (Gadget1, in hand on key 4), as the owner's spec says
	-- ("After purchase, the button becomes Equip in Slot 4"). Whatever was in slot 4 moves to the Q chip.
	local previous = profile.equipped.Gadget1 or defaultGadget("Gadget1")
	if previous == id then
		return true, nil -- already in slot 4
	end
	-- [Creator] D17: both picks are one swap, so the live answer is taken once (the first pick
	-- starts the swap cooldown, which would otherwise queue the second).
	local live = inLiveCombat(player) and canSwapLive(player)
	if previous and previous ~= "" then
		selectGadget(player, "Gadget2", previous, live)
	end
	return selectGadget(player, "Gadget1", id, live)
end

-- [Creator] EquipNow for creators (CREATOR_MODE.md 3.6.6 / 5.11). The caller (Creator/Equip, behind
-- CreatorSystem) has checked authorization and creator mode; this re-checks only that the id is a
-- real item for that slot. No ownership, combat, live-play or swap-cooldown checks. Owned items are
-- saved like a normal pick; unowned ones stay out of the profile (see creatorPicks).
function LoadoutSystem.selectNow(player: Player, slot: string, id: string): (boolean, string?)
	if typeof(slot) ~= "string" or typeof(id) ~= "string" or #id == 0 or #id > MAX_ID_LENGTH then
		return false, "Unknown item."
	end
	if Registry.isSlot(slot) then
		local weaponSlot = slot :: Slot
		local def = Registry.get(id)
		if def == nil or def.slot ~= weaponSlot then
			return false, "That weapon isn't available."
		end
		if not WeaponSystem.setPreferred(player, weaponSlot, id) then
			return false, "That weapon isn't available."
		end
		if DataService.isLoaded(player) and LoadoutSystem.weaponAllowed(player, weaponSlot, id) then
			dropCreatorPick(player, slot)
			DataService.update(player, function(profile)
				profile.equipped[weaponSlot] = id
			end)
		else
			setCreatorPick(player, slot, id)
		end
		setWeaponAttributes(player, weaponSlot, id)
		-- In hand now when armed and alive (otherwise setLoadout just keeps it for the next spawn).
		local ok = equipWeaponNow(player, weaponSlot, id)
		if not ok then
			return false, "That weapon isn't available."
		end
		return true, nil
	elseif isGadgetSlot(slot) then
		if Gadgets.get(id) == nil then
			return false, "That gadget isn't available."
		end
		dropQueued(player, slot, id)
		if DataService.isLoaded(player) and gadgetAllowed(player, id) then
			dropCreatorPick(player, slot)
			writeGadget(player, slot, id)
			return true, nil
		end
		-- Unowned: only the attributes change (GadgetSystem reads them at use time). The pair is
		-- kept whole so both slots never hold the same gadget.
		local other = otherGadgetSlot(slot)
		local current = Gadgets.equippedId(player, slot :: Gadgets.Slot)
		local pair: { [string]: string } = {
			[slot] = id,
			[other] = Gadgets.equippedId(player, other :: Gadgets.Slot) or defaultGadget(other),
		}
		if pair[other] == id then
			pair[other] = if current and current ~= id then current else freeGadgetExcept(other, id)
		end
		setCreatorPick(player, "Gadget1", pair.Gadget1)
		setCreatorPick(player, "Gadget2", pair.Gadget2)
		setGadgetAttributes(player, pair)
		return true, nil
	end
	return false, "Unknown loadout slot."
end

-- [Creator] Creator mode off / DISABLE ALL: every slot holding an unowned selectNow pick goes back
-- to the saved loadout. A weapon in hand is swapped back at once through the ammo memory when the
-- player is armed and alive; otherwise from the next spawn. Owned picks stay (they are real picks).
function LoadoutSystem.clearCreatorPicks(player: Player)
	local picks = creatorPicks[player]
	if picks == nil then
		return
	end
	creatorPicks[player] = nil
	local profile = DataService.get(player)
	local equipped: { [string]: string } = if profile then profile.equipped else Progression.DefaultEquipped
	local gadgetsTouched = false
	for slot in picks do
		if Registry.isSlot(slot) then
			local weaponSlot = slot :: Slot
			local saved = equipped[weaponSlot]
			if typeof(saved) ~= "string" or not LoadoutSystem.weaponAllowed(player, weaponSlot, saved) then
				saved = Registry.StarterLoadout[weaponSlot]
			end
			if WeaponSystem.setPreferred(player, weaponSlot, saved) then
				setWeaponAttributes(player, weaponSlot, saved)
				if WeaponSystem.isArmed(player) and isAlive(player) then
					equipWeaponNow(player, weaponSlot, saved)
				end
			end
		else
			gadgetsTouched = true
		end
	end
	if gadgetsTouched then
		local pair: { [string]: string } = {
			Gadget1 = equipped.Gadget1 or defaultGadget("Gadget1"),
			Gadget2 = equipped.Gadget2 or defaultGadget("Gadget2"),
		}
		setGadgetAttributes(player, pair)
	end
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
		ammoMemory[player] = nil -- [Creator] D17: a new life draws every weapon full again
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
		-- [Creator] D17 state
		combatAt[player] = nil
		swapAt[player] = nil
		ammoMemory[player] = nil
		combatWrittenAt[player] = nil
		combatPending[player] = nil
		creatorPicks[player] = nil
	end)
	-- Combat over (PostMatch, a reset): queued gadget picks apply.
	State.changed("Phase", function(_phase: any)
		if not State.isCombatLive() then
			for player in table.clone(queued) do
				flushQueued(player)
			end
			-- [Creator] D17: live swaps only happen in live combat, and the next one starts armed afresh.
			table.clear(ammoMemory)
		end
	end)
	-- [Creator] D17: damage dealt or taken (players only; bots have no loadout) restarts the
	-- out-of-combat clock. Damaged(attacker: Player | Model | nil, victimCharacter, victimPlayer?, amount).
	-- A hit rider armor soaked completely fires CombatContact instead of Damaged: also combat.
	local function onCombat(attacker: any, _victimCharacter: any, victim: any)
		if typeof(attacker) == "Instance" and attacker:IsA("Player") then
			markCombat(attacker :: Player)
		end
		if typeof(victim) == "Instance" and victim:IsA("Player") then
			markCombat(victim :: Player)
		end
	end
	WeaponSystem.Damaged:Connect(onCombat)
	WeaponSystem.CombatContact:Connect(onCombat)
	-- [Creator] DataService re-mirrors Equipped_* from the profile after every update; put the unowned
	-- creator picks back on top.
	DataService.Changed:Connect(function(player: Player, _profile: any)
		reapplyCreatorPicks(player)
	end)
end

function LoadoutSystem.start()
	-- Players who joined before init (Studio play solo can beat the server script).
	for _, player in Players:GetPlayers() do
		onPlayerAdded(player)
	end
end

return LoadoutSystem
