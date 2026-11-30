--!strict
-- BLACKLINE player damage from environment explosions.
--
-- The Environment lane does the environment side of an explosive barrel (walls, props, chain
-- reactions) and fires Environment.Exploded(position, radius, damage, falloff, sourceModel, attacker?)
-- once per explosion. This system turns that into combatant damage:
--   * every combatant (MapSystem.combatants(): players and bots; plus Studio test dummies) whose
--     HumanoidRootPart is within the radius, at most once per explosion (chain explosions are
--     separate events, so separate hits)
--   * linear falloff on the root distance: damage * max(MinFalloff, 1 - d / radius)
--   * line of sight from the blast centre to the torso against map geometry (characters, the
--     barrel itself, loose debris, gadgets and cosmetic / runtime folders excluded); fully blocked
--     targets take nothing
--   * with an attacker: WeaponSystem.damage(attacker, victim, amount, "barrel_explosive") so kills,
--     credits, the kill feed, stats and friendly fire follow the gun rules; the attacker always takes
--     SelfDamageScale of it (WeaponSystem.hazardDamage, no credit)
--   * with no attacker (a bot shot it, nobody shot it, the attacker left or is no longer armed):
--     WeaponSystem.hazardDamage, which hurts everyone and credits nobody
-- Fire: while a barrel is Burning (until BurnUntil), every BurnTick a combatant whose root is within
-- BurnRadius of the blast centre (and in line of sight of it) takes BurnDamage ("barrel_fire"),
-- credited the same way.
-- Every number lives in Config.Hazards.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local Shared = ReplicatedStorage.CrosswireShared
local Config = require(Shared.Config)
local TeamUtil = require(Shared.Util.TeamUtil)
local Validate = require(Shared.Util.Validate)
local EnvConfig = require(Shared.Environment.EnvConfig)
local Environment = require(script.Parent.Parent.Environment.Environment)
local MapSystem = require(script.Parent.MapSystem)
local WeaponSystem = require(script.Parent.WeaponSystem)

local H = Config.Hazards

local SOURCE_BLAST = "barrel_explosive"
local SOURCE_FIRE = "barrel_fire"
local GADGET_FOLDER = "BlacklineGadgets" -- GadgetSystem's drones, charges and decoys

type Target = { model: Model, player: Player? }
type Fire = { centre: Vector3, attacker: Player? }

local HazardDamageSystem = {}

local fires: { [Model]: Fire } = {}

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- Players and bots, plus Studio test dummies (practice targets, so /cwboom can be checked outside a match).
local function targets(): { Target }
	local list: { Target } = {}
	for _, c in MapSystem.combatants() do
		table.insert(list, { model = c.model, player = c.player })
	end
	for _, dummy in MapSystem.dummies:GetChildren() do
		if dummy:IsA("Model") then
			table.insert(list, { model = dummy, player = nil })
		end
	end
	return list
end

local function aliveRoot(model: Model): BasePart?
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	local root = model:FindFirstChild("HumanoidRootPart")
	if humanoid and humanoid.Health > 0 and root and root:IsA("BasePart") then
		return root
	end
	return nil
end

local function torsoOf(model: Model, root: BasePart): BasePart
	local torso = model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso")
	if torso and torso:IsA("BasePart") then
		return torso
	end
	return root
end

-- Map geometry only: characters, bots, dummies, cosmetic and runtime folders (MapSystem), plus the
-- exploding model, loose shelf debris and gadgets.
local function blastParams(source: Model): RaycastParams
	local params = MapSystem.geometryParams()
	params:AddToFilter(source)
	local loose = Workspace:FindFirstChild(EnvConfig.Hazards.LooseFolder)
	if loose then
		params:AddToFilter(loose)
	end
	local gadgets = Workspace:FindFirstChild(GADGET_FOLDER)
	if gadgets then
		params:AddToFilter(gadgets)
	end
	return params
end

local function clear(centre: Vector3, point: Vector3, params: RaycastParams): boolean
	local offset = point - centre
	if offset.Magnitude < 0.05 then
		return true
	end
	return Workspace:Raycast(centre, offset, params) == nil
end

-- The attacker gets the credit only while they can deal weapon damage (still in the server, on a
-- team, armed); otherwise the hazard counts as nobody's.
local function creditable(attacker: Player?): Player?
	if attacker == nil or attacker.Parent ~= Players then
		return nil
	end
	if TeamUtil.teamOf(attacker) == nil or not WeaponSystem.isArmed(attacker) then
		return nil
	end
	return attacker
end

-- One hit on one target with the credit rules above.
local function hurt(target: Target, amount: number, attacker: Player?, sourceId: string, centre: Vector3)
	if amount <= 0 then
		return
	end
	if attacker ~= nil and target.player == attacker then
		WeaponSystem.hazardDamage(target.model, amount * H.SelfDamageScale, sourceId, centre, attacker)
		return
	end
	local credited = creditable(attacker)
	if credited then
		-- `centre` makes it indirect damage: the indicator points at the blast, and the attacker's own
		-- (possibly fresh, after a respawn) spawn shield is left alone.
		WeaponSystem.damage(credited, target.model, amount, sourceId, centre)
	else
		WeaponSystem.hazardDamage(target.model, amount, sourceId, centre, nil)
	end
end

local function onExploded(position: any, radius: any, damage: any, falloff: any, source: any, attacker: any)
	if not Validate.finiteVector3(position) or not Validate.finiteNumber(radius) or not Validate.finiteNumber(damage) then
		return
	end
	if typeof(source) ~= "Instance" or not source:IsA("Model") then
		return
	end
	local blamed: Player? = if typeof(attacker) == "Instance" and attacker:IsA("Player") then attacker else nil
	local centre: Vector3 = position
	local r = math.min(radius :: number, H.MaxRadius)
	local full = math.min(damage :: number, H.MaxDamage)
	if r <= 0 or full <= 0 then
		return
	end
	local linear = falloff ~= "none"
	local params = blastParams(source)
	local seen: { [Model]: boolean } = {}
	for _, target in targets() do
		local model = target.model
		if seen[model] then
			continue
		end
		seen[model] = true
		local root = aliveRoot(model)
		if root == nil then
			continue
		end
		local d = (root.Position - centre).Magnitude
		if d > r then
			continue
		end
		if not clear(centre, torsoOf(model, root).Position, params) then
			continue -- fully behind cover
		end
		local share = if linear then math.max(H.MinFalloff, 1 - d / r) else 1
		hurt(target, full * share, blamed, SOURCE_BLAST, centre)
	end

	-- The barrel burns on (HazardService sets Burning / BurnUntil before it fires Exploded).
	if source:GetAttribute("Burning") == true then
		fires[source] = { centre = centre, attacker = blamed }
	end
end

local function burning(model: Model): boolean
	local untilAt = model:GetAttribute("BurnUntil")
	return model.Parent ~= nil and model:GetAttribute("Burning") == true and typeof(untilAt) == "number" and now() < untilAt
end

local function burnTick()
	if next(fires) == nil then
		return
	end
	local list: { { model: Model, fire: Fire, params: RaycastParams } } = {}
	for model, fire in fires do
		if burning(model) then
			table.insert(list, { model = model, fire = fire, params = blastParams(model) })
		else
			fires[model] = nil
		end
	end
	if #list == 0 then
		return
	end
	local seen: { [Model]: boolean } = {}
	for _, target in targets() do
		local model = target.model
		local root = if seen[model] then nil else aliveRoot(model)
		seen[model] = true
		if root == nil then
			continue
		end
		-- One burn per target per tick, even when it stands in two fires. A fire never burns through a
		-- wall: the same line-of-sight rule as the blast.
		local torso = torsoOf(model, root).Position
		for _, entry in list do
			local centre = entry.fire.centre
			if (root.Position - centre).Magnitude <= H.BurnRadius and clear(centre, torso, entry.params) then
				hurt(target, H.BurnDamage, entry.fire.attacker, SOURCE_FIRE, entry.fire.centre)
				break
			end
		end
	end
end

function HazardDamageSystem.init()
	Environment.Exploded:Connect(onExploded)
	-- A match reset puts the fires out (HazardService clears Burning); drop our records with them.
	Environment.Reset:Connect(function()
		table.clear(fires)
	end)
end

function HazardDamageSystem.start()
	while true do
		task.wait(H.BurnTick)
		burnTick()
	end
end

return HazardDamageSystem
