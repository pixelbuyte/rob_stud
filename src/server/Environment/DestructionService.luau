--!strict
-- Server-authoritative destruction: durability, state swaps, collision swaps, protected volumes, reset.
--
-- Every tagged EnvDestructible model (built by KitBuilder) is registered here. Damage only arrives through
-- Environment.applyDamage, which the WeaponSystem hook calls after its own validation; clients cannot reach this.
-- A state change, in one server step:
--   * shows exactly the visual parts whose ShowIn contains the new state (Transparency, replicated, so late joiners
--     see the right state with no extra sync),
--   * enables exactly the collision boxes of the new state (+ static boxes), and pushes any character out of a box
--     that becomes solid again (resets),
--   * writes State / StateAt / Durability attributes and fires EnvFx "State" for the cosmetic burst on clients.
-- Walls that intersect an EnvProtected volume (spawns, objectives, boundaries), or carry Indestructible = true, or whose
-- kit forbids full destruction, stop at their last state that still blocks.

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("CrosswireShared")
local Env = Shared:WaitForChild("Environment")
local EnvConfig = require(Env.EnvConfig)
local EnvKit = require(Env.EnvKit)
local EnvNet = require(Env.EnvNet)
local Signal = require(Shared.Util.Signal)

type Kit = EnvKit.Kit

export type Entry = {
	model: Model,
	kit: Kit,
	damage: number,
	state: number,
	maxState: number,
	visuals: { [string]: { folder: Instance, parts: { BasePart }, showIn: { [number]: boolean }, static: boolean } },
	boxes: { BasePart },
	hitWindowStart: number,
	hitCount: number,
	connections: { RBXScriptConnection },
}

local DestructionService = {}
DestructionService.StateChanged = Signal.new() -- (model: Model, state: number, previous: number, entry: Entry)

local entries: { [Model]: Entry } = {}
local byPart: { [BasePart]: Entry } = setmetatable({}, { __mode = "k" }) :: any

local function now(): number
	return Workspace:GetServerTimeNow()
end

-- ------------------------------------------------------------------------------------------------ helpers
-- World-space AABB of an oriented box.
local function aabb(cf: CFrame, size: Vector3): (Vector3, Vector3)
	local h = size / 2
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	local ext = Vector3.new(
		math.abs(r.X) * h.X + math.abs(u.X) * h.Y + math.abs(l.X) * h.Z,
		math.abs(r.Y) * h.X + math.abs(u.Y) * h.Y + math.abs(l.Y) * h.Z,
		math.abs(r.Z) * h.X + math.abs(u.Z) * h.Y + math.abs(l.Z) * h.Z
	)
	return cf.Position - ext, cf.Position + ext
end

-- Protected volumes are plain tagged Parts (CanQuery off so they never block shots), so test with box math
-- instead of spatial queries.
local function protectedOverlap(model: Model): boolean
	local cf, size = model:GetBoundingBox()
	local a0, a1 = aabb(cf, size)
	for _, v in CollectionService:GetTagged(EnvConfig.Tags.Protected) do
		if v:IsA("BasePart") and v:IsDescendantOf(Workspace) then
			local b0, b1 = aabb(v.CFrame, v.Size)
			if a0.X < b1.X and a1.X > b0.X and a0.Y < b1.Y and a1.Y > b0.Y and a0.Z < b1.Z and a1.Z > b0.Z then
				return true
			end
		end
	end
	return false
end

local function characterParts(): { Instance }
	local list = {}
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	local bots = Workspace:FindFirstChild("CrosswireBots")
	if bots then
		table.insert(list, bots)
	end
	return list
end

-- Push characters out of a box that is about to become solid (never trap a player inside a restored wall).
local function evictFrom(box: BasePart)
	local chars = characterParts()
	if #chars == 0 then
		return
	end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = chars
	local seen: { [Model]: boolean } = {}
	for _, hit in Workspace:GetPartBoundsInBox(box.CFrame, box.Size, params) do
		local char = hit:FindFirstAncestorOfClass("Model")
		while char and not char:FindFirstChildOfClass("Humanoid") do
			char = char.Parent and char.Parent:FindFirstAncestorOfClass("Model") or nil
		end
		if not char or seen[char] then
			continue
		end
		seen[char] = true
		local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if not root then
			continue
		end
		-- leave along the box's thinnest axis, toward the side the character is already on
		local rel = box.CFrame:PointToObjectSpace(root.Position)
		local s = box.Size
		local axis, half, sign
		if s.X <= s.Y and s.X <= s.Z then
			axis, half, sign = box.CFrame.RightVector, s.X / 2, if rel.X >= 0 then 1 else -1
		elseif s.Z <= s.Y then
			axis, half, sign = box.CFrame.LookVector, s.Z / 2, if rel.Z >= 0 then -1 else 1
		else
			axis, half, sign = box.CFrame.UpVector, s.Y / 2, 1
		end
		local along = (root.Position - box.Position):Dot(axis)
		local target = root.Position + axis * ((half + 1.6) * sign - along)
		char:PivotTo(CFrame.new(target) * (root.CFrame - root.CFrame.Position))
	end
end

local function applyState(e: Entry, state: number, restoring: boolean)
	for _, v in e.visuals do
		-- "Detached" (HazardService: a shot-off valve, a shelf box that became a physics prop) hides a part in every state
		local visible = (v.static or v.showIn[state] == true) and v.folder:GetAttribute("Detached") ~= true
		for _, p in v.parts do
			local base = (p:GetAttribute("BaseTransparency") :: number?) or 0
			p.Transparency = if visible then base else 1
			p.CastShadow = visible and base < 0.5
		end
	end
	for _, b in e.boxes do
		local si = (b:GetAttribute("StateIndex") :: number?) or 0
		local on = (si == 0 or si == state) and b:GetAttribute("Detached") ~= true
		local wasOn = b.CanCollide
		local collide = on and (b:GetAttribute("Collide") ~= false)
		if collide and not wasOn and restoring then
			evictFrom(b)
		end
		b.CanCollide = collide
		b.CanQuery = on and (b:GetAttribute("Query") ~= false)
		if e.model:GetAttribute("Dynamic") then
			b.Massless = not on
		end
	end
end

-- ------------------------------------------------------------------------------------------------ registry
function DestructionService.register(model: Model): Entry?
	if entries[model] then
		return entries[model]
	end
	local kitId = model:GetAttribute("KitId")
	local kit = if type(kitId) == "string" then EnvKit.get(kitId) else nil
	if not kit then
		warn("[Env] destructible without a known KitId: " .. model:GetFullName())
		return nil
	end
	local e: Entry = {
		model = model,
		kit = kit,
		damage = 0,
		state = kit.resetState,
		maxState = #kit.states,
		visuals = {},
		boxes = {},
		hitWindowStart = 0,
		hitCount = 0,
		connections = {},
	}
	local visual = model:FindFirstChild("Visual")
	if visual then
		for _, f in visual:GetChildren() do
			local showIn: { [number]: boolean } = {}
			local raw = f:GetAttribute("ShowIn")
			if type(raw) == "string" then
				for n in string.gmatch(raw, "%d+") do
					showIn[tonumber(n) :: number] = true
				end
			end
			local parts: { BasePart } = {}
			for _, d in f:GetDescendants() do
				if d:IsA("BasePart") then
					table.insert(parts, d)
				end
			end
			e.visuals[f.Name] = { folder = f, parts = parts, showIn = showIn, static = f:GetAttribute("Role") ~= "state" and next(showIn) == nil }
		end
	end
	local col = model:FindFirstChild("Collision")
	if col then
		for _, b in col:GetChildren() do
			if b:IsA("BasePart") then
				table.insert(e.boxes, b)
				byPart[b] = e
			end
		end
	end
	if not kit.fullDestructionAllowed or model:GetAttribute("Indestructible") == true or protectedOverlap(model) then
		e.maxState = EnvKit.lastBlockingState(kit)
		model:SetAttribute("MaxState", e.maxState)
	end
	local s = model:GetAttribute("State")
	if type(s) == "number" and s >= 1 and s <= #kit.states then
		e.state = s
		e.damage = EnvKit.damageForState(kit, s)
	end
	applyState(e, e.state, false)
	model:SetAttribute("State", e.state)
	model:SetAttribute("Durability", math.max(0, kit.maxDurability - e.damage))
	table.insert(e.connections, model.Destroying:Connect(function()
		DestructionService.unregister(model)
	end))
	entries[model] = e
	return e
end

function DestructionService.unregister(model: Model)
	local e = entries[model]
	if not e then
		return
	end
	for _, c in e.connections do
		c:Disconnect()
	end
	for _, b in e.boxes do
		byPart[b] = nil
	end
	entries[model] = nil
end

function DestructionService.entryForPart(part: BasePart): Entry?
	local e = byPart[part]
	if e then
		return e
	end
	-- a visual or other descendant: walk up to the tagged model
	local m = part:FindFirstAncestorWhichIsA("Model")
	while m do
		if entries[m] then
			return entries[m]
		end
		m = m:FindFirstAncestorWhichIsA("Model")
	end
	return nil
end

function DestructionService.entries(): { [Model]: Entry }
	return entries
end

-- ------------------------------------------------------------------------------------------------ state
function DestructionService.setState(e: Entry, state: number, pos: Vector3?, normal: Vector3?, silent: boolean?)
	state = math.clamp(state, 1, e.maxState)
	local prev = e.state
	if state == prev then
		return
	end
	e.state = state
	applyState(e, state, state < prev)
	local m = e.model
	m:SetAttribute("State", state)
	m:SetAttribute("StateAt", now())
	m:SetAttribute("Durability", math.max(0, e.kit.maxDurability - e.damage))
	local cover = e.kit.cover
	if cover then
		-- bots and the HUD read this: a destroyed barrier is only a low lip
		m:SetAttribute("CoverHeight", if state >= e.maxState and cover.destroyedHeight > 0 then cover.destroyedHeight else cover.height)
	end
	if not silent then
		EnvNet.fx():FireAllClients("State", { model = m, state = state, prev = prev, pos = pos, normal = normal, at = now() })
	end
	DestructionService.StateChanged:Fire(m, state, prev, e)
end

-- Re-apply the current state's collision flags (doors call this when a swing ends).
function DestructionService.refresh(e: Entry)
	applyState(e, e.state, false)
end

local function scaled(e: Entry, amount: number): number
	local D = EnvConfig.Damage
	if amount >= D.ExplosiveThreshold then
		return amount * D.ExplosiveMultiplier
	end
	return amount * (D.KitMultiplier[e.kit.id] or D.MaterialMultiplier[e.kit.materialCategory] or 1)
end

-- Returns true when the hit landed on a destructible (the caller can skip its generic impact handling).
function DestructionService.damage(e: Entry, amount: number, pos: Vector3?, normal: Vector3?): boolean
	if amount < EnvConfig.Damage.MinimumDamage then
		return false
	end
	local t = os.clock()
	if t - e.hitWindowStart >= 1 then
		e.hitWindowStart = t
		e.hitCount = 0
	end
	e.hitCount += 1
	if e.hitCount > EnvConfig.Damage.MaxHitsPerSecond then
		return true
	end
	local kit = e.kit
	local cap = EnvKit.damageForState(kit, e.maxState) + (if e.maxState == #kit.states then 0 else kit.states[e.maxState].durability - 0.01)
	e.damage = math.min(e.damage + scaled(e, amount), math.max(cap, 0))
	local target = math.min(EnvKit.stateForDamage(kit, e.damage), e.maxState)
	if target ~= e.state then
		DestructionService.setState(e, target, pos, normal)
	else
		e.model:SetAttribute("Durability", math.max(0, kit.maxDurability - e.damage))
	end
	return true
end

function DestructionService.reset(e: Entry)
	e.damage = 0
	e.hitCount = 0
	local s = e.kit.resetState
	if e.state ~= s then
		DestructionService.setState(e, s, nil, nil, true)
	end
	e.model:SetAttribute("Durability", e.kit.maxDurability)
	e.model:SetAttribute("StateAt", 0)
end

function DestructionService.resetAll()
	for _, e in entries do
		DestructionService.reset(e)
	end
end

function DestructionService.start()
	local tag = EnvConfig.Tags.Destructible
	for _, m in CollectionService:GetTagged(tag) do
		if m:IsA("Model") then
			DestructionService.register(m)
		end
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(function(m)
		if m:IsA("Model") then
			DestructionService.register(m)
		end
	end)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(m)
		if m:IsA("Model") then
			DestructionService.unregister(m)
		end
	end)
end

return DestructionService
