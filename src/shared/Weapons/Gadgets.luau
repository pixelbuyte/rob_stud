--!strict
-- BLACKLINE gadgets: data for the tactical and utility slots. The server owns every use
-- (GadgetSystem); clients only animate rigs and draw effects (GadgetController).
-- Numbers come from the reference sheets (drone cooldown 30 s). The piloted drone gets a longer
-- battery than the sheet's 12 s so there is time to fly and look around.

export type Def = {
	id: string,
	displayName: string,
	short: string, -- HUD label
	asset: string,
	key: Enum.KeyCode, -- keyboard
	padKey: Enum.KeyCode, -- gamepad
	cooldown: number,
	-- Recon drone
	duration: number?, -- battery seconds
	speed: number?, -- horizontal studs per second
	climb: number?, -- vertical studs per second
	range: number?, -- max studs from the pilot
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
}

local Gadgets = {}

local defs: { [string]: Def } = {
	recon_drone = {
		id = "recon_drone",
		displayName = "Recon Drone",
		short = "DRONE",
		asset = "recon_drone",
		key = Enum.KeyCode.G,
		padKey = Enum.KeyCode.DPadLeft,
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
		key = Enum.KeyCode.Q,
		padKey = Enum.KeyCode.DPadRight,
		cooldown = 20,
		placeRange = 8,
		armSeconds = 2.5,
		breachDamage = 1000,
		breachRadius = 5,
	},
}

Gadgets.Loadout = { "recon_drone", "breach_charge" }

function Gadgets.get(id: string): Def?
	return defs[id]
end

function Gadgets.all(): { [string]: Def }
	return defs
end

-- Player attribute holding the server time when the gadget is ready again.
function Gadgets.readyAttribute(id: string): string
	return "GadgetReady_" .. id
end

return Gadgets
