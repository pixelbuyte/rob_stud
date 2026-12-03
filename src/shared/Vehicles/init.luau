--!strict
-- BLACKLINE vehicles: tuning for the NIGHTSHIFT combat bike (docs/blackline/NIGHTSHIFT_BIKE_SPEC.md).
-- Studs and seconds. The server (VehicleSystem) enforces every limit; the rider's client predicts with
-- the same numbers so an honest rider is rarely corrected.

export type BikeDef = {
	id: string,
	displayName: string,
	-- driving
	maxSpeed: number, -- studs/s forward
	reverseSpeed: number,
	accel: number, -- studs/s^2 under throttle
	brake: number, -- studs/s^2 when braking against the motion
	drag: number, -- studs/s^2 coasting
	turnRate: number, -- radians/s at full steer and speed
	stepHeight: number, -- highest kerb it climbs
	radius: number, -- collision sphere (sweeps at hull height)
	hullHeight: number, -- sweep height above the ground point
	-- durability
	health: number,
	respawnSeconds: number,
	explodeRadius: number,
	explodeRiderDamage: number,
	-- rider armor (only while riding; what is left carries over to the next ride in the same life)
	riderArmor: number,
	-- side gun pods
	gunDamage: number,
	gunHeadMultiplier: number,
	gunRate: number, -- shots per second (both pods together, alternating)
	gunRange: number,
	gunConeDegrees: number, -- half-angle around the bike's forward the pods can aim
	heatMax: number, -- shots before the pods overheat
	heatRegen: number, -- shots per second recovered
	heatDelay: number, -- seconds after the last shot before recovery starts
	-- ramming
	ramMinSpeed: number,
	ramDamagePerSpeed: number,
	ramMinDamage: number,
	ramMaxDamage: number,
	ramRadius: number,
	ramCooldown: number, -- per victim
}

local Vehicles = {}

Vehicles.BIKE_TAG = "BlacklineBike"
Vehicles.ARMOR_ATTR = "Armor"
Vehicles.ARMOR_MAX_ATTR = "ArmorMax"

Vehicles.Nightshift = {
	id = "nightshift",
	displayName = "NIGHTSHIFT",
	maxSpeed = 58,
	reverseSpeed = 14,
	accel = 30,
	brake = 55,
	drag = 9,
	turnRate = 2.3,
	stepHeight = 2.6,
	radius = 1.15,
	hullHeight = 1.9,
	health = 350,
	respawnSeconds = 20,
	explodeRadius = 9,
	explodeRiderDamage = 30,
	riderArmor = 60,
	gunDamage = 14,
	gunHeadMultiplier = 1.5,
	gunRate = 8,
	gunRange = 260,
	gunConeDegrees = 40,
	heatMax = 50,
	heatRegen = 9,
	heatDelay = 0.9,
	ramMinSpeed = 20,
	ramDamagePerSpeed = 1.7,
	ramMinDamage = 30,
	ramMaxDamage = 110,
	ramRadius = 3.4,
	ramCooldown = 0.9,
} :: BikeDef

-- Damage for a ram at `speed` studs/s (0 below the minimum speed).
function Vehicles.ramDamage(def: BikeDef, speed: number): number
	if speed < def.ramMinSpeed then
		return 0
	end
	return math.clamp(speed * def.ramDamagePerSpeed, def.ramMinDamage, def.ramMaxDamage)
end

-- "Intact" | "Used" | "Depleted" for the rider armor plates (sheet: accent on / chip + pulse / off).
function Vehicles.armorState(armor: number?, max: number?): string
	if typeof(armor) ~= "number" or armor <= 0 then
		return "Depleted"
	end
	local full = if typeof(max) == "number" and max > 0 then max else 60
	return if armor / full > 0.66 then "Intact" else "Used"
end

return Vehicles
