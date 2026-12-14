--!strict
-- [DragonV2] Shared helpers for the dragon client modules (RoofGnawerController, DragonTelegraphs,
-- DragonVfx, DragonAnimator, DragonRiderHud, DragonStatusHud). Presentation only.
--   * Loads src/shared/Encounters/DragonConfig.luau defensively (pcall, retried) with fallbacks, so the
--     client keeps working if the server lane renames or has not shipped a value yet.
--   * Small instance helpers (fx parts, sounds, ground raycast), team / variant colours, reduce-motion
--     scale and a local camera-shake accumulator the ride / snatch / match cameras read.

local Debris = game:GetService("Debris")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("CrosswireShared")
local Config = require(Shared:WaitForChild("Config")) :: any
local TeamUtil = require(Shared.Util.TeamUtil) :: any
local EffectsController = require(script.Parent.EffectsController) :: any

local DragonKit = {}

local RG = Config.RoofGnawer or {}
local player = Players.LocalPlayer

DragonKit.TAGS = { "BlacklineRoofGnawer", "BlacklineDragon" }
DragonKit.WHITE = Color3.new(1, 1, 1)
DragonKit.PANEL = Color3.fromRGB(14, 15, 18)
DragonKit.RED = Color3.fromRGB(239, 74, 64)
DragonKit.WILD = Color3.fromRGB(255, 112, 24) -- hot orange: wild telegraphs (default when no variant colour)
DragonKit.DANGER = Color3.fromRGB(255, 40, 36)
DragonKit.RIDER = Color3.fromRGB(255, 196, 64)
DragonKit.FLAME = Color3.fromRGB(255, 132, 36)
DragonKit.FLAME_HOT = Color3.fromRGB(255, 236, 150)
DragonKit.FLAME_CORE = Color3.fromRGB(150, 120, 255) -- blue-violet core of the breath
DragonKit.EMBER = Color3.fromRGB(255, 92, 20)
DragonKit.SMOKE = Color3.fromRGB(58, 52, 54)
DragonKit.FLAT = CFrame.Angles(0, 0, math.rad(90)) -- a cylinder's axis is X: this lays it flat

DragonKit.TEX_FIRE = "rbxasset://textures/particles/fire_main.dds"
DragonKit.TEX_SPARK = "rbxasset://textures/particles/fire_sparks_main.dds"
DragonKit.TEX_SMOKE = "rbxasset://textures/particles/smoke_main.dds"
DragonKit.TEX_SPARKLE = "rbxasset://textures/particles/sparkles_main.dds"

-- Config -------------------------------------------------------------------------------------------------

local FALLBACK_SKILLS: { [string]: { [string]: any } } = {
	breath = {
		displayName = "Dragon Breath",
		windup = 0.7,
		active = 1.8,
		cooldown = 8,
		range = 34,
		angle = 44,
		offensive = true,
	},
	bomb = {
		displayName = "Fire Bomb",
		windup = 0.45,
		flight = 1.1,
		cooldown = 6,
		range = 75,
		radius = 9,
		offensive = true,
	},
	dive = {
		displayName = "Dive Strike",
		windup = 0.9,
		active = 0.7,
		cooldown = 11,
		range = 60,
		radius = 10,
		offensive = true,
	},
	burst = {
		displayName = "Wing Burst",
		windup = 0.4,
		active = 0.3,
		cooldown = 7,
		radius = 20,
		angle = 120,
		offensive = true,
	},
	dash = { displayName = "Dash", windup = 0, active = 0.35, cooldown = 3.5, distance = 26, offensive = false },
	sight = {
		displayName = "Dragon Sight",
		windup = 0.3,
		active = 4,
		cooldown = 0,
		range = 130,
		pingSeconds = 1.5,
		oncePerRide = true,
	},
}
local FALLBACK_MOVES: { [string]: { [string]: any } } = {
	pounce = { displayName = "Perch Pounce", windup = 1.3 },
	tail = { displayName = "Tail Sweep", windup = 1.0 },
	spit = { displayName = "Ember Spit", windup = 1.1 },
	shove = { displayName = "Wing Shove", windup = 0.8 },
	snatch = { displayName = "Claw Snatch", windup = 1.3 },
}

local cached: any = nil
local nextTry = 0

--- DragonConfig (or nil while it is missing / failing). Retried every 10 s.
function DragonKit.config(): any
	if cached ~= nil then
		return cached
	end
	if os.clock() < nextTry then
		return nil
	end
	nextTry = os.clock() + 10
	local folder = Shared:FindFirstChild("Encounters")
	local module = if folder then folder:FindFirstChild("DragonConfig") else nil
	if module and module:IsA("ModuleScript") then
		local ok, result = pcall(require, module)
		if ok and type(result) == "table" then
			cached = result
		end
	end
	return cached
end

local function section(path: { string }): any
	local node = DragonKit.config()
	for _, key in path do
		if type(node) ~= "table" then
			return nil
		end
		node = node[key]
	end
	return node
end

function DragonKit.skill(id: string): { [string]: any }
	local skills = section({ "Mounted", "Skills" })
	local found = if type(skills) == "table" then skills[id] else nil
	return if type(found) == "table" then found else (FALLBACK_SKILLS[id] or { displayName = id })
end

function DragonKit.move(id: string): { [string]: any }
	local moves = section({ "Wild", "Moves" })
	local found = if type(moves) == "table" then moves[id] else nil
	return if type(found) == "table" then found else (FALLBACK_MOVES[id] or { displayName = id })
end

function DragonKit.num(t: { [string]: any }?, key: string, fallback: number): number
	local v = if t then t[key] else nil
	return if type(v) == "number" and v == v then v else fallback
end

function DragonKit.displayName(id: string): string
	local entry = if FALLBACK_SKILLS[id] then DragonKit.skill(id) else DragonKit.move(id)
	local name = entry.displayName
	return if type(name) == "string" then name else id
end

function DragonKit.mountedValue(key: string, fallback: number): number
	local mounted = section({ "Mounted" })
	return DragonKit.num(if type(mounted) == "table" then mounted else nil, key, fallback)
end

function DragonKit.claimValue(key: string, fallback: number): number
	local claim = section({ "Claim" })
	return DragonKit.num(if type(claim) == "table" then claim else nil, key, fallback)
end

function DragonKit.wildValue(key: string, fallback: number): number
	local wild = section({ "Wild" })
	return DragonKit.num(if type(wild) == "table" then wild else nil, key, fallback)
end

function DragonKit.flightOffset(key: string, fallback: Vector3): Vector3
	local flight = section({ "Flight" })
	local v = if type(flight) == "table" then flight[key] else nil
	return if typeof(v) == "Vector3" then v else fallback
end

--- Variant entry for a dragon model (attribute Variant), with safe defaults.
function DragonKit.variant(model: Instance?): { [string]: any }
	local id = if model then model:GetAttribute("Variant") else nil
	local variants = section({ "Variants" })
	local found = if type(variants) == "table"
		then (variants[if type(id) == "string" then id else "default"] or variants.default)
		else nil
	if type(found) == "table" then
		return found
	end
	return {
		displayName = if id == "basalt" then "Ash Dragon" else "Roof Gnawer",
		eyeColor = RG.EyeColor or Color3.fromRGB(190, 90, 255),
		throatColor = if id == "basalt" then Color3.fromRGB(255, 150, 40) else Color3.fromRGB(200, 120, 255),
		telegraphColor = if id == "basalt" then DragonKit.WILD else (RG.CircleColor or DragonKit.WILD),
	}
end

function DragonKit.variantColor(model: Instance?, key: string, fallback: Color3): Color3
	local v = DragonKit.variant(model)[key]
	return if typeof(v) == "Color3" then v else fallback
end

-- Generic helpers -----------------------------------------------------------------------------------------

function DragonKit.serverNow(): number
	return workspace:GetServerTimeNow()
end

function DragonKit.numberAttr(inst: Instance?, key: string): number?
	if inst == nil then
		return nil
	end
	local value = inst:GetAttribute(key)
	return if type(value) == "number" and value == value then value else nil
end

function DragonKit.make(className: string, props: { [string]: any }, parent: Instance?): any
	local inst = Instance.new(className)
	for k, v in props do
		(inst :: any)[k] = v
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

function DragonKit.folder(): Instance
	local ok, folder = pcall(EffectsController.folder)
	if ok and typeof(folder) == "Instance" then
		return folder
	end
	return workspace
end

function DragonKit.fxPart(
	name: string,
	size: Vector3,
	cframe: CFrame,
	color: Color3,
	transparency: number,
	shape: Enum.PartType?,
	className: string?
): BasePart
	local p = Instance.new(className or "Part") :: any
	p.Name = name
	if shape and p:IsA("Part") then
		p.Shape = shape
	end
	p.Size = size
	p.CFrame = cframe
	p.Color = color
	p.Transparency = transparency
	p.Material = Enum.Material.Neon
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Locked = true
	p.Parent = DragonKit.folder()
	return p
end

--- Invisible anchored holder for emitters / lights.
function DragonKit.holder(name: string, cframe: CFrame): BasePart
	return DragonKit.fxPart(name, Vector3.new(0.2, 0.2, 0.2), cframe, DragonKit.WHITE, 1)
end

function DragonKit.seq(points: { { number } }): NumberSequence
	local keys = {}
	for _, p in points do
		table.insert(keys, NumberSequenceKeypoint.new(p[1], p[2], p[3] or 0))
	end
	return NumberSequence.new(keys)
end

function DragonKit.colors(points: { { any } }): ColorSequence
	local keys = {}
	for _, p in points do
		table.insert(keys, ColorSequenceKeypoint.new(p[1], p[2]))
	end
	return ColorSequence.new(keys)
end

local SOUNDS = RG.Sounds or {}

--- Plays one of Config.RoofGnawer.Sounds (Wingbeat / Screech / Impact / Flame) at a point.
function DragonKit.playSound(name: string, at: Vector3, volumeScale: number?, speedScale: number?)
	local spec = SOUNDS[name]
	if type(spec) ~= "table" or type(spec.Id) ~= "string" then
		return
	end
	local holder = Instance.new("Attachment")
	holder.Name = "DragonSfx"
	holder.Parent = workspace.Terrain
	holder.WorldPosition = at
	local sound = Instance.new("Sound")
	sound.SoundId = spec.Id
	sound.Volume = (spec.Volume or 1) * (volumeScale or 1)
	sound.PlaybackSpeed = (spec.Speed or 1) * (speedScale or 1) * (0.94 + math.random() * 0.12)
	sound.RollOffMinDistance = 14
	sound.RollOffMaxDistance = 300
	sound.Parent = holder
	sound:Play()
	Debris:AddItem(holder, 5)
end

local groundParams: RaycastParams? = nil
local groundClock = 0

local function excludeList(): { Instance }
	local list: { Instance } = { DragonKit.folder() }
	for _, other in Players:GetPlayers() do
		if other.Character then
			table.insert(list, other.Character)
		end
	end
	for _, name in { "CrosswireBots", "CrosswireDummies", "BlacklineGadgets", "BlacklineVehicles" } do
		local found = workspace:FindFirstChild(name)
		if found then
			table.insert(list, found)
		end
	end
	local CollectionService = game:GetService("CollectionService")
	for _, tag in DragonKit.TAGS do
		for _, model in CollectionService:GetTagged(tag) do
			table.insert(list, model)
		end
	end
	return list
end

--- Shared exclude params: fx, characters, bots, dragons. Rebuilt every second.
function DragonKit.worldParams(): RaycastParams
	if groundParams == nil or os.clock() > groundClock then
		local p = RaycastParams.new()
		p.FilterType = Enum.RaycastFilterType.Exclude
		p.FilterDescendantsInstances = excludeList()
		p.IgnoreWater = false
		groundParams = p
		groundClock = os.clock() + 1
	end
	return groundParams :: RaycastParams
end

--- Floor point under `at` (searches from a bit above), or nil.
function DragonKit.ground(at: Vector3, depth: number?): (Vector3?, Vector3?)
	local hit = workspace:Raycast(at + Vector3.new(0, 3, 0), Vector3.new(0, -(depth or 40), 0), DragonKit.worldParams())
	if hit then
		return hit.Position, hit.Normal
	end
	return nil, nil
end

function DragonKit.flat(v: Vector3): Vector3
	local f = Vector3.new(v.X, 0, v.Z)
	return if f.Magnitude > 1e-4 then f.Unit else Vector3.new(0, 0, -1)
end

function DragonKit.finiteVector(v: any): boolean
	return typeof(v) == "Vector3" and v.X == v.X and v.Y == v.Y and v.Z == v.Z and v.Magnitude < 1e6
end

-- Teams -------------------------------------------------------------------------------------------------

function DragonKit.myTeam(): string?
	local ok, team = pcall(TeamUtil.teamOf, player)
	return if ok and type(team) == "string" then team else nil
end

function DragonKit.teamColor(team: any): Color3
	local ok, color = pcall(TeamUtil.color, if type(team) == "string" then team else nil)
	return if ok and typeof(color) == "Color3" then color else DragonKit.RIDER
end

function DragonKit.teamName(team: any): string
	local teams = Config.Teams
	local entry = if type(team) == "string" and type(teams) == "table" then teams[team] else nil
	return if type(entry) == "table" and type(entry.DisplayName) == "string" then entry.DisplayName else "?"
end

-- Motion / shake ----------------------------------------------------------------------------------------

local function reduceScale(): number
	local ok, powers = pcall(function()
		return require(Shared.Weapons.Powers) :: any
	end)
	local feel = if ok and type(powers) == "table" then powers.Feel else nil
	local v = if type(feel) == "table" then feel.ReducedMotionScale else nil
	return if type(v) == "number" then v else 0.25
end

local reducedScale: number? = nil

--- 1 normally; Powers.Feel.ReducedMotionScale when the player turned on Reduce Motion.
function DragonKit.motionScale(): number
	local reduced = player:GetAttribute("Setting_reduceMotion") == true
	if not reduced then
		local ok, value = pcall(function()
			return GuiService.ReducedMotionEnabled
		end)
		reduced = ok and value == true
	end
	if not reduced then
		return 1
	end
	if reducedScale == nil then
		reducedScale = reduceScale()
	end
	return reducedScale :: number
end

local trauma = 0

--- Adds camera shake (0..1 range; summed and capped). With `at`, it falls off over `radius` studs
--- from the camera.
function DragonKit.addShake(amount: number, at: Vector3?, radius: number?)
	local scale = 1
	if at then
		local camera = workspace.CurrentCamera
		if camera then
			local d = (camera.CFrame.Position - at).Magnitude
			scale = math.clamp(1 - d / (radius or 90), 0, 1)
		end
	end
	trauma = math.min(1, trauma + amount * scale)
end

--- Decays the shake and returns a camera-space offset CFrame (translation + roll only).
function DragonKit.shakeOffset(dt: number): CFrame
	if trauma <= 0.001 then
		trauma = 0
		return CFrame.identity
	end
	trauma = math.max(0, trauma - dt * 1.6)
	local s = trauma * trauma * DragonKit.motionScale()
	local t = os.clock() * 22
	return CFrame.new(math.noise(t, 1.3) * 1.1 * s, math.noise(t, 7.1) * 0.9 * s, 0)
		* CFrame.Angles(0, 0, math.noise(t, 13.7) * math.rad(4) * s)
end

function DragonKit.shaking(): boolean
	return trauma > 0.001
end

return DragonKit
