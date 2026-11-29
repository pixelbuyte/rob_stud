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
-- Melee items share one stat line: they are cosmetic variants (per the reference sheets).

export type Slot = "Primary" | "Secondary" | "Melee"
export type FireMode = "Auto" | "Semi" | "Pump" | "Melee"

export type Recoil = {
	pitch: number, -- camera kick per shot, degrees
	yaw: number, -- random horizontal kick, +/- degrees
	kickBack: number, -- viewmodel push back per shot, studs (before viewmodel scale)
	recover: number, -- camera recovery, degrees per second
	adsFactor: number, -- multiplier while aiming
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
		recoil = { pitch = 0.55, yaw = 0.28, kickBack = 0.14, recover = 9, adsFactor = 0.6 },
		adsFov = 52,
		adsSeconds = 0.22,
		adsSensitivity = 0.62,
		moveSpeed = 1,
		equipSeconds = 0.45,
		hipOffset = Vector3.new(0.9, -0.9, -2.1),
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
		recoil = { pitch = 0.42, yaw = 0.34, kickBack = 0.1, recover = 11, adsFactor = 0.65 },
		adsFov = 58,
		adsSeconds = 0.17,
		adsSensitivity = 0.7,
		moveSpeed = 1.07,
		equipSeconds = 0.38,
		hipOffset = Vector3.new(0.88, -0.88, -2),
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
		reloadSeconds = 2.6,
		pellets = 9,
		spreadHip = 6.5,
		spreadAds = 4.5,
		spreadMove = 0,
		range = 90,
		recoil = { pitch = 3.2, yaw = 0.8, kickBack = 0.38, recover = 7, adsFactor = 0.8 },
		adsFov = 62,
		adsSeconds = 0.24,
		adsSensitivity = 0.75,
		moveSpeed = 0.97,
		equipSeconds = 0.55,
		hipOffset = Vector3.new(0.9, -0.92, -2.05),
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
		recoil = { pitch = 2.4, yaw = 0.5, kickBack = 0.32, recover = 6, adsFactor = 0.7 },
		adsFov = 30,
		adsSeconds = 0.3,
		adsSensitivity = 0.42,
		moveSpeed = 0.9,
		equipSeconds = 0.6,
		hipOffset = Vector3.new(0.92, -0.9, -2.25),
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
		recoil = { pitch = 1.3, yaw = 0.35, kickBack = 0.18, recover = 10, adsFactor = 0.7 },
		adsFov = 62,
		adsSeconds = 0.15,
		adsSensitivity = 0.78,
		moveSpeed = 1.08,
		equipSeconds = 0.3,
		hipOffset = Vector3.new(0.75, -0.8, -2),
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
}

Registry.SLOTS = { "Primary", "Secondary", "Melee" } :: { Slot }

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
	Primary = { "ar47_vandal", "r90_striker", "sg12_breaker", "dmr14_hunter" },
	Secondary = { "titan12" },
	Melee = { "shadow_tanto", "phantom_karambit" },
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
