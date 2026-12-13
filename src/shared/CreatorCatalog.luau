--!strict
-- CREATOR MODE catalog (docs/blackline/CREATOR_MODE.md sections 4.15 and 6.2): the hidden, creator-only
-- shop category. Every entry is an ability or test kit item, never for sale (no price, no currency).
-- Stat values are built from CreatorConfig when this module loads, so they always match the server.
--
-- API
--   CreatorCatalog.Entries: { Entry }            ordered by `order`
--   CreatorCatalog.get(id): Entry?
--   CreatorCatalog.forToggle(toggleId): Entry?
--   CreatorCatalog.forAction(actionId): Entry?
--   CreatorCatalog.toggleName(toggleId): string   the display name for notices ("Turn on Flight first")
--   CreatorCatalog.effectiveCooldown(key, seconds, noCooldowns): number
--     The one cooldown rule shared by the server (CreatorSystem ctx.cooldownReady) and the client hint
--     (CreatorClient.cooldownLeft): NoCooldowns multiplies by NoCooldownsScale, never below
--     MinIntervalSeconds, and HandShot never below 1 / HandCombat.Shot.PerSecond.
--   CreatorCatalog.cooldownFor(actionId, noCooldowns): number   effectiveCooldown of Cooldowns[actionId]
-- Requires CreatorConfig only.

local CreatorConfig = require(script.Parent.CreatorConfig)

export type Category = "Movement" | "Targeting" | "Combat" | "World"
export type PreviewKind =
	"Fly"
	| "Speed"
	| "Jump"
	| "Dodge"
	| "OneShot"
	| "Goggles"
	| "Freeze"
	| "Detonate"
	| "Track"
	| "Betrayal"
	| "Domain"
	| "Slash"
	| "HandCombat"
	| "Burst"
	| "NoCooldowns"
	| "Shield"
export type StatLine = { label: string, value: string, bar: number? }
export type Entry = {
	id: string,
	name: string,
	description: string,
	category: Category,
	previewKind: PreviewKind,
	toggleId: string?,
	actionId: string?,
	hudAbility: string?,
	order: number,
	stats: { StatLine },
}

local CreatorCatalog = {}

local C = CreatorConfig

-- "12" for whole numbers, otherwise up to two decimals without trailing zeros ("0.3", "0.25").
local function num(value: number): string
	if value == math.floor(value) then
		return string.format("%d", value)
	end
	local text = string.format("%.2f", value)
	text = string.gsub(text, "0+$", "")
	text = string.gsub(text, "%.$", "")
	return text
end

local function line(label: string, value: string): StatLine
	return { label = label, value = value }
end

local function joined(values: { number }, separator: string, suffix: string): string
	local parts: { string } = {}
	for _, value in values do
		table.insert(parts, num(value) .. suffix)
	end
	return table.concat(parts, separator)
end

local combo: { number } = {}
for _, step in C.HandCombat.Combo do
	table.insert(combo, step.damage)
end

local entries: { Entry } = {
	{
		id = "creator_fly",
		name = "Flight",
		description = "Fly anywhere. Hold jump to climb and crouch to sink; you steer with your camera.",
		category = "Movement",
		previewKind = "Fly",
		toggleId = "Fly",
		hudAbility = "Ascend",
		order = 1,
		stats = {
			line("SPEED", num(C.Fly.HorizontalSpeed) .. " studs/s"),
			line("CLIMB", num(C.Fly.VerticalSpeed) .. " studs/s"),
		},
	},
	{
		id = "creator_speed",
		name = "Overdrive",
		description = "Run faster. The speed slider sets how much, up to four times your normal pace.",
		category = "Movement",
		previewKind = "Speed",
		toggleId = "SuperSpeed",
		actionId = "SetSpeed",
		order = 2,
		stats = {
			line(
				"MULTIPLIER",
				string.format("x%s - x%s (default x%s)", num(C.Speed.Min), num(C.Speed.Max), num(C.Speed.Default))
			),
		},
	},
	{
		id = "creator_jump",
		name = "Spring Legs",
		description = "Jump much higher. It stays on after you respawn.",
		category = "Movement",
		previewKind = "Jump",
		toggleId = "SuperJump",
		order = 3,
		stats = {
			line("JUMP", "x" .. num(C.Jump.Multiplier)),
		},
	},
	{
		id = "creator_dodge",
		name = "Phase Step",
		description = "A quick dash where you are moving (or backward). Nothing can hurt you during the dash.",
		category = "Movement",
		previewKind = "Dodge",
		toggleId = "Dodge",
		actionId = "Dodge",
		hudAbility = "Dodge",
		order = 4,
		stats = {
			line("DASH", num(C.Dodge.DistanceStuds) .. " studs"),
			line("I-FRAMES", num(C.Dodge.IFrameSeconds) .. " s"),
			line("COOLDOWN", num(C.Cooldowns.Dodge) .. " s"),
		},
	},
	{
		id = "creator_goggles",
		name = "Scan Goggles",
		description = "AR zoom goggles. They scan the fighter nearest your crosshair and lock on for the target powers.",
		category = "Targeting",
		previewKind = "Goggles",
		toggleId = "Goggles",
		hudAbility = "Goggles",
		order = 5,
		stats = {
			line("ZOOM", joined(C.Goggles.Zooms, " / ", "x")),
			line("RANGE", num(C.Target.MaxRangeStuds) .. " studs"),
		},
	},
	{
		id = "creator_freeze",
		name = "Cryo Lock",
		description = "Seals the locked target in an ice shell. It cannot move or shoot until it thaws.",
		category = "Targeting",
		previewKind = "Freeze",
		actionId = "Freeze",
		hudAbility = "Freeze",
		order = 6,
		stats = {
			line("DURATION", joined(C.Freeze.Choices, " / ", "") .. " s"),
			line("MAX", num(C.Freeze.MaxSeconds) .. " s"),
		},
	},
	{
		id = "creator_detonate",
		name = "Overload Mark",
		description = "Marks the locked target with a charge ring, then releases a burst of energy that also hits enemies close by.",
		category = "Targeting",
		previewKind = "Detonate",
		actionId = "Detonate",
		hudAbility = "Detonate",
		order = 7,
		stats = {
			line("CHARGE", num(C.Detonate.ChargeSeconds) .. " s"),
			line("SPLASH", string.format("%s in %s studs", num(C.Detonate.SplashDamage), num(C.Detonate.SplashRadius))),
		},
	},
	{
		id = "creator_track",
		name = "Trace Tag",
		description = "Tags the locked target so you alone can see it through walls.",
		category = "Targeting",
		previewKind = "Track",
		actionId = "Track",
		hudAbility = "Track",
		order = 8,
		stats = {
			line("DURATION", num(C.Track.Seconds) .. " s"),
		},
	},
	{
		id = "creator_betrayal",
		name = "Turncoat Signal",
		description = "Scrambles the opposing bots so they turn their guns on each other.",
		category = "Targeting",
		previewKind = "Betrayal",
		toggleId = "Betrayal",
		order = 9,
		stats = {
			line("TARGETS", "opposing bots"),
		},
	},
	{
		id = "creator_oneshot",
		name = "Null Round",
		description = "Every gun you fire takes an enemy out with a single hit.",
		category = "Combat",
		previewKind = "OneShot",
		toggleId = "OneShot",
		order = 10,
		stats = {
			line("DAMAGE", num(C.OneShot.Damage)),
		},
	},
	{
		id = "creator_hands",
		name = "Iron Hands",
		description = "Holster the gun and fight bare-handed: a four-hit combo, plus rapid glowing rounds fired from the palm.",
		category = "Combat",
		previewKind = "HandCombat",
		toggleId = "HandCombat",
		actionId = "Punch",
		hudAbility = "Punch",
		order = 11,
		stats = {
			line("COMBO", joined(combo, " / ", "")),
			line("REACH", num(C.HandCombat.ReachStuds) .. " studs"),
			line("HAND SHOT", string.format("%s x %s/s", num(C.HandCombat.Shot.Damage), num(C.HandCombat.Shot.PerSecond))),
		},
	},
	{
		id = "creator_burst",
		name = "Overload Burst",
		description = "A ring of energy bursts out around you, hurting nearby enemies and throwing them back.",
		category = "Combat",
		previewKind = "Burst",
		toggleId = "OverloadBurst",
		actionId = "Burst",
		hudAbility = "Burst",
		order = 12,
		stats = {
			line("DAMAGE", num(C.Burst.Damage)),
			line("RADIUS", num(C.Burst.Radius) .. " studs"),
			line("COOLDOWN", num(C.Cooldowns.Burst) .. " s"),
		},
	},
	{
		id = "creator_domain",
		name = "Severance Field",
		description = "A black-glass obelisk rises and fills the area with crimson cuts. Enemies inside fall; allies are shielded.",
		category = "Combat",
		previewKind = "Domain",
		toggleId = "Domain",
		actionId = "DomainCast",
		hudAbility = "Domain",
		order = 13,
		stats = {
			line("RADIUS", num(C.Domain.Radius) .. " studs"),
			line("DURATION", num(C.Domain.DurationSeconds) .. " s"),
			line("TICK", string.format("%s / %s s", num(C.Domain.DamagePerTick), num(C.Domain.TickSeconds))),
		},
	},
	{
		id = "creator_slash",
		name = "Building Slash",
		description = "A long blade cut that splits plain walls and pillars. A side cut slides off; a straight cut drops.",
		category = "World",
		previewKind = "Slash",
		toggleId = "BuildingSlash",
		actionId = "Slash",
		hudAbility = "Slash",
		order = 14,
		stats = {
			line("RANGE", num(C.Slash.RangeStuds) .. " studs"),
			line("CUTS", num(C.Slash.MaxCuts)),
			line("DAMAGE", num(C.Slash.Damage)),
		},
	},
	{
		id = "creator_nocooldowns",
		name = "Zero Wait",
		description = "Creator abilities recharge far faster, and melee powers have no cooldown at all.",
		category = "World",
		previewKind = "NoCooldowns",
		toggleId = "NoCooldowns",
		order = 15,
		stats = {
			line("COOLDOWNS", "x" .. num(C.NoCooldownsScale) .. " (melee powers 0)"),
		},
	},
	{
		id = "creator_shield",
		name = "Aegis Shell",
		description = "A faint shell that stops every hit aimed at you.",
		category = "World",
		previewKind = "Shield",
		toggleId = "Shielded",
		order = 16,
		stats = {
			line("DAMAGE TAKEN", "0"),
		},
	},
}

table.sort(entries, function(a: Entry, b: Entry): boolean
	return a.order < b.order
end)

CreatorCatalog.Entries = entries

local byId: { [string]: Entry } = {}
local byToggle: { [string]: Entry } = {}
local byAction: { [string]: Entry } = {}
for _, entry in entries do
	assert(byId[entry.id] == nil, "[Creator] duplicate catalog id " .. entry.id)
	byId[entry.id] = entry
	local toggleId = entry.toggleId
	if toggleId then
		assert(byToggle[toggleId] == nil, "[Creator] two catalog entries for toggle " .. toggleId)
		byToggle[toggleId] = entry
	end
	local actionId = entry.actionId
	if actionId and byAction[actionId] == nil then
		byAction[actionId] = entry
	end
end

function CreatorCatalog.get(id: string): Entry?
	if typeof(id) ~= "string" then
		return nil
	end
	return byId[id]
end

function CreatorCatalog.forToggle(toggleId: string): Entry?
	if typeof(toggleId) ~= "string" then
		return nil
	end
	return byToggle[toggleId]
end

function CreatorCatalog.forAction(actionId: string): Entry?
	if typeof(actionId) ~= "string" then
		return nil
	end
	return byAction[actionId]
end

-- The player-facing name of a toggle ("Flight" for "Fly"); the id itself when it has no entry.
function CreatorCatalog.toggleName(toggleId: string): string
	local entry = CreatorCatalog.forToggle(toggleId)
	return if entry then entry.name else tostring(toggleId)
end

local HAND_SHOT_FLOOR = 1 / C.HandCombat.Shot.PerSecond

-- `key` is a cooldown key: an action id ("HandShot") or a handler sub-key. Keys that end in
-- "HandShot" (the generic action key is "@HandShot") keep the hand-shot rate floor.
function CreatorCatalog.effectiveCooldown(key: string, seconds: number, noCooldowns: boolean): number
	local value = if typeof(seconds) == "number" and seconds == seconds and seconds > 0 then seconds else 0
	if noCooldowns then
		value *= C.NoCooldownsScale
	end
	local floor = C.MinIntervalSeconds
	if typeof(key) == "string" and string.sub(key, -8) == "HandShot" then
		floor = math.max(floor, HAND_SHOT_FLOOR)
	end
	return math.max(value, floor)
end

function CreatorCatalog.cooldownFor(actionId: string, noCooldowns: boolean): number
	local seconds: any = if typeof(actionId) == "string" then (C.Cooldowns :: any)[actionId] else nil
	return CreatorCatalog.effectiveCooldown(actionId, if typeof(seconds) == "number" then seconds else 0, noCooldowns)
end

return CreatorCatalog
