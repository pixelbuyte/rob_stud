--!strict
-- BLACKLINE weapon registry. Every weapon is data: the server validates against these numbers
-- and the client predicts with them, so adding a gun means adding a table here plus its rig
-- (blackline/assets/<category>/<asset>/<asset>.rig.json, or a proxy in ProxyRigs while the
-- Blender asset is still being built). Tuning targets, 100 HP:
--   AR-47 Vandal   5 body hits, steady all-rounder
--   R-90 Striker   6 body hits but fastest fire and movement, falls off early
--   SG-12 Breaker  one close blast (9 pellets x 13), useless past ~35 studs
--   DMR-14 Hunter  2 body hits, or 1 body + 1 head; slow, punishing to miss
--   Titan-12       4 body hits, fast handling sidearm
--   VX-9 Specter   7 body hits, the fastest trigger, short range
--   SR-7 Longshot  bolt action: 2 body hits or 1 head, long cycle, scoped
--   P-9 Sidekick   5 body hits, light pistol; M-45 Enforcer 3 body hits, slow and heavy
-- Knives share one stat line (cosmetic variants); the axe is slower and harder, the baton fast.
-- A melee def may name its power (src/shared/Weapons/Powers.luau, EQUIPMENT_SPEC.md section 3).
--
-- Ammo: `magazine` rounds in the gun and `reserve` rounds carried (default four magazines,
-- Registry.reserveOf). The server owns both; a reload moves rounds from reserve to magazine and a
-- respawn refills both.
-- `proxyAsset`: the rig built while this def's own mesh isn't imported and ProxyRigs has no entry
-- for it (Registry.rigAsset).

export type Slot = "Primary" | "Secondary" | "Melee"
-- What can be in hand: a weapon slot, or slot 4, the prepared gadget (Equipped_Gadget1).
export type HandSlot = Slot | "Gadget"
export type FireMode = "Auto" | "Semi" | "Pump" | "Melee"

export type Recoil = {
	pitch: number, -- camera kick per shot, degrees
	yaw: number, -- horizontal kick, +/- degrees (a fixed per-weapon sway pattern, WeaponController)
	kickBack: number, -- viewmodel push back per shot, studs (before viewmodel scale)
	recover: number, -- camera recovery, degrees per second
	adsFactor: number, -- multiplier while aiming
	climb: number?, -- most the camera climbs during sustained fire, degrees (Registry.recoilClimb)
}

export type MeleeStats = {
	range: number, -- studs from the head
	radius: number, -- spherecast radius
	swingSeconds: number, -- time between swings
	hitDelay: number, -- seconds into the swing when the hit lands (client animation sync)
}

export type Def = {
	id: string,
	displayName: string,
	category: string, -- Rifle | Shotgun | Marksman | Sidearm | Melee
	slot: Slot,
	fireMode: FireMode,
	asset: string, -- rig / mesh id
	damage: number, -- per bullet or pellet (per swing for melee)
	headMultiplier: number,
	falloffStart: number,
	falloffEnd: number,
	falloffMin: number, -- damage factor at and beyond falloffEnd
	rpm: number,
	magazine: number,
	reserve: number?, -- rounds carried besides the magazine (nil: Registry.reserveOf default)
	reloadSeconds: number,
	pellets: number,
	spreadHip: number, -- degrees, cone half-angle
	spreadAds: number,
	spreadMove: number, -- added while moving and not aiming
	range: number,
	recoil: Recoil,
	adsFov: number,
	adsSeconds: number,
	adsSensitivity: number,
	moveSpeed: number, -- walk speed multiplier while held
	equipSeconds: number,
	melee: MeleeStats?,
	power: string?, -- melee power id (Powers.luau), used with the Power button while in hand
	proxyAsset: string?, -- rig to build until `asset` is imported (see header)
	-- Viewmodel pose (weapon space, studs before viewmodel scale)
	hipOffset: Vector3, -- where the Grip sits relative to the camera at hip
	adsDistance: number, -- how far in front of the eye the Sight socket sits when aiming
	scope: boolean?, -- full-screen scope overlay at full ADS (the viewmodel hides)
	displayScale: number?, -- draw the mesh larger in hand (melee reads small in a blocky R15 fist)
	sound: string, -- Config.Sounds key for the shot
}

local NO_RECOIL: Recoil = { pitch = 0, yaw = 0, kickBack = 0, recover = 10, adsFactor = 1 }

local Registry = {}

local defs: { [string]: Def } = {
	ar47_vandal = {
		id = "ar47_vandal",
		displayName = "AR-47 Vandal",
		category = "Rifle",
		slot = "Primary",
		fireMode = "Auto",
		asset = "ar47_vandal",
		damage = 21,
		headMultiplier = 1.6,
		falloffStart = 90,
		falloffEnd = 220,
		falloffMin = 0.72,
		rpm = 600,
		magazine = 30,
		reloadSeconds = 2.1,
		pellets = 1,
		spreadHip = 2.4,
		spreadAds = 0.25,
		spreadMove = 1.6,
		range = 420,
		recoil = { pitch = 0.34, yaw = 0.2, kickBack = 0.14, recover = 10, adsFactor = 0.6, climb = 2 },
		adsFov = 52,
		adsSeconds = 0.22,
		adsSensitivity = 0.62,
		moveSpeed = 1,
		equipSeconds = 0.45,
		hipOffset = Vector3.new(0.9, -0.96, -2.1),
		adsDistance = 1.4,
		sound = "FireRifle",
	},
	r90_striker = {
		id = "r90_striker",
		displayName = "R-90 Striker",
		category = "Rifle",
		slot = "Primary",
		fireMode = "Auto",
		asset = "r90_striker",
		damage = 18,
		headMultiplier = 1.4,
		falloffStart = 45,
		falloffEnd = 130,
		falloffMin = 0.6,
		rpm = 820,
		magazine = 36,
		reloadSeconds = 1.85,
		pellets = 1,
		spreadHip = 2,
		spreadAds = 0.55,
		spreadMove = 1,
		range = 320,
		recoil = { pitch = 0.26, yaw = 0.24, kickBack = 0.1, recover = 13, adsFactor = 0.65, climb = 1.8 },
		adsFov = 58,
		adsSeconds = 0.17,
		adsSensitivity = 0.7,
		moveSpeed = 1.07,
		equipSeconds = 0.38,
		hipOffset = Vector3.new(0.88, -0.94, -2),
		adsDistance = 1.3,
		sound = "FireSmg",
	},
	sg12_breaker = {
		id = "sg12_breaker",
		displayName = "SG-12 Breaker",
		category = "Shotgun",
		slot = "Primary",
		fireMode = "Pump",
		asset = "sg12_breaker",
		damage = 13,
		headMultiplier = 1.25,
		falloffStart = 12,
		falloffEnd = 38,
		falloffMin = 0.25,
		rpm = 72,
		magazine = 6,
		reserve = 24,
		reloadSeconds = 2.6,
		pellets = 9,
		spreadHip = 6.5,
		spreadAds = 4.5,
		spreadMove = 0,
		range = 90,
		recoil = { pitch = 1.9, yaw = 0.5, kickBack = 0.38, recover = 11, adsFactor = 0.8, climb = 2.8 },
		adsFov = 62,
		adsSeconds = 0.24,
		adsSensitivity = 0.75,
		moveSpeed = 0.97,
		equipSeconds = 0.55,
		hipOffset = Vector3.new(0.9, -0.98, -2.05),
		adsDistance = 1.4,
		sound = "FireShotgun",
	},
	dmr14_hunter = {
		id = "dmr14_hunter",
		displayName = "DMR-14 Hunter",
		category = "Marksman",
		slot = "Primary",
		fireMode = "Semi",
		asset = "dmr14_hunter",
		damage = 52,
		headMultiplier = 1.9,
		falloffStart = 600,
		falloffEnd = 601,
		falloffMin = 1,
		rpm = 190,
		magazine = 10,
		reloadSeconds = 2.7,
		pellets = 1,
		spreadHip = 4.5,
		spreadAds = 0,
		spreadMove = 3,
		range = 700,
		recoil = { pitch = 1.45, yaw = 0.35, kickBack = 0.32, recover = 10, adsFactor = 0.7, climb = 2.5 },
		adsFov = 30,
		adsSeconds = 0.3,
		adsSensitivity = 0.42,
		moveSpeed = 0.9,
		equipSeconds = 0.6,
		hipOffset = Vector3.new(0.92, -0.96, -2.25),
		adsDistance = 1.2,
		scope = true,
		sound = "FireMarksman",
	},
	titan12 = {
		id = "titan12",
		displayName = "Titan-12",
		category = "Sidearm",
		slot = "Secondary",
		fireMode = "Semi",
		asset = "titan12",
		damage = 26,
		headMultiplier = 1.5,
		falloffStart = 35,
		falloffEnd = 100,
		falloffMin = 0.65,
		rpm = 420,
		magazine = 12,
		reloadSeconds = 1.45,
		pellets = 1,
		spreadHip = 1.6,
		spreadAds = 0.4,
		spreadMove = 0.8,
		range = 300,
		recoil = { pitch = 0.8, yaw = 0.25, kickBack = 0.18, recover = 13, adsFactor = 0.7, climb = 1.8 },
		adsFov = 62,
		adsSeconds = 0.15,
		adsSensitivity = 0.78,
		moveSpeed = 1.08,
		equipSeconds = 0.3,
		hipOffset = Vector3.new(0.75, -0.86, -2),
		adsDistance = 1.7,
		sound = "FirePistol",
	},
	shadow_tanto = {
		id = "shadow_tanto",
		displayName = "Shadow Tanto",
		category = "Melee",
		slot = "Melee",
		fireMode = "Melee",
		asset = "shadow_tanto",
		damage = 55,
		headMultiplier = 1,
		falloffStart = 0,
		falloffEnd = 1,
		falloffMin = 1,
		rpm = 0,
		magazine = 0,
		reloadSeconds = 0,
		pellets = 0,
		spreadHip = 0,
		spreadAds = 0,
		spreadMove = 0,
		range = 7,
		recoil = NO_RECOIL,
		adsFov = 70,
		adsSeconds = 0.2,
		adsSensitivity = 1,
		moveSpeed = 1.12,
		equipSeconds = 0.3,
		melee = { range = 7, radius = 1.4, swingSeconds = 0.55, hitDelay = 0.12 },
		displayScale = 1.6,
		hipOffset = Vector3.new(0.68, -0.6, -1.75),
		adsDistance = 1.2,
		sound = "Swing",
		power = "shadow_dash",
	},
	phantom_karambit = {
		id = "phantom_karambit",
		displayName = "Phantom Karambit",
		category = "Melee",
		slot = "Melee",
		fireMode = "Melee",
		asset = "phantom_karambit",
		damage = 55,
		headMultiplier = 1,
		falloffStart = 0,
		falloffEnd = 1,
		falloffMin = 1,
		rpm = 0,
		magazine = 0,
		reloadSeconds = 0,
		pellets = 0,
		spreadHip = 0,
		spreadAds = 0,
		spreadMove = 0,
		range = 7,
		recoil = NO_RECOIL,
		adsFov = 70,
		adsSeconds = 0.2,
		adsSensitivity = 1,
		moveSpeed = 1.12,
		equipSeconds = 0.3,
		melee = { range = 7, radius = 1.4, swingSeconds = 0.55, hitDelay = 0.12 },
		displayScale = 1.6,
		hipOffset = Vector3.new(0.68, -0.6, -1.7),
		adsDistance = 1.2,
		sound = "Swing",
	},
	vx9_specter = {
		id = "vx9_specter",
		displayName = "VX-9 Specter",
		category = "Rifle", -- shares the rifle hold and handling rules; plays as an SMG (Roles)
		slot = "Primary",
		fireMode = "Auto",
		asset = "vx9_specter",
		damage = 16,
		headMultiplier = 1.4,
		falloffStart = 35,
		falloffEnd = 110,
		falloffMin = 0.55,
		rpm = 900,
		magazine = 32,
		reloadSeconds = 1.75,
		pellets = 1,
		spreadHip = 2.2,
		spreadAds = 0.7,
		spreadMove = 0.9,
		range = 280,
		recoil = { pitch = 0.22, yaw = 0.26, kickBack = 0.09, recover = 14, adsFactor = 0.65, climb = 1.8 },
		adsFov = 60,
		adsSeconds = 0.15,
		adsSensitivity = 0.72,
		moveSpeed = 1.1,
		equipSeconds = 0.32,
		hipOffset = Vector3.new(0.88, -0.98, -1.95),
		adsDistance = 1.3,
		sound = "FireSmg",
		proxyAsset = "r90_striker",
	},
	sr7_longshot = {
		id = "sr7_longshot",
		displayName = "SR-7 Longshot",
		category = "Marksman",
		slot = "Primary",
		fireMode = "Semi", -- bolt action: one round per press and a long cycle (rpm)
		asset = "sr7_longshot",
		damage = 95,
		headMultiplier = 2,
		falloffStart = 800,
		falloffEnd = 801,
		falloffMin = 1,
		rpm = 45,
		magazine = 5,
		reloadSeconds = 3.3,
		pellets = 1,
		spreadHip = 6,
		spreadAds = 0,
		spreadMove = 4,
		range = 900,
		recoil = { pitch = 2.4, yaw = 0.4, kickBack = 0.45, recover = 9, adsFactor = 0.75, climb = 2.7 },
		adsFov = 22,
		adsSeconds = 0.38,
		adsSensitivity = 0.32,
		moveSpeed = 0.86,
		equipSeconds = 0.7,
		hipOffset = Vector3.new(0.92, -0.98, -2.3),
		adsDistance = 1.2,
		scope = true,
		sound = "FireMarksman",
		proxyAsset = "dmr14_hunter",
	},
	p9_sidekick = {
		id = "p9_sidekick",
		displayName = "P-9 Sidekick",
		category = "Sidearm",
		slot = "Secondary",
		fireMode = "Semi",
		asset = "p9_sidekick",
		damage = 22,
		headMultiplier = 1.6,
		falloffStart = 30,
		falloffEnd = 90,
		falloffMin = 0.65,
		rpm = 480,
		magazine = 15,
		reloadSeconds = 1.3,
		pellets = 1,
		spreadHip = 1.8,
		spreadAds = 0.45,
		spreadMove = 0.8,
		range = 280,
		recoil = { pitch = 0.62, yaw = 0.22, kickBack = 0.15, recover = 14, adsFactor = 0.7, climb = 1.8 },
		adsFov = 64,
		adsSeconds = 0.14,
		adsSensitivity = 0.8,
		moveSpeed = 1.1,
		equipSeconds = 0.28,
		hipOffset = Vector3.new(0.75, -0.88, -2),
		adsDistance = 1.7,
		sound = "FirePistol",
		proxyAsset = "titan12",
	},
	m45_enforcer = {
		id = "m45_enforcer",
		displayName = "M-45 Enforcer",
		category = "Sidearm",
		slot = "Secondary",
		fireMode = "Semi",
		asset = "m45_enforcer",
		damage = 38,
		headMultiplier = 1.6,
		falloffStart = 25,
		falloffEnd = 80,
		falloffMin = 0.6,
		rpm = 300,
		magazine = 8,
		reloadSeconds = 1.7,
		pellets = 1,
		spreadHip = 2,
		spreadAds = 0.35,
		spreadMove = 1,
		range = 260,
		recoil = { pitch = 1.2, yaw = 0.32, kickBack = 0.24, recover = 12, adsFactor = 0.7, climb = 2.1 },
		adsFov = 60,
		adsSeconds = 0.17,
		adsSensitivity = 0.76,
		moveSpeed = 1.05,
		equipSeconds = 0.34,
		hipOffset = Vector3.new(0.78, -0.9, -2.05),
		adsDistance = 1.75,
		sound = "FirePistol",
		proxyAsset = "titan12",
	},
}

-- Melee defs differ only in a few numbers; everything else is the knife line above.
type MeleeSpec = {
	id: string,
	displayName: string,
	damage: number,
	moveSpeed: number,
	equipSeconds: number,
	melee: MeleeStats,
	displayScale: number,
	hipOffset: Vector3,
	power: string?,
	proxyAsset: string,
}

local function meleeDef(spec: MeleeSpec): Def
	return {
		id = spec.id,
		displayName = spec.displayName,
		category = "Melee",
		slot = "Melee",
		fireMode = "Melee",
		asset = spec.id,
		damage = spec.damage,
		headMultiplier = 1,
		falloffStart = 0,
		falloffEnd = 1,
		falloffMin = 1,
		rpm = 0,
		magazine = 0,
		reloadSeconds = 0,
		pellets = 0,
		spreadHip = 0,
		spreadAds = 0,
		spreadMove = 0,
		range = spec.melee.range,
		recoil = NO_RECOIL,
		adsFov = 70,
		adsSeconds = 0.2,
		adsSensitivity = 1,
		moveSpeed = spec.moveSpeed,
		equipSeconds = spec.equipSeconds,
		melee = spec.melee,
		power = spec.power,
		proxyAsset = spec.proxyAsset,
		displayScale = spec.displayScale,
		hipOffset = spec.hipOffset,
		adsDistance = 1.2,
		sound = "Swing",
	}
end

local MELEE_SPECS: { MeleeSpec } = {
	{
		id = "raven_blade",
		displayName = "Raven Blade",
		damage = 55,
		moveSpeed = 1.12,
		equipSeconds = 0.3,
		melee = { range = 7, radius = 1.4, swingSeconds = 0.55, hitDelay = 0.12 },
		displayScale = 1.45,
		hipOffset = Vector3.new(0.68, -0.6, -1.75),
		proxyAsset = "shadow_tanto",
	},
	{
		-- Slow and hard: a long windup, the biggest single hit.
		id = "frost_axe",
		displayName = "Frost Axe",
		damage = 75,
		moveSpeed = 1.02,
		equipSeconds = 0.5,
		melee = { range = 7.5, radius = 1.6, swingSeconds = 0.95, hitDelay = 0.3 },
		displayScale = 1.25,
		hipOffset = Vector3.new(0.7, -0.66, -1.8),
		power = "glacial_slam",
		proxyAsset = "shadow_tanto",
	},
	{
		-- Fast: light hits in quick succession.
		id = "tactical_baton",
		displayName = "Tactical Baton",
		damage = 35,
		moveSpeed = 1.12,
		equipSeconds = 0.25,
		melee = { range = 6.5, radius = 1.4, swingSeconds = 0.38, hitDelay = 0.08 },
		displayScale = 1.6,
		hipOffset = Vector3.new(0.68, -0.6, -1.7),
		power = "kinetic_pulse",
		proxyAsset = "shadow_tanto",
	},
	{
		id = "obsidian_blade",
		displayName = "Obsidian Blade",
		damage = 60,
		moveSpeed = 1.06,
		equipSeconds = 0.4,
		melee = { range = 8, radius = 1.5, swingSeconds = 0.7, hitDelay = 0.18 },
		displayScale = 1.2,
		hipOffset = Vector3.new(0.7, -0.64, -1.8),
		power = "magma_eruption",
		proxyAsset = "shadow_tanto",
	},
	{
		id = "crimson_fang",
		displayName = "Crimson Fang",
		damage = 50,
		moveSpeed = 1.12,
		equipSeconds = 0.3,
		melee = { range = 7, radius = 1.4, swingSeconds = 0.5, hitDelay = 0.11 },
		displayScale = 1.45,
		hipOffset = Vector3.new(0.68, -0.6, -1.72),
		power = "shadow_dash",
		proxyAsset = "phantom_karambit",
	},
}
for _, spec in MELEE_SPECS do
	defs[spec.id] = meleeDef(spec)
end

-- Config.Ammo overrides (owner rule): one magazine size for every firearm.
do
	local Config = require(script.Parent.Parent.Config)
	local size = Config.Ammo and Config.Ammo.MagazineSize
	if size then
		for _, def in defs do
			if def.magazine > 0 then
				def.magazine = size
			end
		end
	end
end

Registry.SLOTS = { "Primary", "Secondary", "Melee" } :: { Slot }
-- Quickbar order: keys 1-4.
Registry.HAND_SLOTS = { "Primary", "Secondary", "Melee", "Gadget" } :: { HandSlot }

-- Fallbacks when a def doesn't set them.
local DEFAULT_RESERVE_MAGAZINES = 4
local DEFAULT_RECOIL_CLIMB = 2

-- Until player data and the loadout screen exist, everyone spawns with this.
Registry.StarterLoadout = {
	Primary = "ar47_vandal",
	Secondary = "titan12",
	Melee = "shadow_tanto",
} :: { [Slot]: string }

-- Bots carry the starter primary, so they play by the same numbers as people.
Registry.BotWeapon = "ar47_vandal"

-- What the loadout picker offers per slot, in display order. Listed explicitly (not derived from
-- defs) so a def can exist for tests or a work-in-progress rig without becoming pickable; the
-- server (LoadoutSystem) accepts only ids on these lists.
Registry.Options = {
	Primary = { "ar47_vandal", "r90_striker", "sg12_breaker", "dmr14_hunter", "vx9_specter", "sr7_longshot" },
	Secondary = { "titan12", "p9_sidekick", "m45_enforcer" },
	Melee = {
		"shadow_tanto",
		"phantom_karambit",
		"raven_blade",
		"frost_axe",
		"tactical_baton",
		"obsidian_blade",
		"crimson_fang",
	},
} :: { [Slot]: { string } }

-- Short role tag shown on the loadout cards. The R-90 is a Rifle by category (shared handling
-- rules) but plays as the SMG of the lineup, so the tag says what it does, not what it is.
Registry.Roles = {
	ar47_vandal = "RIFLE",
	r90_striker = "SMG",
	sg12_breaker = "SHOTGUN",
	dmr14_hunter = "MARKSMAN",
	titan12 = "PISTOL",
	shadow_tanto = "KNIFE",
	phantom_karambit = "KNIFE",
	vx9_specter = "SMG",
	sr7_longshot = "SNIPER",
	p9_sidekick = "PISTOL",
	m45_enforcer = "PISTOL",
	raven_blade = "KNIFE",
	frost_axe = "AXE",
	tactical_baton = "BATON",
	obsidian_blade = "SWORD",
	crimson_fang = "CLAW",
} :: { [string]: string }

-- True when `id` is a pickable weapon for `slot` (and really belongs in that slot).
function Registry.isOption(slot: Slot, id: string): boolean
	local list = Registry.Options[slot]
	if list == nil or table.find(list, id) == nil then
		return false
	end
	local def = defs[id]
	return def ~= nil and def.slot == slot
end

function Registry.get(id: string): Def?
	return defs[id]
end

function Registry.require(id: string): Def
	local def = defs[id]
	assert(def, "[Blackline] unknown weapon " .. tostring(id))
	return def
end

function Registry.all(): { [string]: Def }
	return defs
end

function Registry.isSlot(value: any): boolean
	return value == "Primary" or value == "Secondary" or value == "Melee"
end

-- A quickbar slot: a weapon slot or "Gadget" (slot 4, the prepared Equipped_Gadget1).
function Registry.isHandSlot(value: any): boolean
	return Registry.isSlot(value) or value == "Gadget"
end

-- True while reloads never run out (Config.Ammo.UnlimitedReserve).
function Registry.unlimitedReserve(): boolean
	local Config = require(script.Parent.Parent.Config)
	return Config.Ammo ~= nil and Config.Ammo.UnlimitedReserve == true
end

-- Rounds carried besides the magazine (melee: 0).
function Registry.reserveOf(def: Def): number
	if def.magazine <= 0 then
		return 0
	end
	if Registry.unlimitedReserve() then
		return 9999 -- never spent (WeaponSystem skips the subtraction); the HUD shows it as infinite
	end
	return def.reserve or def.magazine * DEFAULT_RESERVE_MAGAZINES
end

-- Most the camera climbs (degrees) during sustained fire before it holds.
function Registry.recoilClimb(def: Def): number
	return def.recoil.climb or DEFAULT_RECOIL_CLIMB
end

-- The rig asset to build for a def: its own when `hasRig(asset)` says it can be built (imported
-- mesh or a ProxyRigs entry), else its proxyAsset. Pass
--   function(asset) return RigBuilder.rigFor(asset) ~= nil end
-- (RigBuilder requires this module, so it can't be required from here.)
function Registry.rigAsset(def: Def, hasRig: (string) -> boolean): string
	if hasRig(def.asset) then
		return def.asset
	end
	local proxy = def.proxyAsset
	if proxy and hasRig(proxy) then
		return proxy
	end
	return def.asset
end

-- Damage for one bullet or pellet at a distance, before the head multiplier.
function Registry.damageAt(def: Def, distance: number): number
	if distance <= def.falloffStart then
		return def.damage
	end
	if distance >= def.falloffEnd then
		return def.damage * def.falloffMin
	end
	local t = (distance - def.falloffStart) / (def.falloffEnd - def.falloffStart)
	return def.damage * (1 + (def.falloffMin - 1) * t)
end

return Registry
