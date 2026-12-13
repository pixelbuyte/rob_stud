--!strict
-- [Creator] EquipNow handler (docs/blackline/CREATOR_MODE.md 3.6.6, D17 for creators). Loaded by
-- CreatorSystem (never by the server ORDER), which has already checked, on every call: the remote
-- argument types (a and b are strings of at most Remote.MaxIdLength), the rate limit, authorization
-- (Permissions), the session gate, CreatorMode and the EquipNow cooldown.
--
-- EquipNow(slot, itemId): put any real item in a slot now, in combat or not, owned or not.
--   * slot is one of Primary, Secondary, Melee, Gadget1, Gadget2;
--   * a hand slot needs a Registry def whose .slot is that slot; a gadget slot needs a Gadgets def;
--   * refused while the creator is frozen (FrozenUntil in the future);
--   * then LoadoutSystem.selectNow (no ownership / combat / live-play / swap-cooldown checks; a
--     weapon is drawn through the per-life ammo memory, so swapping back never refills).
-- Owned items are saved like a normal pick. Unowned ones only last on this server and are put back
-- to the saved loadout when the creator turns creator mode off or presses DISABLE ALL (clearPlayer).
--
-- Handler API (CREATOR_MODE.md 3.5): init, onToggle, onAction, clearPlayer, resetWorld. It requires
-- shared data modules and LoadoutSystem only (never CreatorSystem or another package's handler).

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage.CrosswireShared
local CreatorConfig = require(Shared.CreatorConfig)
local Progression = require(Shared.Progression)
local Gadgets = require(Shared.Weapons.Gadgets)
local Registry = require(Shared.Weapons.Registry)
local LoadoutSystem = require(script.Parent.Parent.Systems.LoadoutSystem)

-- The part of CreatorContext (CREATOR_MODE.md 3.3) this handler uses.
type Ctx = {
	notice: (player: Player, text: string, kind: string?) -> (),
}

local Equip = {}

local SLOTS: { [string]: boolean } = { Primary = true, Secondary = true, Melee = true, Gadget1 = true, Gadget2 = true }

local context: Ctx? = nil

-- Display name for the confirmation toast.
local function nameOf(id: string): string
	local item = Progression.shopItem(id)
	if item then
		return item.displayName
	end
	local def = Registry.get(id)
	if def then
		return def.displayName
	end
	local gadget = Gadgets.get(id)
	if gadget then
		return gadget.displayName
	end
	return id
end

local function equipNow(player: Player, slot: any, itemId: any): (boolean, string?)
	if typeof(slot) ~= "string" or typeof(itemId) ~= "string" or #itemId == 0 or #itemId > CreatorConfig.Remote.MaxIdLength then
		return false, "Unknown item"
	end
	if not SLOTS[slot] then
		return false, "Unknown slot"
	end
	if Registry.isSlot(slot) then
		local def = Registry.get(itemId)
		if def == nil or def.slot ~= slot then
			return false, "That item does not fit that slot"
		end
	elseif Gadgets.get(itemId) == nil then
		return false, "That item does not fit that slot"
	end
	-- A frozen creator (StatusSystem FrozenUntil, server time) can't swap gear, like they can't shoot.
	local character = player.Character
	local frozenUntil = if character then character:GetAttribute("FrozenUntil") else nil
	if typeof(frozenUntil) == "number" and frozenUntil > workspace:GetServerTimeNow() then
		return false, "You can't equip while frozen"
	end
	local ok, err = LoadoutSystem.selectNow(player, slot, itemId)
	if ok and context then
		context.notice(player, "EQUIPPED " .. string.upper(nameOf(itemId)))
	end
	return ok, err
end

-- Handler API ---------------------------------------------------------------------------------------

function Equip.init(ctx: any)
	context = ctx :: Ctx
end

function Equip.onToggle(_player: Player, _toggleId: string, _on: boolean)
	-- No toggles: EquipNow needs only creator mode.
end

function Equip.onAction(player: Player, actionId: string, a: any, b: any, _c: any): (boolean, string?)
	if actionId == "EquipNow" then
		return equipNow(player, a, b)
	end
	return false, nil
end

function Equip.clearPlayer(player: Player, reason: string)
	-- Creator mode off and DISABLE ALL put unowned creator picks back to the saved loadout.
	-- "Leaving" needs nothing (LoadoutSystem drops the player); "Respawn" and "ClearEffects" keep them.
	if reason == "DisableAll" then
		LoadoutSystem.clearCreatorPicks(player)
	end
end

function Equip.resetWorld(_reason: string)
	-- Loadouts are not world state.
end

return Equip
