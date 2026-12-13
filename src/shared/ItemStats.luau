--!strict
-- [Creator] Exact item numbers for the shop STATS pop-up (D18, docs/blackline/CREATOR_MODE.md 4.9).
-- Pure: it requires only shared data modules (Config, Weapons.Registry / Powers / Gadgets,
-- PortWildlife, CreatorConfig, CreatorCatalog), uses no services and creates no Instances, so the
-- numbers it prints are the numbers the server plays with and a Lune smoke test can load it.
--   * Weapons: damage, headshot multiplier, fire rate, magazine (after the Config.Ammo override),
--     reserve, reload, range with falloff, time to kill a CreatorConfig.Stats.TtkHealth target,
--     mobility.
--   * Melee: damage, swing speed, reach, time to kill, mobility and the melee power (Powers).
--   * Gadgets: cooldown, duration, charges and every other number the def carries.
--   * Companions: role, kit, health, lives, respawn, level upgrades and each ability's numbers, read
--     from PortWildlife with the same keys PortWildlifeSystem uses.
--   * Creator items: the stat lines of their CreatorCatalog entry, plus how to trigger them.
-- Bars are 0..1 against CreatorConfig.Stats (clamped 0.04..1, like Progression.statBars).

local Shared = script.Parent
local Config = require(Shared.Config)
local Registry = require(Shared.Weapons.Registry)
local Powers = require(Shared.Weapons.Powers)
local Gadgets = require(Shared.Weapons.Gadgets)
local PortWildlife = require(Shared.PortWildlife)
local CreatorConfig = require(Shared.CreatorConfig)
local CreatorCatalog = require(Shared.CreatorCatalog)

export type Line = { label: string, value: string, bar: number? }
export type Section = { title: string, lines: { Line } }
export type Kind = "Weapon" | "Melee" | "Gadget" | "Companion" | "Creator"
export type Stats = { id: string, kind: Kind, name: string, sections: { Section } }

local ItemStats = {}

local SCALE = CreatorConfig.Stats
local STUDS_PER_METER = Config.Scale.StudsPerMeter
local WALK_SPEED = Config.Match.WalkSpeed
local MAX_ID_LENGTH = 64

-- Companion role and kit lines, as the Storefront shows them (presentation text, not tuning).
local COMPANION_ROLE: { [string]: string } = {
	Aerie = "SKY SCOUT",
	Buoy = "RECON",
	Brineback = "AREA CONTROL",
	Cairn = "PURSUIT",
	Frostfang = "HUNTER",
	Anubis = "SENTINEL",
}
local COMPANION_KIT: { [string]: string } = {
	Aerie = "Ride / Sky Sight / Slam",
	Buoy = "Radar / Wall Climb / Rope",
	Brineback = "Venom / Crystal Stomp / Death Cloud",
	Cairn = "Charge / Horn Strike / Violet Gaze",
	Frostfang = "Moon Howl / Shadow Pounce / Frost Fang",
	Anubis = "Pulse Scan / EMP Bite / Judgment Beam",
}

-- Short key names for the CONTROLS section of creator items.
local KEY_NAMES: { [string]: string } = {
	MouseButton1 = "LMB",
	MouseButton2 = "RMB",
	Backquote = "`",
	LeftControl = "CTRL",
	Equals = "=",
	Minus = "-",
	Space = "SPACE",
	One = "1",
	Two = "2",
	Three = "3",
	Four = "4",
	Five = "5",
	Six = "6",
	Seven = "7",
	Eight = "8",
	Nine = "9",
	Zero = "0",
}

----------------------------------------------------------------------------------------------------
-- Formatting

local function finite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

-- 21 -> "21", 2.1 -> "2.1", 0.25 -> "0.25", 17.85 -> "17.85" (at most two decimals, no trailing zeros).
local function num(value: number): string
	if not finite(value) then
		return "-"
	end
	if math.abs(value - math.round(value)) < 1e-6 then
		return string.format("%d", math.round(value))
	end
	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return text
end

local function seconds(value: number): string
	return num(value) .. " s"
end

local function meters(studs: number): string
	local m = studs / STUDS_PER_METER
	if m < 10 then
		return string.format("%.1f m", m)
	end
	return string.format("%d m", math.round(m))
end

-- 0..1 bar, clamped 0.04..1 (NaN -> 0); nil stays nil.
local function bar(value: number?): number?
	if value == nil then
		return nil
	end
	if value ~= value then
		return 0
	end
	return math.clamp(value, 0.04, 1)
end

local function line(label: string, value: string, fill: number?): Line
	return { label = label, value = value, bar = bar(fill) }
end

----------------------------------------------------------------------------------------------------
-- Shared numbers

-- Lowest and highest walk-speed multiplier over every Registry def (the mobility bar's span).
local moveLow, moveHigh = math.huge, -math.huge
for _, def in Registry.all() do
	if finite(def.moveSpeed) then
		moveLow = math.min(moveLow, def.moveSpeed)
		moveHigh = math.max(moveHigh, def.moveSpeed)
	end
end

local function mobilityLine(def: any): Line
	local speed: number = if finite(def.moveSpeed) then def.moveSpeed else 1
	local span = moveHigh - moveLow
	local fill = if span > 1e-6 then (speed - moveLow) / span else 1
	return line("MOBILITY", string.format("x%.2f (%.1f studs/s)", speed, speed * WALK_SPEED), fill)
end

local function cleanHealth(health: number?): number
	if health ~= nil and finite(health) and health > 0 then
		return health
	end
	return SCALE.TtkHealth
end

--- ItemStats.ttk(def, health): (shots or swings, seconds) to take `health` at close range with body
--- hits. Firearms add a reload for every magazine the kill needs beyond the first. Never-killing
--- defs return (math.huge, math.huge).
function ItemStats.ttk(def: any, health: number): (number, number)
	local hp = cleanHealth(health)
	local melee = def.melee
	if def.fireMode == "Melee" and typeof(melee) == "table" then
		local damage: number = def.damage
		if not finite(damage) or damage <= 0 or not finite(melee.swingSeconds) then
			return math.huge, math.huge
		end
		local hits = math.ceil(hp / damage)
		return hits, (hits - 1) * melee.swingSeconds
	end
	local perShot = def.damage * math.max(def.pellets or 1, 1)
	if not finite(perShot) or perShot <= 0 or not finite(def.rpm) or def.rpm <= 0 then
		return math.huge, math.huge
	end
	local shots = math.ceil(hp / perShot)
	local time = (shots - 1) * 60 / def.rpm
	local magazine: number = def.magazine
	if finite(magazine) and magazine > 0 and shots > magazine then
		time += def.reloadSeconds * math.floor((shots - 1) / magazine)
	end
	return shots, time
end

local function ttkLine(def: any, unit: string): Line
	local health = SCALE.TtkHealth
	local count, time = ItemStats.ttk(def, health)
	local label = "TTK VS " .. num(health) .. " HP"
	if not finite(count) then
		return line(label, "-", 0)
	end
	local units = if count == 1 then unit else unit .. "s"
	return line(label, string.format("%d %s / %.2f s", count, units, time), 1 - time / SCALE.Ttk)
end

----------------------------------------------------------------------------------------------------
-- Weapons and melee

--- ItemStats.weapon(def): a firearm's card (a melee def is passed on to ItemStats.melee).
function ItemStats.weapon(def: any): Stats
	if def.fireMode == "Melee" then
		return ItemStats.melee(def)
	end
	local pellets = math.max(def.pellets or 1, 1)
	local perShot = def.damage * pellets
	local damageText = if pellets > 1 then num(def.damage) .. " x " .. num(pellets) else num(def.damage)
	local reserve = if Registry.unlimitedReserve() then "INF" else num(Registry.reserveOf(def))
	local falloff = string.format(
		"%s full, %d%% at %s",
		meters(def.falloffStart),
		math.round(def.falloffMin * 100),
		meters(def.falloffEnd)
	)
	return {
		id = def.id,
		kind = "Weapon",
		name = def.displayName,
		sections = {
			{
				title = "DAMAGE",
				lines = {
					line("DAMAGE", damageText, perShot / SCALE.Damage),
					line("HEADSHOT", "x" .. num(def.headMultiplier), def.headMultiplier / SCALE.HeadMax),
					line("FIRE RATE", num(def.rpm) .. " RPM", def.rpm / SCALE.FireRate),
					ttkLine(def, "shot"),
				},
			},
			{
				title = "HANDLING",
				lines = {
					line("MAGAZINE", num(def.magazine), def.magazine / SCALE.Magazine),
					line("RESERVE", reserve),
					line("RELOAD", string.format("%.1f s", def.reloadSeconds), 1 - def.reloadSeconds / SCALE.Reload),
					line("RANGE", falloff, def.range / SCALE.Range),
					mobilityLine(def),
				},
			},
		},
	}
end

local function powerSection(power: Powers.PowerDef): Section
	local lines: { Line } = { line("POWER", power.displayName) }
	local damage = num(power.damage)
	if power.damageEdge then
		damage = num(power.damage) .. " -> " .. num(power.damageEdge) .. " at the edge"
	elseif power.shape == "Line" and power.pulses then
		damage = num(power.damage) .. " x " .. num(power.pulses) .. " pulses"
	end
	table.insert(lines, line("DAMAGE", damage))
	table.insert(lines, line("COOLDOWN", seconds(power.cooldown)))
	if power.shape == "Circle" and power.radius then
		table.insert(lines, line("RADIUS", string.format("%s m (%s studs)", num(power.radius), num(math.round(Powers.studs(power.radius))))))
	elseif power.shape == "Dash" and power.length then
		table.insert(lines, line("DASH", string.format("%s m (%s studs)", num(power.length), num(math.round(Powers.studs(power.length))))))
	elseif power.shape == "Line" and power.length then
		local area = string.format("%s m", num(power.length))
		if power.pulseRadius then
			area ..= string.format(", r %s m each", num(power.pulseRadius))
		end
		table.insert(lines, line("LENGTH", area))
	end
	if power.slowFactor and power.slowSeconds then
		table.insert(lines, line("SLOW", string.format("%d%% for %s", math.round((1 - power.slowFactor) * 100), seconds(power.slowSeconds))))
	end
	if power.dashSeconds then
		table.insert(lines, line("INVULNERABLE", seconds(power.dashSeconds)))
	end
	return { title = "POWER", lines = lines }
end

--- ItemStats.melee(def): a melee weapon's card, with its power when it has one.
function ItemStats.melee(def: any): Stats
	local melee = def.melee
	local swingSeconds: number = if typeof(melee) == "table" then melee.swingSeconds else 0
	local reach: number = if typeof(melee) == "table" then melee.range else def.range
	local swings = if swingSeconds > 0 then 60 / swingSeconds else 0
	local sections: { Section } = {
		{
			title = "MELEE",
			lines = {
				line("DAMAGE", num(def.damage), def.damage / SCALE.Damage),
				line("SWING SPEED", string.format("%d / min", math.round(swings)), swings / SCALE.SwingRate),
				line("REACH", num(reach) .. " studs", reach / SCALE.Reach),
				ttkLine(def, "hit"),
				mobilityLine(def),
			},
		},
	}
	local power = Powers.forWeapon(def.id)
	if power then
		table.insert(sections, powerSection(power))
	end
	return { id = def.id, kind = "Melee", name = def.displayName, sections = sections }
end

----------------------------------------------------------------------------------------------------
-- Gadgets

--- ItemStats.gadget(def): cooldown, duration, charges and every other number the def carries.
function ItemStats.gadget(def: any): Stats
	local lines: { Line } = {}
	local cooldown: number = def.cooldown or 0
	if cooldown <= 0 and def.charges then
		table.insert(lines, line("COOLDOWN", "charges only"))
	else
		table.insert(lines, line("COOLDOWN", seconds(cooldown)))
	end
	if def.duration then
		table.insert(lines, line("DURATION", seconds(def.duration)))
	end
	if def.charges then
		table.insert(lines, line("CHARGES", num(def.charges) .. " per life"))
	end
	if def.healAmount then
		local over = if def.healSeconds then " over " .. seconds(def.healSeconds) else ""
		table.insert(lines, line("HEAL", num(def.healAmount) .. " HP" .. over))
	end
	if def.range then
		table.insert(lines, line("RANGE", num(def.range) .. " studs"))
	end
	if def.radius then
		table.insert(lines, line("RADIUS", num(def.radius) .. " studs"))
	end
	if def.damage then
		table.insert(lines, line("DAMAGE", num(def.damage)))
	end
	if def.breachDamage then
		local radius = if def.breachRadius then ", r " .. num(def.breachRadius) .. " studs" else ""
		table.insert(lines, line("BREACH", num(def.breachDamage) .. radius))
	end
	if def.health then
		table.insert(lines, line("HEALTH", num(def.health)))
	end
	if def.revealSeconds then
		table.insert(lines, line("REVEAL", seconds(def.revealSeconds)))
	end
	if def.disableSeconds then
		table.insert(lines, line("DISABLE", seconds(def.disableSeconds)))
	end
	return { id = def.id, kind = "Gadget", name = def.displayName, sections = { { title = "GADGET", lines = lines } } }
end

----------------------------------------------------------------------------------------------------
-- Companions (PortWildlife keys, checked against PortWildlifeSystem.luau)

local function companionName(name: string): string?
	if typeof(name) ~= "string" then
		return nil
	end
	local wanted = string.lower(name)
	for _, known in PortWildlife.Names do
		if string.lower(known) == wanted then
			return known
		end
	end
	return nil
end

local function abilityLines(name: string): { Line }
	local w = PortWildlife
	if name == "Aerie" then
		return {
			line("SLAM", string.format("%s dmg, lifts %s studs over %s, catch r %s", num(w.SlamDamage), num(w.LiftHeight), seconds(w.LiftTime), num(w.CatchRadius))),
			line("SKY SIGHT", string.format("marks within %s studs every %s", num(w.Vision), seconds(w.ScanPeriod))),
			line("FLIGHT", string.format("%s in the air, %s rest", seconds(w.FlightSeconds), seconds(w.RestSeconds))),
			line("SKY LIGHTNING", string.format("rings clamp %d within %s, bolt after %s, every %s", Config.CompanionSkills.SkyMaxTargets, num(Config.CompanionSkills.SkyRange), seconds(Config.CompanionSkills.SkyTelegraphSeconds), seconds(Config.CompanionSkills.SkyCooldown))),
		}
	elseif name == "Buoy" then
		return {
			line("RADAR", string.format("r %s studs every %s, shows %s", num(w.Radius), seconds(w.ScanPeriod), seconds(w.ScanDuration))),
			line("WALL CLIMB", seconds(w.ClimbTime)),
			line("ROPE", seconds(w.RopeTime) .. " up"),
		}
	elseif name == "Brineback" then
		return {
			line("VENOM", string.format("%s dmg every %s, r %s", num(w.PoisonDamage), seconds(w.PoisonInterval), num(w.PoisonRadius))),
			line("CRYSTAL STOMP", string.format("%s dmg, r %s, every %s", num(w.StompDamage), num(w.StompRadius), seconds(w.StompCooldown))),
			line("DEATH CLOUD", string.format("%s dmg, r %s", num(w.DeathDamage), num(w.DeathRadius))),
		}
	elseif name == "Cairn" then
		return {
			line("CHARGE", string.format("%s studs/s, r %s", num(w.ChargeSpeed), num(w.ChargeRadius))),
			line("BITE", string.format("%s dmg, reach %s, every %s", num(w.Bite), num(w.BiteRange), seconds(w.Cooldown))),
			line("HORN STRIKE", string.format("+%s dmg from level 2", num(w.HornDamage))),
			line("VIOLET GAZE", string.format("%s dmg, %s studs, every %s", num(w.GazeDamage), num(w.GazeRange), seconds(w.GazeCooldown))),
		}
	elseif name == "Frostfang" then
		local sk = Config.CompanionSkills
		return {
			line("MOON HOWL", string.format("reveals r %s for %s, allies +%d%% speed %s, every %s", num(sk.MoonHowlRadius), seconds(sk.MoonHowlRevealSeconds), math.round((sk.MoonHowlHaste - 1) * 100), seconds(sk.MoonHowlHasteSeconds), seconds(sk.MoonHowlCooldown))),
			line("SHADOW POUNCE", string.format("%s dmg, pins %s, %s studs, every %s", num(sk.PounceDamage), seconds(sk.PouncePinSeconds), num(sk.PounceRange), seconds(sk.PounceCooldown))),
			line("FROST FANG", string.format("%s dmg, %d%% slow %s, every %s", num(sk.FrostFangDamage), math.round((1 - sk.FrostFangSlow) * 100), seconds(sk.FrostFangSlowSeconds), seconds(sk.FrostFangCooldown))),
		}
	elseif name == "Anubis" then
		local sk = Config.CompanionSkills
		return {
			line("PULSE SCAN", string.format("reveals r %s through walls for %s, every %s", num(sk.PulseScanRadius), seconds(sk.PulseScanSeconds), seconds(sk.PulseScanCooldown))),
			line("EMP BITE", string.format("%s dmg, gadgets and skills off %s, every %s", num(sk.EmpBiteDamage), seconds(sk.EmpBiteSeconds), seconds(sk.EmpBiteCooldown))),
			line("JUDGMENT BEAM", string.format("%s dmg, %s x %s studs, every %s", num(sk.JudgmentDamage), num(sk.JudgmentLength), num(sk.JudgmentWidth), seconds(sk.JudgmentCooldown))),
		}
	end
	return {}
end

--- ItemStats.companion(name): any PortWildlife.Names entry (any case), else nil.
function ItemStats.companion(name: string): Stats?
	local known = companionName(name)
	if known == nil then
		return nil
	end
	local w = PortWildlife
	local health: number = w.Health[known] or 0
	local highest = 0
	for _, value in w.Health do
		highest = math.max(highest, value)
	end
	return {
		id = "pet_" .. known,
		kind = "Companion",
		name = known,
		sections = {
			{
				title = "COMPANION",
				lines = {
					line("ROLE", COMPANION_ROLE[known] or "COMPANION"),
					line("KIT", COMPANION_KIT[known] or ""),
					line("HEALTH", num(health), if highest > 0 then health / highest else nil),
					line("LIVES", num(w.Lives)),
					line("RESPAWN", seconds(w.Respawn)),
					line("UPGRADE", string.format("+%d%% per level (XP %s / %s)", math.round(w.Upgrade * 100), num(w.Level2), num(w.Level3))),
				},
			},
			{ title = "ABILITIES", lines = abilityLines(known) },
		},
	}
end

----------------------------------------------------------------------------------------------------
-- Creator items

local function keyText(ability: string?): string?
	if ability == nil then
		return nil
	end
	local keys = (CreatorConfig.Keys :: any)[ability]
	if typeof(keys) ~= "table" then
		return nil
	end
	local names: { string } = {}
	for _, key in keys do
		local ok, name = pcall(function(): string
			return (key :: any).Name
		end)
		if ok and typeof(name) == "string" then
			local gamepad = string.sub(name, 1, 6) == "Button" or string.sub(name, 1, 4) == "DPad" or string.sub(name, 1, 10) == "Thumbstick"
			if not gamepad then
				table.insert(names, KEY_NAMES[name] or string.upper(name))
			end
		end
	end
	if #names == 0 then
		return nil
	end
	return table.concat(names, " / ")
end

--- ItemStats.creator(entryId): the CreatorCatalog entry's stat lines plus its controls, else nil.
function ItemStats.creator(entryId: string): Stats?
	local entry = CreatorCatalog.get(entryId)
	if entry == nil then
		return nil
	end
	local lines: { Line } = {}
	for _, stat in entry.stats do
		table.insert(lines, line(stat.label, stat.value, stat.bar))
	end
	local controls: { Line } = {}
	if entry.toggleId then
		table.insert(controls, line("SWITCH", "console toggle"))
	end
	local key = keyText(entry.hudAbility)
	if key then
		table.insert(controls, line("KEY", key))
	end
	if entry.hudAbility then
		table.insert(controls, line("TOUCH", "ability bar button"))
	elseif entry.actionId and not entry.toggleId then
		table.insert(controls, line("USE", "goggles target buttons"))
	end
	local cooldown = if entry.actionId then (CreatorConfig.Cooldowns :: any)[entry.actionId] else nil
	if typeof(cooldown) == "number" and finite(cooldown) then
		table.insert(controls, line("COOLDOWN", seconds(cooldown)))
	end
	local sections: { Section } = { { title = string.upper(entry.category), lines = lines } }
	if #controls > 0 then
		table.insert(sections, { title = "CONTROLS", lines = controls })
	end
	return { id = entry.id, kind = "Creator", name = entry.name, sections = sections }
end

----------------------------------------------------------------------------------------------------
-- Lookup

--- ItemStats.forId(id): a Registry id, a Gadgets id, "pet_<Name>", a creature name or a
--- CreatorCatalog id. nil for cosmetics and unknown ids.
function ItemStats.forId(id: string): Stats?
	if typeof(id) ~= "string" or id == "" or #id > MAX_ID_LENGTH then
		return nil
	end
	local def = Registry.get(id)
	if def then
		return if def.fireMode == "Melee" then ItemStats.melee(def) else ItemStats.weapon(def)
	end
	local gadget = Gadgets.get(id)
	if gadget then
		return ItemStats.gadget(gadget)
	end
	local pet = string.match(id, "^pet_(.+)$")
	if pet then
		return ItemStats.companion(pet)
	end
	local creature = ItemStats.companion(id)
	if creature then
		return creature
	end
	return ItemStats.creator(id)
end

return ItemStats
