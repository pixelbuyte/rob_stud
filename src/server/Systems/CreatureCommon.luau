--!strict
-- [Creatures] Shared helpers for the Ashwater creature systems (CinderOrchidSystem, ChoirMossSystem,
-- CloisterHuskSystem). Not a system: no init / start, not in the server ORDER list.
--   * anchor lookup in the active arena (<Arena>.Encounters.<FolderName>), Bellvine-style lifecycle binding
--     (spawn on PreMatch / Active / SuddenDeath, clear on PostMatch / Waiting / arena change)
--   * target lists (living, standing, deployed combatants; never downed players, spectators or HQ players)
--   * floor raycasts, box tests, placeholder part builders, the Tripo mesh swap
--     (ServerStorage.CrosswireCreatures.<VisualKit>, same approach as Map/RoofGnawerModel)
--   * Workspace.CreatureTargets: shootable creature parts live here (MapSystem.runtime is never shot-queried)

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local State = require(Shared.State)
local ArenaSystem = require(script.Parent.ArenaSystem)
local MapSystem = require(script.Parent.MapSystem)

local CreatureCommon = {}

CreatureCommon.UP = Vector3.new(0, 1, 0)

local LIVE_PHASES = { PreMatch = true, Active = true, SuddenDeath = true }

function CreatureCommon.now(): number
	return workspace:GetServerTimeNow()
end

function CreatureCommon.rootOf(character: Model?): BasePart?
	local root = if character then character:FindFirstChild("HumanoidRootPart") else nil
	if root and root:IsA("BasePart") then
		return root
	end
	return nil
end

function CreatureCommon.aliveHumanoid(character: Model?): Humanoid?
	local humanoid = if character then character:FindFirstChildOfClass("Humanoid") else nil
	if humanoid and humanoid.Health > 0 then
		return humanoid
	end
	return nil
end

function CreatureCommon.insideBox(box: BasePart, point: Vector3, pad: number?): boolean
	local rel = box.CFrame:PointToObjectSpace(point)
	local half = box.Size / 2
	local p = pad or 0
	return math.abs(rel.X) <= half.X + p and math.abs(rel.Y) <= half.Y + p and math.abs(rel.Z) <= half.Z + p
end

function CreatureCommon.flatDistance(a: Vector3, b: Vector3): number
	return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
end

-- Keeps `point` inside `box` in X / Z (box local axes), `margin` studs from the walls.
function CreatureCommon.clampToBox(box: BasePart, point: Vector3, margin: number): Vector3
	local rel = box.CFrame:PointToObjectSpace(point)
	local half = box.Size / 2
	local x = math.clamp(rel.X, -half.X + margin, math.max(-half.X + margin, half.X - margin))
	local z = math.clamp(rel.Z, -half.Z + margin, math.max(-half.Z + margin, half.Z - margin))
	return box.CFrame:PointToWorldSpace(Vector3.new(x, rel.Y, z))
end

-- Shootable creature parts (hitboxes): outside MapSystem.runtime so WeaponSystem's shot query reaches them.
function CreatureCommon.targetsFolder(): Folder
	local f = workspace:FindFirstChild("CreatureTargets")
	if f and f:IsA("Folder") then
		return f
	end
	local created = Instance.new("Folder")
	created.Name = "CreatureTargets"
	created.Parent = workspace
	return created
end

-- Map geometry only (no characters, bots, runtime objects or creature hitboxes).
function CreatureCommon.geometryParams(): RaycastParams
	local params = MapSystem.geometryParams()
	local list = params.FilterDescendantsInstances
	table.insert(list, CreatureCommon.targetsFolder())
	params.FilterDescendantsInstances = list
	return params
end

function CreatureCommon.floorUnder(point: Vector3, depth: number?): Vector3
	local d = depth or 16
	local hit = workspace:Raycast(point + Vector3.new(0, 2, 0), Vector3.new(0, -(d + 2), 0), CreatureCommon.geometryParams())
	return if hit then hit.Position else point - Vector3.new(0, 3, 0)
end

-- A deployed player (in a match; Studio play without the flow counts) or a bot.
local function deployed(player: Player?): boolean
	if player == nil then
		return true
	end
	local flow = player:GetAttribute("FlowState")
	return flow == "InMatch" or (flow == nil and RunService:IsStudio())
end

export type Target = { model: Model, player: Player?, root: BasePart, shielded: boolean }

-- Living, standing, deployed combatants (players and bots). Downed players, HQ players and spectators
-- are never in the list. `shielded` = spawn protection (ForceField): damage would be refused anyway,
-- so aim logic skips them.
function CreatureCommon.livingTargets(): { Target }
	local list: { Target } = {}
	for _, c in MapSystem.combatants() do
		local root = CreatureCommon.rootOf(c.model)
		if
			root
			and CreatureCommon.aliveHumanoid(c.model)
			and not c.model:GetAttribute("Downed")
			and c.model:FindFirstChild("HQShield") == nil
			and deployed(c.player)
		then
			table.insert(list, {
				model = c.model,
				player = c.player,
				root = root,
				shielded = c.model:FindFirstChildOfClass("ForceField") ~= nil,
			})
		end
	end
	return list
end

function CreatureCommon.targetsIn(box: BasePart): { Target }
	local list: { Target } = {}
	for _, t in CreatureCommon.livingTargets() do
		if CreatureCommon.insideBox(box, t.root.Position) then
			table.insert(list, t)
		end
	end
	return list
end

function CreatureCommon.deployedHumans(): number
	local count = 0
	for _, p in Players:GetPlayers() do
		local team = p.Team
		if team and (team.Name == "Teal" or team.Name == "Amber") and deployed(p) then
			count += 1
		end
	end
	return count
end

function CreatureCommon.registerKiller(sourceId: string, name: string)
	local names = Config.Hazards.KillerNames
	if names[sourceId] == nil then
		names[sourceId] = name -- server-side kill feed name for WeaponSystem.hazardDamage
	end
end

-- ===== anchors and lifecycle =====

function CreatureCommon.arenaModel(): Model?
	local ok, arena = pcall(ArenaSystem.active)
	if ok and arena then
		return arena.model
	end
	return nil
end

-- <active arena>.Encounters.<name>, or nil (the encounter stays dormant).
function CreatureCommon.anchorFolder(name: string): Instance?
	local model = CreatureCommon.arenaModel()
	local encounters = if model then model:FindFirstChild("Encounters") else nil
	return if encounters then encounters:FindFirstChild(name) else nil
end

function CreatureCommon.partIn(folder: Instance, name: string): BasePart?
	local p = folder:FindFirstChild(name)
	if p and p:IsA("BasePart") then
		return p
	end
	return nil
end

export type Hooks = {
	folderName: string,
	enabled: () -> boolean,
	-- true when an encounter exists and belongs to `arena` (dev encounters record the arena they were made on)
	owns: (arena: Model?) -> boolean,
	spawn: (folder: Instance, arena: Model) -> (),
	clear: (reason: string) -> (),
}

-- Same lifecycle as BellvineSystem: live phases keep (or create) the encounter of the active arena; any other
-- phase clears it; an arena change clears and re-reads. Returns the refresh function (call it from start()).
function CreatureCommon.bindLifecycle(h: Hooks): () -> ()
	local function refresh()
		if not LIVE_PHASES[State.get("Phase")] or not h.enabled() then
			h.clear("round over")
			return
		end
		local arena = CreatureCommon.arenaModel()
		if h.owns(arena) then
			return
		end
		h.clear("arena changed")
		local folder = CreatureCommon.anchorFolder(h.folderName)
		if folder and arena then
			h.spawn(folder, arena)
		end
	end
	State.changed("Phase", function()
		refresh()
	end)
	State.changed("ArenaId", function()
		h.clear("arena changed")
		refresh()
	end)
	return refresh
end

-- ===== builders =====

function CreatureCommon.part(parent: Instance, name: string, props: { [string]: any }): BasePart
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	for k, v in props do
		(p :: any)[k] = v
	end
	p.Parent = parent
	return p
end

function CreatureCommon.rod(
	parent: Instance,
	name: string,
	a: Vector3,
	b: Vector3,
	thickness: number,
	color: Color3,
	material: Enum.Material
): BasePart
	local length = (b - a).Magnitude
	return CreatureCommon.part(parent, name, {
		Size = Vector3.new(thickness, thickness, math.max(length, 0.05)),
		CFrame = CFrame.lookAt((a + b) / 2, b),
		Color = color,
		Material = material,
	})
end

function CreatureCommon.light(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local light = Instance.new("PointLight")
	light.Color = color
	light.Range = range
	light.Brightness = brightness
	light.Parent = parent
	return light
end

local function jointed(part: BasePart, within: Instance): boolean
	for _, d in within:GetDescendants() do
		if d:IsA("JointInstance") and ((d :: any).Part1 == part or (d :: any).Part0 == part) then
			return true
		elseif d:IsA("WeldConstraint") and (d.Part1 == part or d.Part0 == part) then
			return true
		end
	end
	return false
end

-- A real mesh (ServerStorage.CrosswireCreatures.<kit>) placed at `at` and joined to `holder`:
--   anchoredHolder true  -> every loose part stays anchored where it lands (static creatures)
--   anchoredHolder false -> loose parts are welded to `holder` (animated creatures; joints inside the
--                           imported model, such as a rig's Motor6Ds or bones, are kept)
-- Returns the copy, or nil when the library has no Model of that name (the placeholder stays).
function CreatureCommon.importVisual(kit: string, at: CFrame, parent: Instance, holder: BasePart?): Model?
	local library = ServerStorage:FindFirstChild("CrosswireCreatures")
	local source = if library then library:FindFirstChild(kit) else nil
	if not (source and source:IsA("Model")) then
		return nil
	end
	local copy = source:Clone()
	copy:PivotTo(at)
	for _, d in copy:GetDescendants() do
		if d:IsA("BasePart") then
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			if holder then
				d.Anchored = false
				d.Massless = true
				if not jointed(d, copy) then
					local weld = Instance.new("WeldConstraint")
					weld.Part0 = holder
					weld.Part1 = d
					weld.Parent = d
				end
			else
				d.Anchored = true
			end
		end
	end
	copy.Name = "Imported"
	copy.Parent = parent
	return copy
end

return CreatureCommon
