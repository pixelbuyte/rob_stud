--!strict
-- RarityReveal: the pack-opening overlay of a companion unlock (Fortnite / FIFA pack style).
-- UnlockCinematic drives it over the client-only cinematic stage:
--   local reveal = RarityReveal.show(RarityReveal.infoFor("Cairn", "B"))
--   reveal:badge()    -- a big emblem drops from the top of the screen, bounces and bursts with light
--   reveal:banner()   -- a wide angled banner sweeps across: the tier ("SUPER RARE") and the companion name
--   reveal:hide()     -- fades whatever is showing (the creature gets the screen); hide(0) is instant
--   reveal:stats()    -- the closing card: emblem, name, tier, look, 3-5 filling stat bars, the skill names
--   reveal:destroy()  -- removes everything; safe to call twice
-- badge / banner / stats return the seconds their animation takes and never yield. Each one works on its
-- own and in any order (stats() fades the badge and the banner out first; calling one again replays it).
-- Client only: nothing here takes input (no element is Active, so the stage's skip button stays tappable),
-- fires a remote or touches server state. destroy() cancels every tween, connection and timer; a failsafe
-- destroys a forgotten reveal TUNING.FailsafeSeconds after show().
-- Phone first: everything sits in one Kit.canvas (TUNING.Canvas base pixels, fits a 667x375 landscape
-- phone) inside a ScreenGui with ScreenInsets CoreUISafeInsets, so 16:9 and 19.5:9 phones keep it clear of
-- the notch and the Roblox top bar (the insets GuiService reports). Every label is TextScaled with a
-- UITextSizeConstraint cap, so long names shrink instead of clipping. Only the light flash and the banner
-- band reach past the safe area (ClipToDeviceSafeArea is off). GUI only: no particles.
-- Reduce Motion (Setting_reduceMotion or GuiService.ReducedMotionEnabled): no flash, rays, bounce or spin,
-- shorter slides.
-- Looks read "LOOK A" / "LOOK B"; nothing here ever calls a look male or female (show() strips those
-- words from caller text too).
-- infoFor(id, look) reads the shop's own sources: the name and kit from Progression / shared ItemStats
-- (the Storefront and the STATS pop-up), the numbers from PortWildlife (what PortWildlifeSystem plays
-- with), the tier from CinematicConfig.RevealTier.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage.CrosswireShared
local CinematicConfig = require(Shared.CinematicConfig)
local ItemStats = require(Shared.ItemStats)
local PortWildlife = require(Shared.PortWildlife)
local Progression = require(Shared.Progression)
local Kit = require(script.Parent.Kit)
local RankBadge = require(script.Parent.RankBadge)
local Sfx = require(script.Parent.Parent.Util.Sfx)

local player = Players.LocalPlayer
local COLORS = Kit.Colors
local FONTS = Kit.Fonts

export type Stat = { label: string, value: number, max: number, unit: string? }
export type Info = {
	id: string,
	displayName: string,
	tier: string,
	look: string,
	stats: { Stat },
	skills: { string },
	accent: Color3,
	role: string?, -- optional extra: "PURSUIT", shown after the name
}
export type Reveal = {
	badge: (self: Reveal) -> number,
	banner: (self: Reveal) -> number,
	stats: (self: Reveal) -> number,
	hide: (self: Reveal, seconds: number?) -> (),
	destroy: (self: Reveal) -> (),
	isAlive: (self: Reveal) -> boolean,
}

type RowSpec = { label: string, key: string, unit: string?, cap: string }
type Bar = { fill: Frame, value: TextLabel, stat: Stat, ratio: number }

----------------------------------------------------------------------------------------------------
-- Tuning (presentation only) lives in CinematicConfig.Reveal.

local TUNING = CinematicConfig.Reveal -- tuning lives in src/shared/CinematicConfig.luau

local RarityReveal = {}
RarityReveal.GuiName = TUNING.GuiName
RarityReveal.DisplayOrder = TUNING.DisplayOrder

local CENTER = Vector2.new(0.5, 0.5)
local MIDDLE = UDim2.fromScale(0.5, 0.5)
local REVEAL_TIER = (CinematicConfig.RevealTier :: any) :: { [string]: string }
local VARIANTS = (CinematicConfig.Variants :: any) :: { [string]: { string } }
local WILDLIFE = PortWildlife :: any

local SHEEN = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.4, 1),
	NumberSequenceKeypoint.new(0.5, TUNING.SheenTransparency),
	NumberSequenceKeypoint.new(0.6, 1),
	NumberSequenceKeypoint.new(1, 1),
})
local RAY = NumberSequence.new({
	NumberSequenceKeypoint.new(0, 1),
	NumberSequenceKeypoint.new(0.5, 0),
	NumberSequenceKeypoint.new(1, 1),
})

----------------------------------------------------------------------------------------------------
-- Text and data helpers

local function finite(value: any): boolean
	return typeof(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge
end

local function caseless(word: string): string
	return (string.gsub(word, "%a", function(c: string): string
		return "[" .. string.upper(c) .. string.lower(c) .. "]"
	end))
end
-- Whole words only, longest first ("female" before "male").
local HIDDEN_WORDS = { caseless("female"), caseless("male") }

-- Caller text minus the words the reveal never shows.
local function clean(text: string): string
	local out = text
	local removed = 0
	for _, pattern in HIDDEN_WORDS do
		local count: number
		out, count = string.gsub(out, "%f[%a]" .. pattern .. "%f[%A]", "")
		removed += count
	end
	if removed > 0 then
		out = string.gsub(out, "%s+", " ")
		out = string.match(out, "^%s*(.-)%s*$") or ""
	end
	return out
end

-- "cairn" / "pet_Cairn" -> "Cairn"; nil when it is not a companion.
local function companionId(id: any): string?
	if typeof(id) ~= "string" then
		return nil
	end
	local wanted = string.lower((string.gsub(id, "^[Pp][Ee][Tt]_", "")))
	for _, known in PortWildlife.Names do
		if string.lower(known) == wanted then
			return known
		end
	end
	return nil
end

local function lookFor(id: string, look: any): string
	local wanted = if typeof(look) == "string" then string.upper(look) else ""
	local variants = VARIANTS[id]
	if variants == nil then
		return TUNING.DefaultLook
	end
	for _, variant in variants do
		if variant == wanted then
			return variant
		end
	end
	return variants[1] or TUNING.DefaultLook
end

-- A line of a shared ItemStats sheet ({ sections = { { lines = { { label, value } } } } }).
local function lineValue(stats: any, label: string): string?
	if typeof(stats) ~= "table" or typeof(stats.sections) ~= "table" then
		return nil
	end
	for _, section in stats.sections do
		if typeof(section) == "table" and typeof(section.lines) == "table" then
			for _, line in section.lines do
				if typeof(line) == "table" and line.label == label and typeof(line.value) == "string" then
					return line.value
				end
			end
		end
	end
	return nil
end

-- "Charge / Horn Strike / Violet Gaze." -> { "CHARGE", "HORN STRIKE", "VIOLET GAZE" }
local function splitSkills(text: string): { string }
	local list: { string } = {}
	for part in string.gmatch(text, "[^/]+") do
		local name = string.match(part, "^%s*(.-)%s*$") or ""
		name = clean((string.gsub(name, "%.$", "")))
		if name ~= "" then
			table.insert(list, string.upper(name))
		end
		if #list >= TUNING.MaxSkills then
			break
		end
	end
	return list
end

local function statsFor(id: string): { Stat }
	local rows: { Stat } = {}
	local specs = TUNING.Rows[id]
	if specs == nil then
		return rows
	end
	for _, spec in specs do
		local raw = WILDLIFE[spec.key]
		local value: any = if typeof(raw) == "table" then raw[id] else raw
		local cap = TUNING.Caps[spec.cap]
		if finite(value) and cap and cap > 0 then
			table.insert(rows, { label = spec.label, value = value, max = cap, unit = spec.unit })
		end
		if #rows >= TUNING.MaxStats then
			break
		end
	end
	return rows
end

local function isWhole(value: number): boolean
	return value == math.floor(value)
end

-- The value as the card prints it: shown counts up toward stat.value in the final number's format.
local function valueText(stat: Stat, shown: number): string
	local number = if isWhole(stat.value) then tostring(math.round(shown)) else string.format("%.1f", shown)
	return number .. (stat.unit or "")
end

-- Any table in, a complete Info out (bad stats and skills dropped, text cleaned).
local function sanitize(info: any): Info
	local source: { [string]: any } = if typeof(info) == "table" then info else {}
	local function text(value: any, fallback: string): string
		if typeof(value) == "string" then
			local cleaned = clean(value)
			if cleaned ~= "" then
				return cleaned
			end
		end
		return fallback
	end
	local id = text(source.id, "?")
	local stats: { Stat } = {}
	if typeof(source.stats) == "table" then
		for _, stat in source.stats do
			if #stats >= TUNING.MaxStats then
				break
			end
			if typeof(stat) == "table" and finite(stat.value) and finite(stat.max) and stat.max > 0 then
				table.insert(stats, {
					label = text(stat.label, "?"),
					value = stat.value,
					max = stat.max,
					unit = if typeof(stat.unit) == "string" then clean(stat.unit) else nil,
				})
			end
		end
	end
	local skills: { string } = {}
	if typeof(source.skills) == "table" then
		for _, skill in source.skills do
			if #skills >= TUNING.MaxSkills then
				break
			end
			if typeof(skill) == "string" then
				local cleaned = clean(skill)
				if cleaned ~= "" then
					table.insert(skills, string.upper(cleaned))
				end
			end
		end
	end
	local role = if typeof(source.role) == "string" then clean(source.role) else ""
	return {
		id = id,
		displayName = text(source.displayName, id),
		tier = text(source.tier, TUNING.DefaultTier),
		look = string.upper(text(source.look, TUNING.DefaultLook)),
		stats = stats,
		skills = skills,
		accent = if typeof(source.accent) == "Color3" then source.accent else TUNING.DefaultAccent,
		role = if role ~= "" then role else nil,
	}
end

local function reducedMotion(): boolean
	if player and player:GetAttribute("Setting_reduceMotion") == true then
		return true
	end
	local ok, value = pcall(function(): any
		return (GuiService :: any).ReducedMotionEnabled
	end)
	return ok and value == true
end

----------------------------------------------------------------------------------------------------
-- Pieces: one animated group (badge, banner, card, flash) with its fades, tweens and connections.

type Fade = { instance: Instance, prop: string, base: number }
type Piece = {
	root: GuiObject,
	fades: { Fade },
	tweens: { Tween },
	connections: { RBXScriptConnection },
	alive: boolean,
	retiring: boolean,
}

local FADE_PROPS: { [string]: { string } } = {
	Frame = { "BackgroundTransparency" },
	TextLabel = { "TextTransparency", "BackgroundTransparency" },
	ImageLabel = { "ImageTransparency", "BackgroundTransparency" },
	UIStroke = { "Transparency" },
}

local function newPiece(root: GuiObject): Piece
	return { root = root, fades = {}, tweens = {}, connections = {}, alive = true, retiring = false }
end

-- Records every transparency under root (at its built value) so the group can fade as one.
local function register(list: { Fade }, instance: Instance)
	local props = FADE_PROPS[instance.ClassName]
	if props == nil then
		return
	end
	for _, prop in props do
		local base = (instance :: any)[prop]
		if typeof(base) == "number" then
			table.insert(list, { instance = instance, prop = prop, base = base })
		end
	end
end

local function registerTree(list: { Fade }, root: Instance)
	register(list, root)
	for _, descendant in root:GetDescendants() do
		register(list, descendant)
	end
end

-- alpha 0 = as built, 1 = invisible.
local function faded(fade: Fade, alpha: number): number
	return fade.base + (1 - fade.base) * alpha
end

local function setAlpha(list: { Fade }, alpha: number)
	for _, fade in list do
		(fade.instance :: any)[fade.prop] = faded(fade, alpha)
	end
end

local function tween(
	piece: Piece,
	instance: Instance,
	seconds: number,
	goal: { [string]: any },
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?,
	repeats: number?,
	reverses: boolean?,
	delay: number?
): Tween
	local info = TweenInfo.new(
		math.max(seconds, 0),
		style or Enum.EasingStyle.Quad,
		direction or Enum.EasingDirection.Out,
		repeats or 0,
		reverses == true,
		delay or 0
	)
	local created = TweenService:Create(instance, info, goal)
	table.insert(piece.tweens, created)
	created:Play()
	return created
end

local function fadeList(piece: Piece, list: { Fade }, alpha: number, seconds: number, delay: number?)
	if seconds <= 0 and (delay or 0) <= 0 then
		setAlpha(list, alpha)
		return
	end
	for _, fade in list do
		tween(piece, fade.instance, seconds, { [fade.prop] = faded(fade, alpha) }, nil, nil, 0, false, delay)
	end
end

local function kill(piece: Piece)
	if not piece.alive then
		return
	end
	piece.alive = false
	for _, connection in piece.connections do
		connection:Disconnect()
	end
	for _, running in piece.tweens do
		running:Cancel()
	end
	table.clear(piece.connections)
	table.clear(piece.tweens)
	table.clear(piece.fades)
	piece.root:Destroy()
end

----------------------------------------------------------------------------------------------------
-- Public

--- RarityReveal.infoFor(id, look?): the reveal info for a companion, from the shop's own sources.
--- id: any PortWildlife.Names entry, e.g. "Cairn" | "Frostfang" (any case, "pet_" prefix allowed). look: "A" | "B"
--- (a look the companion does not have falls back to its first look). Unknown ids still return a
--- usable info (the id as the name, no stats, no skills). Never errors.
function RarityReveal.infoFor(id: string, look: string?): Info
	local known = companionId(id)
	local key = known or (if typeof(id) == "string" and clean(id) ~= "" then clean(id) else "?")
	local item = if known then Progression.shopItem("pet_" .. known) else nil
	local stats: any = if known then ItemStats.companion(known) else nil
	local kit = lineValue(stats, "KIT") or (if item then item.description else "")
	local role = lineValue(stats, "ROLE")
	return {
		id = key,
		displayName = clean(if item then item.displayName else key),
		tier = REVEAL_TIER[key] or TUNING.DefaultTier,
		look = lookFor(key, look),
		stats = statsFor(key),
		skills = splitSkills(kit),
		accent = TUNING.Accents[key] or TUNING.DefaultAccent,
		role = if role and clean(role) ~= "" then clean(role) else nil,
	}
end

--- RarityReveal.show(info): builds the (empty) overlay and returns its controller. Nothing shows until
--- badge(), banner() or stats() is called.
function RarityReveal.show(info: Info): Reveal
	local data = sanitize(info)
	local reduced = reducedMotion()
	local tierColor = TUNING.TierColors[data.tier] or TUNING.DefaultTierColor
	local shopItem = Progression.shopItem("pet_" .. data.id)
	local insignia = if shopItem then shopItem.rarity else TUNING.DefaultInsignia
	local nameLine = string.upper(data.displayName)
		.. (if data.role then TUNING.NameSeparator .. string.upper(data.role) else "")

	local gui = Kit.screen(TUNING.GuiName, TUNING.DisplayOrder)
	gui.ClipToDeviceSafeArea = false
	gui:SetAttribute("CinematicOverlay", true)
	local canvas = Kit.canvas(gui, TUNING.Canvas, { name = "Canvas", zIndex = 2 })

	local destroyed = false
	local pieces: { [string]: Piece } = {}
	local all: { Piece } = {}
	local threads: { thread } = {}

	local function seconds(name: string): number
		local replaced = if reduced then TUNING.Reduced[name] else nil
		return replaced or TUNING.Seconds[name] or 0
	end

	local function later(delay: number, callback: () -> ())
		table.insert(threads, task.delay(delay, callback))
	end

	local function track(name: string?, root: GuiObject): Piece
		local piece = newPiece(root)
		table.insert(all, piece)
		if name then
			pieces[name] = piece
		end
		return piece
	end

	local function drop(name: string)
		local piece = pieces[name]
		if piece then
			pieces[name] = nil
			kill(piece)
		end
	end

	local function retire(name: string, duration: number)
		local piece = pieces[name]
		if piece == nil then
			return
		end
		pieces[name] = nil
		if duration <= 0 then
			kill(piece)
			return
		end
		piece.retiring = true
		-- Stop slides, loops and delayed fade-ins first so nothing starts after the fade-out does.
		for _, running in piece.tweens do
			running:Cancel()
		end
		table.clear(piece.tweens)
		fadeList(piece, piece.fades, 1, duration)
		later(duration, function()
			kill(piece)
		end)
	end

	local function sound(name: string)
		if not destroyed then
			Sfx.play(name)
		end
	end

	local function flash(color: Color3)
		if reduced or destroyed then
			return
		end
		local overscan = TUNING.FlashOverscan * 2
		local frame: Frame = Kit.new("Frame", {
			Name = "Flash",
			Size = UDim2.new(1, overscan, 1, overscan),
			Position = MIDDLE,
			AnchorPoint = CENTER,
			BackgroundColor3 = color,
			BackgroundTransparency = TUNING.FlashTransparency,
			BorderSizePixel = 0,
			ZIndex = 1,
		}, gui)
		local piece = track(nil, frame)
		local duration = seconds("Flash")
		tween(piece, frame, duration, { BackgroundTransparency = 1 })
		later(duration, function()
			kill(piece)
		end)
	end

	-- The emblem: soft glow discs, a tier-coloured diamond plate, a graphite core with the rarity
	-- insignia (or the name's first letter when the atlas is unavailable) and a sheen layer.
	local function emblem(parent: Instance, size: number, z: number): (Frame, Frame, UIGradient)
		local spec = TUNING.Emblem
		local holder: Frame = Kit.new("Frame", {
			Name = "Emblem",
			Size = UDim2.fromOffset(size, size),
			AnchorPoint = CENTER,
			Position = MIDDLE,
			BackgroundTransparency = 1,
			ZIndex = z,
		}, parent)
		local glow: Frame = Kit.new("Frame", {
			Name = "Glow",
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = CENTER,
			Position = MIDDLE,
			BackgroundTransparency = 1,
			ZIndex = z,
		}, holder)
		for i, ring in spec.Glow do
			local disc = Kit.new("Frame", {
				Name = "Glow" .. i,
				Size = UDim2.fromScale(ring.scale, ring.scale),
				AnchorPoint = CENTER,
				Position = MIDDLE,
				BackgroundColor3 = data.accent,
				BackgroundTransparency = ring.transparency,
				BorderSizePixel = 0,
				ZIndex = z,
			}, glow)
			Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, disc)
		end
		local function diamond(name: string, share: number, zIndex: number): Frame
			local frame: Frame = Kit.new("Frame", {
				Name = name,
				Size = UDim2.fromScale(share, share),
				AnchorPoint = CENTER,
				Position = MIDDLE,
				Rotation = 45,
				BackgroundColor3 = COLORS.White,
				BorderSizePixel = 0,
				ZIndex = zIndex,
			}, holder)
			Kit.new("UICorner", { CornerRadius = UDim.new(spec.Corner, 0) }, frame)
			return frame
		end
		local plate = diamond("Plate", spec.Plate, z + 1)
		Kit.new("UIGradient", {
			Color = ColorSequence.new(tierColor, tierColor:Lerp(COLORS.Graphite, spec.PlateShade)),
			Rotation = 90,
		}, plate)
		Kit.new("UIStroke", {
			Color = data.accent,
			Thickness = spec.PlateStroke,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, plate)
		local core = diamond("Core", spec.Core, z + 2)
		Kit.new("UIGradient", { Color = ColorSequence.new(COLORS.GraphiteRaised, COLORS.Graphite), Rotation = 90 }, core)
		Kit.new("UIStroke", {
			Color = COLORS.Text,
			Thickness = spec.CoreStroke,
			Transparency = spec.CoreStrokeTransparency,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}, core)
		local markSize = math.floor(size * spec.Mark)
		local icon = RankBadge.draw(holder, insignia, 0, 0, markSize)
		if icon then
			icon.AnchorPoint = CENTER
			icon.Position = MIDDLE
			icon.ZIndex = z + 3
		else
			local letter = Kit.text(
				holder,
				string.upper(string.sub(data.displayName, 1, 1)),
				UDim2.fromScale(spec.Mark, spec.Mark),
				MIDDLE,
				CENTER,
				{ name = "Mark", font = FONTS.Heavy, color = data.accent, maxTextSize = markSize, zIndex = z + 3 }
			)
			Kit.new("UIStroke", { Color = TUNING.Ink, Thickness = spec.MarkStroke }, letter)
		end
		local shine = diamond("Shine", spec.Plate, z + 4)
		local sheen: UIGradient = Kit.new("UIGradient", { Transparency = SHEEN, Offset = Vector2.new(-1, 0) }, shine)
		return holder, glow, sheen
	end

	local function burst(piece: Piece, parent: Frame)
		local spec = TUNING.Badge
		local duration = seconds("Burst")
		local holder: Frame = Kit.new("Frame", {
			Name = "Burst",
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,
			ZIndex = 1,
		}, parent)
		for i = 1, spec.Rays do
			local ray: Frame = Kit.new("Frame", {
				Name = "Ray" .. i,
				Size = UDim2.fromOffset(spec.RayWidth, 0),
				AnchorPoint = CENTER,
				Position = MIDDLE,
				Rotation = (i - 1) * 180 / spec.Rays,
				BackgroundColor3 = tierColor,
				BackgroundTransparency = 0,
				BorderSizePixel = 0,
				ZIndex = 1,
			}, holder)
			Kit.new("UIGradient", { Transparency = RAY, Rotation = 90 }, ray)
			tween(piece, ray, duration, {
				Size = UDim2.fromOffset(spec.RayWidth, spec.RayLength),
				BackgroundTransparency = 1,
			}, Enum.EasingStyle.Quart)
		end
		local ring: Frame = Kit.new("Frame", {
			Name = "Ring",
			Size = UDim2.fromOffset(spec.RingFrom, spec.RingFrom),
			AnchorPoint = CENTER,
			Position = MIDDLE,
			BackgroundTransparency = 1,
			ZIndex = 1,
		}, holder)
		Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, ring)
		local stroke: UIStroke = Kit.new("UIStroke", { Color = tierColor, Thickness = spec.RingThickness }, ring)
		tween(piece, ring, duration, { Size = UDim2.fromOffset(spec.RingTo, spec.RingTo) }, Enum.EasingStyle.Quart)
		tween(piece, stroke, duration, { Transparency = 1 })
		later(duration, function()
			if piece.alive then
				holder:Destroy()
			end
		end)
	end

	local function showBadge(): number
		if destroyed then
			return 0
		end
		drop("badge")
		local spec = TUNING.Badge
		local root: Frame = Kit.new("Frame", {
			Name = "Badge",
			Size = UDim2.fromOffset(spec.Area, spec.Area),
			AnchorPoint = CENTER,
			Position = UDim2.fromOffset(spec.Center.X, spec.DropFrom),
			BackgroundTransparency = 1,
			ZIndex = 2,
		}, canvas)
		local piece = track("badge", root)
		local sunburst: Frame = Kit.new("Frame", {
			Name = "Sunburst",
			Size = UDim2.fromOffset(spec.Sunburst, spec.Sunburst),
			AnchorPoint = CENTER,
			Position = MIDDLE,
			BackgroundTransparency = 1,
			ZIndex = 2,
		}, root)
		local points: { Frame } = {}
		for i = 1, spec.SunburstPoints do
			local point: Frame = Kit.new("Frame", {
				Name = "Point" .. i,
				Size = UDim2.fromScale(1, 1),
				AnchorPoint = CENTER,
				Position = MIDDLE,
				Rotation = (i - 1) * 90 / spec.SunburstPoints,
				BackgroundColor3 = data.accent,
				BackgroundTransparency = spec.SunburstTransparency,
				BorderSizePixel = 0,
				ZIndex = 2,
			}, sunburst)
			Kit.new("UICorner", { CornerRadius = UDim.new(0, TUNING.Card.Corner) }, point)
			table.insert(points, point)
		end
		local holder, glow, sheen = emblem(root, spec.Size, 3)
		local pop: UIScale = Kit.new("UIScale", { Name = "Pop", Scale = 1 }, holder)
		local pulse: UIScale = Kit.new("UIScale", { Name = "Pulse", Scale = 1 }, glow)
		registerTree(piece.fades, root)

		local fall = seconds("Drop")
		tween(
			piece,
			root,
			fall,
			{ Position = UDim2.fromOffset(spec.Center.X, spec.Center.Y) },
			if reduced then Enum.EasingStyle.Quad else Enum.EasingStyle.Bounce
		)
		local contact = if reduced then fall else fall * spec.ContactShare
		later(contact, function()
			if not piece.alive or piece.retiring then
				return
			end
			sound(TUNING.Sounds.Badge)
			tween(piece, sheen, seconds("Sheen"), { Offset = Vector2.new(1, 0) }, nil, Enum.EasingDirection.InOut)
			if reduced then
				return
			end
			pop.Scale = spec.PopScale
			tween(piece, pop, seconds("Pop"), { Scale = 1 }, Enum.EasingStyle.Back)
			flash(tierColor)
			burst(piece, root)
			-- Each point spins itself (a full turn per loop, so the restart is seamless).
			for _, point in points do
				tween(piece, point, seconds("Spin"), { Rotation = point.Rotation + 360 }, Enum.EasingStyle.Linear, nil, -1)
			end
			tween(
				piece,
				pulse,
				seconds("Pulse"),
				{ Scale = TUNING.Emblem.PulseScale },
				Enum.EasingStyle.Sine,
				Enum.EasingDirection.InOut,
				-1,
				true
			)
		end)
		return math.max(fall, contact + (if reduced then 0 else seconds("Burst")))
	end

	local function showBanner(): number
		if destroyed then
			return 0
		end
		drop("banner")
		local spec = TUNING.Banner
		local root: Frame = Kit.new("Frame", {
			Name = "Banner",
			Size = UDim2.fromOffset(spec.Width, spec.Height + 2 * (spec.StreakGap + spec.Streak)),
			AnchorPoint = CENTER,
			Position = UDim2.fromOffset(TUNING.Canvas.X / 2, spec.CenterY),
			Rotation = spec.Tilt,
			BackgroundTransparency = 1,
			ZIndex = 4,
		}, canvas)
		local piece = track("banner", root)
		local band: Frame = Kit.new("Frame", {
			Name = "Band",
			Size = UDim2.new(1, 0, 0, spec.Height),
			AnchorPoint = CENTER,
			Position = UDim2.new(0.5, -spec.Width, 0.5, 0),
			BackgroundColor3 = COLORS.White,
			BackgroundTransparency = spec.BandTransparency,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, root)
		local tint = data.accent:Lerp(COLORS.Graphite, spec.BandShade)
		Kit.new("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, COLORS.Graphite),
				ColorSequenceKeypoint.new(0.5 - spec.BandSpread, COLORS.Graphite),
				ColorSequenceKeypoint.new(0.5, tint),
				ColorSequenceKeypoint.new(0.5 + spec.BandSpread, COLORS.Graphite),
				ColorSequenceKeypoint.new(1, COLORS.Graphite),
			}),
		}, band)
		for _, edge in { 0, 1 } do
			Kit.new("Frame", {
				Name = if edge == 0 then "EdgeTop" else "EdgeBottom",
				Size = UDim2.new(1, 0, 0, spec.Edge),
				AnchorPoint = Vector2.new(0, edge),
				Position = UDim2.fromScale(0, edge),
				BackgroundColor3 = tierColor,
				BorderSizePixel = 0,
				ZIndex = 5,
			}, band)
		end
		local streaks: { Frame } = {}
		for _, edge in { 0, 1 } do
			table.insert(
				streaks,
				Kit.new("Frame", {
					Name = if edge == 0 then "StreakTop" else "StreakBottom",
					Size = UDim2.new(1, 0, 0, spec.Streak),
					AnchorPoint = Vector2.new(0.5, edge),
					Position = UDim2.new(0.5, spec.Width, edge, 0),
					BackgroundColor3 = data.accent,
					BackgroundTransparency = spec.StreakTransparency,
					BorderSizePixel = 0,
					ZIndex = 4,
				}, root)
			)
		end
		local travel = if reduced then 0 else spec.TextTravel
		local words: Frame = Kit.new("Frame", {
			Name = "Words",
			Size = UDim2.fromOffset(spec.TextWidth, spec.Height),
			AnchorPoint = CENTER,
			Position = UDim2.new(0.5, travel, 0.5, 0),
			BackgroundTransparency = 1,
			ZIndex = 6,
		}, root)
		local tier = Kit.text(
			words,
			string.upper(data.tier),
			UDim2.fromScale(1, spec.TierShare),
			UDim2.fromScale(0.5, spec.TierTop),
			Vector2.new(0.5, 0),
			{ name = "Tier", font = FONTS.Heavy, color = COLORS.White, maxTextSize = TUNING.Text.Tier, zIndex = 6 }
		)
		Kit.new("UIGradient", {
			Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0, tierColor),
				ColorSequenceKeypoint.new(0.5, COLORS.White),
				ColorSequenceKeypoint.new(1, tierColor),
			}),
		}, tier)
		Kit.new("UIStroke", { Color = TUNING.Ink, Thickness = spec.TierStroke }, tier)
		local name = Kit.text(
			words,
			nameLine,
			UDim2.fromScale(1, spec.NameShare),
			UDim2.fromScale(0.5, spec.NameTop),
			Vector2.new(0.5, 0),
			{ name = "Name", font = FONTS.Heavy, color = COLORS.Text, maxTextSize = TUNING.Text.Name, zIndex = 6 }
		)
		Kit.new("UIStroke", { Color = TUNING.Ink, Thickness = spec.NameStroke }, name)
		local shine: Frame = Kit.new("Frame", {
			Name = "Shine",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = COLORS.White,
			BorderSizePixel = 0,
			ZIndex = 7,
		}, words)
		local sheen: UIGradient = Kit.new("UIGradient", {
			Transparency = SHEEN,
			Rotation = spec.SheenTilt,
			Offset = Vector2.new(-1, 0),
		}, shine)
		registerTree(piece.fades, root)
		local wordFades: { Fade } = {}
		registerTree(wordFades, words)
		setAlpha(wordFades, 1)

		local sweep = seconds("Sweep")
		local textDelay = seconds("TextDelay")
		local textIn = seconds("TextIn")
		local streak = if reduced then sweep else seconds("Streak")
		tween(piece, band, sweep, { Position = MIDDLE }, Enum.EasingStyle.Quint)
		for i, frame in streaks do
			local edge = i - 1
			tween(piece, frame, streak, { Position = UDim2.fromScale(0.5, edge) }, Enum.EasingStyle.Quint, nil, 0, false, textDelay)
		end
		tween(piece, words, textIn, { Position = MIDDLE }, Enum.EasingStyle.Quint, nil, 0, false, textDelay)
		fadeList(piece, wordFades, 0, textIn, textDelay)
		tween(
			piece,
			sheen,
			seconds("Sheen"),
			{ Offset = Vector2.new(1, 0) },
			nil,
			Enum.EasingDirection.InOut,
			0,
			false,
			textDelay + textIn
		)
		sound(TUNING.Sounds.Banner)
		return math.max(sweep, textDelay + streak, textDelay + textIn)
	end

	local function showStats(): number
		if destroyed then
			return 0
		end
		local swap = seconds("Swap")
		retire("badge", swap)
		retire("banner", swap)
		drop("card")
		local spec = TUNING.Card
		local text = TUNING.Text
		local rest = UDim2.fromOffset(spec.Center.X, spec.Center.Y)
		local root: Frame = Kit.new("Frame", {
			Name = "StatsCard",
			Size = UDim2.fromOffset(spec.Size.X, spec.Size.Y),
			AnchorPoint = CENTER,
			Position = UDim2.fromOffset(spec.Center.X, spec.Center.Y + (if reduced then 0 else spec.Rise)),
			BackgroundTransparency = 1,
			ZIndex = 8,
		}, canvas)
		local piece = track("card", root)
		Kit.panel(root, UDim2.fromScale(1, 1), UDim2.fromScale(0, 0), nil, { name = "Plate", outline = tierColor, zIndex = 1 })

		-- Hero column: emblem, name, tier chip, role, look.
		local heroHeight = spec.Size.Y - 2 * spec.Inset
		local hero: Frame = Kit.new("Frame", {
			Name = "Hero",
			Size = UDim2.fromOffset(spec.Left, heroHeight),
			Position = UDim2.fromOffset(spec.Inset, spec.Inset),
			BackgroundColor3 = data.accent,
			BackgroundTransparency = spec.HeroTransparency,
			BorderSizePixel = 0,
			ZIndex = 2,
		}, root)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, spec.Corner) }, hero)
		Kit.new("UIGradient", { Transparency = NumberSequence.new(0, spec.HeroFade), Rotation = 90 }, hero)
		local mark = emblem(hero, spec.Emblem, 3)
		mark.Position = UDim2.new(0.5, 0, 0, spec.EmblemY)
		local function heroText(value: string, y: number, height: number, size: number, color: Color3, font: Enum.Font, label: string)
			Kit.text(
				hero,
				value,
				UDim2.fromOffset(spec.NameW, height),
				UDim2.new(0.5, 0, 0, y),
				Vector2.new(0.5, 0),
				{ name = label, font = font, color = color, maxTextSize = size, zIndex = 4 }
			)
		end
		heroText(string.upper(data.displayName), spec.NameY, spec.NameH, text.CardName, COLORS.Text, FONTS.Heavy, "Name")
		local chip: Frame = Kit.new("Frame", {
			Name = "Tier",
			Size = UDim2.fromOffset(spec.ChipW, spec.ChipH),
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, spec.ChipY),
			BackgroundColor3 = tierColor,
			BorderSizePixel = 0,
			ZIndex = 4,
		}, hero)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, spec.Corner) }, chip)
		Kit.text(chip, string.upper(data.tier), UDim2.new(1, -spec.SkillPad, 1, -4), MIDDLE, CENTER, {
			name = "Label",
			font = FONTS.Heavy,
			color = TUNING.Ink,
			maxTextSize = text.Chip,
			zIndex = 5,
		})
		local chipShine: Frame = Kit.new("Frame", {
			Name = "Shine",
			Size = UDim2.fromScale(1, 1),
			BackgroundColor3 = COLORS.White,
			BorderSizePixel = 0,
			ZIndex = 6,
		}, chip)
		Kit.new("UICorner", { CornerRadius = UDim.new(0, spec.Corner) }, chipShine)
		local chipSheen: UIGradient = Kit.new("UIGradient", {
			Transparency = SHEEN,
			Rotation = TUNING.Banner.SheenTilt,
			Offset = Vector2.new(-1, 0),
		}, chipShine)
		if data.role then
			heroText(string.upper(data.role), spec.RoleY, spec.SmallH, text.Small, COLORS.Muted, FONTS.Bold, "Role")
		end
		heroText(string.format(TUNING.LookFormat, data.look), spec.LookY, spec.SmallH, text.Small, data.accent, FONTS.Heavy, "Look")

		-- Numbers column: stat bars, then the skill names.
		local left = spec.Inset + spec.Left + spec.Gap
		local width = spec.Size.X - left - spec.Inset
		local numbers: Frame = Kit.new("Frame", {
			Name = "Numbers",
			Size = UDim2.fromOffset(width, spec.Size.Y - 2 * spec.Pad),
			Position = UDim2.fromOffset(left, spec.Pad),
			BackgroundTransparency = 1,
			ZIndex = 2,
		}, root)
		local function header(value: string, y: number)
			Kit.slash(numbers, {
				size = UDim2.fromOffset(spec.SlashSize, spec.SlashSize),
				position = UDim2.fromOffset(0, y + spec.HeaderH / 2),
				anchor = Vector2.new(0, 0.5),
				zIndex = 3,
			})
			Kit.text(
				numbers,
				value,
				UDim2.fromOffset(width - spec.SlashSize - spec.SlashGap, spec.HeaderH),
				UDim2.fromOffset(spec.SlashSize + spec.SlashGap, y),
				nil,
				{
					name = "Header",
					font = FONTS.Heavy,
					color = data.accent,
					maxTextSize = text.Header,
					alignX = Enum.TextXAlignment.Left,
					zIndex = 3,
				}
			)
		end
		local bars: { Bar } = {}
		local y = 0
		if #data.stats > 0 then
			header(TUNING.Labels.Stats, y)
			y += spec.HeaderH + spec.HeaderGap
		end
		local trackWidth = width - spec.LabelW - spec.ValueW - 2 * spec.ColGap
		for i, stat in data.stats do
			local row: Frame = Kit.new("Frame", {
				Name = "Stat" .. i,
				Size = UDim2.new(1, 0, 0, spec.RowHeight),
				Position = UDim2.fromOffset(0, y),
				BackgroundTransparency = 1,
				ZIndex = 3,
			}, numbers)
			Kit.text(row, string.upper(stat.label), UDim2.new(0, spec.LabelW, 1, -4), UDim2.fromOffset(0, 2), nil, {
				name = "Label",
				font = FONTS.Bold,
				maxTextSize = text.Label,
				alignX = Enum.TextXAlignment.Left,
				zIndex = 3,
			})
			local track: Frame = Kit.new("Frame", {
				Name = "Track",
				Size = UDim2.fromOffset(trackWidth, spec.TrackH),
				AnchorPoint = Vector2.new(0, 0.5),
				Position = UDim2.new(0, spec.LabelW + spec.ColGap, 0.5, 0),
				BackgroundColor3 = COLORS.Track,
				BorderSizePixel = 0,
				ZIndex = 3,
			}, row)
			Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, track)
			local fill: Frame = Kit.new("Frame", {
				Name = "Fill",
				Size = UDim2.fromScale(0, 1),
				BackgroundColor3 = COLORS.White,
				BorderSizePixel = 0,
				ZIndex = 4,
			}, track)
			Kit.new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, fill)
			Kit.new("UIGradient", { Color = ColorSequence.new(data.accent, tierColor) }, fill)
			local value = Kit.text(row, valueText(stat, 0), UDim2.new(0, spec.ValueW, 1, -4), UDim2.new(1, 0, 0, 2), Vector2.new(1, 0), {
				name = "Value",
				font = FONTS.Heavy,
				maxTextSize = text.Value,
				alignX = Enum.TextXAlignment.Right,
				zIndex = 3,
			})
			local ratio = math.clamp(stat.value / stat.max, 0, 1)
			if stat.value > 0 then
				ratio = math.max(ratio, spec.MinBar)
			end
			table.insert(bars, { fill = fill, value = value, stat = stat, ratio = ratio })
			y += spec.RowHeight
		end
		if #data.skills > 0 then
			if #data.stats > 0 then
				y += spec.SectionGap
			end
			header(TUNING.Labels.Skills, y)
			y += spec.HeaderH + spec.HeaderGap
			local grid: Frame = Kit.new("Frame", {
				Name = "Skills",
				Size = UDim2.new(1, 0, 0, 2 * spec.SkillH + spec.SkillGap),
				Position = UDim2.fromOffset(0, y),
				BackgroundTransparency = 1,
				ZIndex = 3,
			}, numbers)
			Kit.new("UIGridLayout", {
				CellSize = UDim2.new(0.5, -spec.SkillGap / 2, 0, spec.SkillH),
				CellPadding = UDim2.fromOffset(spec.SkillGap, spec.SkillGap),
				FillDirection = Enum.FillDirection.Horizontal,
				SortOrder = Enum.SortOrder.LayoutOrder,
			}, grid)
			for i, skill in data.skills do
				local cell: Frame = Kit.new("Frame", {
					Name = "Skill" .. i,
					LayoutOrder = i,
					BackgroundColor3 = COLORS.GraphiteRaised,
					BorderSizePixel = 0,
					ZIndex = 3,
				}, grid)
				Kit.new("UICorner", { CornerRadius = UDim.new(0, spec.Corner) }, cell)
				Kit.new("UIStroke", {
					Color = data.accent,
					Thickness = 1,
					Transparency = spec.SkillStroke,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
				}, cell)
				Kit.text(cell, skill, UDim2.new(1, -spec.SkillPad, 1, -6), MIDDLE, CENTER, {
					name = "Label",
					font = FONTS.Heavy,
					maxTextSize = text.Skill,
					zIndex = 4,
				})
			end
		end
		registerTree(piece.fades, root)
		setAlpha(piece.fades, 1)

		local cardIn = seconds("CardIn")
		local fill = seconds("Fill")
		local stagger = seconds("Stagger")
		tween(piece, root, cardIn, { Position = rest }, if reduced then Enum.EasingStyle.Quad else Enum.EasingStyle.Back)
		fadeList(piece, piece.fades, 0, cardIn)
		tween(
			piece,
			chipSheen,
			seconds("Sheen"),
			{ Offset = Vector2.new(1, 0) },
			nil,
			Enum.EasingDirection.InOut,
			0,
			false,
			cardIn
		)
		for i, bar in bars do
			tween(
				piece,
				bar.fill,
				fill,
				{ Size = UDim2.fromScale(bar.ratio, 1) },
				Enum.EasingStyle.Quint,
				nil,
				0,
				false,
				cardIn + (i - 1) * stagger
			)
		end
		if #bars > 0 then
			-- The numbers count up with the same easing as their bars.
			local started = os.clock()
			local counter: RBXScriptConnection? = nil
			counter = RunService.Heartbeat:Connect(function()
				if not piece.alive then
					return
				end
				local elapsed = os.clock() - started
				local done = true
				for i, bar in bars do
					local progress = if fill > 0 then math.clamp((elapsed - cardIn - (i - 1) * stagger) / fill, 0, 1) else 1
					if progress < 1 then
						done = false
					end
					local eased = TweenService:GetValue(progress, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
					bar.value.Text = valueText(bar.stat, bar.stat.value * eased)
				end
				if done and counter then
					counter:Disconnect()
				end
			end)
			if counter then
				table.insert(piece.connections, counter)
			end
			later(cardIn, function()
				if piece.alive and not piece.retiring then
					sound(TUNING.Sounds.Stats)
				end
			end)
		end
		return cardIn + (if #bars > 0 then fill + (#bars - 1) * stagger else 0)
	end

	local function hideAll(duration: number?)
		if destroyed then
			return
		end
		local fade = if finite(duration) then math.clamp(duration :: number, 0, TUNING.MaxHideSeconds) else seconds("Hide")
		local names: { string } = {}
		for name in pieces do
			table.insert(names, name)
		end
		for _, name in names do
			retire(name, fade)
		end
	end

	local function destroyAll()
		if destroyed then
			return
		end
		destroyed = true
		for _, piece in all do
			kill(piece)
		end
		table.clear(all)
		table.clear(pieces)
		local running = coroutine.running()
		for _, waiting in threads do
			if waiting ~= running and coroutine.status(waiting) == "suspended" then
				task.cancel(waiting)
			end
		end
		table.clear(threads)
		gui:Destroy()
	end

	later(TUNING.FailsafeSeconds, destroyAll)

	local reveal: Reveal = {
		badge = function(_: Reveal): number
			return showBadge()
		end,
		banner = function(_: Reveal): number
			return showBanner()
		end,
		stats = function(_: Reveal): number
			return showStats()
		end,
		hide = function(_: Reveal, duration: number?)
			hideAll(duration)
		end,
		destroy = function(_: Reveal)
			destroyAll()
		end,
		isAlive = function(_: Reveal): boolean
			return not destroyed
		end,
	}
	return reveal
end

return RarityReveal
