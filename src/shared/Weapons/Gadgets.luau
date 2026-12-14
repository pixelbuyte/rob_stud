--!strict
-- BLACKLINE gadgets: data for the two gadget slots. The server owns every use (GadgetSystem);
-- clients only animate rigs and draw effects (GadgetController).
-- Numbers come from the reference sheets (drone cooldown 30 s; decoy 8 s / 25 s / 25 studs;
-- ghost cloak 8 s / 25 s (owner brief 2026-12; from level 10 it scales to 24.6 s, plus Credits
-- upgrades: shared/Weapons/GadgetUpgrades.luau); field medkit 25 HP over 2 s, one charge per life). The piloted drone gets a longer battery than the sheet's 12 s so there
-- is time to fly and look around. The compendium set (Recon Pulse, Kinetic Barrier, EMP Overcharge,
-- Warp Grapple) is described in docs/blackline/GADGETS_V2.md.
--
-- Slots: every player has Gadget1 and Gadget2. The server mirrors the equipped ids on the Player
-- as Equipped_Gadget1 / Equipped_Gadget2 (DataService, FLOW_SPEC.md); when those are missing,
-- Gadgets.Loadout is the default. Keys belong to the slot, not the gadget: G / D-pad left use
-- Gadget1, Q / D-pad right use Gadget2.
--
-- Quickbar slot 4 "prepares" Gadget1: the gadget is held in hand (Gadgets.buildHeld, first and
-- third person) and FIRE uses it through GadgetUse; after a use the previous weapon comes back.

local Config = require(script.Parent.Parent.Config)
local RigBuilder = require(script.Parent.RigBuilder)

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
	-- Drone weapons (the pilot fires from the drone; every number is per flight)
	gunDamage: number?, -- per bullet (x gunHeadMultiplier on a head)
	gunHeadMultiplier: number?,
	gunRate: number?, -- bullets per second
	gunRange: number?,
	gunAmmo: number?, -- bullets per flight
	grenades: number?, -- grenades per flight
	grenadeInterval: number?, -- seconds between grenades
	grenadeSpeed: number?, -- launch speed, studs per second
	grenadeFuse: number?, -- seconds before it bursts in the air if it hits nothing
	grenadeDamage: number?, -- at the centre; linear falloff to grenadeMinFalloff at the edge
	grenadeRadius: number?,
	grenadeMinFalloff: number?,
	grenadeBreach: number?, -- damage to destructible walls, glass and doors in the radius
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
	-- [GadgetsV2] Decoy v2: it runs, strafes, fakes fire and pops (health = decoy HP; GADGETS_V2.md)
	runSpeed: number?, -- studs/s on the run leg
	strafeSpeed: number?, -- studs/s on strafe legs
	runDistance: number?, -- first leg, along the aim (+-runSpreadDegrees)
	runSpreadDegrees: number?,
	strafeLegs: { number }?, -- strafe distances after the run; the sign alternates the side
	pathPause: number?, -- seconds of stop between legs
	fireRange: number?, -- fakes fire at the nearest visible enemy within this
	fireBurstMin: number?,
	fireBurstMax: number?,
	fireGapMin: number?, -- seconds between bursts
	fireGapMax: number?,
	missMin: number?, -- studs the fake shots pass beside the target
	missMax: number?,
	popMarkSeconds: number?, -- enemies who shot it (and enemies near it) are marked this long on pop
	popBlindSeconds: number?, -- players who shot it get a screen flash this long on pop
	popRadius: number?, -- enemies in sight within this are marked on pop
	twinLevel: number?, -- from this player level a second decoy forms beside the first
	twinOffset: number?, -- studs to the side of the first
	teamTint: Color3?, -- the owner's team sees the decoy with this subtle tint
	-- Ghost module (cloak). Server: duration, cooldown, fireGrace, bot numbers. Client (CloakFx): the rest.
	activateSeconds: number?, -- activation ripple before the cloak is full
	fireGrace: number?, -- seconds after a shot / swing before the cloak breaks
	decloakSeconds: number?, -- decloak glitch before the body is fully visible again
	friendlyTransparency: number?, -- how teammates see a cloaked player (plus a blue tint)
	enemyMinVisible: number?, -- 0..1 opacity enemies see far away and standing still (never quite 0)
	enemyMaxVisible: number?, -- 0..1 opacity of the shimmer when close or moving fast
	shimmerNear: number?, -- studs: full shimmer this close to the viewer
	shimmerFar: number?, -- studs: no proximity shimmer beyond this
	shimmerSpeedMin: number?, -- studs/s: horizontal speed where movement shimmer starts
	shimmerSpeedMax: number?, -- studs/s: full movement shimmer
	footstepVolume: number?, -- footstep / landing volume scale while cloaked
	holoColor: Color3?, -- refraction / hologram tint
	revealRange: number?, -- bots notice a cloaked enemy only this close
	revealRangeMoving: number?, -- ... or this close when it moves faster than shimmerSpeedMin
	botAimErrorScale: number?, -- bot aim error multiplier against a cloaked target
	-- Field medkit (HealthSystem does the healing)
	healAmount: number?, -- HP restored by one full use
	healSeconds: number?, -- the heal runs over this long; damage interrupts it
	charges: number?, -- charges per life (reset on every spawn)
	-- Recon Pulse (wrist sonar; range = cone length)
	coneDegrees: number?, -- half-angle of the sonar cone around the look direction
	waveSpeed: number?, -- studs per second the wave front travels (marks land as it passes)
	revealSeconds: number?, -- how long a revealed enemy stays outlined for the user's team
	deviceSeconds: number?, -- the worn device stays this long after a use
	-- Kinetic Barrier (health = shield HP, duration = lifetime)
	barrierSize: Vector3?, -- width, height, thickness in studs
	placeDistance: number?, -- studs ahead of the player the wall stands (stepping back to minRange)
	-- EMP Overcharge
	throwSpeed: number?, -- launch speed along the look, studs per second
	throwLift: number?, -- extra upward launch speed
	fuseSeconds: number?, -- longest flight before it lands where it is
	windupSeconds: number?, -- crackle on the ground before the burst
	radius: number?, -- dome radius
	disableSeconds: number?, -- enemies inside lose gadgets and powers this long
	blurSeconds: number?, -- their screen and HUD blur this long
	damage: number?, -- burst damage to each enemy inside (0 = none)
	barrierDamage: number?, -- damage to enemy barriers inside
	-- Warp Grapple (range / minRange = tether reach)
	zipSpeed: number?, -- studs per second along the zip path
	zipMinSeconds: number?,
	zipMaxSeconds: number?,
	ledgeReach: number?, -- a wall hit this close below a ledge pulls up onto it
	dropMax: number?, -- a wall hit lands on the floor below it if that floor is within this
	snapGrace: number?, -- server moves the body itself if the client hasn't zipped by then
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
		gunDamage = 12,
		gunHeadMultiplier = 1.5,
		gunRate = 7,
		gunRange = 220,
		gunAmmo = 40,
		grenades = 2,
		grenadeInterval = 1.0,
		grenadeSpeed = 60,
		grenadeFuse = 2.5,
		grenadeDamage = 85,
		grenadeRadius = 11,
		grenadeMinFalloff = 0.25,
		grenadeBreach = 200,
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
		-- [GadgetsV2] Decoy v2 (hitsToDissipate above is unused now: it has health instead)
		health = 100,
		runSpeed = 13,
		strafeSpeed = 7.5,
		runDistance = 10,
		runSpreadDegrees = 20,
		strafeLegs = { 5, -4, 3.5, -4 },
		pathPause = 0.22,
		fireRange = 90,
		fireBurstMin = 3,
		fireBurstMax = 5,
		fireGapMin = 0.45,
		fireGapMax = 1.1,
		missMin = 1.8,
		missMax = 3.2,
		popMarkSeconds = 3,
		popBlindSeconds = 0.8,
		popRadius = 30,
		twinLevel = 15,
		twinOffset = 3,
		teamTint = Color3.fromRGB(70, 150, 255),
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
		duration = 8, -- after the activation ripple; [GadgetsV2] the live value scales with level + upgrades (GadgetUpgrades)
		activateSeconds = 0.35,
		fireGrace = 0.2,
		decloakSeconds = 0.35,
		friendlyTransparency = 0.55,
		enemyMinVisible = 0.03,
		enemyMaxVisible = 0.16,
		shimmerNear = 8,
		shimmerFar = 22,
		shimmerSpeedMin = 12,
		shimmerSpeedMax = 22,
		footstepVolume = 0.25,
		holoColor = Color3.fromRGB(90, 180, 255),
		revealRange = 9,
		revealRangeMoving = 15,
		botAimErrorScale = 3,
		-- Worn on the left of the chest, facing forward.
		mountPart = "UpperTorso",
		mountOffset = CFrame.new(-0.5, 0.15, -0.5),
		proxySize = Vector3.new(0.6, 0.62, 0.27),
		glowColor = Color3.fromRGB(47, 140, 255),
	},
	field_medkit = {
		id = "field_medkit",
		displayName = "Field Medkit",
		short = "MEDKIT",
		asset = "field_medkit",
		icon = "medkit",
		cooldown = 0, -- limited by charges, not by a clock
		healAmount = 25,
		healSeconds = 2,
		charges = 1,
		-- Held open at chest height while it heals (the Grip is the middle of the pouch's underside).
		mountPart = "UpperTorso",
		mountOffset = CFrame.new(0, -0.6, -0.78),
		proxySize = Vector3.new(0.87, 0.69, 0.44),
		glowColor = Color3.fromRGB(80, 230, 150),
	},
	-- Compendium set (owner reference "Complete Arsenal & Ability Compendium"; docs/blackline/GADGETS_V2.md).
	recon_pulse = {
		id = "recon_pulse",
		displayName = "Recon Pulse",
		short = "SONAR",
		asset = "recon_pulse",
		icon = "sonar",
		cooldown = 22,
		range = 40,
		coneDegrees = 50,
		waveSpeed = 55,
		revealSeconds = 4,
		deviceSeconds = 1.2,
		-- Worn on the left wrist, dial facing out.
		mountPart = "LeftLowerArm",
		mountOffset = CFrame.new(0, -0.3, 0) * CFrame.Angles(0, math.pi / 2, 0),
		proxySize = Vector3.new(0.5, 0.3, 0.3),
		glowColor = Color3.fromRGB(255, 140, 40),
	},
	kinetic_barrier = {
		id = "kinetic_barrier",
		displayName = "Kinetic Barrier",
		short = "SHIELD",
		asset = "kinetic_barrier",
		icon = "shield",
		cooldown = 30,
		duration = 10,
		health = 400,
		barrierSize = Vector3.new(8, 7, 0.6),
		placeDistance = 4,
		minRange = 2,
		formSeconds = 0.35,
		fadeSeconds = 0.5,
		glowColor = Color3.fromRGB(255, 140, 40),
	},
	emp_overcharge = {
		id = "emp_overcharge",
		displayName = "EMP Overcharge",
		short = "EMP",
		asset = "emp_overcharge",
		icon = "emp",
		cooldown = 35,
		throwSpeed = 55,
		throwLift = 8,
		fuseSeconds = 1.6,
		windupSeconds = 0.8,
		radius = 14,
		disableSeconds = 5,
		blurSeconds = 1.5,
		damage = 10,
		barrierDamage = 150,
		glowColor = Color3.fromRGB(90, 170, 255),
	},
	warp_grapple = {
		id = "warp_grapple",
		displayName = "Warp Grapple",
		short = "GRAPPLE",
		asset = "warp_grapple",
		icon = "grapple",
		cooldown = 14,
		range = 45,
		minRange = 5,
		zipSpeed = 80,
		zipMinSeconds = 0.25,
		zipMaxSeconds = 0.55,
		ledgeReach = 4,
		dropMax = 16,
		snapGrace = 0.5,
		deviceSeconds = 0.4,
		-- Worn on the right forearm, emitter forward.
		mountPart = "RightLowerArm",
		mountOffset = CFrame.new(0, -0.25, -0.2),
		proxySize = Vector3.new(0.4, 0.3, 0.55),
		glowColor = Color3.fromRGB(170, 90, 255),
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
Gadgets.GHOST_UNTIL = "GhostUntil" -- pulled back to the end time when the cloak breaks early
Gadgets.GHOST_BROKEN = "GhostBroken" -- server time of an early end (shot, damage, power, gadget)
-- CollectionService tag on decoy holograms (Model attributes: OwnerId, Team, BornAt, EndsAt,
-- DissipatedAt once it starts to fade).
Gadgets.DECOY_TAG = "BlacklineDecoy"
-- Name of a worn device model inside a character.
Gadgets.DEVICE_PREFIX = "BlacklineGadget_"
-- Field medkit attributes written by HealthSystem (server time). MedkitCharges is on the Player;
-- the heal attributes are on the character.
Gadgets.MEDKIT_ID = "field_medkit"
Gadgets.MEDKIT_CHARGES = "MedkitCharges"
Gadgets.HEAL_START = "HealStart"
Gadgets.HEAL_UNTIL = "HealUntil" -- pulled back to the stop time when a heal ends early
Gadgets.HEAL_AMOUNT = "HealAmount" -- whole HP actually restored by the current / last heal
Gadgets.HEAL_BROKEN = "HealBroken" -- set when damage interrupted the heal
-- Recon Pulse: character attributes on the user (server time, unit look) so every client draws the
-- wave. Revealed enemies get SpottedUntil / SpottedTeam like drone marks.
Gadgets.RECON_AT = "ReconPulseAt"
Gadgets.RECON_DIR = "ReconPulseDir"
-- Kinetic Barrier: CollectionService tag on the barrier Model (attributes OwnerId, Team, Health,
-- MaxHealth, BornAt, EndsAt, EndedAt, Shattered). Its "Shield" part is in this collision group.
Gadgets.BARRIER_TAG = "BlacklineBarrier"
Gadgets.BARRIER_GROUP = "BlacklineBarrier"
-- EMP Overcharge: tag on the thrown charge (attributes OwnerId, Team, LandedAt, BurstAt, BurstedAt,
-- Radius). Enemies caught get EmpStart / EmpUntil (server time) on their character.
Gadgets.EMP_TAG = "BlacklineEmp"
Gadgets.EMP_START = "EmpStart"
Gadgets.EMP_UNTIL = "EmpUntil"
-- Warp Grapple: character attributes (server time / world points). The owning client drives the
-- zip From -> Via -> To between GrappleStart and GrappleUntil; Anchor is where the tether hit.
Gadgets.GRAPPLE_START = "GrappleStart"
Gadgets.GRAPPLE_UNTIL = "GrappleUntil"
Gadgets.GRAPPLE_FROM = "GrappleFrom"
Gadgets.GRAPPLE_VIA = "GrappleVia"
Gadgets.GRAPPLE_TO = "GrappleTo"
Gadgets.GRAPPLE_ANCHOR = "GrappleAnchor"

-- True while an EMP disables this character's gadgets and powers (`now` is server time).
function Gadgets.empActive(character: Instance?, now: number): boolean
	if character == nil then
		return false
	end
	local untilAt = character:GetAttribute(Gadgets.EMP_UNTIL)
	return typeof(untilAt) == "number" and untilAt > now
end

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

-- Medkit charges left this life (0 when the attribute is missing or junk).
function Gadgets.medkitCharges(player: Player): number
	local value = player:GetAttribute(Gadgets.MEDKIT_CHARGES)
	if typeof(value) == "number" and value == value and value > 0 and value < math.huge then
		return math.floor(value)
	end
	return 0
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

-- Held gadget (slot 4 prepared) -----------------------------------------------------------------

-- The longest side of a gadget in hand, studs at character scale (the drone is folded small).
local HELD_SIZE = 1.1
local PROXY_SIZE = Vector3.new(0.6, 0.45, 0.5)

local function prepareHeldPart(part: BasePart)
	part.Anchored = false
	part.CanCollide = false
	part.CanQuery = false -- never blocks or receives shots
	part.CanTouch = false
	part.Massless = true
	part.CastShadow = false
end

export type Held = {
	model: Model,
	handle: BasePart, -- invisible root on the Grip
	grip: Attachment?, -- hand target (the rig's Grip socket)
	fit: number, -- ScaleTo factor that brings the longest side to HELD_SIZE (callers multiply it in)
}

-- Builds the in-hand model for a gadget: its RigBuilder rig when one can be built (imported mesh),
-- else a small proxy box in the gadget's glow colour. Not parented; the caller places it.
function Gadgets.buildHeld(id: string): Held
	local def = defs[id]
	local asset = if def then def.asset else id
	local built: RigBuilder.Built? = nil
	if RigBuilder.rigFor(asset) ~= nil then
		local ok, result = pcall(RigBuilder.build, asset)
		if ok then
			built = result
		end
	end
	if built then
		local size = built.model:GetExtentsSize()
		local longest = math.max(size.X, size.Y, size.Z)
		return {
			model = built.model,
			handle = built.handle,
			grip = built.sockets.Grip,
			fit = if longest > HELD_SIZE then HELD_SIZE / longest else 1,
		}
	end
	local model = Instance.new("Model")
	model.Name = asset
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Size = Vector3.new(0.2, 0.2, 0.2)
	handle.Transparency = 1
	handle.CFrame = CFrame.identity
	prepareHeldPart(handle)
	handle.Parent = model
	model.PrimaryPart = handle
	local size = if def and def.proxySize then def.proxySize else PROXY_SIZE
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = size
	body.Color = Color3.fromRGB(43, 45, 49)
	body.Material = Enum.Material.SmoothPlastic
	body.CFrame = CFrame.new(0, size.Y * 0.1, -size.Z * 0.35)
	prepareHeldPart(body)
	local weld = Instance.new("WeldConstraint")
	weld.Part0 = handle
	weld.Part1 = body
	weld.Parent = body
	body.Parent = model
	local glow = Instance.new("Part")
	glow.Name = "Glow"
	glow.Size = Vector3.new(size.X * 0.7, 0.06, 0.06)
	glow.Color = if def and def.glowColor then def.glowColor else Color3.fromRGB(63, 208, 224)
	glow.Material = Enum.Material.Neon
	glow.CFrame = body.CFrame * CFrame.new(0, size.Y * 0.2, -size.Z / 2 - 0.02)
	prepareHeldPart(glow)
	local glowWeld = Instance.new("WeldConstraint")
	glowWeld.Part0 = handle
	glowWeld.Part1 = glow
	glowWeld.Parent = glow
	glow.Parent = model
	local grip = Instance.new("Attachment")
	grip.Name = "Grip"
	grip.Parent = handle
	return { model = model, handle = handle, grip = grip, fit = 1 }
end

-- Third-person hold of a prepared gadget, relative to the UpperTorso (like a sidearm, a little
-- lower): a pivot on the shoulder line, the aim pitch, then the gadget out in front.
function Gadgets.worldHoldC0(pitch: number): CFrame
	return CFrame.new(0, 0.5, 0) * CFrame.Angles(pitch, 0, 0) * CFrame.new(0.2, -0.45, -1.25)
end

-- First-person pose of a prepared gadget: where the Grip sits relative to the camera, studs
-- before Config.Viewmodel.Scale (the same space as Registry hipOffset).
Gadgets.HeldHipOffset = Vector3.new(0.72, -0.82, -1.85)
Gadgets.HeldEquipSeconds = 0.3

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
