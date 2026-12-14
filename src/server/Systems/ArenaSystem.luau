--!strict
-- Map rotation. Floodline Station (the Core map) lives in Workspace as always; the gem 1.0
-- arenas (Blacksite, Frostline, District 09, Canal Ward) are Studio-owned Models stored in
-- ServerStorage.CrosswireArenas. Each match activates one arena: the previous map moves into
-- ServerStorage, the new one moves into Workspace, and its lighting is applied. Only one map is
-- ever in Workspace, so the arenas can all sit at the world origin.
--
-- Arena model contract (set up in Studio, see README "Arenas"):
--   <Arena>.Spawns          SpawnLocations, TeamColor = the team's BrickColor, Neutral = false
--   attribute DisplayName   e.g. "BLACKSITE"
--   attribute Mode          "TDM" (team deathmatch) or "Core"
--   <Arena>.ArenaLighting   Configuration: Lighting property attributes (ClockTime, Brightness, ...)
--                           plus effect children (Atmosphere, ColorCorrectionEffect, BloomEffect, Sky)
--                           copied into Lighting when the arena goes live.
--   <Arena>.SpectatorView   optional BasePart anywhere in the arena: its CFrame is the team-picker
--                           camera (EQUIPMENT_SPEC.md section 7)
--
-- ArenaSystem.spectatorCFrame(arena): CFrame   the SpectatorView part, else a high three-quarter view
--   computed from the arena's bounding box. Published for clients as the CFrame attribute
--   "SpectatorCFrame" on ReplicatedStorage.CrosswireState whenever an arena goes live (main: add the
--   key to State.Key when convenient; the attribute is written directly so State.luau stays as is).

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local Types = require(Shared.Types)
local MapSystem = require(script.Parent.MapSystem)

export type Mode = "Core" | "TDM"
export type Arena = { id: string, model: Model, mode: Mode, displayName: string }

local ArenaSystem = {}

local LIGHT_PROPS = {
	"Ambient",
	"OutdoorAmbient",
	"Brightness",
	"ClockTime",
	"GeographicLatitude",
	"ExposureCompensation",
	"EnvironmentDiffuseScale",
	"EnvironmentSpecularScale",
	"GlobalShadows",
	"FogEnd",
	"FogStart",
	"FogColor",
}
local FX_CLASSES = { "Atmosphere", "ColorCorrectionEffect", "BloomEffect", "Sky", "SunRaysEffect", "DepthOfFieldEffect", "BlurEffect" }

local SPECTATOR_ATTR = "SpectatorCFrame"
local SPECTATOR_PART = "SpectatorView"
-- Computed view: distance from the centre as a share of the larger footprint side, clamped (studs).
local SPECTATOR_DISTANCE_SHARE = 0.42
local SPECTATOR_MIN_DISTANCE = 40
local SPECTATOR_MAX_DISTANCE = 190
local SPECTATOR_RISE = 0.55 -- height above the centre per stud of distance

local storage: Folder
local arenas: { Arena } = {}
local byId: { [string]: Arena } = {}
local active: Arena? = nil
local rotationIndex = 0
local forcedNext: string? = nil

local function isFx(instance: Instance): boolean
	for _, className in FX_CLASSES do
		if instance.ClassName == className then
			return true
		end
	end
	return false
end

-- Copies the live Lighting into a Configuration (used once, for Floodline).
local function snapshotLighting(): Configuration
	local config = Instance.new("Configuration")
	config.Name = "ArenaLighting"
	for _, prop in LIGHT_PROPS do
		local ok, value = pcall(function()
			return (Lighting :: any)[prop]
		end)
		if ok then
			config:SetAttribute(prop, value)
		end
	end
	for _, child in Lighting:GetChildren() do
		if isFx(child) then
			child:Clone().Parent = config
		end
	end
	return config
end

local function applyLighting(arena: Arena)
	local config = arena.model:FindFirstChild("ArenaLighting")
	if config == nil then
		return
	end
	for prop, value in config:GetAttributes() do
		pcall(function()
			(Lighting :: any)[prop] = value
		end)
	end
	for _, child in Lighting:GetChildren() do
		if isFx(child) then
			child:Destroy()
		end
	end
	for _, child in config:GetChildren() do
		if isFx(child) then
			child:Clone().Parent = Lighting
		end
	end
end

local function register(id: string, model: Model, mode: Mode, displayName: string)
	local arena: Arena = { id = id, model = model, mode = mode, displayName = displayName }
	table.insert(arenas, arena)
	byId[string.lower(id)] = arena
end

local function publish(arena: Arena)
	State.set("ArenaId", arena.id)
	State.set("ArenaName", arena.displayName)
	State.set("Mode", arena.mode)
	State.set("ScoreToWin", if arena.mode == "TDM" then Config.Match.TdmKillsToWin else Config.Match.ScoreToWin)
end

-- The team-picker camera over an arena: an authored SpectatorView part, else computed from the
-- bounding box (looking at the centre from the -Z side, high enough to see over cover).
function ArenaSystem.spectatorCFrame(arena: Arena): CFrame
	local authored = arena.model:FindFirstChild(SPECTATOR_PART, true)
	if authored and authored:IsA("BasePart") then
		return authored.CFrame
	end
	local ok, boxCFrame, boxSize = pcall(function()
		return arena.model:GetBoundingBox()
	end)
	local centre: Vector3 = if ok then (boxCFrame :: CFrame).Position else arena.model:GetPivot().Position
	local size: Vector3 = if ok then boxSize :: Vector3 else Vector3.new(160, 40, 160)
	-- Look at the play floor rather than the middle of tall dressing (sky boxes, towers).
	local floorY = centre.Y - size.Y / 2
	local target = Vector3.new(centre.X, floorY + math.min(size.Y / 2, 12), centre.Z)
	local distance = math.clamp(math.max(size.X, size.Z) * SPECTATOR_DISTANCE_SHARE, SPECTATOR_MIN_DISTANCE, SPECTATOR_MAX_DISTANCE)
	local eye = target + Vector3.new(0, distance * SPECTATOR_RISE, -distance)
	return CFrame.lookAt(eye, target)
end

local function publishSpectator(arena: Arena)
	local folder = ReplicatedStorage:FindFirstChild("CrosswireState")
	if folder == nil then
		State.set("ArenaId", arena.id) -- creates the folder
		folder = ReplicatedStorage:FindFirstChild("CrosswireState")
	end
	if folder then
		local ok, cf = pcall(ArenaSystem.spectatorCFrame, arena)
		folder:SetAttribute(SPECTATOR_ATTR, if ok then cf else nil)
	end
end

-- Moves `arena` into Workspace (and the current one out). Safe to call with the active arena.
local function activate(arena: Arena)
	local current = active
	if current and current ~= arena then
		current.model.Parent = storage
	end
	arena.model.Parent = workspace
	active = arena
	applyLighting(arena)
	publish(arena)
	publishSpectator(arena)
end

function ArenaSystem.init()
	local existing = ServerStorage:FindFirstChild("CrosswireArenas")
	if existing and existing:IsA("Folder") then
		storage = existing
	else
		storage = Instance.new("Folder")
		storage.Name = "CrosswireArenas"
		storage.Parent = ServerStorage
	end

	-- MONASTERY ARENA: generated from code (Map/MonasteryArena.luau) unless the place has a baked copy.
	if storage:FindFirstChild("Monastery") == nil then
		local ok, err = pcall(function()
			require(script.Parent.Parent.Map.MonasteryArena).build(storage)
		end)
		if not ok then
			warn("[Crosswire] Monastery arena build failed: " .. tostring(err))
		end
	end

	-- [AshwaterEncounters] encounter chambers + Encounters anchors on the Studio-owned Ashwater arena
	-- (Map/AshwaterEncounters.luau). Builds when the folder is missing or older than its VERSION.
	local ashwater = storage:FindFirstChild("Ashwater") or workspace:FindFirstChild("Ashwater")
	if ashwater and ashwater:IsA("Model") then
		local ok, err = pcall(function()
			require(script.Parent.Parent.Map.AshwaterEncounters).ensure(ashwater)
		end)
		if not ok then
			warn("[Crosswire] Ashwater encounters build failed: " .. tostring(err))
		end
	end
	-- [/AshwaterEncounters]

	-- [EmberIsleEncounters] the Ash Dragon's roost on Ember Isle's south island (Map/EmberIsleEncounters.luau).
	local emberisle = storage:FindFirstChild("EmberIsle") or workspace:FindFirstChild("EmberIsle")
	if emberisle and emberisle:IsA("Model") then
		local ok, err = pcall(function()
			require(script.Parent.Parent.Map.EmberIsleEncounters).ensure(emberisle)
		end)
		if not ok then
			warn("[Crosswire] Ember Isle encounters build failed: " .. tostring(err))
		end
	end
	-- [/EmberIsleEncounters]

	-- Floodline first: it is already in Workspace and its lighting is whatever the place has.
	local floodline = MapSystem.refs.model
	if floodline:FindFirstChild("ArenaLighting") == nil then
		snapshotLighting().Parent = floodline
	end
	register("Floodline", floodline, "Core", "FLOODLINE STATION")

	for _, id in Config.Arenas.Rotation do
		if id ~= "Floodline" then
			local model = storage:FindFirstChild(id)
			if model and model:IsA("Model") then
				local mode: Mode = if model:GetAttribute("Mode") == "Core" then "Core" else "TDM"
				local displayName = model:GetAttribute("DisplayName")
				register(id, model, mode, if typeof(displayName) == "string" then displayName else string.upper(id))
				-- Stored arenas must not be in Workspace at start.
				model.Parent = storage
			else
				warn("[Crosswire] arena " .. id .. " is not in ServerStorage.CrosswireArenas; skipped")
			end
		end
	end
	activate(arenas[1])
	print(string.format("[Crosswire] %d arena(s) in rotation", #arenas))
end

-- Picks and activates the next arena (or the one a dev command asked for). Returns it.
function ArenaSystem.advance(): Arena
	local nextArena: Arena? = nil
	local forced = forcedNext
	if forced then
		forcedNext = nil
		nextArena = byId[string.lower(forced)]
	end
	if nextArena == nil then
		if #arenas == 1 or not Config.Arenas.Rotate then
			nextArena = arenas[1]
		else
			rotationIndex = rotationIndex % #arenas + 1
			nextArena = arenas[rotationIndex]
		end
	end
	activate(nextArena :: Arena)
	return nextArena :: Arena
end

function ArenaSystem.active(): Arena
	return active :: Arena
end

function ArenaSystem.mode(): Mode
	local a = active
	return if a then a.mode else "Core"
end

function ArenaSystem.isCoreMode(): boolean
	return ArenaSystem.mode() == "Core"
end

-- Team spawn CFrames on the active map (Spawns folder, matched by TeamColor).
function ArenaSystem.spawnPoints(team: Types.TeamName): { CFrame }
	local list: { CFrame } = {}
	local a = active
	local spawns = if a then a.model:FindFirstChild("Spawns", true) else nil
	if spawns then
		local color = BrickColor.new(Config.Teams[team].BrickColor)
		for _, s in spawns:GetChildren() do
			if s:IsA("SpawnLocation") and s.TeamColor == color then
				table.insert(list, s.CFrame + Vector3.new(0, 3.5, 0))
			end
		end
	end
	return list
end

-- Dev hook: the next match uses this arena. Returns false when the id is unknown.
function ArenaSystem.queue(id: string): boolean
	if byId[string.lower(id)] == nil then
		return false
	end
	forcedNext = id
	return true
end

-- Every arena in the rotation (for the map vote).
function ArenaSystem.list(): { Arena }
	return table.clone(arenas)
end

function ArenaSystem.describe(): string
	local names = {}
	for _, a in arenas do
		table.insert(names, (if a == active then "*" else "") .. a.id .. "(" .. a.mode .. ")")
	end
	return table.concat(names, ", ")
end

return ArenaSystem
