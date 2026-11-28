--!strict
-- BLACKLINE gadgets: data for the tactical and utility slots. The server owns every use
-- (GadgetSystem); clients only animate rigs and draw effects (GadgetController).
-- Numbers come from the reference sheets: Recon Drone 12 s / 30 s cooldown.

export type Def = {
	id: string,
	displayName: string,
	short: string, -- HUD label
	asset: string,
	key: Enum.KeyCode, -- keyboard
	padKey: Enum.KeyCode, -- gamepad
	cooldown: number,
	-- Recon drone
	duration: number?,
	rise: number?, -- studs above the deploy point
	speed: number?, -- cruise studs per second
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
		duration = 12,
		rise = 9,
		speed = 16,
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
		key = Enum.KeyCode.B,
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
