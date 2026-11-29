--!strict
-- BLACKLINE gadgets: data for the two gadget slots. The server owns every use (GadgetSystem);
-- clients only animate rigs and draw effects (GadgetController).
-- Numbers come from the reference sheets (drone cooldown 30 s; decoy 8 s / 25 s / 25 studs;
-- ghost about 4 s / 25 s). The piloted drone gets a longer battery than the sheet's 12 s so there
-- is time to fly and look around.
--
-- Slots: every player has Gadget1 and Gadget2. The server mirrors the equipped ids on the Player
-- as Equipped_Gadget1 / Equipped_Gadget2 (DataService, FLOW_SPEC.md); when those are missing,
-- Gadgets.Loadout is the default. Keys belong to the slot, not the gadget: G / D-pad left use
-- Gadget1, Q / D-pad right use Gadget2.

local Config = require(script.Parent.Parent.Config)

export type Slot = "Gadget1" | "Gadget2"

export type Def = {
	id: string,
	displayName: string,
	short: string, -- HUD label
	asset: string, -- RigBuilder asset (ReplicatedStorage.BlacklineAssets.Gadgets.<asset>)
	icon: string, -- key in Config.Controls.Images.Icons ("" or missing draws a fallback)
	cooldown: number,
	-- Recon drone
	duration: number?, -- battery seconds (drone) / effect seconds (decoy, ghost)
	speed: number?, -- horizontal studs per second
	climb: number?, -- vertical studs per second
	range: number?, -- max studs from the pilot (drone) / max placement distance (decoy)
	ceiling: number?, -- max studs above the launch point
	scanRadius: number?,
	scanInterval: number?,
	markSeconds: number?,
	health: number?,
	-- Breaching charge
	placeRange: number?,
	armSeconds: number?,
	breachDamage: number?,
	breachRadius: number?,
	-- Decoy projector
	minRange: number?, -- closest placement, studs ahead of the player
	defaultRange: number?, -- placement when the aim ray hits nothing in range
	hitsToDissipate: number?, -- shots that dissipate the hologram
	hitDebounce: number?, -- seconds: pellets of one blast count as one hit
	formSeconds: number?, -- hologram build-up (activation beam)
	fadeSeconds: number?, -- dissipate effect before the hologram is removed
	lookDegrees: number?, -- idle look-around: head turn either way
	lookPeriod: number?, -- seconds per look-around cycle
	hologramColor: Color3?,
	-- Ghost module
	activateSeconds: number?, -- activation sequence before the cloak is full
	enemyTransparency: number?, -- how enemies see a cloaked player
	friendlyTransparency: number?, -- how teammates (and bots' owner's team) see them
	revealRange: number?, -- bots notice a cloaked enemy only this close
	-- Worn device (attached to the character while the ability runs)
	mountPart: string?, -- character part the device is welded to
	mountOffset: CFrame?, -- relative to that part
	proxySize: Vector3?, -- proxy box when the mesh hasn't been imported yet
	glowColor: Color3?,
}

local Gadgets = {}

local CYAN = Color3.fromRGB(63, 208, 224)

local defs: { [string]: Def } = {
	recon_drone = {
		id = "recon_drone",
		displayName = "Recon Drone",
		short = "DRONE",
		asset = "recon_drone",
		icon = "drone",
		cooldown = 30,
		duration = 20,
		speed = 18,
		climb = 10,
		range = 160,
		ceiling = 40,
		scanRadius = 70,
		scanInterval = 1.5,
		markSeconds = 2.2,
		health = 40,
	},
	breach_charge = {
		id = "breach_charge",
		displayName = "Breaching Charge",
		short = "CHARGE",
		asset = "breach_charge",
		icon = "charge",
		cooldown = 20,
		placeRange = 8,
		armSeconds = 2.5,
		breachDamage = 1000,
		breachRadius = 5,
	},
	decoy_projector = {
		id = "decoy_projector",
		displayName = "Decoy Projector",
		short = "DECOY",
		asset = "decoy_projector",
		icon = "decoy",
		cooldown = 25,
		duration = 8,
		range = 25,
		minRange = 4,
		defaultRange = 7,
		hitsToDissipate = 2,
		hitDebounce = 0.06,
		formSeconds = 0.5,
		fadeSeconds = 0.6,
		lookDegrees = 40,
		lookPeriod = 4.5,
		hologramColor = CYAN,
		-- Worn on the right hip, screen facing out (LookVector = the hip's +X).
		mountPart = "LowerTorso",
		mountOffset = CFrame.new(1, -0.05, 0) * CFrame.Angles(0, -math.pi / 2, 0),
		proxySize = Vector3.new(0.72, 0.56, 0.37),
		glowColor = Color3.fromRGB(53, 200, 255),
	},
	ghost_module = {
		id = "ghost_module",
		displayName = "Ghost Module",
		short = "GHOST",
		asset = "ghost_module",
		icon = "ghost",
		cooldown = 25,
		duration = 4,
		activateSeconds = 0.5,
		fadeSeconds = 0.3,
		enemyTransparency = 0.85,
		friendlyTransparency = 0.5,
		revealRange = 16,
		-- Worn on the left of the chest, facing forward.
		mountPart = "UpperTorso",
		mountOffset = CFrame.new(-0.5, 0.15, -0.5),
		proxySize = Vector3.new(0.6, 0.62, 0.27),
		glowColor = Color3.fromRGB(47, 140, 255),
	},
}

-- Default gadget per slot when the server hasn't mirrored an equipped one.
Gadgets.Loadout = { "recon_drone", "breach_charge" }

-- Typed locals (not `::` casts) so the literals infer as Slot singletons / SlotKey records.
local SLOTS: { Slot } = { "Gadget1", "Gadget2" }
Gadgets.SLOTS = SLOTS

-- Keys belong to slots: G / D-pad left = Gadget1, Q / D-pad right = Gadget2.
export type SlotKey = { key: Enum.KeyCode, padKey: Enum.KeyCode, label: string }
local SLOT_KEYS: { [string]: SlotKey } = {
	Gadget1 = { key = Enum.KeyCode.G, padKey = Enum.KeyCode.DPadLeft, label = "G" },
	Gadget2 = { key = Enum.KeyCode.Q, padKey = Enum.KeyCode.DPadRight, label = "Q" },
}
Gadgets.SlotKeys = SLOT_KEYS

-- Character attributes written by GadgetSystem (server time). Clients and bots read them.
Gadgets.GHOST_START = "GhostStart"
Gadgets.GHOST_UNTIL = "GhostUntil"
-- CollectionService tag on decoy holograms (Model attributes: OwnerId, Team, BornAt, EndsAt,
-- DissipatedAt once it starts to fade).
Gadgets.DECOY_TAG = "BlacklineDecoy"
-- Name of a worn device model inside a character.
Gadgets.DEVICE_PREFIX = "BlacklineGadget_"

function Gadgets.get(id: string): Def?
	return defs[id]
end

function Gadgets.all(): { [string]: Def }
	return defs
end

-- Every gadget id, sorted (stable order for UI that builds one icon per gadget).
function Gadgets.ids(): { string }
	local out: { string } = {}
	for id in defs do
		table.insert(out, id)
	end
	table.sort(out)
	return out
end

-- Player attribute holding the server time when the gadget is ready again.
function Gadgets.readyAttribute(id: string): string
	return "GadgetReady_" .. id
end

function Gadgets.isSlot(value: any): boolean
	return value == "Gadget1" or value == "Gadget2"
end

-- The gadget id in a slot for this player: the server-mirrored Equipped_<slot> attribute, or the
-- default loadout when it is missing. An unknown or empty id gives nil (an empty slot).
function Gadgets.equippedId(player: Player, slot: Slot): string?
	local value = player:GetAttribute("Equipped_" .. slot)
	if value == nil then
		local index = if slot == "Gadget1" then 1 else 2
		return Gadgets.Loadout[index]
	end
	if typeof(value) == "string" and defs[value] ~= nil then
		return value
	end
	return nil
end

-- The slot holding a gadget for this player, or nil when it isn't equipped.
function Gadgets.slotOf(player: Player, id: string): Slot?
	for _, slot in Gadgets.SLOTS do
		if Gadgets.equippedId(player, slot) == id then
			return slot
		end
	end
	return nil
end

-- The slot a key (keyboard or gamepad) uses, or nil.
function Gadgets.slotForKey(key: Enum.KeyCode): Slot?
	for _, slot in Gadgets.SLOTS do
		local keys = Gadgets.SlotKeys[slot]
		if key == keys.key or key == keys.padKey then
			return slot
		end
	end
	return nil
end

-- Uploaded icon for a gadget ("" when it has no sprite yet; UIs draw their own fallback).
function Gadgets.iconId(id: string): string
	local def = defs[id]
	if def == nil or def.icon == "" then
		return ""
	end
	local icons: { [string]: string } = Config.Controls.Images.Icons
	return icons[def.icon] or ""
end

return Gadgets
