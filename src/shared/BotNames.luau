--!strict
-- Bot names and the bot marker, kept in one place.
--   Server: BotSystem calls BotNames.generate(isTaken) once per bot. The name is the bot's for its
--   whole life: the model is BotNames.modelName(name) ("Bot <name>") and Humanoid.DisplayName is the
--   bare name, so the overhead label shows just the name.
--   Clients: BotNames.fromModelName("Bot X") -> "X" (nil for anything else), and
--   BotNames.richTag(textSize?) -> the small grey marker for the scoreboard and the kill feed. Its
--   text, colour and size are Config.Session.BotTag / BotTagColor / BotTagScale.
-- Names are built from the word parts below with optional casing, an optional underscore and
-- optional suffix digits, in the Roblox username shape (3 to 20 letters and digits, at most one
-- "_", never first or last). Every part is family friendly; digit runs in BANNED_DIGITS are skipped.

local Config = require(script.Parent.Config)

local BotNames = {}

BotNames.MODEL_PREFIX = "Bot "

-- Word parts. Edit freely: keep them short (the pair plus digits must fit in 20 characters).
local FIRST: { string } = {
	"Shadow", "Nova", "Kilo", "Echo", "Swift", "Frost", "Iron", "Neon", "Pixel", "Turbo",
	"Lunar", "Solar", "Rapid", "Silent", "Storm", "Cosmic", "Crimson", "Golden", "Silver", "Hyper",
	"Mega", "Blaze", "Cyber", "Arctic", "Thunder", "Rogue", "Lucky", "Sneaky", "Mighty", "Quantum",
	"Copper", "Cobalt", "Jade", "Rusty", "Zippy", "Atomic", "Delta", "Bravo", "Sierra", "Orbit",
	"Glitch", "Velvet", "Tango", "Ember", "Static", "Polar", "Alpha", "Retro", "Comet", "Vortex",
}
local SECOND: { string } = {
	"Fox", "Strike", "Drift", "Wolf", "Hawk", "Falcon", "Raven", "Tiger", "Panda", "Otter",
	"Rocket", "Spark", "Bolt", "Byte", "Pulse", "Runner", "Ranger", "Pilot", "Ninja", "Knight",
	"Shark", "Lynx", "Badger", "Gecko", "Phoenix", "Dragon", "Ace", "Volt", "Flare", "Jet",
	"Wave", "Rider", "Scout", "Owl", "Bear", "Fang", "Dash", "Blitz", "Rex", "Zero",
	"Edge", "Shot", "Gamer", "Sniper", "Hopper", "Comet", "Storm", "Pixel", "Viper", "Mamba",
}
-- Digit runs a bot name never contains.
local BANNED_DIGITS: { string } = { "69", "88", "420", "666" }

type Style = "Pascal" | "PascalDigits" | "PascalUnderDigits" | "LowerUnder" | "LowerUnderDigits" | "LowerDigits" | "WordUnderDigits"
-- How often each shape comes up (relative weights).
local STYLES: { { style: Style, weight: number } } = {
	{ style = "Pascal", weight = 3 }, -- NovaStrike
	{ style = "PascalDigits", weight = 3 }, -- ShadowFox77
	{ style = "PascalUnderDigits", weight = 3 }, -- ShadowFox_482
	{ style = "LowerUnder", weight = 1 }, -- kilo_drift
	{ style = "LowerUnderDigits", weight = 2 }, -- kilo_drift77
	{ style = "LowerDigits", weight = 1 }, -- echohawk2041
	{ style = "WordUnderDigits", weight = 1 }, -- Raven_309
}

local MIN_LENGTH = 3
local MAX_LENGTH = 20
local ATTEMPTS = 60 -- random tries before the numbered fallback
local FALLBACK_LIMIT = 10000

local rng = Random.new()
local fallbackCount = 0

local function pick(list: { string }): string
	return list[rng:NextInteger(1, #list)]
end

local function pickStyle(): Style
	local total = 0
	for _, entry in STYLES do
		total += entry.weight
	end
	local roll = rng:NextNumber() * total
	for _, entry in STYLES do
		roll -= entry.weight
		if roll <= 0 then
			return entry.style
		end
	end
	return STYLES[1].style
end

local function clean(digitsText: string): boolean
	for _, banned in BANNED_DIGITS do
		if string.find(digitsText, banned, 1, true) then
			return false
		end
	end
	return true
end

-- 1 to 4 digits, two or three most often.
local function digits(): string
	for _ = 1, 10 do
		local roll = rng:NextNumber()
		local length = if roll < 0.1 then 1 elseif roll < 0.5 then 2 elseif roll < 0.8 then 3 else 4
		local value = rng:NextInteger(0, 10 ^ length - 1)
		local text = string.format("%0" .. tostring(length) .. "d", value)
		if clean(text) then
			return text
		end
	end
	return "7"
end

local function compose(): string
	local first = pick(FIRST)
	local second = pick(SECOND)
	if second == first then
		second = SECOND[1]
	end
	local style = pickStyle()
	if style == "Pascal" then
		return first .. second
	elseif style == "PascalDigits" then
		return first .. second .. digits()
	elseif style == "PascalUnderDigits" then
		return first .. second .. "_" .. digits()
	elseif style == "LowerUnder" then
		return string.lower(first) .. "_" .. string.lower(second)
	elseif style == "LowerUnderDigits" then
		return string.lower(first) .. "_" .. string.lower(second) .. digits()
	elseif style == "LowerDigits" then
		return string.lower(first .. second) .. digits()
	end
	-- WordUnderDigits
	return (if rng:NextNumber() < 0.5 then first else second) .. "_" .. digits()
end

-- The Roblox username shape.
function BotNames.valid(name: string): boolean
	if #name < MIN_LENGTH or #name > MAX_LENGTH then
		return false
	end
	if string.find(name, "^[%w_]+$") == nil then
		return false
	end
	local _, underscores = string.gsub(name, "_", "")
	if underscores > 1 then
		return false
	end
	return string.sub(name, 1, 1) ~= "_" and string.sub(name, -1) ~= "_"
end

-- A new name that `isTaken` rejects nowhere (BotSystem passes a check against the names it has
-- handed out and every player's Name and DisplayName in the server).
function BotNames.generate(isTaken: ((string) -> boolean)?): string
	for _ = 1, ATTEMPTS do
		local name = compose()
		if BotNames.valid(name) and not (isTaken and isTaken(name)) then
			return name
		end
	end
	-- Practically unreachable (thousands of combinations): a numbered name that is still free.
	local name = "Scout_1000"
	for _ = 1, FALLBACK_LIMIT do
		fallbackCount += 1
		local suffix = tostring(1000 + fallbackCount)
		name = pick(SECOND) .. "_" .. suffix
		-- The banned digit runs apply here too (1069, 1088, 1420, 1666 ...).
		if clean(suffix) and BotNames.valid(name) and not (isTaken and isTaken(name)) then
			return name
		end
	end
	return name
end

function BotNames.modelName(name: string): string
	return BotNames.MODEL_PREFIX .. name
end

-- "Bot ShadowFox_482" -> "ShadowFox_482"; nil when the text is not a bot model name.
function BotNames.fromModelName(text: string): string?
	local prefix = BotNames.MODEL_PREFIX
	if #text > #prefix and string.sub(text, 1, #prefix) == prefix then
		return string.sub(text, #prefix + 1)
	end
	return nil
end

function BotNames.escape(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

-- The marker as RichText ("" when Config.Session.BotTag is empty). `nameTextSize` is the size of
-- the name it follows, for labels with a fixed TextSize; leave it nil on TextScaled labels.
function BotNames.richTag(nameTextSize: number?): string
	local settings = Config.Session
	local tag = settings.BotTag
	if tag == "" then
		return ""
	end
	local sizeAttr = ""
	if nameTextSize then
		sizeAttr = string.format(' size="%d"', math.max(1, math.floor(nameTextSize * settings.BotTagScale + 0.5)))
	end
	return string.format('<font color="#%s"%s>%s</font>', settings.BotTagColor:ToHex(), sizeAttr, BotNames.escape(tag))
end

return BotNames
