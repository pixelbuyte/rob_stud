--!strict
-- Owns Floodline Station at runtime: finds the baked map (or builds the graybox),
-- validates the pieces other systems depend on, attaches Blender skins, and provides
-- geometry-only query params for drops and line-of-sight checks.

local Players = game:GetService("Players")

local MapFolder = script.Parent.Parent.Map
local Graybox = require(MapFolder.FloodlineGraybox)
local Layout = require(MapFolder.Layout)
local SkinBinder = require(MapFolder.SkinBinder)

export type Refs = {
	model: Model,
	gameplay: Folder,
	dynamic: Folder,
	switches: Folder,
	objective: Folder,
	cosmetic: Folder,
	deckWest: Model,
	deckEast: Model,
	shutterWest: Model,
	shutterEast: Model,
	bridgeSwitch: Model,
	shutterSwitch: Model,
	coreHome: BasePart,
	deposits: { [string]: BasePart },
}

local MapSystem = {}
MapSystem.refs = (nil :: any) :: Refs
MapSystem.runtime = (nil :: any) :: Folder -- server-made objects (the Core); never shot-queried
MapSystem.dummies = (nil :: any) :: Folder -- Studio test dummies
MapSystem.bots = (nil :: any) :: Folder -- AI players (BotSystem)

local function need(parent: Instance, name: string, className: string): any
	local child = parent:FindFirstChild(name)
	if child == nil or not child:IsA(className) then
		error(
			string.format(
				"[Crosswire] Map piece %s.%s (%s) is missing. Rebuild the graybox or restore it (see README).",
				parent:GetFullName(),
				name,
				className
			),
			0
		)
	end
	return child
end

local function workspaceFolder(name: string): Folder
	local existing = workspace:FindFirstChild(name)
	if existing and existing:IsA("Folder") then
		return existing
	end
	local created = Instance.new("Folder")
	created.Name = name
	created.Parent = workspace
	return created
end

function MapSystem.init()
	local existing = workspace:FindFirstChild(Layout.MapName)
	local model: Model
	if existing and existing:IsA("Model") then
		model = existing
	else
		model = Graybox.build(workspace, {})
		print("[Crosswire] No baked map found; built the Floodline graybox at runtime.")
	end

	local dynamic = need(model, "Dynamic", "Folder")
	local switches = need(model, "Switches", "Folder")
	local objective = need(model, "Objective", "Folder")
	MapSystem.refs = {
		model = model,
		gameplay = need(model, "Gameplay", "Folder"),
		dynamic = dynamic,
		switches = switches,
		objective = objective,
		cosmetic = need(model, "Cosmetic", "Folder"),
		deckWest = need(dynamic, "DeckWest", "Model"),
		deckEast = need(dynamic, "DeckEast", "Model"),
		shutterWest = need(dynamic, "ShutterWest", "Model"),
		shutterEast = need(dynamic, "ShutterEast", "Model"),
		bridgeSwitch = need(switches, "BridgeSwitch", "Model"),
		shutterSwitch = need(switches, "ShutterSwitch", "Model"),
		coreHome = need(objective, "CoreHome", "BasePart"),
		deposits = {
			Teal = need(objective, "DepositTeal", "BasePart"),
			Amber = need(objective, "DepositAmber", "BasePart"),
		},
	}
	MapSystem.runtime = workspaceFolder("CrosswireRuntime")
	MapSystem.dummies = workspaceFolder("CrosswireDummies")
	MapSystem.bots = workspaceFolder("CrosswireBots")

	local bound, missing = SkinBinder.bindAll(model)
	if bound > 0 then
		print(
			string.format(
				"[Crosswire] Attached Blender skins to %d parts%s",
				bound,
				if #missing > 0 then " (missing modules: " .. table.concat(missing, ", ") .. ")" else ""
			)
		)
	end
end

function MapSystem.inBounds(p: Vector3): boolean
	local lo, hi = Layout.BoundsMin, Layout.BoundsMax
	return p.X >= lo.X and p.X <= hi.X and p.Y >= lo.Y and p.Y <= hi.Y and p.Z >= lo.Z and p.Z <= hi.Z
end

-- Raycast params for geometry-only questions (Core drops, line of sight):
-- every character, dummy, cosmetic and runtime object is excluded.
function MapSystem.geometryParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local list: { Instance } = { MapSystem.refs.cosmetic, MapSystem.runtime, MapSystem.dummies, MapSystem.bots }
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(list, player.Character)
		end
	end
	params.FilterDescendantsInstances = list
	params.IgnoreWater = true
	return params
end

-- Every fighting character on the map: players' characters and bots (not Studio dummies).
export type Combatant = { model: Model, player: Player?, team: string, name: string }
function MapSystem.combatants(): { Combatant }
	local list: { Combatant } = {}
	for _, player in Players:GetPlayers() do
		local team = player.Team
		if player.Character and team and (team.Name == "Teal" or team.Name == "Amber") then
			table.insert(list, { model = player.Character, player = player, team = team.Name, name = player.DisplayName })
		end
	end
	for _, bot in MapSystem.bots:GetChildren() do
		local team = bot:GetAttribute("CrosswireTeam")
		if bot:IsA("Model") and (team == "Teal" or team == "Amber") then
			table.insert(list, { model = bot, player = nil, team = team, name = bot.Name })
		end
	end
	return list
end

function MapSystem.isDynamic(instance: Instance): boolean
	return instance:IsDescendantOf(MapSystem.refs.dynamic)
end

return MapSystem
